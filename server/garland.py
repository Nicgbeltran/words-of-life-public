"""Tony Garland's commentary on Revelation, A Testimony of Jesus Christ (SpiritAndTruth.org), as the
commentary `garland` in library.sqlite3, with its topical studies as the dictionary `garland-topics`.

SpiritAndTruth.org's terms (spiritandtruth.org/spirit/copying.htm): "The commentary on the Book of
Revelation entitled A Testimony of Jesus Christ may be freely copied (or translated) and distributed
without other modifications for either noncommercial or commercial use. However, certain diagrams
and images within the commentary which appear by special permission may not be extracted for use in
derivative works." So its words are kept as written, from the HTML edition (one ZIP,
TestimonyOfJesusChrist.html.zip, under `Garland/` in the downloads, unpacked into `Garland/html/`):

- each verse's commentary (the chapters' sections, "3.2.1 - Revelation 2:1") is a comment on its
  verse, its endnotes after it ("[1] Colin J. Hemer, …");
- the preface and the introduction (its date, author, interpretive systems, structure…) are the
  book's introduction;
- the topical studies (Babylon, the Millennium, the Rapture, the Temple…) are articles, each on
  the passages it cites.

Its pictures and diagrams aren't carried (the library holds text): a figure's caption goes with it.
Its Scripture quotations (NKJV unless marked, by its publishers' permission) stay inside the work,
and nothing here is a Bible text. Left out: the contents, indexes, glossary, bibliography, list of
figures and revision history (the apparatus of the web edition).
"""
import html
import re
from pathlib import Path

from server.utley import paragraphs

SOURCE = 'garland'
TOPICS = 'garland-topics'
NAME = 'Tony Garland: A Testimony of Jesus Christ (Revelation)'
SHORT = 'Garland'
FOLDER = 'Garland'
ZIP = 'Garland/TestimonyOfJesusChrist.html.zip'
URL = 'https://spiritandtruth.org/download/revelation/TestimonyOfJesusChrist.html.zip'
DOWNLOADS = {ZIP: URL}
LICENCE = ('© 2004–2026 Tony Garland (SpiritAndTruth.org): “Anyone may reproduce and distribute unmodified or translated '
           'copies of this commentary in any media provided that this copyright notice is retained in full” (its copyright '
           'page, kept in full in its introduction); “may be freely copied (or translated) and distributed without other '
           'modifications for either noncommercial or commercial use” (spiritandtruth.org/spirit/copying.htm). Its words '
           'kept as written, from the HTML edition of 9 May 2026, its NKJV and other quotations inside the work; its '
           'pictures and diagrams (some by special permission) are not carried')
PREFACE = ['preface/copyright.html', 'preface/acknowledgments.html', 'preface/permission.html', 'preface/author.html',
           'preface/abbreviations.html']
INTRO = ['intro/course.html', 'intro/introduction.html', 'intro/audience.html', 'intro/themes.html',
         'intro/antisupernatural.html', 'intro/genre.html', 'intro/symbols.html', 'intro/style.html', 'intro/author.html',
         'intro/canon.html', 'intro/date.html', 'intro/systems.html', 'intro/parallels.html', 'intro/structure.html']
VERSE = re.compile(r'Revelation\s+(\d{1,2}):(\d{1,2})(?:\s*[-–]\s*(\d{1,2}))?')
HEADING = re.compile(r'<(h[2-6])\b[^>]*>(.*?)</\1>', re.S | re.I)


def root(folder):
    return Path(folder) / FOLDER / 'html' / 'htm'


def unpack(folder):
    """Unpacks the ZIP into Garland/html once (the pages read from there)."""
    import zipfile
    archive = Path(folder) / ZIP
    target = Path(folder) / FOLDER / 'html'
    if archive.exists() and not (target / 'htm' / 'chapters').exists():
        with zipfile.ZipFile(archive) as z:
            for name in z.namelist():
                # Only the edition's own pages and pictures, nowhere outside its folder.
                if name.startswith('htm/') and '..' not in name:
                    z.extract(name, target)
    return target.exists()


def clean(text):
    """A page's text without its navigation, scripts, Bible and audio buttons, contents tables
    and pictures; its endnote marks as "[1]"."""
    for nav in re.finditer(r'</form>', text):
        text = text[nav.end():]
        break
    text = re.split(r'<hr>\s*<form\b|<p class="h2">\s*Notes\s*</p>', text, maxsplit=1, flags=re.I)[0]
    text = re.sub(r'<(script|style|cite)\b.*?</\1>', '', text, flags=re.S | re.I)
    text = re.sub(r'<center>\s*<table class="table".*?</table>\s*</center>', '', text, flags=re.S | re.I)
    text = re.sub(r'<div class="nobreak"[^>]*>(.*?)</div>', lambda m: ''.join(re.findall(r'<p class="caption">.*?</p>', m[1], re.S)),
                  text, flags=re.S | re.I)
    text = re.sub(r'<img\b[^>]*>', '', text, flags=re.I)
    text = re.sub(r'<a\b[^>]*>\s*‣\s*</a>', '', text)  # the web edition's arrow to its own section
    return re.sub(r'<a\b[^>]*href="#(\d+)E"[^>]*>\s*<span class="endnoteref">\s*<sup>(\d+)</sup>\s*</span>\s*</a>',
                  r'[\2]', text, flags=re.I)


def endnotes(text):
    """{mark: note} of a page's notes, by the number each is cited with."""
    notes = {}
    part = re.split(r'<p class="h2">\s*Notes\s*</p>', text, maxsplit=1, flags=re.I)
    if len(part) < 2:
        return notes
    for m in re.finditer(r'<p class="endnote">\s*<a\b[^>]*name="(\d+)E"[^>]*>\s*<span class="endnoteref">\s*<sup>(\d+)</sup>'
                         r'\s*</span>\s*</a>(.*?)</p>', part[1], re.S | re.I):
        words = ' '.join(paragraphs(re.sub(r'<a\b[^>]*>\s*‣\s*</a>', '', m[3])))
        if words:
            notes[m[2]] = f'[{m[2]}] {words}'
    return notes


def with_notes(words, notes):
    cited = list(dict.fromkeys(re.findall(r'\[(\d+)\]', words)))
    kept = [notes[n] for n in cited if n in notes]
    return words + ('\n\nNotes\n\n' + '\n\n'.join(kept) if kept else '')


def heading_text(markup):
    return ' '.join(html.unescape(re.sub(r'<[^>]+>', '', markup)).split())


def sections(text, notes=True):
    """[(heading, words)] of a page, cut at its headings, each with its endnotes (or without:
    `notes=False`, for the caller to join sections first)."""
    found = endnotes(text) if notes else {}
    body = clean(text)
    cuts = list(HEADING.finditer(body))
    out = []
    if cuts and paragraphs(body[:cuts[0].start()]):
        out.append(('', '\n\n'.join(paragraphs(body[:cuts[0].start()]))))
    for i, m in enumerate(cuts):
        end = cuts[i + 1].start() if i + 1 < len(cuts) else len(body)
        out.append((heading_text(m[2]), '\n\n'.join(paragraphs(body[m.end():end]))))
    return [(h, with_notes(w, found) if w else w) for h, w in out]


def read_page(path):
    return path.read_text(encoding='utf-8', errors='replace')


def commentary(folder):
    """(rows, introduction, {chapter: overview}) or None when the edition isn't downloaded."""
    unpack(folder)
    base = root(folder)
    if not (base / 'chapters').exists():
        return None
    rows, overviews = [], {}
    for chapter in range(1, 23):
        path = base / 'chapters' / f'{chapter:02}.html'
        if not path.exists():
            continue
        page = read_page(path)
        notes = endnotes(page)
        pending, verses = [], []
        for head, words in sections(page, notes=False):
            m = VERSE.search(head)
            text = '\n\n'.join(x for x in (head, words) if x)
            if m and not head.startswith(f'3.{chapter} '):  # a verse's section, not the chapter's heading
                last = int(m[3]) if m[3] else int(m[2])
                verses.append([int(m[1]), int(m[2]), last, text])
            elif verses:  # a sub-section of the verse ("3.3.10.1 - Earth Dwellers")
                verses[-1][3] += '\n\n' + text
            else:
                pending.append(text)
        rows += [(SOURCE, 'Revelation', c, v, last, with_notes(text, notes)) for c, v, last, text in verses]
        overview = with_notes('\n\n'.join(p for p in pending if p and not re.fullmatch(r'3\.\d+ - Revelation \d+', p)), notes)
        if overview:
            overviews[chapter] = overview
    intro = []
    for name in PREFACE + INTRO:
        path = base / name
        if path.exists():
            intro += ['\n\n'.join(x for x in s if x) for s in sections(read_page(path))]
    return rows, '\n\n'.join(p for p in intro if p), overviews


def topics(folder):
    """(key, title, text) for each topical study, in its order (4.1, 4.2…)."""
    base = root(folder) / 'topics'
    found = []
    for path in base.glob('*.html') if base.exists() else []:
        parts = sections(read_page(path))
        if not parts:
            continue
        head = parts[0][0]
        m = re.match(r'4\.(\d+) - (.+)$', head)
        title = m[2] if m else head
        text = '\n\n'.join('\n\n'.join(x for x in s if x) for s in ([('', parts[0][1])] + parts[1:]))
        found.append((int(m[1]) if m else 99, f'topics/{path.name}', title, text))
    return [(k, t, x) for _, k, t, x in sorted(found)]


def load(db, folder, log, order=210, group=('On single books', 4)):
    """The commentary and its topical studies in the library (server.library.load calls it)."""
    folder = Path(folder)
    found = commentary(folder)
    if not found:
        return 0
    rows, intro, overviews = found
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    if intro:
        db.execute('INSERT INTO intros VALUES(?,?,?)', (SOURCE, 'Revelation', intro))
    db.executemany('INSERT INTO chapter_intros VALUES(?,?,?,?)', [(SOURCE, 'Revelation', c, t) for c, t in overviews.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'commentary', NAME, SHORT, LICENCE, len(rows), order))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, *group))
    log(f'{NAME}: {len(rows):,} comments, its introduction ({len(intro.split()):,} words)')
    from server.stem import references, written
    counts, verses = written(folder)
    articles = refs = 0
    for key, title, text in topics(folder):
        cited = references(text, counts, verses)
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)', (TOPICS, key, title, text, len(cited)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in cited])
        articles += 1
        refs += len(cited)
    if articles:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (TOPICS, 'dictionary', 'Tony Garland’s topical studies on Revelation', 'Garland', LICENCE, articles, order + 1))
        log(f'Garland’s topical studies: {articles} articles, {refs:,} references')
    return 1 + bool(articles)
