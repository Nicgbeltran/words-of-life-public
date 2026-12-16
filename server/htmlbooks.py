"""Classic books read from ebooks and web pages rather than SWORD modules or CCEL's ThML: the
Brethren writers from STEM Publishing's EPUBs, and Gurnall's Christian in Complete Armour and
Foxe's Book of Martyrs from CCEL's HTML pages. Each reader gives server/books.py what a module
gives it, [(depth, title, markup)] in reading order: sections from the book's own headings, its
text as plain <p> and <h4> markup. Their Scripture is written out ("John 1. 32-34", "Eph. 6:10"),
so books.py reads the references from the words."""
import html
import re
import unicodedata
import urllib.parse
import zipfile
from collections import Counter
from html.parser import HTMLParser
from pathlib import Path

INLINE = {'i': 'i', 'em': 'i', 'b': 'b', 'strong': 'b'}
BLOCKS = {'p', 'div', 'li', 'blockquote', 'td', 'tr', 'table', 'ul', 'ol', 'center', 'body', 'dd', 'dt', 'pre', 'hr'}


class Flow(HTMLParser):
    """A page as a flow of ('h', level, text) headings and ('p', markup, attrs) paragraphs: every
    run of text between block tags, its italics and bold kept, with the attributes of the block it
    is in (Gurnall's headings are only centred paragraphs)."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.items, self.buf, self.heading, self.attrs, self.skip = [], [], None, {}, 0

    def flush(self):
        markup = balanced(''.join(self.buf))
        if re.sub(r'<[^>]+>|\s', '', markup):
            self.items.append(('p', ' '.join(markup.split()), self.attrs))
        self.buf = []

    def handle_starttag(self, tag, attrs):
        if tag in ('script', 'style', 'head', 'title'):
            self.skip += 1
        elif re.fullmatch(r'h[1-6]', tag):
            self.flush()
            self.heading = (int(tag[1]), [])
        elif tag in BLOCKS:
            self.flush()
            self.attrs = dict(attrs)
        elif tag == 'br':
            (self.heading[1] if self.heading else self.buf).append(' ' if self.heading else '<br/>')
        elif tag in INLINE and not self.heading:
            self.buf.append(f'<{INLINE[tag]}>')

    def handle_endtag(self, tag):
        if tag in ('script', 'style', 'head', 'title'):
            self.skip = max(0, self.skip - 1)
        elif re.fullmatch(r'h[1-6]', tag) and self.heading:
            level, parts = self.heading
            text = ' '.join(''.join(parts).split())
            if text:
                self.items.append(('h', level, text))
            self.heading = None
        elif tag in BLOCKS:
            self.flush()
        elif tag in INLINE and not self.heading:
            self.buf.append(f'</{INLINE[tag]}>')

    def handle_data(self, data):
        if self.skip:
            return
        if self.heading:
            self.heading[1].append(data)
        else:
            self.buf.append(html.escape(data, quote=False))


def balanced(markup):
    """Italics and bold closed within the paragraph: a close without an open dropped, an open left
    unclosed closed at the end."""
    out, open_ = [], []
    for part in re.split(r'(</?[ib]>)', markup):
        m = re.fullmatch(r'<(/?)([ib])>', part)
        if not m:
            out.append(part)
        elif not m[1]:
            open_.append(m[2])
            out.append(part)
        elif m[2] in open_:
            open_.remove(m[2])
            out.append(part)
    return ''.join(out) + ''.join(f'</{t}>' for t in reversed(open_))


def flow(text):
    """A page's flow, Word's conditional markup and soft hyphens taken out first."""
    text = re.sub(r'<!\[if[^\]]*\]>|<!\[endif\]>|</?o:p>', '', text).replace('\xad', '')
    parser = Flow()
    parser.feed(text)
    parser.close()
    parser.flush()
    return parser.items


def decoded(data):
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError:
        return data.decode('cp1252', errors='replace')


def words(markup):
    return ' '.join(html.unescape(re.sub(r'<[^>]+>', ' ', markup)).split())


def key(title):
    return re.sub(r'[^a-z0-9]', '', title.lower())


class Book:
    """Sections being built: (depth, title, [markup]) in reading order."""

    def __init__(self):
        self.nodes = []

    def open(self, depth, title):
        self.nodes.append([depth, title, []])

    def add(self, markup):
        if not self.nodes:
            self.open(0, 'Title page')
        self.nodes[-1][2].append(markup)

    def result(self):
        """The sections, a heading with nothing under it joined to the next at its depth ("Second
        Conversation" and "The Forgiveness of Sins: Purgatory" make one)."""
        out = [[d, t, ''.join(m)] for d, t, m in self.nodes]
        joined = []
        for i, (d, t, m) in enumerate(out):
            nxt = out[i + 1] if i + 1 < len(out) else None
            if joined and joined[-1][3] and joined[-1][0] == d:
                joined[-1] = [d, f'{joined[-1][1]}: {t}', m, False]
                continue
            # Empty, and followed by a sibling (not by sections under it): its title goes on the next.
            joined.append([d, t, m, not m and nxt is not None and nxt[0] == d])
        return [(d, t, m) for d, t, m, _ in joined]


# ------------------------------------------------------------------------------- STEM's EPUBs

PAGE_NUMBER = re.compile(r'^\d{1,4}\s+(?=[A-Z][A-Z])')
# A heading that is a passage ("Genesis 1. 2; John 1. 32-34."), a signature ("W. T. P. W.") or a
# rule ("________") is kept in the text, not made a section.
PASSAGE_LINE = re.compile(r'^(?:[1-3]\s?)?[A-Z][a-z]+\.?\s+\d{1,3}(?:[.:]\s?\d|\s*$|\s*[;,])')
INITIALS = re.compile(r'^(?:[A-Z]\.\s*){1,5}[A-Z]?\.?$')


def heading_text(text):
    return PAGE_NUMBER.sub('', ' '.join(text.split())).strip(' .')


def is_section(text):
    return bool(re.search(r'[A-Za-z]{3}', text)) and not PASSAGE_LINE.match(text) and not INITIALS.match(text) and len(text) <= 150


def epub_pages(path):
    """An EPUB's pages in reading order (its spine), leaving out calibre's cover page."""
    with zipfile.ZipFile(path) as z:
        opf_path = re.search(r'full-path="([^"]+)"', z.read('META-INF/container.xml').decode())[1]
        opf = z.read(opf_path).decode('utf-8', errors='replace')
        base = opf_path.rpartition('/')[0]
        items = {}
        for tag in re.findall(r'<item\b[^>]*>', opf):
            attrs = dict(re.findall(r'(\w[\w-]*)="([^"]*)"', tag))
            if 'id' in attrs and 'href' in attrs:
                items[attrs['id']] = urllib.parse.unquote(html.unescape(attrs['href']))
        pages = []
        for ref in re.findall(r'<itemref\b[^>]*\bidref="([^"]+)"', opf):
            href = items.get(ref, '')
            name = f'{base}/{href}' if base else href
            if href.endswith(('.html', '.xhtml', '.htm')) and not href.startswith(('jacket', 'titlepage')):
                pages.append(decoded(z.read(name)))
        return pages


def read_epub(path):
    """A STEM ebook (calibre's conversion of its pages): each h1 a section, each h2 under it a
    section of its own unless it's a passage, a signature or a rule; other headings stay in the
    text. A heading repeated where calibre split a page continues its section, and a page's
    number in front of a heading ("301 ON THE SUCCESSION") is left out."""
    book, top, seen = Book(), None, set()
    for page in epub_pages(path):
        for item in flow(page):
            if item[0] == 'h':
                level, text = item[1], heading_text(item[2])
                if not text or not re.search(r'[A-Za-z0-9]', text):
                    continue
                if level == 1 and is_section(text):
                    if key(text) != top:
                        book.open(0, text)
                        top, seen = key(text), set()
                    continue
                if level == 2 and is_section(text) and book.nodes:
                    # Not again where calibre split a page (the pair "Second Conversation" /
                    # "Purgatory" repeated), nor the h1's own title once more.
                    repeats_top = key(text) in (top or '')
                    if key(text) not in seen and (not repeats_top or seen):
                        book.open(1, text)
                    seen.add(key(text))
                    continue
                # In the text, the heading keeps its full stop.
                book.add(f'<h4>{html.escape(PAGE_NUMBER.sub("", " ".join(item[2].split())), quote=False)}</h4>')
            else:
                # The title calibre repeats as the page's first paragraph.
                if book.nodes and key(words(item[1])) == key(book.nodes[-1][1]) and not book.nodes[-1][2]:
                    continue
                book.add(f'<p>{item[1]}</p>')
    return book.result()


# ------------------------------------------------------------------------------- Gurnall

GURNALL_PAGES = [f'gurnal{n:02}a.htm' for n in range(1, 11)] + [f'gurnal{n:02}b.htm' for n in range(1, 9)]
# The second volume's title page, at the top of its first page.
GURNALL_TITLE_PAGE = {'thechristian', 'incompletearmour', 'volumetwo', 'atreatiseof', 'thewholearmourofgod'}
DIRECTION = re.compile(r'^(?:part second\.?\s*[—–-]+\s*)?direction\s+(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|'
                       r'eleventh|twelfth)\.?$', re.I)
GENERAL_PART = re.compile(r'^direction\s+[ivxl]+\.?\s*[—–-]+\s*(first|second|third)\s+general\s+part\.?$', re.I)
DIVISION = re.compile(r'^division\s+(first|second|third|fourth|fifth)\.?\s*[—–-]+\s*(.+)$', re.I)


def unspaced(text):
    """Word's drop capitals split a word: "D irection F irst." is "Direction First." ("A", "I" and
    "O" are words of their own)."""
    return re.sub(r'\b([B-HJ-NP-Z]) (?=[a-z]{2,})', r'\1', text)


def centred(attrs):
    """Centred by alignment, or (some of Gurnall's headings) on a centre tab stop."""
    style = attrs.get('style', '').replace(' ', '')
    return attrs.get('align', '').lower() == 'center' or 'text-align:center' in style or 'tab-stops:center' in style


def read_gurnall(folder):
    """CCEL's Christian in Complete Armour (two volumes in 18 pages exported from Word), whose
    headings are centred paragraphs: the Introduction and Part First, then Part Second's twelve
    Directions, each in its general parts and divisions; other centred lines stay as headings in
    the text (a heading broken over lines joined), longer centred passages as paragraphs."""
    book = Book()
    items = []
    for name in GURNALL_PAGES:
        if not (Path(folder) / name).exists():
            continue
        page = [i for i in flow(decoded((Path(folder) / name).read_bytes())) if i[0] == 'p']
        while page and centred(page[0][2]) and key(words(page[0][1])) in GURNALL_TITLE_PAGE:
            page.pop(0)
        items += page
    depth = {'direction': None, 'part': None}
    pending, started = [], False

    def flush_heading():
        if pending:
            book.add(f'<h4>{html.escape(" ".join(pending), quote=False)}</h4>')
            pending.clear()

    for i, (_, markup, attrs) in enumerate(items):
        text = unspaced(words(markup)).lstrip('*').strip()
        if not centred(attrs) or len(text) > 160:
            flush_heading()
            if started:
                book.add(f'<p>{markup}</p>')
            continue
        bare = key(text)
        if not started and bare in GURNALL_TITLE_PAGE:
            continue
        if bare == 'theintroduction':
            flush_heading()
            book.open(0, 'The Introduction')
            started = True
        elif bare.startswith('partfirst') or bare == 'partsecond' and not depth['direction']:
            flush_heading()
            book.open(0, 'Part First' if bare.startswith('partfirst') else 'Part Second')
            started, depth['direction'] = True, None
        elif DIRECTION.match(text):
            flush_heading()
            # Named by what it's on: the first following centred line that isn't a verse or the series' heading.
            follow = [unspaced(words(m)).lstrip('*').strip() for _, m, a in items[i + 1:i + 4] if centred(a)]
            topic = next((f for f in follow if f and not f.startswith(('‘', '\'', '"', '“'))
                          and key(f) != 'theseveralpiecesofthewholearmourofgod' and not DIRECTION.match(f)), '')
            book.open(1, f'Direction {DIRECTION.match(text)[1].title()}' + (f': {topic.rstrip(".,:;")}' if topic else ''))
            depth['direction'], depth['part'] = 1, None
        elif GENERAL_PART.match(text):
            flush_heading()
            book.open(2, f'{GENERAL_PART.match(text)[1].title()} General Part')
            depth['part'] = 2
        elif DIVISION.match(text):
            flush_heading()
            m = DIVISION.match(text)
            book.open((depth['part'] or depth['direction'] or 0) + 1, f'Division {m[1].title()}: {m[2].rstrip(".")}')
        elif started:
            # A heading broken over lines ("[Satan's subtlety in managing his temptations," / "where …]").
            if pending and not re.search(r'[.!?\]’"”]$', pending[-1]):
                pending.append(text)
            else:
                flush_heading()
                pending.append(text)
    flush_heading()
    return book.result()


# ------------------------------------------------------------------------------- Foxe

def read_foxe(folder):
    """CCEL's Foxe (Forbush's edition), a page a chapter: each chapter a section named as CCEL's
    contents name it, each h2 in it a section (a martyr, a persecution), h3s in the text."""
    folder = Path(folder)
    index = decoded((folder / 'index.html').read_bytes())
    book = Book()
    for href, label, rest in re.findall(r'<a href="([^"]+\.htm)">([^<]+)</a>(?:\s*--\s*([^<]+))?', index):
        if not (folder / href).exists():
            continue
        title = ' '.join(label.split()) + (f': {" ".join(rest.split())}' if rest and rest.strip() else '')
        book.open(0, title)
        for item in flow(decoded((folder / href).read_bytes())):
            if item[0] == 'h':
                level, text = item[1], ' '.join(item[2].split())
                if level == 1 or key(text) in key(title):
                    continue  # the book's and the chapter's own titles
                if level == 2 and not title.startswith('About'):
                    book.open(1, text)
                else:
                    book.add(f'<h4>{html.escape(text, quote=False)}</h4>')
            else:
                book.add(f'<p>{item[1]}</p>')
    return book.result()


# ------------------------------------------------------------------------------- Miller's Church History

def read_miller(folder):
    """Andrew Miller's Short Papers on Church History from STEM's pages, a page a chapter named as
    its index names it; a paragraph that is only a short bold line is a heading in the text."""
    folder = Path(folder)
    index = decoded((folder / 'index.html').read_bytes())
    book = Book()
    for href, number, label in re.findall(r'href="(MILLER(\d+)\.html)"[^>]*>(.*?)</a>', index, re.S):
        if not (folder / href).exists():
            continue
        n, label = int(number), words(label)
        book.open(0, f'Chapter {n}: {label.rstrip(".")}' if n else label.rstrip('.'))
        for item in flow(decoded((folder / href).read_bytes())):
            if item[0] == 'h' or 'navbar' in item[2].get('class', ''):
                continue  # "Short Papers on Church History — Chapter 5", and the site's links
            text = words(item[1])
            if re.fullmatch(r'\s*<b>[^<]{1,100}</b>\s*', item[1]) and not text.endswith(('"', '”')):
                book.add(f'<h4>{html.escape(text.rstrip("."), quote=False)}</h4>')
            else:
                book.add(f'<p>{item[1]}</p>')
    return book.result()


# ------------------------------------------------------------------------------- shared by the books added 2026-10-07
# Their footnotes are kept (books.NOTED): each moved to where it's cited as a <note>, which
# books.blocks_of shows after the paragraph. While a page is read the note's place is a private
# mark, n, which passes through Flow as text.

NOTE = re.compile('(\\d+)')
_SUP_FROM = '0123456789abcdefghijklmnoprstuvwxyzABDEGHIJKLMNOPRTUW+-=()'
_SUP_TO = '⁰¹²³⁴⁵⁶⁷⁸⁹ᵃᵇᶜᵈᵉᶠᵍʰⁱʲᵏˡᵐⁿᵒᵖʳˢᵗᵘᵛʷˣʸᶻᴬᴮᴰᴱᴳᴴᴵᴶᴷᴸᴹᴺᴼᴾᴿᵀᵁᵂ⁺⁻⁼⁽⁾'
SUPERSCRIPT = str.maketrans(_SUP_FROM, _SUP_TO)
BYLINE = re.compile(r'^(?:by\s+)?(?:[A-Z]\.\s?){1,3}[A-Z][a-z]+\.?$')
SMALL = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'from', 'in', 'into', 'of', 'on', 'or', 'the', 'to', 'with', 'upon', 'unto',
         'nor'}


def clean(text):
    """A page without what isn't the book's text: scripts, styles, comments, page numbers
    ("[Pg 99]", "p. 2", Faded Page's), pictures."""
    text = re.sub(r'<(script|style)\b.*?</\1>|<!--.*?-->', '', text, flags=re.S | re.I)
    text = re.sub(r'<(span|div)\b[^>]*class="(?:pagenum|pb|pageno)"[^>]*>.*?</\1>', '', text, flags=re.S | re.I)
    return re.sub(r'<img\b[^>]*>', '', text, flags=re.I)


def superscripts(text):
    """<sup>d</sup> as ᵈ (the determinatives of a transliteration, "ᵈGiš", "Urukᵏⁱ") when each
    character has a superscript form; otherwise the characters as they are."""
    def one(m):
        inner = html.unescape(re.sub(r'<[^>]+>', '', m[1]))
        return inner.translate(SUPERSCRIPT) if inner and all(c in _SUP_FROM for c in inner) else inner
    return re.sub(r'<sup\b[^>]*>(.*?)</sup>', one, text, flags=re.S | re.I)


def _block_at(text, pos):
    """(start, end) of the block (<p>, <div>, <li>, <dd>, <dt>) whose tag has the attribute at
    `pos`, or else of the innermost one holding it."""
    tag_start = text.rfind('<', 0, pos)
    own = re.match(r'<(p|div|li|dl|dd|dt)\b', text[tag_start:], re.I)
    if own:
        close = re.compile(rf'</{own[1]}\s*>', re.I).search(text, pos)
        return tag_start, close.end() if close else len(text)
    base = max(0, tag_start - 20000)
    for m in reversed(list(re.finditer(r'<(p|div|li|dd|dt)\b[^>]*>', text[base:tag_start], re.I))):
        if re.search(rf'</{m[1]}\s*>', text[base + m.end():tag_start], re.I):
            continue  # closed before it
        close = re.compile(rf'</{m[1]}\s*>', re.I).search(text, pos)
        if close:
            return base + m.start(), close.end()
    return tag_start, tag_start


def lift_notes(text, href):
    """Footnotes moved to where they're cited: each link whose href matches `href` (its group the
    note's id) takes the note it points to, and the note leaves the text. Returns (text, notes),
    each citation now the mark n of notes[n] (its markup), for put_notes."""
    links = list(re.finditer(rf'<a\b[^>]*href="#({href})"[^>]*>(.*?)</a>', text, re.S | re.I))
    ids = {}
    for m in re.finditer(r'\b(?:id|name)="([^"]+)"', text):
        ids.setdefault(m[1], m.start())
    notes, spans, marks = [], [], {}
    for link in links:
        target = link[1]
        if target in marks:
            continue
        at = ids.get(target)
        if at is None or at < link.start():
            continue
        start, end = _block_at(text, at)
        body = text[start:end]
        if not re.sub(r'[\[\]()←↑↩\s]', '', words(re.sub(r'<a\b[^>]*>.*?</a>', '', body, flags=re.S))):
            # An empty block holding only the note's anchor: the note is the paragraph after it.
            after = re.compile(r'\s*<(p|dd)\b[^>]*>.*?</\1>', re.S | re.I).match(text, end)
            if after:
                body, end = text[start:after.end()], after.end()
        label = words(link[2]).strip('[]()* ')
        inner = re.sub(r'<a\b[^>]*>(?:\s|<[^>]+>)*\[?\s*' + re.escape(label) + r'\s*\]?(?:\s|<[^>]+>)*</a>', '', body, flags=re.S)
        inner = re.sub(r'<a\b[^>]*>\s*</a>', '', inner)
        # The note's link back to the text ("[←1]", "↩").
        inner = re.sub(r'\[?\s*<a\b[^>]*href="#[^"]*"[^>]*>\s*[←↑↩^]?\s*\w{0,4}\s*</a>\s*\]?', '', inner, flags=re.S)
        inner = re.sub(r'</?(?:p|div|li|dl|dd|dt|span)\b[^>]*>', ' ', inner, flags=re.I).strip()
        inner = re.sub(r'^\[?' + re.escape(label) + r'\]?[.:]?\s+', '', inner) if label else inner
        marks[target] = len(notes)
        notes.append(inner)
        spans.append((start, end))
    kept, pos = [], 0
    for start, end in sorted(spans):
        if start >= pos:
            kept.append(text[pos:start])
            pos = end
    text = ''.join(kept) + text[pos:]
    if not marks:
        return text, notes

    def cite(m):
        return f'{marks[m[1]]}' if m[1] in marks else m[0]
    text = re.sub(rf'(?:<sup\b[^>]*>\s*)?<a\b[^>]*href="#({href})"[^>]*>.*?</a>(?:\s*</sup>)?', cite, text, flags=re.S | re.I)
    return text, notes


def put_notes(markup, notes):
    """The marks lift_notes left, as <note> elements."""
    return NOTE.sub(lambda m: f'<note>{notes[int(m[1])]}</note>', markup)


def stanzas(text):
    """A poem's stanzas (Gutenberg's div.stanza, each line a span or a p.line with its number) as
    one paragraph each, its lines parted by <br/>, a line's number before it."""
    def stanza(m):
        lines = re.findall(r'<(?:span|p)\b[^>]*class="[^"]*\b(?:i\d+|line)\b[^"]*"[^>]*>(.*?)</(?:span|p)>\s*(?=<(?:span|p)\b[^>]*class="[^"]*\b(?:i\d+|line)\b|$)',
                           m[1], re.S)
        if not lines:
            lines = re.split(r'<br\b[^>]*>', m[1])
        out = []
        for line in lines:
            number = re.search(r'<span\b[^>]*class="linenum"[^>]*>(.*?)</span>', line, re.S)
            line = re.sub(r'<span\b[^>]*class="linenum"[^>]*>.*?</span>', '', line, flags=re.S)
            line = ' '.join(re.sub(r'<br\b[^>]*>|</?span\b[^>]*>', ' ', line).split())
            if re.sub(r'<[^>]+>', '', line).strip():
                out.append(f'{words(number[1])}  {line}' if number else line)
        return '<p>' + '<br/>'.join(out) + '</p>' if out else ''
    return re.sub(r'<div\b[^>]*class="stanza"[^>]*>(.*?)</div>', stanza, text, flags=re.S | re.I)


def nice_title(text):
    """A heading in capitals as a title ("CHAPTER IV NEW STEPS AND STAGES" -> "Chapter IV. New
    Steps and Stages", "APPENDIX A SCRIPTURE TEXTS" -> "Appendix A. Scripture Texts"); one
    that isn't in capitals is kept as it is."""
    text = NOTE.sub('', ' '.join(html.unescape(re.sub(r'<[^>]+>', ' ', text)).split())).strip()
    text = re.sub(r'\s+([.,:;?!])', r'\1', text).replace('--', '—')
    text = re.sub(r'^((?i:chapter|appendix|lecture|book|part|section)\s+(?:[IVXLC]+|\d+|[A-Z])\b)\.?\s+(?=[A-Z“"‘\'])', r'\1. ', text)
    text = re.sub(r'\s*[—–:-]+$', '', re.sub(r'^([^.]{1,20})\.\s*[—–]\s*', r'\1. ', text))
    letters = re.sub(r'[^A-Za-z]', '', text)
    capitals = re.sub(r'[^A-Z]', '', letters)
    # In capitals, or mostly ("ON PROVIDENCE (Fragment I)", "BOOK IV BEYOND PERSONALITY: or FIRST
    # STEPS"): each word in capitals as a title's, the others as they are.
    if letters and len(capitals) >= 0.6 * len(letters) and len(capitals) > 3:
        # "1 THE LAW OF HUMAN NATURE", but not "2 SAMUEL XXIII. 1-7".
        text = re.sub(r'^(?![1-3]\s+(?:SAMUEL|KINGS|CHRONICLES|CORINTHIANS|THESSALONIANS|TIMOTHY|PETER|JOHN)\s+[IVXLC\d])'
                      r'(\d{1,3})\s+(?=[A-Z])', r'\1. ', text)
        out, after_stop = [], True
        words_ = text.split(' ')
        # A chapter's numerals as they are, a range too ("CHAP. III.-V.", "LII. 13-LIII. 12").
        numeral = lambda bare: bool(re.fullmatch(r'(?:[IVXLC]+|\d+)(?:[.\-–—,]+(?:[IVXLC]+|\d+))*', bare)
                                    and re.search(r'[IVXLC]', bare) and (re.search(r'[.\-–—,\d]', bare) or bare != 'I'))
        for k, word in enumerate(words_):
            bare = word.strip('.,:;!?()[]“”"‘’\'—–-')
            low = word.lower()
            if re.search(r'[a-z]', word) or re.fullmatch(r'[IVXLC]+', bare) and bare != 'I' \
                    or numeral(bare) and re.search(r'[.\-–—,]', bare) \
                    or (len(bare) == 1 and out and out[-1].lower().rstrip('.') in ('appendix', 'part', 'fragment')):
                out.append(word)
            elif bare == 'AND' and out and re.fullmatch(r'(?:[IVXLC]+|\d+)(?:[.\-–—,]+(?:[IVXLC]+|\d+))*\.', out[-1].strip(',:;()')) \
                    and k + 1 < len(words_) \
                    and numeral(words_[k + 1].strip('.,:;()')) and (words_[k + 1].strip('(),:;') != 'I'):
                out.append(low)  # "CHAP. I. AND II."
            elif not after_stop and bare.lower() in SMALL:
                out.append(low)
            else:
                out.append(re.sub(r'(^|[-—–“"‘(])([a-z])', lambda m: m[1] + m[2].upper(), low))
            after_stop = bool(re.search(r'[.:!?—–]$', word))
        text = ' '.join(out)
    return text.strip(' .') if not text.endswith(('?', '!', '”', '"', '.”')) else text.strip()


# ------------------------------------------------------------------------------- STEM's pages (2026-10-07)

def _body(text):
    text = clean(text)
    text = re.sub(r'<div\b[^>]*class="navbar"[^>]*>.*?</div>', '', text, flags=re.S | re.I)
    m = re.search(r'<body\b[^>]*>', text, re.I)
    text = text[m.end():] if m else text
    return re.sub(r'</body>.*', '', text, flags=re.S | re.I)


def _page_items(text):
    """A page's ('h', text) headings and ('p', markup) paragraphs."""
    return [(i[0], i[2]) if i[0] == 'h' else (i[0], i[1]) for i in flow(_body(text))]


def prose(markup):
    """A paragraph's markup as paragraphs: lines broken with <br/> stay one paragraph (a hymn's,
    printed as verse) unless a line is longer than verse's (the pages' indented sub-paragraphs,
    "First, …<br/> Secondly, …"), when each is a paragraph of its own."""
    lines = [line.strip() for line in re.split(r'<br/>', markup)]
    if len(lines) > 1 and max(len(words(line)) for line in lines) > 110:
        return [balanced(line) for line in lines if words(line)]
    return [markup]


def read_stem_pages(paths):
    """A book from STEM Publishing's pages: its contents page first, which names each chapter's
    page (its title as listed there, "1. Daily Bible Reading") and the parts above them (a line
    without a link, in italics: "Part 1. Methods of Study"); then a section a page, in the
    order given, under its part. The contents page's own words (a foreword) are a section of
    their own unless they're the first chapter again. A short bold line is a heading in the text;
    the page's own title, its part's name repeated and the author's name are left out."""
    paths = [Path(p) for p in paths]
    names = {p.name for p in paths[1:]}
    contents = _body(decoded(paths[0].read_bytes()))
    titles, parts = {}, {}
    pending = None
    byline = next((words(m) for kind, m in _page_items(contents) if kind == 'p' and BYLINE.match(words(m))), '')
    surname = byline.rstrip('.').split(' ')[-1].lower() if byline else '-'

    def by_author(text):
        """"S. Ridout.", "F B Hole": the author's name, as each page has it under its title."""
        return BYLINE.match(text) or len(text) < 30 and key(text).endswith(surname) and len(key(text)) <= len(surname) + 3
    listing, last = False, None
    for chunk in re.split(r'<br\b[^>]*>|</p>|<p\b[^>]*>|</h[1-6]>|</div>', contents, flags=re.I):
        link = re.search(r'<a\b[^>]*href="([^"#]+)"[^>]*>(.*?)</a>', chunk, re.S | re.I)
        text = words(chunk)
        if key(text).startswith('contents'):
            listing = True
        if link and link[1] in names:
            listing, last = True, link[1]
            titles[link[1]] = nice_title(text) or nice_title(link[2])
            if pending:
                parts[link[1]], pending = pending, None
        elif not listing or not text or key(text) in ('contents', 'foreword', 'preface', 'introductorynote'):
            continue
        elif not link and (re.fullmatch(r'\s*<(i|b|em|strong)>.*</\1>\s*', chunk.strip(), re.S) and len(text) < 80
                           or re.match(r'(?i)(?:<[^>]+>)*\s*part\s+\w+', chunk.strip())):
            pending, last = nice_title(text.rstrip(':')), None
        elif not link and last and re.fullmatch(r'(?:Lecture|Chapter|Part|Section|Division)\s+\w+', titles[last]):
            # "Lecture 1." with its subject on the line after it.
            titles[last] = f'{titles[last]}. {nice_title(re.split(r" — | - |: ", text)[0])}'
            last = None
        else:
            last = None
    foreword = re.sub(r'<p\b[^>]*>(?:(?!</p>).)*?href="(?:' + '|'.join(re.escape(n) for n in names) + r')".*?</p>', '',
                      contents, flags=re.S | re.I)
    book = Book()
    chapters = [_page_items(decoded(p.read_bytes())) for p in paths[1:]]
    first = ' '.join(words(m) for c in chapters[:1] for kind, m in c if kind == 'p')
    book_title = next((m for kind, m in _page_items(contents) if kind == 'h'), '')
    intro = [i for i in _page_items(foreword) if i[0] == 'p']
    intro_text = [words(m) for _, m in intro if not by_author(words(m)) and key(words(m)) != 'contents'
                  and not re.fullmatch(r'\s*<b>.*</b>\s*', m)]
    if intro_text and key(intro_text[0])[:100] not in key(first):
        title = next((words(m) for _, m in intro if re.fullmatch(r'\s*<b>.*</b>\s*', m) and key(words(m)) != 'contents'), 'Foreword')
        book.open(0, nice_title(title.rstrip('.:')))
        for _, m in intro:
            if by_author(words(m)) or key(words(m)) in (key(title), 'contents'):
                continue
            for one in prose(m):
                book.add(f'<p>{one}</p>')
    part = None
    for path, items in zip(paths[1:], chapters):
        if parts.get(path.name):
            part = parts[path.name]
            book.open(0, part)
        title = titles.get(path.name) or next((nice_title(m) for kind, m in items if kind == 'h'), path.stem)
        book.open(1 if part else 0, title)
        bare = re.sub(r'^(?:\d+|[IVXLC]+)\.\s*', '', title)
        # What the page repeats above its text: its part's and its own titles, the book's, the author.
        above = key(part or '') + key(title) + key(book_title)
        started = False
        for i, (kind, m) in enumerate(items):
            text = words(m) if kind == 'p' else m
            if key(text) in (key(title), key(bare), key(part or '-')) or i < 4 and kind == 'p' and by_author(text) \
                    or not started and key(text) and key(text) in above:
                continue
            if kind == 'h':
                book.add(f'<h4>{html.escape(nice_title(m), quote=False)}</h4>')
            elif re.fullmatch(r'\s*<b>(?:(?!</?b>).){1,200}</b>\s*', m, re.S) and not text.endswith(('"', '”')):
                book.add(f'<h4>{text}</h4>')
            else:
                started = True
                note = re.fullmatch(r'\s*\{\s*(\*+)\s*(.*?)\}\s*', m, re.S)
                if note and book.nodes and book.nodes[-1][2]:
                    star_note(book.nodes[-1][2], len(note[1]), note[2])
                    continue
                m = re.sub(r'\{\s*\*+\s*([^{}]+)\}', r'<note>\1</note>', m)
                for one in prose(m):
                    book.add(f'<p>{one}</p>')
    return book.result()


# Added 2026-11-21: STEM's books given whole on one page (Rossier's, Dennett's, Knight's Concise
# History of the Church), each section headed by an anchored paragraph its contents link to.
BARE_HEADING = re.compile(r'^(?:(?:chapter|letter|part|section)\s+)?(?:\d+|[IVXLC]+)\.?$', re.I)
FRONT_HEADING = re.compile(r'^(?:preface|prefatory|introduction|introductory|foreword|prefatory note)\b', re.I)
ANCHOR = re.compile(r'<(?:p|h\d)\b[^>]*\bid="?a\d')


def stem_contents(body):
    """({anchor: the contents' line for it}, where the contents end) from the links to the page's
    own anchors before its first anchored paragraph: "Chapter 1 Forgiveness of Sins"."""
    first = ANCHOR.search(body)
    links = [m for m in re.finditer(r'href="[^"#]*#(a\d+[a-z]?)"', body) if not first or m.start() < first.start()]
    line_end = re.compile(r'<br\b[^>]*>|</p>|</div>|</td>|<p\b', re.I)
    lines, end = {}, 0
    for m in links:
        start = max(body.rfind(tag, 0, m.start()) for tag in ('<br', '<p', '<td', '<div'))
        start = body.index('>', start) + 1 if start >= 0 else m.start()
        found = line_end.search(body, m.end())
        lines.setdefault(m[1], words(body[start:found.start() if found else m.end()]))
        # The contents end with the paragraph holding the last link (Knight's lists each chapter's
        # topics under it), or else with its line.
        inside = body.rfind('<p', 0, m.start()) > body.rfind('</p>', 0, m.start())
        closing = re.compile(r'</p>|<p\b', re.I).search(body, m.end()) if inside else found
        end = (closing.end() if closing[0].lower() == '</p>' or not inside else closing.start()) if closing else m.end()
    return lines, end


def stem_heading(markup, listed):
    """An anchored heading's title: the contents' line where the heading is only a number."""
    heading = re.sub(r'\.\.(?=\s)', '.', nice_title(markup))
    heading = re.sub(r'^(CHAPTER|LETTER|PART)\b', lambda m: m[1].capitalize(), heading)
    listed = nice_title(re.sub(r'^((?:chapter|letter|part)\s+\d+)\.?\s+', r'\1. ', listed, flags=re.I)) if listed else ''
    if BARE_HEADING.match(heading.rstrip('.')) and listed:
        bare = key(re.sub(r'^(?:chapter|letter|part)\s+', '', listed, flags=re.I))
        return listed if key(heading) and (key(listed).startswith(key(heading)) or bare.startswith(key(heading))) \
            else f'{heading.rstrip(".")}. {listed}'
    if listed and len(heading.split()) == 1 and key(heading) in key(listed) and len(listed) <= 120:
        return listed  # Dennett's "Rest": "God's Way of Rest, Power & Consecration"
    return heading


def read_stem_page(paths):
    """A book from STEM's pages that give it whole (or in parts: Dennett's Exodus): a section for
    each anchored heading; the first page's words before them (a preface) a section of their own,
    under its name; a page without anchors (a short paper) one section under its title. The site's
    title, byline and contents are left out; short bold lines are headings in the text, and STEM's
    starred notes ("{* …}") notes."""
    book = Book()
    for n, path in enumerate(Path(p) for p in paths):
        body = _body(decoded(path.read_bytes()))
        top = re.search(r'<h([12])\b[^>]*>(.*?)</h\1>', body, re.S)
        title = nice_title(top[2]).rstrip('.') if top else path.stem
        lines, cut = stem_contents(body)
        anchored = bool(ANCHOR.search(body))
        rest = body[cut:] if cut else body[top.end():] if top else body
        state = 'section' if not anchored else 'front'
        if not anchored:
            book.open(0, title)
        named, skip = None, set()
        for item in flow(rest):
            kind, markup = item[0], item[1] if item[0] == 'p' else item[2]
            ident = item[2].get('id', '') if kind == 'p' else ''
            text = words(markup)
            if re.fullmatch(r'a\d+[a-z]?', ident) and text:
                heading = stem_heading(markup, lines.get(ident, ''))
                # An epigraph before the preface (Knight's) goes under it.
                before = book.nodes.pop()[2] if book.nodes and book.nodes[-1][1] == 'Preface' and FRONT_HEADING.match(heading) else []
                book.open(0, heading.rstrip('.') if not heading.endswith(('?', '!', '”', '"', '.”')) else heading)
                book.nodes[-1][2].extend(before)
                skip, state = {key(t) for t in re.split(r'\.\s+', heading)} | {key(heading)}, 'section'
                continue
            if state == 'front':
                if n or BYLINE.match(text) or kind == 'h':
                    continue
                if len(text.split()) < 20:
                    if FRONT_HEADING.match(text):
                        named = nice_title(markup).rstrip('.:')
                    continue
                book.open(0, named or 'Preface')
                state = 'section'
            if key(text) in skip or text == 'Back' or BYLINE.match(text) and len(book.nodes[-1][2]) == 0:
                continue
            skip = set()
            note = re.fullmatch(r'\s*\{\s*(\*+)\s*(.*?)\}\s*', markup, re.S)
            if note and book.nodes[-1][2]:
                star_note(book.nodes[-1][2], len(note[1]), note[2])
            elif kind == 'h' or re.fullmatch(r'\s*<b>(?:(?!</?b>).){1,200}</b>\s*', markup, re.S) and not text.endswith(('"', '”')):
                book.add(f'<h4>{html.escape(nice_title(markup), quote=False)}</h4>')
            else:
                markup = re.sub(r'\{\s*\*+\s*([^{}]+)\}', r'<note>\1</note>', markup)
                for one in prose(markup):
                    book.add(f'<p>{one}</p>')
    return book.result()


# Darby's letters (added 2026-11-21): STEM's page for each, under the three volumes' lists.
def letter_title(number, paragraphs):
    """"12. Very Dear Brother [Mr Maylan] (Lausanne, July 5th, 1840)": the letter's number, its
    greeting (or its heading in brackets, "[to Plymouth from Ireland]") and the place and date it
    ends with, when it ends with them."""
    first = re.sub(r'^\s*p\d{1,3}\s+', '', paragraphs[0] if paragraphs else '')
    first = re.sub(r'\[(?:to the same|from the (?:french|german|italian))\.?\]\s*', '', first, flags=re.I)
    greeting = ''
    m = re.match(r'^(\[[^\]]{3,60}\])', first) if first.startswith('[to ') else None
    if m:
        greeting = m[1]
    else:
        m = re.match(r'^((?:[A-Z][\w.’\']*|\[[^\]]{1,40}\]|-)(?:[ ,]+(?:[A-Za-z][\w.’\']*|\[[^\]]{1,40}\]|-)){0,7}?),?\s+-\s', first)
        # "VERY DEAR BROTHER [Mr Maylan]": the words in capitals as a title's, the brackets as they are.
        greeting = re.sub(r'\[[^\]]*\]|\b[A-Z]{2,}\b', lambda w: w[0] if w[0].startswith('[') else w[0].lower() if w[0].lower() in SMALL and w.start() else w[0].capitalize(),
                          m[1]).rstrip(' ,') if m else ''
    dated = next((p.strip(' .') for p in reversed(paragraphs[-4:]) if len(p) < 90 and re.search(r'\b1[89]\d\d\b', p)
                  and not p.startswith('{')), '')
    title = f'{number}. {greeting}' if greeting else f'Letter {number}'
    return f'{title} ({dated})' if dated else title


def read_darby_letters(paths):
    """Darby's letters from STEM's pages: each volume (its list, volume-N.html) a part, each letter in
    it a section, in the list's order. STEM's page numbers ("p4", the Stow Hill edition's) and the
    page's own id ("[51002E]") are left out; a starred note in one paragraph ("{* …}") is a note."""
    paths = [Path(p) for p in paths]
    pages = {p.name: p for p in paths}
    book, done = Book(), set()
    for volume in sorted(p for p in paths if re.fullmatch(r'volume-\d\.html', p.name)):
        listing = decoded(volume.read_bytes())
        top = re.search(r'<h2\b[^>]*>(.*?)</h2>', listing, re.S)
        book.open(0, re.sub(r'^Letters of J\. N\. Darby\s*-\s*', '', words(top[1])) if top else volume.stem)
        for name, number in re.findall(r'href="[^"]*/(5\d{4}[A-Z]\.html)">(\d+)[A-Z]</a>', listing):
            if name not in pages or name in done:
                continue  # volume 3's list names its letter 324 twice
            done.add(name)
            text = decoded(pages[name].read_bytes())
            m = re.search(r'<div class="lettertext">(.*)</div>', text, re.S)
            items = [i[1] for i in flow(m[1] if m else _body(text)) if i[0] == 'p']
            items = [re.sub(r'^\s*p\d{1,3}\s+', '', i) for i in items if not re.fullmatch(r'\s*\[5\d{4}[A-Z]\]\s*', words(i))]
            book.open(1, letter_title(int(number), [words(i) for i in items]))
            for markup in items:
                note = re.fullmatch(r'\s*\{\s*(\*+)\s*([^{}]*)\}\s*', markup, re.S)
                if note and book.nodes[-1][2]:
                    star_note(book.nodes[-1][2], len(note[1]), note[2])
                else:
                    for one in prose(markup):
                        book.add(f'<p>{one}</p>')
    return book.result()


def verse_classes(items):
    """The classes of a calibre conversion's short lines (a hymn's lines, a sermon's occasion):
    paragraphs of the class average under 60 characters."""
    sizes = {}
    for item in items:
        if item[0] == 'p':
            sizes.setdefault(item[2].get('class', ''), []).append(len(words(item[1])))
    return {c for c, s in sizes.items() if c and len(s) >= 2 and sum(s) / len(s) < 60}


def add_lines(book, items, short):
    """Paragraphs into the book, a run of short lines of the short classes as one block of lines."""
    run = []

    def flush():
        if run:
            book.add('<p>' + '<br/>'.join(run) + '</p>' if len(run) > 1 else f'<p>{run[0]}</p>')
            run.clear()
    for markup, attrs in items:
        if (short is None or attrs.get('class', '') in short) and len(words(markup)) < 80:
            run.append(markup)
        else:
            flush()
            for one in prose(markup):
                book.add(f'<p>{one}</p>')
    flush()


# ------------------------------------------------------------------------------- On the Wing's EPUBs (2026-10-07)

OTW_LEFT_OUT = re.compile(r'^(?:notes|contents|publishers[’\']? foreword|publisher[’\']?s foreword)$', re.I)
OTW_DROPPED = re.compile(r'^(?:\d{1,4}|(?:east london|stepney green) tabernacle pulpit\.?|contents)$', re.I)


def epub_spine(path):
    """An EPUB's pages in reading order as (name, text), without calibre's cover page."""
    with zipfile.ZipFile(path) as z:
        opf_path = re.search(r'full-path="([^"]+)"', z.read('META-INF/container.xml').decode())[1]
        opf = z.read(opf_path).decode('utf-8', errors='replace')
        base = opf_path.rpartition('/')[0]
        items = {}
        for tag in re.findall(r'<item\b[^>]*>', opf):
            attrs = dict(re.findall(r'(\w[\w-]*)="([^"]*)"', tag))
            if 'id' in attrs and 'href' in attrs:
                items[attrs['id']] = urllib.parse.unquote(html.unescape(attrs['href']))
        pages = []
        for ref in re.findall(r'<itemref\b[^>]*\bidref="([^"]+)"', opf):
            href = items.get(ref, '')
            if href.endswith(('.html', '.xhtml', '.htm')) and not href.startswith(('jacket', 'titlepage')):
                pages.append((href, decoded(z.read(f'{base}/{href}' if base else href))))
        return pages


# Gross writes some Greek in a Greek font over Latin letters ("anqros popaqeia", "ecete"), each
# letter standing for its Greek one: these are put in Greek letters, "<" and ">" as the grave and
# acute accents the font draws.
KOINE = str.maketrans({**dict(zip('abgdezhqiklmnxoprstufcyw', 'αβγδεζηθικλμνξοπρστυφχψω')),
                       **dict(zip('ABGDEZHQIKLMNXOPRSTUFCYW', 'ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ')),
                       'v': 'ς', 'j': 'ς', '<': '̀', '>': '́'})


def koine_classes(path):
    """The classes an EPUB's stylesheets set in the Koine font."""
    with zipfile.ZipFile(path) as z:
        css = ''.join(z.read(n).decode('utf-8', errors='replace') for n in z.namelist() if n.endswith('.css'))
    return set(re.findall(r'\.([\w-]+)\s*\{[^}]*font-family:[^};]*Koine', css))


def in_greek(text, classes):
    """The spans of those classes in Greek letters (their tags left as they are)."""
    if not classes:
        return text

    def letters(words_):
        words_ = re.sub(r'σ(?![α-ω])', 'ς', html.unescape(words_).translate(KOINE))  # a word's last sigma
        return html.escape(unicodedata.normalize('NFC', words_), quote=False)

    def greek(m):
        return m[1] + re.sub(r'(?<=>)[^<]+|^[^<]+', lambda t: letters(t[0]), m[2]) + m[3]
    names = '|'.join(re.escape(c) for c in classes)
    return re.sub(rf'(<span\b[^>]*class="(?:{names})"[^>]*>)(.*?)(</span>)', greek, text, flags=re.S)


def read_onthewing(path, levels=None):
    """William Gross's modernized editions from On the Wing (calibre's conversions of his files):
    a section for each chapter's or sermon's heading (h1; Ames's, whose h1s are his two books,
    their chapters' h2s too), the lines above it on its page (a sermon's number and occasion)
    its own; the title page, with Gross's notice on his edition, a section of its own without
    its contents; his notes, each on a page of its own at the end, put where they're cited. A
    modern publisher's foreword (Sibbes's, from the Banner of Truth) is left out, and so are
    the running heads and page numbers."""
    levels = levels or ({1: 0, 2: 1} if 'marrow' in Path(path).name else {1: 0})
    pages = epub_spine(path)
    text = ''.join(_body(t) for _, t in pages)
    text = in_greek(re.sub(r'href="[^"#]*#', 'href="#', text), koine_classes(path))
    text, notes = lift_notes(text, r'note_\d+')
    # The contents' lines (links to the headings) and the notes' own headings.
    text = re.sub(r'<p\b[^>]*>(?:(?!</p>).)*?href="#id_?Toc[^"]*".*?</p>', '', text, flags=re.S | re.I)
    pages = [flow(superscripts(stanzas(page))) for page in text.split('')]
    short = verse_classes([i for items in pages for i in items])
    book, pending, skip = Book(), [], False

    def flush():
        if pending and not skip:
            add_lines(book, pending, None if book.nodes and book.nodes[-1][1] == 'Title page' else short)
        pending.clear()

    def kept(items):
        return [(i[1], i[2]) for i in items if i[0] == 'p' and not OTW_DROPPED.match(words(i[1]))]

    book.open(0, 'Title page')
    for items in pages:
        heads = [i for i, item in enumerate(items) if item[0] == 'h' and item[1] in levels and words(item[2])]
        pos = 0
        for n, at in enumerate(heads):
            before = kept(items[pos:at])
            if n:  # a second heading on the page: what's between belongs to the one before
                pending.extend(before)
                before = []
            flush()
            title = nice_title(items[at][2])
            if re.fullmatch(r'(?:THE REV\. )?[A-Z.\s]+[A-Z]+,', items[at][2].strip()):
                title = f'A Sermon by {nice_title(items[at][2].rstrip(","))}'
            skip = bool(OTW_LEFT_OUT.match(title))
            if not skip:
                book.open(levels[items[at][1]], title)
            pending.extend(before)
            pos = at + 1
        for item in items[pos:]:
            if item[0] == 'h':
                flush()
                if words(item[2]) and not skip and not OTW_LEFT_OUT.match(words(item[2])):
                    book.add(f'<h4>{html.escape(nice_title(item[2]), quote=False)}</h4>')
            else:
                pending.extend(kept([item]))
    flush()
    return [(d, t, put_notes(m, notes)) for d, t, m in book.result()]


# ------------------------------------------------------------------------------- Gutenberg's and Faded Page's HTML (2026-10-07)

def html_book_body(text):
    """A Project Gutenberg book without its header and licence (between its header and footer),
    or Faded Page's without its notice before the book and after it."""
    header = re.search(r'id="pg-header"', text)
    if header:
        end = text.find('</header>', header.end())
        footer = re.search(r'<(?:footer|section|div)\b[^>]*id="pg-footer"', text[end:])
        return text[end + 9:end + footer.start() if footer else len(text)]
    start = re.search(r'\*\*\*\s*START OF TH[^*]*\*\*\*', text)
    end = re.search(r'\*\*\*\s*END OF TH', text)
    if start:
        return text[start.end():end.start() if end else len(text)]
    return _body(text)


# ------------------------------------------------------------------------------- a journal in parts (2026-10-20)

# A journal's entry opening with its date ("Nov. 25.", "Jan. 1, 1838.", "March 5th.") or a year.
ENTRY = re.compile(r'^(?:(?:Jan|Feb|March|Mar|April|Apr|May|June|July|Aug|Sept|Sep|Oct|Nov|Dec)[a-z]*\.?\s+\d{1,2}\b'
                   r'|\d{1,2}(?:st|nd|rd|th)?\s+(?:of\s+)?(?:Jan|Feb|Mar|Apr|May|June|July|Aug|Sep|Oct|Nov|Dec)'
                   r'|(?:In|At|On|During|About)\s+(?:the\s+)?(?:year\s+|beginning\s+of\s+|end\s+of\s+|spring\s+of\s+|summer\s+of\s+|autumn\s+of\s+)?'
                   r'(?:(?:Jan|Feb|March|April|May|June|July|Aug|Sept|Oct|Nov|Dec)[a-z]*\s+)?18\d\d)')
JOURNAL_WORDS = 2500


def journal_title(paragraphs):
    """A stretch of a journal titled by the year it is mostly in, and the date its first entry
    opens with: "1847, from Nov. 25"; or the year alone."""
    years = Counter(int(y) for p in paragraphs for y in re.findall(r'\b(18[0-9]{2})\b', words(p)[:300]))
    if not years:
        return ''
    year = years.most_common(1)[0][0]
    for p in paragraphs[:3]:
        m = ENTRY.match(words(p))
        if m and not re.search(r'18\d\d', m[0]):
            return f'{year}, from {m[0].rstrip(".,")}'
    return str(year)


# A heading that is only a signature, a running head or a line of a title page.
NOT_SECTION = re.compile(r'^(?:george m[üu]ller|henry craik|continued|written by himself|[a-z]+ edition|to be also had\b.*'
                         r'|narrative|(?:first|second|third|fourth) part|.*["”]\.?|["“].*)[,.]?$', re.I)


def read_journal(paths, parts):
    """A journal in several files (Project Gutenberg's four parts of Müller's Narrative), each a
    part (`parts`, their titles) holding its sections: its own headings ("Review of the year
    1838", a preface) start one, and a dated entry starts one when the last has run past
    JOURNAL_WORDS, titled by the years it speaks of, so the reader and the subjects each get a
    stretch of a few thousand words, not a part of a hundred thousand. A heading that names no
    section ("A", "&c.") stays in the text."""
    out = []
    for path, part in zip(paths, parts):
        items = flow(superscripts(stanzas(clean(html_book_body(decoded(Path(path).read_bytes()))))))
        out.append((0, part, ''))
        sections, title, body, count, started = [], None, [], 0, False

        def close():
            if len(words(''.join(body)).split()) >= 10:
                named = title or ('Title page' if not sections and count < 200 else '') or journal_title(body) or (re.sub(r'(?:, continued)+$', '', sections[-1][0]) + ', continued'
                                                          if sections else 'Opening')
                sections.append((named, body[:]))

        for item in items:
            if item[0] == 'h':
                text = nice_title(item[2])
                if not started:
                    started = item[1] >= 3 or 'preface' in text.lower()
                    if item[1] < 3 and 'preface' not in text.lower():
                        continue  # the book's own title over the first part
                if re.fullmatch(r'narrative[,.]?', text, re.I):
                    close()  # the narrative itself begins: titled by its years
                    title, body, count = None, [], 0
                elif len(re.sub(r'[^A-Za-z]', '', text)) >= 6 and not NOT_SECTION.match(text):
                    close()
                    title, body, count = text, [], 0
                else:
                    body.append(f'<h4>{html.escape(text, quote=False)}</h4>')
                continue
            if not started:
                continue  # the e-text's makers, before the book's title
            line = words(item[1])
            if count >= JOURNAL_WORDS and ENTRY.match(line) or count >= 2 * JOURNAL_WORDS:
                close()
                title, body, count = None, [], 0
            for one in prose(item[1]):
                body.append(f'<p>{one}</p>')
            count += len(line.split())
        close()
        seen = Counter()
        for t, b in sections:
            t = re.sub(r'(?:, continued)+$', ', continued', t)
            seen[t] += 1
            out.append((1, t if seen[t] == 1 else f'{t} ({seen[t]})', ''.join(b)))
    return out


# ------------------------------------------------------------------------------- plymouthbrethren.org (2026-10-20)

def pb_page(path):
    """One page of plymouthbrethren.org: (its title, its flow), the work's body only, without the
    site's menus and its licence line after the work."""
    text = decoded(Path(path).read_bytes())
    title = re.search(r'<title>(.*?)(?:\s*\|[^<]*)?</title>', text, re.S)
    start = text.find('field--name-body')
    body = text[text.find('>', start) + 1:] if start >= 0 else ''
    end = re.search(r'This work is licensed under|<img[^>]*Creative Commons|<div[^>]*class="node__links"', body)
    body = body[:end.start()] if end else body
    return (' '.join(html.unescape(title[1]).split()) if title else Path(path).stem), flow(clean(body))


def pb_markup(item):
    """A paragraph as the reader shows it: a quotation (the site's "quote" class) in italics."""
    markup = item[1]
    if 'quote' in (item[2].get('class') or ''):
        return f'<p><i>{markup}</i></p>'
    return ''.join(f'<p>{one}</p>' for one in prose(markup))


def read_pb_pages(paths, mode):
    """William MacDonald's works from plymouthbrethren.org (with his permission; the site's
    CC BY-NC-SA 4.0): `mode` 'book', one page whose headings are its chapters; 'months', a page a
    month (One Day at a Time) whose headings are its days; 'articles', a page an article, its own
    headings kept in its text."""
    book = Book()
    for path in paths:
        title, items = pb_page(path)
        if mode != 'book':
            book.open(0, title)
        for item in items:
            if item[0] == 'h':
                text = nice_title(item[2])
                if re.fullmatch(r'book navigation', text, re.I):
                    break  # the site's links to the next page
                if not re.search(r'[A-Za-z]{2}', text) or re.match(r'©', text) or key(text) == key(title):
                    continue
                if mode == 'articles' or item[1] > 2:
                    book.add(f'<h4>{html.escape(text, quote=False)}</h4>')
                else:
                    book.open(0 if mode == 'book' else 1, text)
                continue
            book.add(pb_markup(item))
    return book.result()


# ------------------------------------------------------------------------------- a PDF of his own (2026-10-20)

NUMBER_WORDS = {w: str(i) for i, w in enumerate(
    'one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen '
    'nineteen twenty'.split(), 1)}
NEVER = r'(?!x)x'


# Lines a PDF carries that aren't the book's (the author, 2026-11-28: "remove all necessary watermarks like
# the pdfdrive one"), left out by every PDF reader: a sharing site's stamp on a line of its own
# ("PDFDrive.com" at the end of each chapter), and a printer's slug, the layout file's name with its
# date, time or page ("I Don'tDesireGod.46522.i04.qxd", "8/13/04", "3:02 PM", "Page 8") on each page.
STAMP = re.compile(r'(?:https?://)?(?:www\.)?(?:PDFDrive\.com|dokumen\.pub|pdfdrive\.com|ebook3000\.com'
                   r'|wowebook\.(?:org|com)|z-lib(?:rary)?\.\w+|1lib\.\w+|libgen\.\w+)/?', re.I)
SLUG = re.compile(r'\S.{0,80}\.(?:qxd|qxp|indd)(?:\s+\d+)?')
SLUG_PART = re.compile(r'\d{1,2}/\d{1,2}/\d{2,4}(?:\s+\d{1,2}:\d\d(?::\d\d)?\s*[AP]M)?|\d{1,2}:\d\d(?::\d\d)?\s*[AP]M|Page \d+')


def unstamped(text):
    """pdftotext's `text` without its STAMP lines and SLUG blocks (the slug's own line, then up to three
    date, time or page lines, blank lines between); a page break (\\f) on a line left out moves to the next."""
    lines = text.split('\n')
    out, page, i = [], False, 0
    while i < len(lines):
        bare = lines[i].replace('\f', '').strip()
        if not (STAMP.fullmatch(bare) or SLUG.fullmatch(bare)):
            line = lines[i]
            if page and line.replace('\f', '').strip():
                line, page = ('\f' + line if '\f' not in line else line), False
            out.append(line)
            i += 1
            continue
        page = page or '\f' in lines[i]
        end, k, parts = i + 1, i + 1, 0
        while SLUG.fullmatch(bare) and k < len(lines) and parts < 3:
            part = lines[k].replace('\f', '').strip()
            if part and not SLUG_PART.fullmatch(part):
                break
            page = page or '\f' in lines[k]
            k += 1
            if part:
                parts, end = parts + 1, k
        i = end
    return '\n'.join(out)


def stamped_run(text):
    """A run of a typeset PDF that isn't the book's: a STAMP, a SLUG, or a slug's date and time."""
    bare = text.strip()
    return bool(STAMP.fullmatch(bare) or SLUG.fullmatch(bare)
                or re.fullmatch(r'\d{1,2}/\d{1,2}/\d{2,4}\s+\d{1,2}:\d\d(?::\d\d)?\s*[AP]M', bare))


def note_mark(n, after_verse=True):
    """Endnote n's mark in a PDF's text: after a word or a stop ("neighborhood.16", "Trial.”182",
    "rights” 154—", "example. 113"), alone on a line, or after the verse closing an epigraph
    ("Micah 6:815"; not with after_verse false, where an epigraph's reference "Romans 3:24" would
    read as note 4's mark: server/scanned_pdf)."""
    verse = rf'|(?<=:\d){n}$' if after_verse else ''
    return re.compile(rf'(?<=[A-Za-z.,;!?”’)\]]){n}(?=[\s—]|$)|(?<=[.!?”’:)] ){n}(?=[\s—]|$)|^{n}${verse}', re.M)


def mark_notes(text, count):
    """Each of the notes' marks, in order, as \\x00first-last\\x00; a mark the PDF lost goes with
    the next one's note, and any left at the end with the last paragraph."""
    out, pos, n = [], 0, 1
    while n <= count:
        m = note_mark(n).search(text, pos)
        nxt = note_mark(n + 1).search(text, pos) if n < count else None
        first = n
        if not m or nxt and nxt.start() < m.start():
            if not nxt:
                break
            m, n = nxt, n + 1
        out.append(f'{text[pos:m.start()]}\x00{first}-{n}\x00')
        pos, n = m.end(), n + 1
    return ''.join(out) + text[pos:] + (f'\x00{n}-{count}\x00' if n <= count else '')


def pdf_endnotes(lines):
    """A PDF's endnotes ("1 The Corporation …", running on over lines and pages), each chapter's
    heading among them ("TWO - Justice and the Old Testament") left out."""
    notes = []
    for line in lines:
        bare = line.replace('\f', '').strip()
        m = re.match(r'(\d{1,3})\.? (.+)', bare)
        if m and int(m[1]) == len(notes) + 1:
            notes.append([m[2]])
        elif notes and bare and not re.fullmatch(r'[A-Z]+(?: \d+)? - .+', bare):
            notes[-1].append(bare)
    return [re.sub(r'(\w)- (\w)', r'\1-\2', ' '.join(n)) for n in notes]


def letters(text):
    """A heading's letters only, upper case, for matching a notes label to its chapter."""
    return re.sub(r'[^A-Z]', '', text.upper())


def chapter_endnotes(lines, begin, top, spec, number, heading):
    """Endnotes numbered again in each chapter (Keller's Preaching: "CHAPTER 2: PREACHING THE GOSPEL
    EVERY TIME", then "1. This chapter …"), under labels that `spec`'s `chapter_notes` matches. Each
    label's notes go to the section whose title it names, marked in that section's text alone; a note
    holding its own numbered list keeps it (only the next number starts a note). The notes run from the
    `notes` line to `notes_end` (or the book's end). A label may name its chapter after a dash too
    (Hidden Christmas's "CHAPTER 1—A LIGHT HAS DAWNED"). Returns (the notes in order, the lines with each
    section's marks as \x00first-last\x00 counted across the book)."""
    label = re.compile(spec['chapter_notes'])
    end = re.compile(spec.get('notes_end') or NEVER)
    bottom = next((i for i in range(top + 1, len(lines)) if end.fullmatch(lines[i].replace('\f', '').strip())), len(lines))
    groups = []
    for line in lines[top + 1:bottom]:
        bare = line.replace('\f', '').strip()
        m = re.match(r'(\d{1,3})\.? (.+)', bare)
        if label.fullmatch(bare):
            groups.append((letters(re.sub(r'^(?:CHAPTER \d+|[A-Z]+)(?:: |—)', '', bare)), letters(bare), []))
        elif groups and m and int(m[1]) == len(groups[-1][2]) + 1:
            groups[-1][2].append([m[2]])
        elif groups and groups[-1][2] and bare:
            groups[-1][2][-1].append(bare)
    # The body's sections: where each opens and its title's letters (a chapter's title is the line after its number).
    opens = []
    for i in range(begin, top):
        bare = lines[i].replace('\f', '').strip()
        if i == begin or heading.fullmatch(bare):
            opens.append((i, i + 1, letters(spec.get('start_title') or bare) if i == begin else letters(bare)))
        elif number.fullmatch(bare):
            j = next((k for k in range(i + 1, top) if lines[k].strip()), i + 1)
            lines = lines[:j] + [re.sub(r'(?<=[A-Z])\d{1,2}$', '', lines[j])] + lines[j + 1:]  # "EVERY TIME1": a note's mark
            opens.append((i, j + 1, letters(re.sub(r'\d{1,2}$', '', lines[j].replace('\f', '').strip()))))
    notes, out = [], lines[:begin]
    for n, (at, body, title) in enumerate(opens):
        stop = opens[n + 1][0] if n + 1 < len(opens) else top
        # A label may name the chapter's title, or its end ("Prodigal Prophet" for "Introduction: Prodigal Prophet").
        group = next((g for g in groups if g[0] and (title.startswith(g[0]) or g[0].startswith(title) or title == g[1]
                                                     or title.endswith(g[0]))), None)
        out += lines[at:body]
        text = '\n'.join(lines[body:stop])
        if group and group[2]:
            base = len(notes)
            notes += [re.sub(r'(\w)- (\w)', r'\1-\2', ' '.join(note)) for note in group[2]]
            text = re.sub('\x00(\\d+)-(\\d+)\x00', lambda m: f'\x00{int(m[1]) + base}-{int(m[2]) + base}\x00',
                          mark_notes(text, len(group[2])))
        out += text.split('\n')
    return notes, out + lines[bottom:]


def joined_dropcaps(lines):
    """A drop capital on a line of its own ("C"), its word's rest on the next line with text
    ("hristmas is …"), joined again ("Christmas is …")."""
    out, i = [], 0
    while i < len(lines):
        bare = lines[i].replace('\f', '').strip()
        nxt = next((j for j in range(i + 1, min(i + 3, len(lines))) if lines[j].replace('\f', '').strip()), None)
        if re.fullmatch(r'[A-Z]', bare) and nxt is not None and re.match(r'[a-z]', lines[nxt].replace('\f', '').strip()):
            out.append(lines[i].replace(bare, '') + bare + lines[nxt].replace('\f', '').strip())
            i = nxt + 1
            continue
        out.append(lines[i])
        i += 1
    return out


def read_pdf_book(path, spec):
    """A book from a PDF (one of the author's own, e.g. the condensed Autobiography of George Müller),
    through poppler's `pdftotext`: its lines joined into paragraphs (a paragraph ends on a line
    that closes a sentence and stops short of the page's width), its chapters where `spec`'s
    `chapter` pattern matches a line (title, number) and its other headings where `headings`
    does; what comes before `start` (the contents) left out. Optional: `number`, a chapter's
    number on a line of its own with its title on the next ("TWO" and "JUSTICE AND THE OLD
    TESTAMENT"); `notes`, the line starting the endnotes, which run to the next heading and each
    go where it's cited; `stop`, the line the book ends at; `pages`, a paragraph carried on over a
    page break when its sentence is unfinished; `caps`, how a heading in capitals is titled;
    `start_title`, the opening section's title when `start` is the last line of a longer heading;
    `folio`, a page's number on a line of its own (left out); `breaks`, a line that only ends a paragraph;
    `drop`, a line left out (a part's title the e-book spaced into letters, "C HR ISTOL OG Y");
    `subheads`, a heading inside a chapter (Everyone's a Theologian's "THEOLOGY DEFINED"), kept as
    an <h4> in its section; `start_nth`, which line matching `start` the text begins at (the contents
    often hold the same heading first); `chapter_notes` and `notes_end`, notes numbered again in each
    chapter (chapter_endnotes); `dropcaps`, a chapter's first letter on a line of its own ("C",
    then "hristmas is …") joined to its word again; `subhead_lines`, a subhead run over two lines
    kept as one."""
    import shutil
    import subprocess
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    text = unstamped(subprocess.run([tool, '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout)
    lines = [line.rstrip() for line in text.split('\n')]  # a page's first line keeps its \f (splitlines would cut it)
    plain = [line.replace('\f', '') for line in lines if line.replace('\f', '')]
    width = sorted(len(line) for line in plain)[int(0.9 * len(plain))] if plain else 80
    chapter = re.compile(spec.get('chapter') or NEVER)
    heading = re.compile(spec.get('headings') or NEVER)
    number = re.compile(spec.get('number') or NEVER)
    stop = re.compile(spec.get('stop') or NEVER)
    folio = re.compile(spec.get('folio') or NEVER)
    breaks = re.compile(spec.get('breaks') or NEVER)
    dropped = re.compile(spec.get('drop') or NEVER)
    subhead = re.compile(spec.get('subheads') or NEVER)
    caps = spec.get('caps') or (lambda title: title)
    starts = [i for i, line in enumerate(lines) if re.fullmatch(spec['start'], line.replace('\f', '').strip()) and '....' not in line]
    # `start_nth`: the start's heading also stands in the contents, so the text begins at a later one.
    begin = starts[spec.get('start_nth', 1) - 1] if len(starts) >= spec.get('start_nth', 1) else len(lines)
    notes = []
    if spec.get('notes'):
        top = next((i for i in range(begin, len(lines)) if re.fullmatch(spec['notes'], lines[i].replace('\f', '').strip())), None)
        if top is not None and spec.get('chapter_notes'):
            notes, lines = chapter_endnotes(lines, begin, top, spec, number, heading)
        elif top is not None:
            end = re.compile(spec['notes_end']) if spec.get('notes_end') else heading
            bottom = next((i for i in range(top + 1, len(lines)) if end.fullmatch(lines[i].replace('\f', '').strip())), len(lines))
            notes = pdf_endnotes(lines[top + 1:bottom])
            lines = lines[:begin] + mark_notes('\n'.join(lines[begin:top]), len(notes)).split('\n') + lines[bottom:]
    if spec.get('dropcaps'):
        lines = lines[:begin] + joined_dropcaps(lines[begin:])  # begin stays where it is
    book, para, pending, gap = Book(), [], None, False
    last_head, head_text = None, ''

    def closes(line):
        return re.search(r'[.!?:"”’)]$', re.sub(r'\x00[\d-]+\x00$', '', line))

    def end_para():
        if para:
            joined = html.escape(re.sub(r'(\d)– (\d)', r'\1–\2', re.sub(r'(\w)- (\w)', r'\1-\2', ' '.join(para))), quote=False)
            # A range whose dash the e-book lost ("Matthew 6:1924"): no verse has four digits.
            joined = re.sub(r'\b(\d{1,3}):(\d\d)(\d\d)\b', lambda m: f'{m[1]}:{m[2]}–{m[3]}' if int(m[2]) < int(m[3]) else m[0], joined)
            joined = re.sub(r' ?\x00(\d+)-(\d+)\x00', lambda m: ''.join(
                f'<note>{html.escape(notes[k - 1], quote=False)}</note>' for k in range(int(m[1]), int(m[2]) + 1)), joined)
            book.add(f'<p>{joined}</p>')
            para.clear()

    def titled(line):
        return caps(line) if line.isupper() else line

    def chapter_title(numbered, title):
        word = re.sub(r'^chapter\s+', '', numbered, flags=re.I)
        n = NUMBER_WORDS.get(word.lower(), word)
        return f'Chapter {n}. {title}' if n.isdigit() else f'{titled(numbered)}: {title}'

    for i in range(begin, len(lines)):
        line = lines[i]
        bare = line.replace('\f', '').strip()
        if i == begin:
            if number.fullmatch(bare):
                pending = bare
            else:
                book.open(0, spec.get('start_title') or bare)
            continue
        if stop.fullmatch(bare):
            break
        if not bare:
            gap = True
            continue
        if folio.fullmatch(bare) or dropped.fullmatch(bare):  # the page's number, at its foot
            continue
        if breaks.fullmatch(bare):  # a mark between a poem's stanzas
            end_para()
            continue
        page = line.startswith('\f')
        # Carried on over the page only when its last line ran to the margin, unfinished (not a heading).
        if (gap or page) and not (spec.get('pages') and page and para and not closes(para[-1]) and len(para[-1]) > 0.7 * width):
            end_para()
        gap = False
        if pending is not None:
            book.open(0, chapter_title(pending, titled(bare)))
            pending = None
            continue
        if subhead.fullmatch(bare) and not (number.fullmatch(bare) or heading.fullmatch(bare)):
            end_para()
            if spec.get('subhead_lines') and last_head == i - 1:  # its second line ("… READ OTHER", "STORIES")
                book.nodes[-1][2][-1] = f'<h4>{html.escape(titled(head_text + " " + bare), quote=False)}</h4>'
                head_text += ' ' + bare
            else:
                book.add(f'<h4>{html.escape(titled(bare), quote=False)}</h4>')
                head_text = bare
            last_head = i
            continue
        m = chapter.fullmatch(bare)
        if number.fullmatch(bare) or m or heading.fullmatch(bare):
            end_para()
            if number.fullmatch(bare):
                pending = bare
            else:
                book.open(0, f'Chapter {m[2]}. {m[1]}' if m else titled(bare))
            continue
        para.append(bare)
        if closes(bare) and len(line.replace('\f', '')) < 0.85 * width:
            end_para()
    end_para()
    return book.result()


def read_ebook_pdf(path, spec):
    """An e-book saved as a PDF (e.g. Penguin's The Reason for God), read through `pdftohtml -xml`
    so inline italics, centered and bold subheadings, small-caps chapter titles, parts, and
    per-chapter superscript endnotes (blue link runs) all come through cleanly. `spec` names
    `start` (and `nth`, default 1, to skip a contents entry), `notes` (line starting the endnotes),
    `stop` (line ending the endnotes/book, e.g. INDEX), `number` (numbered chapters, parts and
    titled back-matter like EPILOGUE), `headings` (single-line sections like PREFACE, INTRODUCTION),
    `notes_groups` (bold section labels inside NOTES), `drop` (publisher promo lines left out),
    and `caps` (title-casing all-caps headings)."""
    import shutil
    import subprocess
    tool = shutil.which('pdftohtml') or '/opt/homebrew/bin/pdftohtml'
    xml = subprocess.run([tool, '-xml', '-i', '-q', '-stdout', '-enc', 'UTF-8', str(path)],
                         capture_output=True, check=True, text=True).stdout
    fonts = {int(m[1]): (int(m[2]), m[3], m[4])
             for m in re.finditer(r'<fontspec id="(\d+)" size="(\d+)" family="([^"]+)" color="([^"]+)"/>', xml)}
    note_color = spec.get('note_color', '#0000ed')
    note_max_size = spec.get('note_max_size', 17)
    pages = []
    for pm in re.finditer(r'<page number="(\d+)"[^>]*width="(\d+)"[^>]*>(.*?)</page>', xml, re.S):
        pw = int(pm[2])
        runs = []
        for m in re.finditer(r'<text top="(\d+)" left="(\d+)" width="(\d+)" height="(\d+)" font="(\d+)">(.*?)</text>', pm[3], re.S):
            top, left, w, h, f, raw = int(m[1]), int(m[2]), int(m[3]), int(m[4]), int(m[5]), m[6]
            size, _, col = fonts.get(f, (0, '', ''))
            raw = re.sub(r'</?a\b[^>]*>', '', raw)
            if stamped_run(html.unescape(re.sub(r'<[^>]+>', '', raw))):
                continue
            is_sup = (col.lower() == note_color.lower() and size <= note_max_size
                      and bool(re.fullmatch(r'\s*\d+\s*', re.sub(r'<[^>]+>', '', raw))))
            runs.append((top, left, w, h, size, col, raw, is_sup))
        lines, sups = [], []
        for r in sorted(runs, key=lambda x: (x[0] + x[3], x[1])):
            if r[7]:
                sups.append(r)
                continue
            base = r[0] + r[3]
            if lines and abs(base - lines[-1][0]) <= 8:
                lines[-1][1].append(r)
            else:
                lines.append([base, [r]])
        for s in sups:
            best = min(lines, key=lambda ln: abs(min(r[0] for r in ln[1]) - s[0]), default=None)
            if best and abs(min(r[0] for r in best[1]) - s[0]) <= 12:
                best[1].append(s)
        pages.append((pw, [(base, sorted(rs, key=lambda x: x[1])) for base, rs in lines]))

    hyphened = set()
    for _, plines in pages:
        for _, rs in plines:
            txt = html.unescape(re.sub(r'<[^>]+>', '', ''.join(r[6] for r in rs if not r[7])))
            hyphened.update(w.lower() for w in re.findall(r'\b\w+-\w+\b', txt))

    caps = spec.get('caps') or (lambda t: t)
    drop_re = re.compile(spec.get('drop') or NEVER)
    num_re = re.compile(spec.get('number') or NEVER)
    head_re = re.compile(spec.get('headings') or NEVER)
    notes_re = re.compile(spec.get('notes') or NEVER)
    stop_re = re.compile(spec.get('stop') or NEVER)
    group_re = re.compile(spec.get('notes_groups') or NEVER)
    start_re = re.compile(spec['start'])
    nth = spec.get('nth', 1)

    def plain_of(rs):
        return ' '.join(html.unescape(re.sub(r'<[^>]+>', '', ''.join(r[6] for r in rs if not r[7]))).split())

    def title_of(rs):
        sizes = {r[4] for r in rs if not r[7] and re.sub(r'<[^>]+>', '', r[6]).strip()}
        if 25 in sizes and 17 in sizes:
            return ' '.join(''.join(
                (t.lower() if r[4] == 17 else t)
                for r in rs if not r[7]
                for t in [html.unescape(re.sub(r'<[^>]+>', '', r[6]))]
            ).split())
        t = plain_of(rs)
        return caps(t) if t.isupper() else t

    def is_all_tag(rs, tag, allow_large=False):
        non_sup = [r for r in rs if not r[7] and re.sub(r'<[^>]+>', '', r[6]).strip()]
        if not non_sup or (not allow_large and any(r[4] >= 30 for r in non_sup)):
            return False
        rem = re.sub(rf'<{tag}>.*?</{tag}>', '', ''.join(r[6] for r in non_sup), flags=re.S)
        return not re.sub(r'</?(?:i|b)>', '', rem).strip()

    def markup_of(rs):
        out = []
        for r in rs:
            if r[7]:
                out.append(f'\x00{re.sub(r"<[^>]+>", "", r[6]).strip()}\x00')
            else:
                out.append(re.sub(r'</?b>', '', r[6]) if r[4] >= 30 else r[6])
        s = ''.join(out)
        if rs and rs[0][4] >= 30:
            s = re.sub(r'</?b>', '', s)
        s = re.sub(r'</b>\s*<b>', ' ', re.sub(r'</b><b>', '', s))
        return re.sub(r'</i>\s*<i>', ' ', re.sub(r'</i><i>', '', s))

    def join_lines(lns):
        out = ''
        for line in lns:
            line = re.sub(r'\s+', ' ', line).strip()
            m = re.search(r'(\w+)-((?:</i>|</b>)?)$', out)
            first = re.match(r'(?:<i>|<b>)?([A-Za-z]\w*)', line)
            if m and first:
                whole = f'{m[1]}-{first[1]}'
                keep = whole.lower() in hyphened or first[1][0].isupper()
                out = out[:m.start()] + m[1] + ('-' if keep else '') + m[2] + line
            else:
                out = f'{out} {line}' if out else line
        out = re.sub(r'</i>\s*<i>', ' ', re.sub(r'</i><i>', '', out))
        return re.sub(r'</b>\s*<b>', ' ', re.sub(r'</b><b>', '', out))

    def centered(rs, pw):
        non_sup = [r for r in rs if not r[7]]
        if not non_sup:
            return False
        left = non_sup[0][1]
        right = max(r[1] + r[2] for r in non_sup)
        return abs((left + right) / 2 - pw / 2) <= 4 and not (148 <= left <= 152) and left > 120

    # First pass: collect per-chapter endnotes between `notes` and `stop`.
    notes_by_key, in_notes, cur_key, cur_note = {}, False, None, None
    for _, plines in pages:
        for _, rs in plines:
            txt = plain_of(rs)
            if not txt:
                continue
            if not in_notes:
                if notes_re.fullmatch(txt):
                    in_notes = True
                continue
            if stop_re.fullmatch(txt):
                in_notes = False
                break
            if group_re.fullmatch(txt) and is_all_tag(rs, 'b'):
                if cur_key and cur_note:
                    notes_by_key[cur_key][cur_note[0]] = join_lines(cur_note[1])
                    cur_note = None
                cur_key = txt.split('—')[0].strip().upper()
                notes_by_key[cur_key] = {}
                continue
            m = re.match(r'^(\d+)\.\s*(.*)', markup_of(rs))
            expected = len(notes_by_key[cur_key]) + (2 if cur_note else 1) if cur_key else 0
            if cur_key and m and int(m[1]) == expected:
                if cur_note:
                    notes_by_key[cur_key][cur_note[0]] = join_lines(cur_note[1])
                cur_note = (int(m[1]), [m[2]])
            elif cur_note:
                cur_note[1].append(markup_of(rs))
    if cur_key and cur_note:
        notes_by_key[cur_key][cur_note[0]] = join_lines(cur_note[1])

    # Second pass: read body from `nth` match of `start` to `notes` or `stop`.
    book, seen_start, done = Book(), 0, False
    para, para_kind, cur_notes, in_part, pending_num, pending_title = [], None, {}, False, None, []

    def end_para():
        nonlocal para_kind
        if not para:
            para_kind = None
            return
        j = re.sub(r'\s*\x00(\d+)\x00', lambda m: f'<note>{cur_notes[int(m[1])]}</note>' if int(m[1]) in cur_notes else '',
                   join_lines(para))
        if para_kind == 'head':
            book.add(f'<h4>{re.sub(r"</?(?:b|i)>", "", j)}</h4>')
        else:
            book.add(f'<p>{j}</p>')
        para.clear()
        para_kind = None

    def flush_pending():
        nonlocal pending_num, in_part, cur_notes
        if not pending_num:
            return
        title = ' '.join(pending_title)
        pending_title.clear()
        sec_key = pending_num
        cur_notes = notes_by_key.get(sec_key, {})
        if sec_key.startswith('PART '):
            book.open(0, f'{caps(sec_key)}: {title}')
            in_part = True
        elif sec_key.lower() in NUMBER_WORDS:
            book.open(1 if in_part else 0, f'Chapter {NUMBER_WORDS[sec_key.lower()]}. {title}')
        else:
            in_part = False
            book.open(0, f'{caps(sec_key)}: {title}' if title else caps(sec_key))
        pending_num = None

    for pw, plines in pages:
        prev_base, prev_left = None, None
        for idx, (base, rs) in enumerate(plines):
            txt = plain_of(rs)
            if not txt:
                continue
            if seen_start < nth:
                if start_re.fullmatch(txt):
                    seen_start += 1
                    if seen_start == nth:
                        book.open(0, caps(txt) if txt.isupper() else txt)
                        cur_notes = notes_by_key.get(txt.upper(), {})
                continue
            if notes_re.fullmatch(txt) or stop_re.fullmatch(txt):
                flush_pending()
                end_para()
                done = True
                break
            if drop_re.fullmatch(txt):
                continue
            non_sup = [r for r in rs if not r[7]]
            left = non_sup[0][1]
            right = max(r[1] + r[2] for r in non_sup)
            mid = (left + right) / 2
            gap = (base - prev_base) if prev_base is not None else 999
            next_gap = (plines[idx + 1][0] - base) if idx + 1 < len(plines) else 999
            prev_base = base
            if num_re.fullmatch(txt) and is_all_tag(rs, 'b', allow_large=True) and abs(mid - pw / 2) <= 15:
                flush_pending()
                end_para()
                pending_num = txt
                continue
            if head_re.fullmatch(txt) and is_all_tag(rs, 'b', allow_large=True) and abs(mid - pw / 2) <= 15:
                flush_pending()
                end_para()
                in_part = False
                book.open(0, caps(txt) if txt.isupper() else txt)
                cur_notes = notes_by_key.get(txt.upper(), {})
                continue
            if pending_num is not None:
                if abs(mid - pw / 2) <= 15 and (is_all_tag(rs, 'b', allow_large=True) or 25 in [r[4] for r in non_sup]):
                    pending_title.append(title_of(rs))
                    continue
                flush_pending()
            next_c = idx + 1 < len(plines) and centered(plines[idx + 1][1], pw)
            prev_c = idx > 0 and centered(plines[idx - 1][1], pw)
            is_c = (centered(rs, pw) and not txt.startswith('—') and not is_all_tag(rs, 'i', allow_large=True)
                    and (gap >= 55 or prev_c) and (next_gap >= 40 or next_c))
            is_b = is_all_tag(rs, 'b') and left <= 160
            if is_c or is_b:
                if para_kind != 'head' or (gap >= 40 and gap != 999):
                    end_para()
                    para_kind = 'head'
                para.append(markup_of(rs))
                continue
            if para_kind == 'head':
                end_para()
            leading = 19 if any(r[4] == 17 for r in non_sup) else 26
            is_new = ((gap != 999 and gap > leading * 1.35)
                      or (135 <= left <= 155 and (prev_left is None or prev_left < 130))
                      or (left >= 200 and '<b>' in non_sup[0][6]))
            if gap == 999 and para:
                if (135 <= left <= 155 and not (prev_left and prev_left >= 145)) or (left >= 200 and '<b>' in non_sup[0][6]):
                    is_new = True
                else:
                    prev_plain = re.sub(r'\x00\d+\x00', '', re.sub(r'<[^>]+>', '', para[-1])).strip()
                    if re.search(r'[.!?:“”"’)]$', prev_plain) and len(prev_plain) < 60:
                        is_new = True
            if is_new:
                end_para()
            para.append(markup_of(rs))
            prev_left = left
        if done:
            break
    flush_pending()
    end_para()
    return book.result()


# ------------------------------------------------------------------------------- a typeset PDF of his own (2026-11-06)

# Fonts whose letters stand for others (Crossway's transliteration font) or that only an old
# encoding reads (its Greek and Hebrew): the transliteration mapped, the others named.
TRANSLIT = str.maketrans({'ø': 'ō', 'Σ': 'ē'})
UNREADABLE = {'GraecaII': '[Greek]', 'HebraicaII': '[Hebrew]'}


def typeset_pages(path, letterspaced=False, dropcap=None, tolerance=3, spaced=False, rights=None, run_gaps=None):
    """A printer's PDF through poppler's `pdftohtml -xml`: each page as its lines top to bottom,
    a line as its runs left to right, a run (left, size, family, text). A run sits on a line when
    its top is within `tolerance` points of the line's (a note's mark a point or two above it).
    Asked for (read_typeset_pdf's spec): runs set letter by letter closed up (`letterspaced`), and a
    drop capital of `dropcap` size or more put on its word (dropcapped); `spaced`, lines set letter
    by letter read again from where their letters stand (respaced); `rights`, a dict filled with
    each line's right edge, by (page's index, line's top); `run_gaps`, how far apart two runs on a
    line stand when a space the PDF left out belongs between them ("through" + "The Life")."""
    import shutil
    import subprocess
    tool = shutil.which('pdftohtml') or '/opt/homebrew/bin/pdftohtml'
    xml = subprocess.run([tool, '-xml', '-i', '-q', '-stdout', '-enc', 'UTF-8', str(path)],
                         capture_output=True, check=True, text=True).stdout
    fonts = {m[0]: (int(m[1]), m[2]) for m in re.findall(r'<fontspec id="(\d+)" size="(\d+)" family="(?:[A-Z]{6}\+)?([^"]+)"', xml)}
    pages, boxes = [], None
    for page in re.split(r'<page number="\d+"[^>]*>', xml)[1:]:
        runs, widths = [], {}
        for top, left, width, font, text in re.findall(r'<text top="(\d+)" left="(\d+)" width="(\d+)" height="\d+" font="(\d+)">(.*?)</text>', page, re.S):
            size, family = fonts.get(font, (0, ''))
            words = html.unescape(re.sub(r'<[^>]+>', '', text))
            if not stamped_run(words):
                runs.append((int(top), int(left), size, family, closed_up(words) if letterspaced else words))
                widths[(int(top), int(left))] = int(width)
        lines, edges = [], []
        for run in sorted(runs):
            edge = run[1] + widths[run[:2]] if run[4].strip() else 0
            if lines and run[0] - lines[-1][0] <= tolerance:
                lines[-1][1].append(run[1:] + (edge,))
                edges[-1] = max(edges[-1], edge)
            else:
                lines.append([run[0], [run[1:] + (edge,)]])
                edges.append(edge)
        if rights is not None:
            rights.update({(len(pages), line[0]): edge for line, edge in zip(lines, edges)})
        for line in lines:
            line[1].sort()
            if run_gaps:
                for i in range(len(line[1]) - 1):
                    (left, size, family, text, edge), nxt = line[1][i], line[1][i + 1]
                    if text.strip() and nxt[3].strip() and not text[-1:].isspace() and not nxt[3][:1].isspace() and nxt[0] - edge >= run_gaps:
                        line[1][i] = (left, size, family, text + ' ', edge)
        lines = [(top, [run[:4] for run in line]) for top, line in lines]
        if spaced:
            if boxes is None:
                boxes = word_boxes(path)
            lines = respaced(lines, boxes[len(pages)] if len(pages) < len(boxes) else [])
        pages.append(dropcapped(lines, dropcap) if dropcap else lines)
    return pages


def word_boxes(path):
    """Each page's words where `pdftotext -bbox` places them, in pdftohtml's units (1.5 to a point):
    [(top, left, right, height, text)]."""
    import shutil
    import subprocess
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    found = subprocess.run([tool, '-bbox', '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout
    word = re.compile(r'<word xMin="(-?[\d.]+)" yMin="(-?[\d.]+)" xMax="(-?[\d.]+)" yMax="(-?[\d.]+)">(.*?)</word>')
    return [[(float(y0) * 1.5, float(x0) * 1.5, float(x1) * 1.5, (float(y1) - float(y0)) * 1.5, html.unescape(text))
             for x0, y0, x1, y1, text in word.findall(page)] for page in re.split(r'<page [^>]*>', found)[1:]]


def respaced(lines, boxes):
    """A page's lines with each one set letter by letter (three or more pieces, 60% of them single
    characters: a label "C H A P T E R" + "1", small capitals "B" + "E H O L D I N G" + "A" + "S A")
    read again from where its letters stand (`boxes`, word_boxes): letters no further apart than 1.8
    times the closest pair are one word (the closest pair with a single letter in it: boxes that are
    all whole words stand a space apart), and the smaller of two sizes is lower case ("Beholding as
    a"). Such a line becomes one run of its largest size; one whose letters the boxes don't match
    stays as it was."""
    out = []
    for top, line in lines:
        pieces = [piece for run in line for piece in run[3].split()]
        if len(pieces) >= 3 and sum(1 for piece in pieces if len(piece) == 1) >= 0.6 * len(pieces):
            left = min(run[0] for run in line if run[3].strip())
            near = sorted((box for box in boxes if top - 3 <= box[0] <= top + 8 and box[1] >= left - 3), key=lambda box: box[1])
            if near and ''.join(box[4] for box in near).replace(' ', '') == ''.join(pieces):
                gaps = [b[1] - a[2] for a, b in zip(near, near[1:])]
                tight = [gap for gap, a, b in zip(gaps, near, near[1:]) if len(a[4]) == 1 or len(b[4]) == 1]
                limit = 1.8 * max(min(tight), 1) if tight else float('-inf')
                tall = max(box[3] for box in near)
                words = ''
                for i, box in enumerate(near):
                    words += (' ' if i and gaps[i - 1] > limit else '') + (box[4].lower() if box[3] < 0.9 * tall else box[4])
                size, family = max((run[1], run[2]) for run in line if run[3].strip())
                out.append((top, [(left, size, family, words)]))
                continue
        out.append((top, line))
    return out


def closed_up(text):
    """A run set letter by letter closed up: "T h e   T i m e s   A r e " -> "The Times Are " (four
    or more pieces, at least 60% of them single letters; words apart by two spaces or more). Other
    runs as they are."""
    pieces = [piece for piece in text.split(' ') if piece]
    if len(pieces) < 4 or sum(1 for piece in pieces if len(piece) == 1) < 0.6 * len(pieces):
        return text
    words = ' '.join(word.replace(' ', '') for word in re.split(r' {2,}', text.strip()))
    return (' ' if text[:1].isspace() else '') + words + (' ' if text[-1:].isspace() else '')


def dropcapped(lines, size):
    """A page's lines with each drop capital (a capital alone on its line, of `size` or more) put on
    the first word of the line beside it ("J" + "esus" -> "Jesus"), which keeps its place; with a
    space when a blank run of its size sits beside it ("I" + "have" -> "I have")."""
    lines = list(lines)
    out = []
    for i, (top, line) in enumerate(lines):
        inked = [run for run in line if run[3].strip()]
        if len(inked) == 1 and inked[0][1] >= size and re.fullmatch(r'[A-Z]', inked[0][3].strip()):
            nxt = next((k for k in range(i + 1, len(lines)) if any(run[3].strip() for run in lines[k][1])), None)
            spaced = any(not run[3].strip() and run[1] >= size for k in (i - 1, i) if k >= 0 for run in lines[k][1])
            if nxt is not None and lines[nxt][0] - top <= size:
                first = next(j for j, run in enumerate(lines[nxt][1]) if run[3].strip())
                left, rsize, family, words = lines[nxt][1][first]
                if words.lstrip()[:1].islower() or spaced:
                    letter = inked[0][3].strip() + (' ' if spaced else '')
                    lines[nxt] = (lines[nxt][0], lines[nxt][1][:first] + [(left, rsize, family, letter + words.lstrip())]
                                  + lines[nxt][1][first + 1:])
                    continue
        out.append((top, line))
    return out


def read_typeset_pdf(path, spec):
    """A book typeset for print (one of the author's own, Piper's Think), read from where its runs
    sit and what fonts they are in, as `spec` describes them: `top` and `bottom`, the running
    heads' and printer's slugs' margins, left out; `start`, the title its text starts at, `stop`,
    the one it ends before; `part` and `title`, the sizes of a part's and a chapter's title in
    the heading face (`heads`, a family pattern), `number` the size of a chapter's number;
    `epigraph`, the size of the opening quotations' lines (kept line by line); `notes`, the
    largest size of a footnote's runs (its number smaller still, at the line's start). A
    chapter's footnotes are numbered from 1 and go where they're cited; a paragraph starts at an
    indent or a gap; a word broken over a line is joined again unless the book writes it with
    its hyphen elsewhere. Asked for by the spec (Piper's Spectacular Sins, 2026-11-28):
    `letterspaced`, runs set letter by letter closed up ("T h e   T i m e s" as "The Times", its
    titles and its epigraphs' references, so those link); `dropcap`, the size from which a capital
    alone on its line is a chapter's drop capital, put on its word ("J" + "esus"); `line_tolerance`
    (default 3), how far below a line's top a run may sit and still be on it (small capitals,
    "L" + "ORD", sit lower); `number_face`, the family of a chapter's number when it is set in
    another face than the headings (the body's, larger: `number` is still its size). Asked for by
    Piper's The Pleasures of God (2026-12-05): `spaced_words`, lines set letter by letter read from
    where their letters stand (respaced: small-capital subheads, labels, an epigraph's reference);
    `label`, the size of the heading face's line above a title, "CHAPTER 1" its number and any other
    ("INTRODUCTION") the title's first part; `retitle`, {a title as read: as it should be};
    `epigraph_size`, the size of an epigraph's lines in any face, the small line under them its
    reference; `note_numbers: "dotted"`, a footnote starting "4. " in its own run, numbered from 1 in
    each section; `verse_blocks`, a block of lines set in from the margin that end short of the right
    edge kept line by line (poetry, centred or not); `omit_faces`, a family pattern left out (an
    advertisement's); `run_gaps`, the gap between two runs that is a space the PDF left out;
    `hanging`, a bullet's or a numbered item's set-in lines kept in its paragraph; `subs`, [[pattern,
    replacement]] for a paragraph's markup (a drop capital "A" run into its word)."""
    heads = re.compile(spec['heads'])
    rights = {}
    pages = typeset_pages(path, letterspaced=spec.get('letterspaced', False), dropcap=spec.get('dropcap'),
                          tolerance=spec.get('line_tolerance', 3), spaced=spec.get('spaced_words', False), rights=rights,
                          run_gaps=spec.get('run_gaps'))

    def text_of(run):
        size, family, text = run[1:]
        if family in UNREADABLE:
            return UNREADABLE[family] if text.strip() else text
        if family.startswith('TranslitLS'):
            text = text.translate(TRANSLIT)
        escaped = html.escape(text, quote=False)
        return f'<i>{escaped}</i>' if text.strip() and re.search(r'Ita|Italic', family) else escaped

    def kind(line):
        """'note' (a footnote's line), 'part', 'title', 'number', 'epigraph', 'head' or 'body'."""
        runs = [r for r in line if r[3].strip()]
        if not runs:
            return 'blank'
        sizes = {r[1] for r in runs}
        # A pull quote (a sentence of the text again, in a larger face: `omit_sizes`) and a rule
        # (`omit`, "______") are left out.
        if spec.get('omit_sizes') and all(r[1] in spec['omit_sizes'] and not heads.search(r[2]) for r in runs):
            return 'blank'
        if spec.get('omit') and re.fullmatch(spec['omit'], ''.join(r[3] for r in runs).strip()):
            return 'blank'
        if spec.get('omit_faces') and all(re.search(spec['omit_faces'], r[2]) for r in runs):
            return 'blank'
        if spec.get('number_face') and max(sizes) >= spec['number'] and re.fullmatch(r'\d+', ''.join(r[3] for r in runs).strip()) \
                and all(re.search(spec['number_face'], r[2]) for r in runs):
            return 'number'
        if max(sizes) <= spec['notes'] and not heads.search(runs[0][2]):
            return 'note'
        if all(heads.search(r[2]) for r in runs):
            size = max(sizes)
            if spec.get('label') == size:
                return 'label'
            if size >= spec['number'] and re.fullmatch(r'\d+', ''.join(r[3] for r in runs).strip()):
                return 'number'
            if size >= spec['part']:
                return 'part'
            if size >= spec['title']:
                return 'title'
            if size <= spec['epigraph']:
                return 'epigraph'
            return 'head'
        if spec.get('epigraph_size') and max((len(r[3].strip()), r[1]) for r in runs)[1] == spec['epigraph_size']:
            return 'epigraph'
        return 'body'

    def verse_tops(index, page, margin):
        """The tops of a page's lines of verse (`verse_blocks`): a block of two or more lines between
        gaps, each set in from the margin and every one but the last ending short of the right edge,
        as no paragraph's lines do."""
        inside = [(top, line, kind(line)) for top, line in page if spec['top'] <= top <= spec['bottom']]
        edge = max((rights.get((index, top), 0) for top, _, k in inside if k == 'body'), default=0)
        found, block = set(), []

        def close():
            if len(block) >= 2 and all(left - margin >= 20 for _, left, _ in block) and all(edge - right > 30 for _, _, right in block[:-1]):
                found.update(top for top, _, _ in block)
            block.clear()

        if margin is None:
            return found
        for top, line, k in inside:
            if k == 'blank':
                continue
            if k != 'body' or block and top - block[-1][0] > 1.3 * spec.get('leading', 21):
                close()
            if k == 'body':
                block.append((top, line[0][0], rights.get((index, top), 0)))
        close()
        return found

    # Every word the book writes with a hyphen inside a line, for words broken over lines; and
    # every word it writes, for a capitalized one broken over lines ("Abra-" + "ham").
    hyphened, written = set(), set()
    for page in pages:
        for _, line in page:
            text = ''.join(r[3] for r in line)
            hyphened.update(w.lower() for w in re.findall(r'\b\w+-\w+\b', text))
            written.update(w.lower() for w in re.findall(r'[^\W\d_]+', text)[1:])  # not a line's first: a word's second half

    book, started = Book(), False
    para, para_kind, notes, marks = [], None, {}, []
    last = {'top': None, 'left': None, 'kind': None, 'size': None}
    pending_title, pending_number, parts_open, parts, moving = [], None, False, set(), None
    hang = None  # how far in an open bullet or numbered item starts, when `hanging` is asked for
    subs = [(re.compile(pattern), to) for pattern, to in spec.get('subs', [])]

    def fixed(markup):
        for pattern, to in subs:
            markup = pattern.sub(to, markup)
        return markup

    def joined(lines):
        out = ''
        for line in lines:
            line = re.sub(r'\s+', ' ', line).strip()
            m = re.search(r'(\w+)-((?:</i>)?)$', out)
            first = re.match(r'(?:<i>)?([a-z]\w*)', line)
            if m and first:
                whole = f'{m[1]}-{first[1]}'
                # A capitalized word keeps its hyphen ("Spirit-" + "filled") unless the book writes it
                # closed up elsewhere ("Abraham") or its second half is no word of the book's ("Deuter-" + "onomy").
                keep = whole.lower() in hyphened or m[1][:1].isupper() and (m[1] + first[1]).lower() not in written \
                    and first[1].lower() in written
                out = out[:m.start()] + m[1] + ('-' if keep else '') + m[2] + line
            else:
                out = f'{out} {line}' if out else line
        return re.sub(r'</i>\s*<i>', ' ', re.sub(r'</i><i>', '', out))

    def end_para():
        nonlocal para_kind
        if para:
            if para_kind == 'lines':
                book.add(fixed('<p>' + '<br/>'.join(re.sub(r'(\s*)</i>(\s*)<i>', lambda m: ' ' if m[1] or m[2] else '', re.sub(r'\s+', ' ', l)).strip() for l in para) + '</p>'))
            elif para_kind == 'head':
                book.add(fixed(f'<h4>{re.sub(r"</?i>", "", joined(para))}</h4>'))
            else:
                book.add(fixed(f'<p>{joined(para)}</p>'))
            para.clear()
        para_kind = None

    def close_notes():
        """The chapter's marks given their footnotes' text."""
        if not book.nodes:
            return
        node = book.nodes[-1]
        node[2] = [re.sub(r'\x00(\d+)\x00', lambda m: f'<note>{notes[int(m[1])]}</note>' if int(m[1]) in notes else '', part)
                   for part in node[2]]
        notes.clear()

    def open_section(depth, title):
        nonlocal moving
        end_para()
        carry, kept = [], {}
        if moving is not None and book.nodes:
            carry = book.nodes[-1][2][moving:]
            del book.nodes[-1][2][moving:]
            kept = {n: notes[n] for n in map(int, re.findall(r'\x00(\d+)\x00', ''.join(carry))) if n in notes}
        moving = None
        close_notes()
        notes.update(kept)
        book.open(depth, title)
        book.nodes[-1][2].extend(carry)

    def flush_title():
        nonlocal pending_number, parts_open
        if not pending_title:
            return
        title = re.sub(r'\s+', ' ', ' '.join(pending_title)).strip().rstrip(':')
        title = re.sub(r':\s+', ': ', title)
        if spec.get('caps') and title.isupper():
            title = spec['caps'](title)
        title = spec.get('retitle', {}).get(title, title)
        if pending_number:
            open_section(1 if parts_open else 0, f'Chapter {pending_number}. {title}')
        else:
            # A title with no number under a part only when the part has nothing under it yet (a
            # conclusion closing it); otherwise it stands at the top (a foreword, an appendix).
            under = parts_open and len(book.nodes) - 1 in parts
            open_section(1 if under else 0, title)
        pending_title.clear()
        pending_number = None

    for index, page in enumerate(pages):
        body_lefts = Counter(line[0][0] for top, line in page if spec['top'] <= top <= spec['bottom'] and kind(line) == 'body')
        margin = min((left for left, n in body_lefts.items() if n >= 3), default=None)
        verse = verse_tops(index, page, margin) if spec.get('verse_blocks') else set()
        last['top'] = None
        for top, line in page:
            if top < spec['top'] or top > spec['bottom']:
                continue
            k = kind(line)
            if k == 'blank':
                continue
            words = re.sub(r'\s+', ' ', ''.join(r[3] for r in line)).strip()
            if k == 'label':
                # The line above a title: a chapter's number, or the title's first part.
                if started:
                    end_para()
                    chapter = re.fullmatch(r'chapter\s*(\d+)', words, re.I)
                    if chapter:
                        pending_number = chapter[1]
                    else:
                        pending_title.append((spec['caps'](words) if spec.get('caps') and words.isupper() else words) + ':')
                    last['kind'] = 'title'
                continue
            if k in ('title', 'part', 'number'):
                if k == 'title' and not started and re.fullmatch(spec['start'], words):
                    started = True
                    if spec.get('start_title'):  # the start is a byline, not a title: the opening's own title
                        pending_title.append(spec['start_title'])
                        continue
                if started and k == 'title' and re.fullmatch(spec['stop'], words):
                    flush_title()
                    end_para()
                    close_notes()
                    return book.result()
                if not started:
                    continue
                if k == 'number':
                    end_para()
                    pending_number = words
                elif k == 'part':
                    if pending_title and last['kind'] != 'part':
                        flush_title()
                    pending_title.append(words)
                    last['kind'] = 'part'
                    continue
                else:
                    pending_title.append(words)
                last['kind'] = k
                continue
            if not started:
                continue
            if pending_title:
                if last['kind'] == 'part':
                    title = re.sub(r'\s+', ' ', ' '.join(pending_title)).strip()
                    open_section(0, title)
                    parts.add(len(book.nodes) - 1)
                    parts_open = True
                    pending_title.clear()
                else:
                    flush_title()
            reference = k == 'note' and spec.get('epigraph_size') and last['kind'] == 'epigraph' and last['top'] is not None \
                and not re.match(r'\s*\d{1,3}\.\s', line[0][3])
            if reference:  # under an epigraph, who or where it is from
                k = 'epigraph'
            if k == 'note':
                first = line[0]
                inline = re.match(r'\s*(\d{1,3})\s{1,3}(\S.*)', first[3], re.S)
                dotted = spec.get('note_numbers') == 'dotted' and re.match(r'\s*(\d{1,3})\.(?:\s+|$)(.*)', first[3], re.S)
                if dotted and int(dotted[1]) == max(notes, default=0) + 1:
                    # The number in the note's own run with a stop ("4. Quoted in …"), from 1 in each section.
                    marks.append(int(dotted[1]))
                    notes[marks[-1]] = (html.escape(dotted[2], quote=False) + ''.join(text_of(r) for r in line[1:])).strip()
                elif re.fullmatch(r'\d+', first[3].strip()) and first[1] < spec['notes']:
                    marks.append(int(first[3]))
                    notes[marks[-1]] = ''.join(text_of(r) for r in line[1:]).strip()
                elif inline and int(inline[1]) == (marks[-1] + 1 if marks else 1):
                    # The number in the note's own run ("1  “In U.S., …", How to Reach the West Again).
                    marks.append(int(inline[1]))
                    notes[marks[-1]] = (html.escape(inline[2], quote=False) + ''.join(text_of(r) for r in line[1:])).strip()
                elif marks and marks[-1] in notes:
                    notes[marks[-1]] = joined([notes[marks[-1]], ''.join(text_of(r) for r in line)])
                continue
            # A note's mark: a run of footnote size inside a line of text, only digits.
            text = ''.join(f'\x00{r[3].strip()}\x00' if r[1] <= spec['notes'] and re.fullmatch(r'\s*\d+\s*', r[3])
                           else text_of(r) for r in line)
            if reference and words.isupper():
                text = text.title()
            left = line[0][0]
            # The line's size is its text's (a chapter's opening words are set larger).
            size = max(((len(r[3].strip()), r[1]) for r in line), default=(0, 0))[1]
            gap = last['top'] is not None and top - last['top'] > 1.3 * spec.get('leading', 21)
            if k == 'epigraph' and para_kind != 'lines' and moving is None and book.nodes and (book.nodes[-1][2] or para):
                # An epigraph after a section's text opens the next one (a chapter's stands on the
                # page before its title): it moves there when that opens.
                end_para()
                moving = len(book.nodes[-1][2])
            elif k != 'epigraph':
                moving = None
            if k in ('epigraph', 'head'):
                want = 'lines' if k == 'epigraph' else 'head'
                if para_kind != want or gap or reference:
                    end_para()
                    para_kind = want
                para.append(text)
                if reference:
                    end_para()
            elif line[0][2].startswith(spec.get('verse', '(?!)')) or top in verse:
                # Scripture set as poetry: its lines kept.
                if para_kind != 'lines' or gap:
                    end_para()
                    para_kind = 'lines'
                para.append(text)
            else:
                ref = last['left'] if last['top'] is not None and last['size'] == size and last['kind'] == 'body' else margin
                indented = ref is not None and left > ref + 12
                item = bool(spec.get('hanging') and re.match(r'(?:•|\d{1,2}\.)\s', words))
                offset = left - margin if margin is not None else None
                if para_kind == 'body' and hang is not None and offset is not None and offset > hang + 12 and not gap and not item \
                        and last['size'] == size:
                    pass  # a bullet's or a numbered item's set-in lines
                elif para_kind != 'body' or gap or indented or words.startswith('•') or last['size'] != size or item:
                    end_para()
                    para_kind = 'body'
                    hang = offset if item else None
                para.append(text)
            last.update(top=top, left=left, kind=k, size=size)
            continue
    flush_title()
    end_para()
    close_notes()
    return book.result()


def join_titles(first, second):
    """Two headings in a row as one title: "I" and "Self-Inquiry" as "I. Self-Inquiry",
    "Chapter I" and "From His Birth" as "Chapter I. From His Birth"."""
    if re.fullmatch(r'(?:(?:chapter|appendix|book|part|lecture|section)\s+)?(?:[IVXLC]+|\d+|[A-Z])\.?', first, re.I):
        return f'{first.rstrip(".")}. {second}'
    return f'{first}: {second}'


def read_html_book(path, spec):
    """A book from one HTML file (Project Gutenberg's, Faded Page's), as `spec` (books.HTML_BOOKS)
    describes it: where it starts (`start`, its `nth` match, a heading or a line; `start_title` the
    first section's title when it's a line), where it stops (`stop`, a heading), which heading
    levels are sections at which depth (`levels`, or `depth`, a function of the title), the
    sections left out (`skip`) and the lines (`drop`), the footnotes' links (`notes`), the classes
    of verse lines (`verse`), and whether numbered titles take a full stop ("I. Following Hard
    after God", `numbered`); `subs`, [(pattern, replacement)] made on the page first (a chapter
    titled by its picture's words, a title in the paragraph under a bare number); `omit`, [(from,
    to)] runs left out from a heading matching `from` up to one matching `to` (a contents with
    headings of its own). Headings in a row with nothing between make one title; other
    headings stay in the text; the footnotes go where they're cited."""
    text = html_book_body(decoded(Path(path).read_bytes()))
    for pattern, repl in spec.get('subs', []):
        text = re.sub(pattern, repl, text, flags=re.S | re.I)
    text = clean(text)
    text, notes = lift_notes(text, spec['notes']) if spec.get('notes') else (text, [])
    items = flow(superscripts(stanzas(text)))
    omits, omitting = list(spec.get('omit', [])), None
    match = lambda name, value: spec.get(name) and re.search(spec[name], value, re.I)
    verse = re.compile(spec['verse']) if spec.get('verse') else None
    book, pending, skip, started, seen = Book(), [], False, False, 0

    def flush():
        if pending and not skip:
            if verse:
                add_lines(book, pending, {c for _, a in pending for c in [a.get('class', '')] if verse.fullmatch(c)})
            else:
                for markup, _ in pending:
                    for one in prose(markup):
                        book.add(f'<p>{one}</p>')
        pending.clear()

    for item in items:
        line = words(item[2] if item[0] == 'h' else item[1])
        if item[0] == 'h' and omitting is not None and re.search(omitting, NOTE.sub('', line), re.I):
            omitting = None
        if item[0] == 'h' and omitting is None and started:
            gone = next((to for start, to in omits if re.search(start, NOTE.sub('', line), re.I)), None)
            if gone:
                omitting = gone
        if omitting is not None:
            continue
        if not started:
            if match('start', line) and (item[0] == 'h' or spec.get('start_title')):
                seen += 1
                started = seen == spec.get('nth', 1)
            if not started:
                continue
            if item[0] == 'p':
                book.open(0, spec.get('start_title') or nice_title(line))
                continue
        if item[0] == 'h' and match('stop', NOTE.sub('', line)):
            break
        if match('drop', NOTE.sub('', line).strip()) or not NOTE.sub('', line).strip() and item[0] == 'h':
            continue
        if item[0] == 'p':
            pending.append((item[1], item[2]))
            continue
        title = nice_title(item[2])
        if spec.get('numbered'):
            title = re.sub(r'^([IVXLC]+|\d+)\s+(?=[A-Z])', r'\1. ', title)
        depth = spec['depth'](title) if spec.get('depth') else spec.get('levels', {}).get(item[1])
        marks = ''.join(f'{n}' for n in NOTE.findall(item[2]))
        flush()
        if re.fullmatch(r'foot-?notes[:.]?', title, re.I):
            continue
        if depth is None:
            if not skip:
                book.add(f'<h4>{html.escape(title, quote=False)}</h4>' + (f'<p>{marks}</p>' if marks else ''))
            continue
        if book.nodes and not book.nodes[-1][2] and book.nodes[-1][0] == depth and not skip and not match('skip', title):
            book.nodes[-1][1] = join_titles(book.nodes[-1][1], title)
        else:
            skip = bool(match('skip', title))
            if not skip:
                book.open(depth, title)
        if marks and not skip:
            book.add(f'<p>{marks}</p>')
    flush()
    return [(d, t, put_notes(m, notes)) for d, t, m in book.result()]


# ------------------------------------------------------------------------------- Machen's pages at CCEL (2026-10-07)

MACHEN_PAGE = re.compile(r'<center>\s*<p>(?:(?!</center>).)*?CHRISTIANITY &amp; LIBERALISM, page \d+.*?</center>', re.S | re.I)


def read_machen(paths):
    """Machen's Christianity and Liberalism from CCEL's pages (Word's, a page a chapter): each
    chapter its title ("Chapter 2: Doctrine"); the printed pages' numbers left out and a
    paragraph they broke joined again; each footnote (a small "1" in the text, the note "1. …" at
    the foot of its printed page) put where it's cited."""
    book = Book()
    for path in paths:
        text = decoded(Path(path).read_bytes())
        text = MACHEN_PAGE.sub('', _body(text))
        # The notes at the foot of a page, each matched with the last mark before it with its number.
        events = list(re.finditer(r'<font\b[^>]*>\s*\[?(\d{1,2})\]?\s*</font>'
                                  r'|<p\b[^>]*>\s*<font\b[^>]*size="1"[^>]*>\s*(\d+)\.\s+(.*?)</p>', text, re.S | re.I))
        notes, waiting, cited, used = [], {}, {}, set()
        for i, e in enumerate(events):
            if e[1]:
                waiting[e[1]] = i
            elif e[2] in waiting:
                notes.append(re.sub(r'</?font\b[^>]*>', '', e[3]).strip())
                cited[waiting.pop(e[2])] = len(notes) - 1
                used.add(i)
        out, pos = [], 0
        for i, e in enumerate(events):
            out.append(text[pos:e.start()])
            pos = e.end()
            if i in cited:
                out.append(f'{cited[i]}')
            elif not e[1] and i not in used:
                out.append(e[0])  # a note with no mark: kept where it is
        text = ''.join(out) + text[pos:]
        items = [i for i in flow(text) if i[0] == 'p']
        title = nice_title(words(items[0][1])) if items else Path(path).stem
        start = next((n for n, i in enumerate(items) if re.match(r'(?i)chapter\s+\d', words(i[1]))), -1)
        book.open(0, re.sub(r'["“”]', '', title if start < 0 else nice_title(words(items[start][1]))))
        paragraphs = []
        for item in items[start + 1:]:
            line = words(item[1])
            if re.fullmatch(r'(?i)index\s*\|.*|go to books page|back to books page.*', line):
                continue
            if paragraphs and not re.search(r'[.!?:;"”’)\]—]\s*(?:\d+)?\s*$', words(paragraphs[-1])) and re.match(r'[a-z]', line):
                paragraphs[-1] += ' ' + item[1]  # a paragraph broken by the printed page's end
            else:
                paragraphs.append(item[1])
        for markup in paragraphs:
            book.add(f'<p>{markup}</p>')
        book.nodes[-1][2] = [put_notes(m, notes) for m in book.nodes[-1][2]]
    return book.result()


def star_note(parts, stars, words_):
    """STEM's footnotes, "… rapidly.*" and then a paragraph "{*Notes on Daniel by W. Kelly}": the
    note put where its stars are in the paragraphs before (or at the end of the last)."""
    mark = re.compile(rf'(?<!\*)\*{{{stars}}}(?!\*)')
    for i in range(len(parts) - 1, max(-1, len(parts) - 5), -1):
        found = list(mark.finditer(parts[i]))
        if found:
            m = found[-1]
            parts[i] = f'{parts[i][:m.start()]}<note>{words_}</note>{parts[i][m.end():]}'
            return
    parts[-1] = re.sub(r'(</p>|</h4>)?$', lambda m: f'<note>{words_}</note>{m[1] or ""}', parts[-1], count=1)


# ------------------------------------------------------------------------------- archive.org's OCR text (2026-11-21)

# A line that is only a page number or the scanner's specks ("12", "% ", "1 A", "^ .").
OCR_SPECKS = re.compile(r'^(?:[\W\d_]|\b[A-Za-z]\b)*$')
OCR_NUMERAL = re.compile(r'(\b(?:[1-3]\s?)?[A-Z][a-z]{1,10}[.,]?\s)I([ivxlc]{1,6}[.,]\s?\d)')
ROMAN = re.compile(r'c{0,3}(?:xc|xl|l?x{0,3})(?:ix|iv|v?i{0,3})')
OCR_END = re.compile(r'[.!?:;”"’\')\]]$')
OCR_STOP = re.compile(r'[.!?]$')  # a heading's last line
ROMAN_NUMERALS = ['I', 'II', 'III', 'IV', 'V', 'VI', 'VII', 'VIII', 'IX', 'X', 'XI', 'XII', 'XIII', 'XIV', 'XV', 'XVI',
                  'XVII', 'XVIII', 'XIX', 'XX', 'XXI', 'XXII', 'XXIII', 'XXIV', 'XXV', 'XXVI', 'XXVII', 'XXVIII', 'XXIX',
                  'XXX', 'XXXI', 'XXXII', 'XXXIII', 'XXXIV', 'XXXV', 'XXXVI', 'XXXVII', 'XXXVIII', 'XXXIX', 'XL']


def ocr_lines(text):
    """The OCR's lines, the djvu text's double spaces made single."""
    return [' '.join(line.split()) for line in text.replace('\r', '').split('\n')]


def capitals(lines):
    """A short block in capitals (a title the OCR parted over several blocks)."""
    text = ' '.join(lines)
    letters = re.sub(r'[^A-Za-z]', '', text)
    return 0 < len(text.split()) <= 12 and len(re.sub(r'[^A-Z]', '', letters)) >= 0.8 * len(letters)


def ocr_join(lines):
    """A paragraph's lines as one, a word broken at a line's end ("re-" "verend") made whole."""
    out = ''
    for line in lines:
        if out.endswith('-') and re.search(r'[a-z]-$', out) and re.match(r'[a-z]', line):
            out = out[:-1] + line
        else:
            out = f'{out} {line}' if out else line
    return out


OUTLINE_LOOK = 3     # an outline's headings looked for at once: one the OCR misread doesn't stop the rest
OUTLINE_MARK = '\0'  # an outline's heading among the kept lines: the mark and its entries' numbers


def outline_pattern(title):
    """The first line of an outline's heading that has no pattern of its own: the title's words
    before a ";" or ":", in capitals ("Zeugma; or, Unequal Yoke" finds "ZEUGMA: or, UNEQUAL",
    "Ellipsis; or, Omission" finds "ELLIPSIS."), a ligature letting the OCR read it as it may
    ("Homœopropheron" finds "HOMCEOPROPHERON"), and after the words only "or" or the line's end
    (a list's "HYPALLAGE. Interchange. …" isn't the heading)."""
    out = ''
    for ch in re.split(r'\s*[;:]\s', title, maxsplit=1)[0].upper():
        out += r'\S{1,3}' if ch in 'ŒÆ' else ch if 'A' <= ch <= 'Z' else r'\s*' if ch.isspace() else r'\W{0,3}'
    return rf'^\W{{0,3}}{out}(?![A-Za-z])\s*[;:,.]?\s*(?:or\b|$)'


def read_ocr_text(path, spec):
    """A book from archive.org's OCR of a public-domain scan (its `_djvu.txt`), as `spec`
    (books.OCR_BOOKS) describes it, the words kept as the OCR reads them:
    - `start`, `stop`: the lines where the book starts (that line's section titled `start_title`,
      else the line itself) and where it ends; `omit`: [(from, to)] runs of lines left out (a
      contents), from a line matching `from` up to one matching `to`;
    - `heads`: the printed page's running heads, left out with page numbers and specks;
      `after_heads`: a short line just after a running head left out too (a page's topic), and a
      chapter's line beside a running head, which is the head broken in two (unless `heads_keep`);
    - `parts`: [(line, title)], each the first line matching after the one before, a top-level
      section; `chapter`: a chapter's line, its section titled `chapter_name` and its number in
      Roman figures counted within its part (the OCR misreads the numbers), and its title the
      block after it when that has `titled` words or fewer; `chapter_title`: a function of the
      line and its number for the chapter's title instead; `headings`: lines that are sections
      beside the chapters, titled by the line (a preface); `sections`: lines that are sections
      under a chapter, titled by the line; `contents`: instead, each chapter's title as the
      contents gives it, its first line matched in turn (the OCR lost some chapters' numbers), its
      section titled "IV. " and the title as the page prints it;
    - `outline`: instead, every section in reading order as [(depth, title[, pattern])], each
      heading found in turn by its first line (`pattern`, by default outline_pattern(title)), a
      few looked for at once (`outline_look`, else OUTLINE_LOOK; 1 where a heading's words come
      earlier in a list) so that one the OCR misread doesn't stop the rest; while the heading
      is short of a stop and of its title's letters, the next short lines are its words too
      ("TOPOGRAPHIA ; or, DESCRIPTION OF", "PLACE."). The titles are typed from the book's
      contents, so they read cleanly where the OCR misread the heading, and a heading's line is
      never taken for a running head or dropped. An entry whose pattern is None is a heading the
      page doesn't print (a group in the book's contents): it opens with the next one found
      (Bullinger's Figures of Speech, 2026-11-28);
    - `heading_next`: a heading only when a block of that many words follows it (else a
      picture's caption, left out); `untitled`: a chapter's line is its whole title;
    - `notes`: a footnote's first line: its block goes, as a note, at the end of the paragraph
      before it; `drop`: other lines left out; `numerals`: a Roman chapter after a book's name whose
      "l" the OCR read as a capital I ("Isa. Ixiv. 7") put back, so the reference is found.
    A paragraph broken by the page's end (the next starting in small letters, or the last
    ending in a hyphen) is joined again."""
    match = lambda name, value: spec.get(name) and re.search(spec[name], value)
    lines, kept, started, omitting, after_head = ocr_lines(decoded(Path(path).read_bytes())), [], False, None, False
    outline = [(e[0], e[1], e[2] if len(e) > 2 else outline_pattern(e[1])) for e in spec.get('outline', [])]
    cursor, heading, wanted, taken = 0, None, 0, 0
    letters = lambda text: len(re.sub(r'[^A-Z]', '', text.upper()))

    def unfinished(text):
        """An outline's heading short of its title's words and of a stop: it goes on on the next line."""
        return not OCR_STOP.search(text) and letters(text) < wanted - 2

    def next_heading(line):
        """The outline's entry whose heading this line starts, among the next few looked for."""
        looked = 0
        for j in range(cursor, len(outline)):
            if outline[j][2] is None:
                continue
            if re.search(outline[j][2], line):
                return j
            looked += 1
            if looked == spec.get('outline_look', OUTLINE_LOOK):
                return None
        return None

    for line in lines:
        if not started:
            if not match('start', line):
                continue
            started = True
        elif match('stop', line):
            break
        if omitting is not None:
            if re.search(omitting, line):
                omitting = None
            else:
                continue
        gone = next((to for start, to in spec.get('omit', []) if re.search(start, line)), None)
        if gone:
            omitting = gone
            continue
        if heading is not None:  # an outline's heading not yet finished: its words on the next lines
            if not line:
                continue
            if taken < 4 and len(line.split()) <= 10 and next_heading(line) is None:
                heading, taken = f'{heading} {line}', taken + 1
                heading = heading if unfinished(heading) else None
                continue
            heading = None
        found = next_heading(line) if line and cursor < len(outline) else None
        if found is not None:
            opened = [k for k in range(cursor, found) if outline[k][2] is None] + [found]
            cursor, wanted, taken = found + 1, letters(outline[found][1]), 0
            heading = line if unfinished(line) else None
            kept += ['', OUTLINE_MARK + ','.join(map(str, opened)), '']
            continue
        if match('heads', line):
            # A running head the OCR broke in two ("144 A METHOD", "CHAP. V,"): its chapter line goes too.
            last = next((j for j in range(len(kept) - 1, max(-1, len(kept) - 7), -1) if kept[j]), None)
            if last is not None and match('chapter', kept[last]) and not match('heads_keep', kept[last]):
                del kept[last]
            after_head = True
            continue
        if after_head and line and match('chapter', line) and not match('heads_keep', line):
            continue
        if after_head and line and match('after_heads', line):
            after_head = False
            continue
        if line:
            after_head = False
        if line and (OCR_SPECKS.match(line) and not match('chapter', line) or match('drop', line)):
            continue
        kept.append(line)
    blocks, block = [], []
    for line in kept + ['']:
        if line:
            block.append(line)
        elif block:
            blocks.append(block)
            block = []
    book, parts, depth, number = Book(), list(spec.get('parts', [])), 0, 0
    contents, last_chapter = list(spec.get('contents', [])), None
    paragraph, notes = None, []

    def numerals(text):
        # A chapter in Roman figures after a book's name, its "l" read as a capital I ("Isa. Ixiv. 7"):
        # the OCR's misreading of the printed numeral, put back so the reference is found.
        # Only where "l" makes a numeral and "i" doesn't ("Ixiv" is lxiv; "Iv" stays, iv or lv).
        def one(m):
            figure = re.match(r'[ivxlc]*', m[2])[0]
            return m[1] + 'l' + m[2] if ROMAN.fullmatch('l' + figure) and not ROMAN.fullmatch('i' + figure) else m[0]
        return OCR_NUMERAL.sub(one, text) if spec.get('numerals') else text

    def close():
        nonlocal paragraph, notes
        if paragraph is not None:
            paragraph, notes = numerals(paragraph), [numerals(n) for n in notes]
            book.add(f'<p>{html.escape(paragraph, quote=False)}'
                     + ''.join(f'<note>{html.escape(n, quote=False)}</note>' for n in notes) + '</p>')
        paragraph, notes = None, []

    i = 0
    while i < len(blocks):
        block, first = blocks[i], blocks[i][0]
        i += 1
        if first.startswith(OUTLINE_MARK):
            close()
            for k in first[1:].split(','):
                book.open(*outline[int(k)][:2])
            continue
        if i == 1:
            close()
            book.open(0, spec.get('start_title') or nice_title(first))
            depth = 1 if parts else 0
            block = block[1:]
            if not block:
                continue
            first = block[0]
        if parts and re.search(parts[0][0], first):
            close()
            book.open(0, parts.pop(0)[1])
            depth, number, last_chapter = 1, 0, None
            continue
        if contents and len(block) <= 3 and re.search(contents[0], first):
            contents.pop(0)
            close()
            number += 1
            if i < len(blocks) and len(blocks[i]) == 1 and len(blocks[i][0].split()) <= 4 and re.match(r'[A-Z]', blocks[i][0]) \
                    and not OCR_END.search(blocks[i][0]):
                block = block + blocks[i]  # the title's last words parted from it ("Groves in the", "East")
                i += 1
            book.open(depth, f'{ROMAN_NUMERALS[number - 1]}. {nice_title(ocr_join(block))}')
            continue
        if match('chapter', first) and len(block) <= 2:
            close()
            number += 1
            title = spec['chapter_title'](first, number) if spec.get('chapter_title') else \
                f'{spec.get("chapter_name", "Chapter")} {ROMAN_NUMERALS[number - 1]}'
            if title == last_chapter:  # the chapter's name again as a page's head ("SECOND WEEK")
                number -= 1
                continue
            last_chapter = title
            rest = [] if spec.get('untitled') else block[1:]
            if not rest and spec.get('titled') and i < len(blocks) and len(' '.join(blocks[i]).split()) <= spec['titled'] \
                    and not match('chapter', blocks[i][0]):
                rest = blocks[i]
                i += 1
            while rest and i < len(blocks) and capitals(rest) and capitals(blocks[i]) and not match('chapter', blocks[i][0]):
                rest = rest + blocks[i]  # a title in capitals over several blocks ("SHOWING", "HOW TO BEGIN …")
                i += 1
            if rest:
                title = join_titles(title, nice_title(ocr_join(rest)))
            book.open(depth, title)
            continue
        if match('headings', first) and len(block) <= 2:
            if spec.get('heading_next') and (i >= len(blocks) or len(' '.join(blocks[i]).split()) < spec['heading_next']):
                continue  # a picture's caption, not a section's title: no paragraph follows it
            while i < len(blocks) and capitals(block) and capitals(blocks[i]):
                block = block + blocks[i]
                i += 1
            title = nice_title(ocr_join(block))
            if not (book.nodes and key(book.nodes[-1][1]) == key(title)):  # not the page's head again
                close()
                book.open(depth, title)
            continue
        if match('sections', first) and len(block) <= 2:
            while i < len(blocks) and capitals(block) and capitals(blocks[i]):
                block = block + blocks[i]  # "SECTION II." and "OF ADORATION."
                i += 1
            close()
            book.open(depth + 1, nice_title(ocr_join(block)))
            continue
        if match('notes', first):
            if paragraph is not None:
                notes.append(ocr_join(block))
            continue
        text = ocr_join(block)
        if paragraph is not None and (re.match(r'[a-z]', text) or paragraph.endswith('-')
                                      or not OCR_END.search(paragraph) and re.match(r'[a-z(“"‘\']', text)):
            paragraph = ocr_join([paragraph, text])
            continue
        close()
        paragraph = text
    close()
    return book.result()
