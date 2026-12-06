"""A reader for LaParola's texts (laparola.net), enough to load Vincent's Word Studies once into
Words of Life's own database; it has no SWORD module. Nothing reads LaParola at reading time.

`server.opendata` downloads a text as LaParola publishes it in its own repository: an `info.json`
listing the books (`divisions`, as two-letter codes such as RM, C1, JD) and the chapters
(`sections`, RM8 for Romans 8), and a page per chapter in which each verse's notes sit in

    <span class="v RM8_2" data-id="RM8_2"><b>The law of the Spirit of life (ὁ νόμος …)</b><br>Text…<br><br></span>

Each note there is a bold heading on its own line (the English words, often with the Greek
discussed) and the lines under it, up to the next heading.
"""
import html
import json
import re
from pathlib import Path

VERSE = re.compile(r'<span class="v [^"]*" data-id="[A-Z0-9]+?_(\d+)">(.*?)</span>\s*(?=<span class="v-num|</div>)', re.S)
# Vincent's "N.T.°": a word found only here in the New Testament.
DEGREE = re.compile(r'<sup>\s*o\s*</sup>')


def text(fragment):
    """A line of LaParola's markup as plain text: its Scripture links and italics as their words."""
    fragment = DEGREE.sub('°', fragment)
    fragment = re.sub(r'<[^>]+>', '', fragment)
    return ' '.join(html.unescape(fragment).split())


def notes(markup):
    """One verse's notes as paragraphs: each heading on its own line above the lines under it."""
    out = []
    for line in re.split(r'<br\s*/?>', markup):
        line = line.strip()
        words = text(line)
        if not words:
            continue
        if line.startswith('<b>') or not out:
            out.append([words])
        else:
            out[-1].append(words)
    return '\n\n'.join('\n'.join(note) for note in out)


def chapters(info, books):
    """(book, chapter, page name) for each of info.json's sections; `books` are the book names in the
    order of its `divisions`."""
    codes = sorted(zip(info['divisions'], books), key=lambda c: -len(c[0]))
    for section in info['sections']:
        for code, book in codes:
            number = section[len(code):]
            if section.startswith(code) and number.isdigit():
                yield book, int(number), section
                break


def read_commentary(folder, books):
    """(book, chapter, verse, last, text) for each verse with notes; `books` as in `chapters`."""
    folder = Path(folder)
    info = json.loads((folder / 'info.json').read_text(encoding='utf-8'))
    if len(info['divisions']) != len(books):
        raise ValueError(f"{folder.name} has {len(info['divisions'])} books, expected {len(books)}")
    rows = []
    for book, chapter, page in chapters(info, books):
        path = folder / f'{page}.html'
        if not path.exists():
            continue
        for m in VERSE.finditer(path.read_text(encoding='utf-8')):
            body = notes(m[2])
            if body:
                rows.append((book, chapter, int(m[1]), int(m[1]), body))
    return rows
