"""A. T. Robertson's Harmony of the Gospels (1922, on John A. Broadus's of 1893), from Project
Gutenberg's HTML (ebook 36264, "Public domain in the USA"): its fourteen parts and 184 sections in
Robertson's order, each with the Gospel passages it sets side by side, his period for each part
and his notes on each section, into library.sqlite3 (`harmony_parts`, `harmony_sections`,
`harmony_passages`), so the apps open a section with the Gospels side by side in your NASB95. The
order and the dates are Robertson's reconstruction, not established fact; the app says so.

The book itself (preface, the parts and sections with the Revised Version's text as he printed
it, his notes and essays, the lists of parables, miracles and Old Testament quotations) goes into
books.sqlite3 as a book (server/books.py reads it with `read_book`): the RV text is part of the
historical edition, never shown as Scripture in the Harmony view.

    python3 -m server.opendata "$HOME/Downloads/Words of Life data"   # Gutenberg/36264-h.htm
    python3 -m server.library "$HOME/Downloads/Words of Life data"
"""
import html
import re
from pathlib import Path

from server.references import find_book
from server.wordstudy import BOOKS

FILE = 'Gutenberg/36264-h.htm'
DOWNLOADS = {FILE: 'https://www.gutenberg.org/files/36264/36264-h/36264-h.htm'}
SOURCE = ('robertson-harmony', 'A Harmony of the Gospels for Students of the Life of Christ (A. T. Robertson, 1922)',
          'Robertson’s Harmony',
          'Public domain (1922; Project Gutenberg ebook 36264, “Public domain in the USA”). Based on John A. Broadus’s '
          'Harmony (1893). The order of the sections and their dates are Robertson’s reconstruction')
# The book in books.sqlite3 (server/books.py BOOKS).
BOOK = ('robertson-harmony', FILE, 'A Harmony of the Gospels for Students of the Life of Christ', 'A. T. Robertson',
        '1922 (based on John A. Broadus’s Harmony, 1893; the Revised Version’s text)', 'Christ and the Gospels',
        'Public domain (1922); Project Gutenberg ebook 36264, “Public domain in the USA”')

SCHEMA = '''
CREATE TABLE IF NOT EXISTS harmony_parts(source TEXT, part INTEGER, label TEXT, title TEXT, period TEXT, intro TEXT,
  PRIMARY KEY(source, part));
CREATE TABLE IF NOT EXISTS harmony_sections(source TEXT, id TEXT, ord INTEGER, part INTEGER, parent TEXT, label TEXT,
  title TEXT, notes TEXT, PRIMARY KEY(source, id));
CREATE TABLE IF NOT EXISTS harmony_passages(source TEXT, section TEXT, ord INTEGER, book TEXT, start INTEGER, finish INTEGER);
CREATE INDEX IF NOT EXISTS harmony_passages_at ON harmony_passages(book, start);
CREATE INDEX IF NOT EXISTS harmony_passages_section ON harmony_passages(source, section);
'''
ROMAN = {'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100}
# Robertson calls the eleventh part's anchor "parteleven".
PART_WORDS = {'eleven': 11}
SMALL_WORDS = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'from', 'in', 'into', 'of', 'on', 'or', 'the', 'to', 'with',
               'his', 'her', 'its', 'upon', 'over', 'about', 'than'}


def roman(numeral):
    total = 0
    for i, ch in enumerate(numeral):
        value = ROMAN[ch]
        total += -value if i + 1 < len(numeral) and ROMAN[numeral[i + 1]] > value else value
    return total


def position(chapter, verse):
    return int(chapter) * 1000 + int(verse)


ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}


def counts():
    """(book, chapters) for the reference parser: the chapter counts don't matter to find_book."""
    return [(b, 150) for b in BOOKS]


def ranges(text, books=None, verses=None):
    """A list of passages as books print them, "Mark 1:14; Matt. 4:12; Luke 3:19-20; 4:14",
    "Matt. 8:18, 23-27", "John 2:23-3:21", "Genesis 38; Genesis 39:1-16", "Psalms 92, Psalms 93",
    "Job 31:1-12, 29-40", as [(book, start, finish)] (positions; a whole chapter runs to 999). A
    part without a book takes the one before it; a bare number after verses is verses, after a
    chapter a chapter. With `verses` ({book: [verses in each chapter]}), a verse past a chapter's
    end raises."""
    books = books or counts()
    out, book, chapter, had_verses = [], None, None, False
    for raw in re.split(r'[;,]', text):
        part = ' '.join(raw.replace('–', '-').split()).strip().rstrip('.').strip()
        if not part:
            continue
        m = re.match(r'^((?:[1-3]\s?)?[A-Za-z][A-Za-z .]*?)\.?\s*(\d.*)$', part)
        if m and re.search(r'[A-Za-z]', m[1]):
            found = find_book(m[1].strip(), books)
            if not found:
                raise ValueError(f'No book in {raw.strip()!r} (from {text!r})')
            book, rest, chapter, had_verses = found[0], m[2], None, False
        else:
            rest = part
        if not book:
            raise ValueError(f'No book for {raw.strip()!r} (from {text!r})')
        rest = re.sub(r'\s*([:\-])\s*', r'\1', rest)
        rest = re.sub(r'(?<=\d) (?=\d)', '', rest)  # a misprint's space inside a number ("25:1-1 7")
        if re.fullmatch(r'\d+ ?f+', rest):  # "5 f." — the verse and what follows: the verse
            rest = rest.split()[0].rstrip('f')
        a = re.fullmatch(r'(\d+):(\d+)(?:-(\d+)(?::(\d+))?)?', rest)
        b = re.fullmatch(r'(\d+)(?:-(\d+))?', rest)
        if a:
            chapter, first = int(a[1]), int(a[2])
            if a[4]:
                last_chapter, last = int(a[3]), int(a[4])
            else:
                last_chapter, last = chapter, int(a[3] or a[2])
            out.append((book, position(chapter, first), position(last_chapter, last)))
            chapter, had_verses = last_chapter, True
        elif b and had_verses and chapter:
            out.append((book, position(chapter, int(b[1])), position(chapter, int(b[2] or b[1]))))
        elif b and book in ONE_CHAPTER and (b[2] or b[1] != '1'):
            # "Obadiah 1-11", "Jude 4": a book of one chapter is cited by verse.
            chapter, had_verses = 1, True
            out.append((book, position(1, int(b[1])), position(1, int(b[2] or b[1]))))
        elif b:
            first_chapter, last_chapter = int(b[1]), int(b[2] or b[1])
            out.append((book, position(first_chapter, 1), position(last_chapter, 999)))
            chapter, had_verses = last_chapter, False
        else:
            raise ValueError(f'Cannot read {raw.strip()!r} (from {text!r})')
    if verses is not None:
        checked = []
        for b, s, f in out:
            chapters = verses.get(b) or []
            (c1, v1), (c2, v2) = divmod(s, 1000), divmod(f, 1000)
            if not 1 <= c1 <= len(chapters) or not 1 <= v1 <= chapters[c1 - 1] or not c1 <= c2 <= len(chapters):
                raise ValueError(f'{b} {c1}:{v1} is not a verse (from {text!r})')
            # A last verse past the chapter's end ("2 John 1-14", where the KJV has 13) ends there.
            checked.append((b, s, position(c2, min(v2, chapters[c2 - 1])) if v2 != 999 else f))
        out = checked
    return out


NOTE_MARK = re.compile(r'<small><small><sup>\w{1,2}</sup></small></small>')


def plain(fragment):
    """HTML as one line of text: tags and note marks gone, entities read, spaces closed up."""
    text = re.sub(r'<br\s*/?>', ' ', NOTE_MARK.sub('', fragment or ''), flags=re.I)
    text = html.unescape(re.sub(r'<[^>]+>', '', text))
    return ' '.join(text.split())


def title_case(text):
    """A heading in capitals as a title ("THE FIRST RETIREMENT. THE TWELVE RETURN" -> "The First
    Retirement. The Twelve Return"), "COMP. §§ 83" as "Comp. §§ 83"."""
    if not text.isupper():
        return text
    words = text.lower().split(' ')
    out = []
    for i, w in enumerate(words):
        bare = w.strip('.,:;()[]')
        if re.fullmatch(r'[ivxlc]+', bare) and bare != 'i':
            out.append(w.upper())
        elif i and bare in SMALL_WORDS and not re.search(r'[.:\-–—(]$', words[i - 1]):
            out.append(w)
        else:
            out.append(re.sub(r'^([^A-Za-z]*)([a-z])', lambda m: m[1] + m[2].upper(), w))
    return ' '.join(out).replace('A.d.', 'A.D.').replace('B.c.', 'B.C.')


def read_text(path):
    return Path(path).read_bytes().decode('latin-1').replace('\r\n', '\n')


def body_of(text):
    """The book without Gutenberg's header and licence."""
    start = text.find('*** START OF')
    end = text.find('*** END OF')
    return text[text.find('\n', start) + 1 if start >= 0 else 0:end if end >= 0 else len(text)]


def outline(text):
    """The Analytical Outline as [(kind, anchor, number, title, passages)]: kind 'part', 'section'
    (§ N) or 'sub' (§ 64's parts, (a)…), passages the printed list ('' for none)."""
    start = text.find('ANALYTICAL OUTLINE OF THE HARMONY')
    end = text.find('TABLE FOR FINDING ANY PASSAGE', start)
    rows = []
    for row in re.findall(r'<tr>(.*?)</tr>', text[start:end], re.S):
        cells = [plain(c) for c in re.findall(r'<td[^>]*>(.*?)</td>', row, re.S)]
        anchor = re.search(r'href="#([^"]+)"', row)
        if len(cells) < 2:
            continue
        label, words = cells[0], cells[1]
        if anchor and anchor[1].startswith('part'):
            rows.append(['part', anchor[1], label.rstrip(':').replace('\xa0', ' '), words, ''])
        elif anchor and label.startswith('§'):
            rows.append(['section', anchor[1], label.strip('§: '), words, ''])
        elif anchor:
            rows.append(['sub', anchor[1], '', words, ''])
        elif not label and rows and not words.startswith('Section') and re.match(r'(?:[1-3]\s)?[A-Z][a-z]+\.? \d', words):
            rows[-1][4] = rows[-1][4] or words
        elif not label and rows and rows[-1][0] == 'section' and words == 'Introduction to the Group':
            # § 64's introduction has its own passages, as its parts do.
            rows.append(['sub', rows[-1][1] + '0', '', words, ''])
    return rows


def chief_divisions(text):
    """{part number: its sections and Robertson's period ("§§ 72-95. (Probably Passover in A.D. 29 …)")}."""
    start = text.find('CHIEF DIVISIONS OF THE HARMONY')
    end = text.find('ANALYTICAL OUTLINE OF THE HARMONY', start)
    found, part = {}, None
    for row in re.findall(r'<tr>(.*?)</tr>', text[start:end], re.S):
        anchor = re.search(r'href="#part(\w+)"', row)
        cells = [plain(c) for c in re.findall(r'<td[^>]*>(.*?)</td>', row, re.S)]
        if anchor:
            part = part_number(anchor[1])
        elif part and len(cells) > 1 and cells[1]:
            found[part] = cells[1]
    return found


def part_number(anchor):
    word = anchor.replace('part', '')
    return int(word) if word.isdigit() else PART_WORDS[word]


def section_blocks(text):
    """{anchor: its markup} for each `<a name="…">` in the book's body, up to the next anchor; a
    section stops at the next part's heading, as the last does at the notes after the harmony."""
    body = body_of(text)
    marks = list(re.finditer(r'<a name="((?:section|part)[^"]+)"></a>', body))
    found = {}
    for i, m in enumerate(marks):
        chunk = body[m.end():marks[i + 1].start() if i + 1 < len(marks) else len(body)]
        heading = chunk.find('<h3')
        if m[1].startswith('part') and heading >= 0:
            heading = chunk.find('<h3', heading + 1)
        found[m[1]] = chunk[:heading] if heading >= 0 else chunk
    return found


def lettered_notes(markup):
    """Robertson's own notes (lettered a, b, …) after a section's table, as 'a. …' lines; the
    Revised Version's margin notes (numbered) are left to the book."""
    notes = []
    for m in re.finditer(r'<p><small><small><sup>([a-z])</sup></small>(.*?)</small></p>', markup, re.S):
        notes.append(f'{m[1]}. {plain(m[2])}')
    return notes


def part_intro(markup):
    """A part's own paragraphs under its heading: Robertson's dates and outline, with his notes."""
    head = markup.find('</h3>')
    rest = markup[head + 5:] if head >= 0 else markup
    paragraphs = []
    for m in re.finditer(r'<p>(.*?)</p>', rest, re.S):
        note = re.match(r'\s*<small><small><sup>([a-z])</sup></small>(.*)</small>\s*$', m[1], re.S)
        paragraphs.append(f'{note[1]}. {plain(note[2])}' if note else plain(m[1]))
    return '\n\n'.join(p for p in paragraphs if p)


def read(path):
    """(parts, sections): parts [(number, label, title, period, intro)], sections [(id, ord, part,
    parent, label, title, notes, [(book, start, finish)])] in the book's order."""
    text = read_text(path)
    blocks = section_blocks(text)
    periods = chief_divisions(text)
    parts, sections, part, parent = [], [], 0, None
    for kind, anchor, number, words, passages in outline(text):
        if kind == 'part':
            part = part_number(anchor)
            intro = part_intro(blocks.get(anchor, ''))
            parts.append((part, re.sub(r'^PART\s+', 'Part ', number), title_case(words), periods.get(part, ''), intro))
            continue
        found = ranges(passages) if passages else []
        if kind == 'section':
            parent = anchor.replace('section', '')
            notes = lettered_notes(blocks.get(anchor, ''))
            title = title_case(words)
            sections.append((parent, len(sections), part, None, number, title, '\n\n'.join(notes), found))
        else:
            sid = anchor.replace('section', '') or f'{parent}.0'
            if sid.startswith(parent) and len(sid) > len(parent):
                rest = sid[len(parent):]
                label = f'{parent}.{rest}'
            else:
                label = sid
            notes = lettered_notes(blocks.get(anchor, '')) if anchor else []
            sections.append((label, len(sections), part, parent, label, words, '\n\n'.join(notes), found))
    return parts, sections


def load(db, folder, log):
    """Robertson's harmony into library.sqlite3; 1 when loaded, 0 when it isn't downloaded."""
    path = Path(folder) / FILE
    if not path.exists():
        return 0
    parts, sections = read(path)
    db.executescript(SCHEMA)
    sid = SOURCE[0]
    db.executemany('INSERT INTO harmony_parts VALUES(?,?,?,?,?,?)', [(sid, *p) for p in parts])
    passages = 0
    for ident, order, part, parent, label, title, notes, found in sections:
        db.execute('INSERT INTO harmony_sections VALUES(?,?,?,?,?,?,?,?)', (sid, ident, order, part, parent, label, title, notes))
        db.executemany('INSERT INTO harmony_passages VALUES(?,?,?,?,?,?)', [(sid, ident, i, *r) for i, r in enumerate(found)])
        passages += len(found)
    numbered = sum(1 for s in sections if s[3] is None)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'harmony', SOURCE[1], SOURCE[2], SOURCE[3], numbered, 0))
    log(f'Robertson’s Harmony of the Gospels: {len(parts)} parts, {numbered} sections '
        f'({len(sections) - numbered} parts of sections), {passages} passages')
    return 1


# ----------------------------------------------------------------------------------- reading

def connect(home):
    from server import library
    if not library.installed(home):
        return None
    db = library.connect(home)
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='harmony_sections'").fetchone():
        db.close()
        return None
    return db


def verses_between(study, book, start, finish, most=80):
    """NASB95 from one position to another, across chapters: [(chapter, verse, text)], at most `most`."""
    return [tuple(r) for r in study.execute(
        """SELECT chapter,verse,text FROM verses WHERE resource='NASB95' AND book=? AND chapter*1000+verse BETWEEN ? AND ?
           AND missing=0 ORDER BY chapter,verse LIMIT ?""", (book, start, finish, most))]


def outline_of(home):
    """The parts with Robertson's periods, and their sections in his order, each with its passages."""
    db = connect(home)
    if not db:
        return {'installed': False, 'parts': []}
    try:
        source = db.execute('SELECT name,licence FROM sources WHERE id=?', (SOURCE[0],)).fetchone()
        passages = {}
        for r in db.execute('SELECT section,book,start,finish FROM harmony_passages WHERE source=? ORDER BY section,ord', (SOURCE[0],)):
            passages.setdefault(r['section'], []).append(label_of((r['book'], r['start'], r['finish'])))
        parts = [dict(part=r['part'], label=r['label'], title=r['title'], period=r['period'], sections=[])
                 for r in db.execute('SELECT * FROM harmony_parts WHERE source=? ORDER BY part', (SOURCE[0],))]
        by_part = {p['part']: p for p in parts}
        for r in db.execute('SELECT * FROM harmony_sections WHERE source=? ORDER BY ord', (SOURCE[0],)):
            by_part[r['part']]['sections'].append(dict(id=r['id'], label=r['label'], title=r['title'], parent=r['parent'],
                                                       passages=passages.get(r['id'], [])))
    finally:
        db.close()
    return {'installed': True, 'name': source['name'], 'licence': source['licence'], 'parts': parts}


def section(study, home, ident):
    """One section: its part and Robertson's period, the Gospels' passages each in your NASB95
    (Robertson printed the Revised Version; the book in Classic books has it), and his notes."""
    db = connect(home)
    if not db:
        raise ValueError('Robertson’s Harmony is not in the open library (python3 -m server.library FOLDER)')
    try:
        wanted = str(ident).strip().lstrip('§').strip()
        r = db.execute('SELECT * FROM harmony_sections WHERE source=? AND id=?', (SOURCE[0], wanted)).fetchone()
        if not r:
            raise ValueError(f'No section § {wanted} in Robertson’s Harmony (1 to 184, 128a and 128b; parts such as 64.1a)')
        part = db.execute('SELECT * FROM harmony_parts WHERE source=? AND part=?', (SOURCE[0], r['part'])).fetchone()
        rows = db.execute('SELECT book,start,finish FROM harmony_passages WHERE source=? AND section=? ORDER BY ord',
                          (SOURCE[0], r['id'])).fetchall()
        children = [dict(id=c['id'], label=c['label'], title=c['title']) for c in
                    db.execute('SELECT id,label,title FROM harmony_sections WHERE source=? AND parent=? ORDER BY ord', (SOURCE[0], r['id']))]
        neighbours = db.execute('SELECT id FROM harmony_sections WHERE source=? AND parent IS NULL AND ord IN (?,?) ORDER BY ord',
                                (SOURCE[0], r['ord'] - 1, r['ord'] + 1)).fetchall()
        source = db.execute('SELECT name,licence FROM sources WHERE id=?', (SOURCE[0],)).fetchone()
    finally:
        db.close()
    columns = []
    for x in rows:
        found = verses_between(study, x['book'], x['start'], x['finish'])
        columns.append(dict(book=x['book'], reference=label_of((x['book'], x['start'], x['finish'])),
                            verses=[dict(chapter=c, verse=v, text=t) for c, v, t in found]))
    return dict(id=r['id'], label=r['label'], title=r['title'], parent=r['parent'],
                part=dict(label=part['label'], title=part['title'], period=part['period']) if part else None,
                passages=columns, notes=[n for n in (r['notes'] or '').split('\n\n') if n], parts=children,
                neighbours=[n['id'] for n in neighbours], name=source['name'], licence=source['licence'])


def sections_for(home, book, start, finish):
    """The sections setting these verses (positions) beside the other Gospels: the most particular
    first (§ 64.1a before § 64)."""
    db = connect(home)
    if not db:
        return []
    try:
        rows = db.execute("""SELECT DISTINCT s.id,s.label,s.title,s.parent,s.ord FROM harmony_passages p
            JOIN harmony_sections s ON s.source=p.source AND s.id=p.section
            WHERE p.source=? AND p.book=? AND p.start<=? AND p.finish>=? ORDER BY s.parent IS NULL, s.ord""",
                          (SOURCE[0], book, finish, start)).fetchall()
    finally:
        db.close()
    return [dict(id=r['id'], label=r['label'], title=r['title'], parent=r['parent']) for r in rows]


# ------------------------------------------------------------------------------------- the book

def rv_column(cell):
    """One Gospel's column of a section's table as text: the printed line breaks (kept to line the
    Gospels up) closed up, verse numbers as superscripts, the margin-note marks left out."""
    cell = re.sub(r'<small><small><sup>\w+</sup></small></small>', '', cell)
    cell = re.sub(r'<small>(\d+)</small>', lambda m: f' \x02{m[1]}\x02 ', cell)
    text = re.sub(r'<br\s*/?>', ' ', cell, flags=re.I)
    text = re.sub(r'<(?!/?i\b)[^>]+>', '', text)
    text = html.unescape(text).replace('\xa0', ' ')
    text = ' '.join(text.split())
    sup = str.maketrans('0123456789', '⁰¹²³⁴⁵⁶⁷⁸⁹')
    return re.sub(r'\x02(\d+)\x02\s*', lambda m: m[1].translate(sup) + ' ', text).strip()


def ref_markup(passage_text):
    """A printed passage list with each passage marked up, so the book is found by those verses."""
    return ''.join(f'<scripRef passage="{html.escape(p.strip())}">{html.escape(p.strip())}</scripRef>' + sep
                   for p, sep in re.findall(r'([^;]+)(;\s*|$)', passage_text.strip().rstrip('.')) if p.strip())


def passage_list(found):
    """A section's passages as a paragraph of references (words before and after them, as the
    book's reader closes up a block's outer spaces)."""
    if not found:
        return ''
    return '<p>The Gospels’ passages: ' + '; '.join(ref_markup(label_of(r)) for r in found) + '.</p>'


def section_markup(markup):
    """A section of the harmony as the book's markup: its heading, then each Gospel's passage in
    the Revised Version as printed, the RV's margin notes, and Robertson's own notes."""
    out = []
    table = re.search(r'<table\b[^>]*summary="section[^"]*"[^>]*>(.*?)</table>', markup, re.S)
    before = markup[:table.start()] if table else markup
    after = markup[table.end():] if table else ''
    heading = re.search(r'<h[34]>(.*?)</h[34]>', before, re.S)
    for p in re.findall(r'<p>(.*?)</p>', before[heading.end() if heading else 0:], re.S):
        out.append(f'<p>{p}</p>')
    if table:
        rows = re.findall(r'<tr>(.*?)</tr>', table[1], re.S)
        heads = [plain(c) for c in re.findall(r'<td[^>]*>(.*?)</td>', rows[0], re.S)] if rows else []
        cells = re.findall(r'<td[^>]*>(.*?)</td>', ''.join(rows[1:]), re.S)
        for head, cell in zip(heads, cells):
            words = rv_column(cell)
            if words:
                # Plain words before and after the reference: the book's reader closes up a block's
                # outer spaces (server/books.py spans_of).
                out.append(f'<h5>The Revised Version, {ref_markup(head)}.</h5>')
                out.append(f'<p>{words}</p>')
    # The RV's margin notes, without their numbers (the marks in the text are left out).
    margin = [plain(re.sub(r'^\s*<small><small><sup>\w+</sup></small>', '', m)) for m in
              re.findall(r'<blockquote>(.*?)</blockquote>', after, re.S)]
    if margin:
        out.append('<p>The Revised Version’s margin: ' + html.escape(' · '.join(margin)) + '</p>')
    for m in re.finditer(r'<p>(.*?)</p>', after, re.S):
        note = re.match(r'\s*<small><small><sup>([a-z])</sup></small>(.*)</small>\s*$', m[1], re.S)
        if note:
            out.append(f'<p>{note[1]}. {note[2].strip()}</p>')
        elif plain(m[1]):
            out.append(f'<p>{m[1]}</p>')
    return '\n'.join(out)


def table_lines(table):
    """A list's table as lines; the Old Testament quotations' Gospel (its first heading) goes before
    each verse ("Mark 1:2 — Mal. 3:1; Isa. 40:3")."""
    rows = []
    for row in re.findall(r'<tr>(.*?)</tr>', table, re.S):
        cells = [' '.join(re.sub(r'<a\b[^>]*>|</a>', '', c).split()) for c in re.findall(r'<td[^>]*>(.*?)</td>', row, re.S)]
        rows.append([c for c in cells if plain(c)])
    gospel = rows[0][0] if rows and len(rows[0]) == 2 and rows[0][1] == 'Quoted From' else None
    lines = []
    for i, cells in enumerate(rows):
        if gospel and i == 0:
            lines.append(f'<h4>{gospel}</h4>')
        elif gospel and len(cells) == 2:
            lines.append(f'<p>{gospel} {cells[0]} — {cells[1]}</p>')
        elif cells:
            lines.append('<p>' + ' — '.join(cells) + '</p>')
    return '\n'.join(lines)


def appendix(text, title, until):
    """One of the notes and lists at the end ("A LIST OF THE PARABLES OF JESUS"): its tables as
    lines, its lines (broken with <br>) as paragraphs."""
    start = text.find(title + '</h3>')
    if start < 0:
        return ''
    ends = [i for i in [text.find(t + '</h3>', start + 1) for t in until] + [text.find('<h4>BY PROFESSOR', start)] if i > 0]
    chunk = text[start + len(title) + 5:min(ends) if ends else len(text)]
    chunk = re.sub(r'<table\b[^>]*>(.*?)</table>', lambda m: table_lines(m[1]), chunk, flags=re.S)
    chunk = re.sub(r'(?:<br\s*/?>\s*)+', '</p>\n<p>', chunk)
    return re.sub(r'<a\b[^>]*>|</a>', '', chunk).strip()


def numbered_notes(markup):
    """The explanatory notes split at their headings ("<p><i>1. About Harmonies of the Gospels</i></p>"),
    as [(title, markup)]."""
    parts = re.split(r'<p><i>(\d+\.\s[^<]{3,80})</i></p>', markup)
    found = [('Introduction', parts[0])] if parts[0].strip() and plain(parts[0]) else []
    found += [(' '.join(parts[i].split()), parts[i + 1]) for i in range(1, len(parts) - 1, 2)]
    return found


APPENDICES = ['EXPLANATORY NOTES ON POINTS OF SPECIAL DIFFICULTY IN THE HARMONY', 'A LIST OF THE PARABLES OF JESUS',
              'A LIST OF THE MIRACLES OF JESUS', 'LIST OF OLD TESTAMENT QUOTATIONS IN THE GOSPELS',
              'A LIST OF SOME UNCANONICAL SAYINGS OF JESUS', 'SIMILAR INCIDENTS AND CHIEF REPEATED SAYINGS']


def read_book(path):
    """[(depth, title, markup)] for books.sqlite3: the preface, the chief divisions, each part
    with its sections (the RV's text as Robertson printed it, his notes), and the notes and lists
    at the end. Left out: Gutenberg's licence, the contents, the outline and the finding table
    (the Harmony view has them), and the publisher's list of Robertson's other books."""
    text = read_text(path)
    body = body_of(text)
    nodes = []
    pre = re.search(r'PREFACE</h3>(.*?)<h3', body, re.S)
    if pre:
        nodes.append((0, 'Preface', '\n'.join(f'<p>{p}</p>' for p in re.findall(r'<p>(.*?)</p>', pre[1], re.S))))
    divisions = chief_divisions(text)
    parts, sections = read(path)
    if parts:
        nodes.append((0, 'Chief divisions of the harmony', '\n'.join(
            f'<p>{label}: {html.escape(title)}. {html.escape(divisions.get(n, ""))}</p>' for n, label, title, _, _ in parts)))
    blocks = section_blocks(text)
    by_part = {}
    for s in sections:
        if s[3] is None:
            by_part.setdefault(s[2], []).append(s)
    for number, label, title, period, intro in parts:
        nodes.append((0, f'{label}. {title}', '\n'.join(f'<p>{html.escape(p)}</p>' for p in intro.split('\n\n') if p)))
        for ident, _, _, _, num, stitle, _, found in by_part.get(number, []):
            markup = blocks.get(f'section{ident}', '')
            subs = [s for s in sections if s[3] == ident]
            nodes.append((1, f'§ {num}. {stitle}', passage_list(found) + '\n' + section_markup(markup)))
            for sub in subs:
                sub_markup = blocks.get(f'section{sub[0].replace(".", "")}', '') if not sub[0].endswith('.0') else ''
                nodes.append((2, f'§ {sub[4]} {sub[5]}', passage_list(sub[7]) + '\n' + (section_markup(sub_markup) if sub_markup else '')))
    for i, title in enumerate(APPENDICES):
        markup = appendix(body, title, APPENDICES[i + 1:])
        if not markup:
            continue
        notes = numbered_notes(markup) if i == 0 else []
        if len(notes) > 1:
            nodes.append((0, title_case(title), ''))
            nodes += [(1, t, m) for t, m in notes]
        else:
            nodes.append((0, title_case(title), markup))
    return nodes


def label_of(r):
    """(book, start, finish) as a reference ("Mark 6:30-44", "John 2:23-3:21", "Luke 3")."""
    book, start, finish = r
    (c1, v1), (c2, v2) = divmod(start, 1000), divmod(finish, 1000)
    if v1 <= 1 and v2 >= 999:
        return f'{book} {c1}' + (f'-{c2}' if c2 != c1 else '')
    if c1 == c2:
        return f'{book} {c1}:{v1}' + (f'-{v2}' if v2 != v1 else '')
    return f'{book} {c1}:{v1}-{c2}:{v2}'
