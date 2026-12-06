"""The NIV Life Application Study Bible, Third Edition, in the library: the NIV text (the
translation `NIV`, read beside NASB95 or as the page's own text, never in place of NASB95 in the
study), the Life Application notes and the book's outline (the commentary `lasb`), its
introductions to the books, its profiles of the Bible's people, charts and articles (dictionaries
`lasb-profiles`, `lasb-charts`, `lasb-articles`) and its maps (pictures `lasb-maps`).

Loaded by `server.library` from `LASB/lasb.json` and `LASB/pictures/` in the downloads folder,
which `scripts/lasb_epub.py extract` reads out of the e-book. The notes are Tyndale's and the NIV
Biblica's (all rights reserved): in the library for the author's own study on his own devices, and like
the rest of the library never exported.

A note's text is paragraphs (blank lines between them); one opening with a bold headword or a
heading (the outline's "A. The Story of Creation (1:1–2:4)") has it as its first line, which the
apps show bold, run in.
"""
import json
import re

from server.macarthur import position, references

NIV = 'NIV'
NOTES = 'lasb'
PROFILES = 'lasb-profiles'
CHARTS = 'lasb-charts'
ARTICLES = 'lasb-articles'
PICTURES = 'lasb-maps'
NOTES_LICENCE = ('Notes and study helps from the Life Application Study Bible, Third Edition © 1988, 1989, 1990, '
                 '1991, 1993, 1996, 2004, 2007, 2019 by Tyndale House Publishers. All rights reserved. Read from the '
                 'e-book in the author’s Downloads for his own study; never exported')
NIV_LICENCE = ('Scripture quotations taken from The Holy Bible, New International Version® NIV® Copyright © 1973, '
               '1978, 1984, 2011 by Biblica, Inc.™ Used by permission. All rights reserved worldwide. From the Life '
               'Application Study Bible e-book, for the author’s own study; never exported')
# A note on more chapters than this is kept on its first chapters only (MacArthur's rule).
MOST_CHAPTERS = 30


def comment_rows(source, book, places, text, most=MOST_CHAPTERS):
    """A note's rows: one on each chapter it covers. A note over several chapters opens with its
    passage ("On 1:3–2:7."), which the apps' "From verse 3" wouldn't say."""
    rows = []
    for c1, v1, c2, v2 in places:
        v1, v2 = max(v1, 1), max(v2, 1)
        shown = text
        if c2 > c1:
            first, _, rest = text.partition('\n\n')
            on = f'On {c1}:{v1}–{c2}:{v2}.'
            first = f'{on} {first}' if '\n' in first else f'{on}\n{first}'
            shown = first + ('\n\n' + rest if rest else '')
        for c in range(c1, min(c2, c1 + most - 1) + 1):
            rows.append((source, book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, shown))
    return rows


def own_places(ref, book, books):
    """An article's own passage ("Genesis 1:3–2:4", or "1:1" in its own book) as (book, start, finish)."""
    if not ref:
        return []
    if book and re.match(r'\d', ref):
        ref = f'{book} {ref}'
    return [(b, s, f) for _, b, s, f in references(ref, books)]


def load(db, folder, log, books):
    path = folder / 'LASB' / 'lasb.json'
    if not path.exists():
        return 0
    data = json.loads(path.read_text(encoding='utf-8'))
    chapters = dict(books)
    parts = 0

    # The NIV, beside the other translations (after the ESV).
    verses = [(NIV, b['book'], c, v, text, heading, json.dumps(notes, ensure_ascii=False) if notes else None)
              for b in data['books'] for c, v, text, heading, notes in b['verses']]
    db.executemany('INSERT INTO bible VALUES(?,?,?,?,?,?,?)', verses)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (NIV, 'translation', 'New International Version (2011)', NIV, NIV_LICENCE, len(verses), -1))
    log(f'New International Version (Life Application Study Bible): {len(verses):,} verses')
    parts += 1

    # The notes, the outline and the introductions, among the study notes.
    rows, intros = [], 0
    for b in data['books']:
        for note in b['notes']:
            places = [p for p in note['places'] if 1 <= p[0] <= chapters.get(b['book'], 150)]
            rows += comment_rows(NOTES, b['book'], places, note['text'])
        if b['intro']:
            db.execute('INSERT INTO intros VALUES(?,?,?)', (NOTES, b['book'], b['intro']))
            intros += 1
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (NOTES, 'commentary', 'Life Application Study Bible (NIV) notes', 'Life Application', NOTES_LICENCE, len(rows), -1))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (NOTES, 'Study notes', 0))
    log(f'Life Application Study Bible notes: {len(rows):,} comments, {intros} book introductions')
    parts += 1

    # Profiles, charts and articles, on the verses they cite; their own passage is theirs.
    for sid, group, name, short, order in [
            (PROFILES, 'profiles', 'Life Application Study Bible profiles', 'Life Application profile', -3),
            (CHARTS, 'charts', 'Life Application Study Bible charts', 'Life Application chart', -2),
            (ARTICLES, 'articles', 'Life Application Study Bible articles', 'Life Application', -2)]:
        count = refs = 0
        for article in data['articles']:
            if article['group'] != group:
                continue
            own = own_places(article.get('ref'), article.get('book'), books)
            cited = [(b, s, f) for _, b, s, f in references(article['text'], books)]
            found = list(dict.fromkeys(own + cited))
            text = (f'{article["ref"]}\n\n' if article.get('ref') else '') + article['text']
            cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                             (sid, article['title'], article['title'], text, len(found)))
            db.executemany('INSERT INTO article_refs VALUES(?,?,?,?,?)',
                           [(cur.lastrowid, b, s, f, int((b, s, f) in own)) for b, s, f in found])
            count += 1
            refs += len(found)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'dictionary', name, short, NOTES_LICENCE, count, order))
        log(f'{name}: {count} articles, {refs:,} references')
        parts += 1

    # The maps, on the passages their keys name, else the chapter their file is named for.
    count = 0
    for order, picture in enumerate(data['pictures']):
        image = folder / 'LASB' / picture['file']
        if not image.exists():
            continue
        found = [(b, s, f) for _, b, s, f in references(picture.get('caption') or '', books)]
        m = re.match(r'\d\d-\D+?(\d+)', picture['file'].split('/')[-1])
        if not found and picture.get('book') in chapters and m and 1 <= int(m[1]) <= chapters[picture['book']]:
            found.append((picture['book'], position(int(m[1]), 1), position(int(m[1]), 999)))
        if not found and picture.get('book') in chapters:
            found.append((picture['book'], position(1, 1), position(chapters[picture['book']], 999)))
        cur = db.execute('INSERT INTO pictures(source,title,image,ord) VALUES(?,?,?,?)',
                         (PICTURES, picture['title'], image.read_bytes(), order))
        db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(found)])
        count += 1
    if count:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (PICTURES, 'maps', 'Life Application Study Bible maps', 'Life Application', NOTES_LICENCE, count, 2))
        log(f'Life Application Study Bible maps: {count} pictures')
        parts += 1
    return parts
