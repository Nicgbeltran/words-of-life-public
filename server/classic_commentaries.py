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
for one. The text is the OCR's, uncorrected, and each licence says so.

A commentary on several books names its `parts`: each a book and the pattern of the block it begins at
(with any setting of its own), read as a commentary of its own up to the next part. Where the OCR
misread the verse numbers themselves (`misread`: "(Ver. o.)" for 5, "(Ver. 10.)" for 16), each number
is read as the OCR printed it when that fits, else as the reading of its letters that fits (the next
verse first), else, with `sequence` (a scan whose every verse mark opens a paragraph), as the next
verse."""
import json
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
        text = text.upper().replace('H', 'II').replace('Y', 'V').replace('M', 'III')  # m for iii ("xm")
    else:  # the OCR's n for ii, l, 1 or T for I, H for II, Y for V ("Yin", "XVIl", "IH", "CHAPTER T.")
        text = text.replace('n', 'ii').replace('l', 'I').replace('1', 'I').replace('T', 'I').upper().replace('H', 'II').replace('Y', 'V')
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


def paragraphs(paths, **options):
    """The OCR's blocks as (text, its page's notes in brackets after it); `options` go to scan_blocks."""
    out = []
    for path in paths:
        for block, notes in classic_books.scan_blocks(Path(path).read_text(encoding='utf-8', errors='replace'), **options):
            out.append((block, ''.join(f' [Note: {note}]' for note in notes)))
    return out


def scan_options(spec):
    """The scan's own running-head and footnote patterns for scan_blocks (`bracket_head`, `footnote`; None for none)."""
    return {k: re.compile(spec[k]) if isinstance(spec[k], str) else spec[k] for k in ('bracket_head', 'footnote') if k in spec}


def letters(text):
    """A verse's letters, to compare an old print's with the KJV's: lower case, the long s the OCR read as f, u and v,
    i and j each read as one."""
    return re.sub(r'[^a-z]', '', text.lower().replace('s', 'f').replace('v', 'u').replace('j', 'i'))


def trigrams(text):
    t = letters(text)
    return {t[i:i + 3] for i in range(len(t) - 2)}


def verse_by_text(text, chapter, least=0.5):
    """The verse of `chapter` (each verse's trigrams) that `text`, a heading's verse as the OCR read it, prints, or None:
    the one holding most of the first 90 characters' letter triples, when it holds at least half of them."""
    grams = trigrams(text[:90])
    if len(grams) < 12:
        return None
    share, verse = max(((len(grams & v) / len(grams), k) for k, v in enumerate(chapter, 1)), default=(0, None))
    return verse if share >= least else None


def kjv_texts(folder, books):
    """{(book, chapter): [each verse's text]} for `books` from the KJV downloaded with the translations, or None."""
    from server import library  # library loads these commentaries: imported here, not at the top
    path = Path(folder) / 'HelloAO' / 'translations' / 'eng_kjv.json'
    if not path.exists():
        return None
    out = {}
    for book in json.loads(path.read_text(encoding='utf-8'))['books']:
        title = library.BY_USFM.get(book['id'])
        if title not in books:
            continue
        for k, c in enumerate(book['chapters'], 1):
            verses = {i['number']: ' '.join(x if isinstance(x, str) else x.get('text', '') for x in i['content'])
                      for i in c['chapter']['content'] if i['type'] == 'verse'}
            out[(title, k)] = [verses.get(n, '') for n in range(1, max(verses, default=0) + 1)]
    return out


# The other digits an OCR'd verse number's characters may stand for.
MISREAD = {'0': '096', 'o': '05', 'O': '0', 'D': '0', '8': '83', '3': '38', 'S': '85', 's': '5', 'G': '6', 'b': '6', 'l': '1',
           'I': '1', 'i': '1', 't': '1', '/': '7', '1': '147', '2': '2', 'z': '2', 'Z': '2', '4': '4', '5': '5', '6': '6',
           '7': '7', '9': '9', 'g': '9', 'B': '8'}


def as_printed(token):
    """A verse number as the OCR printed it, its l, I and O read as 1 and 0; None when it isn't one."""
    digits = token.replace(' ', '').translate(str.maketrans('lIiOo', '11100'))  # "1 6" for 16
    return int(digits) if digits.isdigit() else None


def readings(token):
    """Every number a misread verse number may be (each character's other readings; others left out)."""
    options = ['']
    for ch in token.replace('U', '11'):  # "Verse U." for 11
        if ch in MISREAD:
            options = [o + d for o in options for d in MISREAD[ch]][:81]
    return {int(o) for o in options if o}


def verse_number(token, previous, most, limit, sequence=False):
    """The verse a misread number gives after `previous`, or None (see the module's docstring)."""
    fits = lambda n: n is not None and previous < n <= previous + most and n <= limit  # noqa: E731
    printed = as_printed(token)
    if fits(printed):
        return printed
    options = readings(token)
    if previous + 1 in options and previous + 1 <= limit:
        return previous + 1
    fitting = sorted(n for n in options if fits(n))
    if fitting:
        return fitting[0]
    return previous + 1 if sequence and previous + 1 <= limit else None


def read_parts(blocks, spec, counts, texts=None):
    """A commentary on several books: each part read on its own up to the next."""
    starts, at = [], 0
    for part in spec['parts']:
        pattern = re.compile(part['start'])
        hits = [i for i in range(at + 1 if any(s is not None for s in starts) else 0, len(blocks)) if pattern.search(blocks[i][0])]
        nth = part.get('nth', 1)
        starts.append(hits[nth - 1] if len(hits) >= nth else None)
        at = starts[-1] if starts[-1] is not None else at
    rows, intros, chapters = [], {}, {}
    base = {k: v for k, v in spec.items() if k != 'parts'}
    for k, part in enumerate(spec['parts']):
        if starts[k] is None:
            continue
        end = next((s for s in starts[k + 1:] if s is not None), len(blocks))
        # A part on only some of a book's verses (Lightfoot's Ephesians 1:1–14) names how far it goes.
        known = {**counts, part['book']: part['verses']} if part.get('verses') else counts
        found, more, inner = read_commentary(None, {**base, **part, 'start': '', 'nth': 1}, known, blocks[starts[k]:end], texts)
        rows += found
        for b, t in more.items():  # a book read in two parts (Baron's Zechariah) keeps both introductions
            intros[b] = intros[b] + '\n\n' + t if b in intros else t
        chapters.update(inner)
    return rows, intros, chapters


def read_by_running_heads(blocks, spec, counts):
    """Lectures placed by their pages' running heads (`running`: chapter, first and last verse, "Lecture V—Chapter
    1 : 6-9."): each run of pages under one passage a comment, from the lecture's opening before its first such page
    (its heading, `lecture`, or its passage, `opening`, printed in a box, which the OCR read as a note, or quoted at
    the head of its text); what comes
    before the first its book's introduction. A lecture none of whose heads could be read, between two that were, is on
    the verses between theirs. A comment runs to the verse before the next one in its chapter."""
    book, verses = spec['book'], counts.get(spec['book']) or []
    running = re.compile(spec['running'])
    lecture = re.compile(spec.get('lecture') or r'(?!x)x')
    opening = re.compile(spec.get('opening') or r'(?!x)x')
    stop = re.compile(spec.get('stop') or r'(?!x)x')
    drop = re.compile(spec.get('drop') or r'(?!x)x')
    strip = re.compile(spec.get('strip') or r'(?!x)x')
    end = next((i for i, (b, _) in enumerate(blocks) if stop.search(b)), len(blocks))
    opens = {j for j, (b, n) in enumerate(blocks[:end]) if lecture.search(b) or opening.search(b) or opening.search(n)}

    def figure(token):  # a head's number, its Greek τ and ι (the OCR's 1) read as 1
        return as_printed(token.translate({ord('τ'): '1', ord('ι'): '1'})) if token else None

    def chapter_end(chapter):
        return verses[chapter - 1] if verses and chapter <= len(verses) else None

    def opened(since, i):  # where the lecture whose first head is block i opens: its heading, with its box after it
        found = [j for j in range(since, i) if j in opens]
        if not found:
            return i
        j = found[-1]
        while j - 1 in opens or (j - 2 in opens and j - 2 >= since):
            j = j - 1 if j - 1 in opens else j - 2
        return j

    sections = []  # [start block, chapter, first, last, first head's block]
    for i, (block, _) in enumerate(blocks[:end]):
        m = running.search(block)
        if not m:
            continue
        chapter, first = figure(m[1]), figure(m[2])
        last = figure(m[3]) if m.lastindex >= 3 and m[3] else None
        if not chapter or not first:
            continue
        limit = chapter_end(chapter) or 200
        if (verses and chapter > len(verses)) or not 1 <= first <= limit or (last and not first <= last <= limit):
            continue  # a misread head
        if sections and sections[-1][1:3] == [chapter, first]:
            sections[-1][3] = sections[-1][3] or last
            continue
        if sections and (chapter, first) < tuple(sections[-1][1:3]):
            continue  # a head out of order: a misread number
        since = sections[-1][4] + 1 if sections else 0
        sections.append([opened(since, i), chapter, first, last, i])
    # A lecture that opens after a section's first head and before the next section's opening, where the verses
    # between theirs are commented on nowhere else: those verses' lecture, its heads unread ("Chapter 1 : το").
    for k in range(len(sections) - 2, -1, -1):
        a, b = sections[k], sections[k + 1]
        inside = sorted(j for j in opens if a[4] < j < b[0] - 2)
        done = a[3] or a[2]
        if not inside:
            continue
        if b[1] == a[1] and done + 1 <= b[2] - 1:
            gap = (a[1], done + 1, b[2] - 1)
        elif b[1] == a[1] + 1 and chapter_end(a[1]) and done < chapter_end(a[1]):
            gap = (a[1], done + 1, chapter_end(a[1]))
        elif b[1] == a[1] + 1 and b[2] > 1:
            gap = (b[1], 1, b[2] - 1)
        else:
            continue
        j = opened(inside[0], inside[-1] + 1)
        sections.insert(k + 1, [j, gap[0], gap[1], gap[2], j])
    rows, intro = [], []

    def kept(part):  # each block's text and notes, but the heads and headings; a dropped block's notes kept
        text = []
        for block, notes in part:
            block = strip.sub('', block, count=1).strip()
            if block and not drop.search(block):
                text.append(block + notes)
            elif notes.strip():
                text.append(notes.strip())
        return text

    for k, (start, chapter, first, last, _) in enumerate(sections):
        stop_at = sections[k + 1][0] if k + 1 < len(sections) else end
        nxt = sections[k + 1] if k + 1 < len(sections) and sections[k + 1][1] == chapter else None
        end_verse = max(last or 0, nxt[2] - 1) if nxt else (last or chapter_end(chapter) or first)
        rows.append((spec['id'], book, chapter, first, max(first, end_verse), '\n\n'.join(kept(blocks[start:stop_at]))))
    intro = kept(blocks[:sections[0][0] if sections else end])
    return rows, ({book: '\n\n'.join(intro)} if intro else {}), {}


def read_commentary(paths, spec, counts, blocks=None, texts=None):
    """(rows, intros, chapters) for one commentary, as `spec` describes it (see the module's
    docstring): `book` (or `parts`, for a commentary on several), `start`, `stop`, `chapter`, `verse`,
    `drop`, `most` (verses a comment may skip ahead, default 3), `misread` and `sequence`; or
    `running`, for lectures placed by their running heads (`read_by_running_heads`). Settings for
    rougher scans: `rejoin` (a paragraph a dropped running head broke made whole again), `keep_notes`
    (a dropped block's page notes kept), `repeats` (a verse mark equal to the verse before continues
    its comment), `verse_chapter` (a mark naming another chapter, "9:1.)", is no verse), `widen` (verses
    printed one after another before one comment are one row) and `match_text` (a heading's verse found
    by its words in the KJV, `texts`, where the OCR misread the numbers past reading)."""
    blocks = paragraphs(paths, **scan_options(spec)) if blocks is None else blocks
    if spec.get('parts'):
        return read_parts(blocks, spec, counts, texts)
    if spec.get('running'):
        return read_by_running_heads(blocks, spec, counts)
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
    # current: [chapter, first, last, [[paragraph, its notes]], whether it holds only verse headings so far]
    # (first None: the chapter's introduction)
    intro, current = [], None
    whole = spec.get('whole_chapters')  # a comment on each chapter (or psalm) as a whole, from the verses its heading names
    if spec.get('first_chapter'):
        current = [spec['first_chapter'], None, None, [], True]
    rejoin, widen = spec.get('rejoin'), spec.get('widen')
    other_chapter = re.compile(spec['verse_chapter']) if spec.get('verse_chapter') else None
    label = re.compile(spec.get('label') or r'(?!x)x')  # a speaker's or part's label before a verse heading
    grams = {}  # (book, chapter): each verse's trigrams, for `match_text`

    def close():
        if current is None:
            return
        text = '\n\n'.join(b + n for b, n in current[3]).strip()
        if not text:
            return
        if whole:
            end = verses[current[0] - 1] if verses and current[0] <= len(verses) else 999
            rows.append((spec['id'], book, current[0], current[1] or 1, current[2] or end, text))
        elif current[1] is None:  # (a chapter Hall's preface reopens keeps both introductions)
            key = (book, current[0])
            chapter_intros[key] = chapter_intros[key] + '\n\n' + text if key in chapter_intros else text
        else:
            rows.append((spec['id'], book, current[0], current[1], current[2], text))

    # A title (`titles_open`, `opens`) and what follows it up to the next verse's heading, held for the comment it opens
    # (or the chapter's introduction, where a chapter's heading comes first).
    held, holding = [], [False]

    def add(block, notes, head=False):
        if holding[0] and not head:
            held.append([block, notes])
            return
        paras = current[3]
        paras.extend(held)
        held.clear()
        holding[0] = False
        if rejoin and paras and re.match(r'[a-z]', block) and not re.search(r'[.!?:"”’)]$', paras[-1][0]):
            last = paras[-1][0]
            paras[-1] = [last[:-1] + block if last.endswith('-') else f'{last} {block}', paras[-1][1] + notes]
        else:
            paras.append([block, notes])
        if not head and len(block) >= 20:
            current[4] = False

    def keep(notes):  # a dropped block's notes (`keep_notes`)
        if not notes or not spec.get('keep_notes'):
            return
        if current is None:
            intro.append(notes.strip())
        elif current[3]:
            current[3][-1][1] += notes
        else:
            current[3].append(['', notes.strip()])

    def by_text(block, previous, limit):
        """(first, last, where its heading begins) of a heading whose verse's words name it (`match_text`), or None."""
        key = (book, current[0])
        if key not in grams:
            grams[key] = [trigrams(v) for v in (texts or {}).get(key, [])]
        chapter = grams[key]
        heads = [m for m in verse_head.finditer(block)]
        for i, m in enumerate(heads):
            if m.start() > 60:
                break
            first = verse_by_text(block[m.end():], chapter)
            if first is None:
                continue
            if not previous < first <= min(previous + spec.get('most', 3), limit):
                return None  # a verse already commented on, printed again (or a later verse's words): no heading
            last = first
            for later in heads[i + 1:]:
                k = verse_by_text(block[later.end():], chapter)
                last = k if k and last < k <= limit else last
            return first, last, m.start()
        return None

    strip = re.compile(spec['strip']) if spec.get('strip') else None  # a running head the OCR ran into its page's text
    # Another writer's title page and preface (`front`: Hall's and Reynolds's in Burroughs's Hosea), up to the next chapter
    # heading, are that chapter's introduction, even where the chapter is the one already open.
    front, fronting = re.compile(spec.get('front') or r'(?!x)x'), False
    split = re.compile(spec['split']) if spec.get('split') else None  # where a verse's mark sits inside a paragraph
    opens = re.compile(spec.get('opens') or r'(?!x)x')

    def pieces():
        for block, notes in blocks[begin + (1 if spec.get('skip_start') else 0):]:
            parts = split.split(block) if split else [block]
            yield from ((part, '') for part in parts[:-1])
            yield parts[-1], notes

    for block, notes in pieces():
        if strip:
            block = strip.sub('', block, count=1).strip()
            if not block:
                keep(notes)
                continue
        if stop.search(block):
            break
        if drop.search(block):
            keep(notes)
            continue
        if current is not None and not fronting and front.search(block):
            current[3].extend(held)
            held.clear()
            holding[0] = False
            close()
            current, fronting = [current[0], None, current[2], [], True], True
        m = chapter_head.match(block) if len(block) < 120 else None
        n = number(m[1]) if m else None
        if n and (current is None or n == current[0] + 1 or n > current[0] and n - current[0] <= spec.get('skip', 6) or
                  fronting and n == current[0] or
                  whole and n == current[0] and m.lastindex and m.lastindex >= 2 and m[2]) and (not verses or n <= len(verses)):
            carried = list(held)
            held.clear()
            holding[0] = False
            if spec.get('chapter_titles') and re.search(r'[A-Za-z]{3}', block[m.end():]):
                carried.append([block, notes])  # a heading with its section's title ("Chap. 3. — Joshua the High Priest …")
            if fronting:  # the title page and preface before it are its introduction; its verses go on where they were
                current, fronting = [n, None, current[2] if n == current[0] else None, current[3] + carried, True], False
                continue
            close()
            current = [n, None, None, carried, True]
            if whole and m.lastindex and m.lastindex >= 2 and m[2]:  # "CHAPTER III. 12-27."
                current[1:3] = [int(m[2]), int(m[3]) if m.lastindex >= 3 and m[3] else None]
            elif m.lastindex and m.lastindex >= 2 and m[2]:  # a heading that opens mid-chapter ("CHAPTER IX. 20-32.")
                current[2] = int(m[2]) - 1
            if not (spec.get('chapter_rest') and block[m.end():].strip()):
                continue
            block, n = block[m.end():].strip(), None  # the first verse printed on the heading's line ("CHAP. I Verfe 1. …")
        if n and current is not None and n == current[0] and current[1] is not None and spec.get('titles_open'):
            held.append([block, notes])  # a lecture's title mid-chapter ("… CHAPTER III. 10-18."): the next comment's opening
            holding[0] = True
            continue
        if opens.search(block) and current is not None and current[1] is not None and not verse_head.match(block):
            held.append([block, notes])  # a part's heading (Mayor's "ON FALSE TEACHERS (Ch. II).") opens the next comment
            holding[0] = True
            continue
        if current is None:
            intro.append(block + notes)
            continue
        if spec.get('fixed_chapter') and current[0] != spec['fixed_chapter']:
            current[0] = spec['fixed_chapter']
        limit = verses[current[0] - 1] if verses and current[0] <= len(verses) else 200
        previous = current[2] or 0
        if spec.get('match_text') and not whole:
            hit = by_text(block, previous, limit)
            if hit:
                first, last, at = hit
                if widen and current[4] and current[1] is not None and first == previous + 1:
                    current[2] = last
                    add(block, notes, head=True)
                    continue
                before = block[:at].strip()
                labelled = bool(before) and label.fullmatch(before)  # a speaker's label opens the comment with the verse
                if before and not labelled:
                    add(before, '', head=True)  # the end of the verse before, its line run into this heading
                close()
                current = [current[0], first, last, [], True]
                add(block if labelled else block[at:], notes, head=True)
                continue
            # The verse's own words run on past its heading's line are still the heading (so a verse printed after
            # it still joins its row, with `widen`), and so is its heading printed again for its second half ("Verfe 5.
            # I raised thee up …"), which keeps a speaker's label before it in its row.
            chapter = grams.get((book, current[0])) or []
            own = current[1] is not None and verse_by_text(block, chapter[current[1] - 1:current[2]]) is not None
            add(block, notes, head=own and (current[4] or bool(verse_head.match(block))))
            continue
        v = verse_head.match(block) if not whole else None
        named = other_chapter.match(block) if v and other_chapter else None
        chapter_named = number(named[1]) if named else None
        if chapter_named and chapter_named == current[0] + 1 and (not verses or chapter_named <= len(verses)):
            close()  # a mark naming the next chapter ("Chap. ix. Verse 1.—"): that chapter, its heading never printed
            current = [chapter_named, None, None, [], True]
            limit = verses[current[0] - 1] if verses and current[0] <= len(verses) else 200
            previous = 0
        elif named and chapter_named != current[0]:
            v = None  # a reference to another chapter ("(See Zech. 9:1.)" broken at the page), not a verse's mark
        misread = spec.get('misread')
        # A misread "1" that may be the next verse ("V. 1, 8." for 7, 8) is that verse, not a new chapter.
        again = v[1].strip() == '1' and (current[2] or 0) + 1 not in readings(v[1]) if v and misread else v and as_printed(v[1]) == 1
        if again and (current[2] or 0) >= 4 and not spec.get('fixed_chapter') and \
                (not verses or current[0] < len(verses)):  # verse 1 again: a chapter whose heading the OCR lost
            close()
            current = [current[0] + 1, None, None, [], True]
            limit = verses[current[0] - 1] if verses and current[0] <= len(verses) else 200
            previous = 0
        elif v and spec.get('lost_chapters') and current[1] is not None and (not verses or current[0] < len(verses)):
            # A verse well before the last, where every verse mark is a plain "Verse 3. —": the next chapter, its
            # heading never printed (Lawson's Esther runs from 6:14 into 7:3).
            printed = int(v[1]) if v[1].strip().isdigit() else None  # never from a misread letter ("Verse i).")
            if printed and printed <= current[1] - 3:
                close()
                current = [current[0] + 1, None, printed - 1, [], True]
                limit = verses[current[0] - 1] if verses and current[0] <= len(verses) else 200
                previous = current[2]
        if v:
            if misread:
                repeated = spec.get('repeats') and previous and as_printed(v[1]) == previous
                first = None if repeated else verse_number(v[1], previous, spec.get('most', 3), limit, spec.get('sequence'))
                second = v.group(2) if v.lastindex and v.lastindex >= 2 else None
                last = as_printed(second) if second else first
                last = last if first is not None and last is not None and first <= last <= limit else first
            else:
                first = as_printed(v[1])
                last = as_printed(v.group(2)) if v.lastindex and v.lastindex >= 2 and v.group(2) else first
            # With `overlap`, a range may open on the verse the one before it closed on ("vv. 4-10", "vv. 10-16").
            shared = 1 if spec.get('overlap') and first is not None and last is not None and last > first else 0
            if first is not None and last is not None and previous - shared < first <= previous + spec.get('most', 3) and \
                    first <= last <= limit:
                if widen and current[4] and current[1] is not None and first == previous + 1:
                    current[2] = last
                    add(block, notes, head=True)
                    continue
                close()
                current = [current[0], first, last, [], True]
                add(block, notes, head=True)
                continue
        add(block, notes)
    if held:
        current[3].extend(held)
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
    texts = None
    if spec.get('match_text'):  # its headings found by their verses' words: the KJV is needed too
        texts = kjv_texts(folder, {part['book'] for part in spec.get('parts') or [spec]})
        if not texts:
            return None
    return read_commentary(paths, spec, counts or {}, texts=texts)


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

# Lane content-free-classics (2026-12-07), for the books the library was thinnest on.
# Eadie on Thessalonians (Macmillan, 1877), finishing his commentaries on the Greek text of Paul's epistles: each
# verse's Greek opens its comment ("(Ver. 3.) …"), the Greek and many verse numbers misread by the OCR. His essay on
# the Man of Sin after 2 Thessalonians is left out.
EADIE_VER = r'^\(\s?[VTYv\\]\s?[eo](?:r|i\\?)\s?\.?,?\s?([\dIlioOSGsb/^-]{1,4})[.,]?\s?\)'
# A running head the OCR joined to the next page's first line ("Ver. 14.] FIEST EPISTLE TO THE THESSALONIANS. S3 ing …")
# is stripped and the paragraph it broke made whole; a verse's Greek printed inside the paragraph before ("… is next given —
# (Ver. 13.) …") opens its own comment.
add('eadie-thessalonians', 'Eadie on Thessalonians', 'Eadie Thess', ('commentaryongree1877eadi',), '1 Thessalonians',
    'Macmillan’s edition (London, 1877)',
    {'parts': [{'book': '1 Thessalonians', 'start': r'^INT[EOR]{1,2}DUCTION\.$'},
               {'book': '2 Thessalonians', 'start': r'^SECOND THESSALONIANS\.$'}],
     'chapter': r'^CHAPTER ([IVXLHYlT]{1,5})\.?$', 'verse': EADIE_VER, 'misread': True, 'sequence': True, 'most': 3,
     'split': r'(?<=—)\s+(?=\(\s?[VTYv\\]\s?[eo](?:r|i\\?)\s?\.?,?\s?[\dIlioOSGsb/^-]{1,4}[.,]?\s?\))',
     'strip': r'^\S{2,5}\s?\d{1,2}\.?\s?[\]J}j]\s+(?:FIRST|FIEST|SECOND)\s+EP\w+ TO THE T\w+[.,]?\s*(?:\S{1,4}(?:\s\S(?=\s))?\s*)?|'
              r'^\S{1,4} COMM?ENT\w+ [UO]N ST\.? ?[PT]AUL\S* \[Ch\S*\s+\S+\s*',
     'rejoin': True, 'keep_notes': True,
     'drop': r'^(?:FIRST|SECOND) THESSA\w*\.?$|^COMMENTARY\.?$|^IIP\w+\s+9E\w+', 'stop': r'^E ?SSAY\.?$'})
# Lightfoot's Notes on Epistles of St Paul from Unpublished Commentaries (Macmillan, 1895), edited after his death from
# his lecture notes: 1 and 2 Thessalonians, 1 Corinthians 1–7, Romans 1–7 and Ephesians 1:1–14, each verse's notes
# opening with its number ("3. μνημονεύοντες] …"). His Galatians, Philippians and Colossians are the lightfoot-paul
# commentary already. A note opens with the words it is on and a bracket ("ἀδιαλείπτως] See the note on v. 17."), which
# the shared running-head pattern took for a page's head; his pages' heads are in capitals ("Il. 17.] EPISTLE TO THE
# ROMANS, 261"). The OCR printed verse 1 as "I." and 11 as "II.", and the sheets' signatures ("L. EP. 18") are no verses.
# He passes over verses (Romans 3:14-18), so a note may skip further ahead than most commentaries'.
add('lightfoot-notes', 'Lightfoot’s Notes on Epistles of St Paul', 'Lightfoot Notes', ('notesonepistleso00lighuoft',), '1 Thessalonians',
    'Macmillan’s edition (London, 1895)',
    {'parts': [{'book': '1 Thessalonians', 'start': r'FIRST EPISTLE TO THE THESSALONIANS\.$'},
               {'book': '2 Thessalonians', 'start': r'^SECOND EPISTLE TO THE THESSALONIANS\.$'},
               {'book': '1 Corinthians', 'start': r'FIRST EPISTLE TO THE CORINTHIANS\.$'},
               {'book': 'Romans', 'start': r'^\d\. EPISTLE TO THE ROMANS\.$'},
               {'book': 'Ephesians', 'start': r'^\d\. EPISTLE TO THE EPHESIANS\.$', 'verses': [14]}],
     'chapter': r'^CHAPTER ([IVXLHYl1]{1,5})\.?',
     'verse': r'^[_|.\s“">]{0,3}(?:(?!I,\s?\d{1,2}[.,]\s)[IVXivx]{1,4}[.,]\s)?'
              r'(\d{1,2}(?=(?:\s?[,—–-]\s?\d{1,2})?[.,]\s+[^\d\s])|(?:I{1,2}|l)(?=,\s?\d{1,2}[.,]\s|[.,]\s+[^\]\n]{1,60}\]))'
              r'(?:\s?[,—–-]\s?(\d{1,2}))?[.,]\s+',
     'bracket_head': r'^(?:[\dIlO]{1,4}\s+[A-Z’\'.,;: &-]{3,60}\[[^\]]{2,30}?(?=\s)|'
                     r'[^\[\]]{2,30}\]\s*[A-Z][A-Z’\'.,;: &-]{2,60}?[.,]?\s+[\dIlO]{1,4}\.?(?=\s|$))',
     'most': 8, 'drop': r'^.{0,12}(?:FIRST |SECOND )?EPISTLES? (?:TO THE [A-Z]+|OF ST PAUL)\.?.{0,12}$|'
                        r'^\S{1,3}[.,]?\s?EP[.,]?\s?[\dIl]{0,3}\.?$|^\d{1,2}\s?—\s?\S{1,2}$',
     'stop': r'^INDEX OF GREEK WORDS'})
# T. V. Moore's The Prophets of the Restoration (Carter, 1856): Haggai, Zechariah and Malachi, each with Moore's own
# translation (left out: the comments translate each verse again) before its introduction and comment; each comment
# opens with the verses it is on ("V. 3, 4. "And the word of Jehovah …"", "Ch. 2 : 1—3. —"). The scan's margins
# printed the King James text beside the comment, which the OCR mixed in as loose lines.
# Zechariah's comment is in sections, each with its title and analysis ("Vision II." "Chapter 1:18 — 21. — The four horns
# and four artificers. ANALYSIS." …), which open the section's comment (or its chapter's introduction); the margin's own
# "CHAPTER II." there is no heading. In Malachi a verse's mark is printed again for a second paragraph on it ("V. 13."),
# and the mark may name the chapter ("Chap. 3 : 1."; "(See Zech. 9:1.)" broken at a line is no mark).
MOORE_DROP = r'^COMMENTARY\.?$'
add('moore-restoration', 'Moore on Haggai, Zechariah and Malachi', 'Moore', ('prophetsofrestor00moor',), 'Haggai',
    'Carter’s edition (New York, 1856)',
    {'parts': [{'book': 'Haggai', 'start': r'^INTRODUCTION TO HAGGAI\.$'},
               {'book': 'Zechariah', 'start': r'^INTRODUCTION TO ZECHARIAH\.$',
                'chapter': r'^(?:CHAPTER (?=I\.$)|Chapter (?!.{0,12}— Chapter)|Chap\. (?=\d{1,2}\. ?—))(\d{1,2}|[IVXL]{1,5})\b'
                           r'(?:\s?:\s?(\d{1,2})\b)?',
                'titles_open': True, 'chapter_titles': True,
                'opens': r'^(?:Vision [IVXLY]+\.?|Part [IVX1]+\. ?— ?[A-Z][a-z]+\.|[IVXY]{1,4}\. [A-Z][A-Za-z’\' ,]{3,60}[.,])$',
                'drop': MOORE_DROP + r'|^CHAPTER (?!I\.$)[IVXLHYl1]{1,6}\.$|^ZECHARIAH\. CHAPTER [IVXLHYl1]+\.?\s\S{1,4}$'},
               {'book': 'Malachi', 'start': r'^INTRODUCTIO[NX] TO MALACHI\.$', 'repeats': True,
                'verse_chapter': r'^(?:Ch(?:ap)?\. ?)?(\d{1,2}) ?:'}],
     'chapter': r'^(?:ZECHARIAH\. )?CHAPTER ([IVXLHYl1]{1,6})\.',
     'verse': r'^(?:V\.|Ch(?:ap)?\. ?\d{1,2} ?:|\d{1,2} ?:) ?([\dIlS]{1,2})(?:\s*[,—–-]\s*(\d{1,2}))? ?\.',
     'misread': True, 'most': 5, 'drop': MOORE_DROP, 'stop': r'^(?:NEW )?TRANSLATION\.$|^Date Due$|^THE So\S{0,2}:?$'})
# David Baron's The Visions and Prophecies of Zechariah (Morgan & Scott, 1918), a section to each vision or prophecy:
# each of his chapters names the passage it is on ("THE FLYING ROLL (CHAPTER v. 1-4)") and prints it before the
# exposition. His introduction to the book's second half (on its critics) is Zechariah's introduction with his own.
ZECHARIAH_PASSAGE = r'^.{0,100}?\(CHAPTER ([ivxlnmhIVXLNMH]{1,5})\.?\s*(?:(\d{1,2})\s*[-—–]\s*(\d{1,2}))?(?:\s*HEBREW[^)]*)?\)$'
add('baron-zechariah', 'Baron on Zechariah', 'Baron', ('thevisions00barouoft',), 'Zechariah', 'Morgan & Scott’s edition (London, 1918)',
    {'parts': [{'book': 'Zechariah', 'start': r'^PART I$', 'nth': 2}, {'book': 'Zechariah', 'start': r'^PART II$'}],
     'chapter': ZECHARIAH_PASSAGE, 'whole_chapters': True, 'skip': 2,
     'drop': r'^CHAPTER [IVXL]+\b|^INTRODUCTORY\d?$|^[A-Z\'"(){} ,;:—-]{12,}$|^The (?:Visions and the Answer|Prophecies)\b|^PART I+$|'
             r'^[^A-Za-z]*(?:[A-Za-z][^A-Za-z]*){0,3}$',
     'stop': r'^GENERAL\s+INDEX|^INDEX OF SCRIPTURE'},
    rights='Public domain (Baron died in 1926; archive.org: “NOT_IN_COPYRIGHT”)')
# Jeremiah Burroughs on Hosea (Nichol's edition, Edinburgh, 1863), his lectures at Cornhill on chapters 1 to 13:11,
# finished by Thomas Hall (13:12 to the end) and Edward Reynolds (14): "Ver. 2. The beginning of the word …", each
# verse printed before its comment and its observations ("Obs. 3. …").
# The OCR split a number ("Ver. 1 2." for 12) and misread the running heads ("AX EXPOSITION OF", "Vek. 11.", "Chap. U.");
# Burroughs's paragraphs often open with a quoted phrase of the verse, which is no foot note (those are marked *, •, ^).
# Hall's and Reynolds's title pages and prefaces open the chapter each begins on (`front`).
add('burroughs-hosea', 'Burroughs on Hosea', 'Burroughs', ('expositionofprop00burr',), 'Hosea', 'Nichol’s edition (Edinburgh, 1863)',
    {'start': r'^BRIEF NOTICE', 'chapter': r'^CHAPTER ([IVXLHYln1 ]{1,7})\.?$',
     'verse': r'^Ver(?:se)?s?\.? (\d ?\d|\d{1,2})(?:\s*[-—–,]\s*(\d{1,2}))?[.,]?(?:\s+(?=\S)|$)', 'most': 6,
     'footnote': r'^[*•^†‡§]\s*(?=\S)', 'rejoin': True, 'keep_notes': True,
     'front': r'^A COMMENTARY,$|^Jstacrs \S+ in|^GODS GRACIOUS',
     'strip': r'^(?:\S{1,3} ?EXPOSI\S* ?OF|THE \S{2,4}OPHECY OF \S{2,6}[.,]?)\s(?=[a-z])',
     'drop': r'^(?:Ver\.? ?[\dIT]{1,2}(?:[,.] ?[\dIT]{1,2})*\.?|V\S{0,3}[.,]?\s?(?:[\dIlTUiv]{1,2}(?:\s?[,.—-]\s?[\dIlTUiv]{1,2})*\.?)?|'
             r'C\S{1,3}[Pp]\. \S{1,4}\.?|\S{1,3} ?EXPOSI\S* ?OF(?: THE PROPHECY OF HOSEA)?\.?|THE \S{2,4}OPHECY OF \S{1,6} ?\S{0,3}\.?)$',
     'stop': r'^GENERAL INDEX\.?$'})
# George Lawson's lectures on Ruth and discourses on Esther (Wm. S. Rentoul's edition, Philadelphia, 1870), each on a
# passage its title names ("NAOMI'S RETURN TO HER OWN COUNTRY. CHAPTER I. 6-10."; one mid-chapter opens the comment it
# names), each verse printed before its comment ("Verse 6. — Then she arose …"; "Chap. ix. Verse 1.—" where a chapter's
# heading was never printed, and a stray quote mark before one is no foot note's). His three sermons on parents' duties
# after Esther are left out.
add('lawson-ruth-esther', 'Lawson on Ruth and Esther', 'Lawson', ('practicalexposit00laws',), 'Ruth',
    'Wm. S. Rentoul’s edition (Philadelphia, 1870)',
    {'parts': [{'book': 'Ruth', 'start': r'^INTRODUCTION$'}, {'book': 'Esther', 'start': r'^INTRODUCTION$'}],
     'chapter': r'^(?:.{0,100}?[.,] )?CHAPTER ([IVXLivxlH]{1,6})\.?(?:\s*(\d{1,2})\s*[-—–]\s*\d{1,2}\.?)?$', 'titles_open': True,
     'verse': r'^(?:["“]?\s?Verses?\.? ?|C\S{1,3}[Pp]\. [ivxlIVXL]+\.\s(?=(?:Verses?\.?\s?)?\S{1,2}(?:,\s?\d{1,2})?\.\s?[—–])'
              r'(?:Verses?\.?\s?)?)(\d ?\d|[\dIlUSsoOGZzi]{1,2})'
              r'(?:\s*[-—–,]\s*(\d{1,2}))?[^—–]{0,10}?\.?\s*[—–-]',
     'verse_chapter': r'^C\S{1,3}[Pp]\. ([ivxlIVXL]+)\.', 'misread': True, 'most': 5, 'lost_chapters': True,
     'footnote': r'^(?:\d\s+(?=[A-Z])|[*\'’‘»«^•"“>†‡§]\s*(?=\S)(?!Verses?\b))',
     'drop': r'^(?:LECTURE|DISCOU\w+)\b.{0,25}$|^(?!CHAPTER)[A-Z\'’"—,.&;:!? -]{6,}$|^THE$|^ON THE$', 'stop': r'^SERMONS$'})
# James Durham's Clavis Cantici, or an Exposition of the Song of Solomon (Lumisden's edition, Edinburgh, 1723), with its
# long s, which the OCR read as f ("Verfe 3."): each verse printed before its comment, sometimes after its speaker
# ("Part 3. BRIDE's Words. Verfe 12. …", "Daughters of Jerufalem. Verfe 9. …"), sometimes two together. The OCR misread
# the verses' numbers too often to follow ("Verfe i." for 2, "Verfe 3." for 8, "Verfe ik", "Verfe <?•"), so each
# heading is found by its verse's words in the King James text (`match_text`). The scan's running heads ("Verfe 4. of
# the Song of Solomon. 51", "34 An Expofition Chap.", "124 dn Expofition Cnap. 3.") ran into the text and are taken out.
DURHAM_EXPOSITION = r'Ex(?:po\s\S{2,3}\s\S{2,3}|[pf]\S{4,9})'
# Who speaks the verses that follow ("Part 3. BRIDE's Words.", "2d Part. CHRIST's Words.", "BRIDEGROOM."): on the
# heading's line or a line of its own before it, it opens their comment.
DURHAM_SPEAKER = (r'(?:(?:\S{1,3}\s?)?Par[rt]\.?\s?\d?\.?\s*)?(?:(?:BRIDE|CHRIST)\S{0,3}\s?Words|'
                  r'B\s?R\s?I\s?D\s?E(?:\s?G\s?R\s?O\s?O\s?M)?|CHRIST|D\S{1,3}ghters of J\S{5,10})[.,:]?')
add('durham-song', 'Durham on the Song of Solomon', 'Durham', ('claviscant00durh',), 'Song of Solomon',
    'Lumisden’s edition (Edinburgh, 1723)',
    {'start': r'^TO THE$', 'chapter': r'^[GC]HAP[.,]? ([IVXLivxl1]{1,5})[.,]?(?:\s|$)', 'chapter_rest': True,
     'verse': r'(?:^|(?<=[\s.,]))k?[yYV]\s?[ec^]\s?r\s?f\s?[ec](?!\s?(?:\S{1,4}\s?){0,2}[.,;]?\s?(?:[°oe0]f|o/)\s?\S{2,4}\s?S\S{1,3}g)',
     'match_text': True, 'widen': True, 'most': 5,
     'label': DURHAM_SPEAKER + '|k', 'opens': '^' + DURHAM_SPEAKER + '$',
     'strip': r'^[yYVv]\s?[ec^][rifT]\S{1,3}\s?(?:\S{1,4}\s?){0,2}[.,;]?\s?(?:[°oe0]f|o/)\S{0,4}\s?\S{0,4}\s?S\S{1,4}\s?'
              r'(?:[°oe0]f|o/|0/|©/"?)\S{0,3}\s?S[ao]lomon[.,]?\s*[\d$pj^ ]{0,8}|'
              r'^.{0,12}?for opening up the Song[.,]?\s*[\d$pj^ \\\'l]{0,8}|'
              r'^.{0,24}?(?:\S{0,2}[nlit&])[\s-]?' + DURHAM_EXPOSITION + r'(?:\s?[-,.•~\'"]?\s?C\s?[hn]\s?(?:a\s?p)?\S{0,2}\s?[.,;]?\s?'
              r'(?:(?:[\dIilf$jv^]{1,2}|ff)(?=[\s.,;\']|$)[.,;\']{0,2}|\d(?=[a-z]{2})|[^\sA-Za-z]{1,3}(?=\s|$))?)?',
     'drop': r'^(?:DAUGHTERS?|bride|CHAP)[.,:]?$|^\S{1,4}$|^[yYV]\s?[ec^]\s?r\s?f\s?[ec]?[.,]?(?:\s?\S{1,2}[.,*]?)?$'},
    rights='Public domain (first printed 1668; Durham died in 1658)')
# William Jenkyn's Exposition upon the Epistle of Jude (Nichol's edition, Edinburgh, 1865), lectures at Christ Church,
# London, 1652–1653: "Ver. 1, 2. Jude, the servant of Jesus Christ …". Jean Daillé's sermons on Philippians and
# Colossians (Philippians translated by James Sherman, and the 1672 translation of Colossians revised by him), bound in
# the same volume, are a commentary of their own: each sermon opens with the verses it is on ("SERMON XX. Verse 9—11.").
JENKYN_DAILLE = ('expositionuponep00jenk',)
# A page's foot note opens with a mark, but not a paragraph a page broke at a book's number ("2 Cor. v. 20").
JENKYN_DAILLE_NOTE = r'^(?:\d\s+(?=[A-Z])(?!(?:Cor|Sam|Kings?|Chron|Pet|Pel|Tim|Thess|John|Joh)\b)|[*\'’‘»«^•"“>†‡§]\s*(?=\S))'
# Jenkyn's headings are "Verse 3." (the OCR's "Vebse 4.", "Verse II." for 11, "Verse 17, 18, 19."), and the first "Ver. 1, 2.
# Jude, …"; every page's running head is a lone "Ver. 3." (dropped), or one the OCR ran into its page's text (stripped).
add('jenkyn-jude', 'Jenkyn on Jude', 'Jenkyn', JENKYN_DAILLE, 'Jude', 'Nichol’s edition (Edinburgh, 1865)',
    {'start': r'^AN EXPOSITION$', 'chapter': r'(?!x)x', 'first_chapter': 1, 'fixed_chapter': 1,
     'verse': r'^(?:Ve[rb]se|Ver\.(?= \d{1,2}, \d{1,2}\. [A-Z]))s? ?(\d{1,2}|I[Il1])(?:\s*[-—–,]\s*(\d{1,2}))*\.(?:\s|$)', 'most': 3,
     'strip': r'^(?:Ver[.,] ?\S{1,3}\s(?:\S\s)?|AN EXPOS\S{2,6} UPON\s)(?=[a-z])', 'rejoin': True, 'keep_notes': True,
     'footnote': JENKYN_DAILLE_NOTE,
     'drop': r'^(?:AN EXPOS\S{2,6}(?: UPON(?: .{0,30})?)?|THE EPISTLE\.? \S{1,3} JU\S{1,4}[.,]?|Ver[.,]? ?\S{1,4}|\d\S?\d|'
             r'\S?[A-Za-z\\3■]\S{1,2}[.,]? ?(?=\S{0,3}[\dIlSf)(])\S{1,4})$',
     'stop': r'^GEN\S{2,4}L INDEX\.?$'})
# Daillé's headings as the OCR read some ("Terse 12.", "Vebse 15.", "ESSE 1, 2.", "Verse I — 3."); a sermon may open on
# the verse the one before closed on ("Verse 27, 28.", then "Verse 28—30."). Each part's introduction is Sherman's memoir
# of Daillé and Daillé's dedication (Philippians), and the dedications of the translation Sherman revised (Colossians).
add('daille-philippians-colossians', 'Daillé on Philippians and Colossians', 'Daillé', JENKYN_DAILLE, 'Philippians',
    'Nichol’s edition (Edinburgh, 1863–1865), Philippians translated, and the 1672 translation of Colossians revised, by '
    'James Sherman',
    {'parts': [{'book': 'Philippians', 'start': r'^MEMOIR$'}, {'book': 'Colossians', 'start': r'^THE EPISTLES DEDICATORY\.$'}],
     'chapter': CHAPTER_HEAD,
     'verse': r'^(?:SERMON [IVXLl]+[.,r]{0,2}\s*)?(?:Verses?|Terse|Vebse|ESSE) ([\dIl]{1,2})(?:\s*[-—–,]\s*(\d{1,2}))?',
     'most': 8, 'overlap': True, 'lost_chapters': True, 'rejoin': True, 'keep_notes': True, 'footnote': JENKYN_DAILLE_NOTE,
     'strip': r'^(?:S\S{0,3}rm\.? ?[IVXLCYHlni1]+[.,\']?|Chap\. ?[IVXLlHni1]+\.?)\s(?=[a-z])', 'front': r'^DEDICATION\.$',
     'drop': r'^(?:THE EPISTLE TO THE \S+[.,]?|AN EXP\S+ O\S|SERMON [IVXLl]+[.,ri]{0,3}|Chap\. ?\S{1,4}|'
             r'S\S{0,3}rm\.? ?\S{1,7}|\d{1,4}[a-z]?|EXPOSITION|OF THE|EPISTLE OF ST\. PAUL TO THE \S+\.)$',
     'stop': r'^GEN\S{2,4}L INDEX\.?$'},
    rights='Public domain (Daillé died in 1670; archive.org: “NOT_IN_COPYRIGHT”)')
# John Lillie's Lectures on the First and Second Epistles of Peter (Scribner, 1869), edited after his death with a
# preface by Philip Schaff: each lecture on a passage, which only its pages' running heads print legibly ("Lecture
# V—Chapter 1 : 6-9. 49"); his translation of each epistle after its lectures is left out. The OCR misread most
# lectures' headings ("TECTURE X ATS,", "LECT OREO AST Tih", "VACTOURE Vee"); a lecture opens with its passage printed
# in a box, which it read as a note in capitals ("[Note: BLESSED be the God and Father …"), or quoted with its first
# word in capitals ("‘ FINALLY, be ye all of one mind …"), where the heading is lost.
LILLIE_LECTURE = (r'^(?=.{0,30}$).{0,3}?(?:L\s?E\s?C\s?T|ECT\s?U\s?R|ECTOR|[ELTBIPV]\S?CT\s?O?U?RE|LECTOR|LACT\b|'
                  r'LEC\s?[LT]\S?RE)')
add('lillie-peter', 'Lillie on 1 and 2 Peter', 'Lillie', ('lecturesonfirsts00lill',), '1 Peter', 'Scribner’s edition (New York, 1869)',
    {'parts': [{'book': '1 Peter', 'start': r'^LECTURES$'}, {'book': '2 Peter', 'start': r'^LECTURES$'}],
     'running': r'Lecture [^—–\-\n]{1,9}\s?[—–-]\s?Chapters? ([1-5τ]) ?[:;+] ?(\d{1,2})(?:\s?[-—–,]\s?(\d{1,2}))?',
     'lecture': LILLIE_LECTURE, 'opening': r'^\s*\[Note: [A-Z][A-Za-z]?[A-Z]{2,}\b.{40}|^‘\s?[A-Z]{2,}\b|^(?=.{0,40}$).{0,16}PETER \d: \d{1,2}-\d{1,2}\.$', 'stop': r'^TRANSLATED\.$',
     'strip': r'^(?:\S{1,4}\s)?Lecture [^—–\-\n]{1,9}\s?[—–-]\s?Chapters? \S{1,3}\s?\S{0,3}\s?[-—–,]?\s?\d{0,2}\.?\s*\S{0,5}\s|'
              r'^\S{0,4}\s?Lectures on the (?:First|Second) Epistle of Peter\.?\s*\S{0,4}\s?|^\S{0,4}\s?Introduction\.\s*\S{0,4}\s',
     'drop': LILLIE_LECTURE + r'|^(?:LECTURES|ON THE|(?:FIRST|SECOND) EPISTLE OF PETER\.?)$|^\S{1,5}$'})
# J. B. Mayor's The Epistle of St. Jude and the Second Epistle of St. Peter (Macmillan, 1907): his "Paraphrase and
# Comments" on each epistle, a section to each passage ("REASONS FOR WRITING (vv. 3, 4)."). His notes on the Greek
# text and his introduction, whose Greek the OCR could not read, are left out; a Greek phrase a section's comment
# heads with its verse ("… (v. 3).") stays in that section, since it never names a verse past the section's. Two
# sections may share a verse ("vv. 4-10", then "vv. 10-16": `overlap`).
MAYOR_SECTION = r'^(?=.{0,140}$)[^()]{3,120}\((?:vv?|w)[.,]? ?(\d{1,2})(?:\s?[-—–,]\s?(\d{1,2}))?\)[.,]?$'
# A heading on a part of 2 Peter ("ON FALSE TEACHERS (Ch. II).") opens the section after it; his Additional Note to an
# appendix, after the last section, is left out.
add('mayor-jude-2-peter', 'Mayor on Jude and 2 Peter', 'Mayor', ('cu31924029294984',), 'Jude', 'Macmillan’s edition (London, 1907)',
    {'parts': [{'book': 'Jude', 'start': r'^EPISTLE OF ST\. JUDE$', 'nth': 2, 'first_chapter': 1, 'fixed_chapter': 1,
                'stop': r'^NOTES ON THE SECOND EPISTLE|^INDEX OF GREEK'},
               {'book': '2 Peter', 'start': r'^SECOND EPISTLE OF ST\. PETER$', 'nth': 2, 'first_chapter': 1, 'lost_chapters': True,
                'stop': r'^A[Pp]{2}\S*\s*N\S*\s+ON\b|^ADDITIONAL NOTE|^INDEX OF GREEK'}],
     'chapter': r'(?!x)x', 'verse': MAYOR_SECTION, 'most': 12, 'overlap': True, 'opens': r'\(C[hu]\. ?[IVXLT1]{1,4}\)\.',
     'rejoin': True,
     'drop': r'^.{0,12}PARAPHRASE AND COMMENTS.{0,8}$|^(?:SECOND )?EPISTLE OF ST\. (?:JUDE|PETER)$',
     'stop': r'^INDEX OF GREEK WORDS'},
    rights='Public domain (Mayor died in 1916; the scan, Cornell’s: “There are no known copyright restrictions in the United '
           'States on the use of the text”)')
