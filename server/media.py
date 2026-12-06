"""Pictures and hymns for the open library (`library.sqlite3`), from Xiphos's SWORD modules:
Gustave Doré's Bible woodcuts by the verses they show, the American Bible Society's maps (1888)
and the Smith Bible Atlas (1915), and the Open Hymnal's hymns with their scores and the passages
they draw on. Images are kept as they come (JPEG, GIF), in the database.

Since the content plan (docs/content-plan.md items 29 and 44): William Blake's Illustrations of
the Book of Job (Project Gutenberg #30526), each plate with the passages engraved on it, and the
United Bible Societies' illustrations (ubs-open-license `images`, by the verses UBS gives each),
only those whose own rights line permits it, made smaller (`server.images`). Every picture carries
its own rights: who made it, its licence and where that licence is, where it came from, and a
caption (`pictures` creator, licence, licence_url, source_url, caption).

Each hymn belongs to a collection (its source's id: "open-hymnal", and server/hymnals.py's
"little-flock-1881", "scottish-psalter" and "scottish-paraphrases"), with its printed number
(none in the Open Hymnal), its order in the book, its metre and its first line. Readers that select
only the first six columns, as older apps do, keep working.
"""
import json
import re
import tempfile
import time
import urllib.request
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

from server import images, sword

SCHEMA = '''
CREATE TABLE pictures(id INTEGER PRIMARY KEY, source TEXT, title TEXT, image BLOB, ord INTEGER,
  creator TEXT, licence TEXT, licence_url TEXT, source_url TEXT, caption TEXT);
CREATE TABLE picture_refs(picture INTEGER, book TEXT, start INTEGER, finish INTEGER);
CREATE TABLE hymns(id INTEGER PRIMARY KEY, title TEXT, text TEXT, credits TEXT, copyright TEXT, score BLOB,
  collection TEXT, number TEXT, ord INTEGER, metre TEXT, first_line TEXT);
CREATE TABLE hymn_refs(hymn INTEGER, book TEXT, start INTEGER, finish INTEGER);
CREATE INDEX picture_refs_at ON picture_refs(book, start);
CREATE INDEX hymn_refs_at ON hymn_refs(book, start);
CREATE INDEX hymns_by_number ON hymns(collection, number);
'''

XIPHOS = 'SWORD/Xiphos'
DORE = ('dore', 'dorewoodcutscom.zip', 'modules/comments/rawcom/dorewoodcutscom', 'Gustave Doré’s Bible woodcuts', 'Doré',
        'Public domain (Doré died in 1883); scanned by Felix Just, S.J. (catholic-resources.org/Art/Dore.htm), free for '
        'non-commercial use with credit; Xiphos module')
MAPS = [('abs-maps', 'absmaps.zip', 'modules/genbook/rawgenbook/absmaps', 'American Bible Society maps (1888)', 'ABS maps',
         'Public domain (an 1888 American Bible Society Bible; sacred-texts.com scans, "for any purpose"); Xiphos module'),
        ('smith-atlas', 'smithatlas.zip', 'modules/genbook/rawgenbook/smithatlas', 'Smith Bible Atlas (1915)', 'Smith atlas',
         'Public domain (1915; godweb.org scans, "free for you to download, copy and redistribute"); Xiphos module')]
HYMNAL = ('open-hymnal', 'openhymnal.zip', 'modules/genbook/rawgenbook/openhymnal', 'The Open Hymnal', 'Open Hymnal',
          'The Open Hymnal Project, 2024 edition (Brian J. Dumont, openhymnal.org): each hymn public domain or free to '
          'reproduce, as its copyright line says; Xiphos module')
XIPHOS_PACKAGES = 'http://ftp.xiphos.org/pub/xiphos/packages/'
# Each picture's own rights (creator, licence, licence URL, where it came from): the same for a
# whole collection here.
DORE_RIGHTS = ('Gustave Doré (wood engravings, 1866); scan by Felix Just, S.J.', 'Public domain', '',
               XIPHOS_PACKAGES + 'dorewoodcutscom.zip')
MAP_RIGHTS = {'abs-maps': ('American Bible Society (1888); scan from sacred-texts.com', 'Public domain', '',
                           XIPHOS_PACKAGES + 'absmaps.zip'),
              'smith-atlas': ('Smith Bible Atlas (1915); scan from godweb.org', 'Public domain', '', XIPHOS_PACKAGES + 'smithatlas.zip')}
# The books each map shows (ours, from the maps' titles): a chapter of these books offers the map.
MAP_BOOKS = {
    'Assyria And Adjacent Lands': ['2 Kings', 'Isaiah', 'Jonah', 'Nahum'],
    'Canaan After The Conquest': ['Joshua', 'Judges'],
    'Dominion Of David And Solomon': ['2 Samuel', '1 Kings', '1 Chronicles', '2 Chronicles'],
    'Kingdoms Of Judah And Israel': ['1 Kings', '2 Kings', '2 Chronicles'],
    'Palestine': ['Matthew', 'Mark', 'Luke', 'John'],
    'Plan Of Ancient Jerusalem': ['Nehemiah'],
    'Sinai Peninsula': ['Exodus', 'Numbers', 'Deuteronomy'],
    'Voyages Of Paul': ['Acts'],
    'Egyptian Empire, 1450BC': ['Genesis', 'Exodus'],
    'Babylonian Empire - 560BC': ['2 Kings', 'Daniel', 'Jeremiah', 'Ezekiel'],
    'Persian Empire - 525BC': ['Ezra', 'Nehemiah', 'Esther'],
    'Palestine - 1250BC': ['Joshua', 'Judges'],
    'Israel under Saul - 1020BC': ['1 Samuel'],
    'Israel under David - 1000BC': ['2 Samuel', '1 Chronicles'],
    'Palestine under Herod - 30BC': ['Matthew', 'Luke'],
    'Palestine under Christ - 27AD': ['Matthew', 'Mark', 'Luke', 'John'],
    "St. Paul's Journeys": ['Acts'],
}
CHAPTER_END = 999


def unpacked(zip_path, inner, temp):
    """The module's text files (not its images) unpacked into `temp`; returns their folder."""
    with zipfile.ZipFile(zip_path) as archive:
        for name in archive.namelist():
            if name.startswith(inner + '/') and '/images/' not in name and not name.endswith('/'):
                archive.extract(name, temp)
    return Path(temp) / inner


def image(archive, inner, markup):
    """The image a module's entry shows: its file from the zip, or None."""
    m = re.search(r'<img\b[^>]*src="/?images/([^"]+)"', markup or '')
    if not m:
        return None, None
    try:
        return m[1], archive.read(f'{inner}/images/{m[1]}')
    except KeyError:
        return m[1], None


def load_dore(db, folder, layouts, log):
    sid, zip_name, inner, name, short, licence = DORE
    path = Path(folder) / XIPHOS / zip_name
    if not path.exists() or not layouts:
        return 0
    with tempfile.TemporaryDirectory() as temp:
        module = unpacked(path, inner, temp)
        entries = [e for t, layout in zip(('ot', 'nt'), layouts) for e in sword.read_rawcom(module, t, layout)]
    pictures = {}
    with zipfile.ZipFile(path) as archive:
        for book, chapter, first, last, markup in entries:
            if not chapter or not first:
                continue  # the module's own introduction, on Genesis's heading
            file, data = image(archive, inner, markup)
            if not data:
                continue
            title = sword.plain(re.split(r'<br\s*/?>', markup)[0]).strip()
            picture = pictures.setdefault(file, {'title': title, 'image': data, 'refs': []})
            ref = (book, chapter * 1000 + first, chapter * 1000 + last)
            # Consecutive chapters' entries for one picture join into one passage.
            prev = picture['refs'][-1] if picture['refs'] else None
            if prev and prev[0] == book and ref[1] <= prev[2] + 1000 and ref[1] // 1000 in (prev[2] // 1000, prev[2] // 1000 + 1):
                picture['refs'][-1] = (book, prev[1], max(prev[2], ref[2]))
            else:
                picture['refs'].append(ref)
    for order, p in enumerate(pictures.values()):
        cur = db.execute('INSERT INTO pictures(source,title,image,ord,creator,licence,licence_url,source_url,caption) '
                         'VALUES(?,?,?,?,?,?,?,?,?)', (sid, p['title'], p['image'], order, *DORE_RIGHTS, None))
        db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in p['refs']])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'pictures', name, short, licence, len(pictures), 0))
    log(f'{name}: {len(pictures)} pictures')
    return 1


def load_maps(db, folder, log):
    count = 0
    for order, (sid, zip_name, inner, name, short, licence) in enumerate(MAPS):
        path = Path(folder) / XIPHOS / zip_name
        if not path.exists():
            continue
        with tempfile.TemporaryDirectory() as temp:
            module = unpacked(path, inner, temp)
            nodes = sword.read_genbook(module / 'maps')
        maps = 0
        with zipfile.ZipFile(path) as archive:
            for _, title, markup in nodes:
                file, data = image(archive, inner, markup)
                if not data or file.endswith('titlepg.jpg'):
                    continue  # the introduction, and the atlas's title page
                cur = db.execute('INSERT INTO pictures(source,title,image,ord,creator,licence,licence_url,source_url,caption) '
                                 'VALUES(?,?,?,?,?,?,?,?,?)', (sid, title, data, maps, *MAP_RIGHTS[sid], None))
                db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)',
                               [(cur.lastrowid, book, 1000, CHAPTER_END * 1000 + CHAPTER_END) for book in MAP_BOOKS.get(title, [])])
                maps += 1
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'maps', name, short, licence, maps, order))
        log(f'{name}: {maps} maps')
        count += 1
    return count


def words():
    """English words, for joining a hymn's syllables the score split ("a doring" is "adoring")."""
    path = Path('/usr/share/dict/words')
    return {w.strip().lower() for w in path.read_text().splitlines()} if path.exists() else set()


def is_word(word, known):
    """In the word list, or a form of a word in it ("adoring", "praises"): the list has few inflections."""
    if word in known:
        return True
    for suffix, base in (('ing', ''), ('ing', 'e'), ('ed', ''), ('ed', 'e'), ('d', ''), ('es', ''), ('s', ''), ('ly', ''),
                         ('er', ''), ('est', ''), ('eth', ''), ('est', 'e'), ('eth', 'e')):
        if word.endswith(suffix) and len(word) - len(suffix) >= 3 and word[:-len(suffix)] + base in known:
            return True
    return False


def join_syllables(line, known):
    """A stanza with the score's syllable breaks closed up: two pieces join when together they
    make a word and one of them alone isn't one ("ac cord", "a doring"; "do main" stays)."""
    tokens = line.split(' ')
    out = []
    for token in tokens:
        if out and token and out[-1]:
            a, b = re.sub(r'\W', '', out[-1]).lower(), re.sub(r'\W', '', token).lower()
            joined = a + b
            if (a and b and is_word(joined, known) and (not is_word(a, known) or not is_word(b, known))
                    and re.fullmatch(r'\w+', out[-1]) and re.match(r'\w', token)):
                out[-1] = out[-1] + token
                continue
        out.append(token)
    return re.sub(r' {2,}', ' ', ' '.join(out)).strip()


def hymn(markup, known):
    """(title, stanzas, credits, copyright, score file, OSIS references) of one hymn's page."""
    title = sword.plain(re.search(r'<h3>(.*?)</h3>', markup, re.S)[1]).strip()
    stanzas, credits = [], ''
    for p in re.findall(r'<p>(.*?)</p>', markup, re.S):
        if '<img' in p or '<scripRef' in p:
            continue
        if '<i>' in p:
            credits = sword.plain(re.sub(r'<br\s*/?>', '\n\n', p)).replace('\n\n', '\n')  # a line each: words, music, setting
            continue
        text = join_syllables(' '.join(sword.plain(p).split()), known)
        if text:
            stanzas.append(text)
    copyright = ''
    m = re.search(r'copyright:\s*(.*?)(?:\s*This score is a part of.*)?$', credits, re.S | re.I)
    if m:
        copyright = ' '.join(m[1].split()).rstrip('.') + '.'
        credits = credits[:m.start()].strip()
    score = re.search(r'<img\b[^>]*src="/?images/([^"]+)"', markup)
    refs = re.findall(r'<scripRef\b[^>]*passage="([^"]+)"', markup)
    return title, stanzas, credits, copyright, score[1] if score else None, refs


def opening(stanzas):
    """A hymn's first line, as a first-line index gives it: the first stanza's words without their
    number, to the first stop (the Open Hymnal keeps a stanza on one line)."""
    words = re.sub(r'^\d+\.\s*', '', stanzas[0] if stanzas else '')
    m = re.match(r'(.{12,80}?)[,;:.!?](?:\s|$)', words)
    return (m[1] if m else words[:60]).strip()


def load_hymns(db, folder, log, osis_range):
    sid, zip_name, inner, name, short, licence = HYMNAL
    path = Path(folder) / XIPHOS / zip_name
    if not path.exists():
        return 0
    with tempfile.TemporaryDirectory() as temp:
        module = unpacked(path, inner, temp)
        nodes = sword.read_genbook(module / 'openhymnal')
    known, seen, count, section = words(), set(), 0, ''
    with zipfile.ZipFile(path) as archive:
        for depth, key, markup in nodes:
            if depth == 1:
                section = key
            if depth != 2 or not section.startswith('Alphabetical_') or '<h3>' not in markup or key in seen:
                continue  # the title page and the indexes (topical, people, Scripture, tunes), or a hymn listed twice
            seen.add(key)
            title, stanzas, credits, copyright, score, refs = hymn(markup, known)
            try:
                data = archive.read(f'{inner}/images/{score}') if score else None
            except KeyError:
                data = None
            cur = db.execute('INSERT INTO hymns(title,text,credits,copyright,score,collection,ord,first_line) '
                             'VALUES(?,?,?,?,?,?,?,?)',
                             (title, '\n\n'.join(stanzas), credits, copyright, data, sid, count, opening(stanzas)))
            found = [r for ref in refs for part in ref.split(';') if (r := osis_range(part.strip()))]
            db.executemany('INSERT INTO hymn_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(found)])
            count += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'hymns', name, short, licence, count, 0))
    log(f'{name}: {count} hymns')
    return 1


# ----------------------------------------------------------------- each picture's own rights

CC = 'https://creativecommons.org/'
LICENCE_URLS = {'CC0': CC + 'publicdomain/zero/1.0/', 'Free Art License': 'https://artlibre.org/licence/lal/en/',
                'GFDL': 'https://www.gnu.org/licenses/fdl-1.3.html', 'Attribution': 'https://commons.wikimedia.org/wiki/Template:Attribution'}


def cc_url(kind, version):
    """The Creative Commons deed for 'by' or 'by-sa' at a version (4.0 when none is named)."""
    return f'{CC}licenses/{kind}/{version or "4.0"}/'


def licence_of(line):
    """(licence, licence URL) a rights line states plainly, or None: Creative Commons (any version),
    CC0, public domain, GFDL, the Free Art License or Wikimedia's "Attribution". The strictest
    named wins ("Public domain, CC BY-SA 3.0": a photograph's licence over its subject's). A line
    naming no licence ("Source unknown", "© Israel Government Press Office") is None."""
    text = ' '.join((line or '').split())
    m = re.search(r'\b(?:CC|CCA)[- ]?BY[- ]SA\b(?:[- ](\d\.\d))?|\bCCA[- ]SA\b(?:[- ](\d\.\d))?|(?<![\w-])BY-SA\b(?:[- ](\d\.\d))?',
                  text, re.I)
    if m:
        version = next((v for v in m.groups() if v), None)
        return (f'CC BY-SA {version}' if version else 'CC BY-SA'), cc_url('by-sa', version)
    m = re.search(r'\bCC[- ]BY\b(?:[- ](\d\.\d))?', text, re.I)
    if m:
        return (f'CC BY {m[1]}' if m[1] else 'CC BY'), cc_url('by', m[1])
    if re.search(r'GFDL|GNU Free Documentation License', text, re.I):
        return 'GFDL', LICENCE_URLS['GFDL']
    if re.search(r'\bFAL\b|Free Art', text):
        return 'Free Art License', LICENCE_URLS['Free Art License']
    if re.search(r'\bCC0\b|CC[- ]Zero', text, re.I):
        return 'CC0', LICENCE_URLS['CC0']
    if re.search(r'public domain|\bPD\b', text, re.I):
        return 'Public domain', ''
    if re.search(r'\bAttribution\b', text):
        return 'Attribution', LICENCE_URLS['Attribution']
    return None


# ----------------------------------------------------------------- the UBS illustrations

UBS_IMAGES_COMMIT = '33dcc8c671511151551804e073f1d461bc5d5b1a'
UBS_METADATA = 'https://raw.githubusercontent.com/ubsicap/ubs-open-license/' + UBS_IMAGES_COMMIT + '/images/ubs-release.xml'
# The images themselves, from the image service UBS's metadata names (its <Path>), 800 pixels wide.
UBS_CDN = 'https://d18g7qbkwqqlmo.cloudfront.net/{size}/{collection}/{file}'
UBS_FETCH_SIZE = '800x0'
UBS_FOLDER = 'Pictures/UBS'
UBS = ('ubs-images', 'UBS illustrations', 'UBS',
       'United Bible Societies, MARBLE image collection (ubs-open-license, images, at commit 33dcc8c): the photographs and '
       'drawings of UBS and its Bible Societies (Ray Pritz, Elbert Boot and others) © United Bible Societies, CC BY-SA 4.0; '
       'the others gathered from the web, each under its own licence as its credit says. Only pictures whose own rights line '
       'names an open licence are here; those made with ChatGPT, and those of unknown or reserved rights, are left out')
UBS_LONGEST, UBS_QUALITY = 600, 70
# A labelled drawing comes once per language: _en (kept), _hans and _hant (Chinese), _sp, _prt.
OTHER_LABELS = re.compile(r'_(hans|hant|sp|prt)\.[a-z]+$', re.I)


def ubs_rights(collection, line):
    """(licence, licence URL) for one of UBS's pictures, or None to leave it out: UBS's own (a line
    naming the United Bible Societies) are CC BY-SA 4.0 by its release; any other needs a licence
    in its own line; pictures generated with ChatGPT stay out (they are no record of the Bible's
    world), as do the tables with no rights line."""
    line = (line or '').strip()
    if collection == 'OPEN-AI' or 'ChatGPT' in line or 'OpenAI' in line or not line:
        return None
    if 'United Bible Societies' in line or '(UBS)' in line:
        return 'CC BY-SA 4.0', cc_url('by-sa', '4.0')
    return licence_of(line)


def ubs_entries(xml_path):
    """The UBS pictures that may come in: [{id, collection, file, title, caption, credit, licence,
    licence_url, refs: [(book number, chapter, verse)]}] in the metadata's order."""
    root = ET.parse(xml_path).getroot()
    out = []
    for image in root.iter('BibleImage'):
        collection = (image.findtext('Collection') or '').strip()
        file = (image.findtext('FileName') or '').strip()
        credit = ' '.join((image.findtext('Copyright') or '').split())
        rights = ubs_rights(collection, credit)
        if not rights or not file or not re.search(r'\.(jpe?g|png|gif)$', file, re.I):
            continue
        if OTHER_LABELS.search(file):
            continue  # the same drawing labelled in Chinese, Spanish or Portuguese; its _en copy comes in
        english = next((d for d in image.iter('Definition') if d.get('LanguageCode') == 'en'), None)
        title = ' '.join(((english.findtext('Title') if english is not None else '') or '').split())
        caption = ' '.join(((english.findtext('Description') if english is not None else '') or '').split())
        if not title:
            title = re.sub(r'^[A-Z]+-\d+_?', '', file.rsplit('.', 1)[0]).replace('_', ' ').strip().capitalize() or file
        refs = []
        for code in image.iter('Reference'):
            code = (code.text or '').strip()
            if re.fullmatch(r'\d{14}', code):
                refs.append((int(code[:3]), int(code[3:6]), int(code[6:9])))
        out.append({'id': image.get('Id') or file, 'collection': collection, 'file': file, 'title': title, 'caption': caption,
                    'credit': credit, 'licence': rights[0], 'licence_url': rights[1], 'refs': refs})
    return out


def ubs_url(entry, size=UBS_FETCH_SIZE, file=None):
    return UBS_CDN.format(size=size, collection=urllib.request.quote(entry['collection']),
                          file=urllib.request.quote(file or entry['file']))


def ubs_names(file):
    """The names a picture may have on UBS's image service: the metadata's, then its stem with
    another extension (21 of them are stored as .JPG or .jpg where the metadata says .jpg or .png)."""
    stem = file.rsplit('.', 1)[0]
    return list(dict.fromkeys([file] + [f'{stem}.{ext}' for ext in ('JPG', 'jpg', 'png', 'PNG', 'jpeg')]))


def fetch_ubs_images(folder, log=print, pause=0.3):
    """Each UBS picture that may come in (`ubs_entries`), 800 pixels wide, into
    Pictures/UBS/<collection>/ under the metadata's name, one at a time; a file already there is
    kept. Where the service has it under another name, renamed.json says which."""
    target = Path(folder).expanduser() / UBS_FOLDER
    xml = target / 'ubs-release.xml'
    if not xml.exists():
        return log('Pictures/UBS: no ubs-release.xml yet')
    done = target / '.complete'
    if done.exists():
        return log('kept Pictures/UBS')
    renamed_path = target / 'renamed.json'
    renamed = json.loads(renamed_path.read_text()) if renamed_path.exists() else {}
    entries = ubs_entries(xml)
    got = failed = 0
    for entry in entries:
        path = target / entry['collection'] / entry['file']
        if path.exists():
            continue
        data = None
        for name in ubs_names(entry['file']):
            try:
                request = urllib.request.Request(ubs_url(entry, file=name), headers={'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'})
                with urllib.request.urlopen(request, timeout=120) as response:
                    data = response.read()
            except Exception:
                time.sleep(pause)
                continue
            if name != entry['file']:
                renamed[f"{entry['collection']}/{entry['file']}"] = name
            break
        if data is None:
            failed += 1
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        temp = path.with_name(path.name + '.part')
        temp.write_bytes(data)
        temp.replace(path)
        got += 1
        time.sleep(pause)
    if renamed:
        renamed_path.write_text(json.dumps(renamed, indent=1, sort_keys=True))
    if not failed:
        done.write_bytes(b'')
    log(f'Pictures/UBS: {got} pictures fetched, {len(entries)} wanted' + (f', {failed} failed (run again)' if failed else ''))


def ubs_ranges(refs):
    """UBS's verse codes as passages: [(book, start, finish)], consecutive verses of a chapter joined."""
    from server.wordstudy import BOOKS
    out = []
    for number, chapter, verse in sorted({r for r in refs if 1 <= r[0] <= len(BOOKS) and r[1] >= 1}):
        book, at = BOOKS[number - 1], chapter * 1000 + max(verse, 1)
        if out and out[-1][0] == book and out[-1][2] // 1000 == chapter and at - out[-1][2] <= 1:
            out[-1] = (book, out[-1][1], max(out[-1][2], at))
        else:
            out.append((book, at, at))
    return out


def load_ubs(db, folder, log):
    sid, name, short, licence = UBS
    xml = Path(folder) / UBS_FOLDER / 'ubs-release.xml'
    if not xml.exists():
        return 0
    renamed_path = Path(folder) / UBS_FOLDER / 'renamed.json'
    renamed = json.loads(renamed_path.read_text()) if renamed_path.exists() else {}
    count = stored = 0
    for order, entry in enumerate(ubs_entries(xml)):
        path = Path(folder) / UBS_FOLDER / entry['collection'] / entry['file']
        if not path.exists():
            continue
        made = images.jpeg(path.read_bytes(), UBS_LONGEST, UBS_QUALITY)
        if not made:
            continue
        original = ubs_url(entry, '0x0', renamed.get(f"{entry['collection']}/{entry['file']}"))
        cur = db.execute('INSERT INTO pictures(source,title,image,ord,creator,licence,licence_url,source_url,caption) '
                         'VALUES(?,?,?,?,?,?,?,?,?)', (sid, entry['title'], made[0], order, entry['credit'], entry['licence'],
                                                       entry['licence_url'], original, entry['caption'] or None))
        db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in ubs_ranges(entry['refs'])])
        count += 1
        stored += len(made[0])
    if not count:
        return 0
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'pictures', name, short, licence, count, 2))
    log(f'{name}: {count} pictures ({stored / 1e6:.1f} MB)')
    return 1


# ----------------------------------------------------------------- Blake's Job

BLAKE_URL = 'https://www.gutenberg.org/cache/epub/30526/pg30526-h.zip'
BLAKE_ZIP = 'Pictures/Blake/pg30526-h.zip'
BLAKE = ('blake-job', 'Blake’s Illustrations of the Book of Job', 'Blake',
         'Public domain: William Blake’s engravings (1825, published 1826), in D. Appleton & Co.’s reduced facsimile (1903); '
         'Project Gutenberg eBook #30526 (“Public domain in the USA”), produced by Chris Curnow, Anne Storer and the Online '
         'Distributed Proofreading Team from images made available by the Internet Archive. Blake’s designs interpret Job; '
         'they are not pictures of what happened')
BLAKE_RIGHTS = ('William Blake (invented and engraved 1825, published 1826)', 'Public domain', '',
                'https://www.gutenberg.org/ebooks/30526')
# The plates in the book's order: the image file, the words engraved large under the design, the
# passages of Job engraved on the plate, and other Scripture engraved in its margins. Each was read
# off the plate itself (2026-10-07); the engraved words are Blake's, from the King James Version.
BLAKE_PLATES = [
    ('img_004.png', 'Title page', '', ''),
    ('img_006.png', 'Thus did Job continually', 'Job 1:1-5', 'Matthew 6:9; 2 Corinthians 3:6; 1 Corinthians 2:14'),
    ('img_020.png', 'When the Almighty was yet with me, When my Children were about me', 'Job 1:6-8; Job 19:26; Job 29:5',
     'Daniel 7:9; Psalm 17:15'),
    ('img_022.png', 'Thy Sons & thy Daughters were eating & drinking Wine in their eldest Brothers house',
     'Job 1:12; Job 1:16; Job 1:18-19', ''),
    ('img_024.png', 'And I only am escaped alone to tell thee', 'Job 1:7; Job 1:14-19', ''),
    ('img_026.png', 'Then went Satan forth from the presence of the Lord', 'Job 2:6-7; Job 30:25', 'Genesis 6:6; Psalm 104:4'),
    ('img_032.png', 'And smote Job with sore Boils from the sole of his foot to the crown of his head', 'Job 1:21; Job 2:7', ''),
    ('img_008.png', 'And when they lifted up their eyes afar off & knew him not they lifted up their voice & wept',
     'Job 2:10-12', 'James 5:11'),
    ('img_010.png', 'Let the Day perish wherein I was Born', 'Job 2:13; Job 3:3-7', ''),
    ('img_012.png', 'Then a Spirit passed before my face the hair of my flesh stood up', 'Job 4:15-18', ''),
    ('img_014.png', 'The Just Upright Man is laughed to scorn', 'Job 12:4; Job 13:15; Job 14:1-3; Job 19:21; Job 23:10', ''),
    ('img_016.png', 'With Dreams upon my bed thou scarest me & affrightest me with Visions',
     'Job 7:14; Job 19:22-27; Job 20:5; Job 30:17; Job 30:30', '2 Corinthians 11:14-15; 2 Thessalonians 2:4'),
    ('img_018.png', 'I am Young & ye are very Old wherefore I was afraid', 'Job 32:6; Job 33:14-30; Job 34:21; Job 35:5-7', ''),
    ('img_028.png', 'Then the Lord answered Job out of the Whirlwind', 'Job 38:1-2; Job 38:28', 'Psalm 104:3'),
    ('img_030.png', 'When the morning Stars sang together, & all the Sons of God shouted for joy', 'Job 38:7; Job 38:31',
     'Genesis 1:3-24'),
    ('img_034.png', 'Behold now Behemoth which I made with thee', 'Job 36:29; Job 37:11-12; Job 40:15-19; Job 41:34', ''),
    ('img_036.png', 'Thou hast fulfilled the Judgment of the Wicked', 'Job 11:7-8; Job 26:6; Job 36:17',
     'Luke 10:17-18; John 12:31; 1 Corinthians 1:27; Revelation 12:10'),
    ('img_038.png', 'I have heard thee with the hearing of the Ear but now my Eye seeth thee', 'Job 42:5',
     '1 Samuel 2:6; Psalm 8:3-4; John 10:30; John 14:9; John 14:20; John 14:28; 1 John 3:2'),
    ('img_040.png', 'And my Servant Job shall pray for you', 'Job 42:8-10', ''),
    ('img_042.png', 'Every one also gave him a piece of Money', 'Job 38:41; Job 42:11', '1 Samuel 2:7; Psalm 136:23'),
    ('img_044.png', 'There were not found Women fair as the Daughters of Job in all the Land', 'Job 42:15',
     'Psalm 139:8; Psalm 139:17'),
    ('img_046.png', 'So the Lord blessed the latter end of Job more than the beginning', 'Job 42:12-17',
     'Hebrews 10:6; Revelation 15:3'),
]


def passages(text):
    """[(book, start, finish)] from references like "Job 1:6-8; Psalm 17:15" (chapter × 1000 + verse)."""
    from server.references import parse_reference
    from server.wordstudy import BOOKS
    books = [(b, 150) for b in BOOKS]
    out = []
    for part in filter(None, (p.strip() for p in (text or '').split(';'))):
        parsed = parse_reference(part, books)
        if not parsed or 'ref' not in parsed:
            raise ValueError(f'Not a reference: {part}')
        r = parsed['ref']
        last_chapter = r.get('endChapter', r['chapter'])
        last = r.get('endVerse', r.get('verse', 999) if 'endChapter' not in r else 999)
        out.append((r['book'], r['chapter'] * 1000 + r.get('verse', 1), last_chapter * 1000 + last))
    return out


def load_blake(db, folder, log):
    sid, name, short, licence = BLAKE
    path = Path(folder) / BLAKE_ZIP
    if not path.exists():
        return 0
    from server.library import label
    count = 0
    with zipfile.ZipFile(path) as archive:
        files = {Path(n).name: n for n in archive.namelist() if '/images/' in f'/{n}'}
        for order, (file, words, job, others) in enumerate(BLAKE_PLATES):
            if file not in files:
                continue
            refs = passages(job) + passages(others)
            if order == 0:
                title, caption = 'Title page: Illustrations of The Book of Job, invented and engraved by William Blake, 1825', None
            else:
                title = f'Plate {order}: {words}'
                caption = ('Engraved with ' + ', '.join(label(*r) for r in passages(job))
                           + ('; in its margins also ' + ', '.join(label(*r) for r in passages(others)) if others else '') + '.')
            cur = db.execute('INSERT INTO pictures(source,title,image,ord,creator,licence,licence_url,source_url,caption) '
                             'VALUES(?,?,?,?,?,?,?,?,?)', (sid, title, archive.read(files[file]), order, *BLAKE_RIGHTS, caption))
            db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(refs)])
            count += 1
    if not count:
        return 0
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'pictures', name, short, licence, count, 1))
    log(f'{name}: {count} plates')
    return 1


DOWNLOADS = {f'{UBS_FOLDER}/ubs-release.xml': UBS_METADATA, BLAKE_ZIP: BLAKE_URL}


# ----------------------------------------------------------------- reading (wol, MCP)

def has_rights(db):
    """Whether this library's pictures carry their own rights (built since the content plan)."""
    return any(r[1] == 'creator' for r in db.execute('PRAGMA table_info(pictures)'))


def for_passage(db, book, first, last, most=60):
    """The pictures on a passage (positions), collection by collection, each with its credits and
    the passages it goes with: [{collection, kind, licence, pictures: [{id, title, creator, licence,
    licence_url, source_url, caption, passages}]}]. Old maps go with whole books."""
    from server.library import label
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='pictures'").fetchone():
        return []
    rights = 'p.creator,p.licence,p.licence_url,p.source_url,p.caption' if has_rights(db) else 'NULL,NULL,NULL,NULL,NULL'
    rows = db.execute(f'''SELECT DISTINCT p.id,p.source,p.title,{rights},s.name,s.kind,s.licence,s.ord FROM picture_refs r
        JOIN pictures p ON p.id=r.picture JOIN sources s ON s.id=p.source
        WHERE r.book=? AND r.start<=? AND r.finish>=? ORDER BY s.kind DESC, s.ord, p.ord''', (book, last, first)).fetchall()
    out = []
    for r in rows:
        if not out or out[-1]['source'] != r[1]:
            out.append({'source': r[1], 'collection': r[8], 'kind': r[9], 'licence': r[10], 'total': 0, 'pictures': []})
        out[-1]['total'] += 1
        if len(out[-1]['pictures']) < most:
            refs = db.execute('SELECT book,start,finish FROM picture_refs WHERE picture=? ORDER BY rowid LIMIT 12', (r[0],)).fetchall()
            out[-1]['pictures'].append({'id': r[0], 'title': r[2], 'creator': r[3], 'licence': r[4], 'licence_url': r[5],
                                        'source_url': r[6], 'caption': r[7],
                                        'passages': [] if r[9] == 'maps' else [label(*x) for x in refs]})
    return out


def load(db, folder, log, layouts, osis_range):
    """Pictures, maps and hymns (the Open Hymnal, and the hymn books server/hymnals.py reads: the
    Little Flock and the Scottish Psalter and Paraphrases); returns how many parts loaded."""
    from server import hymnals
    db.executescript(SCHEMA)
    return (load_dore(db, folder, layouts, log) + load_blake(db, folder, log) + load_ubs(db, folder, log)
            + load_maps(db, folder, log) + load_hymns(db, folder, log, osis_range) + hymnals.load(db, folder, log, osis_range))
