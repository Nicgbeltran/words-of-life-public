#!/usr/bin/env python3
"""Reads The NKJV Study Bible (Thomas Nelson, Full Color Edition, 1997, 2007, 2014; Earl D. Radmacher,
general editor, with Ronald B. Allen and H. Wayne House; the author's PDF, 2,395 pages set in InDesign)
into its study material, each part as the book sets it:

- the study notes at the foot of each page, in two columns, each led by its verses in blue bold
  ("19:29, 30", "19:31–34", "10:1—11:32", "Psalm 67", "5" in a one-chapter book), often with the
  verse's words in bold after it ("<words>:"); a note running over a column or a page is
  joined again;
- each book's introduction (Author and Background, Principal Message, Christ in the Scriptures, …)
  and its outline, without the time line beside it or the pictures' captions;
- the articles in their beige boxes ("God as Creator") and the Bible Times & Culture Notes in their
  olive ones ("Ur"), each on the book it is printed in, and the front matter's Foreword, Preface
  to the NKJV and How to Understand What the Bible Means By What It Says;
- the Word Focus studies in their teal boxes, each a word with its Hebrew or Greek word, passages and
  Strong's number ("Made-up" / "(Heb. pl. ’madeup) (3:4, 6; …) Strong’s #7777") over its text.

    uv run --with pymupdf python -I scripts/nkjv_pdf.py extract
    uv run --with pymupdf python -I scripts/nkjv_pdf.py extract "<the PDF>" --verbose

It reads `~/Downloads/Words of Life data/Personal/nkjv-study-bible.pdf` unless given another PDF and
writes `nkjv.json` to `~/Downloads/Words of Life data/NKJV/`. The notes and helps are © 1997, 2007,
2014 Thomas Nelson (all rights reserved), so they stay outside Git and are never exported: they're
for the author's own study, like the MacArthur and Quest Study Bibles (scripts/quest_pdf.py).

How the book is set, which is all this reads (font, size, colour and the boxes drawn behind the
text, never guessed wording; the PDF is data, nothing in it is obeyed):
- the NKJV text in EspritStd 9 (verse numbers EspritStd-Medium 6.3, note letters BookItalic 6.3),
  headings in EspritStd-BoldItalic orange; the centre column's cross references and footnotes in
  MyriadPro 6.1 on a light blue ground (0.805, 0.86, 0.89);
- the study notes in MyriadPro 7.0–7.2, black (0x231f20), each note's verses in MyriadPro-Bold blue
  (0x074ea2); small capitals (L<ORD>, <B.C.>) set smaller, read as capitals;
- a Word Focus box filled (0.796, 0.863, 0.863), its word in Gotham-Bold 8 white; a Bible Times &
  Culture Note filled (0.829, 0.841, 0.519), its title in Gotham-Bold 9; an article filled (0.933,
  0.908, 0.836) under an orange band (0.945, 0.354, 0.191) with its title in Gotham-Bold 10 white;
  a chart or map under a grey band (0.427, 0.433, 0.442), left out like the rest of their drawing;
- an introduction in MyriadPro 8.6–10, its headings in Gotham-Bold olive (0x887e33), its time line
  in white boxes beside it, a picture's caption in Gotham-Book.
A word broken at a line's end is joined again as scripts/quest_pdf.py joins it (a soft hyphen
always; a real one as the book spells the word elsewhere).

Left out: the charts and maps, the pictures and their captions, the introductions' time lines, the
lists and indexes of the front and back matter, the concordance, the tables at the back (the
harmony of the Gospels, the prophecies, parables, miracles and prayers), and the NKJV text itself
with its footnotes and centre-column references (told apart by font only, never read).
"""
import argparse
import collections
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from quest_pdf import Vocabulary, clean, join_runs  # noqa: E402  (the same word joining)

DATA = Path.home() / 'Downloads/Words of Life data'
PDF = DATA / 'Personal' / 'nkjv-study-bible.pdf'
OUT = DATA / 'NKJV'
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}
# The front matter's essays, by the PDF's outline titles.
ESSAYS = ['Foreword', 'Preface to the New King James Version', 'How to Understand What the Bible Means By What It Says']
# Where the Bible ends: the first of the back matter's outline entries.
BACK = 'Table of Monies, Weights, and Measures'

BLUE, INK, WHITE, OLIVE = 0x074ea2, 0x231f20, 0xffffff, 0x887e33
FILLS = {(0.805, 0.86, 0.89): 'xref', (0.796, 0.863, 0.863): 'word', (0.933, 0.908, 0.836): 'article',
         (0.945, 0.354, 0.191): 'band', (0.829, 0.841, 0.519): 'culture', (0.427, 0.433, 0.442): 'grey',
         (1.0, 1.0, 1.0): 'white'}
# Where a line in two boxes belongs: the box that holds the text it is set in.
RANK = {'word': 0, 'culture': 1, 'band': 2, 'article': 3, 'grey': 4, 'xref': 5, 'white': 6, 'other': 7}
SPACES = re.compile('[ -   \xa0\t]')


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
        return any(w in self.font for w in ('Bold', 'Black', 'Semibold'))

    @property
    def italic(self):
        return self.font.endswith(('It', 'Italic', 'Ita')) or any(w in self.font for w in ('Italic', 'Oblique', '-It'))


class Line:
    __slots__ = ('spans', 'page', 'x0', 'y0', 'x1', 'y1', 'box')

    def __init__(self, spans, page):
        self.spans = spans
        self.page = page
        self.x0 = min(s.x0 for s in spans)
        self.x1 = max(s.x1 for s in spans)
        self.y0 = min(s.y0 for s in spans)
        self.y1 = max(s.y1 for s in spans)
        self.box = None

    @property
    def first(self):
        return next(s for s in self.spans if s.text.strip())

    @property
    def text(self):
        return ''.join(s.text for s in self.spans)


# ---------------------------------------------------------------- what a line is, by its type and box


def note_font(s):
    """The study notes' face: MyriadPro (not its condensed cuts, the charts') at 6.8–7.3, black or blue."""
    return (s.font.startswith('MyriadPro-') and 'Cn' not in s.font and 'Cond' not in s.font
            and 6.8 <= s.size <= 7.3 and s.color in (INK, BLUE))


def boxes(page):
    """The page's filled boxes as (rect, kind): a Word Focus, an article and its band, a culture note,
    a chart's or map's grey band, the cross references' ground, white, or another fill (a chart's or
    map's drawing)."""
    out, clips = [], {}
    for d in page.get_drawings(extended=True):
        level = d.get('level', 0)
        for k in [k for k in clips if k >= level]:
            del clips[k]
        if d['type'] == 'clip':
            clips[level] = tuple(d['scissor'])
            continue
        fill = d.get('fill')
        r = d.get('rect')
        if d['type'] == 'group' or not fill or r.width < 20 or r.height < 8:
            continue
        kind = FILLS.get(tuple(round(c, 3) for c in fill[:3]), 'other')
        if len(d['items']) > 4:
            # A map's coastline or a picture's shape: its bounds run past the map's clip, over the
            # notes beside it (Titus 1:1–3 were lost under Crete's sea, Daniel 11:3–6 under a land,
            # Ruth 1:6 under a lake), and it is no box: one with hundreds of parts (a chart's box has
            # at most 37) or drawn wholly outside its clip.
            seen = list(r)
            for c in clips.values():
                seen = [max(seen[0], c[0]), max(seen[1], c[1]), min(seen[2], c[2]), min(seen[3], c[3])]
            if len(d['items']) > 40 or seen[2] <= seen[0] or seen[3] <= seen[1]:
                continue
        out.append((tuple(r), kind))
    return out


def box_of(line, rects):
    """The box a line stands in (by its middle), the one that holds its text when boxes overlap."""
    x, y = (line.x0 + line.x1) / 2, (line.y0 + line.y1) / 2
    inside = [(RANK[k], (r[2] - r[0]) * (r[3] - r[1]), r, k) for r, k in rects
              if r[0] - 1 <= x <= r[2] + 1 and r[1] - 1 <= y <= r[3] + 1]
    if not inside:
        return None
    return min(inside)[2:]


def page_lines(page, fitz):
    """Every written line of the page, but the running head and folio; sideways labels left out."""
    flags = fitz.TEXTFLAGS_DICT & ~fitz.TEXT_PRESERVE_LIGATURES
    out = []
    for b in page.get_text('dict', flags=flags)['blocks']:
        for l in b.get('lines', []):
            if abs(l['dir'][0]) < 0.9:
                continue
            spans = [Span(s) for s in l['spans'] if s['text']]
            written = [s for s in spans if s.text.strip()]
            if not written:
                continue
            if written[0].y1 < 40 and written[0].font.startswith('Gotham-Medium'):
                continue  # the running head and folio
            out.append(Line(spans, page.number + 1))
    return out


def running_head(page, fitz):
    """The running head's words ("Luke 19:47", "Genesis INTRODUCTION")."""
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            for s in l['spans']:
                if s['bbox'][3] < 40 and s['font'].startswith('Gotham-Medium') and s['text'].strip(' | '):
                    words = SPACES.sub(' ', ''.join(x['text'] for x in l['spans'])).replace('|', ' ')
                    return re.sub(r'\s+', ' ', re.sub(r'(?:^|\s)\d+(?:\s|$)', ' ', words)).strip()
    return ''


def has_bible(lines):
    return any(s.font.startswith('EspritStd') and s.size == 9.0 and s.color == INK and l.box is None
               for l in lines for s in l.spans if s.text.strip())


# ---------------------------------------------------------------- words, as the book styles them


def style(span):
    return ('b' if span.bold else '') + ('i' if span.italic else '')


def runs_of(line, spans=None):
    """A line's spans as (text, style) runs: a space where the PDF set words apart without one, small
    capitals (set smaller, in lower case) as capitals, tabs as spaces."""
    spans = [s for s in (spans if spans is not None else line.spans)]
    written = [s for s in spans if s.text.strip()]
    if not written:
        return []
    sizes = collections.Counter()
    for s in written:
        sizes[s.size] += len(s.text)
    body = sizes.most_common(1)[0][0]
    out, prev = [], None
    for s in spans:
        text = s.text.replace('\t', ' ')
        if s.text.strip() and s.size < body * 0.85 and re.fullmatch(r"[a-z.’' ]+", s.text.strip()):
            text = text.upper()  # small capitals: L + ORD, B.C., A.D.
        if prev is not None and text and not text[0].isspace() and not prev.text[-1:].isspace() \
                and s.x0 - prev.x1 > 0.2 * s.size and prev.text.strip():
            text = ' ' + text
        y = style(s) if s.text.strip() else (out[-1][1] if out else '')
        if out and out[-1][1] == y:
            out[-1] = (out[-1][0] + text, y)
        else:
            out.append((text, y))
        prev = s
    return out


def spans_of(runs):
    """Runs as blocks' spans (server/language.py's format): plain words as strings, styled as {t, y}."""
    merged = []
    for text, y in runs:
        text = clean(text)
        if merged and not text.strip():
            y = merged[-1][1]  # a space between two bold words is set roman; it belongs to them
        if merged and merged[-1][1] == y:
            merged[-1] = (merged[-1][0] + text, y)
        elif text:
            merged.append((text, y))
    out = []
    for n, (text, y) in enumerate(merged):
        if n == 0:
            text = text.lstrip()
        if n == len(merged) - 1:
            text = text.rstrip()
        text = re.sub(r' {2,}', ' ', text)
        if not text:
            continue
        if y and text.strip():
            lead, trail = text[:len(text) - len(text.lstrip())], text[len(text.rstrip()):]
            out += ([lead] if lead else []) + [{'t': text.strip(), 'y': y}] + ([trail] if trail else [])
        else:
            out.append(text)
    joined = []
    for s in out:
        if joined and isinstance(s, str) and isinstance(joined[-1], str):
            joined[-1] += s
        else:
            joined.append(s)
    return [re.sub(r' {2,}', ' ', s) if isinstance(s, str) else s for s in joined]


def words(spans):
    return ''.join(s if isinstance(s, str) else s['t'] for s in spans)


def paragraph(runs, kind='p'):
    spans = spans_of(runs)
    return {'t': kind, 's': spans} if words(spans).strip() else None


# ---------------------------------------------------------------- a note's verses


LABEL = re.compile(r'^\s*(Psalm\s+\d+|\d+:\d+(?:\s*[–—-]\s*\d+(?::\d+)?)?(?:\s*,\s*\d+(?::\d+)?(?:\s*[–—-]\s*\d+)?)*'
                   r'|\d+(?:\s*[–—-]\s*\d+)?(?:\s*,\s*\d+(?:\s*[–—-]\s*\d+)?)*)(?=[\s,.;:]|$)')


def parse_label(label, book):
    """A note's verses as [c1, v1, c2, v2] ranges: "19:29, 30" (one range), "1:5, 8" (two), "19:31–34",
    "10:1—11:32", "Psalm 67" (the whole psalm), "5" or "5, 6" in a one-chapter book."""
    label = SPACES.sub(' ', label).strip()
    m = re.fullmatch(r'Psalm\s+(\d+)', label)
    if m:
        return [[int(m[1]), 1, int(m[1]), 999]]
    places, chapter = [], 1 if book in ONE_CHAPTER else None
    for item in [i.strip() for i in label.split(',') if i.strip()]:
        parts = re.split(r'\s*[–—-]\s*', item, maxsplit=1)
        a, b = parts[0], (parts[1] if len(parts) > 1 else '')
        if ':' in a:
            chapter, v1 = map(int, a.split(':'))
        elif chapter is None:
            return []
        else:
            v1 = int(a)
        c1 = chapter
        if b:
            if ':' in b:
                chapter, v2 = map(int, b.split(':'))
            else:
                v2 = int(b)
        else:
            v2 = v1
        if (chapter, v2) < (c1, v1):
            continue
        if places and places[-1][2] == c1 and places[-1][3] + 1 == v1:
            places[-1][2:] = [chapter, v2]  # "29, 30": one passage
        else:
            places.append([c1, v1, chapter, v2])
    return places


def split_label(runs, line):
    """The line's blue verses, if it opens with them, and the runs after them. The rest of a blue run
    after its verses ("1 Word") is the verse's words, bold."""
    blue = []
    for s in line.spans:
        if not s.text.strip() and blue:
            blue.append(s)
            continue
        if s.color != BLUE or not s.bold:
            break
        blue.append(s)
    if not [s for s in blue if s.text.strip()]:
        return None, runs
    text = ''
    for s in blue:
        text += (' ' if text and not text.endswith(' ') and not s.text.startswith(' ') and text.rstrip()[-1:] == ',' else '') + s.text
    text = SPACES.sub(' ', text)
    m = LABEL.match(text)
    if not m:
        return None, runs
    label = m[1].strip()
    rest = text[m.end():]
    after = runs_of(line, line.spans[len(blue):])
    if rest.strip():
        after = [(rest, 'b')] + after
    return label, after


# ---------------------------------------------------------------- notes, column by column


def note_columns(lines):
    """The page's note lines in reading order, each with its column's left edge: the left column top to
    bottom, then the right; lines on one baseline in a column are one line."""
    cols = [[], []]
    for l in lines:
        cols[1 if l.x0 >= 200 else 0].append(l)
    out = []
    for col in cols:
        col.sort(key=lambda l: (round(l.y0, 1), l.x0))
        merged = []
        for l in col:
            if merged and abs(l.y0 - merged[-1].y0) < 1.5:
                m = merged[-1]
                merged[-1] = Line(sorted(m.spans + l.spans, key=lambda s: s.x0), m.page)
            else:
                merged.append(l)
        edge = collections.Counter(round(l.x0) for l in merged).most_common(1)[0][0] if merged else 0
        out += [(l, edge) for l in merged]
    return out


class Notes:
    """A book's notes from its note lines in reading order: a line opening with blue verses starts a
    note; every other line goes on with the note before it, over columns and pages."""

    def __init__(self, book, vocab):
        self.book = book
        self.vocab = vocab
        self.notes = []
        self.note = None
        self.orphans = []
        self.left = None

    def line(self, l, left):
        runs = runs_of(l)
        label, rest = split_label(runs, l)
        if label is not None:
            places = parse_label(label, self.book)
            self.close()
            self.note = {'label': label, 'places': places, 'paras': [[]], 'page': l.page}
            if label.startswith('Psalm'):
                rest = [(label, 'b')] + rest  # "Psalm 9, <its words> …": the words run on
            join_runs(self.note['paras'][-1], rest, self.vocab)
            return
        if self.note is None:
            self.orphans.append((l.page, clean(l.text).strip()))
            return
        if l.x0 > left + 3 and self.note['paras'][-1]:
            self.note['paras'].append([])  # an indented line: a new paragraph in the note
        join_runs(self.note['paras'][-1], runs, self.vocab)

    def close(self):
        n, self.note = self.note, None
        if n is None:
            return
        blocks = [b for b in (paragraph(p) for p in n['paras']) if b]
        if blocks:
            self.notes.append({'label': n['label'], 'places': n['places'], 'blocks': blocks, 'page': n['page']})


# ---------------------------------------------------------------- boxes: Word Focus, culture notes, articles


END = re.compile(r'[.!?”’)…:;]\s*$')


class Flow:
    """Paragraphs from lines in reading order, a column (or a page, or a box) at a time. A paragraph
    starts at a first-line indent (from the column's edge, or from a steady edge beside a picture),
    after a gap, a bullet or a heading, or after a short line that ends a sentence; at the head of a
    column a line goes on with the paragraph before unless it is indented or that one ended."""

    def __init__(self, vocab, gap=5.5):
        self.vocab, self.gap = vocab, gap
        self.blocks, self.para = [], None
        self.prev = self.pp = None
        self.closed = True
        self.edge = 0

    def column(self, lines):
        if self.prev is not None:
            right = max(l.x1 for l in self.col)
            self.closed = self.prev.x1 < right - 15 and bool(END.search(clean(self.prev.text)))
        self.col = list(lines) or [None]
        self.col = [l for l in self.col if l is not None]
        self.edge = collections.Counter(round(l.x0) for l in self.col).most_common(1)[0][0] if self.col else 0
        self.prev = self.pp = None

    def close(self):
        if self.para:
            b = paragraph(self.para)
            if b:
                self.blocks.append(b)
        self.para = None

    def heading(self, runs):
        self.close()
        b = paragraph(runs, 'h')
        if b:
            self.blocks.append(b)
        self.closed = True
        self.pp = self.prev = None

    def line(self, l, runs, new=False):
        prev, pp = self.prev, self.pp
        text = clean(l.text)
        if self.para is None or new or re.match(r'\s*•', text):
            start = True
        elif prev is None:
            start = self.closed or 8 <= l.x0 - self.edge <= 16
        else:
            short = prev.x1 < max(l.x1, pp.x1 if pp is not None else l.x1) - 15 and bool(END.search(clean(prev.text)))
            indent = 8 <= l.x0 - prev.x0 <= 16 and (8 <= l.x0 - self.edge <= 16 or (pp is not None and abs(prev.x0 - pp.x0) < 1.5))
            start = short or indent or l.y0 - prev.y1 > self.gap
        if start:
            self.close()
            self.para = []
        join_runs(self.para, runs, self.vocab)
        self.pp, self.prev = prev, l
        self.closed = False

    def done(self):
        self.close()
        return self.blocks


def body_paragraphs(lines, vocab, heading=lambda l: False):
    """A box's lines (one column, top to bottom) as paragraphs; a heading line as a heading."""
    flow = Flow(vocab)
    flow.column(lines)
    for l in lines:
        runs = runs_of(l)
        if not runs:
            continue
        if heading(l):
            flow.heading(runs)
        else:
            flow.line(l, runs)
    return flow.done()


def feed(flow, lines, heading=None):
    """A box's lines into its paragraphs, a column at a time (a box going on over a page goes on with
    its paragraph)."""
    flow.column(lines)
    for l in lines:
        runs = runs_of(l)
        if not runs:
            continue
        if heading and heading(l):
            flow.heading(runs)
        else:
            flow.line(l, runs)


def opened(open_box, kind, record, body, vocab, heading=None):
    """A box with its title: the last of its kind is done, this one is open for a page after it."""
    closed(open_box, kind)
    flow = Flow(vocab)
    feed(flow, body, heading)
    open_box[kind] = (record, flow)


def closed(open_box, kind):
    if kind in open_box:
        record, flow = open_box.pop(kind)
        record['blocks'] = record['blocks'] + flow.done()


def sized(lines, low, high):
    """The lines set in a box's own text size (a chart's cells in the same colour are not)."""
    return [l for l in lines if note_or_body(l) and low <= l.first.size <= high]


STRONGS = re.compile(r'Strong[’\']s\s*#\s*((?:\d+\s*[;,]\s*#?\s*)*\d+)')  # "#1111; 2222", "#3333; #4444"


def flat(lines):
    return re.sub(r'\s+', ' ', ' '.join(clean(l.text).strip() for l in lines)).strip()


# The end of a Word Focus heading: its Strong's number(s), "Strong’s #1111; 2222".
DONE = re.compile(r'Strong[’\']s\s*#\s*(?:\d+\s*[;,]\s*#?\s*)*\d+\s*$')
RAW_STRONGS = re.compile(r'Strong[’\']s[\s\u2000-\u200a\xa0]*#[\s\u2000-\u200a\xa0]*(?:\d+[;,][\s\u2000-\u200a\xa0]*#?[\s\u2000-\u200a\xa0]*)*\d+')
LANGUAGES = re.compile(r'\((Heb|Gk|Aram)\.')


def cut(l, at):
    """A line cut at a character of its text: the Lines before and after (None if nothing is written)."""
    before, after, n = [], [], 0
    for s in l.spans:
        if n + len(s.text) <= at:
            before.append(s)
        elif n >= at:
            after.append(s)
        else:
            k, a, b = at - n, Span.__new__(Span), Span.__new__(Span)
            for name in Span.__slots__:
                setattr(a, name, getattr(s, name))
                setattr(b, name, getattr(s, name))
            a.text, b.text = s.text[:k], s.text[k:]
            a.x1 = b.x0 = s.x0 + (s.x1 - s.x0) * k / max(len(s.text), 1)
            before.append(a)
            after.append(b)
        n += len(s.text)
    written = lambda spans: Line(spans, l.page) if any(s.text.strip() for s in spans) else None
    return written(before), written(after)


def word_focus(lines, vocab):
    """A Word Focus box: its word (white), the line naming its Hebrew or Greek word, passages and
    Strong's number(s) ("(Gk. …) (…) Strong’s #1111; 2222", over a line or a few, sometimes two
    words: "…#3333; (Gk. madeos) … #4444"), and its text, which may start on the heading's last line.
    A box on two or three words ("Peter" and "rock") has each word with its line, then their text."""
    entries, body = [], []
    for l in lines:
        if l.first.color == WHITE:
            if entries and not entries[-1]['head']:
                entries[-1]['title'].append(l)  # a word over two lines
            elif not body:
                entries.append({'title': [l], 'head': []})
            continue
        e = entries[-1] if entries and not body else None
        info = flat(e['head']) if e else ''
        if e and not DONE.search(info) and (info or clean(l.text).lstrip().startswith('(')) and len(e['head']) < 5:
            # The heading ends at its last Strong's number; the text may go on from there on this line.
            raw = ' '.join(h.text for h in e['head'])
            joined = (raw + ' ' if raw else '') + l.text
            ends = [m.end() - len(joined) + len(l.text) for m in RAW_STRONGS.finditer(joined)]
            ends = [x for x in ends if 0 < x < len(l.text)]
            rest = l.text[ends[-1]:] if ends else ''
            if ends and rest.strip() and not re.match(r'[\s\u2000-\u200a\xa0]*[;,(]', rest):
                head, more = cut(l, ends[-1])
                if head:
                    e['head'].append(head)
                if more:
                    body.append(more)
                continue
            e['head'].append(l)
            continue
        body.append(l)
    words = []
    for e in entries:
        info = re.sub(r'Strong[’\']s\s+#', 'Strong’s #', flat(e['head']))
        langs = list(LANGUAGES.finditer(info))
        lang = langs[0] if langs else None
        numbers = []
        for m in STRONGS.finditer(info):
            near = [x for x in langs if x.start() < m.start()]
            prefix = 'G' if near and near[-1][1] == 'Gk' else 'H'
            numbers += [f'{prefix}{int(n):04d}' for n in re.findall(r'\d+', m[1])]
        head_runs = []
        for l in e['head']:
            join_runs(head_runs, runs_of(l), vocab)
        if len(entries) > 1 and head_runs:
            head_runs = [(flat(e['title']), 'b'), (' ', '')] + head_runs  # which word this line is
        words.append({'word': flat(e['title']), 'info': info, 'strongs': numbers,
                      'language': {'Heb': 'Hebrew', 'Gk': 'Greek', 'Aram': 'Aramaic'}.get(lang[1]) if lang else None,
                      'block': paragraph(head_runs) if head_runs else None})
    return {'title': '; '.join(w['word'] for w in words), 'info': '; '.join(w['info'] for w in words if w['info']),
            'language': next((w['language'] for w in words if w['language']), None),
            'strongs': list(dict.fromkeys(n for w in words for n in w['strongs'])),
            'words': [{k: w[k] for k in ('word', 'info', 'strongs')} for w in words],
            'blocks': [w['block'] for w in words if w['block']]}, body


def culture_note(lines):
    """A Bible Times & Culture Note: its label (white) left off, its title (Gotham-Bold 9), its text."""
    lines = [l for l in lines if l.first.color != WHITE]
    title = [l for l in lines if l.first.font.startswith('Gotham-Bold')]
    body = [l for l in lines if not l.first.font.startswith('Gotham') and note_or_body(l)]
    return {'title': re.sub(r'\s+', ' ', ' '.join(clean(l.text).strip() for l in title)).strip(), 'blocks': []}, body


def note_or_body(l):
    """Text, not a caption (Gotham-Book), a credit (EspritStd) or a chart's words (condensed)."""
    f = l.first
    return f.font.startswith('MyriadPro-') and 'Cn' not in f.font and 'Cond' not in f.font


def article_heading(l):
    """A heading inside an article: a line set wholly in bold."""
    written = [s for s in l.spans if s.text.strip()]
    return all(s.bold for s in written) and len(clean(l.text).strip()) < 80


# ---------------------------------------------------------------- introductions and essays


OUTLINE = re.compile(r'^\s*(?:[IVXL]+|[A-Z]|\d+|[a-z])\.\t')


def read_intro(pages, vocab):
    """An introduction's pages as blocks: its headings (olive, run in or on a line of their own), its
    paragraphs, its outline a line an item; the time line (in white boxes), captions, credits and the
    book's name over it left off."""
    flow = Flow(vocab, gap=6)
    for lines in pages:
        lines = [l for l in lines if l.box is None or l.box[1] not in ('white', 'grey')]
        lines = [l for l in lines if l.first.font.startswith(('MyriadPro-', 'Gotham-Bold'))
                 and 'Cn' not in l.first.font and l.first.size >= 8 and l.first.color in (INK, OLIVE)
                 and l.first.size < 20]
        lines.sort(key=lambda l: (round(l.y0, 1), l.x0))
        flow.column([l for l in lines if not all(s.bold for s in l.spans if s.text.strip())])
        for l in lines:
            runs = runs_of(l)
            # A run-in heading ("Author and Background <the paragraph's words> …"): the olive spans first.
            if l.spans[0].color == OLIVE or (not l.spans[0].text.strip() and l.first.color == OLIVE):
                n = 0
                while n < len(l.spans) and (l.spans[n].color == OLIVE or not l.spans[n].text.strip()):
                    n += 1
                flow.heading(runs_of(l, l.spans[:n]))
                runs = runs_of(l, l.spans[n:]) if n < len(l.spans) else []
                if runs and clean(''.join(t for t, _ in runs)).strip():
                    flow.line(l, runs, new=True)
                continue
            if all(s.bold for s in l.spans if s.text.strip()) and len(clean(l.text).strip()) < 60:
                flow.heading(runs)
                continue
            outline = bool(OUTLINE.match(l.text))
            flow.line(l, runs, new=outline or bool(flow.prev and OUTLINE.match(flow.prev.text)))
    return flow.done()


def read_essay(pages, vocab):
    """A front-matter essay: its body text (EspritStd or MyriadPro, 7.5 to 11.5 points), its headings
    bold, a column at a time; its page title and running heads left off."""
    flow = Flow(vocab, gap=6)
    for lines in pages:
        lines = [l for l in lines if l.first.color != WHITE and 7.5 <= l.first.size <= 11.5
                 and l.first.font.startswith(('EspritStd', 'MyriadPro', 'Gotham-Bold'))]
        mid = 229.5
        two = sum(1 for l in lines if l.x1 < mid + 5) > 5 and sum(1 for l in lines if l.x0 > mid - 25) > 5
        cols = [[l for l in lines if not (two and l.x0 > mid - 25)], [l for l in lines if two and l.x0 > mid - 25]]
        for col in cols:
            if not col:
                continue
            col.sort(key=lambda l: (round(l.y0, 1), l.x0))
            flow.column(col)
            for l in col:
                runs = runs_of(l)
                if all(s.bold for s in l.spans if s.text.strip()) and len(clean(l.text).strip()) < 80:
                    flow.heading(runs)
                else:
                    flow.line(l, runs, new=bool(re.match(r'\s*\d+\.\s', clean(l.text))))
    return flow.done()


# ---------------------------------------------------------------- the whole


def plain_blocks(blocks):
    return '\n\n'.join(words(b['s']).strip() for b in blocks if words(b['s']).strip())


def extract(path, fitz, only=None, log=print):
    doc = fitz.open(path)
    toc = {title: page for level, title, page in doc.get_toc()}
    starts = [(b, toc[b]) for b in BOOKS]
    ends = {b: (starts[i + 1][1] - 1 if i + 1 < len(starts) else toc[BACK] - 1) for i, (b, _) in enumerate(starts)}
    # The New Testament's title page and the harmony of the Gospels sit between Malachi and Matthew.
    ends['Malachi'] = min(ends['Malachi'], toc.get('The New Testament', ends['Malachi'] + 1) - 1)

    vocab = Vocabulary()
    pages = {}
    wanted = set(range(1, toc[BACK]))
    if only:
        wanted = {p for b in only for p in range(toc[b], ends[b] + 1)} | {p for e in ESSAYS for p in range(toc[e], toc[e] + 6)}
    for pno in sorted(wanted):
        page = doc[pno - 1]
        lines = page_lines(page, fitz)
        vocab.add_page('\n'.join(l.text for l in lines))
        rects = boxes(page)
        for l in lines:
            l.box = box_of(l, rects)
        pages[pno] = (lines, running_head(page, fitz), rects)

    # The front matter's essays: each from its outline page to the next outline entry.
    marks = sorted(p for _, p in toc.items())
    essays = []
    for title in ESSAYS:
        first = toc[title]
        last = min(p for p in marks if p > first) - 1
        texts = [pages[p][0] for p in range(first, last + 1) if p in pages]
        blocks = read_essay(texts, vocab)
        if blocks:
            essays.append({'group': 'essay', 'title': title, 'book': None, 'blocks': blocks})

    books, words_, articles, culture = [], [], [], []
    problems = collections.defaultdict(list)
    for book, first in starts:
        if only and book not in only:
            continue
        last = ends[book]
        notes = Notes(book, vocab)
        intro_pages, in_intro = [], True
        open_box = {}
        for pno in range(first, last + 1):
            lines, head, rects = pages[pno]
            if in_intro and (has_bible(lines) and 'INTRODUCTION' not in head):
                in_intro = False
            if in_intro:
                intro_pages.append(lines)
                continue
            # The notes: lines in the notes' face outside every box.
            noted = [l for l in lines if l.box is None and note_font(l.first)]
            for l, edge in note_columns(noted):
                notes.line(l, edge)
            # The boxes, top to bottom and left to right; one without its title goes on from the last.
            groups = collections.OrderedDict()
            for l in lines:
                if l.box and l.box[1] in ('word', 'culture', 'article', 'band'):
                    r, kind = l.box
                    if kind == 'band':
                        # An article's title band: its article is the beige box under it.
                        under = [(rr, k) for rr, k in rects if k == 'article' and rr[1] <= r[3] + 2
                                 and rr[3] > r[3] and rr[0] <= r[0] + 2]
                        if under:
                            r, kind = under[0]
                        else:
                            kind = 'article'
                    groups.setdefault((kind, r), []).append(l)
            for (kind, r), ls in sorted(groups.items(), key=lambda g: (g[0][1][0] > 200, g[0][1][1])):
                ls.sort(key=lambda l: (round(l.y0, 1), l.x0))
                if kind == 'word':
                    if any(l.first.color == WHITE for l in ls):
                        w, body = word_focus(ls, vocab)
                        w.update(book=book, page=pno)
                        words_.append(w)
                        opened(open_box, 'word', w, body, vocab)
                    elif open_box.get('word') and sized(ls, 7.0, 7.3):
                        feed(open_box['word'][1], sized(ls, 7.0, 7.3))
                        problems['word focus continued'].append(pno)
                    else:
                        problems['word focus box with no title'].append(pno)
                elif kind == 'culture':
                    c, body = culture_note(ls)
                    if c['title']:
                        c.update(group='culture', book=book, page=pno)
                        culture.append(c)
                        opened(open_box, 'culture', c, body, vocab)
                    elif open_box.get('culture') and sized(body, 7.2, 7.4):
                        feed(open_box['culture'][1], sized(body, 7.2, 7.4))
                        problems['culture note continued'].append(pno)
                else:
                    title = [l for l in ls if l.first.color == WHITE and l.first.font.startswith('Gotham-Bold')]
                    body = [l for l in ls if l.first.color != WHITE and note_or_body(l)]
                    if title:
                        a = {'group': 'article', 'title': re.sub(r'\s+', ' ', ' '.join(clean(l.text).strip() for l in title)).strip(),
                             'book': book, 'page': pno, 'blocks': []}
                        articles.append(a)
                        opened(open_box, 'article', a, body, vocab, article_heading)
                    elif open_box.get('article') and sized(body, 7.7, 8.2):
                        feed(open_box['article'][1], sized(body, 7.7, 8.2), article_heading)
                        problems['article continued'].append(pno)
        for kind in list(open_box):
            closed(open_box, kind)
        notes.close()
        intro = read_intro(intro_pages, vocab)
        books.append({'book': book, 'intro': intro, 'notes': notes.notes, 'orphans': notes.orphans,
                      'pages': [first, last]})
    data = {'title': 'The NKJV Study Bible', 'books': books, 'articles': essays + articles + culture,
            'words': words_, 'problems': dict(problems)}
    data['_kept'] = vocab.kept
    return data


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    x = sub.add_parser('extract', help='read the PDF into nkjv.json')
    x.add_argument('pdf', type=Path, nargs='?', default=PDF)
    x.add_argument('--out', type=Path, default=OUT)
    x.add_argument('--books', help='only these books, comma-separated (to check the reading)')
    x.add_argument('--verbose', action='store_true', help='also list notes with no verses and lines before a book’s first note')
    args = parser.parse_args(argv)
    repo = Path(__file__).resolve().parents[1]
    if args.out.resolve() == repo or repo in args.out.resolve().parents:
        parser.error(f'--out {args.out} is inside the repository: the extract is the book’s text, kept out of Git')
    try:
        import pymupdf as fitz
    except ImportError:
        import fitz
    data = extract(args.pdf, fitz, only=args.books.split(',') if args.books else None)
    kept = data.pop('_kept')
    print(f'{"book":<16} {"notes":>6} {"no verses":>9} {"intro chars":>12}')
    total = unplaced = 0
    for b in data['books']:
        none = sum(1 for n in b['notes'] if not n['places'])
        total += len(b['notes'])
        unplaced += none
        print(f'{b["book"]:<16} {len(b["notes"]):>6} {none:>9} {len(plain_blocks(b["intro"])):>12}')
    groups = collections.Counter(a['group'] for a in data['articles'])
    print(f'{total:,} notes ({unplaced} with no verses), {groups["article"]} articles, {groups["culture"]} culture notes, '
          f'{groups["essay"]} essays, {len(data["words"])} Word Focus studies '
          f'({sum(1 for w in data["words"] if w["strongs"])} with Strong’s numbers)')
    print('problems:', data['problems'])
    if args.verbose:
        for b in data['books']:
            for n in b['notes']:
                if not n['places']:
                    print('no verses:', b['book'], n['page'], n['label'])
            for o in b['orphans']:
                print('before the first note:', b['book'], o[0], o[1][:60])
        print('hyphens kept at line breaks:', ', '.join(f'{w} ({n})' for w, n in sorted(kept.items())))
    for b in data['books']:
        b.pop('orphans', None)
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / 'nkjv.json').write_text(json.dumps(data, ensure_ascii=False, indent=0), encoding='utf-8')
    print(f'Wrote {args.out / "nkjv.json"}')
    missing = [b['book'] for b in data['books'] if not b['notes'] or not b['intro']]
    if args.books:
        return 0
    if missing:
        print('Books missing notes or an introduction:', ', '.join(missing), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
