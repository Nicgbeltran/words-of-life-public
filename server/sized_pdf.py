"""An e-book printed to PDF by calibre (one face throughout, headings told apart only by size), read
through `pdftohtml -xml` by its font sizes, as a book's `spec` in local-books.json describes them
(`{"sized": true, …}`; Uncommon Ground, 2026-11-27):

- `start`: the title the text starts at (its last appearance before the text, the contents
  listing it first: `start_nth`, default 1); `stop`: the title it ends before; `notes`: the title
  of the endnotes;
- `title`: a chapter title's size (centred, in capitals); `part`: a part's size (bold); `byline`:
  the size of the writer's line under a title (bold), put after the title in brackets;
  `subheads`: sizes of headings inside a chapter, kept as <h4>; text in a size not listed is body;
- `body_left`: the text's left edge (a line further in starts a paragraph);
- note numbers are runs in `note_color` (calibre keeps the links' blue) holding only digits; the
  endnotes are grouped under each chapter's name in `notes`, numbered again in each, and taken in
  the chapters' order, each put where it is cited.
A word broken over a line is joined again (keeping its hyphen only where the book writes it so
elsewhere), and the doubled spaces of justified lines are closed up.

A book whose titles aren't in capitals (Piper's Reading the Bible Supernaturally, Tripp's Redeeming
Money, 2026-11-28) uses these keys as well; a spec without them reads as above:
- `number`: the size of a chapter's number, a centred line of digits alone; the lines after it in
  the `title` size, in any case, are its title, joined ("Chapter 1. …");
- `part_label`: a part's label ("Part \\d") in the `part` size, bold or not; the lines in capitals
  in the `title` size after it are the part's title, joined ("Part 1: …"); the chapters after it go
  under it;
- `headings`: a section without a number (Preface, Conclusion), a line in at least `heading_size`
  (default the `title` size) that the pattern matches; inside a part unless it matches
  `outside_parts`, which closes the part; `subtitle`: sizes of a centred line straight after such
  a heading, put after its title ("Introduction to Part 1: The Proposal");
- `bold_subheads` and `bold_italic_subheads`: sizes in which a line all in bold (or all in bold
  italic) is a heading inside a section, kept as <h4> (a heading in the body's own size); a heading
  run over two lines is joined;
- `chapter_notes`: the size of notes printed after each section's text rather than gathered at
  the book's end; a note starts at its number in `note_color`, they're numbered from 1 in each
  section, and each is put where that section cites it;
- `epigraph`: the size of an opening quotation's lines (not bold), kept as text and joined into
  one paragraph;
- `paragraphs: "layout"`: paragraphs found by where the lines sit, not only by `body_left`: a line
  further in or out than the one before starts one (a first line's indent, a quotation set in, a
  list's item), except the line after an indented first line that ran to its margin, and a list
  item's hanging lines; so do a change of size, a gap wider than a line on the page, a list's next
  item ("2. ") after a line that stopped short or after item 1, and a line out to the text's margin
  after a narrower quotation."""
import html
import re
import shutil
import subprocess

from server.htmlbooks import stamped_run


def runs(path):
    """[(page, top, left, right, size, colour, bold, italic, text)] in reading order."""
    tool = shutil.which('pdftohtml') or '/opt/homebrew/bin/pdftohtml'
    xml = subprocess.run([tool, '-xml', '-i', '-q', '-stdout', '-enc', 'UTF-8', str(path)],
                         capture_output=True, check=True, text=True).stdout
    fonts = {m[1]: (int(m[2]), m[3].lower()) for m in re.finditer(
        r'<fontspec id="(\d+)" size="(\d+)" family="[^"]+" color="([^"]+)"', xml)}
    out = []
    for page, body in re.findall(r'<page number="(\d+)"[^>]*>(.*?)</page>', xml, re.S):
        for top, left, width, font, raw in re.findall(
                r'<text top="(\d+)" left="(\d+)" width="(\d+)" height="\d+" font="(\d+)">(.*?)</text>', body, re.S):
            size, colour = fonts.get(font, (0, ''))
            text = html.unescape(re.sub(r'<[^>]+>', '', raw))
            if stamped_run(text):  # "PDFDrive.com", a printer's slug (htmlbooks.STAMP)
                continue
            out.append((int(page), int(top), int(left), int(left) + int(width), size, colour, '<b>' in raw, '<i>' in raw, text))
    return out


def rows_of(rs):
    """Runs gathered into lines: [{page, top, left, right, size, bold, runs}]; a note's number set
    a little higher stays on its line."""
    lines = []
    for r in sorted(rs, key=lambda r: (r[0], r[1], r[2])):
        line = next((ln for ln in reversed(lines[-3:]) if ln['page'] == r[0] and abs(ln['top'] - r[1]) <= 12), None)
        if line is None:
            line = {'page': r[0], 'top': r[1], 'runs': []}
            lines.append(line)
        line['runs'].append(r)
    for ln in lines:
        ln['runs'].sort(key=lambda r: r[2])
        inked = [r for r in ln['runs'] if r[8].strip()]
        main = [r for r in inked if not is_note(r, ln.get('_spec'))] or inked
        ln['left'] = min(r[2] for r in inked) if inked else 0
        ln['right'] = max(r[3] for r in inked) if inked else 0
        ln['size'] = max((r[4] for r in main), default=0)
        ln['bold'] = bool(main) and all(r[6] for r in main)
        ln['text'] = ' '.join(''.join(r[8] for r in ln['runs']).split())
    return [ln for ln in lines if ln['text']]


NOTE_COLOUR = '#0000ed'
LIST_ITEM = re.compile(r'(?:\d{1,2}|[A-Za-z]|[ivx]{1,4})[.)] |[•▪–-] ')  # "1. ", "a) ", "• "


def is_note(run, spec=None):
    return run[5] == (spec or {}).get('note_color', NOTE_COLOUR) and re.fullmatch(r'\s*\d{1,3}\.?\s*', run[8]) is not None


def read(path, spec):
    """[(depth, title, markup)] for server.books."""
    caps = spec.get('caps_fn') or title_case
    lines = rows_of(runs(path))
    texts = [ln['text'] for ln in lines]
    start_at = [i for i, t in enumerate(texts) if re.fullmatch(spec['start'], t)]
    nth = spec.get('start_nth', 1)
    begin = start_at[nth - 1] if len(start_at) >= nth else 0
    stop = next((i for i in range(begin + 1, len(texts)) if re.fullmatch(spec['stop'], texts[i])), len(texts)) \
        if spec.get('stop') else len(texts)
    notes_at = next((i for i in range(begin + 1, stop) if re.fullmatch(spec['notes'], texts[i])), None) if spec.get('notes') else None
    body = lines[begin:notes_at if notes_at is not None else stop]
    groups = endnotes(lines[notes_at + 1:stop], spec) if notes_at is not None else []
    hyphenated = {w.lower() for t in texts for w in re.findall(r'\b\w+-\w+\b', t)}

    nodes, part_open, chapter = [], False, -1
    paragraphs, para, pending_title = [], None, None
    subsizes = set(spec.get('subheads', []))
    body_left = spec.get('body_left', min((ln['left'] for ln in body if ln['size'] == spec.get('body', 22)), default=0))
    outside = spec.get('outside_parts', r'INTRODUCTION|CONCLUSION|ACKNOWLEDGMENTS')
    # The keys for titles not in capitals, notes after each section and paragraphs by layout (see above).
    number_size = spec.get('number')
    part_label = re.compile(spec['part_label']) if spec.get('part_label') else None
    headings = re.compile(spec['headings']) if spec.get('headings') else None
    heading_size = spec.get('heading_size', spec['title'])
    subtitles = set(spec.get('subtitle', []))
    bold_sizes = set(spec.get('bold_subheads', []))
    bold_italic_sizes = set(spec.get('bold_italic_subheads', []))
    note_size = spec.get('chapter_notes')
    epigraph = spec.get('epigraph')
    layout = spec.get('paragraphs') == 'layout'
    gathering = None          # ('chapter' or 'part', its number or label, [its title's lines])
    subtitle_next = False     # a heading's subtitle may come next
    section_notes, note_no = {}, None
    prev, para_lines, first_text, para_right = None, 0, '', 0
    last_head = None          # (line, size) of the last bold heading, which a second line may carry on
    rights = sorted(ln['right'] for ln in body if ln['size'] == spec.get('body', 22))
    full_right = rights[int(0.9 * len(rights))] if rights else 0  # the text's right margin

    def close_para():
        nonlocal para
        if para is not None:
            paragraphs.append(para + '</p>')
        para = None

    def close_section():
        nonlocal note_no
        close_para()
        if nodes:
            depth, title, _ = nodes[-1]
            markup = ''.join(paragraphs)
            if note_size:  # each mark of this section's notes, as the note
                markup = re.sub('\x00(\\d+)\x00', lambda m: f'<note>{html.escape(section_notes[int(m[1])], quote=False)}</note>'
                                if section_notes.get(int(m[1])) else '', markup)
            nodes[-1] = (depth, title, markup)
        paragraphs.clear()
        section_notes.clear()
        note_no = None

    def open_section(depth, title):
        close_section()
        nodes.append((depth, title, ''))

    def gathered():
        """The chapter or part whose number or label and title lines were gathered, opened."""
        nonlocal gathering, part_open, chapter
        kind, label, words = gathering
        gathering = None
        title = ' '.join(words)
        if kind == 'part':
            open_section(0, f'{label}: {caps(title)}' if title else label)
            part_open = True
        else:
            chapter += 1
            title = caps(title) if title.upper() == title else title
            open_section(1 if part_open else 0, f'Chapter {label}. {title}' if title else f'Chapter {label}')

    def text_of(ln, notes):
        out = []
        for r in ln['runs']:
            if is_note(r, spec):
                k = int(re.sub(r'\D', '', r[8]))
                if note_size:  # the note comes after the section's text: marked here, put in at its end
                    out.append(f'\x00{k}\x00')
                    continue
                note = notes.get(k)
                out.append(f'<note>{html.escape(note, quote=False)}</note>' if note else '')
                continue
            t = html.escape(r[8], quote=False)
            out.append(f'<i>{t}</i>' if r[7] and r[8].strip() else t)
        return re.sub(r'\s+', ' ', ''.join(out)).strip()

    def bold_italic(ln):
        main = [r for r in ln['runs'] if r[8].strip() and not is_note(r, spec)]
        return ln['bold'] and bool(main) and all(r[7] for r in main)

    def starts_paragraph(k):
        """Paragraphs by layout: whether body line k starts one."""
        ln = body[k]
        if para is None or prev is None or ln['size'] != prev['size']:
            return True
        if ln['page'] == prev['page'] and ln['top'] - prev['top'] > 1.75 * max(ln['size'], prev['size']):
            return True  # a gap wider than a line
        if epigraph and ln['size'] == epigraph and not ln['bold']:
            return False  # an opening quotation's next line
        left, before = ln['left'], prev['left']
        # The line before stopped short of the margin of the text it is in (a quotation is set in at the right
        # too): the margin is where this line and the next ones beside it end, up to a wider line (another block).
        margin = ln['right']
        for b in body[k + 1:k + 4]:
            if b['size'] != ln['size'] or abs(b['left'] - left) > 3 or b['right'] > ln['right'] + 10:
                break
            margin = max(margin, b['right'])
        short = prev['right'] < margin - 10
        if ln['right'] > para_right + 10 and ln['right'] >= full_right - 10 and not LIST_ITEM.match(first_text):
            return True  # out to the text's margin, past the paragraph it would join: a quotation set in has ended
        if short and LIST_ITEM.match(ln['text']):  # a list's next item, at the same margin
            return True
        this, last = re.match(r'(\d{1,2})[.)] ', ln['text']), re.match(r'(\d{1,2})[.)] ', first_text)
        if this and last and int(this[1]) == int(last[1]) + 1:  # the next number, though the last item filled its line
            return True
        if para_lines == 1:
            if left < before - 10:  # after an indented first line, carried on if that line ran to the margin
                return short
            if left > before + 10:  # a list item's hanging lines carry on
                return not LIST_ITEM.match(first_text)
            return False
        return abs(left - before) > 10

    for k, ln in enumerate(body):
        size, text = ln['size'], ln['text']
        centred = abs((ln['left'] + ln['right']) / 2 - 459) < 60
        if gathering is not None:
            if size >= spec['title'] and (gathering[0] == 'chapter' or text.upper() == text):
                gathering[2].append(text)
                continue
            gathered()
        if number_size and size == number_size and centred and re.fullmatch(r'\d{1,3}', text):
            close_para()
            gathering = ('chapter', text, [])
            subtitle_next = False
            continue
        if part_label and size >= spec.get('part', 0) and part_label.fullmatch(text):
            close_para()
            gathering = ('part', text, [])
            subtitle_next = False
            continue
        if headings and size >= heading_size and headings.fullmatch(text):
            in_part = part_open and not re.fullmatch(outside, text)
            part_open = in_part
            open_section(1 if in_part else 0, text)
            subtitle_next = True
            continue
        if subtitle_next:
            subtitle_next = False
            if size in subtitles and centred and nodes and not paragraphs and para is None:
                depth, title, _ = nodes[-1]
                nodes[-1] = (depth, f'{title}: {text}', '')
                continue
        if note_size and size == note_size and nodes:
            # A note after the section's text: it starts at its number, and may run over lines.
            close_para()
            inked = [r for r in ln['runs'] if r[8].strip()]
            if inked and is_note(inked[0], spec):
                note_no = int(re.sub(r'\D', '', inked[0][8]))
                rest = ' '.join(''.join(r[8] for r in ln['runs'][ln['runs'].index(inked[0]) + 1:]).split())
                section_notes[note_no] = re.sub(r'^\.\s*', '', rest)
            elif note_no is not None:
                section_notes[note_no] = joined(section_notes[note_no], text, hyphenated)
            continue
        if size >= spec['title'] and text.upper() == text and pending_title and nodes and not paragraphs and para is None:
            # The part's own title under "PART ONE" ("FRAMING OUR ENGAGEMENT"): the part's name, not a chapter.
            depth, title, _ = nodes[-1]
            nodes[-1] = (depth, f'{title}: {caps(text)}', '')
            pending_title = None
            continue
        if size >= spec['title'] and text.upper() == text:
            close_section()
            chapter += 1
            in_part = part_open and not re.fullmatch(outside, text)
            part_open = part_open and in_part
            nodes.append((1 if in_part else 0, caps(text), ''))
            continue
        if spec.get('part') and size >= spec['part'] and ln['bold'] and centred and text.upper() == text:
            close_section()
            pending_title = caps(text)
            nodes.append((0, pending_title, ''))
            part_open = True
            continue
        if pending_title and size >= spec['title'] - 6 and text.upper() == text and nodes and nodes[-1][0] == 0 and \
                not paragraphs and para is None:
            # The part's own title under "PART ONE" ("FRAMING OUR ENGAGEMENT").
            depth, title, _ = nodes[-1]
            nodes[-1] = (depth, f'{title}: {caps(text)}', '')
            pending_title = None
            continue
        pending_title = None
        if spec.get('byline') and size == spec['byline'] and ln['bold'] and nodes and not paragraphs and para is None:
            depth, title, _ = nodes[-1]
            nodes[-1] = (depth, f'{title} ({caps(text)})', '')
            continue
        if not nodes:
            continue
        notes = groups[chapter] if 0 <= chapter < len(groups) else {}
        if size in subsizes:
            close_para()
            paragraphs.append(f'<h4>{text_of(ln, notes)}</h4>')
            continue
        if (ln['bold'] and size in bold_sizes) or (size in bold_italic_sizes and bold_italic(ln)):
            close_para()
            head = text_of(ln, notes)
            if last_head and last_head[0] == k - 1 and last_head[1] == size and paragraphs and paragraphs[-1].startswith('<h4>') \
                    and not re.search(r'[.?!:]</h4>$', paragraphs[-1]):
                paragraphs[-1] = joined(paragraphs[-1][:-5], head, hyphenated) + '</h4>'  # a heading run over two lines
            else:
                paragraphs.append(f'<h4>{head}</h4>')
            last_head = (k, size)
            continue
        words = text_of(ln, notes)
        if layout:
            if starts_paragraph(k):
                close_para()
                para, para_lines, first_text, para_right = f'<p>{words}', 1, text, ln['right']
            else:
                para = joined(para, words, hyphenated)
                para_lines, para_right = para_lines + 1, max(para_right, ln['right'])
            prev = ln
            continue
        if para is None or ln['left'] > body_left + 10:
            close_para()
            para = f'<p>{words}'
        else:
            para = joined(para, words, hyphenated)
    if gathering is not None:
        gathered()
    close_section()
    return nodes


def joined(before, after, hyphenated):
    m = re.search(r'(\w+)-$', before)
    if m and after[:1].islower():
        word = (m[1] + '-' + re.match(r'[\w’]*', after)[0]).lower()
        return before + after if word in hyphenated else before[:-1] + after
    if before.endswith(('—', '–', '/')):
        return before + after
    return before + ' ' + after


def endnotes(lines, spec):
    """[{number: text}] for each chapter in order: a group starts at a heading line (a size over the
    body's), a note at its blue number."""
    groups, current, number = [], None, None
    for ln in lines:
        nums = [r for r in ln['runs'] if is_note(r, spec)]
        rest = ' '.join(''.join(r[8] for r in ln['runs'] if not is_note(r, spec)).split())
        if ln['size'] > spec.get('body', 22) and not nums:
            current = {}
            groups.append(current)
            number = None
            continue
        if current is None:
            continue
        if nums:
            number = int(re.sub(r'\D', '', nums[0][8]))
            current[number] = rest
        elif number is not None and rest:
            current[number] = joined(current[number], rest, set())
    return groups


SMALL = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'in', 'of', 'on', 'or', 'the', 'to', 'with'}


def title_case(text):
    words = text.lower().split()
    return ' '.join(w if i and w in SMALL else w[:1].upper() + w[1:] for i, w in enumerate(words))
