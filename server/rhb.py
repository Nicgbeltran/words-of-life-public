"""The Reformation Heritage KJV Study Bible in the library: its study notes and outline (the
commentary `rhb`), each chapter's summary (its overview) and Thoughts for Personal/Family Worship
(a note on the whole chapter), its introductions to the books, its doctrinal articles, the
introductions to the parts of the Bible and its essays (dictionary `rhb-articles`), and its Study
Helps' How to Live as a Christian and Twenty Centuries of Church History (dictionary `rhb-helps`).

Loaded by `server.library` from `RHB/rhb.json` in the downloads folder, which `scripts/rhb_pdf.py
extract` reads out of the e-book. The notes and articles are Reformation Heritage Books' (all rights
reserved): in the library for the author's own study on his own devices, and never exported. The KJV
text itself is the library's own KJV, not read from here.

Each note keeps the e-book's look in the `styled` table (server/ivp.py's blocks): its headwords (the
KJV's words) in italics, the outline's headings over the note they open, as printed once.
"""
import json
import re

from server.ivp import STYLED, article, packed, plain, title_case
from server.lasb import comment_rows
from server.macarthur import position

NOTES = 'rhb'
ARTICLES = 'rhb-articles'
HELPS = 'rhb-helps'
LICENCE = ('Study notes and helps from The Reformation Heritage KJV Study Bible © 2014 by Reformation Heritage '
           'Books (Joel R. Beeke, general editor). All rights reserved. Read from the e-book in the author’s '
           'Downloads for his own study; never exported')
THOUGHTS = 'Thoughts for Personal/Family Worship'
HELP_GROUPS = ('How to Live as a Christian', 'Twenty Centuries of Church History')


def heading(block):
    """An outline heading as the apps show it: the e-book's capitals in title case ("The Creation
    and Corruption of the World (1:1—11:32)"), "vv." and "Pss." as written in the notes."""
    words = plain([block])
    if words.upper() == words:
        words = title_case(words)
        words = re.sub(r'\b(?:vv?|chs?)\.', lambda m: m[0].lower(), words, flags=re.I)  # (VV. reads as a numeral)
    return {'t': 'h', 's': [words]}


def items(blocks):
    """A Thoughts list as paragraphs, each with its number ("1. Consider the power of God…"): the
    note cards show paragraphs, not list items."""
    out = []
    for b in blocks:
        if b.get('t') == 'li':
            out.append({'t': 'p', 's': [f"{b.get('m', '')} ".lstrip()] + list(b['s'])})
        else:
            out.append(b)
    return out


def note_blocks(note, on=None):
    heads = [heading(h) if h['t'] == 'h' else h for h in note.get('heads', [])]
    blocks = [dict(b) for b in note['blocks']] or [{'t': 'p', 's': ['']}]
    if on:
        blocks[0] = {'t': 'p', 's': [{'t': on + ' ', 'y': 'i'}] + list(blocks[0]['s'])}
    return heads + blocks


def load(db, folder, log, books):
    path = folder / 'RHB' / 'rhb.json'
    if not path.exists():
        return 0
    data = json.loads(path.read_text(encoding='utf-8'))
    chapters = dict(books)
    db.executescript(STYLED)
    parts = 0

    count = intros = overviews = 0
    for b in data['books']:
        book = b['book']
        last = chapters.get(book, 150)
        for note in b['notes']:
            places = [p for p in note['places'] if 1 <= p[0] <= last]
            if not places:
                continue
            words = plain(note_blocks(note))
            for row in comment_rows(NOTES, book, places, words):
                # A note over several chapters opens "On 1:3–2:7." there too (comment_rows' plain words).
                on = re.match(r'On [^ ]+\.', row[5])[0] if row[5] != words else None
                cur = db.execute('INSERT INTO comments VALUES(?,?,?,?,?,?)', row)
                db.execute('INSERT INTO styled VALUES(?,?,?,?)', (NOTES, 'comment', str(cur.lastrowid), packed(note_blocks(note, on))))
                count += 1
        # Each chapter's Thoughts for Personal/Family Worship, a note on the whole chapter.
        for chapter, blocks in b.get('thoughts', {}).items():
            chapter = int(chapter)
            if not (1 <= chapter <= last and blocks):
                continue
            styled = [{'t': 'h', 's': [THOUGHTS]}] + items(blocks)
            cur = db.execute('INSERT INTO comments VALUES(?,?,?,?,?,?)', (NOTES, book, chapter, 1, 999, plain(styled)))
            db.execute('INSERT INTO styled VALUES(?,?,?,?)', (NOTES, 'comment', str(cur.lastrowid), packed(styled)))
            count += 1
        for chapter, text in b.get('overviews', {}).items():
            if 1 <= int(chapter) <= last and text:
                db.execute('INSERT INTO chapter_intros VALUES(?,?,?,?)', (NOTES, book, int(chapter), text))
                overviews += 1
        if b.get('intro'):
            db.execute('INSERT INTO intros VALUES(?,?,?)', (NOTES, book, plain(b['intro'])))
            db.execute('INSERT INTO styled VALUES(?,?,?,?)', (NOTES, 'intro', f'{NOTES}|{book}', packed(b['intro'])))
            intros += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (NOTES, 'commentary', 'The Reformation Heritage KJV Study Bible notes', 'Reformation Heritage', LICENCE, count, -1))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (NOTES, 'Study notes', 0))
    log(f'Reformation Heritage KJV Study Bible notes: {count:,} comments, {overviews:,} chapter summaries, '
        f'{intros} book introductions')
    parts += 1

    # The articles, on the verses they cite; a doctrinal article also on the chapters whose heading
    # points to it ("(see article: The Fall of Man)" under Genesis 3), which the apps show as a chip.
    for source, name, wanted in [(ARTICLES, 'Reformation Heritage KJV Study Bible articles', lambda g: g not in HELP_GROUPS),
                                 (HELPS, 'Reformation Heritage KJV Study Bible: How to Live as a Christian; Twenty '
                                         'Centuries of Church History', lambda g: g in HELP_GROUPS)]:
        found = refs = 0
        for a in data['articles']:
            if not (wanted(a.get('group')) and a.get('blocks')):
                continue
            main = [(bk, position(c, 1), position(c, 999)) for bk, c in a.get('chapters', [])
                    if 1 <= c <= chapters.get(bk, 0)]
            refs += article(db, source, a['title'], a['title'], a['blocks'], books, main)
            found += 1
        if found:
            db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                       (source, 'dictionary', name, 'Reformation Heritage', LICENCE, found, -2))
            log(f'{name}: {found} articles, {refs:,} references')
            parts += 1
    return parts
