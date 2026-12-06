"""A printed book scanned and read by OCR: a PDF whose text is the OCR's, with a running head and a
page number on every page and its headings spaced into letters ("TH E ACTIVITY AND ART", "OF
READI N G"). It is read through `pdftotext`, its sections named from the book's own contents, as
its `spec` in local-books.json describes them (`{"scanned": true, …}`; Adler and Van Doren's How to
Read a Book, 2026-11-27):

- `start` (+ `start_nth`, `start_title`): the line the text starts at, as for read_pdf_book; `stop`:
  the line it ends before (the index);
- `contents`: the book's sections and subheadings in order, each [kind, title] or [kind, title,
  words to find]: `part` (a top-level section the chapters after it go under), `chapter` (under
  the part, if any), `section` (top level, closing the part: an appendix), `sub` (a heading inside
  a section, kept as an <h4>). A heading is found by its letters alone (spaces, numbers and stops
  left out, a misread letter or two allowed), in turn, where a paragraph could begin; the titles
  are typed from the contents, so they read cleanly where the OCR spaced or misread them;
- `heads`: the running heads left out at the top of a page (the book's title on the left-hand
  pages), each in capitals or not as printed (a heading opening a section is in capitals), besides page numbers and the title of any part, chapter or section in small letters
  (the right-hand pages' heads); `drop`: other lines left out wherever they are (a half-title).

The same reader takes an e-book or a print PDF whose text pdftotext reads well, its sections typed
from its contents the same way (Piper's The Justification of God, The Passion of Jesus Christ and
When I Don't Desire God, 2026-11-28). Each of these is off unless its spec asks:

- `title_heads` (default true): false where no page carries a title as its running head, so a
  heading at the top of a page that reads just like its title ("Introduction", "A Prayer", "Notes")
  is the heading it is;
- endnotes, each put where it's cited: `notes`, the line the list of notes starts at (its first
  appearance after `start`; the text ends there if that comes before `stop`), and `notes_end`, the
  line the list ends before (else the PDF's end); `chapter_notes`, a chapter's label in the list
  ("CHAPTER ONE", "C HAPTER T HREE" as pdftotext spaces it, "Chapter 2: My Kinsmen…"), under which
  the notes are numbered again: a number in it (a figure, or a word after "Chapter") names the
  nth `chapter` of the contents, else its words name the section whose title starts with them; a
  label may run on over the lines before its first note. Without labels the notes are numbered
  through the book. `note_marks`: "numbers" (the default; a note "1. …", its mark a figure after a
  word or a stop, "terror.1", found as read_pdf_book finds them but not after a verse's number, so
  an epigraph's "Romans 3:24" is no note 4) or "brackets" (a note "[1]. …", its mark "[1]"; one
  right after a figure within ten of it is a verse's other numbering, "Exod 8:15[19]", not a mark,
  while "Ps Sol 9:4,5[59]" is one; a mark alone on a line ends the line before). Marks are taken
  in turn, the notes of up to two marks the PDF lost going with the next one found. One on a
  heading's line opens the paragraph after it; once a chapter's notes are all placed, marks
  starting the next chapter's over belong to an epigraph of that chapter set before its heading.
  `drop`, page numbers and blank lines are left out of the list too, and a line starting with a
  book's number, name and chapter ("2 Corinthians 4:17 …") runs a note on rather than starting one;
- `dropcaps`: a section's first letter set large, which pdftotext gives as a capital on a line
  of its own, either just before the rest of its word ("C", then "hristian Hedonism …") or after
  the paragraph it opens (often at the page's foot, "he most important …" coming first). It goes on
  the first paragraph of the section so far that starts in small letters, else on the line after,
  with which it makes a word the book uses elsewhere ("The", "Christian"; a poem's line in small
  letters is passed over); else "I" or "A" stands as a word of its own ("I hope"); else it opens
  the section's first paragraph in small letters even so (a word the book has nowhere else,
  "trange"), or the next one to come. One capital a section; a later one is left as it is;
- `paragraph_ends`: a line that ends its paragraph and is kept in it (an epigraph's reference,
  "Ephesians 5:2", which would otherwise run into the opening paragraph).
A paragraph runs on over a page and its running head while its sentence is unfinished, and a word
broken over a line with a soft hyphen is joined again. The words are kept as the OCR read them."""
import difflib
import html
import re
import shutil
import subprocess

from server.htmlbooks import NUMBER_WORDS, Book, note_mark, unstamped

LOOK = 3     # the contents' entries looked for at once: one missed (misread) doesn't stop the rest
WINDOW = 6   # the lines a heading may take (a part's name and title, each spaced over lines)
FOLIO = re.compile(r'\d[\d ]{0,4}|[ivxlc][ivxlc ]{0,6}:?')  # "1 00": the OCR spaced the number
BRACKET_MARK = re.compile(r'\[(\d{1,3})\]')
LONE_BRACKET_MARKS = re.compile(r'(?:\[\d{1,3}\]\s*)+')
NOTE_LINE = {'brackets': re.compile(r'\[(\d{1,3})\]\.?\s*(.*)'), 'numbers': re.compile(r'(\d{1,3})\.? (.+)')}
# "2 Corinthians 4:17 …" at a line's start, inside a note: a book's number, not the next note's.
NUMBERED_BOOK = re.compile(r'[1-3] (?:Sam(?:uel)?|K(?:in)?gs|Chr(?:on(?:icles)?)?|Cor(?:inthians)?|Thess(?:alonians)?|'
                           r'Tim(?:othy)?|Pet(?:er)?|J(?:oh)?n|Macc(?:abees)?|Esd(?:ras)?)\.? \d')
CAPITAL = re.compile(r'[A-Z]')


def text(path):
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    return unstamped(subprocess.run([tool, '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout)


def letters(words):
    return re.sub(r'[^A-Z]', '', words.upper())


def similar(found, wanted):
    """The same letters, a misread one or two allowed in a longer title ("LNSPECTIONAL")."""
    if found == wanted:
        return True
    if not found or not wanted or abs(len(found) - len(wanted)) > max(2, len(wanted) // 8):
        return False
    return len(wanted) >= 10 and difflib.SequenceMatcher(None, found, wanted).ratio() >= 0.88


def closes(line):
    return re.search(r'[.!?:;"”’)\]]$', line) is not None


def joined(lines):
    out = ''
    for line in lines:
        if not out:
            out = line
        elif out.endswith('\xad'):  # a soft hyphen: the word goes on
            out = out[:-1] + line
        elif re.search(r'\w-$', out) and line[:1].islower():
            out += line
        else:
            out += ' ' + line
    return re.sub(r'\s+', ' ', out.replace('\xad', '')).strip()


def read(path, spec):
    """[(depth, title, markup)] for server.books."""
    whole = text(path)
    lines = [(line.replace('\f', '').strip(), '\f' in line) for line in whole.split('\n')]
    starts = [i for i, (line, _) in enumerate(lines) if re.fullmatch(spec['start'], line)]
    nth = spec.get('start_nth', 1)
    begin = starts[nth - 1] if len(starts) >= nth else 0
    end = next((i for i in range(begin + 1, len(lines)) if re.fullmatch(spec['stop'], lines[i][0])), len(lines)) \
        if spec.get('stop') else len(lines)
    contents = [(entry[0], entry[1], letters(entry[2] if len(entry) > 2 else entry[1])) for entry in spec.get('contents', [])]
    heads = [(letters(h), h.isupper()) for h in spec.get('heads', [])]
    titles = [want for kind, _, want in contents if kind != 'sub']
    drop = re.compile(spec.get('drop') or r'(?!)')
    title_heads = spec.get('title_heads', True)
    brackets = spec.get('note_marks') == 'brackets'
    groups, notes_top = endnotes(lines, begin, spec, drop)
    if notes_top is not None and notes_top < end:
        end = notes_top
    notes_of = section_notes(groups, contents, spec.get('start_title') or lines[begin][0])
    ends_para = re.compile(spec['paragraph_ends']) if spec.get('paragraph_ends') else None
    vocabulary = set(re.findall(r'[a-z]+', whole.lower())) if spec.get('dropcaps') else set()

    def running_head(line):
        bare = re.sub(r'^\d[\d ]*\s+|\s+\d[\d ]*$', '', line)  # the head with its page number
        found = letters(bare)
        # A head printed in capitals is told from a heading in capitals by its words ("HOW TO READ A BOOK");
        # one in small letters only by its case ("Appendix A" over the page, "APPENDIX A" opening it).
        return any(similar(found, h) and bare.isupper() == caps for h, caps in heads) or \
            (title_heads and not bare.isupper() and any(similar(found, t) for t in titles))

    # What isn't the book's text: page numbers and running heads at a page's top, a page number at
    # its foot, the half-title, and specks.
    keep = [True] * len(lines)
    pages, page = [], []
    for i in range(begin + 1, end):
        line, new_page = lines[i]
        if new_page and page:
            pages.append(page)
            page = []
        if line:
            page.append(i)
    pages.append(page)
    for page in pages:
        for i in page[:3]:
            if FOLIO.fullmatch(lines[i][0]) or running_head(lines[i][0]):
                keep[i] = False
            else:
                break
        if page and FOLIO.fullmatch(lines[page[-1]][0]):
            keep[page[-1]] = False
    body = []  # (line, starts a page or follows a gap)
    gap = False
    for i in range(begin + 1, end):
        line, new_page = lines[i]
        gap = gap or new_page or not line
        if not line or not keep[i] or drop.fullmatch(line) or not re.search(r'[A-Za-z0-9]', line):
            continue
        if groups and brackets and body and LONE_BRACKET_MARKS.fullmatch(line):  # a mark alone ends the line before
            body[-1] = (body[-1][0] + line, body[-1][1])
            continue
        body.append((line, gap))
        gap = False

    plain = [line for line, _ in body]
    width = sorted(len(line) for line in plain)[int(0.9 * len(plain))] if plain else 60
    book, para, cursor, in_part = Book(), [], 0, False
    book.open(0, spec.get('start_title') or lines[begin][0])
    # The notes of the section being read and its next mark's number; the notes of marks on a
    # heading's lines (they open the paragraph after it); the section's drop capital: placed yet, one
    # held for a paragraph still to come, and the paragraphs so far starting in small letters (where
    # each stands among the section's markup).
    notes = {'index': -1, 'notes': notes_of.get(-1, {}), 'next': 1}
    ahead = {}  # a section's next note number, where marks read before its heading took its first notes
    pending = []
    capital = {'done': False, 'held': None, 'waiting': []}

    def find_mark(words, pos, k, have):
        """(start, end, [note numbers]) of the first mark in the words from pos for note k, k + 1 or
        k + 2 (the notes of marks the PDF lost going with it), or None."""
        if brackets:
            for m in BRACKET_MARK.finditer(words, pos):
                n = int(m[1])
                verse = re.search(r'(\d+)\s?$', words[:m.start()])
                if not (verse and abs(int(verse[1]) - n) <= 10) and k <= n <= k + 2 and n in have:
                    return m.start(), m.end(), [x for x in range(k, n + 1) if x in have]
            return None
        found = [(m.start(), m.end(), n) for n in range(k, k + 3) if n in have
                 for m in [note_mark(n, after_verse=False).search(words, pos)] if m]
        if not found:
            return None
        start, end, n = min(found)
        return start, end, [x for x in range(k, n + 1) if x in have]

    def next_mark(words, pos):
        """(start, end, [note numbers], the section whose notes they are: None for this one) of the next
        endnote's mark in the words from pos, or None. Once this section's notes are all placed, a mark
        starting the next section's over is an epigraph of that chapter set before its heading."""
        hit = find_mark(words, pos, notes['next'], notes['notes'])
        if hit:
            return hit + (None,)
        if notes['notes'] and notes['next'] > max(notes['notes']):
            later = [j for j in sorted(notes_of) if j > notes['index']]
            if later and (hit := find_mark(words, pos, ahead.get(later[0], 1), notes_of[later[0]])):
                return hit + (later[0],)
        return None

    def noted(words):
        """The paragraph's words as markup, each endnote's mark (in turn) given its note."""
        out, pos = [], 0
        while (hit := next_mark(words, pos)) is not None:
            start, stop, numbers, section = hit
            found = notes['notes'] if section is None else notes_of[section]
            out.append(html.escape(words[pos:start], quote=False) +
                       ''.join(f'<note>{html.escape(found[n], quote=False)}</note>' for n in numbers))
            pos = stop
            if section is None:
                notes['next'] = numbers[-1] + 1
            else:
                ahead[section] = numbers[-1] + 1
        return ''.join(out) + html.escape(words[pos:], quote=False)

    def end_para():
        if para:
            if groups:
                book.add(f'<p>{"".join(pending)}{noted(joined(para))}</p>')
                pending.clear()
            else:
                book.add(f'<p>{html.escape(joined(para), quote=False)}</p>')
            para.clear()

    def open_section(j, depth, title):
        if pending:  # notes on a heading with no paragraph after it stay in its own section
            book.add(f'<p>{"".join(pending)}</p>')
            pending.clear()
        book.open(depth, title)
        capital.update(done=False, held=None, waiting=[])
        if j in notes_of:
            notes.update(index=j, notes=notes_of[j], next=ahead.get(j, 1))
        elif spec.get('chapter_notes'):
            notes.update(index=j, notes={}, next=1)

    def prefix(letter, words, loose=False):
        """What a drop capital puts before its word's rest: itself where the two make a word the book
        uses ("C" + "hristian"); loose, "I" or "A" and a space before a word the book uses ("I" +
        "hope"); else None."""
        first = re.match(r'[a-z]+', words)
        if not first:
            return None
        if (letter + first[0]).lower() in vocabulary:
            return letter
        return f'{letter} ' if loose and letter in 'AI' and first[0] in vocabulary else None

    def drop_capital(i, letter):
        """Whether the lone capital at body line i is the section's drop capital: put on the rest of its
        word, a paragraph of the section so far starting in small letters (pdftotext set the capital
        after it) or the line after; else held for a paragraph still to come."""
        if capital['done']:
            return False
        nxt = body[i + 1][0] if i + 1 < len(body) and body[i + 1][0][:1].islower() else None

        def put_before(index_of, put):
            if index_of is None:
                body[i + 1] = (put + nxt, body[i + 1][1])
            else:
                node, index = index_of
                items = book.nodes[node][2]
                if index >= len(items):  # the paragraph is still being read
                    para[0] = put + para[0]
                else:
                    m = re.match(r'(<p>(?:<note>.*?</note>)*)(.*)$', items[index], re.S)
                    items[index] = m[1] + put + m[2]
            capital['done'] = True
            return True

        def words_of(index_of):
            node, index = index_of
            items = book.nodes[node][2]
            return para[0] if index >= len(items) else re.match(r'<p>(?:<note>.*?</note>)*(.*)$', items[index], re.S)[1]

        # The word it makes with a paragraph before, then with the line after; "I" or "A" as a word of its own.
        for loose in (False, True):
            for index_of in capital['waiting']:
                if (put := prefix(letter, words_of(index_of), loose)):
                    return put_before(index_of, put)
            if nxt and (put := prefix(letter, nxt, loose)):
                return put_before(None, put)
        if capital['waiting'] and letter not in 'AI':  # a word the book has nowhere else ("trange")
            return put_before(capital['waiting'][0], letter)
        capital['held'] = letter  # before the paragraph it opens
        return True

    def heading_at(i):
        """(entry, lines taken) for a heading of the contents starting at body line i."""
        found, spans = '', []
        for k in range(i, min(i + WINDOW, len(body))):
            found += letters(body[k][0])
            spans.append(found)
            if len(found) > 120:
                break
        for j in range(cursor, min(cursor + LOOK, len(contents))):
            want = contents[j][2]
            for taken, run in enumerate(spans, 1):
                if similar(run, want):
                    return j, taken
        return None

    i = 0
    while i < len(body):
        line, after_gap = body[i]
        if spec.get('dropcaps') and CAPITAL.fullmatch(line) and drop_capital(i, line):
            i += 1
            continue
        could_begin = after_gap or not para or closes(para[-1])
        hit = heading_at(i) if cursor < len(contents) and could_begin else None
        if hit:
            j, taken = hit
            kind, title, _ = contents[j]
            heading = ' '.join(words for words, _ in body[i:i + taken])
            cursor, i = j + 1, i + taken
            end_para()
            if kind == 'sub':
                book.add(f'<h4>{html.escape(title, quote=False)}</h4>')
            elif kind == 'part':
                open_section(j, 0, title)
                in_part = True
            elif kind == 'chapter':
                open_section(j, 1 if in_part else 0, title)
            else:
                open_section(j, 0, title)
                in_part = False
            if groups:  # a mark on the heading's line: its note opens the paragraph after
                pending.extend(re.findall(r'<note>.*?</note>', noted(heading), re.S))
            continue
        if after_gap and para and closes(para[-1]):
            end_para()
        if spec.get('dropcaps') and not para and not capital['done'] and line[:1].islower():
            if capital['held'] and (put := prefix(capital['held'], line) or prefix(capital['held'], line, loose=True)):
                line = put + line
                capital.update(done=True, held=None)
            else:
                capital['waiting'].append((len(book.nodes) - 1, len(book.nodes[-1][2])))
        para.append(line)
        if (closes(line) and len(line) < 0.85 * width) or (ends_para and ends_para.fullmatch(line)):
            end_para()
        i += 1
    end_para()
    if pending:
        book.add(f'<p>{"".join(pending)}</p>')
    return book.result()


def endnotes(lines, begin, spec, drop):
    """([(the label, {n: note})] in the list's order, the list's first line) for `notes`; ([], None)
    without. Without `chapter_notes` the notes are one list through the book."""
    if not spec.get('notes'):
        return [], None
    top = next((i for i in range(begin + 1, len(lines)) if re.fullmatch(spec['notes'], lines[i][0])), None)
    if top is None:
        return [], None
    stop = re.compile(spec.get('notes_end') or r'(?!)')
    label = re.compile(spec['chapter_notes']) if spec.get('chapter_notes') else None
    note = NOTE_LINE['brackets' if spec.get('note_marks') == 'brackets' else 'numbers']
    groups = [] if label else [(None, {})]
    number = None
    for line, _ in lines[top + 1:]:
        if stop.fullmatch(line):
            break
        if not line or drop.fullmatch(line) or FOLIO.fullmatch(line):
            continue
        m = label.fullmatch(line) if label else None
        if m:
            groups.append((m[1] if m.groups() else line, {}))
            number = None
            continue
        current = groups[-1][1] if groups else None
        n = note.match(line)
        if n and number is not None and NUMBERED_BOOK.match(line):
            n = None  # "2 Corinthians 4:17 …": the note before runs on
        if current is not None and n and int(n[1]) == len(current) + 1:
            number = int(n[1])
            current[number] = [n[2]]
        elif current is not None and number is not None:  # the note runs on (a label's second line has none yet)
            current[number].append(line)
    return [(key, {k: joined(v) for k, v in found.items()}) for key, found in groups], top


def label_number(label):
    """The chapter a notes label names by number: "Chapter 2: …" -> 2, "C HAPTER T HREE" -> 3; else None."""
    figure = re.search(r'\d+', label)
    if figure:
        return int(figure[0])
    word = letters(label)
    word = word[len('CHAPTER'):] if word.startswith('CHAPTER') else word
    return int(NUMBER_WORDS[word.lower()]) if word.lower() in NUMBER_WORDS else None


def section_notes(groups, contents, opening):
    """{index in the contents (-1 for the opening section): its notes} from the list's labels: a number
    names the nth `chapter`, words the section whose title (or words to find) starts with them."""
    out = {}
    chapters = [j for j, (kind, _, _) in enumerate(contents) if kind == 'chapter']
    for label, found in groups:
        if label is None:
            out[-1] = found
            continue
        n = label_number(label)
        if n is not None:
            if 1 <= n <= len(chapters):
                out[chapters[n - 1]] = found
            continue
        want = letters(label)
        if want and letters(opening).startswith(want):
            out[-1] = found
            continue
        j = next((j for j, (kind, title, words) in enumerate(contents) if kind != 'sub' and want and
                  (words.startswith(want) or letters(title).startswith(want))), None)
        if j is not None:
            out[j] = found
    return out


def missed(path, spec):
    """The contents' titles not found as headings (for checking a spec)."""
    nodes = read(path, spec)
    found = {t for _, t, _ in nodes} | {html.unescape(h) for _, _, m in nodes for h in re.findall(r'<h4>(.*?)</h4>', m)}
    return [title for _, title, *_ in spec.get('contents', []) if not any(title in f for f in found)]
