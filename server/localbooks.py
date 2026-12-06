"""Books added with one command (scripts/add_book.py; the author, 2026-11-21: "make it 100x faster to upload
new books and any new content into the library (especially from pdf form)").

A book he hands over (his own e-book as a PDF, a free PDF a publisher gives away) is copied into the
downloads' `Personal/` folder and listed in `local-books.json` beside it, never in Git: so it needs no
code, no landing and no full rebuild, and its words stay off GitHub. server/books.py reads the list with
its own `PERSONAL_BOOKS`. This module also finds how a PDF reads (`detect`): it tries the reader settings
that fitted his earlier books and keeps the one that keeps the most of the text in sensible sections.
"""
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

FOLDER = Path(os.environ.get('WOL_DOWNLOADS', Path.home() / 'Downloads' / 'Words of Life data'))
MANIFEST = 'local-books.json'
GROUPS = ['Theology', 'Christ and the Gospels', 'The Christian life', 'History and the fathers', 'Brethren writers', 'Background']

NUMBER_WORDS = ['ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE', 'TEN', 'ELEVEN', 'TWELVE',
                'THIRTEEN', 'FOURTEEN', 'FIFTEEN', 'SIXTEEN', 'SEVENTEEN', 'EIGHTEEN', 'NINETEEN', 'TWENTY']
FRONT_BACK = (r'INTRODUCTION|PREFACE|FOREWORD|PROLOGUE|EPILOGUE|CONCLUSION|AFTERWORD|ACKNOWLEDGMENTS|ACKNOWLEDGEMENTS|'
              r'APPENDIX(?:[ :].*)?|POSTSCRIPT|INTRODUCTION[ :].*|PROLOGUE[ :].*|CONCLUSION[ :].*|PART (?:[A-Z]+|\d+)')
STOPS = r'INDEX|SUBJECT INDEX|SCRIPTURE INDEX|GENERAL INDEX|NAME INDEX|ABOUT THE AUTHOR|ABOUT THE PUBLISHER|' \
        r'ABOUT THE IMPRINT|ALSO BY .*|BOOKS BY .*|MORE FROM .*'
CAPS_SUBHEAD = r"[A-Z][A-Z’'‘,:;.\-—?!() ]{5,70}"


def manifest(folder=None):
    return Path(folder or FOLDER) / MANIFEST


def load(folder=None):
    """The list as written: [{id, file, title, author, written, group, licence, spec}]."""
    path = manifest(folder)
    if not path.is_file():
        return []
    try:
        return json.loads(path.read_text(encoding='utf-8')).get('books', [])
    except (OSError, ValueError):
        return []


def save(books, folder=None):
    path = manifest(folder)
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix('.tmp')
    temp.write_text(json.dumps({'about': 'Books added with scripts/add_book.py; read by server/books.py (never in Git).',
                                'books': books},
                               ensure_ascii=False, indent=1), encoding='utf-8')
    temp.replace(path)


def read_with(path, spec):
    """[(depth, title, markup)] of a PDF read with a layout written by hand, as server/books reads it."""
    from server import htmlbooks, scanned_pdf, sized_pdf
    if spec.get('sized'):
        return sized_pdf.read(path, spec)
    if spec.get('scanned'):
        return scanned_pdf.read(path, spec)
    if spec.get('ebook_xml'):
        return htmlbooks.read_ebook_pdf(path, spec_of(spec))
    return (htmlbooks.read_typeset_pdf if spec.get('typeset') else htmlbooks.read_pdf_book)(path, spec_of(spec))


def spec_of(raw):
    """A spec as server/htmlbooks reads it: "caps": "title" puts a heading in capitals in title case;
    "omit_sizes" is a set."""
    spec = dict(raw)
    if spec.get('caps') == 'title':
        spec['caps'] = caps_title
    if 'omit_sizes' in spec:
        spec['omit_sizes'] = set(spec['omit_sizes'])
    return spec


def caps_title(text):
    """server.books.title_case, looked up when used (server.books reads this list while it loads)."""
    from server.books import title_case
    return title_case(text)


def plain_words(markup):
    """The words a section's markup shows, its notes left out."""
    return len(re.findall(r'\w+', re.sub(r'<[^>]+>', ' ', re.sub(r'<note>.*?</note>', ' ', markup, flags=re.S))))


def entries(folder=None):
    """The list as server/books.py's PERSONAL_BOOKS: (id, file under Personal/, title, author, written,
    group, licence, spec), only those whose file is there."""
    root = Path(folder or FOLDER)
    out = []
    for b in load(folder):
        try:
            if (root / 'Personal' / b['file']).is_file():
                out.append((b['id'], b['file'], b['title'], b['author'], b['written'], b.get('group') or 'The Christian life',
                            b['licence'], spec_of(b.get('spec') or {})))
        except KeyError:
            continue
    return out


# ------------------------------------------------------------------------------- what a PDF is

def pdf_text(path):
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    from server.htmlbooks import unstamped
    return unstamped(subprocess.run([tool, '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout)


def pdf_info(path):
    tool = shutil.which('pdfinfo') or '/opt/homebrew/bin/pdfinfo'
    out = subprocess.run([tool, str(path)], capture_output=True, text=True).stdout
    return dict(re.findall(r'^([A-Za-z ]+):\s+(.*)$', out, re.M))


def facts(text, info):
    """Title, author, year and the rights line, from the PDF's own record and its copyright page."""
    head = text[:20000]
    year = re.search(r'(?:Copyright|©)\s*(?:©\s*)?((?:1[5-9]|20)\d\d)', head)
    # The book's own line, which starts a line ("Copyright © 1991 by …"), before a Bible's notice quoted above it
    # ("© Copyright The Lockman Foundation 1960, …", "… copyright © 2001 by Crossway Bibles": The Pleasures of
    # God, 2026-12-05).
    rights = re.search(r'^(?:Copyright\s*)?(©\s*(?:1[5-9]|20)\d\d[^\n]{0,120})', head, re.M) or re.search(r'(©[^\n]{0,120})', head)
    return {'title': (info.get('Title') or '').strip(), 'author': (info.get('Author') or '').strip(),
            'year': year[1] if year else '', 'rights': re.sub(r'\s+', ' ', rights[1]).strip() if rights else ''}


def slug(author, title):
    surname = (re.findall(r"[A-Za-z’'-]+", author) or ['book'])[-1].lower().replace('’', '').replace("'", '')
    words = [w for w in re.findall(r'[a-z0-9]+', title.lower().split(':')[0]) if w not in ('the', 'a', 'an', 'of', 'and')]
    return '-'.join([surname] + words[:4])


# ------------------------------------------------------------------------------- how a PDF reads

def bare_lines(text):
    return [line.replace('\f', '').strip() for line in text.split('\n')]


def body_start(lines):
    """The index of the first line of running prose (past the title pages and the contents)."""
    for i in range(len(lines) - 3):
        run = lines[i:i + 4]
        if all(len(l) > 55 for l in run[:3]) and not any('....' in l for l in run):
            return i
    return 0


def heading_before(lines, i):
    """The nearest heading-like line before line i: the section the prose opens."""
    for k in range(i - 1, max(-1, i - 12), -1):
        line = lines[k]
        if line and len(line) < 80 and not line.endswith(('.', ',', ';')) and not re.fullmatch(r'\d+', line):
            return k
    return None


def nth_of(lines, pattern, index):
    """Which occurrence (1, 2, …) of a line matching `pattern` the line at `index` is."""
    rx = re.compile(pattern)
    return sum(1 for k in range(index + 1) if rx.fullmatch(lines[k]))


FRONT_SKIP = re.compile(r'(?:also by.*|books by.*|title page|copyright.*|dedication|epigraph|contents|table of contents|praise.*|'
                        r'endorsements|cover|half title|about the (?:author|book|publisher)|by the same author|other books.*|'
                        r'map.*|illustrations|list of .*|abbreviations)', re.I)


def letters(text):
    return re.sub(r'[^A-Z]', '', text.upper())


def prose_follows(lines, k, within=6):
    """Whether running prose comes within a few lines after line k (a heading in the text, not in the
    contents, whose entries are followed by more short entries)."""
    seen = 0
    for line in lines[k + 1:]:
        if not line:
            continue
        seen += 1
        if len(line) > 55 and '....' not in line and not re.search(r'\s\d{1,4}$', line):
            return True
        if seen >= within:
            return False
    return False


def opening_line(lines):
    """The line the book's own text starts at: the contents' first real entry where the text has it,
    or else the heading over the first run of prose. (index, start pattern, which occurrence)."""
    top = next((i for i, l in enumerate(lines) if re.fullmatch(r'(?:TABLE OF )?CONTENTS|(?:Table of )?Contents', l)), None)
    if top is not None:
        end = body_start(lines[top:]) + top
        entries = [l for l in lines[top + 1:end] if l and not re.fullmatch(r'[\divxlc .]+', l, re.I) and not FRONT_SKIP.fullmatch(l)]
        for entry in entries[:6]:
            key = letters(re.sub(r'^\d+\.?\s*', '', entry))
            for k in range(top + 1, len(lines)):
                line = lines[k]
                found = letters(line)
                if 4 <= len(found) and len(line) < 90 and key.startswith(found) and (len(found) >= 8 or found == key) \
                        and prose_follows(lines, k):
                    # A heading split over lines ("INTRODUCTION: THREE LEVELS OF THE" / "WORD") starts at its first
                    # line; the contents' wording titles it, and its other line is left out of the text.
                    rest = next((j for j in range(k + 1, min(k + 4, len(lines))) if lines[j]), None)
                    tail = lines[rest] if rest is not None and found != key and key == found + letters(lines[rest]) else None
                    return k, re.escape(line), nth_of(lines, re.escape(line), k), re.sub(r'^\d+\.?\s*', '', entry), tail
    start = body_start(lines)
    k = heading_before(lines, start)
    k = start if k is None else k
    return k, re.escape(lines[k]), nth_of(lines, re.escape(lines[k]), k), None, None


def note_follows(lines, k, within=3):
    """Whether a numbered note comes within a few lines after line k."""
    nonblank = [l for l in lines[k + 1:k + 12] if l][:within]
    return any(re.match(r'\d{1,3}\.? \S', l) for l in nonblank)


def notes_layout(lines, start):
    """Where the endnotes are and how they're numbered: ({notes, notes_end?, chapter_notes?}, the
    notes region's first line or None, how many notes it holds)."""
    marks = [i for i in range(start, len(lines)) if re.fullmatch(r'(?:END ?)?NOTES|(?:End ?)?[Nn]otes', lines[i])]
    if not marks:
        return {}, None, 0
    top = next((i for i in reversed(marks) if any(re.match(r'1\.? \S', l) for l in lines[i + 1:i + 8])), marks[-1])
    # The notes end at a stop (an index, the author's page) or a heading not followed by a note (the
    # acknowledgments), where a chapter's label among the notes is followed by its first note.
    end = next((i for i in range(top + 1, len(lines))
                if re.fullmatch(STOPS, lines[i]) or (re.fullmatch(FRONT_BACK, lines[i]) and not note_follows(lines, i))), len(lines))
    layout = {'notes': re.escape(lines[top])}
    if end < len(lines):
        layout['notes_end'] = re.escape(lines[end])
    numbered = [(i, int(m[1])) for i in range(top + 1, end) for m in [re.match(r'(\d{1,3})\.? \S', lines[i])] if m]
    # Numbered again in each chapter when a 1 follows a higher number under a new label.
    restarts, labels, last = 0, [], 0
    for i, n in numbered:
        if n == 1 and last >= 1:
            restarts += 1
        if n == 1:
            k = i - 1
            while k > top and not lines[k]:
                k -= 1
            if k > top and not re.match(r'\d', lines[k]) and len(lines[k]) < 120:
                labels.append(lines[k])
        last = n
    if restarts and labels:
        layout['chapter_notes'] = '|'.join(re.escape(l) for l in dict.fromkeys(labels))
    count = sum(1 for _, n in numbered)
    return layout, top, count


def candidates(lines):
    """Specs to try for a PDF read by pdftotext (read_pdf_book), and the words its text holds."""
    opening, start_pattern, nth, entry, tail = opening_line(lines)
    notes, notes_top, notes_count = notes_layout(lines, opening)
    stop_at = next((i for i in range(opening + 1, notes_top or len(lines)) if re.fullmatch(STOPS, lines[i])), None)
    body_end = min(i for i in (notes_top, stop_at, len(lines)) if i is not None)
    words = [w for w in NUMBER_WORDS if w in lines[opening:body_end]]
    numbered_words = r'(?:CHAPTER )?(?:' + '|'.join(words) + r')|(?:CHAPTER|Chapter) \d+' if words else None
    chapter_line = r'(?:CHAPTER|Chapter) (?:\d+|[A-Z]+)' \
        if sum(1 for l in lines[opening:body_end] if re.fullmatch(r'(?:CHAPTER|Chapter) (?:\d+|[A-Z]+)', l)) >= 2 else None
    inline = [pattern for pattern, line_rx in (
        (r'(?=(?:CHAPTER|Chapter) \d+[.:]?\s+(.+))(?:CHAPTER|Chapter) (\d+)[.:]?\s+.+', r'(?:CHAPTER|Chapter) \d+[.:]?\s+\S.{2,80}'),
        (r'(.+): Chapter (\d+)', r'.{2,80}: Chapter \d+'),
        (r'(?=\d+\.\s+(.+))(\d+)\.\s+.+', r'\d{1,2}\.\s+[A-Z][^.]{2,70}'))
        if sum(1 for l in lines[opening:body_end] if re.fullmatch(line_rx, l)) >= 3]
    base = {'start': start_pattern, 'pages': True, 'caps': 'title'}
    if nth > 1:
        base['start_nth'] = nth
    if entry:
        base['start_title'] = entry if not entry.isupper() else entry.title()
    if tail:
        base['drop'] = re.escape(tail)
    base.update(notes)
    stop = notes.get('notes_end') or (re.escape(lines[stop_at]) if stop_at is not None and not notes else None)
    if stop:
        base['stop'] = stop
    out = []
    for marks in [{'number': numbered_words}, {'number': chapter_line}] + [{'chapter': c} for c in inline] + [{}]:
        if None in marks.values():
            continue
        for subheads in (CAPS_SUBHEAD, None):
            spec = {**base, **marks, 'headings': FRONT_BACK if marks else FRONT_BACK + '|' + CAPS_SUBHEAD}
            if subheads and marks:
                spec['subheads'] = subheads
            if spec not in out:
                out.append(spec)
    total = len(re.findall(r'\w+', '\n'.join(lines[opening:body_end])))
    return out, total, notes_count


def score(nodes, total_words, notes_expected=0):
    """How well a reading kept the book: its text's words, in sections of a readable size, its notes."""
    sizes = [plain_words(m) for _, _, m in nodes]
    if not nodes or not total_words:
        return 0.0, {}
    kept = sum(sizes)
    ratio = kept / total_words
    ratio = ratio if ratio <= 1.05 else max(0.0, 2.1 - ratio)  # far more words than the text: contents or notes read as text
    big = [s for s in sizes if s >= 150]
    median = sorted(sizes)[len(sizes) // 2]
    shape_ok = 3 <= len(big) <= 250 and 150 <= median <= 25000
    notes = sum(m.count('<note>') for _, _, m in nodes)
    tiny = sum(1 for s in sizes if s < 40) / len(sizes)
    found = min(1.0, notes / notes_expected) if notes_expected else 1.0
    value = min(ratio, 1.0) * (1.0 if shape_ok else 0.35) * (1 - 0.5 * tiny) * (0.7 + 0.3 * found)
    return value, {'sections': len(nodes), 'words': kept, 'kept': round(ratio, 3), 'median': median, 'notes': notes,
                   'notes_expected': notes_expected}


def detect(path, log=print):
    """The best reading of a PDF: (spec, nodes, report). Tries read_pdf_book's settings; a printer's
    PDF that reads poorly that way is reported, to be profiled by its fonts (the skill says how)."""
    from server import htmlbooks
    lines = bare_lines(pdf_text(path))
    specs, total, notes_expected = candidates(lines)
    best = (0.0, None, None, {})
    for spec in specs:
        try:
            nodes = htmlbooks.read_pdf_book(path, spec_of(spec))
        except Exception as error:  # a setting that doesn't fit this book
            log(f'  (a reading failed: {error})')
            continue
        value, report = score(nodes, total, notes_expected)
        # Chapter marks found (a number or "Chapter N") beat headings guessed from capitals.
        value *= 1.05 if ('number' in spec or 'chapter' in spec) else 1.0
        if value > best[0]:
            best = (value, spec, nodes, report)
    return best[1], best[2], {**best[3], 'score': round(best[0], 3), 'total': total}
