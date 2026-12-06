"""J. C. Ryle's Expository Thoughts on the Gospels (1856–1873), by passage: his exposition of each
section of Matthew, Mark, Luke and John, and the notes on single verses printed after each section
of Luke and John. Both public domain.

Matthew comes from CCEL's edition (ThML, every section marked with its passage). CCEL has no other
volume, so Mark, Luke and John come from the OCR text of scans at archive.org (`server.opendata`
lists which). That text is cleaned here (running heads, page numbers, words broken at a line's end,
the Gospel's own text printed before each exposition) but not corrected: a misread letter stays,
and the app says so. Nothing is filled in from elsewhere.
"""
import difflib
import html
import json
import re
from pathlib import Path

FOLDER = 'Ryle'
# The OCR volumes and the Gospel each holds.
VOLUMES = [('mark', 'Mark'), ('luke1', 'Luke'), ('luke2', 'Luke'), ('john1', 'John'), ('john2', 'John'), ('john3', 'John')]
ROMAN = {'I': 1, 'V': 5, 'X': 10, 'L': 50}

# A chapter's numeral as the scans read it: "IL" (II), "m" and "HI" (III), "lY" and "TV" (IV), "YI" (VI).
NUMERAL = r'([IVXLCDlnvimYHTUJ1]{1,7})'
# "MARK I. 1—8.", "MAEK I. 9—20.", "LUKE L 34--88.", "JOHN IL 1.— 11.", "JOHN I. 14." (one verse).
HEAD = re.compile(r'^(?:S[Tt]\.\s+)?([A-Z][A-Za-z]{2,7})[,.]?\s+' + NUMERAL + r'\s*[.,]?\s*(\d{1,3})\.?'
                  r'(?:\s*[—–\-^~]+\s*([\dGOlS%]{1,3}))?\s*[.,]?$')
# "Notes. Luke I. 5—12.", "Notes. Lxtke I. 6 — 12.", "Notes. John I. 14."
NOTES_HEAD = re.compile(r'^N\s?[oa0]\s?tes\s*[.,]?\s+(?:St\.?\s+)?([A-Za-z]{3,8})[,.]?\s+' + NUMERAL +
                        r'\s*[.,]?\s*(\d{1,3})\.?(?:\s*[—–\-^~]+\s*([\dGOlS%]{1,3}))?\s*[.,]?$', re.I)
# A page's furniture: "24", "2 EXPOSITORY THOUGHTS.", "MARK, CHAP. I. 3", "MATTHEW, CHAr. IV. 25".
RUNNING = re.compile(r'^(?:\d{1,3}\s+)?EXPOS\w{2,6}\s+TH\w{4,6}[.,]?(?:\s+\d{1,3})?$|'
                     r'^(?:S[Tt]\.\s+)?[A-Z][A-Za-z]{2,7}[,.]?\s+C\s?H\s?A\s?[PRr][.,]?(?:\s+\S{1,6}){0,2}$|^\d{1,3}$|^[^\w]{1,3}$')
# The Gospel's text printed before each exposition, a verse at a time: "1 The beginning of the Gospel".
VERSE_LINE = re.compile(r'^[!|I\'"]?\s*\d{1,3}\s+[A-Za-z(]')
# A note on a verse: "15. — [John bare witness…]", "16.—[Of his fulness…]".
NOTE_MARK = re.compile(r'^(\d{1,3})\s*[.,]\s*[—–-]+\s*')
LICENCE = ('Public domain (1856–1873). Matthew from CCEL’s edition; Mark, Luke and John from the OCR text of scans '
           'at archive.org, cleaned but not corrected, so a letter may be misread')


def roman(text):
    """A chapter numeral as the scans read it, or None. "L" (50) is past any Gospel's chapters, so a
    numeral that comes out too big is read again with its L as I ("VL" is VI)."""
    text = (text.replace('m', 'III').replace('n', 'II').replace('H', 'II').replace('Y', 'V').replace('U', 'V')
            .replace('T', 'I').replace('J', 'I').replace('l', 'I').replace('1', 'I').upper())

    def value(numeral):
        total, last = 0, 0
        for ch in reversed(numeral):
            v = ROMAN.get(ch)
            if v is None:
                return None
            total += v if v >= last else -v
            last = max(last, v)
        return total

    found = value(text)
    if found and found > 28:  # Matthew's 28 chapters are the most
        found = value(text.replace('L', 'I'))
    return found


def number(text):
    """A verse number as the OCR read it ("2G" is 26, "O" is 0, "l" is 1), or None."""
    if not text:
        return None
    text = text.replace('G', '6').replace('O', '0').replace('l', '1').replace('S', '8').replace('%', '5')
    return int(text) if text.isdigit() else None


def load_words():
    """The system's word list, for joining a word the scan broke across lines without a hyphen."""
    path = Path('/usr/share/dict/words')
    if not path.exists():
        return set()
    return {w.strip().lower() for w in path.read_text(errors='ignore').split('\n') if w.strip()}


def known(word, words):
    w = word.lower()
    return w in words or any(w.endswith(s) and w[:-len(s)] in words for s in ('s', 'es', 'ed', 'd', 'ing', 'ly', "'s"))


def join_lines(lines, words):
    """A paragraph's lines as one: a word hyphenated at a line's end is joined; so is one the scan
    broke without a hyphen ("say" / "ings"), when the two halves make a word and one alone isn't."""
    text = ''
    for line in lines:
        line = ' '.join(line.split())
        if not line:
            continue
        if not text:
            text = line
            continue
        tail = re.search(r'([A-Za-z]+)-$', text)
        head = re.match(r'([a-z]+)', line)
        if tail and head:
            text = text[:-1] + line
            continue
        tail = re.search(r'([A-Za-z]+)$', text)
        if tail and head and words and known(tail[1] + head[1], words) and not (known(tail[1], words) and known(head[1], words)):
            text = text + line
            continue
        text = text + ' ' + line
    # A running head the scan ran into a line ("…has exl38 EXPOSITORY THOUGHTS. cited…").
    return re.sub(r'\s*\b\d{1,3}\s+EXPOS\w{2,6}\s+TH\w{4,6}[.,]?\s*', ' ', text).strip()


def paragraphs(text):
    """The OCR text as paragraphs of lines, without the pages' running heads and numbers; a
    paragraph the page broke ("…historical detail:" / "of deep interest") joined again."""
    out, current = [], []
    for raw in text.split('\n'):
        line = ' '.join(raw.split())
        if RUNNING.match(line):
            continue
        if not line:
            if current:
                out.append(current)
                current = []
            continue
        current.append(line)
    if current:
        out.append(current)
    joined = []
    for para in out:
        first = para[0]
        prev = joined[-1] if joined else None
        if (prev and first[:1].islower() and not HEAD.match(prev[-1]) and not re.search(r'[.!?:"”)\]]$', prev[-1])
                and not VERSE_LINE.match(first)):
            prev.extend(para)
        else:
            joined.append(list(para))
    return joined


def close_to(word, gospel):
    return difflib.SequenceMatcher(None, word.upper(), gospel.upper()).ratio() >= 0.6


def is_verse_text(lines):
    """True for the Gospel's own text printed before an exposition: verse-numbered, in two narrow
    columns (lines of about 35 letters, where the exposition's run to about 55)."""
    if VERSE_LINE.match(lines[0]):
        return True
    average = sum(len(l) for l in lines) / len(lines)
    return average < 44 or (len(lines) == 1 and len(lines[0]) < 44)


def sections(text, gospel, counts, words, kjv=None):
    """[(chapter, first, last, exposition, notes)] for one OCR volume, where notes is
    [(verse, last, text)]. Headings the scan misread are put right by their order: a section
    begins where the one before ended, or at verse 1 of the next chapter; where the scan printed the
    section's first verse, the chapter whose KJV words it matches decides."""
    found = []
    current = None
    for lines in paragraphs(text):
        line = lines[0]
        head = HEAD.match(line) if len(lines) == 1 else None
        if head and close_to(head[1], gospel):
            current = {'chapter': roman(head[2]), 'first': number(head[3]), 'last': number(head[4]) if head[4] else None,
                       'single': not head[4], 'expo': [], 'notes': [], 'in': 'text', 'verses': []}
            found.append(current)
            continue
        notes = NOTES_HEAD.match(line) if len(lines) <= 2 else None
        if notes and close_to(notes[1], gospel) and current:
            current['in'] = 'notes'
            continue
        if current is None:
            continue
        if current['in'] == 'text':
            if is_verse_text(lines):
                numbered = re.match(r'^[!|I\'"]?\s*(\d{1,3})\s+(.*)$', lines[0])
                if numbered:
                    current['verses'].append((int(numbered[1]), numbered[2] + ' ' + ' '.join(lines[1:])))
                continue
            current['in'] = 'expo'
        (current['expo'] if current['in'] == 'expo' else current['notes']).append(join_lines(lines, words))
    chapters = counts.get(gospel) or []
    placed = []
    pc, pl, pe = None, 0, None  # the chapter and first verse of the section before, and the last its heading named
    for s in found:
        verses = [v for v in s['verses'] if v[0] >= 1]
        guesses = {c for c in (s['chapter'], pc, (pc or 0) + 1) if c and 0 < c <= len(chapters)}
        chapter = None
        if verses and kjv:
            # The chapter whose KJV words the verses printed under the heading match best.
            best = max(((max(likeness(t, kjv.get((gospel, c, n), '')) for n, t in verses[:3]), c) for c in guesses),
                       default=None)
            if best and best[0] >= 0.35:
                chapter = best[1]
        if chapter is None:
            chapter = s['chapter'] if s['chapter'] in guesses and (not pc or s['chapter'] in (pc, pc + 1)) else None
        if chapter is None:
            ends = bool(pc) and pl >= chapters[pc - 1]
            chapter = (pc + 1 if (s['first'] == 1 or ends) else pc) if pc else 1
        # The first verse: the heading's, else the number printed by the first verse, when either is past
        # where the section before began and (where the text was printed) matches the KJV there.
        # (The scan can read a page's right-hand column first, so the lowest number printed counts,
        # and a verse is checked against the words printed beside its own number.)
        low = pl if chapter == pc else 0
        printed = {}
        for n, t in verses:
            printed.setdefault(n, t)
        lowest = min((n for n in printed if n > low), default=None)
        first = None
        for v in (s['first'], lowest):
            if not v or v <= low:
                continue
            if v not in printed or not kjv or likeness(printed[v], kjv.get((gospel, chapter, v), '')) >= 0.35:
                first = v
                break
        if first is None:
            # Nothing to check against: after the last verse the heading before named, if it named one.
            after = pe + 1 if chapter == pc and pe and pe > low else low + 1
            first = next((v for v in (s['first'], lowest) if v and v > low and v != pl), after)
            if chapter == pc and first <= pe:
                first = after
        size = chapters[chapter - 1] if 0 < chapter <= len(chapters) else 0
        if not size or first > size or (chapter == pc and first <= pl and placed):
            continue
        placed.append([chapter, first, size, s])
        pc, pl = chapter, first
        pe = s['last'] if s['last'] and first <= s['last'] <= size else None
    # Ryle takes in every verse: a section runs to where the next begins (a heading the scan lost
    # leaves its section's words in the one before, which then covers both), or to the chapter's end.
    out = []
    for i, (chapter, first, last, s) in enumerate(placed):
        nxt = placed[i + 1] if i + 1 < len(placed) else None
        if nxt and nxt[0] == chapter:
            last = max(first, nxt[1] - 1)
        notes = verse_notes(s['notes'], first, last)
        expo = '\n\n'.join(p for p in s['expo'] if p.strip())
        if expo or notes:
            out.append((chapter, first, last, expo, notes))
    return out


def likeness(printed, verse):
    """How much of a KJV verse's words the OCR of it has (0 to 1)."""
    want = set(re.findall(r'[a-z]{3,}', verse.lower()))
    have = set(re.findall(r'[a-z]{3,}', printed.lower()))
    return len(want & have) / len(want) if want else 0.0


def kjv_verses(folder):
    """{(book, chapter, verse): text} from the KJV downloaded with the translations, or {}."""
    from server import library  # (library loads this module)
    path = Path(folder) / 'HelloAO' / 'translations' / 'eng_kjv.json'
    if not path.exists():
        return {}
    out = {}
    for book in json.loads(path.read_text(encoding='utf-8'))['books']:
        title = library.BY_USFM.get(book['id'])
        if title not in ('Matthew', 'Mark', 'Luke', 'John'):
            continue
        for c in book['chapters']:
            for item in c['chapter']['content']:
                if item.get('type') == 'verse':
                    out[(title, c['chapter']['number'], item['number'])] = library.flatten(item.get('content', []))
    return out


def verse_notes(paragraphs_, first, last):
    """Ryle's notes after a section, a note per verse ("15.—[…]"); a paragraph without a verse
    number continues the note before, and words before the first speak to the whole section."""
    notes, current = [], None
    for text in paragraphs_:
        m = NOTE_MARK.match(text)
        verse = int(m[1]) if m else None
        if verse is not None and first <= verse <= last and (current is None or verse >= current[0]):
            current = [verse, verse, text[m.end():].strip()]
            notes.append(current)
        elif current is None:
            current = [first, last, text]
            notes.append(current)
        else:
            current[2] += '\n\n' + text
    return [tuple(n) for n in notes if n[2].strip()]


def matthew(folder):
    """Ryle on Matthew from CCEL's ThML: (chapter, first, last, text) for each section."""
    from server import library  # (library loads this module)
    path = Path(folder) / FOLDER / 'matthew.xml'
    if not path.exists():
        return []
    xml = path.read_text(encoding='utf-8')
    out = []
    for m in re.finditer(r'<div2\b[^>]*>(.*?)</div2>', xml, re.S):
        body = m[1]
        ref = re.search(r'<scripCom\b[^>]*osisRef="([^"]+)"', body)
        found = library.osis_range(ref[1].split()[0]) if ref else None
        if not found or found[0] != 'Matthew':
            continue
        body = re.sub(r'<note\b.*?</note>', '', body, flags=re.S)
        paras = [library.plain(p) for p in re.findall(r'<p\b[^>]*>(.*?)</p>', body, re.S)]
        text = '\n\n'.join(' '.join(p.split()) for p in paras if p.strip())
        (c1, v1), (c2, v2) = library.unposition(found[1]), library.unposition(found[2])
        if text:
            out.append((c1, max(1, v1), v2 if c2 == c1 else 999, html.unescape(text)))
    return out


def read(folder, counts):
    """Rows for the library's comments table: ('ryle', …) for the expositions and ('ryle-notes', …)
    for the notes on single verses, each (source, book, chapter, verse, last, text)."""
    folder = Path(folder)
    words = load_words()
    kjv = kjv_verses(folder)
    rows = [('ryle', 'Matthew', c, v, last, text) for c, v, last, text in matthew(folder)]
    for name, gospel in VOLUMES:
        path = folder / FOLDER / f'{name}.txt'
        if not path.exists():
            continue
        for chapter, first, last, expo, notes in sections(path.read_text(encoding='utf-8', errors='replace'), gospel,
                                                          counts or {}, words, kjv):
            if expo:
                rows.append(('ryle', gospel, chapter, first, last, expo))
            rows += [('ryle-notes', gospel, chapter, v, l, t) for v, l, t in notes]
    return rows
