"""John Piper's two books of Advent readings, Desiring God's free PDFs (Crossway), added at the author's
word (2026-11-29: "add these as daily devos", the card and the book both): *Good News of Great Joy:
25 Devotional Readings for Advent* (2021) and *The Dawning of Indestructible Joy: Daily Readings for
Advent* (2014), both © Desiring God Foundation, all rights reserved. Their text stays out of Git,
tests, exports and anything published, like every copyrighted work here (AGENTS.md › Rules for the
data); the PDFs are under Personal/ in the downloads.

Each goes in twice, because the two places do different jobs:
- **a book** (books.sqlite3, `read_book`): the whole book in its own tab, preface to appendix, its
  Scripture linked;
- **a daily devotional** (library.sqlite3's `devotional`, `rows`): on Today's devotional card, one
  reading a day from 1 to 25 December (Day 1 or December 1 on the 1st), the introduction on 30
  November, and on Christmas the conclusion as the evening's reading. The card keeps the passage as
  Piper printed it (his ESV), not swapped for NASB95 (the author, 2026-11-29: "both cards and book use
  the og trans").

Both are read by their text positions (pdftohtml -xml): each font's size and colour says what the
text is (a day's label, its title, its passage, a heading, a footnote, a running head), a paragraph
starts indented, a quotation is set in (Good News) or smaller (Dawning), and a footnote's mark in the
text gets the note from the page's foot."""
import html
import re
import statistics
import subprocess
from pathlib import Path

LICENCE = ('the author’s own copy (© {year} by Desiring God Foundation, all rights reserved; Desiring God’s free PDF, '
           'published by Crossway): for his own study, never shared')

# How each book is printed: (family, sizes, colour or None) -> what the text is.
LAYOUTS = {
    'good-news': dict(
        roles=[('AGaramondPro', {18}, '#ad8f6f', 'label'), ('AGaramondPro', {27}, '#ad8f6f', 'title'),
               ('AGaramondPro', {17}, '#ffffff', 'passage'), ('AGaramondPro', {24, 27}, '#ffffff', 'skip'),
               ('AGaramondPro', {14, 15}, '#ad8f6f', 'skip'), ('AGaramondPro', {53}, '#ad8f6f', 'dropcap'),
               ('AGaramondPro-SemiboldItalic', {17}, '#ad8f6f', 'sub'), ('AGaramondPro', {17}, '#000000', 'body'),
               ('AGaramondPro', {10}, None, 'mark'), ('AGaramondPro', {12}, None, 'note')],
        start=('Preface', 1), stop_title='Scripture Index', indent=16, quotes='set in'),
    'dawning': dict(
        roles=[('Knockout-HTF32-JuniorCruiserwt', {13}, None, 'label'), ('Knockout-HTF32-JuniorCruiserwt', {11}, None, 'ref'),
               ('Knockout-HTF32-JuniorCruiserwt', {15, 17}, None, 'sub'), ('MrsEavesRoman', {39}, None, 'title'),
               ('MrsEavesItalic', {18}, None, 'sub'), ('MrsEavesItalic', {15}, None, 'skip'),
               ('MrsEavesRoman', {15}, '#231f20', 'skip'), ('SabonMTPro', {14}, None, 'skip'),
               ('SabonMTPro', {16}, None, 'body'), ('SabonMTPro', {15}, None, 'quote'),
               ('TradeGothic', None, None, 'stop'), ('Gotham', None, None, 'stop'), ('FranklinGothic', None, None, 'stop')],
        start=('Preface', 1), stop_title=None, indent=22, quotes='smaller'),
}

# (book id, devotional id, file under Personal/, title, short name, written, layout)
WORKS = [
    ('piper-good-news-of-great-joy', 'piper-good-news', 'piper-good-news-of-great-joy.pdf',
     'Good News of Great Joy: 25 Devotional Readings for Advent', 'Good News of Great Joy', '2021', 'good-news'),
    ('piper-dawning-of-indestructible-joy', 'piper-dawning', 'piper-dawning-of-indestructible-joy.pdf',
     'The Dawning of Indestructible Joy: Daily Readings for Advent', 'The Dawning of Indestructible Joy', '2014', 'dawning'),
]
AUTHOR = 'John Piper'
GROUP = 'Christ and the Gospels'
BY_FILE = {file: layout for _, _, file, *_, layout in WORKS}

TEXT = re.compile(r'<text top="(-?\d+)" left="(-?\d+)" width="(\d+)" height="(\d+)" font="(\d+)">(.*?)</text>', re.S)
FONT = re.compile(r'<fontspec id="(\d+)" size="(\d+)" family="([^"]+)" color="([^"]+)"\s*/>')
PAGE = re.compile(r'<page number="(\d+)"[^>]*>(.*?)</page>', re.S)
ENDS = re.compile(r'[,;:.!?”’—)]\s*$')


def licence(year):
    return LICENCE.format(year=year)


def xml_of(path):
    return subprocess.run(['pdftohtml', '-xml', '-i', '-q', '-stdout', '-enc', 'UTF-8', str(path)],
                          check=True, capture_output=True).stdout.decode('utf-8', errors='replace')


def roles_of(xml, layout):
    """{font id: role} from the fontspecs, by family (without its subset prefix), size and colour."""
    out = {}
    for fid, size, family, color in FONT.findall(xml):
        family = family.split('+', 1)[-1]
        for fam, sizes, col, role in layout['roles']:
            if family.startswith(fam) and (sizes is None or int(size) in sizes) and (col is None or col == color):
                out[fid] = role
                break
    return out


def clean(markup):
    """A run's markup: italics kept, bold, links and stray tags dropped."""
    markup = re.sub(r'</?(?:b|a)\b[^>]*>', '', markup)
    return markup.replace('\xa0', ' ')


def plain(markup):
    return ' '.join(html.unescape(re.sub(r'<[^>]+>', '', markup)).split())


def tidy(markup):
    markup = re.sub(r'</i>(\s*)<i>', r'\1', markup)
    markup = re.sub(r'<i>(\s*)</i>', r'\1', markup)
    return re.sub(r'[ \t]+', ' ', markup).strip()


def lines_of(page, roles):
    """The page's lines in order: dicts of top, left, right, role, text (markup) and whether it
    starts with a bullet; a footnote's mark becomes \\x01n\\x01."""
    items = sorted(((int(t), int(l), int(w), roles.get(f, 'other'), clean(s)) for t, l, w, _, f, s in TEXT.findall(page)),
                   key=lambda i: (i[0], i[1]))
    rows = []
    for item in items:
        for row in rows:
            if abs(row[0][0] - item[0]) <= 3:
                row.append(item)
                break
        else:
            rows.append([item])
    out = []
    for row in rows:
        row.sort(key=lambda i: i[1])
        # A folio or running head beside other text (the contents' page numbers) isn't part of it.
        if any(i[3] != 'skip' and plain(i[4]) for i in row):
            row = [i for i in row if i[3] != 'skip']
        bullet = False
        if len(row) > 1 and plain(row[0][4]) == 't' and row[1][1] - (row[0][1] + row[0][2]) > 3:
            bullet, row = True, row[1:]
        counted = {}
        for _, _, _, role, text in row:
            if role != 'mark' and plain(text):
                counted[role] = counted.get(role, 0) + len(plain(text))
        if not counted:
            continue
        role = max(counted, key=counted.get)
        text, right = '', None
        for top, left, width, r, piece in row:
            if r == 'mark' and role != 'note':
                piece = f'\x01{plain(piece)}\x01'
            elif right is not None and left - right > 1.5 and not text.endswith(' ') and not piece.startswith(' '):
                text += ' '
            text += piece
            right = left + width
        out.append(dict(top=row[0][0], left=row[0][1], right=right, role=role, text=text, bullet=bullet,
                        marked=row[0][3] == 'mark'))
    return out


def joined(lines):
    """Lines of prose as one paragraph, words broken at a line's end joined again."""
    text = ''
    for line in lines:
        line = line.strip()
        if not text:
            text = line
        elif re.search(r'[A-Za-z]-(</i>)?$', text) and re.match(r'(<i>)?[a-z]', line):
            closing = text.endswith('</i>')
            text = (text[:-5] if closing else text[:-1]) + ('</i>' if closing else '') + line
        else:
            text += ' ' + line
    return tidy(text)


def poetic(lines, lefts, centred=False):
    """Whether a quotation's lines are verse (each line its own) rather than prose set in; a
    centred passage (Good News prints each day's so) is told by its lines' ends alone."""
    if len(lines) < 2 or any(re.search(r'[A-Za-z]-(</i>)?$', l.strip()) for l in lines[:-1]):
        return False
    ended = sum(1 for l in lines[:-1] if ENDS.search(plain(l) + ' ')) / (len(lines) - 1)
    # Two lines are too few to tell by their ends ("came not to be served but to serve,").
    by_ends = len(lines) >= 3 and ended >= 0.6
    return by_ends if centred else by_ends or (len(lines) >= 3 and max(lefts) - min(lefts) > 15)


def label_of(text):
    """'DEC EMBER 2 0' -> 'December 20', 'INTRODUC TION' -> 'Introduction', 'Day 1' stays."""
    squeezed = re.sub(r'\s+', '', plain(text))
    m = re.fullmatch(r'(?i)(december|day)(\d{1,2})', squeezed)
    if m:
        return f'{m[1].title()} {int(m[2])}'
    return squeezed.title()


def ref_of(text):
    """'JOHN 1:14 –16' -> 'John 1:14–16', '1 JOHN 3:5, 8' -> '1 John 3:5, 8'."""
    text = re.sub(r'\s*([–-])\s*', r'\1', plain(text))
    m = re.match(r'((?:[1-3] )?[A-Z][A-Z]+(?: [A-Z][A-Z]+)*)(?= \d)(.*)', text)
    return (m[1].title() + m[2]) if m else text


REFERENCE = re.compile(r'^(?:[1-3] )?[A-Z][a-z]+(?: [A-Za-z]+)* \d+:\d+.*$')


def read_xml(xml, layout_name):
    """[{label, title, passage: [lines], poetry, ref, blocks: [(kind, markup)]}] for the book: kind
    'p' a paragraph, 'q' a quotation (verse lines parted by '\\n'), 'h' a heading."""
    layout = LAYOUTS[layout_name]
    roles = roles_of(xml, layout)
    pages = [(int(n), lines_of(body, roles)) for n, body in PAGE.findall(xml)]
    body_rights = [l['right'] for _, lines in pages for l in lines if l['role'] == 'body']
    right_edge = sorted(body_rights)[int(len(body_rights) * 0.9)] if body_rights else 0
    want, nth = layout['start']
    seen, started = 0, False
    sections, current, pending_passage = [], None, []
    dropcap = ''

    def close():
        if current and current['open']:
            kind, lines, lefts = current['open']
            if kind == 'q':
                current['blocks'].append(('q', '\n'.join(tidy(l) for l in lines) if poetic(lines, lefts) else joined(lines)))
            else:
                current['blocks'].append(('p', joined(lines)))
            current['open'] = None

    for _, lines in pages:
        if not lines:
            continue
        # The page's notes: a note starts with its number (a mark), lines after it carry on.
        notes, number = {}, None
        for line in lines:
            if line['role'] == 'note':
                m = re.match(r'\s*(\d+)\s*(.*)', plain(line['text']) if line['marked'] else '')
                if line['marked'] and m:
                    number = m[1]
                    notes[number] = tidy(re.sub(r'^\s*\d+\s*', '', line['text']))
                elif number:
                    notes[number] = joined([notes[number], line['text']])

        def text(line):
            return re.sub('\x01(\\d+)\x01', lambda m: f'<note>{notes[m[1]]}</note>' if m[1] in notes else '', line['text'])

        body = [l for l in lines if l['role'] in ('body', 'quote')]
        base = min((l['left'] for l in body if l['role'] == 'body'), default=None)
        tops = [b['top'] - a['top'] for a, b in zip(body, body[1:]) if 0 < b['top'] - a['top'] < 40]
        leading = statistics.median(tops) if tops else 24
        # Good News sets a quotation in, with a line's space above and below: runs of body lines
        # between such gaps, every line of a run indented.
        set_in = set()
        if layout['quotes'] == 'set in' and base is not None:
            run = []
            for i, l in enumerate(body + [None]):
                if l is None or (run and l['top'] - run[-1]['top'] > 1.5 * leading):
                    if run and all(r['left'] >= base + 12 for r in run):
                        set_in.update(id(r) for r in run)
                    run = []
                if l is not None:
                    run.append(l)
        previous = None
        for line in lines:
            role = line['role']
            if role == 'stop' and started:
                close()
                return finish(sections)
            if role == 'title' and not started:
                if plain(line['text']) == want:
                    seen += 1
                    started = seen == nth
                if not started:
                    continue
            if not started or role in ('skip', 'other', 'note', 'mark'):
                continue
            words = plain(line['text'])
            if role == 'label':
                close()
                current = dict(label=label_of(line['text']), title='', passage=pending_passage, lefts=[], ref='',
                               blocks=[], open=None, titling=True, centred=bool(pending_passage))
                pending_passage = []
                sections.append(current)
            elif role == 'title':
                if layout['stop_title'] and words == layout['stop_title']:
                    close()
                    return finish(sections)
                if current and current['titling'] and not current['blocks'] and not current['open']:
                    current['title'] = (current['title'] + ' ' + words).strip()
                else:
                    close()
                    current = dict(label='', title=words, passage=pending_passage, lefts=[], ref='', blocks=[],
                                   open=None, titling=True, centred=bool(pending_passage))
                    pending_passage = []
                    sections.append(current)
            elif role == 'passage':
                if REFERENCE.match(words) and pending_passage:
                    pending_passage.append(('ref', words))
                else:
                    pending_passage.append((line['left'], line['text']))
            elif role == 'ref' and current:
                current['ref'] = ref_of(line['text'])
                current['titling'] = False
            elif role == 'sub' and current:
                close()
                current['titling'] = False
                current['blocks'].append(('h', words))
            elif role == 'dropcap':
                dropcap = words
            elif role in ('body', 'quote') and current:
                kind = 'q' if role == 'quote' or id(line) in set_in else 'p'
                if (layout['quotes'] == 'smaller' and kind == 'q' and current['titling'] and not current['ref']
                        and not current['blocks'] and not current['open']):
                    current['passage'].append((line['left'], line['text']))
                    continue
                current['titling'] = False
                gap = previous is not None and line['top'] - previous['top'] > 1.5 * leading
                indented = kind == 'p' and base is not None and abs(line['left'] - (base + layout['indent'])) <= 4
                piece = text(line)
                if dropcap:
                    piece, indented = dropcap + piece.lstrip(), True
                    dropcap = ''
                if line['bullet']:
                    piece, indented = '• ' + piece.lstrip(), True
                if not current['open'] or current['open'][0] != kind or indented or gap:
                    close()
                    current['open'] = (kind, [], [])
                current['open'][1].append(piece)
                current['open'][2].append(line['left'])
                previous = line
        previous = None
    close()
    return finish(sections)


def finish(sections):
    out = []
    for s in sections:
        passage = [(left, text) for left, text in s['passage'] if left != 'ref']
        ref = s['ref'] or next((text for left, text in s['passage'] if left == 'ref'), '')
        lines = [text for _, text in passage]
        out.append(dict(label=s['label'], title=s['title'], passage=lines,
                        poetry=poetic(lines, [left for left, _ in passage], centred=s['centred']) if lines else False,
                        ref=ref_of(ref) if ref else '', blocks=s['blocks']))
    return out


def read(path):
    path = Path(path)
    return read_xml(xml_of(path), BY_FILE[path.name])


def passage_text(section, markup=False):
    """The day's passage as printed: verse lines parted by '\\n' (or <br/>), prose as one paragraph."""
    lines = section['passage']
    if not lines:
        return ''
    if section['poetry']:
        parts = [tidy(l) for l in lines]
        return '<br/>'.join(parts) if markup else '\n'.join(plain(p) for p in parts)
    text = joined(lines)
    return text if markup else plain(text)


def heading(section):
    return f'{section["label"]}: {section["title"]}' if section['label'] and section['title'] else section['label'] or section['title']


def read_book(path):
    """[(depth, title, markup)] for server.books: each part of the book, its passage first."""
    return book_nodes(read(path))


def book_nodes(sections):
    out = []
    for s in sections:
        parts = []
        if s['passage']:
            parts.append(f'<lg>{passage_text(s, markup=True)}</lg>')
            if s['ref']:
                parts.append(f'<p>{html.escape(s["ref"], quote=False)}</p>')
        for kind, text in s['blocks']:
            if kind == 'h':
                parts.append(f'<h4>{html.escape(text, quote=False)}</h4>')
            elif kind == 'q':
                parts.append(f'<lg>{text.replace(chr(10), "<br/>")}</lg>')
            else:
                parts.append(f'<p>{text}</p>')
        out.append((0, heading(s), ''.join(parts)))
    return out


def day_of(label):
    """The card's day for a part of the book: Day 1 / December 1 -> '12-01', the introduction the
    day before December starts, the conclusion Christmas evening; others aren't on the card."""
    m = re.fullmatch(r'(?:Day|December) (\d{1,2})', label)
    if m and 1 <= int(m[1]) <= 25:
        return f'12-{int(m[1]):02}'
    return {'Introduction': '11-30', 'Conclusion': '12-25'}.get(label)


def card_text(section):
    """The reading as the card shows it: paragraphs parted by a blank line, a quotation's verse
    lines by '\\n', its headings as their own lines; footnotes and italics left out."""
    parts = []
    for kind, text in section['blocks']:
        text = re.sub(r'<note>.*?</note>', '', text, flags=re.S)
        parts.append('\n'.join(plain(l) for l in text.split('\n')) if kind == 'q' else plain(text))
    return '\n\n'.join(p for p in parts if p)


def rows(sections, source, find_range):
    """The devotional rows (source, day, time, title, quote, book, start, finish, text): on
    Christmas the day's reading is the morning's and the conclusion the evening's."""
    days = {}
    for s in sections:
        day = day_of(s['label'])
        if day:
            days.setdefault(day, []).append(s)
    out = []
    for day, found in sorted(days.items()):
        for s in found:
            time = 'day'
            if len(found) > 1:
                time = 'evening' if s['label'] == 'Conclusion' else 'morning'
            title = heading(s) if s['label'] in ('Introduction', 'Conclusion') else s['title']
            where = find_range(s['ref']) if s['ref'] else None
            out.append((source, day, time, title, passage_text(s), *(where or (None, None, None)), card_text(s)))
    return out
