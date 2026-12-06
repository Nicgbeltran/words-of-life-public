"""Facsimiles and the World English Bible read aloud (docs/native-plan.md decision 69).

Facsimiles are scanned books kept as their printed pages: Charles's *Pseudepigrapha* (1913),
Moulton and Milligan's *Vocabulary of the Greek Testament*, Gesenius–Kautzsch–Cowley's *Hebrew
Grammar* (1910), Trench's *Synonyms of the New Testament* (1857) and Strong's *Systematic Theology*
volume I (1907, from CCEL's page images, made into a PDF here). The scans stay authoritative:
nothing is read out of them as text. What the app gets is `facsimiles.sqlite3`, an index made from
each PDF's own outline and page labels or by hand from its printed contents (works and chapters,
sections, Greek words), and the PDFs beside it in the data home (`facsimile-<id>.pdf`).

The audio is the World English Bible read by David Williams (2000–2001, released into the public
domain by AudioTreasure), a chapter an MP3. The Mac keeps the recording in the downloads folder;
`webaudio.json` in the data home lists each chapter's file, size and SHA-256, so the Mac app finds
them and iPhone and iPad fetch a book from the source when asked and check what came.

    python3 -m server.facsimiles "$HOME/Downloads/Words of Life data"            # everything
    python3 -m server.facsimiles "$HOME/Downloads/Words of Life data" --no-audio # the books only

Downloads are kept, so a run can be started again; nothing goes into git.
"""
import argparse
import hashlib
import json
import os
import re
import sqlite3
import sys
import tempfile
import time
import unicodedata
import urllib.error
import urllib.request
import zipfile
import zlib
from pathlib import Path

AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'

# Bumped when the index changes, so a database built by an older version is built again.
INDEX = 1

# Each scan as published: where it comes from, its checksum where the source gives one (Commons'
# and the Internet Archive's SHA-1), its size, and its licence as checked at the source.
SCANS = {
    'charles-pseudepigrapha': {
        'title': 'The Apocrypha and Pseudepigrapha of the Old Testament in English, Volume II: Pseudepigrapha',
        'short': 'Charles, Pseudepigrapha',
        'author': 'R. H. Charles (ed.)',
        'edition': 'Oxford: Clarendon Press, 1913',
        'download': 'Facsimiles/charles-pseudepigrapha-2.pdf',
        'url': 'https://upload.wikimedia.org/wikipedia/commons/5/5f/Apocrypha-and-Pseudepigrapha-Charles-B.pdf',
        'sha1': '3c577772e8a0f8f06379ee76e46b17a4c9b954d1',
        'size': 85107629,
        'source': 'https://commons.wikimedia.org/wiki/File:Apocrypha-and-Pseudepigrapha-Charles-B.pdf',
        'licence': 'Public domain (1913; Wikimedia Commons: PD-US). The Internet Archive’s scan (apocryphapseudep02char).',
        'about': 'Enoch, Jubilees, the Testaments of the Twelve Patriarchs, the Psalms of Solomon, 2 Baruch, 4 Ezra and '
                 'other Jewish writings, translated with introductions and notes. A century-old scholarship.',
    },
    'moulton-milligan': {
        'title': 'The Vocabulary of the Greek Testament, Illustrated from the Papyri and Other Non-Literary Sources',
        'short': 'Moulton–Milligan',
        'author': 'James Hope Moulton and George Milligan',
        'edition': 'London: Hodder & Stoughton, 1914–1929',
        'download': 'Facsimiles/moulton-milligan.pdf',
        'url': 'https://gospelstudies.org.uk/biblicalstudies/pdf/e-books/moulton_james-h/'
               'vocabulary-of-the-greek-testament_moulton-milligan.pdf',
        'sha1': None,
        'size': 42776379,
        'source': 'https://gospelstudies.org.uk/biblicalstudies/book_vocabulary-of-the-greek-testament_moulton-milligan.html',
        'licence': 'Public domain (“Copyright Holder: Public domain”, BiblicalStudies.org.uk; Moulton died in 1917, '
                   'Milligan in 1934).',
        'about': 'Each New Testament word illustrated from the papyri and inscriptions of its time. Its references are '
                 'mostly to papyri, not to Scripture.',
    },
    'gesenius-kautzsch-cowley': {
        'title': 'Gesenius’ Hebrew Grammar, as edited and enlarged by E. Kautzsch, translated by A. E. Cowley',
        'short': 'Gesenius–Kautzsch–Cowley',
        'author': 'Wilhelm Gesenius, Emil Kautzsch, A. E. Cowley',
        'edition': 'Oxford: Clarendon Press, second English edition, 1910',
        'download': 'Facsimiles/gesenius-kautzsch-cowley.pdf',
        'url': 'https://archive.org/download/geseniushebrewgr00geseuoft/geseniushebrewgr00geseuoft.pdf',
        'sha1': 'cbfeb9e7381dee64893c93a1e2b5d899825904ee',
        'size': 41469215,
        'source': 'https://commons.wikimedia.org/wiki/File:Gesenius%27_Hebrew_Grammar_(1910_Kautzsch-Cowley_edition).djvu',
        'licence': 'Public domain (Wikimedia Commons: PD-old; Cowley died in 1931). The University of Toronto copy '
                   'scanned by the Internet Archive (geseniushebrewgr00geseuoft), the scan Commons holds as DjVu; '
                   'the Archive’s PDF of it.',
        'about': 'The standard reference grammar of biblical Hebrew, in numbered paragraphs (§ 1–§ 167).',
    },
    'trench-synonyms': {
        'title': 'Synonyms of the New Testament',
        'short': 'Trench, Synonyms',
        'author': 'Richard Chenevix Trench',
        'edition': 'New York: Redfield, 1857 (an early, shorter edition)',
        'download': 'Facsimiles/trench-synonyms-1857.pdf',
        'url': 'https://upload.wikimedia.org/wikipedia/commons/1/19/Synonyms_of_the_New_Testament_-_being_the_substance_'
               'of_a_course_of_lectures_addressed_to_the_theological_students%2C_King%27s_College%2C_London_%28IA_'
               'synonymsofnewtes00trenrich%29.pdf',
        'sha1': '2325cb5dec713dcbf92254f11572971a0566f82d',
        'size': 15456667,
        'source': 'https://commons.wikimedia.org/wiki/File:Synonyms_of_the_New_Testament_-_being_the_substance_of_a_'
                  'course_of_lectures_addressed_to_the_theological_students,_King%27s_College,_London_'
                  '(IA_synonymsofnewtes00trenrich).pdf',
        'licence': 'Public domain (1857; Wikimedia Commons: PD-US-expired; Trench died in 1886). The Internet '
                   'Archive’s scan (synonymsofnewtes00trenrich).',
        'about': 'Groups of New Testament words close in meaning, and what sets each apart. The early edition '
                 '(1857), shorter than the later ones.',
    },
    'strong-theology-1': {
        'title': 'Systematic Theology, Volume I: The Doctrine of God',
        'short': 'Strong, Systematic Theology I',
        'author': 'Augustus Hopkins Strong',
        'edition': 'Philadelphia: Griffith & Rowland Press, 1907',
        'download': 'Facsimiles/strong-theology-1',
        'url': 'https://ccel.org/ccel/strong/theology1/theology1/',
        'sha1': None,
        'size': None,
        'source': 'https://www.ccel.org/ccel/strong/theology1.html',
        'licence': 'Public domain (1907; Strong died in 1921). CCEL’s page images (“Digital Images only”), free for '
                   'personal, educational or non-profit use; made into a PDF here, page for page.',
        'about': 'Prolegomena, the existence and nature of God, the Scriptures, the attributes and the Trinity, in '
                 'numbered sections. CCEL has no text of this volume: its words are read from the page images here, to search.',
    },
    'strong-theology-2': {
        'title': 'Systematic Theology, Volume II: The Doctrine of Man',
        'short': 'Strong, Systematic Theology II',
        'author': 'Augustus Hopkins Strong',
        'edition': 'Philadelphia: Griffith & Rowland Press, 1907',
        'download': 'Facsimiles/strong-theology-2',
        'url': 'https://ccel.org/ccel/strong/theology2/theology2/',
        'sha1': None,
        'size': None,
        'source': 'https://www.ccel.org/ccel/strong/theology2.html',
        'licence': 'Public domain (1907; Strong died in 1921). CCEL’s page images, free for personal, educational or '
                   'non-profit use; made into a PDF here, page for page.',
        'about': 'Creation, preservation and providence, angels, man’s nature and first state, sin and its consequences. '
                 'Page images only: their words are read from the images here, to search.',
    },
    'strong-theology-3': {
        'title': 'Systematic Theology, Volume III: The Doctrine of Salvation',
        'short': 'Strong, Systematic Theology III',
        'author': 'Augustus Hopkins Strong',
        'edition': 'Philadelphia: Griffith & Rowland Press, 1909',
        'download': 'Facsimiles/strong-theology-3',
        'url': 'https://ccel.org/ccel/strong/theology3/theology3/',
        'sha1': None,
        'size': None,
        'source': 'https://www.ccel.org/ccel/strong/theology3.html',
        'licence': 'Public domain (1909; Strong died in 1921). CCEL’s page images, free for personal, educational or '
                   'non-profit use; made into a PDF here, page for page.',
        'about': 'Christology, the application of redemption, the church and the last things, with the indexes to the '
                 'three volumes. Page images only: their words are read from the images here, to search.',
    },
}
STRONG = ('strong-theology-1', 'strong-theology-2', 'strong-theology-3')

# CCEL's page images of Strong's volumes: each volume's Page_Index lists its pages (front matter in
# roman numerals, then the pages in figures, numbered on through the three volumes), and each
# page's HTML names its image. Volume I's list as checked on 2026-10-07 (II: i–xii and 371–776;
# III: i–xii and 777–1166).
STRONG_PAGES = ['i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x', 'xi', 'xii', 'xiii', 'xiv', 'xv', 'xvi',
                'xvii', 'xviii'] + [str(n) for n in range(1, 371)]

# The WEB read by David Williams, from AudioTreasure: the two archives of chapter MP3s.
AUDIO_PAGE = 'https://audiotreasure.com/webindex.htm'
AUDIO_BASE = 'https://audiotreasure.com/content/WEBD_AT/'
AUDIO_ZIPS = {
    'Audio/WEB/WEB_NT_Audio.zip': ('https://audiotreasure.com/content/WEBD_AT/zipfiles/WEB_NT_Audio.zip', 333481665),
    'Audio/WEB/WEB_OT_Audio.zip': ('https://audiotreasure.com/content/WEBD_AT/zipfiles/WEB_OT_Audio.zip', 991158800),
}
AUDIO_LICENCE = ('World English Bible (public domain), read by David Williams in 2000–2001 and “released in to the '
                 'public domain without restriction” (AudioTreasure.com). An older WEB text: its words can differ '
                 'from today’s WEB, and it is not NASB95.')


# MARK: Downloading

def download(url, target, size=None, log=print, attempts=4):
    """`url` streamed into `target` (through a .part file, resumed where a run stopped)."""
    target = Path(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    part = target.with_name(target.name + '.part')
    for attempt in range(attempts):
        have = part.stat().st_size if part.exists() else 0
        headers = {'User-Agent': AGENT}
        if have:
            headers['Range'] = f'bytes={have}-'
        try:
            request = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(request, timeout=120) as response:
                mode = 'ab' if have and response.status == 206 else 'wb'
                with open(part, mode) as out:
                    while True:
                        chunk = response.read(1 << 20)
                        if not chunk:
                            break
                        out.write(chunk)
            if size and part.stat().st_size != size:
                raise IOError(f'{target.name}: {part.stat().st_size} bytes, expected {size}')
            part.replace(target)
            return target
        except (urllib.error.URLError, IOError, TimeoutError) as error:
            if isinstance(error, urllib.error.HTTPError) and error.code == 416:
                part.unlink(missing_ok=True)  # the .part was already whole or wrong: start again
            if attempt == attempts - 1:
                raise
            log(f'{target.name}: {error}; trying again')
            time.sleep(3 * (attempt + 1))


def digest(path, kind='sha256'):
    h = hashlib.new(kind)
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


def fetch_scans(folder, log=print):
    """Each scan not yet in `folder`, checked against its published SHA-1 where there is one."""
    folder = Path(folder).expanduser()
    for fid, scan in SCANS.items():
        if fid in STRONG:
            fetch_strong(folder / scan['download'], scan['url'], log)
            continue
        target = folder / scan['download']
        if target.exists():
            log(f'kept {scan["download"]}')
            continue
        download(scan['url'], target, scan['size'], log)
        if scan['sha1'] and digest(target, 'sha1') != scan['sha1']:
            bad = target.with_name(target.name + '.mismatch')
            target.replace(bad)
            raise IOError(f'{target.name} does not match its published SHA-1 (kept as {bad.name})')
        log(f'{scan["download"]}: {target.stat().st_size / 1e6:.1f} MB')
        time.sleep(2)


def strong_image(page_html):
    """The page image an HTML page of CCEL's Strong names (png/0019=1.png)."""
    found = re.search(r'id="page_image_hires"[^>]*src="([^"]+\.png)"', page_html) or \
        re.search(r'src="(https://ccel\.org/ccel/strong/theology\d/theology\d/png/[^"]+\.png)"', page_html)
    return found.group(1) if found else None


def strong_labels(index_html, base):
    """The pages a volume's Page_Index lists, in order ("i" … "xviii", "1" …)."""
    labels = []
    for label in re.findall(re.escape(base) + r'Page_([^"/]+)\.html', index_html):
        if label != 'Index' and label not in labels:
            labels.append(label)
    return labels


def get_text(url):
    request = urllib.request.Request(url, headers={'User-Agent': AGENT})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read().decode('utf-8', 'replace')


def fetch_strong(target, base, log=print):
    """CCEL's page images of one of Strong's volumes, one PNG a page, named by its order and page
    label (0019=1.png), found from each page's HTML; a pause between requests. `.complete` records
    how many pages the volume's index lists."""
    target = Path(target)
    done = target / '.complete'
    if done.exists():
        return log(f'kept Facsimiles/{target.name}')
    target.mkdir(parents=True, exist_ok=True)
    labels = strong_labels(get_text(f'{base}Page_Index.html'), base)
    if not labels:
        raise IOError(f'{target.name}: CCEL’s page index lists no pages')
    for label in labels:
        if list(target.glob(f'*={label}.png')):
            continue
        time.sleep(0.5)
        image = strong_image(get_text(f'{base}Page_{label}.html'))
        if not image:
            raise IOError(f'{target.name} page {label}: no image on its page')
        time.sleep(0.5)
        download(image, target / image.rsplit('/', 1)[1], log=log)
    done.write_text(f'{len(labels)} pages\n')
    log(f'Facsimiles/{target.name}: {len(labels)} pages')


def fetch_audio(folder, log=print):
    """The two archives, then their chapters unpacked beside them (WEB/<file>.mp3) and the archives
    removed: `.complete` records the archives' SHA-256 and what they held."""
    folder = Path(folder).expanduser()
    target = folder / 'Audio' / 'WEB'
    done = target / '.complete'
    if done.exists():
        return log('kept Audio/WEB')
    record = {'source': AUDIO_PAGE, 'archives': {}}
    for name, (url, size) in AUDIO_ZIPS.items():
        archive = folder / name
        if not archive.exists():
            log(f'downloading {name} ({size / 1e6:.0f} MB)')
            download(url, archive, size, log)
        record['archives'][archive.name] = {'url': url, 'bytes': archive.stat().st_size, 'sha256': digest(archive)}
        with zipfile.ZipFile(archive) as z:
            bad = z.testzip()
            if bad:
                raise IOError(f'{archive.name}: {bad} is damaged')
            for info in z.infolist():
                if info.is_dir() or not info.filename.lower().endswith('.mp3'):
                    continue
                out = target / Path(info.filename).name
                if not out.exists() or out.stat().st_size != info.file_size:
                    with z.open(info) as src, open(out.with_name(out.name + '.part'), 'wb') as dst:
                        while chunk := src.read(1 << 20):
                            dst.write(chunk)
                    out.with_name(out.name + '.part').replace(out)
                record['archives'][archive.name].setdefault('files', []).append(out.name)
        log(f'{name}: {len(record["archives"][archive.name].get("files", []))} chapters unpacked')
    done.write_text(json.dumps(record, indent=1, sort_keys=True))
    for name in AUDIO_ZIPS:
        (folder / name).unlink(missing_ok=True)


# MARK: Moulton–Milligan's Greek words

# The scan's text layer reads its italic Greek headwords as Latin letters ("a[eew." for αἱρέω,
# "ala06.voµai." for αἰσθάνομαι). What each run of letters may stand for, longest first.
GREEK = 'αβγδεζηθικλμνξοπρστυφχψω'
OCR_GREEK = [
    ('c.>', 'ω'), ('cJ,', 'φ'), ('rf>', 'φ'), ('>-.', 'λ'), ('JJ,', 'μ'), ("'TJ", 'η'), ("'Y)", 'η'), ('r:;', 'σ'),
    ('r17', 'η'), ('J.', 'λ'), (').', 'λ'), ('},', 'λ'), ('1.', 'λ'), (',u', 'μ'), ('17', 'η'),
    ('11"', 'π'), ("'IT", 'π'), ("4'", 'φ'), ('>.', 'λ'), ('}.', 'λ'), ('fL', 'μ'), ('/L', 'μ'), ('p,', 'μ'),
    ('1r', 'π'), ('/3', 'β'), ('j3', 'β'), ('fJ', 'β'), ('f3', 'β'), ('{J', 'β'), ('rJ', 'η'), ('1J', 'η'),
    ('TJ', 'η'), ('f/', 'η'), ('Tj', 'η'), ('a-', 'σ'), ('CT', 'σ'), ('<T', 'σ'), ('<F', 'σ'), ('i;', 'σ'),
    ("'Y", 'γ'), ('-r', 'τ'), ('if', 'ψ'),
    ('a', 'ασ'), ('b', 'δβ'), ('c', 'ε'), ('d', 'αδ'), ('e', 'ερ'), ('f', 'φη'), ('g', 'ξγ'), ('h', 'ωη'),
    ('i', 'ιτ'), ('j', 'ι'), ('k', 'κ'), ('l', 'ιλ'), ('m', 'πμ'), ('n', 'πη'), ('o', 'οσ'), ('p', 'ρ'),
    ('q', 'φ'), ('r', 'τρ'), ('s', 'εσ'), ('t', 'ιτζ'), ('u', 'υσ'), ('v', 'νυ'), ('w', 'ω'), ('x', 'χ'),
    ('y', 'γυ'), ('z', 'ζ'), ('A', 'λα'), ('B', 'β'), ('E', 'ε'), ('K', 'κ'), ('L', 'ι'), ('T', 'τ'),
    ('V', 'νυ'), ('W', 'ω'), ('X', 'χ'), ('I', 'ι'), ('O', 'ο'), ('P', 'ρ'), ('0', 'θο'), ('6', 'οδ'),
    ('8', 'δθ'), ('&', 'δ'), ('µ', 'μ'), ('~', 'σξ'), (';', 'σ'), ('[', 'ι'), ('{', 'ι'), ('!', 'ι'),
    ('1', 'ι'), ('$', 'σ'), ('%', 'σ'), ('€', 'ε'), ('¢', 'φ'), ('£', 'ε'),
]
# Lines holding only a headword: one run of letters and marks ending with a full stop or comma.
HEADWORD = re.compile(r'^[^\s]{2,22}[.,]$')
# The New Testament books as Moulton and Milligan cite them ("Heb 1228" is Hebrews 12:28, its
# figures run together where the verse was printed small), and how many chapters each has.
NT_CITED = {
    'Mt': ('Matthew', 28), 'Mk': ('Mark', 16), 'Lk': ('Luke', 24), 'Jn': ('John', 21), 'Ac': ('Acts', 28),
    'Rom': ('Romans', 16), 'Gal': ('Galatians', 6), 'Eph': ('Ephesians', 6), 'Phil': ('Philippians', 4),
    'Col': ('Colossians', 4), 'Tit': ('Titus', 3), 'Philem': ('Philemon', 1), 'Heb': ('Hebrews', 13),
    'Jas': ('James', 5), 'Jude': ('Jude', 1), 'Rev': ('Revelation', 22),
    '1 Cor': ('1 Corinthians', 16), '2 Cor': ('2 Corinthians', 13), '1 Th': ('1 Thessalonians', 5),
    '2 Th': ('2 Thessalonians', 3), '1 Tim': ('1 Timothy', 6), '2 Tim': ('2 Timothy', 4), '1 Pet': ('1 Peter', 5),
    '2 Pet': ('2 Peter', 3), '1 Jn': ('1 John', 5), '2 Jn': ('2 John', 1), '3 Jn': ('3 John', 1),
}
CITATION = re.compile(r'(?<![A-Za-z])(?:([123I])\s?)?(Mt|Mk|Lk|Jn|Ac|Rom|Cor|Gal|Eph|Phil|Philem|Col|Th|Thess|Tim|Tit|Heb|Jas|Pet|Jude|Rev)'
                      r'\.?\s+(\d{1,4})')


def plain_greek(word):
    """A Greek word as the alphabet sorts it: lower case, no accents or breathings, σ for ς."""
    s = unicodedata.normalize('NFD', word.lower())
    s = ''.join(c for c in s if not unicodedata.combining(c)).replace('ς', 'σ')
    return ''.join(c for c in s if c in GREEK)


def greek_key(word):
    return [GREEK.index(c) for c in plain_greek(word)]


def nt_lemmas(ws):
    """The New Testament's words in alphabetical order, from wordstudy.sqlite3: each with its Strong's
    numbers, its lemma and the chapters it's in."""
    words = {}
    for strong, lemma, book, chapter in ws.execute(
            "SELECT w.strong, l.lemma, w.book, w.chapter FROM words w JOIN lexicon l ON l.strong = w.strong "
            "WHERE w.language = 'G'"):
        lemma = lemma.split(',')[0].strip()
        key = plain_greek(lemma)
        if not key:
            continue
        entry = words.setdefault(key, {'lemma': lemma, 'strongs': set(), 'chapters': set(), 'count': 0})
        entry['strongs'].add(strong)
        entry['chapters'].add((book, chapter))
        entry['count'] += 1
    out = [{'key': k, **v} for k, v in words.items()]
    out.sort(key=lambda e: greek_key(e['key']))
    return out


def ocr_letters(token):
    """What each run of a headword's letters may be, as sets of Greek letters."""
    out, i = [], 0
    while i < len(token):
        for text, letters in OCR_GREEK:
            if token.startswith(text, i):
                out.append(set(letters))
                i += len(text)
                break
        else:
            i += 1  # a mark, quote or bracket: nothing
    return out


def bigrams(options):
    """Every pair of letters a reading may hold, with its start (^) and end ($)."""
    found = set()
    seq = [{'^'}] + options + [{'$'}]
    for a, b in zip(seq, seq[1:]):
        found.update(x + y for x in a for y in b)
    return found


def cited_chapters(text):
    """The New Testament chapters a stretch of the scan's text cites."""
    found = set()
    for m in CITATION.finditer(text):
        number = (m.group(1) or '').replace('I', '1')
        abbr = m.group(2)
        abbr = {'Thess': 'Th'}.get(abbr, abbr)
        name = f'{number} {abbr}' if number else abbr
        if name not in NT_CITED:
            continue
        book, chapters = NT_CITED[name]
        digits = m.group(3)
        for cut in (1, 2):
            if len(digits) >= cut and 0 < int(digits[:cut]) <= chapters:
                found.add((book, int(digits[:cut])))
        if chapters == 1:
            found.add((book, 1))
    return found


def headwords(texts, first_page=0):
    """The headword lines of each page from `first_page` on, in order: (page, line text, the
    chapters its entry cites)."""
    found = []
    for page in range(first_page, len(texts)):
        lines = texts[page].split('\n')
        marks = [i for i, line in enumerate(lines)
                 if HEADWORD.match(line.strip()) and not re.match(r'^[\d.,()\[\]]+$', line.strip())
                 and not re.match(r'^\(.*\)[.,]$', line.strip())]
        for n, i in enumerate(marks):
            body = '\n'.join(lines[i + 1:marks[n + 1] if n + 1 < len(marks) else len(lines)])
            found.append((page, lines[i].strip(), body))
    # An entry's text runs on to the next page: its citations there count too.
    out = []
    for n, (page, token, body) in enumerate(found):
        if n + 1 < len(found) and found[n + 1][0] > page:
            nxt = found[n + 1][0]
            head = texts[nxt].split(found[n + 1][1])[0] if found[n + 1][1] in texts[nxt] else ''
            body += '\n' + head
        out.append((page, token, cited_chapters(body)))
    return out


def monotone_align(n, m, ranges, score, skip_lemma=-0.25, skip_head=-0.2):
    """The best order-keeping matching of words 0..n-1 to headwords 0..m-1, word i considered
    against headwords ranges[i] = (lo, hi) only (both ends never decreasing): a match scores
    `score(i, j)`, leaving out a word or a headword costs a little. {word: headword}."""
    neg = float('-inf')
    best = [dict() for _ in range(n + 1)]
    move = [dict() for _ in range(n + 1)]
    lo0, hi0 = 0, max(0, ranges[0][0]) if n else m
    best[0][0] = 0.0
    for j in range(1, m + 1):
        best[0][j] = skip_head * j
        move[0][j] = 2
        if j > hi0 + 50:
            break
    for i in range(1, n + 1):
        lo, hi = ranges[i - 1]
        lo, hi = max(0, lo), min(m, hi + 1)
        row, rmove, prev = best[i], move[i], best[i - 1]
        for j in range(lo, hi + 1):
            options = []
            if j in prev:
                options.append((prev[j] + skip_lemma, 1))
            if j > 0:
                if (j - 1) in prev:
                    options.append((prev[j - 1] + score(i - 1, j - 1), 0))
                if (j - 1) in row:
                    options.append((row[j - 1] + skip_head, 2))
            if options:
                row[j], rmove[j] = max(options)
    i = n
    j = max(best[n], key=lambda k: best[n][k] + skip_head * (m - k)) if best[n] else 0
    matched = {}
    while i > 0:
        step = move[i].get(j, 1)
        if step == 0:
            matched[i - 1] = j - 1
            i, j = i - 1, j - 1
        elif step == 1:
            i -= 1
        else:
            j -= 1
    return matched


def letters_distance(word, options):
    """Edits from a word's letters to a headword's reading, a letter matching any it may be."""
    prev = list(range(len(options) + 1))
    for a, c in enumerate(word, 1):
        cur = [a] + [0] * len(options)
        for b, opts in enumerate(options, 1):
            cur[b] = min(prev[b] + 1, cur[b - 1] + 1, prev[b - 1] + (0 if c in opts else 1))
        prev = cur
    return prev[-1]


def align_lemmas(texts, lemmas, first_page=0, band=400, near=12):
    """Each New Testament word's page in Moulton–Milligan. Both run in alphabetical order, so the
    words and the headwords found in the scan are aligned in order (a monotone alignment, as
    sequences are), twice: roughly, by the letter pairs a headword's reading shares with the word,
    then closely, within a few headwords of that, by the edits between the word and the reading.
    A headword's entry citing the New Testament chapters the word is in counts too (telling for a
    rare word). A word matched to a headword that reads like it has that page and is `certain`; a
    word not matched lies between its neighbours' pages, and isn't."""
    heads = headwords(texts, first_page)
    n, m = len(lemmas), len(heads)
    if not n or not m:
        return []
    readings = [ocr_letters(token) for _, token, _ in heads]
    lemma_grams = [bigrams([{c} for c in e['key']]) for e in lemmas]
    head_grams = [bigrams(r) for r in readings]

    def cites(i, j):
        e, found = lemmas[i], heads[j][2]
        hits = len(found & e['chapters']) if found else 0
        if not hits:
            return 0.0
        return min(1.0, hits / min(len(e['chapters']), 2)) * min(1.0, 12 / len(e['chapters']))

    def rough(i, j):
        sim = len(lemma_grams[i] & head_grams[j]) / len(lemma_grams[i]) - 0.05 * abs(len(lemmas[i]['key']) - len(readings[j]))
        return 2 * sim - 0.7 + (cites(i, j) if sim > 0.15 else 0)

    def close_sim(i, j):
        word = lemmas[i]['key']
        return 1 - letters_distance(word, readings[j]) / max(len(word), len(readings[j]), 1)

    def close(i, j):
        sim = close_sim(i, j)
        return 2 * sim - 0.9 + (0.3 * cites(i, j) if sim > 0.3 else 0)

    centre = [round(i * m / n) for i in range(n)]
    first = monotone_align(n, m, [(c - band, c + band) for c in centre], rough)
    guess, last = [], 0
    for i in range(n):
        last = first.get(i, last)
        guess.append(last)
    matched = monotone_align(n, m, [(g - near, g + near) for g in guess], close)
    pages = [heads[matched[i]][0] if i in matched else None for i in range(n)]
    out = []
    for i, e in enumerate(lemmas):
        if i in matched:
            j = matched[i]
            sim, bonus = close_sim(i, j), cites(i, j)
            page = last = heads[j][0]
            certain = int(sim >= 0.6 or (sim >= 0.45 and bonus >= 0.5))
            reading = heads[j][1]
        else:
            page = next((pages[k] for k in range(i - 1, -1, -1) if pages[k] is not None), first_page)
            last = next((pages[k] for k in range(i + 1, n) if pages[k] is not None), len(texts) - 1)
            certain, reading, sim, bonus = 0, '', 0.0, 0.0
        for strong in sorted(e['strongs']):
            out.append({'strong': strong, 'lemma': e['lemma'], 'page': page, 'last': last, 'certain': certain,
                        'reading': reading, 'sim': round(sim, 2), 'cites': round(bonus, 2)})
    return out


# MARK: Pages as printed

ROMAN = [(1000, 'm'), (900, 'cm'), (500, 'd'), (400, 'cd'), (100, 'c'), (90, 'xc'), (50, 'l'), (40, 'xl'), (10, 'x'),
         (9, 'ix'), (5, 'v'), (4, 'iv'), (1, 'i')]


def roman(n):
    out = ''
    for value, letters in ROMAN:
        while n >= value:
            out += letters
            n -= value
    return out


def unroman(text):
    values = {'i': 1, 'v': 5, 'x': 10, 'l': 50, 'c': 100, 'd': 500, 'm': 1000}
    text = (text or '').lower()
    if not text or any(c not in values for c in text):
        return None
    total = 0
    for a, b in zip(text, text[1:] + ' '):
        total += -values[a] if b in values and values[b] > values[a] else values[a]
    return total if roman(total) == text else None


def fixed_labels(count, front, body, last=None):
    """Page labels for a scan whose pages run on unbroken: `front` is (first index, last index,
    roman number of the first), `body` the index of page 1; pages after `last` (an index) have none."""
    labels = [''] * count
    if front:
        a, b, first = front
        for i in range(a, min(b, count - 1) + 1):
            labels[i] = roman(first + i - a)
    for i in range(body, count if last is None else min(count, last + 1)):
        labels[i] = str(i - body + 1)
    return labels


def detected_labels(texts, start, end):
    """Page labels read from the running heads (a number in a page's first or last lines). The
    gap between a page's place in the scan and its number only grows (unnumbered pages put in),
    so the gaps are chosen page by page as the best never-decreasing run through the numbers each
    page shows (a dynamic programme: a page not showing its number costs one, a new gap three). A
    page showing its number is labelled; one that doesn't is numbered on from its neighbours, unless
    the gap changes there (an inserted page), when it's left without a label."""
    last = min(end, len(texts) - 1)
    pages = range(start, last + 1)
    shows = {}
    for i in pages:
        lines = [x.strip() for x in texts[i].split('\n') if x.strip()]
        found = set()
        for line in lines[:3] + lines[-2:]:
            for m in re.finditer(r'(?<![\d.,§])(\d{1,3})(?![\d.,])', line):
                if int(m.group(1)) >= 1:
                    found.add(i - int(m.group(1)))
        shows[i] = found
    counts = {}
    for found in shows.values():
        for gap in found:
            counts[gap] = counts.get(gap, 0) + 1
    enough = max(3, min(8, len(pages) // 20))
    gaps = sorted(g for g, n in counts.items() if n >= enough and g >= 0)
    labels = [''] * len(texts)
    if not gaps:
        return labels
    cost = {g: (0 if g in shows[start] else 1) for g in gaps}
    back = []
    for i in list(pages)[1:]:
        row, choice, best_so_far, best_gap = {}, {}, float('inf'), None
        for g in gaps:  # gaps ascending: the best earlier-or-equal gap so far
            if cost[g] + 3 < best_so_far:
                best_so_far, best_gap = cost[g] + 3, g
            stay = cost[g]
            if stay <= best_so_far:
                row[g], choice[g] = stay, g
            else:
                row[g], choice[g] = best_so_far, best_gap
            row[g] += 0 if g in shows[i] else 1
        back.append(choice)
        cost = row
    gap = min(cost, key=cost.get)
    chosen = [gap]
    for choice in reversed(back):
        gap = choice[gap]
        chosen.append(gap)
    chosen.reverse()
    for n, i in enumerate(pages):
        g = chosen[n]
        steady = (n == 0 or chosen[n - 1] == g) and (n == len(chosen) - 1 or chosen[n + 1] == g)
        if g in shows[i] or steady:
            labels[i] = str(i - g)
    return labels


def page_of(labels, label):
    """A printed page's index (0-based) in the scan, or None."""
    label = str(label).strip().lower()
    for i, value in enumerate(labels):
        if value.lower() == label:
            return i
    if label.isdigit():  # on an unlabelled stretch: counted on from the nearest numbered page before
        n, best = int(label), None
        for i, value in enumerate(labels):
            if value.isdigit() and int(value) < n and (best is None or int(value) > int(labels[best])):
                best = i
        if best is not None and best + n - int(labels[best]) < len(labels):
            return best + n - int(labels[best])
    return None


# MARK: Contents and entries

def contents_rows(rows, labels):
    """(depth, title, printed page, key) rows as (depth, title, index, label, key); a heading
    without a page opens at the next row's."""
    out = []
    for depth, title, label, key in rows:
        index = page_of(labels, label) if label else None
        out.append([depth, title, index, label or '', key])
    for n in range(len(out) - 1, -1, -1):
        if out[n][2] is None:
            nxt = next((r for r in out[n + 1:] if r[2] is not None), None)
            if nxt:
                out[n][2], out[n][3] = nxt[2], nxt[3]
    return [tuple(r) for r in out if r[2] is not None]


DIGITS = str.maketrans({'i': '1', 'l': '1', 'I': '1', 'o': '0', 'O': '0', 'S': '5', 'B': '8', 'Z': '2', 'z': '2'})
RANGE = re.compile(r'^\s*(\d+)\.\s*(\d+)?\s*(?:[—–\-]+\s*(?:(\d+)\.\s*)?(\d+)?)?')
CHARLES_SHORT = {'1-enoch': '1 Enoch', '2-enoch': '2 Enoch', '2-baruch': '2 Baruch', '3-baruch': '3 Baruch', '4-ezra': '4 Ezra',
                 '4-maccabees': '4 Maccabees', 'aristeas': 'Aristeas', 'jubilees': 'Jubilees',
                 'martyrdom-of-isaiah': 'Martyrdom of Isaiah', 'assumption-of-moses': 'Assumption of Moses',
                 'psalms-of-solomon': 'Psalms of Solomon', 'pirke-aboth': 'Pirke Aboth', 'zadokite': 'Zadokite Work'}


def head_lines(text, count=6):
    return [x.strip() for x in text.split('\n') if x.strip()][:count]


def parse_range(rest):
    """(first chapter, its first verse or None, last chapter) from a head's numbers, or None."""
    m = RANGE.match(rest.translate(DIGITS))
    if not m:
        return None
    a = int(m.group(1))
    return a, int(m.group(2)) if m.group(2) else None, int(m.group(3)) if m.group(3) else a


def chapter_entries(key, title, found, most, end=None):
    """Each chapter's first page from the heads `found` [(page, the head's text after the work's
    name)]: the longest run of heads in order is kept, so a head read out of order (a misread
    figure, or chapters the edition prints out of order) is passed over. A chapter no head shows
    lies between its neighbours' pages, and isn't certain; with `end` (the work's last page) the
    chapters after the last head run to it."""
    parsed = []
    for page, rest in found:
        r = parse_range(rest)
        if r and r[0] <= r[2] <= min(r[0] + 6, most):
            parsed.append((page, *r))
    chain, back = [1] * len(parsed), [-1] * len(parsed)
    for k, (page, a, x, b) in enumerate(parsed):
        if a > 12:
            chain[k] = 0  # a run starts near the first chapter
        for j in range(k):
            pp, pb = parsed[j][0], parsed[j][3]
            if chain[j] and pb <= a <= pb + 3 * max(1, page - pp) and chain[j] + 1 > chain[k]:
                chain[k], back[k] = chain[j] + 1, j
    heads, k = [], max(range(len(parsed)), key=lambda n: chain[n], default=None)
    while k is not None and k >= 0 and chain[k]:
        heads.append(parsed[k])
        k = back[k]
    heads.reverse()
    out = []
    if not heads:
        return out
    last_chapter = most if end is not None else heads[-1][3]
    for c in range(1, last_chapter + 1):
        page = next((p for p, a, x, b in heads if a < c <= b or (c == a and x == 1)), None)
        if page is not None:
            out.append(('chapter', f'{key} {c}', f'{title} {c}', page, page, 1))
            continue
        before = max((p for p, a, x, b in heads if b < c), default=None)
        later = [(p, a, x) for p, a, x, b in heads if a >= c]
        if later:
            p, a, x = later[0]
            last = p if a > c or x == 1 else p - 1
        else:
            last = end if end is not None else heads[-1][0]
        first = before + 1 if before is not None else heads[0][0]
        out.append(('chapter', f'{key} {c}', f'{title} {c}', min(first, last), max(first, last), 0))
    return out


def section_entries(key, title, found, most):
    """Aristeas's numbered sections, from heads such as "20-29"."""
    heads, previous = [], 1
    for page, rest in found:
        m = re.match(r'^\s*(\d+)\s*[—–\-]+\s*(\d+)', rest.translate(DIGITS))
        if not m:
            continue
        a, b = int(m.group(1)), int(m.group(2))
        if previous <= a <= previous + 40 and a <= b <= a + 25 and b <= most:
            heads.append((page, a, b))
            previous = b
    out = []
    for s in range(1, (heads[-1][2] if heads else 0) + 1):
        page = next((p for p, a, b in heads if a <= s <= b), None)
        if page is not None:
            out.append(('chapter', f'{key} {s}', f'{title} § {s}', page, page, 1))
    return out


def charles_index(texts, labels):
    """Charles's works (from his contents), and their chapters (the Testaments' each, the Sibylline
    books, Aristeas's sections) from the running heads ("THE BOOK OF JUBILEES 20. 9—21. 8"): a
    chapter starts on the page whose head runs into it or begins at its first verse; one no head
    shows lies between its neighbours' pages and isn't certain."""
    from server.facsimile_contents import CHARLES, CHARLES_CHAPTERS, TESTAMENTS
    contents, entries = [], []
    for group, works in CHARLES:
        contents.append((0, group, None, '', None))
        for key, title, translator, first, last, head, divided in works:
            start, end = page_of(labels, first), page_of(labels, last)
            contents.append((1, f'{title} ({translator})', start, str(first), key))
            entries.append(('work', key, title, start, end, 1))
            if not head:
                continue
            pattern = re.compile(head)
            found = []
            for i in range(start, end + 1):
                for line in head_lines(texts[i]):
                    m = pattern.search(line.upper())
                    if m:
                        rest = line[m.end():]
                        if rest[:1].isalpha():  # the rest of a name read wrongly ("JUBILEKS", "ENOCF1")
                            rest = re.sub(r'^\S*', '', rest)
                        found.append((i, rest, m))
                        break
            if divided == 'testament':
                spans = {}
                for i, rest, m in found:
                    if m.group(1).title() in TESTAMENTS:
                        spans.setdefault(m.group(1).title(), []).append((i, rest))
                # In the order Charles prints them: a name in the introduction's heads (or the
                # appendix's late Hebrew Naphtali) isn't where that testament starts.
                firsts, floor = {}, start
                for name in TESTAMENTS:
                    after = [p for p, rest in spans.get(name, []) if p >= floor]
                    if after:
                        firsts[name] = floor = after[0]
                order = sorted(firsts, key=firsts.get)
                for n, name in enumerate(order):
                    until = firsts[order[n + 1]] if n + 1 < len(order) else end + 1
                    pages = [(p, rest) for p, rest in spans[name] if firsts[name] <= p < until]
                    sub = f'testament-{name.lower()}'
                    # Only odd pages name the testament: one whose first head is past 1. 1 began on
                    # the page before (headed "THE TESTAMENTS OF THE TWELVE PATRIARCHS").
                    begins, first = pages[0][0], parse_range(pages[0][1])
                    if first and (first[0], first[1]) != (1, 1) and begins - 1 > (firsts[order[n - 1]] if n else start):
                        begins -= 1
                    contents.append((2, f'The Testament of {name}', begins, labels[begins], sub))
                    entries.append(('work', sub, f'Testament of {name}', begins, until - 1, 1))
                    entries += chapter_entries(sub, f'Testament of {name}', pages, 20)
            elif divided == 'book':
                seen = set()
                for i, rest, m in found:
                    b = re.search(r'Book\s+([IVX]+)', rest)
                    n = unroman(b.group(1)) if b else None
                    if n and n not in seen:
                        seen.add(n)
                        contents.append((2, f'Book {b.group(1)}', i, labels[i], f'{key} {n}'))
                        entries.append(('chapter', f'{key} {n}', f'Sibylline Oracles {b.group(1)}', i, i, 1))
            elif divided == 'section':
                entries += section_entries(key, CHARLES_SHORT[key], [(i, rest) for i, rest, m in found], CHARLES_CHAPTERS[key])
            else:
                entries += chapter_entries(key, CHARLES_SHORT[key], [(i, rest) for i, rest, m in found], CHARLES_CHAPTERS[key], end)
    return contents, entries


def lexicon_strongs(ws):
    """Every Greek lemma's Strong's numbers, by its plain spelling."""
    out = {}
    for strong, lemma in ws.execute("SELECT strong, lemma FROM lexicon WHERE strong LIKE 'G%'"):
        for form in lemma.split(','):
            key = plain_greek(form)
            if key:
                out.setdefault(key, set()).add(strong)
    return out


def trench_index(labels, ws):
    """Trench's groups of synonyms, each opening at its page and found by each of its Greek words."""
    from server.facsimile_contents import TRENCH, TRENCH_BACK, TRENCH_FRONT
    contents, entries = contents_rows(TRENCH_FRONT, labels), []
    strongs = lexicon_strongs(ws) if ws else {}
    for number, words, page in TRENCH:
        index = page_of(labels, page)
        title = ', '.join(w.strip('()') for w in words)
        contents.append((1, f'§ {number}. {title}', index, str(page), number))
        entries.append(('section', number, f'§ {number}. {title}', index, index, 1))
        for word in words:
            word = word.strip('()')
            for strong in sorted(strongs.get(plain_greek(word), ())):
                entries.append(('strong', strong, word, index, index, 1))
    return contents + contents_rows(TRENCH_BACK, labels), entries


def gkc_index(labels):
    from server.facsimile_contents import GKC
    contents = contents_rows(GKC, labels)
    return contents, [('section', key, f'§ {key}. {title}', index, index, 1) for depth, title, index, label, key in contents if key]


def strong_index(fid, labels):
    """One of Strong's volumes: its parts, chapters and numbered sections, each a place to open."""
    from server import facsimile_contents
    rows = {'strong-theology-1': facsimile_contents.STRONG, 'strong-theology-2': facsimile_contents.STRONG_2,
            'strong-theology-3': facsimile_contents.STRONG_3}[fid]
    contents = contents_rows([(depth, title, page, None) for depth, title, page in rows], labels)
    return contents, [('section', str(n), title, index, index, 1)
                      for n, (depth, title, index, label, key) in enumerate(contents) if depth >= 1]


def mm_index(texts, labels, ws):
    """Moulton–Milligan's front matter, its letters (where each letter's first word was found) and
    every New Testament word's page (align_lemmas)."""
    contents = [(0, 'Prefatory Note', 4, labels[4], None), (0, 'General Introduction', 5, labels[5], None),
                (0, 'Abbreviations', 19, labels[19], None)]
    rows = align_lemmas(texts, nt_lemmas(ws), first_page=29) if ws else []
    letters = {}
    for r in rows:
        letter = plain_greek(r['lemma'])[:1]
        if r['certain'] and letter and letter not in letters:
            letters[letter] = r['page']
    for letter in GREEK:
        if letter in letters:
            contents.append((1, letter.upper() + letter, letters[letter], labels[letters[letter]], letter))
    return contents, [('strong', r['strong'], r['lemma'], r['page'], r['last'], r['certain']) for r in rows]


# MARK: Strong's page images made into a PDF

def png_info(data):
    """A PNG's size, colour, depth and its image data (the IDAT chunks run together)."""
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError('not a PNG')
    pos, idat, palette, info = 8, [], None, None
    while pos < len(data):
        length = int.from_bytes(data[pos:pos + 4], 'big')
        kind, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + length]
        if kind == b'IHDR':
            info = dict(width=int.from_bytes(body[0:4], 'big'), height=int.from_bytes(body[4:8], 'big'),
                        depth=body[8], colour=body[9], interlace=body[12])
        elif kind == b'PLTE':
            palette = body
        elif kind == b'IDAT':
            idat.append(body)
        elif kind == b'IEND':
            break
        pos += 12 + length
    if not info or info['interlace'] or info['colour'] not in (0, 2, 3, 4, 6) or (info['colour'] in (4, 6) and info['depth'] != 8):
        raise ValueError('an interlaced PNG, or one of an unusual kind')
    info['data'], info['palette'] = b''.join(idat), palette
    if info['colour'] in (4, 6):
        flatten_alpha(info)
    return info


def flatten_alpha(info):
    """A PNG with an alpha channel (one of Strong's pages has one) laid on white: its rows
    unfiltered, each pixel's grey (or colour) mixed with white by its alpha, kept as plain rows
    (`predictor` 1, nothing to undo)."""
    import zlib
    channels = 2 if info['colour'] == 4 else 4
    width, height = info['width'], info['height']
    raw = zlib.decompress(info['data'])
    stride = width * channels
    rows, previous = [], bytearray(stride)
    pos = 0
    for _ in range(height):
        kind, line = raw[pos], bytearray(raw[pos + 1:pos + 1 + stride])
        pos += 1 + stride
        for i in range(stride):
            left = line[i - channels] if i >= channels else 0
            up = previous[i]
            corner = previous[i - channels] if i >= channels else 0
            if kind == 1:
                line[i] = (line[i] + left) & 255
            elif kind == 2:
                line[i] = (line[i] + up) & 255
            elif kind == 3:
                line[i] = (line[i] + ((left + up) >> 1)) & 255
            elif kind == 4:
                p = left + up - corner
                pa, pb, pc = abs(p - left), abs(p - up), abs(p - corner)
                line[i] = (line[i] + (left if pa <= pb and pa <= pc else up if pb <= pc else corner)) & 255
        out = bytearray()
        for x in range(width):
            px = line[x * channels:(x + 1) * channels]
            alpha = px[-1]
            out += bytes((c * alpha + 255 * (255 - alpha)) // 255 for c in px[:-1])
        rows.append(bytes(out))
        previous = line
    info['colour'] = 0 if channels == 2 else 2
    info['data'] = zlib.compress(b''.join(rows), 9)
    info['predictor'] = 1


def pdf_text(value):
    return '(' + value.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)') + ')'


# Recognised words below this confidence are left out of a scan's text layer rather than guessed at.
OCR_CONFIDENCE = 0.5


def text_layer(words, pw, ph):
    """A page's recognised words as invisible PDF text (render mode 3), each over its own letters
    (`words`: facsimile_ocr.swift's, boxes as fractions of the page from its top left), in Helvetica's
    standard encoding: a word that has no place in it (Greek, Hebrew) or that Vision wasn't sure of is
    left out, never guessed. Only searched: the image is what's read."""
    ops = []
    for word in words:
        if word.get('confidence', 0) < OCR_CONFIDENCE or not word['text'].strip():
            continue
        try:
            encoded = word['text'].encode('cp1252')
        except UnicodeEncodeError:
            continue
        size = max(1.0, word['h'] * ph * 0.8)
        width = word['w'] * pw
        # Helvetica's letters are about half an em wide: stretch the word to its printed width.
        scale = max(10.0, min(400.0, 100 * width / max(1.0, 0.5 * size * len(word['text']))))
        escaped = encoded.replace(b'\\', b'\\\\').replace(b'(', b'\\(').replace(b')', b'\\)')
        x, y = word['x'] * pw, ph - (word['y'] + word['h']) * ph + word['h'] * ph * 0.15
        ops.append(f'BT 3 Tr /F1 {size:.2f} Tf {scale:.1f} Tz 1 0 0 1 {x:.2f} {y:.2f} Tm ('.encode() + escaped + b') Tj ET')
    return b'\n'.join(ops)


def images_pdf(images, target, labels, title='', author='', dpi=100, words=None):
    """A PDF of one page per PNG (grey, colour or palette; not interlaced), each image kept as its
    own compressed data (PDF reads PNG's predictors), with the pages' printed labels (/PageLabels:
    roman front matter, then figures). Nothing is decoded or changed. With `words` (each page's
    recognised words, in order), an invisible text layer is laid over each image (`text_layer`)."""
    objects = []

    def add(body):
        objects.append(body)
        return len(objects)

    catalog, pages_obj = add(None), add(None)
    font = add(b'<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>') if words else None
    kids = []
    for n, path in enumerate(images):
        png = png_info(Path(path).read_bytes())
        w, h = png['width'], png['height']
        colours = 3 if png['colour'] == 2 else 1
        if png['colour'] == 3:
            space = f'[/Indexed /DeviceRGB {len(png["palette"]) // 3 - 1} <{png["palette"].hex()}>]'
        else:
            space = '/DeviceRGB' if colours == 3 else '/DeviceGray'
        predictor = '' if png.get('predictor') == 1 else \
            f'/DecodeParms << /Predictor 15 /Colors {colours} /BitsPerComponent {png["depth"]} /Columns {w} >> '
        image = add((f'<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace {space} '
                     f'/BitsPerComponent {png["depth"]} /Filter /FlateDecode {predictor}/Length {len(png["data"])} >>'
                     ).encode() + b'\nstream\n' + png['data'] + b'\nendstream')
        pw, ph = w * 72 / dpi, h * 72 / dpi
        draw = f'q {pw:.2f} 0 0 {ph:.2f} 0 0 cm /Im0 Do Q'.encode()
        layer = text_layer(words[n], pw, ph) if words and n < len(words) else b''
        if layer:
            # A page of recognised words is compressed (a volume's text layer would add 20 MB raw).
            draw = zlib.compress(draw + b'\n' + layer, 9)
            content = add(f'<< /Length {len(draw)} /Filter /FlateDecode >>'.encode() + b'\nstream\n' + draw + b'\nendstream')
        else:
            content = add(f'<< /Length {len(draw)} >>'.encode() + b'\nstream\n' + draw + b'\nendstream')
        fonts = f'/Font << /F1 {font} 0 R >> ' if font else ''
        kids.append(add(f'<< /Type /Page /Parent {pages_obj} 0 R /MediaBox [0 0 {pw:.2f} {ph:.2f}] '
                        f'/Resources << /XObject << /Im0 {image} 0 R >> {fonts}>> /Contents {content} 0 R >>'.encode()))
    objects[pages_obj - 1] = f'<< /Type /Pages /Kids [{" ".join(f"{k} 0 R" for k in kids)}] /Count {len(kids)} >>'.encode()
    # A new run where the style changes or the numbers jump (Strong's volume II begins at p. 371).
    nums, previous, expected = [], None, None
    for i, label in enumerate(labels):
        style = 'r' if unroman(label) else 'D'
        number = unroman(label) if style == 'r' else int(label) if label.isdigit() else None
        if style != previous or number != expected:
            nums.append(f'{i} << /S /{style}' + (f' /St {number}' if number and number != 1 else '') + ' >>')
            previous = style
        expected = number + 1 if number else None
    objects[catalog - 1] = f'<< /Type /Catalog /Pages {pages_obj} 0 R /PageLabels << /Nums [{" ".join(nums)}] >> >>'.encode()
    info = add(f'<< /Title {pdf_text(title)} /Author {pdf_text(author)} /Producer (Words of Life) >>'.encode('latin-1', 'replace'))
    out = bytearray(b'%PDF-1.4\n%\xe2\xe3\xcf\xd3\n')
    offsets = []
    for n, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += f'{n} 0 obj\n'.encode() + body + b'\nendobj\n'
    xref = len(out)
    out += f'xref\n0 {len(objects) + 1}\n0000000000 65535 f \n'.encode()
    out += b''.join(f'{o:010d} 00000 n \n'.encode() for o in offsets)
    out += f'trailer\n<< /Size {len(objects) + 1} /Root {catalog} 0 R /Info {info} 0 R >>\nstartxref\n{xref}\n%%EOF\n'.encode()
    target = Path(target)
    temp = target.with_name(target.name + '.part')
    temp.write_bytes(bytes(out))
    temp.replace(target)
    return target


SWIFT_OCR = Path(__file__).resolve().parent.parent / 'scripts' / 'facsimile_ocr.swift'


def recognised_words(images, cache, log=print, batch=40):
    """Each page image's recognised words (scripts/facsimile_ocr.swift, macOS's Vision), kept beside the
    download in `cache` (JSON by file name, with each image's size and time, read again only when the
    image changes). Derived data: never in git or the study."""
    import subprocess
    cache = Path(cache)
    kept = json.loads(cache.read_text()) if cache.exists() else {}
    stamp = lambda p: f'{p.stat().st_size}:{int(p.stat().st_mtime)}'
    todo = [p for p in images if kept.get(p.name, {}).get('stamp') != stamp(p)]
    for i in range(0, len(todo), batch):
        part = todo[i:i + batch]
        log(f'reading the words on {cache.parent.name}\'s pages {i + 1}–{i + len(part)} of {len(todo)} (Vision)…')
        result = subprocess.run(['swift', str(SWIFT_OCR), *map(str, part)], capture_output=True, timeout=3600)
        if result.returncode:
            raise RuntimeError(f'swift {SWIFT_OCR.name} failed: {result.stderr.decode(errors="replace")[-400:]}')
        for path, page in zip(part, json.loads(result.stdout)['pages']):
            kept[path.name] = {'stamp': stamp(path), 'words': page['words']}
        temp = cache.with_name(cache.name + '.part')
        temp.write_text(json.dumps(kept))
        temp.replace(cache)
    return [kept[p.name]['words'] for p in images]


def strong_pages(folder):
    """CCEL's page images in order, with each one's label (0019=1.png is page 1)."""
    found = []
    for path in Path(folder).glob('*.png'):
        m = re.match(r'^(\d+)=(.+)\.png$', path.name)
        if m:
            found.append((int(m.group(1)), m.group(2), path))
    found.sort()
    return [p for _, _, p in found], [label for _, label, _ in found]


# MARK: The recording

def mp3_seconds(path):
    """An MP3's length, from its first frame (and the frame count of its Xing/Info header, if any)."""
    data = Path(path).read_bytes()
    pos = 0
    if data[:3] == b'ID3':
        size = 0
        for b in data[6:10]:
            size = (size << 7) | (b & 0x7f)
        pos = 10 + size
    while pos < len(data) - 4 and not (data[pos] == 0xff and data[pos + 1] & 0xe0 == 0xe0):
        pos += 1
    if pos >= len(data) - 4:
        return None
    h = int.from_bytes(data[pos:pos + 4], 'big')
    version, layer = (h >> 19) & 3, (h >> 17) & 3  # version 3 is MPEG 1, 2 MPEG 2, 0 MPEG 2.5; layer 1 is III
    rate_index, sample_index, mode = (h >> 12) & 15, (h >> 10) & 3, (h >> 6) & 3
    if layer != 1 or version == 1 or rate_index in (0, 15) or sample_index == 3:
        return None
    rates = ([0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320] if version == 3
             else [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160])
    sample_rate = {3: [44100, 48000, 32000], 2: [22050, 24000, 16000], 0: [11025, 12000, 8000]}[version][sample_index]
    per_frame = 1152 if version == 3 else 576
    side = (32 if mode != 3 else 17) if version == 3 else (17 if mode != 3 else 9)
    tag = data[pos + 4 + side:pos + 4 + side + 12]
    if tag[:4] in (b'Xing', b'Info') and int.from_bytes(tag[4:8], 'big') & 1:
        return round(int.from_bytes(tag[8:12], 'big') * per_frame / sample_rate, 2)
    return round((len(data) - pos) * 8 / (rates[rate_index] * 1000), 2)


def audio_chapters(folder):
    """Each chapter of the recording in `folder`: book, chapter, file, size, SHA-256, seconds. The
    files are named by book number and chapter (43_John_01.mp3; 25_Lam5.mp3; 31_Obadiah.mp3)."""
    from server.wordstudy import BOOKS
    out = []
    for path in Path(folder).glob('*.mp3'):
        m = re.match(r'^(\d\d)_(.*?)_?(\d+)?\.mp3$', path.name)
        if not m or not 1 <= int(m.group(1)) <= 66:
            continue
        out.append({'book': BOOKS[int(m.group(1)) - 1], 'chapter': int(m.group(3) or 1), 'file': path.name,
                    'bytes': path.stat().st_size, 'sha256': digest(path), 'seconds': mp3_seconds(path)})
    out.sort(key=lambda c: (BOOKS.index(c['book']), c['chapter']))
    return out


# MARK: Building facsimiles.sqlite3

SCHEMA = """
CREATE TABLE info(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE facsimiles(id TEXT PRIMARY KEY, ord INTEGER, title TEXT, short TEXT, author TEXT, edition TEXT, about TEXT,
  licence TEXT, source TEXT, file TEXT, pages INTEGER, bytes INTEGER, sha256 TEXT, searchable INTEGER, opens TEXT);
CREATE TABLE pages(facsimile TEXT, page INTEGER, label TEXT, PRIMARY KEY(facsimile, page));
CREATE TABLE contents(facsimile TEXT, ord INTEGER, depth INTEGER, title TEXT, page INTEGER, label TEXT, key TEXT);
CREATE TABLE entries(facsimile TEXT, kind TEXT, key TEXT, title TEXT, page INTEGER, last INTEGER, certain INTEGER);
CREATE INDEX entries_key ON entries(kind, key);
CREATE INDEX contents_at ON contents(facsimile, ord);
CREATE TABLE audio(ord INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, file TEXT, bytes INTEGER, sha256 TEXT, seconds REAL);
CREATE INDEX audio_at ON audio(book, chapter);
"""
# What each scan can be opened by, as the app and `wol` say it.
OPENS = {'charles-pseudepigrapha': 'work and chapter', 'moulton-milligan': 'Greek word', 'gesenius-kautzsch-cowley': '§',
         'trench-synonyms': '§ and Greek word', 'strong-theology-1': 'section', 'strong-theology-2': 'section',
         'strong-theology-3': 'section'}
ORDER = ['moulton-milligan', 'trench-synonyms', 'gesenius-kautzsch-cowley', 'charles-pseudepigrapha', *STRONG]
SWIFT_PAGES = Path(__file__).resolve().parent.parent / 'scripts' / 'facsimile_pages.swift'


def database(home):
    return Path(home) / 'facsimiles.sqlite3'


def installed(home):
    return database(home).exists()


def pdf_name(fid):
    return f'facsimile-{fid}.pdf'


def page_text(pdf, cache, log=print):
    """What PDFKit reads in a PDF (scripts/facsimile_pages.swift), kept beside the download until it changes."""
    import subprocess
    if cache.exists() and cache.stat().st_mtime >= pdf.stat().st_mtime:
        return json.loads(cache.read_text())
    log(f'reading {pdf.name} with PDFKit (scripts/facsimile_pages.swift)…')
    result = subprocess.run(['swift', str(SWIFT_PAGES), str(pdf)], capture_output=True, timeout=1800)
    if result.returncode:
        raise RuntimeError(f'swift {SWIFT_PAGES.name} {pdf.name} failed: {result.stderr.decode(errors="replace")[-400:]}')
    cache.write_bytes(result.stdout)
    return json.loads(result.stdout)


def place(source, target):
    """`source` at `target` in the data home: a hard link where it can be (no second copy), else a copy."""
    import shutil
    target = Path(target)
    if target.exists():
        if target.stat().st_size == source.stat().st_size and target.stat().st_mtime >= source.stat().st_mtime:
            return target
        target.unlink()
    try:
        os.link(source, target)
    except OSError:
        shutil.copy2(source, target)
    return target


def index_scan(fid, folder, home, ws, log):
    """One scan: (its PDF in the data home, page labels, contents, entries, whether it has a text layer)."""
    scan = SCANS[fid]
    if fid in STRONG:
        images, labels = strong_pages(folder / scan['download'])
        done = folder / scan['download'] / '.complete'
        listed = int(done.read_text().split()[0]) if done.exists() else None
        if listed is None or len(images) != listed:
            raise IOError(f'{fid} has {len(images)} of {listed or "?"} pages: run the download again')
        pdf = Path(home) / pdf_name(fid)
        # The pages' words recognised here (CCEL has no text of these volumes), laid under the images so
        # the scan search finds them (lane Data honest); the images stay what's read.
        cache = folder / scan['download'] / '.words.json'
        try:
            words = recognised_words(images, cache, log)
        except (OSError, RuntimeError, ValueError) as error:
            # No Vision here (or it failed): the scan is built as before, page images only.
            log(f'{fid}: its words couldn\'t be read ({error}); kept as page images, not searchable')
            words = None
        searchable = bool(words) and any(words)
        newest = max(p.stat().st_mtime for p in [*images, *([cache] if cache.exists() else [])])
        if not pdf.exists() or pdf.stat().st_mtime < newest:
            images_pdf(images, pdf, labels, scan['title'], scan['author'], words=words if searchable else None)
        contents, entries = strong_index(fid, labels)
        return pdf, labels, contents, entries, int(searchable)
    source = folder / scan['download']
    pdf = place(source, Path(home) / pdf_name(fid))
    pages = page_text(source, source.with_suffix('.pages.json'), log)
    texts, count = pages['text'], pages['pages']
    if fid == 'charles-pseudepigrapha':
        from server.facsimile_contents import CHARLES_BACK, CHARLES_FRONT
        labels = fixed_labels(count, (4, 17, 1), 18, 17 + 871)
        contents, entries = charles_index(texts, labels)
        contents = contents_rows(CHARLES_FRONT, labels) + contents + contents_rows(CHARLES_BACK, labels)
    elif fid == 'gesenius-kautzsch-cowley':
        labels = fixed_labels(count, (4, 19, 1), 24, 23 + 598)
        contents, entries = gkc_index(labels)
    elif fid == 'trench-synonyms':
        labels = fixed_labels(count, None, 6, 271)
        for i in range(6, 10):
            labels[i] = ''  # the title pages, unnumbered
        contents, entries = trench_index(labels, ws)
    else:
        labels = [''] * count
        for i in range(4, 29):
            labels[i] = roman(i + 2)
        labels[29:] = detected_labels(texts, 29, count - 1)[29:]
        contents, entries = mm_index(texts, labels, ws)
    return pdf, labels, contents, entries, 1


def build(home, folder, log=print, audio=True):
    """facsimiles.sqlite3 in `home` from the downloads in `folder`, with each scan's PDF beside it
    and the recording's chapters listed (when downloaded); it replaces the old one only once whole."""
    home, folder = Path(home), Path(folder).expanduser()
    home.mkdir(parents=True, exist_ok=True)
    ws_path = home / 'wordstudy.sqlite3'
    ws = sqlite3.connect(f'file:{ws_path}?mode=ro', uri=True) if ws_path.exists() else None
    if ws is None:
        log('wordstudy.sqlite3 is not in the data home: Greek words are left out of the index')
    target = database(home)
    temp = target.with_name(target.name + '.part')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        db.executescript(SCHEMA)
        db.executemany('INSERT INTO info VALUES (?, ?)', [('index', str(INDEX)), ('built', time.strftime('%Y-%m-%dT%H:%M:%S'))])
        for order, fid in enumerate(ORDER):
            scan = SCANS[fid]
            if not (folder / scan['download']).exists():
                log(f'{fid}: not downloaded, left out')
                continue
            pdf, labels, contents, entries, searchable = index_scan(fid, folder, home, ws, log)
            db.execute('INSERT INTO facsimiles VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
                       (fid, order, scan['title'], scan['short'], scan['author'], scan['edition'], scan['about'],
                        scan['licence'], scan['source'], pdf.name, len(labels), pdf.stat().st_size, digest(pdf),
                        searchable, OPENS[fid]))
            db.executemany('INSERT INTO pages VALUES (?,?,?)', [(fid, i, label) for i, label in enumerate(labels) if label])
            db.executemany('INSERT INTO contents VALUES (?,?,?,?,?,?,?)',
                           [(fid, n, depth, title, page, label, key) for n, (depth, title, page, label, key) in enumerate(contents)])
            db.executemany('INSERT INTO entries VALUES (?,?,?,?,?,?,?)', [(fid, *e) for e in entries])
            log(f'{fid}: {len(labels)} pages, {len(contents)} contents rows, {len(entries)} entries '
                f'({sum(1 for e in entries if e[5])} certain), {pdf.stat().st_size / 1e6:.1f} MB')
        recording = folder / 'Audio' / 'WEB'
        if audio and (recording / '.complete').exists():
            chapters = audio_chapters(recording)
            db.executemany('INSERT INTO audio VALUES (?,?,?,?,?,?,?)',
                           [(n, c['book'], c['chapter'], c['file'], c['bytes'], c['sha256'], c['seconds'])
                            for n, c in enumerate(chapters)])
            db.executemany('INSERT INTO info VALUES (?, ?)', [
                ('audio_title', 'World English Bible'), ('audio_reader', 'David Williams'), ('audio_recorded', '2000–2001'),
                ('audio_licence', AUDIO_LICENCE), ('audio_source', AUDIO_PAGE), ('audio_base', AUDIO_BASE),
                ('audio_folder', str(recording.resolve())), ('audio_bytes', str(sum(c['bytes'] for c in chapters)))])
            log(f'Audio/WEB: {len(chapters)} chapters, {sum(c["bytes"] for c in chapters) / 1e9:.2f} GB, '
                f'{sum(c["seconds"] or 0 for c in chapters) / 3600:.1f} hours')
        db.commit()
    except BaseException:
        db.close()
        temp.unlink(missing_ok=True)  # the old index stays as it was
        raise
    finally:
        db.close()
        if ws:
            ws.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return target


# MARK: Reading the index (wol, MCP)

def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


def folder_of(home):
    """Where the PDFs are: beside facsimiles.sqlite3 (wol's copy of the Mac app's study links to it)."""
    return database(home).resolve().parent


def listing(home):
    db = connect(home)
    try:
        return [dict(r) | {'path': str(folder_of(home) / r['file'])}
                for r in db.execute('SELECT id, title, short, author, edition, about, licence, source, file, pages, bytes, '
                                    'searchable, opens FROM facsimiles ORDER BY ord')]
    finally:
        db.close()


ALIASES = {'mm': 'moulton-milligan', 'moulton': 'moulton-milligan', 'gkc': 'gesenius-kautzsch-cowley',
           'gesenius': 'gesenius-kautzsch-cowley', 'trench': 'trench-synonyms', 'charles': 'charles-pseudepigrapha',
           'pseudepigrapha': 'charles-pseudepigrapha', 'strong': 'strong-theology-1', 'strong1': 'strong-theology-1',
           'strong2': 'strong-theology-2', 'strong3': 'strong-theology-3'}


def resolve_id(db, text):
    text = (text or '').strip().lower()
    ids = [r[0] for r in db.execute('SELECT id FROM facsimiles ORDER BY ord')]
    if text in ids:
        return text
    if ALIASES.get(text) in ids:
        return ALIASES[text]
    found = [i for i in ids if i.startswith(text) or text in i.replace('-', ' ')]
    if len(found) == 1:
        return found[0]
    raise ValueError(f'No facsimile “{text}”; they are: {", ".join(ids)}')


CHAPTER_NAMES = {
    'jubilees': 'jubilees', 'jub': 'jubilees', 'aristeas': 'aristeas', 'letter of aristeas': 'aristeas',
    'martyrdom of isaiah': 'martyrdom-of-isaiah', 'ascension of isaiah': 'martyrdom-of-isaiah',
    'enoch': '1-enoch', '1 enoch': '1-enoch', 'i enoch': '1-enoch', '2 enoch': '2-enoch', 'ii enoch': '2-enoch',
    'secrets of enoch': '2-enoch', 'assumption of moses': 'assumption-of-moses', '2 baruch': '2-baruch',
    'ii baruch': '2-baruch', 'syriac baruch': '2-baruch', '3 baruch': '3-baruch', 'iii baruch': '3-baruch',
    'greek baruch': '3-baruch', '4 ezra': '4-ezra', 'iv ezra': '4-ezra', '2 esdras': '4-ezra',
    'psalms of solomon': 'psalms-of-solomon', 'pss sol': 'psalms-of-solomon', '4 maccabees': '4-maccabees',
    'iv maccabees': '4-maccabees', 'pirke aboth': 'pirke-aboth', 'aboth': 'pirke-aboth', 'zadokite': 'zadokite',
    'zadokite work': 'zadokite', 'damascus document': 'zadokite', 'sibylline oracles': 'sibylline-oracles',
    'sibylline': 'sibylline-oracles', 'adam and eve': 'adam-and-eve', 'ahikar': 'ahikar', 'testaments': 'testaments',
}
TRIBES = ('reuben', 'simeon', 'levi', 'judah', 'issachar', 'zebulun', 'dan', 'naphtali', 'gad', 'asher', 'joseph', 'benjamin')


def chapter_key(text):
    """"1 Enoch 6", "Jubilees 21:3", "Testament of Levi 3", "Sibylline Oracles 3" as an index key, and
    whether it names a chapter (else a whole work)."""
    m = re.match(r'^\s*(.*?)[\s,]*(\d+)?(?::\d+)?\s*$', text.lower().replace('.', ''))
    name, number = re.sub(r'^(the book of|book of|the)\s+', '', m.group(1).strip()), m.group(2)
    tribe = re.sub(r'^testament of\s+', '', name)
    if tribe in TRIBES and ('testament' in name or tribe == name):
        work = f'testament-{tribe}'
    else:
        work = CHAPTER_NAMES.get(name)
    if not work:
        raise ValueError(f'No work “{name}” in Charles’s Pseudepigrapha')
    return (f'{work} {number}', True) if number else (work, False)


def lookup(home, fid=None, page=None, strong=None, lemma=None, section=None, chapter=None):
    """Where to open a facsimile: by printed page, Greek word (Strong's number or lemma), § or
    section, or one of Charles's works and its chapter; with nothing, its contents. Each place has
    its PDF page (`page`, 0-based), printed page, title and whether the index is sure of it."""
    db = connect(home)
    try:
        if lemma and not strong:
            key = plain_greek(lemma)
            strong = sorted({r['key'] for r in db.execute("SELECT DISTINCT key, title FROM entries WHERE kind='strong'")
                             if plain_greek(r['title']) == key})
            if not strong:
                raise ValueError(f'No facsimile has an entry for {lemma}')
        if isinstance(strong, str):
            strong = [strong.upper()]
        if strong:
            only = resolve_id(db, fid) if fid else None
            places = []
            for s in strong:
                places += [dict(r) for r in db.execute("SELECT * FROM entries WHERE kind='strong' AND (key=? OR key GLOB ?) "
                                                       'ORDER BY facsimile, page', (s, s + '[A-Z]'))
                           if not only or r['facsimile'] == only]
        elif chapter:
            key, numbered = chapter_key(chapter)
            places = [dict(r) for r in db.execute('SELECT * FROM entries WHERE kind=? AND key=?', ('chapter' if numbered else 'work', key))]
            if not places:
                raise ValueError(f'The index has no page for {chapter}')
        elif section:
            fid = resolve_id(db, fid or 'gkc')
            key = str(section).strip().lstrip('§').strip().lower()
            places = [dict(r) for r in db.execute("SELECT * FROM entries WHERE facsimile=? AND kind='section' AND lower(key)=?", (fid, key))]
            if not places:
                words = key.split()
                places = [dict(r) for r in db.execute("SELECT * FROM entries WHERE facsimile=? AND kind='section'", (fid,))
                          if all(w in r['title'].lower() for w in words)][:12]
        elif page is not None:
            fid = resolve_id(db, fid)
            count = db.execute('SELECT pages FROM facsimiles WHERE id=?', (fid,)).fetchone()['pages']
            labels = [''] * count
            for r in db.execute('SELECT page, label FROM pages WHERE facsimile=?', (fid,)):
                labels[r['page']] = r['label']
            index = page_of(labels, page)
            if index is None:
                raise ValueError(f'{fid} has no printed page {page}')
            places = [dict(facsimile=fid, kind='page', key=str(page), title=f'p. {page}', page=index, last=index, certain=1)]
        else:
            fid = resolve_id(db, fid)
            places = [dict(facsimile=fid, kind='contents', key=r['key'], title=r['title'], depth=r['depth'], page=r['page'],
                           last=r['page'], certain=1)
                      for r in db.execute('SELECT * FROM contents WHERE facsimile=? ORDER BY ord', (fid,))]
        info = {r['id']: dict(r) for r in db.execute('SELECT id, short, file FROM facsimiles')}
        for p in places:
            row = db.execute('SELECT label FROM pages WHERE facsimile=? AND page=?', (p['facsimile'], p['page'])).fetchone()
            p['printed'] = row['label'] if row else ''
            p['work'] = info[p['facsimile']]['short']
            p['path'] = str(folder_of(home) / info[p['facsimile']]['file'])
        return places
    finally:
        db.close()


def audio(home, book=None, chapter=None):
    """The recording's chapters (or a book's, or one chapter), each with its file on this Mac (if
    there) and its address at the source."""
    db = connect(home)
    try:
        info = {r['key']: r['value'] for r in db.execute("SELECT key, value FROM info WHERE key LIKE 'audio_%'")}
        q, args = 'SELECT book, chapter, file, bytes, sha256, seconds FROM audio', []
        if book:
            q += ' WHERE book=?' + (' AND chapter=?' if chapter else '')
            args = [book] + ([chapter] if chapter else [])
        rows = [dict(r) for r in db.execute(q + ' ORDER BY ord', args)]
        folder = Path(info.get('audio_folder', '/nonexistent'))
        for r in rows:
            r['path'] = str(folder / r['file']) if (folder / r['file']).exists() else ''
            r['url'] = info.get('audio_base', '') + r['file']
        return {'info': info, 'chapters': rows}
    finally:
        db.close()


def main(argv=None):
    parser = argparse.ArgumentParser(description='Download and index the facsimiles and the WEB recording.')
    parser.add_argument('folder', type=Path, help='the downloads folder, e.g. "~/Downloads/Words of Life data"')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--no-audio', action='store_true', help='leave out the 1.3 GB recording')
    parser.add_argument('--fetch-only', action='store_true', help='download only')
    args = parser.parse_args(argv)
    log = lambda line: print(line, flush=True)  # noqa: E731
    fetch_scans(args.folder, log)
    if not args.no_audio:
        fetch_audio(args.folder, log)
    if args.fetch_only:
        return 0
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    log(f'built {build(home, args.folder, log, audio=not args.no_audio)}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
