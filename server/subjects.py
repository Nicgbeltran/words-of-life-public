"""What the library is about (docs/lanes/library-topics.md): the subjects in shared/subjects.json
(areas, each with its subjects), and every classic book section, Spurgeon sermon and vault document
placed among them, in subjects.sqlite3 beside the study. Reference data, derived: built again from
books.sqlite3, sermons.sqlite3, vault.sqlite3, library.sqlite3 (the topics whose verses anchor each
subject) and meaning.sqlite3 (the sections' vectors, `python3 -m server.meaning --books`) at any
time (`python3 -m server.subjects`), replacing the old file only when done.

Three signals place a section, and two must agree (or one be strong): its meaning beside the
subject's (the vectors), the subject's words in its title and text (weighted by how rare each is in
the library), and the verses it cites among the subject's anchor verses. A work's subjects are what
its sections are about more than the library as a whole is."""
import argparse
import array
import json
import math
import os
import re
import sqlite3
import sys
import tempfile
import time
import zlib
from collections import Counter, defaultdict
from pathlib import Path

MAP = Path(__file__).resolve().parent.parent / 'shared' / 'subjects.json'
# Bumped when the placing changes, so a file built by an older version is built again.
FORMAT = 1
# The sources whose topics can anchor a subject, best first.
SEED_SOURCES = ('torrey', 'macarthur-doctrines', 'nave', 'thompson')
INSTRUCT = 'Instruct: Given a subject of Christian teaching, find the book sections that are about it\nQuery: '


def database(home):
    return Path(home) / 'subjects.sqlite3'


def installed(home):
    return database(home).exists()


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


# ------------------------------------------------------------------------------------------ the map

def load_map(path=None):
    """The areas and subjects, checked: unique ids, neighbours that exist. Returns (areas, subjects)
    with each subject's area and order filled in."""
    data = json.loads(Path(path or MAP).read_text())
    areas, subjects, seen = [], [], set()
    if len({a['id'] for a in data['areas']}) != len(data['areas']):
        raise ValueError('Two areas have one id')
    for a_ord, area in enumerate(data['areas']):
        areas.append({'id': area['id'], 'name': area['name'], 'about': area['about'], 'ord': a_ord})
        for s in area['subjects']:
            if s['id'] in seen:
                raise ValueError(f"Two subjects are called {s['id']}")
            seen.add(s['id'])
            subjects.append({**s, 'area': area['id'], 'ord': len(subjects),
                             'words': list(dict.fromkeys([s['name'].lower()] + [w.lower() for w in s.get('words', [])])),
                             'seeds': s.get('seeds', []), 'related': s.get('related', [])})
    ids = {s['id'] for s in subjects}
    for s in subjects:
        missing = [r for r in s['related'] if r not in ids]
        if missing:
            raise ValueError(f"{s['id']}'s neighbours aren't subjects: {', '.join(missing)}")
    return areas, subjects


def norm(name):
    """A topic's name compared loosely: "Atonement, The" and "The atonement" are one."""
    n = name.lower().replace('’', "'")
    n = re.sub(r'\([^)]*\)', ' ', n)
    n = re.sub(r',\s*the\b', ' ', n)
    n = re.sub(r'^the\s+', '', n.strip())
    return ' '.join(re.sub(r"[^a-z' ]", ' ', n).split())


def seed_topics(library_db, subjects):
    """{subject: [(topic id, source, name)]} for each subject's seeds, and the seeds naming nothing."""
    by_name = defaultdict(list)
    for tid, source, name, refs in library_db.execute('SELECT id,source,name,refs FROM topics WHERE source IN (%s)'
                                                      % ','.join('?' * len(SEED_SOURCES)), SEED_SOURCES):
        by_name[norm(name)].append((SEED_SOURCES.index(source), -refs, tid, source, name))
    found, unmatched = {}, []
    for s in subjects:
        got = []
        for seed in s['seeds']:
            hits = sorted(by_name.get(norm(seed), []))
            if not hits:
                unmatched.append((s['id'], seed))
            got += [(tid, source, name) for _, _, tid, source, name in hits[:2]]
        found[s['id']] = list(dict.fromkeys(got))
    return found, unmatched


def anchors(library_db, seeds, most=400, subjects=()):
    """{subject: {(book, position): weight}}: the verses its seed topics list, a verse in several of
    them weighing more; a range counts its first 12 verses, one longer than 30 where it starts. A subject that is a book of the
    Bible (its 'books') has (book, None) for each, standing for every verse in it."""
    out = {}
    books = {s['id']: s.get('books', []) for s in subjects}
    for sid, topics in seeds.items():
        weight = Counter()
        for tid, _, _ in topics:
            verses = set()
            for book, start, finish in library_db.execute('SELECT book,start,finish FROM topic_refs WHERE topic=?', (tid,)):
                if finish // 1000 != start // 1000 or finish - start > 30:
                    finish = start  # a whole chapter or a long passage counts where it starts
                for p in range(start, min(finish, start + 11) + 1):
                    verses.add((book, p))
            for v in verses:
                weight[v] += 1
        out[sid] = dict(weight.most_common(most))
        for book in books.get(sid, []):
            out[sid][(book, None)] = 1
    return out


# ------------------------------------------------------------------------------------------ the items

TOKEN = re.compile(r"[a-z]+(?:['-][a-z]+)*")
# A written reference ("1 Peter 2:9", "Rom. viii. 28", "John 3. 16"): its book's name isn't the
# section talking about Peter or Romans.
REFERENCE = re.compile(r"\b(?:[1-3]|I{1,3})?\s?[A-Z][a-z]{1,12}\.?\s+(?:\d{1,3}|[ivxlc]{1,7}|[IVXLC]{1,7})[:.,]\s?\d{1,3}")


def tokens(text, references=False):
    if references:
        text = REFERENCE.sub(' ', text)
    return TOKEN.findall(text.lower().replace('’', "'"))


class Item:
    """A section, sermon or vault document to place: its key, its work, its title, its words, the
    verses it cites as (book, position), and its meaning's vector."""
    __slots__ = ('kind', 'key', 'work', 'title', 'words', 'title_tokens', 'path_tokens', 'body_tokens', 'refs', 'vec')

    def __init__(self, kind, key, work, title, text, refs, vec, path=''):
        self.kind, self.key, self.work, self.title = kind, key, work, title
        self.title_tokens = tokens(title)
        self.path_tokens = tokens(path)
        self.body_tokens = tokens(text, references=True)
        self.words = len(self.body_tokens)
        self.refs = refs
        self.vec = vec


def vectors(home, kind):
    from server import meaning
    if not meaning.database(home).exists():
        return {}
    db = sqlite3.connect(f'file:{meaning.database(home)}?mode=ro', uri=True)
    try:
        return {ident: array.array('f', blob) for ident, blob in db.execute('SELECT ident,vec FROM vectors WHERE kind=?', (kind,))}
    finally:
        db.close()


def ref_points(rows):
    """[(book, position)] for references as (book, start, finish): a range's first 12 verses; a
    whole chapter or a long passage where it starts."""
    out = []
    for book, start, finish in rows:
        if finish // 1000 != start // 1000 or finish - start > 30:
            finish = start
        out += [(book, p) for p in range(start, min(finish, start + 11) + 1)]
    return out


def book_items(home, vecs):
    from server import books
    if not books.installed(home):
        return []
    db = books.connect(home)
    try:
        refs = defaultdict(list)
        for section, book, start, finish in db.execute('SELECT section,book,start,finish FROM section_refs'):
            refs[section].append((book, start, finish))
        heads = {r['id']: (r['parent'], r['title']) for r in db.execute('SELECT id,parent,title FROM sections')}
        items = []
        for r in db.execute('SELECT id,book,ord,title,body FROM sections WHERE body IS NOT NULL ORDER BY book,ord'):
            vec = vecs.get(f"{r['book']}|{r['ord']}")
            if vec is None:
                continue
            # The titles above it count as its title too: "Prayer › Its hindrances".
            path, up = [], heads[r['id']][0]
            while up is not None and len(path) < 3:
                parent, title = heads[up]
                path.append(title)
                up = parent
            text = books.plain(json.loads(zlib.decompress(r['body'])))
            items.append(Item('section', f"{r['book']}|{r['ord']}", f"book:{r['book']}", r['title'], text,
                              ref_points(refs[r['id']]), vec, path=' '.join(path)))
        return items
    finally:
        db.close()


def sermon_items(home, vecs):
    from server import books, sermons
    if not sermons.installed(home):
        return []
    db = sermons.connect(home)
    try:
        refs = defaultdict(list)
        for sermon, book, start, finish in db.execute('SELECT sermon,book,start,finish FROM sermon_refs'):
            refs[sermon].append((book, start, finish))
        for sermon, book, start, finish in db.execute('SELECT sermon,book,start,finish FROM sermon_texts'):
            refs[sermon] += [(book, start, finish)] * 3  # its text counts more than a passing reference
        items = []
        for r in db.execute('SELECT id,title,body FROM sermons ORDER BY id'):
            vec = vecs.get(str(r['id']))
            if vec is None:
                continue
            text = books.plain(json.loads(zlib.decompress(r['body'])))
            items.append(Item('sermon', str(r['id']), 'sermons:spurgeon', r['title'], text, ref_points(refs[r['id']]), vec))
        return items
    finally:
        db.close()


def vault_items(home, vecs):
    """The vault's documents, each with the mean of its passages' vectors."""
    from server import vault
    if not vault.installed(home):
        return []
    db = sqlite3.connect(f'file:{vault.database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    try:
        chunks = defaultdict(list)
        for doc, h in db.execute('SELECT doc,hash FROM chunks'):
            if h in vecs:
                chunks[doc].append(vecs[h])
        refs = defaultdict(list)
        for doc, book, start, finish in db.execute('SELECT doc,book,start,finish FROM refs'):
            refs[doc].append((book, start, finish))
        items = []
        for r in db.execute('SELECT id,path,collection,title,plain FROM documents'):
            vs = chunks.get(r['id'])
            if not vs:
                continue
            mean = [sum(v[i] for v in vs) for i in range(len(vs[0]))]
            norm_ = math.sqrt(math.sumprod(mean, mean)) or 1.0
            items.append(Item('vault', r['path'], f"vault:{r['collection']}", r['title'], r['plain'] or '',
                              ref_points(refs[r['id']]), array.array('f', (x / norm_ for x in mean))))
        return items
    finally:
        db.close()


# ------------------------------------------------------------------------------------------ placing

class Phrases:
    """Every subject's words as token tuples, found in an item's title and text in one pass."""

    def __init__(self, subjects, titles_only=False):
        self.of = defaultdict(list)  # phrase → [subject index]
        for i, s in enumerate(subjects):
            # A book of the Bible is named in every section quoting it: only a title naming it counts.
            if bool(s.get('books')) != titles_only:
                continue
            for w in s['words']:
                t = tuple(tokens(w))
                if t:
                    self.of[t].append(i)
        self.lengths = sorted({len(p) for p in self.of})

    def count(self, toks):
        found = Counter()
        of, n = self.of, len(toks)
        for length in self.lengths:
            for i in range(n - length + 1):
                t = tuple(toks[i:i + length]) if length > 1 else (toks[i],)
                if t in of:
                    found[t] += 1
        return found


def signals(items, subjects, anchored, subject_vecs, log=print):
    """For each item, three lists over the subjects: meaning, words and verses (raw)."""
    phrases = Phrases(subjects)
    named = Phrases(subjects, titles_only=True)
    n_items = len(items)
    counted = []
    df = Counter()
    for k, item in enumerate(items):
        body = phrases.count(item.body_tokens)
        title = phrases.count(item.title_tokens) + named.count(item.title_tokens)
        path = phrases.count(item.path_tokens) + named.count(item.path_tokens)
        counted.append((title, path, body))
        df.update(body.keys())
        if k and k % 5000 == 0:
            log(f'{k:,} of {n_items:,} read for words')
    idf = {p: math.log((n_items + 1) / (1 + df[p])) for p in phrases.of}
    point_subjects = defaultdict(list)  # (book, position) → [(subject index, weight)]
    book_subjects = defaultdict(list)   # book → [subject index]
    for i, s in enumerate(subjects):
        for (book, pos), w in anchored[s['id']].items():
            if pos is None:
                book_subjects[book].append(i)
            else:
                point_subjects[(book, pos)].append((i, w))
    out = []
    n = len(subjects)
    for item, (title, path, body) in zip(items, counted):
        meaning = [math.sumprod(item.vec, v) for v in subject_vecs]
        words = [0.0] * n
        per_k = 1000 / max(item.words, 150)
        for p, c in body.items():
            score = idf[p] * math.log1p(c * per_k)
            for i in phrases.of[p]:
                words[i] += score
        # Its own title says most; the titles above it (a part, a book) less.
        for p in title:
            for i in phrases.of.get(p) or named.of[p]:
                words[i] += 3 * max(1.0, idf.get(p, 3.0))
        for p in path:
            for i in phrases.of.get(p) or named.of[p]:
                words[i] += max(1.0, idf.get(p, 3.0))
        verses = [0.0] * n
        if item.refs:
            for point in item.refs:
                for i, w in point_subjects.get(point, ()):
                    verses[i] += w
                for i in book_subjects.get(point[0], ()):
                    verses[i] += 0.5
            scale = 1 / math.sqrt(len(item.refs) + 4)
            verses = [v * scale for v in verses]
        out.append((meaning, words, verses))
    return out


def zscores(columns, cap=4.0):
    """Each subject's signal as how far above that subject's usual it is (its mean and spread over
    all the items), so a subject everything is a little like doesn't win everywhere; capped, since
    a word used fifty times is no surer than one used fifteen."""
    n = len(columns[0])
    means, sds = [], []
    for j in range(n):
        col = [row[j] for row in columns]
        m = sum(col) / len(col)
        sd = math.sqrt(sum((x - m) ** 2 for x in col) / len(col)) or 1.0
        means.append(m)
        sds.append(sd)
    return [[min(cap, (row[j] - means[j]) / sds[j]) for j in range(n)] for row in columns]


# How the three signals add up, and what keeps a subject on an item.
WEIGHTS = (0.5, 0.3, 0.2)
KEEP = 1.8          # the combined score an item needs for a subject
STRONG = 3.0        # meaning alone this far above the usual is enough
FLOOR = 0.5         # and never a subject its meaning is unlike
MOST = 5            # subjects kept for one item


def place(items, sig):
    """[(item index, subject index, score, rank)]: each item's subjects, best first."""
    zm = zscores([m for m, _, _ in sig])
    zw = zscores([w for _, w, _ in sig])
    zv = zscores([v for _, _, v in sig])
    placed = []
    for k in range(len(items)):
        scored = []
        for j in range(len(zm[k])):
            m, w, v = zm[k][j], zw[k][j], zv[k][j]
            if m < FLOOR:
                continue
            agree = (m > 1.2) + (w > 1.0) + (v > 1.0)
            score = WEIGHTS[0] * m + WEIGHTS[1] * w + WEIGHTS[2] * v
            if score >= KEEP and (agree >= 2 or m >= STRONG):
                scored.append((score, j))
        scored.sort(reverse=True)
        for rank, (score, j) in enumerate(scored[:MOST]):
            placed.append((k, j, round(score, 3), rank))
    return placed


def subject_vectors(subjects):
    from server import meaning
    texts = [f"{s['name']}: {s['about']} ({', '.join(s['words'][1:9])})" for s in subjects]
    out = []
    for i in range(0, len(texts), 32):
        out += meaning.embed([INSTRUCT + t for t in texts[i:i + 32]], meaning.VERSE_DIM)
    return out


def gather(home, log=print):
    log('reading the books, sermons and vault…')
    items = book_items(home, vectors(home, 'section'))
    items += sermon_items(home, vectors(home, 'sermondoc'))
    items += vault_items(home, vectors(home, 'vault'))
    return items


# A section that only introduces a book (a title page, a preface, an attestation) says nothing of
# its own subject.
FRONT = re.compile(r'^(?:title page|title|prefatory note|preface|prefaces|to the reader|the epistle dedicatory|dedication|'
                   r'attestation\b.*|to the right honourable\b.*|advertisement|contents|introductory note|editor’s note|'
                   r'publisher’s note|note|notes|index|errata|acknowledg(?:e)?ments?|copyright)\.?$', re.I)

SCHEMA = """
CREATE TABLE areas(id TEXT PRIMARY KEY, name TEXT NOT NULL, about TEXT NOT NULL, ord INTEGER NOT NULL);
CREATE TABLE subjects(id TEXT PRIMARY KEY, area TEXT NOT NULL, name TEXT NOT NULL, about TEXT NOT NULL, ord INTEGER NOT NULL,
  words TEXT NOT NULL, works INTEGER NOT NULL, sections INTEGER NOT NULL, sermons INTEGER NOT NULL, documents INTEGER NOT NULL);
CREATE TABLE subject_words(subject TEXT NOT NULL, word TEXT NOT NULL);
CREATE TABLE subject_links(subject TEXT NOT NULL, other TEXT NOT NULL, weight REAL NOT NULL, ord INTEGER NOT NULL);
CREATE TABLE subject_verses(subject TEXT NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, weight REAL NOT NULL);
CREATE TABLE subject_bible(subject TEXT NOT NULL, book TEXT NOT NULL, refs INTEGER NOT NULL);
CREATE TABLE placed(kind TEXT NOT NULL, item TEXT NOT NULL, work TEXT NOT NULL, title TEXT NOT NULL, words INTEGER NOT NULL,
  subject TEXT NOT NULL, score REAL NOT NULL, rank INTEGER NOT NULL);
CREATE TABLE work_subjects(work TEXT NOT NULL, subject TEXT NOT NULL, score REAL NOT NULL, items INTEGER NOT NULL, rank INTEGER NOT NULL);
CREATE TABLE work_bible(work TEXT NOT NULL, book TEXT NOT NULL, refs INTEGER NOT NULL);
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE INDEX placed_by_subject ON placed(subject, score DESC);
CREATE INDEX placed_by_item ON placed(kind, item);
CREATE INDEX placed_by_work ON placed(work, subject);
CREATE INDEX work_subjects_by_subject ON work_subjects(subject, score DESC);
CREATE INDEX work_subjects_by_work ON work_subjects(work, rank);
CREATE INDEX subject_words_by_word ON subject_words(word);
"""

# A work's subjects: at most this many, each on at least this many of its items (or a share of a
# small one).
WORK_MOST = 12
WORK_LEAST = 2
SMALL_WORK = 20  # a work of this many places or fewer keeps a subject one of them is on


def works_of(items, placed, subjects):
    """{work: [(subject index, score, items)]}: what each work's items are about, as a share of the
    work weighed by length, over the same share for the whole library (so a subject every book
    touches doesn't top every book), kept where enough of its items agree."""
    weight = [math.log1p(it.words) for it in items]
    sizes = Counter(it.work for it in items)
    work_total = Counter()
    for it, w in zip(items, weight):
        work_total[it.work] += w
    mass = defaultdict(Counter)
    count = defaultdict(Counter)
    overall = Counter()
    for k, j, score, _ in placed:
        it = items[k]
        mass[it.work][j] += weight[k] * score
        count[it.work][j] += 1
        overall[j] += weight[k] * score
    total = sum(work_total.values()) or 1.0
    out = {}
    for work, by in mass.items():
        n_items = sizes[work]
        scored = []
        for j, m in by.items():
            share = m / work_total[work]
            base = overall[j] / total
            lift = share / base if base else 1.0
            least = WORK_LEAST if n_items > SMALL_WORK else 1
            if count[work][j] >= least:
                scored.append((share * math.log2(1 + lift), j, count[work][j]))
        scored.sort(reverse=True)
        out[work] = [(j, round(sc, 4), c) for sc, j, c in scored[:WORK_MOST]]
    return out


def links_of(items, placed, subjects):
    """Each subject's neighbours: those on the same items more than chance, then the map's own."""
    on = defaultdict(set)
    for k, j, _, _ in placed:
        on[k].add(j)
    pair, single = Counter(), Counter()
    for js in on.values():
        for a in js:
            single[a] += 1
            for b in js:
                if a < b:
                    pair[(a, b)] += 1
    n = len(on) or 1
    near = defaultdict(list)
    for (a, b), c in pair.items():
        if c < 3:
            continue
        pmi = math.log(c * n / (single[a] * single[b]))
        if pmi > 0.5:
            near[a].append((pmi * math.log1p(c), b))
            near[b].append((pmi * math.log1p(c), a))
    index = {s['id']: i for i, s in enumerate(subjects)}
    out = {}
    for i, s in enumerate(subjects):
        mine = [(9.0, index[r]) for r in s['related']]
        seen, row = set(), []
        for w, j in mine + sorted(near[i], reverse=True):
            if j != i and j not in seen:
                seen.add(j)
                row.append((j, round(w, 3)))
        out[i] = row[:10]
    return out


def write(home, areas, subjects, anchored, items, placed, log=print):
    target = database(home)
    fd, tmp = tempfile.mkstemp(prefix='.subjects-', suffix='.sqlite3', dir=str(target.parent))
    os.close(fd)
    db = sqlite3.connect(tmp)
    try:
        db.executescript(SCHEMA)
        works = works_of(items, placed, subjects)
        links = links_of(items, placed, subjects)
        per_subject = defaultdict(Counter)
        bible = defaultdict(Counter)
        for k, j, score, rank in placed:
            per_subject[j][items[k].kind] += 1
            if rank < 3:
                for book, _ in items[k].refs:
                    bible[j][book] += 1
        work_count = Counter(j for rows in works.values() for j, _, _ in rows)
        db.executemany('INSERT INTO areas VALUES(?,?,?,?)', [(a['id'], a['name'], a['about'], a['ord']) for a in areas])
        db.executemany('INSERT INTO subjects VALUES(?,?,?,?,?,?,?,?,?,?)', [
            (s['id'], s['area'], s['name'], s['about'], s['ord'], json.dumps(s['words'][1:], ensure_ascii=False), work_count[j],
             per_subject[j]['section'], per_subject[j]['sermon'], per_subject[j]['vault']) for j, s in enumerate(subjects)])
        db.executemany('INSERT INTO subject_words VALUES(?,?)', [(s['id'], w) for s in subjects for w in s['words']])
        db.executemany('INSERT INTO subject_links VALUES(?,?,?,?)', [
            (subjects[i]['id'], subjects[j]['id'], w, o) for i, row in links.items() for o, (j, w) in enumerate(row)])
        db.executemany('INSERT INTO subject_verses VALUES(?,?,?,?)', [
            (sid, book, pos, w) for sid, verses in anchored.items() for (book, pos), w in
            sorted(verses.items(), key=lambda x: -x[1])[:60] if pos is not None])
        db.executemany('INSERT INTO subject_bible VALUES(?,?,?)', [
            (subjects[j]['id'], book, n) for j, c in bible.items() for book, n in c.items()])
        db.executemany('INSERT INTO placed VALUES(?,?,?,?,?,?,?,?)', [
            (items[k].kind, items[k].key, items[k].work, items[k].title, items[k].words, subjects[j]['id'], score, rank)
            for k, j, score, rank in placed])
        db.executemany('INSERT INTO work_subjects VALUES(?,?,?,?,?)', [
            (work, subjects[j]['id'], score, c, rank) for work, rows in works.items() for rank, (j, score, c) in enumerate(rows)])
        work_books = defaultdict(Counter)
        for it in items:
            for book, _ in it.refs:
                work_books[it.work][book] += 1
        db.executemany('INSERT INTO work_bible VALUES(?,?,?)', [
            (work, book, n) for work, c in work_books.items() for book, n in c.items()])
        db.execute("INSERT INTO meta VALUES('vectors',?)", (json.dumps(vector_counts(home)),))
        counts = {'areas': len(areas), 'subjects': len(subjects), 'items': len(items), 'placed': len(placed),
                  'sections': sum(1 for it in items if it.kind == 'section'), 'sermons': sum(1 for it in items if it.kind == 'sermon'),
                  'documents': sum(1 for it in items if it.kind == 'vault'), 'works': len(works)}
        db.executemany('INSERT INTO meta VALUES(?,?)', [('format', str(FORMAT)), ('built_at', time.strftime('%Y-%m-%dT%H:%M:%S')),
                                                        ('counts', json.dumps(counts))])
        db.commit()
        db.execute('VACUUM')
        db.close()
        from server.ref_lock import atomic_publish_db
        atomic_publish_db(tmp, target)
        log(f"{counts['placed']:,} placings of {counts['items']:,} items among {len(subjects)} subjects, {len(works)} works.")
        return counts
    except BaseException:
        db.close()
        Path(tmp).unlink(missing_ok=True)
        raise


def build(home, log=print):
    """Read everything, place it, write subjects.sqlite3. Needs Ollama for the subjects' own
    vectors (189 of them, seconds)."""
    areas, subjects = load_map()
    from server import library
    lib = sqlite3.connect(f'file:{library.database(home)}?mode=ro', uri=True)
    try:
        seeds, _ = seed_topics(lib, subjects)
        anchored = anchors(lib, seeds, subjects=subjects)
    finally:
        lib.close()
    items = [it for it in gather(home, log) if not FRONT.match(it.title.strip())]
    sig = signals(items, subjects, anchored, subject_vectors(subjects), log=log)
    placed = place(items, sig)
    return write(home, areas, subjects, anchored, items, placed, log=log)


def main(argv=None):
    parser = argparse.ArgumentParser(description='Place the library among its subjects (shared/subjects.json).')
    parser.add_argument('--check', action='store_true', help='only check the map: seeds naming no topic, and each subject’s anchors')
    parser.add_argument('--sample', type=int, help='print where this many random sections are placed, with each signal, and stop')
    parser.add_argument('--refresh', action='store_true', help='give new sections their meanings first, and build only if stale')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    areas, subjects = load_map()
    from server import library
    lib = sqlite3.connect(f'file:{library.database(home)}?mode=ro', uri=True)
    try:
        seeds, unmatched = seed_topics(lib, subjects)
        if args.check:
            anchored = anchors(lib, seeds, subjects=subjects)
            print(f'{len(areas)} areas, {len(subjects)} subjects; {sum(1 for s in subjects if anchored[s["id"]])} with anchor verses.')
            for sid, seed in unmatched:
                print(f'  {sid}: no topic named “{seed}”')
            for s in subjects:
                if not anchored[s['id']]:
                    print(f'  {s["id"]}: no anchor verses')
            return 1 if unmatched else 0
        anchored = anchors(lib, seeds, subjects=subjects)
    finally:
        lib.close()
    if not args.sample:
        if args.refresh:
            if not refresh(home, log=lambda line: print(line, flush=True)):
                print(f'{database(home)} is up to date.')
            return 0
        build(home, log=lambda line: print(line, flush=True))
        return 0
    started = time.time()
    items = [it for it in gather(home) if not FRONT.match(it.title.strip())]
    print(f'{len(items):,} items ({time.time() - started:.0f} s)', flush=True)
    subject_vecs = subject_vectors(subjects)
    sig = signals(items, subjects, anchored, subject_vecs, log=lambda line: print(line, flush=True))
    print(f'signals ({time.time() - started:.0f} s)', flush=True)
    placed = place(items, sig)
    if args.sample:
        import random
        rng = random.Random(7)
        by_item = defaultdict(list)
        for k, j, score, rank in placed:
            by_item[k].append((score, j))
        zm, zw, zv = (zscores([x[i] for x in sig]) for i in range(3))
        for k in rng.sample(range(len(items)), args.sample) if not os.environ.get('WOL_SAMPLE_WORK') else [k for k, it in enumerate(items) if it.work == os.environ['WOL_SAMPLE_WORK']][:args.sample]:
            it = items[k]
            print(f'\n{it.work} · {it.title[:90]} ({it.words} words, {len(it.refs)} refs)')
            for score, j in sorted(by_item.get(k, []), reverse=True):
                print(f'   {score:5.2f} {subjects[j]["name"]}  [m {zm[k][j]:.1f} w {zw[k][j]:.1f} v {zv[k][j]:.1f}]')
            best = sorted(range(len(subjects)), key=lambda j: -zm[k][j])[:3]
            print('   (closest in meaning: ' + '; '.join(f'{subjects[j]["name"]} {zm[k][j]:.1f}' for j in best) + ')')
        return 0
    return 0



def vector_counts(home):
    """How many meanings there are of each kind the placing reads: vault passages embedded after a
    build bring their documents in, so a change here makes the file stale."""
    from server import meaning
    if not meaning.database(home).exists():
        return {}
    db = sqlite3.connect(f'file:{meaning.database(home)}?mode=ro', uri=True)
    try:
        return dict(db.execute("SELECT kind,COUNT(*) FROM vectors WHERE kind IN ('section','sermondoc','vault') GROUP BY kind").fetchall())
    finally:
        db.close()


def stale(home):
    """Whether subjects.sqlite3 is older than what it is made from (the books, sermons, vault,
    library, meaning vectors, the map) or than this placing."""
    target = database(home)
    if not target.exists():
        return True
    try:
        db = connect(home)
        try:
            row = db.execute("SELECT value FROM meta WHERE key='format'").fetchone()
            vectors = db.execute("SELECT value FROM meta WHERE key='vectors'").fetchone()
        finally:
            db.close()
        if not row or row[0] != str(FORMAT):
            return True
        if not vectors or json.loads(vectors[0]) != vector_counts(home):
            return True  # meanings added since (the vault's, new sections') bring their places in
    except sqlite3.Error:
        return True
    built = target.stat().st_mtime
    sources = [Path(home) / name for name in ('books.sqlite3', 'sermons.sqlite3', 'vault.sqlite3', 'library.sqlite3')] + [MAP]
    return any(p.exists() and p.stat().st_mtime > built for p in sources)


def refresh(home, log=print, force=False):
    """New sections' and sermons' vectors first (only what's new; server.meaning), then the subjects
    built again if stale. Needs Ollama on this Mac; without it, says so and leaves the old file."""
    from server import meaning
    try:
        n = meaning.index_sections(home, log) + meaning.index_sections(home, log, kind='sermondoc')
        if n:
            log(f'{n:,} new book sections and sermons given meanings.')
        if not force and not stale(home) and not n:
            return False
        build(home, log)
        return True
    except meaning.Unavailable as e:
        log(f'The subjects weren’t built again: {e}')
        return False


# ------------------------------------------------------------------------------------------ reading (wol, MCP)

def find(db, text):
    """The subject a query names: its id, its name, the words it goes by, then a name containing it."""
    q = ' '.join(text.lower().split())
    for sql, arg in (('SELECT id FROM subjects WHERE id=?', q.replace(' ', '-')), ('SELECT id FROM subjects WHERE lower(name)=?', q),
                     ('SELECT id FROM subjects WHERE lower(name)=?', 'the ' + q), ('SELECT subject FROM subject_words WHERE word=?', q),
                     ('SELECT id FROM subjects WHERE lower(name) LIKE ? ORDER BY sections DESC', f'%{q}%')):
        row = db.execute(sql, (arg,)).fetchone()
        if row:
            return row[0]
    return None


def listing(home):
    """The areas and their subjects, with how much the library has on each."""
    db = connect(home)
    try:
        areas = [dict(r) for r in db.execute('SELECT id,name,about FROM areas ORDER BY ord')]
        for a in areas:
            a['subjects'] = [dict(r) for r in db.execute('SELECT id,name,works,sections,sermons,documents FROM subjects WHERE area=? ORDER BY ord',
                                                         (a['id'],))]
        return areas
    finally:
        db.close()


def report(home, text, most=10):
    """One subject: what it is, the works most about it, the sections, sermons and vault documents
    on it (each with the wol command that opens it), its neighbours and the Bible books cited."""
    from server import books
    db = connect(home)
    try:
        sid = find(db, text)
        if not sid:
            return None
        s = dict(db.execute('SELECT s.*, a.name AS area_name FROM subjects s JOIN areas a ON a.id=s.area WHERE s.id=?', (sid,)).fetchone())
        s['top_works'] = [dict(r) for r in db.execute('SELECT work,score,items FROM work_subjects WHERE subject=? '
                                                      'ORDER BY score*MIN(items,6) DESC LIMIT ?', (sid, most))]
        places = {}
        for kind in ('section', 'sermon', 'vault'):
            places[kind] = [dict(r) for r in db.execute('SELECT kind,item,work,title,words,score FROM placed WHERE subject=? AND kind=? '
                                                        'ORDER BY score DESC LIMIT ?', (sid, kind, most))]
        s['neighbours'] = [r[0] for r in db.execute('SELECT s.name FROM subject_links l JOIN subjects s ON s.id=l.other WHERE l.subject=? '
                                                    'ORDER BY l.ord LIMIT 8', (sid,))]
        s['bible'] = [dict(r) for r in db.execute('SELECT book,refs FROM subject_bible WHERE subject=? ORDER BY refs DESC LIMIT 12', (sid,))]
    finally:
        db.close()
    # The commands that open each place: a section by its id in books.sqlite3 today.
    if books.installed(home):
        bdb = books.connect(home)
        try:
            for p in places['section']:
                book, ord_ = p['item'].split('|')
                row = bdb.execute('SELECT s.id,b.title FROM sections s JOIN books b ON b.id=s.book WHERE s.book=? AND s.ord=?',
                                  (book, int(ord_))).fetchone()
                p['open'], p['book'] = (f"wol books --section {row[0]}", row[1]) if row else ('', book)
        finally:
            bdb.close()
    for p in places['sermon']:
        p['open'] = f"wol sermons --id {p['item']}"
    for p in places['vault']:
        p['open'] = f"wol vault --doc \"{p['item']}\""
    s['places'] = places
    return s


def of_work(home, work):
    db = connect(home)
    try:
        return [dict(r) for r in db.execute('SELECT s.name,w.score,w.items FROM work_subjects w JOIN subjects s ON s.id=w.subject '
                                            'WHERE w.work=? ORDER BY w.rank', (work,))]
    finally:
        db.close()


def as_text(r):
    if r['mode'] == 'list':
        return '\n\n'.join(f"{a['name']}: {a['about']}\n" + '\n'.join(
            f"  {s['id']}: {s['name']} ({s['sections']:,} sections, {s['sermons']:,} sermons, {s['documents']:,} vault documents)"
            for s in a['subjects']) for a in r['areas'])
    if r['mode'] == 'work':
        if not r['subjects']:
            return f"No subjects placed for {r['work']}."
        return f"{r['work']} is about: " + '; '.join(f"{s['name']} ({s['items']} place{'' if s['items'] == 1 else 's'})" for s in r['subjects'])
    s = r['subject']
    lines = [f"{s['name']} ({s['area_name']}): {s['about']}",
             f"{s['sections']:,} book sections, {s['sermons']:,} sermons and {s['documents']:,} vault documents on it.", '',
             'The works most about it:']
    lines += [f"  {w['work']} ({w['items']} place{'' if w['items'] == 1 else 's'})" for w in s['top_works']]
    for key, title in (('section', 'Sections on it'), ('sermon', 'Spurgeon’s sermons on it'), ('vault', 'In the vault')):
        if s['places'][key]:
            lines += ['', title + ':']
            lines += [f"  {p['title']}" + (f" — {p['book']}" if p.get('book') else '') + (f"  ({p['open']})" if p.get('open') else '')
                      for p in s['places'][key]]
    if s['bible']:
        lines += ['', 'Bible books cited most: ' + ', '.join(f"{b['book']} ({b['refs']})" for b in s['bible'])]
    if s['neighbours']:
        lines += ['Near it: ' + ', '.join(s['neighbours'])]
    return '\n'.join(lines)


if __name__ == '__main__':
    sys.exit(main())
