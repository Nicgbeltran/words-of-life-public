"""SermonIndex.net's preached sermons, for a few chosen preachers (lane content-sermonindex): each
its own sermon item in the Library, from "SermonIndex", read in the sermon reader, found by the
verses it cites and in Search › Sermons.

Reference data like Spurgeon's: `sermonindex.sqlite3` beside the study, never exported, with the
same tables as `sermons.sqlite3` (server/sermons.py) and a few more columns, so the app reads both
the same way. Built from SermonIndex's bulk index (`sermonindex.db`, which holds no sermon text) and
each chosen sermon's own plain-text file, downloaded once into `SermonIndex/`:

    python3 -m server.sermonindex "$HOME/Downloads/Words of Life data" --fetch   # the files
    python3 -m server.sermonindex "$HOME/Downloads/Words of Life data"           # the database

Only each file's CONTENT is kept: SermonIndex's summary and description are written by a machine
and left out, as are its topics. A transcript of a recording says so. A printed piece the library
already holds (the same author's book, or his vault collection) is left out, found by its words.

Permission (read at the source 2026-11-21): "All materials on SermonIndex are freely available for
personal edification…"; "we ask that the materials not be packaged, sold, or used in commercial
products"; the API page invites "take a bulk download instead of making sixty thousand requests".
Private study only: the text stays out of Git, tests and exports.
"""
import argparse
import hashlib
import json
import os
import re
import sqlite3
import sys
import time
import urllib.request
import zlib
from pathlib import Path

from server import library
from server.references import parse_reference
from server.wordstudy import BOOKS

FOLDER = 'SermonIndex'
# Bumped when the reading changes, so a database built by an older reader is built again.
PARSER = 1
NAME = 'SermonIndex'
BOOK = 'sermons:sermonindex'
LICENCE = ('SermonIndex.net: “All materials on SermonIndex are freely available for personal edification and for the '
           'work of discipleship and evangelism … we ask that the materials not be packaged, sold, or used in commercial '
           'products” (sermonindex.net/api, read 2026-11-21); private study only')
TRANSCRIBED = 'Transcribed from the recording by SermonIndex.'
DB_URL = 'https://api.sermonindex.net/downloads/sermonindex.db'
MANIFEST_URL = 'https://api.sermonindex.net/downloads/MANIFEST.json'
USER_AGENT = ('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) '
              'Version/17.0 Safari/605.1.15')
# The fixed ids sit above Spurgeon's (his are row numbers, about 1 to 3,600), so one sermon id names
# one sermon across both files (Sermons.book(of:) in the app).
FIRST_ID = 10_000_000
ID_SPAN = 2**31 - FIRST_ID

# The chosen preachers: their spelling in the library, and which of their items are preached sermons.
# `recorded`: a recording of the man himself with SermonIndex's transcript. `printed`: a printed
# sermon or address (never a devotional page of a book). `held`: the library's own copies of his
# writing, to leave out what it holds already ("book:<id>" in books.sqlite3, "vault:<collection>").
PREACHERS = {
    'william-macdonald': {'name': 'William MacDonald', 'recorded': True, 'printed': False,
                          'held': ['author:William MacDonald', 'vault:Christ Loved the Church (MacDonald)',
                                   'vault:True Discipleship (MacDonald)']},
    'harry-ironside': {'name': 'H. A. Ironside', 'recorded': True, 'printed': False, 'held': []},
    "robert-murray-m'cheyne": {'name': 'Robert Murray M‘Cheyne', 'recorded': False, 'printed': True,
                               'held': ['book:biography-of-mcheyne']},
}
# MacDonald's printed pieces there are writings, not preached sermons: those the library lacks are
# mostly pages of *One Day at a Time* (its May and June) and booklet chapters, for a books lane.
# SermonIndex's kinds that are a page of a devotional book, not a sermon.
NOT_SERMONS = {'devotional'}
# A printed piece shorter than this is a poem or a hymn (M‘Cheyne's "Jehovah Tsidekenu"), not a sermon.
MIN_PRINTED_WORDS = 500
# A recording that is someone else reading the man's book, not the man preaching.
READING = re.compile(r'^\(?audio ?book\)?', re.I)
# A notice on a sermon that keeps it out ("where that is so, it is noted on the sermon").
RESTRICTED = re.compile(r'all rights reserved|used by permission|may not be (?:reproduced|copied|stored)|'
                        r'not to be reproduced|reprinted (?:by|with) permission', re.I)

SCHEMA = '''
CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
  title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
  texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL,
  preacher TEXT NOT NULL, sid TEXT NOT NULL, source_url TEXT NOT NULL, transcript INTEGER NOT NULL);
CREATE TABLE sermon_texts(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL);
CREATE TABLE sermon_refs(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
  para INTEGER NOT NULL);
CREATE TABLE expositions(id INTEGER PRIMARY KEY, sermon INTEGER NOT NULL, para INTEGER NOT NULL, label TEXT NOT NULL);
CREATE TABLE exposition_notes(exposition INTEGER NOT NULL, book TEXT NOT NULL, chapter INTEGER NOT NULL,
  verse INTEGER NOT NULL, last INTEGER NOT NULL, para INTEGER NOT NULL, text TEXT NOT NULL);
CREATE TABLE passages(sermon INTEGER NOT NULL, first INTEGER NOT NULL, last INTEGER NOT NULL, hash TEXT NOT NULL);
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE VIRTUAL TABLE sermons_fts USING fts5(title, body, content='', tokenize='porter unicode61');
'''
INDEXES = '''
CREATE INDEX sermon_texts_at ON sermon_texts(book, start);
CREATE INDEX sermon_texts_sermon ON sermon_texts(sermon);
CREATE INDEX sermon_refs_at ON sermon_refs(book, start);
CREATE INDEX sermons_preacher ON sermons(preacher);
'''


# ---------------------------------------------------------------------------------- reading a file

def fixed_id(sid):
    """A sermon's id from SermonIndex's own, the same on every build: notes, ink, Finished and Up next
    on it are kept by it."""
    return FIRST_ID + int(hashlib.sha1(sid.encode()).hexdigest(), 16) % ID_SPAN


RULE = re.compile(r'^(?:=|-){20,}\s*$')


def read_text(raw):
    """A SermonIndex .txt file: {'title', 'by', 'content': [paragraphs], 'audio': bool, 'source'}.
    The file's summary, description, topics and references (machine-written) are not kept."""
    lines = raw.replace('\r\n', '\n').replace('\r', '\n').split('\n')
    title = by = source = None
    audio = False
    section = None
    head, content, tail = [], [], []
    for i, line in enumerate(lines):
        stripped = line.strip()
        if RULE.match(stripped):
            continue
        if stripped in ('DESCRIPTION', 'CONTENT') and i + 1 < len(lines) and RULE.match(lines[i + 1].strip()):
            section = stripped
            continue
        if section is None:
            head.append(stripped)
        elif section == 'CONTENT':
            content.append(line.rstrip())
    # The closing lines after the content: "Audio: …", "Source: …".
    while content and (not content[-1].strip() or re.match(r'^(?:Audio|Video|Source):\s', content[-1].strip())):
        last = content.pop().strip()
        if last.startswith(('Audio:', 'Video:')):
            audio = True
        elif last.startswith('Source:'):
            source = last.split(':', 1)[1].strip()
    shown = [h for h in head if h]
    if shown:
        title = shown[0]
        for h in shown[1:3]:
            if h.lower().startswith('by '):
                by = h[3:].strip()
                break
    paragraphs, current = [], []
    for line in content:
        if line.strip():
            current.append(line.strip())
        elif current:
            paragraphs.append(' '.join(current))
            current = []
    if current:
        paragraphs.append(' '.join(current))
    paragraphs = [re.sub(r'\s+', ' ', p).strip() for p in paragraphs if p.strip()]
    return {'title': title, 'by': by, 'content': paragraphs, 'audio': audio, 'source': source}


def words_of(text):
    return re.findall(r"[a-z0-9']+", text.lower().replace('’', "'"))


def shingles(words, size=8):
    return {' '.join(words[i:i + size]) for i in range(max(0, len(words) - size + 1))}


def held_share(paragraphs, held, size=8, most=None):
    """How much of a piece (or its first `most` words) the library holds already: the share of its
    runs of `size` words found in `held` (a set of such runs)."""
    words = words_of(' '.join(paragraphs))[:most] if most else words_of(' '.join(paragraphs))
    runs = shingles(words, size)
    return len(runs & held) / len(runs) if runs else 0.0


def held_runs(home, keys, size=8):
    """Every run of `size` words in the library's copies named by `keys` ("book:<id>",
    "author:<name>" for every book of his, "vault:<collection>"), from the built reference files."""
    runs = set()
    home = Path(home)
    books_db, vault_db = home / 'books.sqlite3', home / 'vault.sqlite3'
    def add(text):
        runs.update(shingles(words_of(text), size))
    if books_db.exists():
        con = sqlite3.connect(f'file:{books_db}?mode=ro', uri=True)
        try:
            for key in keys:
                if key.startswith('book:'):
                    rows = con.execute('SELECT body FROM sections WHERE book=? AND body IS NOT NULL', (key[5:],))
                elif key.startswith('author:'):
                    rows = con.execute('SELECT s.body FROM sections s JOIN books b ON b.id=s.book '
                                       'WHERE b.author=? AND s.body IS NOT NULL', (key[7:],))
                else:
                    continue
                for (body,) in rows:
                    try:
                        blocks = json.loads(zlib.decompress(body))
                    except (zlib.error, ValueError):
                        continue
                    add('\n'.join(''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in b.get('s', []))
                                  for b in blocks))
        finally:
            con.close()
    if vault_db.exists():
        con = sqlite3.connect(f'file:{vault_db}?mode=ro', uri=True)
        try:
            for key in keys:
                if key.startswith('vault:'):
                    for (plain,) in con.execute('SELECT plain FROM documents WHERE collection=?', (key[6:],)):
                        add(plain)
        finally:
            con.close()
    return runs


# ---------------------------------------------------------------------------------- references

def counts_for(folder):
    counts = library.kjv_counts(folder)
    return [(b, len(counts[b]) if counts else 150) for b in BOOKS], counts


def refs_in(text, counts, verses):
    """Every Scripture reference written in a paragraph, checked against the real verse counts
    (the books' reader, books.written_refs): (book, start, finish)."""
    from server import books
    seen, out = set(), []
    for r in books.written_refs(text, counts, verses=verses):
        if r not in seen:
            seen.add(r)
            out.append(r)
    return out


def title_passage(title, counts, verses):
    """The passage a title names ("1 John 1", "Romans 8:28-39", "The Love of God - John 3:16"), or []."""
    found = refs_in(title, counts, verses)
    if found:
        return found
    for piece in re.split(r'\s+[-–—:]\s+|,\s+', title):
        parsed = parse_reference(piece.strip(), counts)
        if parsed and 'ref' in parsed:
            ref = parsed['ref']
            chapters = (verses or {}).get(ref['book']) or []
            if verses is not None and not 1 <= ref['chapter'] <= len(chapters):
                continue
            if 'verse' in ref or not re.search(r'\d', piece):
                continue
            found.append((ref['book'], library.position(ref['chapter'], 1), library.position(ref['chapter'], 999)))
    return found


def overlaps(a, b):
    return a[0] == b[0] and a[1] <= b[2] and b[1] <= a[2]


def borne_out(index_refs, cited):
    """SermonIndex's index references that the sermon's own words cite too (overlapping one of them):
    their index is machine-made, so it is kept only where the text bears it out."""
    return [r for r in index_refs if any(overlaps(r, c) for c in cited)]


def index_refs(db, sid, verses):
    out = []
    for book_name, chapter, verse in db.execute(
            'SELECT book, chapter, verse FROM sermon_scripture WHERE sermon_id=? ORDER BY rowid', (sid,)):
        book = next((b for b in BOOKS if b.lower() == (book_name or '').lower()), None)
        if not book or not chapter:
            continue
        chapters = (verses or {}).get(book) or []
        if verses is not None and not 1 <= chapter <= len(chapters):
            continue
        if verse and verses is not None and verse > chapters[chapter - 1]:
            continue
        start = library.position(chapter, verse or 1)
        out.append((book, start, library.position(chapter, verse or 999)))
    return out


# ---------------------------------------------------------------------------------- choosing

def folder_of(folder):
    return Path(folder) / FOLDER


def index_db(folder):
    return folder_of(folder) / 'sermonindex.db'


def text_file(folder, slug, sid):
    return folder_of(folder) / 'txt' / slug / f'{sid}.txt'


def chosen(db):
    """The chosen preachers' items that have a text file, as rows (sid, slug, title, media, kind, txt_url, url)."""
    slugs = list(PREACHERS)
    marks = ','.join('?' * len(slugs))
    return db.execute(f'''SELECT id, speaker_slug, title, media_type, LOWER(COALESCE(sermon_type,'')), txt_url, url
        FROM sermon WHERE speaker_slug IN ({marks}) AND COALESCE(txt_url,'')<>'' ORDER BY speaker_slug, id''', slugs).fetchall()


def wanted(slug, media, kind):
    """Whether an item is a preached sermon this lane takes: a recording of the man (with its
    transcript), or a printed sermon that isn't a devotional book's page."""
    p = PREACHERS[slug]
    if media in ('AUDIO', 'VIDEO'):
        return p['recorded']
    return p['printed'] and kind not in NOT_SERMONS


# ---------------------------------------------------------------------------------- the database

def database(home):
    return Path(home) / 'sermonindex.sqlite3'


def installed(home):
    return database(home).exists()


def signature(folder):
    """What the database is built from: the index, the text files and this reader."""
    db = index_db(folder)
    if not db.exists():
        return None
    files = sorted((folder_of(folder) / 'txt').glob('*/*.txt'))
    h = hashlib.sha256(f'{PARSER}|{db.stat().st_size}|{len(files)}'.encode())
    for f in files:
        h.update(f'{f.parent.name}/{f.name}:{f.stat().st_size}'.encode())
    return h.hexdigest()


def stale(home, folder):
    sig = signature(folder)
    if not sig:
        return False
    if not installed(home):
        return True
    con = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    try:
        row = con.execute("SELECT value FROM meta WHERE key='signature'").fetchone()
    except sqlite3.Error:
        return True
    finally:
        con.close()
    return not row or row[0] != sig


class IdsMoved(ValueError):
    """A rebuild would drop a sermon, or give its id to another."""


def moved_ids(old, new):
    """The old database's ids that the new one drops or gives another sermon (by SermonIndex id)."""
    if not Path(old).exists():
        return []
    def ids(path):
        con = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
        try:
            return dict(con.execute('SELECT id, sid FROM sermons'))
        except sqlite3.DatabaseError:
            return {}
        finally:
            con.close()
    before, after = ids(old), ids(new)
    return sorted(i for i, s in before.items() if after.get(i) != s)


def build(home, folder, log=print, force=False):
    """Reads the chosen sermons into sermonindex.sqlite3, replacing the old file only when done."""
    started = time.time()
    source = index_db(folder)
    if not source.exists():
        raise ValueError(f'No {source}: download it first (python3 -m server.sermonindex FOLDER --fetch)')
    counts, verses = counts_for(folder)
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    si = sqlite3.connect(f'file:{source}?mode=ro', uri=True)
    held = {slug: held_runs(home, p['held']) for slug, p in PREACHERS.items()}
    tally = {'sermons': 0, 'transcripts': 0, 'refs': 0, 'without_text': 0, 'held': 0, 'not_sermons': 0,
             'restricted': 0, 'missing': 0, 'empty': 0, 'by': {}}
    left_out = []
    db = sqlite3.connect(temp)
    done = False
    used = {}
    try:
        db.executescript(SCHEMA)
        for sid, slug, title, media, kind, txt_url, url in chosen(si):
            if not wanted(slug, media, kind):
                tally['not_sermons'] += 1
                continue
            path = text_file(folder, slug, sid)
            if not path.exists():
                tally['missing'] += 1
                continue
            read = read_text(path.read_text(encoding='utf-8', errors='replace'))
            paragraphs = read['content']
            if not paragraphs:
                tally['empty'] += 1
                continue
            if RESTRICTED.search(' '.join(paragraphs)):
                tally['restricted'] += 1
                left_out.append((slug, sid, title, 'restricted'))
                continue
            recorded = media in ('AUDIO', 'VIDEO')
            if recorded and READING.match(title or ''):
                tally['not_sermons'] += 1
                left_out.append((slug, sid, title, 'a reading of a book'))
                continue
            if not recorded and sum(len(p.split()) for p in paragraphs) < MIN_PRINTED_WORDS:
                tally['not_sermons'] += 1
                left_out.append((slug, sid, title, 'a poem or hymn'))
                continue
            if not recorded and held[slug] and held_share(paragraphs, held[slug]) >= 0.6:
                tally['held'] += 1
                left_out.append((slug, sid, title, 'held'))
                continue
            sermon_id = fixed_id(sid)
            if sermon_id in used:
                raise ValueError(f'{NAME}: ids {used[sermon_id]} and {sid} both give {sermon_id}')
            used[sermon_id] = sid
            name = (title or read['title'] or '').strip()
            refs = []
            for para, text in enumerate(paragraphs):
                refs += [(*r, para) for r in refs_in(text, counts, verses)]
            cited = [r[:3] for r in refs]
            texts = title_passage(name, counts, verses)
            texts += [r for r in borne_out(index_refs(si, sid, verses), cited + texts) if r not in texts]
            blocks = [{'t': 'p', 's': [p]} for p in paragraphs]
            body = zlib.compress(json.dumps(blocks, ensure_ascii=False, separators=(',', ':')).encode(), 6)
            words = sum(len(p.split()) for p in paragraphs)
            db.execute('''INSERT INTO sermons(id,number,suffix,volume,title,preached,published,occasion,place,quote,texts,body,words,
                preacher,sid,source_url,transcript) VALUES(?,NULL,'',0,?,NULL,NULL,?,NULL,'',?,?,?,?,?,?,?)''',
                       (sermon_id, name, TRANSCRIBED if recorded else '',
                        '; '.join(library.label(*r) for r in texts), body, words, PREACHERS[slug]['name'], sid,
                        url or read['source'] or '', int(recorded)))
            db.executemany('INSERT INTO sermon_texts VALUES(?,?,?,?)', [(sermon_id, *r) for r in texts])
            db.executemany('INSERT INTO sermon_refs VALUES(?,?,?,?,?)', [(sermon_id, *r) for r in refs])
            db.execute('INSERT INTO sermons_fts(rowid,title,body) VALUES(?,?,?)', (sermon_id, name, '\n'.join(paragraphs)))
            tally['sermons'] += 1
            tally['transcripts'] += recorded
            tally['refs'] += len(refs)
            tally['without_text'] += not texts
            tally['by'][PREACHERS[slug]['name']] = tally['by'].get(PREACHERS[slug]['name'], 0) + 1
        db.executescript(INDEXES)
        db.executemany('INSERT INTO meta VALUES(?,?)', [
            ('signature', signature(folder) or ''), ('built_at', time.strftime('%Y-%m-%dT%H:%M:%S')),
            ('counts', json.dumps(tally)), ('licence', LICENCE), ('name', NAME),
            ('left_out', json.dumps(left_out, ensure_ascii=False))])
        db.execute("INSERT INTO sermons_fts(sermons_fts) VALUES('optimize')")
        db.commit()
        db.execute('VACUUM')
        done = True
    finally:
        db.close()
        si.close()
        if not done:
            temp.unlink(missing_ok=True)
    moved = moved_ids(target, temp)
    if moved and not force:
        temp.unlink(missing_ok=True)
        raise IdsMoved(f'{NAME}: not replaced: {len(moved):,} sermons of the old file would go (first: id {moved[0]}). '
                       'Notes, ink, Finished and Up next on them are kept by these ids; keep the old file, or pass --force '
                       'once you have checked nothing is kept on them.')
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    log(f"{NAME}: {tally['sermons']:,} sermons ({tally['transcripts']:,} transcripts; "
        + ', '.join(f'{k} {v:,}' for k, v in sorted(tally['by'].items())) + f"), {tally['refs']:,} references, "
        f"{tally['without_text']:,} without a passage; left out: {tally['held']} held already, {tally['not_sermons']} not "
        f"sermons, {tally['restricted']} restricted, {tally['missing']} not downloaded; "
        f"{target.stat().st_size / 1e6:.1f} MB in {time.time() - started:.0f} s")
    return tally


def refresh(home, folder, log=print, force=False):
    """Builds the database when it's missing or older than the downloads; False when nothing to do."""
    if force or stale(home, folder):
        build(home, folder, log)
        return True
    return False


# ---------------------------------------------------------------------------------- reading it (wol, MCP)

def connect(home):
    con = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    con.row_factory = sqlite3.Row
    return con


def is_ours(sermon_id):
    return int(sermon_id) >= FIRST_ID


def sermon(home, sermon_id):
    """One sermon to read: its card and paragraphs, or None."""
    if not installed(home):
        return None
    con = connect(home)
    try:
        row = con.execute('SELECT * FROM sermons WHERE id=?', (int(sermon_id),)).fetchone()
        if not row:
            return None
        blocks = json.loads(zlib.decompress(row['body']))
        return {'id': row['id'], 'title': row['title'], 'preacher': row['preacher'], 'texts': row['texts'],
                'words': row['words'], 'transcript': bool(row['transcript']), 'source': NAME,
                'url': row['source_url'], 'note': row['occasion'], 'licence': LICENCE,
                'paragraphs': [''.join(s if isinstance(s, str) else '' for s in b['s']) for b in blocks]}
    finally:
        con.close()


def title_of(home, sermon_id):
    if not installed(home):
        return None
    con = connect(home)
    try:
        row = con.execute('SELECT title FROM sermons WHERE id=?', (int(sermon_id),)).fetchone()
        return row['title'] if row else None
    finally:
        con.close()


def all_sermons(home):
    """Every sermon as the Library lists it: id, title, preacher, words."""
    if not installed(home):
        return []
    con = connect(home)
    try:
        return [dict(r) for r in con.execute('SELECT id, title, preacher, words, transcript FROM sermons ORDER BY preacher, title')]
    finally:
        con.close()


# ---------------------------------------------------------------------------------- downloading

def get(url):
    req = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    with urllib.request.urlopen(req, timeout=120) as r:
        return r.read()


def fetch(folder, log=print, pause=1.2):
    """The bulk index (checked against SermonIndex's manifest) and each chosen sermon's text file,
    one request at a time; files already here are kept."""
    root = folder_of(folder)
    root.mkdir(parents=True, exist_ok=True)
    db = index_db(folder)
    if not db.exists():
        manifest = json.loads(get(MANIFEST_URL))
        want = next(f for f in manifest['files'] if f['name'] == 'sermonindex.db')
        data = get(DB_URL)
        if hashlib.sha256(data).hexdigest() != want['sha256']:
            raise ValueError('sermonindex.db does not match its SHA-256 in MANIFEST.json')
        db.write_bytes(data)
        log(f'sermonindex.db: {len(data) / 1e6:.0f} MB')
    con = sqlite3.connect(f'file:{db}?mode=ro', uri=True)
    got = 0
    try:
        for sid, slug, title, media, kind, txt_url, url in chosen(con):
            if not wanted(slug, media, kind):
                continue
            path = text_file(folder, slug, sid)
            if path.exists() and path.stat().st_size:
                continue
            path.parent.mkdir(parents=True, exist_ok=True)
            try:
                path.write_bytes(get(txt_url))
                got += 1
            except OSError as e:
                log(f'{slug} {sid}: {e}')
            time.sleep(pause)
    finally:
        con.close()
    log(f'{NAME}: {got} text files fetched')
    return got


def main(argv=None):
    parser = argparse.ArgumentParser(description="Load SermonIndex's chosen preachers' sermons into Words of Life.")
    parser.add_argument('folder', type=Path, help='the folder the downloads live in ("Words of Life data")')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--fetch', action='store_true', help='download the index and the text files first')
    parser.add_argument('--force', action='store_true', help='replace the file even if sermons would go')
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    if args.fetch:
        fetch(args.folder)
    build(home, args.folder, lambda line: print(line, flush=True), force=args.force)
    return 0


if __name__ == '__main__':
    sys.exit(main())
