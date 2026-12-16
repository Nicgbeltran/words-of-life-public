"""William MacDonald's *Believer's Bible Commentary* (edited by Arthur Farstad; Thomas Nelson, © 1989–1995
William MacDonald): the author's own copy of the e-book, added at his word (2026-12-07: "addd this one I have
here"), the whole Bible's exposition in one Brethren voice, based on the NKJV. Its text stays out of Git,
tests, exports and anything published, like every copyrighted work here (AGENTS.md › Rules for the data).

It goes into library.sqlite3 three ways:
- **the commentary** `macdonald-bbc`: each comment on the verses its label names ("1:3-5", "6:6, 7",
  "1:1-2:3"), the outline heading over it (when one opens there) as its bold first line;
- **each book's introduction** (its place in the canon, authorship, date, background and theme, and
  its outline) as that book's introduction;
- **the articles** `macdonald-bbc-articles`: the essays set into the commentary ("The Major Covenants of
  Scripture") and the introductions to the Testaments and their sections, each Scripture reference
  linked.

The PDF (`Personal/macdonald-believers-bible-commentary.pdf`) is a converted e-book: letter pages of
Times New Roman read here by their text positions (pdftohtml -xml). A book opens with its title (large,
centred), then "Introduction", "Commentary" and "Bibliography" in larger type; the commentary's outline
divisions are bold and set in capitals ("I. EARTH'S EARLIEST AGES (Chaps. 1-11)"), their parts bold
italic ("A. The Creation (Chaps. 1, 2)"); a comment's label opens an indented paragraph ("1:3-5 On the
first day …"), which is what tells it from a reference that a line break left at the margin ("… In 2
Corinthians / 4:6 the Apostle Paul …"). A label is taken only where it fits the book and follows the
one before. The small capitals of the introductions' headings didn't survive the conversion (only
their first letters did): the four every book has are named again; the rest are left out. The
endnote marks are dropped (the notes are citations), and so are the bibliographies and the
supplements at the end (a calendar, photographs' captions and lists whose titles were lost the same
way).
"""
import html
import re
import shutil
import subprocess
from pathlib import Path

from server.ivp import title_case
from server.lasb import comment_rows

SOURCE = 'macdonald-bbc'
ARTICLES = 'macdonald-bbc-articles'
FILE = 'macdonald-believers-bible-commentary.pdf'  # in the downloads' Personal/ folder
NAME = 'William MacDonald: Believer’s Bible Commentary'
SHORT = 'MacDonald (BBC)'
LICENCE = ('the author’s own copy of the e-book (© 1989–1995 William MacDonald; edited by Arthur Farstad; Thomas Nelson; '
           'all rights reserved; based on the NKJV): for his own study, never shared')

# The books' titles as set, and the Bible's names for them.
ORDINAL = {'FIRST': '1', 'SECOND': '2', 'THIRD': '3'}
TITLES = {
    'THE BOOK OF JOB': 'Job', 'THE BOOK OF PSALMS': 'Psalms', 'THE SONG OF SOLOMON': 'Song of Solomon',
    'THE BOOK OF JEREMIAH': 'Jeremiah', 'THE ACTS OF THE APOSTLES': 'Acts', 'THE REVELATION OF JESUS CHRIST': 'Revelation',
}
# The introductions' headings, of which only the capitals survived ("I. U P C").
HEADINGS = {'I. U P C': 'I. Unique Place in the Canon', 'II. A': 'II. Authorship', 'III. D': 'III. Date',
            'IV. B T': 'IV. Background and Theme', 'OUTLINE': 'Outline'}
MACRON = {'a': 'ā', 'e': 'ē', 'i': 'ī', 'o': 'ō', 'u': 'ū', 'A': 'Ā', 'E': 'Ē', 'I': 'Ī', 'O': 'Ō', 'U': 'Ū'}
_V = r'\d{1,3}[a-c]?'
LABEL = re.compile(rf'^(\d{{1,3}}):({_V})((?:\s?[-–]\s?(?:\d{{1,3}}:)?{_V})?(?:\s?,\s?(?:\d{{1,3}}:)?{_V}(?:\s?[-–]\s?{_V})?)*)'
                   r'(?=\s|$)')
# A one-chapter book's labels ("V. 1", "Vv. 3, 4", "Vv. 5-7").
VERSE_LABEL = re.compile(rf'^(?:Vv?\.|Verses?)\s?({_V}(?:\s?[-–,]\s?{_V})*)(?=\s|$)')
NUMERAL = re.compile(r'^[IVXL]+\.\s')
# The start of an outline's entry ("II. ", "B. ", "3. "): the next entry, not a wrapped heading's next line.
OUTLINE = re.compile(r'^(?:[IVXL]+|[A-H]|\d{1,2})\.\s')
# A numbered or lettered list's item ("3. ", "(2) ", "b. "), whose next lines hang further in.
LIST_ITEM = re.compile(r'^(?:\(?\d{1,2}[.)]|\(?[a-h][.)])\s')


def book_of(title):
    """The Bible's name for a book's title as set ("THE FIRST EPISTLE TO THE CORINTHIANS"), or None
    for a title that isn't a book's ("INTRODUCTION TO THE GOSPELS")."""
    title = ' '.join(title.split()).upper()
    if title in TITLES:
        return TITLES[title]
    m = re.fullmatch(r'THE GOSPEL ACCORDING TO (\w+)', title)
    if m:
        return m[1].title()
    m = re.fullmatch(r'THE (?:(FIRST|SECOND|THIRD) )?EPISTLE (?:TO THE |TO |OF )(\w+)', title)
    if m:
        name = m[2].title()
        return f'{ORDINAL[m[1]]} {name}' if m[1] else name
    m = re.fullmatch(r'(FIRST|SECOND) (SAMUEL|KINGS|CHRONICLES)', title)
    if m:
        return f'{ORDINAL[m[1]]} {m[2].title()}'
    if re.fullmatch(r'[A-Z]+', title) and not title.startswith(('INTRODUCTION', 'GENERAL')):
        return title.title()
    return None


def tidy(text):
    text = html.unescape(text).replace('­', '')
    text = re.sub(r'([aeiouAEIOU])¯', lambda m: MACRON[m[1]], text)  # "to¯hû" for tōhû
    return re.sub(r'\s+', ' ', text).strip()


def xml_of(path):
    tool = shutil.which('pdftohtml') or '/opt/homebrew/bin/pdftohtml'
    return subprocess.run([tool, '-xml', '-i', '-q', '-enc', 'UTF-8', '-stdout', str(path)],
                          capture_output=True, check=True, text=True).stdout


def whole_link(markup):
    """Whether all of a text run's words are inside a link: a heading's are, while a line of the text
    can end in a linked endnote's own punctuation ('the Jewish Louis XIV<a …>."</a>'), which mustn't
    make it a heading."""
    outside = re.sub(r'<[^>]+>', '', re.sub(r'<a\s[^>]*>.*?</a>', '', markup, flags=re.S))
    return 'href=' in markup and not outside.strip()


def lines_of(xml):
    """The text's lines in order: dicts of page, top, left, size, kind ('title' for the large type,
    'head' for a heading, 'body') and text. An endnote's mark (small, linked, a number) is dropped;
    the small capitals of "LORD" stay in their word."""
    fonts = {m[1]: (int(m[2]), m[3]) for m in re.finditer(r'<fontspec id="(\d+)" size="(\d+)" family="[^"]*" color="([^"]+)"', xml)}
    out = []
    for page in re.finditer(r'<page number="(\d+)"[^>]*>(.*?)</page>', xml, re.S):
        items = []
        for t in re.finditer(r'<text top="(\d+)" left="(\d+)" width="\d+" height="\d+" font="(\d+)">(.*?)</text>', page[2], re.S):
            size, colour = fonts.get(t[3], (0, ''))
            bare = re.sub(r'<[^>]+>', '', t[4])
            if size <= 17 and colour != '#000000' and re.fullmatch(r'\s*\d{1,4}\s*', bare):
                continue  # an endnote's mark
            items.append((int(t[1]), int(t[2]), size, t[4], bare))
        items.sort()
        rows = []
        for item in items:
            if rows and item[0] - rows[-1][0][0] <= 8:
                rows[-1].append(item)
            else:
                rows.append([item])
        for row in rows:
            row.sort(key=lambda i: i[1])
            text = tidy(''.join(i[4] for i in row))
            if not text:
                continue
            sizes = [i[2] for i in row if i[4].strip()]
            size = max(sizes) if sizes else 0
            words = [i for i in row if i[4].strip()]
            bold = all('<b>' in i[3] for i in words)
            italic = all('<i>' in i[3] for i in words)
            # A heading links back to the contents or to its book's outline; a line set in bold italic
            # without a link is a quotation (the verse a psalm's comment opens with, a list).
            linked = all(whole_link(i[3]) for i in words)
            kind = ('title' if size >= 32 else 'head' if size == 25 or (17 <= size <= 25 and linked)
                    else 'quote' if bold and italic else 'body')
            # The line's top is its highest run's: small capitals opening a line ("B.C.") sit a little lower.
            out.append({'page': int(page[1]), 'top': min(i[0] for i in row), 'left': row[0][1], 'size': size, 'kind': kind,
                        'text': text})
    return out


def blocks(lines):
    """The lines as blocks: titles (consecutive large lines joined), headings (a wrapped one joined)
    and paragraphs. A paragraph starts with an indented line (the text's margin is the most common
    left edge; the indent sits a little right of it), after a gap wider than the line spacing, or
    where a quotation set in further begins (its lines stay one paragraph). A list item's lines that
    hang further in stay in the item, and an outline's next entry ("F. …" after one ending in its
    passage) starts its own, even over a page."""
    lefts = {}
    for line in lines:
        if line['kind'] == 'body':
            lefts[line['left']] = lefts.get(line['left'], 0) + 1
    margin = max(lefts, key=lefts.get) if lefts else 115
    out, last = [], None
    for line in lines:
        kind, text = line['kind'], line['text']
        same_page = last is not None and last['page'] == line['page']
        gap = line['top'] - last['top'] if same_page else None
        if out and last and last['kind'] == kind and kind in ('title', 'head', 'quote') and same_page and last['size'] == line['size'] \
                and gap <= 1.6 * line['size'] + 12 and not (kind == 'head' and OUTLINE.match(text)):
            joined = out[-1][1] + ('' if out[-1][1].endswith('-') else ' ') + text
            out[-1] = (kind, joined, out[-1][2])
        elif kind != 'body':
            out.append((kind, text, line['page']))
        else:
            indented = margin + 15 <= line['left'] <= margin + 30
            quote = line['left'] > margin + 30
            was_quote = last is not None and last['kind'] == 'body' and last['left'] > margin + 30
            spaced = gap is not None and gap > 1.25 * line['size'] + 2
            hanging = (quote and out and out[-1][0] == 'body' and LIST_ITEM.match(out[-1][1]) and not spaced
                       and last['kind'] == 'body' and last['left'] < line['left'])
            entry = (OUTLINE.match(text) and last is not None and last['kind'] == 'body'
                     and re.search(r'\([^)]*\d[^)]*\)$', last['text']))
            starts = (not out or out[-1][0] != 'body' or indented or spaced or entry
                      or (quote and not hanging and not (was_quote and abs(last['left'] - line['left']) <= 8)))
            if starts:
                out.append(('body', text, line['page'], indented))
            else:
                prev = out[-1]
                joined = prev[1] + ('' if prev[1].endswith('-') and not prev[1].endswith(' -') else ' ') + text
                out[-1] = ('body', joined, *prev[2:])
        last = line
    return out


def heading(text):
    """An introduction's or the commentary's heading as it should read: the lost small capitals named
    again where they can be ("(C . 1-11)" is "(Chaps. 1-11)"), capitals as a title; None for one
    whose words were lost."""
    text = HEADINGS.get(text, text)
    text = re.sub(r'(?<=\w)[:,]?(?: [B-HJ-Z](?=\s|$))+$', '', text) if len(text.split()) > 2 else text  # "THE TABERNACLE: G"
    text = re.sub(r'\(C ?\. (\d{1,3})\)', r'(Chap. \1)', text)
    text = re.sub(r'\(C ?\. ', '(Chaps. ', text)
    text = re.sub(r'\(V ?\. ', '(Vv. ', text)
    words = re.sub(r'^[IVXL]+\.\s?|^[A-H]\.\s', '', text).split()
    if not words or sum(1 for w in words if re.fullmatch(r'[A-Z]', w)) * 2 >= len(words):
        return None  # "VI. C", "W C I": only the capitals survived
    if re.search(r'[a-z]', re.sub(r'\([^)]*\)', '', text)):
        return text
    numeral = NUMERAL.match(text)
    rest = text[numeral.end():] if numeral else text
    rest = re.sub(r'\b(CHAPS?|VV?)\.', lambda m: m[1].title() + '.', rest)
    titled = title_case(rest)
    titled = re.sub(r'\((chaps?|vv?)\.', lambda m: '(' + m[1].capitalize() + '.', titled)
    return (numeral[0] if numeral else '') + titled


def places(label, book, verses):
    """[(c1, v1, c2, v2)] for a label ("6:6, 7" is 6:6–7; "1:1-2:3"; "3:1, 5-8"), or None when it
    doesn't fit the book."""
    counts = verses.get(book) if verses else None

    def fits(c, v):
        return counts is None or (1 <= c <= len(counts) and 1 <= v <= counts[c - 1] + 1)
    m = LABEL.match(label)
    if m:
        c = int(m[1])
        first = int(re.sub(r'\D', '', m[2]))
        c1, v1, c2, v2 = c, first, c, first
        for part in re.findall(rf'[-–,]\s?(?:(\d{{1,3}}):)?({_V})', m[3] or ''):
            if part[0]:
                c2 = int(part[0])
            v2 = int(re.sub(r'\D', '', part[1]))
        if (c2, v2) < (c1, v1) or not fits(c1, v1) or not fits(c2, v2):
            return None
        if counts is not None:
            v2 = min(v2, counts[c2 - 1])
        return [(c1, v1, c2, v2)]
    m = VERSE_LABEL.match(label)
    if m and (counts is None or len(counts) == 1):
        numbers = [int(re.sub(r'\D', '', n)) for n in re.findall(_V, m[1])]
        v1, v2 = numbers[0], numbers[-1]
        if v2 < v1 or not fits(1, v1):
            return None
        return [(1, v1, 1, min(v2, counts[0]) if counts else v2)]
    return None


HEADING_PASSAGE = re.compile(r'\(((?:Chaps?|Vv?)\.\s?)?(\d[\d:,\s\-–]*)\)\s*$')


def passage(head, book, verses):
    """The passage a heading names at its end ("(Chaps. 1-11)", "(Chap. 3)", "(4:1-17)", "(12:1-25:18)",
    "(3:1, 2)", a one-chapter book's "(Vv. 1-9)"), as (c1, v1, c2, v2), or None."""
    counts = verses.get(book) if verses else None
    psalm = re.match(r'Psalms? (\d{1,3})\b(?!:\d)', head or '')
    if psalm and book == 'Psalms':  # "Psalm 62: God Alone!"
        n = int(psalm[1])
        return (n, 1, n, counts[n - 1] if counts else 999) if not counts or 1 <= n <= len(counts) else None
    m = HEADING_PASSAGE.search(head or '')
    if not m:
        return None
    inner = re.sub(r'\s', '', m[2]).rstrip(',-–')
    numbers = [int(n) for n in re.findall(r'\d+', inner)]
    if not numbers:
        return None
    one = counts is not None and len(counts) == 1
    if ':' in inner:
        found = places(inner, book, verses)
        return found[0] if found else None
    if (m[1] or '').startswith('V') or one:
        v1, v2 = numbers[0], numbers[-1]
        last = counts[0] if counts else 999
        return (1, v1, 1, min(v2, last)) if 1 <= v1 <= v2 and v1 <= last else None
    c1, c2 = numbers[0], numbers[-1]
    if counts is not None and not 1 <= c1 <= c2 <= len(counts):
        return None
    return (c1, 1, c2, counts[c2 - 1] if counts else 999)


def label_of(text):
    m = LABEL.match(text) or VERSE_LABEL.match(text)
    return (m[0], text[m.end():].strip()) if m else (None, text)


def read(path, verses=None):
    """(comments [(book, c1, v1, c2, v2, text)], intros {book: text}, articles [(key, title, text)])."""
    comments, intros, articles = [], {}, []
    book, part, front = None, None, None   # the book, the part of it ('intro', 'commentary', 'skip')
    intro, essay, lead, head, section = [], None, [], None, None
    current, at = None, (0, 0)

    def close_comment():
        nonlocal current
        if current:
            b, place, paras = current
            comments.append((b, *place, '\n\n'.join(paras).strip()))
        current = None

    def close_essay():
        nonlocal essay
        if essay and essay[2]:
            articles.append((f'{essay[0]}/{essay[1]}', essay[1], '\n\n'.join(essay[2])))
        essay = None

    def close_book():
        nonlocal intro, lead, head, front, section
        close_comment()
        close_essay()
        if book and intro:
            intros[book] = '\n\n'.join(intro)
        if front and front[1]:
            articles.append((f'front/{front[0]}', front[0], '\n\n'.join(front[1])))
        intro, lead, head, front, section = [], [], None, None, None

    for block in blocks(lines_of(xml_of(path) if isinstance(path, (str, Path)) else path.read())):
        kind, text = block[0], block[1]
        if kind == 'title':
            if block[2] < 5:
                continue  # the cover
            if re.fullmatch(r'[ICB]|BIBLIOGRAPHY', text):
                close_comment()
                close_essay()
                part = {'I': 'intro', 'C': 'commentary'}.get(text[0], 'skip')
                if part == 'commentary':
                    at, head, section, lead = (0, 0), None, None, []
                continue
            if all(len(w.strip("'*")) <= 1 for w in text.split()):
                close_book()
                book, part = None, 'skip'  # a title whose small capitals were lost (the supplements, the prefaces)
                continue
            close_book()
            book = book_of(text)
            if book:
                part = 'intro'
            elif text.upper().startswith(('GENERAL BIBLIOGRAPHY',)):
                part = 'skip'
            else:
                front, part = (title_case(text), []), 'front'
            continue
        if part == 'skip' or part is None:
            continue
        if kind == 'quote' and part != 'commentary':
            kind = 'body'
        if part == 'front':
            if kind == 'head':
                named = heading(text)
                if named:
                    front[1].append(named)
            else:
                front[1].append(text)
            continue
        if part == 'intro':
            if kind == 'head':
                named = heading(text)
                if named:
                    intro.append(named)
            else:
                intro.append(text)
            continue
        # The commentary.
        if kind == 'head' and not re.search(r'[A-Za-z]{3}', text):
            continue  # the end of a heading the page broke ("2:1, 2).")
        if kind == 'head':
            named = heading(text)
            plain = text.upper() == text and not NUMERAL.match(text) and not re.match(r'^[A-H]\.\s', text)
            if plain and named and len(text) > 6:
                close_comment()
                close_essay()
                essay = (book, named, [])  # an essay set into the commentary
                continue
            if essay and not NUMERAL.match(text) and not re.match(r'^[A-H]\.\s', text) and not passage(named, book, verses):
                if named:
                    essay[2].append(named)
                continue
            close_essay()
            close_comment()  # a heading closes the comment before it
            if named:
                # The heading's passage holds what follows it until a label; a part ("B. …") without one
                # stays in its division's passage, a division ("II. …") without one holds nothing.
                found = passage(named, book, verses)
                section = found or (None if NUMERAL.match(named) else section)
                head = named
            continue
        indented = block[3] if kind == 'body' else True  # a quotation may open with its label
        label, rest = label_of(text) if indented else (None, text)
        found = places(label, book, verses) if label else None
        if found:
            c1, v1, c2, v2 = found[0]
            if (c1, v1) < (at[0], at[1] - 3) and c1 < at[0] or c1 > at[0] + 12 and at != (0, 0):
                found = None  # out of step with the comments before it: a reference
        if found:
            close_comment()
            close_essay()
            at = (c1, v1)
            first = '\n'.join(filter(None, [head, ' '.join(lead + [rest]).strip()])) if head else ' '.join(lead + [rest]).strip()
            if kind == 'quote':  # the verse in bold italic, then the comment: the verse as its first line
                first = '\n'.join(filter(None, [head, ' '.join(lead).strip(), rest]))
                current, head, lead = (book, found[0], [first + '\n']), None, []
                continue
            current, head, lead = (book, found[0], [first]), None, []
            continue
        if essay:
            essay[2].append(text)
        elif current:
            if current[2][-1].endswith('\n'):  # the verse line waiting for its comment
                current[2][-1] += text
            else:
                current[2].append(text)
        elif section:
            # Paragraphs under a heading that names its passage, with no label (the shorter prophets'
            # sections): one comment on the passage.
            first = ' '.join(lead + [text]).strip()
            current, lead = (book, section, ['\n'.join(filter(None, [head, first]))]), []
            head = None
            at = max(at, section[:2])
        else:
            lead.append(text)
    close_book()
    return comments, intros, articles


def commentary(path, verses=None):
    """(rows for the comments table, intros, articles)."""
    comments, intros, articles = read(path, verses)
    rows = []
    for book, c1, v1, c2, v2, text in comments:
        rows += comment_rows(SOURCE, book, [(c1, v1, c2, v2)], text)
    return rows, intros, articles


def load(db, folder, log, order=220, group=('Brethren and dispensational', 6)):
    """The commentary, introductions and articles in the library (server.library.load calls it);
    nothing when the PDF isn't there."""
    path = Path(folder) / 'Personal' / FILE
    if not path.exists():
        return 0
    from server import library
    from server.stem import references, written
    rows, intros, articles = commentary(path, library.kjv_counts(folder))
    if not rows:
        return 0
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    db.executemany('INSERT INTO intros VALUES(?,?,?)', [(SOURCE, b, t) for b, t in intros.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'commentary', NAME, SHORT, LICENCE, len(rows), order))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, *group))
    log(f'{NAME}: {len(rows):,} comments, introductions to {len(intros)} books')
    if not articles:
        return 1
    counts, verses = written(folder)
    refs = 0
    for key, title, text in articles:
        cited = references(text, counts, verses)
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)', (ARTICLES, key, title, text, len(cited)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in cited])
        refs += len(cited)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (ARTICLES, 'dictionary', 'William MacDonald’s Believer’s Bible Commentary: essays and introductions', SHORT,
                LICENCE, len(articles), order + 1))
    log(f'Believer’s Bible Commentary articles: {len(articles)} essays and introductions, {refs:,} references')
    return 2
