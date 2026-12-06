#!/usr/bin/env python3
"""Reads The MacArthur Study Bible, ESV (Crossway's ePub edition, as the calibre PDF in the author's
Downloads) into the parts the library shows, each where the app already shows its kind:

- John MacArthur's study notes, on the verses each "NOTE ON" heading names, their bold headwords
  kept (a commentary, beside the text and in the Commentary tab);
- his introduction to each book, with its outline (the book introductions);
- the ESV text, with its section headings, psalm titles and footnotes (a translation to read beside
  NASB95, never in place of it);
- the articles (Introduction to the Bible, How We Got the Bible, the harmonies, the Overview of
  Theology…) and the charts, as text (the Dictionary tab, on the verses they cite);
- the Index to Key Bible Doctrines (topics, as Nave's are);
- the maps and image charts, on the chapters the notes place them at (pictures).

    # 1. Read the e-book (needs PyMuPDF; any Python that has it, e.g. a project venv):
    python scripts/macarthur_ebook.py extract ~/Downloads/"MacArthur Study Bible ESV.pdf"
    # 2. Build the library with it (server.macarthur loads what step 1 wrote):
    python3 -m server.library "$HOME/Downloads/Words of Life data"

Step 1 writes `macarthur.json` and `pictures/*.jpg` to `~/Downloads/Words of Life data/MacArthur/`.
The text is Crossway's and Thomas Nelson's, all rights reserved, so it stays outside Git and is never
exported: it is for the author's own study, like the NASB95 e-book (scripts/nasb95_ebook.py).

The e-book's layout is regular, and everything here is read from it: verse numbers are small bold
figures, chapter numbers large bold ones after the book's name in small capitals, section headings
large bold lines; a note opens "GENESIS—NOTE ON 1:1–2:3" with its headwords in bold; charts are
bordered tables (PyMuPDF's table finder reads their rows); each map is printed twice, once where the
notes discuss it and once at the back with its title.
"""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

OUT = Path.home() / 'Downloads/Words of Life data/MacArthur'
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}
# The articles, by their title in the e-book's contents; the rest of the front matter (the
# e-book's own how-to pages, the indexes, the print edition's features, a page for notes) is left out.
ARTICLES = ['Introduction to the Bible', 'How We Got the Bible', 'How to Study the Bible',
            'Preface to the English Standard Version', 'Introduction to the Pentateuch',
            'A Harmony of the Books of Samuel, Kings and Chronicles', 'Introduction to the Prophets',
            'The Intertestamental Period', 'Introduction to the Gospels', 'New Testament Chronology',
            'A Harmony of the Gospels', 'Overview of Theology', 'Tables of Weights and Measures and Monetary Units']
DOCTRINES_INDEX = 'Index to Key Bible Doctrines'
CHART_INDEX = 'Forewords and Indices'
# "GENESIS—NOTE ON 1:1–2:3", "PSALMS—NOTE ON 3:Title", "JUDE—NOTE ON 5–7", "GENESIS—NOTE ON 18:10, 14",
# "2 CHRONICLES—NOTE ON 24:17–18a": the place a note's heading names (letters mark half verses).
NOTE_REF = re.compile(r'^\s*(?:(\d+):)?(\d+|Title)[a-c]?(?:\s*[–-]\s*(?:(\d+):)?(\d+)[a-c]?)?'
                      r'((?:\s*,\s*\d+[a-c]?(?:\s*[–-]\s*\d+[a-c]?)?)*)')
OUTLINE_ITEM = re.compile(r'^(?:[IVXL]+|[A-Z]|\d{1,2}|[a-z])\.\s')
MARKS = re.compile(r'[†‡]')
FOOTNOTE_MARK = re.compile(r'\s*\[\d+\]')


class Span:
    __slots__ = ('text', 'size', 'bold', 'italic', 'x0', 'x1', 'y0', 'y1')

    def __init__(self, s):
        self.text = s['text']
        self.size = round(s['size'], 1)
        self.bold = 'Bold' in s['font']
        self.italic = 'Ital' in s['font']
        self.x0, self.y0, self.x1, self.y1 = s['bbox']

    def blank(self):
        return not self.text.strip()

    def body(self):
        return abs(self.size - 14.4) < 0.2

    def __repr__(self):
        return f'Span({self.text!r}, {self.size}, bold={self.bold})'


class Line:
    """A line of a page: its spans, where it starts, and the distance from the line before it on
    the page (None for a page's first line)."""
    __slots__ = ('page', 'x0', 'y0', 'y1', 'spans', 'gap')

    def __init__(self, page, line, gap):
        self.page = page
        self.x0, self.y0, _, self.y1 = line['bbox']
        self.spans = [Span(s) for s in line['spans']]
        self.gap = gap

    def text(self):
        return ''.join(s.text for s in self.spans)

    def first(self):
        return next((s for s in self.spans if not s.blank()), self.spans[0])


def page_items(doc, number, tables=False):
    """A page's lines (and images, and with `tables` its bordered tables, read as rows) in reading
    order: ('line', Line), ('image', (xref, y)), ('table', (rows, y))."""
    page = doc[number]
    found = []
    boxes = []
    if tables:
        for t in page.find_tables().tables:
            if t.col_count < 2:
                continue  # a box of prose (The Flood Chronology) reads as prose
            boxes.append(t.bbox)
            found.append((t.bbox[1], 'table', (t.extract(), t.bbox[1])))
    images = {}
    for info in page.get_image_info(xrefs=True):
        images.setdefault(round(info['bbox'][1]), info['xref'])
    previous = None
    for block in page.get_text('dict')['blocks']:
        if block.get('type') == 1:
            y = block['bbox'][1]
            found.append((y, 'image', (images.get(round(y)), y)))
            continue
        for line in block.get('lines', []):
            x0, y0, x1, y1 = line['bbox']
            if any(b[0] - 1 <= (x0 + x1) / 2 <= b[2] + 1 and b[1] - 1 <= (y0 + y1) / 2 <= b[3] + 1 for b in boxes):
                continue
            gap = None if previous is None else y0 - previous
            previous = y0
            found.append((y0, 'line', Line(number, line, gap)))
    # Blocks come in reading order already; a table is placed among them by where it starts.
    lines = [f for f in found if f[1] != 'table']
    for table in [f for f in found if f[1] == 'table']:
        at = next((i for i, f in enumerate(lines) if f[0] > table[0]), len(lines))
        lines.insert(at, table)
    return [(kind, item) for _, kind, item in lines]


def clean(text):
    text = MARKS.sub('', text)
    text = re.sub(r'[ \t ]+', ' ', text)
    # (A space before a full stop stays: the notes write an ellipsis ". . .".)
    return re.sub(r' +([,;:!?’”)\]])', r'\1', text).strip()


def join(parts):
    """Lines of one paragraph as one: a space between them, none after a dash (the e-book breaks
    lines after hyphens and dashes, never inside a word)."""
    out = ''
    for part in parts:
        if not part:
            continue
        if out and not out.endswith((' ', '-', '—', '–', '/')) and not part.startswith(' '):
            out += ' '
        out += part
    return out


# ---------------------------------------------------------------- prose (introductions, articles)


def is_heading(line):
    s = line.first()
    return s.bold and s.size >= 16 and all(x.bold or x.blank() for x in line.spans)


LIST_ITEM = re.compile(r'^(?:\d+|[A-Z])\.\s')


def table_text(rows, title=''):
    """A bordered table's rows as text. A cell spanning the box (a title, a section, a paragraph)
    is a line of its own, and the title row repeating `title` is left out. A table of side-by-side
    lists (each column numbered, "Law / 1. Genesis / 2. Exodus…") is read a column at a time;
    otherwise a table of three or more columns gives each row's first cell, then each other cell
    under its column's heading, and a table of two "left — right"."""
    rows = [[' '.join((c or '').replace('—\n', '—').split()) for c in row] for row in rows]
    rows = [r for r in rows if any(r)]
    if rows and sum(1 for c in rows[0] if c) == 1 and rows[0][0].lower() == title.lower():
        rows = rows[1:]
    out, header = [], None
    width = max((sum(1 for c in r if c) for r in rows), default=0)
    grid = [r for r in rows if sum(1 for c in r if c) > 1]
    if len(grid) > 2 and width >= 2:
        n = max(len(r) for r in rows)
        columns = list(zip(*[r + [''] * (n - len(r)) for r in rows[rows.index(grid[0]) + 1:]]))
        numbered = [sum(1 for c in col if LIST_ITEM.match(c)) > len([c for c in col if c]) / 2 for col in columns]
        if sum(numbered) >= 2:
            lead = [r[0] for r in rows[:rows.index(grid[0])] if sum(1 for c in r if c) == 1]
            return '\n\n'.join(lead + ['\n'.join([h] + [c for c in col if c])
                                         for h, col in zip(grid[0], columns) if h or any(col)])
    for row in rows:
        cells = [c for c in row if c]
        if len(cells) == 1:
            out.append(cells[0])
            continue
        if width >= 3 and header is None:
            header = row
            continue
        if header is not None:
            lines = [row[0] or '—'] + [f'{h}: {c}' if h else c for h, c in zip(header[1:], row[1:]) if c]
            out.append('\n'.join(lines))
        else:
            out.append(' — '.join(cells))
    return '\n\n'.join(out)


def prose(items, title='', skip_first_heading=True):
    """Paragraphs of an introduction or article: headings, outlines (an item to a line), tables
    (as `table_text`), and running text joined across lines and pages."""
    paragraphs, current, kind = [], [], None

    def end():
        nonlocal current, kind
        text = clean(join(current))
        if text:
            if kind == 'item' and paragraphs and paragraphs[-1][0] == 'item':
                paragraphs[-1] = ('item', paragraphs[-1][1] + '\n' + text)
            else:
                paragraphs.append((kind or 'text', text))
        current, kind = [], None

    in_outline = False
    for what, item in items:
        if what == 'table':
            end()
            if paragraphs and paragraphs[-1][0] == 'rows' and len(item[0][0]) == len(paragraphs[-1][1][0]):
                paragraphs[-1][1].extend(item[0])  # the same table, over a page break
            else:
                paragraphs.append(('rows', list(item[0])))
            continue
        if what != 'line':
            continue
        line = item
        text = line.text()
        if not text.strip():
            continue
        if is_heading(line):
            if kind == 'heading' and (line.gap or 99) < 1.6 * line.first().size:
                current.append(text)  # a heading's second line
                continue
            end()
            kind = 'heading'
            current.append(text)
            in_outline = text.strip() == 'Outline'
            continue
        if kind == 'heading':
            end()
        starts_item = in_outline and OUTLINE_ITEM.match(text.strip())
        size = line.first().size
        # Lines of a paragraph are 1.15 times the type size apart; paragraphs and list items further.
        new = (line.gap is not None and line.gap > (17.5 if size >= 14 else 1.3 * size)) or starts_item \
            or (line.gap is None and re.match(r'^\d{1,2}\.\s', text.strip()))  # a numbered item opening a page
        if new and current:
            end()
        if starts_item:
            kind = 'item'
        current.append(text)
    end()
    if skip_first_heading and paragraphs and paragraphs[0][0] == 'heading' and paragraphs[0][1] == title:
        paragraphs = paragraphs[1:]
    out = []
    for i, (kind, text) in enumerate(paragraphs):
        if kind == 'rows':
            above = paragraphs[i - 1][1] if i and paragraphs[i - 1][0] == 'heading' else title
            text = table_text(text, above)
        if text:
            out.append(text)
    return '\n\n'.join(out)


# ---------------------------------------------------------------- the Bible text


def heading_kind(line, book):
    """What a line of the text is when it isn't Scripture: a section heading ('section'), a book of
    the Psalter ('book', "Book One"), a speaker in the Song or a stanza of Psalm 119 ('label', a bold
    line flush left: "She", "Aleph"), a psalm's title ('title', italic, flush left); else None."""
    spans = [s for s in line.spans if not s.blank() and not FOOTNOTE_MARK.fullmatch(' ' + s.text.strip())]
    if not spans:
        return None
    if all(abs(s.size - 16.6) < 0.2 for s in spans):
        return 'section' if spans[0].bold else 'book'
    if line.x0 > 73:
        return None
    if all(s.bold and s.body() for s in spans):
        return 'label'
    if book == 'Psalms' and all(s.italic for s in spans):
        return 'title'
    return None


def read_text(lines, book):
    """{(chapter, verse): [text, heading]} from a book's text pages, and where each verse starts
    ({(page, y): (chapter, verse)}). Headings (with a psalm's title, a speaker, a stanza) go with
    the verse after them, a line each."""
    verses, starts = {}, {}
    chapter, verse = (1, 1) if book in ONE_CHAPTER else (None, None)
    heading, kinds, last_kind, pending_chapter = [], [], None, False

    def begin(c, v, line, span):
        nonlocal chapter, verse, heading, kinds, last_kind
        chapter, verse = c, v
        entry = verses.setdefault((c, v), ['', None])
        if heading:
            entry[1] = '\n'.join(heading)
            heading, kinds, last_kind = [], [], None
        starts[(line.page, span.y0)] = (c, v)

    for line in lines:
        if line.first().size >= 20:
            continue  # the book's title
        kind = heading_kind(line, book)
        if kind:
            text = clean(FOOTNOTE_MARK.sub('', line.text()))
            # A heading or title running onto a second line continues it.
            if heading and kind == last_kind and kind in ('section', 'title') and line.gap is not None and line.gap < 22:
                heading[-1] = join([heading[-1], text])
            else:
                heading.append(text)
                kinds.append(kind)
            last_kind = kind
            continue
        last_kind = None
        spans = line.spans
        for i, s in enumerate(spans):
            t = s.text
            if s.bold and abs(s.size - 16.6) < 0.2 and t.strip().isdigit() and pending_chapter:
                begin(int(t), 1, line, s)
                pending_chapter = False
                continue
            if abs(s.size - 10.8) < 0.2 and not s.bold and t.strip():
                # The book's name in small capitals before a chapter's number ("1 Chronicles" isn't).
                after = next((x for x in spans[i + 1:] if not x.blank()), None)
                if after is not None and after.bold and abs(after.size - 16.6) < 0.2 and after.text.strip().isdigit():
                    pending_chapter = True
                    continue
            if s.bold and abs(s.size - 8.6) < 0.2 and t.strip().isdigit():
                begin(chapter, int(t), line, s)
                continue
            if chapter is None or verse is None:
                continue
            entry = verses.setdefault((chapter, verse), ['', None])
            while kinds and kinds[-1] == 'label' and entry[0].strip():
                # A speaker taking over in the middle of a verse (Song 1:4) heads no verse.
                heading.pop()
                kinds.pop()
            if i == 0 and entry[0] and not entry[0].endswith((' ', '-', '—', '–')):
                entry[0] += ' '
            entry[0] += t
    out = {}
    for key, (text, head) in verses.items():
        text = clean(FOOTNOTE_MARK.sub('', text))
        if text:
            out[key] = [text, head]
    return out, starts


def read_footnotes(lines, book):
    """{(chapter, verse): [footnote, …]} from "Footnotes for Genesis, Chapter 1" and its "[1] 1:6 Or…"
    (two footnotes can share a line)."""
    chapters, chapter = [], 1
    for line in lines:
        text = line.text().strip()
        if not text:
            continue
        m = re.match(r'^Footnotes for .*?(?:, Chapter (\d+))?$', text)
        if m and (is_heading(line) or line.first().bold):
            chapter = int(m[1]) if m[1] else 1
            chapters.append([chapter, []])
            continue
        if not chapters:
            chapters.append([chapter, []])
        chapters[-1][1].append(text)
    out = {}
    for chapter, texts in chapters:
        for note in re.split(r'(?:^|\s)\[\d+\]\s*', join(texts)):
            note = clean(note)
            m = re.match(r'^(?:(\d+):)?(\d+)(?:[–-]\d+)?\s+(.*)$', note, re.S)
            if not m:
                continue
            c, v = (int(m[1]), int(m[2])) if m[1] else (1 if book in ONE_CHAPTER else chapter, int(m[2]))
            out.setdefault((c, v), []).append(m[3].strip())
    return out


# ---------------------------------------------------------------- the study notes


def note_places(ref, book):
    """The verses a note heading names, as (c1, v1, c2, v2) runs; verse 0 is a psalm's title."""
    m = NOTE_REF.match(ref)
    if not m or not m.group(0).strip():
        return [], ref
    c1, v1, c2, v2, more = m.group(1), m.group(2), m.group(3), m.group(4), m.group(5)
    rest = ref[m.end():]
    if book in ONE_CHAPTER:
        c1 = c1 or '1'
        if c1 != '1' and not m.group(1):
            c1 = '1'
    if c1 is None:
        # "5–7" in a one-chapter book is verses; elsewhere "1–2" names chapters (rare), read as verses of none.
        return [], ref
    c1 = int(c1)
    v1 = 0 if v1 == 'Title' else int(v1)
    if v2 is not None:
        c2 = int(c2) if c2 else c1
        v2 = int(v2)
    else:
        c2, v2 = c1, v1
    places = [(c1, v1, c2, v2)]
    for a, b in re.findall(r'(\d+)[a-c]?(?:\s*[–-]\s*(\d+))?', more or ''):
        places.append((c1, int(a), c1, int(b or a)))
    # "1 KINGS—NOTE ON 12:1–2 Kings 17:41": a section running on into the next book, shown from where it starts.
    onward = re.match(r'\s*(?:Samuel|Kings|Chronicles)\s+\d+:\d+[a-c]?', rest)
    if onward and v2 is not None and c2 == c1:
        places, rest = [(c1, v1, c1, 999)], rest[onward.end():]
    return places, rest


def read_notes(items, book):
    """Each note: (places, text). Its text is paragraphs: what it says before any headword, then
    each headword on a line of its own (the app shows it bold) followed by what it says about it."""
    notes, note = [], None
    paragraphs, head, body, in_head = [], [], [], False
    images = []  # (xref, chapter of the note it stands before or after)

    def close_paragraph():
        nonlocal head, body
        h, b = clean(join(head)), clean(join(body))
        if h and b[:1] in ('.', ',', ';', ':', '?', '!'):
            h, b = h + b[0], b[1:].strip()
        if h or b:
            paragraphs.append((h, b))
        head, body = [], []

    def finish():
        nonlocal note, paragraphs
        if note is None:
            return
        close_paragraph()
        places, title = note
        parts = []
        for i, (h, b) in enumerate(paragraphs):
            if title and i == 0:
                h = ('Title. ' + h).strip() if h else 'Title.'
            parts.append(f'{h}\n{b}' if h and b else h or b)
        text = '\n\n'.join(p for p in parts if p)
        if text and places:
            notes.append((places, text))
        note, paragraphs = None, []

    def add(target, text, i):
        # A span continues its line; a line's first span starts a new one (join() spaces them).
        if i == 0 or not target:
            target.append(text)
        else:
            target[-1] += text

    pending_ref = False
    for what, item in items:
        if what == 'image':
            images.append((item[0], len(notes)))
            continue
        if what != 'line':
            continue
        line = item
        if line.first().size >= 20:
            continue  # "Study Notes"
        if not any(x.body() and not x.blank() for x in line.spans) and 'NOTE ON' not in line.text():
            continue  # a map's title and caption, printed small beside its picture (the picture has them)
        for i, s in enumerate(line.spans):
            t = s.text
            if s.bold and abs(s.size - 10.8) < 0.2 and 'NOTE ON' in t:
                finish()
                note, pending_ref, in_head = ([], False), True, False
                continue
            if note is None:
                continue
            if pending_ref:
                if s.blank():
                    continue
                places, rest = note_places(t, book)
                note = (places, any(p[1] == 0 for p in places))
                pending_ref = False
                if not rest.strip():
                    continue
                t = rest
                if not s.bold:
                    add(body, t, 1 if body else 0)
                    in_head = False
                    continue
            if s.bold and s.body() and t.strip():
                said = clean(join(body))
                if not in_head and said and not said.endswith(('.', '?', '!', '”', '’', ')', ':', ';')):
                    add(body, t, i)  # mid-sentence ("A in Dan. 5:25 is the plural of B")
                    continue
                if not in_head:
                    close_paragraph()
                    in_head = True
                add(head, t, i)
                continue
            if in_head and s.blank():
                add(head, t, i)
                continue
            in_head = False
            if i == 0 and body and line.gap is not None and line.gap > 17.5:
                close_paragraph()
            add(body, t, i)
    finish()
    # The chapter each image stands with: the note after it, else the one before.
    placed = []
    for xref, at in images:
        near = notes[at] if at < len(notes) else (notes[-1] if notes else None)
        if near:
            placed.append((xref, near[0][0][0]))
    return notes, placed


# ---------------------------------------------------------------- the whole e-book


def toc_ranges(doc):
    """(title, first page, page after the last) for each of the contents' entries, 0-based."""
    toc = [(t, p - 1) for level, t, p in doc.get_toc() if level == 1]
    return [(t, p, toc[i + 1][1] if i + 1 < len(toc) else doc.page_count) for i, (t, p) in enumerate(toc)]


def lines_of(doc, first, last, tables=False):
    for number in range(first, last):
        yield from page_items(doc, number, tables)


def split_book(doc, first, last, book):
    """A book's pages as its introduction, text, footnotes and notes (each a list of items)."""
    parts = {'toc': [], 'intro': [], 'text': [], 'footnotes': [], 'notes': []}
    part = 'toc'
    for what, item in lines_of(doc, first, last):
        if what == 'line':
            s = item.first()
            text = item.text().strip()
            if s.bold and s.size >= 28 and text.startswith('Introduction to'):
                part = 'intro'
                continue
            if s.bold and s.size >= 28 and text == 'Footnotes':
                part = 'footnotes'
                continue
            if s.bold and s.size >= 28 and text == 'Study Notes':
                part = 'notes'
                continue
            if part in ('toc', 'intro') and s.bold and 20 <= s.size < 28 and \
                    re.sub(r'\W', '', re.sub(r'^The ', '', text).lower()) == re.sub(r'\W', '', book.lower()):
                # The line over the title ("THE LETTER OF", "THE GOSPEL ACCORDING TO") isn't the introduction's.
                while parts['intro'] and parts['intro'][-1][0] == 'line' and parts['intro'][-1][1].text().strip().isupper():
                    parts['intro'].pop()
                part = 'text'
                continue
        parts[part].append((what, item))
    return parts


def chart_index(doc, first, last):
    """The Index of Charts and Maps: [(group, title, map?, page, y)]; group is a book or a section."""
    out, group = [], None
    for number in range(first, last):
        page = doc[number]
        links = [(l['from'], l) for l in page.get_links() if l.get('kind') == 1]
        for what, line in page_items(doc, number):
            if what != 'line':
                continue
            text = line.text().strip()
            if not text or line.first().size > 15:
                if 'Alphabetical' in text:
                    return out
                continue
            if line.x0 < 130:
                group = text
                continue
            mid = ((line.x0 + 100), (line.y0 + line.y1) / 2)
            link = next((l for r, l in links if r.y0 - 1 <= mid[1] <= r.y1 + 1), None)
            if link is None:
                continue
            title = re.sub(r'\s*\(M\)$', '', text)
            out.append((group, title, text.endswith('(M)'), link['page'], link['to'].y if link.get('to') else 0))
    return out


def extract(args):
    import fitz  # PyMuPDF
    pdf = Path(args.ebook).expanduser()
    doc = fitz.open(pdf)
    out = Path(args.out).expanduser()
    (out / 'pictures').mkdir(parents=True, exist_ok=True)
    ranges = toc_ranges(doc)
    by_title = {t: (a, b) for t, a, b in ranges}
    result = {'edition': {'title': doc.metadata.get('title', ''), 'file': pdf.name,
                          'sha256': hashlib.sha256(pdf.read_bytes()).hexdigest()},
              'books': [], 'articles': [], 'doctrines': [], 'pictures': []}
    placed_images = {}  # image digest -> (book, chapter)
    xref_digest = {}

    def digest(xref):
        if xref not in xref_digest:
            xref_digest[xref] = hashlib.sha256(doc.extract_image(xref)['image']).hexdigest()
        return xref_digest[xref]

    totals = {'verses': 0, 'notes': 0, 'footnotes': 0}
    for book in BOOKS:
        first, last = by_title[book]
        parts = split_book(doc, first, last, book)
        intro = prose(parts['intro'], f'Introduction to {book}')
        verses, _ = read_text([i for w, i in parts['text'] if w == 'line'], book)
        footnotes = read_footnotes([i for w, i in parts['footnotes'] if w == 'line'], book)
        notes, images = read_notes(parts['notes'], book)
        for what, item in parts['intro']:
            if what == 'image' and item[0]:
                placed_images.setdefault(digest(item[0]), (book, None))  # a map in the introduction
        for xref, chapter in images:
            if xref:
                placed_images.setdefault(digest(xref), (book, chapter))
        rows = [[c, v, text, head, footnotes.get((c, v), [])] for (c, v), (text, head) in sorted(verses.items())]
        stray = sorted(set(footnotes) - set(verses))
        result['books'].append({'book': book, 'intro': intro, 'verses': rows,
                                'notes': [[places, text] for places, text in notes],
                                'stray_footnotes': [list(k) for k in stray]})
        totals['verses'] += len(rows)
        totals['notes'] += len(notes)
        totals['footnotes'] += sum(len(f) for f in footnotes.values())
        print(f'{book}: {len(rows):,} verses, {len(notes):,} notes, {sum(len(f) for f in footnotes.values())} footnotes'
              + (f', {len(stray)} footnotes on verses not found' if stray else ''), flush=True)

    # The articles, each with its tables as text and its pictures.
    end_section = by_title['Tables of Weights and Measures and Monetary Units']
    index = chart_index(doc, *by_title[CHART_INDEX])
    charts_from = min((p for group, _, _, p, _ in index if p >= end_section[0] and group != 'Appendix'),
                      default=end_section[1])
    article_images = []
    for title in ARTICLES:
        first, last = by_title[title]
        if title == 'Tables of Weights and Measures and Monetary Units':
            last = charts_from + 1
        items = list(lines_of(doc, first, last, tables=True))
        if title == 'Tables of Weights and Measures and Monetary Units':
            # Up to the first chart's title on the page the charts start.
            cut = next((i for i, (w, it) in enumerate(items) if w == 'line' and it.page == charts_from
                        and is_heading(it) and it.text().strip() not in {'Monies', 'Weights', 'Measures of Length',
                                                                           'Dry Measures', 'Liquid Measure'}), len(items))
            items = items[:cut]
        text = prose(items, title)
        result['articles'].append({'title': title, 'group': 'articles', 'book': None, 'text': text})
        above = title
        for what, item in items:
            if what == 'line' and is_heading(item) and item.first().size < 28:
                above = clean(item.text())
            if what == 'image' and item[0]:
                article_images.append((item[0], above if above != title else title))
        print(f'Article: {title} ({len(text):,} characters)', flush=True)

    # The charts and maps at the back, each from its title to the next.
    titles = {t: (g, m) for g, t, m, p, _ in index if p >= charts_from}
    items = list(lines_of(doc, charts_from, end_section[1], tables=True))
    sections, current = [], None
    for what, item in items:
        if what == 'line' and is_heading(item) and item.x0 < 75:
            name = clean(item.text())
            if current and current['title'] and not current['items'] and current['title'] + ' ' + name in titles:
                current['title'] += ' ' + name
                continue
            if name in {'Monies', 'Weights', 'Measures of Length', 'Dry Measures', 'Liquid Measure'}:
                current = None
                continue
            current = {'title': name, 'items': []}
            sections.append(current)
            continue
        if current is not None:
            current['items'].append((what, item))
    bare = lambda title: re.sub(r'\s*\([^)]*\)\s*$', '', title).strip().lower()
    by_bare = {bare(t): v for t, v in titles.items()}
    for section in sections:
        group, is_map = titles.get(section['title']) or by_bare.get(bare(section['title']), (None, False))
        book = group if group in BOOKS else None
        pictures = [it[0] for w, it in section['items'] if w == 'image' and it[0]]
        caption = prose([(w, it) for w, it in section['items'] if w != 'image'], section['title'])
        if pictures:
            for n, xref in enumerate(pictures):
                key = digest(xref)
                data = doc.extract_image(xref)
                name = f'pictures/{key[:16]}.{data["ext"]}'
                (out / name).write_bytes(data['image'])
                place = placed_images.get(key)
                result['pictures'].append({'title': section['title'], 'caption': caption, 'map': is_map, 'file': name,
                                           'book': (place or (book, None))[0], 'chapter': place[1] if place else None,
                                           'group': group})
        elif caption:
            result['articles'].append({'title': section['title'], 'group': 'charts', 'book': book, 'text': caption})
    named = {}
    for xref, title in article_images:
        named[title] = named.get(title, 0) + 1
        if named[title] > 1:
            title = f'{title} ({named[title]})'
        key = digest(xref)
        if any(p['file'].startswith(f'pictures/{key[:16]}') for p in result['pictures']):
            continue
        data = doc.extract_image(xref)
        name = f'pictures/{key[:16]}.{data["ext"]}'
        (out / name).write_bytes(data['image'])
        result['pictures'].append({'title': title, 'caption': '', 'map': False, 'file': name, 'book': None,
                                   'chapter': None, 'group': None})
    print(f'{sum(1 for a in result["articles"] if a["group"] == "charts")} charts as text, '
          f'{len(result["pictures"])} pictures', flush=True)

    # The Key Bible Doctrines: each doctrine's lines ("A statement. 2 Tim. 3:16."), a
    # line under another indented one level.
    first, last = by_title['The Holy Scriptures'][0], by_title['Tables of Weights and Measures and Monetary Units'][0]
    group = None
    doctrine = None
    base = None
    for what, line in lines_of(doc, first, last):
        if what != 'line':
            continue
        text = clean(line.text())
        if not text:
            continue
        s = line.first()
        if s.bold and s.size >= 20:
            group = text
            doctrine = {'name': text, 'group': group, 'lines': []}
            result['doctrines'].append(doctrine)
            base = None
            continue
        if s.bold and s.size >= 16:
            doctrine = {'name': text, 'group': group, 'lines': []}
            result['doctrines'].append(doctrine)
            base = None
            continue
        if doctrine is None:
            continue
        base = line.x0 if base is None else min(base, line.x0)
        level = 1 if line.x0 > base + 15 else 0
        lines = doctrine['lines']
        # A line that doesn't start an entry continues the one before (an entry ends with its references' full stop).
        if lines and line.gap is not None and line.gap < 17 and not lines[-1][1].endswith('.') and level == lines[-1][0]:
            lines[-1][1] = join([lines[-1][1], text])
        elif lines and line.gap is not None and line.gap < 17 and not lines[-1][1].endswith('.') and level and not lines[-1][0]:
            lines[-1][1] = join([lines[-1][1], text])
        else:
            lines.append([level, text])
    print(f'{len(result["doctrines"])} doctrines, {sum(len(d["lines"]) for d in result["doctrines"]):,} lines', flush=True)

    (out / 'macarthur.json').write_text(json.dumps(result, ensure_ascii=False), encoding='utf-8')
    print(f'{totals["verses"]:,} verses, {totals["notes"]:,} notes, {totals["footnotes"]:,} footnotes; '
          f'wrote {out / "macarthur.json"}')
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = parser.add_subparsers(dest='command', required=True)
    e = sub.add_parser('extract', help='read the e-book into macarthur.json and pictures/')
    e.add_argument('ebook', type=Path)
    e.add_argument('--out', type=Path, default=OUT)
    args = parser.parse_args(argv)
    return extract(args)


if __name__ == '__main__':
    sys.exit(main())
