#!/usr/bin/env python3
"""Reads The Reformation Heritage KJV Study Bible (Reformation Heritage Books, 2014; Joel R. Beeke,
general editor; the author's e-book, a 4,735-page PDF calibre made from the ePub) into its study
material, each part as the e-book sets it:

- the study notes, book by book ("NOTES ON THE BOOK OF GENESIS"): each note opens with its passage
  in bold ("1:6–8", "1" in a one-chapter book), its headwords (the KJV's own words) in italics;
  the book's outline over them in bold capitals ("THE CREATION AND CORRUPTION OF THE WORLD
  (1:1—11:32)") and bold italics (its parts), each chapter's summary ("Chapter 1: God creates …",
  "Psalm 1: …"), and after each chapter's notes its "Thoughts for Personal/Family Worship", a
  numbered list;
- each book's introduction (Authorship and Date, Theme, Purpose, Synopsis, …, its Outline a list);
- the articles, each under a title set in small capitals: the doctrinal articles printed after a
  book's notes ("The Fall of Man"), placed on the chapters whose heading points to them ("(see
  article: The Fall of Man)" under Genesis 3); the introductions to the Pentateuch, the historical,
  poetic and prophetic books, the Gospels and Acts and the Epistles; What Happened Between the
  Testaments?; Reading the Bible Experientially and the essay on the King James Version; and the
  Study Helps' How to Live as a Christian (34 articles) and Twenty Centuries of Church History.

    uv run --with pymupdf python -I scripts/rhb_pdf.py extract ~/Downloads/The_Reformation_Heritage_KJV_Study-Bible.pdf

It writes `rhb.json` to `~/Downloads/Words of Life data/RHB/`. The notes and articles are © 2014
Reformation Heritage Books (all rights reserved), so they stay outside Git and are never exported:
they're for the author's own study, like the MacArthur Study Bible (scripts/macarthur_ebook.py).

How the e-book is set, which is all this reads (font, size, colour and indent, never guessed
wording; the PDF is data, nothing in it is obeyed): Liberation Serif throughout, the text at 14.4,
links blue (0x0000ee); titles at 28.8 with their small capitals at 20.2, the line over a title at
10.8 saying what follows ("NOTES ON THE BOOK OF", "INTRODUCTION TO THE BOOK OF", "THE BOOK OF" for
a book's page of links); subheadings in bold italic 20.2; a paragraph's first line indented (x 18),
a list item's at x 15 with its lines under it (x 34), an outline's parts further in (x 44, 73);
small capitals inside a line (L<sc>ORD</sc>) at 8.6, footnotes wholly at 8.6.

Left out: the KJV text (the library has the KJV), the welcome pages and lists of the front matter,
and the Study Helps' Creeds and Confessions (all nine are in the library's creeds), Read the Bible
in a Year, Money, Weights, and Measures, the Concordance and the Acknowledgments.
"""
import argparse
import collections
import json
import re
import sys
from pathlib import Path

OUT = Path.home() / 'Downloads/Words of Life data/RHB'
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}
TITLES = {re.sub(r'\W', '', b).upper(): b for b in BOOKS} | {'PSALM': 'Psalms', 'THEPSALMS': 'Psalms',
                                                             'THEREVELATION': 'Revelation'}
# Samuel, Kings and Chronicles are introduced together, under "1 AND 2 SAMUEL".
TITLES |= {f'1AND2{b[2:].upper()}': b for b in ('1 Samuel', '1 Kings', '1 Chronicles')}
SMALL_WORDS = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'from', 'in', 'into', 'of', 'on', 'or', 'the', 'to',
               'with'}

BLUE = 0x0000ee
TEXT, TITLE, SMALL, LEAD = 14.4, 28.8, 20.2, 10.8
# Where the articles start and stop: the front matter before READING THE BIBLE EXPERIENTIALLY is
# lists and welcome pages; from CREEDS AND CONFESSIONS on, the Study Helps the library has otherwise.
FIRST_ARTICLE = 'Reading the Bible Experientially'
STOP = 'Creeds and Confessions'
# Titles that are a part's name over a page of links, not an article.
PARTS = {'The Old Testament', 'The New Testament', 'Study Helps', 'How to Live as a Christian',
         'Twenty Centuries of Church History'}


# ---------------------------------------------------------------- spans and lines


def style(font):
    bold, italic = 'Bold' in font, 'Ital' in font
    return ('b' if bold else '') + ('i' if italic else '')


class Line:
    __slots__ = ('page', 'x', 'spans')

    def __init__(self, page, x, spans):
        self.page, self.x, self.spans = page, x, spans  # spans: [font, size, colour, text]

    @property
    def text(self):
        return ''.join(s[3] for s in self.spans)

    @property
    def size(self):
        return max(s[1] for s in self.spans)

    @property
    def first(self):
        return self.spans[0]

    def is_title(self):
        return self.spans[0][1] == TITLE or (self.spans[0][1] == SMALL and not style(self.spans[0][0])
                                             and any(s[1] == TITLE for s in self.spans))

    def is_lead(self):
        # (An article's closing source, "—adapted from John Calvin, …", is at that size too.)
        return all(s[1] == LEAD for s in self.spans) and self.text.strip().isupper()

    def is_footnote(self):
        return all(s[1] < 10 for s in self.spans)


def read_lines(path, fitz):
    """Every line of the PDF in order, as Line."""
    doc = fitz.open(path)
    for p in range(len(doc)):
        for b in doc[p].get_text('dict', flags=0)['blocks']:
            for l in b.get('lines', []):
                spans = [[s['font'], round(s['size'], 1), s['color'], s['text']] for s in l['spans'] if s['text']]
                if spans:
                    yield Line(p + 1, round(l['bbox'][0]), spans)


def small_caps(spans):
    """A title in small capitals as words: "C" "REATION" -> "Creation" (the small ones lowered)."""
    return ''.join(s[3] if s[1] >= TITLE else s[3].lower() for s in spans)


def title_of(lines):
    words = ' '.join(small_caps(l.spans).strip() for l in lines)
    words = re.sub(r'\s+', ' ', words).strip()
    # The e-book sets some whole words in small capitals ("How to live As a Christian"): its titles
    # in title case again.
    return ' '.join(w.lower() if n and w.lower() in SMALL_WORDS else w[:1].upper() + w[1:]
                    for n, w in enumerate(words.split(' ')))


def tidy(text):
    return re.sub(r'[ -  \xa0\t]', ' ', text)


def spans_of(line, skip=0):
    """A line's words as styled spans ({'t','y'} or a plain string), its links' colour dropped;
    small capitals inside a line kept as written (LORD)."""
    out = []
    for font, size, colour, text in line.spans[skip:]:
        out.append([tidy(text), style(font)])
    return out


def join(spans, more):
    """Spans with the next line's run on: a space between, none after a dash or before one."""
    if spans and more:
        last, nxt = spans[-1][0], more[0][0]
        if not (last.endswith(('—', '-', ' ', '/')) or nxt.startswith(('—', ' ', ',', '.', ';', ':', ')'))):
            spans[-1][0] = last + ' '
    return spans + more


def packed(spans):
    """Spans merged where their style is the same, as the library's span format."""
    out = []
    for text, y in spans:
        if out and out[-1][1] == y:
            out[-1][0] += text
        elif text:
            out.append([text, y])
    if out:
        out[0][0] = out[0][0].lstrip()
        out[-1][0] = out[-1][0].rstrip()
    # A space the e-book leaves inside parentheses where a style changes ("(thy seed )").
    for a, b in zip(out, out[1:]):
        if a[0].endswith(' ') and b[0][:1] in ').,;:':
            a[0] = a[0].rstrip()
        if a[0].endswith('(') and b[0].startswith(' '):
            b[0] = b[0].lstrip()
    for o in out:
        o[0] = o[0].replace('( ', '(').replace(' )', ')')
    result = []
    for text, y in out:
        text = re.sub(r' {2,}', ' ', text)
        if text:
            result.append({'t': text, 'y': y} if y else text)
    return result


def plain(spans):
    return ''.join(s if isinstance(s, str) else s['t'] for s in spans)


# ---------------------------------------------------------------- blocks: paragraphs, headings, lists


class Blocks:
    """Paragraphs, headings and list items from lines, by their indent and type."""

    def __init__(self):
        self.blocks = []
        self.current = None  # [kind, spans, level, marker]
        self.notes = []

    def close(self):
        if self.current:
            kind, spans, level, marker = self.current
            s = packed(spans)
            if s:
                block = {'t': kind, 's': s}
                if level:
                    block['l'] = level
                if marker:
                    block['m'] = marker
                self.blocks.append(block)
        self.current = None

    def heading(self, line, level=2):
        self.close()
        self.current = ['h', spans_of(line), level, '']

    def add(self, line):
        if line.is_footnote():
            self.notes.append(plain(packed(spans_of(line))))
            return
        f = line.first
        sub = f[1] == SMALL and 'Bold' in f[0]
        if sub:
            if self.current and self.current[0] == 'h' and not self.blocks[-1:] == []:
                pass
            if self.current and self.current[0] == 'h':
                self.current[1] = join(self.current[1], spans_of(line))
            else:
                self.heading(line, 2)
            return
        m = re.match(r'(\d+|[A-Z])\.\s', line.text) if line.x >= 12 else None
        if m and line.x not in (18,):
            self.close()
            level = 1 if line.x < 30 else 2 if line.x < 60 else 3
            spans = spans_of(line)
            spans[0][0] = spans[0][0][len(m[0]):] if spans[0][0].startswith(m[0]) else spans[0][0]
            self.current = ['li', spans, level, m[1] + '.']
            return
        if line.x >= 16 and not (self.current and self.current[0] == 'li' and line.x > 25):
            self.close()
        if self.current is None or self.current[0] == 'h':
            self.close()
            self.current = ['p', spans_of(line), 0, '']
        else:
            self.current[1] = join(self.current[1], spans_of(line))

    def done(self):
        self.close()
        for n in self.notes:
            self.blocks.append({'t': 'note', 's': [n]})
        return self.blocks


# ---------------------------------------------------------------- the notes


REF = re.compile(r'^(\d+)(?::(\d+))?(?:\s?[–-]\s?(\d+)(?::(\d+))?)?$')


def parse_ref(ref, book, chapter):
    """A note's passage as (c1, v1, c2, v2): "1:6–8", "1:31–2:3", "4" (a verse of a one-chapter book,
    else a whole chapter), "VV. 1–2"."""
    ref = ref.strip().rstrip('.')
    m = REF.match(ref)
    if not m:
        return None
    a, b, c, d = m.groups()
    a = int(a)
    if book in ONE_CHAPTER:
        v1 = a if b is None else int(b)
        v2 = (int(c) if c and not d else int(d) if d else v1) if b is None else (int(d) if d else int(c) if c else v1)
        return [1, v1, 1, v2]
    if b is None:
        last = int(c) if c else a
        return [a, 1, last, 999]
    b = int(b)
    if d:
        return [a, b, int(c), int(d)]
    last = int(c) if c else b
    if last < b:  # "119:137–38"
        last = int(str(b)[:-len(str(last))] + str(last))
    return [a, b, a, last]


class Notes:
    """A book's notes, outline headings, chapter summaries and Thoughts for Personal/Family Worship."""

    def __init__(self, book):
        self.book = book
        self.notes = []       # {'places', 'heads', 'blocks'}
        self.overviews = {}   # chapter -> text
        self.thoughts = {}    # chapter -> blocks
        self.heads = []       # headings waiting for the next note
        self.mode = None      # 'note', 'head', 'summary', 'thoughts'
        self.note = None
        self.para = None
        self.summary = None
        self.thought = None
        self.chapter = 1 if book in ONE_CHAPTER else None
        self.unplaced = []

    # A bold line not opening with a passage: an outline heading, a summary or a Thoughts heading.
    def line(self, line):
        f = line.first
        text = line.text.strip()
        # (A summary's bold italics may run on with a link, "11); (2) …": a note's passage is bold only.)
        bold_ref = f[0].endswith('Bold') and f[2] == BLUE and REF.match(f[3].strip())
        if self.mode == 'head' and self.heads and not self.heads[-1]['done'] and 'Bold' in f[0]:
            # A heading's passage broken over lines ("… UNDER SOLOMON (1 KINGS" / "1:1—11:43)").
            h = self.heads[-1]
            h['spans'] = join(h['spans'], spans_of(line))
            h['done'] = text.endswith(')')
            return
        if f[0].endswith('Bold') and f[3].strip() == 'Title' and line.x < 12:
            # A note on a psalm's title, kept on its first verse with "Title" over it.
            self.close()
            self.start_note(line, title=True)
            return
        if bold_ref and line.x < 12:
            self.close()
            self.start_note(line)
            return
        if self.mode == 'summary' and 'BoldItal' in f[0]:
            self.summary[1] += ' ' + text
            return
        if 'Bold' in f[0] and line.x < 12:
            # (Once "Thoughts of", once "Thought for"; a one-chapter book's has no chapter.)
            m = re.match(r'Thoughts? (?:for|of) Personal/Family Worship:?\s*(?:Chapter|Psalm)?\s*(\d+)?', text)
            if m:
                self.close()
                self.mode = 'thoughts'
                ch = int(m[1]) if m[1] else (self.chapter or 1)
                self.thought = (ch, Blocks())
                return
            # A chapter's summary: "Chapter 1: …", "Chapters 15–19: …", "Psalm 1: …", "Obadiah: …".
            m = re.match(r'(?:Chapter|Psalm)s?\s+(\d+)(?:[–-](\d+))?:\s*(.*)', text)
            if not m and self.book in ONE_CHAPTER and re.match(rf'{re.escape(self.book)}:', text):
                m = re.match(r'()()[^:]*:\s*(.*)', text)
            if m:
                self.close()
                self.mode = 'summary'
                first = int(m[1]) if m[1] else 1
                self.chapter = first
                self.summary = [range(first, int(m[2] or first) + 1), m[3].strip()]
                return
            self.close()
            self.mode = 'head'
            level = 2 if 'Ital' in f[0] else 1
            self.heads.append({'level': level, 'spans': spans_of(line), 'done': text.endswith(')'), 'paras': []})
            return
        # A line running on.
        if self.mode == 'note':
            if line.x >= 16:
                self.note['paras'].append(spans_of(line))
            else:
                self.note['paras'][-1] = join(self.note['paras'][-1], spans_of(line))
        elif self.mode == 'summary':
            self.summary[1] += ' ' + text
        elif self.mode == 'thoughts':
            self.thought[1].add(line)
        elif self.mode == 'head' and self.heads:
            # A paragraph under a heading, on the section it opens.
            paras = self.heads[-1]['paras']
            if line.x >= 16 or not paras:
                paras.append(spans_of(line))
            else:
                paras[-1] = join(paras[-1], spans_of(line))
        else:
            self.unplaced.append(f'{self.book} p.{line.page}: {text[:70]}')

    def start_note(self, line, title=False):
        ref = line.first[3].strip()
        places = [self.chapter or 1, 1, self.chapter or 1, 1] if title else parse_ref(ref, self.book, self.chapter)
        if places is None:
            self.unplaced.append(f'{self.book} p.{line.page}: passage {ref!r}')
            places = [self.chapter or 1, 1, self.chapter or 1, 999]
        self.chapter = places[0] if self.book not in ONE_CHAPTER else 1
        rest = spans_of(line, 1)
        if rest:
            rest[0][0] = rest[0][0].lstrip()
        if title:
            rest = [['Title ', 'b']] + rest
        heads = []
        for h in self.heads:
            heads.append({'t': 'h', 's': packed(h['spans']), 'l': h['level']})
            heads += [{'t': 'p', 's': packed(p)} for p in h['paras']]
        self.heads = []
        self.note = {'places': [places], 'heads': [h for h in heads if h['s']], 'paras': [rest]}
        self.mode = 'note'

    def close(self):
        if self.mode == 'note' and self.note:
            blocks = [{'t': 'p', 's': packed(p)} for p in self.note['paras']]
            self.notes.append({'places': self.note['places'], 'heads': self.note['heads'],
                               'blocks': [b for b in blocks if b['s']]})
            self.note = None
        elif self.mode == 'summary' and self.summary:
            chapters, text = self.summary
            for ch in chapters:
                self.overviews[ch] = re.sub(r'\s+', ' ', text).strip()
            self.summary = None
        elif self.mode == 'thoughts' and self.thought:
            ch, blocks = self.thought
            self.thoughts[ch] = self.thoughts.get(ch, []) + blocks.done()
            self.thought = None
        self.mode = None if self.mode != 'head' else 'head'

    def done(self):
        self.close()
        return self


# ---------------------------------------------------------------- the whole e-book


def book_name(title):
    return TITLES.get(re.sub(r'\W', '', title).upper())


def extract(path, out_dir, fitz):
    books = {b: {'book': b, 'intro': [], 'notes': [], 'overviews': {}, 'thoughts': {}, 'articles': []} for b in BOOKS}
    articles, unplaced = [], []
    pointers = collections.defaultdict(list)   # article title -> [(book, chapter)]
    full_titles = {}                           # "First Century:" -> its title in the part's list
    lines = list(read_lines(path, fitz))

    mode, book, reader, blocks, article, part = None, None, None, None, None, None
    started = stopped = False
    kjv_chapter = None
    pointer = None
    links_after = False

    def finish():
        nonlocal reader, blocks, article
        if reader:
            r = reader.done()
            books[r.book]['notes'] = r.notes
            books[r.book]['overviews'] = {str(k): v for k, v in sorted(r.overviews.items())}
            books[r.book]['thoughts'] = {str(k): v for k, v in sorted(r.thoughts.items())}
            unplaced.extend(r.unplaced)
            reader = None
        if blocks is not None:
            if mode == 'intro':
                books[book]['intro'] = blocks.done()
            elif mode == 'article' and article:
                article['blocks'] = blocks.done()
                if article['blocks']:
                    articles.append(article)
            blocks = None
        article = None

    i = 0
    while i < len(lines):
        line = lines[i]
        if line.is_lead() or line.is_title():
            # A title: the lead line over it and the title's lines on that page.
            lead = []
            while i < len(lines) and lines[i].is_lead():
                lead.append(lines[i].text.strip())
                i += 1
            heads = []
            while i < len(lines) and lines[i].is_title() and (not heads or lines[i].page == heads[0].page):
                heads.append(lines[i])
                i += 1
            if not heads:
                continue
            title = title_of(heads)
            lead = ' '.join(lead).upper()
            name = book_name(title)
            if stopped:
                continue
            if title.lower() == STOP.lower():
                finish()
                stopped = True
                mode = None
                continue
            if title.lower() == FIRST_ARTICLE.lower():
                started = True
            if not started:
                continue
            finish()
            links_after = False
            if 'NOTES ON THE BOOK OF' in lead and name:
                mode, book = 'notes', name
                reader = Notes(book)
            elif 'INTRODUCTION TO THE BOOK' in lead and name:  # (BOOKS OF 1 AND 2 SAMUEL)
                mode, book = 'intro', name
                blocks = Blocks()
            elif lead == 'THE BOOK OF' and name:
                mode, book = 'index', name
            elif mode in ('intro', 'kjv') or lead:
                mode = 'kjv'    # the KJV's own title page ("THE FIRST BOOK OF MOSES CALLED GENESIS")
            elif title in PARTS or title.title() in {p.title() for p in PARTS}:
                mode, part = 'part', title
            else:
                mode = 'article'
                full = next((t for p, t in full_titles.items() if title.lower().startswith(p.lower())), title)
                if title.endswith(':') and full == title:
                    full = title.rstrip(':')
                helps = part in ('How to Live as a Christian', 'Twenty Centuries of Church History')
                article = {'title': full, 'group': part if helps else 'book' if book else None,
                           'book': None if helps else book, 'chapters': [], 'blocks': []}
                blocks = Blocks()
            continue
        i += 1
        if not started or stopped:
            continue
        text = line.text.strip()
        if mode == 'notes':
            reader.line(line)
        elif mode in ('intro', 'article'):
            blocks.add(line)
        elif mode == 'index':
            if text.startswith('Study notes on'):
                links_after = True
            elif links_after and line.first[2] == BLUE:
                books[book]['articles'].append(text)
        elif mode == 'part':
            if line.first[2] == BLUE and line.x < 12:
                key = text.split(':')[0] + ':' if ':' in text else text
                full_titles[key] = text
        elif mode == 'kjv':
            m = re.match(r'(.+?)\s+(\d+)\s*\[†\]$', text)
            if m and 'Bold' in line.first[0] and line.first[1] == SMALL:
                kjv_chapter = int(m[2])
                pointer = None
                continue
            if pointer is not None or text.startswith('(see article'):
                pointer = (pointer or '') + ' ' + text
                if ')' in pointer:
                    found = re.match(r'\s*\(see articles?:\s*(.*?)\)', pointer)
                    if found and kjv_chapter:
                        for t in re.split(r';\s*', found[1]):
                            pointers[t.strip()].append((book, kjv_chapter))
                    pointer = None
    finish()

    # Each doctrinal article on the chapters that point to it, and in the book whose page lists it.
    listed = {t: b['book'] for b in books.values() for t in b['articles']}
    for a in articles:
        a['chapters'] = [list(p) for p in dict.fromkeys(pointers.get(a['title'], []))]
        if a['title'] in listed:
            a['book'], a['group'] = listed[a['title']], 'doctrine'
        elif a['group'] == 'book':
            a['group'], a['book'] = 'introduction', None
    for b in books.values():
        b.pop('articles')
    data = {'title': 'The Reformation Heritage KJV Study Bible', 'books': [books[b] for b in BOOKS],
            'articles': articles}
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / 'rhb.json').write_text(json.dumps(data, ensure_ascii=False, indent=0), encoding='utf-8')
    missing_pointers = sorted(set(pointers) - {a['title'] for a in articles})
    return data, unplaced, missing_pointers


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    x = sub.add_parser('extract', help='read the PDF into rhb.json')
    x.add_argument('pdf', type=Path)
    x.add_argument('--out', type=Path, default=OUT)
    x.add_argument('--verbose', action='store_true', help='also list lines read as nothing')
    args = parser.parse_args(argv)
    import pymupdf as fitz
    data, unplaced, missing = extract(args.pdf, args.out, fitz)
    print(f'{"book":<16} {"notes":>6} {"chapters":>9} {"thoughts":>9} {"intro":>6}')
    total = 0
    for b in data['books']:
        total += len(b['notes'])
        print(f'{b["book"]:<16} {len(b["notes"]):>6} {len(b["overviews"]):>9} {len(b["thoughts"]):>9} {len(b["intro"]):>6}')
    groups = collections.Counter(a['group'] for a in data['articles'])
    print(f'Wrote {args.out / "rhb.json"}: {total} notes, {len(data["articles"])} articles ({dict(groups)}); '
          f'{len(unplaced)} lines read as nothing; article pointers with no article: {missing}')
    if args.verbose:
        for u in unplaced:
            print('nothing:', u)
        for a in data['articles']:
            print('article:', a['group'], a['book'], a['title'], a['chapters'])
    empty = [b['book'] for b in data['books'] if not b['notes'] or not b['intro']]
    if empty:
        print('Books with no notes or no introduction:', ', '.join(empty), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
