"""The Gospel Coalition's Bible Commentary (thegospelcoalition.org/commentary), a commentary on each
of the 66 books by its own author (T. D. Alexander on Genesis, Bruce Waltke on the Psalms, Thomas
Schreiner on Jude…), as the commentary `tgc` in library.sqlite3.

TGC's permission, on every book's page: "The Gospel Coalition (TGC) gives you permission to
reproduce this work in its entirety, without any changes, in English for noncommercial distribution
throughout the world. Holman Bible Publishers, the holder of the copyright to the CSB Bible text,
grants permission to include the CSB quotations within this work, in English." So each book is
kept whole and its words unchanged: every section of the page's commentary column, in order, from
its introduction to its bibliography, notes and permissions. Its CSB quotations stay inside the
work as printed; the CSB text the page shows beside the commentary (its Scripture column) is not
read, and nothing here is ever a Bible text. Its photographs, maps and embedded videos aren't
carried (the library holds text), and a footnote's mark is written "[1]".

- A section headed with the verses it comments on ("God's Judgment (5–10)", "Noah and the Flood
  (6:9–8:12)", "I. Doxology: 1–2" under "Psalm 90") is a comment on those verses, its heading its
  first paragraph; a parent section on many chapters is a comment on each of them, as a sub-section
  is on its own verses. A section with no verses in its heading between them ("Superscript", "What
  Does the Bible Teach about Divorce?") is a comment on the passage of the section before it.
- What comes before the first such section (Invitation, Purpose, Key Verses, Outline, the
  introductory essays) and after the last (Bibliography, Endnotes & Permissions) is the book's
  introduction, opened with the page's byline ("A Commentary By T. D. Alexander"). The Psalms are
  five pages: their introductions are joined, in order.

Downloaded a page at a time (`fetch`) into `TGC/commentary/<slug>.html` of the downloads folder.
"""
import html
import re
import time
from pathlib import Path

from server.utley import paragraphs

SOURCE = 'tgc'
NAME = 'The Gospel Coalition Bible Commentary'
SHORT = 'TGC'
SITE = 'https://www.thegospelcoalition.org/commentary/'
FOLDER = 'TGC/commentary'
LICENCE = ('Text © 2019–2023 The Gospel Coalition, each book by its author (thegospelcoalition.org/commentary). TGC’s '
           'permission on every book: “The Gospel Coalition (TGC) gives you permission to reproduce this work in its '
           'entirety, without any changes, in English for noncommercial distribution throughout the world. Holman Bible '
           'Publishers, the holder of the copyright to the CSB Bible text, grants permission to include the CSB quotations '
           'within this work, in English.” Kept whole and unchanged, for the author’s own study; its CSB quotations stay '
           'inside the work (© 2017 Holman Bible Publishers). Its photographs, maps and videos are not carried')
# The pages, in the Bible's order: (slug, book). The Psalms are five pages.
SLUGS = [(s, b) for s, b in [
    ('genesis', 'Genesis'), ('exodus', 'Exodus'), ('leviticus', 'Leviticus'), ('numbers', 'Numbers'),
    ('deuteronomy', 'Deuteronomy'), ('joshua', 'Joshua'), ('judges', 'Judges'), ('ruth', 'Ruth'), ('1-samuel', '1 Samuel'),
    ('2-samuel', '2 Samuel'), ('1-kings', '1 Kings'), ('2-kings', '2 Kings'), ('1-chronicles', '1 Chronicles'),
    ('2-chronicles', '2 Chronicles'), ('ezra', 'Ezra'), ('nehemiah', 'Nehemiah'), ('esther', 'Esther'), ('job', 'Job'),
    ('psalm-1-psalm-41', 'Psalms'), ('psalm-42-psalm-72', 'Psalms'), ('psalm-73-psalm-89', 'Psalms'),
    ('psalm-90-psalm-106', 'Psalms'), ('psalm-107-psalm-150', 'Psalms'), ('proverbs', 'Proverbs'),
    ('ecclesiastes', 'Ecclesiastes'), ('song-of-solomon', 'Song of Solomon'), ('isaiah', 'Isaiah'), ('jeremiah', 'Jeremiah'),
    ('lamentations', 'Lamentations'), ('ezekiel', 'Ezekiel'), ('daniel', 'Daniel'), ('hosea', 'Hosea'), ('joel', 'Joel'),
    ('amos', 'Amos'), ('obadiah', 'Obadiah'), ('jonah', 'Jonah'), ('micah', 'Micah'), ('nahum', 'Nahum'),
    ('habakkuk', 'Habakkuk'), ('zephaniah', 'Zephaniah'), ('haggai', 'Haggai'), ('zechariah', 'Zechariah'),
    ('malachi', 'Malachi'), ('matthew', 'Matthew'), ('mark', 'Mark'), ('luke', 'Luke'), ('john', 'John'), ('acts', 'Acts'),
    ('romans', 'Romans'), ('1-corinthians', '1 Corinthians'), ('2-corinthians', '2 Corinthians'), ('galatians', 'Galatians'),
    ('ephesians', 'Ephesians'), ('philippians', 'Philippians'), ('colossians', 'Colossians'),
    ('1-thessalonians', '1 Thessalonians'), ('2-thessalonians', '2 Thessalonians'), ('1-timothy', '1 Timothy'),
    ('2-timothy', '2 Timothy'), ('titus', 'Titus'), ('philemon', 'Philemon'), ('hebrews', 'Hebrews'), ('james', 'James'),
    ('1-peter', '1 Peter'), ('2-peter', '2 Peter'), ('1-john', '1 John'), ('2-john', '2 John'), ('3-john', '3 John'),
    ('jude', 'Jude'), ('revelation', 'Revelation')]]
DOWNLOADS = {f'{FOLDER}/{slug}.html': f'{SITE}{slug}/' for slug, _ in SLUGS}
MOST_CHAPTERS = 30
PAUSE = 2

SECTION = re.compile(r'<section class="general_text_section"[^>]*\bid="section-\d+"[^>]*>', re.I)
HEAD = re.compile(r'<h4 class="section_heading[^"]*">(.*?)</h4>', re.S | re.I)
DASH = r'\s*[-–—]\s*'
# "(1:1–2:3)", "(6:9–8:12)", "10:1—12:13", "2:1–2:7", "(3:1–22)?", "42:6–12", "1:1–54", "(12:1)".
PART = '[a-dαβγ]*'
CV = re.compile(rf'(\d{{1,3}}):(\d{{1,3}}){PART}(?:{DASH}(?:(\d{{1,3}}):)?(\d{{1,3}}){PART})?(?!.*\d:\d)')
# A verse range alone at the heading's end: "(5–16)", ": 1–3", "Lament 9–16", "1b–c".
VV = re.compile(rf'(?:[(:]|\s)\s*(\d{{1,3}}){PART}(?:{DASH}(\d{{1,3}}){PART}|{DASH}[a-d])?(?:\s*,\s*[a-dαβγ]+)*\s*\)?\s*[?.]?\s*$')
PSALM = re.compile(rf'^\s*(?:Postscript:\s*)?Psalms?\s+(\d{{1,3}})(?:{DASH}(\d{{1,3}}))?\s*(:\s*superscript\b.*)?\s*$', re.I)
LAMENT = re.compile(r'^\s*Lament\s+(\d)\s*$', re.I)
# A paragraph opening with the verses it is on ("1:6–8 Before Moses's address…", "4:14–30.").
LEAD = re.compile(rf'^(\d{{1,3}}):(\d{{1,3}}){PART}(?:{DASH}(?:(\d{{1,3}}):)?(\d{{1,3}}){PART})?(?=[\s.,;:)]|$)')
# After the last comment: the book's back matter, which goes with its introduction.
BACK = re.compile(r'^(?:Bibliography|Endnotes|Notes|Permissions|Conclusion|Acknowledg)', re.I)
APPENDIX = re.compile(r'^Appendix\b', re.I)


# Each book's chapters, as the English Bibles number them (what a verse range alone needs: a
# one-chapter book's "(5–16)" is verses).
CHAPTERS = dict(zip([b for _, b in dict.fromkeys((b, b) for _, b in SLUGS)],
                    [50, 40, 27, 36, 34, 24, 21, 4, 31, 24, 22, 25, 29, 36, 10, 13, 10, 42, 150, 31, 12, 8, 66, 52, 5, 48,
                     12, 14, 3, 9, 1, 4, 7, 3, 3, 3, 2, 14, 4, 28, 16, 24, 21, 28, 16, 16, 13, 6, 6, 4, 4, 5, 3, 6, 4, 3, 1,
                     13, 5, 5, 3, 5, 1, 1, 1, 22]))


def chapters_of(folder):
    """{book: chapters} from the library's KJV counts, else the usual numbers."""
    from server.library import kjv_counts
    counts = kjv_counts(folder) or {}
    return {**CHAPTERS, **{b: len(c) for b, c in counts.items()}}


def text_of(markup):
    """A section's words as paragraphs: its footnote marks as "[1]", without its pictures."""
    markup = re.sub(r'<(figure|iframe|script|style)\b.*?</\1>', '', markup, flags=re.S | re.I)
    markup = re.sub(r'<img\b[^>]*>', '', markup, flags=re.I)
    markup = re.sub(r'<a\b[^>]*id="icon_download_pdf".*?</a>', '', markup, flags=re.S | re.I)  # the page's button

    def mark(m):
        inner = re.sub(r'<[^>]+>', '', m[0])
        number = html.unescape(inner).strip().strip('.')
        return f'[{number}]' if re.fullmatch(r'\d{1,3}', number) else inner
    # A footnote's mark: <sup><a>1</a></sup>, <a><sup>1</sup></a>, <a><span><sup>1</sup></span></a>, <sup>1</sup>.
    markup = re.sub(r'<a\b[^>]*>\s*(?:<span\b[^>]*>\s*)?<sup\b[^>]*>.*?</sup>\s*(?:</span>\s*)?</a>|<sup\b[^>]*>.*?</sup>',
                    mark, markup, flags=re.S | re.I)
    return [p.replace('\xa0', ' ').strip() for p in paragraphs(markup) if p.replace('\xa0', ' ').strip()]


def sections(page):
    """[(heading, [paragraphs])] of a page's commentary column, in order; the byline's authors."""
    start = page.find('class="col commentary_column"')
    stop = page.find('class="col scripture_column"', start)
    authors = [' '.join(html.unescape(a).split()) for a in
               re.findall(r"class='fn'>([^<]*)</a>", page[:start if start > 0 else len(page)])]
    column = page[start:stop if stop > 0 else len(page)] if start > 0 else ''
    cuts = [m.start() for m in SECTION.finditer(column)] + [len(column)]
    out = []
    for a, b in zip(cuts, cuts[1:]):
        piece = column[a:b]
        head = HEAD.search(piece)
        title = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', head[1])).split()) if head else ''
        body = text_of(piece[head.end():] if head else piece)
        # The Psalms' pages end their last section with the notes ("Endnotes & Permissions" as a
        # paragraph, not a heading): those are the back matter's own section.
        cut = next((i for i, p in enumerate(body) if BACK.fullmatch(p) or re.fullmatch(r'Endnotes(?: & Permissions)?', p)), None)
        rest = []
        if cut is not None and (title or cut):
            body, rest = body[:cut], [(body[cut], body[cut + 1:])]
        if title or body:
            out.append((title, body))
        out += rest
    return [a for a in dict.fromkeys(authors) if a], out


def place(title, book, chapters, context):
    """(c1, v1, c2, v2) the heading names, or None. `context` is the chapter a verse range alone is
    in (the psalm being read), or None."""
    last = chapters.get(book, 150)
    m = PSALM.match(title) if book == 'Psalms' else None
    if m:
        c1, c2 = int(m[1]), int(m[2] or m[1])
        if m[3]:
            return (c1, 1, c1, 1)  # a note on the next psalm's superscript
        return (c1, 1, c2, 999) if 1 <= c1 <= c2 <= last else None
    m = LAMENT.match(title) if book == 'Lamentations' else None
    if m:
        return (int(m[1]), 1, int(m[1]), 999)
    m = CV.search(title)
    if m:
        c1, v1 = int(m[1]), int(m[2])
        c2 = int(m[3]) if m[3] else c1
        v2 = int(m[4]) if m[4] else v1
        if last == 1:  # "1:1–25" in a one-chapter book
            c1 = c2 = 1
        return (c1, v1, c2, v2) if 1 <= c1 <= c2 <= last and (c2 > c1 or v2 >= v1) else None
    m = VV.search(title)
    if m:
        v1 = int(m[1])
        v2 = int(m[2]) if m[2] else v1
        if v2 < v1:
            return None
        if last == 1:
            return (1, v1, 1, v2)
        if context:
            return (context, v1, context, v2)
        # A chapter range in a book of chapters ("Ezekiel 1–3"): rare, kept whole.
        return (v1, 1, v2, 999) if 1 <= v1 <= v2 <= last else None
    return None


def read_book(pages, book, chapters):
    """(rows, introduction, authors) for one book from its page(s)."""
    rows, front, back, authors = [], [], [], []
    for page in pages:
        names, found = sections(page)
        authors += [n for n in names if n not in authors]
        placed, context = [], None
        for title, body in found:
            where = place(title, book, chapters, context)
            if where and book == 'Psalms' and PSALM.match(title) and not where[1] == where[3] == 1:
                context = where[0]
            elif where and where[0] == where[2]:
                context = where[0] if book == 'Psalms' else context
            placed.append(where)
        marks = [i for i, w in enumerate(placed) if w]
        first, final = (marks[0], marks[-1]) if marks else (len(found), len(found))
        while 0 < first < len(found) and not found[first - 1][1]:
            first -= 1  # a part's heading just before the first comment ("Preparation") opens it
        current, carried, appendix = None, [], False
        for i, ((title, body), where) in enumerate(zip(found, placed)):
            heads = carried + ([title] if title else [])
            if i < first:
                front.append('\n\n'.join(heads + body))
                continue
            appendix = appendix or bool(not where and APPENDIX.match(title))
            if appendix or (i > final and BACK.match(title)):
                back.append('\n\n'.join(heads + body))
                carried = []
                continue
            current = where or current
            if not body and i < len(found) - 1:
                carried = heads  # a part's heading ("Word and Deed") opens the section after it
                continue
            carried = []
            for c1, v1, c2, v2, words in pieces(heads, body, current):
                for c in range(c1, min(c2, c1 + MOST_CHAPTERS - 1) + 1):
                    rows.append((SOURCE, book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, words))
    byline = [f'A Commentary By {" and ".join(authors)}'] if authors else []
    return rows, '\n\n'.join(byline + front + back), authors


def pieces(heads, body, where):
    """A section as comments: its heading and opening paragraphs on its passage, and from each
    paragraph that opens with verses inside it ("1:6–8 Before Moses's address…") a comment on those
    verses, the section's words cut there and nowhere changed."""
    c1, v1, c2, v2 = where
    out, words = [], list(heads)
    at = where
    for p in body:
        m = LEAD.match(p)
        if m:
            a, b = int(m[1]), int(m[2])
            c = int(m[3]) if m[3] else a
            d = int(m[4]) if m[4] else b
            inside = (c1, v1) <= (a, b) and (c, d) <= (c2, v2) and (c, d) >= (a, b)
            if inside and (a, b, c, d) != (c1, v1, c2, v2):
                if len(words) > len(heads) or (words and at != where):
                    out.append((*at, '\n\n'.join(words)))
                    words = []
                at = (a, b, c, d)
        words.append(p)
    if words:
        out.append((*at, '\n\n'.join(words)))
    return out


def commentary(folder):
    """(rows, {book: introduction}, {book: authors}), or None when no page is downloaded."""
    root = Path(folder) / FOLDER
    if not root.exists():
        return None
    chapters = chapters_of(folder)
    rows, intros, authors = [], {}, {}
    by_book = {}
    for slug, book in SLUGS:
        path = root / f'{slug}.html'
        if path.exists():
            by_book.setdefault(book, []).append(path.read_text(encoding='utf-8', errors='replace'))
    for book, pages in by_book.items():
        found, intro, names = read_book(pages, book, chapters)
        rows += found
        if intro:
            intros[book] = intro
        authors[book] = names
    return (rows, intros, authors) if rows else None


def load(db, folder, log, order=200, group=('Whole Bible', 1)):
    """The commentary in the library (server.library.load calls it): its comments, each book's
    introduction, its place in the commentaries' groups."""
    found = commentary(Path(folder))
    if not found:
        return 0
    rows, intros, authors = found
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    db.executemany('INSERT INTO intros VALUES(?,?,?)', [(SOURCE, b, t) for b, t in intros.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'commentary', NAME, SHORT, LICENCE, len(rows), order))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, *group))
    log(f'{NAME}: {len(rows):,} comments, {len(intros)} book introductions')
    return 1


def fetch(folder, log=print):
    """The pages not yet downloaded, one at a time with a pause."""
    from server import opendata
    for name, url in DOWNLOADS.items():
        target = Path(folder) / name
        if target.exists():
            continue
        opendata.save(target, opendata.get(url))
        log(f'{name}')
        time.sleep(PAUSE)
