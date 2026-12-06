"""Search by meaning: your notes (and, once indexed, every NASB95 verse) found by what they are
about, not only the words they use ("anxious about the future" finds a note on "Do not fear").

Meanings are vectors from a local embedding model run by Ollama on this Mac (by default
qwen3-embedding:0.6b, Apache-2.0); nothing leaves the Mac. The vectors are derived data in
`meaning.sqlite3` beside the study, never exported: a note's is made again when it gets a new
revision, and the whole file can be deleted and rebuilt. Without Ollama, search by meaning says
so and everything else works as before.

    ollama pull qwen3-embedding:0.6b          # once
    python3 -m server.meaning --verses        # once, about twenty minutes: every NASB95 verse
    python3 -m server.meaning --library       # once, about fifteen minutes: topics, articles, confessions
    python3 -m server.meaning --vault         # the Obsidian vault's passages (the app also does this by itself)
    python3 -m server.meaning --sermons       # opt-in, some hours: Spurgeon's sermons (can be stopped and resumed)
"""
import argparse
import array
import contextlib
import json
import math
import os
import re
import sqlite3
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

from server.ref_lock import reference_db_lock

OLLAMA = os.environ.get('WOL_OLLAMA', 'http://127.0.0.1:11434')
MODEL = os.environ.get('WOL_EMBED_MODEL', 'qwen3-embedding:0.6b')
INSTRUCT = 'Instruct: Given a question or theme, find Bible study notes and Bible verses about it\nQuery: '
VERSE_DIM = 256  # the model's leading dimensions carry most of the meaning (Matryoshka), enough for 31,000 verses
SCHEMA = '''
CREATE TABLE IF NOT EXISTS vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB, PRIMARY KEY(kind, ident));
CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
'''
_lock = threading.Lock()
_verses = {}  # cached verse vectors per database file: (mtime, keys, vectors)


class Unavailable(Exception):
    """Ollama isn't running, or the model isn't there."""


def database(home):
    return Path(home) / 'meaning.sqlite3'


def connect(home):
    db = sqlite3.connect(database(home), timeout=30)
    db.executescript(SCHEMA)
    model = db.execute("SELECT value FROM meta WHERE key='model'").fetchone()
    if not model or model[0] != MODEL:  # another model's vectors don't compare with this one's
        db.execute('DELETE FROM vectors')
        db.execute("INSERT OR REPLACE INTO meta VALUES('model',?)", (MODEL,))
        db.commit()
    return db


@contextlib.contextmanager
def _write_db(home):
    """Open `meaning.sqlite3` for writes under its advisory producer lock."""
    with reference_db_lock(database(home), blocking=True):
        db = connect(home)
        try:
            yield db
        finally:
            db.close()


def unit(values, dim=None):
    values = values[:dim] if dim else values
    norm = math.sqrt(math.sumprod(values, values)) or 1.0
    return array.array('f', (v / norm for v in values))


_queries = {}  # the last few queries' vectors: a page asking twice (notes, then the vault) embeds once


def embed_query(query):
    """A search's vector (with the instruction the model was trained to expect), remembered briefly."""
    if query not in _queries:
        if len(_queries) > 32:
            _queries.pop(next(iter(_queries)))
        _queries[query] = embed([INSTRUCT + query])[0]
    return _queries[query]


def embed(texts, dim=None):
    """Unit vectors for the texts, from Ollama."""
    body = json.dumps({'model': MODEL, 'input': texts, 'truncate': True}).encode()
    request = urllib.request.Request(f'{OLLAMA}/api/embed', data=body, headers={'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(request, timeout=300) as response:
            vectors = json.load(response)['embeddings']
    except urllib.error.HTTPError as e:
        if e.code == 404:
            raise Unavailable(f'The {MODEL} model isn’t installed in Ollama: run `ollama pull {MODEL}`')
        raise Unavailable(f'Ollama answered {e.code}')
    except (urllib.error.URLError, OSError):
        raise Unavailable('Ollama isn’t running on this Mac (open the Ollama app, or run `ollama serve`)')
    return [unit(v, dim) for v in vectors]


DRAWING = re.compile(r'!\[[^\]]*\]\(drawing:[^)]+\)')


def note_text(row):
    body = DRAWING.sub(' ', row['body'] or '')
    body = re.sub(r'[*=_`>#]+', '', body)
    return f"{' '.join(body.split())}\n({row['book']} {row['chapter']}:{row['start']}: {row['quote'] or ''})"[:2000]


def refresh_notes(study, db):
    """Makes vectors for notes saved since last time and drops those of notes in Trash."""
    notes = study.execute('''SELECT n.id,n.revision,n.book,n.chapter,n.start,n.quote,r.body FROM notes n
        JOIN revisions r ON r.id=n.revision WHERE n.deleted_at IS NULL''').fetchall()
    have = dict(db.execute("SELECT ident,revision FROM vectors WHERE kind='note'").fetchall())
    live = {n['id'] for n in notes}
    stale = [n for n in notes if have.get(n['id']) != n['revision']]
    for i in range(0, len(stale), 16):
        batch = stale[i:i + 16]
        vectors = embed([note_text(n) for n in batch])
        db.executemany('INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)',
                       [('note', n['id'], n['revision'], v.tobytes()) for n, v in zip(batch, vectors)])
    gone = [ident for ident in have if ident not in live]
    db.executemany("DELETE FROM vectors WHERE kind='note' AND ident=?", [(g,) for g in gone])
    db.commit()
    return len(stale)


def verse_vectors(home, db):
    path = database(home)
    stamp = (path.stat().st_mtime, db.execute("SELECT COUNT(*) FROM vectors WHERE kind='verse'").fetchone()[0])
    cached = _verses.get(str(path))
    if cached and cached[0] == stamp:
        return cached[1], cached[2]
    keys, vectors = [], []
    for ident, blob in db.execute("SELECT ident,vec FROM vectors WHERE kind='verse'"):
        v = array.array('f')
        v.frombytes(blob)
        keys.append(ident)
        vectors.append(v)
    _verses[str(path)] = (stamp, keys, vectors)
    return keys, vectors


def search(study, home, data):
    """Notes (and verses, when indexed) ranked by how close their meaning is to the query."""
    query = ' '.join(str(data.get('q') or '').split())
    if not query:
        raise ValueError('Type what you are looking for')
    limit = min(50, int(data.get('limit') or 12))
    with _lock:
        with _write_db(home) as db:
            try:
                refresh_notes(study, db)
                q = embed_query(query)
            except Unavailable as e:
                return {'available': False, 'reason': str(e), 'notes': [], 'verses': []}
            notes = []
            for ident, blob in db.execute("SELECT ident,vec FROM vectors WHERE kind='note'"):
                v = array.array('f')
                v.frombytes(blob)
                notes.append((math.sumprod(q, v), ident))
            notes.sort(reverse=True)
            keys, vectors = verse_vectors(home, db)
    found = []
    for score, ident in notes[:limit]:
        n = study.execute('''SELECT n.id,n.book,n.chapter,n.start,n.end,n.quote,n.highlight_id,r.body,r.created_at AS modified_at
            FROM notes n JOIN revisions r ON r.id=n.revision WHERE n.id=?''', (ident,)).fetchone()
        if n:
            found.append({**dict(n), 'score': round(score, 3)})
    verses = []
    if vectors and data.get('verses') != '0':
        qv = unit(q, VERSE_DIM)
        top = sorted(((math.sumprod(qv, v), k) for k, v in zip(keys, vectors)), reverse=True)[:limit]
        for score, key in top:
            book, chapter, verse = key.split('|')
            text = study.execute("SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse=?",
                                 (book, int(chapter), int(verse))).fetchone()
            verses.append({'book': book, 'chapter': int(chapter), 'verse': int(verse), 'text': text[0] if text else '',
                           'score': round(score, 3)})
    return {'available': True, 'model': MODEL, 'notes': found, 'verses': verses, 'verses_indexed': len(keys)}


def forget_verses(home, verses):
    """Drops the vectors of verses whose text changed (a repaired source), so `--verses` makes
    them again. `verses` holds (book, chapter, verse)."""
    if not database(home).exists():
        return 0
    with _write_db(home) as db:
        gone = db.executemany("DELETE FROM vectors WHERE kind='verse' AND ident=?",
                              [(f'{b}|{c}|{v}',) for b, c, v in verses]).rowcount
        db.commit()
        return gone


def index_verses(study, home, log=print, batch=64):
    """Vectors for every NASB95 verse not yet indexed (about ten minutes the first time)."""
    with _write_db(home) as db:
        done = {r[0] for r in db.execute("SELECT ident FROM vectors WHERE kind='verse'")}
        todo = [(f"{r['book']}|{r['chapter']}|{r['verse']}", r['text']) for r in study.execute(
            "SELECT book,chapter,verse,text FROM verses WHERE resource='NASB95' AND missing=0 ORDER BY rowid")]
        todo = [t for t in todo if t[0] not in done]
        for i in range(0, len(todo), batch):
            part = todo[i:i + batch]
            vectors = embed([text for _, text in part], VERSE_DIM)
            db.executemany('INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)',
                           [('verse', key, '', v.tobytes()) for (key, _), v in zip(part, vectors)])
            db.commit()
            if (i // batch) % 50 == 0:
                log(f'{min(i + batch, len(todo)):,} of {len(todo):,} verses')
        return len(todo)


LIBRARY_KINDS = ('topic', 'article', 'creed')


def library_items(home):
    """(kind, ident, text) for what the open library can be searched by meaning: Nave's and
    Torrey's topics (name and headings), dictionary and theme articles (title and opening), and
    confession sections and catechism answers."""
    from server import library
    if not library.installed(home):
        return []
    db = library.connect(home)
    try:
        items = []
        keys = library.topic_keys(db)
        for t in db.execute('''SELECT t.id,t.name,GROUP_CONCAT(DISTINCT r.heading) AS headings FROM topics t
                LEFT JOIN topic_refs r ON r.topic=t.id GROUP BY t.id'''):
            headings = ' · '.join(h for h in (t['headings'] or '').split(',') if h)[:300]
            items.append(('topic', keys[t['id']], f"{t['name']}. {headings}"))
        # Keyed by source and key (`isbe|ADOPTION`), not row ids, so rebuilding the library keeps them.
        for a in db.execute('SELECT source,key,title,text FROM articles'):
            items.append(('article', f"{a['source']}|{a['key']}", f"{a['title']}. {' '.join(a['text'].split())[:500]}"))
        for c in db.execute('''SELECT i.creed,i.ord,c.title AS document,i.label,i.title,i.question,i.text FROM creed_items i
                JOIN creeds c ON c.id=i.creed'''):
            items.append(('creed', f"{c['creed']}|{c['ord']}",
                          f"{c['document']} {c['label']} {c['title'] or ''}. {c['question'] or ''} {c['text']}"[:900]))
        return items
    finally:
        db.close()


def index_library(home, log=print, batch=32):
    """Vectors for the library's topics, articles and confessions not yet indexed (about fifteen
    minutes the first time); kept at the verses' size, which is plenty for ranking them."""
    items = library_items(home)
    with _write_db(home) as db:
        done = {(k, i) for k, i in db.execute("SELECT kind,ident FROM vectors WHERE kind IN ('topic','article','creed')")}
        todo = [x for x in items if (x[0], x[1]) not in done]
        for i in range(0, len(todo), batch):
            part = todo[i:i + batch]
            vectors = embed([text for _, _, text in part], VERSE_DIM)
            db.executemany('INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)',
                           [(kind, ident, '', v.tobytes()) for (kind, ident, _), v in zip(part, vectors)])
            db.commit()
            if (i // batch) % 100 == 0:
                log(f'{min(i + batch, len(todo)):,} of {len(todo):,} library items')
        return len(todo)


def vault_items(home):
    """(hash, text) for every passage of the Obsidian vault (server/vault.py cuts them), titled."""
    from server import vault
    if not vault.installed(home):
        return []
    db = vault.connect(home)
    try:
        return [(h, f'{t}\n{x}') for h, t, x in db.execute(
            'SELECT c.hash, d.title, c.text FROM chunks c JOIN documents d ON d.id=c.doc GROUP BY c.hash ORDER BY MIN(c.id)')]
    except sqlite3.OperationalError:  # a vault database from before passages
        return []
    finally:
        db.close()


def index_vault(home, log=print, batch=32, stop=None):
    """Vectors for the vault's passages that have none yet, and none kept for passages gone from
    the vault. About forty minutes the first time (20,752 passages); after that only what changed."""
    items = vault_items(home)
    if not items:
        return 0
    wanted = {h for h, _ in items}
    with _write_db(home) as db:
        have = {r[0] for r in db.execute("SELECT ident FROM vectors WHERE kind='vault'")}
        gone = have - wanted
        if gone:
            db.executemany("DELETE FROM vectors WHERE kind='vault' AND ident=?", [(g,) for g in gone])
            db.commit()
        todo = [x for x in items if x[0] not in have]
        for i in range(0, len(todo), batch):
            if stop and stop():
                break
            part = todo[i:i + batch]
            vectors = embed([text for _, text in part], VERSE_DIM)
            db.executemany('INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)', [('vault', h, '', v.tobytes()) for (h, _), v in zip(part, vectors)])
            db.commit()
            if (i // batch) % 100 == 0:
                log(f'{min(i + batch, len(todo)):,} of {len(todo):,} vault passages')
        return len(todo)


def vault_progress(home):
    """(passages with a vector, passages) for the vault, or None before it's read in."""
    from server import vault
    if not vault.installed(home) or not database(home).exists():
        return None
    db = vault.connect(home)
    try:
        total = db.execute('SELECT COUNT(DISTINCT hash) FROM chunks').fetchone()[0]
    except sqlite3.OperationalError:
        return None
    finally:
        db.close()
    m = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True, timeout=30)
    try:
        done = m.execute("SELECT COUNT(*) FROM vectors WHERE kind='vault'").fetchone()[0]
    except sqlite3.OperationalError:
        done = 0
    finally:
        m.close()
    return min(done, total), total


_vault = {}  # cached vault vectors per database file: (stamp, idents, vectors)


def vault_vectors(home, db):
    path = database(home)
    stamp = (path.stat().st_mtime, db.execute("SELECT COUNT(*) FROM vectors WHERE kind='vault'").fetchone()[0])
    cached = _vault.get(str(path))
    if cached and cached[0] == stamp:
        return cached[1], cached[2]
    idents, vectors = [], []
    for ident, blob in db.execute("SELECT ident,vec FROM vectors WHERE kind='vault'"):
        v = array.array('f')
        v.frombytes(blob)
        idents.append(ident)
        vectors.append(v)
    _vault[str(path)] = (stamp, idents, vectors)
    return idents, vectors


def index_sermons(home, log=print, batch=32, stop=None, most=None):
    """Vectors for Spurgeon's sermon passages (server/sermons.py cuts them) that have none yet, and
    none kept for passages no longer there. Opt-in (`--sermons`): about 70,000 passages, some hours
    the first time; it can be stopped and run again, and searches use what's indexed so far.
    most stops after that many (for a trial)."""
    from server import sermons
    if not sermons.installed(home):
        return 0
    with _write_db(home) as db:
        have = {r[0] for r in db.execute("SELECT ident FROM vectors WHERE kind='sermon'")}
        wanted, done, part = set(), 0, []
        total = sermons.passage_count(home)

        def flush():
            nonlocal done
            vectors = embed([text for _, text in part], VERSE_DIM)
            db.executemany('INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)',
                           [('sermon', h, '', v.tobytes()) for (h, _), v in zip(part, vectors)])
            db.commit()
            done += len(part)
            part.clear()
            if (done // batch) % 50 == 0:
                log(f'{done:,} new sermon passages ({len(have) + done:,} of {total:,} indexed)')

        for h, text in sermons.passage_texts(home):
            wanted.add(h)
            if h in have or any(h == x for x, _ in part):
                continue
            if stop and stop():
                break
            part.append((h, text))
            if len(part) >= batch:
                flush()
            if most and done + len(part) >= most:
                break
        if part:
            flush()
        if not most and not (stop and stop()):
            gone = have - wanted
            if gone:
                db.executemany("DELETE FROM vectors WHERE kind='sermon' AND ident=?", [(g,) for g in gone])
                db.commit()
        return done


SECTION_CHARS = 2400  # what a section's vector reads: its opening and a passage from its middle


def section_items(home):
    """(ident, revision, text) for every classic book section with words of its own (books.sqlite3):
    ident `book|ord`, which rebuilding the books keeps; revision a hash of the text read, so a
    section read differently is indexed again. The text is the book's title and the titles above
    the section, then its opening and a passage from its middle (a long chapter's turn)."""
    import hashlib
    import zlib
    from server import books
    if not books.installed(home):
        return []
    db = books.connect(home)
    try:
        titles = {r['id']: r['title'] for r in db.execute('SELECT id,title FROM books')}
        heads = {r['id']: (r['parent'], r['title']) for r in db.execute('SELECT id,parent,title FROM sections')}
        items = []
        for r in db.execute('SELECT id,book,ord,body FROM sections WHERE words>=60 AND body IS NOT NULL ORDER BY book,ord'):
            path, up = [], r['id']
            while up is not None and len(path) < 6:
                parent, title = heads[up]
                path.append(title)
                up = parent
            text = ' '.join(books.plain(json.loads(zlib.decompress(r['body']))).split())
            if len(text) > SECTION_CHARS:
                half = SECTION_CHARS * 3 // 5
                middle = len(text) // 2
                text = text[:half] + ' … ' + text[middle:middle + SECTION_CHARS - half]
            digest = f"{titles.get(r['book'], '')} › {' › '.join(reversed(path))}\n{text}"
            items.append((f"{r['book']}|{r['ord']}", hashlib.sha1(digest.encode()).hexdigest()[:12], digest))
        return items
    finally:
        db.close()


def sermon_doc_items(home):
    """(ident, revision, text) for each of Spurgeon's sermons as a whole (kind 'sermondoc', ident its
    row id), read as a book section is: its title, then its opening and a passage from its middle.
    The passages' own vectors ('sermon') are for finding a moment in one; this is what one is about."""
    import hashlib
    import zlib
    from server import books, sermons
    if not sermons.installed(home):
        return []
    db = sermons.connect(home)
    try:
        items = []
        for r in db.execute('SELECT id,title,texts,body FROM sermons ORDER BY id'):
            text = ' '.join(books.plain(json.loads(zlib.decompress(r['body']))).split())
            if len(text) > SECTION_CHARS:
                half = SECTION_CHARS * 3 // 5
                middle = len(text) // 2
                text = text[:half] + ' … ' + text[middle:middle + SECTION_CHARS - half]
            digest = f"Spurgeon’s sermons › {r['title']} ({r['texts']})\n{text}"
            items.append((str(r['id']), hashlib.sha1(digest.encode()).hexdigest()[:12], digest))
        return items
    finally:
        db.close()


def index_sections(home, log=print, batch=32, stop=None, most=None, kind='section'):
    """Vectors for the classic books' sections (kind 'section'): new ones and those read
    differently; none kept for sections gone. Opt-in (`--books`): about 37,000 sections, an hour or
    two the first time; it can be stopped and run again. With kind 'sermondoc', each of Spurgeon's
    sermons as a whole (sermon_doc_items). server/topics.py places each section
    among the library's topics with them, and the Topic Guide finds sections by meaning."""
    items = section_items(home) if kind == 'section' else sermon_doc_items(home)
    if not items:
        return 0
    with _write_db(home) as db:
        have = dict(db.execute('SELECT ident,revision FROM vectors WHERE kind=?', (kind,)).fetchall())
        todo = [x for x in items if have.get(x[0]) != x[1]]
        if most:
            todo = todo[:most]
        done = 0
        for i in range(0, len(todo), batch):
            if stop and stop():
                break
            part = todo[i:i + batch]
            vectors = embed([text for _, _, text in part], VERSE_DIM)
            db.executemany('INSERT OR REPLACE INTO vectors VALUES(?,?,?,?)',
                           [(kind, ident, rev, v.tobytes()) for (ident, rev, _), v in zip(part, vectors)])
            db.commit()
            done += len(part)
            if (i // batch) % 50 == 0:
                log(f'{done:,} of {len(todo):,} {"book sections" if kind == "section" else "sermons"} indexed')
        if not most and not (stop and stop()):
            gone = set(have) - {ident for ident, _, _ in items}
            if gone:
                db.executemany('DELETE FROM vectors WHERE kind=? AND ident=?', [(kind, g) for g in gone])
                db.commit()
        return done


def sermon_progress(home):
    """(passages with a vector, passages) for Spurgeon's sermons, or None when they aren't loaded."""
    from server import sermons
    total = sermons.passage_count(home)
    if not total:
        return None
    if not database(home).exists():
        return 0, total
    m = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True, timeout=30)
    try:
        done = m.execute("SELECT COUNT(*) FROM vectors WHERE kind='sermon'").fetchone()[0]
    except sqlite3.OperationalError:
        done = 0
    finally:
        m.close()
    return min(done, total), total


_sermons = {}  # cached sermon vectors per database file: (stamp, idents, vectors)


def sermon_vectors(home, db):
    path = database(home)
    stamp = (path.stat().st_mtime, db.execute("SELECT COUNT(*) FROM vectors WHERE kind='sermon'").fetchone()[0])
    cached = _sermons.get(str(path))
    if cached and cached[0] == stamp:
        return cached[1], cached[2]
    idents, vectors = [], []
    for ident, blob in db.execute("SELECT ident,vec FROM vectors WHERE kind='sermon'"):
        v = array.array('f')
        v.frombytes(blob)
        idents.append(ident)
        vectors.append(v)
    _sermons[str(path)] = (stamp, idents, vectors)
    return idents, vectors


_library = {}  # cached library vectors per database file: (stamp, {kind: (idents, vectors)})


def library_vectors(home, db):
    path = database(home)
    stamp = (path.stat().st_mtime, db.execute("SELECT COUNT(*) FROM vectors WHERE kind IN ('topic','article','creed')").fetchone()[0])
    cached = _library.get(str(path))
    if cached and cached[0] == stamp:
        return cached[1]
    found = {k: ([], []) for k in LIBRARY_KINDS}
    for kind, ident, blob in db.execute("SELECT kind,ident,vec FROM vectors WHERE kind IN ('topic','article','creed')"):
        v = array.array('f')
        v.frombytes(blob)
        found[kind][0].append(ident)
        found[kind][1].append(v)
    _library[str(path)] = (stamp, found)
    return found


def rank(home, query, kinds=('verse', 'note') + LIBRARY_KINDS, limit=40):
    """{kind: [(score, ident)]} closest in meaning to the query, for the kinds asked for; raises
    Unavailable without Ollama. Notes are refreshed first by the caller (search does it)."""
    q = embed_query(query)
    short = unit(q, VERSE_DIM)
    out = {}
    with _lock:
        with _write_db(home) as db:
            if 'note' in kinds:
                notes = []
                for ident, blob in db.execute("SELECT ident,vec FROM vectors WHERE kind='note'"):
                    v = array.array('f')
                    v.frombytes(blob)
                    notes.append((math.sumprod(q, v), ident))
                out['note'] = sorted(notes, reverse=True)[:limit]
            if 'verse' in kinds:
                keys, vectors = verse_vectors(home, db)
                out['verse'] = sorted(((math.sumprod(short, v), k) for k, v in zip(keys, vectors)), reverse=True)[:limit]
            if 'vault' in kinds:
                idents, vectors = vault_vectors(home, db)
                out['vault'] = sorted(((math.sumprod(short, v), i) for i, v in zip(idents, vectors)), reverse=True)[:limit]
            if 'sermon' in kinds:
                idents, vectors = sermon_vectors(home, db)
                out['sermon'] = sorted(((math.sumprod(short, v), i) for i, v in zip(idents, vectors)), reverse=True)[:limit]
            wanted = [k for k in LIBRARY_KINDS if k in kinds]
            if wanted:
                found = library_vectors(home, db)
                for kind in wanted:
                    idents, vectors = found[kind]
                    out[kind] = sorted(((math.sumprod(short, v), i) for i, v in zip(idents, vectors)), reverse=True)[:limit]
    return out


def main(argv=None):
    parser = argparse.ArgumentParser(description='Index the study for search by meaning (Ollama on this Mac).')
    parser.add_argument('--verses', action='store_true', help='also index every NASB95 verse (about twenty minutes)')
    parser.add_argument('--library', action='store_true',
                        help="also index the open library's topics, articles and confessions (about fifteen minutes)")
    parser.add_argument('--vault', action='store_true', help="also index the Obsidian vault's passages (about forty minutes the first time)")
    parser.add_argument('--sermons', action='store_true',
                        help="also index Spurgeon's sermons (opt-in: some hours the first time; stop and run again to resume)")
    parser.add_argument('--books', action='store_true',
                        help="also index the classic books' sections and each of Spurgeon's sermons as a whole (opt-in: an hour or two the first time; stop and run again to resume)")
    parser.add_argument('--most', type=int, help='with --sermons or --books: stop after this many new ones (a trial)')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME, connect as connect_study
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    study = connect_study(home)
    try:
        with _write_db(home) as db:
            print(f'{refresh_notes(study, db)} notes indexed with {MODEL}.')
        if args.verses:
            print(f'{index_verses(study, home, lambda line: print(line, flush=True)):,} verses indexed.')
        if args.library:
            print(f'{index_library(home, lambda line: print(line, flush=True)):,} library items indexed.')
        if args.vault:
            print(f'{index_vault(home, lambda line: print(line, flush=True)):,} vault passages indexed.')
        if args.books:
            started = time.time()
            n = index_sections(home, lambda line: print(line, flush=True), most=args.most)
            n += index_sections(home, lambda line: print(line, flush=True), most=args.most, kind='sermondoc')
            print(f'{n:,} book sections and sermons indexed ({n / max(1e-9, time.time() - started):.1f} a second).')
        if args.sermons:
            started = time.time()
            n = index_sermons(home, lambda line: print(line, flush=True), most=args.most)
            done, total = sermon_progress(home) or (0, 0)
            rate = n / max(1e-9, time.time() - started)
            left = f', about {(total - done) / rate / 3600:.1f} hours for the rest at this speed' if n and done < total else ''
            print(f'{n:,} sermon passages indexed ({done:,} of {total:,}, {rate:.1f} a second{left}).')
    except Unavailable as e:
        print(e, file=sys.stderr)
        return 1
    finally:
        study.close()
    return 0


if __name__ == '__main__':
    sys.exit(main())
