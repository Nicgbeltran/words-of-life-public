"""Two more daily readings for the library (library.sqlite3's `devotional` and `reading_calendar`):

- Jean Koechlin's *Day by Day* (STEM Publishing's five English EPUBs, Year 1 to Year 5): a
  reading a day through the Bible in five years, each day's passage and his short comment. It is
  a plan the Mac app starts (Model/Daily.swift): `reading_calendar` holds the 1,825 days'
  readings as plan "koechlin", day "Y-MM-DD" (Year 1, 1 January is "1-01-01"; no 29 February),
  and `devotional` holds each day's comment under the same day, source "koechlin". The EPUBs
  print the King James text of each reading; the apps show NASB95 instead, so it isn't kept.
  Koechlin died in 2009: this is not public domain but STEM's edition for personal study.
  Some passages are left out by design (Year 3 reads Psalms 1–41 only): it is not every verse
  of the Bible.
- John Piper's two books of Advent readings, *Good News of Great Joy* and *The Dawning of
  Indestructible Joy* (his copies of Desiring God's free PDFs, all rights reserved; server/piper_advent.py):
  sources "piper-good-news" and "piper-dawning", days "12-01" to "12-25", the introduction on "11-30"
  and on "12-25" the conclusion as the evening's reading. Each day's passage is kept as Piper printed it.
- Paul David Tripp's *Come, Let Us Adore Him* (his copy, all rights reserved; read by server.books from
  local-books.json's spec): source "tripp-adore", days "12-01" to "12-31" and the introduction on
  "11-30", each day titled by its central theme and on the verse of its "For further study" line (Tripp
  prints no passage, so the card shows it in NASB95).
- Spurgeon's *Faith's Checkbook* (1888) as a reading for each day of the year (source
  "faiths-checkbook", day "MM-DD"), from the same CCEL file the classic books read
  (CCEL/books/spurgeon-checkbook.xml.gz), so nothing is downloaded twice.

    python3 -m server.opendata "$HOME/Downloads/Words of Life data"
    python3 -m server.library "$HOME/Downloads/Words of Life data"
"""
import gzip
import html
import json
import re
import zipfile
from datetime import date, timedelta
from pathlib import Path

from server import piper_advent
from server.harmony import ranges, title_case

KOECHLIN_YEARS = 5
KOECHLIN_FILES = [f'STEM/koechlin/DaybyDayYear{n}.epub' for n in range(1, KOECHLIN_YEARS + 1)]
DOWNLOADS = {name: f'https://www.stempublishing.com/authors/koechlin/dbd/en/{Path(name).name}' for name in KOECHLIN_FILES}
KOECHLIN = ('koechlin', 'Day by Day: the Bible in five years, with a short comment each day (Jean Koechlin)', 'Day by Day',
            'Jean Koechlin (1918–2009), translated from “Chaque jour les Écritures” (La Bonne Semence): STEM Publishing’s '
            'English edition (stempublishing.com/authors/koechlin/dbd), free for personal study; not public domain. Some '
            'passages are left out by design')
CHECKBOOK_FILE = 'CCEL/books/spurgeon-checkbook.xml.gz'
CHECKBOOK = ('faiths-checkbook', 'Faith’s Checkbook (C. H. Spurgeon, 1888)', 'Faith’s Checkbook',
             'Public domain (1888); CCEL edition')
MONTHS = {m: i for i, m in enumerate(['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'], 1)}


def koechlin_day(index):
    """The plan's day (0 to 1,824) as Koechlin's key: year, then the date of a year without 29
    February ("1-01-01" … "5-12-31")."""
    year, n = divmod(int(index), 365)
    day = date(2025, 1, 1) + timedelta(days=n)
    return f'{year + 1}-{day.month:02}-{day.day:02}'


def koechlin_index(key):
    """The plan's day for Koechlin's key ("2-03-01" -> 424), or None."""
    m = re.fullmatch(r'([1-5])-(\d\d)-(\d\d)', key or '')
    if not m:
        return None
    try:
        n = (date(2025, int(m[2]), int(m[3])) - date(2025, 1, 1)).days
    except ValueError:
        return None
    return (int(m[1]) - 1) * 365 + n


def plain_paragraphs(markup):
    """A comment's paragraphs as text, italics and all tags dropped."""
    out = []
    for p in re.findall(r'<p\b[^>]*>(.*?)</p>', markup, re.S):
        words = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', p)).split())
        if words:
            out.append(words)
    return '\n\n'.join(out)


def reading_codes(text, books, verses=None):
    """A day's passages ("Genesis 7:17-24; Genesis 8:1-5", "Psalms 92, Psalms 93", "Isaiah
    56:1-57:2") as the calendar's readings, each within one chapter ("Genesis 7:17-24", "Psalms
    92"), as M'Cheyne's are; and the first passage as (book, start, finish)."""
    found = ranges(text, books, verses)
    codes = []
    for book, start, finish in found:
        (c1, v1), (c2, v2) = divmod(start, 1000), divmod(finish, 1000)
        for c in range(c1, c2 + 1):
            first = v1 if c == c1 else 1
            last = v2 if c == c2 else 999
            if last == 999 and verses is not None:
                last = (verses.get(book) or [999] * c)[c - 1]
                if first == 1:
                    last = 999
            if first == 1 and last == 999:
                codes.append(f'{book} {c}')
            else:
                codes.append(f'{book} {c}:{first}' + (f'-{last}' if last != first else ''))
    return codes, found


def read_koechlin(folder, books, verses=None):
    """[(key, printed reference, [codes], first passage, comment)] for the five years, in order."""
    days = []
    for name in KOECHLIN_FILES:
        path = Path(folder) / name
        if not path.exists():
            return []
        with zipfile.ZipFile(path) as archive:
            parts = sorted(n for n in archive.namelist() if re.search(r'_split_\d+\.html$', n))
            text = ''.join(archive.read(n).decode('utf-8') for n in parts)
        for m in re.finditer(r'<div id="R(\d)(\d\d)(\d\d)" class="scriptureRef">(.*?)</div>', text, re.S):
            key = f'{m[1]}-{m[2]}-{m[3]}'
            printed = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', m[4])).split())
            comment = re.search(rf'<div id="C{m[1]}{m[2]}{m[3]}" class="commentary">(.*?)</div>', text, re.S)
            codes, found = reading_codes(printed, books, verses)
            days.append((key, printed, codes, found[0] if found else None, plain_paragraphs(comment[1]) if comment else ''))
    return days


def load_koechlin(db, folder, log, books, verses=None):
    days = read_koechlin(folder, books, verses)
    if not days:
        return 0
    expected = [koechlin_day(i) for i in range(KOECHLIN_YEARS * 365)]
    if [d[0] for d in days] != expected:
        raise ValueError('Day by Day: the EPUBs’ days are not the five years’ 1,825 in order')
    db.executemany('INSERT INTO reading_calendar VALUES(?,?,?)', [('koechlin', key, json.dumps(codes)) for key, _, codes, _, _ in days])
    db.executemany('INSERT OR REPLACE INTO devotional VALUES(?,?,?,?,?,?,?,?,?)',
                   [(KOECHLIN[0], key, 'day', printed, '', *(first or (None, None, None)), comment)
                    for key, printed, _, first, comment in days])
    # A calendar (a plan to start), so it isn't offered with the readings for a date.
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (KOECHLIN[0], 'calendar', *KOECHLIN[1:], len(days), 1))
    log(f'Day by Day (Koechlin): {len(days)} days over {KOECHLIN_YEARS} years, '
        f'{sum(len(d[2]) for d in days)} readings')
    return 1


def read_checkbook(path, osis_range):
    """[(MM-DD, title, quote, first passage, text)] from CCEL's Faith's Checkbook: each day's date,
    heading, verse as Spurgeon quotes it, and his reading."""
    text = gzip.decompress(Path(path).read_bytes()).decode('utf-8')
    body = text[text.find('<div1 id="iii"'):text.find('<div1 id="xv"')]
    days = []
    pieces = re.split(r'<p class="Date"[^>]*>(.*?)</p>', body, flags=re.S)
    for i in range(1, len(pieces) - 1, 2):
        label, chunk = ' '.join(re.sub(r'<[^>]+>', '', pieces[i]).split()), pieces[i + 1]
        m = re.match(r'([A-Za-z]{3})[a-z]*\.?\s+(\d{1,2})', label)
        if not m or m[1].lower() not in MONTHS:
            raise ValueError(f'Faith’s Checkbook: can’t read the date {label!r}')
        day = f'{MONTHS[m[1].lower()]:02}-{int(m[2]):02}'
        chunk = re.split(r'<div1\b', chunk)[0]
        title = ' '.join(html.unescape(re.sub(r'<[^>]+>', '', (re.search(r'<h3\b[^>]*>(.*?)</h3>', chunk, re.S) or [None, ''])[1])).split())
        verse = re.search(r'<p class="VerseQuote"[^>]*>(.*?)</p>', chunk, re.S)
        quote = ' '.join(html.unescape(re.sub(r'<scripRef\b.*?</scripRef>', '', verse[1], flags=re.S)).split()) if verse else ''
        quote = ' '.join(re.sub(r'<[^>]+>', '', quote).split())
        osis = re.search(r'osisRef="([^"]+)"', verse[1]) if verse else None
        found = osis_range(osis[1].split()[0]) if osis else None
        paragraphs = [' '.join(html.unescape(re.sub(r'<[^>]+>', '', p)).split())
                      for p in re.findall(r'<p\b(?![^>]*class="(?:Date|VerseQuote)")[^>]*>(.*?)</p>', chunk, re.S)]
        days.append((day, title_case(title), quote, found, '\n\n'.join(p for p in paragraphs if p)))
    return days


def load_checkbook(db, folder, log, osis_range):
    path = Path(folder) / CHECKBOOK_FILE
    if not path.exists():
        return 0
    days = read_checkbook(path, osis_range)
    if len({d[0] for d in days}) != len(days):
        raise ValueError('Faith’s Checkbook: a day twice')
    db.executemany('INSERT OR REPLACE INTO devotional VALUES(?,?,?,?,?,?,?,?,?)',
                   [(CHECKBOOK[0], day, 'day', title, quote, *(found or (None, None, None)), text)
                    for day, title, quote, found, text in days])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (CHECKBOOK[0], 'devotional', *CHECKBOOK[1:], len(days), 2))
    log(f'Faith’s Checkbook: {len(days)} days')
    return 1


# ----------------------------------------------------------------------------------- reading

def plan_day(study, today):
    """(plan name, its day 0–1,824 for `today`) from the study's Day by Day plan (the newest not
    removed), or None. The plan reads Koechlin's days in order from its first day."""
    try:
        plan = study.execute("SELECT name,start_on FROM reading_plans WHERE kind='koechlin' AND removed_at IS NULL "
                             'ORDER BY created_at DESC LIMIT 1').fetchone()
    except Exception:
        return None
    if not plan:
        return None
    return plan['name'], (today - date.fromisoformat(plan['start_on'])).days


def koechlin_reading(study, home, key=None, today=None):
    """A day of Koechlin's Day by Day: its passages in your NASB95 and his comment. Without a key,
    the day the study's Day by Day plan is on today, else Year 1's reading for today's date."""
    from server import harmony, library
    today = today or date.today()
    plan = None
    if key is None:
        found = plan_day(study, today)
        if found and 0 <= found[1] < KOECHLIN_YEARS * 365:
            plan = dict(name=found[0], day=found[1] + 1)
            key = koechlin_day(found[1])
        elif found:
            raise ValueError(f'“{found[0]}” is on day {found[1] + 1}, outside its 1,825 days; give --key (1-01-01 to 5-12-31)')
        else:
            key = f'1-{today.month:02}-{today.day:02}' if (today.month, today.day) != (2, 29) else '1-02-28'
    if koechlin_index(key) is None:
        raise ValueError('Give a day as Y-MM-DD, Year 1 to 5 (1-01-01 to 5-12-31; there is no 29 February)')
    if not library.installed(home):
        raise ValueError('The open library is not loaded')
    db = library.connect(home)
    try:
        r = db.execute("SELECT * FROM devotional WHERE source='koechlin' AND day=?", (key,)).fetchone()
        codes = db.execute("SELECT readings FROM reading_calendar WHERE plan='koechlin' AND day=?", (key,)).fetchone()
        source = db.execute("SELECT name,licence FROM sources WHERE id='koechlin'").fetchone()
    finally:
        db.close()
    if not r:
        raise ValueError('Koechlin’s Day by Day is not in the open library (python3 -m server.library FOLDER)')
    passages = []
    for code in json.loads(codes['readings']) if codes else []:
        for book, start, finish in ranges(code):
            found = harmony.verses_between(study, book, start, finish)
            passages.append(dict(reference=code, verses=[dict(chapter=c, verse=v, text=t) for c, v, t in found]))
    year, month, day = key.split('-')
    return dict(key=key, year=int(year), date=date(2025, int(month), int(day)).strftime('%-d %B'), printed=r['title'],
                plan=plan, passages=passages, comment=[p for p in r['text'].split('\n\n') if p],
                name=source['name'], licence=source['licence'])


def piper_range(ref, books):
    """The first passage of a day's reference as Piper prints it ("1 John 2:1–2; 3:7–8",
    "Matthew 2:1–2 (NASB)") as (book, start, finish), or None."""
    try:
        found = ranges(re.sub(r'\s*\([A-Z]+\)\s*$', '', ref), books)
    except (ValueError, KeyError):
        return None
    return found[0] if found else None


def load_piper(db, folder, log, books):
    """Piper's Advent readings, each book one devotional on the card; returns how many loaded."""
    loaded = 0
    for n, (_, source, file, title, short, written, _) in enumerate(piper_advent.WORKS):
        path = Path(folder) / 'Personal' / file
        if not path.exists():
            continue
        rows = piper_advent.rows(piper_advent.read(path), source, lambda ref: piper_range(ref, books))
        days = {r[1] for r in rows}
        if not {f'12-{d:02}' for d in range(1, 26)} <= days:
            raise ValueError(f'{short}: not every day from 1 to 25 December was read ({len(days)} days)')
        db.executemany('INSERT OR REPLACE INTO devotional VALUES(?,?,?,?,?,?,?,?,?)', rows)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (source, 'devotional', f'{title} (John Piper, {written})', short, piper_advent.licence(written),
                    len(rows), 3 + n))
        log(f'{short}: {len(rows)} readings, {sum(1 for r in rows if r[5])} with their passage')
        loaded += 1
    return loaded


TRIPP = ('tripp-adore', 'tripp-come-let-us-adore', 'Come, Let Us Adore Him: A Daily Advent Devotional (Paul David Tripp, 2017)',
         'Come, Let Us Adore Him')


def block_text(block):
    return ' '.join(''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in block['s']
                            if not isinstance(s, int)).split())


def tripp_rows(nodes, counts, blocks_of):
    """The devotional rows for Tripp's book from its [(depth, title, markup)]: "December N" on 12-NN,
    the introduction on 11-30; titled by the day's "Central theme:", on the first passage of its "For
    further study:" line, the text every block in order."""
    out = []
    for _, title, markup in nodes:
        m = re.fullmatch(r'December (\d{1,2})', title.strip())
        day = f'12-{int(m[1]):02}' if m and 1 <= int(m[1]) <= 31 else '11-30' if title.strip() == 'Introduction' else None
        if not day:
            continue
        blocks, _ = blocks_of(markup, counts, written=True)
        texts = [block_text(b) for b in blocks]
        theme = next((re.sub(r'^Central theme:\s*', '', t) for t in texts if t.startswith('Central theme:')), '')
        study = next((re.sub(r'^For further study:\s*', '', t) for t in texts if t.startswith('For further study:')), '')
        found = None
        if study:
            try:
                found = (ranges(study, counts) or [None])[0]
            except (ValueError, KeyError):
                found = None
        name = theme or title.strip()
        out.append((TRIPP[0], day, 'day', name, '', *(found or (None, None, None)), '\n\n'.join(t for t in texts if t)))
    return out


def load_tripp(db, folder, log, books):
    """Tripp's Advent readings on the card, when his copy is listed in local-books.json; returns 0 or 1."""
    from server import books as classic
    path = Path(folder) / 'Personal' / f'{TRIPP[1]}.pdf'
    if not path.exists() or TRIPP[1] not in classic.PDF_BOOKS:
        return 0
    entry = next(b for b in classic.BOOKS if b[0] == TRIPP[1])
    rows = tripp_rows(classic.read_module([path]), books, classic.blocks_of)
    days = {r[1] for r in rows}
    if not {f'12-{d:02}' for d in range(1, 32)} <= days:
        raise ValueError(f'{TRIPP[3]}: not every day from 1 to 31 December was read ({len(days)} days)')
    db.executemany('INSERT OR REPLACE INTO devotional VALUES(?,?,?,?,?,?,?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (TRIPP[0], 'devotional', TRIPP[2], TRIPP[3], entry[6], len(rows), 5))
    log(f'{TRIPP[3]}: {len(rows)} readings, {sum(1 for r in rows if r[5])} on a passage')
    return 1


def load(db, folder, log, books, osis_range, verses=None):
    """Koechlin's five years, Faith's Checkbook and the Advent readings (Piper's, Tripp's); returns how many loaded."""
    return (load_koechlin(db, folder, log, books, verses) + load_checkbook(db, folder, log, osis_range)
            + load_piper(db, folder, log, books) + load_tripp(db, folder, log, books))
