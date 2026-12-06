"""Classic commentaries lane content-puritans added (2026-11-21): verse-by-verse expositions the
research found only at Monergism (whose terms bar its editions from apps), read instead from
archive.org's OCR of public-domain scans. server/library.py loads them with its other commentary
sources (`load_commentaries` asks `read` for each id in COMMENTARIES): each comment a row
(id, book, chapter, first verse, last verse, text), what comes before a book's first chapter its
introduction, and what comes between a chapter's heading and its first verse that chapter's.

The OCR is read by server/classic_books.py's `scan_blocks` (running heads and page numbers out,
paragraphs a page broke joined, a page's footnotes kept with their paragraph). A chapter begins where
a block matches the commentary's `chapter` pattern (its number, Roman or Arabic, in the first
group); a verse's comment where a paragraph opens with its number (`verse`: first verse, and last
in a range), accepted only when it comes after the verse before it, at most a few verses on, and
within the chapter, so a numbered point in the comment ("1. The first reason …") is not mistaken
for one. The text is the OCR's, uncorrected, and each licence says so."""
import re
from pathlib import Path

from server import classic_books

ARCHIVE = 'https://archive.org/download/'
ROMAN = {'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100}


def number(text):
    """A chapter's number as printed, Roman ("XIV", "XL" for XI misread as is) or Arabic."""
    text = re.sub(r'\s+', '', text.strip().rstrip('.,'))
    if text.isdigit():
        return int(text)
    if text.islower() and 'n' not in text:  # printed in small letters ("xl.", "lii."): its l is fifty
        text = text.upper().replace('H', 'II').replace('Y', 'V')
    else:  # the OCR's n for ii, l or 1 for I, H for II, Y for V ("Yin", "XVIl", "IH")
        text = text.replace('n', 'ii').replace('l', 'I').replace('1', 'I').upper().replace('H', 'II').replace('Y', 'V')
    if text.isdigit():
        return int(text)
    if not re.fullmatch(r'[IVXLC]+', text):
        return None
    if not re.fullmatch(r'C{0,3}(?:XC|XL|L?X{0,3})(?:IX|IV|V?I{0,3})', text) and text.endswith('L'):
        text = text[:-1] + 'I'  # "XVIL", "XXL": the OCR's L for a last I
    total = 0
    for i, ch in enumerate(text):
        value = ROMAN[ch]
        total += -value if i + 1 < len(text) and ROMAN[text[i + 1]] > value else value
    return total


def paragraphs(paths):
    """The OCR's blocks as (text, its page's notes in brackets after it)."""
    out = []
    for path in paths:
        for block, notes in classic_books.scan_blocks(Path(path).read_text(encoding='utf-8', errors='replace')):
            out.append((block, ''.join(f' [Note: {note}]' for note in notes)))
    return out


def read_commentary(paths, spec, counts):
    """(rows, intros, chapters) for one commentary, as `spec` describes it (see the module's
    docstring): `book` (or `books`, a pattern → book list for a commentary on several), `start`,
    `stop`, `chapter`, `verse`, `drop`, `most` (verses a comment may skip ahead, default 3)."""
    blocks = paragraphs(paths)
    start = re.compile(spec['start'])
    found = [i for i, (b, _) in enumerate(blocks) if start.search(b)]
    begin = found[spec.get('nth', 1) - 1] if len(found) >= spec.get('nth', 1) else len(blocks)
    stop = re.compile(spec.get('stop') or r'(?!x)x')
    chapter_head = re.compile(spec['chapter'])
    verse_head = re.compile(spec.get('verse') or r'(?!x)x')
    drop = re.compile(spec.get('drop') or r'(?!x)x')
    book = spec['book']
    verses = counts.get(book) or []
    rows, intros, chapter_intros = [], {}, {}
    intro, current = [], None  # current: [chapter, first, last, [paragraphs]] or [chapter, None, None, [intro paragraphs]]
    whole = spec.get('whole_chapters')  # a comment on each chapter (or psalm) as a whole, from the verses its heading names
    if spec.get('first_chapter'):
        current = [spec['first_chapter'], None, None, []]

    def close():
        if current is None:
            return
        text = '\n\n'.join(current[3]).strip()
        if not text:
            return
        if whole:
            end = verses[current[0] - 1] if verses and current[0] <= len(verses) else 999
            rows.append((spec['id'], book, current[0], current[1] or 1, current[2] or end, text))
        elif current[1] is None:
            chapter_intros[(book, current[0])] = text
        else:
            rows.append((spec['id'], book, current[0], current[1], current[2], text))

    for block, notes in blocks[begin + (1 if spec.get('skip_start') else 0):]:
        if stop.search(block):
            break
        if drop.search(block):
            continue
        m = chapter_head.match(block) if len(block) < 120 else None
        n = number(m[1]) if m else None
        if n and (current is None or n == current[0] + 1 or n > current[0] and n - current[0] <= spec.get('skip', 6) or
                  whole and n == current[0] and m.lastindex and m.lastindex >= 2 and m[2]) and (not verses or n <= len(verses)):
            close()
            current = [n, None, None, []]
            if whole and m.lastindex and m.lastindex >= 2 and m[2]:  # "CHAPTER III. 12-27."
                current[1:3] = [int(m[2]), int(m[3]) if m.lastindex >= 3 and m[3] else None]
            continue
        if current is None:
            intro.append(block + notes)
            continue
        if spec.get('fixed_chapter') and current[0] != spec['fixed_chapter']:
            current[0] = spec['fixed_chapter']
        v = verse_head.match(block) if not whole else None
        if v and int(v[1]) == 1 and (current[2] or 0) >= 4 and not spec.get('fixed_chapter') and \
                (not verses or current[0] < len(verses)):  # verse 1 again: a chapter whose heading the OCR lost
            close()
            current = [current[0] + 1, None, None, []]
        if v:
            first = int(v[1])
            last = int(v.group(2)) if v.lastindex and v.lastindex >= 2 and v.group(2) else first
            limit = verses[current[0] - 1] if verses and current[0] <= len(verses) else 200
            previous = current[2] or 0
            if previous < first <= previous + spec.get('most', 3) and first <= last <= limit:
                close()
                current = [current[0], first, last, [block + notes]]
                continue
        current[3].append(block + notes)
    close()
    # Each comment runs to the next one in its chapter (the last to the chapter's end), so a verse
    # whose number the OCR lost still finds the comment that holds it.
    for i, row in enumerate(rows):
        nxt = rows[i + 1] if i + 1 < len(rows) and rows[i + 1][2] == row[2] else None
        end = nxt[3] - 1 if nxt else (verses[row[2] - 1] if verses and row[2] <= len(verses) else row[4])
        rows[i] = row[:4] + (max(row[4], end),) + row[5:]
    if intro:
        intros[book] = '\n\n'.join(intro).strip()
    return rows, intros, chapter_intros


# (id, name, short, archive.org identifiers, book, edition, spec)
SOURCES = {}
COMMENTARIES = {}
DOWNLOADS = {}


def add(cid, name, short, ids, book, edition, spec, rights='Public domain (archive.org: “NOT_IN_COPYRIGHT”)'):
    SOURCES[cid] = {'id': cid, 'ids': ids, 'book': book, **spec}
    COMMENTARIES[cid] = (name, short, f'{rights}; archive.org’s OCR of {edition} ({", ".join(ids)}), uncorrected: misread words '
                                      f'and stray marks remain')
    DOWNLOADS.update({f'Archive/{i}_djvu.txt': f'{ARCHIVE}{i}/{i}_djvu.txt' for i in ids})


def read(folder, cid, counts):
    """The commentary `cid`'s (rows, intros, chapters), or None when its files aren't downloaded."""
    spec = SOURCES[cid]
    paths = [Path(folder) / 'Archive' / f'{i}_djvu.txt' for i in spec['ids']]
    if not all(p.exists() for p in paths):
        return None
    return read_commentary(paths, spec, counts or {})


# Hodge on 2 Corinthians (Carter, 1860, the first edition's year after 1859): each verse printed
# before its comment ("3. Blessed be God, even the Father …").
add('hodge-2-corinthians', 'Hodge on 2 Corinthians', 'Hodge 2 Cor', ('expositionofseco00hodg',), '2 Corinthians',
    'Carter’s edition (New York, 1860)',
    {'start': r'^CHAPTER I\.$', 'chapter': r'^CHAPTER ([IVXLHYl]{1,6})\.?$', 'verse': r'^(\d{1,2})\. (?=[A-Z(“"\'])', 'most': 8})

CHAPTER_HEAD = r'^CHAP(?:TE[REK]|\.) ([IVXLCHYivxlchyn1 ]{1,9})[.,]?(?:\s*[—–-]\s*Continued\.?)?$'
VERSE_NUMBER = r'^(\d{1,3})(?:\s*[-—–]\s*(\d{1,3}))?\. (?=[A-Z(“"\'/])'
VER = r'^Ver(?:se)?s?\.? (\d{1,3})(?:\s*[-—–]\s*(\d{1,3}))?[.,]?\s*(?:[—–-]|(?=[“"\'A-Z]))'

# Charles Bridges on Proverbs (Carter, 1865), Ecclesiastes (Carter, 1860) and Psalm 119 (Seeley, 1845):
# each verse printed before its comment ("7. The fear of the Lord is the beginning …").
add('bridges-proverbs', 'Bridges on Proverbs', 'Bridges Prov', ('expositionprover00briduoft',), 'Proverbs',
    'Carter’s edition (New York, 1865)', {'start': r'^PREFACE', 'chapter': CHAPTER_HEAD, 'verse': VERSE_NUMBER, 'most': 6})
add('bridges-ecclesiastes', 'Bridges on Ecclesiastes', 'Bridges Eccl', ('expositionofbook00bridrich',), 'Ecclesiastes',
    'Carter’s edition (New York, 1860)', {'start': r'^PREFACE', 'chapter': CHAPTER_HEAD, 'verse': VERSE_NUMBER, 'most': 6})
add('bridges-psalm-119', 'Bridges on Psalm 119', 'Bridges Ps 119', ('expositionofpsal00briduoft',), 'Psalms',
    'Seeley’s edition (London, 1845)', {'start': r'^PREFACE', 'chapter': r'^(?!x)x', 'first_chapter': 119, 'fixed_chapter': 119,
                                        'verse': VERSE_NUMBER, 'most': 4, 'stop': r'^INDEX'})
# Leighton on 1 Peter (Presbyterian Board, 1864): "Ver. 4. — To an inheritance incorruptible …".
add('leighton-1-peter', 'Leighton on 1 Peter', 'Leighton', ('1864practicalcom01leiguoft', '1864practicalcom02leiguoft'), '1 Peter',
    'the Presbyterian Board of Publication’s edition (Philadelphia, 1864), two volumes',
    {'start': r'^CHAPTER I,?$', 'chapter': CHAPTER_HEAD, 'verse': VER, 'most': 8, 'stop': r'^INDEX\.?$'})
# Andrew Bonar on Leviticus (Carter, 1851): "Ver. 1. "And the Lord called unto Moses …"".
add('bonar-leviticus', 'Bonar on Leviticus', 'Bonar Lev', ('commentaryonbook00bona',), 'Leviticus', 'Carter’s edition (New York, 1851)',
    {'start': r'^CHAPTER I\.$', 'nth': 1, 'chapter': CHAPTER_HEAD, 'verse': VER, 'most': 10, 'drop': r'Continued\.?$'})
# Psalm by psalm: Andrew Bonar's Christ and His Church in the Book of Psalms (Nisbet, 1859) and
# Plumer's Studies in the Book of Psalms (Lippincott, 1867), each psalm's comment one row.
add('bonar-psalms', 'Bonar: Christ and His Church in the Psalms', 'Bonar Pss', ('christhischurchi00bona',), 'Psalms',
    'Nisbet’s edition (London, 1859)', {'start': r'^PSALM I\.$', 'chapter': r'^PSALM ([IVXLCHYivxlchyn1 ]{1,10})\.?$', 'whole_chapters': True,
                                        'skip': 3})
add('plumer-psalms', 'Plumer’s Studies in the Book of Psalms', 'Plumer', ('studiesinbookofp00plum',), 'Psalms',
    'Lippincott’s edition (Philadelphia, 1867)', {'start': r'^1\. The Wonderful Character', 'chapter': r'^(?:PSALM|Psalm) ([IVXLCHYivxlchyn1 ]{1,10})\.?$',
                                                  'whole_chapters': True, 'skip': 6})
# Fairbairn on Ezekiel (T. & T. Clark, 1876), a section to each chapter or part of one.
add('fairbairn-ezekiel', 'Fairbairn on Ezekiel', 'Fairbairn', ('ezekielandtheboo00fairuoft',), 'Ezekiel', 'T. & T. Clark’s edition (Edinburgh, 1876)',
    {'start': r'^CHAPTER I\.$', 'chapter': r'^CHAPTER ([IVXLCHYivxlchyn1 ]{1,9})\.?(?:\s*[-—–]\s*[IVXL1]+\.)?(?:\s+(\d{1,2})\s*[-—–]\s*(\d{1,2})\.)?$',
     'whole_chapters': True, 'skip': 6})
# J. A. Alexander on Acts (Scribner, 1857), two volumes: each verse printed before its comment.
add('alexander-acts', 'Alexander on Acts', 'Alexander', ('actsofapostlesex01alexiala', 'actsofapostlesex02alexiala'), 'Acts',
    'Scribner’s edition (New York, 1857), two volumes',
    {'start': r'^1\. The former treatise have I made', 'first_chapter': 1, 'chapter': CHAPTER_HEAD, 'verse': VERSE_NUMBER, 'most': 6})
