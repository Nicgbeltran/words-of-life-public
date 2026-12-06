"""More Bibles to compare beside NASB95, and the books outside the 66 to read on their own:

- English: the Open English Bible (Commonwealth edition, 2025.6, CC0; its Old Testament is still
  partial), unfoldingWord's Literal and Simplified Texts for Bible translators (CC BY-SA 4.0,
  adapted: named without unfoldingWord's trademark), the Douay–Rheims (1899), Rotherham's
  Emphasised Bible (1902) and Etheridge's Targum Onkelos on the Pentateuch (1862–65).
- Greek and Latin: CNTR's Statistical Restoration Greek New Testament (CC BY 4.0) and the
  Clementine Vulgate.
- The books outside the 66 (`extra_books`, `extra_verses`): the KJV's Apocrypha, the Douay's and
  the Vulgate's deuterocanonical books and additions, and the Septuagint's extra books (Brenton's
  Greek, English and updated English, from server.septuagint's files).

Every text keeps its own words; its verses are put at the KJV's numbering (the NASB95's, for the 66
books) with STEPBible's TVTMS (server/versification.py), its rules for the text's tradition
(English, Hebrew, Latin, Greek) run on the text itself, and the text's own number is kept where it
differs (`bible_numbers`, `extra_verses.native`): the Vulgate's Psalm 22 is read beside Psalm 23.
The Septuagint's extra books are placed by aligning Brenton's English with the KJV's Apocrypha (as
server.septuagint places its other books), since the two are translations of the same Greek.

Downloads (DOWNLOADS, fetched by server.opendata) are eBible.org's USFM zips, the OEB's release, the
unfoldingWord and CNTR repositories at the commits checked, CrossWire's two SWORD modules with
SWORD's Vulgate versification table, and TVTMS at a pinned commit. Loaded into library.sqlite3
with the open library (`python3 -m server.library FOLDER`).
"""
import json
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

from server import septuagint, sword, usfm, versification
from server.wordstudy import BOOKS

EBIBLE = 'https://ebible.org/Scriptures/'
SWORD_PACKAGES = 'https://www.crosswire.org/ftpmirror/pub/sword/packages/rawzip/'
ULT_COMMIT = 'e26603a14749fc3c2c908c2aa08b4367658ccf6c'  # release v92, 2026-11-18
UST_COMMIT = '4157b78952915199f044c3d670c2c16d6d4c7b6b'  # release v92, 2026-11-18
SR_COMMIT = '4be18e67c6870388d317d38d2b10a70e8b5e8775'   # 2024-07-16, the SR's files generated 7/16/2024
TVTMS_COMMIT = '1f342173b881ba5d1a5a4cae6e7c6c3fcc7cac51'  # 2026-07-17
SWORD_MIRROR = '0a18221125bba6bc7f594e36074b42cf779555b5'  # canon_vulg.h, 2020-07-26
DOWNLOADS = {
    **{f'Bibles/eBible/{name}_usfm.zip': f'{EBIBLE}{name}_usfm.zip'
       for name in ('grcbrent', 'eng-Brenton', 'englxxup', 'engoke', 'eng-kjv', 'engDRA')},
    'Bibles/OEB/OEB-2025.6-Cth.usfm.zip': 'https://openenglishbible.org/oeb/2025.6/OEB-2025.6-Cth.usfm.zip',
    'Bibles/unfoldingWord/en_ult-e26603a1.zip': f'https://git.door43.org/unfoldingWord/en_ult/archive/{ULT_COMMIT}.zip',
    'Bibles/unfoldingWord/en_ust-4157b789.zip': f'https://git.door43.org/unfoldingWord/en_ust/archive/{UST_COMMIT}.zip',
    'Bibles/CNTR/SR usfm.zip': f'https://raw.githubusercontent.com/Center-for-New-Testament-Restoration/SR/{SR_COMMIT}/SR%20usfm.zip',
    'Bibles/SWORD/Rotherham.zip': SWORD_PACKAGES + 'Rotherham.zip',
    'Bibles/SWORD/VulgClementine.zip': SWORD_PACKAGES + 'VulgClementine.zip',
    'Bibles/SWORD/canon_vulg.h': f'https://raw.githubusercontent.com/bibletime/crosswire-sword-mirror/{SWORD_MIRROR}/include/canon_vulg.h',
    versification.PATH: (f'https://raw.githubusercontent.com/STEPBible/STEPBible-Data/{TVTMS_COMMIT}/Versification/'
                         'TVTMS%20-%20Translators%20Versification%20Traditions%20with%20Methodology%20for%20Standardisation'
                         '%20for%20Eng%2BHeb%2BLat%2BGrk%2BOthers%20-%20STEPBible.org%20CC%20BY.txt'),
}
# eBible.org doesn't version its files: what was checked on 2026-10-07 (SHA-256), so a rebuild
# from a changed download says so.
CHECKED = {
    'Bibles/eBible/grcbrent_usfm.zip': 'cc6591b067fa69e0a922c82fc67a458462af6106af4bc4fea53307a5be2288e5',
    'Bibles/eBible/eng-Brenton_usfm.zip': '03e4fc1f728326e8924c40869eaeedbf3a2c19b4b134896a1c3b6f00f227db23',
    'Bibles/eBible/englxxup_usfm.zip': '86e1f5278ac0247b3c60a3f6a480529c7a43ed05ca5cfe5e2185e81e25182186',
    'Bibles/eBible/engoke_usfm.zip': '2e48dbb7945199ec207ddb10d6ae2eb6f4fce07144fc6ae0bb841e289cb3e0f9',
    'Bibles/eBible/eng-kjv_usfm.zip': '0e0359e9e488582a72c86800f227839ecb16dada7bb5ba316509d374c59e559a',
    'Bibles/eBible/engDRA_usfm.zip': '2a4bbd180de4a7ca2ab9a5bb7d34c089010828a2c5511a6767b01bf70c52a014',
}

UNFOLDINGWORD = ('CC BY-SA 4.0. Adapted (the alignment to the Greek and Hebrew taken out of the text) from the original work '
                 'by unfoldingWord, available from unfoldingword.org/{}; release v92')


@dataclass
class Text:
    id: str
    short: str
    name: str
    licence: str
    path: str               # under the data folder
    tradition: str          # its numbering: english, hebrew, latin or greek (server.versification)
    module: str = ''        # a SWORD module's folder in its zip
    canon: str = ''         # a SWORD module's versification header ('' for the KJV's)
    only_extra: bool = False  # only its books outside the 66 (the KJV's Apocrypha)
    order: int = 0


TEXTS = [
    Text('OEB', 'OEB', 'Open English Bible, Commonwealth edition (2025.6)',
         'CC0 (openenglishbible.org, release 2025.6); the New Testament complete, the Old Testament so far only Genesis, '
         'Joshua, Ruth, Esther, Psalms and Hosea–Malachi', 'Bibles/OEB/OEB-2025.6-Cth.usfm.zip', 'english', order=20),
    Text('LT', 'Literal', 'Literal Text, for Bible translators: keeps the Hebrew and Greek’s forms',
         UNFOLDINGWORD.format('ult') + '; 34 Old Testament books so far (not Chronicles, Isaiah, Jeremiah or '
                                       'Ezekiel)', 'Bibles/unfoldingWord/en_ult-e26603a1.zip', 'english', order=21),
    Text('ST', 'Simplified', 'Simplified Text, for Bible translators: says what is implied, in plain words',
         UNFOLDINGWORD.format('ust') + '; 34 Old Testament books so far (not Chronicles, Isaiah, Jeremiah or '
                                       'Ezekiel); {braces} mark words it supplies',
         'Bibles/unfoldingWord/en_ust-4157b789.zip', 'english', order=22),
    Text('Rotherham', 'Rotherham', 'Rotherham’s Emphasised Bible (1902)',
         'Public domain (J. B. Rotherham, 1902); CrossWire module 1.7 (Larry Nelson’s text). Its emphasis is in its '
         'punctuation and word order, kept as printed; the module doesn’t carry the printed edition’s accent marks',
         'Bibles/SWORD/Rotherham.zip', 'english', module='modules/texts/ztext/rotherham', order=23),
    Text('DRA', 'Douay', 'Douay–Rheims Bible (1899 American edition)',
         'Public domain; eBible.org (engDRA). Translated from the Latin Vulgate, numbered as it is: put here at the '
         'NASB95’s verses with STEPBible’s TVTMS, its own number shown where it differs',
         'Bibles/eBible/engDRA_usfm.zip', 'latin', order=24),
    Text('Vulgate', 'Vulgate', 'Clementine Vulgate (Latin; Colunga and Turrado’s 1946 edition)',
         'Public domain; CrossWire module 2.0.1 from the Clementine Vulgate Project. The Clementine text (1592), not '
         'Jerome’s own; numbered as the Vulgate, put here at the NASB95’s verses with STEPBible’s TVTMS',
         'Bibles/SWORD/VulgClementine.zip', 'latin', module='modules/texts/ztext/vulgclementine',
         canon='Bibles/SWORD/canon_vulg.h', order=25),
    Text('SR', 'SR', 'Statistical Restoration Greek New Testament (CNTR, 2022)',
         'CC BY 4.0, © 2022–2024 Alan Bunning, Center for New Testament Restoration (github.com/Center-for-New-'
         'Testament-Restoration/SR, files of 2024-07-16). A text generated by a statistical model from the earliest '
         'manuscripts, not a printed critical edition; ˚ marks a word the manuscripts abbreviate as a sacred name',
         # Numbered as the Nestle-Aland text NASB95 was translated from, so read with TVTMS's English rules
         # (3 John 15, Revelation 12:18), not its Greek ones, which swap Philippians 1:16–17 into the KJV's order.
         'Bibles/CNTR/SR usfm.zip', 'english', order=26),
    Text('Onkelos', 'Onkelos', 'Targum Onkelos on the Pentateuch (Etheridge’s English, 1862–65)',
         'Public domain; eBible.org (engoke). An Aramaic paraphrase read in the synagogues, in J. W. Etheridge’s '
         'translation: its additions are its interpretation. Numbered as the Hebrew, put here at the NASB95’s verses',
         'Bibles/eBible/engoke_usfm.zip', 'hebrew', order=27),
    Text('KJVA', 'KJV', 'King James Version: the Apocrypha (1611; the 1769 text)',
         'Public domain (outside the UK, where the Crown’s patent applies); eBible.org (eng-kjv), from CrossWire',
         'Bibles/eBible/eng-kjv_usfm.zip', 'english', only_extra=True, order=30),
]

SCHEMA = '''
CREATE TABLE IF NOT EXISTS bible_numbers(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, native TEXT,
  PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS extra_books(id TEXT PRIMARY KEY, name TEXT, grp TEXT, ord INTEGER, chapters INTEGER, status TEXT);
CREATE TABLE IF NOT EXISTS extra_verses(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT,
  native TEXT, PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
'''

DEUTERO = ('Deuterocanonical: Scripture in Roman Catholic and Orthodox Bibles; among the KJV’s Apocrypha (1611); '
           'not in the Hebrew Bible or the Protestant canon')
# (id, group, status), in the KJV Apocrypha's order, then the Septuagint's own.
EXTRA_BOOKS = [
    ('1ES', 'Apocrypha', 'In the Septuagint (as 1 Esdras) and Orthodox Bibles; the Vulgate’s appendix (as 3 Esdras) and '
                         'the KJV’s Apocrypha; not in the Hebrew Bible, the Roman Catholic or the Protestant canon'),
    ('2ES', 'Apocrypha', 'Not in the Septuagint; the Vulgate’s appendix (as 4 Esdras) and the KJV’s Apocrypha; not in '
                         'the Hebrew Bible, the Roman Catholic or the Protestant canon'),
    ('TOB', 'Apocrypha', DEUTERO), ('JDT', 'Apocrypha', DEUTERO),
    ('ESG', 'Apocrypha', DEUTERO + '. The Greek Esther’s additions, numbered as the KJV’s “Rest of Esther” (10:4–16:24)'),
    ('WIS', 'Apocrypha', DEUTERO), ('SIR', 'Apocrypha', DEUTERO),
    ('BAR', 'Apocrypha', DEUTERO + '. Chapter 6 is the Letter of Jeremiah, a book of its own in the Septuagint'),
    ('S3Y', 'Apocrypha', DEUTERO + '. In the Greek and Latin Daniel it follows Daniel 3:23 (the Vulgate’s 3:24–90)'),
    ('SUS', 'Apocrypha', DEUTERO + '. Daniel 13 in the Vulgate'),
    ('BEL', 'Apocrypha', DEUTERO + '. Daniel 14 in the Vulgate'),
    ('MAN', 'Apocrypha', 'Among the Odes in some Septuagint manuscripts and in Orthodox Bibles; the Vulgate’s appendix and '
                         'the KJV’s Apocrypha; not in the Hebrew Bible, the Roman Catholic or the Protestant canon'),
    ('1MA', 'Apocrypha', DEUTERO), ('2MA', 'Apocrypha', DEUTERO),
    ('3MA', 'Septuagint', 'In the Septuagint and Orthodox Bibles; not among the KJV’s Apocrypha; not in the Hebrew '
                          'Bible, the Roman Catholic or the Protestant canon'),
    ('4MA', 'Septuagint', 'In the Septuagint, as an appendix in Greek Orthodox Bibles; in no church’s canon in the West'),
    ('PS2', 'Septuagint', 'In the Septuagint after Psalm 150, which it calls “outside the number”; in Orthodox Bibles; not '
                          'in the Hebrew Bible, the Roman Catholic or the Protestant canon'),
    ('LAO', 'Vulgate appendix', 'A letter in Paul’s name printed in some Vulgate manuscripts; in no church’s canon'),
]
BOOK_NAME = dict(zip(usfm.CANON, BOOKS))
# SWORD's OSIS book names (the Vulgate's versification has the deuterocanon and an appendix).
OSIS = {'Gen': 'GEN', 'Exod': 'EXO', 'Lev': 'LEV', 'Num': 'NUM', 'Deut': 'DEU', 'Josh': 'JOS', 'Judg': 'JDG', 'Ruth': 'RUT',
        '1Sam': '1SA', '2Sam': '2SA', '1Kgs': '1KI', '2Kgs': '2KI', '1Chr': '1CH', '2Chr': '2CH', 'Ezra': 'EZR', 'Neh': 'NEH',
        'Tob': 'TOB', 'Jdt': 'JDT', 'Esth': 'EST', 'Job': 'JOB', 'Ps': 'PSA', 'Prov': 'PRO', 'Eccl': 'ECC', 'Song': 'SNG',
        'Wis': 'WIS', 'Sir': 'SIR', 'Isa': 'ISA', 'Jer': 'JER', 'Lam': 'LAM', 'Bar': 'BAR', 'Ezek': 'EZK', 'Dan': 'DAN',
        'Hos': 'HOS', 'Joel': 'JOL', 'Amos': 'AMO', 'Obad': 'OBA', 'Jonah': 'JON', 'Mic': 'MIC', 'Nah': 'NAM', 'Hab': 'HAB',
        'Zeph': 'ZEP', 'Hag': 'HAG', 'Zech': 'ZEC', 'Mal': 'MAL', '1Macc': '1MA', '2Macc': '2MA', 'Matt': 'MAT', 'Mark': 'MRK',
        'Luke': 'LUK', 'John': 'JHN', 'Acts': 'ACT', 'Rom': 'ROM', '1Cor': '1CO', '2Cor': '2CO', 'Gal': 'GAL', 'Eph': 'EPH',
        'Phil': 'PHP', 'Col': 'COL', '1Thess': '1TH', '2Thess': '2TH', '1Tim': '1TI', '2Tim': '2TI', 'Titus': 'TIT',
        'Phlm': 'PHM', 'Heb': 'HEB', 'Jas': 'JAS', '1Pet': '1PE', '2Pet': '2PE', '1John': '1JN', '2John': '2JN',
        '3John': '3JN', 'Jude': 'JUD', 'Rev': 'REV', 'PrMan': 'MAN', '1Esd': '1ES', '2Esd': '2ES', 'AddPs': 'PS2',
        'EpLao': 'LAO', 'EpJer': 'LJE', 'AddEsth': 'ESG', 'PrAzar': 'S3Y', 'Sus': 'SUS', 'Bel': 'BEL', '3Macc': '3MA',
        '4Macc': '4MA', 'Ps151': 'PS2'}


@dataclass
class Unit:
    text: str
    heading: str = ''
    notes: list = field(default_factory=list)


def name(code):
    """A book's English name by its USFM id: Romans, Psalms, Tobit."""
    return BOOK_NAME.get(code) or usfm.EXTRA_NAMES.get(code) or septuagint.NAMES.get(code) or code


# Shorter names in a verse's own number, and the Septuagint's own books by their names there.
SHORT = {'SIR': 'Sirach', 'S3Y': 'Song of the Three', 'ESG': 'Additions to Esther', 'WIS': 'Wisdom'}
LXX_NAMES = {**SHORT, **septuagint.NAMES, 'SIR': 'Sirach', 'WIS': 'Wisdom'}


def label(code, chapter, verse, sub='', names=SHORT):
    """"Psalm 22:1", "Daniel 3:24", "Sirach 1 (before verse 1)", "1 Kings 2:35a"."""
    book = names.get(code) or name(code)
    if book == 'Psalms':
        book = 'Psalm'
    if not verse:
        return f'{book} {chapter} (before verse 1)'
    return f'{book} {chapter}:{verse}{sub}'


def labels(natives, names=SHORT):
    """Several of a text's verses as one number: "Psalm 9:22, Psalm 10:1"; a run in one chapter
    as "Sirach 1:1–1g"."""
    if len(natives) > 1 and len({(b, c) for b, c, _, _ in natives}) == 1:
        first, last = natives[0], natives[-1]
        return f'{label(*first, names=names)}–{last[2]}{last[3]}'
    return ', '.join(label(*n, names=names) for n in natives)


# ---------------------------------------------------------------- reading the files


def read_usfm_zip(path):
    """{(BOOK, chapter, verse, sub): Unit} from a zip of USFM books."""
    units = {}
    with zipfile.ZipFile(path) as z:
        for entry in sorted(z.namelist()):
            if not entry.lower().endswith(('.usfm', '.sfm')) or '__MACOSX' in entry:
                continue
            book = usfm.parse(z.read(entry).decode('utf-8-sig', errors='replace'))
            if book.code in septuagint.OTHER or not book.code:
                continue
            for (c, v, sub), verse in book.verses.items():
                if verse.text:
                    units[(book.code, c, v, sub)] = Unit(verse.text, verse.heading, list(verse.notes))
    return units


def kjv_layout_counts(folder):
    """[(book, [verses a chapter])] for the 66 books in the KJV's numbering (SWORD's default
    versification): from the KJV the translations load, else eBible.org's KJV."""
    kjv = septuagint.kjv_text(folder)
    if not kjv:
        return None
    counts = []
    for code in usfm.CANON:
        verses = kjv.get(code, {})
        chapters = max((c for c, _ in verses), default=0)
        counts.append((code, [max((v for c2, v in verses if c2 == c), default=0) for c in range(1, chapters + 1)]))
    if sum(sum(c) for _, c in counts) != 31102:
        return None
    return counts


def read_sword(folder, text, extract):
    """{(BOOK, chapter, verse, ''): Unit} from a SWORD Bible module (zText) in its zip."""
    folder = Path(folder)
    with zipfile.ZipFile(folder / text.path) as z:
        z.extractall(extract)
    if text.canon:
        ot, nt = sword.canon((folder / text.canon).read_text(encoding='utf-8', errors='replace'))
        ot = [(OSIS.get(b, b), c) for b, c in ot]
        nt = [(OSIS.get(b, b), c) for b, c in nt]
    else:
        counts = kjv_layout_counts(folder)
        if not counts:
            raise ValueError(f'{text.id} is numbered as the KJV, and no KJV is downloaded to read its numbering from')
        ot, nt = counts[:39], counts[39:]
    units = {}
    for testament, books in (('ot', ot), ('nt', nt)):
        for (book, c, v), markup in sword.read_bible(Path(extract) / text.module, testament, sword.verse_layout(books)).items():
            words, heading, notes = sword.bible_verse(markup)
            if not c or not words and not heading:
                continue
            if not v:
                continue  # a chapter's heading position: its words are milestones and titles
            units[(book, c, v, '')] = Unit(words, heading, notes)
    return units


def read_text(folder, text, scratch):
    path = Path(folder) / text.path
    if not path.exists() or text.canon and not (Path(folder) / text.canon).exists():
        return None
    if text.module:
        return read_sword(folder, text, Path(scratch) / text.id)
    return read_usfm_zip(path)


# ---------------------------------------------------------------- placing verses


def placed(units, rules, tradition):
    """Each unit's standard place (server.versification), Esther's parts named as the 66 books and
    the Apocrypha name them: {(BOOK, chapter, verse, sub): (BOOK, chapter, verse) or None}."""
    if not rules:
        return {k: versification.canonical(k[:3]) for k in units}
    bible = versification.Bible({k: u.text for k, u in units.items()})
    found = versification.place(bible, rules, tradition=tradition)
    return {k: versification.canonical(found[k][0]) if found.get(k) and found[k][0] else None if k in found else
            versification.canonical(k[:3]) for k in units}


def gather(units, places):
    """{standard place: [(native key, Unit)]} in the text's own order, a verse copied from
    elsewhere (no place) left out."""
    out = {}
    for key, unit in units.items():
        place = places.get(key)
        if place is None:
            continue
        out.setdefault(place, []).append((key, unit))
    return out


def merge(place, pieces):
    """One standard verse from the text's verses placed there: their words in order (each marked
    with its own number, "(9:23)", when there are several), headings and notes, and the text's
    own numbers when any differs from the standard's (else None)."""
    words, headings, notes, natives = [], [], [], []
    for (book, c, v, sub), unit in pieces:
        words.append(f'({c}:{v}{sub}) {unit.text}' if len(pieces) > 1 and v else unit.text)
        if unit.heading:
            headings.append(unit.heading)
        notes += unit.notes
        natives.append((book, c, v, sub))
    renumbered = any(n[:3] != place or n[3] for n in natives)
    return ' '.join(words), headings, notes, labels(natives) if renumbered else None


def load_text(db, folder, text, rules, scratch, log):
    """One text into `bible` (its verses in the 66 books) and `extra_verses` (the rest)."""
    units = read_text(folder, text, scratch)
    if not units:
        return 0
    places = placed(units, rules, text.tradition)
    bible_rows, numbers, extras = {}, [], {}
    for place, pieces in gather(units, places).items():
        book, c, v = place
        joined, headings, notes, native = merge(place, pieces)
        if book in BOOK_NAME:
            if text.only_extra:
                continue
            if v == 0:  # a psalm's title the text numbers as verse 1, or a prologue: the heading of verse 1
                bible_rows.setdefault((BOOK_NAME[book], c, 1), ['', [], []])[1].insert(0, joined)
                continue
            row = bible_rows.setdefault((BOOK_NAME[book], c, v), ['', [], []])
            row[0] = (row[0] + ' ' + joined).strip()
            row[1] += headings
            row[2] += notes
            if native:
                numbers.append((text.id, BOOK_NAME[book], c, v, native))
        else:
            extras[(book, c, v)] = (joined, '\n'.join(headings) or None, native)
    rows = [(text.id, b, c, v, t, '\n'.join(h) or None, json.dumps(n) if n else None)
            for (b, c, v), (t, h, n) in bible_rows.items() if t]
    db.executemany('INSERT INTO bible VALUES(?,?,?,?,?,?,?)', rows)
    db.executemany('INSERT OR REPLACE INTO bible_numbers VALUES(?,?,?,?,?)', numbers)
    db.executemany('INSERT INTO extra_verses VALUES(?,?,?,?,?,?,?)',
                   [(text.id, b, c, v, t, h, n) for (b, c, v), (t, h, n) in extras.items() if t])
    kind = 'apocrypha' if text.only_extra else 'translation'
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (text.id, kind, text.name, text.short, text.licence,
                                                             len(rows) + len(extras), text.order))
    books = len({b for _, b, *_ in rows})
    extra_books = sorted({b for b, _, _ in extras})
    log(f'{text.name}: {len(rows):,} verses in {books} of the 66 books'
        + (f', {len(numbers):,} numbered differently' if numbers else '')
        + (f'; {len(extras):,} verses outside them ({", ".join(extra_books)})' if extras else ''))
    return 1


def lxx_extras(db, folder, log):
    """The Septuagint's books outside the 66, placed at the KJV Apocrypha's numbering by aligning
    Brenton's English with the KJV's (Septuagint-only books keep their numbers), as rows of the
    Greek (LXXG), Brenton's English (LXX) and the updated English (LXXU)."""
    folder = Path(folder)
    paths = {k: folder / septuagint.EBIBLE[k] for k in ('greek', 'english', 'updated', 'kjv')}
    if not paths['greek'].exists() or not paths['english'].exists():
        return 0
    have = {r[0] for r in db.execute("SELECT id FROM sources WHERE id IN ('LXX','LXXG','LXXU')")}
    greek, english = septuagint.read_usfm(paths['greek']), septuagint.read_usfm(paths['english'])
    updated = septuagint.read_usfm(paths['updated']) if paths['updated'].exists() else {}
    kjv = septuagint.read_usfm(paths['kjv']) if paths['kjv'].exists() else {}
    # Standard book -> the Septuagint's book(s) (and chapter) its text is in.
    sources = {'TOB': [('TOB', None)], 'JDT': [('JDT', None)], 'WIS': [('WIS', None)], 'SIR': [('SIR', None)],
               'BAR': [('BAR', None), ('LJE', None)], '1MA': [('1MA', None)], '2MA': [('2MA', None)],
               '1ES': [('1ES', None)], 'MAN': [('MAN', None)], 'SUS': [('SUS', None)], 'BEL': [('BEL', None)],
               'ESG': [('ESG', None)], 'S3Y': [('DAG', 3)]}
    places = {}  # (lxx book, chapter, verse, sub) -> standard (book, chapter, verse)
    for standard, books in sources.items():
        target = {(c, v): t for (c, v, sub), t in kjv.get(standard, {}).items() if not sub}
        candidates = [(b, (c, f'{v}\t{sub}'), t) for b, chapter in books
                      for (c, v, sub), t in sorted(english.get(b, {}).items(), key=lambda x: (x[0][0], x[0][1], x[0][2]))
                      if chapter is None or c == chapter]
        if not target or not candidates:
            continue
        found = septuagint.align(target, candidates)
        matched = {}
        for (c, v), (b, (lc, key), _) in found.items():
            lv, sub = key.split('\t')
            matched[(b, lc, int(lv), sub)] = (standard, c, v)
        if standard in ('ESG', 'S3Y'):
            places.update(matched)  # the rest is canonical Esther or Daniel, in the map beside NASB95
            continue
        # A Septuagint verse without a match stays with the one before it (or after, at the start).
        order = [(b, lc, int(key.split('\t')[0]), key.split('\t')[1]) for b, (lc, key), _ in candidates]
        last = None
        pending = []
        for key in order:
            if key in matched:
                last = matched[key]
                for p in pending:
                    places[p] = last
                pending = []
                places[key] = last
            elif last:
                places[key] = last
            else:
                pending.append(key)
    for book, standard in (('3MA', '3MA'), ('4MA', '4MA')):
        for (c, v, sub) in english.get(book, {}):
            places[(book, c, v, sub)] = (standard, c, v)
    for (c, v, sub) in english.get('PSA', {}):
        if c == 151:
            places[('PSA', c, v, sub)] = ('PS2', 1, v)
    rows = []
    for source, units in (('LXXG', greek), ('LXX', english), ('LXXU', updated)):
        if source not in have or not units:
            continue
        gathered = {}
        for key, place in places.items():
            text = units.get(key[0], {}).get(key[1:])
            if text:
                gathered.setdefault(place, []).append((key, text))
        for (b, c, v), pieces in gathered.items():
            several = len(pieces) > 1
            text = ' '.join(f'({k[2]}{k[3]}) {t}' if several and (k[3] or (k[1], k[2]) != (c, v)) else t for k, t in pieces)
            renumbered = [k for k, _ in pieces if k[0] != b or (k[1], k[2]) != (c, v) or k[3]]
            native = labels([k for k, _ in pieces], LXX_NAMES) if renumbered else None
            rows.append((source, b, c, v, text, None, native))
    db.executemany('INSERT INTO extra_verses VALUES(?,?,?,?,?,?,?)', rows)
    if rows:
        log(f"The Septuagint's books outside the 66: {len({r[1] for r in rows})} books, "
            f"{sum(1 for r in rows if r[0] == 'LXX'):,} verses in Brenton's English")
    return 1 if rows else 0


def describe_extra_books(db):
    """`extra_books` for the books outside the 66 that some text has."""
    present = {r[0]: r[1] for r in db.execute('SELECT book, MAX(chapter) FROM extra_verses GROUP BY book')}
    rows = []
    for order, (code, group, status) in enumerate(EXTRA_BOOKS):
        if code in present:
            rows.append((code, name(code), group, order, present[code], status))
    db.executemany('INSERT OR REPLACE INTO extra_books VALUES(?,?,?,?,?,?)', rows)
    return len(rows)


def check_downloads(folder, log):
    """Says when an unversioned download differs from the one checked."""
    import hashlib
    for path, digest in CHECKED.items():
        file = Path(folder) / path
        if file.exists() and hashlib.sha256(file.read_bytes()).hexdigest() != digest:
            log(f'Note: {path} has changed since it was checked on 2026-10-07; check its text and licence.')


def load(db, folder, log, scratch=None):
    """Every text whose files are downloaded; returns parts loaded. `scratch` is a folder for
    SWORD modules to be unzipped into (a temporary one when not given)."""
    import tempfile
    db.executescript(SCHEMA)
    folder = Path(folder)
    check_downloads(folder, log)
    rules = versification.cached(folder)
    parts = 0
    with tempfile.TemporaryDirectory(dir=scratch) as temp:
        for text in TEXTS:
            if text.tradition != 'english' and not rules and (folder / text.path).exists():
                log(f'{text.name}: left out, since its numbering needs STEPBible’s TVTMS ({versification.PATH})')
                continue
            parts += load_text(db, folder, text, rules, temp, log)
    parts += lxx_extras(db, folder, log)
    books = describe_extra_books(db)
    if books:
        log(f'Books outside the 66: {books}')
    return parts


# ---------------------------------------------------------------- reading


def installed(db):
    return bool(db.execute("SELECT 1 FROM sqlite_master WHERE name='extra_books'").fetchone())


def numbers(db, source, book, chapter):
    """{verse: the text's own number} where a translation numbers a verse differently."""
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='bible_numbers'").fetchone():
        return {}
    return {r[0]: r[1] for r in db.execute('SELECT verse, native FROM bible_numbers WHERE source=? AND book=? AND chapter=?',
                                           (source, book, chapter))}


def extra_books(db):
    """The books outside the 66, in groups, each with the texts that have it."""
    if not installed(db):
        return []
    texts = {}
    for r in db.execute('''SELECT e.book, e.source, s.name, s.short, COUNT(*) FROM extra_verses e
                           LEFT JOIN sources s ON s.id=e.source GROUP BY e.book, e.source ORDER BY (CASE s.kind WHEN 'apocrypha' THEN 0 WHEN 'translation' THEN 1 ELSE 2 END), s.ord'''):
        texts.setdefault(r[0], []).append({'id': r[1], 'name': r[2] or r[1], 'short': r[3] or r[1], 'verses': r[4]})
    return [{'id': r[0], 'name': r[1], 'group': r[2], 'chapters': r[4], 'status': r[5], 'texts': texts.get(r[0], [])}
            for r in db.execute('SELECT id, name, grp, ord, chapters, status FROM extra_books ORDER BY ord')]


def find_extra_book(db, text):
    """An extra book by its id or name ("Tobit", "1 Macc", "Ecclesiasticus"); None if none."""
    wanted = ''.join(ch for ch in (text or '').lower() if ch.isalnum())
    if not wanted:
        return None
    best = None
    for book in extra_books(db):
        keys = {book['id'].lower(), ''.join(ch for ch in book['name'].lower() if ch.isalnum())}
        if book['id'] == 'SIR':
            keys.add('ecclesiasticus')
        if book['id'] == 'S3Y':
            keys |= {'songofthethree', 'prayerofazariah', 'azariah'}
        if book['id'] == 'ESG':
            keys |= {'restofesther', 'esthergreek'}
        if wanted in keys:
            return book
        if best is None and any(k.startswith(wanted) for k in keys):
            best = book
    return best


def extra_chapter(db, book, chapter, sources=None):
    """One chapter of a book outside the 66 in each text that has it: {book, chapter, verses:
    [{verse, texts: {source: {text, native}}}], texts: [{id, name, short, licence}]}."""
    rows = db.execute('''SELECT e.verse, e.source, e.text, e.native, e.heading FROM extra_verses e LEFT JOIN sources s ON s.id=e.source
                         WHERE e.book=? AND e.chapter=? ORDER BY e.verse, (CASE s.kind WHEN 'apocrypha' THEN 0 WHEN 'translation' THEN 1 ELSE 2 END), s.ord''', (book, chapter)).fetchall()
    used = []
    verses = {}
    for verse, source, text, native, heading in rows:
        if sources and source not in sources:
            continue
        if source not in used:
            used.append(source)
        verses.setdefault(verse, {})[source] = {'text': text, 'native': native, 'heading': heading}
    meta = {r[0]: {'id': r[0], 'name': r[1], 'short': r[2], 'licence': r[3]}
            for r in db.execute(f"SELECT id, name, short, licence FROM sources WHERE id IN ({','.join('?' * len(used))})", used)}
    return {'book': book, 'name': name(book), 'chapter': chapter,
            'texts': [meta.get(s, {'id': s, 'name': s, 'short': s, 'licence': ''}) for s in used],
            'verses': [{'verse': v, 'texts': t} for v, t in sorted(verses.items())]}
