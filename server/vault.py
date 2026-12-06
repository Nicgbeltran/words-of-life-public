"""Your Obsidian vault's Bible study layer, read into Words of Life: the sermon transcripts
(06 Media), your research notes, lessons, topic hubs, notebooks and verse notes, the reference
documents (02 Reference) and the converted books (03 Books), each with the Scripture it cites.

    python3 -m server.vault                      # read ~/40 Notes 3.0 (obsidian) into the data home
    python3 -m server.vault --vault PATH --data-home PATH

Read-only: nothing in the vault is ever written. The result, `vault.sqlite3` in the data home, is
derived data like the open library: the vault stays the original, the database is rebuilt whenever
the vault changes (at launch, from the Library drawer, or with the command above), and it is never
exported. Only the folders in COLLECTIONS are read. The vault's own top-level files, its personal
layer (200 Notes, Journals, Prayer, the life areas) and its tool folders are never opened, and a
document that looks like it holds a key or token is left out.
"""
import argparse
import hashlib
import json
import os
import posixpath
import re
import shutil
import sqlite3
import time
from pathlib import Path
from urllib.parse import unquote

from server import library, spoken
from server.references import ALIASES, parse_reference
from server.store import DEFAULT_HOME, DEFAULT_SOURCE

DEFAULT_VAULT = DEFAULT_SOURCE.parents[1]
# (folder in the vault, kind, group). Groups order what you see: your own study first, then
# sermons, then books.
COLLECTIONS = [
    ('04 Research', 'research', 'mine'),
    ('05 Lessons', 'lesson', 'mine'),
    ('07 Notebooks', 'notebook', 'mine'),
    ('90 Inbox/migrated-bible-on-topics', 'note', 'mine'),
    ('00 Index/Topics', 'topic', 'mine'),
    ('02 Reference', 'reference', 'mine'),
    ('06 Media', 'sermon', 'sermon'),
    ('03 Books', 'book', 'book'),
]
KIND_NAMES = {'research': 'Research', 'lesson': 'Lesson', 'notebook': 'Notebook', 'note': 'Verse note',
              'topic': 'Topic hub', 'reference': 'Reference', 'sermon': 'Sermon', 'book': 'Book'}
GROUPS = {'mine': 'Your study notes', 'sermon': 'Sermons', 'book': 'Books'}
IMAGES = {'.png', '.jpg', '.jpeg', '.gif', '.webp'}
# Never import a document that looks like it holds a secret.
SECRET = re.compile(r'\b(?:sk-[A-Za-z0-9_-]{20,}|pk_[A-Za-z0-9_]{20,}|ghp_[A-Za-z0-9]{30,}|gho_[A-Za-z0-9]{30,}|'
                    r'xox[abprs]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16})|-----BEGIN [A-Z ]*PRIVATE KEY-----')
MARKDOWN_IMAGE = re.compile(r'!\[[^\]]*\]\(<?([^)<>]+?)>?(?:\s+"[^"]*")?\)')
WIKILINK = re.compile(r'(!?)\[\[([^\[\]|#]+?)(?:#([^\[\]|]*))?(?:\|([^\[\]]*))?\]\]')
CHAPTER_FILE = re.compile(r'^(.*\S) (\d{1,3})$')
TIMESTAMP = re.compile(r'\[\*\*(\d+(?::\d\d){1,2})\*\*\]\([^)]*\)\s*')
AT = re.compile(r'\(at \[(\d+(?::\d\d){1,2})\]\(([^)]*)\)\)')
RECOMBINE = re.compile(r'<!-- recombine:start -->.*?<!-- recombine:end -->\s*', re.S)
COMMENT = re.compile(r'<!--.*?-->', re.S)
SCHEMA = '''
CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, grp TEXT NOT NULL,
  collection TEXT NOT NULL, title TEXT NOT NULL, author TEXT, date TEXT, url TEXT, duration TEXT,
  topics TEXT NOT NULL DEFAULT '[]', body TEXT NOT NULL, plain TEXT NOT NULL, words INTEGER NOT NULL, ord INTEGER NOT NULL,
  captions TEXT);
CREATE TABLE refs(doc INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
  label TEXT NOT NULL, at INTEGER, excerpt TEXT NOT NULL);
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE chunks(id INTEGER PRIMARY KEY, doc INTEGER NOT NULL, n INTEGER NOT NULL, at INTEGER, text TEXT NOT NULL,
  hash TEXT NOT NULL);
CREATE VIRTUAL TABLE documents_fts USING fts5(title, plain, content='documents', content_rowid='id', tokenize='porter unicode61');
CREATE TABLE daily(doc INTEGER PRIMARY KEY, collection TEXT NOT NULL, day TEXT NOT NULL, series TEXT, heading TEXT,
  reflection TEXT NOT NULL, book TEXT, passages TEXT NOT NULL);
CREATE TABLE imports(doc INTEGER PRIMARY KEY, notebook TEXT NOT NULL, body TEXT NOT NULL, passages TEXT NOT NULL,
  passage TEXT, reason TEXT);
CREATE TABLE images(path TEXT PRIMARY KEY, type TEXT NOT NULL, data BLOB NOT NULL);
'''
INDEXES = '''
CREATE INDEX documents_date ON documents(date);
CREATE INDEX documents_grp_kind ON documents(grp, kind);
CREATE INDEX refs_place ON refs(book, start, finish);
CREATE INDEX refs_doc ON refs(doc);
CREATE INDEX chunks_hash ON chunks(hash);
CREATE INDEX chunks_doc ON chunks(doc);
CREATE INDEX daily_day ON daily(day);
'''
# What the build writes. A database of an older format is rebuilt even when the vault hasn't changed.
FORMAT = '6'  # 2: the daily table (2026-10-05); 3: the imports table (2026-10-05); 4: each note's captions (2026-10-06);
#              5: the images table (2026-10-06); 6: video_id-only recording URLs (2026-10-30)
# The pictures documents embed, copied in so iPhone and iPad (which have no vault) can show them;
# past this many bytes in all, the rest stay in the vault.
IMAGE_BUDGET = 150_000_000


def database(home):
    return Path(home) / 'vault.sqlite3'


def installed(home):
    return database(home).exists()


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


# ---------------------------------------------------------------------------- reading the vault

def files(vault):
    """(path, kind, group) for every markdown file the import reads, in a stable order."""
    vault = Path(vault)
    for folder, kind, group in COLLECTIONS:
        root = vault / folder
        if not root.is_dir():
            continue
        for path in sorted(root.rglob('*.md')):
            rel = path.relative_to(vault)
            if any(part.startswith('.') for part in rel.parts):
                continue
            yield path, kind, group


def signature(vault):
    """Changes whenever a file the import reads is added, removed or edited."""
    h = hashlib.sha256()
    for path, _, _ in files(vault):
        st = path.stat()
        h.update(f'{path.relative_to(vault)}|{st.st_size}|{st.st_mtime_ns}\n'.encode())
    return h.hexdigest()


def frontmatter(text):
    """(fields, the rest) for a note opening with YAML frontmatter. Only the simple shapes the
    vault uses: `key: value`, JSON-quoted strings and `["a", "b"]` lists."""
    if not text.startswith('---\n'):
        return {}, text
    end = text.find('\n---', 4)
    if end < 0:
        return {}, text
    fields = {}
    for line in text[4:end].splitlines():
        m = re.match(r'^([A-Za-z_][\w-]*):\s*(.*)$', line)
        if not m:
            continue
        key, value = m[1], m[2].strip()
        if value.startswith(('"', '[')):
            try:
                value = json.loads(value)
            except ValueError:
                value = value.strip('"')
        fields[key] = value
    return fields, text[end + 4:].lstrip('\n')


def clean(body):
    """The note as the app shows it: no machine proposals (recombine blocks), no page markers or
    other HTML comments, no runs of empty duplicate headings."""
    body = RECOMBINE.sub('', body)
    body = COMMENT.sub('', body)
    lines, previous = [], None
    for line in body.splitlines():
        if line.startswith('#') and line == previous:
            continue
        if line.strip():
            previous = line
        lines.append(line)
    return re.sub(r'\n{3,}', '\n\n', '\n'.join(lines)).strip()


def link_text(m):
    """How a wikilink reads: its label, or its note's name ("Psalms 023#^v1" reads "Psalms 23:1")."""
    if m[4]:
        return m[4]
    name = m[2].split('/')[-1]
    chapter = CHAPTER_FILE.match(name)
    if chapter:
        name = f'{chapter[1]} {int(chapter[2])}'
        verse = re.fullmatch(r'\^v(\d+)', m[3] or '')
        if verse:
            name += f':{verse[1]}'
    return name


def plain(body):
    """Words only, for search and excerpts: links become their labels, markup goes."""
    text = TIMESTAMP.sub('', body)
    text = WIKILINK.sub(link_text, text)
    # Half a link, where a converted book broke one across paragraphs: keep its words only.
    text = re.sub(r'!?\[\[(?:[^\[\]|\n]*\|)?', '', text).replace(']]', '')
    text = re.sub(r'!\[[^\]]*\]\([^)]*\)', '', text)
    text = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', text)
    text = re.sub(r'^\s*>\s?\[![^\]]*\][-+]?\s*', '', text, flags=re.M)
    text = re.sub(r'^\s*(?:#{1,6}|>|[-*+]|\d+\.)\s+', '', text, flags=re.M)
    text = re.sub(r'[*_`~]{1,3}|==', '', text)
    return re.sub(r'[ \t]+', ' ', text).strip()


def seconds(stamp):
    total = 0
    for part in stamp.split(':'):
        total = total * 60 + int(part)
    return total


# Book names and abbreviations (three letters or more, so "is 5:30" isn't Isaiah), without a leading
# number: the pattern takes "1 " or "2 " itself and parse_reference checks the whole.
BOOK_NAMES = sorted({re.sub(r'^[123]\s?', '', n) for n in [*ALIASES, *(a for names in ALIASES.values() for a in names)]
                     if len(re.sub(r'^[123]\s?', '', n)) > 2} | {'Psalm', 'Ps', 'Song of Songs'}, key=len, reverse=True)
PLAIN_REF = re.compile(r'(?<![\w/#|])((?:[123] ?)?(?:' + '|'.join(re.escape(n) for n in BOOK_NAMES if n[0].isalpha()) +
                       r'))\.? (\d{1,3}):(\d{1,3})(?:\s?[-–—]\s?(\d{1,3})(?::(\d{1,3}))?)?(?![\d:])', re.I)


class Refs:
    """Scripture a document cites, as (book, start, finish) positions with a label, the time in a
    sermon where it comes up, and the paragraph around it."""

    def __init__(self, books, home=None):
        self.books = books  # [(name, chapters)]
        self.names = {b for b, _ in books}
        self.home = home  # the study, for NASB95's verses when hearing a sermon's captions
        self.counts = self.texts = None

    def chapter_target(self, target):
        m = CHAPTER_FILE.match(target.split('/')[-1].strip())
        if not m:
            return None
        name = 'Psalms' if m[1] == 'Psalm' else m[1]
        return (name, int(m[2])) if name in self.names else None

    def span(self, ref):
        book, c1, v1 = ref['book'], ref['chapter'], ref.get('verse')
        c2 = ref.get('endChapter', c1)
        if v1 is None:
            return book, library.position(c1, 1), library.position(c2, 999)
        v2 = ref.get('endVerse', v1 if 'endChapter' not in ref else 999)
        return book, library.position(c1, v1), library.position(c2, v2)

    def label(self, book, start, finish):
        return library.label(book, start, finish)

    def link(self, target, fragment, alias):
        """A wikilink's passage: its label when it reads as a reference of the same book, else the
        chapter file and its ^vN anchor."""
        place = self.chapter_target(target)
        if not place:
            return None
        book, chapter = place
        if alias:
            parsed = parse_reference(alias.replace('–', '-').replace('—', '-'), self.books)
            if parsed and 'ref' in parsed and parsed['ref']['book'] == book and parsed['ref']['chapter'] == chapter:
                return self.span(parsed['ref'])
        verse = re.fullmatch(r'\^v(\d+)', fragment or '')
        if verse:
            return book, library.position(chapter, int(verse[1])), library.position(chapter, int(verse[1]))
        return book, library.position(chapter, 1), library.position(chapter, 999)

    def find(self, body, kind):
        """[(book, start, finish, at seconds or None, character offset)] in order of appearance."""
        found = []
        for m in WIKILINK.finditer(body):
            span = self.link(m[2], m[3], m[4])
            if span:
                at = None
                if kind == 'sermon':
                    line_end = body.find('\n', m.end())
                    stamp = AT.search(body[m.end():line_end if line_end >= 0 else None])
                    at = seconds(stamp[1]) if stamp else None
                found.append((*span, at, m.start()))
        if kind != 'sermon':  # sermon transcripts are captions; what they say aloud is heard()
            masked = WIKILINK.sub(lambda m: ' ' * len(m[0]), body)
            masked = re.sub(r'\]\([^)]*\)', lambda m: ' ' * len(m[0]), masked)
            for m in PLAIN_REF.finditer(masked):
                parsed = parse_reference(m[0].replace('–', '-').replace('—', '-'), self.books)
                if parsed and 'ref' in parsed and 'verse' in parsed['ref']:
                    found.append((*self.span(parsed['ref']), None, m.start()))
        return found

    def heard(self, body, passage_field, title):
        """Scripture said aloud in a sermon's transcript (server/spoken.py), at the paragraph where it is said:
        [(book, start, finish, at seconds, character offset)]. Bare verse numbers count only where the verse
        is read around them. The passage the sermon is on (its `passage` field, or one its title names)
        takes the bare verse numbers inside it."""
        if self.counts is None:
            self.counts, self.texts = spoken.verse_counts(self.home), spoken.verse_texts(self.home)
        stamps = list(TIMESTAMP.finditer(body))
        segments, offsets = [], {}
        for i, m in enumerate(stamps):
            end = stamps[i + 1].start() if i + 1 < len(stamps) else len(body)
            at = seconds(m[1])
            segments.append((at, at, body[m.end():end].strip()))
            offsets.setdefault(at, m.start())
        passage = spoken.listed(passage_field or '', self.counts) or next(
            (p for m in spoken.LISTED.finditer(title) if (p := spoken.listed(m[0], self.counts))), None)
        found = []
        verses = lambda book, chapter: self.texts.get((book, chapter))
        for book, chapter, verse, at, last in spoken.references(segments, self.counts, passage, None, verses):
            first, final = (verse, last or verse) if verse else (1, 999)
            found.append((book, library.position(chapter, first), library.position(chapter, final), at, offsets[at]))
        return found


def paragraph_at(body, offset):
    """The paragraph (or list item) holding a character offset, as plain words."""
    start = body.rfind('\n\n', 0, offset)
    end = body.find('\n\n', offset)
    block = body[0 if start < 0 else start + 2:len(body) if end < 0 else end]
    lines = block.splitlines()
    if len(lines) > 1 and any(re.match(r'^\s*(?:[-*+]|\d+\.)\s', l) for l in lines):
        # A list: just the item, with the lines folded into it.
        line_start = body.rfind('\n', 0, offset) + 1
        line_end = body.find('\n', offset)
        block = body[line_start:len(body) if line_end < 0 else line_end]
    words = plain(block)
    if len(re.sub(r'[\d:–\-,; ]', '', WIKILINK.sub('', block))) < 12:
        # A bare link in a list ("Anchor verses", "Scripture referenced"): say where it is listed.
        heading = None
        for heading in re.finditer(r'^#{1,6} (.+)$', body[:offset], re.M):
            pass
        return f'{words} — listed under “{plain(heading[1])}”' if heading else words
    return words[:700]


def transcript_at(body, at):
    """A sermon's transcript paragraph spoken at `at` seconds (the one starting at or before it)."""
    best = None
    for m in TIMESTAMP.finditer(body):
        if seconds(m[1]) <= at:
            best = m
        else:
            break
    if not best:
        return ''
    end = body.find('\n\n', best.end())
    return plain(body[best.start():len(body) if end < 0 else end])[:900]


CHUNK = 1400  # characters a passage for search by meaning holds, about a minute of a sermon


def chunks_of(doc):
    """A document cut into passages for search by meaning: [(seconds or None, text)]. A sermon goes
    by its transcript paragraphs (each with the moment it starts), short ones joined to the next;
    anything else by paragraphs gathered up to about CHUNK characters, a heading starting a new one."""
    body = doc['body']
    out, current, at = [], [], None

    def close():
        nonlocal current, at
        text = ' '.join(current).strip()
        if len(text) >= 40:
            out.append((at, text[:CHUNK + 400]))
        current, at = [], None

    if doc['kind'] == 'sermon':
        stamps = list(TIMESTAMP.finditer(body))
        for i, m in enumerate(stamps):
            end = stamps[i + 1].start() if i + 1 < len(stamps) else len(body)
            words = plain(body[m.start():end])
            if at is None:
                at = seconds(m[1])
            current.append(words)
            if sum(len(c) for c in current) >= 250:
                close()
        close()
        return out
    for block in re.split(r'\n\s*\n', body):
        heading = block.lstrip().startswith('#')
        words = plain(block)
        if not words:
            continue
        if current and (heading or sum(len(c) for c in current) + len(words) > CHUNK):
            close()
        current.append(words)
    close()
    return out


def chunk_hash(title, text):
    """A passage's identity for its meaning vector: the same words keep the same vector across rebuilds."""
    return hashlib.sha1(f'{title}\n{text}'.encode()).hexdigest()[:20]


def read_document(path, vault, kind, group, refs):
    """One note as (document row, its references), or None when it is left out."""
    text = path.read_text(encoding='utf-8', errors='replace')
    if SECRET.search(text):
        return None
    fields, body = frontmatter(text)
    body = clean(body)
    if kind == 'note' and len(plain(body)) < 20:
        # A verse note whose title is the note: the verse and its reference ("…Proverbs 13 4").
        body = (f'# {path.stem}\n\n' + body).strip()
    if not body:
        return None
    rel = path.relative_to(vault).as_posix()
    parts = Path(rel).parts
    heading = re.search(r'^# (.+)$', body, re.M)
    title = str(fields.get('title') or (heading[1] if heading else path.stem)).strip()
    collection = KIND_NAMES[kind]
    author = fields.get('author') or fields.get('speaker') or None
    if kind == 'sermon':
        collection = str(fields.get('channel') or (parts[1] if len(parts) > 2 else 'Sermons'))
    elif kind == 'book':
        collection = parts[1] if len(parts) > 2 else 'Books'
        if path.name == '_About.md':
            title = f"About {title}" if not title.startswith('About') else title
    elif kind == 'notebook' and fields.get('notebook'):
        collection = str(fields['notebook'])
    topics = fields.get('topics') if isinstance(fields.get('topics'), list) else []
    date = str(fields.get('date') or '') or None
    if not date:
        stamp = re.match(r'^(\d{4}-\d{2}-\d{2})', path.stem)
        date = stamp[1] if stamp else None
    words = plain(body)
    doc = {'path': rel, 'kind': kind, 'grp': group, 'collection': collection, 'title': title,
           'author': str(author) if author else None, 'date': date, 'url': fields.get('url') or (f"https://www.youtube.com/watch?v={fields['video_id']}" if fields.get('video_id') else None),
           'duration': str(fields.get('duration') or '') or None, 'topics': json.dumps(topics),
           'body': body, 'plain': words, 'words': len(words.split()),
           # How a transcript was made (auto: YouTube's captions; manual: the channel's subtitles; whisper; cleaned).
           'captions': str(fields.get('captions') or '') or None}
    cited, seen = [], {}
    found = refs.find(body, kind)
    if kind == 'note':
        # Verse notes name their verse in the title, often as "Proverbs 13 4" or "PS 119 32".
        named = re.sub(r'\b(\d{1,3}) (\d{1,3})\b', r'\1:\2', path.stem)
        found = [(b, s0, f, None, 0) for b, s0, f, _, _ in refs.find(named, kind)] + found
    listed = len(found)
    if kind == 'sermon' and fields.get('captions') != 'whisper':
        # A YouTube transcript lists only what its ingest detected; add what the captions say aloud. (A Example Chapel
        # transcript, captioned by whisper, was listed by the same detector with the church's own passage.)
        found += refs.heard(body, fields.get('passage'), title)
    doc['heard'] = 0
    for n, (book, start, finish, at, offset) in enumerate(found):
        key = (book, start, finish)
        if key in seen:
            first = cited[seen[key]]
            if first[4] is None and at is not None:  # listed without its moment ("from title/description"): where it's read
                cited[seen[key]] = (*first[:4], at, transcript_at(body, at) or first[5])
            continue
        seen[key] = len(cited)
        doc['heard'] += n >= listed
        excerpt = transcript_at(body, at) if at is not None else ''
        cited.append((book, start, finish, refs.label(book, start, finish), at, excerpt or paragraph_at(body, offset)))
    if doc['heard']:
        cited.sort(key=lambda c: (c[4] is not None, c[4] or 0))  # in the order they come up
    return doc, cited


def bible_books(home):
    """[(book, chapters)] from the study's NASB95, or the library's book list as a fallback."""
    path = Path(home) / 'study.sqlite3'
    if path.exists():
        db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
        try:
            rows = db.execute("""SELECT book, MAX(chapter) FROM verses WHERE resource='NASB95'
                GROUP BY book ORDER BY MIN(rowid)""").fetchall()
        finally:
            db.close()
        if rows:
            return [(b, n) for b, n in rows]
    return [(b, 150) for b in library.BOOKS]


def build(home, vault=DEFAULT_VAULT, log=print):
    """Reads the vault into vault.sqlite3, replacing the old database only when done."""
    vault = Path(vault).expanduser()
    if not vault.is_dir():
        raise ValueError(f'No Obsidian vault at {vault}')
    started = time.time()
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    refs = Refs(bible_books(home), home)
    db = sqlite3.connect(temp)
    counts, skipped, heard = {}, 0, 0
    wanted = set()
    try:
        db.execute('PRAGMA page_size = 16384')
        db.executescript(SCHEMA)
        sign = signature(vault)
        for order, (path, kind, group) in enumerate(files(vault)):
            read = read_document(path, vault, kind, group, refs)
            if not read:
                skipped += 1
                continue
            doc, cited = read
            cur = db.execute('''INSERT INTO documents(path,kind,grp,collection,title,author,date,url,duration,topics,body,plain,words,ord,captions)
                VALUES(:path,:kind,:grp,:collection,:title,:author,:date,:url,:duration,:topics,:body,:plain,:words,:ord,:captions)''',
                             {**doc, 'ord': order})
            db.executemany('INSERT INTO refs VALUES(?,?,?,?,?,?,?)', [(cur.lastrowid, *c) for c in cited])
            db.executemany('INSERT INTO chunks(doc,n,at,text,hash) VALUES(?,?,?,?,?)',
                           [(cur.lastrowid, n, at, text, chunk_hash(doc['title'], text)) for n, (at, text) in enumerate(chunks_of(doc))])
            counts[kind] = counts.get(kind, 0) + 1
            heard += doc['heard']
            wanted.update(embedded_images(doc['body'], doc['path']))
        db.execute("INSERT INTO documents_fts(documents_fts) VALUES('rebuild')")
        db.execute("INSERT INTO documents_fts(documents_fts) VALUES('optimize')")
        pictures = store_images(db, vault, wanted)
        db.executemany('INSERT INTO daily VALUES(?,?,?,?,?,?,?,?)', daily_entries(db, refs))
        # Your own writing as it would come into a study (server/vault_import.py), for the Mac app.
        from server import vault_import
        db.executemany('INSERT INTO imports VALUES(?,?,?,?,?,?)', vault_import.import_rows(db, home))
        db.executescript(INDEXES)
        total_refs = db.execute('SELECT COUNT(*) FROM refs').fetchone()[0]
        db.executemany('INSERT INTO meta VALUES(?,?)', [
            ('vault', str(vault)), ('signature', sign), ('format', FORMAT), ('built_at', time.strftime('%Y-%m-%dT%H:%M:%S')),
            ('counts', json.dumps(counts)), ('refs', str(total_refs)), ('heard', str(heard)),
            ('skipped', str(skipped)), ('images', str(pictures))])
        db.execute('ANALYZE')
        db.commit()
        if shutil.disk_usage(temp.parent).free > 3 * temp.stat().st_size + 2e9:
            db.execute('VACUUM')
    finally:
        db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    log(f'Obsidian vault: {sum(counts.values()):,} documents ({", ".join(f"{n} {k}" for k, n in counts.items())}), '
        f'{total_refs:,} Scripture references ({heard:,} heard in sermon captions), {skipped} left out, in {time.time() - started:.1f} s')
    return counts


def stale(home, vault):
    """True when the vault has changed since the database was built (or it was never built)."""
    vault = Path(vault).expanduser()
    if not vault.is_dir():
        return False
    if not installed(home):
        return True
    db = connect(home)
    try:
        row = db.execute("SELECT value FROM meta WHERE key='signature'").fetchone()
        made = db.execute("SELECT value FROM meta WHERE key='format'").fetchone()
    finally:
        db.close()
    return not row or row[0] != signature(vault) or not made or made[0] != FORMAT


def refresh(home, vault, force=False, log=print):
    if force or stale(home, vault):
        build(home, vault, log)
        return {**status(home, vault), 'rebuilt': True}
    return {**status(home, vault), 'rebuilt': False}


# ---------------------------------------------------------------------------- reading it in the app

def status(home, vault=None):
    if not installed(home):
        return {'installed': False, 'vault': str(vault) if vault else None}
    db = connect(home)
    try:
        meta = dict(db.execute('SELECT key, value FROM meta').fetchall())
        collections = [dict(r) for r in db.execute('''SELECT kind, grp, collection, COUNT(*) AS n FROM documents
            GROUP BY kind, collection ORDER BY MIN(ord)''')]
    finally:
        db.close()
    from server import meaning
    progress = meaning.vault_progress(home)
    return {'installed': True, 'vault': meta.get('vault'), 'built_at': meta.get('built_at'),
            'meaning': {'indexed': progress[0], 'passages': progress[1]} if progress else None,
            'counts': json.loads(meta.get('counts', '{}')), 'refs': int(meta.get('refs', 0)), 'heard': int(meta.get('heard', 0)),
            'collections': collections, 'kinds': KIND_NAMES, 'groups': GROUPS}


def card(row, extra=None):
    out = {k: row[k] for k in ('id', 'path', 'kind', 'grp', 'collection', 'title', 'author', 'date', 'url', 'duration', 'captions')
           if k in row.keys()}
    out['topics'] = json.loads(row['topics']) if 'topics' in row.keys() else []
    return {**out, **(extra or {})}


def watch_url(url, at):
    """A link that starts at a time: YouTube's t= parameter, or a media fragment (#t=) for audio."""
    if not url or at is None:
        return url
    if 'youtube.com' in url or 'youtu.be' in url:
        return url + ('&' if '?' in url else '?') + f't={int(at)}'
    return url.split('#')[0] + f'#t={int(at)}'


def for_passage(home, data, most=40):
    """Vault documents citing the chosen verses, grouped (your notes, sermons, books), each with
    the reference it makes, where a sermon comes to it, and the paragraph around it."""
    book, chapter, start, end = library.selection(data)
    if not installed(home):
        return {'installed': False, 'groups': []}
    first, last = library.position(chapter, start), library.position(chapter, end)
    db = connect(home)
    try:
        rows = db.execute('''SELECT d.id,d.kind,d.grp,d.collection,d.title,d.author,d.date,d.url,d.duration,d.topics,
                r.label,r.at,r.excerpt,r.start,r.finish FROM refs r JOIN documents d ON d.id=r.doc
            WHERE r.book=? AND r.start<=? AND r.finish>=?
            ORDER BY (r.finish-r.start), d.ord''', (book, last, first)).fetchall()
    finally:
        db.close()
    groups, seen = {}, set()
    for r in rows:
        if r['id'] in seen:
            continue  # once per document, at its most specific reference
        seen.add(r['id'])
        groups.setdefault(r['grp'], []).append(card(r, {'label': r['label'], 'at': r['at'], 'excerpt': r['excerpt'],
                                                        'watch': watch_url(r['url'], r['at']),
                                                        'whole_chapter': r['finish'] - r['start'] >= 998}))
    out = []
    for key in GROUPS:
        items = groups.get(key, [])
        # Within a group: those on the verses themselves before whole chapters; newer sermons first.
        if key == 'sermon':
            items.sort(key=lambda d: d['date'] or '', reverse=True)
        items.sort(key=lambda d: d['whole_chapter'])
        out.append({'id': key, 'name': GROUPS[key], 'total': len(items), 'items': items[:most]})
    return {'installed': True, 'groups': out, 'total': sum(g['total'] for g in out)}


def count_for(home, data):
    if not installed(home):
        return None
    book, chapter, start, end = library.selection(data)
    db = connect(home)
    try:
        return db.execute('SELECT COUNT(DISTINCT doc) FROM refs WHERE book=? AND start<=? AND finish>=?',
                          (book, library.position(chapter, end), library.position(chapter, start))).fetchone()[0]
    finally:
        db.close()


COLUMN = {'vault-mine': ('mine', 'Your study notes (Obsidian)', 'Notes'),
          'vault-sermon': ('sermon', 'Sermons (Obsidian)', 'Sermons'),
          'vault-book': ('book', 'Books (Obsidian)', 'Books')}


def chapter_column(home, book, chapter, source=None):
    """For the commentary column: each vault group as a source with its count on the chapter,
    and, for the chosen one, its references in verse order with the passage around each."""
    if not installed(home):
        return [], None
    db = connect(home)
    try:
        lo, hi = library.position(chapter, 0), library.position(chapter, 999)
        counts = dict(db.execute('''SELECT d.grp, COUNT(*) FROM refs r JOIN documents d ON d.id=r.doc
            WHERE r.book=? AND r.start<=? AND r.finish>=? GROUP BY d.grp''', (book, hi, lo)).fetchall())
        sources = [{'id': sid, 'name': name, 'short': short, 'licence': 'From your Obsidian vault (read-only)',
                    'count': counts.get(grp, 0), 'overview': False, 'vault': True}
                   for sid, (grp, name, short) in COLUMN.items()]
        if source not in COLUMN:
            return sources, None
        grp, name, short = COLUMN[source]
        rows = db.execute('''SELECT d.id,d.kind,d.grp,d.collection,d.title,d.author,d.date,d.url,d.duration,d.topics,
                r.label,r.at,r.excerpt,r.start,r.finish FROM refs r JOIN documents d ON d.id=r.doc
            WHERE d.grp=? AND r.book=? AND r.start<=? AND r.finish>=? ORDER BY r.start, r.finish, d.ord''',
                          (grp, book, hi, lo)).fetchall()
    finally:
        db.close()
    entries = []
    for r in rows:
        (c1, v1), (c2, v2) = library.unposition(r['start']), library.unposition(r['finish'])
        verse = v1 if c1 == chapter else 1
        last = v2 if c2 == chapter else 999
        entry = {'verse': max(1, verse), 'last': max(max(1, verse), last), 'text': r['excerpt'],
                 'doc': card(r, {'label': r['label'], 'at': r['at'], 'watch': watch_url(r['url'], r['at'])})}
        if entry['verse'] <= 1 and entry['last'] >= 999:
            entry['whole'] = True  # on the chapter as a whole: listed after the verses, not followed
        entries.append(entry)
    entries.sort(key=lambda e: (e.get('whole', False), e['verse'], e['last']))
    commentary = {'id': source, 'name': name, 'short': short, 'licence': 'From your Obsidian vault (read-only)',
                  'count': len(entries), 'entries': entries, 'overview': None, 'introduction': False,
                  'sections': False, 'articles': [], 'vault': True}
    return sources, commentary


def document(study, home, data):
    """One vault document to read: its text (markdown), the passages it cites, NASB95 for the
    verses it embeds, and which of its links lead to other vault documents."""
    if not installed(home):
        raise ValueError('The Obsidian vault isn’t read in yet')
    db = connect(home)
    try:
        if data.get('id'):
            row = db.execute('SELECT * FROM documents WHERE id=?', (int(data['id']),)).fetchone()
        else:
            row = db.execute('SELECT * FROM documents WHERE path=?', (str(data.get('path') or ''),)).fetchone()
        if not row:
            raise ValueError('No such document in the vault')
        cited = [dict(r) for r in db.execute('SELECT book,start,finish,label,at FROM refs WHERE doc=? ORDER BY rowid', (row['id'],))]
        targets = {}
        by_title = {}
        for m in WIKILINK.finditer(row['body']):
            target = m[2].strip()
            if target in targets:
                continue
            hit = db.execute('SELECT id FROM documents WHERE path=? OR path=?', (target, target + '.md')).fetchone()
            if not hit:
                name = target.split('/')[-1]
                if name not in by_title:
                    found = db.execute('SELECT id FROM documents WHERE title=? COLLATE NOCASE OR path LIKE ? '
                                       'ORDER BY (title=? COLLATE NOCASE) DESC, ord LIMIT 1', (name, '%/' + name + '.md', name)).fetchone()
                    by_title[name] = found[0] if found else None
                hit = (by_title[name],) if by_title[name] else None
            targets[target] = hit[0] if hit else None
        tagged = []
        if row['kind'] == 'topic':
            tagged = [card(r) for r in db.execute('''SELECT d.* FROM documents d, json_each(d.topics) t
                WHERE t.value=? COLLATE NOCASE AND d.id<>? ORDER BY d.grp<>'mine', d.date DESC LIMIT 200''', (row['title'], row['id']))]
    finally:
        db.close()
    embeds = {}
    refs = Refs(bible_books(home))
    for m in WIKILINK.finditer(row['body']):
        if m[1] != '!':
            continue
        span = refs.link(m[2], m[3], m[4])
        if not span:
            continue
        book, start, finish = span
        (c1, v1), (c2, v2) = library.unposition(start), library.unposition(finish)
        verses = study.execute("""SELECT verse,text FROM verses WHERE resource='NASB95' AND book=? AND chapter=?
            AND verse BETWEEN ? AND ? AND missing=0 ORDER BY verse LIMIT 40""", (book, c1, v1, v2 if c1 == c2 else 999)).fetchall()
        embeds[m[0]] = {'book': book, 'chapter': c1, 'start': v1, 'end': min(v2, verses[-1][0]) if verses else v1,
                        'label': refs.label(book, start, finish), 'verses': [{'verse': v, 'text': t} for v, t in verses]}
    links = {}
    for m in WIKILINK.finditer(row['body']):
        if m[0] in links:
            continue
        span = refs.link(m[2], m[3], m[4])
        if span:
            book, start, finish = span
            (c1, v1), (_, v2) = library.unposition(start), library.unposition(finish)
            links[m[0]] = {'passage': {'book': book, 'chapter': c1, 'start': v1, 'end': v2 if v2 < 999 else None}}
        elif targets.get(m[2].strip()):
            links[m[0]] = {'doc': targets[m[2].strip()]}
        elif Path(m[2]).suffix.lower() in IMAGES:
            links[m[0]] = {'image': resolve_image(row['path'], m[2])}
    return {**card(row), 'path': row['path'], 'body': row['body'], 'words': row['words'], 'refs': cited,
            'embeds': embeds, 'links': links, 'tagged': tagged}


def resolve_image(doc_path, target):
    """An embedded image's path in the vault: as written (from the vault's root), or beside the note."""
    target = target.strip()
    return target if '/' in target else str(Path(doc_path).parent / target)


def embedded_images(body, doc_path):
    """The vault paths of the pictures a document embeds, resolved as the apps do: Obsidian's
    ![[picture.png]], and Markdown's ![](images/p001.jpeg) beside the note (the converted books')."""
    wiki = {resolve_image(doc_path, m[2]) for m in WIKILINK.finditer(body)
            if m[1] == '!' and Path(m[2].strip()).suffix.lower() in IMAGES}
    markdown = {markdown_image(doc_path, m[1]) for m in MARKDOWN_IMAGE.finditer(body)
                if '://' not in m[1] and Path(unquote(m[1])).suffix.lower() in IMAGES}
    return wiki | markdown


def markdown_image(doc_path, target):
    """A Markdown image's path in the vault: relative to the note, as Markdown has it."""
    return posixpath.normpath(posixpath.join(posixpath.dirname(doc_path), unquote(target.strip())))


def store_images(db, vault, wanted):
    """Copies the embedded pictures into the database, through `image`'s checks (the study folders
    only, nothing over 25 MB), up to IMAGE_BUDGET bytes in all. Returns how many went in."""
    stored, used = 0, 0
    for rel in sorted(wanted):
        try:
            data, kind = image(vault, rel)
        except (PermissionError, ValueError, OSError):
            continue
        if used + len(data) > IMAGE_BUDGET:
            continue
        db.execute('INSERT OR IGNORE INTO images VALUES(?,?,?)', (rel, kind, data))
        stored, used = stored + 1, used + len(data)
    return stored


def image(vault, rel):
    """(bytes, content type) of an image inside a collection folder; anything else is refused."""
    vault = Path(vault).expanduser().resolve()
    path = (vault / rel).resolve()
    allowed = [(vault / folder).resolve() for folder, _, _ in COLLECTIONS]
    if path.suffix.lower() not in IMAGES or not any(path.is_relative_to(a) for a in allowed):
        raise PermissionError('Not an image in the vault’s study folders')
    if not path.is_file() or path.stat().st_size > 25_000_000:
        raise ValueError('No such image')
    kind = {'.jpg': 'jpeg', '.jpeg': 'jpeg'}.get(path.suffix.lower(), path.suffix.lower()[1:])
    return path.read_bytes(), f'image/{kind}'


STOP = {'a', 'an', 'and', 'or', 'the', 'of', 'to', 'in', 'on', 'for', 'with', 'is', 'are', 'be', 'as', 'at', 'by', 'it',
        'my', 'our', 'his', 'her', 'their', 'your', 'from', 'that', 'this', 'what', 'how', 'when', 'about', 'into'}


def fts_query(text):
    """Every word of the search, less the small ones (“work and abiding” finds a note without “and”)."""
    words = re.findall(r"[\w'’]+", text.lower())
    kept = [w for w in words if w not in STOP] or words
    return ' '.join(f'"{w}"' for w in kept[:12])


# Below this a passage shares little more than the Bible with the query (as for notes, a little higher
# because a passage is longer and every passage here is about the Bible).
CLOSE = 0.4


def meaning_search(home, query, group=None, kind=None, most=25):
    """Vault documents whose passages are closest in meaning to the query, each with its closest
    passage (and, in a sermon, the moment it's spoken). Raises meaning.Unavailable without Ollama."""
    from server import meaning
    if not installed(home):
        return {'installed': False, 'meaning': True, 'results': [], 'total': 0}
    ranked = meaning.rank(home, query, kinds=('vault',), limit=4000 if group or kind else 800).get('vault', [])
    progress = meaning.vault_progress(home) or (0, 0)
    out = {'installed': True, 'meaning': True, 'indexed': progress[0], 'passages': progress[1], 'results': [], 'total': 0}
    scores = {}
    for score, h in ranked:
        if score >= CLOSE:
            scores.setdefault(h, score)
    if not scores:
        return out
    db = connect(home)
    try:
        best = {}
        hashes = list(scores)
        for i in range(0, len(hashes), 900):
            part = hashes[i:i + 900]
            for r in db.execute(f'''SELECT c.hash, c.at AS chunk_at, c.text AS chunk, d.* FROM chunks c JOIN documents d ON d.id=c.doc
                    WHERE c.hash IN ({','.join('?' * len(part))})''', part):
                if (group and r['grp'] != group) or (kind and r['kind'] != kind):
                    continue
                score = scores[r['hash']]
                if r['id'] not in best or score > best[r['id']][0]:
                    best[r['id']] = (score, r)
    finally:
        db.close()
    ordered = sorted(best.values(), key=lambda x: -x[0])
    out['total'] = len(ordered)
    out['results'] = [card(r, {'excerpt': r['chunk'], 'snippet': r['chunk'][:320], 'at': r['chunk_at'],
                               'watch': watch_url(r['url'], r['chunk_at']), 'score': round(score, 3)})
                      for score, r in ordered[:most]]
    return out


def search(home, data):
    """Vault documents by their words (title first), or with meaning=1 by what they're about,
    optionally of one kind or group."""
    query = ' '.join(str(data.get('q') or '').split())
    if not installed(home):
        return {'installed': False, 'results': [], 'total': 0}
    if query and str(data.get('meaning') or '') in ('1', 'true'):
        from server import meaning
        try:
            return {**meaning_search(home, query, data.get('group') or None, data.get('kind') or None), 'offset': 0}
        except meaning.Unavailable as e:
            return {**search(home, {**data, 'meaning': ''}), 'reason': str(e)}
    offset = max(0, int(data.get('offset') or 0))
    where, params = [], []
    if data.get('kind'):
        where.append('d.kind=?')
        params.append(data['kind'])
    if data.get('group'):
        where.append('d.grp=?')
        params.append(data['group'])
    if data.get('collection'):
        where.append('d.collection=?')
        params.append(data['collection'])
    db = connect(home)
    try:
        if query:
            match = fts_query(query)
            if not match:
                return {'installed': True, 'results': [], 'total': 0}
            sql = f'''FROM documents_fts f JOIN documents d ON d.id=f.rowid WHERE documents_fts MATCH ?
                {''.join(' AND ' + w for w in where)}'''
            total = db.execute('SELECT COUNT(*) ' + sql, (match, *params)).fetchone()[0]
            rows = db.execute(f'''SELECT d.*, snippet(documents_fts, 1, '[', ']', '…', 24) AS snip {sql}
                ORDER BY bm25(documents_fts, 8.0, 1.0) LIMIT 25 OFFSET ?''', (match, *params, offset)).fetchall()
        else:
            sql = 'FROM documents d' + (' WHERE ' + ' AND '.join(where) if where else '')
            total = db.execute('SELECT COUNT(*) ' + sql, params).fetchone()[0]
            rows = db.execute(f'''SELECT d.*, substr(d.plain, 1, 220) AS snip {sql}
                ORDER BY d.grp<>'mine', CASE WHEN d.kind='sermon' THEN d.date END DESC, d.ord LIMIT 25 OFFSET ?''',
                              (*params, offset)).fetchall()
    finally:
        db.close()
    return {'installed': True, 'total': total, 'offset': offset,
            'results': [card(r, {'snippet': r['snip'], 'words': r['words']}) for r in rows]}


def for_theme(home, query, most=8):
    """For the Topic Guide: your topic hub named like the theme, and the vault documents that
    speak to it most: by meaning when the vault is indexed and Ollama runs (each with its closest
    passage), then by their words; your study notes, then sermons, then books."""
    if not installed(home):
        return None
    from server import meaning
    close = {}
    try:
        for doc in meaning_search(home, query, most=60)['results']:
            if doc['kind'] != 'topic':
                close.setdefault(doc['grp'], []).append({**doc, 'why': 'meaning'})
    except meaning.Unavailable:
        pass
    match = fts_query(query)
    db = connect(home)
    try:
        hub = db.execute("SELECT * FROM documents WHERE kind='topic' AND (title=? COLLATE NOCASE OR title LIKE ?)",
                         (query, f'%{query}%')).fetchone()
        found = []
        for grp in GROUPS:
            room = most if grp == 'mine' else max(3, most // 2)
            picked = close.get(grp, [])[:room]
            if close:  # meaning found the closest: a couple by their words besides, not a page of them
                room = min(room, len(picked) + 2)
            if match and len(picked) < room:
                have = {d['id'] for d in picked}
                picked += [card(r, {'snippet': r['snip'], 'why': 'words'}) for r in db.execute(f'''SELECT d.*, snippet(documents_fts, 1, '[', ']', '…', 20) AS snip
                    FROM documents_fts f JOIN documents d ON d.id=f.rowid WHERE documents_fts MATCH ? AND d.grp=? AND d.kind<>'topic'
                    ORDER BY bm25(documents_fts, 8.0, 1.0) LIMIT ?''', (match, grp, room)) if r['id'] not in have][:room - len(picked)]
            found += picked
    finally:
        db.close()
    return {'hub': card(hub) if hub else None, 'documents': found}


# ---------------------------------------------------------------------------- daily books

MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
          'November', 'December']
DAY_TITLE = re.compile(r'^(?:' + '|'.join(MONTHS) + r') (?:[1-9]|[12]\d|3[01])$')
# A converted book's series line: "*KNOWING THE SPHERES: Marriage193*" (a footnote number glued on).
SERIES = re.compile(r"^\*([A-Z][A-Z ,'’&-]+):\s*([^*]+?)\d*\*$")
# A footnote number the conversion glued to a word or a sentence's end ("them.210 What").
FOOTNOTE = re.compile(r'(?<=[A-Za-z.?!”’)])\d{1,3}(?=[\s,;:]|$)')
# Capitals that are names, not a heading ("O LORD!" in a quoted verse).
NOT_HEADING = {'LORD', 'GOD', 'O', 'I', 'A'}


def daily_heading(text):
    """(heading, where it starts, where the reflection after it starts) for the first run of
    capitals that opens a sentence and ends one: Keller's "BUT . . . HE HEARD THEIR CRY." or
    "DO AS I DO.". None when the entry has none."""
    tokens = [(m.start(), m.end(), m[0]) for m in re.finditer(r'\S+', text)]
    for i, (start, _, word) in enumerate(tokens):
        if i and not re.search(r'[.?!”’)]$', tokens[i - 1][2]) and '\n' not in text[tokens[i - 1][1]:start]:
            continue  # not the start of a sentence
        if not re.match(r"^[“‘\"']?[A-Z]", word):
            continue
        letters, last, names = '', None, True
        for j in range(i, len(tokens)):
            w = tokens[j][2]
            core = re.sub(r'[^A-Za-z]', '', w)
            if core and not core.isupper():
                break
            letters += core
            names = names and (not core or core in NOT_HEADING)
            if re.search(r'[.?!…][”’"\']?$', w) and len(letters) >= 3 and not names:
                last = j
        if last is not None:
            end = tokens[last][1]
            return re.sub(r'\s+', ' ', text[start:end]), start, end
    return None


def daily_parts(body):
    """A dated entry of a converted devotional as (series, heading, reflection): the passage the
    book quotes (its own translation) left out, its embeds, links and footnote numbers gone.
    Some converted entries put the heading and the reflection's start inside the passage quote;
    rejoined here."""
    body = body.split('\n## Also cited', 1)[0]
    series, quote, reflection = None, [], []
    part = reflection
    for block in re.split(r'\n\s*\n', body):
        block = block.strip()
        if not block or block.startswith('# ') or re.match(r'^(?:— |!\[\[)', block):
            continue
        if block == '## Passage':
            part = quote
            continue
        if block == '## Devotional':
            part = reflection
            continue
        if block.startswith('*') and block.endswith('*') and series is None and not quote and not reflection:
            # The series line. In 88 converted entries it holds a stray sentence from elsewhere: left out.
            m = SERIES.match(block)
            series = f'{m[1].strip().title()}: {m[2].strip()}' if m else ''
            continue
        text = plain(block)
        if text.startswith('READ '):
            continue  # The Songs of Jesus: "READ Psalm 106:40–48." and the psalm in the book's translation
        part.append(FOOTNOTE.sub('', text.strip('*')))
    paragraphs = []
    for text in quote + reflection:
        if paragraphs and re.match(r'^[.,;:)\]]|^[a-z]', text):
            paragraphs[-1] += ('' if text[0] in '.,;:)]' else ' ') + text  # rejoin a sentence the conversion split
        else:
            paragraphs.append(text)
    joined = '\n\n'.join(paragraphs)
    series = series or None
    found = daily_heading(joined)
    if found:
        heading, start, end = found
        return series, heading, joined[end:].strip(), joined[:start]
    return series, None, '\n\n'.join(reflection).strip() or joined, '\n\n'.join(quote)


def verse_list(text, chapter=None):
    """"4:3–4, 20:7" or "1:1,6" as [(chapter, first, last)]; [] unless every piece reads."""
    out = []
    for piece in re.split(r'\s*,\s*', text.strip()):
        m = re.fullmatch(r'(?:(\d{1,3}):)?(\d{1,3})(?:[–-](\d{1,3}))?', piece)
        if not m:
            return []
        chapter = int(m[1]) if m[1] else chapter
        if chapter is None:
            return []
        out.append((chapter, int(m[2]), max(int(m[2]), int(m[3] or m[2]))))
    return out


# "— [[Proverbs 04#^v3|Proverbs 4:3]]": the line naming the passage a converted entry is on.
ATTRIBUTION = re.compile(r'^— (\[\[[^\]]+\]\])', re.M)


def attributed(refs, body):
    """The passage on an entry's "— [[…]]" line as (book, start, finish, the link's label), or None."""
    line = ATTRIBUTION.search(body)
    link = line and WIKILINK.match(line[1])
    span = link and refs.link(link[2], link[3], link[4])
    return (*span, link[4] or '') if span else None


def daily_passage(refs, body, lead, usual):
    """(book, [(chapter, first, last)]) for the verses a dated entry is on: the list after the
    book's quotation ("(4:3–4, 20:7)"), else its line's label ("Proverbs 1:1,6"), else that
    line's passage. Other links in the entry are passages it mentions, not the one it is on;
    `usual` is the book of the Bible most entries are on, for an entry whose line was lost."""
    listed = [p for p in (verse_list(m[1]) for m in re.finditer(r'\(([\d:,–\- ]+)\)', lead) if ':' in m[1]) if p]
    found = attributed(refs, body)
    if not found:
        return usual, listed[-1] if usual and listed else []
    book, start, finish, label = found
    label = re.sub(r'^\D*', '', label)
    if listed:
        if all(c != library.unposition(start)[0] for c, _, _ in listed[-1]):
            # The line names a passage the list doesn't include (May 20: "1 John 2:1" over "(20:3, 29:23)"):
            # the conversion took a passage the entry mentions. The list is in the book's usual book.
            return usual or book, listed[-1]
        return book, listed[-1]
    if ':' in label and verse_list(label):
        return book, verse_list(label)
    (c1, v1), (c2, v2) = library.unposition(start), library.unposition(finish)
    return book, [(c, v1 if c == c1 else 1, v2 if c == c2 else 999) for c in range(c1, c2 + 1)]


def daily_entries(db, refs, titles=None):
    """Every dated entry (or those titled `titles`) of each book with an entry for (nearly) every
    day of the year, as rows of the `daily` table: (doc, collection, day, series, heading,
    reflection, book, passages as JSON [[chapter, first, last]])."""
    dated = {}
    for collection, title in db.execute("SELECT collection, title FROM documents WHERE grp='book'"):
        if DAY_TITLE.match(title):
            dated[collection] = dated.get(collection, 0) + 1
    out = []
    for collection in [c for c, n in dated.items() if n >= 300]:
        rows = [r for r in db.execute('SELECT id, title, body FROM documents WHERE collection=? ORDER BY ord', (collection,))
                if DAY_TITLE.match(r[1])]
        counts = {}
        for r in rows:
            found = attributed(refs, r[2])
            if found:
                counts[found[0]] = counts.get(found[0], 0) + 1
        usual = max(counts, key=counts.get) if counts else None
        for ident, title, body in rows:
            if titles and title not in titles:
                continue
            series, heading, reflection, lead = daily_parts(body)
            book, pieces = daily_passage(refs, body, lead, usual)
            out.append((ident, collection, title, series, heading, reflection, book, json.dumps(pieces[:6])))
    return out


def daily_books(study, home, data):
    """Today's entry in each vault book that has one for every day of the year (Keller's The
    Songs of Jesus and God's Wisdom for Navigating Life): its heading and reflection, the passage
    it is on in NASB95, and whether that passage's chapters are marked read today. Read from the
    `daily` table the vault build fills (the native app reads it too); a database built before it
    is worked out here until the next build."""
    from server.daily import local_day
    if not installed(home):
        return {'installed': False, 'books': []}
    day = local_day(data)
    today = day.isoformat()
    titles = [f'{MONTHS[day.month - 1]} {day.day}'] + (['February 28'] if (day.month, day.day) == (2, 29) else [])
    db = connect(home)
    try:
        if db.execute("SELECT 1 FROM sqlite_master WHERE name='daily'").fetchone():
            rows = db.execute(f'''SELECT d.doc, d.collection, d.day, d.series, d.heading, d.reflection, d.book, d.passages
                FROM daily d JOIN documents o ON o.id=d.doc WHERE d.day IN ({','.join('?' * len(titles))}) ORDER BY o.ord''',
                              titles).fetchall()
        else:
            rows = daily_entries(db, Refs(bible_books(home)), titles)
        authors = dict(db.execute('SELECT id, author FROM documents WHERE id IN (%s)' % ','.join('?' * len(rows)),
                                  [r[0] for r in rows]).fetchall()) if rows else {}
    finally:
        db.close()
    best = {}
    for i, r in enumerate(rows):  # February 29 falls back to the 28th only where a book has no 29th
        if r[1] not in best or (r[2] == titles[0] and rows[best[r[1]]][2] != titles[0]):
            best[r[1]] = i
    books = []
    for ident, collection, title, series, heading, reflection, book, pieces in [rows[i] for i in sorted(best.values())]:
        passages, chapters = [], []
        for chapter, first, last in json.loads(pieces):
            verses = study.execute("""SELECT verse,text FROM verses WHERE resource='NASB95' AND book=? AND chapter=?
                AND verse BETWEEN ? AND ? AND missing=0 ORDER BY verse""", (book, chapter, max(first, 1), last)).fetchall()
            if not verses:
                continue
            passages.append({'book': book, 'chapter': chapter, 'start': verses[0][0], 'end': verses[-1][0],
                             'label': library.label(book, library.position(chapter, max(first, 1)), library.position(chapter, last)),
                             'verses': [{'verse': v, 'text': t} for v, t in verses[:60]], 'more': max(0, len(verses) - 60)})
            if chapter not in [c['chapter'] for c in chapters]:
                chapters.append({'book': book, 'chapter': chapter, 'read_today': bool(study.execute(
                    "SELECT 1 FROM reading_log WHERE resource='NASB95' AND book=? AND chapter=? AND read_on=?",
                    (book, chapter, today)).fetchone())})
        name = re.match(r'^(.*?)(?: \(([^)]*)\))?$', collection)
        books.append({'id': ident, 'collection': collection, 'book': name[1], 'author': name[2] or authors.get(ident),
                      'title': title, 'series': series, 'heading': heading, 'reflection': reflection,
                      'passages': passages, 'chapters': chapters})
    return {'installed': True, 'day': titles[0], 'books': books}


def main(argv=None):
    parser = argparse.ArgumentParser(description='Read the Obsidian vault’s Bible study layer into Words of Life (read-only).')
    parser.add_argument('--vault', type=Path, default=Path(os.environ.get('WORDS_OF_LIFE_VAULT', DEFAULT_VAULT)))
    parser.add_argument('--data-home', type=Path, default=Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME)))
    args = parser.parse_args(argv)
    build(args.data_home, args.vault)


if __name__ == '__main__':
    main()
