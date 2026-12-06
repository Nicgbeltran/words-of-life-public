"""How NASB95, the ESV and the NIV render each Hebrew and Greek word, for the word study's ring.

The ring counted only the Berean Standard Bible's English (its word-by-word tables, `bsb_words`).
This builds the same kind of rows for the Bibles the author reads, one per original word in a verse:

- **NASB95** from `nasb_align.sqlite3` (decision 94: rules over open data, never Lockman's tags) and
  the Mac app's NASB95, on the verses whose text the links were made for;
- **the ESV** from Tyndale House's tags for it (STEPBible's TTESV, CC BY-NC 4.0: each ESV word's place
  in its verse with its Strong's number, no ESV text) laid on the library's ESV. Its places are counted
  as TTESV counts (`TTESV_TOKEN`: hyphens and possessives split) and carried to `TOKEN`'s words; a
  verse whose tagged words mostly don't agree with how the BSB and STEPBible render their numbers is
  left out (the library's ESV is the 2007 text, TTESV's 2011/2016), never shifted to fit;
- **the NIV** from `nasb_align.align_verse`'s rules run over the library's NIV, one verse at a time.

Nothing is learned across verses and no model is trained on any of these texts. A row's English is
the words linked to one original word, in the English order, with the small words that only carry
grammar taken off the front ("to the LORD" → "LORD"); an unlinked original word has no row (it isn't
"untranslated", only not linked). The ESV's and the NIV's links are kept too (`links`, by verse
and word), for the word card on those pages.

    python3 -m server.bible_renderings                  # the data home's files → renderings.sqlite3
    python3 -m server.bible_renderings --only ESV       # one Bible (the others' rows are kept)

`renderings.sqlite3` is derived: delete it to rebuild. The ESV's and NIV's text are the author's
e-books (README › The MacArthur Study Bible, the NIV study Bibles): the file stays in the data home,
out of Git and exports.
"""
import argparse
import collections
import datetime
import re
import sqlite3
import sys
from pathlib import Path

from server import nasb_align as na

FILE_NAME = 'renderings.sqlite3'
TTESV_NAME = 'TTESV - Tyndale Translation tags for ESV - TyndaleHouse.com STEPBible.org CC BY-NC.txt'
BIBLES = ('NASB95', 'ESV', 'NIV')
# How a row was made: nasb_align's three, and a translator's tag (TTESV).
METHODS = {'here': 0, 'elsewhere': 1, 'between': 2, 'tagged': 3}
ATTRIBUTION = {
    'NASB95': 'NASB95 words linked by rules to STEPBible’s Hebrew and Greek (CC BY 4.0) through the BSB’s '
              'public-domain tables; no NASB data from Lockman',
    'ESV': 'ESV words tagged by Tyndale House, Cambridge (STEPBible.org TTESV, CC BY-NC 4.0)',
    'NIV': 'NIV words linked by rules to STEPBible’s Hebrew and Greek (CC BY 4.0) through the BSB’s '
           'public-domain tables',
}
SCHEMA = '''
CREATE TABLE IF NOT EXISTS verses(id INTEGER PRIMARY KEY, bible TEXT, book TEXT, chapter INTEGER, verse INTEGER,
  words INTEGER, hash TEXT);
CREATE UNIQUE INDEX IF NOT EXISTS verses_at ON verses(bible, book, chapter, verse);
CREATE TABLE IF NOT EXISTS links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER,
  PRIMARY KEY(verse, word)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS renderings(bible TEXT, strong TEXT, book TEXT, chapter INTEGER, verse INTEGER,
  position INTEGER, english TEXT, method INTEGER, PRIMARY KEY(bible, strong, book, chapter, verse, position)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS source(bible TEXT PRIMARY KEY, rows INTEGER, verses INTEGER, attribution TEXT, built TEXT);
'''

# The library's book names and TTESV's abbreviations, in the Bible's order.
BOOKS = [
    ('Genesis', 'Gen'), ('Exodus', 'Exo'), ('Leviticus', 'Lev'), ('Numbers', 'Num'), ('Deuteronomy', 'Deu'),
    ('Joshua', 'Jos'), ('Judges', 'Jdg'), ('Ruth', 'Rut'), ('1 Samuel', '1Sa'), ('2 Samuel', '2Sa'),
    ('1 Kings', '1Ki'), ('2 Kings', '2Ki'), ('1 Chronicles', '1Ch'), ('2 Chronicles', '2Ch'), ('Ezra', 'Ezr'),
    ('Nehemiah', 'Neh'), ('Esther', 'Est'), ('Job', 'Job'), ('Psalms', 'Psa'), ('Proverbs', 'Pro'),
    ('Ecclesiastes', 'Ecc'), ('Song of Solomon', 'Song'), ('Isaiah', 'Isa'), ('Jeremiah', 'Jer'),
    ('Lamentations', 'Lam'), ('Ezekiel', 'Ezek'), ('Daniel', 'Dan'), ('Hosea', 'Hos'), ('Joel', 'Joel'),
    ('Amos', 'Amo'), ('Obadiah', 'Oba'), ('Jonah', 'Jon'), ('Micah', 'Mic'), ('Nahum', 'Nah'),
    ('Habakkuk', 'Hab'), ('Zephaniah', 'Zep'), ('Haggai', 'Hag'), ('Zechariah', 'Zec'), ('Malachi', 'Mal'),
    ('Matthew', 'Mat'), ('Mark', 'Mrk'), ('Luke', 'Luk'), ('John', 'Jhn'), ('Acts', 'Act'), ('Romans', 'Rom'),
    ('1 Corinthians', '1Co'), ('2 Corinthians', '2Co'), ('Galatians', 'Gal'), ('Ephesians', 'Eph'),
    ('Philippians', 'Php'), ('Colossians', 'Col'), ('1 Thessalonians', '1Th'), ('2 Thessalonians', '2Th'),
    ('1 Timothy', '1Ti'), ('2 Timothy', '2Ti'), ('Titus', 'Tit'), ('Philemon', 'Phm'), ('Hebrews', 'Heb'),
    ('James', 'Jas'), ('1 Peter', '1Pe'), ('2 Peter', '2Pe'), ('1 John', '1Jn'), ('2 John', '2Jn'),
    ('3 John', '3Jn'), ('Jude', 'Jud'), ('Revelation', 'Rev'),
]
BOOK_OF = {abbr: name for name, abbr in BOOKS}
NEW_TESTAMENT = {name for name, _ in BOOKS[39:]}


def bare(strong):
    """A Strong's number as the app writes it bare (OpenLibrary.bareStrong): H2617A → H2617, G25 → G0025."""
    m = re.fullmatch(r'([HG])0*(\d{1,4})[A-Za-z]?', (strong or '').strip().upper())
    return f'{m.group(1)}{int(m.group(2)):04d}' if m else None


def phrase(words):
    """The English of one original word: its linked words in order, the small words that only carry
    the grammar off either end while a word with more to it stays ("to the LORD" → "LORD",
    "lovingkindness of the" → "lovingkindness")."""
    words = list(words)
    content = lambda ws: any(w.lower() not in na.SMALL for w in ws)
    while len(words) > 1 and words[0].lower() in na.SMALL and content(words[1:]):
        words.pop(0)
    while len(words) > 1 and words[-1].lower() in na.SMALL and content(words[:-1]):
        words.pop()
    return ' '.join(words)


# MARK: TTESV

CELL = re.compile(r'^(\d\d(?:\+\d\d)*)=(.+)$')


def parse_ttesv(path):
    """{(book, chapter, verse): [([word places, 1-based], [Strong's numbers])]}. A cell's places name
    the ESV words that render it ("04+05"), its numbers the original words behind them ("<00216>+<03588>"
    or "<03068+05251>"). Cells that don't name two-digit places (a numeral such as "930") are skipped."""
    found = {}
    with open(path, encoding='utf-8-sig') as f:
        for line in f:
            if not line.startswith('$'):
                continue
            head, *cells = line.rstrip('\n').split('\t')
            m = re.match(r'\$(\S+) (\d+):(\d+)', head)
            if not m or m.group(1) not in BOOK_OF:
                continue
            book = BOOK_OF[m.group(1)]
            testament = 'G' if book in NEW_TESTAMENT else 'H'
            tags = []
            for cell in cells:
                c = CELL.match(cell.strip())
                if not c:
                    continue
                places = [int(p) for p in c.group(1).split('+')]
                numbers = [b for b in (bare(f'{testament}{n}') for n in re.findall(r'\d+', c.group(2))) if b]
                if places and numbers and min(places) >= 1:
                    tags.append((places, numbers))
            found[(book, int(m.group(2)), int(m.group(3)))] = tags
    return found


# TTESV counts words its own way: a hyphen and a possessive ending split a word ("daughter-in-law"
# is three, "Caleb's" two: "Caleb", "'s"). Its places are counted by this, then carried to TOKEN's.
TTESV_TOKEN = re.compile(r"[A-Za-z0-9À-ɏ]+|['’][A-Za-z]+")
# The share of a verse's checkable tags whose word must agree with how its number is rendered for
# the verse to be used: under it the library's ESV (2007) and TTESV's (2011/2016) likely differ there.
AGREEMENT = 0.6


def agrees(word, strong, local, renderings):
    s = na.stem(word)
    return s in local.get(strong, ()) or renderings.has(strong, s)


def ttesv_words(text):
    """TTESV's words of a verse: (word, index of the TOKEN word it falls in, start, end)."""
    spans = [m.span() for m in na.TOKEN.finditer(text)]
    found, k = [], 0
    for m in TTESV_TOKEN.finditer(text):
        while k < len(spans) and spans[k][1] <= m.start():
            k += 1
        if k < len(spans) and spans[k][0] <= m.start():
            found.append((m.group(), k, m.start(), m.end()))
    return found


def place_ttesv(text, tags, originals, renderings):
    """One ESV verse's tags laid on its words: {TTESV word index: (position, strong, 'tagged')}, or
    None when under AGREEMENT of the checkable tags agree with how their numbers are rendered (the
    texts likely differ there). Places are never shifted to make them agree, and within a verse that
    passes, a tag whose word disagrees is kept only between two that agree (a rare rendering), never
    in a run of them or at an end (where an edition's extra word has moved the rest along); a tag of
    small words only goes with the agreeing tags around it. Tags for one number go to its original
    words in order; when there are more of them than original words, neighbouring tags join one word
    ("dealt well", two tags, one Hebrew verb), and a tag left over, or for a number not in
    STEPBible's verse, is dropped rather than counted as another use."""
    words = ttesv_words(text)
    if not words or not tags:
        return None
    local = collections.defaultdict(set)
    positions = collections.defaultdict(list)
    for o in originals:
        b = bare(o['strong'])
        if b:
            local[b] |= na.english_stems(o.get('gloss', '')) | na.english_stems(o.get('bsb', ''))
            positions[b].append(o['position'])
    cells = []  # (word indices, strong, 'agree' | 'disagree' | 'unchecked')
    for places, numbers in tags:
        idx = [p - 1 for p in places]
        if any(not 0 <= i < len(words) for i in idx):
            cells.append(([], numbers[0], 'disagree'))
            continue
        text_words = [words[i][0] for i in idx]
        content = [w for w in text_words if w.lower() not in na.SMALL and not w.startswith(("'", '’'))]
        state = 'unchecked'
        if content:
            state = 'agree' if any(agrees(w, n, local, renderings) for w in content for n in numbers) else 'disagree'
        # Several numbers behind one English word: the one its English agrees with, else the first.
        strong = next((n for n in numbers if any(agrees(w, n, local, renderings) for w in text_words)), numbers[0])
        cells.append((idx, strong, state))
    checked = [c for c in cells if c[2] != 'unchecked']
    if not checked or sum(c[2] == 'agree' for c in checked) / len(checked) < AGREEMENT:
        return None
    kept = []
    for k, (idx, strong, state) in enumerate(cells):
        before = next((c[2] for c in reversed(cells[:k]) if c[2] != 'unchecked'), None)
        after = next((c[2] for c in cells[k + 1:] if c[2] != 'unchecked'), None)
        if state == 'disagree':
            ok = bool(idx) and before == 'agree' and after == 'agree'
        elif state == 'unchecked':
            ok = 'disagree' not in (before, after) and (before or after) is not None
        else:
            ok = True
        if ok:
            kept.append((idx, strong))
    by_strong = collections.defaultdict(list)
    for idx, strong in kept:
        by_strong[strong].append(sorted(idx))
    found = {}
    for strong, groups in by_strong.items():
        at = positions.get(strong, [])
        if not at:
            continue
        groups = [list(g) for g in groups]
        while len(groups) > len(at):
            gaps = [(groups[k + 1][0] - groups[k][-1], k) for k in range(len(groups) - 1)]
            gap, k = min(gaps, default=(99, -1))
            if gap > 2:
                break
            groups[k:k + 2] = [groups[k] + groups[k + 1]]
        for group, position in zip(groups, at):
            for i in group:
                found.setdefault(i, (position, strong, 'tagged'))
    return found


def token_links(words, placed):
    """TTESV-word links as TOKEN-word links (the word card's), the first part of a word deciding."""
    found = {}
    for i in sorted(placed):
        found.setdefault(words[i][1], placed[i])
    return found


def rows_for_spans(bible, book, chapter, verse, text, words, placed, small=None):
    """rows_for_verse for TTESV's words, which can split one of ours ("Caleb" "'s"): each original
    word's English is the text its words cover, a run of neighbours as written ("Caleb's",
    "daughter-in-law"), separate runs joined by a space."""
    groups = collections.OrderedDict()
    for i in sorted(placed):
        position, strong, method = placed[i]
        b = bare(strong)
        if b:
            groups.setdefault((position, b), []).append(i)
    rows = []
    for (position, b), idx in groups.items():
        runs, run = [], [idx[0]]
        for i in idx[1:]:
            if i == run[-1] + 1:
                run.append(i)
            else:
                runs.append(run)
                run = [i]
        runs.append(run)
        english = phrase(' '.join(text[words[r[0]][2]:words[r[-1]][3]] for r in runs).split())
        if small is not None and english and all(w.lower() in na.SMALL for w in english.split()) \
                and not any(small.has(b, w) for w in english.split()):
            continue
        if english:
            rows.append((bible, b, book, chapter, verse, position, english, METHODS['tagged']))
    return rows


# MARK: Rows

class SmallWords:
    """How often the BSB renders each word by a small word ("in" for ἐν, "the" for the article),
    which `na.Renderings` leaves out: so a row of small words alone is kept for those words and
    dropped for a pronoun suffix's English ("your" on a noun)."""

    def __init__(self):
        self.counts = collections.defaultdict(collections.Counter)
        self.totals = collections.Counter()

    def add(self, strong, english):
        """Counts a small word only when it is the whole rendering ("in"), not when it carries one
        ("[the] loving devotion" doesn't make "the" a rendering of the noun)."""
        b = bare(strong)
        if not b:
            return
        self.totals[b] += 1
        words = re.findall(r"[a-z]+", (english or '').lower())
        if words and all(w in na.SMALL for w in words):
            for w in set(words):
                self.counts[b][w] += 1

    def has(self, strong, word):
        n = self.counts[bare(strong)].get(word.lower(), 0)
        return n >= 2 or (n >= 1 and n * 20 >= self.totals[bare(strong)])

    @classmethod
    def load(cls, library_db):
        small = cls()
        for strong, english in library_db.execute('SELECT strong, english FROM bsb_words'):
            small.add(strong, '' if english in ('-', 'vvv') else english)
        return small


def rows_for_verse(bible, book, chapter, verse, words, links, small=None):
    """The verse's renderings rows from its links ({word index: (position, strong, method)}): one per
    original word (by position; one not found in STEPBible's verse by a negative place, −1 − its first
    word), its words in English order. With
    `small` (SmallWords), a row of small words alone ("your", "for his") is dropped unless the BSB
    renders the word so (an article, a preposition): a pronoun suffix's English, not the word's."""
    groups = collections.OrderedDict()
    for i in sorted(links):
        position, strong, method = links[i]
        b = bare(strong)
        if not b or i >= len(words):
            continue
        key = (position, b) if position >= 0 else (-1 - i, b)
        g = groups.setdefault(key, {'words': [], 'methods': []})
        g['words'].append(words[i])
        g['methods'].append(METHODS[method] if isinstance(method, str) else method)
    rows = []
    for (position, b), g in groups.items():
        english = phrase(g['words'])
        if small is not None and english and all(w.lower() in na.SMALL for w in english.split()) \
                and not any(small.has(b, w) for w in english.split()):
            continue
        if english:
            # An original word not found in STEPBible's verse keeps a negative place of its own.
            rows.append((bible, b, book, chapter, verse, position, english, max(g['methods'])))
    return rows


def nasb_rows(home, small, log):
    """NASB95's rows from nasb_align.sqlite3, on verses whose text is the one its links were made for."""
    align, lib = Path(home) / 'nasb_align.sqlite3', Path(home) / 'Native' / 'Library.sqlite'
    if not align.exists() or not lib.exists():
        log('NASB95: nasb_align.sqlite3 or the Mac app’s Library.sqlite is missing; skipped')
        return None
    db = sqlite3.connect(f'file:{align}?mode=ro', uri=True)
    text = sqlite3.connect(f'file:{lib}?mode=ro', uri=True)
    verses = {(b, c, v): t for b, c, v, t in text.execute(
        "SELECT book, chapter, verse, text FROM verses WHERE resource='NASB95' AND missing=0")}
    links = collections.defaultdict(dict)
    for vid, word, position, strong, method in db.execute('SELECT verse, word, position, strong, method FROM links'):
        links[vid][word] = (position, strong, method)
    rows, count = [], 0
    for vid, book, c, v, h in db.execute('SELECT id, book, chapter, verse, hash FROM verses'):
        t = verses.get((book, c, v))
        if t is None or na.verse_hash(t) != h:
            continue
        count += 1
        rows += rows_for_verse('NASB95', book, c, v, na.tokens(t), links.get(vid, {}), small)
    db.close()
    text.close()
    return rows, count, {}


def library_verses(home, source):
    db = sqlite3.connect(f"file:{Path(home) / 'library.sqlite3'}?mode=ro", uri=True)
    try:
        return [(b, c, v, t) for b, c, v, t in db.execute(
            'SELECT book, chapter, verse, text FROM bible WHERE source=? ORDER BY book, chapter, verse', (source,)) if t]
    finally:
        db.close()


def esv_rows(home, ttesv_path, originals, renderings, small, log):
    if not ttesv_path or not Path(ttesv_path).exists():
        log(f'ESV: {TTESV_NAME} not found; skipped')
        return None
    tags = parse_ttesv(ttesv_path)
    rows, linked, dropped, count = [], {}, 0, 0
    for book, c, v, text in library_verses(home, 'ESV'):
        t = tags.get((book, c, v))
        if not t:
            continue
        placed = place_ttesv(text, t, originals.get((book, c, v), []), renderings)
        if placed is None:
            dropped += 1
            continue
        count += 1
        words = ttesv_words(text)
        linked[(book, c, v)] = (text, token_links(words, placed))
        rows += rows_for_spans('ESV', book, c, v, text, words, placed, small)
    log(f'ESV: {dropped:,} verses left out (their tags didn’t line up with the words)')
    return rows, count, linked


def niv_rows(home, originals, renderings, small, log):
    verses = library_verses(home, 'NIV')
    if not verses:
        log('NIV: not in the library; skipped')
        return None
    rows, linked, count = [], {}, 0
    for book, c, v, text in verses:
        found = na.align_verse(text, originals.get((book, c, v), []), renderings)
        placed = {i: (position, strong, method) for i, (position, strong, method, _) in found.items()}
        if not placed:
            continue
        count += 1
        linked[(book, c, v)] = (text, placed)
        rows += rows_for_verse('NIV', book, c, v, na.tokens(text), placed, small)
    return rows, count, linked


def build(home, out_path, ttesv_path=None, only=None, log=print):
    home = Path(home)
    words_db = sqlite3.connect(f"file:{home / 'wordstudy.sqlite3'}?immutable=1", uri=True)
    library_db = sqlite3.connect(f"file:{home / 'library.sqlite3'}?immutable=1", uri=True)
    originals, renderings = na.load_originals(words_db, library_db)
    small = SmallWords.load(library_db)
    words_db.close()
    library_db.close()
    out = Path(out_path)
    temp = out.with_suffix('.building')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    db.executescript(SCHEMA)
    keep = [b for b in BIBLES if only and b not in only]
    if keep and out.exists():
        # Carry the other Bibles' rows over unchanged.
        db.execute('ATTACH ? AS old', (f'file:{out}?mode=ro',))
        marks = ','.join('?' * len(keep))
        db.execute(f'INSERT INTO verses SELECT * FROM old.verses WHERE bible IN ({marks})', keep)
        db.execute(f'INSERT INTO links SELECT l.* FROM old.links l JOIN old.verses v ON v.id=l.verse WHERE v.bible IN ({marks})', keep)
        db.execute(f'INSERT INTO renderings SELECT * FROM old.renderings WHERE bible IN ({marks})', keep)
        db.execute(f'INSERT INTO source SELECT * FROM old.source WHERE bible IN ({marks})', keep)
        db.commit()
        db.execute('DETACH old')
    makers = {
        'NASB95': lambda: nasb_rows(home, small, log),
        'ESV': lambda: esv_rows(home, ttesv_path, originals, renderings, small, log),
        'NIV': lambda: niv_rows(home, originals, renderings, small, log),
    }
    for bible in BIBLES:
        if only and bible not in only:
            continue
        made = makers[bible]()
        if made is None:
            continue
        rows, count, linked = made
        db.executemany('INSERT INTO renderings VALUES(?,?,?,?,?,?,?,?)', rows)
        for (book, c, v), (text, placed) in linked.items():
            vid = db.execute('INSERT INTO verses(bible, book, chapter, verse, words, hash) VALUES(?,?,?,?,?,?)',
                             (bible, book, c, v, len(na.tokens(text)), na.verse_hash(text))).lastrowid
            db.executemany('INSERT INTO links VALUES(?,?,?,?,?)',
                           [(vid, i, position, bare(strong) or strong, METHODS[m] if isinstance(m, str) else m)
                            for i, (position, strong, m) in sorted(placed.items())])
        db.execute('INSERT OR REPLACE INTO source VALUES(?,?,?,?,?)',
                   (bible, len(rows), count, ATTRIBUTION[bible], datetime.date.today().isoformat()))
        log(f'{bible}: {len(rows):,} renderings in {count:,} verses')
    db.commit()
    db.execute('VACUUM')
    db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, out)
    log(f'→ {out}')


def renderings_of(home, strong, bible):
    """For reading (wol word): {english: count} of a Strong's number in one Bible, most used first,
    and how many rows; ({}, 0) without the file."""
    path = Path(home) / FILE_NAME
    b = bare(strong)
    if not path.exists() or not b:
        return {}, 0
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        counts = collections.Counter(e for (e,) in db.execute(
            'SELECT english FROM renderings WHERE bible=? AND strong=?', (bible, b)))
    finally:
        db.close()
    return dict(counts.most_common()), sum(counts.values())


COMPARE_LIMIT = 3


def _table(db, name):
    return db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (name,)).fetchone() is not None


def compare(home, strong, bibles):
    """Up to three Bibles' English for one word, use by use (the word study's Side by side; lane
    renderings-side-by-side): {bibles, rows: [{reference, book, chapter, verse, token, position,
    english: {bible: text}, differs}]}. A use is one of the verse's original words, `token` the nth of
    them; NASB95's, the ESV's and the NIV's rows name its place, and a place two of a verse's words
    share (a verse joined from two, 1 John 2:13) can't say which, so such a row counts as unlinked.
    The BSB's nth use in a verse is the verse's nth, its untranslated ones counted, then left out. A
    Bible that doesn't link a use has no English for it; a missing file or table leaves its Bible out.
    Unknown Bibles are dropped; more than three are cut to three."""
    from server import renderings as bsb_rules
    b = bare(strong)
    home = Path(home)
    chosen = []
    for name in bibles:
        name = str(name).strip().upper()
        name = 'NASB95' if name in ('NASB', 'NASB95') else name
        if name in (*BIBLES, 'BSB') and name not in chosen:
            chosen.append(name)
    chosen = chosen[:COMPARE_LIMIT]
    words_path = home / 'wordstudy.sqlite3'
    if not b or not chosen or not words_path.exists():
        return {'bibles': chosen, 'rows': []}
    places = collections.defaultdict(list)
    words = sqlite3.connect(f'file:{words_path}?mode=ro', uri=True)
    try:
        for book, c, v, position in words.execute(
                'SELECT book, chapter, verse, position FROM words WHERE substr(strong, 1, 5)=? ORDER BY rowid', (b,)):  # the text's own order: a joined verse runs 1, 9, 1
            places[(book, c, v)].append(position)
    finally:
        words.close()
    rows = {}

    def put(book, c, v, token, bible, english):
        rows.setdefault((book, c, v, token), {})[bible] = english

    path = home / FILE_NAME
    if path.exists():
        db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
        try:
            for bible in chosen:
                if bible == 'BSB' or not _table(db, 'renderings'):
                    continue
                for book, c, v, position, english in db.execute(
                        'SELECT book, chapter, verse, position, english FROM renderings WHERE bible=? AND strong=? AND position >= 0',
                        (bible, b)):
                    at = [k for k, p in enumerate(places.get((book, c, v), [])) if p == position]
                    if len(at) == 1:
                        put(book, c, v, at[0], bible, english)
        finally:
            db.close()
    library = home / 'library.sqlite3'
    if 'BSB' in chosen and library.exists():
        lib = sqlite3.connect(f'file:{library}?mode=ro', uri=True)
        try:
            if _table(lib, 'bsb_words'):
                seen = collections.Counter()
                for book, c, v, english in lib.execute(
                        'SELECT book, chapter, verse, english FROM bsb_words WHERE strong=? ORDER BY book, chapter, verse, original_order', (b,)):
                    nth = seen[(book, c, v)]
                    seen[(book, c, v)] += 1
                    if nth < len(places.get((book, c, v), [])) and bsb_rules.core(english) is not None:
                        put(book, c, v, nth, 'BSB', english)
        finally:
            lib.close()
    order = {name: i for i, (name, _) in enumerate(BOOKS)}
    out = []
    for (book, c, v, token), english in sorted(rows.items(), key=lambda kv: (order.get(kv[0][0], 99), *kv[0][1:])):
        cores = {(bsb_rules.core(e) or e).lower() for e in english.values()}
        out.append({'reference': f'{book} {c}:{v}', 'book': book, 'chapter': c, 'verse': v, 'token': token,
                    'position': places[(book, c, v)][token],
                    'english': {bible: english[bible] for bible in chosen if bible in english}, 'differs': len(cores) > 1})
    return {'bibles': chosen, 'rows': out}


def main(argv=None):
    from server.store import DEFAULT_HOME
    parser = argparse.ArgumentParser(description='How NASB95, the ESV and the NIV render each Hebrew and Greek word.')
    parser.add_argument('--home', default=str(DEFAULT_HOME), help='the data home (wordstudy, library, nasb_align)')
    parser.add_argument('--downloads', default=str(Path.home() / 'Downloads' / 'Words of Life data'),
                        help='the downloads folder, with STEPBible/TTESV')
    parser.add_argument('--only', action='append', choices=BIBLES, help='build only this Bible (repeatable)')
    parser.add_argument('--out', help='where to write (default: renderings.sqlite3 in the data home)')
    args = parser.parse_args(argv)
    home = Path(args.home)
    build(home, args.out or home / FILE_NAME, Path(args.downloads) / 'STEPBible' / TTESV_NAME, args.only)


if __name__ == '__main__':
    sys.exit(main())
