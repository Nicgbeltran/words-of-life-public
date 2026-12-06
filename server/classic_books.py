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
import html
import re
import tempfile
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


def running_head(line):
    """A printed page's running head as the OCR read it ("lii APPENDIX TO MEMOIR.", "PRECIOUS
    REMEDIES. 17", "CONTENTS. XI"), its page's number alone ("23", "xiv"), or a library's stamp."""
    line = line.strip()
    if re.fullmatch(PAGE_TOKEN, line) or re.fullmatch(r'[A-Z]{1,2}\d?|[a-z]', line) or \
            re.match(r'(?i)digitized by|google$|vol\. [ivxl]+\.?\s*\S{0,2}$', line):
        return True
    if len(line) > 75:
        return False
    m = re.fullmatch(rf'(?:({PAGE_TOKEN})\s+)?(.+?)(?:\s+({PAGE_TOKEN}))?', line)
    if not m or not (m[1] or m[3]) or re.fullmatch(r'(?i)(?:chap(?:ter)?|sermon|lecture|direction"?|section|discourse|part|book|'
                                                    r'letter|head|psalm|article|use|motive|reason)\.?', m[2]):
        return False  # a numbered heading ("DIRECTION IV", "LECTURE I."), not a page's head
    letters = re.sub(r'[^A-Za-z]', '', m[2])
    return len(letters) >= 5 and sum(c.isupper() for c in letters) >= 0.75 * len(letters)


# Nichol's running heads, the text's place in brackets: "18 PRECIOUS REMEDIES AGAINST [2 Cor. II. 11."
# on a left page, "2 Cor. II. 11.] AGAINST SATAN'S DEVICES. 17" on a right one.
BRACKET_HEAD = re.compile(r"^(?:[\dIlO]{1,4}\s+[A-Za-z’'.,;: &-]{3,60}\[[^\]]{2,30}?(?=\s)|[^\[\]]{2,30}\]\s*[A-Za-z’'.,;: &-]{3,60}?[.,]?\s+[\dIlO]{1,4}\.?(?=\s|$))")
FOOTNOTE = re.compile(r'^(?:\d\s+(?=[A-Z])|[*\'’‘»«^•"“>†‡§]\s*(?=\S))')


def scan_blocks(text):
    """The OCR's text as blocks [paragraph, [its notes]], running heads and page numbers left
    out, a word broken at a line's end joined, a paragraph a page broke (it ends without a stop
    and the next begins in lower case) made whole again, and a note from the foot of a page (it
    begins with a mark: "* Which occasioned …", "' Careful.— G.") kept with the paragraph before it."""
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
        head = BRACKET_HEAD.match(joined)
        if head:
            joined = joined[head.end():].strip()
            if not joined:
                continue
        if FOOTNOTE.match(joined) and len(joined) < 600 and blocks:
            blocks[-1][1].append(FOOTNOTE.sub('', joined))
            continue
        if blocks and re.match(r'[a-z]', joined) and not re.search(r'[.!?:"”’)]$', blocks[-1][0]):
            last = blocks[-1][0]
            blocks[-1][0] = (last[:-1] + joined) if last.endswith('-') else f'{last} {joined}'
            continue
        blocks.append([joined, []])
    return blocks


def scan_title(text):
    """A heading the OCR read in capitals as a title, its stray marks trimmed."""
    text = re.sub(r'^[^A-Za-z0-9“"‘\[(]+|[^A-Za-z0-9.?!”"’)\]]+$', '', text).strip()
    return htmlbooks.nice_title(html.escape(text)) if text else text


def read_scan(paths, spec):
    """A book from archive.org's OCR of a public-domain scan (`<id>_djvu.txt`), as `spec` says:
    its text from the block `start` matches (its `nth` match) up to the one `stop` matches; its
    sections where a block matches one of `heads` ([(pattern, depth)]) or, for a volume of several
    works, the next of `sequence` ([(pattern, title)], each a top-level section, in order), a heading that is only a
    number ("SERMON IV.", "CHAPTER II.") taking the next short block as its title; blocks `drop`
    matches left out; and a section still over `most` words parted at its paragraphs' own
    divisions (`part`) or else every `most` words, each part titled by its first sentence."""
    blocks, notes = [], []
    for path in paths:
        for block, its_notes in scan_blocks(Path(path).read_text(encoding='utf-8', errors='replace')):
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
    sequence = [(re.compile(pattern), title) for pattern, title in spec.get('sequence', [])]
    heads_run, seen_run, book_run = running_heads(blocks[begin:]) if spec.get('running') else (set(), set(), set())
    if spec.get('book_head'):
        book_run |= {key for key in heads_run if re.search(spec['book_head'], key)}
    cuts = [(re.compile(a), re.compile(b)) for a, b in spec.get('cut', [])]
    cutting, last_head = None, None
    if begin < len(blocks):
        seen_run.add(running_key(blocks[begin]))
    book = htmlbooks.Book()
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
            continue
        ahead = next((j for j, (pattern, _) in enumerate(sequence[:5]) if len(block) < 200 and pattern.search(block)), None)
        if ahead is not None:  # the next work in the volume (or one of the four after it, if the OCR lost titles)
            title = sequence[ahead][1]
            del sequence[:ahead + 1]
            book.open(spec.get('sequence_depth', 0), title)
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
            if heard and heard == last_head:  # the heading again, as its pages' running head (not "CHAPTER II." after "CHAPTER I.")
                continue
            last_head = heard
            title = scan_title(block)
            if bare.match(title) and i < len(blocks) and len(blocks[i]) < 120 and not stop.search(blocks[i]):
                title = htmlbooks.join_titles(title, scan_title(blocks[i]))
                i += 1
            book.open(depth, title)
            continue
        marks = ''.join(f'<note>{html.escape(note, quote=False)}</note>' for note in notes[i - 1])
        book.add(f'<p>{html.escape(block, quote=False)}{marks}</p>')
    nodes = book.result()
    most = spec.get('most', 6000)
    if spec.get('part'):
        nodes = part_long(nodes, spec['part'], most)
    return part_every(nodes, most)


def running_key(block):
    """A short block in capitals as a running head is compared: its page's number or the OCR's
    reading of it ("SELF-RIGHTEOUSNESS IOT", "IX THE CHARACTER …") and all but its letters left out."""
    if len(block) > 70 or re.search(r'[a-z]', block) or \
            re.match(r'(?:CHAP(?:TER)?|SERMON|LECTURE|DIRECTION|SECTION|DISCOURSE|PART|BOOK|LETTER|HEAD)\.?\s+\S{1,6}$', block):
        return None  # a numbered heading ("CHAPTER II."), never a running head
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


def part_every(nodes, most):
    """A section still over `most` words parted at paragraphs every `most` words or so, each part
    under it titled by its first sentence."""
    out = []
    for depth, title, markup in nodes:
        paragraphs = re.findall(r'<p\b[^>]*>.*?</p>|<h4\b[^>]*>.*?</h4>', markup, re.S)
        if len(htmlbooks.words(markup).split()) <= most * 1.5 or ''.join(paragraphs) != markup:
            out.append((depth, title, markup))
            continue
        parts, current, count = [], [], 0
        for p in paragraphs:
            current.append(p)
            count += len(htmlbooks.words(p).split())
            if count >= most:
                parts.append(current)
                current, count = [], 0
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
