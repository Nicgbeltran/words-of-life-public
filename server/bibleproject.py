"""BibleProject's podcast transcripts as books in books.sqlite3 (lane content-bibleproject): a book a
series, each episode a top-level section, the episode's timed parts ("Shalom as Well-Being and the Prince
of Shalom (15:15—29:20)") the sections within it, each speaker's turn a paragraph. Every passage spoken in
it ("Deuteronomy chapter 27 verse 5", "Isaiah chapter 9 verses 6 through 7", a bare "verse 7" after a
named chapter) is heard by server/spoken.py and marked up where it is said, so Everything lists the
episode on the verses it reads and opens it at that paragraph.

The author, 2026-11-29: "Add all the transcripts of bible project to the app. Start with the 4 new ones
for advent". BibleProject's Terms of Use (bibleproject.com/terms, read 2026-11-29) grant "a limited,
revocable … license to make personal, non-commercial use of the Services and Content" and allow
transcripts in "a private AI assistant available only to you", but not "bulk or systematic collection
of our library" without a written agreement: the rest comes through their Open Access library
(open.bibleproject.com), series by series. Its words are kept unchanged (no edits: their terms bar
altered Content), out of Git, tests, exports and the public edition (its licence says non-commercial).

Read with poppler's `pdftohtml -xml`, which keeps the "fi" ligatures `pdftotext` turns into spaces in
some of their PDFs ("Rede nition") and the italics of the Hebrew and Greek words (ahav, agape). Lines
are joined into paragraphs by the gap above them; the page numbers, the PDF's own title line
("[Advent E2 Transcript]") and the musical breaks are left out. Their transcripts changed over ten years, and
each layout reads the same way: the front matter before the first speaker (2015–2020's title, date, length and
"Speakers in the audio file"), the lines a page repeats at its head or foot (the episode's name, "Page 3 of 30")
and a speaker's name on a line of its own ("Jon:", "Jon (00:05):", Rev.com's "Speaker 1:") put before the
words it introduces.

The podcast series come from BibleProject's Open Access library (open.bibleproject.com, which the author signed up
for on 2026-11-30): `bibleproject_library.json` beside this file lists each series with a transcript, its
episodes in the order released, and where each transcript is (metadata only).
"""
import html
import json
import re
import shutil
import subprocess
from pathlib import Path

# server.library and server.spoken are imported where used: library loads books.py, which loads this.

FOLDER = 'BibleProject'
AUTHOR = 'BibleProject'
SITE = 'https://bibleproject.com'
LICENCE = ('© {year} BibleProject (bibleproject.com): its Terms of Use grant “a limited, revocable … license to make '
           'personal, non-commercial use of the Services and Content” and allow transcripts in “a private AI assistant '
           'available only to you” (read 2026-11-29). Its transcripts, unchanged; the author’s private study only, '
           'never shared or sold. Credited as BibleProject asks: “{credit}”')
# BibleProject's own credit line, word for word: they asked for it "where resources are featured" when the author
# wrote to them (support reply, 2026-11-30). Every episode opens with it, and the licence quotes it.
# The link at the top of each episode to its page on bibleproject.com (lane listen-links), named for the
# site so it isn't taken for Aa › Listen (the app's own voice); its series' page when that's where it goes.
LISTEN = 'Listen on bibleproject.com'
LISTEN_SERIES = 'The series on bibleproject.com'
CREDIT = ('BibleProject is the author and owner of this content. To find more BibleProject resources, visit '
          'bibleproject.com.')
# The series: (book id, title, year, books.py group, [(file, episode title, page on bibleproject.com, PDF URL)]).
ADVENT_PDF = 'https://d1bsmz3sdihplr.cloudfront.net/media/explore-v2/Word%20Studies/adventvisualpodcast/'
SERIES = [
    ('bibleproject-advent', 'Advent: Hope, Peace, Joy, Love', '2026', 'Christ and the Gospels', [
        ('advent-visual-podcast-e1-transcript.pdf', 'Hope: Waiting, Stretching, and Trusting', '/videos/visual-podcast-hope/',
         ADVENT_PDF + 'advent-visual-podcast-e1-transcript.pdf'),
        ('advent-visual-podcast-e2-transcript.pdf', 'Peace: Wholeness, Completion, and Flourishing', '/videos/visual-podcast-peace/',
         ADVENT_PDF + 'advent-visual-podcast-e2-transcript.pdf'),
        ('advent-visual-podcast-e3-transcript.pdf', 'Joy: Responding to God’s Goodness', '/videos/visual-podcast-joy/',
         ADVENT_PDF + 'advent-visual-podcast-e3-transcript.pdf'),
        ('advent-visual-podcast-e4-transcript.pdf', 'Love: God’s Gift and Our Calling', '/videos/visual-podcast-love/',
         ADVENT_PDF + 'advent-visual-podcast-e4-transcript.pdf'),
    ]),
]
SERIES = [(bid, title, year, group, [(file, name, SITE + page, url) for file, name, page, url in episodes])
          for bid, title, year, group, episodes in SERIES]
LIBRARY = json.loads(Path(__file__).with_name('bibleproject_library.json').read_text(encoding='utf-8'))
OPEN_ACCESS = 'https://open.bibleproject.com/en/'
# An episode's page is where its Listen link goes (lane listen-links): its page on bibleproject.com, with
# BibleProject's player, or its series' page there when the match wasn't certain (`listen` in the JSON).
SERIES += [(s['id'], s['title'], s['year'], s['group'],
            [(e['file'], e['title'], e['listen'], e['url']) for e in s['episodes']])
           for s in LIBRARY['series']]
RELEASED = {Path(e['file']).name: e['released'] for s in LIBRARY['series'] for e in s['episodes']}
DOWNLOADS = {f'{FOLDER}/{file}': url for *_, episodes in SERIES for file, _, _, url in episodes}
EPISODES = {Path(file).name: (title, page) for *_, episodes in SERIES for file, title, page, _ in episodes}
BOOK_IDS = {bid for bid, *_ in SERIES}

TIME = r'\d{1,2}:\d{2}(?::\d{2})?'
PART = re.compile(rf'^\[(.+?)\s*\(({TIME})\s*[—–-]\s*({TIME})\)\]$')
BREAK = re.compile(r'^\[(?:musical break|music|break)\b[^\]]*\]$', re.I)
TITLE_LINE = re.compile(r'^\[[^\]]*\btranscript\]$', re.I)
# A speaker's name: "Tim:", "Jon Collins:", "Jon and Tim:", Rev.com's "Speaker 1:", 2025's "Jon (00:05):".
SPEAKER = re.compile(r"^[A-Z][\w.’'-]*(?: (?:[A-Z][\w.’'-]*|\d{1,2}|and|&)){0,3}(?: \(\d{1,2}(?::\d{2}){1,2}\))?:(?=\s|$)")
LABEL_ONLY = re.compile(SPEAKER.pattern + r'\s*$')
# The front matter's own labels, never a speaker.
FRONT = re.compile(r'^(?:Podcast Date|Speakers? in the audio file|Transcript by|Video Transcript)\b', re.I)
# Words a line can start with before a colon that never name a speaker ("Hebrew: ruakh").
NOT_SPEAKERS = {'Hebrew', 'Greek', 'Aramaic', 'Latin', 'English', 'Note', 'Translation', 'Question', 'Answer'}
FRONT_WORDS = 300  # front matter is short: a first speaker further in than this means the talk has none
FOLIO = re.compile(r'^(?:Page \d+ of \d+|\d{1,3})$', re.I)
STAGE = re.compile(r'^\[[^\]]+\]$')  # "[Laughter]", "[Jon laughs]"
WORDS_PER_SECOND = 2.5  # how fast they talk, to give spoken.py the times it keeps a named chapter by


def books():
    """The series as books.py entries: (id, files, title, author, written, group, licence)."""
    return [(bid, tuple(f'{FOLDER}/{file}' for file, *_ in episodes), title, AUTHOR, year, group, LICENCE.format(year=year, credit=CREDIT))
            for bid, title, year, group, episodes in SERIES]


# ----------------------------------------------------------------------------- the PDF's lines

TEXT = re.compile(r'<text top="(\d+)" left="(\d+)" width="(\d+)" height="(\d+)"[^>]*>(.*?)</text>', re.S)


def pdf_pages(path):
    """The XML poppler's pdftohtml makes of a PDF (one string)."""
    tool = shutil.which('pdftohtml') or '/opt/homebrew/bin/pdftohtml'
    return subprocess.run([tool, '-xml', '-i', '-q', '-stdout', '-enc', 'UTF-8', str(path)],
                          capture_output=True, check=True, text=True).stdout


def runs_of(fragment):
    """[(text, italic)] of one <text> element's inner XML (<i>, <b> and <a> inside it)."""
    out = []
    for piece in re.split(r'(<i>.*?</i>)', fragment, flags=re.S):
        if not piece:
            continue
        italic = piece.startswith('<i>')
        text = html.unescape(re.sub(r'<[^>]+>', '', piece))
        if text:
            out.append((text, italic))
    return out


def lines_of(xml):
    """[(page, top, height, [(text, italic)])] in reading order: a page's <text> elements on one line (a
    change of font splits a line) joined, left to right; the page number at its foot left out."""
    out = []
    for number, page in enumerate(re.split(r'<page\b', xml)[1:], 1):
        height = re.match(r'[^>]*height="(\d+)"', page)
        page_height = int(height[1]) if height else 1188
        items = [(int(t), int(l), int(w), int(h), inner) for t, l, w, h, inner in TEXT.findall(page)]
        items = [i for i in items if not (re.fullmatch(r'\s*\d{1,3}\s*', html.unescape(re.sub(r'<[^>]+>', '', i[4])))
                                          and i[0] > page_height * 0.85)]
        rows = []
        for item in sorted(items, key=lambda i: (i[0], i[1])):
            if rows and abs(rows[-1][0][0] - item[0]) <= 4:
                rows[-1].append(item)
            else:
                rows.append([item])
        for row in rows:
            row.sort(key=lambda i: i[1])
            runs, end = [], None
            for top, left, width, h, inner in row:
                pieces = runs_of(inner)
                if runs and pieces and end is not None and left - end > 2 and not runs[-1][0].endswith(' ') \
                        and not pieces[0][0].startswith((' ', ',', '.', ';', ':', '?', '!', '’', '”', ')')):
                    runs.append((' ', False))
                runs += pieces
                end = left + width
            out.append((number, row[0][0], max(i[3] for i in row), runs, page_height))
    return out


def unfurnished(lines):
    """The lines without what a page repeats at its head or foot (the episode's name and code, its date, "Page 3
    of 30", a folio): a line in the top or bottom eighth of three or more pages (a third of them), its digits
    aside, and any "Page N of M". A speaker's name standing alone ("Jon (00:05):") is never one, however often a
    page starts with it."""
    pages = len({line[0] for line in lines})
    key = lambda runs: re.sub(r'\d+', '#', plain(runs).strip()).lower()
    edge = lambda top, height: top < height * 0.12 or top > height * 0.88
    seen = {}
    for page, top, _, runs, height in lines:
        if edge(top, height):
            seen.setdefault(key(runs), set()).add(page)
    repeated = {k for k, on in seen.items() if pages >= 4 and len(on) >= max(3, pages * 0.3)}
    return [line for line in lines if not FOLIO.match(plain(line[3]).strip())
            and not (edge(line[1], line[4]) and key(line[3]) in repeated and not LABEL_ONLY.match(plain(line[3]).strip()))]


def speaker(text):
    """The name a line starts with ("Jon" for "Jon (00:05): …"), or None."""
    m = SPEAKER.match(text.strip())
    if not m or FRONT.match(text.strip()):
        return None
    name = re.sub(r'\s*\([^)]*\)', '', m[0][:-1]).strip()
    return None if name in NOT_SPEAKERS else name


def speakers(lines):
    """The names the transcript's speakers go by: those starting many lines (a twentieth as many as the most
    used, two at least), so a title like "Luke E4: Jesus, Rebels, & Resurrection" isn't one; a talk with one
    name said once (Exploring My Strange Bible's "Tim:") keeps that one."""
    from collections import Counter
    counts = Counter(n for n in (speaker(plain(line[3])) for line in lines) if n)
    if not counts:
        return set()
    top = max(counts.values())
    return {n for n, c in counts.items() if c >= max(2, top * 0.05)} or {counts.most_common(1)[0][0]}


def plain(runs):
    return ''.join(text for text, _ in runs)


def paragraphs_of(lines, names=None):
    """[[(text, italic)]] paragraphs: a line opens one after a gap wider than the lines' usual spacing, when it
    starts with one of the speakers' `names` (2025's layout has no wider gap between turns), or at the top of a
    page when it starts a turn ("Tim: …") or is in brackets."""
    names = names if names is not None else speakers(lines)
    gaps = [b[1] - a[1] for a, b in zip(lines, lines[1:]) if a[0] == b[0] and b[1] > a[1]]
    # The spacing of lines within a paragraph: the smallest gap seen more than once (a paragraph's gap is wider).
    usual = min((g for g in set(gaps) if gaps.count(g) > 1), default=min(gaps, default=24))
    out, last = [], None
    for page, top, height, runs, _ in lines:
        text = plain(runs).strip()
        if not text:
            continue
        if speaker(text) in names:
            opens = True
        elif last and page == last[0]:
            opens = top - last[1] > usual * 1.3
        else:
            opens = not out or bool(SPEAKER.match(text) or text.startswith('['))
        if opens:
            out.append(list(runs))
        else:
            if not plain(out[-1]).endswith(('-', '—', ' ')):
                out[-1].append((' ', False))
            out[-1] += runs
        last = (page, top)
    return [tidy(p) for p in out]


def tidy(runs):
    """A paragraph's runs with neighbours in one style merged and its spaces single."""
    merged = []
    for text, italic in runs:
        if merged and merged[-1][1] == italic:
            merged[-1] = (merged[-1][0] + text, italic)
        else:
            merged.append((text, italic))
    out = [(re.sub(r'\s+', ' ', text), italic) for text, italic in merged]
    if out:
        out[0] = (out[0][0].lstrip(), out[0][1])
        out[-1] = (out[-1][0].rstrip(), out[-1][1])
    return [r for r in out if r[0]]


# ----------------------------------------------------------------------------- Scripture

def verse_counts(folder):
    """{(book, chapter): verses} for spoken.py, from the KJV downloaded with the translations (the same
    numbers the books' references are checked by); {} when it isn't there."""
    from server import library
    counts = library.kjv_counts(folder) or {}
    return {(book, i): n for book, chapters in counts.items() for i, n in enumerate(chapters, 1)}


def osis(book, chapter, verse, last):
    from server import library
    code = next((o for o, name in library.OSIS.items() if name == book), None)
    if not code:
        return None
    if verse is None:
        return f'{code}.{chapter}'
    return f'{code}.{chapter}.{verse}' + (f'-{code}.{chapter}.{last}' if last else '')


def heard(paragraphs, counts, verses=None):
    """{paragraph index: [(words as spoken, osisRef)]} for the passages spoken in one part, the first time
    each is said in it. With `verses` ((book, chapter) → {verse: NASB95 text}), a verse named by its number
    alone ("verse 16") counts only where it is read around it, as for the vault's YouTube transcripts: Tim
    says "Verse four" reading Deuteronomy 11:1, which isn't 10:4."""
    from server import spoken
    segments, starts, at = [], {}, 0.0
    for i, runs in enumerate(paragraphs):
        text = plain(runs)
        length = max(len(text.split()), 1) / WORDS_PER_SECOND
        segments.append((at, at + length, text))
        starts[at] = i
        at += length
    found = {}
    for (book, chapter, verse, seconds, last), words in spoken.heard(tuple(segments), counts, None, None, verses):
        ref = osis(book, chapter, verse, last)
        if ref and seconds in starts:
            found.setdefault(starts[seconds], []).append((words, ref))
    return found


def span_of(text, words, taken):
    """(start, end) of the words spoken.py heard (its numbers written as digits) in the paragraph's own text."""
    pattern = r'\s+'.join(re.sub(r'\\?\d+', r'(?:\\d+|[A-Za-z]+(?:[\\s-]+[A-Za-z]+){0,3}?)', re.escape(w))
                          for w in words.split())
    for m in re.finditer(pattern, text, re.I):
        if not any(a < m.end() and m.start() < b for a, b in taken):
            return m.span()
    return None


def markup(runs, refs=()):
    """A paragraph as markup: its italics kept, and each passage heard wrapped in a <reference> where it is
    said (one not found in the words is kept as an empty one at the end, so the verse still lists it)."""
    text = plain(runs)
    spans, taken = [], []
    for words, ref in refs:
        span = span_of(text, words, taken)
        if span:
            taken.append(span)
            spans.append((*span, ref))
        else:
            spans.append((len(text), len(text), ref))
    spans.sort()
    cuts = sorted({0, len(text)} | {a for a, _, _ in spans} | {b for _, b, _ in spans}
                  | {sum(len(t) for t, _ in runs[:i]) for i in range(len(runs) + 1)})
    styles = []
    pos = 0
    for t, italic in runs:
        styles.append((pos, pos + len(t), italic))
        pos += len(t)
    out = []
    for a, b in zip(cuts, cuts[1:]):
        piece = html.escape(text[a:b], quote=False)
        if any(s <= a < e and italic for s, e, italic in styles):
            piece = f'<i>{piece}</i>'
        out.append((a, b, piece))
    body = ''
    for a, b, piece in out:
        for start, end, ref in spans:
            if start == a and end > start:
                body += f'<reference osisRef="{ref}">'
        body += piece
        for start, end, ref in spans:
            if end == b and end > start:
                body += '</reference>'
    for start, end, ref in spans:
        if start == end:
            body += f'<reference osisRef="{ref}"></reference>'
    return f'<p>{body}</p>'


# ----------------------------------------------------------------------------- an episode

def read_episode(xml, counts, title, page=None, verses=None, released=None):
    """[(depth, title, markup)] of one transcript (pdftohtml's XML): the episode at depth 0, each timed part at
    depth 1 with its times first; an episode with no timed parts is one section."""
    parts, current = [], None
    lines = unfurnished(lines_of(xml))
    names = speakers(lines)
    for runs in turns(paragraphs_of(lines, names), names):
        text = plain(runs)
        if TITLE_LINE.match(text) and current is None and not parts:
            continue
        m = PART.match(text)
        if m and not BREAK.match(text):
            current = {'title': m[1].strip(), 'times': f'{m[2]}–{m[3]}', 'paragraphs': []}
            parts.append(current)
            continue
        if BREAK.match(text):
            continue
        if current is None:
            current = {'title': '', 'times': '', 'paragraphs': []}
            parts.append(current)
        current['paragraphs'].append(runs)
    # "BibleProject · date · Listen on bibleproject.com", the last a link to the episode's page (lane
    # listen-links: BibleProject allows links to its site, never its audio in the app), then their credit.
    named = " · ".join(x for x in ("BibleProject", released) if x)
    label = LISTEN_SERIES if page and '/podcasts/series/' in page else LISTEN
    source = f'<p><i>{named} · </i><a data-out="{html.escape(page)}">{label}</a></p>' if page else ''
    source += f'<p><i>{CREDIT}</i></p>'

    def body(part):
        refs = heard(part['paragraphs'], counts, verses)
        head = f'<p><i>{part["times"]}</i></p>' if part['times'] else ''
        return head + ''.join(markup(runs, refs.get(i, ())) for i, runs in enumerate(part['paragraphs']))

    if len(parts) == 1 and not parts[0]['title']:
        return [(0, title, source + body(parts[0]))]
    nodes = [(0, title, '')]
    for i, part in enumerate(parts):
        nodes.append((1, part['title'] or title, (source if i == 0 else '') + body(part)))
    return nodes


def turns(paragraphs, names=None):
    """The paragraphs from the first speaker (or timed part) on, the front matter before it left out, and a
    speaker's name standing alone joined to the words after it ("Jon:" + "Hey, this is…")."""
    texts = [plain(p) for p in paragraphs]
    names = names if names is not None else {speaker(t) for t in texts} - {None}
    first = next((i for i, t in enumerate(texts) if speaker(t) in names or PART.match(t)), 0)
    if sum(len(t.split()) for t in texts[:first]) > FRONT_WORDS:
        first = 0  # a talk without speakers' names (Exploring My Strange Bible's lectures): keep it all
    out = []
    for runs in paragraphs[first:]:
        if FRONT.match(plain(runs)):
            continue
        if out and LABEL_ONLY.match(plain(out[-1])) and not FRONT.match(plain(out[-1])):
            out[-1] = tidy(out[-1] + [(' ', False)] + runs)
        else:
            out.append(runs)
    return out


VERSE_TEXTS = {}


def read_series(paths):
    """[(depth, title, markup)] of a series: its episodes in order."""
    paths = [Path(p) for p in paths]
    from server import spoken
    home = next((p.parent for p in paths[0].parents if p.name == FOLDER), paths[0].parent.parent) if paths else None
    counts = verse_counts(home) if home else {}
    if 'texts' not in VERSE_TEXTS:  # his NASB95, read only once; without it a bare verse number goes by the chapter named
        VERSE_TEXTS['texts'] = spoken.verse_texts()
    texts = VERSE_TEXTS['texts']
    verses = (lambda book, chapter: texts.get((book, chapter))) if texts else None
    out = []
    for path in paths:
        title, page = EPISODES.get(path.name, (path.stem, None))
        out += read_episode(pdf_pages(path), counts, title, page, verses, RELEASED.get(path.name))
    return out
