"""Readers for the classic books lane content-puritans added (2026-11-21): Puritan, Scottish and
Reformed books the research could find only at Monergism, whose terms bar its editions from apps,
taken instead from Project Gutenberg and from public-domain scans at archive.org. server/books.py
holds their manifest; this module says how each file is read, giving books.py what every reader
gives it, [(depth, title, markup)] in reading order.

- A Gutenberg book in several files (Whitefield's Works, d'Aubigné's History): each file read by
  htmlbooks.read_html_book and made a top-level section holding its own.
- A discourse tens of thousands of words long (Charnock's) parted where its own divisions begin
  ("Prop. I.", "II. The second main thing", "Use I."), each part titled by its first sentence.
- Offor's Works of Bunyan, whose footnotes are "[12]" in the text and "12. …" after each treatise:
  joined up so each note goes where it's cited.
"""
import bisect
import difflib
import functools
import html
import re
import statistics
import tempfile
import unicodedata
from collections import Counter
from pathlib import Path

from server import htmlbooks

# ------------------------------------------------------------------------------- parting long sections


def first_sentence(markup, most=90):
    """A paragraph's opening words as a title: its first sentence, cut at a word near `most`."""
    text = ' '.join(html.unescape(re.sub(r'<note\b.*?</note>|<[^>]+>', ' ', markup, flags=re.S)).split())
    text = re.sub(r'\s+([.,:;?!])', r'\1', text)
    lead = re.match(r'(?:(?:Prop\.|Use|Doct\.)\s+)?(?:[IVXLC]+|\d{1,2})\.\s+|(?:Use|First|Secondly|Thirdly)[.,]?\s+', text)
    skip = lead.end() if lead else 0
    m = re.match(r'(.{%d}.+?[.!?])(?=\s+[A-Z“‘"(]|$)' % skip, text[:most + 40])
    title = m[1] if m and len(m[1]) <= most + 10 else text
    if len(title) > most + 10:
        title = title[:most].rsplit(' ', 1)[0].rstrip(',;:—') + '…'
    if len(re.findall(r'[A-Za-z]{2,}', title)) < 3:  # a stray mark or a note's number, not a sentence ("Il", "37 Cf")
        letters = re.sub(r'^[^A-Za-z“‘"(]+', '', text)
        title = ' '.join(letters.split()[:9]) + ('…' if len(letters.split()) > 9 else '')
    return title.rstrip('.') if not re.search(r'\b[IVXLC]+\.$|\b\w\.$', title) else title


def part_long(nodes, divisions, most=6000):
    """Each section over `most` words parted where a paragraph opens with one of `divisions` (a
    pattern matched at the start of its words): what comes before the first stays the section's
    own (its text and doctrine), and each part goes under it, titled by its first sentence."""
    pattern = re.compile(divisions)
    out = []
    for depth, title, markup in nodes:
        if htmlbooks.words(markup).count(' ') < most:
            out.append((depth, title, markup))
            continue
        paragraphs = re.findall(r'<(p|h4)\b[^>]*>.*?</\1>', markup, re.S)
        blocks = [m[0] for m in re.finditer(r'<(p|h4)\b[^>]*>.*?</\1>', markup, re.S)]
        if len(blocks) != len(paragraphs) or ''.join(blocks) != markup:
            blocks = re.split(r'(?=<(?:p|h4)\b)', markup)
        cuts = [i for i, block in enumerate(blocks) if i and block.startswith('<p')
                and pattern.match(htmlbooks.words(re.sub(r'<note\b.*?</note>', '', block, flags=re.S)).strip())]
        if not cuts:
            out.append((depth, title, markup))
            continue
        out.append((depth, title, ''.join(blocks[:cuts[0]])))
        for start, end in zip(cuts, cuts[1:] + [len(blocks)]):
            out.append((depth + 1, first_sentence(blocks[start]), ''.join(blocks[start:end])))
    return out


# ------------------------------------------------------------------------------- Offor's Bunyan

FOOTNOTES_HEAD = re.compile(r'<h[2-6]\b[^>]*>\s*FOOTNOTES?[:.]?\s*</h[2-6]>', re.I)


def offor_notes(text):
    """Offor's Works of Bunyan: each treatise's notes ("<p>12. This is …</p>" under "FOOTNOTES:")
    linked from their marks in its text ("…(Gen 3:15).[12]"), as Gutenberg's other books link
    theirs, so htmlbooks.lift_notes puts each where it's cited (pattern `onote-\\d+`)."""
    out, pos, serial = [], 0, 0
    for head in FOOTNOTES_HEAD.finditer(text):
        body = text[pos:head.start()]
        notes_end = re.compile(r'<h[1-6]\b', re.I).search(text, head.end())
        end = notes_end.start() if notes_end else len(text)
        block = text[head.end():end]
        numbered = {}
        kept = []
        for p in re.finditer(r'<p\b[^>]*>(.*?)</p>', block, re.S):
            m = re.match(r'\s*(\d{1,3})\.\s+(.*)', p[1], re.S)
            if m:
                numbered.setdefault(m[1], m[2].strip())
            else:
                kept.append(p[0])
        ids = {}
        for n in numbered:
            serial += 1
            ids[n] = f'onote-{serial}'

        def mark(m):
            return f'<a href="#{ids[m[1]]}">{m[1]}</a>' if m[1] in ids else m[0]
        body = re.sub(r'\[(\d{1,3})\]', mark, body)
        notes = ''.join(f'<p id="{ids[n]}">{n}. {note}</p>' for n, note in numbered.items())
        out.append(body + head[0] + notes + ''.join(kept))
        pos = end
    out.append(text[pos:])
    return ''.join(out)


def table_notes(text):
    """Footnotes kept as a table's rows (Charnock's: <tr id="fn_12"><td>12 –</td><td>Job i. 5.</td>)
    as paragraphs with the row's id, which htmlbooks.lift_notes can lift one at a time."""
    return re.sub(r'<tr\b[^>]*\bid="([^"]+)"[^>]*>\s*<td\b[^>]*class="ft_nmbr"[^>]*>.*?</td>\s*<td\b[^>]*>(.*?)</td>\s*</tr>',
                  lambda m: f'<p id="{m[1]}">{m[2].strip()}</p>', text, flags=re.S)


# ------------------------------------------------------------------------------- Whitefield's Works

def whitefield(text):
    """The Gutenberg edition of Whitefield's Works: the transcriber's notes of corrections ("♦",
    "‘necesary’ replaced with ‘necessary’") left out; a word its small capitals split
    ("<span>LETTE</span>R") made whole; and each sermon's and letter's heading given the title or
    the person under it ("Sermon II." and "Walking with God", "Letter II." and "To Mr. G. H.")."""
    text = re.sub(r'<a\b[^>]*>\s*♦\s*</a>', '', text)
    text = re.sub(r'<(p|div)\b[^>]*class="[^"]*\btnote\b[^"]*"[^>]*>.*?</\1>', '', text, flags=re.S)
    text = re.sub(r'<span class="txt_ex">([^<]*)</span>(?=[A-Za-z])', r'\1', text)
    text = re.sub(r'(<h2\b[^>]*>\s*SERMON\b.*?)(</h2>)\s*<p\b[^>]*class="[^"]*\bquobrk\b[^"]*"[^>]*>(.*?)</p>',
                  r'\1 \3\2', text, flags=re.S)
    text = re.sub(r'(<h3\b[^>]*>\s*LETTER\b.*?)(</h3>)\s*<p class="align_ctr">\s*(.*?)</p>', r'\1 \3\2', text, flags=re.S)
    return text


def whitefield_title(title):
    """A title its printer set partly in capitals ("A LETTER TO THE Reverend Dr. DURELL", "SERMON
    II. Walking with GOD") with those words as a title's; a numeral stays in capitals."""
    def word(m):
        w = m[0]
        if re.fullmatch(r'[IVXLC]+', w) and w not in {'I', 'LIVE', 'MIX', 'CIVIL', 'VIVID'} or len(w) < 2:
            return w
        return w.lower() if w.lower() in htmlbooks.SMALL and m.start() else w.capitalize()
    return re.sub(r"\b[A-Z][A-Z’']+\b", word, title).replace('God’S', 'God’s')


# ------------------------------------------------------------------------------- d'Aubigné's History

SIDENOTE = re.compile(r'<div class="sidenote">(.*?)</div>', re.S)


def aubigne(text, every=0):
    """The Gutenberg volumes of d'Aubigné's History of the Reformation: the printed margin's notes
    (a few words every page: "MILTITZ. LUTHER'S DANGER.") left out, or, in a volume with no
    chapters (the fourth's books run 30,000–50,000 words), one kept as a heading every `every`
    words or so, so its books part where the margin names a new subject."""
    if not every:
        return SIDENOTE.sub('', text)
    out, pos, since = [], 0, 0
    for m in SIDENOTE.finditer(text):
        before = text[pos:m.start()]
        since += len(re.sub(r'<[^>]+>', ' ', before).split())
        if re.search(r'<h[1-3]\b', before):
            since = len(re.sub(r'<[^>]+>', ' ', before[[h.start() for h in re.finditer(r'<h[1-3]\b', before)][-1]:]).split())
        out.append(before)
        if since >= every:
            title = ' '.join(html.unescape(re.sub(r'<[^>]+>', ' ', m[1])).split()).rstrip('.')
            out.append(f'</p><h5>{html.escape(title, quote=False)}</h5><p>')
            since = 0
        pos = m.end()
    return ''.join(out) + text[pos:]


_aubigne = {'after_book': False}


def aubigne_depth(title):
    """A book is a top-level section (its title, the next heading, joins it: "Book XIII. The
    Protest and the Conference"), a chapter or a subject the margin names one under it; the
    contents' lines ("Book XIII.— Page 11.") and the author's name stay out."""
    bare = title.strip().lower()
    after, _aubigne['after_book'] = _aubigne['after_book'], False
    if re.search(r'\bpage \d+$', bare) or re.match(r'(?:by )?j\. h\. merle|history of the (?:great )?reformation|end of volume', bare):
        return None
    if re.match(r'book\b', bare):
        _aubigne['after_book'] = True
        return 0
    if re.match(r'chap(?:ter|\.)', bare):
        return 1
    if after:
        return 0
    if re.match(r"(?:translator|preface|contents|author)", bare):
        return 0
    return 1


# ------------------------------------------------------------------------------- archive.org's OCR

LIGATURES = str.maketrans({'ﬁ': 'fi', 'ﬂ': 'fl', 'ﬀ': 'ff', 'ﬃ': 'ffi', 'ﬄ': 'ffl', 'ſ': 's'})
PAGE_TOKEN = r'[\dIiVvXxLlCc.,\'’^*]{1,8}'


# A page's number as the OCR misread it ("4G5", "3ti4", "2C1", "Gl"), for the books whose spec asks (`ocr`).
OCR_PAGE = r'(?=\S*\d)[\dGOoIilLSsJjtbBCcZz>о<"\'’()!.,:;^*-]{1,5}|[GOI][lio]\.?'
# A printer's signature at a sheet's foot: "VOL. I. B", "VOL. III. 2 A", "VOL, IV. D".
SIGNATURE = re.compile(r'(?i)^vol[.,]?\s+[ivxl1]{1,4}[.,]?(?:\s+\S{1,2}){0,3}$')


def running_head(line, ocr=False, keep=()):
    """A printed page's running head as the OCR read it ("lii APPENDIX TO MEMOIR.", "PRECIOUS
    REMEDIES. 17", "CONTENTS. XI"), its page's number alone ("23", "xiv"), or a library's stamp.
    With `ocr` (ocr_blocks), its spaces made single first ("VOL.  I.  B"), a page number the OCR
    misread taken for one ("4G5 THE TYPOLOGY OF SCRIPTURE."), and never a heading: a line one of
    `keep` (patterns) finds, a heading naming its page ("ON SACRIFICIAL WORSHIP.— P. 299.") or
    "APPENDIX C."."""
    line = ' '.join(line.split()) if ocr else line.strip()
    if ocr and (any(pattern.search(line) for pattern in keep) or re.search(r'—\s?P\.\s?\d|\bP\.\s?\d{1,4}\.?$', line)):
        return False
    token = rf'(?:{PAGE_TOKEN}|{OCR_PAGE})' if ocr else PAGE_TOKEN
    if re.fullmatch(token, line) or re.fullmatch(r'[A-Z]{1,2}\d?|[a-z]', line) or \
            re.match(r'(?i)digitized by|google$|vol\. [ivxl]+\.?\s*\S{0,2}$', line) or ocr and SIGNATURE.match(line):
        return True
    if len(line) > 75:
        return False
    m = re.fullmatch(rf'(?:({token})\s+)?(.+?)(?:\s+({token}))?', line)
    if not m or not (m[1] or m[3]) or re.fullmatch(r'(?i)(?:chap(?:ter)?|sermon|lecture|direction"?|section|discourse|part|book|'
                                                    r'letter|head|psalm|article|use|motive|reason)\.?', m[2]) or \
            ocr and re.fullmatch(r'(?i)appendix\.?', m[2]) and not (m[1] and m[3]):  # but "360 APPENDIX IV."
        return False  # a numbered heading ("DIRECTION IV", "LECTURE I."), not a page's head
    letters = re.sub(r'[^A-Za-z]', '', m[2])
    return len(letters) >= 5 and sum(c.isupper() for c in letters) >= 0.75 * len(letters)


# Nichol's running heads, the text's place in brackets: "18 PRECIOUS REMEDIES AGAINST [2 Cor. II. 11."
# on a left page, "2 Cor. II. 11.] AGAINST SATAN'S DEVICES. 17" on a right one.
BRACKET_HEAD = re.compile(r"^(?:[\dIlO]{1,4}\s+[A-Za-z’'.,;: &-]{3,60}\[[^\]]{2,30}?(?=\s)|[^\[\]]{2,30}\]\s*[A-Za-z’'.,;: &-]{3,60}?[.,]?\s+[\dIlO]{1,4}\.?(?=\s|$))")
FOOTNOTE = re.compile(r'^(?:\d\s+(?=[A-Z])|[*\'’‘»«^•"“>†‡§]\s*(?=\S))')


class Note(str):
    """A footnote's text, its mark taken off; `raw`, the block as the OCR read it, for when it turns out
    not to be a note (read_scan keeps one read under a heading as a paragraph: "1 Cor. 3:5-9:— …")."""
    def __new__(cls, text, raw):
        note = super().__new__(cls, text)
        note.raw = raw
        return note


def scan_blocks(text, bracket_head=BRACKET_HEAD, footnote=FOOTNOTE):
    """The OCR's text as blocks [paragraph, [its notes]], running heads and page numbers left
    out, a word broken at a line's end joined, a paragraph a page broke (it ends without a stop
    and the next begins in lower case) made whole again, and a note from the foot of a page (it
    begins with a mark: "* Which occasioned …", "' Careful.— G.") kept with the paragraph before it.
    A scan whose own paragraphs look like those heads or notes passes its own patterns (None for none):
    Lightfoot's notes open "word] English …", Burroughs's paragraphs with a quoted phrase of the verse."""
    text = text.translate(LIGATURES).replace('\r', '')
    blocks = []
    for raw in re.split(r'\n\s*\n', text):
        lines = [line.strip() for line in raw.split('\n') if line.strip()]
        if not lines:
            continue
        if len(lines) == 1 and running_head(lines[0]):
            continue
        joined = ''
        for line in lines:
            if joined.endswith('-') and re.match(r'[a-z]', line):
                joined = joined[:-1] + line
            else:
                joined = f'{joined} {line}' if joined else line
        joined = re.sub(r'\s+', ' ', joined).strip()
        head = bracket_head.match(joined) if bracket_head else None
        if head:
            joined = joined[head.end():].strip()
            if not joined:
                continue
        if footnote and footnote.match(joined) and len(joined) < 600 and blocks:
            blocks[-1][1].append(Note(footnote.sub('', joined), joined))
            continue
        if blocks and re.match(r'[a-z]', joined) and not re.search(r'[.!?:"”’)]$', blocks[-1][0]):
            last = blocks[-1][0]
            blocks[-1][0] = (last[:-1] + joined) if last.endswith('-') else f'{last} {joined}'
            continue
        blocks.append([joined, []])
    return blocks


# A footnote the OCR ran onto a paragraph's last line ("…in the name and" / "1 Obs. Sac., i., p. 292."), not a line of
# Scripture opening with a numbered book ("1 Cor. ii. 5").
TAIL_NOTE = re.compile(r'^(?:\d{1,2}|[*†‡])\s+(?!(?:Cor|Kings?|Kin|Ki|Sam|Chron|Thess|Tim|Pet|John|Jn|Esd|Macc)\b)[A-Z(“"‘]')
# Endings a broken word's second half may be although they're words of their own ("govern" "ment", "be" "ing").
SUFFIXES = {'ing', 'ings', 'ment', 'ments', 'ed', 'ly', 'ness', 'tion', 'tions', 'sion', 'ance', 'ence', 'ity', 'ous', 'ful',
            'ive', 'able', 'ible', 'ure', 'ures', 'age'}
STOPPED = re.compile(r'[.!?:)]["”’]?$')  # a paragraph's end (not '…," he says': a quotation the sentence goes on after)
OPENS_LOWER = re.compile(r'^[^\w"“‘(\[]{0,2}[a-z]')  # a block going on from the last ("\vriters": a stray mark first)


def lone_head(text):
    """Whether a block of one short line is a running head that lost its page number, or the OCR's
    garbling of one ("THE JEWISH THEOCRACY.", "TIIK .H:\\YISII THEOCRACY.", "/ C? c"?"): mostly capitals or
    mostly not letters."""
    letters = re.sub(r'[^A-Za-z]', '', text)
    marks = re.sub(r'\s', '', text)
    return len(text) <= 60 and (len(letters) < 0.5 * len(marks) or sum(c.isupper() for c in letters) >= 0.6 * len(letters))


@functools.lru_cache(maxsize=1)
def dictionary():
    """The system's word list (macOS's /usr/share/dict/words), in lower case; empty where there's none."""
    try:
        return frozenset(Path('/usr/share/dict/words').read_text(encoding='utf-8', errors='replace').lower().split())
    except OSError:
        return frozenset()


def vocabulary(pages):
    """The words a book's line-broken words are checked against, (wholes, halves): a broken word's whole
    may be in the system's word list or found whole (inside a line, not at its ends) twice or more in the
    book itself; a half is taken for a word of its own only if it's in the list or found ten times (the
    OCR breaks some words inside a line too: "trans actions")."""
    counts = Counter(w.lower() for lines in pages for line in lines for w in re.findall(r'[A-Za-z]+', line)[1:-1])
    return dictionary() | {w for w, n in counts.items() if n >= 2}, dictionary() | {w for w, n in counts.items() if n >= 10}


def broken(first, second, words):
    """Whether a line's last word and the next line's first are one word the OCR broke without its
    hyphen ("adapta" "tion", "Scrip" "ture"): the whole is a word and one half isn't (or the second is an
    ending such as "ment"). `words`: vocabulary's."""
    wholes, halves = words
    return (first + second).lower() in wholes and \
        (first.lower() not in halves or second.lower() not in halves or second.lower() in SUFFIXES)


def join_ocr(left, right, words=None):
    """Two lines, or a paragraph and its rest over the page, as one text: a word broken at the end of
    the first joined (with `words`, its hyphen kept when both halves are words and the whole isn't:
    "well-known"), else a space between."""
    if left.endswith('-') and right[:1].islower():
        first, second = re.search(r'(\w*)-$', left)[1], re.match(r'\w*', right)[0]
        if words and first and second and (first + second).lower() not in words[0] and \
                first.lower() in words[1] and second.lower() in words[1]:
            return left + right
        return left[:-1] + right
    if words:
        first, second = re.search(r'(?<![\w\'’-])([A-Za-z]+)$', left), re.match(r'([a-z]+|[A-Z]+)\b', right)
        if first and second and (second[1].islower() or first[1].isupper()) and broken(first[1], second[1], words):
            return left + right  # (a heading's in capitals too: "TRANS" "ACTIONS")
    return f'{left} {right}'


def ocr_blocks(text, spec):
    """scan_blocks for a book whose spec gives `ocr` (the lane content-free-classics' scans), reading
    more of the printed page from the OCR's lines:
    - `note_width`: a footnote is told by its smaller type too (its lines wider than this, the text's
      narrower): one of any length is lifted; a lower-case block in that type after it (the note going
      on over the page), or a block in it right after a note (its next paragraph), joins that note,
      while a paragraph broken by a note or a running head is joined whole again; a note the OCR ran
      onto a paragraph's last line is taken off it;
    - running heads with their spaces made single, their page numbers misread ("4G5"), never a line
      one of `keep` (patterns) finds (running_head with `ocr`); a printer's signature ("VOL. I. B")
      left out wherever it falls, and so are lines `drop_lines` matches;
    - `drop`: blocks left out before a paragraph a page broke is joined (a running head that has lost its
      page number), once the book's `start` has been passed;
    - `footnote`, the marks a footnote begins with (FOOTNOTE's otherwise), `note_most` how long a note
      not told by its type may be (600), and where type tells, `note_short` how long one in the text's
      type may be (250: a note of a line or two, too short for its type to show);
    - `words`: a word the OCR broke at a line's end without its hyphen ("adapta" "tion") is joined
      when the whole is a word (vocabulary) and one half isn't;
    - `marks`: a page's running head that names its words (a lexicon's "᾿Αγαπάω 10 ᾿Αγαπαὼ"), taken out
      of the text like any running head but kept as a block of its own after the paragraph it fell in,
      for read_scan's `headwords`."""
    ocr = spec['ocr']
    text = text.translate(LIGATURES).replace('\r', '')
    pages = [[' '.join(line.split()) for line in raw.split('\n') if line.strip()] for raw in re.split(r'\n\s*\n', text)]
    pages = [lines for lines in pages if lines]
    footnote = re.compile(ocr['footnote']) if ocr.get('footnote') else FOOTNOTE
    most, short = ocr.get('note_most', 600), ocr.get('note_short', 250)
    keep = [re.compile(pattern) for pattern in ocr.get('keep', [])]
    drop = re.compile(ocr['drop']) if ocr.get('drop') else None
    start, starts = re.compile(spec['start']), spec.get('nth', 1)
    drop_lines = re.compile(ocr['drop_lines']) if ocr.get('drop_lines') else None
    wide = ocr.get('note_width')
    words = vocabulary(pages) if ocr.get('words') else None
    marks, marked = re.compile(ocr['marks']) if ocr.get('marks') else None, []
    body = statistics.median([len(line) for lines in pages for line in lines if len(line.split()) > 3] or [60])
    blocks = []  # [text, notes, in the notes' type, its last line's length, a lone line like a running head]
    page, last_note, after_note = 0, None, False

    def add_note(text):
        nonlocal last_note, after_note
        blocks[-1][1].append(Note(footnote.sub('', text), text))
        last_note, after_note = (len(blocks) - 1, len(blocks[-1][1]) - 1, page), True

    for lines in pages:
        lines = [line for line in lines if not SIGNATURE.match(line) and not (drop_lines and drop_lines.search(line))]
        if not lines:
            continue
        if len(lines) == 1 and (running_head(lines[0], ocr=True, keep=keep) or marks and marks.fullmatch(lines[0])):
            page, after_note = page + 1, False
            if marks and marks.fullmatch(lines[0]):
                marked.append(lines[0])
            continue
        small = bool(wide) and len(lines) > 1 and statistics.median(map(len, lines[:-1])) >= wide
        tail = []
        if wide and not small and len(lines) > 1:
            for k in range(1, len(lines)):
                if TAIL_NOTE.match(lines[k]) and len(lines[k - 1]) >= 0.85 * body and all(len(line) >= wide for line in lines[k:-1]):
                    lines, tail = lines[:k], lines[k:]
                    break
        elif small and len(lines) > 2:  # in the notes' type (an appendix), a short note on the page's last line or two
            full = statistics.median(map(len, lines))
            for k in range(max(2, len(lines) - 2), len(lines)):
                if TAIL_NOTE.match(lines[k]) and len(lines[k - 1]) >= 0.85 * full and not lines[k - 1].endswith('-') and \
                        sum(map(len, lines[k:])) <= 160:
                    lines, tail = lines[:k], lines[k:]
                    break
        joined = ''
        for line in lines:
            joined = join_ocr(joined, line, words) if joined else line
        if starts and start.search(joined):
            starts -= 1
        elif drop and not starts and drop.search(joined):
            continue
        # A note: by its mark, and where type tells, by its type (a note of a line or two can't be told by it).
        noted = (small or len(joined) < short) if wide else len(joined) < most
        if blocks and noted and footnote.match(joined):
            add_note(joined)
            continue
        if wide and blocks and small and not blocks[-1][2] and last_note and last_note[2] >= page - 1 and \
                (OPENS_LOWER.match(joined) or after_note):
            b, n, _ = last_note
            blocks[b][1][n] = Note(join_ocr(blocks[b][1][n], joined, words), join_ocr(blocks[b][1][n].raw, joined, words))
            last_note = (b, n, page)  # a note can run over two pages
            continue
        after_note = False
        if len(blocks) > 1 and joined[:1].islower() and blocks[-1][4] and not blocks[-1][1]:
            head = blocks.pop()[0]  # a running head that lost its page number, between a paragraph and its next page
            if re.search(r'[A-Z][a-z]{1,5}\.?\s[ivxlc]{1,6}\.\s?\d', head):  # or a note whose mark the OCR garbled ('" Rom. vi. 14.')
                blocks[-1][1].append(Note(head.strip(' "\'“”‘’'), head))
        # Going on from the last paragraph: in lower case after no full stop, or after a full last line that ends
        # mid-sentence (a word, no stop) whatever its case ("… the Messiah" | "Messiah that his death …").
        if blocks and (joined[:1].islower() and not STOPPED.search(blocks[-1][0]) or
                       re.match(r'[A-Z]', joined) and re.search(r'[a-z]$', blocks[-1][0]) and not blocks[-1][4] and
                       blocks[-1][3] >= 0.85 * body and blocks[-1][2] == small and len(lines) > 1):
            blocks[-1][0] = join_ocr(blocks[-1][0], joined, words)
            blocks[-1][3] = len(lines[-1])
        else:
            blocks.extend([mark, [], False, 0, False] for mark in marked)
            marked.clear()
            blocks.append([joined, [], small, len(lines[-1]),
                           len(lines) == 1 and lone_head(joined) and not any(pattern.search(joined) for pattern in keep)])
        if tail:
            note = ''
            for line in tail:
                note = join_ocr(note, line, words) if note else line
            add_note(note)
    return [[text, notes] for text, notes, *_ in blocks]


GREEK_LOOKALIKE = str.maketrans('αβγδεζηθικλμνξοπρσςτυφχψω', 'abydezn0ikauvzorpcctvdxyw')


def lookalike(word):
    """A Greek or Latin-lettered word as the Latin letters an OCR takes Greek ones for ("ἀγαπάω" and
    "Ayan da" both "ayara…"/"ayanda"; σ, ς and s all "c"), to compare a headword the OCR garbled with real ones."""
    word = unicodedata.normalize('NFD', word.lower())
    word = ''.join(c for c in word if not unicodedata.combining(c))
    return re.sub(r'[^a-z0-9]', '', word.translate(GREEK_LOOKALIKE)).replace('s', 'c')


def greek_key(word):
    """A Greek word without its accents and breathings, in small letters (ξ as ζ, which the OCR takes it for)."""
    word = unicodedata.normalize('NFD', word.lower())
    return ''.join(c for c in word if not unicodedata.combining(c) and '\u0370' <= c <= '\u03ff').replace('ς', 'σ').replace('ξ', 'ζ')


GREEK = r'\u0370-\u03ff\u1f00-\u1fff'
# The capitals the OCR takes for one another (in Greek letters, or as lookalike() has them: "T" may be Γ, "M" is Μ but
# lookalike() has μ as "u", "H" is Η, "n").
FIRSTS = {'α': 'αδλ', 'δ': 'αδλ', 'λ': 'αδλ', 'a': 'adl', 'd': 'adl', 't': 'ty', 'm': 'mu', 'h': 'hn', 'n': 'nv', 'y': 'yv'}


# Letters this OCR reads for one another inside a Greek word (Cremer's ί read as έ: "Δέκη" for δίκη), a half slip.
CONFUSED = {frozenset(pair) for pair in ('ει', 'νυ', 'οσ', 'οω')}


def slips(a, b, most):
    """How many letters one word must have changed, added or lost to be the other (Levenshtein; a change between
    letters the OCR confuses, CONFUSED, half a slip), or `most` + 1 once it's more than `most`."""
    if abs(len(a) - len(b)) > most:
        return most + 1
    previous = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        current = [i] + [0] * len(b)
        for j, y in enumerate(b, 1):
            change = 0 if x == y else 0.5 if frozenset((x, y)) in CONFUSED else 1
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + change)
        if min(current) > most:
            return most + 1
        previous = current
    return previous[-1]


def headwords(blocks, begin, marks, index, end=r'^INDEX OF'):
    """A lexicon's headword as the OCR read it (with a slip: "Δέκη" for δίκη, or in Latin letters: "‘Ayan da" for
    ἀγαπάω) made right from its index of words (`index` matches its first block, among the blocks after `begin`; up
    to the next block `end` matches) and its pages' running heads (`marks`, each naming its page's first and last
    words: "᾿Αγαπάω 10 ᾿Αγαπαὼ"; the last head's two words and the next head's first are about it). A word in Greek
    letters: the index's when it's there; itself when the book has it twice or more (a word, not a slip); else the
    index's or the heads' word it is with the fewest slips (one for a word of up to twelve letters, two for a longer;
    its length within one; slips()), when no other is as near; else its own. A word in Latin letters: the index's
    heads' or the index's word likest it in lookalike() letters (within one letter of its length; a capital the OCR
    takes for another, FIRSTS, allowed; a head's like enough at half its letters, a little ahead, the index's at
    seven tenths), when no other is as like; else its own. Returns a function (word, i) → title."""
    marks = re.compile(marks)
    heads = [(k, m.group(1), m.group(2)) for k, b in enumerate(blocks) if (m := marks.fullmatch(b))]
    at = next((k for k, b in enumerate(blocks) if k > begin and re.search(index, b)), len(blocks))
    to = next((k for k, b in enumerate(blocks) if k > at and re.search(end, b)), len(blocks))
    words = {}
    for b in blocks[at:to]:
        for w in re.findall(rf'(?<![{GREEK}])([{GREEK}]{{3,}})\s?[,.]', b):
            words.setdefault(greek_key(w), w)
    # The book's own Greek: a word found twice or more is a word, not the OCR's slip, even when the index lacks it.
    found = Counter(greek_key(w) for b in blocks[begin:at] if not marks.fullmatch(b) for w in re.findall(f'[{GREEK}]+', b))
    starts = [k for k, *_ in heads]

    def greek(key, around=(), most=None):
        """The index's (or a head's) word for a word in Greek letters (greek_key's), or None."""
        if not key:
            return None
        if key in words:
            return words[key]
        most = min(most or 2, 1 if len(key) <= 12 else 2)
        firsts = FIRSTS.get(key[:1], key[:1])
        scored = {}
        for form, word, ahead in [(k, w, 0) for k, w in words.items()] + [(greek_key(h), h, 1) for h in around]:
            if not form or abs(len(form) - len(key)) > 1:
                continue
            swapped = form[:1] != key[:1] and form[:1] in firsts  # a capital taken for another: half a slip
            n = slips(form[:1] + key[1:] if swapped else key, form, most) + 0.5 * swapped
            if n <= most:
                word = as_indexed(word) if ahead else word
                score = n - 0.1 * ahead  # a head on its page a little nearer
                scored[word] = min(score, scored.get(word, score))
        best = sorted((score, word) for word, score in scored.items())
        return best[0][1] if best and (len(best) == 1 or best[1][0] > best[0][0]) else None

    def as_indexed(head):
        """A running head's word as the index has it (accents and breathings aside, and a capital the OCR took for
        another: "Δειτουργία" for λειτουργία), else as the head has it."""
        form = greek_key(head)
        return next((words[f + form[1:]] for f in form[:1] + FIRSTS.get(form[:1], '') if f + form[1:] in words), head)

    def latin(key, around):
        """A head's or the index's word for a word in Latin letters (lookalike's), or None: a head's (a few words, on
        its page) like enough, a little ahead; the index's only liker."""
        firsts = FIRSTS.get(key[:1], key[:1])

        def like(other):  # a little more when the first letters are the same
            return difflib.SequenceMatcher(None, other[:1] + key[1:], other).ratio() + 0.01 * (other[:1] == key[:1])
        scored = sorted([(like(form) + 0.1, word) for form, word in ((lookalike(h), as_indexed(h)) for h in around)
                         if form[:1] and form[:1] in firsts and abs(len(form) - len(key)) <= 1 and like(form) >= 0.5] +
                        [(like(form), word) for form, word in ((lookalike(w), w) for w in words.values())
                         if form[:1] and form[:1] in firsts and abs(len(form) - len(key)) <= 1 and like(form) >= 0.7],
                        reverse=True)
        scored = [x for k, x in enumerate(scored) if x[1] not in {y[1] for y in scored[:k]}]
        return scored[0][1] if scored and (len(scored) == 1 or scored[1][0] < scored[0][0]) else None

    def title(word, i):
        word = word.strip('"“”‘’\'*«᾿῾ ')
        word = re.sub(r'^[ν\-–]\s|^᾿ς\s', '', word)  # a speck before it
        word = re.sub(rf'^II\s?(?=[{GREEK}])', 'Π', word)
        n = bisect.bisect_left(starts, i)
        around = ([heads[n - 1][1], heads[n - 1][2]] if n else []) + ([heads[n][1]] if n < len(heads) else [])
        around = [h.strip('"“”‘’\'*«᾿῾ ') for h in around if re.search(f'[{GREEK}]', h)]
        if re.fullmatch(rf'4?\s?[{GREEK}᾿῾\s]+', word):  # in Greek letters, maybe in pieces ("Ἐ κλογή", "Ἁρπαγή ἡ")
            pieces = word.split()
            tries = [''.join(pieces)] + ([pieces[0]] if len(pieces) > 1 and len(pieces[-1]) < 3 else [])
            tries = [t for w in tries for t in ([w] if w[0] != '4' else ['Δ' + w[1:].lstrip(), 'Α' + w[1:].lstrip()])]
            if greek_key(tries[0]) not in words and found[greek_key(tries[0])] >= 2:
                return tries[0]
            return next((made for made in (greek(greek_key(t), around) for t in tries) if made), None) or tries[0]
        return latin(lookalike(word), around) or word
    return title


def scan_title(text):
    """A heading the OCR read in capitals as a title, its stray marks trimmed."""
    text = re.sub(r'^[^A-Za-z0-9“"‘\[(]+|[^A-Za-z0-9.?!”"’)\]]+$', '', text).strip()
    return htmlbooks.nice_title(html.escape(text)) if text else text


def read_scan(paths, spec):
    """A book from archive.org's OCR of a public-domain scan (`<id>_djvu.txt`), as `spec` says:
    its text from the block `start` matches (its `nth` match) up to the one `stop` matches; its
    sections where a block matches one of `heads` ([(pattern, depth)]) or, for a volume of several
    works, the next of `sequence` ([(pattern, title)], each a top-level section, in order), a heading that is only a
    number ("SERMON IV.", "CHAPTER II.") taking the next short block as its title; for a lexicon, each
    paragraph that opens with a word `entry` matches (the word its first group) a section of its own; blocks `drop`
    matches left out; and a section still over `most` words parted at its paragraphs' own
    divisions (`part`) or else every `most` words, each part titled by its first sentence.

    A `sequence` entry may give its depth third ((pattern, title, depth)). A note the OCR read under a
    heading or a block left out (a chapter's outline after its title, "§ 1. …") is kept as a paragraph.
    `ocr` reads the OCR with ocr_blocks; `bare_most`, how long a heading's title in capitals under a bare
    number may be (120 otherwise: "CHAPTER SECOND." and "THE PROPER NATURE AND PROVINCE OF TYPOLOGY. —
    1. SCRIPTURAL USE …", the title cut at its first dash and the whole kept as its first paragraph);
    `titles`, [(pattern, replacement)] made on the sections' titles; `clean_parts`, a part never begins
    with a paragraph a page broke, a footnote's or a stray mark (part_every); `headwords`, for a lexicon
    read with `ocr` `marks`, where its index of words begins and ends (two patterns), its entries' words made right
    (headwords)."""
    blocks, notes = [], []
    scan = (lambda text: ocr_blocks(text, spec)) if spec.get('ocr') else scan_blocks
    for path in paths:
        for block, its_notes in scan(Path(path).read_text(encoding='utf-8', errors='replace')):
            blocks.append(block)
            notes.append(its_notes)
    start = re.compile(spec['start'])
    seen, begin = 0, len(blocks)
    for i, block in enumerate(blocks):
        if start.search(block):
            seen += 1
            if seen == spec.get('nth', 1):
                begin = i
                break
    stop = re.compile(spec.get('stop') or htmlbooks.NEVER)
    drop = re.compile(spec.get('drop') or htmlbooks.NEVER)
    heads = [(re.compile(pattern), depth) for pattern, depth in spec.get('heads', [])]
    bare = re.compile(spec.get('bare') or r'(?i)^(?:chapter|chap\.|sermon|lecture|section|discourse|part|book|letter)\s+[IVXLC\d]+\.?$')
    sequence = [(re.compile(pattern), title, *depth) for pattern, title, *depth in spec.get('sequence', [])]
    entry = re.compile(spec['entry']) if spec.get('entry') else None
    lexicon = headwords(blocks, begin, spec['ocr']['marks'], *spec['headwords']) if spec.get('headwords') else None
    heads_run, seen_run, book_run = running_heads(blocks[begin:]) if spec.get('running') else (set(), set(), set())
    if spec.get('book_head'):
        book_run |= {key for key in heads_run if re.search(spec['book_head'], key)}
    cuts = [(re.compile(a), re.compile(b)) for a, b in spec.get('cut', [])]
    cutting, last_head = None, None
    if begin < len(blocks):
        seen_run.add(running_key(blocks[begin]))
    book = htmlbooks.Book()

    def spill(its_notes):  # notes read under a heading or a block left out: kept, as paragraphs (but a stray mark)
        for note in its_notes:
            if len(re.findall(r'[^\W\d_]{3,}', note)) >= 2:
                book.add(f'<p>{html.escape(getattr(note, "raw", note), quote=False)}</p>')

    book.open(0, spec.get('start_title') or scan_title(blocks[begin]) if begin < len(blocks) else 'Title page')
    i = begin + (0 if begin < len(blocks) and spec.get('start_title') and running_key(blocks[begin]) not in heads_run else 1)
    while i < len(blocks):
        block = blocks[i]
        if stop.search(block):
            break
        i += 1
        if cutting is not None:  # inside a stretch left out (a printed contents) until its end
            if not cutting.search(block):
                continue
            cutting = None
        if drop.search(block):
            spill(notes[i - 1])
            continue
        cut = next((end for begin_cut, end in cuts if len(block) < 120 and begin_cut.search(block)), None)
        if cut is not None:
            cutting = cut
            continue
        key = running_key(block)
        if key in heads_run:  # a running head: the first time a chapter's appears, its chapter begins
            if key not in seen_run and key not in book_run:
                book.open(spec.get('running_depth', 0), scan_title(block))
            seen_run.add(key)
            spill(notes[i - 1])
            continue
        ahead = next((j for j, (pattern, *_) in enumerate(sequence[:5]) if len(block) < 200 and pattern.search(block)), None)
        if ahead is not None:  # the next work in the volume (or one of the four after it, if the OCR lost titles)
            _, title, *depth = sequence[ahead]
            del sequence[:ahead + 1]
            book.open(depth[0] if depth else spec.get('sequence_depth', 0), title)
            spill(notes[i - 1])
            continue
        found = entry.match(block) if entry else None
        word = found[1].lstrip('"“‘’\'῾ ') if found else None
        word = lexicon(word, i - 1) if found and lexicon else word
        if found and lexicon and not re.search(f'[{GREEK}]', found[1]):  # read in Latin letters
            latin = [re.sub(r'[^a-z]', '', w.lower()) for w in found[1].split()]
            if len(latin[0]) > 1 and latin[0] in dictionary() or all(w in dictionary() for w in latin) or \
                    re.fullmatch(r'[IVXL]+', found[1].split()[0]) or \
                    found[1][:1] not in '"“‘’*«᾿῾' and not re.search(f'[{GREEK}]', word):
                # an English word, a numeral or (with no mark for a breathing) a name opening a paragraph ("Aristotle,
                # Pol. v. 10, …"), not a headword: the index and the heads have nothing like it
                found = None
        if found:  # a lexicon's word: its own section, titled by the word, the paragraph that opens with it its first
            book.open(spec.get('entry_depth', 1), word)
            marks = ''.join(f'<note>{html.escape(note, quote=False)}</note>' for note in notes[i - 1])
            book.add(f'<p>{html.escape(block, quote=False)}{marks}</p>')
            continue
        depth = next((d for pattern, d in heads if len(block) < 160 and pattern.search(block)), None)
        long_head = None if depth is not None else next(((pattern.match(block), d) for pattern, d in heads
                                                         if spec.get('long_heads') and pattern.match(block)), None)
        if long_head:  # a heading the OCR ran into its first paragraph ("DIRECTION II. That we may …")
            m, depth = long_head
            rest = block[m.end():].strip(' .:—-')
            book.open(depth, f'{scan_title(m[0]).rstrip(".")}. {first_sentence(html.escape(rest))}' if rest else scan_title(m[0]))
            marks = ''.join(f'<note>{html.escape(note, quote=False)}</note>' for note in notes[i - 1])
            if rest:
                book.add(f'<p>{html.escape(rest, quote=False)}{marks}</p>')
            continue
        if depth is not None:
            heard = None if running_key(block) is None and bare.match(scan_title(block)) else \
                re.sub(r'[^A-Z]', '', re.sub(r'\s+\S{1,4}$', '', block.upper()))[:12]
            # The heading again, as its pages' running head (not "CHAPTER II." after "CHAPTER I."); with `every_head`, a
            # scan whose headings begin alike ("THE SECTION.-CHAP. XVI.", "THE SECTION-CHAP. XVII.") opens each.
            if heard and heard == last_head and not spec.get('every_head'):
                spill(notes[i - 1])
                continue
            last_head = heard
            title, its_notes = scan_title(block), notes[i - 1]
            if bare.match(title) and i < len(blocks) and not stop.search(blocks[i]):
                below = blocks[i]
                letters = re.sub(r'[^A-Za-z]', '', below)
                if len(below) < 120:
                    title = htmlbooks.join_titles(title, scan_title(below))
                    its_notes = its_notes + notes[i]
                    i += 1
                elif len(below) < spec.get('bare_most', 0) and sum(c.isupper() for c in letters) >= 0.75 * len(letters):
                    # A long title cut at its first dash, but for the numbered part of a subject that runs over
                    # chapters ("THE PROPER NATURE AND PROVINCE OF TYPOLOGY — 2. THE HISTORICAL CHARACTERS …").
                    pieces = re.split(r'\s*—\s*', below)
                    keep = 1 + next((k for k, piece in enumerate(pieces[1:]) if not re.match(r'\d{1,2}\.\s', piece)), len(pieces) - 1)
                    short = below if keep == len(pieces) else ' — '.join(pieces[:keep]).rstrip(' .,;')
                    title = htmlbooks.join_titles(title, scan_title(short))
                    if short == below:
                        its_notes = its_notes + notes[i]
                        i += 1
            book.open(depth, title)
            spill(its_notes)
            continue
        marks = ''.join(f'<note>{html.escape(note, quote=False)}</note>' for note in notes[i - 1])
        book.add(f'<p>{html.escape(block, quote=False)}{marks}</p>')
    nodes = book.result()
    for pattern, replacement in spec.get('titles', []):
        nodes = [(d, re.sub(pattern, replacement, t), m) for d, t, m in nodes]
    most = spec.get('most', 6000)
    if spec.get('part'):
        nodes = part_long(nodes, spec['part'], most)
    return part_every(nodes, most, clean=spec.get('clean_parts', False))


def running_key(block):
    """A short block in capitals as a running head is compared: its page's number or the OCR's
    reading of it ("SELF-RIGHTEOUSNESS IOT", "IX THE CHARACTER …") and all but its letters left out."""
    if len(block) > 70 or re.search(r'[a-z]', block) or \
            re.match(r'(?:CHAP(?:TER)?|SERMON|LECTURE|DIRECTION|SECTION|DISCOURSE|PART|BOOK|LETTER|HEAD|APPENDIX)\.?\s+\S{1,6}$', block):
        return None  # a numbered heading ("CHAPTER II.", "APPENDIX B."), never a running head
    bare = re.sub(r'^\S{1,4}\s+(?=[A-Z]{2})|\s+\S{1,4}$', '', block) if re.search(r'^\S{1,4}\s|\s\S{1,4}$', block) else block
    key = re.sub(r'[^A-Z]', '', bare)
    return key if len(key) >= 4 else None


def running_heads(blocks):
    """The running heads of a book whose OCR kept them without page numbers (Ryle's: "OLD PATHS."
    on the left, "INSPIRATION." on the right): the short blocks in capitals found three times or
    more; and among them the book's own (the commonest), which never begins a chapter."""
    counts = Counter(key for key in map(running_key, blocks) if key)
    heads = {key for key, n in counts.items() if n >= 3}
    book = {counts.most_common(1)[0][0]} if counts else set()
    return heads, set(), book


def opens_well(paragraph):
    """Whether a paragraph can begin a part and title it: it opens a sentence (not the rest of one a page
    broke, "liar service, in connection with …"), and isn't a footnote's ("1 Compare …"), a running head
    the OCR garbled or a stray mark ("XlfiM")."""
    text = htmlbooks.words(re.sub(r'<note\b.*?</note>', '', paragraph, flags=re.S)).strip()
    letters = re.sub(r'[^A-Za-z]', '', text[:80])
    return bool(re.match(r'[A-Z“"‘(]|(?:[IVXLC]+|\d{1,2})\.\s', text)) and not re.match(r'[\d\-■^•*]{1,3}\s', text) and \
        len(re.findall(r'[A-Za-z]{3,}', text[:120])) >= 4 and sum(c.isupper() for c in letters) < 0.6 * max(len(letters), 1)


def part_every(nodes, most, clean=False):
    """A section still over `most` words parted at paragraphs every `most` words or so, each part
    under it titled by its first sentence; with `clean`, a part begun only at a paragraph that opens
    well (opens_well)."""
    out = []
    for depth, title, markup in nodes:
        paragraphs = re.findall(r'<p\b[^>]*>.*?</p>|<h4\b[^>]*>.*?</h4>', markup, re.S)
        if len(htmlbooks.words(markup).split()) <= most * 1.5 or ''.join(paragraphs) != markup:
            out.append((depth, title, markup))
            continue
        parts, current, count = [], [], 0
        left = len(htmlbooks.words(markup).split())
        for p in paragraphs:
            if count >= most and (not clean or opens_well(p) and left >= most / 4):  # (and not a scrap of a part at the end)
                parts.append(current)
                current, count = [], 0
            current.append(p)
            n = len(htmlbooks.words(p).split())
            count, left = count + n, left - n
        if current:
            parts.append(current)
        out.append((depth, title, ''.join(parts[0])))
        out += [(depth + 1, first_sentence(part[0]), ''.join(part)) for part in parts[1:]]
    return out


# ------------------------------------------------------------------------------- the specs

# Charnock's discourses part at their propositions, main heads and uses.
CHARNOCK_SUBDIVISIONS = r'(?:First|Secondly|Thirdly|Fourthly|Fifthly|Sixthly|Seventhly|Eighthly|Ninthly|Tenthly)[,.]\s'
CHARNOCK_DIVISIONS = r'(?:Prop\.\s+[IVX]+\.|[IVX]{1,4}\.\s+[A-Z“‘]|Use\s+(?:[IVX]+|\d+)\.?\s|V\.\s+The\s+Use)'
# The treatises of Offor's first volume (its <h2>s; Grace Abounding is left out: the library has it).
OFFOR_TREATISES = r'^(?:memoir of john bunyan|a relat[i]?on of the imprisonment|the jerusalem sinner saved|the greatness of the soul|' \
                  r'the work of jesus christ as an advocate|christ a complete saviour|come and welcome to jesus christ|' \
                  r'justification by an imputed righteousness|saved by grace|the strait gate|light for them that sit in darkness|' \
                  r'a treatise of the fear of god|the doctrine$|israel[’\']s hope encouraged|a discourse touching prayer|' \
                  r'the saints[’\'] privilege and profit|the acceptable sacrifice|paul[’\']s departure and crown|' \
                  r'the desire of the righteous granted|grace abounding to the chief of sinners)'
OFFOR_TITLES = {'the doctrine': 'The Doctrine of the Law and Grace Unfolded'}
OFFOR_PARTS = (r'(?:quest\.|the (?:first|second|third|fourth|fifth|last) (?:use|demonstration)|the use\b|use and application|'
               r'doctrine (?:first|second)|advertisement by the editor|the epistle to the reader|to the reader|the author to the reader|'
               r'the application|(?:first|second|third|fourth|fifth)[,.]|of this word|of several sorts|of the grace of fear|'
               r'of the privileges of them|on praying in the spirit|what prayer is|what it is to pray|the conclusion|'
               r'prison meditations|mr\. john bunyan.s dying sayings)')
_offor = {'treatise': None, 'skipping': False}


def offor_depth(title):
    """A treatise's title is a top-level section (its title repeated over its text stays in the
    text); a heading Offor bracketed or one naming a part of the argument ("Quest. I.—What Is It
    to Be Saved?", "The Use of the Doctrine") is a section under it; the title page's lines and
    the editor's signature stay in the text, and so does all of a treatise left out."""
    bare = title.strip().rstrip(';:,.').lower()
    if re.match(OFFOR_TREATISES, bare):
        if bare == _offor['treatise']:
            return None
        _offor['treatise'] = bare
        _offor['skipping'] = bare.startswith('grace abounding')
        return 0
    if _offor['skipping'] or re.match(r'(?:first, to speak|second, to show|third head|fourth head|fifth\. last head|sixth\.|seventh\.)', bare):
        return None  # a treatise's skipped text, or the heads listed in its contents
    if bare == 'the contents of this treatise':
        return 1
    if title.startswith('[') or re.match(OFFOR_PARTS, bare):
        return 1
    return None


def offor_title(title):
    """Offor's titles plain: his brackets gone, the misprinted "Relaton" mended, a numeral in
    capitals ("Quest. Ii." as "Quest. II.")."""
    bare = re.sub(r'[\[\]]', '', title).strip().rstrip(';:,.').strip()
    bare = re.sub(r'\b([IVXivx])([ivx]*)\b(?=\.)', lambda m: (m[1] + m[2]).upper(), bare)
    if re.match(r'(?i)a relat[io]*n of the imprisonment', bare):
        return 'A Relation of the Imprisonment of Mr. John Bunyan'
    bare = re.sub(r'(\. )([a-z])', lambda m: m[1] + m[2].upper(), OFFOR_TITLES.get(bare.lower(), bare))
    return bare[:1].upper() + bare[1:]


AUBIGNE_VOLUMES = {40858: 'Volume 1 (Books I–IV)', 41470: 'Volume 2 (Books V–VIII)', 41253: 'Volume 3 (Books IX–XII)',
                   40971: 'Volume 4 (Books XIII–XVI)', 41484: 'Volume 5: The Reformation in England (Book XVII)'}
WHITEFIELD_VOLUMES = {68976: 'Volume 1: Letters, 1734–1742', 71140: 'Volume 2: Letters, 1742–1753',
                      73012: 'Volume 3: Letters, 1753–1770', 73267: 'Volume 4: Tracts', 77034: 'Volume 5: Sermons',
                      77041: 'Volume 6: Sermons'}
SPECS = {
    # Charnock, The Existence and Attributes of God (Gutenberg #53527).
    'pg53527': {'start': r'^life and character of charnock', 'stop': r'^(?:index\.?|footnotes\.?)$', 'levels': {2: 0},
                'notes': r'fn_\d+', 'skip': r'^contents of vol', 'part': CHARNOCK_DIVISIONS, 'subpart': CHARNOCK_SUBDIVISIONS,
                'prepare': table_notes},
    # Machen, The Origin of Paul's Religion (#43503): "Chapter I" and its title make one.
    'pg43503': {'start': r'^the james sprunt lectures', 'stop': r'^index$', 'levels': {2: 0, 3: 0}, 'notes': r'Footnote_\d+_\d+',
                'skip': r'^table of contents$'},
    # Bunyan, The Heavenly Footman (#13750).
    'pg13750': {'start': r'^the author.s epistle', 'levels': {2: 0, 3: 0}},
    # Offor's Works of Bunyan, volume 1 (#6046): its experimental, doctrinal and practical treatises.
    'pg6046': {'start': r'^memoir of john bunyan', 'notes': r'onote-\d+', 'depth': offor_depth, 'title': offor_title,
               'skip': r'^grace abounding to the chief of sinners', 'prepare': offor_notes},
    # Wesley's Journal in Parker's abridgment (1903), CCEL's text of the Moody Press reprint (1951),
    # without the reprint's unsigned Biographical Sketch, which may be the reprint's own.
    'wesley-journal.xml': {'thml': True, 'leave_out': r'^biographical sketch$'},
    # Whitefield's Works (1771–1772, Gutenberg #68976 …): three volumes of letters, one of tracts,
    # two of sermons.
    **{f'pg{n}': {'start': r'^letters\.?$' if n in (68976, 71140, 73012) else r'^(?:answer to the bishop|contents)',
                  'skip': r'^(?:letters\.?|contents)', 'stop': r'^index to the tracts', 'levels': {2: 0, 3: 0} if n != 73267 else {2: 0, 3: 1},
                  'notes': r'f?n_\d+', 'prepare': whitefield, 'title': whitefield_title, 'volume': volume}
       for n, volume in WHITEFIELD_VOLUMES.items()},
    # d'Aubigné's History of the Reformation in the Sixteenth Century (Gutenberg #40858 …).
    **{f'pg{n}': {'start': r"^(?:by )?j\. h\. merle d", 'stop': r'^(?:footnotes:?|end of the fourth volume.*)$', 'depth': aubigne_depth,
                  'skip': r"^(?:(?:by )?j\. h\. merle d|contents)", 'notes': r'Footnote_\d+(?:_\d+)?',
                  'prepare': (lambda text: aubigne(text, 2500)) if n == 40971 else aubigne, 'volume': volume,
                  'reset': lambda: _aubigne.update(after_book=False)}
       for n, volume in AUBIGNE_VOLUMES.items()},
}


SCANS = {}  # archive.org identifier: spec (filled below)


def lectures(titles):
    """A volume's lectures in order as a `sequence`: each found by words of its title in a short
    block (its heading, or its first running head when the OCR lost the heading), numbered."""
    numerals = 'I II III IV V VI VII VIII IX X XI XII XIII XIV XV'.split()
    return [(rf'(?i){pattern}', title if title.startswith('Appendix') else f'Lecture {numerals[n]}. {title}')
            for n, (pattern, title) in enumerate(titles)]


def read(paths):
    """A book of this lane's from its files (books.read_module sends those whose first file's stem
    is in SPECS): one file read as its spec says, several each a top-level section (the spec's
    `volume` its title)."""
    paths = [Path(p) for p in paths]
    if paths[0].name.endswith('_djvu.txt'):
        spec = SCANS[scan_id(paths[0])]
        if spec.get('volumes'):
            out = []
            for path, (volume, volume_spec) in zip(paths, spec['volumes']):
                out.append((0, volume, ''))
                out += [(d + 1, t, m) for d, t, m in read_scan([path], {**spec, **volume_spec})]
            return out
        return read_scan(paths, spec)
    if len(paths) == 1:
        return read_one(paths[0])
    out = []
    for path in paths:
        spec = SPECS[path.stem]
        out.append((0, spec['volume'], ''))
        out += [(d + 1, t, m) for d, t, m in read_one(path)]
    return out


def scan_id(path):
    return Path(path).name[:-len('_djvu.txt')]


def reads(path):
    """Whether this module reads the book whose first file is `path` (books.read_module asks)."""
    path = Path(path)
    return path.stem in SPECS or path.name.endswith('_djvu.txt') and scan_id(path) in SCANS


def read_one(path):
    spec = SPECS[path.stem]
    _offor.update(treatise=None, skipping=False)
    if spec.get('reset'):
        spec['reset']()
    if spec.get('thml'):  # CCEL's ThML, read as books.py reads CCEL's classics
        from server import books
        nodes = books.tidy_classic(books.read_thml(path))
    elif spec.get('prepare'):
        with tempfile.TemporaryDirectory() as temp:
            prepared = Path(temp) / path.name
            prepared.write_text(spec['prepare'](htmlbooks.decoded(path.read_bytes())), encoding='utf-8')
            nodes = htmlbooks.read_html_book(prepared, spec)
    else:
        nodes = htmlbooks.read_html_book(path, spec)
    if spec.get('leave_out'):
        nodes = [(d, t, m) for d, t, m in nodes if not re.search(spec['leave_out'], t, re.I)]
    if spec.get('title'):
        nodes = [(d, spec['title'](t), m) for d, t, m in nodes]
    if spec.get('part'):
        nodes = part_long(nodes, spec['part'], spec.get('most', 6000))
    if spec.get('subpart'):  # a part still too long, parted again at its own heads ("Secondly, …")
        nodes = part_long(nodes, spec['subpart'], spec.get('most', 6000))
    return nodes


# ------------------------------------------------------------------------------- the scans' specs

ORDINALS = r'(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|eleventh|twelfth)'
CHAPTER = (r'^(?:CHAP(?:TER|\.)|Chap(?:ter|\.))\s+[IVXLCTl\d]{1,6}\.?$', 1)
SCANS.update({
    # Grosart's edition of Brooks (Nichol, 1866–1867), volumes 1 and 2.
    'completeworksoft01broouoft': {'volumes': [
        ('Volume 1', {'start': r'^PREFACE\.$', 'start_title': 'Preface (Grosart)', 'sequence': [
            (r'^MEMOIR OF THOMAS BROOKS\.$', 'Memoir of Thomas Brooks (Grosart)'),
            (r'^PRECIOUS REMEDIES\.$', 'Precious Remedies Against Satan’s Devices'),
            (r'^APPLES OF GOLD\.$', 'Apples of Gold for Young Men and Women'),
            (r'^THE MUTE CHRISTIAN\.$', 'The Mute Christian Under the Smarting Rod'),
            (r'^A STRING OF PEARLS\.$', 'A String of Pearls')],
         'heads': [(rf'^(?:The|His) {ORDINALS}\b.{{0,12}}device', 1), (rf'^[IV]{{1,3}}\. The {ORDINALS} thing to be shewed', 1),
                   (r'^Obj\. \d{1,2}\. ', 1)]}),
        ('Volume 2', {'start': r'^AN ARK FO', 'start_title': 'An Ark for All God’s Noahs', 'sequence': [
            (r'^THE PRIVY [EK]EY OF HEAVEN\.$', 'The Privy Key of Heaven (The Secret Key to Heaven)'),
            (r'^HEAVEN ON EARTH\.$', 'Heaven on Earth: A Treatise on Christian Assurance')],
         'heads': [CHAPTER]})]},
})
SCANS.update({
    # Boston, Human Nature in its Fourfold State (Presbyterian Board, n.d.).
    'humannatureinits00bostuoft': {'start': r'^HUMAN NATURE$', 'start_title': 'State I. The State of Innocence',
                                   'heads': [(r'^(?:THE )?STATE OF (?:NATURE|GRACE)|^(?:THE )?ETERNAL STATE', 0), (r'^HEAD [IVX]{1,4}\.?$', 1)],
                                   'bare': r'(?i)^head\s+[IVX]+\.?$'},
    # Flavel, The Mystery of Providence (as Divine Conduct, Presbyterian Board, n.d.).
    'divineconductorm00flavuoft': {'start': r'^THE MYSTERY OF PROVIDENCE\.$', 'start_title': 'The Mystery of Providence',
                                   'stop': r'^THE E[TN]{2}D\.$',
                                   'heads': [(r'^THE (?:FIRST|SECOND) GENERAL HEAD|^EXHORTATION TO (?:PARENTS|CHILDREN)|^POST[SC][CR]?[EI]?[IR]?PT|'
                                              r'^EXTRACTS FROM THE LAST CHAPTER|^REASONS WHY CHRISTIANS|^CHRISTIAN RESIGNATION|^ENCOURAGEMENTS TO TRUST', 0)]},
    # Marshall, The Gospel Mystery of Sanctification (New York: Carter, 1859).
    'gospelmysteryofs02mars': {'start': r'^PREFACE,$', 'start_title': 'Preface', 'cut': [(r'^CONTENTS\.$', r'^PREFACE,$')],
                               'long_heads': True, 'drop': r'^EXPLICATION\.$',
                               'heads': [(r'(?i)^DIRECTION"? [IVXL]{1,5}\b\.?', 0), (r'^(?:RECOMMENDATORY PREFACE|A RECOMMENDATION|TO THE BOOKSELLER|'
                                                                            r'RECOMMENDATION IN THERON|A SERMON ON JUSTIFICATION)', 0)]},
    # Alleine, An Alarm to the Unconverted (Glasgow: Chalmers and Collins, 1824), with Thomson's essay.
    'alarmtounconvert00alle': {'start': r'^INTRODUCTORY ESSAY\.$', 'start_title': 'Introductory Essay (Andrew Thomson)',
                               'cut': [(r'^CONTENTS\.$', r'^TO THE$')],
                               'heads': [(r'^UNCONVERTED READER\.$', 0), (r'^INTRODUCTION\.$', 0), (r'^CHAP(?:TER|\.) [IVX]{1,4}\.', 0),
                                         (r'^(?:ADVICE\.|COUNSEL FOR PERSONAL AND FAMILY GODLINESS\.|CASES OF CONSCIENCE\.)$', 0)]},
    # Ryle, Old Paths (London: Hunt, 1878).
    'oldpathsbeingpla00ryle': {'start': r'^PREFACE\.$', 'start_title': 'Preface', 'running': True, 'book_head': r'^(?:OLD)?PATHS$',
                               'cut': [(r'^CONTENTS\.$', r'^OLD PATHS\.$')]},
    # Ryle, The Christian Leaders of England in the Eighteenth Century (Thynne, 4th ed., 1868).
    'christianleaders00ryleuoft': {'start': r'^The Religious and Moral Condition of Eng', 'start_title':
                                   'I. The Religious and Moral Condition of England at the Beginning of the Eighteenth Century',
                                   'heads': [(r'^IN THE MIDDLE OF THE EIGHTEENTH CENTURY\.$', 0),
                                             (r'^(?:REV\. )?(?:GEORGE WHITEFIELD|JOHN WESLEY|WILLIAM GRIMSHAW|WILLIAM ROMAINE|DANIEL ROWLANDS?|'
                                              r'JOHN BERRIDGE|HENRY VENN|SAMUEL WALKER|JAMES HERVEY|AUGUSTUS TOPLADY|JOHN FLETCHER)\.?$', 0)]},
    # Ryle, Light from Old Times (Thynne, 1902).
    'lightfromoldtime00ryleuoft': {'start': r'^INTRODUCTION\.$', 'start_title': 'Introduction for Our Own Days',
                                   'cut': [(r'^CONTENTS\.$', r'^JOHN WYCLIF\.$')],
                                   'heads': [(r'^(?:JOHN WYCL|ARCHBISHOP C|JOHN ROGERS|JOHN HOOPER|ROWLAND TAYLOR|HUGH LATIMER|JOHN B[RK]ADFO|'
                                              r'NICHOLAS RIDLEY|SAMUEL WARD\.|WILLIAM GURNALL|RICHARD BAXTER|JAMES II\. AND|WHY WERE OUR REFORMERS|'
                                              r'THE FALLACY|BAXTER AND HIS TIMES)', 0)]},
    # Ryle, The Christian Race and Other Sermons (Hodder, 1900).
    'thechristianrace00ryleuoft': {'start': r'^A BAD HEART$', 'nth': 2, 'start_title': 'I. A Bad Heart',
                                   'sequence': [(rf'^(?:[IVXL]{{1,5}}\s+)?{pattern}', title) for pattern, title in [
                                       (r'REGENERA ?TION', 'II. Regeneration (1)'), (r'REGENERA ?TION', 'III. Regeneration (2)'),
                                       (r'REGENERA ?TION', 'IV. Regeneration (3)'), ('SAVING FAITH', 'V. Saving Faith'),
                                       (r"CHRIST'S INVITATION|COME UNTO ME", 'VI. Christ’s Invitation'),
                                       ('THE LORD OUR RIGHTEOUSNESS', 'VII. The Lord Our Righteousness'),
                                       (r'SELF-RIGHTEO ?USNESS\.?$', 'VIII. Self-Righteousness'),
                                       ('THE CHARACTER OF THE TRUE CHRISTIAN$', 'IX. The Character of the True Christian'),
                                       ('THE PRIVILEGES OF THE TRUE CHRISTIAN$', 'X. The Privileges of the True Christian'),
                                       ('THE GRACE OF GOD IN VAIN$', 'XI. The Grace of God in Vain'), ('THE CHRISTIAN RACE$', 'XII. The Christian Race'),
                                       ('"?WHAT THINK YE OF CHRIST', 'XIII. What Think Ye of Christ?'), ('THE UNCHANGING CHRIST$', 'XIV. The Unchanging Christ'),
                                       ('THE SECOND ADVENT', 'XV. The Second Advent (the Ten Virgins)'),
                                       ('THE COMPASSION OF JESUS$', 'XVI. The Compassion of Jesus'), ('PROFIT AND LOSS$', 'XVII. Profit and Loss'),
                                       ('ENOCH WALKING WITH GOD$', 'XVIII. Enoch Walking with God'), ('DANIEL FOUND FAITHFUL', 'XIX. Daniel Found Faithful'),
                                       (r"A PILLAR IN GOD'?S TEMPLE", 'XX. A Pillar in God’s Temple'), ('THE BLOOD OF THE LAMB$', 'XXI. The Blood of the Lamb'),
                                       (r'HE ?A ?VEN$', 'XXIII. Heaven'), ('READY TO BE OFFERED', 'XXIV. Ready to Be Offered')]]},
    # Spurgeon, Lectures to My Students: the first series (Passmore and Alabaster, 1875), the second
    # (Carter, 1889) and the third, The Art of Illustration (1905).
    'lecturestomystu00spuruoft': {'volumes': [
        ('First Series', {'start': r'^INTRODUCTION AND APOLOGY\.$', 'sequence': lectures([
            (r"SELF.? ?WATCH", "The Minister’s Self-Watch"), (r"CALL TO THE MINISTRY", "The Call to the Ministry"),
            (r"PRIVATE PRAYER", "The Preacher’s Private Prayer"), (r"PUBLIC PRAYER", "Our Public Prayer"),
            (r"SERMONS.{0,4}THEIR MATTER", "Sermons—Their Matter"), (r"CHOICE OF A TEXT", "On the Choice of a Text"),
            (r"SPIRITUALI[SZ]ING", "On Spiritualizing"), (r"ON THE VOICE", "On the Voice"), (r"^ATTENTION", "Attention!"),
            (r"IMPROMPTU SPEECH", "The Faculty of Impromptu Speech"), (r"FAINTING FITS", "The Minister’s Fainting Fits"),
            (r"ORDINARY CONVERSATION", "The Minister’s Ordinary Conversation"), (r"SLENDER APPARATUS", "To Workers with Slender Apparatus")])}),
        ('Second Series', {'start': r'^INT[RB]ODUCTION\.$', 'start_title': 'Introduction', 'cut': [(r'^CONTENTS\.$', r'^LECTURE 1\.$')],
                           'sequence': lectures([
            (r"HOLY SPIRIT IN CONNE", "The Holy Spirit in Connection with Our Ministry"),
            (r"MINISTERIAL PROGRESS", "The Necessity of Ministerial Progress"), (r"DECISION FOR THE TRUTH", "The Need of Decision for the Truth"),
            (r"SKETCH OF ITS HISTORY", "Open-Air Preaching—A Sketch of Its History"), (r"REMARKS THEREON", "Open-Air Preaching—Remarks Thereon"),
            (r"POSTURE, ACTION", "Posture, Action, Gesture, etc."), (r"POSTURE, ACTION", "Posture, Action, Gesture, etc. (II)"),
            (r"EARNESTNESS", "Earnestness: Its Marring and Maintenance"), (r"BLIND EYE", "The Blind Eye and the Deaf Ear"),
            (r"CONVERSION AS OUR AIM", "On Conversion as Our Aim")])}),
        ('Third Series: The Art of Illustration', {'start': r'^INTRODUCTORY NOTES\.$', 'cut': [(r'^CONTENTS\.$', r'^LKCTUKI')],
                                                   'stop': r'^GENERAL INDEX', 'sequence': lectures([
            (r"ILLUSTRATIONS IN PREACHING", "Illustrations in Preaching"), (r"ANECDOTES FROM THE PULPIT", "Anecdotes from the Pulpit"),
            (r"USES OF ANECDOTES", "The Uses of Anecdotes and Illustrations"), (r"WHERE CAN WE FIND", "Where Can We Find Anecdotes and Illustrations?"),
            (r"CYCLOP", "Cyclopaedias of Anecdotes and Illustrations"), (r"FABLES, EMBLEMS", "Books of Fables, Emblems, and Parables"),
            (r"SCIENCES AS SOURCES", "The Sciences as Sources of Illustration"), (r"^A[PI][PT][EK][NM][DU]IX A", "Appendix A"),
            (r"^[A1][PI][PK][EV][NV]?D[IU]X? [BH]", "Appendix B")])})]},
    # Spurgeon, The Soul-Winner (Revell, 1895).
    'soulwinnerorhowt00spur': {'start': r'^PREFATORY NOTE\.$', 'sequence': [(rf'(?i)^{pattern}', title) for pattern, title in [
        (r'WHAT IS IT TO WIN A SOUL', 'What Is It to Win a Soul?'), (r'QUALIFICATIONS FOR SOUL.?WINNING.{0,3}GODWARD',
         'Qualifications for Soul-Winning—Godward'), (r'QUALIFICATIONS FOR SOUL.?WINNING.{0,3}MANWARD', 'Qualifications for Soul-Winning—Manward'),
        (r'SERMONS LIKELY TO WIN SOULS', 'Sermons Likely to Win Souls'), (r'OBSTACLES TO SOUL', 'Obstacles to Soul-Winning'),
        (r'HOW TO INDUCE OUR PEOPLE', 'How to Induce Our People to Win Souls'), (r'HOW TO RAISE THE DEAD', 'How to Raise the Dead'),
        (r'HOW TO WIN SOULS FOR CHRIST', 'How to Win Souls for Christ'), (r'THE COST OF BEING A SOUL', 'The Cost of Being a Soul-Winner'),
        (r"THE SOUL.?WINNER'?S REWARD", 'The Soul-Winner’s Reward'), (r"THE SOUL.?WINNER'?S LIFE AND WORK", 'The Soul-Winner’s Life and Work'),
        (r'SOUL.?WINNING EXPLAINED', 'Soul-Winning Explained'), (r'SOUL.?SAVING OUR ONE BUSINESS', 'Soul-Saving Our One Business'),
        (r'INSTRUCTION IN [I1]?SOUL', 'Instruction in Soul-Winning'), (r'ENCOURAGEMENT TO SOUL', 'Encouragement to Soul-Winners')]]},
    # Spurgeon, John Ploughman's Talk (Altemus, 1896; Google's scan).
    'johnploughmanst00spurgoog': {'start': r'^PREFACE\.$', 'cut': [(r'^CONTENTS\.$', r"^JOHN PLOUGHMAN'S TAL")],
                                  'heads': [(r"^(?:TO THE IDLE|ON [A-Z’'S ]{4,40}|THOUGHTS ABOUT THOUGHT|FAULTS|THINGS NOT WORTH TRYING|DEBT|HOME|"
                                             r"MEN WHO ARE DOWN|HOPE|SPENDING|A GOOD WORD FOR WIVES|MEN WITH TWO FACES|HINTS AS TO THRIVING|TALL TALK|"
                                             r"THINGS I WOULD NOT CHOOSE|TRY|MONUMENTS|VERY IGNORANT PEOPLE)\.?$", 0)],
                                  'drop': r'(?i)^(?:y |d )?(?:by )?google|^\(\d+\)$'},
    # Winslow, Personal Declension and Revival of Religion in the Soul (Shaw, 1845).
    'personaldeclensi00wins': {'start': r'^PREFACE\.?$', 'cut': [(r'^CHAPTER I\. Page$', r'^CHAPTER I\.$')], 'drop': r'^CHAPTER [IVXL]{1,5}\.?$',
                               'sequence': [(rf'(?i)^{pattern}', title) for pattern, title in [
        ('INCIPIENT DECLENSION', 'Chapter I. Incipient Declension'), ('DECLENSION IN LOVE', 'Chapter II. Declension in Love'),
        ('DECLENSION IN FAITH', 'Chapter III. Declension in Faith'), ('DECLENSION IN PRAYER', 'Chapter IV. Declension in Prayer'),
        ('DECLENSION IN CONNEXION', 'Chapter V. Declension in Connexion with Doctrinal Error'),
        ('ON GRIEVING THE SPIRIT', 'Chapter VI. On Grieving the Spirit'), ('THE FRUITLESS AND THE FRUITFUL',
         'Chapter VII. The Fruitless and the Fruitful Professor'), ('THE LORD,? THE RESTORER', 'Chapter VIII. The Lord, the Restorer of His People'),
        ('THE LORD,? THE KEEPER', 'Chapter IX. The Lord, the Keeper of His People')]]},
    # Edwards, Charity and Its Fruits (Nisbet, 1852), Tryon Edwards's edition.
    'charityitsfruits00edwa': {'start': r'^INTRODUCTION\.$', 'start_title': 'Introduction (Tryon Edwards)', 'running': True,
                               'book_head': r'^(?:CHARITY|ITSFRUITS)$', 'cut': [(r'^CONTENTS\.$', r'^LECTURE I\.$')],
                               'drop': r'^\.? ?LECTU[RE]{2} [IVXL1]{1,5} ?\.?$', 'sequence_depth': 0,
                               'sequence': [(rf'(?i)^{pattern}', f'Lecture {n}. {title}') for n, (pattern, title) in zip(
        'I II III IV V VI VII VIII IX X XI XII XIII XIV XV XVI'.split(), [
        ('CHARITY,? OR LOVE,? THE SUM', 'Charity, or Love, the Sum of All Virtue'),
        ('CHARITY,? OR LOVE,? MORE EXCELLENT', 'Charity More Excellent Than the Extraordinary Gifts of the Spirit'),
        ('ALL THAT CAN BE DONE', 'All That Can Be Done or Suffered Is in Vain Without Charity'),
        ('CHARITY DISPOSES US MEEKLY', 'Charity Disposes Us Meekly to Bear the Injuries Received from Others'),
        ('CHARITY DISPOSES US TO DO', 'Charity Disposes Us to Do Good'),
        ('THE SPIRIT OF CHARITY THE OPPOSITE OF AN ENVIOUS', 'The Spirit of Charity the Opposite of an Envious Spirit'),
        ('THE SPIRIT OF CHARITY AN HUMBLE', 'The Spirit of Charity an Humble Spirit'),
        ('THE SPIRIT OF CHARITY THE OPPOSITE OF A SELFISH', 'The Spirit of Charity the Opposite of a Selfish Spirit'),
        ('THE SPIRIT OF CHARITY THE OPPOSITE OF AN A', 'The Spirit of Charity the Opposite of an Angry or Wrathful Spirit'),
        ('THE SPIRIT OF CHARITY THE OPPOSITE OF A CENSORIOUS', 'The Spirit of Charity the Opposite of a Censorious Spirit'),
        ('ALL TRUE GRACE IN THE HEART', 'All True Grace in the Heart Tends to Holy Practice in the Life'),
        ('CHARITY WILLING TO UNDERGO', 'Charity Willing to Undergo All Sufferings in the Way of Duty'),
        ('A[LI][LI] THE CHRISTIAN GRACES CONNECTED|ALL THE GRACES OF CHRISTIANITY', 'All the Graces of Christianity Connected'),
        ('CHARITY,? OR LOVE,? NEVER', 'Charity Never Faileth'),
        ('THE HOLY SPIRIT FOR EVER', 'The Holy Spirit For Ever to Be Communicated to the Saints in the Grace of Charity'),
        ('HEAVEN,? A WORLD OF', 'Heaven, a World of Charity or Love')])]},
    # Matthew Henry, The Communicant's Companion (Presbyterian Board, 1843), with John Brown's essay.
    'communicantscom00henr': {'start': r'^INTRODUCTORY ESSAY\.$', 'start_title': 'Introductory Essay (John Brown)',
                              'heads': [(r'^(?:TO THE READER|CHAPTER [IVX]{1,4}\.?)', 0)], 'bare': r'(?i)^chapter\s+[IVX]+\.?$'},
    # Matthew Henry, Daily Communion with God and other tracts (Nelson, 1847).
    'dailycommunionwi00henruoft': {'start': r'^DAILY COMMUNION WITH GOD;$', 'start_title': 'Directions for Daily Communion with God',
                                   'running': True, 'book_head': r'^MATTHEWHENRY$'},
    # Warfield, The Plan of Salvation (1915), Counterfeit Miracles (1918), Faith and Life (1916),
    # Revelation and Inspiration (1927).
    'planofsalvation00warf': {'start': r'^THE DIFFERING CONCEPTIONS$', 'running': True, 'book_head': r'^PLANOFSALVATION$',
                              'drop': r'^\[\d+\]$'},
    'counterfeitmirac00warf': {'start': r'^THE CESSATION OF THE CHARISMATA$', 'running': True},
    'faithandlife00warfuoft': {'start': r'^THE CAUSE OF GOD$', 'running': True, 'book_head': r'^FAITHAND',
                               'heads': [(r'^[A-Z][A-Z’\'—-]+(?: [A-Z’\'—-]+){0,8}$', 0)]},
    'revelationinspir00warf': {'start': r'^PREFATORY NOTE$', 'running': True,
                               'heads': [(r'^[IVX]{1,4}\.? [A-Z][A-Z ,’\'—-]{6,70}$', 0)]},
    # Machen, What Is Faith? (Hodder, 1925) and The Virgin Birth of Christ (Harper, 1930).
    'whatisfaith0000mach': {'start': r'^PREFACE$', 'cut': [(r'^CONTENTS$', r'^CHAPTER I ')], 'heads': [(r'^CHAPTER [IVX]{1,4} [A-Z]', 0)],
                            'stop': r'^INDEX$'},
    'virginbirthofchr00mach_0': {'start': r'^Chapter I THE VIRGIN BIRTH', 'heads': [(r'^Chapter [IVX]{1,5} [A-Z]', 0)], 'stop': r'^INDEX$'},
    # Horatius Bonar, Family Sermons (Carter, 1863).
    'familysermons00bona': {'start': r'^PREFACE\.$', 'running': True, 'cut': [(r'^CONTENTS\.$', r'^I\.$|^SERMON')]},
})
SCANS.update({
    # Goodwin's Works (Nichol, 1861–1863): volume 3 (the Revelation, Certain Select Cases Resolved, The
    # Vanity of Thoughts) and volume 5 (Christ the Mediator and two more).
    'goodwinsworks03gooduoft': {'volumes': [
        ('Volume 3', {'start': r'^A PREFACE TO THE READER\.$', 'start_title': 'An Exposition of the Revelation', 'sequence': [
            (r'^A CHILD OF LIGHT WALKING IN DA\w+;$', 'A Child of Light Walking in Darkness'),
            (r'^THE \w{6} OF P\w{6}: A TREATISE', 'The Return of Prayers'),
            (r"^THE T\w{3}L OF A CHRISTIAN'S GROWTH$", 'The Trial of a Christian’s Growth'),
            (r'^THE VANITY OF THOUGHTS DISCOVERED;$', 'The Vanity of Thoughts Discovered')],
            'heads': [(r'^(?:PART [IVX]+\. )?CHAP(?:TER|\.) [IVXL]{1,5}\.?$', 1)]}),
        ('Volume 5', {'start': r'^OF CHRIST THE MEDIATOR\.$', 'nth': 2, 'start_title': 'Of Christ the Mediator', 'sequence': [
            (r'^(?:THE )?SUPE\wEMINENCE OF C\wRIST ABOVE MOSES\.?$', 'The Supereminence of Christ Above Moses'),
            (r'^\w?ECONCILIATION BY THE BLOOD OF C', 'Reconciliation by the Blood of Christ')],
            'heads': [(r'^BOOK [IVX]+\.$', 1), (r'^CHAP(?:TER|\.) [IVXL]{1,5}\.?,?$', 2)]})]},
})
SCANS.update({
    # Bonar's Memoir and Remains of M'Cheyne (Oliphant, 1894): the Remains only, from the Letters on
    # (the Memoir comes in with Gutenberg's #15251 in lane content-lives).
    'memoirsandremai00bonagoog': {'start': r'^LETTERS$', 'start_title': 'Letters', 'drop': r'^LETTERS\.$',
                                  'heads': [(r'^(?:SE[RK]MONS AND OTHER REMAINS|SPECIMENS O[PF] HIS SKETCHES|PIECES ALREADY PUBLISHED|'
                                             r'SONGS O[PF] ZION|CONCLUDING MEMORIALS)', 0),
                                            (r"^(?:TO (?:THE |A |AN |ONE |HIS |REV|MR|MRS|MISS|WM|J\. |M\. |A\. |[A-Z]\. ?[A-Z]\.)|"
                                             r"[A-Z]+ PASTO[RK]AL LETTER|PASTORAL LETTERS TO|SERMON [IVXLY]{1,6}\.?$|CHARGE TO THE|ADDRESS|"
                                             r"SOME NOTES ON THE TYPES|THE ACTIONS O[PF] THE COMMUNICANT|THE ACCEPTABLE YEAR|REASONS WHY CHILDREN|"
                                             r"SERIOUS QUESTIONS)", 1)],
                                  'bare': r'(?i)^sermon\s+[IVXLY]+\.?$'},
})
# ---- lane content-free-classics (2026-12-07): reference and theology from archive.org's scans.
ORDINAL_WORDS = r'(?:FIRST|SECOND|THIRD|FOURTH|FIFTH|SIXTH|SEVENTH|EIGHTH|NINTH|TENTH)'
# A footnote's mark in these scans: its number ("1 The following critique …", not "1 Cor. ii. 5") or a sign.
SCAN_FOOTNOTE = (r'^(?:\d{1,2}\s+(?!(?:Cor|Kings?|Kin|Ki|Sam|Chron|Thess|Tim|Pet|John|Jn|Esd|Macc)\b)(?=\S)|[*†‡^•■»-]+\s*(?=\S)|[il]\s(?=[A-Z])|'
                 r'[\'’‘]\s?(?=[-^A-Z]))')
# Fairbairn's footnotes and appendices are set in smaller type, their lines 70–78 letters to the text's 57–67.
TYPOLOGY = {'heads': [(rf'^BOOK {ORDINAL_WORDS}[.,]?$', 0), (r'^PRELIMINARY REMARKS\.?$', 1),
                      (r'^APPENDIX [A-E]\.?(?:\s?—\s?P\.\s?\d{1,3}\.?)?$', 0),  # an appendix under its volume, not the book before
                      (rf'^CHAPTER {ORDINAL_WORDS}\.?$', 1), (rf'^SECTION (?:{ORDINAL_WORDS}|[IVX]{{1,4}})\.?$', 2),
                      (r"^[IVX]{1,4}\. ?— ?(?:[A-Z][A-Za-z’']*[ ,.;—]*){2,}$", 1)],  # Appendix A's parts ("II. — PROPHECIES …")
            'bare': r'(?i)^(?:book|chapter|section|appendix)\s+(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|'
                    r'[IVX]{1,4}|[A-E])\.?(?:\s?—?\s?P\.\s?\d{1,3})?$',
            'bare_most': 420, 'clean_parts': True,
            'ocr': {'note_width': 69, 'footnote': SCAN_FOOTNOTE, 'words': True, 'keep': [r'^[IVX]{1,4}\. ?— ?[A-Z]']},
            # A heading's page in the text ("ON SACRIFICIAL WORSHIP.— P. 299."), and the OCR's slips in the titles.
            'titles': [(r'\.?\s?(?:—\s?)?\bP\.\s?\d{1,3}\.?(?=$|:\s)', ''), (r'^(Appendix [A-E]): ', r'\1. '), (r'\.\s—\s', '. '),
                       (r'\bPkoper\b', 'Proper'), (r'\bAbeaham\b', 'Abraham'),
                       (r'\bSheav-Bread\b', 'Shew-Bread'), (r'\bRefepvred\b', 'Referred'), (r'\bREFEPvRED\b', 'Referred')]}
# The book's title as a running head whose page number the OCR lost ("THE TYPOLOGY OF SCEIPTURE.").
TYPOLOGY_HEAD = r'^(?:\S{1,3} )?THE \^?TYPOLOGY OF SC[A-Z ]{4,9}[.,]{0,2}$'
# Girdlestone's chapters by their titles, since the OCR lost half the "CHAPTER V." lines above them.
GIRDLESTONE_CHAPTERS = [
    (r'^ON.? THE STUDY AND THE TRANSLATION', 'On the Study and the Translation of the Scriptures'), (r'^THE NAMES O[FP] GOD', 'The Names of God'),
    (r'^THE NAMES O[FP] MAN', 'The Names of Man'), (r'^THE SOUL AND THE SPIRIT', 'The Soul and the Spirit'),
    (r'^HEA[RE]T, .?WILL', 'Heart, Will, Conscience, Wisdom, Understanding'), (r'^SIN, WICKEDNESS', 'Sin, Wickedness, Trespass, and Guilt'),
    (r'^[ER]E?PENTANCE, CONVERSION', 'Repentance, Conversion, and Amendment'), (r'^PERFECTION AND PEACE', 'Perfection and Peace'),
    (r'^UP\S{0,3}GHTNESS, FAITH', 'Uprightness, Faith, and Hope'), (r'^GRACE, PIT', 'Grace, Pity, Love, and Mercy'),
    (r'^[ER]E?DEMPTION AND SALVATION', 'Redemption and Salvation'), (r'^ATONEMENT, F', 'Atonement, Forgiveness, and Acceptance'),
    (r'^CLEANSING, WASHING', 'Cleansing, Washing, Sprinkling, and Baptism'), (r'^J\S{0,3}STIFICATIO', 'Justification, Innocence, and Imputation'),
    (r'^SANCTI.ICATION', 'Sanctification, Holiness, Consecration, Anointing'), (r'^OFF\S{2,4}NGS, SAC', 'Offerings, Sacrifices, and Altar'),
    (r'^WO[RB]D, LAW', 'Word, Law, Commandment, Charge, Covenant'), (r'^\W?WORSHIP, PRA|^CHAPTE\S XVI(?:II|U)\.$', 'Worship, Pray, Praise, Preach, Teach'),
    (r'^TEMPLE, TAB', 'Temple, Tabernacle, Congregation, Church'), (r'^PROPHET, P', 'Prophet, Priest, Elder, Minister'),
    (r'^KING, JUDGE', 'King, Judge, Condemn, Punish, Revenge'), (r'^HEATHEN, NATION', 'Heathen, Nation, People, Tribe, Family'),
    (r'^LAND, EARTH', 'Land, Earth, World'), (r'^HEAVEN, HOST', 'Heaven, Host of Heaven, Firmament'), (r'^DESTROY, PERISH', 'Destroy, Perish'),
    (r'^THE G.AVE, HELL', 'The Grave, Hell, Death'), (r'^SATAN, TEMPT', 'Satan, Tempter, Serpent'),
    (r'^WITCH, DIVINER', 'Witch, Diviner, Familiar Spirit, Magician'), (r'^IDOL, TE', 'Idol, Teraphim, Grove, High Place'),
    (r'^ETERNAL, EVERLASTING', 'Eternal, Everlasting, the Age to Come')]
GREEK_CAPITALS = (r'\u0391-\u03a9\u1f08-\u1f0f\u1f18-\u1f1d\u1f28-\u1f2f\u1f38-\u1f3f\u1f48-\u1f4d\u1f59-\u1f5f\u1f68-\u1f6f'
                  r'\u1fb8-\u1fbc\u1fc8-\u1fcc\u1fd8-\u1fdb\u1fe8-\u1fec\u1ff8-\u1ffc')  # a capital, with or without its breathing
ROMAN_30 = 'I II III IV V VI VII VIII IX X XI XII XIII XIV XV XVI XVII XVIII XIX XX XXI XXII XXIII XXIV XXV XXVI XXVII XXVIII XXIX XXX'.split()
# Hengstenberg's Christology, volumes 3 and 4 (Clark, 1861–1865): each prophet's part, its passages and the dissertations,
# found by their headings in the order of each volume's contents and titled from it (the OCR garbles many: "PKELIMIMKY
# EEMAEKS.", "CHAPTEE XL", "iTIIK SIsOTlON.-ClIAP. XXXIY."): (pattern, title, depth).
HENG_CHAP = r'C\S{1,3}P\S{0,3}'  # "CHAP.", "CHAPTEE", "ClIAP."
HENGSTENBERG_3 = [
    (r'^P\S{4,10} [ER]\S{1,3}A\S{1,2}KS\.$', 'Preliminary Remarks', 1),
    (rf'^THE SECTION\S{{0,3}}\s?{HENG_CHAP} XI\. 14', 'Ezekiel 11:14–21', 1),
    (rf'{HENG_CHAP} XVI\. 5', 'Ezekiel 16:53–63', 1),
    (rf'{HENG_CHAP} XVII\. 22', 'Ezekiel 17:22–24', 1),
    (rf'^{HENG_CHAP} XXI\. 25', 'Ezekiel 21:25–27', 1),
    (rf'S\S{{1,6}}ON\S{{0,3}}\s?{HENG_CHAP} XXXI[YV]\.', 'Ezekiel 34:23–31', 1),
    (rf'{HENG_CHAP} XXXVI\. 22', 'Ezekiel 36:22–32', 1),
    (rf'{HENG_CHAP} XXXVII\. 22', 'Ezekiel 37:22–28', 1),
    (r'^THE NEW TEMPLE\.', 'The New Temple (Ezekiel 40–48)', 1),
    (rf'{HENG_CHAP} XLVII\. 1', 'Ezekiel 47:1–12', 1),
    (r'^DANIEL\.$', 'Daniel', 0),
    (rf'^{HENG_CHAP} VII\. 13', 'Daniel 7:13–14', 1),
    (rf'WEEKS\. ?-{HENG_CHAP}', 'The Seventy Weeks (Daniel 9:24–27)', 1),
    (r'^GENERAL SURVEY\.$', 'General Survey', 2),
    (r'^EXPOSITION\.$', 'Exposition', 2),
    (r'^P\S{1,2}ECISION OF THE DATES\.$', 'Precision of the Dates', 2),
    (r'^COMMENCEMENT OF THE SEVENTY WEEKS\.$', 'Commencement of the Seventy Weeks', 2),
    (r'^TE\S{3,5}ATION OF THE SEVENTY WEEKS\.$', 'Termination of the Seventy Weeks', 2),
    (r'^HA\S{2,4}O\S{1,2} BETWEEN THE', 'Harmony between the Prophecy and Its Fulfilment as to the Interval between the '
                                       'Commencement and Termination of the Seventy Weeks', 2),
    (r'^THE LAST WEEK ; AND THE HALF-WEEK\.$', 'The Last Week; and the Half-Week', 2),
    (r'^MOD\S{2,3}N NON-MESSIAN\S{2} EXPOSIT\S{2,3}\.$', 'Modern Non-Messianic Expositors', 2),
    (r'^THE PROPHET HAGGAI\.$', 'The Prophet Haggai', 0),
    (rf'^{HENG_CHAP} \S{{1,3}}\.?,? VER\.? 6', 'Haggai 2:6–9', 1),
    (r'^THE PROPHET ZECHARIAH\.$', 'The Prophet Zechariah', 0),
    (rf'^I ?-{HENG_CHAP} I, 1', 'Zechariah 1:1–6', 1),
    (rf'^II ?-{HENG_CHAP}', 'Zechariah 1:7–6:15', 1),
    (r'^1\. THE VISION OF THE RIDER', '1. The Vision of the Rider under the Myrtle-Trees (1:7–17)', 2),
    (r'^2\. THE FOUR HORNS', '2. The Four Horns and the Four Smiths (1:18–21)', 2),
    (r'^3\. THE ANGEL WITH THE MEASURING', '3. The Angel with the Measuring Line (2)', 2),
    (r'^4\. JOSHUA, THE HIGH PRIEST', '4. Joshua, the High Priest, before the Angel of the Lord (3)', 2),
    (r'^5\. THE CANDLESTICK', '5. The Candlestick and the Two Olive Trees (4)', 2),
    (r'^6\. THE FLYING ROLL', '6. The Flying Roll (5:1–4)', 2),
    (r'^7\. THE EPHAH', '7. The Ephah and the Woman Sitting in the Midst of It (5:5–11)', 2),
    (r'^8\. THE FOUR CHARIOTS', '8. The Four Chariots (6:1–8)', 2),
    (r'^9\. THE CROWN ON JOSHUA', '9. The Crown on Joshua’s Head (6:9–15)', 2),
    (r'^CHAPTERS VI\S{1,2} AND VIII\.$', 'Zechariah 7–8', 1),
    (rf'^{HENG_CHAP} IX\. [l1I]-', 'Zechariah 9:1–10', 1),
    (r'^ON THE LAND OF HADRACH\.$', 'On the Land of Hadrach', 2),
    (rf'^{HENG_CHAP}S\S{{0,2}} IX\. 11', 'Zechariah 9:11–10:12', 1),
    (rf'^{HENG_CHAP} X[,.]?$', 'Zechariah 10', 1)]
HENGSTENBERG_4 = [
    (rf'^{HENG_CHAP} X[IL]\.?$', 'Zechariah 11', 1),
    (rf'^{HENG_CHAP} XI\S{{1,2}} 1-', 'Zechariah 12:1–13:6', 1),
    (r'^HIST\S{2,3}Y OF THE INT\S{5,6}ATION\.$', 'History of the Interpretation', 2),
    (r'^1\. AMONG THE JEWS\.$', '1. Among the Jews', 3),
    (r'^2\. AMONG THE CHRISTIANS\.$', '2. Among the Christians', 3),
    (rf'^{HENG_CHAP} XIII\.', 'Zechariah 13:7–9', 1),
    (rf'^{HENG_CHAP} XI[YV]\.$', 'Zechariah 14', 1),
    (r'^THE PROPHET MALACHI\.$', 'The Prophet Malachi', 0),
    (rf'^{HENG_CHAP} I[LI1]\.? I[T7]', 'Malachi 2:17–3:6', 1),
    (r'^PRELIMINARY EXPOSITION OF ISAIAH', 'Preliminary Exposition of Isaiah 40:3–5', 2),
    (rf'^THE SECTION\S{{0,3}}\s?{HENG_CHAP} III\.', 'Malachi 3:13–4:6', 1),
    (r'EW TESTAMENT AND THE P\S{1,3}PHECIES OF MALACH', 'The New Testament and the Prophecies of Malachi', 1),
    (r'^MATTHEW XI\. 1', 'Matthew 11:1–14', 2),
    (r'^MATTHEW XVII\.$', 'Matthew 17', 2),
    (r'^IMPORTANCE OF THE MESSIANIC PROPHECIES', 'Appendix I. Importance of the Messianic Prophecies', 0),
    (r'^MESSIANIC EXPECTATIONS AMONG THE HEATHEN', 'Appendix II. Messianic Expectations among the Heathen', 0),
    (r'^THE DIVINITY OF THE MESSIAH IN THE OLD', 'Appendix III. The Divinity of the Messiah in the Old Testament', 0),
    (r'^THE SUF\S{2,3}ING AND ATONING', 'Appendix IV. The Suffering and Atoning Christ in the Old Testament', 0),
    (r'^HISTORY OF THE INT\S{5,7}ATION OF THE MESSIANIC', 'Appendix V. History of the Interpretation of the Messianic Prophecies', 0),
    (r'^THE NATU\S{1,2}E OF P\S{1,2}OPHECY\.$', 'Appendix VI. The Nature of Prophecy', 0)]
HENGSTENBERG = {'heads': [], 'clean_parts': True,
                # Headings' own marks, and "APPENDIX I." and the lone "THE" above titles the contents gives.
                'drop': r'^\(\s?\S{1,4}\s?\)$|^APPENDIX\s+\S{1,4}[.,]?$|^THE$',
                'ocr': {'note_width': 69, 'footnote': SCAN_FOOTNOTE, 'words': True,
                        # Headings like a running head with a page number ("THE SECTION-CHAP. XLVII. 1-11", "CHAPTEE XL").
                        # ("1. THE VISION OF THE RIDER …" like "12 THE TYPOLOGY OF SCRIPTURE.").
                        'keep': [rf'^(?:\S{{1,5}} )?(?:THE )?S\S{{1,6}}ON\S{{0,3}}\s?{HENG_CHAP} [IVXLY]', rf'^{HENG_CHAP}S?[.,]? ',
                                 rf'^I{{1,2}} ?-{HENG_CHAP}', r'^\d\. [A-Z]', r'^PRELIMINARY EXPOSITION', r'^MATTHEW X'],
                        # Running heads the OCR read without their page numbers.
                        'drop': r'^PRELIMINARY REMARKS\.$|^\S{0,4} ?MESSIANIC P\S{1,2}EDICTIONS IN THE P\S{1,2}OPHETS[.,]?$'}}
SCANS.update({
    # Fairbairn, The Typology of Scripture (Edinburgh: Clark, 1864, the fourth edition), two volumes.
    'thetypologyofscr01fairuoft': {'volumes': [
        ('Volume 1', {**TYPOLOGY, 'start': r'^PREFACE TO THE FOURTH EDITION\.$', 'start_title': 'Preface to the Fourth Edition',
                      # The contents to its last line (the book's title after it is left out with the running heads).
                      'cut': [(r'^CONTENTS OF VOLUME', r'^E\. The relation of Canaan to the state of final rest')], 'stop': r'^MURRAY AND GIB',
                      'drop': r'^PREFACE TO THE FOURTH EDITION\.$|^THE TYPOLOGY OF SCRIPTURE\.$|^E\. The relation of Canaan to the state of final rest',
                      'ocr': {**TYPOLOGY['ocr'], 'drop': rf'^(?:\S{{1,3}} )?PREFACE TO THE FOURTH EDITION\.(?: \S{{1,4}})?$|{TYPOLOGY_HEAD}'}}),
        ('Volume 2', {**TYPOLOGY, 'start': r'^THE TYPOLOGY OF SCRIPTURE\.$', 'start_title': 'Book Third: The Dispensation with and under the Law',
                      'stop': r'^INDEX OF CONTENTS\.$',
                      'drop': r'^THE TYPOLOGY OF SCRIPTURE\.$|^BOOK THIRD\.$|^THE DISPENSATION WITH AND UNDER THE LAW\.$',
                      'ocr': {**TYPOLOGY['ocr'], 'drop': TYPOLOGY_HEAD},
                      # The altar's picture has a note, but no heading but its letter: its name from the contents.
                      'titles': TYPOLOGY['titles'] + [(r'^Appendix B$', 'Appendix B. The Altar of Burnt-Offering (with Illustration)')]})]},
    # Girdlestone, Synonyms of the Old Testament (London: Longmans, Green, 1871, the first edition).
    'synonymsofoldtes00gird': {'start': r'^PREFACE\.$', 'start_title': 'Preface', 'stop': r'^INDEX OF SUBJECTS\.$',
                               'cut': [(r'^CONTENTS\.$', r'^OLD TESTAMENT\.$')],
                               'sequence': [(rf'^(?:CHAP\S{{0,3}} \S{{1,7}}\s+)?{pattern[1:]}', f'Chapter {ROMAN_30[n]}. {title}')
                                            for n, (pattern, title) in enumerate(GIRDLESTONE_CHAPTERS)],
                               'drop': r'^(?:PREFACE\.|SYNONYMS|OF THE|OLD TESTAMENT\.|CHAP\S{0,3}\s+[IVXLHYnmiuTl1]{1,7}[.,]?|[IVXLivxl]{1,6}\.?)$',
                               # Notes in smaller type (their lines 72 letters and more, the text's 50–66, a quotation's up to
                               # 72); marked ', *, ^, •, ■, -, > or a figure, never §, which begins a chapter's outline. A
                               # paragraph quoted whole begins with ' too, so a short block in the text's type is a note only
                               # under 120 letters.
                               'ocr': {'note_width': 72, 'note_short': 120, 'words': True,
                                       'footnote': r'^(?:\d{1,2}\s+(?!(?:Cor|Kings?|Kin|Ki|Sam|Chron|Thess|Tim|Pet|John|Jn|Esd|Macc)\b)(?=\S)|'
                                                   r'[*†‡^•■»>-]+\s*(?=\S)|[\'’‘]\s?(?=[-^A-Z])|\'"■\s)',
                                       # The running heads in small letters ("§ 2.] The title Elohim. 35", "36 The Names of God.
                                       # [Ch. n."), and the printer's signatures ("D 2"), wherever the OCR put them.
                                       # Their section numbers garbled ("§§ 12. 13.]", "§ i\\]", "9.]") or their page's lost.
                                       'drop_lines': r'^(?:Ch\. [IVXL]+\. )?§{0,2}\s?[\dIilLOoSsGgCa\]\\.,;:\s]{1,12}\]\s?[\'‘’A-Za-z].{2,70}$|'
                                                     r'^(?:\S{1,6}\s)?.{3,70}\s\[[CO][hHn]\S{0,2}\s?\S{0,5}$|^\[[CO][hHn]\S{0,2}\s?\S{0,6}$|'
                                                     r'^[ivxl]{1,5}\s?Preface\.?$|^Preface\.?\s?[ivxl]{1,5}$|'
                                                     r'^[A-Za-z]{1,2}\s?2(?:\s\S{1,3})?$|^([A-Z])\s?\1(?:\s?2)?$'}},
    'christologyofold03heng': {'volumes': [
        ('Volume 3', {**HENGSTENBERG, 'start': r'^THE PROPHET EZEKIEL\.$', 'stop': r'^END OF VOLUME THIRD', 'sequence': HENGSTENBERG_3}),
        # Its indices left out (their first page's heading read "I.— I NDEX OF PASSAGES").
        ('Volume 4', {**HENGSTENBERG, 'start': r'^THE PROPHET ZECHARIAH\.$', 'stop': r'^INDICES\.$|NDEX OF PASSAGES',
                      'sequence': HENGSTENBERG_4})]},
    # Cremer, Biblico-Theological Lexicon of New Testament Greek (Clark and Scribner, 1895, the fourth English edition):
    # each word a section, the pages' running heads ("Μισθός 908 Μισθός") left out.
    'biblicotheologic00cremuoft': {'start': r'^TRANSLATORS PREFACE\.$', 'start_title': 'Translator’s Preface',
                                   # The text to its index of words ("a, ἄβυσσος, ἀγαθοεργέω, …"), whose part I (up to "II.
                                   # SYNONYMS COMPARED") names the entries' words right.
                                   'stop': r'ἄβυσσος,\s?ἀγαθοεργέω,', 'headwords': (r'ἄβυσσος,\s?ἀγαθοεργέω,', r'SYNONYMS COMPARED|^INDEX OF'),
                                   'heads': [(r"^AUTHOR'S PREFACE TO THE (?:FIRST|SECOND) EDITION", 0), (r'^LIST OF AUTHORS', 0),
                                             (r'^LEXICON$', 0), (r'^SUPPLEMENT\.$', 0)],
                                   # A word in Greek letters, even with its capital apart or misread ("Ἐ κλογή", "4 ὀξα", "II σόγνωσις",
                                   # "Ἁρπαγή ἡ", a speck before it: "ν Ἔλεγχος") or its capital lost ("“ρπάζω"); or one whose
                                   # breathing the OCR read as a mark and the rest in Latin letters ("“Aystos", "*Ayarn"), even in
                                   # pieces ("‘Ayan da, f. -ἤσω", "\"Arn Ors, ἐς"), or with no mark ("Karavoéw", "Téveccs, ews")
                                   # where an accent or Greek or a word's endings follow. read_scan leaves out English words and
                                   # names among the last ("Aristotle, Pol. v. 10, …").
                                   'entry': rf'^((?:[ν\-–]\s|᾿ς\s)?(?:[᾿῾"“‘’*«]\s?)?(?:[{GREEK_CAPITALS}]\s?|4\s?|II\s?)[\u0370-\u03ff\u1f00-\u1fff]{{1,20}}'
                                            rf'(?:\s[\u0370-\u03ff\u1f00-\u1fff]{{1,3}}){{0,2}}(?=[,.]\s)|'
                                            rf'[᾿῾"“‘’]\s?[\u03b1-\u03c9\u1f00-\u1fff]{{3,20}}(?=,\s)|'
                                            rf'[“"‘’*]\s?[A-Z][A-Za-zé\u0370-\u03ff\u1f00-\u1fff]{{1,15}}(?=[,.]\s)|'
                                            rf'[A-Z][^\s,.;:()]{{0,15}}[éáíóúàèìòù][^\s,.;:()]{{0,10}}(?=,\s)|'
                                            rf'(?:[“"‘’*«]\s?)?[A-Z][^\s,.;:()]{{0,15}}(?:\s[^\s,.;:()]{{1,6}}){{0,2}}'
                                            rf'(?=,\s(?:.{{0,14}}[\u0370-\u03ff\u1f00-\u1fff]|f\.|gen\.|ov\b|a,|as\b|dv\b|to\s|ews\b|%|6\b|[a-z]{{1,4}}os,)))',
                                   'every_head': True,
                                   'drop': r'^(?:TRANSLATORS PREFACE\.|NEW TESTAMENT GREEK\.|\S{1,25}\s+[\dOoδΔ]{1,4}\s+(?:[.:;,]\s+)?\S{1,25})$',
                                   # Read with ocr_blocks for its pages' running heads ("᾿Αγαπάω 10 ᾿Αγαπαὼ", the page's first and
                                   # last words): lifted out of the paragraphs they broke, and kept to name the entries by. A
                                   # footnote is marked by a figure only (a headword may begin with *, ‘ or ").
                                   'ocr': {'marks': r'(?=.*[\u0370-\u03ff\u1f00-\u1fff])([^\s\d]{2,25})\s+[\dOoδΔ]{1,4}\s+(?:[.:;,]\s+)?([^\s\d]{2,25})',
                                           'footnote': r'^\d{1,2}\s+(?!(?:Cor|Kings?|Kin|Ki|Sam|Chron|Thess|Tim|Pet|John|Jn|Esd|Macc)\b)(?=[A-Z])'}},
})
