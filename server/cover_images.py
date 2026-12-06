"""A cover image for each of the Library's works (lane library-covers, docs/lanes/library-covers.md).

The author, 2026-11-27: "as part of library, grab images for ALL as cover (simply look online if you dont have
one) and make this a routine part of adding books."

    python3 -m server.cover_images            # fetch what's missing, build coverimages.sqlite3, list the misses
    python3 -m server.cover_images fetch --only book:holiness --refetch
    python3 -m server.cover_images build      # only pack the images already fetched
    python3 -m server.cover_images missing    # the works with no cover image, and what was tried

- **Which works**: every work in the Library (server/catalog.works) but his own writing (Mine) and single
  sermons, which keep their drawn label; one picture for each sermon source's card (`from:<source>`).
- **Where a picture comes from**, first found wins, one request at a time at least a second apart, with a
  generic user agent and nothing about the author in any request: a hint's own URL, an ISBN's cover at Open
  Library, an Open Library search by title and author, archive.org's scan of a public-domain work, Wikimedia
  Commons, Google Books' thumbnail. A search result must match the title (and the author's surname, where the
  work has an author) or it counts as a miss, never a guess.
- **Nothing from his vault goes into a search.** A vault work (`vault:…`) and the card of a source of his
  vault's sermons (his church's, a friend's) are fetched only through a hint written by hand (its URL, ISBN,
  or the published title and author to search with); without one they keep their label.
- **Hints** (server/cover_image_hints.json, in Git, metadata only): per work an `isbn`, a better `title` or
  `author` to search with, a direct `url`, `olcover` (an Open Library cover id, for the right edition), `commons` (a Wikimedia Commons file: a publisher's logo for an open
  dataset with no printed edition), `pdf` (his own PDF in the downloads, with `page` for a scanned book's title page), `image` (a picture in the downloads), `archive` (an archive.org identifier), `same` (another work's
  picture: the MacArthur Study Bible's articles share its cover) or `none` (keep the label on purpose).
- **The downloads** go to `<downloads>/Covers/` with covers.json recording each one's provider, URL, query and
  date. Many are copyrighted covers kept for his own use: never in Git, exports, tests or anything published.
- **coverimages.sqlite3** in the data home (derived: delete it to rebuild): `images` (a JPEG at most 400 pixels
  tall, made with macOS's sips) and `covers` (every work id and edition id → its image). The Mac app reads it
  for Show as Covers (Model/CoverImages.swift) and ReferenceSync sends it to the iPad and iPhone.
"""
import argparse
import datetime
import hashlib
import http.client
import json
import os
import re
import shutil
import sqlite3
import struct
import subprocess
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HINTS_FILE = ROOT / 'server/cover_image_hints.json'
DATABASE = 'coverimages.sqlite3'
RECORD = 'covers.json'
HEIGHT = 400
QUALITY = 72
# Generic on purpose: nothing about who runs it (no name, email or machine).
AGENT = 'WordsOfLife-covers/1.0 (private study library; one request at a time)'
SPACING = 1.1
SERMON_PREFIX = 'preached:'
STOP = {'the', 'a', 'an', 'of', 'and', 'on', 'in', 'to', 'for', 'with', 'by', 'from', 'at', 'or', 'its', 'his', 'their',
        'de', 'la', 'le', 'des', 'du', 'et'}


def downloads():
    return Path(os.environ.get('WOL_DOWNLOADS', Path.home() / 'Downloads' / 'Words of Life data'))


def folder(downloads_folder=None):
    return Path(downloads_folder or downloads()) / 'Covers'


def database(home):
    return Path(home) / DATABASE


# ------------------------------------------------------------------------------------------- the works

def targets(works):
    """The works that get a picture, from server.catalog.works' rows: everything but Mine and single sermons,
    plus one card per sermon source (`from:<source>`, as the app's Catalog.foldingSermons names it)."""
    out, sources = [], {}
    for w in works:
        if w['kind'] == 'Mine':
            continue
        if w['id'].startswith(SERMON_PREFIX):
            source = w.get('from')
            if source:
                preachers, private = sources.setdefault(source, (set(), [False]))
                preachers.add(w.get('author') or '')
                private[0] = private[0] or w['id'].startswith(SERMON_PREFIX + 'vault:')
            continue
        out.append(dict(id=w['id'], kind=w['kind'], title=w['title'], author=w.get('author') or '',
                        when=w.get('when') or '', editions=list(w.get('editions') or []),
                        private=w['id'].startswith('vault:')))
    for source, (preachers, private) in sources.items():
        named = [p for p in preachers if p]
        out.append(dict(id='from:' + source, kind='Sermons', title=source, author=named[0] if len(named) == 1 else '',
                        when='', editions=[], private=private[0]))
    return out


def load_hints(path=HINTS_FILE):
    if not Path(path).exists():
        return {}
    return json.loads(Path(path).read_text(encoding='utf-8')).get('works', {})


def load_record(cover_folder):
    path = Path(cover_folder) / RECORD
    if path.exists():
        found = json.loads(path.read_text(encoding='utf-8'))
        found.setdefault('works', {})
        found.setdefault('misses', {})
        return found
    return {'works': {}, 'misses': {}}


def save_record(record, cover_folder):
    path = Path(cover_folder) / RECORD
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix('.tmp')
    tmp.write_text(json.dumps(record, ensure_ascii=False, indent=1, sort_keys=True), encoding='utf-8')
    tmp.replace(path)


# ------------------------------------------------------------------------------------------- matching

def fold(text):
    text = unicodedata.normalize('NFKD', text or '')
    return ''.join(c for c in text if not unicodedata.combining(c)).casefold().replace('’', "'")


def words(text):
    """A title's significant words: lower case, no accents, possessives and stop words gone."""
    found = []
    for w in re.findall(r"[a-z0-9']+", fold(text)):
        w = w.strip("'")
        if w.endswith("'s"):
            w = w[:-2]
        if w and w not in STOP:
            found.append(w)
    return found


def main_title(title):
    """The title to search with: before a colon or a dash, without a parenthesis or a year."""
    t = re.sub(r'\([^)]*\)', ' ', title or '')
    t = re.split(r'\s*[:;—–]\s*|\s+-\s+', t)[0]
    return re.sub(r'\s+', ' ', t).strip(' ,.')


def surnames(author):
    """Each writer's surname ("C. F. Keil and Franz Delitzsch" → keil, delitzsch); empty for no writer."""
    a = re.sub(r'\((?:ed|eds|compiler|trans|translator|editor)\.?\)', ' ', author or '', flags=re.I)
    a = re.sub(r'\b(?:ed|eds)\.', ' ', a)
    names = []
    for part in re.split(r'\s+and\s+|\s*&\s*|\s*,\s*|\s*;\s*', a):
        tokens = [t for t in re.findall(r"[A-Za-zÀ-ÿ'’-]+", part) if len(t) > 1 and t.lower() not in ('jr', 'sr', 'others')]
        if tokens:
            names.append(fold(tokens[-1]).strip("'"))
    return [n for n in names if n]


def own_title(title, author=''):
    """The words that name the work: the main title, or what follows its colon when the main title is only its
    writer's name ("Bonar: Christ and His Church in the Psalms", "Tony Garland: A Testimony of Jesus Christ")."""
    main = main_title(title)
    names = set(words(author)) | set(surnames(author))
    if names and set(words(main)) <= names and ':' in (title or ''):
        return main_title(title.split(':', 1)[1])
    return main


def title_score(ours, theirs, author_known, author=''):
    """How well a found title matches ours, 0–1. With an author to check, our title's words must be in theirs
    (recall), leaving out the writer's own name ("Alexander on Acts" is about Acts), and with fewer than two
    words left both main titles must be nearly the same words; without an author, always the latter (Dice)."""
    a = set(words(own_title(ours, author)))
    if not a:
        return 0.0
    names = set(surnames(author))
    b_all = set(words(theirs))
    b = set(words(main_title(theirs))) or b_all
    if author_known:
        rest = a - names
        if len(rest) >= 2:
            return len(rest & b_all) / len(rest)
        a = rest or a
    return 2 * len(a & b) / (len(a) + len(b))


def author_matches(author, found_authors):
    """Our writer among theirs, by surname: a found name ending in it, or holding it past its first word (never
    "Owen Wister" for John Owen); a writer of one name (Augustine, Jerome) anywhere in theirs."""
    names = surnames(author)
    if not names:
        return True
    single = len(re.findall(r"[A-Za-zÀ-ÿ'’-]+", re.sub(r'\([^)]*\)', ' ', author or ''))) == 1
    for found in found_authors or []:
        tokens = [t.strip("'") for t in re.findall(r"[a-z0-9']+", fold(found))]
        if not tokens:
            continue
        for n in names:
            if tokens[-1] == n or n in tokens[1:] or (single and n in tokens):
                return True
    return False


def acceptable(target, title, found_authors, threshold=0.8):
    known = bool(surnames(target['author']))
    if known and not author_matches(target['author'], found_authors):
        return 0.0
    score = title_score(target['title'], title, known, target['author'] if known else '')
    return score if score >= threshold else 0.0


# ------------------------------------------------------------------------------------------- ISBNs

def valid_isbn(digits):
    if len(digits) == 10:
        if not re.fullmatch(r'\d{9}[\dX]', digits):
            return False
        total = sum((10 - i) * (10 if c == 'X' else int(c)) for i, c in enumerate(digits))
        return total % 11 == 0
    if len(digits) == 13 and digits.isdigit() and digits[:3] in ('978', '979'):
        total = sum(int(c) * (1 if i % 2 == 0 else 3) for i, c in enumerate(digits))
        return total % 10 == 0
    return False


def isbns(text):
    """The valid ISBNs on a copyright page, in the order they appear (ISBN-13 and ISBN-10)."""
    found = []
    for m in re.finditer(r'ISBN(?:-1[03])?[\s:#]*((?:97[89][\s‐-]?)?(?:\d[\s‐-]?){9}[\dXx])', text or '', re.I):
        digits = re.sub(r'[^\dXx]', '', m[1]).upper()
        if valid_isbn(digits) and digits not in found:
            found.append(digits)
    return found


# ------------------------------------------------------------------------------------------- the web

class Web:
    """One request at a time, at least `spacing` seconds apart, with a generic user agent; backs off on 429."""

    # Hosts that refuse to be asked again soon: one refusal and they're left for the rest of the run
    # (Google Books answers 429 to any client without a key).
    IMPATIENT = ('www.googleapis.com',)
    # Hosts that throttle a client naming no contact (Wikimedia asks for one; we send none): asked more slowly.
    SLOW = {'upload.wikimedia.org': 10.0, 'commons.wikimedia.org': 3.0}

    def __init__(self, spacing=SPACING, log=print):
        self.spacing = spacing
        self.last = 0.0
        self.log = log
        self.blocked = set()

    def get(self, url, accept='*/*'):
        host = urllib.parse.urlsplit(url).netloc
        if host in self.blocked:
            return None
        spacing = max(self.spacing, self.SLOW.get(host, 0)) if self.spacing else 0
        for attempt in range(4):
            wait = self.last + spacing - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            self.last = time.monotonic()
            request = urllib.request.Request(url, headers={'User-Agent': AGENT, 'Accept': accept})
            try:
                with urllib.request.urlopen(request, timeout=40) as response:
                    return response.read()
            except urllib.error.HTTPError as e:
                if e.code == 429 and host in self.IMPATIENT:
                    self.log(f'    429 from {host}: leaving it for the rest of this run')
                    self.blocked.add(host)
                    return None
                if e.code in (429, 503) and attempt < 3:
                    pause = 20 * (attempt + 1)
                    self.log(f'    {e.code} from {urllib.parse.urlsplit(url).netloc}: waiting {pause} s')
                    time.sleep(pause)
                    continue
                return None
            except (urllib.error.URLError, TimeoutError, OSError, http.client.IncompleteRead):
                if attempt < 2:
                    time.sleep(5)
                    continue
                return None
            except (http.client.HTTPException, ValueError):  # a malformed answer or URL (a hint with a space)
                return None
        return None

    def json(self, url):
        raw = self.get(url, accept='application/json')
        if not raw:
            return None
        try:
            return json.loads(raw)
        except ValueError:
            return None


def image_kind(data):
    if not data or len(data) < 1500:
        return None
    if data[:3] == b'\xff\xd8\xff':
        return 'jpg'
    if data[:8] == b'\x89PNG\r\n\x1a\n':
        return 'png'
    if data[:6] in (b'GIF87a', b'GIF89a'):
        return 'gif'
    if data[:4] == b'RIFF' and data[8:12] == b'WEBP':
        return 'webp'
    return None


def pixel_size(path):
    try:
        out = subprocess.run(['sips', '-g', 'pixelWidth', '-g', 'pixelHeight', str(path)], capture_output=True, text=True,
                             timeout=60).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    w = re.search(r'pixelWidth:\s*(\d+)', out)
    h = re.search(r'pixelHeight:\s*(\d+)', out)
    return (int(w[1]), int(h[1])) if w and h else None


def spread(path):
    """How much the picture's brightness varies, 0–128 (sips draws it 16 × 24 as a BMP): a blank page or a plain
    binding is under 4, a sparse title page about 7 and up, a printed cover 20 and up."""
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / 'small.bmp'
        try:
            subprocess.run(['sips', '-s', 'format', 'bmp', '--resampleHeightWidth', '24', '16', str(path), '--out', str(out)],
                           capture_output=True, timeout=60)
            data = out.read_bytes()
        except (OSError, subprocess.SubprocessError):
            return None
    try:
        offset = struct.unpack_from('<I', data, 10)[0]
        width, height = struct.unpack_from('<ii', data, 18)
        step = struct.unpack_from('<H', data, 28)[0] // 8
    except struct.error:
        return None
    row = (width * step + 3) // 4 * 4
    values = []
    for y in range(abs(height)):
        for x in range(width):
            i = offset + y * row + x * step
            if i + 2 >= len(data):
                return None
            values.append(0.299 * data[i + 2] + 0.587 * data[i + 1] + 0.114 * data[i])
    if not values:
        return None
    mean = sum(values) / len(values)
    return (sum((v - mean) ** 2 for v in values) / len(values)) ** 0.5


BLANK = 4.0


def usable(path, wide=False, dark=False):
    """A real cover: at least 120 pixels tall (90 for a hint's logo) and shaped like a book or a picture, not a
    strip or a dot. A picture chosen by hand (a publisher's logo for an open dataset) may be wider, and one a hint
    calls `dark` (a plain cloth cover with fine gold lettering, which reads as a blank page) isn't tested for it."""
    size = pixel_size(path)
    if not size:
        return False
    w, h = size
    if not (h >= (90 if wide else 120) and w >= 70 and 0.3 <= w / h <= (3.2 if wide else 2.0)):
        return False
    varies = spread(path)
    return dark or varies is None or varies >= BLANK


# ------------------------------------------------------------------------------------------- providers

def from_url(web, target, hint):
    if hint.get('url'):
        return dict(url=hint['url'], provider=urllib.parse.urlsplit(hint['url']).netloc, query='hint url', wide=True)
    return None


def from_ol_cover(web, target, hint):
    """An Open Library cover chosen by hand (its cover id), for a work whose search found the wrong edition."""
    if hint.get('olcover'):
        return dict(url=f"https://covers.openlibrary.org/b/id/{int(hint['olcover'])}-L.jpg", provider='openlibrary',
                    query=f"cover {hint['olcover']}")
    return None


def from_commons_file(web, target, hint):
    """A Wikimedia Commons file named in a hint ("File:United Bible Societies Logo.svg"), drawn 500 pixels wide (a standard size: Wikimedia refuses others to scripts)."""
    name = hint.get('commons')
    if not name:
        return None
    info = web.json('https://commons.wikimedia.org/w/api.php?' + urllib.parse.urlencode(
        {'action': 'query', 'titles': name, 'prop': 'imageinfo', 'iiprop': 'url', 'iiurlwidth': '500', 'format': 'json'}))
    for page in ((info or {}).get('query') or {}).get('pages', {}).values():
        for ii in page.get('imageinfo') or []:
            url = ii.get('thumburl') or ii.get('url')
            if url:
                return dict(url=url, provider='commons.wikimedia.org', query=name, wide=True,
                            page=ii.get('descriptionurl', ''))
    return None


def local_pdf(target, hint, downloads_folder=None):
    """The work's own PDF in the downloads, when there is one: a hint's `pdf` (relative to the downloads), else a
    book's `Personal/<id>.pdf` or its local-books.json file (his own e-books, server/books.PERSONAL_BOOKS)."""
    base = Path(downloads_folder or downloads())
    if hint.get('pdf'):
        path = base / hint['pdf']
        return path if path.is_file() else None
    wid = target['id']
    if not wid.startswith('book:'):
        return None
    bid = wid[len('book:'):]
    path = base / 'Personal' / f'{bid}.pdf'
    if path.is_file():
        return path
    try:
        listed = json.loads((base / 'local-books.json').read_text(encoding='utf-8'))
    except (OSError, ValueError):
        return None
    for entry in (listed.get('books') if isinstance(listed, dict) else listed) or []:
        if isinstance(entry, dict) and entry.get('id') == bid and entry.get('file'):
            path = base / 'Personal' / entry['file']
            return path if path.is_file() else None
    return None


def from_pdf(web, target, hint):
    """His own copy first (the author: "simply look online if you dont have one"): a picture on this Mac named by a
    hint (`image`, relative to the downloads: a scanned book's title page), else the PDF's first page when that
    page is a cover picture (pdf_cover decides at download), or the page a hint names (`page`)."""
    if hint.get('image'):
        path = Path(downloads()) / hint['image']
        return dict(image=str(path), provider='local', query=hint['image'], url='') if path.is_file() else None
    path = local_pdf(target, hint)
    if not path:
        return None
    return dict(pdf=str(path), page=int(hint.get('page') or 0), provider='pdf', query=path.name, url='',
                dark=bool(hint.get('dark')))


def from_isbn(web, target, hint):
    for isbn in ([hint['isbn']] if isinstance(hint.get('isbn'), str) else hint.get('isbn') or []):
        isbn = re.sub(r'[^\dXx]', '', isbn).upper()
        url = f'https://covers.openlibrary.org/b/isbn/{isbn}-L.jpg?default=false'
        return dict(url=url, provider='openlibrary', query='isbn ' + isbn, fallbacks=[
            dict(url=f'https://covers.openlibrary.org/b/isbn/{i}-L.jpg?default=false', provider='openlibrary', query='isbn ' + i)
            for i in ([hint['isbn']] if isinstance(hint.get('isbn'), str) else hint.get('isbn'))[1:]])
    return None


def from_archive_hint(web, target, hint):
    if hint.get('archive'):
        ident = hint['archive']
        return dict(url=f'https://archive.org/download/{ident}/page/cover_h500.jpg', provider='archive.org',
                    query='archive ' + ident)
    return None


def search_terms(target, hint):
    """The title and author to search with: a hint's, else the work's own (never a vault work's own)."""
    if target.get('private'):
        return hint.get('title') or '', hint.get('author', '')
    title = hint.get('title') or main_title(target['title'])
    author = hint.get('author', target['author'])
    return title, author


def from_open_library(web, target, hint):
    title, author = search_terms(target, hint)
    if not title:
        return None
    check = dict(target, title=hint.get('title') or target['title'], author=author)
    names = surnames(author)
    params = {'title': title, 'fields': 'key,title,subtitle,author_name,cover_i,edition_count', 'limit': '20'}
    if names:
        params['author'] = names[0]
    found = web.json('https://openlibrary.org/search.json?' + urllib.parse.urlencode(params))
    best = best_open_library(check, (found or {}).get('docs', []))
    if not best:
        broad = {'q': f"{title} {names[0] if names else ''}".strip(), 'fields': params['fields'], 'limit': '20'}
        found = web.json('https://openlibrary.org/search.json?' + urllib.parse.urlencode(broad))
        best = best_open_library(check, (found or {}).get('docs', []))
    if best:
        doc = best[1]
        return dict(url=f"https://covers.openlibrary.org/b/id/{doc['cover_i']}-L.jpg", provider='openlibrary',
                    query=f"search {title!r} {names[0] if names else ''}".strip(), matched=doc.get('title', ''),
                    page='https://openlibrary.org' + doc.get('key', ''))
    return None


def best_open_library(check, docs):
    """The best-matching search result with a cover: (score, doc), the most editions among equals."""
    best = None
    for doc in docs:
        if not doc.get('cover_i'):
            continue
        full = doc.get('title', '') + (': ' + doc['subtitle'] if doc.get('subtitle') else '')
        score = max(acceptable(check, doc.get('title', ''), doc.get('author_name')), acceptable(check, full, doc.get('author_name')))
        if score and (best is None or (score, doc.get('edition_count', 0)) > (best[0], best[1].get('edition_count', 0))):
            best = (score, doc)
    return best


def from_archive(web, target, hint):
    title, author = search_terms(target, hint)
    if not title:
        return None
    check = dict(target, title=hint.get('title') or target['title'], author=author)
    names = surnames(author)
    t = ' '.join(w for w in re.findall(r"[A-Za-z0-9]+", fold(title)) if w not in STOP)
    if not t:
        return None
    q = f'title:({t}) AND mediatype:texts' + (f' AND creator:({names[0]})' if names else '')
    params = [('q', q), ('fl[]', 'identifier'), ('fl[]', 'title'), ('fl[]', 'creator'), ('fl[]', 'downloads'),
              ('fl[]', 'sponsor'), ('fl[]', 'scanner'), ('fl[]', 'contributor'),
              ('sort[]', 'downloads desc'), ('rows', '15'), ('output', 'json')]
    found = web.json('https://archive.org/advancedsearch.php?' + urllib.parse.urlencode(params))
    for doc in ((found or {}).get('response') or {}).get('docs', []):
        # A Google scan's first page is Google's notice, not the book's title page.
        if 'google' in fold(json.dumps([doc.get('sponsor'), doc.get('scanner'), doc.get('contributor')])):
            continue
        creators = doc.get('creator') or []
        creators = [creators] if isinstance(creators, str) else creators
        doc_title = doc.get('title') or ''
        doc_title = doc_title[0] if isinstance(doc_title, list) else doc_title
        if acceptable(check, doc_title, creators):
            ident = doc['identifier']
            return dict(url=f'https://archive.org/download/{ident}/page/cover_h500.jpg', provider='archive.org',
                        query=q, matched=doc_title, page='https://archive.org/details/' + ident)
    return None


def from_commons(web, target, hint):
    title, author = search_terms(target, hint)
    if not title:
        return None
    check = dict(target, title=hint.get('title') or target['title'], author=author)
    names = surnames(author)
    query = f'{title} {names[0] if names else ""} title page'.strip()
    params = {'action': 'query', 'list': 'search', 'srsearch': query, 'srnamespace': '6', 'srlimit': '10', 'format': 'json'}
    found = web.json('https://commons.wikimedia.org/w/api.php?' + urllib.parse.urlencode(params))
    for hit in ((found or {}).get('query') or {}).get('search', []):
        name = hit.get('title', '')
        if not re.search(r'\.(jpe?g|png)$', name, re.I):
            continue
        bare = re.sub(r'^File:|\.\w+$', '', name)
        if not acceptable(check, bare.replace('_', ' '), [bare]):
            continue
        info = web.json('https://commons.wikimedia.org/w/api.php?' + urllib.parse.urlencode(
            {'action': 'query', 'titles': name, 'prop': 'imageinfo', 'iiprop': 'url', 'iiurlwidth': '500', 'format': 'json'}))
        for page in ((info or {}).get('query') or {}).get('pages', {}).values():
            for ii in page.get('imageinfo') or []:
                url = ii.get('thumburl') or ii.get('url')
                if url:
                    return dict(url=url, provider='commons.wikimedia.org', query=query, matched=bare,
                                page=ii.get('descriptionurl', ''))
    return None


def from_google(web, target, hint):
    title, author = search_terms(target, hint)
    if not title:
        return None
    check = dict(target, title=hint.get('title') or target['title'], author=author)
    names = surnames(author)
    q = f'intitle:{title}' + (f' inauthor:{names[0]}' if names else '')
    found = web.json('https://www.googleapis.com/books/v1/volumes?' + urllib.parse.urlencode({'q': q, 'maxResults': '10'}))
    for item in (found or {}).get('items', []):
        info = item.get('volumeInfo') or {}
        links = info.get('imageLinks') or {}
        url = links.get('thumbnail') or links.get('smallThumbnail')
        full = info.get('title', '') + (': ' + info['subtitle'] if info.get('subtitle') else '')
        if url and acceptable(check, full, info.get('authors')):
            url = url.replace('http://', 'https://').replace('&edge=curl', '').replace('zoom=1', 'zoom=2')
            return dict(url=url, provider='books.google.com', query=q, matched=full, page=info.get('infoLink', ''))
    return None


PROVIDERS = [('hint url', from_url), ('open library cover', from_ol_cover), ('commons file', from_commons_file), ('own pdf', from_pdf), ('isbn', from_isbn), ('archive hint', from_archive_hint),
             ('open library', from_open_library), ('archive.org', from_archive), ('wikimedia commons', from_commons),
             ('google books', from_google)]


def svg_to_png(data):
    """An SVG (a publisher's logo named by a hint) drawn 600 pixels wide by Quick Look, on this Mac."""
    with tempfile.TemporaryDirectory() as tmp:
        svg = Path(tmp) / 'logo.svg'
        svg.write_bytes(data)
        try:
            subprocess.run(['qlmanage', '-t', '-s', '600', '-o', tmp, str(svg)], capture_output=True, timeout=60)
        except (OSError, subprocess.SubprocessError):
            return None
        made = Path(tmp) / 'logo.svg.png'
        return made.read_bytes() if made.exists() else None


def file_name(work_id, ext):
    stem = re.sub(r'[^A-Za-z0-9._-]+', '-', fold(work_id)).strip('-')[:80]
    return f'{stem}-{hashlib.sha1(work_id.encode()).hexdigest()[:6]}.{ext}'


def download(web, found, work_id, cover_folder):
    """The picture at `found` (or one of its fallbacks) saved as <id>.<ext>; the file name, or None."""
    for candidate in [found] + list(found.get('fallbacks') or []):
        if candidate.get('image'):
            data = Path(candidate['image']).read_bytes()
        elif candidate.get('pdf'):
            with tempfile.TemporaryDirectory() as tmp:
                page = pdf_page(candidate['pdf'], candidate['page'], tmp) if candidate.get('page') else pdf_cover(candidate['pdf'], tmp)
                data = Path(page).read_bytes() if page else None
        else:
            data = web.get(candidate['url'], accept='image/*')
        if candidate.get('wide') and data and data.lstrip()[:5] in (b'<svg ', b'<?xml'):
            data = svg_to_png(data)
        ext = image_kind(data)
        if not ext:
            continue
        target = Path(cover_folder) / file_name(work_id, ext)
        target.parent.mkdir(parents=True, exist_ok=True)
        tmp = target.with_suffix('.part')
        tmp.write_bytes(data)
        if not usable(tmp, wide=bool(candidate.get('wide')), dark=bool(candidate.get('dark'))):
            tmp.unlink()
            continue
        tmp.replace(target)
        found.update(candidate)
        return target.name
    return None


def fetch_target(web, target, hint, cover_folder, providers=PROVIDERS, log=print):
    """Looks for one work's picture, provider by provider; its record entry, or a miss with what was tried."""
    tried = []
    for name, provider in providers:
        found = provider(web, target, hint)
        if not found:
            tried.append(name)
            continue
        saved = download(web, found, target['id'], cover_folder)
        if saved:
            entry = {k: v for k, v in found.items() if k not in ('fallbacks', 'pdf', 'image', 'wide', 'dark')}
            entry.update(file=saved, fetched=datetime.date.today().isoformat())
            return entry, tried
        tried.append(name + ' (no usable picture)')
    return None, tried


def fetch(home, works, only=None, refetch=False, limit=None, cover_folder=None, hints=None, web=None, log=print,
          providers=PROVIDERS):
    """Finds a picture for each work that has none yet; returns (found, missed) counts."""
    cover_folder = Path(cover_folder or folder())
    hints = load_hints() if hints is None else hints
    record = load_record(cover_folder)
    web = web or Web(log=log)
    found = missed = done = 0
    for target in targets(works):
        wid = target['id']
        if only and wid not in only:
            continue
        hint = hints.get(wid) or {}
        if hint.get('none') or hint.get('same'):
            continue
        have = record['works'].get(wid)
        if have and (cover_folder / have['file']).exists() and not refetch and have.get('hint', {}) == hint:
            continue  # a picture taken with this same hint (a changed hint fetches again)
        if not refetch and wid in record['misses'] and not only and record['misses'][wid].get('hint') == hint:
            continue
        if limit is not None and done >= limit:
            break
        done += 1
        entry, tried = fetch_target(web, target, hint, cover_folder, providers=providers, log=log)
        if entry:
            entry['hint'] = hint
            record['works'][wid] = entry
            record['misses'].pop(wid, None)
            found += 1
            log(f"  {wid}: {entry['provider']} ({entry.get('matched') or entry.get('query')})")
        else:
            record['misses'][wid] = dict(title=target['title'], author=target['author'], tried=tried, hint=hint,
                                         when=datetime.date.today().isoformat())
            # Asked again (a changed hint, --refetch) and nothing found: the old picture was the one in doubt.
            if record['works'].pop(wid, None):
                log(f"  {wid}: the earlier picture is dropped")
            missed += 1
            log(f"  {wid}: none ({', '.join(tried)})")
        save_record(record, cover_folder)
    return found, missed


def add_picture(work_id, picture, cover_folder=None, provider='pdf', source=''):
    """Takes a picture already on this Mac (a PDF's own cover page) as a work's cover."""
    cover_folder = Path(cover_folder or folder())
    ext = image_kind(Path(picture).read_bytes()) or 'jpg'
    target = cover_folder / file_name(work_id, ext)
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(picture, target)
    record = load_record(cover_folder)
    record['works'][work_id] = dict(file=target.name, provider=provider, url='', query=source,
                                    fetched=datetime.date.today().isoformat())
    record['misses'].pop(work_id, None)
    save_record(record, cover_folder)
    return target


# ------------------------------------------------------------------------------------------- a PDF's own cover

def pdf_cover(pdf, out_dir):
    """The PDF's first page as a picture when it is a cover (a large picture and few words), else None."""
    pdf = Path(pdf)
    try:
        listing = subprocess.run(['pdfimages', '-list', '-f', '1', '-l', '1', str(pdf)], capture_output=True, text=True,
                                 timeout=60).stdout
        text = subprocess.run(['pdftotext', '-f', '1', '-l', '1', '-layout', str(pdf), '-'], capture_output=True,
                              text=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    big = False
    for line in listing.splitlines()[2:]:
        cols = line.split()
        if len(cols) > 4 and cols[3].isdigit() and cols[4].isdigit() and int(cols[3]) >= 300 and int(cols[4]) >= 400:
            big = True
    if not big or len(re.findall(r'\w+', text)) > 80:
        return None
    stem = Path(out_dir) / 'page'
    try:
        subprocess.run(['pdftoppm', '-f', '1', '-l', '1', '-singlefile', '-jpeg', '-scale-to-y', '900', '-scale-to-x', '-1',
                        str(pdf), str(stem)], capture_output=True, timeout=120, check=True)
    except (OSError, subprocess.SubprocessError):
        return None
    made = stem.with_suffix('.jpg')
    return made if made.exists() and usable(made) else None


def pdf_page(pdf, page, out_dir):
    """One page of a PDF as a picture (a scanned book's title page, chosen by hand)."""
    stem = Path(out_dir) / 'page'
    try:
        subprocess.run(['pdftoppm', '-f', str(page), '-l', str(page), '-singlefile', '-jpeg', '-scale-to-y', '900',
                        '-scale-to-x', '-1', str(pdf), str(stem)], capture_output=True, timeout=120, check=True)
    except (OSError, subprocess.SubprocessError):
        return None
    made = stem.with_suffix('.jpg')
    return made if made.exists() else None


def cover_for_book(home, work_id, title, author, pdf=None, isbn_list=(), cover_folder=None, web=None, log=print):
    """add_book.py's step: a new book's cover, from its PDF's first page when that is a cover picture, else
    online (its ISBNs first, then by title and author). True when it has one; covers.sqlite3 is rebuilt."""
    cover_folder = Path(cover_folder or folder())
    got = False
    if pdf:
        with tempfile.TemporaryDirectory() as tmp:
            page = pdf_cover(pdf, tmp)
            if page:
                add_picture(work_id, page, cover_folder, provider='pdf', source=Path(pdf).name)
                log(f'Cover: the PDF\'s own first page.')
                got = True
    if not got:
        target = dict(id=work_id, kind='Books', title=title, author=author or '', when='', editions=[])
        hint = dict((load_hints().get(work_id) or {}))
        if isbn_list and not hint.get('isbn'):
            hint['isbn'] = list(isbn_list)
        entry, tried = fetch_target(web or Web(log=log), target, hint, cover_folder, log=log)
        record = load_record(cover_folder)
        if entry:
            record['works'][work_id] = entry
            record['misses'].pop(work_id, None)
            log(f"Cover: {entry['provider']} ({entry.get('matched') or entry.get('query')}).")
            got = True
        else:
            record['misses'][work_id] = dict(title=title, author=author or '', tried=tried, hint=hint,
                                             when=datetime.date.today().isoformat())
            log('Cover: none found (' + ', '.join(tried) + '); it keeps its drawn label. Add a hint in '
                'server/cover_image_hints.json and run python3 -m server.cover_images fetch --only ' + work_id)
        save_record(record, cover_folder)
    build(home, cover_folder=cover_folder, extra=[work_id], log=log)
    return got


# ------------------------------------------------------------------------------------------- the file the app reads

def resolve(work_ids, record, hints, editions=None):
    """Each work id → the id whose picture it shows: its own, a `same` hint's (followed), or one of its
    editions'. Ids with none are left out."""
    editions = editions or {}
    out = {}
    for wid in work_ids:
        seen, key = set(), wid
        while key and key not in seen:
            seen.add(key)
            hint = hints.get(key) or {}
            if hint.get('none'):
                key = None
                break
            if hint.get('same'):  # a hint is deliberate: it outranks a picture found before it was written
                key = hint['same']
                continue
            if key in record['works']:
                break
            key = None
        if key and key in record['works']:
            out[wid] = key
            continue
        for other in editions.get(wid, []):
            if other in record['works']:
                out[wid] = other
                break
    return out


def thumbnail(source, thumbs):
    """A JPEG at most HEIGHT pixels tall, made once per source picture (sips)."""
    thumbs.mkdir(parents=True, exist_ok=True)
    out = thumbs / (Path(source).stem + '.jpg')
    if out.exists() and out.stat().st_mtime >= Path(source).stat().st_mtime:
        return out
    size = pixel_size(source)
    cmd = ['sips', '-s', 'format', 'jpeg', '-s', 'formatOptions', str(QUALITY)]
    if size and size[1] > HEIGHT:
        cmd += ['--resampleHeight', str(HEIGHT)]
    subprocess.run(cmd + [str(source), '--out', str(out)], capture_output=True, timeout=120, check=True)
    return out


def build(home, works=None, cover_folder=None, hints=None, extra=(), log=print):
    """Writes covers.sqlite3 from the pictures fetched: one image row per picture, one covers row per work id
    and edition id that shows it. Written beside and renamed over, so an open reader follows it."""
    cover_folder = Path(cover_folder or folder())
    hints = load_hints() if hints is None else hints
    record = load_record(cover_folder)
    if works is None:
        from server import catalog
        works = catalog.works(home)
    listed = targets(works)
    editions = {t['id']: t['editions'] for t in listed}
    ids = [t['id'] for t in listed] + list(extra)
    for t in listed:
        ids += t['editions']
    chosen = resolve(dict.fromkeys(ids), record, hints, editions)
    for t in listed:
        if t['id'] in chosen:
            for other in t['editions']:
                chosen.setdefault(other, chosen[t['id']])
    out = database(home)
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_name(out.name + '.building')
    if tmp.exists():
        tmp.unlink()
    db = sqlite3.connect(tmp)
    db.executescript('''
        CREATE TABLE images(id INTEGER PRIMARY KEY, jpeg BLOB NOT NULL, width INTEGER, height INTEGER,
                            provider TEXT, source TEXT);
        CREATE TABLE covers(work TEXT PRIMARY KEY, image INTEGER NOT NULL REFERENCES images(id));
        CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT);
    ''')
    image_ids = {}
    thumbs = cover_folder / 'thumbs'
    for wid, key in sorted(chosen.items()):
        if key not in image_ids:
            image_ids[key] = None
            entry = record['works'][key]
            source = cover_folder / entry['file']
            if not source.exists():
                continue
            small, size = None, None
            for attempt in range(2):  # a thumbnail left broken (a sips run cut short) is made again, once
                try:
                    small = thumbnail(source, thumbs)
                except (OSError, subprocess.SubprocessError):
                    small = None
                size = pixel_size(small) if small else None
                if size and small.read_bytes()[:3] == b'\xff\xd8\xff':
                    break
                if small and small.exists():
                    small.unlink()
                small = None
            if not small:
                log(f'  {key}: could not make a picture of {source.name}; it keeps its label')
                continue
            jpeg = small.read_bytes()
            # The id is the picture's own (a hash of its bytes), so an app holding pictures decoded from the last
            # build never shows one under another work's id after a rebuild.
            image_id = int(hashlib.sha1(jpeg).hexdigest()[:15], 16)
            db.execute('INSERT OR IGNORE INTO images(id,jpeg,width,height,provider,source) VALUES (?,?,?,?,?,?)',
                       (image_id, jpeg, size[0], size[1], entry.get('provider', ''), entry.get('page') or entry.get('url', '')))
            image_ids[key] = image_id
        if image_ids[key] is not None:
            db.execute('INSERT OR REPLACE INTO covers(work,image) VALUES (?,?)', (wid, image_ids[key]))
    db.execute("INSERT INTO meta VALUES ('built', ?)", (datetime.datetime.now().isoformat(timespec='seconds'),))
    db.execute("INSERT INTO meta VALUES ('format', '1')")
    db.commit()
    db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(tmp, out)  # under the producers' lock (decision 209), so an optimizer never races it
    shown = {k for k, v in chosen.items() if image_ids.get(v) is not None}
    count = len({t['id'] for t in listed} & shown)
    pictures = len({v for v in image_ids.values() if v is not None})
    log(f'Wrote {out}: {pictures} pictures for {count} of {len(listed)} works.')
    return dict(pictures=pictures, works=count, of=len(listed))


def missing(works, cover_folder=None, hints=None):
    """The works with no picture: id, title, author, and what was tried (or that a hint keeps the label)."""
    cover_folder = Path(cover_folder or folder())
    hints = load_hints() if hints is None else hints
    record = load_record(cover_folder)
    listed = targets(works)
    chosen = resolve([t['id'] for t in listed], record, hints, {t['id']: t['editions'] for t in listed})
    out = []
    for t in listed:
        if t['id'] in chosen:
            continue
        why = 'kept as a label (hint)' if (hints.get(t['id']) or {}).get('none') else \
            ', '.join((record['misses'].get(t['id']) or {}).get('tried') or ['not tried yet'])
        out.append(dict(id=t['id'], kind=t['kind'], title=t['title'], author=t['author'], why=why))
    return out


# ------------------------------------------------------------------------------------------- command line

def main(argv=None):
    parser = argparse.ArgumentParser(description='Cover images for the Library (coverimages.sqlite3).')
    parser.add_argument('action', nargs='?', default='all', choices=['all', 'fetch', 'build', 'missing'])
    parser.add_argument('--only', nargs='*', help='work ids to fetch (again)')
    parser.add_argument('--refetch', action='store_true', help='fetch even works that have a picture or missed before')
    parser.add_argument('--limit', type=int, help='at most this many works fetched')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--downloads', type=Path)
    args = parser.parse_args(argv)
    from server import catalog
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    cover_folder = folder(args.downloads)
    works = catalog.works(home)
    if args.action in ('all', 'fetch'):
        found, missed = fetch(home, works, only=set(args.only or []) or None, refetch=args.refetch, limit=args.limit,
                              cover_folder=cover_folder)
        print(f'Fetched {found} pictures; {missed} works with none found.')
    if args.action in ('all', 'build'):
        build(home, works, cover_folder=cover_folder)
    if args.action in ('all', 'missing'):
        gaps = missing(works, cover_folder)
        print(f'{len(gaps)} works with no picture:')
        for g in gaps:
            print(f"  {g['id']}: {g['title']}" + (f" ({g['author']})" if g['author'] else '') + f" — {g['why']}")
    return 0


if __name__ == '__main__':
    sys.exit(main())
