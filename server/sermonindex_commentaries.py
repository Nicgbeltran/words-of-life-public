"""Commentaries read from SermonIndex.net's commentary pages (lane content-free-classics, 2026-12-07): public-domain
expositions of the books the library was thinnest on (the Pastorals, Thessalonians, Philippians and Philemon, the
Epistles of John, Jonah), each its own commentary in library.sqlite3 beside the SWORD modules SermonIndex gave earlier
(server/library.py's SERMONINDEX). server/library.py's `load_commentaries` asks `read` for each id in COMMENTARIES.

Each chapter is one page (`/commentary/<work>/<USFM>/<chapter>`), downloaded once into
`SermonIndex/commentary/<work>/<USFM>-<chapter>.html`. Its commentary is the page's `comm-content` block: headings
`<h3>1 Timothy 1:3-4</h3>` give the verses each part is on; a work whose page has one heading for the whole chapter
(the ICC's "1 John 1:1-99") is placed verse by verse from its own numbering instead: a paragraph opening "4-7." (a
section's paraphrase), "1 ff." (a note on a verse and those after it) or a numbered list item (`<ol start="2">`, the
page's markup of a note on verse 2), accepted only after the verse before and a few verses on at most, so a numbered
point in a note is not taken for a verse. A list whose items open with chapter and verse ("5:1a.", "5:5-12.") is an
outline, not notes; an item that only titles its verse ("Doing righteousness, the sure sign of the new birth.") keeps
the note after it on the same verse; a section's own outline ("12-14.", "15-17." under "12-17.") stays in the section.
What comes before a book's first verse is its introduction, before a later chapter's first verse that chapter's,
unless it holds notes on the verse's words ("ἴδετε ποταπήν ]") or a note starts inside it ("…purification.1. This
verse…"): those are the first verse's. A page number or a running head the page kept from its scan (a short line in
capitals on three pages or more, "TEXT.", or a page signature, "IO—2", "[9, 10]") is left out, and so is the list of
manuscripts and abbreviations SermonIndex printed at the end of each of the ICC's pages: the lines repeated on two
pages of the work or more ("Lft Lightfoot.", "B δ 1. Codex Vaticanus…") and the short entries among them, while the
footnotes printed between them are kept. The next section's heading, analysis and translation printed at the end of
the note before it ("(3) Love to the Brothers (4:9-10a)", "9Now concerning love…"), and the next verses' own words
left at a note's very end ("⁵ Καὶ ἔστιν…"), open the next note instead. A line break inside a paragraph after a
sentence's end, or after a title line, is a paragraph's end. The words are SermonIndex's, unchanged.

Licence (read at the source 2026-12-07): every page's footer says "Content may be shared and copied for non-commercial
use only and may never be sold or used commercially", and sermonindex.net/md/copying-permissions/ asks "that the
materials not be packaged, sold, or used in commercial products". The works themselves are public domain (each author
died before 1972, each book printed before 1930), but SermonIndex's transcriptions are kept to his own study under
those terms, as its sermons are."""
import html
import re
from collections import Counter
from pathlib import Path

SITE = 'https://sermonindex.net/commentary/'
FOLDER = 'SermonIndex/commentary'
PERMISSION = ('SermonIndex.net’s commentary pages (sermonindex.net/commentary): “Content may be shared and copied for '
              'non-commercial use only and may never be sold or used commercially”')
USFM_NAMES = {'JON': 'Jonah', 'PHP': 'Philippians', '1TH': '1 Thessalonians', '2TH': '2 Thessalonians', '1TI': '1 Timothy',
              '2TI': '2 Timothy', 'TIT': 'Titus', 'PHM': 'Philemon', '1JN': '1 John', '2JN': '2 John', '3JN': '3 John',
              '2PE': '2 Peter', 'JUD': 'Jude'}
# id: (SermonIndex's work, {USFM: chapters}, name, short, licence, how its pages are placed)
WORKS = {
    'westcott-epistles-of-john': ('westcott', {'1JN': 5, '2JN': 1, '3JN': 1}, 'Westcott on the Epistles of John', 'Westcott',
                                  'Public domain (The Epistles of St John: the Greek Text with Notes and Essays, 1883; Westcott died '
                                  f'in 1901); {PERMISSION}', {}),
    # Three of SermonIndex's headings stand over the comment on a verse of another chapter, as each comment's own
    # "Ver." label and quoted verse show ("Ver. 15. For already some have turned away after Satan" under "1 Timothy
    # 1:15" is on 1 Timothy 5:15); Fairbairn's comments on the verses the headings name aren't on the pages.
    'fairbairn-pastorals': ('fairbairn', {'1TI': 6, '2TI': 4, 'TIT': 3}, 'Fairbairn on the Pastoral Epistles', 'Fairbairn',
                            f'Public domain (The Pastoral Epistles, 1874; Fairbairn died in 1874); {PERMISSION}',
                            {'labels': True, 'once': True,
                             'moved': {('1TI', 1, 8): ('1TI', 2), ('1TI', 1, 15): ('1TI', 5), ('2TI', 2, 9): ('1TI', 2)}}),
    'fairbairn-jonah': ('fairbairn', {'JON': 4}, 'Fairbairn on Jonah', 'Fairbairn',
                        f'Public domain (Jonah: His Life, Character, and Mission, 1849; Fairbairn died in 1874); {PERMISSION}', {}),
    # The International Critical Commentary's volumes on these books, each its own commentary under its writer.
    'icc-brooke-johannine': ('iccnt', {'1JN': 5, '2JN': 1, '3JN': 1}, 'Brooke on the Johannine Epistles (ICC)', 'Brooke (ICC)',
                             f'Public domain (A. E. Brooke, International Critical Commentary, 1912; Brooke died in 1939); {PERMISSION}',
                             {'inline': True, 'glossary': True}),
    'icc-lock-pastorals': ('iccnt', {'1TI': 6, '2TI': 4, 'TIT': 3}, 'Lock on the Pastoral Epistles (ICC)', 'Lock (ICC)',
                           f'Public domain (Walter Lock, International Critical Commentary, 1924; Lock died in 1933); {PERMISSION}',
                           {'inline': True, 'glossary': True}),
    'icc-frame-thessalonians': ('iccnt', {'1TH': 5, '2TH': 3}, 'Frame on Thessalonians (ICC)', 'Frame (ICC)',
                                'Public domain (James Everett Frame, International Critical Commentary, 1912; Frame died in '
                                f'1956); {PERMISSION}', {'inline': True, 'glossary': True}),
    'icc-vincent-philippians': ('iccnt', {'PHP': 4, 'PHM': 1}, 'Vincent on Philippians and Philemon (ICC)', 'Vincent (ICC)',
                                'Public domain (Marvin R. Vincent, International Critical Commentary, 1897; Vincent died in '
                                f'1922); {PERMISSION}', {'inline': True, 'glossary': True}),
}
COMMENTARIES = {cid: (name, short, licence) for cid, (_, _, name, short, licence, _) in WORKS.items()}
DOWNLOADS = {f'{FOLDER}/{slug}/{usfm}-{n}.html': f'{SITE}{slug}/{usfm}/{n}'
             for slug, books, *_ in WORKS.values() for usfm, chapters in books.items() for n in range(1, chapters + 1)}

CONTENT = re.compile(r'<div class="bch-content comm-content">(.*?)(?:</div>\s*<aside\b|<aside\b)', re.S)
PIECE = re.compile(r'<ol\b([^>]*)>|<(h[1-6]|p|li|blockquote)\b[^>]*>(.*?)</\2>', re.S)
LIST = re.compile(r'<ol\b[^>]*>(.*?)</ol>', re.S)
HEADING = re.compile(r'^(?:[1-3] )?[A-Z][a-z]+(?: of [A-Z][a-z]+)? (\d{1,3}):(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?$')
SECTION = re.compile(r'^(\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?\.\s+\S')
FOLLOWING = re.compile(r'^(\d{1,3}) ?ff?\.\s+\S')  # "1 ff. The writer has shown…": a note on verse 1 and those after
CHAPTER_REF = re.compile(r'^\d{1,3}:\d')  # an outline's line, "5:1b-4. The love of God…"
EMBEDDED_ONE = re.compile(r'(?<=[a-z][.!?])1\.\s+(?=[A-Z])')  # "…to self-purification.1. This verse…"
LABEL = re.compile(r'^Vers?[.,]? ?(\d{1,3})((?:(?:, ?| ?[-–—] ?)\d{1,3})*)\.')  # Fairbairn's "Ver. 4.", "Vers. 9, 10."
PAGE_NUMBER = re.compile(r'^(?:[ivxlcIVXLC]{1,7}|\d{1,4})\.?$|^[—–\- ]+$')
# A scan's page signature or running verse numbers left as a line: "IO—2", "5]", "[9, 10]", "II, 12]", "V. II]".
DEBRIS = re.compile(r'^(?:\[?[\dIO]{1,3}(?:(?:, ?|—)[\dIO]{1,3})*\]|[\dIVXO]{1,4}—\d|V\. [\dIVXO]{1,4}\])$')
GREEK_WORD = re.compile(r'[Ͱ-Ͽἀ-῿]{3,}')
LEMMA = re.compile(r'^[^\]]{0,80}?[Ͱ-Ͽἀ-῿][^\]]{0,80}?\]')  # a note opening with its words: "ἴδετεποταπήν ]"
FOOTNOTE = re.compile(r'^1?\d (?!\d|[α-ωΑ-Ω] ?\d)')  # "1 Cf. Philo…", not "13 13 (…)" or "9 α 189."
SIGLUM = re.compile(r'^\S+(?: \S+\.)? [αδ] ?\d+\. ')  # a manuscript with its von Soden number: "9 α 189. Cambridge…"
DOUBLED = re.compile(r'^(\S{1,4}) \1[ .]')  # a siglum printed twice, the list's way: "I I (p). Cod.…", "f f Latin…"
CITATION = re.compile(r'^[A-Z][\w’\'-]+, (?:[A-Z]\. ?)+\(\d{4}\)\. ')  # "Lock, W. (1924). A critical…"
DATED = re.compile(r'\b1[5-9]\d\d(?:[-–]\d{0,4})?\)?[.,]?$')  # a book's entry ending in its year: "…, Oxford, 1910."
# A section's heading naming its verses: "(3) Love to the Brothers (4:9-10a)", "III. PRAYER (3:11-13)", "II. 2:18-27".
SECTION_HEAD = re.compile(r'^(?:\(\d{1,2}\)|[IVXL]+\.)\s.{0,90}?\((\d{1,3}):(\d{1,3})[a-z]?(?:\s*[-–—]\s*(?:\d{1,3}:)?\d{1,3}[a-z]?)?\)\.?$'
                          r'|^[IVXL]+\.(?:\s+(?:[IVXL]+|\d)\.?)*\s+(\d{1,3}):(\d{1,3})\b')
SUPERSCRIPT = str.maketrans('⁰¹²³⁴⁵⁶⁷⁸⁹', '0123456789')


def plain(markup):
    text = html.unescape(re.sub(r'<br\s*/?>', ' ', re.sub(r'<(?:sup|a)\b[^>]*>(.*?)</(?:sup|a)>', r'\1', markup, flags=re.S)))
    return ' '.join(re.sub(r'<[^>]+>', ' ', text).split()).replace(' ,', ',').replace(' .', '.').replace(' ;', ';')


def title_line(text):
    return not re.search(r'[a-z]', text) or (len(text) <= 40 and not re.search(r'[.,;:!?]', text))


def paragraphs(markup):
    """A block's paragraphs: its text broken at the line breaks that end one, after a sentence ("…same result.\nThe")
    or a title line ("Chapter II\nVer. 1.", "CHAPTER I. THE TIME…\nIT is"), or before a verse's "Ver. 4."."""
    out, leading = [], True
    for line in plain(markup.replace('\n', '\x01')).split('\x01'):
        line = line.strip()
        if not line:
            continue
        if out:
            capital = line.lstrip('“‘"([')[:1].isupper()
            if capital and (re.search(r'[.!?][”’"\')\]]*$', last) or (leading and title_line(last)) or LABEL.match(line)):
                leading = leading and title_line(last)
            else:
                out[-1] += ' ' + line
                last = line
                leading = False
                continue
        out.append(line)
        last = line
    return out


def item_title(text):
    """An item that only titles its verse, the note on it following as the list's next item."""
    return (len(text) <= 120 and text.endswith('.') and not re.search(r'[\d\]]', text) and not GREEK_WORD.search(text)
            and not text.lower().startswith('cf'))


def pieces(page):
    """A page's commentary as [(kind, number, text)]: ('heading', (chapter, first, last), title), ('item', n, text) for
    a numbered list item (the n its list's start or its place in the list), ('p', None, text)."""
    m = CONTENT.search(page)
    if not m:
        return []
    body = m[1]
    outlines = {o.start() for o in LIST.finditer(body)
                if sum(bool(CHAPTER_REF.match(plain(li))) for li in re.findall(r'<li\b[^>]*>(.*?)</li>', o[1], re.S)) >= 2}
    out, start, items, outline, titled, end = [], 1, 0, False, False, 0
    for x in PIECE.finditer(body):
        loose = plain(re.sub(r'<!--.*?-->', ' ', body[end:x.start()], flags=re.S))  # text outside any block
        end = x.end()
        if loose:
            out.append(('p', None, loose))
        if x[1] is not None:
            s = re.search(r'start="(\d+)"', x[1])
            start, items, outline, titled = (int(s[1]) if s else 1), 0, x.start() in outlines, False
            continue
        tag = x[2]
        if tag.startswith('h'):
            text = plain(x[3])
            if not text:
                continue
            h = HEADING.match(text)
            if h:
                out.append(('heading', (int(h[1]), int(h[2]), int(h[3] or h[2])), text))
            elif tag != 'h3' or 'Cite' not in text:
                out.append(('p', None, text))
            continue
        if tag == 'li':
            parts = paragraphs(x[3])
            if not parts:
                continue
            title = item_title(parts[0]) and len(parts) == 1
            if outline or (titled and not title):  # an outline's line, or the note after its verse's title
                out += [('p', None, text) for text in parts]
                titled = False
                continue
            out.append(('item', start + items, parts[0]))  # two short items in a row are two short notes
            out += [('p', None, text) for text in parts[1:]]
            items += 1
            titled = title
            continue
        out += [('p', None, text) for text in paragraphs(x[3])]
    loose = plain(re.sub(r'<!--.*?-->', ' ', body[end:], flags=re.S))
    if loose:
        out.append(('p', None, loose))
    return out


def running_heads(pages):
    """The short lines in capitals a work repeats on three pages or more: its scan's running heads."""
    seen = Counter()
    for page in pages:
        seen.update({t for kind, _, t in page if kind == 'p' and len(t) <= 50 and not re.search(r'[a-z]', t) and re.search(r'[A-Z]{3}', t)})
    return {t for t, n in seen.items() if n >= 3}


def glossary_entries(pages):
    """The lines a work repeats on two pages or more: the entries of the list of manuscripts and abbreviations
    SermonIndex printed at the end of each of the ICC's pages ("Lft Lightfoot.", "B δ 1. Codex Vaticanus…")."""
    seen = Counter()
    for page in pages:
        seen.update({t for kind, _, t in page if kind == 'p'})
    return {t for t, n in seen.items() if n >= 2 and len(t.split()) >= 2 and len(t) <= 1000 and re.search(r'[A-Za-z]', t)}


def lower_run(text):
    """The most lower-case words in a row, a list's entry having few ("Light from the Ancient East, by A. Deissmann")."""
    best = run = 0
    for word in text.split():
        if re.match(r'[a-zà-ÿ]', word):
            run += 1
            best = max(best, run)
            if word[-1] in '.,;:)':
                run = 0
        else:
            run = 0
    return best


def entry_shaped(text):
    """Whether a line has the shape of an entry in the list (an abbreviation and what it stands for, a manuscript, a book
    and its year), not of a note or a footnote."""
    if ']' in text or GREEK_WORD.search(text) or FOOTNOTE.match(text):
        return False
    if re.fullmatch(r'[A-Z]{1,3}\.?', text):
        return True
    if not re.search(r'[A-Z][a-z]{2,}', text):
        return False
    if DOUBLED.match(text) and len(text) <= 1000 or (SIGLUM.match(text) or CITATION.match(text)) and len(text) <= 400:
        return True
    if len(text) > 300 or re.search(r'(?i)\b(?:cf\.|see )|\bpp?\. \d', text):
        return False
    if DATED.search(text):
        return True
    return len(text) <= 200 and lower_run(text) <= 4 and (text[-1] in '.,)-:;' or len(text) <= 40)


def glossary_lines(page, entries):
    """The places in a page of the list's lines: the work's repeated entries (or one after an abbreviation, "S.-H. The
    Epistle to the Romans…"), and the entry-shaped lines beside them, from the list's first run of two entries or three
    lines on. The footnotes printed among them stay."""
    def entry(text):
        return text in entries or any(text[s.end():] in entries and len(text) - s.end() >= 15 for s in re.finditer(' ', text[:20]))

    n = len(page)
    anchor = [kind == 'p' and entry(text) for kind, _, text in page]
    drop = {i for i in range(n) if anchor[i]}
    grown = True
    while grown:
        grown = False
        for i, (kind, _, text) in enumerate(page):
            if i not in drop and kind == 'p' and (i - 1 in drop or i + 1 in drop) and entry_shaped(text):
                drop.add(i)
                grown = True
    i = 0
    while i < n:
        if i in drop:
            j = i
            while j + 1 in drop:
                j += 1
            if sum(anchor[i:j + 1]) >= 2 or j - i >= 2:
                return {k for k in drop if k >= i}
            i = j + 1
        else:
            i += 1
    return set()


def opens_verse(text, chapter):
    """(verse, 'head') for a paragraph that opens what follows it on a verse: a section's heading naming its verses,
    a verse's translation printed after it ("9Now concerning love…") or a note on a verse and those after it ("24 f.
    The view…"); (verse, 'text') for the verse's own words printed with its superscript number ("⁵ Καὶ ἔστιν…", "⁹He
    that saith… ¹⁰He that loveth…"), not a footnote ("⁴ Opusc. et Epist."); else (0, None)."""
    h = SECTION_HEAD.match(text)
    if h:
        c, v = (h[1], h[2]) if h[1] else (h[3], h[4])
        return (int(v), 'head') if int(c) == chapter else (0, None)
    m = re.match(r'([⁰¹²³⁴⁵⁶⁷⁸⁹]{1,3}) ?(\S)', text)
    if m:
        verse_words = GREEK_WORD.match(text[m.start(2):]) or re.search('[⁰¹²³⁴⁵⁶⁷⁸⁹]', text[m.end(2):])
        return (int(m[1].translate(SUPERSCRIPT)), 'text') if verse_words else (0, None)
    m = re.match(r'(\d{1,3})[A-Z“‘]', text) or FOLLOWING.match(text)
    return (int(m[1]), 'head') if m else (0, None)


def carry(found, chapter):
    """Each comment's end that opens the next one moved to the start of the next comment: from the next section's
    heading, translation or "N f." note on (all that follows it, the way the ICC prints a section), or a run of the
    next verses' own words left at the very end (Westcott's pages, where such a run may also head a page whose notes
    still go on with the verse before, so only a run that ends the comment moves)."""
    for entry, after in zip(found, found[1:]):
        paras = entry[2].split('\n\n')
        opens = [opens_verse(p, chapter) for p in paras]
        for k in range(1, len(paras)):
            verse, kind = opens[k]
            if entry[0] < verse <= after[0] and (kind == 'head' or all(v > entry[0] for v, _ in opens[k:])):
                entry[2] = '\n\n'.join(paras[:k])
                after[2] = '\n\n'.join(paras[k:] + [after[2]])
                break


def place(paths, book, counts, inline=False, most=4, glossary=False, labels=False, entries=None):
    """One book of a work placed from its chapter pages [(chapter, path)]: ({chapter: [[first, last, text, from]]}, intro
    paragraphs, {(book, chapter): intro}, {chapter: last verse}). `from` is the verse its source heading named, where
    the comment before it ends; a comment SermonIndex put under the wrong heading is filed by its own "Ver." label."""
    verses = counts.get(book) or []
    pages = [(chapter, pieces(Path(path).read_text(encoding='utf-8', errors='replace'))) for chapter, path in paths]
    heads = running_heads([p for _, p in pages])
    pages = [(chapter, [x for x in page if not (x[0] == 'p' and (PAGE_NUMBER.match(x[2]) or DEBRIS.match(x[2]) or x[2] in heads))])
             for chapter, page in pages]
    if glossary:
        entries = glossary_entries([p for _, p in pages]) if entries is None else entries
        pages = [(chapter, [x for i, x in enumerate(page) if i not in skip])
                 for chapter, page in pages for skip in [glossary_lines(page, entries)]]
    found_by, intro, chapter_intros, limits = {}, [], {}, {}
    for chapter, page in pages:
        limit = verses[chapter - 1] if verses and chapter <= len(verses) else 200
        limits[chapter] = limit if verses else None
        current, before = None, []  # current: [first, last, [paragraphs], section]
        found = found_by.setdefault(chapter, [])

        def close():
            if current and current[2]:
                first, last = current[0], current[1]
                label = labels and next((LABEL.match(t) for t in current[2][:3] if not title_line(t)), None)
                if label and first < int(label[1]) <= limit:  # "2 Timothy 4:3" over "Ver. 4."
                    first = int(label[1])
                    last = max([first] + [int(v) for v in re.findall(r'\d+', label[2]) if first <= int(v) <= limit])
                found.append([first, last, '\n\n'.join(current[2]), current[0]])

        for kind, n, text in page:
            if kind == 'heading':
                c, first, last = n
                if c == chapter and first <= limit and (last - first < 60 or not inline) and (current is None or first > current[0]):
                    close()
                    current = [first, min(max(last, first), limit), [], False]
                continue
            if inline:
                first = last = None
                section = False
                if kind == 'item':
                    first = last = n
                    text = f'{n}. {text}'
                else:
                    s, f = SECTION.match(text), FOLLOWING.match(text)
                    one = EMBEDDED_ONE.search(text) if current is None and not found else None
                    if s:
                        first, last, section = int(s[1]), int(s[2] or s[1]), s[2] is not None
                    elif f:
                        first = last = int(f[1])
                    elif one:  # a note on verse 1 starting inside the chapter's opening paragraph
                        before.append(text[:one.start()].rstrip())
                        first, last, text = 1, 1, text[one.start():]
                previous = current[0] if current else 0
                # A section's own outline ("12-14.", "15-17." under "12-17.") isn't the next verse.
                inside = section and current and current[3] and current[0] < first and last <= current[1]
                if first and previous < first <= previous + most and first <= last <= limit and not inside:
                    close()
                    current = [first, last, [text], section]
                    continue
            if current is None:
                before.append(text)
            else:
                current[2].append(text)
        close()
        lemma = next((i for i, t in enumerate(before) if LEMMA.match(t)), None) if inline else None
        if lemma is not None and (not found or found[0][0] > 1):  # notes on the first verse's words, before its number
            found.insert(0, [1, 1, '\n\n'.join(before[lemma:]), 1])
            before = before[:lemma]
        carry(found, chapter)
        if sum(len(t) for t in before) >= 40:  # not a stray title ("NOTES ON 1 JOHN", "TO THE")
            if chapter == 1:
                intro += before
            else:
                chapter_intros[(book, chapter)] = '\n\n'.join(before)
    return found_by, intro, chapter_intros, limits


def extend(book, found_by, limits):
    """The rows of a placed book: each comment runs to the next heading in its chapter (the last to the chapter's end)."""
    rows = []
    for chapter in sorted(found_by):
        found, limit = sorted(found_by[chapter], key=lambda f: f[3]), limits.get(chapter)
        for i, (first, last, text, _) in enumerate(found):
            if text is None:  # a heading whose comment was on another chapter's verse
                continue
            end = found[i + 1][3] - 1 if i + 1 < len(found) else (limit or last)
            rows.append((book, chapter, first, max(last, end), text))
    return rows


def read_work(paths, book, counts, inline=False, most=4, glossary=False, labels=False, entries=None):
    """(rows, intro, chapter intros) for one book of a work from its chapter pages [(chapter, path)]."""
    found_by, intro, chapter_intros, limits = place(paths, book, counts, inline, most, glossary, labels, entries)
    return extend(book, found_by, limits), '\n\n'.join(intro), chapter_intros


def once(rows):
    """The rows with a run of paragraphs that ends an earlier row too (Fairbairn's appendix printed after each verse it
    bears on) kept at its first place only."""
    out, earlier = [], []
    for row in rows:
        paras = row[-1].split('\n\n')
        cut = 0
        for other in earlier:
            k = 0
            while k < min(len(paras), len(other)) - 1 and paras[-1 - k] == other[-1 - k]:
                k += 1
            if k >= 3 and sum(len(p) for p in paras[len(paras) - k:]) >= 2000:
                cut = max(cut, k)
        earlier.append(paras)
        out.append((*row[:-1], '\n\n'.join(paras[:len(paras) - cut])))
    return out


def read(folder, cid, counts):
    """The commentary `cid`'s (rows, intros, chapters), or None when its pages aren't downloaded."""
    slug, books, _, _, _, options = WORKS[cid]
    options = dict(options)
    moved, repeated = options.pop('moved', {}), options.pop('once', False)
    root = Path(folder) / FOLDER / slug
    paths = {usfm: [(n, root / f'{usfm}-{n}.html') for n in range(1, chapters + 1)] for usfm, chapters in books.items()}
    if not all(p.exists() for ps in paths.values() for _, p in ps):
        return None
    if options.get('glossary'):  # counted over all the work's pages, so a book of one page has its list known too
        every = [pieces(p.read_text(encoding='utf-8', errors='replace')) for ps in paths.values() for _, p in ps]
        options['entries'] = glossary_entries([[x for x in page if not (x[0] == 'p' and PAGE_NUMBER.match(x[2]))] for page in every])
    placed, intros, chapters = {}, {}, {}
    for usfm, ps in paths.items():
        found_by, intro, more, limits = place(ps, USFM_NAMES[usfm], counts or {}, **options)
        placed[usfm] = (found_by, limits)
        if intro:
            intros[USFM_NAMES[usfm]] = '\n\n'.join(intro)
        chapters.update(more)
    for (usfm, chapter, first), (to, to_chapter) in moved.items():
        found = placed[usfm][0].get(chapter, [])
        for entry in found:
            if entry[3] == first and entry[2] is not None:
                placed[to][0].setdefault(to_chapter, []).append([entry[0], entry[1], entry[2], entry[0]])
                entry[2] = None  # its heading still ends the comment before it
    rows = []
    for usfm, (found_by, limits) in placed.items():
        rows += [(cid, *row) for row in extend(USFM_NAMES[usfm], found_by, limits)]
    return once(rows) if repeated else rows, intros, chapters
