"""Local transactional store. Scripture imports are immutable and never rewritten."""
import hashlib
import json
import re
import sqlite3
import uuid
from datetime import datetime, timezone
from pathlib import Path
from server.drawings import as_files, check_drawing, check_references, references, render_svg

DEFAULT_HOME = Path.home() / 'Library/Application Support/Words of Life'
DEFAULT_SOURCE = Path.home() / '40 Notes 3.0 (obsidian)/01 Bible/NASB95'
COLORS = {'gold', 'green', 'blue', 'rose', 'purple', 'orange', 'red', 'gray', 'brown'}
STYLE_CATALOG = json.loads((Path(__file__).resolve().parents[1]/'shared/highlight-styles.json').read_text())
STYLES = {s['id'] for s in STYLE_CATALOG}
# The newest schema and archive version; each migrate_* step below moves one step towards it.
SCHEMA_VERSION = 9
# The archive (study.json) stays at version 8: version 9's topic studies are an extra section that
# readers of version 8 (the native app's import) pass over, so the archive keeps working there.
ARCHIVE_VERSION = 8
ANCHOR_KEYS = ['resource','book','chapter','start','end','source_hash','quote',
               'start_offset','end_offset','context_before','context_after']


def now():
    return datetime.now(timezone.utc).isoformat()


def connect(home=DEFAULT_HOME):
    home = Path(home)
    home.mkdir(parents=True, exist_ok=True)
    home.chmod(0o700)
    db = sqlite3.connect(home / 'study.sqlite3', timeout=15)
    db.row_factory = sqlite3.Row
    db.execute('PRAGMA foreign_keys=ON')
    db.execute('PRAGMA journal_mode=WAL')
    db.executescript('''
    CREATE TABLE IF NOT EXISTS resources(id TEXT PRIMARY KEY, title TEXT, edition TEXT, source TEXT, imported_at TEXT);
    CREATE TABLE IF NOT EXISTS chapters(resource TEXT REFERENCES resources(id), book TEXT, chapter INTEGER,
      book_order INTEGER, testament TEXT, hash TEXT, source_path TEXT, original BLOB,
      PRIMARY KEY(resource,book,chapter));
    CREATE TABLE IF NOT EXISTS verses(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT,
      missing INTEGER DEFAULT 0, PRIMARY KEY(resource,book,chapter,verse),
      FOREIGN KEY(resource,book,chapter) REFERENCES chapters(resource,book,chapter));
    CREATE TABLE IF NOT EXISTS notes(id TEXT PRIMARY KEY, resource TEXT, book TEXT, chapter INTEGER,
      start INTEGER, end INTEGER, source_hash TEXT, quote TEXT, revision TEXT, created_at TEXT, deleted_at TEXT);
    CREATE TABLE IF NOT EXISTS revisions(id TEXT PRIMARY KEY, note_id TEXT REFERENCES notes(id), parent TEXT,
      body TEXT, created_at TEXT);
    CREATE TABLE IF NOT EXISTS highlights(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, color TEXT,
      source_hash TEXT, updated_at TEXT, PRIMARY KEY(resource,book,chapter,verse),
      FOREIGN KEY(resource,book,chapter,verse) REFERENCES verses(resource,book,chapter,verse));
    CREATE VIRTUAL TABLE IF NOT EXISTS verse_search USING fts5(resource UNINDEXED,book UNINDEXED,chapter UNINDEXED,verse UNINDEXED,text, tokenize='unicode61');
    CREATE TABLE IF NOT EXISTS import_warnings(source_path TEXT PRIMARY KEY, detail TEXT);
    ''')
    migrate_annotations(db, home)
    migrate_palettes(db, home)
    migrate_organization(db, home)
    migrate_drafts(db, home)
    migrate_saved_filters(db, home)
    migrate_drawings(db, home)
    migrate_daily_study(db, home)
    migrate_topic_studies(db, home)
    return db


def utf16_length(text):
    return len(text.encode('utf-16-le')) // 2


def utf16_slice(text, start=0, end=None):
    try:
        return text.encode('utf-16-le')[start*2:None if end is None else end*2].decode('utf-16-le')
    except UnicodeDecodeError as e:
        raise ValueError('Selection splits a Unicode character') from e


def backup_once(db, path):
    # SQLite's backup API is safe while the app runs; an existing backup from an earlier attempt is kept.
    if not path.exists():
        backup = sqlite3.connect(path)
        try:
            db.backup(backup)
        finally:
            backup.close()


def migrate_annotations(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 2:
        return
    # Use SQLite's backup API before changing an existing user's annotation schema.
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM highlights').fetchone()[0]:
        backup_once(db, home / 'before-selection-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        columns = {r['name'] for r in db.execute('PRAGMA table_info(notes)')}
        for name, kind in [('start_offset','INTEGER NOT NULL DEFAULT 0'), ('end_offset','INTEGER'),
                           ('context_before',"TEXT NOT NULL DEFAULT ''"), ('context_after',"TEXT NOT NULL DEFAULT ''"),
                           ('highlight_id','TEXT')]:
            if name not in columns:
                db.execute(f'ALTER TABLE notes ADD COLUMN {name} {kind}')
        db.execute('''CREATE TABLE marks(id TEXT PRIMARY KEY, resource TEXT, book TEXT, chapter INTEGER,
            start INTEGER, end INTEGER, source_hash TEXT, quote TEXT, start_offset INTEGER, end_offset INTEGER,
            context_before TEXT, context_after TEXT, color TEXT, style TEXT, created_at TEXT, updated_at TEXT,
            FOREIGN KEY(resource,book,chapter) REFERENCES chapters(resource,book,chapter))''')
        db.execute('CREATE INDEX marks_passage ON marks(resource,book,chapter)')
        for h in rows(db,'SELECT * FROM highlights'):
            v=db.execute('SELECT text FROM verses WHERE resource=? AND book=? AND chapter=? AND verse=?',
                         (h['resource'],h['book'],h['chapter'],h['verse'])).fetchone()
            db.execute('INSERT INTO marks VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
                (str(uuid.uuid4()),h['resource'],h['book'],h['chapter'],h['verse'],h['verse'],h['source_hash'],
                 v['text'],0,utf16_length(v['text']),'','',h['color'],'fill',h['updated_at'],h['updated_at']))
        for n in rows(db,'SELECT * FROM notes'):
            v=db.execute('SELECT text FROM verses WHERE resource=? AND book=? AND chapter=? AND verse=?',
                         (n['resource'],n['book'],n['chapter'],n['end'])).fetchone()
            db.execute('UPDATE notes SET end_offset=? WHERE id=?',(utf16_length(v['text']),n['id']))
        db.execute('PRAGMA user_version=2')


def migrate_palettes(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 3:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-palette-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        columns={r['name'] for r in db.execute('PRAGMA table_info(marks)')}
        for name,kind in [('preset_id','TEXT'),('preset_name',"TEXT NOT NULL DEFAULT ''"),('preset_palette',"TEXT NOT NULL DEFAULT ''")]:
            if name not in columns:
                db.execute(f'ALTER TABLE marks ADD COLUMN {name} {kind}')
        db.execute("CREATE TABLE IF NOT EXISTS style_presets(id TEXT PRIMARY KEY,name TEXT NOT NULL,palette TEXT NOT NULL,color TEXT NOT NULL,style TEXT NOT NULL,created_at TEXT,updated_at TEXT)")
        db.execute("CREATE TABLE IF NOT EXISTS highlight_actions(id TEXT PRIMARY KEY,before_json TEXT,after_json TEXT,links_json TEXT,created_at TEXT,undone_at TEXT)")
        db.execute('PRAGMA user_version=3')


def migrate_organization(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 4:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-organization-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        # Containers are tombstoned, never deleted, so removing one cannot lose what was filed in it.
        for table in ['notebooks','tags']:
            db.execute(f'CREATE TABLE IF NOT EXISTS {table}(id TEXT PRIMARY KEY,name TEXT NOT NULL,created_at TEXT,updated_at TEXT,deleted_at TEXT)')
            db.execute(f'CREATE UNIQUE INDEX IF NOT EXISTS {table}_live_name ON {table}(name COLLATE NOCASE) WHERE deleted_at IS NULL')
        # One notebook per note or highlight (as in Logos); any number of tags.
        db.execute('''CREATE TABLE IF NOT EXISTS item_notebooks(item_type TEXT NOT NULL CHECK(item_type IN ('note','highlight')),
            item_id TEXT NOT NULL,notebook_id TEXT NOT NULL REFERENCES notebooks(id),assigned_at TEXT,PRIMARY KEY(item_type,item_id))''')
        db.execute('''CREATE TABLE IF NOT EXISTS item_tags(item_type TEXT NOT NULL CHECK(item_type IN ('note','highlight')),
            item_id TEXT NOT NULL,tag_id TEXT NOT NULL REFERENCES tags(id),assigned_at TEXT,PRIMARY KEY(item_type,item_id,tag_id))''')
        db.execute('CREATE INDEX IF NOT EXISTS item_notebooks_notebook ON item_notebooks(notebook_id)')
        db.execute('CREATE INDEX IF NOT EXISTS item_tags_tag ON item_tags(tag_id)')
        db.execute('''CREATE TABLE IF NOT EXISTS bookmarks(id TEXT PRIMARY KEY,resource TEXT,book TEXT,chapter INTEGER,
            start INTEGER,end INTEGER,label TEXT NOT NULL DEFAULT '',created_at TEXT,updated_at TEXT,
            FOREIGN KEY(resource,book,chapter) REFERENCES chapters(resource,book,chapter))''')
        db.execute('''CREATE TABLE IF NOT EXISTS recent_passages(resource TEXT,book TEXT,chapter INTEGER,verse INTEGER,
            visited_at TEXT,PRIMARY KEY(resource,book,chapter))''')
        db.execute('PRAGMA user_version=4')


def migrate_drafts(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 5:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-drafts-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        # Drafts come from outside the app (Claude via the CLI). They never become notes until
        # accepted in the app, and an accepted revision remembers its draft.
        db.execute('''CREATE TABLE IF NOT EXISTS drafts(id TEXT PRIMARY KEY,
            kind TEXT NOT NULL CHECK(kind IN ('new-note','note-edit')),
            status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','accepted','dismissed')),
            note_id TEXT,base_revision TEXT,
            resource TEXT,book TEXT,chapter INTEGER,start INTEGER,end INTEGER,source_hash TEXT,quote TEXT,
            start_offset INTEGER,end_offset INTEGER,context_before TEXT,context_after TEXT,highlight_id TEXT,
            body TEXT NOT NULL,notebook_id TEXT,tags_json TEXT NOT NULL DEFAULT '[]',
            author TEXT NOT NULL,model TEXT NOT NULL DEFAULT '',request TEXT NOT NULL DEFAULT '',
            sources_json TEXT NOT NULL DEFAULT '[]',created_at TEXT,decided_at TEXT,
            result_note_id TEXT,result_revision TEXT,edited INTEGER)''')
        if 'draft_id' not in {r['name'] for r in db.execute('PRAGMA table_info(revisions)')}:
            db.execute('ALTER TABLE revisions ADD COLUMN draft_id TEXT')
        db.execute('PRAGMA user_version=5')


def migrate_saved_filters(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 6:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-filters-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        # A saved filter is a named workspace view (see server/filters.py); it holds no study content.
        db.execute('CREATE TABLE IF NOT EXISTS saved_filters(id TEXT PRIMARY KEY,name TEXT NOT NULL,definition TEXT NOT NULL,created_at TEXT,updated_at TEXT)')
        db.execute('PRAGMA user_version=6')


def migrate_drawings(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 7:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-drawings-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        # Handwritten drawings (server/drawings.py): immutable, referred to from note text.
        db.execute('CREATE TABLE IF NOT EXISTS drawings(id TEXT PRIMARY KEY,data TEXT NOT NULL,created_at TEXT NOT NULL)')
        db.execute('PRAGMA user_version=7')


def migrate_daily_study(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 8:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-daily-study-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        # Daily study (server/daily.py): when each note or highlight comes back for review, the
        # chapters read and on which day, reading plans, verses being memorised, links between
        # passages, and an introduction for each notebook and tag. None of it rewrites a note.
        db.executescript('''
        CREATE TABLE IF NOT EXISTS review_items(item_type TEXT NOT NULL,item_id TEXT NOT NULL,due_on TEXT NOT NULL,
          interval_days INTEGER NOT NULL,reviews INTEGER NOT NULL DEFAULT 0,last_reviewed_on TEXT,
          last_reviewed_at TEXT,retired_at TEXT,PRIMARY KEY(item_type,item_id));
        CREATE TABLE IF NOT EXISTS reading_log(id TEXT PRIMARY KEY,resource TEXT NOT NULL,book TEXT NOT NULL,
          chapter INTEGER NOT NULL,read_on TEXT NOT NULL,created_at TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS reading_log_chapter ON reading_log(resource,book,chapter);
        CREATE TABLE IF NOT EXISTS reading_plans(id TEXT PRIMARY KEY,kind TEXT NOT NULL,name TEXT NOT NULL,
          tracks TEXT NOT NULL,start_on TEXT NOT NULL,end_on TEXT NOT NULL,created_at TEXT NOT NULL,
          finished_at TEXT,removed_at TEXT);
        CREATE TABLE IF NOT EXISTS memory_verses(id TEXT PRIMARY KEY,resource TEXT NOT NULL,book TEXT NOT NULL,
          chapter INTEGER NOT NULL,start INTEGER NOT NULL,end INTEGER NOT NULL,source_hash TEXT NOT NULL,
          created_at TEXT NOT NULL,due_on TEXT NOT NULL,interval_days INTEGER NOT NULL DEFAULT 0,
          ease REAL NOT NULL DEFAULT 2.5,reps INTEGER NOT NULL DEFAULT 0,lapses INTEGER NOT NULL DEFAULT 0,
          last_reviewed_on TEXT,retired_at TEXT);
        CREATE TABLE IF NOT EXISTS passage_links(id TEXT PRIMARY KEY,resource TEXT NOT NULL,
          from_book TEXT NOT NULL,from_chapter INTEGER NOT NULL,from_start INTEGER NOT NULL,from_end INTEGER NOT NULL,
          to_book TEXT NOT NULL,to_chapter INTEGER NOT NULL,to_start INTEGER NOT NULL,to_end INTEGER NOT NULL,
          note TEXT NOT NULL DEFAULT '',created_at TEXT NOT NULL,updated_at TEXT NOT NULL,deleted_at TEXT);
        ''')
        for table in ['notebooks','tags']:
            if 'description' not in [c[1] for c in db.execute(f'PRAGMA table_info({table})')]:
                db.execute(f"ALTER TABLE {table} ADD COLUMN description TEXT NOT NULL DEFAULT ''")
        db.execute('PRAGMA user_version=8')


def migrate_topic_studies(db, home):
    if db.execute('PRAGMA user_version').fetchone()[0] >= 9:
        return
    if db.execute('SELECT COUNT(*) FROM notes').fetchone()[0] or db.execute('SELECT COUNT(*) FROM marks').fetchone()[0]:
        backup_once(db, home/'before-topic-studies-upgrade.sqlite3')
    with db:
        db.execute('BEGIN IMMEDIATE')
        # Topic studies (server/studies.py): passages, notes and library excerpts chosen from a Topic
        # Guide, in order, each kept as a durable locator and a snapshot of what was chosen.
        db.executescript('''
        CREATE TABLE IF NOT EXISTS topic_studies(id TEXT PRIMARY KEY,title TEXT NOT NULL,query TEXT NOT NULL,
          introduction TEXT NOT NULL DEFAULT '',created_at TEXT NOT NULL,updated_at TEXT NOT NULL,deleted_at TEXT);
        CREATE TABLE IF NOT EXISTS topic_study_items(study_id TEXT NOT NULL REFERENCES topic_studies(id),
          position INTEGER NOT NULL,kind TEXT NOT NULL,locator TEXT NOT NULL,snapshot TEXT NOT NULL,added_at TEXT NOT NULL,
          PRIMARY KEY(study_id,position));
        ''')
        db.execute('PRAGMA user_version=9')


ITEM_TABLES={'note':'notes','highlight':'marks'}


def clean_name(value, limit, label):
    name=' '.join(str(value or '').split())
    if label=='Tag':
        name=name.lstrip('#').strip()
    if not 1 <= len(name) <= limit:
        raise ValueError(f'{label} names must be between 1 and {limit} characters')
    return name


def check_name_free(db, table, label, name, ident=None):
    for row in db.execute(f'SELECT id,name FROM {table} WHERE deleted_at IS NULL'):
        if row['id'] != ident and row['name'].casefold() == name.casefold():
            raise ValueError(f'A {label.lower()} named “{row["name"]}” already exists')


def tag_for_name(db, value):
    name=clean_name(value,40,'Tag')
    for row in db.execute('SELECT id,name FROM tags WHERE deleted_at IS NULL'):
        if row['name'].casefold() == name.casefold():
            return row['id']
    ident=str(uuid.uuid4());stamp=now()
    db.execute('INSERT INTO tags(id,name,created_at,updated_at) VALUES(?,?,?,?)',(ident,name,stamp,stamp))
    return ident


def apply_organization(db, items, data):
    """File items in a notebook and add/remove tags. Callers hold the write transaction."""
    stamp=now()
    if 'notebook_id' in data:
        notebook=data['notebook_id']
        if notebook is not None and not db.execute('SELECT 1 FROM notebooks WHERE id=? AND deleted_at IS NULL',(notebook,)).fetchone():
            raise ValueError('That notebook was removed. Choose another notebook.')
        for kind,ident in items:
            db.execute('DELETE FROM item_notebooks WHERE item_type=? AND item_id=?',(kind,ident))
            if notebook is not None:
                db.execute('INSERT INTO item_notebooks VALUES(?,?,?,?)',(kind,ident,notebook,stamp))
    names=data.get('add_tags') or []
    removed=data.get('remove_tags') or []
    if not isinstance(names,list) or not isinstance(removed,list) or len(names)>50:
        raise ValueError('Tags must be a list of names')
    for name in names:
        tag=tag_for_name(db,name)
        for kind,ident in items:
            db.execute('INSERT OR IGNORE INTO item_tags VALUES(?,?,?,?)',(kind,ident,tag,stamp))
    for tag in removed:
        for kind,ident in items:
            db.execute('DELETE FROM item_tags WHERE item_type=? AND item_id=? AND tag_id=?',(kind,ident,tag))


def copy_organization(db, kind, source, target):
    db.execute('INSERT OR IGNORE INTO item_notebooks SELECT item_type,?,notebook_id,assigned_at FROM item_notebooks WHERE item_type=? AND item_id=?',(target,kind,source))
    db.execute('INSERT OR IGNORE INTO item_tags SELECT item_type,?,tag_id,assigned_at FROM item_tags WHERE item_type=? AND item_id=?',(target,kind,source))


def forget_organization(db, kind, ident):
    db.execute('DELETE FROM item_notebooks WHERE item_type=? AND item_id=?',(kind,ident))
    db.execute('DELETE FROM item_tags WHERE item_type=? AND item_id=?',(kind,ident))


def save_style(db,data):
    name=str(data.get('name','')).strip()
    palette=str(data.get('palette','My styles')).strip()
    if not 1 <= len(name) <= 60 or not 1 <= len(palette) <= 60:
        raise ValueError('Name and palette must be between 1 and 60 characters')
    if data.get('color') not in COLORS or data.get('style') not in STYLES:
        raise ValueError('Unknown highlight color or style')
    stamp=now()
    with db:
        db.execute('BEGIN IMMEDIATE')
        existing=db.execute('SELECT * FROM style_presets WHERE id=?',(data.get('id'),)).fetchone()
        if data.get('id') and not existing:
            raise ValueError('Saved style no longer exists')
        if existing:
            ident=existing['id']
            db.execute('UPDATE style_presets SET name=?,palette=?,color=?,style=?,updated_at=? WHERE id=?',
                       (name,palette,data['color'],data['style'],stamp,ident))
        else:
            ident=str(uuid.uuid4())
            db.execute('INSERT INTO style_presets VALUES(?,?,?,?,?,?,?)',
                       (ident,name,palette,data['color'],data['style'],stamp,stamp))
    return {'id':ident}


def remove_style(db,data):
    # Existing annotations keep a snapshot of the applied style and its label.
    with db:
        db.execute('DELETE FROM style_presets WHERE id=?',(data['id'],))
    return {'saved':True}


def record_highlight_action(db,before,after):
    ident=str(uuid.uuid4())
    ids=[m['id'] for m in before]
    links=rows(db,'SELECT id,highlight_id FROM notes WHERE highlight_id IN ('+','.join('?' for _ in ids)+')',ids) if ids else []
    db.execute('INSERT INTO highlight_actions VALUES(?,?,?,?,?,NULL)',
               (ident,json.dumps(before),json.dumps(after),json.dumps(links),now()))
    return ident


def latest_highlight_action(db):
    row=db.execute('SELECT id FROM highlight_actions WHERE undone_at IS NULL ORDER BY created_at DESC,rowid DESC LIMIT 1').fetchone()
    return row['id'] if row else None


def undo_highlight(db,data):
    with db:
        db.execute('BEGIN IMMEDIATE')
        action=db.execute('SELECT * FROM highlight_actions WHERE id=? AND undone_at IS NULL',(data['id'],)).fetchone()
        if not action:
            raise ValueError('This highlight change was already undone')
        before=json.loads(action['before_json']);after=json.loads(action['after_json'])
        expected={h['id']:h for h in after}
        ids={h['id'] for h in before+after}
        for ident in ids:
            current=db.execute('SELECT * FROM marks WHERE id=?',(ident,)).fetchone()
            if (dict(current) if current else None)!=expected.get(ident):
                raise Conflict('These highlights changed since this action. Reopen the passage first.')
        for ident in ids:
            db.execute('UPDATE notes SET highlight_id=NULL WHERE highlight_id=?',(ident,))
            db.execute('DELETE FROM marks WHERE id=?',(ident,))
        for mark in before:
            insert_dict(db,'marks',mark)
        for link in json.loads(action['links_json']):
            note=db.execute('SELECT * FROM notes WHERE id=?',(link['id'],)).fetchone()
            mark=next((m for m in before if m['id']==link['highlight_id']),None)
            if note and mark and all(note[k]==mark[k] for k in ANCHOR_KEYS):
                db.execute('UPDATE notes SET highlight_id=? WHERE id=?',(link['highlight_id'],link['id']))
        # Marks this action created can never return (there is no redo), so drop their filing.
        # Restored marks keep their original IDs and therefore their notebook and tags.
        for ident in {h['id'] for h in after}-{h['id'] for h in before}:
            forget_organization(db,'highlight',ident)
        db.execute('UPDATE highlight_actions SET undone_at=? WHERE id=?',(now(),data['id']))
    return {'saved':True}


def erase_highlights(db,data):
    with db:
        db.execute('BEGIN IMMEDIATE')
        anchor=validate_anchor(db,data)
        start=(anchor['start'],anchor['start_offset']);end=(anchor['end'],anchor['end_offset'])
        marks=rows(db,'SELECT * FROM marks WHERE resource=? AND book=? AND chapter=?',
                   (anchor['resource'],anchor['book'],anchor['chapter']))
        before=[];after=[];sources={}
        lengths={v['verse']:utf16_length(v['text']) for v in chapter_data(db,anchor['resource'],anchor['book'],anchor['chapter'])['verses']}
        for mark in marks:
            left=(mark['start'],mark['start_offset']);right=(mark['end'],mark['end_offset'])
            if left>=end or right<=start:
                continue
            before.append(mark)
            fragments=[]
            if left<start: fragments.append((left,start))
            if right>end: fragments.append((end,right))
            for i,(begin,finish) in enumerate(fragments):
                bv,bo=begin;ev,eo=finish
                if bo==lengths[bv]: bv+=1;bo=0
                if eo==0: ev-=1;eo=lengths.get(ev,0)
                if (bv,bo)>=(ev,eo): continue
                try:
                    new_anchor=validate_anchor(db,{k:anchor[k] for k in ['resource','book','chapter','source_hash']} | dict(start=bv,end=ev,start_offset=bo,end_offset=eo))
                except ValueError as error:
                    if str(error)=='Select some words first':
                        continue  # Discard an invisible whitespace-only fragment.
                    raise
                fragment={**mark,**new_anchor,'id':mark['id'] if i==0 else str(uuid.uuid4()),'updated_at':now()}
                sources[fragment['id']]=mark['id']
                after.append(fragment)
        if not before:
            return {'saved':True,'changed':0}
        action=record_highlight_action(db,before,after)
        for mark in before:
            db.execute('UPDATE notes SET highlight_id=NULL WHERE highlight_id=?',(mark['id'],))
            db.execute('DELETE FROM marks WHERE id=?',(mark['id'],))
        originals={m['id'] for m in before}
        for mark in after:
            insert_dict(db,'marks',mark)
            if mark['id'] not in originals:
                copy_organization(db,'highlight',sources[mark['id']],mark['id'])
        return {'saved':True,'changed':len(before),'action_id':action}


def parse_chapter(path):
    raw = path.read_bytes()
    content = raw.decode('utf-8')
    if not content.startswith('---\n'):
        return None
    _, header, rest = content.split('---', 2)
    meta = dict(re.findall(r'^(\w+):\s*(.+)$', header, re.M))
    if meta.get('type') != 'scripture':
        return None
    book = meta['book'].strip('"')
    chapter = int(meta['chapter'])
    verses = []
    for line in rest.splitlines():
        match = re.match(rf'^{re.escape(book)} {chapter}:(\d+) — (.*) \^v(\d+)$', line)
        missing = re.match(rf'^> \[!missing\] {re.escape(book)} {chapter}:(\d+) — (.*) \^v(\d+)$', line)
        if match or missing:
            m = match or missing
            if m[1] != m[3]:
                raise ValueError(f'Anchor mismatch: {path}')
            verses.append((int(m[1]), m[2], int(bool(missing))))
        elif re.search(r'\^v\d+', line):
            raise ValueError(f'Unrecognized verse format: {path}')
    expected = int(meta['verses'])
    if not verses or len({v[0] for v in verses}) != len(verses) or verses != sorted(verses):
        raise ValueError(f'Duplicate or out-of-order verses: {path}')
    present = {v[0]:v for v in verses}
    verses = [present.get(n,(n,'No verse text is present in this imported source.',1))
              for n in range(1,max(expected,verses[-1][0])+1)]
    return dict(book=book, chapter=chapter, book_order=int(meta['book_order']),
                testament=meta['testament'], resource=meta['translation'],
                hash=hashlib.sha256(raw).hexdigest(), original=raw, verses=verses)


def import_source(db, source):
    paths = sorted(Path(source).rglob('*.md'))
    if not paths:
        raise ValueError('No Markdown Bible files found')
    count = 0
    with db:
        for path in paths:
            c = parse_chapter(path)
            if not c:
                continue
            resource = c['resource']
            db.execute('INSERT OR IGNORE INTO resources VALUES(?,?,?,?,?)',
                       (resource, 'New American Standard Bible' if resource == 'NASB95' else resource,
                        '1995' if resource == 'NASB95' else resource, str(source), now()))
            existing = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?',
                                  (resource, c['book'], c['chapter'])).fetchone()
            if existing:
                if existing['hash'] != c['hash']:
                    raise ValueError(f'Source changed: {path}. Import stopped to preserve existing anchors.')
                continue
            db.execute('INSERT INTO chapters VALUES(?,?,?,?,?,?,?,?)',
                       (resource,c['book'],c['chapter'],c['book_order'],c['testament'],c['hash'],str(path),c['original']))
            db.executemany('INSERT INTO verses VALUES(?,?,?,?,?,?)',
                           [(resource,c['book'],c['chapter'],v,t,m) for v,t,m in c['verses']])
            db.executemany('INSERT INTO verse_search VALUES(?,?,?,?,?)',
                           [(resource,c['book'],c['chapter'],v,t) for v,t,m in c['verses'] if not m])
            declared = re.search(rb'^verses: (\d+)', c['original'], re.M)
            if declared and int(declared[1]) != len(c['verses']):
                db.execute('INSERT OR REPLACE INTO import_warnings VALUES(?,?)',
                           (str(path),f"Metadata says {int(declared[1])} verses; preserved all {len(c['verses'])} verse lines."))
            count += 1
    return count


# Rows that hold a chapter's exact words (offsets and quotes checked against its hash).
ANCHORS = ('notes', 'marks', 'drafts', 'memory_verses', 'highlights')


def chapter_anchors(db, resource, book, chapter, source_hash):
    """How many things in the study point at this chapter's words, Trash and undo history included."""
    found = sum(db.execute(f'SELECT COUNT(*) FROM {t} WHERE resource=? AND book=? AND chapter=?',
                           (resource, book, chapter)).fetchone()[0] for t in ANCHORS)
    return found + db.execute('SELECT COUNT(*) FROM highlight_actions WHERE instr(before_json,?) OR instr(after_json,?)',
                              (source_hash, source_hash)).fetchone()[0]


def refresh_source(db, source):
    """Brings chapters whose source file changed (a repaired vault) into the study. A chapter is
    replaced only when nothing is anchored to its words; one that is stays as it was and is
    reported, as `import_source` would refuse it. Returns {'refreshed': [...], 'kept': [...]},
    each a list of (book, chapter, verses whose text changed)."""
    refreshed, kept = [], []
    with db:
        for path in sorted(Path(source).rglob('*.md')):
            c = parse_chapter(path)
            if not c:
                continue
            key = (c['resource'], c['book'], c['chapter'])
            row = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?', key).fetchone()
            if not row or row['hash'] == c['hash']:
                continue
            old = {r['verse']: (r['text'], r['missing']) for r in db.execute(
                'SELECT verse,text,missing FROM verses WHERE resource=? AND book=? AND chapter=?', key)}
            changed = [v for v, t, m in c['verses'] if old.get(v) != (t, m)]
            if chapter_anchors(db, *key, row['hash']):
                kept.append((c['book'], c['chapter'], changed))
                continue
            db.execute('UPDATE chapters SET hash=?,source_path=?,original=? WHERE resource=? AND book=? AND chapter=?',
                       (c['hash'], str(path), c['original'], *key))
            db.execute('DELETE FROM verses WHERE resource=? AND book=? AND chapter=?', key)
            db.executemany('INSERT INTO verses VALUES(?,?,?,?,?,?)', [(*key, v, t, m) for v, t, m in c['verses']])
            db.execute('DELETE FROM verse_search WHERE resource=? AND book=? AND chapter=?', key)
            db.executemany('INSERT INTO verse_search VALUES(?,?,?,?,?)', [(*key, v, t) for v, t, m in c['verses'] if not m])
            db.execute('DELETE FROM import_warnings WHERE source_path=?', (str(path),))
            declared = re.search(rb'^verses: (\d+)', c['original'], re.M)
            if declared and int(declared[1]) != len(c['verses']):
                db.execute('INSERT OR REPLACE INTO import_warnings VALUES(?,?)',
                           (str(path), f"Metadata says {int(declared[1])} verses; preserved all {len(c['verses'])} verse lines."))
            refreshed.append((c['book'], c['chapter'], changed))
    return {'refreshed': refreshed, 'kept': kept}


_BIBLE_TOKEN = re.compile(r"""-?"[^"]*"?|[()]|-?[\w’']+(?:-[\w’']+)*\*?|\S""", re.UNICODE)


def bible_query(text):
    """A Bible search as the native app reads it (Library.query, lane search): words all in one
    verse, "phrases" (straight or curly quotes), prefix*, OR (or "or" between two words), a word left
    out with -word, NOT word or AND NOT word. NEAR and parentheses are said, never searched for.
    Returns (FTS5 expression, words looked for, problem or None)."""
    q = text.replace('“', '"').replace('”', '"').replace('„', '"').strip()
    groups, left, words, unread = [], [], [], []
    joining = leaving = False
    for piece in _BIBLE_TOKEN.findall(q):
        if piece == 'OR' or (piece == 'or' and groups):
            joining = bool(groups)
            continue
        if piece == 'AND':
            continue
        if piece == 'NOT':
            leaving = True
            continue
        if piece == 'NEAR':
            if 'NEAR' not in unread:
                unread.append('NEAR')
            continue
        if piece in '()':
            if 'parentheses' not in unread:
                unread.append('parentheses')
            continue
        out, leaving = leaving, False
        if piece.startswith('-') and len(piece) > 1:
            out, piece = True, piece[1:]
        if piece.startswith('"'):
            plain = [w for w in re.split(r"""[^\w’']+""", piece.strip('"'), flags=re.UNICODE) if w]
            if not plain:
                continue
            term, looked = '"' + ' '.join(plain) + '"', plain
        elif piece[:1].isalnum():
            prefix = piece.endswith('*')
            bare = piece[:-1] if prefix else piece
            term, looked = '"' + bare + '"' + ('*' if prefix else ''), [piece]
        else:
            continue
        if out:
            left.append(term)
        else:
            words += looked
            if joining and groups:
                groups[-1].append(term)
            else:
                groups.append([term])
        joining = False
    problem = None
    if unread:
        problem = ('NEAR isn’t read' if 'NEAR' in unread else 'Parentheses aren’t read') \
            + (' (nor parentheses)' if len(unread) > 1 else '') + ': searching for the words themselves.'
    if not groups:
        if left:
            problem = 'Add a word to look for: a search can’t be only words left out.'
        return '', [], problem
    expression = ' AND '.join('(' + ' OR '.join(g) + ')' if len(g) > 1 else g[0] for g in groups)
    for term in left:
        expression += ' NOT ' + term
    return expression, words, problem


def search(db, query, offset=0):
    query = query.strip()
    if len(query)>250:
        raise ValueError('Search is too long')
    expression, _, problem = bible_query(query)
    if not expression:
        return {'results':[],'total':0,'problem':problem} if problem else {'results':[],'total':0}
    params = (expression,)
    total = db.execute('SELECT COUNT(*) FROM verse_search WHERE verse_search MATCH ?',params).fetchone()[0]
    results = rows(db,'''SELECT s.book,s.chapter,s.verse,s.text FROM verse_search s
        JOIN chapters c ON c.resource=s.resource AND c.book=s.book AND c.chapter=s.chapter
        WHERE verse_search MATCH ? ORDER BY c.book_order,CAST(s.chapter AS INTEGER),CAST(s.verse AS INTEGER) LIMIT 50 OFFSET ?''',
        (expression,max(0,offset)))
    found = {'results':results,'total':total}
    if problem:
        found['problem'] = problem
    return found


def rows(db, sql, params=()):
    return [dict(r) for r in db.execute(sql, params)]


def library(db):
    return dict(resources=rows(db,'SELECT id,title,edition FROM resources'),
                books=rows(db,'''SELECT resource,book,book_order,testament,MAX(chapter) AS chapters
                                FROM chapters GROUP BY resource,book ORDER BY book_order'''),
                chapters=db.execute('SELECT COUNT(*) FROM chapters').fetchone()[0],
                verses=db.execute('SELECT COUNT(*) FROM verses').fetchone()[0],
                missing=db.execute('SELECT COUNT(*) FROM verses WHERE missing=1').fetchone()[0])


def chapter_data(db, resource, book, chapter):
    key = (resource,book,chapter)
    c = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?', key).fetchone()
    if not c:
        raise ValueError('Chapter not found')
    return dict(hash=c['hash'], verses=rows(db,'SELECT verse,text,missing FROM verses WHERE resource=? AND book=? AND chapter=? ORDER BY verse',key),
                highlights=rows(db,'SELECT * FROM marks WHERE resource=? AND book=? AND chapter=? ORDER BY updated_at,id',key),
                notes=rows(db,'''SELECT n.*,r.body FROM notes n JOIN revisions r ON n.revision=r.id
                    WHERE n.resource=? AND n.book=? AND n.chapter=? AND n.deleted_at IS NULL ORDER BY n.start,n.created_at''',key))


def validate_anchor(db, data):
    from server.anchors import check_tail
    check_tail(data)
    resource, book, chapter = data['resource'], data['book'], int(data['chapter'])
    start, end = int(data['start']), int(data['end'])
    c = chapter_data(db,resource,book,chapter)
    selected = [v for v in c['verses'] if start <= v['verse'] <= end]
    if start < 1 or end < start or len(selected) != end-start+1 or any(v['missing'] for v in selected):
        raise ValueError('Choose an existing verse or range without a missing verse')
    if data.get('source_hash') != c['hash']:
        raise ValueError('The source version has changed. Reopen the chapter first.')
    begin = data.get('start_offset', 0)
    finish = data.get('end_offset')
    if finish is None:
        finish = utf16_length(selected[-1]['text'])
    if type(begin) is not int or type(finish) is not int:
        raise ValueError('Selection offsets must be whole numbers')
    if not 0 <= begin < utf16_length(selected[0]['text']) or not 0 < finish <= utf16_length(selected[-1]['text']):
        raise ValueError('Selection is outside the source text')
    if start == end and finish <= begin:
        raise ValueError('Select some text first')
    pieces = [utf16_slice(v['text'], begin if i == 0 else 0,
                         finish if i == len(selected)-1 else None) for i,v in enumerate(selected)]
    quote = '\n'.join(pieces)
    if not quote.strip():
        raise ValueError('Select some words first')
    if 'quote' in data and data['quote'] != quote:
        raise ValueError('The selected quote does not match the source. Select the text again.')
    if data.get('end_chapter') is not None:
        if end != max(v['verse'] for v in c['verses']) or finish != utf16_length(selected[-1]['text']):
            raise ValueError('A continuation must include the rest of its first chapter')
        tail = []
        for part in data['tail_source_hashes']:
            source = chapter_data(db, resource, book, part['chapter'])
            last = part['chapter'] == data['end_chapter']
            piece = validate_anchor(db, dict(resource=resource, book=book, chapter=part['chapter'], start=1,
                                             end=data['end_verse'] if last else max(v['verse'] for v in source['verses']),
                                             source_hash=part['hash'], start_offset=0,
                                             end_offset=data['end_verse_offset'] if last else None))
            tail.append(piece['quote'])
        if '\n'.join(tail) != data['tail_quote']:
            raise ValueError('The continuation quote does not match its source')
    return dict(resource=resource,book=book,chapter=chapter,start=start,end=end,source_hash=c['hash'],quote=quote,
                start_offset=begin,end_offset=finish,
                context_before=utf16_slice(selected[0]['text'],0,begin)[-32:],
                context_after=utf16_slice(selected[-1]['text'],finish)[:32])


def insert_dict(db, table, values):
    # Table names and keys are internal constants, never request-controlled SQL.
    db.execute(f"INSERT INTO {table} ({','.join(values)}) VALUES ({','.join('?' for _ in values)})",tuple(values.values()))


def matching_mark(db, anchor):
    keys=['resource','book','chapter','start','end','source_hash','start_offset','end_offset']
    return db.execute('SELECT * FROM marks WHERE '+' AND '.join(k+'=?' for k in keys),
                      [anchor[k] for k in keys]).fetchone()


class Conflict(ValueError):
    pass


def save_note(db, data):
    body = data.get('body','').strip()
    if not body or len(body)>100000:
        raise ValueError('Write a note between 1 and 100,000 characters')
    check_references(db, body)
    with db:
        # Lock before checking the base revision, including across concurrent browser tabs.
        db.execute('BEGIN IMMEDIATE')
        stamp, revision = now(), str(uuid.uuid4())
        draft = None
        if data.get('draft_id'):
            # Accepting a draft: the saved revision records which draft it came from.
            draft = db.execute("SELECT * FROM drafts WHERE id=? AND status='pending'",(data['draft_id'],)).fetchone()
            if not draft:
                raise ValueError('This draft was already accepted or dismissed')
            if (draft['kind']=='note-edit') != bool(data.get('id')) or (data.get('id') and draft['note_id']!=data['id']):
                raise ValueError('This draft belongs to a different note')
        if data.get('id'):
            note = db.execute('SELECT * FROM notes WHERE id=? AND deleted_at IS NULL',(data['id'],)).fetchone()
            if not note:
                raise ValueError('Note not found. If it is in Trash, restore it first.')
            if note['revision'] != data.get('base_revision'):
                raise Conflict('This note changed in another window. Your draft is still here; reopen the saved note before replacing it.')
            note_id, parent = note['id'], note['revision']
        else:
            anchor = validate_anchor(db,data)
            if draft and any(draft[k]!=anchor[k] for k in ANCHOR_KEYS):
                raise ValueError('The note selection does not match this draft')
            note_id, parent = str(uuid.uuid4()), None
            linked_id = data.get('highlight_id')
            if linked_id:
                mark=db.execute('SELECT * FROM marks WHERE id=?',(linked_id,)).fetchone()
                if mark and any(mark[k] != anchor[k] for k in ANCHOR_KEYS):
                    raise ValueError('The note selection does not match this highlight')
                if not mark:
                    linked_id=None
            insert_dict(db,'notes',dict(id=note_id,**anchor,revision=revision,created_at=stamp,
                                       deleted_at=None,highlight_id=linked_id))
            # A new note can be filed and tagged in the same transaction as its first revision.
            filing={'add_tags':data.get('tags') or []}
            if data.get('notebook_id'):
                filing['notebook_id']=data['notebook_id']
            apply_organization(db,[('note',note_id)],filing)
        db.execute('INSERT INTO revisions(id,note_id,parent,body,created_at,draft_id) VALUES(?,?,?,?,?,?)',
                   (revision,note_id,parent,body,stamp,draft['id'] if draft else None))
        db.execute('UPDATE notes SET revision=? WHERE id=?',(revision,note_id))
        if draft:
            db.execute("UPDATE drafts SET status='accepted',decided_at=?,result_note_id=?,result_revision=?,edited=? WHERE id=?",
                       (stamp,note_id,revision,int(body!=draft['body'].strip()),draft['id']))
    return dict(id=note_id,revision=revision)


def highlight(db,data):
    color = data.get('color')
    style = data.get('style','fill')
    if color is not None and color not in COLORS:
        raise ValueError('Unknown highlight color')
    if style not in STYLES:
        raise ValueError('Unknown highlight style')
    with db:
        db.execute('BEGIN IMMEDIATE')
        anchor = validate_anchor(db,data)
        existing = db.execute('SELECT * FROM marks WHERE id=?',(data['id'],)).fetchone() if data.get('id') else (None if data.get('additive') else matching_mark(db,anchor))
        if data.get('id') and not existing:
            raise ValueError('This highlight was removed. Select the text again.')
        if existing and any(existing[k] != anchor[k] for k in ANCHOR_KEYS):
            raise ValueError('The selection does not match this highlight')
        before=[dict(existing)] if existing else []
        if color is None:
            action=record_highlight_action(db,before,[]) if existing else None
            if existing:
                db.execute('UPDATE notes SET highlight_id=NULL WHERE highlight_id=?',(existing['id'],))
                db.execute('DELETE FROM marks WHERE id=?',(existing['id'],))
            return {'saved':True,'removed_id':existing['id'] if existing else None,'action_id':action}
        preset=None
        if data.get('preset_id'):
            preset=db.execute('SELECT * FROM style_presets WHERE id=?',(data['preset_id'],)).fetchone()
            if not preset:
                raise ValueError('Saved style no longer exists. Choose another style.')
            color,style=preset['color'],preset['style']
        stamp = now()
        mark_id=existing['id'] if existing else str(uuid.uuid4())
        after=dict(id=mark_id,**anchor,color=color,style=style,
                   created_at=existing['created_at'] if existing else stamp,updated_at=stamp,
                   preset_id=preset['id'] if preset else None,preset_name=preset['name'] if preset else '',
                   preset_palette=preset['palette'] if preset else '')
        action=record_highlight_action(db,before,[after])
        if existing: db.execute('DELETE FROM marks WHERE id=?',(mark_id,))
        insert_dict(db,'marks',after)
        if not existing and data.get('notebook_id'):
            # Restyling never refiles a mark; only a new mark goes into the reader's filing notebook.
            apply_organization(db,[('highlight',mark_id)],{'notebook_id':data['notebook_id']})
        return {'saved':True,'id':mark_id,'action_id':action}


EXISTING_ITEM = "((a.item_type='note' AND a.item_id IN (SELECT id FROM notes)) OR (a.item_type='highlight' AND a.item_id IN (SELECT id FROM marks)))"


def export_study(db):
    # Removed notebooks/tags are exported too, so they stay restorable after a round trip.
    # Filing kept only for undo of a removed mark is not study content and stays out.
    return dict(schema_version=ARCHIVE_VERSION,exported_at=now(),resources=rows(db,'SELECT id,title,edition FROM resources'),
                notes=rows(db,'SELECT * FROM notes'),revisions=rows(db,'SELECT * FROM revisions'),
                highlights=rows(db,'SELECT * FROM marks'),style_presets=rows(db,'SELECT * FROM style_presets'),
                notebooks=rows(db,'SELECT * FROM notebooks ORDER BY created_at,id'),
                tags=rows(db,'SELECT * FROM tags ORDER BY created_at,id'),
                notebook_items=rows(db,f'SELECT a.* FROM item_notebooks a WHERE {EXISTING_ITEM} ORDER BY item_type,item_id'),
                tag_items=rows(db,f'SELECT a.* FROM item_tags a WHERE {EXISTING_ITEM} ORDER BY item_type,item_id,tag_id'),
                bookmarks=rows(db,'SELECT * FROM bookmarks ORDER BY created_at,id'),
                drafts=rows(db,'SELECT * FROM drafts ORDER BY created_at,id'),
                saved_filters=rows(db,'SELECT * FROM saved_filters ORDER BY created_at,id'),
                drawings=referenced_drawings(db),
                review_items=rows(db,'SELECT * FROM review_items ORDER BY item_type,item_id'),
                reading_log=rows(db,'SELECT * FROM reading_log ORDER BY read_on,created_at,id'),
                reading_plans=rows(db,'SELECT * FROM reading_plans ORDER BY created_at,id'),
                memory_verses=rows(db,'SELECT * FROM memory_verses ORDER BY created_at,id'),
                passage_links=rows(db,'SELECT * FROM passage_links ORDER BY created_at,id'),
                topic_studies_version=1,
                topic_studies=rows(db,'SELECT * FROM topic_studies ORDER BY created_at,id'),
                topic_study_items=rows(db,'SELECT * FROM topic_study_items ORDER BY study_id,position'))


def referenced_drawings(db):
    # Drawings any revision or draft refers to; one inserted and never saved in a note is not study content.
    wanted = set()
    for (body,) in db.execute('SELECT body FROM revisions UNION ALL SELECT body FROM drafts'):
        wanted.update(references(body))
    return sorted((dict(r) for r in db.execute('SELECT * FROM drawings') if r['id'] in wanted),
                  key=lambda r: (r['created_at'], r['id']))


def restore_organization(db,data):
    for table,label,limit in [('notebooks','Notebook',80),('tags','Tag',40)]:
        for row in data.get(table,[]):
            if clean_name(row['name'],limit,label)!=row['name']:
                raise ValueError(f'Invalid {label.lower()} name in archive')
            if row['deleted_at'] is None:
                check_name_free(db,table,label,row['name'])
            description=row.get('description','')
            if not isinstance(description,str) or len(description)>10000:
                raise ValueError(f'Invalid {label.lower()} introduction in archive')
            insert_dict(db,table,{**{k:row[k] for k in ['id','name','created_at','updated_at','deleted_at']},'description':description})
    for key,table,column,container in [('notebook_items','item_notebooks','notebook_id','notebooks'),('tag_items','item_tags','tag_id','tags')]:
        for row in data.get(key,[]):
            if row['item_type'] not in ITEM_TABLES or not db.execute(f"SELECT 1 FROM {ITEM_TABLES[row['item_type']]} WHERE id=?",(row['item_id'],)).fetchone():
                raise ValueError('Archive files a missing note or highlight')
            if not db.execute(f'SELECT 1 FROM {container} WHERE id=?',(row[column],)).fetchone():
                raise ValueError('Archive files an item in a missing notebook or tag')
            insert_dict(db,table,{k:row[k] for k in ['item_type','item_id',column,'assigned_at']})
    for row in data.get('bookmarks',[]):
        if not isinstance(row['label'],str) or len(row['label'])>80:
            raise ValueError('Invalid bookmark label in archive')
        insert_dict(db,'bookmarks',{**check_passage(db,row),'id':row['id'],'label':row['label'],
                                    'created_at':row['created_at'],'updated_at':row['updated_at']})


DRAFT_KEYS = ['id','kind','status','note_id','base_revision','resource','book','chapter','start','end','source_hash',
              'quote','start_offset','end_offset','context_before','context_after','highlight_id','body','notebook_id',
              'tags_json','author','model','request','sources_json','created_at','decided_at','result_note_id',
              'result_revision','edited']


def restore_drafts(db,data):
    for d in data.get('drafts',[]):
        if d['kind']=='new-note':
            anchor=validate_anchor(db,d)  # the draft's words must still match the source exactly
            if any(anchor[k]!=d[k] for k in ANCHOR_KEYS):
                raise ValueError('Archive draft does not match the source text')
        elif d['kind']!='note-edit' or not db.execute('SELECT 1 FROM notes WHERE id=?',(d['note_id'],)).fetchone():
            raise ValueError('Archive draft refers to a missing note')
        if d['result_note_id'] and not db.execute('SELECT 1 FROM notes WHERE id=?',(d['result_note_id'],)).fetchone():
            raise ValueError('Archive draft refers to a missing note')
        insert_dict(db,'drafts',{k:d[k] for k in DRAFT_KEYS})


def check_passage(db,data):
    """Validate a bookmark/recent location: a chapter, optionally narrowed to whole verses."""
    resource,book,chapter=data.get('resource') or 'NASB95',data.get('book'),data.get('chapter')
    if not isinstance(book,str) or type(chapter) is not int:
        raise ValueError('Choose a book and chapter')
    last=db.execute('SELECT MAX(verse) FROM verses WHERE resource=? AND book=? AND chapter=?',(resource,book,chapter)).fetchone()[0]
    if last is None:
        raise ValueError('Chapter not found')
    start,end=data.get('start'),data.get('end')
    if start is None:
        if end is not None:
            raise ValueError('Choose a starting verse')
    else:
        end=start if end is None else end
        if type(start) is not int or type(end) is not int or not 1<=start<=end<=last:
            raise ValueError(f'{book} {chapter} has verses 1–{last}')
    return dict(resource=resource,book=book,chapter=chapter,start=start,end=end)


def restore_study(db,data):
    version=data.get('schema_version')
    if version not in (1,2,3,4,5,6,7,8):
        raise ValueError('Unsupported archive version')
    if any(db.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0] for t in ['notes','marks','style_presets','notebooks','tags','bookmarks','drafts','saved_filters','drawings',
                                                                          'review_items','reading_log','reading_plans','memory_verses','passage_links',
                                                                          'topic_studies']):
        raise ValueError('Restore requires an empty study store; existing work is never overwritten')
    with db:
        for d in data.get('drawings',[]):
            if json.dumps(check_drawing(json.loads(d['data'])),separators=(',',':'))!=d['data']:
                raise ValueError('Invalid drawing in archive')
            insert_dict(db,'drawings',{k:d[k] for k in ['id','data','created_at']})
        for preset in data.get('style_presets',[]):
            if preset['color'] not in COLORS or preset['style'] not in STYLES:
                raise ValueError('Unknown saved style')
            if not 1<=len(preset['name'])<=60 or not 1<=len(preset['palette'])<=60:
                raise ValueError('Invalid saved style name')
            insert_dict(db,'style_presets',{k:preset[k] for k in ['id','name','palette','color','style','created_at','updated_at']})
        for h in data['highlights']:
            anchor=validate_anchor(db,{**h,'start':h['verse'],'end':h['verse']} if version==1 else h)
            style=h.get('style','fill')
            if h['color'] not in COLORS or style not in STYLES:
                raise ValueError('Unknown highlight color or style')
            insert_dict(db,'marks',dict(id=h.get('id',str(uuid.uuid4())),**anchor,color=h['color'],style=style,
                                       created_at=h.get('created_at',h['updated_at']),updated_at=h['updated_at'],
                                       preset_id=h.get('preset_id'),preset_name=h.get('preset_name',''),preset_palette=h.get('preset_palette','')))
        for n in data['notes']:
            anchor=validate_anchor(db,n)
            linked_id=n.get('highlight_id')
            if linked_id:
                mark=db.execute('SELECT * FROM marks WHERE id=?',(linked_id,)).fetchone()
                if not mark or any(mark[k]!=anchor[k] for k in ANCHOR_KEYS):
                    raise ValueError('Archive note links to a different or missing highlight')
            insert_dict(db,'notes',dict(id=n['id'],**anchor,revision=n['revision'],created_at=n['created_at'],
                                       deleted_at=n['deleted_at'],highlight_id=linked_id))
        for r in data['revisions']:
            db.execute('INSERT INTO revisions(id,note_id,parent,body,created_at,draft_id) VALUES(?,?,?,?,?,?)',
                       [r[k] for k in ['id','note_id','parent','body','created_at']]+[r.get('draft_id')])
        for n in data['notes']:
            if not db.execute('SELECT 1 FROM revisions WHERE id=? AND note_id=?',(n['revision'],n['id'])).fetchone():
                raise ValueError('Archive note revision missing')
        for r in data['revisions']:
            if any(not db.execute('SELECT 1 FROM drawings WHERE id=?',(i,)).fetchone() for i in references(r['body'])):
                raise ValueError('Archive note refers to a missing drawing')
        try:
            restore_organization(db,data)
            restore_drafts(db,data)
            from server.filters import check_definition  # filters imports nothing from here at load
            for f in data.get('saved_filters',[]):
                if clean_name(f['name'],60,'Filter')!=f['name']:
                    raise ValueError('Invalid saved filter name in archive')
                check_definition(db,json.loads(f['definition']))
                insert_dict(db,'saved_filters',{k:f[k] for k in ['id','name','definition','created_at','updated_at']})
            from server.daily import restore_daily  # daily imports this module
            restore_daily(db,data)
            from server.studies import restore_studies  # studies imports this module
            restore_studies(db,data)
        except sqlite3.IntegrityError as error:
            raise ValueError('Archive notebooks, tags, bookmarks, drafts or filters are inconsistent') from error


def note_markdown(n, body, notebook, tags, drafted):
    """One note as readable Markdown. `wol import-note` reads this format back (id and revision)."""
    ref = f"{n['book']} {n['chapter']}:{n['start']}" + (f"–{n['end']}" if n['end']!=n['start'] else '')
    # JSON strings and lists are valid YAML, so names with colons or quotes stay unambiguous.
    front = (f"start_offset: {n['start_offset']}\nend_offset: {n['end_offset']}\nsource_hash: {n['source_hash']}\n"
             f"id: {n['id']}\nrevision: {n['revision']}\nresource: {n['resource']}\ndeleted: {bool(n['deleted_at'])}\n"
             f"notebook: {json.dumps(notebook,ensure_ascii=False)}\ntags: {json.dumps(tags,ensure_ascii=False)}\n"
             f"drafted_by: {json.dumps(drafted,ensure_ascii=False)}\n")
    return f"---\n{front}---\n# {ref}\n\n" + "\n".join("> " + line for line in n['quote'].splitlines()) + f"\n\n{as_files(body)}\n"


def write_archive(db, directory):
    directory = Path(directory)
    directory.mkdir(parents=True,exist_ok=True)
    payload = export_study(db)
    temp = directory / 'study.json.tmp'
    temp.write_text(json.dumps(payload,ensure_ascii=False,indent=2))
    temp.replace(directory / 'study.json')
    manifest = dict(schema_version=1,resources=rows(db,'SELECT id,title,edition,source,imported_at FROM resources'),
                    chapters=rows(db,'SELECT resource,book,chapter,hash,source_path FROM chapters ORDER BY book_order,chapter'),
                    missing=rows(db,'SELECT resource,book,chapter,verse,text FROM verses WHERE missing=1'),
                    warnings=rows(db,'SELECT * FROM import_warnings'))
    temp = directory / 'sources.json.tmp'
    temp.write_text(json.dumps(manifest,ensure_ascii=False,indent=2))
    temp.replace(directory / 'sources.json')
    note_dir = directory / 'Notes'
    note_dir.mkdir(exist_ok=True)
    revisions = {r['id']:r for r in payload['revisions']}
    drafts = {d['id']:d for d in payload['drafts']}
    notebooks = {r['id']:r['name'] for r in payload['notebooks'] if not r['deleted_at']}
    tags = {r['id']:r['name'] for r in payload['tags'] if not r['deleted_at']}
    filed = {a['item_id']:notebooks.get(a['notebook_id']) for a in payload['notebook_items'] if a['item_type']=='note'}
    tagged = {}
    for a in payload['tag_items']:
        if a['item_type']=='note' and a['tag_id'] in tags:
            tagged.setdefault(a['item_id'],[]).append(tags[a['tag_id']])
    for n in payload['notes']:
        revision = revisions[n['revision']]
        draft = drafts.get(revision.get('draft_id'))
        drafted = f"{draft['author']} ({draft['model']})" + (', edited' if draft['edited'] else '') if draft else None
        text = note_markdown(n, revision['body'], filed.get(n['id']), sorted(tagged.get(n['id'],[]),key=str.casefold), drafted)
        target = note_dir / f"{n['id']}.md"
        temp = target.with_suffix('.tmp')
        temp.write_text(text)
        temp.replace(target)
    drawing_dir = directory / 'Drawings'
    drawing_dir.mkdir(exist_ok=True)
    for d in payload['drawings']:
        # Drawings never change, so an existing file is already right.
        target = drawing_dir / f"{d['id']}.svg"
        if not target.exists():
            temp = target.with_suffix('.tmp')
            temp.write_text(render_svg(json.loads(d['data'])))
            temp.replace(target)
    from server.documents import write_notebook_documents  # documents imports this module
    write_notebook_documents(db, directory / 'Notebooks')
    from server.studies import write_study_documents  # studies imports this module
    write_study_documents(db, directory / 'Topic studies')
