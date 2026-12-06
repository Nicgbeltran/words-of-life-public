"""Bible reference parsing for the CLI; a port of src/references.ts.

Both read shared/book-aliases.json and must pass tests/reference-cases.json, so a reference
means the same thing in the app and on the command line.
"""
import json
import re
from pathlib import Path

ALIASES = json.loads((Path(__file__).resolve().parents[1] / 'shared/book-aliases.json').read_text())
ALIAS_INDEX = {alias: book for book, names in ALIASES.items() for alias in names}
PATTERN = re.compile(r'^([123]?)\s*([a-z][a-z .]*?)\.?\s*(?:(\d+)(?:\s*[:.]\s*(\d+))?(?:\s*-\s*(\d+)(?:\s*[:.]\s*(\d+))?)?)?$')


def key(name):
    return re.sub(r'[\s.]', '', name.lower())


def find_book(name, books, exact=False):
    """books: list of (name, chapter count). With exact=True only a full book name counts."""
    wanted = key(name)
    if not wanted:
        return None
    for book in books:
        if key(book[0]) == wanted or (book[0] == 'Psalms' and wanted == 'psalm'):
            return book
    if exact:
        return None
    alias = ALIAS_INDEX.get(wanted)
    if alias:
        return next((b for b in books if b[0] == alias), None)
    if len(re.sub(r'^\d', '', wanted)) < 3:
        return None
    prefixed = [b for b in books if key(b[0]).startswith(wanted)]
    return prefixed[0] if len(prefixed) == 1 else None


def normalize(text):
    text = text.strip().lower()
    text = re.sub(r'[‐-―−]', '-', text)
    text = re.sub(r'\s+(?:through|thru|to)\s+(?=\d)', '-', text)
    text = re.sub(r'^(?:first|1st)\s+', '1 ', text)
    text = re.sub(r'^(?:second|2nd)\s+', '2 ', text)
    text = re.sub(r'^(?:third|3rd)\s+', '3 ', text)
    text = re.sub(r'^(iii|ii|i)\s+(?=[a-z])', lambda m: f'{len(m[1])} ', text)
    return re.sub(r'\s+', ' ', text)


def parse_reference(text, books):
    """Returns {'ref': {...}}, {'error': message}, or None when the text is not a reference."""
    match = PATTERN.match(normalize(text))
    if not match:
        return None
    ordinal, name, a, b, c, d = match.groups()
    has_numbers = a is not None
    book = find_book(ordinal + name, books, exact=not has_numbers)
    if not book:
        return None
    n = lambda v: None if v is None else int(v)
    title, chapters = book
    if not has_numbers:
        ref = dict(book=title, chapter=1)
    elif b is not None:
        ref = dict(book=title, chapter=n(a), verse=n(b), endChapter=n(c), endVerse=n(d)) if d is not None \
            else dict(book=title, chapter=n(a), verse=n(b), endVerse=n(c))
    elif chapters == 1 and not (n(a) == 1 and c is None):
        ref = dict(book=title, chapter=1, verse=n(a), endVerse=n(c))  # "Jude 3" is verse 3
    elif c is not None and d is not None:
        ref = dict(book=title, chapter=n(a), endChapter=n(c), endVerse=n(d))
    else:
        ref = dict(book=title, chapter=n(a), endChapter=n(c))
    ref = {k: v for k, v in ref.items() if v is not None}
    if ref.get('endChapter') == ref['chapter']:
        del ref['endChapter']
    if 'endVerse' in ref and ref['endVerse'] == ref.get('verse') and 'endChapter' not in ref:
        del ref['endVerse']
    problem = check_reference(ref, book)
    return {'error': problem} if problem else {'ref': ref}


def check_reference(ref, book):
    title, count = book
    chapters = f"{title} has {count} chapter{'' if count == 1 else 's'}."
    if not 1 <= ref['chapter'] <= count:
        return chapters
    if 'endChapter' in ref and not ref['chapter'] <= ref['endChapter'] <= count:
        return chapters
    if ref.get('verse', 1) < 1 or ref.get('endVerse', 1) < 1:
        return 'Verse numbers start at 1.'
    if 'endChapter' not in ref and 'verse' in ref and ref.get('endVerse', ref['verse']) < ref['verse']:
        return 'The range ends before it starts.'
    return None


def format_passage(ref):
    text = f"{ref['book']} {ref['chapter']}"
    if 'verse' in ref:
        text += f":{ref['verse']}"
    if 'endChapter' in ref:
        text += f"–{ref['endChapter']}" + (f":{ref['endVerse']}" if 'endVerse' in ref else '')
    elif 'endVerse' in ref:
        text += f"–{ref['endVerse']}"
    return text


def passage_contains(ref, item):
    """True when an annotation's verse range overlaps the referenced passage."""
    if item['book'] != ref['book']:
        return False
    first = (ref['chapter'], ref.get('verse', 1))
    last = (ref.get('endChapter', ref['chapter']), ref.get('endVerse', float('inf') if 'endChapter' in ref else ref.get('verse', float('inf'))))
    item_first = (item['chapter'], item['start'])
    item_last = (item.get('end_chapter') or item['chapter'], item.get('end_verse') or item['end'])
    return item_last >= first and item_first <= last
