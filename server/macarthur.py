"""The MacArthur Study Bible, ESV, in the library: John MacArthur's study notes (the commentary
`macarthur`), his introductions to the books, the ESV text (the translation `ESV`, read beside
NASB95, never in place of it), the book's articles and charts (dictionaries `macarthur-articles`
and `macarthur-charts`), its Index to Key Bible Doctrines (topics `macarthur-doctrines`) and its maps and
image charts (pictures `macarthur-maps`).

Loaded by `server.library` from `MacArthur/macarthur.json` and `MacArthur/pictures/` in the
downloads folder, which `scripts/macarthur_ebook.py extract` reads out of the e-book. The text is
Crossway's and Thomas Nelson's (all rights reserved): it is in the library for the author's own study
on his own devices, and like the rest of the library it is never exported.

A note's text is paragraphs (blank lines between them). A paragraph that opens with one of the
e-book's bold headwords has the headword as its first line ("A headword.\\nWhat it
means…"); the apps show it bold, run into what follows.
"""
import json
import re

from server.references import find_book

NOTES = 'macarthur'
ARTICLES = 'macarthur-articles'
CHARTS = 'macarthur-charts'
TOPICS = 'macarthur-doctrines'
PICTURES = 'macarthur-maps'
ESV = 'ESV'
NOTES_LICENCE = ('Study helps from The MacArthur Study Bible © 1997 Thomas Nelson, Inc.; The MacArthur Study Bible, '
                 'English Standard Version © 2010 Crossway. All rights reserved. Read from the e-book in the author’s '
                 'Downloads for his own study; never exported')
ESV_LICENCE = ('Scripture quotations are from The Holy Bible, English Standard Version® (ESV®), copyright © 2001 by '
               'Crossway, a publishing ministry of Good News Publishers. All rights reserved. ESV Text Edition: 2007. '
               'From The MacArthur Study Bible e-book, for the author’s own study; never exported')
# A section of notes running over more chapters than this is kept on its first chapters only.
MOST_CHAPTERS = 30

# A book's name as the e-book writes it ("Gen.", "1 Kings", "Song", "Phil.") and the references
# after it: "7:4, 10, 11", "40:28; 45:8, 12, 18", "1:2–2:3", "15ff.", "2–3" (chapters), "4" (a verse
# of a one-chapter book).
NAME = r'(?:[1-3] )?(?:Song of Solomon|Song of Sol\.|[A-Z][a-z]+\.?)'
NUMBERS = r'\d+(?::\d+)?[a-c]?(?:\s?[–-]\s?\d+(?::\d+)?[a-c]?)?(?:\s?ff\.?)?'
# (A number starting the next book's name, the 2 of "; 2 John", isn't one of the list's.)
CITED = re.compile(rf'(?<![\w.])({NAME})\s({NUMBERS}(?:\s?[,;]\s?(?![1-3] [A-Z]){NUMBERS})*)')


def position(chapter, verse):
    return int(chapter) * 1000 + int(verse)


def references(text, books):
    """(start index in the text, book, start, finish) for each reference, in order. A list after a
    book ("Isa. 40:28; 45:8, 12, 18") keeps its book and, after a comma, its chapter."""
    counts = dict(books)
    out, pos, text = [], 0, text or ''
    while m := CITED.search(text, pos):
        found = find_book(m[1].rstrip('.'), books)
        if not found:
            pos = m.start() + 1  # "God. 2 Tim. 3:16": the 2 may start the next name
            continue
        pos = m.end()
        book, chapters = found
        chapter = None
        for group in re.split(r'\s?;\s?', m[2]):
            for n, item in enumerate(re.split(r'\s?,\s?', group)):
                item = re.sub(r'\s?ff\.?$', '', item)
                item = re.sub(r'(?<=\d)[a-c]', '', item).replace(' ', '')  # "24:17–18a", half verses
                first, _, last = re.split(r'([–-])', item, maxsplit=1) + [''] * (2 if not re.search('[–-]', item) else 0)
                if ':' in first:
                    chapter, verse = map(int, first.split(':'))
                elif chapters == 1:
                    chapter, verse = 1, int(first)
                elif n == 0 or chapter is None:
                    # A chapter, or chapters ("Rev. 2–3").
                    a = int(first)
                    b = int(last) if last and ':' not in last else a
                    if 1 <= a <= b <= chapters:
                        out.append((m.start(), book, position(a, 1), position(b, 999)))
                    chapter = None
                    continue
                else:
                    verse = int(first)
                if last:
                    if ':' in last:
                        c2, v2 = map(int, last.split(':'))
                    else:
                        c2, v2 = chapter, int(last)
                else:
                    c2, v2 = chapter, verse
                if 1 <= chapter <= counts.get(book, 150) and position(c2, v2) >= position(chapter, verse):
                    out.append((m.start(), book, position(chapter, verse), position(c2, v2)))
    return out


def comment_rows(book, places, text):
    """A note's rows: one on each chapter it covers (a psalm's title is its first verse's). A note
    on a section over several chapters opens with the section ("On 17:1–27:34."), which the apps'
    "From verse 1" wouldn't say."""
    rows = []
    for c1, v1, c2, v2 in places:
        v1, v2 = max(v1, 1), max(v2, 1)
        shown = text
        if c2 > c1:
            first, _, rest = text.partition('\n\n')
            on = f'On {c1}:{v1}–{c2}:{v2}.'
            first = f'{on} {first}' if '\n' in first else f'{on}\n{first}'
            shown = first + ('\n\n' + rest if rest else '')
        for c in range(c1, min(c2, c1 + MOST_CHAPTERS - 1) + 1):
            rows.append((NOTES, book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, shown))
    return rows


def picture_title(picture):
    """A map's title with its date ("Table of Nations (c. 2200 B.C.)"), the caption's first line."""
    first = (picture.get('caption') or '').split('\n\n')[0].strip()
    if first and len(first) < 40 and re.search(r'\b(?:B\.C\.|A\.D\.)', first) and '(' not in picture['title']:
        return f'{picture["title"]} ({first})'
    return picture['title']


def doctrine_rows(doctrine, books):
    """A doctrine's lines as topic rows (order, heading, level, book, start, finish): each line's
    words before its references are its heading; a line under one without references ("Is named" over
    "A name. Neh. 8:3") is headed by both."""
    rows, parent = [], ''
    for level, line in doctrine['lines']:
        found = references(line, books)
        words = line[:found[0][0]] if found else line
        words = re.sub(r'[\s.,;:]+$', '', words).strip()
        if not found:
            if level == 0:
                parent = words
            continue
        if level == 0:
            parent = ''
        heading = f'{parent}: {words}' if level and parent else words
        for _, book, start, finish in found:
            rows.append((len(rows), heading, level, book, start, finish))
    return rows


def load(db, folder, log, books):
    path = folder / 'MacArthur' / 'macarthur.json'
    if not path.exists():
        return 0
    data = json.loads(path.read_text(encoding='utf-8'))
    parts = 0

    # The ESV, beside the other translations (first in their list).
    verses = [(ESV, b['book'], c, v, text, heading, json.dumps(notes, ensure_ascii=False) if notes else None)
              for b in data['books'] for c, v, text, heading, notes in b['verses']]
    db.executemany('INSERT INTO bible VALUES(?,?,?,?,?,?,?)', verses)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (ESV, 'translation', 'English Standard Version (2007 text)', ESV, ESV_LICENCE, len(verses), -1))
    log(f'English Standard Version (MacArthur Study Bible): {len(verses):,} verses')
    parts += 1

    # The study notes and introductions, first among the study notes.
    rows, intros = [], {}
    for b in data['books']:
        for places, text in b['notes']:
            rows += comment_rows(b['book'], places, text)
        if b['intro']:
            intros[b['book']] = b['intro']
    if '1 Kings' in intros and '2 Kings' not in intros:
        intros['2 Kings'] = ('MacArthur introduces 1 and 2 Kings together; this is his introduction to 1 Kings.\n\n'
                             + intros['1 Kings'])
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    db.executemany('INSERT INTO intros VALUES(?,?,?)', [(NOTES, b, t) for b, t in intros.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (NOTES, 'commentary', 'The MacArthur Study Bible (ESV) study notes', 'MacArthur', NOTES_LICENCE, len(rows), -1))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (NOTES, 'Study notes', 0))
    log(f'MacArthur Study Bible notes: {len(rows):,} comments, {len(intros)} book introductions')
    parts += 1

    # Articles and charts, on the verses they cite; a chart's references in its own book are its own.
    for sid, group, name, short in [(ARTICLES, 'articles', 'MacArthur Study Bible articles', 'MacArthur'),
                                    (CHARTS, 'charts', 'MacArthur Study Bible charts', 'MacArthur chart')]:
        count = refs = 0
        for article in data['articles']:
            if article['group'] != group or not article['text']:
                continue
            found = list(dict.fromkeys((b, s, f) for _, b, s, f in references(article['text'], books)))
            cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                             (sid, article['title'], article['title'], article['text'], len(found)))
            db.executemany('INSERT INTO article_refs VALUES(?,?,?,?,?)',
                           [(cur.lastrowid, b, s, f, int(b == article.get('book'))) for b, s, f in found])
            count += 1
            refs += len(found)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (sid, 'dictionary', name, short, NOTES_LICENCE, count, -5 if sid == ARTICLES else -4))
        log(f'{name}: {count} articles, {refs:,} references')
        parts += 1

    # The Index to Key Bible Doctrines.
    topics = refs = 0
    for doctrine in data['doctrines']:
        rows = doctrine_rows(doctrine, books)
        if not rows:
            continue
        cur = db.execute('INSERT INTO topics(source,name,refs) VALUES(?,?,?)', (TOPICS, doctrine['name'], len(rows)))
        db.executemany('INSERT INTO topic_refs VALUES(?,?,?,?,?,?,?)', [(cur.lastrowid, *r) for r in rows])
        topics += 1
        refs += len(rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (TOPICS, 'topics', 'MacArthur Study Bible: Key Bible Doctrines', 'MacArthur', NOTES_LICENCE, topics, -1))
    log(f'MacArthur Key Bible Doctrines: {topics} doctrines, {refs:,} references')
    parts += 1

    # Maps and image charts, on the chapters the notes print them beside.
    chapters = dict(books)
    count = 0
    for order, picture in enumerate(data['pictures']):
        image = folder / 'MacArthur' / picture['file']
        if not image.exists():
            continue
        found = []
        if picture.get('book') and picture.get('chapter'):
            found.append((picture['book'], position(picture['chapter'], 1), position(picture['chapter'], 999)))
        found += [(b, s, f) for _, b, s, f in references(picture.get('caption') or '', books)]
        if not found and picture.get('book'):
            found.append((picture['book'], position(1, 1), position(chapters.get(picture['book'], 1), 999)))
        cur = db.execute('INSERT INTO pictures(source,title,image,ord) VALUES(?,?,?,?)',
                         (PICTURES, picture_title(picture), image.read_bytes(), order))
        db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(found)])
        count += 1
    if count:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (PICTURES, 'maps', 'MacArthur Study Bible maps and charts', 'MacArthur', NOTES_LICENCE, count, 2))
        log(f'MacArthur Study Bible maps and charts: {count} pictures')
        parts += 1
    return parts
