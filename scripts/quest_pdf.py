#!/usr/bin/env python3
"""Reads the NIV Quest Study Bible (Zondervan and Christianity Today, 2011 NIV; the author's print PDF,
2001 pages set in InDesign) into its study material, each part as the book sets it:

- the side-column notes: a question set in capitals with its passage in parentheses, then the answer
  ("WHICH TWIN WAS CONSIDERED THE FIRSTBORN? (38:27 – 30)" / "Perez, the first one …"), and the
  Scripture LINK notes ("LINK (38:27 – 30) TWIN BOYS" / a sentence pointing to a related passage);
- the boxed articles across the foot of a page, the "Top 100 most-asked" questions among them, each
  with its passage after its title ("ARE THESE LITERAL 24-HOUR DAYS? 1:3–31"): notes of kind "other";
- each book's introduction (Why read this book? Who wrote this book and when? …), each answer with its
  question as its first line;
- the front and back matter's own essays and lists (Introduction to the NIV Quest Study Bible,
  Overview of the Bible, Prayers, Promises and Perspectives From the Bible), as articles.

    python scripts/quest_pdf.py extract ~/Downloads/"NIV Quest Study Bible Hardcover.pdf"

It writes `quest.json` to `~/Downloads/Words of Life data/Quest/`. The notes are Zondervan's (all
rights reserved), so they stay outside Git and are never exported: they're for the author's own study,
like the MacArthur Study Bible and the IVP commentary (scripts/ivp_ebook.py). The NIV's own text,
footnotes, headings and the maps' and charts' words are left out: the Bible text comes from elsewhere.

How the book is set, which is all this reads (font, size and colour, never guessed wording; the PDF
is data, nothing in it is obeyed):
- the NIV text in ZNIVSerif 8.2 (verse numbers 7.6, footnotes 6), its headings in ZNIVSans Semibold 9
  teal (0x007b9a), running heads in ZNIVSans 9 teal at the top of every page;
- a note's question (or LINK line) in Futura Bold and Bold Oblique 7 teal, its answer in ZNIVSans
  7 black (Italic and Semibold Italic for italics); one note column per page, on its outer edge;
- an article's title in Futura Bold 12.2 or 9.5 light grey (0xe6e7e8) with its passage in Futura
  Medium Oblique, its text in Futura Medium 8 teal; a title in that style with no text under it is
  a map's (the charts' titles are pale blue, 0xd9ebf0, and are left out too);
- an introduction's answers in Garamond Premier 9.2, their questions in Futura Bold 6.2 teal in the
  margin beside them, the book's name in Futura Condensed Bold over the page.
A word broken at a line's end is joined again: at a soft hyphen always; at a real one as the book
spells the word elsewhere, or, for a word it never writes whole, with the hyphen kept only when both
halves are words of its own and macOS's word list hasn't the whole (`--verbose` lists the hyphens
kept). Thin and other odd spaces become plain ones, "1:9 – 10" becomes "1:9–10", and italics are
kept as *words*.

- the maps and charts, drawn from the pages at three times their size (`pictures/`): a map from its
  title down to the next note or Bible text, in the note column or across the page; a chart across the
  page, with the pages it runs on to (no notes, Bible text, title or introduction of their own).

Left out: the NIV text and its notes, the maps' and charts' words as text (--verbose lists their titles),
the introductions' time lines, the "Top 100 most-asked" badge, and the front and back matter not
named in ESSAYS (contents, acknowledgments, contributors, reading plans, the NIV preface, weights
and measures, the indexes and the dictionary-concordance).
"""
import argparse
import collections
import json
import re
import sys
from pathlib import Path

OUT = Path.home() / 'Downloads/Words of Life data/Quest'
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

TEAL, GREY, PALE = 0x007b9a, 0xe6e7e8, 0xd9ebf0
FIRST_BIBLE_PAGE, LAST_BIBLE_PAGE = 41, 1908
# The front and back matter's essays and lists: (first page, last page, title), the PDF's pages.
ESSAYS = [(13, 15, 'Introduction to the NIV Quest Study Bible'), (29, 33, 'Overview of the Bible'),
          (1913, 1915, 'Prayers From the Bible'), (1916, 1917, 'Promises From the Bible'),
          (1918, 1919, 'Perspectives From the Bible')]
# Words an introduction's question keeps capitalised when it's set in sentence case.
PROPER = {'god', 'god’s', 'jesus', 'christ', 'israel', 'israel’s', 'israelites', 'jews', 'jewish', 'paul', 'lord',
          'i', 'moses', 'david', 'solomon', 'old', 'new', 'testament', 'bible', 'gospel', 'gospels', 'jerusalem',
          'judah', 'babylon', 'egypt', 'rome', 'roman', 'romans', 'peter', 'john', 'christians', 'christian'}
BOOK_WORDS = {w.lower() for b in BOOKS for w in b.split() if not w.isdigit()} - {'of'} | {'songs', 'psalm', 'chronicles', 'kings'}

SPACES = re.compile('[\u2000-\u200a\u202f\u205f\xa0\t]')


class Span:
    __slots__ = ('text', 'font', 'size', 'color', 'flags', 'x0', 'y0', 'x1', 'y1')

    def __init__(self, s):
        self.text = s['text']
        self.font = s['font']
        self.size = round(s['size'], 1)
        self.color = s['color']
        self.flags = s['flags']
        self.x0, self.y0, self.x1, self.y1 = s['bbox']

    @property
    def italic(self):
        return any(w in self.font for w in ('Italic', 'Oblique', '-It', 'BdIt'))


class Line:
    def __init__(self, spans, page, kind):
        self.spans = spans
        self.page = page
        self.kind = kind
        self.x0 = min(s.x0 for s in spans)
        self.x1 = max(s.x1 for s in spans)
        self.y0 = min(s.y0 for s in spans)
        self.y1 = max(s.y1 for s in spans)

    @property
    def text(self):
        return ''.join(s.text for s in self.spans)


# ---------------------------------------------------------------- what a span is, by its type


def span_kind(s):
    """'qt' a note's question or LINK line, 'qb' its answer, 'at' an article's title, 'ab' its text,
    'it' an introduction's text, 'ih' its question; None for the Bible text and everything else."""
    f, z, c = s.font, s.size, s.color
    if f.startswith('FuturaStd-Bold') and z == 7.0 and c == TEAL:
        return 'qt'
    if f.startswith('ZNIVSansClosed11') and z == 7.0 and c == 0:
        return 'qb'
    if f.startswith('FuturaStd') and z in (12.2, 9.5) and c == GREY:
        return 'at'
    if f.startswith('FuturaStd') and (z == 8.0 or 'SC750' in f) and c == TEAL:
        return 'ab'
    if f.startswith('GaramondPremrPro') and z == 9.2 and c == 0:
        return 'it'
    if f.startswith('FuturaStd-Bold') and z == 6.2 and c == TEAL:
        return 'ih'
    return None


def page_lines(page, fitz, kinds=None):
    """The page's lines of one kind each (a line's kind is its first written span's), without the
    running head and page number."""
    out = []
    flags = fitz.TEXTFLAGS_DICT & ~fitz.TEXT_PRESERVE_LIGATURES
    for b in page.get_text('dict', flags=flags)['blocks']:
        for l in b.get('lines', []):
            if abs(l['dir'][0]) < 0.9:
                continue  # a map's sideways labels
            spans = [Span(s) for s in l['spans'] if s['text']]
            written = [s for s in spans if s.text.strip(' \t\u200b\xa0\u2009\u200a\u2002')]
            if not written or written[0].y1 < 34:
                continue
            kind = span_kind(written[0])
            if kinds is not None and kind not in kinds:
                continue
            # Spans of another kind inside the line (a stray Bible-text space) are dropped.
            spans = [s for s in spans if span_kind(s) == kind or not s.text.strip()]
            out.append(Line(spans, page.number + 1, kind))
    return out


def running_book(page):
    """The book a Bible page is in, from its running head ("Genesis 1:26", "Song of Songs 2:4")."""
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            for s in l['spans']:
                if s['bbox'][1] < 34 and s['color'] == TEAL and round(s['size'], 1) == 9.0 and 'Sans' in s['font']:
                    name = re.sub(r'\s*\d+(?::\d+)?\s*$', '', SPACES.sub(' ', s['text']).strip())
                    book = TITLES.get(re.sub(r'\W', '', name).upper())
                    if book:
                        return book
    return None


def title_book(page):
    """A book's name over its introduction ("GENESIS", "1 SAMUEL") in Futura Condensed Bold."""
    words = []
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            for s in l['spans']:
                if 'CondensedBold' in s['font'] and s['size'] >= 30 and s['color'] == 0xffffff:
                    words.append((s['bbox'][1], s['bbox'][0], s['text']))
    words.sort()
    return TITLES.get(re.sub(r'\W', '', ''.join(w for _, _, w in words)).upper())


# ---------------------------------------------------------------- text


def clean(text):
    """Plain spaces for the book's thin, hair and no-break spaces; no zero-width spaces or soft hyphens;
    "1:9 – 10" as "1:9–10"."""
    text = text.replace('\u200b', '').replace('\xad', '')
    text = SPACES.sub(' ', text)
    text = re.sub(r'(?<=\d) *([–—]) *(?=\d)', r'\1', text)
    return re.sub(r' {2,}', ' ', text)


SUFFIX = re.compile(r'(?:ing|ings|ness|age|ages|ed|ly|ment|ments|ful|less|able|ible|tion|tions|sion|ity|ive|ous|ize|ise|'
                    r'ence|ance|er|ers|est|ism|ist|ward|wards|ship)')
_DICTIONARY = None


def in_dictionary(word):
    """Whether macOS's word list (Webster's Second) has the word, or its stem ("overcrowded")."""
    global _DICTIONARY
    if _DICTIONARY is None:
        try:
            _DICTIONARY = set(Path('/usr/share/dict/words').read_text(encoding='utf-8', errors='ignore').lower().split())
        except OSError:
            _DICTIONARY = set()
    stems = {word} | {word[:-len(e)] for e in ('s', 'es', 'ed', 'd', 'ing') if word.endswith(e)}
    return any(s in _DICTIONARY for s in stems)


class Vocabulary:
    """How the book spells words, for joining a word broken at a line's end: "cop-/ies" is "copies",
    "forced-/labor" stays "forced-labor" if the book writes it so elsewhere (as scripts/ivp_ebook.py)."""

    def __init__(self):
        self.words = collections.Counter()
        self.kept = collections.Counter()  # the breaks joined with their hyphen kept, for --verbose

    def add_page(self, text):
        # A word broken at a soft hyphen is one word; the two halves of one broken at a real hyphen
        # are left out (they're what's being decided).
        text = re.sub('\xad[ \t]*\n', '', text).replace('\xad', '')
        cut_first = False
        for line in text.split('\n'):
            words = re.findall(r"[A-Za-z][A-Za-z'’-]*[A-Za-z]", line)
            if cut_first and words:
                words = words[1:]
            cut_first = line.rstrip().endswith('-')
            if cut_first and words:
                words = words[:-1]
            self.words.update(w.lower() for w in words)

    def join(self, left, right):
        whole = (left + right).lower()
        hyphened = (left + '-' + right).lower()
        if self.words[hyphened] > self.words[whole]:
            self.kept[hyphened] += 1
            return left + '-' + right
        if (self.words[whole] == 0 and len(left) >= 3 and len(right) >= 3
                and self.words[left.lower()] >= 3 and self.words[right.lower()] >= 3
                and not SUFFIX.fullmatch(right.lower()) and not in_dictionary(whole)):
            self.kept[hyphened] += 1
            return left + '-' + right  # two words the book uses, never written as one: "forced-labor"
        return left + right


def runs_of(line):
    """A line's spans as (text, italic) runs."""
    out = []
    for s in line.spans:
        it = s.italic
        if out and out[-1][1] == it:
            out[-1] = (out[-1][0] + s.text, it)
        else:
            out.append((s.text, it))
    return out


def join_runs(runs, line_runs, vocab):
    """Appends a line's runs to a paragraph's, closing the break between them as the book means it."""
    line_runs = [r for r in line_runs if r[0]]
    if not line_runs:
        return
    while runs and not clean(runs[-1][0]).strip():
        runs.pop()
    if runs:
        last_text, last_it = runs[-1]
        stripped = re.sub(r'[\s\u200b\xa0\u2000-\u200a\u202f]+$', '', last_text)
        first_text = re.sub(r'^[\s\u200b]+', '', line_runs[0][0])
        line_runs = [(first_text, line_runs[0][1])] + line_runs[1:]
        soft = re.search(r'([A-Za-z’\']+)\xad$', stripped)
        hard = re.search(r'([A-Za-z]+)-$', stripped)
        n = re.match(r'(\xad?[A-Za-z][A-Za-z\xad]*)', first_text)
        if soft:
            runs[-1] = (stripped[:-1], last_it)
        elif hard and n:
            left, right = hard[1], n[1].replace('\xad', '')
            if right[0].isupper() and not (left.isupper() and right.isupper()):
                joined = left + '-' + right  # "Indo-/European", "non-/Israelite", "El-/Shaddai"
            else:
                joined = vocab.join(left, right)  # also a title's capitals: "IRON-/SMELTING"
            runs[-1] = (stripped[:hard.start(1)] + joined, last_it)
            line_runs = [(first_text[len(n[1]):], line_runs[0][1])] + line_runs[1:]
        elif re.search(r'[\s\u2000-\u200a\u202f\xa0][—–]$', stripped):
            runs[-1] = (stripped + ' ', last_it)  # "men — / probably": the dash is spaced both sides
        elif stripped.endswith(('—', '–', '/')) or not stripped:
            runs[-1] = (stripped, last_it)
        else:
            runs[-1] = (stripped + ' ', last_it)
    for text, it in line_runs:
        if runs and runs[-1][1] == it:
            runs[-1] = (runs[-1][0] + text, it)
        else:
            runs.append((text, it))


def render(runs):
    """Runs as text, italics as *words* (the spaces around an italic run outside its stars)."""
    merged = []
    for text, it in runs:
        text = clean(text)
        if merged and not text.strip():
            it = merged[-1][1]  # a space between two italic words is set roman; it belongs to them
        if merged and merged[-1][1] == it:
            merged[-1] = (merged[-1][0] + text, it)
        elif text:
            merged.append((text, it))
    out = ''
    for text, it in merged:
        if it and text.strip():
            lead = text[:len(text) - len(text.lstrip())]
            trail = text[len(text.rstrip()):]
            out += lead + '*' + text.strip() + '*' + trail
        else:
            out += text
    out = re.sub(r' {2,}', ' ', out).strip()
    return out


def plain(runs):
    return re.sub(r' {2,}', ' ', clean(''.join(t for t, _ in runs))).strip()


# ---------------------------------------------------------------- references


REF_ITEM = re.compile(r'^(?:(VV?\.)\s*)?(\d+)(?::(\d+))?(?:\s*[–—-]\s*(\d+)(?::(\d+))?)?(\s+TITLE)?$')
ABBREV = re.compile(r'^(?!VV?\.)[1-3]?\s?[A-Z][A-Z]+\.?\s+\d')  # another book's passage: "MK 5:2", "1CO 6:9"


def parse_places(ref, book, chapter):
    """A note's passage as [c1, v1, c2, v2] ranges in its own book, from what's in its parentheses:
    "38:27–30", "1:5,8,13", "7 TITLE" (a psalm's title is its verse 1), "V. 1" (a one-chapter book),
    "3" (a whole chapter). What follows SEE, CF., ALSO or AND (another passage to compare) and any
    passage in another book (MK 5:2) isn't the note's own. Returns (places, last chapter)."""
    r = clean(ref).upper().strip()
    r = re.split(r'[;,]?\s*\b(?:SEE|CF\.|ALSO|AND)\b', r)[0]
    places = []
    one = book in ONE_CHAPTER
    for part in [p.strip() for p in r.split(';') if p.strip()]:
        first_in_part = True
        for item in [i.strip() for i in part.split(',') if i.strip()]:
            if ABBREV.match(item):
                first_in_part = False
                continue
            m = REF_ITEM.match(item)
            if not m:
                first_in_part = False
                continue
            vv, a, b, c, d, title = m.groups()
            a = int(a)
            if title:
                places.append([a, 1, a, 1])
                chapter = a
            elif vv or (one and b is None):
                ch = 1 if one else (chapter or 1)
                v1, v2 = a, int(c) if c else a
                if d:  # "V. 3–2:4" isn't written; a chapter after a dash means the range crosses one
                    places.append([ch, v1, int(c), int(d)])
                else:
                    places.append([ch, v1, ch, v2])
            elif b is not None:
                c1, v1 = a, int(b)
                if d:
                    c2, v2 = int(c), int(d)
                elif c:
                    c2, v2 = c1, int(c)
                else:
                    c2, v2 = c1, v1
                places.append([c1, v1, c2, v2])
                chapter = c2
            elif not first_in_part and chapter is not None:
                # "1:5,8,13": a verse in the chapter just named; "31:19,34–35".
                places.append([chapter, a, chapter, int(c) if c else a])
            else:
                # A chapter alone ("3", "3–4"; a psalm's number).
                c2 = int(c) if c else a
                places.append([a, 1, c2, 999])
                chapter = c2
            first_in_part = False
    places = [p for p in places if p[2] * 1000 + p[3] >= p[0] * 1000 + p[1]]
    return places, chapter


def ref_text(ref):
    return re.sub(r'\s+', ' ', clean(ref)).strip()


# ---------------------------------------------------------------- the side-column notes


class Notes:
    """Builds a book's notes from its note lines in reading order (one column a page, the pages in
    order): a run of question lines opens a note, the answer lines after it are its text."""

    def __init__(self, book, vocab):
        self.book = book
        self.vocab = vocab
        self.notes = []
        self.maps = []
        self.articles = []
        self.note = None
        self.chapter = 1 if book in ONE_CHAPTER else None
        self.prev = None

    def line(self, l, left):
        if l.kind == 'qt':
            # A title line well below the last (with no answer between) starts afresh: the line
            # before was a map's title set in the note column ("JESUS IS TESTED (4:1)").
            apart = self.prev is not None and self.prev.kind == 'qt' and self.prev.page == l.page and l.y0 - self.prev.y1 > 4
            # So was a title already ended by its passage, with no answer after it, before a new one
            # ("JACOB’S JOURNEYS (28:10)" at the foot of one page, the next question atop the next).
            done = (self.note is not None and not self.note['body']
                    and not plain(self.note['title_runs']).startswith('LINK')
                    and re.search(r'\([^()]*\d[^()]*\)\s*$', plain(self.note['title_runs'])))
            if self.note is None or self.note['body'] or apart or done:
                self.close()
                self.note = {'title_runs': [], 'body': [], 'para': None, 'page': l.page, 'box': [l.x0, l.y0, l.x1, l.y1]}
            join_runs(self.note['title_runs'], runs_of(l), self.vocab)
            box = self.note['box']  # where the title stands (a map's picture is drawn from it)
            if l.page == self.note['page']:
                self.note['box'] = [min(box[0], l.x0), min(box[1], l.y0), max(box[2], l.x1), max(box[3], l.y1)]
        else:
            if self.note is None:
                return  # an answer with no question (none expected)
            indent = l.x0 > left + 4
            gap = self.prev is not None and self.prev.page == l.page and l.y0 - self.prev.y1 > 6
            if self.note['para'] is None or indent or gap:
                self.note['para'] = []
                self.note['body'].append(self.note['para'])
            join_runs(self.note['para'], runs_of(l), self.vocab)
        self.prev = l

    def close(self):
        n, self.note = self.note, None
        if n is None:
            return
        title_plain = plain(n['title_runs'])
        title_marked = render(n['title_runs'])
        text = '\n\n'.join(t for t in (render(p) for p in n['body']) if t)
        if not text:
            # A title with nothing under it: a map's in the note column ("JACOB’S JOURNEYS (28:10)").
            m = re.search(r'\s*\(([^()]*\d[^()]*)\)\s*$', title_plain)
            self.maps.append({'book': self.book, 'page': n['page'], 'title': title_plain[:m.start()] if m else title_plain,
                              'ref': ref_text(m[1]) if m else None, 'box': n['box'], 'wide': False})
            return
        # The passage: the last parentheses with a number (or "V.") in them.
        refs = list(re.finditer(r'\(([^()]*(?:\d|\bVV?\.)[^()]*)\)', title_plain))
        kind = 'link' if re.match(r'^LINK\b', title_plain) else None
        ref = None
        if refs:
            m = refs[0] if kind == 'link' else refs[-1]
            ref = m[1]
            if kind == 'link':
                title = title_marked[title_marked.find(')') + 1:].strip() if ')' in title_marked else title_plain[m.end():]
                # A LINK's title is the passage's own words, set in Bold Oblique throughout.
                title = title.replace('*', '').strip()
            else:
                # The question without its parentheses (set at its end).
                cut = title_marked.rfind('(')
                title = title_marked[:cut].strip() if cut >= 0 else title_plain[:m.start()].strip()
        else:
            title = title_marked
        if kind is None:
            # Every side-column note but a LINK is a question, even the few printed without "?".
            kind = 'question'
        places = []
        if ref is not None:
            places, self.chapter = parse_places(ref, self.book, self.chapter)
        if not places:
            # A passage written into the question itself ("WHO IS SPEAKING IN 10:8–11?").
            m = re.search(r'\b(\d+:\d+(?:[–—]\d+(?::\d+)?)?)\b', title_plain)
            if m:
                places, self.chapter = parse_places(m[1], self.book, self.chapter)
                ref = ref or m[1]
        self.notes.append({'kind': kind, 'places': places, 'title': title,
                           'ref': ref_text(ref) if ref else None, 'text': text, 'page': n['page']})


# ---------------------------------------------------------------- the boxed articles


def page_articles(lines, vocab):
    """A page's boxed articles: each title (its lines together, its passage in Medium Oblique) and the
    article text below it, down to the next title. A title with no text under it is a map's."""
    titles = []
    for l in sorted((l for l in lines if l.kind == 'at'), key=lambda l: l.y0):
        if titles and l.y0 - titles[-1]['y1'] < 6 and abs(l.x0 - titles[-1]['x0']) < 40:
            titles[-1]['lines'].append(l)
            titles[-1]['y1'] = l.y1
        else:
            titles.append({'lines': [l], 'y0': l.y0, 'y1': l.y1, 'x0': l.x0, 'body': []})
    body = sorted((l for l in lines if l.kind == 'ab'), key=lambda l: (l.y0, l.x0))
    orphans = []
    for l in body:
        above = [t for t in titles if t['y0'] < l.y0]
        t = max(above, key=lambda t: t['y0']) if above else None
        # An article's text runs on from its title line by line; a chart's labels further down don't.
        if t is None or l.y0 - (t['body'][-1].y1 if t['body'] else t['y1']) > 24:
            orphans.append(clean(l.text).strip())
            continue
        t['body'].append(l)
    articles, maps = [], []
    for t in titles:
        name_runs, ref = [], ''
        for l in t['lines']:
            for s in l.spans:
                if 'MediumOblique' in s.font:
                    ref += s.text
                else:
                    if ref.strip():  # a title's words after its passage (none expected)
                        name_runs.append((' ', False))
                    name_runs.append((s.text, 'BoldOblique' in s.font))
            name_runs.append((' ', False))
        title = render(name_runs)
        if not t['body']:
            maps.append({'title': plain(name_runs).strip(), 'ref': ref_text(ref) if ref.strip() else None,
                         'box': [t['x0'], t['y0'], max(l.x1 for l in t['lines']), t['y1']], 'wide': True})
            continue
        paras, para, prev = [], None, None
        left = min(l.x0 for l in t['body'])
        for l in t['body']:
            indent = l.x0 > left + 4
            gap = prev is not None and l.y0 - prev.y1 > 5
            bullet = l.text.lstrip().startswith('•')
            if para is None or indent or gap or bullet:
                para = []
                paras.append(para)
            join_runs(para, runs_of(l), vocab)
            prev = l
        text = '\n\n'.join(x for x in (render(p) for p in paras) if x)
        articles.append({'title': title, 'ref': ref_text(ref) if ref.strip() else None, 'text': text})
    return articles, maps, orphans


# ---------------------------------------------------------------- introductions


def sentence_case(text):
    """An introduction's question in capitals ("WHO WROTE THIS BOOK AND WHEN?") as a sentence, with
    the names of books and of God, people and places it holds capitalised again."""
    words = clean(text).strip().lower().split(' ')
    out = []
    for i, w in enumerate(words):
        core = re.sub(r'[’\']s$', '', re.sub(r'[^\w’\']', '', w))
        if i == 0 or core in PROPER or core in BOOK_WORDS:
            w = re.sub(r'[a-z]', lambda m: m[0].upper(), w, count=1)
        out.append(w)
    return ' '.join(out)


def read_intro(lines, vocab):
    """An introduction page: its answers (Garamond, a paragraph to each question, paragraphs apart by
    a blank line's space) and the questions beside them in the margin, as "Question?\\nAnswer"."""
    text = sorted((l for l in lines if l.kind == 'it'), key=lambda l: l.y0)
    heads = sorted((l for l in lines if l.kind == 'ih'), key=lambda l: l.y0)
    paras, para, prev = [], None, None
    for l in text:
        if para is None or l.y0 - prev.y1 > 6:
            para = {'runs': [], 'y0': l.y0, 'y1': l.y1, 'head': []}
            paras.append(para)
        join_runs(para['runs'], runs_of(l), vocab)
        para['y1'] = l.y1
        prev = l
    groups = []
    for h in heads:
        if groups and h.y0 - groups[-1][-1].y1 < 5:
            groups[-1].append(h)
        else:
            groups.append([h])
    for g in groups:
        if not paras:
            break
        mid = (g[0].y0 + g[-1].y1) / 2
        target = min(paras, key=lambda p: 0 if p['y0'] - 2 <= mid <= p['y1'] + 2 else min(abs(mid - p['y0']), abs(mid - p['y1'])))
        target['head'] += g
    out = []
    for p in paras:
        body = render(p['runs'])
        if p['head']:
            q = sentence_case(' '.join(clean(h.text).strip() for h in p['head']))
            body = q + '\n' + body
        out.append(body)
    return '\n\n'.join(out)


# ---------------------------------------------------------------- the front and back matter


def read_essay(doc, first, last, fitz, vocab):
    """An essay or list of the front or back matter: its headings (bold) and paragraphs (a first-line
    indent, a gap, or a short line before), its big page title and running heads left off."""
    paras, para, prev = [], None, None
    for pno in range(first, last + 1):
        page = doc[pno - 1]
        lines = []
        flags = fitz.TEXTFLAGS_DICT & ~fitz.TEXT_PRESERVE_LIGATURES
        for b in page.get_text('dict', flags=flags)['blocks']:
            for l in b.get('lines', []):
                spans = [Span(s) for s in l['spans'] if s['text'] and 5 <= s['size'] < 13 and s['color'] != 0xffffff]
                written = [s for s in spans if s.text.strip()]
                if not written or written[0].y1 < 34 or abs(l['dir'][0]) < 0.9:
                    continue
                if written[0].font.startswith('Futura') is False and 'Garamond' not in written[0].font:
                    continue
                lines.append(Line(spans, pno, 'e'))
        # A list's entry and its passage at a tab stop on one baseline ("Isaac’s blessing" … "Genesis 27")
        # are one line: "Isaac’s blessing — Genesis 27".
        lines.sort(key=lambda l: (round(l.y0), l.x0))
        merged = []
        for l in lines:
            m = merged[-1] if merged else None
            if m is not None and abs(l.y0 - m.y0) < 1.5 and l.x0 > m.x1 and m.text.rstrip(' ').endswith('\t'):
                fake = Span({'text': ' — ', 'font': m.spans[-1].font, 'size': m.spans[-1].size, 'color': m.spans[-1].color,
                             'flags': 0, 'bbox': (m.x1, m.y0, l.x0, m.y1)})
                merged[-1] = Line(m.spans + [fake] + l.spans, pno, 'entry')
            else:
                merged.append(l)
        lines = merged
        # Two columns where the lines are narrow; otherwise top to bottom.
        mid = page.rect.width / 2
        def col(l):
            return 1 if l.x0 >= mid - 10 and (l.x1 - l.x0) < mid else 0
        lines.sort(key=lambda l: (col(l), round(l.y0, 1), l.x0))
        edges = collections.Counter(round(l.x0) for l in lines)
        right = max((l.x1 for l in lines), default=0)
        prev = None
        for l in lines:
            f = next(s for s in l.spans if s.text.strip())
            heading = 'Bold' in f.font and all('Bold' in s.font for s in l.spans if s.text.strip())
            edge = min((x for x, n in edges.items() if n >= 3 and abs(x - l.x0) < 30), default=l.x0)
            short_before = prev is not None and prev.x1 < right - 40
            gap = prev is not None and (l.y0 - prev.y1 > 4 or col(l) != col(prev))
            indent = l.x0 > edge + 6
            # A list's entry running onto a second line ("Moses’ song of thanksgiving for deliverance /
            # from Egypt", "…; Ephesians 3:12; / Hebrews 10:22–23") goes on in the same paragraph.
            runs_on = (prev is not None and not heading and not para.get('heading') and not gap
                       and (re.match(r'\s*[a-z]', l.text) or re.search(r'[;,]\s*$', prev.text)))
            entry_before = prev is not None and prev.kind == 'entry'  # an entry with its passage is complete
            new = (heading or para is None or para.get('heading') or gap or indent or short_before or entry_before
                   or l.text.lstrip().startswith('•'))
            if new and not (runs_on and not entry_before):
                para = {'runs': [], 'heading': heading}
                paras.append(para)
            join_runs(para['runs'], runs_of(l), vocab)
            prev = l
    return '\n\n'.join(t for t in (render(p['runs']) for p in paras) if t)


# ---------------------------------------------------------------- the whole


# ---------------------------------------------------------------- maps and charts, drawn from the pages


def page_charts(page):
    """A page's chart titles (Futura Bold 12.2 in pale blue: "TABERNACLE FURNISHINGS"), full width."""
    out = []
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            spans = [s for s in l['spans'] if s['text'].strip()]
            if spans and spans[0]['color'] == PALE and spans[0]['font'].startswith('FuturaStd-Bold') and round(spans[0]['size'], 1) == 12.2:
                x0, y0, x1, y1 = l['bbox']
                out.append({'title': clean(''.join(s['text'] for s in spans)).strip(), 'ref': None,
                            'box': [x0, y0, x1, y1], 'wide': True, 'chart': True})
    return out


def stops(page, below, x0, x1):
    """The top of the first line under `below` and across x0–x1 that isn't the picture's own: a
    note's line, an article's title or the Bible's text (a map's labels are in other fonts)."""
    tops = []
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            spans = [Span(s) for s in l['spans'] if s['text'].strip()]
            if not spans or spans[0].y0 <= below + 2 or spans[0].x1 < x0 or spans[0].x0 > x1:
                continue
            first = spans[0]
            if span_kind(first) in ('qt', 'qb', 'at') or (first.font.startswith('ZNIVSerif') and first.size >= 7.5):
                tops.append(first.y0)
    return min(tops, default=None)


def draw_pictures(doc, maps, out_dir, fitz, zoom=3):
    """Each map and chart drawn from its page at three times its size: from its title down to the
    next note or Bible text across it (or the page's foot), in the note column for a map set there
    and across the page for the rest, as scripts/ivp_ebook.py draws the IVP's."""
    (out_dir / 'pictures').mkdir(parents=True, exist_ok=True)
    pictures = []
    for n, m in enumerate(maps):
        page = doc[m['page'] - 1]
        width, height = page.rect.width, page.rect.height
        bx0, by0, bx1, by1 = m['box']
        if m['wide']:
            x0, x1 = 0, width
        else:
            # The note column's width: its notes' lines on this page, else the usual 150 points.
            lines = page_lines(page, fitz, {'qt', 'qb'})
            col = [l for l in lines if abs(l.x0 - bx0) < 30]
            x0, x1 = bx0 - 4, max([l.x1 for l in col] + [bx0 + 150]) + 4
        y1 = stops(page, by1, x0 + 8, x1 - 8)
        y1 = (y1 - 3) if y1 else height
        clip = fitz.Rect(max(0, x0), max(0, by0 - 4), min(width, x1), min(height, y1))
        if clip.height < 40:
            continue  # nothing under the title on this page
        name = f'pictures/quest-{m["page"]:04d}-{n:03d}.png'
        page.get_pixmap(matrix=fitz.Matrix(zoom, zoom), clip=clip).save(str(out_dir / name))
        picture = {'title': m['title'], 'ref': m.get('ref'), 'book': m['book'], 'page': m['page'],
                   'chart': bool(m.get('chart')), 'file': name,
                   # A full-page chart has no running head: the page before it says where it is.
                   'chapter': next((c for k in range(4) if m['page'] - 1 - k >= 0
                                    for c in [head_chapter(doc[m['page'] - 1 - k])] if c), None)}
        pictures.append(picture)
        # A chart that runs on ("Kings of Israel and Judah" over four pages): each page after it with
        # no notes, no Bible text and no title of its own, drawn whole.
        # Only the lowest chart on its page can run on; a book's introduction ends it.
        lowest = not any(o is not m and o.get('chart') and o['page'] == m['page'] and o['box'][1] > by0 for o in maps)
        if m.get('chart') and lowest and y1 >= height - 1:
            for more in range(m['page'] + 1, min(m['page'] + 5, len(doc) + 1)):
                nxt = doc[more - 1]
                if (stops(nxt, 0, 0, nxt.rect.width) is not None or page_charts(nxt) or head_chapter(nxt)
                        or page_lines(nxt, fitz, {'it', 'ih'})):
                    break
                name = f'pictures/quest-{more:04d}-{n:03d}.png'
                nxt.get_pixmap(matrix=fitz.Matrix(zoom, zoom)).save(str(out_dir / name))
                pictures.append({**picture, 'title': f'{m["title"]} (continued)', 'page': more, 'file': name})
    return pictures


def head_chapter(page):
    """The chapter a page is in, from its running head ("Exodus 25:30"), for a chart with no passage."""
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            for s in l['spans']:
                if s['bbox'][1] < 34 and s['color'] == TEAL and round(s['size'], 1) == 9.0:
                    m = re.search(r'(\d+):\d+\s*$', SPACES.sub(' ', s['text']).strip())
                    if m:
                        return int(m[1])
    return None


def extract(path, out_dir, fitz):
    doc = fitz.open(path)
    vocab = Vocabulary()
    for p in doc:
        vocab.add_page(p.get_text())
    books = {b: {'book': b, 'intro': '', 'notes': []} for b in BOOKS}
    readers = {}
    maps, orphans, unplaced = [], [], []
    book = None
    for pno in range(FIRST_BIBLE_PAGE, LAST_BIBLE_PAGE + 1):
        page = doc[pno - 1]
        lines = page_lines(page, fitz, {'qt', 'qb', 'at', 'ab', 'it', 'ih'})
        if any(l.kind == 'it' for l in lines):
            name = title_book(page)
            if name:
                if book and book in readers:
                    readers[book].close()
                book = name
                books[book]['intro'] = read_intro(lines, vocab)
                readers[book] = Notes(book, vocab)
            continue
        head = running_book(page)
        if head and head != book:
            print(f'page {pno}: running head says {head}, reading {book}', file=sys.stderr)
        if book is None:
            continue
        r = readers[book]
        notes = sorted((l for l in lines if l.kind in ('qt', 'qb')), key=lambda l: l.y0)
        left = min((l.x0 for l in notes), default=0)
        for l in notes:
            r.line(l, left)
        arts, m, o = page_articles(lines, vocab)
        maps += [{**t, 'book': book, 'page': pno} for t in m + page_charts(page)]
        orphans += [f'{book} (page {pno}): {t}' for t in o]
        for a in arts:
            places, _ = parse_places(a['ref'], book, None) if a['ref'] else ([], None)
            r.articles.append({'kind': 'other', 'places': places, 'title': a['title'], 'ref': a['ref'],
                               'text': a['text'], 'page': pno})
    if book in readers:
        readers[book].close()
    for name, r in readers.items():
        # The book's notes in page order, a page's articles after the side notes that start on it.
        r.notes = sorted(r.notes + r.articles, key=lambda n: (n['page'], n['kind'] == 'other'))
        maps += r.maps
        # A note with no passage of its own (its question names none) takes the one before it.
        last = None
        for n in r.notes:
            if not n['places']:
                unplaced.append(f'{name} p.{n["page"]}: {n["title"][:60]!r}')
                if last:
                    n['places'] = [list(last)]
            else:
                last = n['places'][0]
            n.pop('page', None)
        books[name]['notes'] = r.notes
    articles = [{'title': title, 'text': read_essay(doc, a, b, fitz, vocab), 'book': None} for a, b, title in ESSAYS]
    out_dir.mkdir(parents=True, exist_ok=True)
    pictures = draw_pictures(doc, maps, out_dir, fitz)
    for p in pictures:
        p['places'] = parse_places(p['ref'], p['book'], None)[0] if p['ref'] else []
        if not p['places'] and p['chapter']:
            p['places'] = [[p['chapter'], 1, p['chapter'], 999]]  # a chart: the chapter it's printed in
    data = {'title': 'NIV Quest Study Bible', 'books': [books[b] for b in BOOKS], 'articles': articles, 'pictures': pictures}
    (out_dir / 'quest.json').write_text(json.dumps(data, ensure_ascii=False, indent=0), encoding='utf-8')
    data['_kept'] = vocab.kept
    return data, maps, orphans, unplaced


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    x = sub.add_parser('extract', help='read the PDF into quest.json')
    x.add_argument('pdf', type=Path)
    x.add_argument('--out', type=Path, default=OUT)
    x.add_argument('--verbose', action='store_true', help='also list the maps left out and notes with no passage')
    args = parser.parse_args(argv)
    import fitz
    data, maps, orphans, unplaced = extract(args.pdf, args.out, fitz)
    kept = data.pop('_kept')
    kinds = collections.Counter()
    print(f'{"book":<16} {"notes":>6} {"question":>9} {"link":>5} {"other":>6} {"intro chars":>12}')
    for b in data['books']:
        k = collections.Counter(n['kind'] for n in b['notes'])
        kinds.update(k)
        print(f'{b["book"]:<16} {len(b["notes"]):>6} {k["question"]:>9} {k["link"]:>5} {k["other"]:>6} {len(b["intro"]):>12}')
    print(f'Wrote {args.out / "quest.json"}: {sum(kinds.values())} notes ({kinds["question"]} questions, '
          f'{kinds["link"]} links, {kinds["other"]} articles and others), {len(data["articles"])} articles; '
          f'{len(maps)} map titles left out, {len(orphans)} article lines with no title, '
          f'{len(unplaced)} notes with no passage of their own; {len(data["pictures"])} maps and charts drawn')
    if args.verbose:
        for m in maps:
            print('map:', f'{m["book"]} (page {m["page"]}): {m["title"]}' + (f' ({m["ref"]})' if m.get('ref') else ''))
        for u in unplaced:
            print('no passage:', u)
        for o in orphans:
            print('article line with no title:', o)
        print('hyphens kept at line breaks:', ', '.join(f'{w} ({n})' for w, n in sorted(kept.items())))
    missing = [b['book'] for b in data['books'] if not b['notes'] or not b['intro']]
    if missing:
        print('Books missing notes or an introduction:', ', '.join(missing), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
