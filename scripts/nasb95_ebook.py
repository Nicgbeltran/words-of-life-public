#!/usr/bin/env python3
"""Checks the vault's NASB95 against Lockman's own NASB 1995 e-book ("New American Standard
Bible-NASB 1995 (Includes Translators' Notes)", a calibre PDF the author owns) and repairs the
vault's verse lines from it. Nothing is ever written from memory: every corrected line is the
e-book's text, with its footnote letters, translators' notes and historic-present asterisks
left out (the vault never had them) and NASB's brackets kept.

    # 1. Compare (needs PyMuPDF; any Python that has it, e.g. a project venv):
    python scripts/nasb95_ebook.py compare "NASB 1995 Bible with Notes.pdf"
    # 2. See what would change, then write it:
    python3 scripts/nasb95_ebook.py repair
    python3 scripts/nasb95_ebook.py repair --write

    # 3. NASB's translators' notes and italics, for the reader (needs PyMuPDF too):
    python scripts/nasb95_ebook.py notes "NASB 1995 Bible with Notes.pdf"
    # … or into a scratch file, to compare with the app's before swapping it in:
    python scripts/nasb95_ebook.py notes "NASB 1995 Bible with Notes.pdf" --out .local/nasb95-notes.sqlite3

`compare` writes `corrections.json` (Scripture, so it stays outside Git, in
`~/Downloads/Words of Life data/NASB95 e-book/`) and prints what kind of fault each corrected
verse had. `repair` rewrites only those verse lines in the chapter files (a `> [!missing]`
callout becomes the verse; a verse with no line at all is inserted in order) and the chapter's
`verses:` count, then reads every file back with the app's own parser to prove each line says
what the e-book says. Commit the vault before and after, so the change can be reviewed and undone.
"""
import argparse
import bisect
import collections
import difflib
import json
import re
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server.store import DEFAULT_HOME, DEFAULT_SOURCE, parse_chapter  # noqa: E402

OUT = Path.home() / 'Downloads/Words of Life data/NASB95 e-book'
ATTRIBUTION = 'NASB 1995 translators’ notes and italics © The Lockman Foundation, from the author’s own e-book; personal use'
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
UPPER = {b.upper(): b for b in BOOKS} | {'PSALM': 'Psalms'}
VERSE, NOTE_NUMBER, MARK, MARK_END, HEADING, LINE = '\x02', '\x04', '\x06', '\x07', '\x05', '\x08'
TITLE, SECTION, BOOK, STANZA, END = 't', 's', 'b', 'a', 'e'  # kinds of heading, and where one ends
KINDS = {TITLE: 'title', SECTION: 'section', BOOK: 'book', STANZA: 'stanza'}
# Where the e-book begins a line of poetry: prose lines begin at x 72 and a poetry line's wrapped
# remainder at 115.2, so only these mark a line of its own (the Psalms, Proverbs, the prophets'
# oracles, poetry quoted in the New Testament). Layout only: no text is taken from it.
POETRY_X = 100.8


class Line(list):
    """A line's spans, with where the line begins on its page (`x`, points from the left)."""
    x = None
# Psalm 119's stanzas, each headed by the letter its lines begin with in Hebrew.
LETTERS = {'Aleph', 'Beth', 'Gimel', 'Daleth', 'He', 'Vav', 'Zayin', 'Heth', 'Teth', 'Yodh', 'Kaph', 'Lamedh', 'Mem',
           'Nun', 'Samekh', 'Ayin', 'Pe', 'Tsadhe', 'Qoph', 'Resh', 'Shin', 'Tav'}
# A translators' note starts with a verse number or one of these; NASB's own bracketed text
# ("[But this kind does not go out…]") starts with an ordinary word.
NOTE_WORDS = {'Lit', 'Or', 'I.e.', 'Heb', 'So', 'Another', 'Some', 'Selah', 'Ch', 'Possibly', 'Possibly,', 'V', '1',
              'Many', 'A', 'M.T.', '2', 'Gr', 'Perhaps,', 'Cf', 'Small,', 'With', 'One', 'Pit', 'Ancient',
              'Probably,', 'Deut', 'Ps', 'Ex', 'An', 'Targum', 'DSS', 'Reading', 'Cryptic', 'Several',
              'BRIDE', 'BRIDEGROOM', 'CHORUS'}


def heading(text):
    m = re.match(r'^(.*?)\s+(\d+)\s*$', text.strip())
    return (UPPER[m[1].upper()], int(m[2])) if m and m[1].upper() in UPPER else None


def chapters_from_spans(lines, italics=False):
    """The e-book's chapters as marked-up text, from its lines of (size, bold, text[, italic]) spans.

    16.6 bold is a chapter heading ("MATTHEW 18", "Psalm 23"); 14.4 bold is a heading: a line
    wholly in bold italic is a section heading ("Rank in the Kingdom"), a line with plain bold a
    psalm's title (which may hold an italic supplied word), "Aleph." a stanza of Psalm 119, and
    "Book 2" a division of the Psalter, printed before the psalm it opens. 10.8 bold digits number a verse at a paragraph's
    start and 8.6 digits one inside it, where 8.6 letters are footnote markers ("23a" is both);
    10.8 plain digits number a verse inside a note; other 10.8 letters are small capitals (L + ORD
    = LORD); 14.4 is the text. Headings come as their own units (HEADING + kind), never inside a
    verse. With `italics`, each chapter comes with a mask: one "1" or "0" per character, for
    NASB's italics (words the translators supplied)."""
    out, key, buf, flags = {}, None, [], []
    heading_kind, pending_book = None, None

    def finish():
        if key:
            text = ''.join(buf)
            out[key] = (text, ''.join(f * len(p) for p, f in zip(buf, flags))) if italics else text

    def add(text, italic=False):
        buf.append(text)
        flags.append('1' if italic else '0')

    for spans in lines:
        bold14 = [s for s in spans if round(s[0], 1) == 14.4 and s[1]]
        line_kind = None
        x = getattr(spans, 'x', None)
        if key is not None and x is not None and abs(x - POETRY_X) < 1 and not bold14:
            add(LINE)
        if bold14:
            if re.fullmatch(r'Book \d+', ''.join(s[2] for s in spans).strip()):
                pending_book = ''.join(s[2] for s in spans).strip()
                continue
            line_kind = SECTION if all(len(s) > 3 and s[3] for s in bold14) else TITLE
            if ''.join(s[2] for s in spans).strip().rstrip('.') in LETTERS:
                line_kind = STANZA
            if line_kind == SECTION and heading_kind == TITLE:
                line_kind = TITLE  # a line of a title wholly in italics
            if key is not None and heading_kind != line_kind:
                # Opened at the line's start: a footnote letter can come before its first word.
                add(f' {HEADING}{line_kind}\x03 ')
                heading_kind = line_kind
        for span in spans:
            size, bold, t = round(span[0], 1), span[1], span[2]
            italic = len(span) > 3 and bool(span[3])
            if size == 16.6:
                found = heading(t)
                if found:
                    finish()
                    key, buf, flags, heading_kind = found, [], [], None
                    if pending_book:
                        add(f' {HEADING}{BOOK}\x03 {pending_book} ')
                        heading_kind, pending_book = BOOK, None
                continue
            if key is None:
                continue
            if size == 14.4 and bold:
                add(t, italic)
                continue
            if size == 10.8 and bold:
                if t.strip().isdigit():
                    add(f' {VERSE}{t.strip()}\x03 ')
                    heading_kind = None
                elif heading_kind and t.strip() != '[Books]':
                    add(t.upper(), italic)  # small capitals in a heading (the LORD)
                continue  # otherwise the "[Books]" link
            if size == 8.6:
                m = re.match(r'^\s*(\d*)([a-z]*)\s*$', t)
                if not m:
                    raise ValueError(f'Unexpected small text in {key}: {t!r}')
                if m[1]:
                    add(f' {VERSE}{m[1]}\x03 ')
                    heading_kind = None
                if m[2]:
                    add(MARK + m[2] + MARK_END)
                continue
            if size == 10.8:
                add(f'{NOTE_NUMBER}{t.strip()} ' if t.strip().isdigit() else t.upper(), italic)
                continue
            if size == 14.4:
                if heading_kind:
                    add(f' {HEADING}{END}\x03 ')  # the text goes on: a note, or the rest of a verse
                    heading_kind = None
                add(t, italic)
                continue
            raise ValueError(f'Unexpected text size {size} in {key}: {t!r}')
        # A line break is a space, except after a hyphen: the e-book isn't hyphenated, so a line
        # ending in "-" splits a compound (well-pleased, Ramoth-gilead).
        if key and not (buf and buf[-1].endswith('-')):
            add(' ')
    finish()
    return out


MARKER = re.compile(MARK + '([a-z]*)' + MARK_END)


def is_note(group):
    c = group.strip()
    if c.startswith(NOTE_NUMBER):
        return True
    c = MARKER.sub('', c).strip()
    first = c.split(' ')[0] if c else ''
    # "The verb is plural" is a note; "The grace of our Lord … Amen." (Romans 16:24) is Scripture.
    if first == 'The':
        return not re.search(r'[.?!”;,]\s*$', c)
    return first in NOTE_WORDS


def note_groups(text):
    """Where the translators' notes are: [(start, end, positions of their own characters)], innermost
    first (one holds "[our]"). Brackets that aren't a note are NASB's own and stay."""
    hidden, groups, stack = [False] * len(text), [], []
    for i, ch in enumerate(text):
        if ch == '[':
            stack.append(i)
        elif ch == ']' and stack:
            j = stack.pop()
            inside = [k for k in range(j + 1, i) if not hidden[k] and text[k] != LINE]  # a line start isn't a note's word
            if is_note(''.join(text[k] for k in inside)):
                groups.append((j, i, inside))
                for k in range(j, i + 1):
                    hidden[k] = True
    return groups, hidden


def verses(chapter_text):
    """{verse: text} for one chapter's marked-up text, as the vault writes verse text."""
    return {v: a['text'] for v, a in annotated(chapter_text).items()}


def italic_ranges(flags):
    """[start, end) runs of italic characters, a space between two runs joined, spaces trimmed."""
    runs, start = [], None
    for i, on in enumerate(flags + [False]):
        if on and start is None:
            start = i
        elif not on and start is not None:
            runs.append([start, i])
            start = None
    joined = []
    for run in runs:
        if joined and run[0] - joined[-1][1] <= 1:
            joined[-1][1] = run[1]
        else:
            joined.append(run)
    return joined


def note_text(chars):
    """A note's words as the app writes them: italics as *…*, its punctuation outside them.

    Two italic runs with only spaces between them are one run: the e-book breaks lines inside italic
    phrases ("Lit *was heavy in*" / "*Mara’s sight*"), and the line-break space `chapters_from_spans`
    adds is roman. The stars between them go and the space stays; until 2026-10-08 the space went
    too, which ran 1,371 notes' words together ("inMara’s", "itwas"). No space is added where the
    e-book has none (an italic word followed straight by a roman one stays as printed)."""
    out, italic = [], False
    for ch, on in chars + [(' ', False)]:
        if on != italic:
            if on:
                out.append('*')
            else:
                trail = ''
                while out and out[-1] in ' ;,.:':
                    trail = out.pop() + trail
                out.append('*' + trail)
            italic = on
        out.append(ch)
    text = re.sub(r'\*(\s*)\*', r'\1', ''.join(out))
    return re.sub(r'\s+', ' ', text).strip()


def annotated(chapter_text, mask=None, unpaired=None, orphans=None, headings=None):
    """Per verse: {'text', 'italics': [[start, end]], 'notes': [{'offset', 'letter', 'text'}],
    'lines': [offsets]}. `lines` lists where the verse's poetry lines begin (0: the verse begins a
    line of its own; empty: prose).
    The text is exactly what `verses` gives (and the repaired vault holds); offsets count its
    characters. Each footnote letter is paired with the note that names it: the latest earlier
    letter of that verse (or, in poetry, where notes carry no verse number, the latest at all).
    Notes that find no letter are added to `unpaired` when given. Headings (a psalm's title, a
    section heading, a book of the Psalter) are never verse text: with `headings`, each is added
    to it as {'kind', 'before' (the verse it stands in or before), 'at' (where in that verse's text:
    0, or mid-verse where NASB begins a section there), 'text', 'italics', 'notes'}."""
    mask = mask or '0' * len(chapter_text)
    groups, hidden = note_groups(chapter_text)
    found, markers, heads, pending = {}, [], [], []
    verse, head, resume, line = None, None, False, False
    vout, vflags, hout, hflags, vlines = [], [], [], [], []

    def target():
        return (hout, hflags) if head is not None else (vout, vflags)

    def space():
        out, flags = target()
        if out and out[-1] != ' ':
            out.append(' ')
            flags.append(False)

    def trim(out, flags):
        while out and out[-1] == ' ':
            out.pop()
            flags.pop()

    def end_heading():
        nonlocal head, hout, hflags
        if head is not None:
            trim(hout, hflags)
            head.update(text=''.join(hout), italics=italic_ranges(hflags))
            heads.append(head)
            pending.append(head)
            head, hout, hflags = None, [], []

    def place(before, at):
        for h in pending:
            h.update(before=before, at=at)
        pending.clear()

    def close_verse():
        trim(vout, vflags)
        if verse is not None:
            starts = sorted({o for o in vlines if o < len(vout)})
            found.setdefault(verse, {'text': ''.join(vout), 'italics': italic_ranges(vflags), 'notes': [], 'lines': starts})

    i, n = 0, len(chapter_text)
    while i < n:
        ch = chapter_text[i]
        if hidden[i]:
            if i == 0 or not hidden[i - 1]:
                space()  # a note stands where a space would
            i += 1
            continue
        if ch == VERSE:
            m = re.match(VERSE + r'(\d+)\x03', chapter_text[i:])
            end_heading()
            close_verse()
            verse, vout, vflags, vlines, resume = int(m[1]), [], [], [], False
            place(verse, 0)
            i += len(m[0])
            continue
        if ch == HEADING:
            m = re.match(HEADING + r'([a-z])\x03', chapter_text[i:])
            end_heading()
            if m[1] != END:
                head = {'kind': KINDS[m[1]], 'before': None, 'at': 0, 'text': '', 'italics': [], 'notes': []}
            elif verse is not None and verse not in found:
                # Text goes on after the heading: the rest of the verse (Genesis 35:22), or only a
                # note before the next verse. It is placed when the verse's words go on.
                space()
                resume = True
            i += len(m[0])
            continue
        if ch == MARK:
            m = MARKER.match(chapter_text, i)
            if head is not None or (verse is not None and verse not in found):
                out, _ = target()
                for letter in m[1]:
                    markers.append({'at': i, 'verse': verse, 'head': head, 'offset': len(out), 'letter': letter, 'note': None})
            i = m.end()
            continue
        if ch == LINE:
            line = True  # the next letter of a verse begins a line of poetry
            i += 1
            continue
        if ch == '*':
            i += 1
            continue
        if ch.isspace():
            space()
        else:
            out, flags = target()
            if resume and head is None and pending:
                place(verse, len(vout))
                resume = False
            if line and head is None and verse is not None and verse not in found:
                vlines.append(len(vout))
            line = False
            out.append(ch)
            flags.append(mask[i] == '1')
        i += 1
    end_heading()
    close_verse()
    # Each letter's note is in the first note group after it, as on the printed page: a group
    # names a verse only when the verse changes, so its numbers can lag (Ruth 1:21's "Heb Shaddai"
    # sits under 20), and a letter used twice in a paragraph shares one note ("Lit boy",
    # Matthew 8:6 and 13).
    parsed = []
    for start, _, inside in sorted(groups):
        chars = [(chapter_text[k], mask[k] == '1') for k in inside if chapter_text[k] != LINE]
        text = ''.join(c for c, _ in chars)
        named, entries = None, []
        for m in re.finditer(NOTE_NUMBER + r'(\d+)\s*|' + MARKER.pattern, text):
            if m[1]:
                named = int(m[1])
                if entries:
                    entries[-1]['end'] = min(entries[-1]['end'], m.start())
            else:
                if entries:
                    entries[-1]['end'] = min(entries[-1]['end'], m.start())
                entries.append({'verse': named, 'letters': m[2], 'start': m.end(), 'end': len(text)})
        notes = {}
        for e in entries:
            for letter in e['letters']:
                notes.setdefault(letter, []).append((e['verse'], note_text(chars[e['start']:e['end']])))
        parsed.append((start, notes))
    used = set()
    starts = [g[0] for g in parsed]
    for k in markers:
        g = bisect.bisect_right(starts, k['at'])
        if g < len(parsed) and k['letter'] in parsed[g][1]:
            options = parsed[g][1][k['letter']]
            k['note'] = next((t for v, t in options if v == k['verse']), options[0][1])
            used.add((g, k['letter']))
    if unpaired is not None:
        unpaired.extend((v, letter, t) for g, (_, notes) in enumerate(parsed) for letter, found_ in notes.items()
                        if (g, letter) not in used for v, t in found_)
    for k in markers:
        unit = k['head'] if k['head'] is not None else found.get(k['verse'])
        if not k['note'] and orphans is not None:
            orphans.append((k['verse'], k['letter'], (unit or {}).get('text', '')[k['offset']:k['offset'] + 30]))
        if k['note'] and unit is not None:
            unit['notes'].append({'offset': min(k['offset'], len(unit['text'])), 'letter': k['letter'], 'text': k['note']})
    if headings is not None:
        headings.extend(h for h in heads if h['text'])
    return found


def read_ebook(pdf, italics=False):
    """The e-book's chapters (with italics masks when asked), read with PyMuPDF."""
    import pymupdf  # only reading the e-book needs it
    doc = pymupdf.open(pdf)
    def line(found):
        spans = Line((s['size'], bool(s['flags'] & 16), s['text'], bool(s['flags'] & 2)) for s in found['spans'])
        spans.x = found['bbox'][0]
        return spans
    lines = (line(found) for page in doc for block in page.get_text('dict')['blocks'] for found in block.get('lines', []))
    return chapters_from_spans(lines, italics)


def ebook_verses(pdf):
    return {(b, c, v): t for (b, c), text in read_ebook(pdf).items() for v, t in verses(text).items()}


def read_vault(folder):
    found, files = {}, {}
    for path in sorted(Path(folder).rglob('*.md')):
        c = parse_chapter(path)
        if not c:
            continue
        files[(c['book'], c['chapter'])] = path
        for v, t, missing in c['verses']:
            found[(c['book'], c['chapter'], v)] = None if missing else t
    return found, files


def kind(old, new):
    """What was wrong with the vault's verse, in a few words."""
    if old is None:
        return 'missing'
    plain = lambda t: t.replace('[', '').replace(']', '')
    if plain(old) == plain(new):
        return "NASB's brackets"
    joined = re.sub(r'(\w)- (\w)', r'\1-\2', plain(old))
    if joined == plain(new):
        return 'compound split by a space'
    a, b = joined.split(), plain(new).split()
    ops = [o for o in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes() if o[0] != 'equal']
    if len(ops) == 1 and ops[0][0] == 'insert':
        return 'end lost' if ops[0][1] == len(a) else 'line lost inside'
    if len(ops) == 1 and ops[0][0] == 'delete' and ops[0][2] == len(a):
        return 'heading or note caught at the end'
    return 'text belonging to another verse'


def compare(args):
    ebook = ebook_verses(args.ebook)
    vault, _ = read_vault(args.vault)
    corrections, kinds, unmatched = [], collections.Counter(), []
    for key, new in sorted(ebook.items(), key=lambda kv: (BOOKS.index(kv[0][0]), kv[0][1], kv[0][2])):
        old = vault.get(key)
        if key not in vault:
            what = 'no line in the vault'
        elif old == new:
            continue
        else:
            what = kind(old, new)
        kinds[what] += 1
        corrections.append({'book': key[0], 'chapter': key[1], 'verse': key[2], 'kind': what, 'old': old, 'text': new})
    unmatched = [k for k in vault if k not in ebook]
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / 'corrections.json').write_text(json.dumps(
        {'source': str(args.ebook), 'vault': str(args.vault), 'corrections': corrections}, ensure_ascii=False, indent=1))
    same = sum(1 for k, t in vault.items() if ebook.get(k) == t)
    print(f'{same:,} of {len(vault):,} vault verses match the e-book exactly; {len(corrections)} to correct:')
    for what, n in kinds.most_common():
        print(f'  {n:4}  {what}')
    if unmatched:
        print(f'{len(unmatched)} vault verses have no e-book verse: {unmatched[:10]}')
    print(f'Written: {args.out / "corrections.json"}')
    return 1 if unmatched else 0


def verse_line(book, chapter, verse, text):
    return f'{book} {chapter}:{verse} — {text} ^v{verse}'


def rewrite(content, book, chapter, fixes):
    """A chapter file with `fixes` ({verse: text}) written in. Every other byte stays."""
    lines = content.split('\n')
    pattern = re.compile(rf'^(?:> \[!missing\] )?{re.escape(book)} {chapter}:(\d+) — .* \^v(\d+)$')
    at = {int(m[1]): i for i, line in enumerate(lines) if (m := pattern.match(line))}
    for verse, text in fixes.items():
        if verse in at:
            lines[at[verse]] = verse_line(book, chapter, verse, text)
    for verse in sorted(v for v in fixes if v not in at):
        before = max((v for v in at if v < verse), default=None)
        if before is None:
            raise ValueError(f'No verse before {book} {chapter}:{verse} to place it after')
        i = at[before]
        lines[i + 1:i + 1] = ['', verse_line(book, chapter, verse, fixes[verse])]
        at = {v: (j + 2 if j > i else j) for v, j in at.items()}
        at[verse] = i + 2
    count = len(at)
    text = '\n'.join(lines)
    return re.sub(r'^verses: \d+$', f'verses: {count}', text, count=1, flags=re.M)


def repair(args):
    data = json.loads(args.corrections.read_text())
    by_chapter = collections.defaultdict(dict)
    for c in data['corrections']:
        by_chapter[(c['book'], c['chapter'])][c['verse']] = c['text']
    _, files = read_vault(args.vault)
    changed = []
    for key, fixes in by_chapter.items():
        path = files[key]
        old = path.read_text(encoding='utf-8')
        new = rewrite(old, key[0], key[1], fixes)
        if new != old:
            changed.append((path, new, fixes))
    print(f'{sum(len(f) for _, _, f in changed)} verse lines in {len(changed)} chapter files '
          f'{"written" if args.write else "would change (dry run; --write to write)"}.')
    if not args.write:
        return 0
    for path, new, _ in changed:
        path.write_text(new, encoding='utf-8')
    # Read every file back the way the app does: each corrected verse says what the e-book says.
    vault, _ = read_vault(args.vault)
    wrong = [(c['book'], c['chapter'], c['verse']) for c in data['corrections']
             if vault.get((c['book'], c['chapter'], c['verse'])) != c['text']]
    missing = [k for k, t in vault.items() if t is None]
    print(f'Read back: {len(wrong)} lines differ from the e-book, {len(missing)} verses still missing.')
    return 1 if wrong else 0


def build_notes(chapters, vault_folder, target):
    """Writes the translators' notes and italics of every verse whose e-book text is the vault's,
    keyed to each chapter's hash, into `target` (an SQLite file). Returns counts."""
    vault, files = read_vault(vault_folder)
    hashes = {key: parse_chapter(path)['hash'] for key, path in files.items()}
    counts = collections.Counter()
    temp = Path(str(target) + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        db.executescript('''
            CREATE TABLE chapters(book TEXT, chapter INTEGER, hash TEXT, PRIMARY KEY(book, chapter));
            CREATE TABLE italics(book TEXT, chapter INTEGER, verse INTEGER, start INTEGER, "end" INTEGER);
            CREATE TABLE notes(book TEXT, chapter INTEGER, verse INTEGER, "offset" INTEGER, letter TEXT, text TEXT);
            CREATE TABLE headings(book TEXT, chapter INTEGER, verse INTEGER, "at" INTEGER, position INTEGER, kind TEXT,
              text TEXT, italics TEXT, notes TEXT);
            CREATE TABLE source(attribution TEXT, built_at TEXT, verses INTEGER, notes INTEGER, italics INTEGER, skipped INTEGER);
            -- Where each line of poetry begins in a verse's text (0: the verse begins a line), read from the
            -- e-book's layout (POETRY_X); a verse with none is prose.
            CREATE TABLE lines(book TEXT, chapter INTEGER, verse INTEGER, "offset" INTEGER);''')
        for (book, chapter), (text, mask) in chapters.items():
            if (book, chapter) not in hashes:
                continue
            db.execute('INSERT INTO chapters VALUES(?,?,?)', (book, chapter, hashes[(book, chapter)]))
            heads = []
            found = annotated(text, mask, headings=heads)
            for position, h in enumerate(heads):
                if h['before'] is None or (h['at'] and vault.get((book, chapter, h['before'])) != found[h['before']]['text']):
                    counts['headings skipped'] += 1
                    continue
                # A section heading is all bold italic in print: only a title's italics are its words'.
                italics = h['italics'] if h['kind'] == 'title' else []
                db.execute('INSERT INTO headings VALUES(?,?,?,?,?,?,?,?,?)',
                           (book, chapter, h['before'], h['at'], position, h['kind'], h['text'], json.dumps(italics),
                            json.dumps(h['notes'], ensure_ascii=False)))
                counts[h['kind']] += 1
                counts['heading notes'] += len(h['notes'])
            for verse, a in found.items():
                if vault.get((book, chapter, verse)) != a['text'] or any(ord(c) > 0xFFFF for c in a['text']):
                    counts['skipped'] += 1  # offsets only hold on the very same text (UTF-16 = characters)
                    continue
                counts['verses'] += 1
                db.executemany('INSERT INTO italics VALUES(?,?,?,?,?)', [(book, chapter, verse, start, end) for start, end in a['italics']])
                db.executemany('INSERT INTO notes VALUES(?,?,?,?,?,?)',
                               [(book, chapter, verse, n['offset'], n['letter'], n['text']) for n in a['notes']])
                db.executemany('INSERT INTO lines VALUES(?,?,?,?)', [(book, chapter, verse, o) for o in a['lines']])
                counts['italics'] += len(a['italics'])
                counts['notes'] += len(a['notes'])
                counts['poetry lines'] += len(a['lines'])
        db.execute('CREATE INDEX italics_chapter ON italics(book, chapter)')
        db.execute('CREATE INDEX notes_chapter ON notes(book, chapter)')
        db.execute('CREATE INDEX headings_chapter ON headings(book, chapter)')
        db.execute('CREATE INDEX lines_chapter ON lines(book, chapter)')
        db.execute('INSERT INTO source VALUES(?,datetime(),?,?,?,?)',
                   (ATTRIBUTION, counts['verses'], counts['notes'], counts['italics'], counts['skipped']))
        db.commit()
    finally:
        db.close()
    root = Path(__file__).resolve().parent.parent
    if str(root) not in sys.path:
        sys.path.insert(0, str(root))
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return counts


def notes(args):
    target = args.out or args.home / 'nasb95-notes.sqlite3'
    target.parent.mkdir(parents=True, exist_ok=True)
    counts = build_notes(read_ebook(args.ebook, italics=True), args.vault, target)
    print(f"{counts['notes']:,} translators' notes and {counts['italics']:,} italic runs on {counts['verses']:,} verses, "
          f"{counts['section']:,} section headings, {counts['title']} psalm titles, {counts['stanza']} stanzas and {counts['book']} books "
          f"of the Psalter ({counts['heading notes']} notes on them), written to {target}"
          + (f"; {counts['skipped']} verses skipped (text differs from the vault)" if counts['skipped'] else '.'))
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = parser.add_subparsers(dest='command', required=True)
    c = sub.add_parser('compare', help='compare the vault with the e-book and write corrections.json')
    c.add_argument('ebook', type=Path)
    c.add_argument('--vault', type=Path, default=DEFAULT_SOURCE, help="the vault's NASB95 folder")
    c.add_argument('--out', type=Path, default=OUT)
    r = sub.add_parser('repair', help="write corrections.json into the vault's chapter files")
    r.add_argument('corrections', type=Path, nargs='?', default=OUT / 'corrections.json')
    r.add_argument('--vault', type=Path, default=DEFAULT_SOURCE)
    r.add_argument('--write', action='store_true')
    t = sub.add_parser('notes', help="write NASB's translators' notes and italics for the reader")
    t.add_argument('ebook', type=Path)
    t.add_argument('--vault', type=Path, default=DEFAULT_SOURCE)
    t.add_argument('--home', type=Path, default=DEFAULT_HOME, help="the app's data folder")
    t.add_argument('--out', type=Path, help='write the file here instead of nasb95-notes.sqlite3 in --home (a scratch build to compare)')
    args = parser.parse_args(argv)
    return {'compare': compare, 'repair': repair, 'notes': notes}[args.command](args)


if __name__ == '__main__':
    sys.exit(main())
