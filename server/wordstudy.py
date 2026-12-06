"""Hebrew and Greek word study from STEPBible.org data (Tyndale House, Cambridge; CC BY 4.0):
TAHOT (the Hebrew Old Testament, Leningrad Codex) and TAGNT (the Greek New Testament), every word
tagged with its dictionary form, Strong's number and grammar, and the brief lexicons TBESH and
TBESG (abridged BDB; Abbott-Smith) for the meaning of each.

Reference data, not study content: it lives in `wordstudy.sqlite3` beside the study, is never
exported, and is loaded (again) from the folder the files were downloaded to:

    python3 -m server.wordstudy "~/Downloads/Words of Life data/STEPBible"

The words show per verse in English verse numbering, as NASB95 uses: TAHOT gives it first (the
Hebrew numbering follows in round brackets), TAGNT in square brackets where the Greek differs.
Psalm titles are verse 0. Greek words are those of the Nestle-Aland text NASB95 was translated
from; a verse with none (John 7:53–8:11, Mark 16:9–20) keeps the other editions' words.
"""
import argparse
import html
import os
import re
import sqlite3
import sys
from pathlib import Path

from server import word_parts

ATTRIBUTION = 'Hebrew and Greek from STEPBible.org (Tyndale House, Cambridge), CC BY 4.0'
STEP = ('Gen Exo Lev Num Deu Jos Jdg Rut 1Sa 2Sa 1Ki 2Ki 1Ch 2Ch Ezr Neh Est Job Psa Pro Ecc Sng Isa Jer Lam '
        'Ezk Dan Hos Jol Amo Oba Jon Mic Nam Hab Zep Hag Zec Mal Mat Mrk Luk Jhn Act Rom 1Co 2Co Gal Eph Php '
        'Col 1Th 2Th 1Ti 2Ti Tit Phm Heb Jas 1Pe 2Pe 1Jn 2Jn 3Jn Jud Rev').split()
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
BOOK = dict(zip(STEP, BOOKS))
# Book.chapter.verse, then other numberings: (Hebrew) in TAHOT; [English], (…) and {…} in TAGNT.
WORD_LINE = re.compile(r'^([1-3]?[A-Z][a-z]{1,2})\.(\d+)\.(\d+)([^#\t]*)#(\d+)=(\S*)')
ENGLISH = re.compile(r'\[(\d+)\.(\d+)\]')
MAIN = re.compile(r'\{([HG]\d{4}[A-Za-z]?)\}')
STRONG = re.compile(r'^[HG]\d{4}[A-Za-z]?$')


def database(home):
    return Path(home) / 'wordstudy.sqlite3'


def clean_definition(text):
    """The lexicons' light HTML as the app's own notation: line breaks, **bold**, *italic*, plain refs."""
    text = re.sub(r'<br\s*/?>', '\n', text, flags=re.I)
    text = re.sub(r'</?b>', '**', text, flags=re.I)
    text = re.sub(r'</?i>', '*', text, flags=re.I)
    text = re.sub(r'<[^>]+>', '', text)
    text = html.unescape(text).replace('__', '')
    text = re.sub(r'\*\*\s*\*\*', ' ', text)
    lines = [' '.join(line.split()) for line in text.split('\n')]
    return '\n'.join(line for line in lines if line).strip()


def parse_hebrew(line):
    """One TAHOT word line, or None."""
    m = WORD_LINE.match(line)
    if not m or m[1] not in BOOK:
        return None
    f = line.rstrip('\n').split('\t')
    if len(f) < 9:
        return None
    main = MAIN.search(f[4])
    strong = main[1] if main else (f[8].split('_')[0] if STRONG.match(f[8].split('_')[0]) else '')
    return dict(book=BOOK[m[1]], chapter=int(m[2]), verse=int(m[3]), position=int(m[5]), language='H',
                original=f[1].replace('/', '').replace('\\', ''), translit=f[2].replace('/', ''),
                gloss=' '.join(f[3].replace('/', ' ').split()), strong=strong, grammar=f[5])


def parse_greek(line):
    """One TAGNT word line, or None; `in_na` says whether it is in the Nestle-Aland text (a capital N)."""
    m = WORD_LINE.match(line)
    if not m or m[1] not in BOOK:
        return None
    f = line.rstrip('\n').split('\t')
    if len(f) < 5:
        return None
    greek, _, translit = f[1].partition('(')
    strong, _, grammar = f[3].partition('=')
    strong = strong.strip()
    if not STRONG.match(strong):
        return None
    english = ENGLISH.search(m[4])
    chapter, verse = (int(english[1]), int(english[2])) if english else (int(m[2]), int(m[3]))
    return dict(book=BOOK[m[1]], chapter=chapter, verse=verse, position=int(m[5]), language='G',
                original=greek.replace('[', '').replace(']', '').strip().rstrip(',.;:·'), translit=translit.rstrip(') ').strip(),
                gloss=' '.join(re.sub(r'^\[\d+\]\s*', '', f[2]).split()).rstrip(',.;:'), strong=strong, grammar=grammar.strip(),
                in_na='N' in m[6])


def parse_lexicon(line):
    f = line.rstrip('\n').split('\t')
    if len(f) < 8 or not re.match(r'^[HG]\d{4}', f[0]):
        return None
    strong = f[1].split()[0] if f[1].strip() else f[0]
    if not STRONG.match(strong):
        return None
    return dict(strong=strong, lemma=f[3].strip(), translit=f[4].strip(), morph=f[5].strip(), gloss=f[6].strip(),
                definition=clean_definition(f[7]))


def load(home, folder):
    """Replaces the word-study data with what's in `folder`. Returns counts."""
    folder = Path(folder).expanduser()
    hebrew = sorted(folder.glob('TAHOT*.txt'))
    greek = sorted(folder.glob('TAGNT*.txt'))
    lexicons = sorted(folder.glob('TBESH*.txt')) + sorted(folder.glob('TBESG*.txt'))
    if not hebrew or not greek or len(lexicons) < 2:
        raise ValueError('That folder needs the TAHOT, TAGNT, TBESH and TBESG files from STEPBible-Data')
    words, entries = [], {}
    for path in hebrew:
        with open(path, encoding='utf-8') as handle:
            words.extend(w for w in map(parse_hebrew, handle) if w)
    greek_words = []
    for path in greek:
        with open(path, encoding='utf-8') as handle:
            greek_words.extend(w for w in map(parse_greek, handle) if w)
    with_na = {(w['book'], w['chapter'], w['verse']) for w in greek_words if w['in_na']}
    words.extend(w for w in greek_words if w['in_na'] or (w['book'], w['chapter'], w['verse']) not in with_na)
    for path in lexicons:
        with open(path, encoding='utf-8') as handle:
            for entry in map(parse_lexicon, handle):
                if entry and entry['strong'] not in entries:
                    entries[entry['strong']] = entry
    # A meaning-level number the lexicon lacks (H0430J) takes the plain number's entry (H0430).
    for strong in {w['strong'] for w in words} - set(entries):
        base = entries.get(strong[:5])
        if base:
            entries[strong] = {**base, 'strong': strong}
    if len(words) < 1000 or len(entries) < 1000:
        raise ValueError('Too few words or lexicon entries; are these the STEPBible files?')
    target = database(home)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        db.executescript('''
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT,
              original TEXT, translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
            CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
            CREATE TABLE source(words INTEGER, entries INTEGER, attribution TEXT);''')
        keys = ['book', 'chapter', 'verse', 'position', 'language', 'original', 'translit', 'gloss', 'strong', 'grammar']
        db.executemany(f"INSERT INTO words VALUES({','.join('?' * len(keys))})", ([w[k] for k in keys] for w in words))
        db.executemany('INSERT INTO lexicon VALUES(?,?,?,?,?,?)',
                       ([e[k] for k in ['strong', 'lemma', 'translit', 'morph', 'gloss', 'definition']] for e in entries.values()))
        db.execute('CREATE INDEX words_verse ON words(book,chapter,verse)')
        db.execute('CREATE INDEX words_strong ON words(strong)')
        db.execute('INSERT INTO source VALUES(?,?,?)', (len(words), len(entries), ATTRIBUTION))
        # What each Greek word is built from, in plain words, and the checked verdicts (lane word-parts).
        uses = {}
        for w in words:
            uses[w['strong']] = uses.get(w['strong'], 0) + 1
        built = word_parts.write(db, entries, uses=uses)
        db.commit()
    finally:
        db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return {'words': len(words), 'entries': len(entries), 'parts': built['parts'], 'checked': built['checked'],
            'unshown': built['unshown']}


def installed(home):
    return database(home).exists()


def connect_words(home):
    db = sqlite3.connect(database(home))
    db.row_factory = sqlite3.Row
    return db


def lexicon_entry(words, strong):
    row = words.execute('SELECT * FROM lexicon WHERE strong=?', (strong,)).fetchone()
    if not row and strong[-1:].isalpha():  # a meaning-level number (H7225G) falls back to the plain one
        row = words.execute('SELECT * FROM lexicon WHERE strong=?', (strong[:5],)).fetchone()
    if not row and not strong[-1:].isalpha():  # a plain number (H7462) takes its most-used meaning (H7462B)
        row = words.execute('''SELECT l.* FROM lexicon l WHERE l.strong GLOB ? || '[A-Z]'
            ORDER BY (SELECT COUNT(*) FROM words w WHERE w.strong=l.strong) DESC LIMIT 1''', (strong,)).fetchone()
    return dict(row) if row else None


def verse_words(home, data):
    """The original-language words of verses (up to 10), each with its lexicon gloss."""
    if not installed(home):
        return {'installed': False, 'verses': []}
    book, chapter = data.get('book'), int(data.get('chapter'))
    start = int(data.get('start') or 1)
    end = int(data.get('end') or start)
    if not 0 <= start <= end or end - start > 9:
        raise ValueError('Choose up to 10 verses')
    words = connect_words(home)
    try:
        # A psalm's title (verse 0) comes with its first verse.
        rows = words.execute('''SELECT w.*,l.lemma,l.gloss AS lexical_gloss FROM words w LEFT JOIN lexicon l ON l.strong=w.strong
            WHERE w.book=? AND w.chapter=? AND w.verse BETWEEN ? AND ? ORDER BY w.verse,w.position''',
                             (book, chapter, 0 if start == 1 else start, end)).fetchall()
    finally:
        words.close()
    verses = {}
    for r in rows:
        verses.setdefault(r['verse'], []).append({k: r[k] for k in ['position', 'language', 'original', 'translit', 'gloss',
                                                                     'strong', 'grammar', 'lemma', 'lexical_gloss']})
    return {'installed': True, 'attribution': ATTRIBUTION,
            'verses': [{'verse': v, 'words': w} for v, w in sorted(verses.items())]}


def chapter_words(home, data):
    """Every original-language word of a chapter, verse by verse, for reading under the English
    (an interlinear view). A psalm's title is verse 0. Hebrew includes the Aramaic of Daniel and Ezra."""
    if not installed(home):
        return {'installed': False, 'verses': []}
    book, chapter = data.get('book'), int(data.get('chapter'))
    words = connect_words(home)
    try:
        rows = words.execute('''SELECT w.verse,w.position,w.language,w.original,w.translit,w.gloss,w.strong,w.grammar,l.lemma
            FROM words w LEFT JOIN lexicon l ON l.strong=w.strong
            WHERE w.book=? AND w.chapter=? ORDER BY w.verse,w.position''', (book, chapter)).fetchall()
    finally:
        words.close()
    verses = {}
    for r in rows:
        verses.setdefault(r['verse'], []).append({k: r[k] for k in ['position', 'original', 'translit', 'gloss',
                                                                     'strong', 'grammar', 'lemma']})
    return {'installed': True, 'attribution': ATTRIBUTION, 'language': rows[0]['language'] if rows else None,
            'verses': [{'verse': v, 'words': w} for v, w in sorted(verses.items())]}


def greek_lexicon(home):
    """Every Greek lexicon entry's Strong's number and dictionary form(s) ("ἄρρην, ἄρσην"), and every
    form a word takes in the Greek New Testament with its number, so the Greek a commentary cites
    from outside its verses (Vincent's ψυχή beside πνεῦμα) can open its word study."""
    if not installed(home):
        return {'installed': False, 'entries': [], 'forms': []}
    words = connect_words(home)
    try:
        rows = words.execute("SELECT strong,lemma FROM lexicon WHERE strong LIKE 'G%' AND lemma<>'' ORDER BY strong").fetchall()
        forms = words.execute("""SELECT DISTINCT original,strong FROM words WHERE language='G' AND strong<>''
            ORDER BY original,strong""").fetchall()
    finally:
        words.close()
    return {'installed': True, 'entries': [[r['strong'], r['lemma']] for r in rows],
            'forms': [[r['original'], r['strong']] for r in forms]}


PLACES = 20


def bsb_renderings(home, strong, order):
    """The native chart's complete BSB breakdown, without changing the web's legacy renderings."""
    from server import bsb, library, renderings
    empty = {'installed': False, 'total': 0, 'renderings': [], 'attribution': bsb.ATTRIBUTION}
    if not library.installed(home):
        return empty
    words = library.connect(home)  # read-only, even when the file is linked from a native cache
    try:
        if not bsb.installed(words):
            return empty
        # BSB has bare numbers only. Match the app's bsbRenderingBreakdown row order, including
        # original_order rather than English position: it decides first-seen ties and spellings.
        rows = words.execute('''SELECT book,chapter,verse,english FROM bsb_words WHERE strong=?
            ORDER BY book,chapter,verse,original_order''', (strong[:5],)).fetchall()
        grouped = renderings.breakdown(rows, order) or {'total': 0, 'renderings': []}
        # A common word has thousands of verses (אֱלֹהִים: 2,351): give each rendering its verse
        # count and its first PLACES verses, so Claude's word_study stays small.
        for r in grouped['renderings']:
            r['verses'] = len(r['places'])
            r['places'] = r['places'][:PLACES]
        return {**empty, 'installed': True, **grouped}
    finally:
        words.close()


def compared(home, strong, bibles):
    """Side by side (server/bible_renderings.compare) for the Bibles asked for ("ESV,NIV" or a list),
    or None when none were asked for."""
    if not bibles:
        return None
    from server import bible_renderings
    names = bibles.split(',') if isinstance(bibles, str) else list(bibles)
    return bible_renderings.compare(home, strong, names)


def bible_renderings(home, strong):
    """How NASB95, the ESV and the NIV render the word (renderings.sqlite3, server/bible_renderings.py):
    {bible: {total, renderings: [{english, count}], attribution}}; {} without the file. Counts only
    the occurrences each Bible's words are linked to, so a total can be under the word's own."""
    from server import bible_renderings as renderings
    found = {}
    path = Path(home) / renderings.FILE_NAME
    if not path.exists():
        return found
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        sources = {b: a for b, a in db.execute('SELECT bible, attribution FROM source')}
    finally:
        db.close()
    for bible in renderings.BIBLES:
        if bible not in sources:
            continue
        counts, total = renderings.renderings_of(home, strong, bible)
        found[bible] = {'total': total, 'renderings': [{'english': e, 'count': n} for e, n in counts.items()],
                        'attribution': sources[bible]}
    return found


def word_study(study, home, data):
    """One Strong's number: its lexicon entry, how often and where it occurs (with your library's
    text), its STEPBible glosses, grouped BSB renderings, and your notes on those verses."""
    if not installed(home):
        return {'installed': False}
    m = re.match(r'^([HG])(\d{1,4})([A-Z]?)$', str(data.get('strong') or '').strip().upper())
    if not m:
        raise ValueError('Give a Strong’s number such as H7225 or G0025')
    strong = f'{m[1]}{int(m[2]):04d}{m[3]}'
    offset = max(0, int(data.get('offset') or 0))
    limit = min(100, int(data.get('limit') or 25))
    words = connect_words(home)
    try:
        entry = lexicon_entry(words, strong)
        # A bare number (G0025) takes in all its meanings (G0025, G0025A…); a full one only itself.
        match = 'strong=?' if strong[-1].isalpha() else "(strong=? OR (strong GLOB ? || '[A-Z]'))"
        params = (strong,) if strong[-1].isalpha() else (strong, strong)
        found = words.execute(f'''SELECT book,chapter,verse,COUNT(*) AS times,GROUP_CONCAT(gloss,' | ') AS glosses
            FROM words WHERE {match} GROUP BY book,chapter,verse''', params).fetchall()
        glosses = words.execute(f'''SELECT gloss,COUNT(*) AS n FROM words WHERE {match} GROUP BY gloss
            ORDER BY n DESC LIMIT 12''', params).fetchall()
    finally:
        words.close()
    order = {r[0]: r[1] for r in study.execute('SELECT book,MIN(book_order) FROM chapters GROUP BY book')}
    found = sorted(found, key=lambda r: (order.get(r['book'], 99), r['chapter'], r['verse']))
    page = []
    for r in found[offset:offset + limit]:
        text = study.execute("SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse=? AND missing=0",
                             (r['book'], r['chapter'], max(1, r['verse']))).fetchone()
        page.append({'book': r['book'], 'chapter': r['chapter'], 'verse': r['verse'], 'times': r['times'],
                     'glosses': r['glosses'], 'text': text[0] if text else None})
    places = {(r['book'], r['chapter'], r['verse']) for r in found}
    notes = [dict(n) for n in study.execute('''SELECT n.id,n.book,n.chapter,n.start,n.end,n.quote,r.body FROM notes n
        JOIN revisions r ON r.id=n.revision WHERE n.deleted_at IS NULL''')
             if any((n['book'], n['chapter'], v) in places for v in range(n['start'], n['end'] + 1))]
    return {'installed': True, 'strong': strong, 'entry': entry, 'verses': len(found),
            'occurrences': sum(r['times'] for r in found), 'glosses': [dict(g) for g in glosses],
            'bsb_renderings': bsb_renderings(home, strong, order),
            'bible_renderings': bible_renderings(home, strong),
            'compare': compared(home, strong, data.get('compare')),
            'page': page, 'offset': offset, 'notes': notes, 'attribution': ATTRIBUTION}


def main(argv=None):
    parser = argparse.ArgumentParser(description='Load STEPBible Hebrew and Greek word data into Words of Life.')
    parser.add_argument('folder', type=Path, help='the folder with the TAHOT, TAGNT, TBESH and TBESG files')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    counts = load(home, args.folder)
    print(f"Loaded {counts['words']:,} Hebrew and Greek words and {counts['entries']:,} lexicon entries. {ATTRIBUTION}.")
    print(f"Built from: {counts['parts']:,} Greek words with parts, {counts['checked']} checked.")
    if counts['unshown']:
        print(f"Checked words now shown without parts (fix shared/word-parts-checked.json): {', '.join(counts['unshown'])}")
    return 0


if __name__ == '__main__':
    sys.exit(main())
