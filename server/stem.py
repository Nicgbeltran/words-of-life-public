"""J. N. Darby's Synopsis of the Books of the Bible and Morrish's New and Concise Bible Dictionary,
from STEM Publishing's pages (stempublishing.com: "freely access and use all this material for
personal study"; a private library keeps to that). Both authors are long dead, so the works are
public domain; STEM's electronic edition is used for the author's own study and never exported.

- Darby's Synopsis: the library already has his New Testament (`darby`, from SermonIndex.net's
  module, a chapter at a time). STEM's pages add the Old Testament, a page for a chapter or for
  chapters Darby takes together ("Chapters 6 to 8"), the books' introductions and his general
  introductions (to the Old Testament, the prophets, the minor prophets, the New Testament and
  the epistles), which stand at the head of the first book each introduces, as in the printed
  volumes. One source, `darby`.
- Morrish's dictionary: one article for each headword ("Aaron", "Ab", "See MONTHS"), its
  pronunciation, footnotes and references kept; its appendix (the chronological table and the
  New Testament synonyms) as articles too, the table's columns kept apart by " | ".

Downloaded by `server.opendata` (fetch below): the pages, one at a time with a pause, into
`STEM/darby-synopsis/` and `STEM/morrish-dictionary/` of the downloads folder.
"""
import html
import re
import time
import urllib.parse
from pathlib import Path

BASE = 'https://www.stempublishing.com/'
SYNOPSIS = BASE + 'authors/darby/synopsis/'
DICTIONARY = BASE + 'dictionary/'
PAUSE = 1.0
DARBY_FOLDER = 'STEM/darby-synopsis'
MORRISH_FOLDER = 'STEM/morrish-dictionary'
STEM_LICENCE = 'STEM Publishing’s edition (stempublishing.com), free for personal study, not to be republished'
MORRISH_LICENCE = f'Public domain (Morrish died in 1923; first published 1889); {STEM_LICENCE}'
DARBY_LICENCE = ('Public domain (Darby died in 1882; the Synopsis 1857–1867). Old Testament and introductions from '
                 f'{STEM_LICENCE}; New Testament from SermonIndex.net’s module')

# The general introductions, each at the head of the first book it introduces.
GENERAL = [('preface0.html', 'Preface', 'Genesis'), ('OT_Intro.html', 'Introduction to the Old Testament', 'Genesis'),
           ('prophets.html', 'The Prophets', 'Isaiah'), ('minor.html', 'The Minor Prophets', 'Hosea'),
           ('NT_Intro.html', 'Introduction to the New Testament', 'Matthew'),
           ('Ep_Intro.html', 'Introduction to the Epistles', 'Romans')]
# STEM's folder for each book (its index's links), in the Bible's order.
DARBY_BOOKS = ('genesis exodus leviticus numbers deuteronomy joshua judges ruth 1samuel 2samuel 1kings 2kings 1chronicles '
               '2chronicles ezra nehemiah esther job psalms proverbs ecclesiastes canticles isaiah jeremiah lamentations '
               'ezekiel daniel hosea joel amos obadiah jonah micah nahum habakkuk zephaniah haggai zechariah malachi matthew '
               'mark luke john acts romans 1corinthians 2corinthians galatians ephesians philippians colossians 1thessalonians '
               '2thessalonians 1timothy 2timothy titus philemon hebrews james 1peter 2peter 1john 2john 3john jude '
               'revelation').split()
# Morrish's pages, as its index lists them (the last is the appendix).
MORRISH_PAGES = ['index.html', 'morrish_index.html'] + [f'{p}.html' for p in (
    '001_028 028_053 054_080 080_106 107_131 131_158 158_186 186_214 215_242 242_266 266_295 295_321 321_345 345_371 '
    '371_397 397_423 423_451 451_473 473_500 500_524 524_550 550_574 574_600 600_627 627_654 654_681 681_706 706_730 '
    '730_755 756_776 776_797 797_818 818_839 839_858 858_877').split()]


def books():
    from server.wordstudy import BOOKS
    return dict(zip(DARBY_BOOKS, BOOKS))


# ---------------------------------------------------------------- downloading


def polite_get(url, log=None):
    from server import opendata
    data = opendata.get(url)
    time.sleep(PAUSE)
    return data


def save(path, data):
    from server import opendata
    opendata.save(path, data)


def decoded(data):
    try:
        return data.decode('utf-8')
    except UnicodeDecodeError:
        return data.decode('cp1252', errors='replace')


def fetch_darby(folder, log=print):
    """Every page of the Synopsis: the index, the general introductions, and each book's pages,
    found from the links on its first page (its contents) and followed to the last."""
    target = Path(folder) / DARBY_FOLDER
    done = target / '.complete'
    if done.exists():
        return log(f'kept {DARBY_FOLDER}')
    index = target / 'index.html'
    if not index.exists():
        save(index, polite_get(SYNOPSIS + 'index.html'))
    for page, _, _ in GENERAL:
        if not (target / page).exists():
            save(target / page, polite_get(SYNOPSIS + page))
    first_pages = re.findall(r'href="([a-z0-9]+)/([a-z0-9]+\.html)"', decoded(index.read_bytes()))
    pages = 0
    for book, first in first_pages:
        if book not in DARBY_BOOKS:
            continue
        queue, seen = [first], set()
        while queue:
            page = queue.pop(0)
            if page in seen:
                continue
            seen.add(page)
            path = target / book / page
            if not path.exists():
                save(path, polite_get(f'{SYNOPSIS}{book}/{page}'))
            pages += 1
            for link in re.findall(r'href="([a-z0-9]+\.html)"', decoded(path.read_bytes())):
                if link.startswith(book) and link not in seen:
                    queue.append(link)
    save(done, b'')
    log(f'{DARBY_FOLDER}: {pages} pages')


def fetch_morrish(folder, log=print):
    target = Path(folder) / MORRISH_FOLDER
    done = target / '.complete'
    if done.exists():
        return log(f'kept {MORRISH_FOLDER}')
    for page in MORRISH_PAGES:
        if not (target / page).exists():
            save(target / page, polite_get(DICTIONARY + page))
    save(done, b'')
    log(f'{MORRISH_FOLDER}: {len(MORRISH_PAGES)} pages')


def fetch(folder, log=print):
    fetch_morrish(folder, log)
    fetch_darby(folder, log)


# ---------------------------------------------------------------- reading


def written(folder):
    """(counts, verses) for reading references written in the text ("Ex. 17:12", "Heb. 5:1-2",
    "Num. 12"): server.books' reader, checked against the KJV's chapters and verses."""
    from server import books, library
    return books.counts_for(folder), library.kjv_counts(folder)


def references(text, counts, verses):
    """The passages a text cites, a line at a time: a table's rows ("1 Peter." over "2 Andrew.")
    and a chronology's columns would otherwise read as one reference."""
    from server import books
    found = []
    for line in text.split('\n'):
        found += books.written_refs(line, counts, verses)
    return list(dict.fromkeys(found))


def table_text(markup):
    """An HTML table as lines to read: each row's cells side by side, " | " between them. A cell
    of lines (`<br>`) is a column, so the rows are its lines: Morrish's list of the apostles in each
    Gospel, and the months of the feasts, keep their columns."""
    lines = []
    for row in re.findall(r'<tr\b[^>]*>(.*?)</tr>', markup, re.S | re.I):
        cells = [[' '.join(html.unescape(re.sub(r'<[^>]+>', '', bit)).replace('\xa0', ' ').split())
                  for bit in re.split(r'<br\s*/?>', cell, flags=re.I)]
                 for cell in re.findall(r'<t[dh]\b[^>]*>(.*?)</t[dh]>', row, re.S | re.I)]
        for n in range(max((len(c) for c in cells), default=0)):
            parts = [c[n] if n < len(c) else '' for c in cells]
            if any(parts):
                lines.append(' | '.join(parts).strip(' |'))
    return '\n'.join(lines)


def paragraph_text(markup):
    """A paragraph's markup as text: its line breaks kept, a picture as its caption."""
    markup = re.sub(r'<img\b[^>]*\balt="([^"]*)"[^>]*>', lambda m: f'[Picture: {m[1]}]', markup, flags=re.I)
    markup = re.sub(r'\s+', ' ', markup)  # the page's own line breaks are only its layout
    markup = re.sub(r'<br\s*/?>', '\n', markup, flags=re.I)
    text = html.unescape(re.sub(r'<[^>]+>', '', markup))
    lines = [' '.join(line.replace('\xa0', ' ').split()) for line in text.split('\n')]
    return '\n'.join(line for line in lines if line).strip()


def page_body(text):
    """A page's text with comments (STEM's old Hebrew-font letters), scripts and the site's
    navigation taken out."""
    text = re.sub(r'<!--.*?-->', '', text, flags=re.S)
    text = re.sub(r'<(script|style|head)\b.*?</\1>', '', text, flags=re.S | re.I)
    return re.sub(r'<div class="navbar">.*?</div>', '', text, flags=re.S)


def blocks(markup):
    """The paragraphs, headings and tables of a stretch of a page, in order, as text."""
    out = []
    for m in re.finditer(r'<table\b.*?</table>|<p\b[^>]*>(.*?)</p>|<h[3-6]\b[^>]*>(.*?)</h[3-6]>', markup, re.S | re.I):
        if m[0].lower().startswith('<table'):
            text = table_text(m[0])
        else:
            text = paragraph_text(m[1] if m[1] is not None else m[2])
        if text:
            out.append(text)
    return out


# ---------------------------------------------------------------- Darby's Synopsis

# A page's label (its <h2>) as the chapters it covers: "Chapter 3", "Chapters 6 to 8", "Chapters 9
# and 10", "Psalms 42, 43", "Psalms 140-143", "Chapters 6 to 9:34", "Chapters 9:35 to 12".
SPAN = re.compile(r'^(?:Chapters?|Psalms?)\s+(\d+)(?::(\d+))?(?:\s*(?:to|and|,|-|–)\s*(\d+)(?::(\d+))?)?$', re.I)


def darby_page(text):
    """(label, paragraphs) of one of the Synopsis's pages: its <h2> ("Chapters 6 to 8",
    "Introduction", "Book 1"), then its text, without the site's location bar, contents and links."""
    label = re.search(r'<h2>(.*?)</h2>', text, re.S)
    # The page's own text: after its contents (a book's pages) or its location bar (the general
    # introductions), up to the links at its foot; the layout's cells are left behind.
    if '<!-- body -->' in text:
        text = text[text.index('<!-- body -->'):]
    else:
        text = re.sub(r'^.*?<!-- location -->\s*<table\b.*?</table>', '', text, count=1, flags=re.S | re.I)
    text = page_body(text.split('<!-- link to top -->')[0])
    text = re.sub(r'<h[12]>.*?</h[12]>', '', text, flags=re.S)
    return (paragraph_text(label[1]) if label else ''), blocks(text)


def repeats(intro, text):
    """True when `text` (a chapter's comment) already holds `intro`: its first long paragraph's
    opening words appear in the text's opening."""
    words = lambda t: ' '.join(re.findall(r"[a-z]+", t.lower()))
    paragraph = next((p for p in intro.split('\n\n') if len(p) > 120), '')
    return bool(paragraph) and words(paragraph)[:80] in words(text[:6000])


def darby(folder, chapters, opened=None):
    """Darby's Synopsis from STEM's pages: (rows, {book: introduction}, {(book, chapter): overview})
    for the comments, intros and chapter_intros tables. `chapters` is {book: number of chapters};
    `opened` is {book: its first chapter's comment} from another source of the Synopsis, whose
    books' own introductions are left out where that comment already opens with them.

    A page on several chapters is kept on each of them (at most 30), opening with its label
    ("Chapters 6 to 8"); a book whose only page is its summary (Ruth, Esther) has it on every
    chapter. A book's introduction is the general introductions that stand before it (the Preface
    and the Introduction to the Old Testament before Genesis…), its own introduction, then any
    summary or conclusion it ends with. The five books of the Psalms open their first psalms
    ("Book 1" before Psalm 1)."""
    root = Path(folder) / DARBY_FOLDER
    if not (root / 'index.html').exists():
        return None
    names = books()
    rows, intros, overviews = [], {}, {}
    general = {}
    for page, title, book in GENERAL:
        if (root / page).exists():
            _, paragraphs = darby_page(decoded((root / page).read_bytes()))
            if paragraphs:
                general.setdefault(book, []).append('\n\n'.join([title] + paragraphs))
    for slug in DARBY_BOOKS:
        book = names[slug]
        folder_ = root / slug
        if not folder_.exists():
            continue
        last = chapters.get(book, 150)
        pages = sorted(folder_.glob('*.html'), key=lambda p: [int(n) if n.isdigit() else n for n in re.split(r'(\d+)', p.stem)])
        opening, closing, sections = [], [], []
        for path in pages:
            label, paragraphs = darby_page(decoded(path.read_bytes()))
            if not paragraphs:
                continue
            body = '\n\n'.join(paragraphs)
            span = SPAN.match(label)
            book_of_psalms = re.fullmatch(r'Book\s+(\d)', label)
            if span:
                c1, v1 = int(span[1]), int(span[2] or 1)
                c2, v2 = (int(span[3]), int(span[4] or 999)) if span[3] else (c1, 999)
                sections.append((c1, v1, c2, v2, f'{label}\n\n{body}'))
            elif book_of_psalms:
                first = {1: 1, 2: 42, 3: 73, 4: 90, 5: 107}[int(book_of_psalms[1])]
                overviews[(book, first)] = f'{label}\n\n{body}'
            elif label.lower() == 'introduction':
                opening.append(body)
            else:  # "Summary", "Conclusion"
                closing.append(f'{label}\n\n{body}')
        if not sections and closing:
            # A book Darby takes as a whole (Ruth, Esther): its summary is on every chapter.
            sections = [(1, 1, last, 999, text) for text in closing]
            closing = []
        for c1, v1, c2, v2, text in sections:
            for c in range(c1, min(c2, c1 + 29, last) + 1):
                rows.append(('darby', book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, text))
        if opening and repeats('\n\n'.join(opening), (opened or {}).get(book, '')):
            opening = []
        parts = general.get(book, []) + ([f'{book}\n\n' + '\n\n'.join(opening)] if opening and general.get(book) else opening) + closing
        if parts:
            intros[book] = '\n\n'.join(parts)
    return rows, intros, overviews


ENTRY = re.compile(r'<p id="?(a\d+)"?>', re.I)


def morrish_entries(folder):
    """(key, title, text) for each headword of the dictionary, in its order, then the appendix of
    New Testament synonyms (its introduction, then each group)."""
    from server.library import title_case
    root = Path(folder) / MORRISH_FOLDER
    for page in MORRISH_PAGES[2:-1]:
        path = root / page
        if not path.exists():
            continue
        body = page_body(decoded(path.read_bytes()))
        marks = list(ENTRY.finditer(body))
        for i, m in enumerate(marks):
            end = marks[i + 1].start() if i + 1 < len(marks) else len(body)
            chunk = body[m.start():end]
            first = re.match(r'<p id="?a\d+"?>(.*?)</p>', chunk, re.S | re.I)
            head = re.search(r'<b>(.*?)</b>', first[1], re.S) if first else None
            if not head:
                continue
            title = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', head[1])).split()).rstrip(' .,')
            rest = paragraph_text(first[1][head.end():])
            rest = '' if re.fullmatch(r'[\s.,;:]*', rest) else rest
            text = '\n\n'.join(([rest] if rest else []) + blocks(chunk[first.end():]))
            if title and text:
                yield f'{page[:-5]}#{m[1]}', title_case(title), text
    path = root / MORRISH_PAGES[-1]
    if path.exists():
        body = page_body(decoded(path.read_bytes()))
        marks = list(ENTRY.finditer(body))
        if marks:
            before = body[:marks[0].start()]
            intro = blocks(re.sub(r'<table\b.*?</table>', '', before, flags=re.S | re.I))
            listed = [paragraph_text(x) for x in re.findall(r'</a>([^<]*)<br', before)]
            contents = '\n'.join(f'{n}. {x}' for n, x in enumerate(listed, 1) if x)
            yield 'synonyms', 'New Testament Synonyms', '\n\n'.join(intro + ([contents] if contents else []))
        for i, m in enumerate(marks):
            end = marks[i + 1].start() if i + 1 < len(marks) else len(body)
            chunk = body[m.start():end]
            first = re.match(r'<p id="?a\d+"?>(.*?)</p>', chunk, re.S | re.I)
            if not first:
                continue
            name = re.sub(r'^\d+\.\s*', '', paragraph_text(first[1]).rstrip('.'))
            text = '\n\n'.join(blocks(chunk[first.end():]))
            if name and text:
                yield f'synonyms#{m[1]}', f'{title_case(name)} (New Testament synonyms)', text


def load_morrish(db, folder, log, order=0):
    """Morrish's dictionary as articles, each with the passages it cites."""
    folder = Path(folder)
    if not (folder / MORRISH_FOLDER / MORRISH_PAGES[2]).exists():
        return 0
    counts, verses = written(folder)
    articles = refs = 0
    for key, title, text in morrish_entries(folder):
        found = references(text, counts, verses)
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                         ('morrish', key, title, text, len(found)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in found])
        articles += 1
        refs += len(found)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('morrish', 'dictionary', 'Morrish’s New and Concise Bible Dictionary (1889)',
                                                             'Morrish', MORRISH_LICENCE, articles, order))
    log(f'Morrish’s Bible Dictionary: {articles:,} articles, {refs:,} references')
    return 1


# ---------------------------------------------------------------- Rossier's and Dennett's expositions
# Added 2026-11-21 (the second batch of Brethren writers from STEM). Each book a single page of
# STEM's, its sections headed by anchored paragraphs ("Joshua 20, 21", "1 Kings 2:1-12 David's Last
# Recommendation", "Othniel (Judges 3:5-11)", "Chapter 1:7-17 First Vision", "REVELATION 10 - 11"),
# each kept on the chapters its heading names, as Darby's pages are. The words before the first
# section (the introduction or preface) are the book's introduction.

ROSSIER_FOLDER = 'STEM/rossier'
DENNETT_FOLDER = 'STEM/dennett'
# Rossier wrote in French; STEM's pages give the English. Judges was translated in 1894–5 (The
# Remembrancer); 2 Kings and 2 Chronicles name Believers Bookshelf's editions (ISBNs), the others
# don't say, and STEM's biographical note says most are there "by kind permission of Believer's
# Bookshelf, the publisher in printed form". No page carries a copyright notice of its own.
ROSSIER_LICENCE = ('Rossier died in 1928; English translations (Judges 1894–5, The Remembrancer; most of the others '
                   'Believers Bookshelf’s, on STEM “by kind permission of Believer’s Bookshelf”), so not all public domain. '
                   f'{STEM_LICENCE}')
DENNETT_LICENCE = f'Public domain (Dennett died in 1914; the expositions 1883–1919); {STEM_LICENCE}'
# (source, its folder, [(page, book)]) in the Bible's order; STEM's own index of each is fetched too.
# Rossier's Haggai, listed on his index, answered 404 on 2026-11-21.
EXPOSITIONS = {
    'rossier': (ROSSIER_FOLDER, 'rossier', [
        ('JOSHUA', 'Joshua'), ('JUDGES', 'Judges'), ('RUTH', 'Ruth'), ('1SAMUEL', '1 Samuel'), ('2SAMUEL', '2 Samuel'),
        ('1KINGS', '1 Kings'), ('2KINGS', '2 Kings'), ('1CHRON', '1 Chronicles'), ('2CHRON', '2 Chronicles'), ('EZRA', 'Ezra'),
        ('NEHEMIAH', 'Nehemiah'), ('ESTHER', 'Esther'), ('Habakkuk', 'Habakkuk'), ('Zechariah', 'Zechariah')]),
    'dennett': (DENNETT_FOLDER, 'dennett', [
        ('Ezra', 'Ezra'), ('Nehemiah', 'Nehemiah'), ('degrees', 'Psalms'), ('Daniel', 'Daniel'), ('Jonahbk', 'Jonah'),
        ('haggaied', 'Haggai'), ('Zecharia', 'Zechariah'), ('Malachi', 'Malachi'), ('2TIM', '2 Timothy'), ('judecf15', 'Jude'),
        ('APOCA1', 'Revelation'), ('APOCA2', 'Revelation'), ('APOCA3', 'Revelation')]),
}
DOWNLOADS = {f'{folder}/{page}.html': f'{BASE}authors/{site}/{page}.html'
             for folder, site, pages in EXPOSITIONS.values() for page in ['index'] + [p for p, _ in pages]}
# Headings that don't name their passage, by (page, heading): Dennett's Revelation opens with "The
# Apocalypse", and Rossier's Zechariah gives the first vision's verses only in its contents.
HEADING_PASSAGES = {('APOCA1', 'THE APOCALYPSE.'): 'Revelation 1', ('Zechariah', 'The First Vision'): 'Zechariah 1:7-17'}
# The short forms of the books' names in the headings ("Zech. 1:1-6", "2 Chron. 3:1").
SHORT_NAMES = {'Joshua': 'Josh', 'Judges': 'Judg', 'Samuel': 'Sam', 'Kings': 'Kgs|Ki', 'Chronicles': 'Chr',
               'Nehemiah': 'Neh', 'Esther': 'Esth', 'Psalms': 'Ps', 'Daniel': 'Dan', 'Haggai': 'Hag', 'Habakkuk': 'Hab',
               'Zechariah': 'Zech', 'Malachi': 'Mal', 'Timothy': 'Tim', 'Revelation': 'Rev|Apoc'}
ORDINALS = {'1': '1|I|First', '2': '2|II|Second', '3': '3|III|Third'}
SECTION_WORDS = 60  # a heading with fewer words under it opens the next section


def book_pattern(book):
    """A regex for the book's name in a heading, its short forms, or "Chapter"."""
    number, _, name = book.rpartition(' ') if book[0].isdigit() else ('', '', book)
    names = '|'.join([re.escape(name)] + SHORT_NAMES.get(name, '').split('|')[:2] if SHORT_NAMES.get(name) else [re.escape(name)])
    if name == 'Psalms':
        names = 'Psalms?|Ps'
    stem_ = rf'(?:{ORDINALS[number]})\s*(?:{names})' if number else rf'(?:{names})'
    return rf'(?:\b{stem_}[a-z]*\.?|\bchapters?|\bchap\.)'


def heading_passage(text, book, chapters):
    """(c1, v1, c2, v2) a heading names in `book`, or None: "Joshua 20, Joshua 21", "1 Samuel 6:13 -
    1 Samuel 7:1", "2 Kings 2:1-12", "Nehemiah 12, Nehemiah 13:1-3", "Chapter 1:7-17"."""
    name = book_pattern(book)
    m = re.search(rf'{name}\s*(\d{{1,3}})(?::(\d{{1,3}}))?(?:\s*(-|–|—|to|,|and|&)\s*({name}\s*)?(\d{{1,3}})(?::(\d{{1,3}}))?'
                  rf'(?:\s*[-–]\s*(\d{{1,3}}))?)?(?!\d)', text, re.I)
    if not m:
        return None
    last = chapters.get(book, 150)
    c1, v1 = int(m[1]), int(m[2]) if m[2] else None
    if last == 1 and v1 is None:
        # A book of one chapter ("Jude 1-7"): its numbers are verses.
        return 1, c1, 1, int(m[5]) if m[5] else 999
    if m[5] is None:
        c2, v2 = c1, 999
    elif v1 is not None and m[6] is None and not m[4]:
        c2, v2 = c1, int(m[5])  # "2:1-12": verses of one chapter
    else:
        c2 = int(m[5])  # "19:41 - 2 Samuel 20": a chapter, named
        v2 = int(m[7]) if m[7] else int(m[6]) if m[6] else 999
    if not 1 <= c1 <= last or c2 < c1 or c2 > last:
        return None
    return c1, v1 or 1, c2, v2


def exposition_page(text, page, book, chapters):
    """(introduction paragraphs, [[c1, v1, c2, v2, heading, [paragraphs]]]) of one of STEM's pages
    of an exposition. The site's title, the byline and the contents (its links to the sections)
    are left out; a heading that names no passage of the book stays in the text."""
    from server import htmlbooks
    # Not the book's: the note about the author at the foot of Rossier's 1 Kings.
    body = re.split(r'<p>\s*<b>About the author</b>', htmlbooks._body(text), maxsplit=1)[0]
    first = re.search(r'<(?:p|h\d)\b[^>]*\bid="?a\d', body)
    links = [m for m in re.finditer(r'href="[^"]*#a\d+[a-z]?"', body) if not first or m.start() < first.start()]
    if links:
        end = re.compile(r'<br\b|</p>|</div>', re.I).search(body, links[-1].end())
        body = body[end.end() if end else links[-1].end():]
    intro, sections, pending = [], [], False
    for item in htmlbooks.flow(body):
        kind, markup = item[0], item[1] if item[0] == 'p' else item[2]
        anchored = kind == 'h' or bool(re.fullmatch(r'a\d+[a-z]?', item[2].get('id', '') if kind == 'p' else ''))
        text_ = paragraph_text(markup.replace('<br/>', '<br>')) if kind == 'p' else ' '.join(markup.split())
        if anchored and not re.search(r'[A-Za-z0-9]', text_):
            pending = True  # Rossier's Nehemiah: "* * *", then "Nehemiah 6<br/>Personal attacks"
            continue
        plain = ' '.join(text_.split())
        if plain == 'Back' or text_.startswith('Legend\n'):
            continue  # a link to the contents, and the legend of a plan of Jerusalem the page shows
        bold = kind == 'p' and bool(re.fullmatch(r'\s*<b>(?:(?!</?b>).)*</b>\s*', markup, re.S))
        # Rossier's "2 Chronicles 1<br/><b>A King According to God's Counsels</b>" is one too.
        name = book_pattern(book)
        named = kind == 'p' and re.match(rf'{name}\s*\d[\d:\s,–—-]*(?:{name}\s*\d[\d:\s,–—-]*)?$', text_.split('\n')[0], re.I)
        heading = (anchored or pending or bold or bool(named)) and len(plain.split()) <= 30
        pending = False
        passage = None
        if heading:
            fixed = HEADING_PASSAGES.get((page, plain))
            passage = heading_passage(fixed or plain, book, chapters)
        if passage:
            sections.append([*passage, plain, []])
        elif sections:
            sections[-1][5].append(text_)
        elif len(plain.split()) >= 20 or heading and intro:
            intro.append(text_)
    return intro, sections


def joined(sections):
    """Sections as kept: one that says little (a part's title, fewer than SECTION_WORDS words) put at
    the head of the next; one over the sections that follow ("1 Samuel 9 - 15 Saul" before "1
    Samuel 9") put at the head of the first of them when it begins where they do, or else kept on
    the verses before them ("2 Chronicles 14-16 Asa" before "2 Chronicles 15" is on chapter 14)."""
    out = []
    for i, s in enumerate(sections):
        nxt = sections[i + 1] if i + 1 < len(sections) else None
        size = sum(len(p.split()) for p in s[5])
        start, end = (s[0], s[1]), (s[2], s[3])
        inside = nxt and start <= (nxt[0], nxt[1]) <= end
        if nxt and (size < SECTION_WORDS or inside and (nxt[0], nxt[1]) == start):
            nxt[5][:0] = [s[4]] + s[5]
            continue
        if inside:
            s[2], s[3] = (nxt[0] - 1, 999) if nxt[1] == 1 else (nxt[0], nxt[1] - 1)
        out.append(s)
    return out


def exposition(folder, cid, chapters):
    """An exposition from STEM's pages: (rows, {book: introduction}) for the comments and intros
    tables, each section on every chapter it covers (at most 30), its heading first."""
    path, _, pages = EXPOSITIONS[cid]
    root = Path(folder) / path
    rows, intros = [], {}
    for page, book in pages:
        file = root / f'{page}.html'
        if not file.exists():
            continue
        intro, sections = exposition_page(decoded(file.read_bytes()), page, book, chapters)
        if intro:
            intros[book] = '\n\n'.join(filter(None, [intros.get(book), *intro]))
        last = chapters.get(book, 150)
        for c1, v1, c2, v2, heading, paragraphs in joined(sections):
            text = '\n\n'.join([heading] + paragraphs)
            for c in range(c1, min(c2, c1 + 29, last) + 1):
                rows.append((cid, book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, text))
    return rows, intros
