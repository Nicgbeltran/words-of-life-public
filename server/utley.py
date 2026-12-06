"""Dr. Bob Utley's commentary, You Can Understand the Bible (Bible Lessons International,
freebiblecommentary.org), and his Special Topics.

The publisher's permission, on every volume: "All rights reserved. Any copies or distribution of
any part of this material must be made available at no cost. Such copies or distribution must give
credit to Dr. Bob Utley and include a reference to www.freebiblecommentary.org". It is a free-use
permission, not public domain: the library credits him and the site on every source row.

- The commentary (`utley`): each chapter page's notes, a note for each passage his printed NASB text
  box introduces ("NASB (UPDATED) TEXT: MATTHEW 5:1-2"), with his phrase-by-phrase notes in it. The
  NASB text itself (The Lockman Foundation's) isn't copied: the app shows NASB95 beside it. What
  comes before the notes (the paragraph divisions of five modern translations, the contextual
  insights) is the chapter's overview, and his discussion questions close it. Each book's
  introduction is its introduction.
- Revelation in two editions, kept apart: the commentary has the 2024 edition (partial
  preterist/idealist, VOL12P), and `utley-revelation-1996` the 1996 one (futurist/idealist, VOL12).
- The Special Topics (`utley-topics`): an article each, with the passages it cites.

Downloaded by `server.opendata` (fetch below), a page at a time with a pause (one small ministry's
site), into `Utley/` of the downloads folder, as the site's paths.
"""
import html
import re
import time
from html.parser import HTMLParser
from pathlib import Path

SITE = 'https://freebiblecommentary.org/'
FOLDER = 'Utley'
PAUSE = 1.5
LICENCE = ('© Bible Lessons International (Dr. Bob Utley, www.freebiblecommentary.org). All rights reserved; free to copy '
           'and distribute at no cost, with credit to Dr. Bob Utley and a reference to www.freebiblecommentary.org (the '
           'publisher’s permission). His NASB text boxes are left out')
INDEXES = ['new_testament_studies/written_commentaries.htm', 'old_testament_studies/written_commentaries.htm']
TOPICS_INDEX = 'special_topics/special_topics.html'


def polite_get(url):
    from server import opendata
    data = opendata.get(url)
    time.sleep(PAUSE)
    return data


def local(folder, path):
    return Path(folder) / FOLDER / path


def page(folder, path):
    """A page of the site, downloaded once."""
    from server import opendata
    target = local(folder, path)
    if not target.exists():
        opendata.save(target, polite_get(SITE + path))
    return target.read_bytes().decode('utf-8', errors='replace')


def links(text):
    """A page's links, as the site's paths (its links use / and \\ alike)."""
    return [h.replace('\\', '/') for h in re.findall(r'href\s*=\s*"([^"#]+)', text, re.I)]


def resolve(base, href):
    """`href` from the page at `base` as a path on the site, or None when it leaves it."""
    if re.match(r'^[a-z]+:', href, re.I):
        return None
    if href.startswith('/'):
        return href.lstrip('/')
    parts = base.split('/')[:-1]
    for bit in href.split('/'):
        if bit == '..':
            parts = parts[:-1]
        elif bit and bit != '.':
            parts.append(bit)
    return '/'.join(parts)


def fetch(folder, log=print):
    """The commentary's volumes (each volume's contents page, its introduction and chapters), then
    the Special Topics: those its index lists and any other the chapters link to."""
    done = local(folder, '.complete')
    if done.exists():
        return log(f'kept {FOLDER}')
    pages, topics = 0, set()
    for index in INDEXES:
        for volume in dict.fromkeys(resolve(index, h) for h in links(page(folder, index))):
            if not volume or not re.search(r'/VOL\w+/VOL\w+\.html$', volume):
                continue
            here = volume.rsplit('/', 1)[0] + '/'
            for path in dict.fromkeys(resolve(volume, h) for h in links(page(folder, volume))):
                # The volume's own pages, beside its contents (VOL06's are VOL06A_01.html, Ephesians,
                # and VOL06B_01.html, Philippians); the site's shared pages aren't the commentary.
                if not path or path == volume or not path.startswith(here) or '/' in path[len(here):] \
                        or not re.match(r'VOL\w*_[\w-]+\.html?$', path[len(here):]):
                    continue
                try:
                    text = page(folder, path)
                except Exception as error:  # a page the contents list but the site hasn't
                    log(f'{path}: {error}')
                    continue
                pages += 1
                topics.update(p for p in (resolve(path, h) for h in links(text)) if p and p.startswith('special_topics/'))
    listed = [resolve(TOPICS_INDEX, h) for h in links(page(folder, TOPICS_INDEX))]
    topics.update(p for p in listed if p and p.startswith('special_topics/') and p.endswith(('.html', '.htm')))
    for path in sorted(topics):
        if path == TOPICS_INDEX or not path.endswith(('.html', '.htm')):
            continue
        try:
            page(folder, path)
        except Exception as error:  # a link to a topic the site no longer has
            log(f'{path}: {error}')
    from server import opendata
    opendata.save(done, b'')
    log(f'{FOLDER}: {pages} commentary pages, {len(topics)} special topics')


# ---------------------------------------------------------------- reading

BLOCK = {'p', 'div', 'blockquote', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'table', 'tr', 'center', 'body', 'dd', 'dt', 'pre'}
UPPER = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'


def roman(n):
    out = ''
    for value, letters in [(10, 'x'), (9, 'ix'), (5, 'v'), (4, 'iv'), (1, 'i')]:
        while n >= value:
            out, n = out + letters, n - value
    return out


class Text(HTMLParser):
    """A page as paragraphs of text: each block on its own, a list item with the number or letter
    the page shows for it (Utley's outlines: `ol class="ua"` A., B.; `la` a., b.; `ur` i., ii.;
    others 1., 2.; `ul` •), a table row's cells side by side (" | ")."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.paragraphs, self.buf, self.lists, self.skip, self.cells = [], [], [], 0, 0
        self.joining = self.last_joined = False

    def flush(self):
        lines = [' '.join(line.split()) for line in ''.join(self.buf).split('\n')]
        text = '\n'.join(line for line in lines if line).strip().strip(' |')
        if text and not re.fullmatch(r'[|\s]*', text):
            # A list's items, and a table's rows, are lines of one paragraph.
            if self.joining and self.paragraphs and self.last_joined:
                self.paragraphs[-1] += '\n' + text
            else:
                self.paragraphs.append(text)
            self.last_joined = self.joining
        self.buf, self.cells, self.joining = [], 0, False

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag in ('script', 'style', 'head', 'title'):
            self.skip += 1
        elif tag == 'br':
            self.buf.append('\n')
        elif tag in ('ol', 'ul'):
            self.flush()
            cls = (attrs.get('class') or '').split()
            kind = 'ul' if tag == 'ul' else 'ua' if 'ua' in cls else 'la' if 'la' in cls else 'ur' if 'ur' in cls else 'ol'
            self.lists.append([kind, int(attrs.get('start') or 1) - 1])
        elif tag == 'li':
            self.flush()
            if self.lists:
                self.lists[-1][1] += 1
                kind, n = self.lists[-1]
                mark = {'ul': '•', 'ua': f'{UPPER[(n - 1) % 26]}.', 'la': f'{UPPER[(n - 1) % 26].lower()}.',
                        'ur': f'{roman(n)}.'}.get(kind, f'{n}.')
                self.buf.append(mark + ' ')
                self.joining = True
        elif tag in ('td', 'th'):
            if self.cells:
                self.buf.append(' | ')
            self.cells += 1
            self.joining = True
        elif tag in BLOCK:
            self.flush()

    def handle_endtag(self, tag):
        if tag in ('script', 'style', 'head', 'title'):
            self.skip = max(0, self.skip - 1)
        elif tag in ('ol', 'ul'):
            self.flush()
            if self.lists:
                self.lists.pop()
        elif tag == 'li' or (tag in BLOCK and tag not in ('td', 'th')):
            self.flush()

    def handle_data(self, data):
        if not self.skip:
            self.buf.append(re.sub(r'\s+', ' ', data))  # the page's line breaks are only its layout


def paragraphs(markup):
    """A stretch of a page as paragraphs, without the site's copyright line at a page's foot."""
    parser = Text()
    parser.feed(markup)
    parser.close()
    parser.flush()
    return [p for p in parser.paragraphs if not re.match(r'^Copyright (?:©|\(c\)) ?\d{4}\s+Bible Lessons International\s*$', p)]


def divisions(table):
    """The table of the paragraph divisions of modern translations, a line for each translation:
    its headings and paragraphs in order ("NRSV: The Sermon on the Mount · (5:1-7:27) · 5:1-2 · …")."""
    rows = []
    for row in re.findall(r'<tr\b[^>]*>(.*?)</tr>', table, re.S | re.I):
        rows.append([' '.join(html.unescape(re.sub(r'<[^>]+>', ' ', c)).replace('\xa0', ' ').split())
                     for c in re.findall(r'<td\b[^>]*>(.*?)</td>', row, re.S | re.I)])
    if not rows:
        return ''
    names, out = rows[0], []
    for i, name in enumerate(names):
        cells = [r[i] for r in rows[1:] if i < len(r) and r[i]]
        if name and cells:
            out.append(f'{name}: ' + ' · '.join(cells))
    return '\n'.join(out)


# Paragraphs every chapter repeats, about how to use a study guide, left out of the overviews.
BOILERPLATE = re.compile(r"^(?:READING CYCLE (?:THREE|3)|FOLLOWING THE ORIGINAL AUTHOR'?S INTENT|This is a study guide commentary|"
                         r'Read the (?:chapter|book|whole|entire)|These discussion questions are provided|'
                         r'(?:1\. )?(?:First|Second|Third|Fourth|Fifth|Sixth) paragraph\b|Etc\.?$|Compare your subject divisions|'
                         r'\* Although they are not inspired, paragraph divisions|In every chapter we must read the Bible first|'
                         r'Note that all technical terms and abbreviations|Copyright (?:©|\(c\)|&copy;))', re.I)
BOX = re.compile(r'<p\b[^>]*class="BibleTextBox"[^>]*>(.*?)</p>', re.S | re.I)
# "NASB (UPDATED) TEXT: MATTHEW 5:1-2", "… REVELATION 8:1-9:21", "… JUDE 1-4", "… II CORINTHIANS 1:1-2",
# and in most Old Testament volumes without the book: "NASB (UPDATED) TEXT: 11:1-3"; Joshua's
# "NASB (UPDATED TEXT): JOSHUA 1:10-11" (once "JOSHUA JOSHUA 1:1-9"); 2 and 3 John's "… TEXT: VERSES 1-3";
# half verses ("16:1-2a", "12:17b-13:6"), a missing colon, a psalm's letter ("119:1-8 (Aleph)").
BOX_HEAD = re.compile(r'TEXT\s*\)?\s*:?\s*(?:(.+?)\s+)?(\d+)(?:\s*:\s*(\d+))?[a-c]?(?:\s*[-–—]\s*(?:(\d+)\s*:\s*)?(\d+)[a-c]?)?'
                      r'\s*(?:\(.*\))?\s*$', re.I)
# A page's heading as a book and chapters: "GENESIS 11", "GENESIS CHAPTER 11:1-32", "1 SAMUEL 3",
# "EXODUS 25-31", "REVELATION 2 - 3 (Futurist/Idealist)", "PSALM 1*", "OBADIAH".
PAGE_HEAD = re.compile(r'^((?:[1-3]|I{1,3})\s+[A-Za-z]+|SONG OF SONGS|[A-Za-z]+)(?:\s+(?:CHAPTERS?\s+)?(\d+)(?::\d+)?'
                       r'(?:\s*[-–—]\s*(\d+)(?::\d+)?)?)?\b', re.I)


def clean(text):
    """A page without the site's navigation, its copyright line and the scripts."""
    text = re.sub(r'<p class="CenterContents".*?</p>', '', text, flags=re.S)
    text = re.sub(r'<p>\s*<span class="style2">\s*Copyright.*?</p>', '', text, flags=re.S | re.I)
    return re.sub(r'<(script|style|head)\b.*?</\1>', '', text, flags=re.S | re.I)


def book_named(name, books):
    """A book from Utley's capitals ("MATTHEW", "II CORINTHIANS", "SONG OF SONGS", "PSALM")."""
    from server.references import find_book, normalize
    name = re.sub(r'^(.+?)\s+\1$', r'\1', name.strip(' *'))  # "JOSHUA JOSHUA"
    if re.fullmatch(r'VERSES?', name, re.I):
        return None
    found = find_book(normalize(name), books)
    return found[0] if found else None


def heading(text):
    m = re.search(r'class="SectionHeader"[^>]*>(.*?)</(?:h1|p)>', text, re.S | re.I)
    return ' '.join(html.unescape(re.sub(r'<[^>]+>', '', m[1])).split()) if m else ''


def page_place(head, books):
    """(book, first chapter, last chapter) a heading names, or None ("PETER, THE MAN")."""
    m = PAGE_HEAD.match(re.sub(r'\s*\(.*?\)\s*', ' ', head).strip())
    book = book_named(m[1], books) if m else None
    if not book:
        return None
    first = int(m[2]) if m[2] else 1
    return book, first, int(m[3]) if m[3] else (first if m[2] else 1)


def introduced(head, books):
    """The book an introduction's heading names ("INTRODUCTION TO THE PSALMS*"); None for one on
    several ("1 AND 2 SAMUEL", "THE PASTORAL LETTERS") or none."""
    m = re.match(r'INTRODUCTION TO\s+(?:THE\s+)?(?:BOOK OF\s+)?(.+)$', head, re.I)
    if not m:
        return None
    name = re.sub(r'\s*\(.*?\)\s*', '', m[1]).strip(' *')
    return None if re.search(r'\b(?:AND|&)\b|LETTERS|EPISTLES', name, re.I) else book_named(name, books)


def overview_text(markup):
    """What comes before a chapter's notes, as text: the paragraph divisions of the translations
    (a line each), then the contextual insights, without the study-guide boilerplate."""
    out = []
    for piece in re.split(r'(<table\b[^>]*class="ParDivTabBorder".*?</table>)', markup, flags=re.S | re.I):
        if piece.lower().startswith('<table'):
            text = divisions(piece)
            if text:
                out.append(text)
        else:
            out += [p for p in paragraphs(piece) if not BOILERPLATE.match(p)]
    return [p for p in out if not re.fullmatch(r'WORD AND PHRASE STUDY', p)]


def chapter_page(text, books, book=None):
    """(heading, chapters it covers, overview paragraphs, [(book, c1, v1, c2, v2, text)]) for one of
    the commentary's chapter pages: the notes after each NASB text box are on that box's verses. A
    box that doesn't name its book is in `book`, or the one the page's heading names."""
    text = clean(text)
    head = heading(text)
    place = page_place(head, books)
    book = (place[0] if place else None) or book
    boxes = list(BOX.finditer(text))
    notes, questions = [], []
    before = text[:boxes[0].start()] if boxes else text
    if not boxes:
        before, questions = split_questions(before)
    for i, m in enumerate(boxes):
        label = html.unescape(re.sub(r'<[^>]+>', '', re.split(r'<br\s*/?>', m[1], maxsplit=1, flags=re.I)[0])).strip()
        found = BOX_HEAD.search(' '.join(label.split()))
        end = boxes[i + 1].start() if i + 1 < len(boxes) else len(text)
        body = text[m.end():end]
        if i + 1 == len(boxes):
            body, questions = split_questions(body)
        named = (book_named(found[1], books) if found and found[1] else None) or book
        if not found or not named:
            # A box that can't be read ("TEXT: CC:VV-VV"): its notes stay with the passage before.
            words = '\n\n'.join(paragraphs(body))
            if words and notes:
                notes[-1] = notes[-1][:5] + (notes[-1][5] + '\n\n' + words,)
            continue
        one_chapter = found[3] is None and dict(books).get(named) == 1
        c1 = 1 if one_chapter else int(found[2])
        v1 = int(found[2]) if one_chapter else int(found[3] or 1)
        c2 = int(found[4]) if found[4] else c1
        v2 = int(found[5]) if found[5] else (v1 if found[3] or one_chapter else 999)
        if one_chapter and found[5]:
            c2, v2 = 1, int(found[5])
        words = '\n\n'.join(paragraphs(body))
        if words:
            notes.append((named, c1, v1, c2, v2, words))
    if notes:
        chapters = sorted({c for _, c1, _, c2, _, _ in notes for c in range(c1, c2 + 1)})
    else:  # a page of contextual insights only (Exodus 25–31)
        chapters = list(range(place[1], place[2] + 1)) if place else []
    overview = [p for p in overview_text(before) + questions if p != head]
    return head, chapters, overview, notes, book


def split_questions(markup):
    """A page's end and its discussion questions (the study-guide preamble left out)."""
    parts = re.split(r'<p\b[^>]*>\s*(?:<[^>]+>\s*)*DISCUSSION QUESTIONS\s*(?:&nbsp;|\s|<[^>]+>)*</p>', markup, maxsplit=1, flags=re.I)
    if len(parts) < 2:
        return markup, []
    return parts[0], ['DISCUSSION QUESTIONS'] + [p for p in paragraphs(parts[1]) if not BOILERPLATE.match(p)]


def volume_pages(folder):
    """{volume folder: [pages]} of the downloaded commentary, the 1996 Revelation (VOL12) apart."""
    root = Path(folder) / FOLDER
    out = {}
    for testament in ('old_testament_studies', 'new_testament_studies'):
        for volume in sorted((root / testament).glob('VOL*')):
            if volume.is_dir():
                out[volume.name] = sorted(volume.glob('VOL*_*.htm*'), key=lambda p: [int(n) if n.isdigit() else n
                                                                                     for n in re.split(r'(\d+)', p.name)])
    return out


def commentary(folder, books, revelation_1996=False):
    """(rows, {book: introduction}, {(book, chapter): overview}) for `utley`, or for
    `utley-revelation-1996` with `revelation_1996`; None when the pages aren't downloaded.

    A note on verses running into the next chapter is kept on each chapter it covers. A page on
    several chapters ("Revelation 2 - 3") gives each its overview; a page of contextual insights
    without notes (Exodus 25–31) is the overview of its chapters. A book's introduction is its
    introduction page or pages (Isaiah has two), after the volume's opening statements or essays
    ("Peter, the Man"). An introduction on several books ("1 and 2 Samuel", "the Pastoral Letters")
    goes with each book of its volume's pages (a volume's pages share a prefix: VOL06A_ is 1
    Corinthians), and one with no heading with the book of its volume."""
    volumes = volume_pages(folder)
    if not volumes:
        return None
    source = 'utley-revelation-1996' if revelation_1996 else 'utley'
    rows, intros, overviews = [], {}, {}
    for volume, pages in volumes.items():
        if (volume == 'VOL12') != revelation_1996:
            continue
        front, of_prefix, last = [], {}, None
        for path in pages:
            text = path.read_bytes().decode('utf-8', errors='replace')
            prefix = path.stem.split('_')[0]
            head = heading(clean(text))
            if 'introduction' in path.stem.lower() or 'opening_statements' in path.stem.lower() or head.upper().startswith('INTRODUCTION'):
                front.append((path, text, head))
                continue
            head, chapters, overview, notes, book = chapter_page(text, books, of_prefix.get(prefix, [None])[-1] or last)
            if not notes and not (chapters and book):
                front.append((path, text, head))  # an essay ("Peter, the Man")
                continue
            last = book or last
            for b in [n[0] for n in notes] or [book]:
                if b and b not in of_prefix.setdefault(prefix, []):
                    of_prefix[prefix].append(b)
            for b, c1, v1, c2, v2, words in notes:
                for c in range(c1, c2 + 1):
                    rows.append((source, b, c, v1 if c == c1 else 1, v2 if c == c2 else 999, words))
            if overview:
                for c in chapters:
                    overviews[((notes[0][0] if notes else book), c)] = '\n\n'.join(([head] if head else []) + overview)
        for path, text, head in front:
            text = clean(text)
            named = introduced(head, books) if head.upper().startswith('INTRODUCTION') else None
            prefix = path.stem.split('_')[0]
            targets = [named] if named else of_prefix.get(prefix) or [b for bs in of_prefix.values() for b in bs][:1]
            body = [p for p in paragraphs(text) if p != head]
            if not body:
                continue
            kind = 'intro' if head.upper().startswith('INTRODUCTION') else 'front'
            for book in targets:
                intros.setdefault(book, {'front': [], 'intro': []})[kind].append('\n\n'.join(([head] if head else []) + body))
    joined = {b: '\n\n'.join(parts['front'] + parts['intro']) for b, parts in intros.items()}
    return rows, joined, overviews


# ---------------------------------------------------------------- Special Topics

TOPICS_LICENCE = LICENCE.replace('. His NASB text boxes are left out', '')


def topic_names(folder):
    """{page: name} from the Special Topics' index, the names as it lists them ("Kingdom of God")."""
    path = local(folder, TOPICS_INDEX)
    if not path.exists():
        return {}
    text = path.read_bytes().decode('utf-8', errors='replace')
    names = {}
    for href, label in re.findall(r'<a href="([^"#]+)"[^>]*>(.*?)</a>', text, re.S | re.I):
        found = resolve(TOPICS_INDEX, href.replace('\\', '/'))
        words = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', label)).split())
        if found and found.startswith('special_topics/') and words and found not in names:
            names[found] = words
    return names


def topics(folder):
    """(key, title, text) for each Special Topic downloaded: its index's name for it (else the
    page's own heading, without "Special Topic:"), then its text."""
    root = local(folder, 'special_topics')
    if not root.exists():
        return
    names = topic_names(folder)
    for path in sorted(root.glob('*.htm*')):
        key = f'special_topics/{path.name}'
        if key == TOPICS_INDEX:
            continue
        text = clean(path.read_bytes().decode('utf-8', errors='replace'))
        own = re.search(r'<h[12]\b[^>]*>(.*?)</h[12]>', text, re.S | re.I)
        head = heading(text) or (' '.join(html.unescape(re.sub(r'<[^>]+>', '', own[1])).split()) if own else '')
        title = names.get(key) or re.sub(r'^SPECIAL TOPIC:\s*', '', head, flags=re.I).strip()
        if title.isupper():
            from server.library import title_case
            title = title_case(title)
        body = paragraphs(text)
        # The page's own heading ("SPECIAL TOPIC: THE GOSPEL") is the article's title.
        while body and (body[0] == head or (body[0].upper().startswith('SPECIAL TOPIC') and len(body[0]) < 160)):
            body = body[1:]
        if title and body:
            yield key, title, '\n\n'.join(body)


def load_topics(db, folder, log, order=40):
    """The Special Topics as a dictionary, each with the passages it cites."""
    from server.stem import references, written
    counts, verses = written(folder)
    articles = refs = 0
    for key, title, text in topics(folder):
        found = references(text, counts, verses)
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)', ('utley-topics', key, title, text, len(found)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in found])
        articles += 1
        refs += len(found)
    if not articles:
        return 0
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('utley-topics', 'dictionary', 'Bob Utley’s Special Topics', 'Utley',
                                                             TOPICS_LICENCE, articles, order))
    log(f'Utley’s Special Topics: {articles:,} articles, {refs:,} references')
    return 1
