"""What modern editors added to old books, taken out of the copy of the library that may be shared
(scripts/public_library.py).

A book from 1845 is free, but a file of it may not be all from 1845: a later professor's footnotes, a
reprint's foreword, a dictionary entry someone pasted in. Each book below is read again from the
downloaded file with those words cut, so its text, references and search hold none of them. Only the
shared copy changes; the author's own library keeps them.
"""
from __future__ import annotations

import json
import re
import sqlite3
import zlib
from pathlib import Path

# The Institutes (Beveridge's 1845 translation): Robert Dunzweiler's notes to the electronic edition,
# "100 D100 These two assertions…", run on into Calvin's text with nothing to mark their end. For each,
# Calvin's own next words, found by comparing the file with the 1845 printing (archive.org,
# institutesofreli02calvuoft and institutesofthec03calvuoft).
CALVIN_GOES_ON = {
    100: 'They also amuse themselves', 101: 'arose, who limited the reign', 102: 'If they are not to be clothed',
    103: 'Nor is it enough to embrace', 104: 'let us learn, from her single title', 105: 'which is manifest to the eye',
    106: 'The knowledge of his body', 107: '</p> <p>10. We have said', 108: 'For although, at the very outset',
    109: 'But as soon as falsehood', 110: 'How long he remained here', 111: 'For our Lord suffered in the eighteenth',
    112: 'Still there is no mention of Peter', 113: 'And to Timothy he makes', 114: 'If they say that he was at Rome',
    115: 'I do not, however, attach much', 116: 'From the same fountain all', 117: 'I include the Psalms among',
    118: 'For Christ thus defined', 119: 'and, therefore, their writings', 120: 'In short, the jurisdiction of the ancient',
    121: 'for in the most exquisite', 122: 'For the truth of God is in itself', 123: 'Augustine speaks of the separation',
    124: 'Again, I hold that the words', 125: 'is not only false', 126: '</p> <p>20. It is here also',
    127: 'And certainly in this matter', 128: 'As to their objection that', 129: 'but I would somewhat curb',
    130: 'For the truth of circumcision', 131: 'for which they fight', 132: 'I must employ a short time',
    133: '“What the blood of the Lamb', 134: 'No man contends that circumcision',
}
ADDED_NOTE = re.compile(r'\b(\d+) D(\1)\b')


def cut(text: str, start: str, end: str) -> str:
    """`text` without what runs from `start` up to `end`; both must be there once, or the file has
    changed and someone must look again."""
    if text.count(start) != 1 or end not in text[text.index(start):]:
        raise SystemExit(f'the downloaded text has changed: no single {start[:50]!r} before {end[:50]!r}')
    at = text.index(start)
    return text[:at] + text[text.index(end, at):]


OPEN_TAG = re.compile(r'(<scripRef passage="([^"]+)">\2)(?!\s*</scripRef>)')


def close_references(markup: str) -> str:
    """The Institutes' file leaves 495 reference tags open ("(<scripRef passage="Ep. 39">Ep. 39. He himself…"),
    so everything up to the next closing tag reads as one long link, the references inside it lost (461 of
    them). Each label repeats its passage, so its end is known."""
    return OPEN_TAG.sub(r'\1</scripRef>', markup)


def institutes(titles: list[str], markup: str) -> str | None:
    if titles[-1] in ('Preface to the Electronic Edition', 'Introduction'):  # 1990s; John Murray, d. 1975
        return None
    while note := ADDED_NOTE.search(markup):
        goes_on = markup.find(CALVIN_GOES_ON[int(note[1])], note.end())
        if goes_on < 0:
            raise SystemExit(f'Institutes: where note {note[1]} ends has changed')
        markup = markup[:note.start()] + markup[goes_on:]
    return close_references(markup)


def gurnall(titles: list[str], markup: str) -> str | None:
    if 'Zodhiates' not in markup:
        return markup
    return cut(markup, '[4]The following is a series of quotes', '[5]<i>Callow')  # two dictionaries' entries


def olney(titles: list[str], markup: str) -> str | None:
    if 'Reprinted 1984' not in markup:
        return markup
    return cut(markup, '<p style="text-align:center" id="TitlePg-p1">', '<pb n="i" id="TitlePg-Page_i"')  # a 1979 foreword


def walther(titles: list[str], markup: str) -> str | None:
    """The lectures (1929, never copyrighted) and the sermons their publisher gave away stay; eight
    sermons translated in 1960, with no word of who may share them, go."""
    if titles[0] == 'Sermons Part 2':
        return None
    return re.sub(r'[^<>\n]*Donald E\. Heck[^<>\n]*', '', markup)


def torrey(titles: list[str], markup: str) -> str | None:
    if 'Fifth printing' not in markup:
        return markup
    return re.sub(r'<h4\b[^>]*>(?:(?!</h4>).)*SPIRE B(?:(?!</h4>).)*</h4>|<h4\b[^>]*>(?:(?!</h4>).)*Fifth printing(?:(?!</h4>).)*</h4>',
                  '', markup, flags=re.S | re.I)  # a 1975 reprint's title page on a book of 1900


# Days of One Day at a Time that carry other people's words "by permission", with the page saying so.
OTHERS_WORDS = ('February 18', 'July 21', 'August 7', 'September 2', 'September 30', 'November 22', 'December 24')


def macdonald_days(titles: list[str], markup: str) -> str | None:
    return None if titles[-1] in OTHERS_WORDS or titles[-1] == 'Acknowledgements' else markup


EDITS = {'institutes': institutes, 'christian-in-complete-armour': gurnall, 'olney-hymns': olney,
         'law-and-gospel': walther, 'how-to-pray': torrey, 'macdonald-one-day-at-a-time': macdonald_days}

WHY = {
    'institutes': 'without a modern editor’s footnotes and introduction',
    'christian-in-complete-armour': 'without two modern dictionary entries in a note',
    'olney-hymns': 'without a 1979 foreword',
    'law-and-gospel': 'without eight sermons translated in 1960',
    'how-to-pray': 'without a 1975 reprint’s title page',
    'macdonald-one-day-at-a-time': 'without seven readings that quote other writers at length',
}

# Words that show an addition is still there.
TELLTALES = re.compile(r'Dunzweiler|\b(\d+) D\1\b|Zodhiates ©|Reprinted 1984 ISBN|Donald E\. Heck|Fifth printing March, 1975|'
                       r'Printed by permission of the Benson')
# The same, in the Expositor's Bible (a book that names a translation it quotes is another matter).
PASTED_BIBLE = re.compile(r'\bNASB\]|\(NKJV\)')


def read_again(db: sqlite3.Connection, downloads: Path, bid: str) -> dict:
    """Rewrites one book's sections from its downloaded file through EDITS[bid]. Untouched sections must
    read exactly as they do in the library, or this stops: the file and the library have parted."""
    from server import books, library
    entry, path = next((e, p) for e, p in books.modules(downloads) if e[0] == bid)
    edit = EDITS[bid]
    counts, verses = books.counts_for(downloads), library.kjv_counts(downloads)
    style = books.REF_STYLES.get(bid) if bid in books.WRITTEN_REFS else None
    hebrew = books.hebrew_for(downloads, verses, [entry]) if style else None
    nodes = books.shape(books.read_module(path), Path(entry[1]).name if isinstance(entry[1], str) else '')
    rows = db.execute('SELECT id, title, body FROM sections WHERE book=? ORDER BY ord', (bid,)).fetchall()
    if len(rows) != len(nodes):
        raise SystemExit(f'{bid}: {len(rows)} sections in the library, {len(nodes)} in its file')
    titles: list[str] = []
    gone = changed = 0
    for row, (depth, name, markup) in zip(rows, nodes):
        if 'Auto-modernized' in markup:
            markup = books.restore_wording(markup)
        titles = titles[:depth] + [name]
        context, own = books.section_context(style, titles, counts, hebrew) if style else (None, False)

        def read(text):
            return books.blocks_of(text, counts, written=bid in books.WRITTEN_REFS, verses=verses,
                                   expounds=books.expounded(titles), notes=bid in books.NOTED, context=context)
        new = edit(titles[:-1] + [row['title']] if depth else [row['title']], markup)
        if new == markup:
            continue
        db.execute('DELETE FROM section_refs WHERE section=?', (row['id'],))
        if new is None:
            db.execute('DELETE FROM section_writers WHERE section=?', (row['id'],))
            db.execute('DELETE FROM sections WHERE id=?', (row['id'],))
            gone += 1
            continue
        was = json.loads(zlib.decompress(row['body'])) if row['body'] else []
        if json.loads(json.dumps(read(markup)[0])) != was:
            raise SystemExit(f'{bid}: {row["title"]} reads differently from the library')
        if style:
            context, own = books.section_context(style, titles, counts, hebrew)
        blocks, cited = read(new)
        body = zlib.compress(json.dumps(blocks, ensure_ascii=False, separators=(',', ':')).encode(), 6) if blocks else None
        db.execute('UPDATE sections SET body=?, words=? WHERE id=?', (body, len(books.plain(blocks).split()), row['id']))
        if not re.search(r'\bindex\b', row['title'], re.I):
            db.executemany('INSERT INTO section_refs VALUES(?,?,?,?,?,?)', [(row['id'], *r) for r in dict.fromkeys(cited)])
        changed += 1
    if not gone and not changed:
        raise SystemExit(f'{bid}: nothing was taken out')
    tidy(db, bid)
    return {'sections_changed': changed, 'sections_gone': gone}


def tidy(db: sqlite3.Connection, bid: str) -> None:
    """After sections went: their place in the order, each one's children, and the book's totals."""
    left = [r['id'] for r in db.execute('SELECT id FROM sections WHERE book=? ORDER BY ord', (bid,))]
    db.executemany('UPDATE sections SET ord=? WHERE id=?', [(i, s) for i, s in enumerate(left)])
    db.execute('UPDATE sections SET children=(SELECT COUNT(*) FROM sections c WHERE c.parent=sections.id) WHERE book=?', (bid,))
    db.execute('''UPDATE books SET sections=?, words=(SELECT COALESCE(SUM(words),0) FROM sections WHERE book=books.id),
        refs=(SELECT COUNT(*) FROM section_refs WHERE section IN (SELECT id FROM sections WHERE book=books.id)) WHERE id=?''',
               (len(left), bid))


# The Expositor's Bible (1887-1896): whoever typed Mark pasted in two passages of modern Bibles.
def expositor(text: str) -> str:
    text = re.sub(r'\s*\[And when He had come back to Capernaum.*?Mark 2:1-12 NASB\]', '', text, flags=re.S)
    return re.sub(r'\s*"But when He had turned around and looked at His disciples.*?\(NKJV\)( \.)*', ' ', text, flags=re.S)


def clean_comments(db: sqlite3.Connection) -> int:
    changed = 0
    for row in db.execute("SELECT rowid AS id, text FROM comments WHERE source='expositors-bible' "
                          "AND (text LIKE '%NASB%' OR text LIKE '%NKJV%')").fetchall():
        new = expositor(row['text'])
        if new != row['text']:
            db.execute('UPDATE comments SET text=? WHERE rowid=?', (new, row['id']))
            changed += 1
    return changed
