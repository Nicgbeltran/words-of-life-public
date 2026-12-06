"""The unabridged Brown–Driver–Briggs Hebrew and Aramaic lexicon and the full Liddell–Scott–Jones
entries for the Greek of the Bible, for word studies (server/language.py keeps them).

BDB: unfoldingWord's *Brown-Driver-Briggs-Enhanced* (github.com/unfoldingWord/Brown-Driver-Briggs-
Enhanced, pinned commit), one HTML file an entry with its senses, subsenses and stems marked, the
Aramaic part, pictures of words in scripts not yet in Unicode, and its BDB→Strong's mapping (many to
many). BDB is public domain; the repository's "changes and additions … are released under a CC BY
license" (no version given), with a link to it asked for.

LSJ: STEPBible's TFLSJ (Translators Formatted full LSJ Bible lexicon, files 0-5624 and extra; CC BY
4.0, Tyndale House Cambridge): the full LSJ entry for each word of the Greek Bible by extended
Strong's number, abbreviations expanded, each citation folded under the date of its earliest source.
"""
import csv
import json
import html
import io
import re
import tarfile
import urllib.parse
from html.parser import HTMLParser
from pathlib import Path

from server import language
from server.references import find_book
from server.wordstudy import BOOKS, STEP

BDB_COMMIT = '5a7a632d6923641c4a71dbf23df719711e3d2041'
BDB_FILE = f'unfoldingWord/BDB/Brown-Driver-Briggs-Enhanced-{BDB_COMMIT[:7]}.tar.gz'
STEP_COMMIT = '1f3423d42400f59f1f30fe08f74e38fcd3bbf7bc'
LSJ_FILES = ['TFLSJ  0-5624 - Translators Formatted full LSJ Bible lexicon - STEPBible.org CC BY.txt',
             'TFLSJ extra - Translators Formatted full LSJ Bible lexicon - STEPBible.org CC BY.txt']
DOWNLOADS = {
    BDB_FILE: f'https://codeload.github.com/unfoldingWord/Brown-Driver-Briggs-Enhanced/tar.gz/{BDB_COMMIT}',
    **{f'STEPBible/Lexicons/{name}': f'https://raw.githubusercontent.com/STEPBible/STEPBible-Data/{STEP_COMMIT}/Lexicons/'
       + urllib.parse.quote(name) for name in LSJ_FILES},
}
BDB_NAME = 'Brown–Driver–Briggs Hebrew and English Lexicon (unabridged)'
BDB_LICENCE = ('Public domain (1906). unfoldingWord’s Brown-Driver-Briggs-Enhanced (senses, stems and Strong’s numbers '
               f'marked): “All changes and additions to the lexicon are released under a CC BY license” '
               f'(github.com/unfoldingWord/Brown-Driver-Briggs-Enhanced, commit {BDB_COMMIT[:7]}). Its editors’ '
               '“checking needed” and “wrong reference removed” marks are left out, and Hebrew verse numbers are '
               'given as NASB95 numbers them')
LSJ_NAME = 'Liddell–Scott–Jones Greek–English Lexicon (full entries for the Greek of the Bible)'
LSJ_LICENCE = ('CC BY 4.0: STEPBible.org, Tyndale House Cambridge (TFLSJ, the full LSJ from Perseus, formatted, its '
               'abbreviations expanded and dates added to its authors; github.com/STEPBible/STEPBible-Data, commit '
               f'{STEP_COMMIT[:7]}). Changes here: its citations are folded under their dates, and the New Testament '
               'references among them are links')

BIBLE = [(b, 999) for b in BOOKS]
# Abbreviations the shared aliases don't know.
EXTRA_BOOKS = {'philp': 'Philippians', 'philm': 'Philemon', 'thes': None, **{c.lower(): b for c, b in zip(STEP, BOOKS)}}


def book_named(name):
    found = EXTRA_BOOKS.get(name.lower())
    if found:
        return found
    hit = find_book(name, BIBLE)
    return hit[0] if hit else None


# ---------------------------------------------------------------- HTML as a tree


class Node:
    __slots__ = ('tag', 'attrs', 'children')

    def __init__(self, tag, attrs=None):
        self.tag, self.attrs, self.children = tag, dict(attrs or {}), []

    def text(self):
        return ''.join(c if isinstance(c, str) else c.text() for c in self.children)


VOID = {'br', 'hr', 'img', 'link', 'meta', 'input', 'lb'}


class TreeParser(HTMLParser):
    """Lenient HTML to a tree: unknown tags kept, an end tag with no open match ignored, an end
    tag closing whatever was left open inside it."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = Node('root')
        self.stack = [self.root]

    def handle_starttag(self, tag, attrs):
        node = Node(tag, attrs)
        self.stack[-1].children.append(node)
        if tag not in VOID and not tag.startswith('placeholder'):
            self.stack.append(node)

    def handle_startendtag(self, tag, attrs):
        self.stack[-1].children.append(Node(tag, attrs))

    def handle_endtag(self, tag):
        for i in range(len(self.stack) - 1, 0, -1):
            if self.stack[i].tag == tag:
                del self.stack[i:]
                return

    def handle_data(self, data):
        self.stack[-1].children.append(data)


def tree(markup):
    parser = TreeParser()
    parser.feed(markup)
    parser.close()
    return parser.root


# ---------------------------------------------------------------- BDB

BOLD = {'primary', 'gloss', 'b', 'section', 'stem', 'sense', 'hgloss', 'glos', 'glopss', 'priamry', 'big', 'ste'}
ITALIC = {'highlight', 'conj', 'pos', 'meta', 'note', 'transliteration', 'i', 'namemng', 'namemmng'}
DROPPED = {'checkingneeded', 'wrongreferenceremoved', 'entry', 'h1', 'head', 'language', 'link', 'style'}


def hebrew_to_english(hebrew, book, chapter, verse):
    """A verse as the Hebrew Bible numbers it, numbered as NASB95 does (STEPBible's TAHOT table)."""
    return hebrew.get((book, chapter, verse), (book, chapter, verse))[1:]


def bdb_reference(attrs, label, hebrew):
    """A <ref> as a reference span: its verses from its attributes (the Hebrew Bible's numbers in the
    Old Testament, given here as NASB95 numbers them), its label renumbered to match."""
    name = (attrs.get('ref') or label).split(' ')[0]
    book = book_named(name)
    if not book:
        return None
    try:
        c1 = int(attrs['cbegin'])
        v1 = int(attrs['vbegin']) if attrs.get('vbegin') else None
        c2 = int(attrs.get('cend') or c1)
        v2 = int(attrs['vend']) if attrs.get('vend') else v1
    except (KeyError, ValueError):
        return None
    old = BOOKS.index(book) < 39
    if v1 is None:  # a whole chapter
        chapter = hebrew_to_english(hebrew, book, c1, 1)[0] if old else c1
        start, finish = (chapter, 1), (chapter, 999)
        shown = label if chapter == c1 else f'{name} {chapter}'
    else:
        start = hebrew_to_english(hebrew, book, c1, v1) if old else (c1, v1)
        finish = hebrew_to_english(hebrew, book, c2, v2) if old else (c2, v2)
        finish = max(finish, start)
        shown = label
        if (start, finish) != ((c1, v1), (c2, v2)):
            shown = f'{name} {start[0]}:{start[1]}'
            if finish != start:
                shown += f'–{finish[1]}' if finish[0] == start[0] else f'–{finish[0]}:{finish[1]}'
    return {'r': shown, 'b': book, 's': start[0] * 1000 + start[1], 'f': finish[0] * 1000 + finish[1]}


class BDBReader:
    def __init__(self, hebrew, pictures):
        self.hebrew = hebrew
        self.pictures = pictures  # {number: language guess}
        self.blocks = []

    def entry(self, markup):
        self.blocks = []
        root = tree(markup)
        body = root
        for node in root.children:
            if isinstance(node, Node) and node.tag == 'html':
                body = node
        last_hr = False
        for node in body.children:
            if isinstance(node, str) or node.tag in DROPPED:
                continue
            if node.tag == 'hr':
                if self.blocks and not last_hr:
                    self.blocks.append({'t': 'hr'})
                    last_hr = True
                continue
            if node.tag in ('p', 'div'):
                self.container(node, 0)
                last_hr = False
        while self.blocks and self.blocks[-1]['t'] == 'hr':
            self.blocks.pop()
        return self.blocks

    def flush(self, spans, level):
        done = spans.done()
        if done:
            block = {'t': 'p', 's': done}
            if level:
                block['l'] = level
            self.blocks.append(block)
        return language.Spans()

    def container(self, node, level):
        spans = language.Spans()
        for child in node.children:
            if isinstance(child, Node) and child.tag in ('div', 'p'):
                spans = self.flush(spans, level)
                self.container(child, level + 1)
            else:
                self.inline(child, spans, '')
        self.flush(spans, level)

    def inline(self, node, spans, style):
        if isinstance(node, str):
            spans.add(node, style)
            return
        tag = node.tag.lower()
        if tag in DROPPED:
            return
        if tag.startswith('placeholder'):
            number = tag[len('placeholder'):]
            if number.isdigit():
                spans.span({'g': number, 'a': self.pictures.get(number) or 'another script'})
            return
        if tag == 'ref':
            label = re.sub(r'\s+', ' ', node.text()).strip()
            ref = bdb_reference(node.attrs, label, self.hebrew) if label else None
            if ref:
                spans.span(ref)
            else:
                spans.add(label, style)
            return
        if tag == 'reflink':
            label = re.sub(r'\s+', ' ', node.text()).strip()
            if re.search(r'[֐-׿]', label):
                spans.span({'k': label, 'q': label})
            else:
                spans.add(label, style)
            return
        if tag in ('sup', 'sub'):
            words = re.sub(r'\s+', ' ', node.text()).strip()
            if words:
                spans.span({'t': words, 'y': tag})
            return
        if tag in ('br', 'lb'):
            spans.add(' ', style)
            return
        inner = style
        if tag in BOLD:
            inner = 'bi' if 'i' in style else 'b'
        elif tag in ITALIC:
            inner = 'bi' if 'b' in style else 'i'
        for child in node.children:
            self.inline(child, spans, inner)


def bdb_title(blocks):
    """The headword (with its numeral, "I. בָּרָא") from the first paragraph's first Hebrew or
    Aramaic word."""
    first = next((b for b in blocks if b.get('s')), None)
    if not first:
        return '', ''
    words = language.plain_spans(first['s'])
    m = re.match(r'\s*((?:[IVX]+\.\s*)?)\[?([֐-׿][֐-׿‍\s־]*)', words)
    if not m:
        m2 = re.search(r'[֐-׿][֐-׿‍־]*', words)
        lemma = m2[0] if m2 else words.split(',')[0].strip()[:40]
        return lemma, lemma
    lemma = m[2].strip()
    return (m[1].strip() + ' ' + lemma).strip(), lemma


def load_bdb(db, folder, log, hebrew):
    path = folder / BDB_FILE
    if not path.exists():
        return 0
    # Read in the archive's own order: a compressed tar seeks backwards only by starting again.
    files = {}
    with tarfile.open(path) as archive:
        for m in archive:
            if m.isfile():
                files[Path(m.name).relative_to(Path(m.name).parts[0]).as_posix()] = archive.extractfile(m).read()
    pictures = {}
    for row in csv.DictReader(io.StringIO(files['placeholders.csv'].decode('utf-8'))):
        pictures[str(row.get('placeholder') or '').strip()] = (row.get('LanguageGuess') or '').strip()
    mapping = {}
    for row in csv.DictReader(io.StringIO(files['bdbToStrongsMapping.csv'].decode('utf-8-sig'))):
        if row.get('bdb') and row.get('strongs'):
            mapping.setdefault(row['bdb'], []).append(row['strongs'].strip())
    reader = BDBReader(hebrew, pictures)
    entries = refs = 0
    used = set()
    names = sorted((n for n in files if n.startswith('Entries/BDB') and n.endswith('.html')), key=lambda n: int(re.sub(r'\D', '', n)))
    for name in names:
        markup = files[name].decode('utf-8')
        key = Path(name).stem
        language_name = re.search(r'<language>(.*?)</language>', markup)
        aramaic = bool(language_name) and 'Aramaic' in language_name[1]
        blocks = reader.entry(markup)
        if not blocks:
            continue
        title, lemma = bdb_title(blocks)
        strongs = [f'H{int(re.sub(r"[^0-9]", "", s) or 0):04d}' for s in mapping.get(key, [])]
        language.store(db, 'bdb', key, title or key, blocks, lemma=lemma, language='arc' if aramaic else 'hbo',
                       sort=int(key[3:]), strongs=[s for s in strongs if s != 'H0000'])
        entries += 1
        refs += len(language.refs_in(blocks))
        used.update(s['g'] for b in blocks for s in b.get('s') or [] if isinstance(s, dict) and 'g' in s)
    images = [('bdb', n, pictures.get(n) or '', files[f'Placeholders/{n}.gif']) for n in sorted(used) if f'Placeholders/{n}.gif' in files]
    db.executemany('INSERT OR REPLACE INTO language_images VALUES(?,?,?,?)', images)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('bdb', 'lexicon', BDB_NAME, 'BDB', BDB_LICENCE, entries, 0))
    log(f'{BDB_NAME}: {entries:,} entries, {refs:,} references, {len(images):,} pictures of other scripts')
    return 1


# ---------------------------------------------------------------- LSJ

NT = set(BOOKS[39:])


def lsj_refs(attr, label):
    """`<ref='Heb.5.4; 7.11; 9.4'>Heb.5:4, 7:11, 9:4</ref>` as spans: New Testament references as
    links, each labelled from its own numbers; the Old Testament and the Apocrypha, which this
    material cites by the Septuagint's names and numbers (1 Kingdoms for 1 Samuel), as written."""
    out, book = [], None
    parts = [p.strip() for p in attr.split(';') if p.strip()]
    for n, part in enumerate(parts):
        m = re.fullmatch(r'(?:([1-4]?[A-Za-z]+)\.)?(\d+)\.(\d+)(?:-(\d+)(?:\.(\d+))?)?\.?', part)
        if not m:
            return [label]
        if m[1]:
            book = book_named(m[1])
            name = m[1]
        if book not in NT:
            return [label]
        c, v = int(m[2]), int(m[3])
        if m[5]:
            c2, v2 = int(m[4]), int(m[5])
        elif m[4]:
            c2, v2 = c, int(m[4])
        else:
            c2, v2 = c, v
        shown = (f'{BOOK_SHORT.get(book, book)} ' if m[1] or n == 0 else '') + f'{c}:{v}' + \
            (f'–{v2}' if (c2, v2) != (c, v) and c2 == c else f'–{c2}:{v2}' if (c2, v2) != (c, v) else '')
        if out:
            out.append(', ' if not m[1] else '; ')
        out.append({'r': shown, 'b': book, 's': c * 1000 + v, 'f': c2 * 1000 + v2})
    return out


BOOK_SHORT = {b: c for c, b in zip(STEP, BOOKS)}


def citation_spans(title):
    """A citation's words (authors, works, places) with its New Testament references as links."""
    out = []
    pos = 0
    for m in re.finditer(r'\bNT\.([1-3]?[A-Za-z]+)\.(\d+)\.(\d+)(?:-(\d+))?', title):
        book = book_named(m[1])
        if book not in NT:
            continue
        out.append(title[pos:m.start()])
        c, v = int(m[2]), int(m[3])
        v2 = int(m[4]) if m[4] else v
        out.append({'r': f'{book} {c}:{v}' + (f'–{v2}' if v2 != v else ''), 'b': book, 's': c * 1000 + v, 'f': c * 1000 + max(v, v2)})
        pos = m.end()
    out.append(title[pos:])
    spans = language.Spans()
    for s in out:
        if isinstance(s, str):
            spans.add(s)
        else:
            spans.span(s)
    return spans.done()


class LSJReader:
    def entry(self, meaning):
        meaning = re.sub(r'\[\s*(<a\b[^>]*>.*?</a>)\s*\]', r'\1', meaning, flags=re.S)
        meaning = re.sub(r"<ref='([^']*)'>", lambda m: f'<ref data-ref="{html.escape(m[1])}">', meaning)
        meaning = re.sub(r'<(lb)\s*/?>', '<br/>', meaning, flags=re.I)
        root = tree(meaning)
        self.blocks = []
        self.level = 0
        self.spans = language.Spans()
        self.walk(root, '')
        self.flush()
        return self.blocks

    def flush(self):
        done = self.spans.done()
        if done:
            block = {'t': 'p', 's': done}
            if self.level:
                block['l'] = self.level
            self.blocks.append(block)
        self.spans = language.Spans()

    def walk(self, node, style):
        for child in node.children:
            if isinstance(child, str):
                self.spans.add(child.replace('\xa0', ' '), style)
                continue
            tag = child.tag.lower()
            if tag == 'br':
                self.flush()
            elif re.fullmatch(r'level[1-4]', tag):
                self.flush()
                self.level = int(tag[-1]) - 1
                label = re.sub(r'^_+', '', child.text().strip())
                if label:
                    self.spans.add(label + ' ', 'b')
            elif tag == 'a':
                label = re.sub(r'\s+', ' ', child.text()).strip()
                title = html.unescape(child.attrs.get('title') or '').strip()
                if title:
                    self.spans.span({'c': label or 'Refs', 'n': citation_spans(title)})
                elif label:
                    self.spans.add(label, style)
            elif tag == 'ref':
                label = re.sub(r'\s+', ' ', child.text()).strip()
                for s in lsj_refs(child.attrs.get('data-ref') or '', label):
                    if isinstance(s, str):
                        self.spans.add(s, style)
                    else:
                        self.spans.span(s)
            else:
                inner = style
                if tag in ('b', 'strong'):
                    inner = 'bi' if 'i' in style else 'b'
                elif tag in ('i', 'em'):
                    inner = 'bi' if 'b' in style else 'i'
                self.walk(child, inner)


def lsj_cross_links(blocks):
    """LSJ's "see at {ἄγνυμι}" as a link to that headword's entry."""
    for b in blocks:
        out = []
        for s in b.get('s') or []:
            if isinstance(s, str) and '{' in s:
                pos = 0
                for m in re.finditer(r'\{([^{}]{1,40})\}', s):
                    out.append(s[pos:m.start()])
                    out.append({'k': m[1], 'q': m[1]})
                    pos = m.end()
                out.append(s[pos:])
            else:
                out.append(s)
        b['s'] = [s for s in out if s != '']
    return blocks


def lsj_rows(folder):
    """(extended Strong's, plain Strong's, Greek, gloss, meaning) for each word, both files."""
    for name in LSJ_FILES:
        path = folder / 'STEPBible' / 'Lexicons' / name
        if not path.exists():
            continue
        for line in path.read_text(encoding='utf-8-sig').split('\n'):
            parts = line.rstrip('\r').split('\t')
            if len(parts) < 8 or not re.fullmatch(r'G\d{4,5}', parts[0]):
                continue
            extended = parts[1].split('=')[0].strip()
            yield extended, parts[0], parts[3].strip(), parts[6].strip(), parts[7].strip()


def load_lsj(db, folder, log):
    groups = {}  # meaning -> [rows], so an entry shared by several numbers is one entry
    for row in lsj_rows(folder):
        if row[4]:
            groups.setdefault(row[4], []).append(row)
    if not groups:
        return 0
    reader = LSJReader()
    entries = refs = 0
    for meaning, rows in groups.items():
        blocks = lsj_cross_links(reader.entry(meaning))
        if not blocks:
            continue
        first = rows[0]
        strongs = []
        for extended, plain, *_ in rows:
            strongs += [extended, plain]
        number = int(re.sub(r'\D', '', first[1]))
        language.store(db, 'lsj', first[0], first[2] or first[0], blocks, lemma=first[2], language='grc', sort=number,
                       strongs=strongs)
        entries += 1
        refs += len(language.refs_in(blocks))
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('lsj', 'lexicon', LSJ_NAME, 'LSJ', LSJ_LICENCE, entries, 1))
    log(f'{LSJ_NAME}: {entries:,} entries, {refs:,} New Testament references')
    return 1


# BDB's own list of abbreviations (its 1906 front matter), read from the Enhanced BDB PDF by
# scripts/bdb_abbreviations.py: who "Che", "We" and "Nö" are, what "ZMG" and "cstr." mean.
ABBREVIATIONS_FILE = 'BDB/abbreviations.json'
# Left out: what in this text means something else. The Bible's books (its references say "Jer 24:5"
# for Jeremiah, not Jerome), single letters for manuscripts and W. Wright (initials, "A.V."), "The"
# (Thenius) and "Jacob" (G. Jacob), which are words and a name here, and the obvious "f", "ff" and "v".
ABBREVIATIONS_LEFT_OUT = {'Jer', 'A', 'B', 'W', 'The', 'Jacob', 'f', 'ff', 'v', '>'}


def abbreviation_variants(key):
    """A key's spellings: "Wild(eb)" is "Wild" and "Wildeb"; "ZKW, or ZKWL" is both."""
    out = []
    for alt in re.split(r',?\s+or\s+|,\s*or,?\s*', key):
        alt = alt.strip().strip(',').strip()
        if '(' in alt:
            for v in (re.sub(r'\s*\([^)]*\)', '', alt).strip(), re.sub(r'[()]', '', alt).strip()):
                if v not in out:
                    out.append(v)
        elif alt and alt not in out:
            out.append(alt)
    return [v for v in out if v]


def abbreviation_rows(found, books):
    """(abbr, meaning, ord, marked) for each spelling worth explaining. `marked`: a scholar's or a
    work's siglum ("Che", "ZMG"), which the apps dot under in the text; the rest (grammar's "cstr.",
    the sources' "J", "P") are only listed under the entry."""
    meanings = {e['a']: e['m'] for e in found}
    rows, seen = [], set()
    for n, e in enumerate(found):
        meaning = e['m']
        m = re.fullmatch(r'([^,]+),\s*q\.v\.?', meaning)
        if m and m[1].strip() in meanings:
            meaning = meanings[m[1].strip()]  # "WZKM = VOJ, q.v.": what VOJ is
        if any(re.match(rf'{re.escape(b)}\b[.,;]?', meaning) for b in books):
            continue  # a book of the Bible
        for abbr in abbreviation_variants(e['a']):
            if abbr in ABBREVIATIONS_LEFT_OUT or abbr in seen:
                continue
            seen.add(abbr)
            bare = abbr.rstrip('.')
            rows.append((abbr, meaning, n, int(abbr[:1].isupper() and len(bare) >= 2)))
    return rows


def load_abbreviations(db, folder, log, books):
    path = folder / ABBREVIATIONS_FILE
    if not path.exists():
        return 0
    rows = abbreviation_rows(json.loads(path.read_text(encoding='utf-8')), books)
    db.executemany('INSERT INTO language_abbreviations VALUES(?,?,?,?,?)', [('bdb', *r) for r in rows])
    log(f'BDB abbreviations: {len(rows)} ({sum(r[3] for r in rows)} scholars and works dotted under in the text)')
    return 0  # part of BDB, not a work of its own


def load(db, folder, log, hebrew):
    count = load_bdb(db, folder, log, hebrew)
    if count:
        from server.library import BOOKS
        load_abbreviations(db, folder, log, BOOKS)
    return count + load_lsj(db, folder, log)


# server.opendata downloads these with the rest.
from server import opendata as _opendata  # noqa: E402
_opendata.FILES.update(DOWNLOADS)
