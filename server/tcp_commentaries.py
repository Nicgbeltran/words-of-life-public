"""Commentaries from the Text Creation Partnership's keyed transcriptions of early printed books (EEBO-TCP), lane
content-free-classics (2026-12-07): George Hutcheson's Brief Exposition on the XII Small Prophets (1654–1655), the
only Puritan exposition of all twelve, for the books the library was thinnest on. Each volume is TCP's TEI file,
downloaded once into `EEBO-TCP/<id>.xml`; server/library.py's `load_commentaries` asks `read` for each id in
COMMENTARIES.

The transcription is keyed, not OCR: each prophet a `div` (its "Argument" the book's introduction), each chapter a
`div type="chapter"`, and the verses Hutcheson expounds printed before his comment as quotations whose numbers are
marked (`<bibl>Ver. 2.</bibl>`). A run of such quotations starts a comment on those verses, which runs to the next
run; what comes between a chapter's heading and its first verses is that chapter's introduction. The 1650s spelling
is kept; only the long s is printed as s and words broken at a line's end are joined.

Licence (read at the source, each text's README at github.com/textcreationpartnership, 2026-12-07): "the Text
Creation Partnership has waived all copyright and related or neighboring rights to this keyboarded and encoded
edition of the work … according to the terms of the CC0 1.0 Public Domain Dedication"; Hutcheson died in 1674."""
import re
import xml.etree.ElementTree as ET
from pathlib import Path

FOLDER = 'EEBO-TCP'
TEI = '{http://www.tei-c.org/ns/1.0}'
SOURCE = 'https://raw.githubusercontent.com/textcreationpartnership/{0}/master/{0}.xml'
WORKS = {
    'hutcheson-minor-prophets': (('A86936', 'A86934', 'A86932'), 'Hutcheson on the Twelve Minor Prophets', 'Hutcheson',
                                 'Public domain (A Brief Exposition on the XII. Smal Prophets, 1654–1655; Hutcheson died in 1674); '
                                 'the Text Creation Partnership’s keyed transcription (EEBO-TCP A86936, A86934, A86932), released '
                                 'CC0 1.0; the 1650s spelling kept, the long s printed as s'),
}
COMMENTARIES = {cid: (name, short, licence) for cid, (_, name, short, licence) in WORKS.items()}
DOWNLOADS = {f'{FOLDER}/{tcp}.xml': SOURCE.format(tcp) for ids, *_ in WORKS.values() for tcp in ids}
PROPHETS = ['Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah', 'Haggai', 'Zechariah', 'Malachi']
OLD_LETTERS = str.maketrans({'ſ': 's', 'Ʋ': 'U', 'ʋ': 'u', '▪': '.'})
BLOCKS = {'p', 'q', 'epigraph', 'lg', 'list', 'closer', 'trailer', 'opener', 'salute', 'signed'}


def words(element):
    """An element's text as one line: the long s as s, a word broken at a line's end (`char:EOLhyphen`) joined, and an
    illegible letter's mark (`<gap><desc>•</desc></gap>`, keyed on lines of its own) kept inside its word: "th•"."""
    parts = []

    def walk(el):
        if el.tag == f'{TEI}g' and (el.get('ref') or '').endswith('EOLhyphen'):
            parts.append('\x00')
        elif el.tag == f'{TEI}gap':
            parts.append(''.join(''.join(d.itertext()) for d in el.iter(f'{TEI}desc')).strip())
            return
        elif el.text:
            parts.append(el.text)
        for child in el:
            walk(child)
            if child.tail:
                parts.append(child.tail)
    walk(element)
    text = re.sub(r'\s*\x00\s*', '', ''.join(parts))
    return ' '.join(text.translate(OLD_LETTERS).split())


def verse_numbers(element):
    """The verses a quotation's `<bibl>` marks give ("Verſ. 1.", "3.", "Vers;. 3.", "Ver. 3, 4.")."""
    out = []
    for bibl in element.iter(f'{TEI}bibl'):
        out += [int(n) for n in re.findall(r'\d{1,3}', words(bibl))]
    return out


def events(div):
    """A prophet's div in reading order: ('chapter', n), ('verses', [numbers], text), ('p', text)."""
    for child in div:
        tag = child.tag.replace(TEI, '')
        if tag == 'div':
            if child.get('type') == 'chapter':
                yield ('chapter', int(child.get('n') or 0) or None)
            yield from events(child)
        elif tag in BLOCKS:
            numbers = verse_numbers(child) if tag in ('q', 'epigraph', 'p') else []
            text = words(child)
            if text:
                yield ('verses', numbers, text) if numbers else ('p', text)


def prophet(div):
    head = div.find(f'{TEI}head')
    label = (div.get('n') or (words(head) if head is not None else '')).translate(OLD_LETTERS)
    return next((p for p in PROPHETS if label.lower().startswith(p.lower()[:4])), None)


def read_prophet(div, book, counts):
    """(rows, introduction, chapter introductions) for one prophet."""
    verses = counts.get(book) or []
    found, intro, chapter_intros = [], [], {}
    chapter, current = None, None  # current: [chapter, first, last, [paragraphs], commented]
    for event in events(div):
        if event[0] == 'chapter':
            chapter, current = event[1], None
            continue
        if event[0] == 'verses':
            numbers = event[1]
            if chapter is None:
                chapter = 1  # a book of one chapter (Obadiah)
            if current is not None and not current[4] and current[0] == chapter:
                current[2] = max(current[2], *numbers)  # the next verse of the same run of quotations
                current[3].append(event[2])
            else:
                first, last = min(numbers), max(numbers)
                before = found[-1] if found and found[-1][0] == chapter else None
                if before and first <= before[1]:  # a misprinted number (Habakkuk 2:10 keyed "Ver. 1.")
                    first = before[2] + 1
                    last = max(last, first)
                current = [chapter, first, last, [event[2]], False]
                found.append(current)
            continue
        if current is not None:
            current[3].append(event[1])
            current[4] = True
        elif chapter is None:
            intro.append(event[1])
        else:
            chapter_intros.setdefault((book, chapter), []).append(event[1])
    rows = []
    for i, (c, first, last, paragraphs, _) in enumerate(found):
        limit = verses[c - 1] if verses and c <= len(verses) else None
        nxt = found[i + 1] if i + 1 < len(found) and found[i + 1][0] == c else None
        end = nxt[1] - 1 if nxt else (limit or last)
        if nxt and first < nxt[1] < last:  # quoted verses run on past where the next comment starts (Hosea 2:6-9, 2:8)
            last = nxt[1] - 1
        if limit:
            first, last = min(first, limit), min(last, limit)
        rows.append((book, c, first, max(last, min(end, limit or end)), '\n\n'.join(paragraphs)))
    return rows, '\n\n'.join(intro), {k: '\n\n'.join(v) for k, v in chapter_intros.items()}


def read(folder, cid, counts):
    """The commentary `cid`'s (rows, intros, chapters), or None when its files aren't downloaded."""
    ids = WORKS[cid][0]
    paths = [Path(folder) / FOLDER / f'{tcp}.xml' for tcp in ids]
    if not all(p.exists() for p in paths):
        return None
    rows, intros, chapters = [], {}, {}
    for path in paths:
        body = ET.parse(path).getroot().find(f'.//{TEI}body')
        for div in body.iter(f'{TEI}div'):
            book = prophet(div) if div.get('type', '').startswith('exposition') else None
            if not book:
                continue
            found, intro, more = read_prophet(div, book, counts or {})
            rows += [(cid, *row) for row in found]
            if intro:
                intros[book] = intro
            chapters.update(more)
    return rows, intros, chapters
