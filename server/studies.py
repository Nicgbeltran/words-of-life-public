"""Topic studies: what you chose from a Topic Guide, kept as your own study. A study has a title,
the theme it began from, your introduction, and its items in your order: passages, your notes,
topics, articles, confession sections, church-father excerpts and documents from your Obsidian
vault (sermons, study notes, book chapters; kept by their path in the vault).

Each item is kept two ways: a durable locator (a passage's reference, a note's id and revision,
`isbe|ADOPTION` for an article, a confession's document and section) so it can be opened again
after the library is rebuilt, and a snapshot of what was chosen, so the study reads the same even
if the library changes. Passages always show your current NASB95 words.

Studies are in exports (an extra section of archive 8), restores and the daily iCloud copy, and
each live one is mirrored as Markdown in `Archive/Topic studies`. Removing one is recoverable.
"""
import json
import re
import uuid
from pathlib import Path

KINDS = {'passage': ('book', 'chapter', 'start', 'end'), 'note': ('note_id',), 'topic': ('key',),
         'article': ('source', 'key'), 'confession': ('creed', 'ord'), 'father': ('father', 'book', 'start', 'finish'),
         'vault': ('path',)}
MOST_ITEMS = 300
SNAPSHOT_LIMIT = 20000


def now():
    from server.store import now as stamp
    return stamp()


def clean_title(value):
    title = ' '.join(str(value or '').split())
    if not 1 <= len(title) <= 120:
        raise ValueError('Give the study a title of up to 120 characters')
    return title


def check_item(db, item):
    kind = item.get('kind')
    if kind not in KINDS:
        raise ValueError('Unknown kind of study item')
    locator, snapshot = item.get('locator'), item.get('snapshot') or {}
    if not isinstance(locator, dict) or any(locator.get(k) in (None, '') for k in KINDS[kind]):
        raise ValueError(f'A {kind} in the study is missing its reference')
    if not isinstance(snapshot, dict) or len(json.dumps(snapshot)) > SNAPSHOT_LIMIT:
        raise ValueError('A study item is too long')
    if kind == 'passage':
        ok = db.execute("""SELECT COUNT(*) FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse BETWEEN ? AND ?""",
                        (locator['book'], int(locator['chapter']), int(locator['start']), int(locator['end']))).fetchone()[0]
        if not ok or int(locator['end']) < int(locator['start']):
            raise ValueError('A passage in the study is not in your library')
        locator = {k: (int(locator[k]) if k != 'book' else locator[k]) for k in KINDS[kind]}
    if kind == 'note':
        note = db.execute('SELECT revision FROM notes WHERE id=?', (locator['note_id'],)).fetchone()
        if not note:
            raise ValueError('A note in the study no longer exists')
        locator = {'note_id': locator['note_id'], 'revision': locator.get('revision') or note['revision']}
    return kind, json.dumps(locator, ensure_ascii=False, sort_keys=True), json.dumps(snapshot, ensure_ascii=False)


def write_items(db, study_id, items, stamp):
    if not isinstance(items, list) or len(items) > MOST_ITEMS:
        raise ValueError(f'A study holds up to {MOST_ITEMS} items')
    added = {r['locator']: r['added_at'] for r in db.execute('SELECT locator,added_at FROM topic_study_items WHERE study_id=?', (study_id,))}
    rows, seen = [], set()
    for item in items:
        kind, locator, snapshot = check_item(db, item)
        if (kind, locator) in seen:
            continue
        seen.add((kind, locator))
        rows.append((study_id, len(rows), kind, locator, snapshot, added.get(locator, stamp)))
    db.execute('DELETE FROM topic_study_items WHERE study_id=?', (study_id,))
    db.executemany('INSERT INTO topic_study_items VALUES(?,?,?,?,?,?)', rows)
    return len(rows)


def create(db, data):
    """A new study from a Topic Guide: {title, query, introduction, items: [{kind, locator, snapshot}]}."""
    title = clean_title(data.get('title') or data.get('query'))
    query = ' '.join(str(data.get('query') or title).split())[:200]
    introduction = str(data.get('introduction') or '').strip()
    if len(introduction) > 20000:
        raise ValueError('The introduction is too long')
    ident, stamp = str(uuid.uuid4()), now()
    with db:
        db.execute('BEGIN IMMEDIATE')
        db.execute('INSERT INTO topic_studies VALUES(?,?,?,?,?,?,NULL)', (ident, title, query, introduction, stamp, stamp))
        count = write_items(db, ident, data.get('items') or [], stamp)
    return {'id': ident, 'items': count}


def update(db, data):
    """Rename, rewrite the introduction, or replace the items (in their new order)."""
    study = db.execute('SELECT * FROM topic_studies WHERE id=? AND deleted_at IS NULL', (data.get('id'),)).fetchone()
    if not study:
        raise ValueError('That study is not found (it may be removed)')
    stamp = now()
    with db:
        db.execute('BEGIN IMMEDIATE')
        if 'title' in data:
            db.execute('UPDATE topic_studies SET title=? WHERE id=?', (clean_title(data['title']), study['id']))
        if 'introduction' in data:
            text = str(data['introduction'] or '').strip()
            if len(text) > 20000:
                raise ValueError('The introduction is too long')
            db.execute('UPDATE topic_studies SET introduction=? WHERE id=?', (text, study['id']))
        if 'items' in data:
            write_items(db, study['id'], data['items'], stamp)
        db.execute('UPDATE topic_studies SET updated_at=? WHERE id=?', (stamp, study['id']))
    return {'id': study['id'], 'updated_at': stamp}


def set_removed(db, data, removed):
    study = db.execute('SELECT * FROM topic_studies WHERE id=?', (data.get('id'),)).fetchone()
    if not study:
        raise ValueError('That study is not found')
    with db:
        db.execute('UPDATE topic_studies SET deleted_at=?,updated_at=? WHERE id=?',
                   (now() if removed else None, now(), study['id']))
    return {'id': study['id'], 'removed': removed}


def remove(db, data):
    return set_removed(db, data, True)


def restore(db, data):
    return set_removed(db, data, False)


def listing(db):
    found = [dict(r) for r in db.execute('''SELECT s.id,s.title,s.query,s.created_at,s.updated_at,s.deleted_at,
        (SELECT COUNT(*) FROM topic_study_items i WHERE i.study_id=s.id) AS items FROM topic_studies s ORDER BY s.updated_at DESC''')]
    return {'studies': [s for s in found if not s['deleted_at']], 'removed': [s for s in found if s['deleted_at']]}


def replaced_key(lib, source, key):
    """An article's id from a key saved while its source was read in the wrong encoding (lane Data
    honest: "LORD\ufffdS SUPPER" for "LORD’S SUPPER"): U+FFFD stands for any one letter, at the same
    length, when exactly one key agrees (the app's ReplacementMatch)."""
    if '\ufffd' not in key:
        return None
    agreeing = [i for i, k in lib.execute('SELECT id, key FROM articles WHERE source=? AND length(key)=?', (source, len(key)))
                if len(k) == len(key) and all(a == b or a == '\ufffd' for a, b in zip(key, k))]
    return agreeing[0] if len(agreeing) == 1 else None


def resolve(db, home, data):
    """A study with each item made current where it can be: passages in your NASB95 words, notes
    as they read now (and whether they changed since), library items with their ids in the
    rebuilt library for opening. Snapshots stand in for anything no longer there."""
    from server import library, vault
    study = db.execute('SELECT * FROM topic_studies WHERE id=?', (data.get('id'),)).fetchone()
    if not study:
        raise ValueError('That study is not found')
    lib = library.connect(home) if library.installed(home) else None
    shelf = vault.connect(home) if vault.installed(home) else None
    try:
        topic_ids = {key: ident for ident, key in library.topic_keys(lib).items()} if lib else {}
        items = []
        for r in db.execute('SELECT * FROM topic_study_items WHERE study_id=? ORDER BY position', (study['id'],)):
            locator, snapshot = json.loads(r['locator']), json.loads(r['snapshot'])
            item = {'position': r['position'], 'kind': r['kind'], 'locator': locator, 'snapshot': snapshot, 'added_at': r['added_at']}
            if r['kind'] == 'passage':
                start, finish = library.position(locator['chapter'], locator['start']), library.position(locator['chapter'], locator['end'])
                item['passage'] = library.passage(db, locator['book'], start, finish, most=40)
            elif r['kind'] == 'note':
                note = db.execute('''SELECT n.id,n.book,n.chapter,n.start,n.end,n.quote,n.highlight_id,n.revision,n.deleted_at,r.body
                    FROM notes n JOIN revisions r ON r.id=n.revision WHERE n.id=?''', (locator['note_id'],)).fetchone()
                if note:
                    item['note'] = {**dict(note), 'changed': note['revision'] != locator.get('revision')}
            elif lib and r['kind'] == 'topic':
                item['id'] = topic_ids.get(locator['key'])
            elif lib and r['kind'] == 'article':
                found = lib.execute('SELECT id FROM articles WHERE source=? AND key=?', (locator['source'], locator['key'])).fetchone()
                item['id'] = found[0] if found else replaced_key(lib, locator['source'], locator['key'])
            elif lib and r['kind'] == 'confession':
                found = lib.execute('SELECT ord FROM creed_items WHERE creed=? AND (label=? OR ord=?) ORDER BY label=? DESC LIMIT 1',
                                    (locator['creed'], snapshot.get('label', ''), int(locator['ord']), snapshot.get('label', ''))).fetchone()
                item['id'], item['ord'] = locator['creed'], (found[0] if found else int(locator['ord']))
            elif shelf and r['kind'] == 'vault':
                found = shelf.execute('SELECT id FROM documents WHERE path=?', (locator['path'],)).fetchone()
                item['id'] = found[0] if found else None
            items.append(item)
    finally:
        if lib:
            lib.close()
        if shelf:
            shelf.close()
    return {**dict(study), 'items': items}


def reference(item):
    loc = item['locator']
    if item['kind'] == 'passage':
        return f"{loc['book']} {loc['chapter']}:{loc['start']}" + (f"–{loc['end']}" if loc['end'] != loc['start'] else '')
    return item['snapshot'].get('label') or ''


# The native app's summary and headings of each study (lane w1-doctrine): server/native.py writes them
# beside the copy from the archive's topic_studies rows, which the web store has no columns for.
OUTLINES = 'topic_study_outlines.json'
# Where each covenant begins in the canon (book index among the 66, chapter); books where the Bible puts
# them, never dated (TopicStudies.bands in the native app).
BANDS = [('creation', 'Creation to the flood', 0, 1), ('noah', 'The covenant with Noah', 0, 6),
         ('abraham', 'The covenant with Abraham', 0, 12), ('moses', 'The covenant with Moses at Sinai', 1, 19),
         ('david', 'The covenant with David', 9, 7), ('new', 'The new covenant', 39, 1)]


def read_outline(home, study_id):
    """A study's summary and headings, as the native app keeps them ({} for the web app's own)."""
    path = Path(home) / OUTLINES
    try:
        found = json.loads(path.read_text()) if path.exists() else {}
    except (OSError, ValueError):
        found = {}
    entry = found.get(study_id) if isinstance(found, dict) else None
    return {'summary': (entry or {}).get('summary') or '', 'headings': (entry or {}).get('headings') or []}


def item_key(item):
    """The native app's `StudyItem.key`: the kind, then its identity fields."""
    loc = item.get('locator') or {}
    return item['kind'] + ':' + '|'.join(str(loc.get(f, '')) for f in KINDS.get(item['kind'], ()))


def outline(items, headings):
    """Items under no heading first, then each live heading (by position) with its items, each part in
    his order. An item two live headings name shows under the one changed last."""
    live = sorted((h for h in headings or [] if not h.get('removed_at')),
                  key=lambda h: (h.get('position') or 0, h.get('created_at') or '', h.get('id') or ''))
    owner = {}
    for h in sorted(live, key=lambda h: (h.get('updated_at') or '', h.get('id') or '')):
        for key in h.get('items') or []:
            owner[key] = h['id']
    loose = [i for i in items if item_key(i) not in owner]
    parts = [(None, loose)] if loose else []
    return parts + [(h['title'], [i for i in items if owner.get(item_key(i)) == h['id']]) for h in live]


def band(book, chapter):
    from server.wordstudy import BOOKS
    name = 'Psalms' if book == 'Psalm' else book
    if name not in BOOKS:
        return None
    place = (BOOKS.index(name), int(chapter))
    found = [b for b in BANDS if (b[2], b[3]) <= place]
    return found[-1] if found else None


def bible_order(items):
    """Passages, and notes on a passage, Genesis to Revelation under the band of the covenant each falls
    in; then what is on no one passage, in his order. A view only."""
    from server.wordstudy import BOOKS
    placed, other = [], []
    for n, item in enumerate(items):
        loc = item.get('locator') or {}
        note = item.get('note')
        where = ((loc['book'], int(loc['chapter']), int(loc['start'])) if item['kind'] == 'passage'
                 else (note['book'], int(note['chapter']), int(note['start'])) if item['kind'] == 'note' and note and not note.get('deleted_at')
                 else None)
        b = band(where[0], where[1]) if where else None
        if b:
            placed.append(((BOOKS.index('Psalms' if where[0] == 'Psalm' else where[0]), where[1], where[2], n), b, item))
        else:
            other.append(item)
    placed.sort(key=lambda p: p[0])
    bands = [(b[1], [p[2] for p in placed if p[1] == b]) for b in BANDS]
    return [x for x in bands if x[1]], other


def item_lines(item, level='##'):
    snap, kind = item['snapshot'], item['kind']
    if kind == 'passage':
        p = item.get('passage') or {}
        lines = [f"{level} {p.get('label') or reference(item)}", '',
                 ' '.join(f"<sup>{v['verse']}</sup>{v['text']}" for v in p.get('verses', [])), '']
        if snap.get('reasons'):
            lines += ['*' + '; '.join(snap['reasons']) + '*', '']
        return lines
    if kind == 'note':
        note = item.get('note')
        body = note['body'] if note and not note['deleted_at'] else snap.get('body', '')
        label = snap.get('label') or (f"{note['book']} {note['chapter']}:{note['start']}" if note else 'A note')
        return [f"{level} Your note on {label}", '', body, '']
    if kind == 'topic':
        headings = '; '.join(snap.get('headings') or [])
        return [f"{level} Topic: {snap.get('name', '')} ({snap.get('source_name', '')})", ''] + ([headings, ''] if headings else [])
    if kind == 'article':
        return [f"{level} {snap.get('title', '')} ({snap.get('source_name', '')})", '', snap.get('text') or snap.get('snippet', ''), '']
    if kind == 'confession':
        return [f"{level} {snap.get('document', '')} {snap.get('label', '')}", ''] + \
            ([f"**{snap['question']}**", ''] if snap.get('question') else []) + [snap.get('text', ''), '']
    if kind == 'father':
        return [f"{level} {snap.get('father', '')} on {snap.get('on', '')}", '', snap.get('text', ''), '',
                f"*{snap.get('title', '')}*", '']
    if kind == 'vault':
        where = ', '.join(x for x in [snap.get('collection'), snap.get('date')] if x)
        return [f"{level} {snap.get('title', '')}" + (f" ({where})" if where else ''), '', snap.get('excerpt', ''), '',
                f"*From your Obsidian vault: {item['locator']['path']}*", '']
    return []


def markdown(study, order='study'):
    """A resolved study as Markdown: his summary (written last) and introduction, then each item with its
    words and source, under his headings (`order='study'`) or Genesis to Revelation along the covenants
    (`order='bible'`, a view only)."""
    lines = [f"# {study['title']}", '', f"*A topic study on “{study['query']}”, from Words of Life.*", '']
    if study.get('summary'):
        lines += ['**Summary.** ' + study['summary'], '']
    if study['introduction']:
        lines += [study['introduction'], '']
    if order == 'bible':
        bands, other = bible_order(study['items'])
        lines += ['*In Bible order: books where the Bible puts them, not by date. The study’s own order is unchanged.*', '']
        for title, items in bands:
            lines += [f'## {title}', '']
            for item in items:
                lines += item_lines(item, '###')
        if other:
            lines += ['## Not on one passage', '']
            for item in other:
                lines += item_lines(item, '###')
    else:
        parts = outline(study['items'], study.get('headings'))
        grouped = any(title for title, _ in parts)
        for title, items in parts:
            if title:
                lines += [f'## {title}', '']
            for item in items:
                lines += item_lines(item, '###' if grouped else '##')
    lines += ['---', 'Scripture: NASB95. Library excerpts as they read when chosen; their sources are named with each.']
    return '\n'.join(lines)


def safe_filename(name):
    name = re.sub(r'[\\/:*?"<>|\x00-\x1f]', ' ', name).strip(' .')
    return ' '.join(name.split())[:100] or 'Study'


def write_study_documents(db, directory, home=None):
    """Mirror each live study as Markdown; files for removed or renamed studies go."""
    from server.store import DEFAULT_HOME
    directory = Path(directory)
    studies = [r for r in db.execute('SELECT id,title FROM topic_studies WHERE deleted_at IS NULL ORDER BY created_at,id')] \
        if db.execute("SELECT 1 FROM sqlite_master WHERE name='topic_studies'").fetchone() else []
    if not studies and not directory.exists():
        return
    directory.mkdir(parents=True, exist_ok=True)
    home = Path(home) if home else directory.parent.parent if directory.parent.name == 'Archive' else DEFAULT_HOME
    written = set()
    for s in studies:
        name = safe_filename(s['title'])
        if name.casefold() + '.md' in {w.casefold() for w in written}:
            name += f" ({s['id'][:8]})"
        target = directory / (name + '.md')
        temp = target.with_name(target.name + '.tmp')
        temp.write_text(markdown(resolve(db, home, {'id': s['id']})))
        temp.replace(target)
        written.add(target.name)
    for stale in directory.glob('*.md'):
        if stale.name not in written:
            stale.unlink()


def restore_studies(db, data):
    """Topic studies from an archive, checked like everything else restored."""
    studies = data.get('topic_studies') or []
    ids = set()
    for s in studies:
        clean_title(s['title'])
        db.execute('INSERT INTO topic_studies VALUES(?,?,?,?,?,?,?)',
                   (s['id'], s['title'], s['query'], s.get('introduction') or '', s['created_at'], s['updated_at'], s.get('deleted_at')))
        ids.add(s['id'])
    for r in data.get('topic_study_items') or []:
        if r['study_id'] not in ids or r['kind'] not in KINDS:
            raise ValueError('Archive topic study items are inconsistent')
        json.loads(r['locator'])
        json.loads(r['snapshot'])
        db.execute('INSERT INTO topic_study_items VALUES(?,?,?,?,?,?)',
                   (r['study_id'], int(r['position']), r['kind'], r['locator'], r['snapshot'], r['added_at']))
