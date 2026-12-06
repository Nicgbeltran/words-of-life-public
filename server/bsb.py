"""The Berean Standard Bible's translation tables (public domain, berean.bible): every Hebrew,
Aramaic and Greek word with the English the BSB renders it by, in the BSB's English order, with
transliteration, parsing and Strong's number. They say which English words render which original
word in the BSB (never in NASB95, which isn't aligned word by word), and how the BSB translates a
word across the Bible.

Loaded into `library.sqlite3` with the open library from `BSB/bsb_tables.tsv`.
"""
import collections
import csv
import re
from pathlib import Path

ATTRIBUTION = 'Berean Standard Bible translation tables (berean.bible), public domain'
SCHEMA = '''
CREATE TABLE bsb_words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, original_order INTEGER,
  language TEXT, original TEXT, translit TEXT, parsing TEXT, strong TEXT, english TEXT, punct TEXT);
CREATE INDEX bsb_words_at ON bsb_words(book, chapter, verse);
CREATE INDEX bsb_words_strong ON bsb_words(strong);
'''
# The tables' own book names, where they differ from the app's.
NAMES = {'Psalm': 'Psalms', 'Song of Songs': 'Song of Solomon'}
REF = re.compile(r'^(.+?) (\d+):(\d+)$')
UNRENDERED = {'-', 'vvv', ''}


def load(db, folder, log, books):
    """bsb_words from the tables, when downloaded; returns parts loaded."""
    db.executescript(SCHEMA)
    path = Path(folder) / 'BSB' / 'bsb_tables.tsv'
    if not path.exists():
        return 0
    known = set(books)
    rows, where, position = [], None, 0
    with path.open(encoding='utf-8', newline='') as f:
        reader = csv.reader(f, delimiter='\t', quoting=csv.QUOTE_NONE)
        header = next(reader)
        if len(header) < 21 or 'BSB' not in header[18]:
            raise ValueError('bsb_tables.tsv has changed shape; check its columns')
        for row in reader:
            if len(row) < 21:
                continue
            ref = row[12].strip()
            if ref:
                m = REF.match(ref)
                book = NAMES.get(m[1], m[1]) if m else None
                where = (book, int(m[2]), int(m[3])) if m and book in known else None
                position = 0
            original = row[5].strip()
            if not where or not original:
                continue
            position += 1
            language = row[4].strip()
            number = (row[10] if language in ('Hebrew', 'Aramaic') else row[11]).strip()
            strong = f"{'H' if language in ('Hebrew', 'Aramaic') else 'G'}{int(number):04d}" if number.isdigit() else ''
            order = row[0] if language in ('Hebrew', 'Aramaic') else row[1]
            rows.append((*where, position, int(order) if order.strip().isdigit() else position, language, original,
                         row[7].strip(), row[8].strip(), strong, ' '.join(row[18].split()), row[19].strip()))
    db.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('bsb-tables', 'alignment', 'BSB translation tables', 'BSB',
                                                             ATTRIBUTION, len(rows), 0))
    log(f'BSB translation tables: {len(rows):,} words aligned to the BSB’s English')
    return 1


def installed(db):
    return bool(db.execute("SELECT 1 FROM sqlite_master WHERE name='bsb_words'").fetchone()) and \
        bool(db.execute('SELECT 1 FROM bsb_words LIMIT 1').fetchone())


def interlinear(db, book, chapter, start, end):
    """The verses word by word in the BSB's English order: each English phrase with the original
    word it renders. 'vvv' (rendered with the next word) and '-' (not rendered) are spelled out."""
    verses = collections.OrderedDict()
    for r in db.execute('''SELECT verse,position,original_order,language,original,translit,parsing,strong,english,punct
            FROM bsb_words WHERE book=? AND chapter=? AND verse BETWEEN ? AND ? ORDER BY verse,position''',
                        (book, chapter, start, end)):
        english = r[8]
        verses.setdefault(r[0], []).append({
            'position': r[1], 'order': r[2], 'language': r[3], 'original': r[4], 'translit': r[5], 'parsing': r[6],
            'strong': r[7], 'english': '' if english in UNRENDERED else english, 'with_next': english == 'vvv',
            'unrendered': english == '-', 'punct': r[9]})
    return [{'verse': v, 'words': w} for v, w in verses.items()]


def renderings(db, strong, limit=15):
    """How the BSB renders a Strong's number: its English phrases, most frequent first."""
    m = re.match(r'^([HG])(\d{1,4})', strong or '')
    if not m:
        return {'total': 0, 'renderings': []}
    bare = f'{m[1]}{int(m[2]):04d}'
    counts, spellings = collections.Counter(), collections.defaultdict(collections.Counter)
    for (english,) in db.execute('SELECT english FROM bsb_words WHERE strong=?', (bare,)):
        if english not in UNRENDERED:
            plain = english.strip('[]')
            counts[plain.casefold()] += 1  # "For" opening a sentence is the same rendering as "for"
            spellings[plain.casefold()][plain] += 1
    show = lambda key: min(spellings[key].most_common(3), key=lambda s: (s[0] != s[0].lower(), -s[1]))[0]
    return {'total': sum(counts.values()), 'renderings': [{'english': show(e), 'n': n} for e, n in counts.most_common(limit)]}
