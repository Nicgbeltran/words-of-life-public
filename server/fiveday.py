"""The Five Day Bible Reading Schedule (Lower Light Publications, fivedaybiblereading.com) as the reading
calendar `fiveday` in library.sqlite3: the Bible in a year in 52 weeks of five readings, the Old Testament
"as chronologically as possible", the Gospels spaced through the year.

Its terms (the schedule's download page, read 2026-11-21): "There is never a charge for the Five Day Bible
Reading Schedule and you can download it for free at any time and you may make all the copies you want, as
long as you don't alter or sell the Schedule." So its readings are kept exactly as printed, in its order: a
reading's books are written out in full ("Gen" is Genesis) and a range of chapters is split into its
chapters, so each can be ticked, and nothing is added, dropped or moved.

Read from the 2026 edition's PDF with poppler's `pdftotext -layout`: each "[ ] …" item belongs to the
"WEEK n" heading above it in its column; the weekly progress register ("[ ] 13 Mar 22-28") is left out.
The rows are keyed "W01-1" … "W52-5" (week, then reading). A plan in the Mac app lays them on the days
from its start, one each Monday to Friday (Model/Daily.swift `fiveDayDays`).
"""
import json
import re
import shutil
import subprocess
from pathlib import Path

from server.references import find_book

PLAN = 'fiveday'
NAME = 'Five Day Bible Reading Schedule'
SHORT = 'Five Day'
PDF = 'FiveDay/2026-5-Day-Bible-Reading-Schedule-black-and-white.pdf'
URL = 'https://www.fivedaybiblereading.com/wp-content/uploads/2025/12/2026-5-Day-Bible-Reading-Schedule-black-and-white.pdf'
DOWNLOADS = {PDF: URL}
LICENCE = ('© Lower Light Publications (fivedaybiblereading.com), 2026 edition: “you may make all the copies you want, as long '
           'as you don’t alter or sell the Schedule” (its download page). Its readings kept as printed, in its order; books '
           'written out and chapter ranges split into chapters so each can be ticked')
WEEKS, PER_WEEK = 52, 5
MONTHS = r'(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)'
ITEM = re.compile(r'WEEK (\d+)\b|\[ ?\][^\[]*')
PART = re.compile(r'^((?:[123] ?)?[A-Za-z][A-Za-z .]*?)\s*(\d[\d,\-\s]*)?$')


def layout_text(path):
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    return subprocess.run([tool, '-layout', '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout


def printed_readings(text):
    """The schedule's readings as printed, by week then day: {(week, n): "Gen 3-5; Mark 2"}. Each item goes
    to the nearest WEEK heading's column above it on its page."""
    found = {}
    for page in text.split('\f'):
        headings = []  # (line, column, week)
        items = []  # (line, column, text)
        for i, line in enumerate(page.split('\n')):
            for m in ITEM.finditer(line):
                if m[1]:
                    headings.append((i, m.start(), int(m[1])))
                    continue
                # An item ends at a wide gap (the next column, or the page's prose beside it).
                words = re.split(r'\s{2,}', re.sub(r'^\[ ?\]\s*', '', m.group()).strip())[0]
                if words and not re.match(rf'^\d+\s+{MONTHS}\b', words) and not re.fullmatch(r'\d+', words):
                    items.append((i, m.start(), words))
        for i, column, words in items:
            above = [h for h in headings if h[0] < i and abs(h[1] - column) <= 4]
            if not above:
                continue
            week = max(above)[2]
            n = sum(1 for key in found if key[0] == week) + 1
            found[(week, n)] = words
    return found


def chapters(words, books):
    """A printed reading's chapters in order: "Gen 3-5; Psalm 19" is Genesis 3, 4, 5, Psalms 19; "Ps 56, 57, 142"
    each psalm; a book named alone ("Malachi", "Haggai", "Jude") all its chapters."""
    out = []
    for part in words.split(';'):
        part = part.strip()
        if not part:
            continue
        m = PART.match(part)
        if not m:
            raise ValueError(f'Five Day: can’t read {part!r} in {words!r}')
        book = find_book(m[1].strip(), books)
        if not book:
            raise ValueError(f'Five Day: no book {m[1]!r} in {words!r}')
        name, count = book
        if not m[2]:
            out += [f'{name} {c}' for c in range(1, count + 1)]
            continue
        for piece in re.split(r'\s*,\s*', m[2].strip()):
            a, _, b = piece.partition('-')
            first, last = int(a), int(b or a)
            if not 1 <= first <= last <= count:
                raise ValueError(f'Five Day: {name} {piece} is outside the book, in {words!r}')
            out += [f'{name} {c}' for c in range(first, last + 1)]
    return out


def calendar(text, books):
    """{"W01-1": [chapters]} for all 260 readings, or a ValueError saying what's missing."""
    printed = printed_readings(text)
    wanted = {(w, n) for w in range(1, WEEKS + 1) for n in range(1, PER_WEEK + 1)}
    if set(printed) != wanted:
        missing = sorted(wanted - set(printed))[:5]
        raise ValueError(f'Five Day: read {len(printed)} readings, not {len(wanted)} (missing {missing})')
    return {f'W{w:02}-{n}': chapters(printed[(w, n)], books) for w, n in sorted(wanted)}


def load(db, folder, log, books):
    """The schedule's readings into reading_calendar (plan "fiveday") and its source row (a calendar,
    under Devotionals like M‘Cheyne's). books: (name, chapters), the library's."""
    path = Path(folder) / PDF
    if not path.exists():
        return 0
    days = calendar(layout_text(path), books)
    db.executemany('INSERT INTO reading_calendar VALUES(?,?,?)', [(PLAN, key, json.dumps(r)) for key, r in days.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (PLAN, 'calendar', NAME, SHORT, LICENCE, len(days), 2))
    log(f'Five Day Bible Reading Schedule: {len(days)} readings, {sum(map(len, days.values()))} chapters')
    return 1
