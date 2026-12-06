"""A reader for USFM, the plain-text format Bible translators and eBible.org publish Scripture in
(`\\id`, `\\c`, `\\v`, paragraph markers, footnotes, character styles), enough to load a whole
translation once into the library: each verse's plain text, the headings before it and its
footnotes. Nothing reads USFM at reading time.

    book = usfm.parse(text)
    book.code, book.title, book.verses[(chapter, verse, sub)] -> Verse(text, heading, notes, last)

What it keeps and drops:

- Verse text: everything in body paragraphs (`\\p`, `\\q1`, `\\m`, …), with character styles
  (`\\nd`, `\\add`, `\\wj`, `\\w word|attributes\\w*` …) reduced to their words, whitespace collapsed.
- Headings (`\\s1`, `\\ms`, `\\qa`, `\\r`, and `\\d` before a chapter's first verse) go with the next
  verse. A psalm title in `\\d` that holds `\\v 1` (Brenton's) is verse text; a `\\d` after a verse
  (Habakkuk 3:19's subscription) is that verse's text.
- Footnotes (`\\f … \\f*`) become the verse's notes, without their `\\fr` reference; cross references
  (`\\x … \\x*`), figures and alternate or published verse numbers (`\\va`, `\\vp`) are left out.
- unfoldingWord's alignment milestones (`\\zaln-s |…\\*`, `\\zaln-e\\*`) and other milestones and
  `\\ts\\*` are removed, and a `\\w` word's attributes (`|x-strong="…"`) with them.
- Introductions (`\\ip`, `\\is1` …), running heads, `\\rem` and other peripheral lines are skipped.
- Text in a chapter before its first verse that isn't a heading (Sirach's prologue in the KJV) is
  kept as verse 0 of that chapter, with the headings inside it.

Verse labels: `\\v 35a` is verse 35, sub "a" (Brenton's additions); `\\v 1-2` is verse 1, last 2.
"""
import re
from dataclasses import dataclass, field

# The 66 books' USFM ids in order (server.library's USFM; the names are server.wordstudy's BOOKS).
CANON = ('GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM '
         'EZK DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP '
         'COL 1TH 2TH 1TI 2TI TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV').split()
# Books outside the 66 by their USFM ids (and LAO, the Vulgate appendix's Laodiceans).
EXTRA_NAMES = {'TOB': 'Tobit', 'JDT': 'Judith', 'ESG': 'Additions to Esther', 'WIS': 'Wisdom of Solomon',
               'SIR': 'Sirach (Ecclesiasticus)', 'BAR': 'Baruch', 'LJE': 'Letter of Jeremiah',
               'S3Y': 'Prayer of Azariah and Song of the Three', 'SUS': 'Susanna', 'BEL': 'Bel and the Dragon',
               '1MA': '1 Maccabees', '2MA': '2 Maccabees', '3MA': '3 Maccabees', '4MA': '4 Maccabees',
               '1ES': '1 Esdras', '2ES': '2 Esdras', 'MAN': 'Prayer of Manasseh', 'PS2': 'Psalm 151',
               'DAG': 'Daniel (Greek)', 'LAO': 'Laodiceans'}

# Paragraph markers whose content is never verse text.
SKIP = {'id', 'ide', 'usfm', 'h', 'h1', 'h2', 'h3', 'toc1', 'toc2', 'toc3', 'toca1', 'toca2', 'toca3', 'rem',
        'sts', 'restore', 'periph', 'cl', 'cp', 'ca', 'imt', 'imt1', 'imt2', 'imt3', 'imt4', 'imte', 'imte1', 'imte2',
        'is', 'is1', 'is2', 'is3', 'ip', 'ipi', 'im', 'imi', 'ipq', 'imq', 'ipr', 'iq', 'iq1', 'iq2', 'iq3', 'ib',
        'ili', 'ili1', 'ili2', 'iot', 'io', 'io1', 'io2', 'io3', 'iex', 'ie', 'mt', 'mt1', 'mt2', 'mt3', 'mt4',
        'mte', 'mte1', 'mte2', 'lit', 'esb', 'esbe'}
# Paragraph markers whose content is a heading for the verse that follows.
HEADINGS = {'s', 's1', 's2', 's3', 's4', 's5', 'ms', 'ms1', 'ms2', 'ms3', 'mr', 'r', 'sr', 'sp', 'qa', 'sd',
            'sd1', 'sd2', 'cd', 'd'}
# Body paragraphs, poetry lines, lists and table cells.
PARAGRAPH = re.compile(r'(?:p|m|po|pr|cls|pmo|pm|pmc|pmr|pi\d?|mi|nb|pc|ph\d?|b|q\d?|qr|qc|qm\d?|qd|lh|li\d?|lf|'
                       r'lim\d?|liv\d?|tr|th\d+|thr\d+|tc\d+|tcr\d+|tcc\d+|pb|pgi)')
# Footnotes (kept as notes), and character markers whose words are left out.
NOTES = {'f', 'fe', 'ef'}
DROP = {'x', 'ex', 'fig', 'rq', 'va', 'vp', 'cat', 'fr', 'fv', 'xo', 'xt', 'xq', 'xk', 'xta', 'xop', 'xot', 'xnt',
        'xdc', 'ca', 'cp'}
# Inside a footnote these start a part of it (closed by the next one or the note's end).
NOTE_PARTS = {'fr', 'fq', 'fqa', 'fk', 'ft', 'fl', 'fw', 'fp', 'fv', 'fdc', 'fm'}
GREEK = re.compile('[\u0370-\u03ff\u1f00-\u1fff]')

MILESTONE = re.compile(r'\\(?:zaln-[se]|[a-z]+[0-9]?-[se])\b[^\\]*?\\\*|\\ts\\\*|\\ts\b')
WORD = re.compile(r'\\\+?w\s+([^|\\]*?)\s*(?:\|[^\\]*)?\\\+?w\*')
ATTRIBUTES = re.compile(r'\|[a-zA-Z-]+="[^"]*"(?:\s+[a-zA-Z-]+="[^"]*")*(?=\\)')
TOKEN = re.compile(r'\\(\+?)([a-z][a-z0-9]*)(\*?)')
LABEL = re.compile(r'^(\d+)([a-z]*)(?:-(\d+)[a-z]*)?$')
# Markers whose argument is the rest of their line.
LINE = {'id', 'toc1', 'toc2', 'toc3', 'h', 'mt', 'mt1', 'rem', 'ide', 'usfm', 'sts', 'periph', 'cl', 'cp'}


@dataclass
class Verse:
    text: str = ''
    heading: str = ''
    notes: list = field(default_factory=list)
    last: int = 0  # the last verse of a range (`\v 1-2`), else the verse itself


@dataclass
class Book:
    code: str = ''
    title: str = ''
    short: str = ''
    verses: dict = field(default_factory=dict)  # (chapter, verse, sub) -> Verse, in order

    def chapters(self):
        return sorted({c for c, _, _ in self.verses})


def clean(text):
    return re.sub(r'\s+', ' ', text).strip()


def lines(parts):
    """Heading words gathered from several paragraphs, one heading a line."""
    return '\n'.join(filter(None, (clean(line) for line in ''.join(parts).split('\n'))))


def parse(text):
    """One USFM book (a whole file) as a Book."""
    text = text.lstrip('\ufeff').replace('\r\n', '\n')
    text = MILESTONE.sub('', text)
    text = WORD.sub(lambda m: m[1], text)
    text = ATTRIBUTES.sub('', text)
    book = Book()
    titles = {}
    state = {'chapter': 0, 'key': None, 'para': '', 'heading': [], 'before': [], 'chars': [], 'note': None,
             'part': '', 'title_in_verse': False}

    def add(words):
        if not words or not words.strip() and state['note'] is None and state['key'] is None:
            return
        if state['note'] is not None:
            if state['part'] not in DROP:
                state['note'].append(words)
            return
        if any(c in DROP for c in state['chars']):
            return
        para, key = state['para'], state['key']
        if para in SKIP:
            return
        if para == 'd' and state['title_in_verse']:
            # A psalm's title opened just after its verse number (unfoldingWord's "\v 1 \d A psalm of
            # David"): still the verse's title, so its heading.
            verse = book.verses[key]
            verse.heading = clean(f'{verse.heading} {words}') if verse.heading else clean(words)
            return
        heading = para in HEADINGS and not (para == 'd' and key is not None)
        if key is None:
            if not state['chapter']:
                return
            if heading and not state['before']:
                state['heading'].append(words.replace('\n', ' '))
            elif heading:
                state['before'].append('\n' + words.replace('\n', ' ') + '\n')
            else:
                state['before'].append(words.replace('\n', ' '))
            return
        if heading:
            state['heading'].append(words.replace('\n', ' '))
        else:
            book.verses[key].text += words

    def start_verse(label):
        parts = LABEL.match(label)
        if not parts:
            return
        chapter = state['chapter']
        if state['key'] is None and state['before']:
            prologue = lines(state['before'])
            if prologue:
                book.verses[(chapter, 0, '')] = Verse(text=prologue, heading=lines(state['heading']), last=0)
                state['heading'] = []
            state['before'] = []
        verse = int(parts[1])
        if verse == 0 and state['key'] is not None and state['key'][0] == chapter:
            return  # a stray \v 0 inside a chapter (Onkelos, Exodus 16:3): its words stay with the verse
        key = (chapter, verse, parts[2])
        state['key'] = key
        if key not in book.verses:
            book.verses[key] = Verse(last=int(parts[3] or verse))
        if lines(state['heading']):
            joined = lines(state['heading'])
            current = book.verses[key]
            current.heading = (current.heading + '\n' + joined).strip() if current.heading else joined
            state['heading'] = []
        book.verses[key].text += ' '
        state['chars'] = []

    pos = 0
    line_marker = ''
    for m in TOKEN.finditer(text):
        chunk = text[pos:m.start()]
        pos = m.end()
        if line_marker:
            line, _, chunk = chunk.partition('\n')
            if line.strip():
                titles.setdefault(line_marker, clean(line))
            line_marker = ''
        add(chunk)
        _, name, close = m.groups()
        if close:  # a closing marker: \nd*, \f*, \x* …
            if name in NOTES and state['note'] is not None:
                note = clean(''.join(state['note']))
                if note and state['key'] is not None:
                    book.verses[state['key']].notes.append(note)
                state['note'], state['part'] = None, ''
            elif state['note'] is not None:
                if name in NOTE_PARTS:
                    state['part'] = ''
            elif name in state['chars']:
                chars = state['chars']
                del chars[len(chars) - 1 - chars[::-1].index(name):]
            continue
        if name in NOTES:
            state['note'], state['part'] = [], ''
            caller = re.match(r'\s*\S+\s?', text[pos:])  # + - or a letter
            if caller:
                pos += caller.end()
            continue
        if state['note'] is not None:
            if name in NOTE_PARTS:
                state['part'] = name
            continue
        if name == 'c':
            number = re.match(r'\s*(\d+)', text[pos:])
            if number:
                pos += number.end()
                state.update(chapter=int(number[1]), key=None, before=[], chars=[], para='', title_in_verse=False)
            continue
        if name == 'v':
            label = re.match(r'\s*(\S+)\s?', text[pos:])
            if label:
                pos += label.end()
                start_verse(label[1])
            continue
        if name in LINE:
            state['para'] = name
            line_marker = name
            continue
        if name in SKIP or name in HEADINGS or PARAGRAPH.fullmatch(name):
            key = state['key']
            state['title_in_verse'] = name == 'd' and key is not None and not book.verses[key].text.strip()
            state['para'] = name
            if name in HEADINGS and state['heading']:
                state['heading'].append('\n')
            state['chars'] = []
            if state['key'] is not None:
                book.verses[state['key']].text += ' '
            elif state['before']:
                state['before'].append('\n')
            continue
        state['chars'].append(name)  # a character marker: its words stay, unless dropped
    chunk = text[pos:]
    if line_marker:
        line, _, chunk = chunk.partition('\n')
        if line.strip():
            titles.setdefault(line_marker, clean(line))
    add(chunk)
    for (_, number, _), v in book.verses.items():
        v.text = lines([v.text]) if number == 0 else clean(v.text)  # a prologue keeps its paragraphs
    book.code = (titles.get('id', '').split() or [''])[0].upper()
    book.title = titles.get('toc1') or titles.get('h') or titles.get('mt') or titles.get('mt1') or book.code
    book.short = titles.get('toc2') or titles.get('h') or book.title
    return book


def is_greek(text):
    """True when most of the text's first letters are Greek."""
    letters = [c for c in (text or '')[:200] if c.isalpha()]
    return bool(letters) and sum(1 for c in letters if GREEK.match(c)) > len(letters) / 2


def merged(book):
    """{(chapter, verse): Verse} with each verse's sub-verses (Brenton's 35a, 35b …) joined to it,
    marked "(35a)", as the library stores verses by number. Empty verses are left out."""
    out = {}
    for (c, v, sub), verse in book.verses.items():
        if not verse.text:
            continue
        piece = f'({v}{sub}) {verse.text}' if sub else verse.text
        if (c, v) not in out:
            out[(c, v)] = Verse(text=piece, heading=verse.heading, notes=list(verse.notes), last=verse.last)
        else:
            whole = out[(c, v)]
            whole.text = clean(f'{whole.text} {piece}')
            whole.notes += verse.notes
            if verse.heading:
                whole.heading = (whole.heading + '\n' + verse.heading).strip()
    return out
