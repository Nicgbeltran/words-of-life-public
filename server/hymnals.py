"""Two more hymn books for the library's hymns (server/media.py's `hymns` and `hymn_refs`), words
only, each a collection with its printed numbers and metres:

- *Hymns for the Little Flock*, the 1881 edition (Darby's revision), 341 hymns and an appendix of
  85 (1A–85A), from STEM Publishing's pages (stempublishing.com/hymns/1881): the hymns as
  printed, alternate and later stanzas kept, each hymn's metre, and the few Scripture
  references the edition prints ("Rev. 7."). STEM's first-line index checks the import. Frank
  Wallace's history of the book carries its own copyright notice and is left out.
- The Scottish Metrical Psalter (1650) with its doxologies, and the Translations and Paraphrases
  (1781) with their five hymns, from CCEL's edition: each Psalm's versions (Psalm 6 in L.M. and
  C.M.; Psalm 119 in its 22 parts) and each paraphrase's passage.

    python3 -m server.opendata "$HOME/Downloads/Words of Life data"
    python3 -m server.library "$HOME/Downloads/Words of Life data"
"""
import difflib
import html
import re
from pathlib import Path

from server.references import parse_reference
from server.wordstudy import BOOKS

STEM_1881 = 'https://www.stempublishing.com/hymns/'
LITTLE_FLOCK_PAGES = [f'Dv1881_{n}.htm' for n in range(1, 10)]
DOWNLOADS = {'STEM/little-flock-1881/index.html': STEM_1881 + '1881/index.html',
             **{f'STEM/little-flock-1881/{page}': STEM_1881 + f'data/{page}' for page in LITTLE_FLOCK_PAGES},
             'CCEL/scotpsalter.xml': 'https://ccel.org/ccel/anonymous/scotpsalter.xml'}
# (id, name, short name, licence, order in the Hymns page)
LITTLE_FLOCK = ('little-flock-1881', 'Hymns for the Little Flock (1881)', 'Little Flock',
                'Public domain (1881); STEM Publishing’s edition (stempublishing.com/hymns/1881), free for personal study, '
                'not to be republished. Words only; Frank Wallace’s history of the book is left out (its own copyright '
                'notice)', 1)
PSALTER = ('scottish-psalter', 'The Scottish Metrical Psalter (1650)', 'Scottish Psalter',
           'Public domain (1650); CCEL’s edition (ccel.org, from the Online Bible text of The Psalms and Church Hymnary, '
           '1973), free for personal use. Words only, with the doxologies', 2)
PARAPHRASES = ('scottish-paraphrases', 'Translations and Paraphrases (1781)', 'Paraphrases',
               'Public domain (1781); CCEL’s edition (ccel.org), free for personal use. Words only, with the five hymns '
               'printed after them', 3)
# A line that is only a reference ("Rev. 7."), as the Little Flock prints a few.
REFERENCE_LINE = re.compile(r'^((?:[1-3]\s?)?[A-Z][a-z]+)\.?\s+(\d+)(?::(\d+)(?:\s*[-–]\s*(\d+))?)?\.?$')


def counts():
    return [(b, 150) for b in BOOKS]


def position(chapter, verse):
    return int(chapter) * 1000 + int(verse)


def page_text(path):
    """STEM's pages are UTF-8, but three were saved as Windows-1252."""
    data = Path(path).read_bytes()
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError:
        return data.decode('cp1252')


def reference_line(line):
    """(book, start, finish) for a line that is only a reference ("Rev. 7."), else None."""
    m = REFERENCE_LINE.match(line.strip())
    if not m:
        return None
    parsed = parse_reference(f'{m[1]} {m[2]}', counts())
    if not parsed or 'ref' not in parsed:
        return None
    book, chapter = parsed['ref']['book'], int(m[2])
    if m[3]:
        return book, position(chapter, m[3]), position(chapter, m[4] or m[3])
    return book, position(chapter, 1), position(chapter, 999)


def first_line(stanzas):
    """The hymn's first line as an index gives it: headings ("THE CHURCH") and references skipped,
    a trailing comma or colon dropped."""
    for stanza in stanzas:
        for line in stanza.split('\n'):
            words = line.strip()
            if not words or reference_line(words) or (words.isupper() and len(words) > 2) or words.endswith(':') and words.isupper():
                continue
            return re.sub(r'[,;:—–-]+$', '', words).strip()
    return ''


def number_order(number):
    """1–341, then the appendix's 1A–85A."""
    m = re.fullmatch(r'(\d+)(A?)', number)
    return int(m[1]) + (1000 if m[2] else 0) if m else 9999


def read_little_flock(folder):
    """[{number, metre, stanzas, refs, first_line}] in printed order, from STEM's nine pages."""
    hymns = []
    for page in LITTLE_FLOCK_PAGES:
        path = Path(folder) / 'STEM' / 'little-flock-1881' / page
        if not path.exists():
            return []
        text = page_text(path)
        anchors = list(re.finditer(r'<a name="(\d+A?)">\s*\d+A?\s*</a>', text))
        for i, m in enumerate(anchors):
            end = anchors[i + 1].start() if i + 1 < len(anchors) else text.find('</div>', m.end())
            hymns.append(read_hymn(m[1], text[m.end():end if end > 0 else len(text)]))
    return hymns


def read_hymn(number, markup):
    """One hymn from its anchor to the next: the metre after the number, then its lines; an empty
    paragraph between stanzas."""
    markup = ' '.join(markup.split())  # the page's own line wrapping isn't a line break
    markup = re.sub(r'<p\b[^>]*>\s*(?:&nbsp;|\s|<b>\s*</b>|<span[^>]*>\s*</span>)*</p>', '\x01', markup)
    markup = re.sub(r'<br\s*/?>|</p>', '\n', markup, flags=re.I)
    markup = re.sub(r'<[^>]+>', '', markup)
    text = html.unescape(markup).replace('\xa0', ' ')
    head, _, rest = text.partition('\n')
    metre = ' '.join(head.split())
    stanzas = []
    for chunk in rest.split('\x01'):
        lines = [' '.join(line.split()) for line in chunk.split('\n')]
        lines = [line for line in lines if line]
        if lines:
            stanzas.append('\n'.join(lines))
    # Hymn 298's refrain has its own metre, printed under the hymn's.
    if stanzas and re.fullmatch(r'Refrain [\d.]+', stanzas[0]):
        metre = f'{metre}; refrain {stanzas.pop(0).split(" ", 1)[1]}'
    refs = [r for s in stanzas for line in s.split('\n') if (r := reference_line(line))]
    return {'number': number, 'metre': metre.rstrip(), 'stanzas': stanzas, 'refs': refs, 'first_line': first_line(stanzas)}


def first_line_index(folder):
    """STEM's index of first lines: [(first line, hymn number)], to check the import by."""
    path = Path(folder) / 'STEM' / 'little-flock-1881' / 'index.html'
    if not path.exists():
        return []
    text = page_text(path)
    return [(' '.join(html.unescape(re.sub(r'<[^>]+>', '', m[2])).split()), m[1])
            for m in re.finditer(r'<a href="\.\./data/Dv1881_\d\.htm#(\d+A?)">(.*?)</a>', text, re.S)]


def letters(text):
    """Only the letters, "Oh" as "O" and "ev'ry" as "every": the index and the pages spell them differently."""
    text = re.sub(r"\bev'ry\b", 'every', text.lower())
    return re.sub(r'[^a-z]', '', re.sub(r'\boh\b', 'o', text))


def check_index(hymns, index):
    """Index entries whose hymn is missing, or whose words aren't (nearly) the start of one of its lines."""
    by_number = {h['number']: h for h in hymns}
    problems = []
    for words, number in index:
        hymn = by_number.get(number)
        wanted = letters(words)[:14]
        if not hymn:
            problems.append(f'{number} ({words}): not in the pages')
            continue
        lines = [letters(line)[:len(wanted)] for s in hymn['stanzas'] for line in s.split('\n')]
        if not any(difflib.SequenceMatcher(None, wanted, line).ratio() >= 0.8 for line in lines):
            problems.append(f'{number} ({words}): first line not found')
    return problems


# ------------------------------------------------------------------- The Scottish Psalter (CCEL)

def ccel_lines(markup):
    """A ThML stanza's lines: the Psalm's verse numbers (<sup>) left out."""
    lines = []
    for line in re.findall(r'<l\b[^>]*>(.*?)</l>', markup, re.S):
        line = re.sub(r'<small\b[^>]*>\s*<sup>\d+</sup>\s*</small>', '', line)
        words = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', line)).split())
        if words:
            lines.append(words)
    return '\n'.join(lines)


def read_scottish(folder, osis_range):
    """{collection id: [{number, title, metre, stanzas, refs, first_line, credits}]}: the Psalms
    (with their doxologies) and the Paraphrases (with their hymns), in printed order."""
    path = Path(folder) / 'CCEL' / 'scotpsalter.xml'
    if not path.exists():
        return {}
    text = path.read_text(encoding='utf-8')
    found = {PSALTER[0]: [], PARAPHRASES[0]: []}
    for m in re.finditer(r'<div2\b[^>]*\bid="([PDRH])(\d+)"[^>]*>(.*?)</div2>', text, re.S):
        kind, n, body = m[1], int(m[2]), m[3]
        hymn = re.search(r'<hymn\b([^>]*)>', body)
        attrs = hymn[1] if hymn else ''
        title_attr = html.unescape((re.search(r'\btitle="([^"]*)"', attrs) or [None, ''])[1])
        first = html.unescape((re.search(r'\bfirstline="([^"]*)"', attrs) or [None, ''])[1]).strip()
        metre = (re.search(r'<meter\b[^>]*\bstandard="([^"]*)"', body) or [None, ''])[1]
        refs = []
        for osis in re.findall(r'<scripCom\b[^>]*\bosisRef="([^"]+)"', body):
            for part in osis.split():
                r = osis_range(part)
                if r:
                    refs.append(r)
        stanzas = [s for s in (ccel_lines(v) for v in re.findall(r'<verse\b[^>]*>(.*?)</verse>', body, re.S)) if s]
        argument = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', (re.search(r'<argument\b[^>]*>(.*?)</argument>', body, re.S)
                                                                    or [None, ''])[1])).split())
        author = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', (re.search(r'<author\b[^>]*>(.*?)</author>', body, re.S)
                                                                  or [None, ''])[1])).split())
        version = (re.search(r'<h4\b[^>]*>(.*?)</h4>', body, re.S) or [None, ''])[1]
        version = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', version)).split())
        if kind == 'P':
            psalm = re.match(r'Psalm (\d+)(?:, ([^:]+))?:', title_attr)
            number = psalm[1] if psalm else str(n)
            label = psalm[2] if psalm and psalm[2] else ''
            if label.startswith('Part'):
                part = label.split()[1]
                verses = refs[0] if refs else None
                span = f', verses {verses[1] % 1000}–{verses[2] % 1000}' if verses and verses[2] % 1000 != 999 else ''
                title = f'Psalm {number}, part {part}{span}'
            elif label:
                # "First Version (S.M.)" as printed above it, else the title's "S.M."
                which = re.sub(r'^(\w+) Version', lambda t: f'{t[1].lower()} version', version) if version else label
                title = f'Psalm {number}, {which}'
            else:
                title = f'Psalm {number}'
            found[PSALTER[0]].append(dict(number=number, title=title, metre=metre, stanzas=stanzas, refs=refs,
                                          first_line=first, credits=argument))
        elif kind == 'D':
            label = re.match(r'\d+: ([^:]+):', title_attr)
            # The doxology's metre as printed ("L.M.", "6 6 6 6 D.").
            printed = re.sub(r'(\d)\s+(?=\d|D)', r'\1.', label[1]).strip() if label else metre
            found[PSALTER[0]].append(dict(number=f'D{n}', title=f'Doxology {n}', metre=printed, stanzas=stanzas, refs=[],
                                          first_line=first, credits=''))
        elif kind == 'R':
            passage = (re.search(r'<scripCom\b[^>]*\bpassage="([^"]+)"', body) or [None, ''])[1]
            found[PARAPHRASES[0]].append(dict(number=str(n), title=f'Paraphrase {n}' + (f' ({passage})' if passage else ''),
                                              metre=metre, stanzas=stanzas, refs=refs, first_line=first, credits=''))
        else:
            found[PARAPHRASES[0]].append(dict(number=f'H{n}', title=f'Hymn {n}', metre=metre, stanzas=stanzas, refs=[],
                                              first_line=first, credits=f'Words: {author}' if author else ''))
    return found


def insert(db, collection, hymns):
    """The collection's hymns into `hymns` and `hymn_refs`, in printed order; returns how many."""
    for order, h in enumerate(hymns):
        cur = db.execute('INSERT INTO hymns(title,text,credits,copyright,score,collection,number,ord,metre,first_line) '
                         'VALUES(?,?,?,?,?,?,?,?,?,?)',
                         (h.get('title') or h['first_line'], '\n\n'.join(h['stanzas']), h.get('credits', ''), 'public domain.',
                          None, collection, h['number'], order, h['metre'], h['first_line']))
        db.executemany('INSERT INTO hymn_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(h['refs'])])
    return len(hymns)


# ----------------------------------------------------------------------------------- reading

# What a lookup may call each collection: "Little Flock 123", "LF 27A", "Psalter 23", "Paraphrase 2".
COLLECTION_WORDS = {
    'little-flock-1881': ['little flock 1881', 'little flock', 'littleflock', 'lf', 'little-flock-1881', 'little-flock'],
    'scottish-psalter': ['scottish metrical psalter', 'scottish psalter', 'metrical psalter', 'psalter', 'psalm', 'psalms',
                         'scottish-psalter', 'sp'],
    'scottish-paraphrases': ['scottish paraphrases', 'translations and paraphrases', 'paraphrases', 'paraphrase',
                             'scottish-paraphrases'],
    'open-hymnal': ['open hymnal', 'openhymnal', 'open-hymnal', 'oh'],
}


def collection_named(text):
    """A collection's id from what someone calls it, or None."""
    wanted = ' '.join((text or '').lower().replace('’', "'").split())
    for cid, words in COLLECTION_WORDS.items():
        if wanted in words:
            return cid
    return None


def lookup(text):
    """("little-flock-1881", "123") for "Little Flock 123", ("scottish-psalter", "23") for "Psalter
    23", ("scottish-paraphrases", "2") for "Paraphrase 2"; None when it isn't a collection and number."""
    m = re.fullmatch(r'\s*(.*?)[\s#]*(\d+[Aa]?|[DdHh]\d+)\s*', text or '')
    if not m or not m[1].strip():
        return None
    cid = collection_named(m[1])
    return (cid, m[2].upper()) if cid else None


def connect(home):
    from server import library
    return library.connect(home) if library.installed(home) else None


def has_collections(db):
    return any(r[1] == 'collection' for r in db.execute('PRAGMA table_info(hymns)'))


def row_of(r, names):
    return {'id': r['id'], 'collection': r['collection'], 'collection_name': names.get(r['collection'], ''),
            'number': r['number'] or '', 'title': r['title'], 'first_line': r['first_line'] or '', 'metre': r['metre'] or ''}


COLUMNS = 'id,title,collection,number,metre,first_line'


def columns(db):
    """The hymn's columns, as a library built before collections has them too (all the Open Hymnal's)."""
    return COLUMNS if has_collections(db) else "id,title,'open-hymnal' AS collection,NULL AS number,NULL AS metre,NULL AS first_line"


def listing(home, query='', collection=None, number=None, limit=60):
    """The collections with their counts, and the hymns asked for: by collection and number
    ("Little Flock 123", or --collection with --number), else by words in the title or text,
    else a collection in printed order."""
    db = connect(home)
    if not db:
        return {'installed': False, 'collections': [], 'hymns': []}
    try:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE name='hymns'").fetchone():
            return {'installed': False, 'collections': [], 'hymns': []}
        sources = [dict(r) for r in db.execute("SELECT id,name,short,licence,rows FROM sources WHERE kind='hymns' ORDER BY ord")]
        names = {s['id']: s['short'] for s in sources}
        if not has_collections(db):
            # A library built before collections: everything is the Open Hymnal's.
            rows = db.execute(f'SELECT {columns(db)} FROM hymns WHERE title LIKE ? OR text LIKE ? ORDER BY title LIMIT ?',
                              (f'%{query}%', f'%{query}%', limit)).fetchall() if query or collection else []
            return {'installed': True, 'collections': sources, 'hymns': [row_of(r, names) for r in rows]}
        found = lookup(query) if query else None
        if collection and not collection_named(collection) and collection not in names:
            raise ValueError(f'No hymn collection “{collection}”: ' + ', '.join(s['short'] for s in sources))
        cid = collection_named(collection) if collection else None
        if found or (cid and number):
            cid, number = found or (cid, str(number).upper())
            rows = db.execute(f'SELECT {COLUMNS} FROM hymns WHERE collection=? AND number=? ORDER BY ord', (cid, number)).fetchall()
        elif query:
            like = f'%{query}%'
            rows = db.execute(f'SELECT {COLUMNS} FROM hymns WHERE (? IS NULL OR collection=?) AND (title LIKE ? OR text LIKE ?) '
                              'ORDER BY title LIKE ? DESC, collection, ord LIMIT ?', (cid, cid, like, like, like, limit)).fetchall()
        elif cid:
            rows = db.execute(f'SELECT {COLUMNS} FROM hymns WHERE collection=? ORDER BY ord LIMIT ?', (cid, limit)).fetchall()
        else:
            rows = []
        return {'installed': True, 'collections': sources, 'hymns': [row_of(r, names) for r in rows]}
    finally:
        db.close()


def hymn(study, home, ident):
    """One hymn in full: its words, number, metre, collection and licence, and its passages in NASB95."""
    from server import library
    db = connect(home)
    if not db:
        raise ValueError('The open library is not loaded')
    try:
        r = db.execute(f'SELECT {columns(db)},text,credits,copyright FROM hymns WHERE id=?', (int(ident),)).fetchone()
        if not r:
            raise ValueError(f'No hymn {ident}')
        source = db.execute('SELECT name,short,licence FROM sources WHERE id=?', (r['collection'],)).fetchone()
        refs = db.execute('SELECT book,start,finish FROM hymn_refs WHERE hymn=? ORDER BY rowid', (r['id'],)).fetchall()
    finally:
        db.close()
    return {'id': r['id'], 'title': r['title'], 'collection': r['collection'], 'collection_name': source['name'] if source else '',
            'number': r['number'] or '', 'metre': r['metre'] or '', 'first_line': r['first_line'] or '',
            'stanzas': [s for s in (r['text'] or '').split('\n\n') if s], 'credits': r['credits'] or '',
            'copyright': r['copyright'] or '', 'licence': source['licence'] if source else '',
            'passages': [library.passage(study, x['book'], x['start'], x['finish'], most=3) for x in refs]}


def for_passage(home, book, start, finish):
    """Hymns from every collection that draw on these verses (positions), each collection's in its order."""
    db = connect(home)
    if not db:
        return []
    try:
        names = {r['id']: r['short'] for r in db.execute("SELECT id,short FROM sources WHERE kind='hymns'")}
        order = 'collection, ord, title' if has_collections(db) else 'title'
        rows = db.execute(f'SELECT {columns(db)} FROM hymns WHERE id IN (SELECT hymn FROM hymn_refs WHERE book=? AND start<=? '
                          f'AND finish>=?) ORDER BY {order}', (book, finish, start)).fetchall()
        return [row_of(r, names) for r in rows]
    finally:
        db.close()


def load(db, folder, log, osis_range):
    """The Little Flock and the Scottish Psalter and Paraphrases; returns how many collections loaded.
    The hymns table is media.py's, with its collection columns."""
    loaded = 0
    hymns = read_little_flock(folder)
    if hymns:
        problems = check_index(hymns, first_line_index(folder))
        for p in problems[:10]:
            log(f'  Little Flock index: {p}')
        n = insert(db, LITTLE_FLOCK[0], hymns)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (LITTLE_FLOCK[0], 'hymns', *LITTLE_FLOCK[1:4], n, LITTLE_FLOCK[4]))
        log(f'{LITTLE_FLOCK[1]}: {n} hymns ({sum(1 for h in hymns if h["number"].endswith("A"))} in the appendix), '
            f'{len(problems)} index entries unmatched')
        loaded += 1
    scottish = read_scottish(folder, osis_range)
    for meta in (PSALTER, PARAPHRASES):
        found = scottish.get(meta[0]) or []
        if found:
            n = insert(db, meta[0], found)
            db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (meta[0], 'hymns', *meta[1:4], n, meta[4]))
            log(f'{meta[1]}: {n}')
            loaded += 1
    return loaded
