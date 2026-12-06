#!/usr/bin/env python3
"""Reads The IVP Bible Background Commentary (Old Testament: Walton, Matthews and Chavalas, 2000;
New Testament: Craig S. Keener, second edition 2014), both PDFs in the author's Downloads, into the
parts the library shows, each as the book sets it:

- the notes, verse by verse under each section's heading ("18:1-11 The Betrayer Arrives"), with the
  section's own opening paragraphs, the Old Testament's bold lemmas ("13:21. charges for smithing."),
  and the books' italics, bold, small capitals (LXX, A.D.), transliterations and starred glossary
  terms, kept as styled spans (a commentary, beside the text and in the Commentary tab);
- the New Testament's introductions to its books, with their run-in headings (book introductions);
- the essays (How to Use This Commentary, the Gospels, the Letters, the Pentateuch, the Historical,
  Wisdom and Prophetic literature) and the Old Testament's boxed sidebars (Ancient Near Eastern
  Mythology and the Old Testament, The Date of the Exodus…), as articles on the passages they cover;
- both glossaries (the starred words open their entries);
- the maps and charts, drawn from the pages at three times their size (pictures).

    # 1. Read the books (needs PyMuPDF; any Python that has it, e.g. a project venv):
    python scripts/ivp_ebook.py extract ~/Downloads/"IVP Bible Background Commentary New Testament 2nd Edition.pdf" \\
        ~/Downloads/"IVP Bible Background Commentary Old Testament.pdf"
    # 2. Build the library with them (server.ivp loads what step 1 wrote):
    python3 -m server.library "$HOME/Downloads/Words of Life data"

Step 1 writes `ivp.json` and `pictures/*.png` to `~/Downloads/Words of Life data/IVP/`. The text is
InterVarsity Press's (all rights reserved), so it stays outside Git and is never exported: it's for
the author's own study, like the MacArthur Study Bible (scripts/macarthur_ebook.py).

How the books are set, which is all this reads (font, size and colour, never guessed wording):
the New Testament in Minion 8.5 (sections' headings bold 10 in rose, books' titles bold 18 in orange,
introductions full width at 10, tables in Univers condensed), the Old in Palatino 7.5 (sections'
headings bold 9–9.5, books' titles bold 12 letterspaced, sidebars full width at 7, transliterations in
SPAtlantis, whose accents are separate characters). Two columns; a running head on every page; a
line's first-line indent or a bold verse label starts a paragraph; a word broken at a line's end is
joined again as the book spells it elsewhere.
"""
import argparse
import collections
import json
import re
import sys
import unicodedata
from pathlib import Path

OUT = Path.home() / 'Downloads/Words of Life data/IVP'
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}
TITLES = {re.sub(r'\W', '', b).upper(): b for b in BOOKS} | {'SONGOFSONGS': 'Song of Solomon', 'PSALM': 'Psalms'}
OT, NT = BOOKS[:39], BOOKS[39:]

# Each volume as it's set. Pages are the PDF's (1-based); `offset` turns the book's printed numbers into them.
VOLUMES = {
    'nt': {
        'title': 'The IVP Bible Background Commentary: New Testament, Second Edition',
        'author': 'Craig S. Keener',
        'body': 8.5, 'head_y': 46, 'mid': 216, 'width': 432,
        'commentary': (46, 779),
        'glossary': (780, 790),
        'figures': list(range(792, 801)),
        # Map pages with no words to read their title from, or printed on their side.
        'figure_titles': {793: ('Paul’s First Missionary Journey', 90), 794: ('Paul’s Second Missionary Journey', 90),
                          795: ('Paul’s Third Missionary Journey', 90),
                          797: ('The New Testament World: A Chronology (continued)', 0)},
        'essays': [((15, 26), 'How to Use This Commentary', NT), ((27, 38), 'The Need for a Cultural-Historical Commentary', NT),
                   ((39, 45), 'Gospels', NT[:4]), ((420, 423), 'New Testament Letters', NT[5:])],
    },
    'ot': {
        'title': 'The IVP Bible Background Commentary: Old Testament',
        'author': 'John H. Walton, Victor H. Matthews and Mark W. Chavalas',
        'body': 7.5, 'head_y': 22, 'mid': 225, 'width': 450,
        'commentary': (28, 811),
        'glossary': (812, 816),
        'figures': [87, 224] + list(range(817, 830)),
        'figure_titles': {817: ('Major Tablets of Old Testament Significance', 0),
                          818: ('Major Inscriptions of Old Testament Significance', 0),
                          819: ('Legal Texts of the Ancient Near East', 0),
                          820: ('Ancient Near Eastern Literature Containing Parallels to the Old Testament', 90)},
        'essays': [((21, 27), 'Pentateuch: Introduction', OT[:5]), ((209, 212), 'Historical Literature: Introduction', OT[5:17]),
                   ((491, 494), 'Wisdom and Poetic Literature: Introduction', OT[17:22]),
                   ((581, 583), 'Prophetic Literature: Introduction', OT[22:])],
    },
}
# Where each map and chart belongs (its title as printed, then book and chapters), so it shows on
# the passages it draws; one with none here is shown on its volume's first book.
PLACES = {
    'Map of Jerusalem': [('Matthew', 21, 28), ('Mark', 11, 16), ('Luke', 19, 24), ('John', 2, 2), ('John', 5, 5),
                         ('John', 7, 12), ('John', 18, 20), ('Acts', 1, 7), ('Acts', 21, 23)],
    'Paul’s Missionary Journeys': [('Acts', 13, 28)],
    'Paul’s First Missionary Journey': [('Acts', 13, 14), ('Galatians', 1, 6)],
    'Paul’s Second Missionary Journey': [('Acts', 15, 18), ('Philippians', 1, 4), ('1 Thessalonians', 1, 5),
                                         ('2 Thessalonians', 1, 3), ('1 Corinthians', 1, 16)],
    'Paul’s Third Missionary Journey': [('Acts', 18, 21), ('2 Corinthians', 1, 13), ('Romans', 15, 16), ('Ephesians', 1, 6)],
    'Paul’s Journey to Rome': [('Acts', 27, 28), ('Philemon', 1, 1), ('Colossians', 1, 4)],
    'The New Testament World: A Chronology': [('Matthew', 1, 2), ('Luke', 1, 3), ('Acts', 1, 1)],
    'Jewish Eschatology / Christian Eschatology': [('Matthew', 24, 25), ('1 Corinthians', 15, 15), ('1 Thessalonians', 4, 5),
                                                   ('Revelation', 20, 22)],
    'A Chiasmus (Acts 2:22-36)': [('Acts', 2, 2)],
    'Major Figures in the Herodian Family': [('Matthew', 2, 2), ('Matthew', 14, 14), ('Mark', 6, 6), ('Luke', 1, 1), ('Luke', 3, 3),
                                             ('Luke', 13, 13), ('Luke', 23, 23), ('Acts', 12, 12), ('Acts', 24, 26)],
    'The Exodus': [('Exodus', 12, 19), ('Numbers', 33, 33)],
    'Jewish Eschatology': [('Matthew', 24, 25), ('1 Corinthians', 15, 15), ('1 Thessalonians', 4, 5), ('Revelation', 20, 22)],
    'Major Tablets of Old Testament Significance': [('Genesis', 1, 11)],
    'Major Inscriptions of Old Testament Significance': [('1 Kings', 1, 22), ('2 Kings', 1, 25)],
    'Legal Texts of the Ancient Near East': [('Exodus', 20, 23), ('Deuteronomy', 12, 26)],
    'Ancient Near Eastern Literature Containing Parallels to the Old Testament': [('Genesis', 1, 11), ('Job', 1, 1),
                                                                                 ('Proverbs', 1, 1)],
    'Comparative Ancient Near Eastern Chronology': [('1 Kings', 1, 1), ('2 Kings', 1, 1)],
    'The Ancient Near East': [('Genesis', 10, 12)],
    'Assyrian Empire': [('2 Kings', 15, 19), ('Isaiah', 36, 37), ('Jonah', 1, 1), ('Nahum', 1, 1)],
    'New Babylonian Empire': [('2 Kings', 24, 25), ('Jeremiah', 39, 52), ('Daniel', 1, 5), ('Habakkuk', 1, 1)],
    'Persian Empire': [('Ezra', 1, 10), ('Nehemiah', 1, 13), ('Esther', 1, 10), ('Daniel', 6, 6), ('Haggai', 1, 2)],
    'Roads of Palestine': [('Joshua', 1, 1), ('Judges', 1, 1), ('Ruth', 1, 1), ('1 Samuel', 1, 1)],
    'Rivers and Wadis of Palestine': [('Joshua', 3, 3), ('Judges', 4, 5), ('1 Samuel', 30, 30), ('2 Kings', 5, 5)],
    'Rivers and Wadis of Egypt and Sinai': [('Exodus', 13, 17), ('Numbers', 10, 14), ('Numbers', 20, 21)],
    'Map of Major Cities and Regions of Palestine': [('Joshua', 1, 24), ('Judges', 1, 1), ('1 Samuel', 1, 1)],
}

# SPAtlantis's accents are characters after their letter: "h@erem" is ḥerem, "s\\h[r" šḥr, ")Allah" ʾAllah.
ATLANTIS = {'@': '̣', '[': '̣', '6': '̮', '~': '̮', '\\': '̌', ']': '̌',
            '=': '̄', '^': '̂', ')': 'ʾ', '(': 'ʿ'}
# Small capitals the New Testament sets as lower case in Minion's small-cap figures ("5:1 lxx", "a.d. 70").
SMALL_CAPS = re.compile(r'(?<![\w.])(lxx|mt|a\.d\.|a\.m\.|p\.m\.|b\.c\.|c\.e\.|b\.c\.e\.|niv|kjv|nrsv|rsv|nasb|esv|nkjv|nlt|reb|neb|'
                        r'cev|nab|njb|jb|tev|gnb|ot|nt)(?![\w])')
# (The book now and then misprints the colon as a full stop: "27.1. Leviathan.")
LABEL = re.compile(r'^\s*(?:(\d+)(?::|\.(?=\d)))?(\d+)[a-c]?(?:\s*[-–—]\s*(?:(\d+):)?(\d+)[a-c]?)?((?:\s*,\s*(?:\d+:)?\d+[a-c]?(?:\s*[-–]\s*\d+[a-c]?)?)*)\.\s*')
RANGE = re.compile(r'^\s*(?:(\d+):)?(\d+)[a-c]?(?:\s*[-–—]\s*(?:(\d+):)?(\d+)[a-c]?)?\s*$')


class Span:
    __slots__ = ('text', 'font', 'size', 'color', 'x0', 'y0', 'x1', 'y1')

    def __init__(self, s):
        self.text = s['text']
        self.font = s['font']
        self.size = round(s['size'], 1)
        self.color = s['color']
        self.x0, self.y0, self.x1, self.y1 = s['bbox']

    @property
    def bold(self):
        return any(w in self.font for w in ('Bold', 'Semibold', 'Medium'))

    @property
    def italic(self):
        return any(w in self.font for w in ('It', 'Obl'))


class Line:
    def __init__(self, spans, page):
        self.spans = spans
        self.page = page
        self.x0 = min(s.x0 for s in spans)
        self.x1 = max(s.x1 for s in spans)
        self.y0 = min(s.y0 for s in spans)
        self.y1 = max(s.y1 for s in spans)

    @property
    def text(self):
        return ''.join(s.text for s in self.spans)

    def first(self):
        return next((s for s in self.spans if s.text.strip()), self.spans[0])


# ---------------------------------------------------------------- reading the pages


def page_lines(page, vol, fitz):
    """The page's lines, without its running head, page number, printer's marks or hidden text."""
    out = []
    flags = fitz.TEXTFLAGS_DICT & ~fitz.TEXT_PRESERVE_LIGATURES
    for b in page.get_text('dict', flags=flags)['blocks']:
        for l in b.get('lines', []):
            spans = [Span(s) for s in l['spans'] if s['text'] and s['color'] != 0xffffff and s['size'] > 3]
            spans = [s for s in spans if s.y1 > vol['head_y'] and 'BBC.OT' not in s.text]
            if spans and ''.join(s.text for s in spans).strip():
                out.append(Line(spans, page.number + 1))
    return out


def atlantis(text):
    """SPAtlantis's characters as Unicode: each accent onto the letter before it."""
    out = ''
    for ch in text:
        mark = ATLANTIS.get(ch)
        if mark is None:
            out += ch
        elif mark in ('ʾ', 'ʿ'):
            out += mark
        elif out and unicodedata.combining(out[-1]) and out[-1] == mark:
            continue  # "[@": one dot
        else:
            out += mark
    return unicodedata.normalize('NFC', out)


def style_of(span, body):
    if 'Atlantis' in span.font:
        return 'i'
    if span.size <= body * 0.68 and span.text.strip().isdigit():
        return 'sup'
    b, i = span.bold, span.italic
    if span.size <= body * 0.87 and span.text.strip() and span.text.strip().upper() == span.text.strip() and not b:
        return 'sc'
    return ('b' if b else '') + ('i' if i else '')


def runs_of(spans, body):
    """A line's spans as (text, style) runs, the transliteration font read as Unicode."""
    out = []
    for s in spans:
        text = atlantis(s.text) if 'Atlantis' in s.font else s.text
        text = text.replace('­', '')
        style = style_of(s, body)
        if out and out[-1][1] == style:
            out[-1] = (out[-1][0] + text, style)
        else:
            out.append((text, style))
    return out


class Vocabulary:
    """How the book spells words, for joining a word broken at a line's end: "ge-/nealogies" is
    "genealogies", "self-/control" stays "self-control" if the book writes it so elsewhere."""

    def __init__(self):
        self.words = collections.Counter()

    def add(self, text):
        self.words.update(w.lower() for w in re.findall(r"[A-Za-z][A-Za-z'’-]*[A-Za-z]", text))

    def join(self, left, right):
        whole = (left + right).lower()
        hyphened = (left + '-' + right).lower()
        if self.words[hyphened] > self.words[whole]:
            return left + '-' + right
        return left + right


def join_runs(runs, line_runs, vocab):
    """Appends a line's runs to a paragraph's, closing the break between them as the book means it."""
    if not line_runs:
        return
    # A line's last run can be its closing space alone (" " after an italic word): the break is a space.
    while runs and not runs[-1][0].strip():
        runs.pop()
    if runs:
        last_text, last_style = runs[-1]
        stripped = last_text.rstrip()
        first_text = line_runs[0][0]
        m = re.search(r'([A-Za-z]+)-$', stripped)
        n = re.match(r'([a-z][A-Za-z]*)', first_text)
        if m and n:
            joined = vocab.join(m[1], n[1])
            runs[-1] = (stripped[:m.start(1)] + joined, last_style)
            line_runs = [(first_text[len(n[1]):], line_runs[0][1])] + line_runs[1:]
        elif stripped.endswith(('—', '–', '/')) or not stripped:
            runs[-1] = (stripped, last_style)
        else:
            runs[-1] = (stripped + ' ', last_style)
    for text, style in line_runs:
        if not text:
            continue
        if runs and runs[-1][1] == style:
            runs[-1] = (runs[-1][0] + text, style)
        else:
            runs.append((text, style))


def small_caps(runs):
    """The New Testament's lower-case small capitals ("lxx", "a.d.") as capitals marked small."""
    out = []
    for text, style in runs:
        if style:
            out.append((text, style))
            continue
        pos = 0
        for m in SMALL_CAPS.finditer(text):
            if m.start() > pos:
                out.append((text[pos:m.start()], ''))
            out.append((m[1].upper(), 'sc'))
            pos = m.end()
        if pos < len(text):
            out.append((text[pos:], ''))
    return [r for r in out if r[0]]


def tidy(runs):
    out = []
    merged = []
    for text, style in runs:
        if merged and merged[-1][1] == 'sc' and style != 'sc' and text.startswith('.') and (len(text) == 1 or not text[1].isalpha()):
            merged[-1] = (merged[-1][0] + '.', 'sc')
            text = text[1:]
        if merged and style == 'sc' and merged[-1][1] == 'sc':
            merged[-1] = (merged[-1][0] + text, 'sc')
            continue
        if text:
            merged.append((text, style))
    for text, style in merged:
        text = re.sub(r'[ \t]+', ' ', text.replace('\n', ' '))
        if out and out[-1][1] == style:
            out[-1] = (out[-1][0] + text, style)
        elif text:
            out.append((text, style))
    if out:
        out[0] = (out[0][0].lstrip(), out[0][1])
        out[-1] = (out[-1][0].rstrip(), out[-1][1])
    return [r for r in out if r[0]]


def spans_json(runs):
    return [t if not y else {'t': t, 'y': y} for t, y in runs]


def plain_of(runs):
    return ''.join(t for t, _ in runs)


# ---------------------------------------------------------------- roles of lines


def role(line, vol):
    """What a line is, by its type: 'book', 'heading', 'section', 'table', 'sidebar', 'intro' or 'text'."""
    f = line.first()
    body = vol['body']
    full = line.x0 < vol['mid'] - 60 and line.x1 > vol['mid'] + 30
    if any(s.font.startswith('Univers') for s in line.spans):
        return 'table'
    if vol is VOLUMES['nt']:
        if f.bold and f.size >= 17:
            return 'book'
        if f.bold and f.size >= 10.4 and f.color == 0xa49797:
            return 'heading'
        if f.bold and abs(f.size - 10) < 0.2 and f.color == 0xa49797:
            return 'section'
        if abs(f.size - 10) < 0.2 and full:
            return 'intro'
        if f.bold and abs(f.size - 10) < 0.2 and full:
            return 'intro'
        return 'text'
    if f.bold and f.size >= 11.5 and re.fullmatch(r'[\dA-Z ]+', line.text.strip()):
        return 'book'
    if f.bold and 8.9 <= f.size <= 9.6:
        return 'section'
    if f.bold and 8.2 <= f.size <= 8.8 and line.text.strip().upper() == line.text.strip() and len(line.text.strip()) > 4:
        return 'heading'
    small = [s for s in line.spans if s.text.strip()]
    if full and small and all(s.size <= 7.1 for s in small):
        return 'sidebar'
    if full and f.bold and line.text.strip().upper() == line.text.strip() and len(line.text.strip()) > 8:
        return 'sidebar-title'
    return 'text'


def wide(line, vol):
    """A line across both columns: a book's title, a New Testament introduction's line."""
    return line.x0 < vol['mid'] - 60 and line.x1 > vol['mid'] + 30 or role(line, vol) == 'book'


def ordered(lines, vol):
    """A page's lines in reading order. A line across both columns (a book's title, an introduction's
    line) divides the page into bands, read top to bottom, each band's left column before its right:
    one book can end in the top half of a page and the next begin under its title."""
    def col(l):
        return 0 if l.x0 < vol['mid'] - 4 else 1
    walls = sorted((l for l in lines if wide(l, vol)), key=lambda l: l.y0)
    def band(l):
        if wide(l, vol):
            return walls.index(l) * 2 + 1
        n = sum(1 for w in walls if w.y0 < l.y0)
        return n * 2
    return sorted(lines, key=lambda l: (band(l), col(l), round(l.y0, 1), l.x0))


# ---------------------------------------------------------------- the commentary


def label_places(label, book, chapter):
    """A verse label's places as (c1, v1, c2, v2): "1:28-29." "14:1, 6, 17." "1-3." (a one-chapter book)."""
    m = LABEL.match(label)
    if not m:
        return None, 0
    c1 = int(m[1]) if m[1] else (1 if book in ONE_CHAPTER else chapter)
    if c1 is None:
        return None, 0
    v1 = int(m[2])
    c2 = int(m[3]) if m[3] else c1
    v2 = int(m[4]) if m[4] else v1
    places = [(c1, v1, c2, v2)]
    last_c = c2
    for item in re.findall(r'(?:(\d+):)?(\d+)[a-c]?(?:\s*[-–]\s*(\d+)[a-c]?)?', m[5] or ''):
        c = int(item[0]) if item[0] else last_c
        a = int(item[1])
        b = int(item[2]) if item[2] else a
        places.append((c, a, c, b))
        last_c = c
    if any(p[2] * 1000 + p[3] < p[0] * 1000 + p[1] for p in places):
        return None, 0
    return places, m.end()


def section_range(text, book):
    m = RANGE.match(text.replace(' ', ''))
    if not m:
        return None
    c1 = int(m[1]) if m[1] else (1 if book in ONE_CHAPTER else None)
    if c1 is None:
        return None
    v1 = int(m[2])
    if m[3]:
        c2, v2 = int(m[3]), int(m[4])
    elif m[4]:
        c2, v2 = c1, int(m[4])
    else:
        c2, v2 = c1, v1
    return [c1, v1, c2, v2]


class Reader:
    """Walks a volume's commentary pages, building books, sections and notes."""

    def __init__(self, vol, vocab):
        self.vol = vol
        self.vocab = vocab
        self.books = []
        self.book = None
        self.section = None
        self.target = None  # the blocks the next paragraph goes into
        self.para = None  # the paragraph being read: {'runs': [...], 'x0', ...}
        self.pending_section = []  # section heading lines
        self.chapter = None
        self.sidebars = []
        self.sidebar = None

    # Blocks.

    def close_para(self):
        if self.para and self.target is not None:
            runs = tidy(small_caps(self.para['runs']) if self.vol is VOLUMES['nt'] else self.para['runs'])
            if runs:
                self.target.append({'t': self.para.get('kind', 'p'), 's': spans_json(runs)})
        self.para = None

    def start_para(self, kind='p'):
        self.close_para()
        self.para = {'runs': [], 'kind': kind}

    def add_line(self, runs):
        if self.para is None:
            self.start_para()
        join_runs(self.para['runs'], runs, self.vocab)

    # Structure.

    def start_book(self, name):
        self.close_para()
        self.flush_section()
        self.book = {'book': name, 'volume': 'nt' if name in NT else 'ot', 'intro': [], 'sections': []}
        self.books.append(self.book)
        self.section = None
        self.target = self.book['intro']
        self.chapter = 1 if name in ONE_CHAPTER else None

    def flush_section(self):
        if not self.pending_section:
            return
        lines, self.pending_section = self.pending_section, []
        first = lines[0].text.strip()
        rng = section_range(first, self.book['book']) if self.book else None
        if rng is None and self.book and self.book['book'] == 'Psalms':
            m = re.match(r'^Psalms?\s+(\d+)(?:\s*[-–—]\s*(\d+))?', first)
            if m:
                rng = [int(m[1]), 1, int(m[2] or m[1]), 999]
                lines = lines[1:] if len(lines) > 1 else lines
        title = ' '.join(l.text.strip() for l in (lines[1:] if rng and section_range(first, self.book['book']) else lines))
        if rng is None:
            # A heading with no passage: part of the book's introduction.
            self.close_para()
            self.target.append({'t': 'h', 's': [first + (' ' + title if title != first else '')]})
            return
        self.close_para()
        self.section = {'range': rng, 'title': re.sub(r'\s+', ' ', title).strip(), 'intro': [], 'notes': []}
        self.book['sections'].append(self.section)
        self.target = self.section['intro']
        self.chapter = rng[0]

    def start_note(self, places, label, lemma_runs):
        self.close_para()
        note = {'places': [list(p) for p in places], 'label': label.strip(), 'lemma': spans_json(tidy(lemma_runs)) or None,
                'blocks': []}
        if self.section is None:
            # Notes before any section heading (none expected): a section of their own.
            self.section = {'range': list(places[0]), 'title': '', 'intro': [], 'notes': []}
            self.book['sections'].append(self.section)
        self.section['notes'].append(note)
        self.target = note['blocks']
        self.chapter = places[-1][2]

    def read_note_start(self, line):
        """A line opening a verse note: its bold label (and the Old Testament's bold lemma)."""
        runs = runs_of(line.spans, self.vol['body'])
        if not runs or 'b' not in runs[0][1]:
            return False
        places, end = label_places(runs[0][0], self.book['book'] if self.book else '', self.chapter)
        if not places:
            return False
        label = runs[0][0][:end]
        rest = [(runs[0][0][end:], runs[0][1])] + runs[1:]
        lemma, body = [], []
        for text, style in rest:
            if not body and 'b' in style:
                lemma.append((text, style.replace('b', '') or ''))
            else:
                body.append((text, style))
        # A lemma's closing full stop belongs to it ("formless and empty." with a roman stop); the New Testament has none.
        if lemma and body and re.match(r'^[.:,]', body[0][0]):
            lemma[-1] = (lemma[-1][0] + body[0][0][0], lemma[-1][1])
            body[0] = (body[0][0][1:], body[0][1])
        self.start_note(places, label, lemma)
        self.para = {'runs': [], 'kind': 'p', 'lemma_open': bool(lemma) and not body}
        if body:
            join_runs(self.para['runs'], [(body[0][0].lstrip(), body[0][1])] + body[1:], self.vocab)
        return True

    def continue_lemma(self, line):
        """An Old Testament lemma running onto the next line ("…(toledoth)." in bold)."""
        runs = runs_of(line.spans, self.vol['body'])
        note = self.section['notes'][-1]
        lemma = [(t, y) for t, y in [(x['t'] if isinstance(x, dict) else x, x.get('y', '') if isinstance(x, dict) else '')
                                     for x in (note['lemma'] or [])]]
        body = []
        for text, style in runs:
            if not body and 'b' in style:
                join_runs(lemma, [(text, style.replace('b', ''))], self.vocab)
            else:
                body.append((text, style))
        note['lemma'] = spans_json(tidy(lemma))
        if body:
            self.para['lemma_open'] = False
            join_runs(self.para['runs'], [(body[0][0].lstrip(), body[0][1])] + body[1:], self.vocab)

    # Sidebars (the Old Testament's boxed essays at the foot of a page, running on over pages).

    def sidebar_line(self, line, kind):
        if kind == 'sidebar-title':
            self.sidebar = {'title': line.text.strip(), 'book': self.book['book'] if self.book else None,
                            'at': self.section['range'] if self.section else [1, 1, 1, 999], 'blocks': [], 'para': None,
                            'x0': line.x0}
            self.sidebars.append(self.sidebar)
            return
        if self.sidebar is None:
            return
        runs = runs_of(line.spans, self.vol['body'])
        indent = line.x0 > self.sidebar['x0'] + 6
        if self.sidebar['para'] is None or indent:
            if self.sidebar['para']:
                self.sidebar['blocks'].append({'t': 'p', 's': spans_json(tidy(self.sidebar['para']))})
            self.sidebar['para'] = []
        join_runs(self.sidebar['para'], runs, self.vocab)

    def finish_sidebars(self):
        for s in self.sidebars:
            if s.get('para'):
                s['blocks'].append({'t': 'p', 's': spans_json(tidy(s['para']))})
            s.pop('para', None)
            s.pop('x0', None)

    # The walk.

    def page(self, lines, tables):
        vol = self.vol
        # Each column's left edge (the body's usual start), for first-line indents.
        edges = {}
        for l in lines:
            if role(l, vol) == 'text':
                c = 0 if l.x0 < vol['mid'] - 4 else 1
                edges.setdefault(c, collections.Counter())[round(l.x0)] += 1
        left = {c: min((x for x, n in cnt.items() if n >= max(2, cnt.most_common(1)[0][1] // 4)), default=min(cnt)) for c, cnt in edges.items()}
        roles = {id(l): role(l, vol) for l in lines}
        body = [l for l in lines if roles[id(l)] == 'sidebar']
        if body:
            top = min(body, key=lambda l: l.y0)
            for l in lines:
                t = l.text.strip()
                if (roles[id(l)] in ('text', 'sidebar-title', 'heading') and l.first().bold and t.upper() == t
                        and -2 <= top.y0 - l.y1 < 14 and abs(l.x0 - top.x0) < 15):
                    roles[id(l)] = 'sidebar-title'
        prev = None
        for l in ordered(lines, vol):
            kind = roles[id(l)]
            if kind in ('sidebar', 'sidebar-title'):
                self.sidebar_line(l, kind)
                continue
            if kind == 'table':
                continue
            if kind == 'book':
                name = TITLES.get(re.sub(r'\W', '', l.text).upper())
                if name:
                    self.start_book(name)
                prev = l
                continue
            if self.book is None:
                continue
            if kind == 'section':
                if self.pending_section and prev is not None and role(prev, vol) != 'section':
                    self.flush_section()
                self.close_para()
                self.pending_section.append(l)
                prev = l
                continue
            if self.pending_section:
                self.flush_section()
            if kind == 'heading':
                # The New Testament's "Introduction" over a book's introduction.
                self.close_para()
                if l.text.strip() != 'Introduction':
                    self.target.append({'t': 'h', 's': [l.text.strip()]})
                prev = l
                continue
            c = 0 if l.x0 < vol['mid'] - 4 else 1
            edge = left.get(c, l.x0)
            if self.para and self.para.get('lemma_open'):
                self.continue_lemma(l)
                prev = l
                continue
            if self.read_note_start(l):
                prev = l
                continue
            indented = l.x0 > edge + 6 and kind != 'intro' or (kind == 'intro' and l.x0 > 58)
            indented = indented or (l.first().bold and l.x0 <= edge + 2 and not (prev is not None and prev.spans[-1].bold))
            gap = prev is not None and prev.page == l.page and c == (0 if prev.x0 < vol['mid'] - 4 else 1) and \
                l.y0 - prev.y1 > vol['body'] * 1.1
            if self.para is None or indented or gap:
                self.start_para()
            self.add_line(runs_of(l.spans, vol['body']))
            prev = l
        if tables and self.target is not None:
            self.close_para()
            self.target.extend(tables)

    def finish(self):
        self.close_para()
        self.flush_section()
        self.finish_sidebars()


# ---------------------------------------------------------------- tables, essays, glossary, figures


def page_tables(page, vol):
    """The New Testament's tables on a page (set in Univers): its title, rows and source note as
    blocks, read with PyMuPDF's table finder inside the table's area."""
    lines = [l for l in page_lines(page, vol, FITZ) if any(s.font.startswith('Univers') for s in l.spans)]
    if not lines:
        return []
    area = FITZ.Rect(min(l.x0 for l in lines) - 2, min(l.y0 for l in lines) - 2, max(l.x1 for l in lines) + 2,
                     max(l.y1 for l in lines) + 2)
    title = [l for l in lines if l.text.strip().startswith('Table ')]
    notes = [l for l in lines if l.first().size < 7]
    blocks = []
    found = page.find_tables(clip=area)
    for t in found.tables:
        rows = []
        for row in t.extract():
            rows.append([{'s': [re.sub(r'\s+', ' ', c or '').strip()]} for c in row])
        if rows:
            blocks.append({'t': 'tb', 'c': [title[0].text.strip()] if title else [], 'h': 1, 'rows': rows})
    if not blocks:
        return []
    for n in notes:
        blocks.append({'t': 'note', 's': spans_json(tidy(runs_of(n.spans, vol['body'])))})
    return blocks


def read_essay(doc, vol, first, last, vocab):
    """An essay's pages as blocks: its headings, paragraphs (first-line indents), italics."""
    blocks, para = [], None
    title_done = False
    for pno in range(first, last + 1):
        lines = ordered(page_lines(doc[pno - 1], vol, FITZ), vol)
        edges = collections.Counter(round(l.x0) for l in lines)
        edge = min((x for x, n in edges.items() if n >= 3), default=0)
        prev = None
        for l in lines:
            f = l.first()
            if f.size >= 14:
                title_done = True
                continue
            if any(s.font.startswith('Univers') for s in l.spans):
                continue
            heading = f.bold and (l.text.strip() == ''.join(s.text for s in l.spans if s.bold).strip()) and len(l.text) < 90
            if heading:
                if para:
                    blocks.append({'t': 'p', 's': spans_json(tidy(para))})
                    para = None
                blocks.append({'t': 'h', 's': [l.text.strip()]})
                prev = l
                continue
            gap = prev is not None and l.y0 - prev.y1 > f.size * 1.1
            runin = f.bold and l.x0 <= edge + 2 and not (prev is not None and prev.spans[-1].bold)
            if para is None or l.x0 > edge + 6 or gap or runin:
                if para:
                    blocks.append({'t': 'p', 's': spans_json(tidy(para))})
                para = []
            join_runs(para, runs_of(l.spans, vol['body']), vocab)
            prev = l
    if para:
        blocks.append({'t': 'p', 's': spans_json(tidy(para))})
    if vol is VOLUMES['nt']:
        blocks = [{**b, 's': spans_json(small_caps([(x if isinstance(x, str) else x['t'], '' if isinstance(x, str) else x.get('y', ''))
                                                    for x in b['s']]))} if b['t'] == 'p' else b for b in blocks]
    return blocks


def read_glossary(doc, vol, first, last, vocab):
    """The glossary's entries: a bold headword ("Achilles Tatius.", "Adapa:") and its definition."""
    entries, cur = [], None
    for pno in range(first, last + 1):
        for l in ordered(page_lines(doc[pno - 1], vol, FITZ), vol):
            f = l.first()
            if f.size >= 14 or (f.size > vol['body'] + 0.6 and not f.bold):
                continue
            runs = runs_of(l.spans, vol['body'])
            if runs and 'b' in runs[0][1] and len(runs[0][0].strip()) > 1:
                head = runs[0][0].strip()
                if re.match(r'^\*?[A-Z0-9“"]', head) or vol is VOLUMES['ot']:
                    if cur:
                        entries.append(cur)
                    term = re.sub(r'^\*', '', head).rstrip('.:').strip()
                    rest = [(runs[0][0][len(runs[0][0].rstrip()) - 0:], '')] + runs[1:]
                    cur = {'term': term, 'runs': []}
                    # A headword running on in bold (two lines) is rare; the rest is the definition.
                    join_runs(cur['runs'], [(t.lstrip(' .:'), y.replace('b', '')) if i == 0 else (t, y)
                                            for i, (t, y) in enumerate(rest) if t], vocab)
                    continue
            if cur is not None:
                join_runs(cur['runs'], runs, vocab)
    if cur:
        entries.append(cur)
    out = []
    for e in entries:
        runs = tidy(small_caps(e['runs']) if vol is VOLUMES['nt'] else e['runs'])
        if runs:
            runs[0] = (runs[0][0].lstrip(' .:'), runs[0][1])
            runs = [r for r in runs if r[0]]
        if e['term'] and runs:
            out.append({'term': e['term'], 'blocks': [{'t': 'p', 's': spans_json(runs)}]})
    return out


def figure_title(page, vol):
    lines = page_lines(page, vol, FITZ)
    best = None
    for l in lines:
        f = l.first()
        if f.bold and (f.size >= 10.5 or (vol is VOLUMES['ot'] and f.size >= 7 and l.text.strip().startswith('Map '))):
            if best is None or f.size > best.first().size or (f.size == best.first().size and l.y0 < best.y0):
                best = l
    if best is None and vol is VOLUMES['ot']:
        # A map's caption under it, in bold ("Assyrian Empire").
        under = [l for l in lines if l.first().bold and l.y0 > 560]
        best = under[0] if under else None
    title = best.text.strip() if best else ''
    title = re.sub(r'^Map \d+\.\s*', '', title)
    return re.sub(r'\s+', ' ', title)


def sideways(page):
    """How far to turn a map printed on its side: most of its labels run up the page (90) or down (270)."""
    up = down = flat = 0
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            n = len(''.join(s['text'] for s in l['spans']).strip())
            dx, dy = l['dir']
            if abs(dx) > 0.9:
                flat += n
            elif dy < -0.9:
                up += n
            elif dy > 0.9:
                down += n
    if max(up, down) > flat:
        return 90 if up >= down else 270
    return 0


def read_figures(doc, vol, out_dir):
    """Each map and chart page drawn at three times its size, trimmed to what's printed on it."""
    pictures = []
    for pno in vol['figures']:
        page = doc[pno - 1]
        title, turn = vol.get('figure_titles', {}).get(pno, (figure_title(page, vol), None))
        if turn is None:
            turn = sideways(page)
        # The caption under a map is its title (the apps show it), so it's left off the picture.
        rects = [FITZ.Rect(l.x0, l.y0, l.x1, l.y1) for l in page_lines(page, vol, FITZ)
                 if not (l.y0 > 560 and l.first().bold and re.sub(r'\s+', ' ', l.text.strip()).startswith(title[:20]))]
        for img in page.get_images(full=True):
            rects += [r for r in page.get_image_rects(img[0])]
        for d in page.get_drawings():
            r = d['rect']
            if r.y0 > vol['head_y'] and r.width < vol['width'] * 0.95:
                rects.append(r)
        inner = FITZ.Rect(40, vol['head_y'], vol['width'] - 40, page.rect.height - 18)
        rects = [r & inner for r in rects if r.intersects(inner)]
        if not rects or not title:
            continue
        clip = rects[0]
        for r in rects[1:]:
            clip |= r
        clip = FITZ.Rect(clip.x0 - 4, clip.y0 - 4, clip.x1 + 4, clip.y1 + 4) & page.rect
        pix = page.get_pixmap(matrix=FITZ.Matrix(3, 3).prerotate(turn), clip=clip, alpha=False)
        name = f'{vol["key"]}-{pno:03d}.png'
        pix.save(out_dir / name)
        places = next((v for k, v in PLACES.items() if title.replace(' (continued)', '').startswith(k)), None)
        if places is None:
            first = 'Matthew' if vol['key'] == 'nt' else 'Genesis'
            places = [(first, 1, 1)]
        pictures.append({'title': title, 'file': f'pictures/{name}', 'volume': vol['key'], 'page': pno,
                         'places': [list(p) for p in places]})
    return pictures


# ---------------------------------------------------------------- glossary links


def similar(a, b):
    """Whether two words are one glossary word's forms: "rhetorical" and "rhetoric", "Stoics" and
    "Stoicism", "atoned" and "atone"; a short word ("law", "Christ") only as itself or its plural."""
    a, b = a.lower().rstrip('’\'s'), b.lower().rstrip('’\'s')
    if a == b:
        return True
    n = 0
    while n < min(len(a), len(b)) and a[n] == b[n]:
        n += 1
    return n >= 4 and n >= 0.75 * min(len(a), len(b))


def glossary_links(blocks, terms):
    """Starred words ("*Messiah", "*Dead Sea Scrolls", "*Gentiles", "*rhetorical") as links to their
    glossary entry ({"gl": key, "t": words}), the star dropped (the apps mark the word instead): the entry whose name (or one of
    its names, "Atone, atonement") the words after the star begin with, as many words as match."""
    alts = []
    for key, term in terms:
        for alt in re.split(r',\s*|\s+and\s+', term):
            words = alt.split()
            if words:
                alts.append((key, words))

    def match(after):
        words = re.findall(r"[\w’'-]+", after[:80])
        if not words or not re.match(r"\s*[\w’'-]", after):
            return None
        best = None
        for key, alt in alts:
            if len(alt) > len(words) or not all(similar(a, w) for a, w in zip(alt, words)):
                continue
            # The words matched, as they stand in the text (to the end of the last one).
            m = re.match(r"\s*" + r"\W+".join(re.escape(w) for w in words[:len(alt)]), after)
            if m and (best is None or len(alt) > best[2] or (len(alt) == best[2] and len(m[0]) > best[1])):
                best = (key, len(m[0]), len(alt))
        return best

    def spans(ss):
        runs = [(s, '') if isinstance(s, str) else (s.get('t', ''), s.get('y', '')) for s in ss]
        if any(not isinstance(s, (str, dict)) or (isinstance(s, dict) and 't' not in s) or (isinstance(s, dict) and 'gl' in s)
               for s in ss):
            return ss
        text = ''.join(t for t, _ in runs)
        style_at = [y for t, y in runs for _ in t]
        out, pos, i = [], 0, text.find('*')
        while i >= 0:
            m = match(text[i + 1:])
            if m:
                key, length, _ = m
                out.append((pos, i, None))
                out.append((i + 1, i + 1 + length, key))
                pos = i + 1 + length
            i = text.find('*', i + 1)
        out.append((pos, len(text), None))
        result = []
        for a, b, key in out:
            if a >= b:
                continue
            if key:
                result.append({'gl': key, 't': text[a:b], **({'y': style_at[a]} if style_at[a] else {})})
                continue
            run_start = a
            for k in range(a + 1, b + 1):
                if k == b or style_at[k] != style_at[run_start]:
                    piece, y = text[run_start:k], style_at[run_start]
                    result.append(piece if not y else {'t': piece, 'y': y})
                    run_start = k
        return result

    for b in blocks:
        if 's' in b:
            b['s'] = spans(b['s'])
        if b.get('t') == 'tb':
            for row in b['rows']:
                for cell in row:
                    cell['s'] = spans(cell['s'])
    return blocks


def all_blocks(data):
    for b in data['books']:
        yield b['intro']
        for s in b['sections']:
            yield s['intro']
            for n in s['notes']:
                yield n['blocks']
                if n.get('lemma'):
                    yield [{'t': 'p', 's': n['lemma']}]
    for key in ('essays', 'sidebars', 'glossary'):
        for e in data[key]:
            yield e['blocks']


def text_of(blocks):
    for b in blocks:
        for s in b.get('s', []):
            yield s if isinstance(s, str) else s.get('t', '')
        for row in b.get('rows', []):
            for cell in row:
                for s in cell['s']:
                    yield s if isinstance(s, str) else s.get('t', '')


# ---------------------------------------------------------------- the whole


def extract(paths, out_dir):
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / 'pictures').mkdir(exist_ok=True)
    data = {'volumes': {}, 'books': [], 'essays': [], 'sidebars': [], 'glossary': [], 'pictures': []}
    for path in paths:
        doc = FITZ.open(path)
        key = 'nt' if 'New Testament' in (doc.metadata.get('title') or '') + Path(path).name else 'ot'
        vol = VOLUMES[key]
        vol['key'] = key
        vocab = Vocabulary()
        for p in doc:
            vocab.add(p.get_text())
        reader = Reader(vol, vocab)
        first, last = vol['commentary']
        essays = {p for (a, b), _, _ in vol['essays'] for p in range(a, b + 1)}
        for pno in range(first, last + 1):
            if pno in essays or pno in vol['figures']:
                continue
            page = doc[pno - 1]
            reader.page(page_lines(page, vol, FITZ), page_tables(page, vol) if key == 'nt' else [])
        reader.finish()
        data['books'] += reader.books
        data['sidebars'] += [{**s, 'volume': key} for s in reader.sidebars if s['blocks']]
        for (a, b), title, books in vol['essays']:
            data['essays'].append({'title': title, 'volume': key, 'books': books, 'blocks': read_essay(doc, vol, a, b, vocab)})
        g = read_glossary(doc, vol, *vol['glossary'], vocab)
        data['glossary'] += [{**e, 'volume': key, 'key': f'{key}:{e["term"]}'} for e in g]
        data['pictures'] += read_figures(doc, vol, out_dir / 'pictures')
        data['volumes'][key] = {'title': vol['title'], 'author': vol['author'], 'pages': len(doc)}
        print(f'{vol["title"]}: {len(reader.books)} books, {sum(len(b["sections"]) for b in reader.books)} sections, '
              f'{sum(len(s["notes"]) for b in reader.books for s in b["sections"])} notes, {len(g)} glossary entries, '
              f'{len(reader.sidebars)} sidebars', file=sys.stderr)
    # Starred words link to their own volume's glossary, then the other's.
    for vol_key in ('nt', 'ot'):
        terms = sorted(((e['key'], e['term']) for e in data['glossary'] if e['volume'] == vol_key), key=lambda t: -len(t[1]))
        others = sorted(((e['key'], e['term']) for e in data['glossary'] if e['volume'] != vol_key), key=lambda t: -len(t[1]))
        for b in data['books']:
            if b['volume'] != vol_key:
                continue
            for blocks in [b['intro']] + [s['intro'] for s in b['sections']] + [n['blocks'] for s in b['sections'] for n in s['notes']]:
                glossary_links(blocks, terms + others)
        for key in ('essays', 'sidebars', 'glossary'):
            for e in data[key]:
                if e['volume'] == vol_key:
                    glossary_links(e['blocks'], terms + others)
    (out_dir / 'ivp.json').write_text(json.dumps(data, ensure_ascii=False, indent=0), encoding='utf-8')
    return data


def main(argv=None):
    global FITZ
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    x = sub.add_parser('extract', help='read the two PDFs into ivp.json and pictures/')
    x.add_argument('pdf', nargs='+', type=Path)
    x.add_argument('--out', type=Path, default=OUT)
    args = parser.parse_args(argv)
    import fitz
    FITZ = fitz
    data = extract(args.pdf, args.out)
    print(f'Wrote {args.out / "ivp.json"}: {len(data["books"])} books, {len(data["essays"])} essays, '
          f'{len(data["sidebars"])} sidebars, {len(data["glossary"])} glossary entries, {len(data["pictures"])} pictures')
    return 0


FITZ = None

if __name__ == '__main__':
    sys.exit(main())
