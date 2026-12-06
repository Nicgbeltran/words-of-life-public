"""William MacDonald's Old Testament Digest, volume 1 (Genesis to Deuteronomy, © 1981 William
MacDonald), from plymouthbrethren.org, as the commentary `macdonald-ot-digest` in library.sqlite3:
an exposition chapter by chapter, so a commentary (each chapter's notes a comment on the chapter),
not a book. The site has only volume 1 (2026-11-21).

The site's licence on each page: "This work is licensed under a Creative Commons
Attribution-NonCommercial-ShareAlike 4.0 International License" (MacDonald's writings there are by
his permission, October 2004; server/books.py's PB_LICENCE). Each book's page (its outline, then a
heading a chapter) is read with server.htmlbooks' plymouthbrethren.org reader; the volume's
introduction opens Genesis's.
"""
import html
import re
from pathlib import Path

SOURCE = 'macdonald-ot-digest'
NAME = 'William MacDonald’s Old Testament Digest (Genesis–Deuteronomy)'
SHORT = 'MacDonald (OT Digest)'
PB = 'https://plymouthbrethren.org/article/'
# The volume's pages in order: its introduction, then a page a book.
PAGES = [(11824, None), (11825, 'Genesis'), (11826, 'Exodus'), (11827, 'Leviticus'), (11828, 'Numbers'),
         (11829, 'Deuteronomy')]
DOWNLOADS = {f'PlymouthBrethren/article-{n}.html': f'{PB}{n}' for n, _ in PAGES}
LICENCE = ('© 1981 William MacDonald; his, with his permission (October 2004), from plymouthbrethren.org, licensed CC BY-NC-SA '
           '4.0 (creativecommons.org/licenses/by-nc-sa/4.0): attributed, not sold. Based on the King James Version')
CHAPTER = re.compile(r'^Chapters?\s+(\d{1,3})(?:\s*(?:[-–—,]|and)\s*(\d{1,3}))?\b', re.I)


def words(markup):
    return ' '.join(html.unescape(re.sub(r'<[^>]+>', ' ', markup)).split())


def commentary(folder):
    """(rows, {book: introduction}), or None when the pages aren't downloaded."""
    from server.htmlbooks import pb_page
    base = Path(folder) / 'PlymouthBrethren'
    if not all((base / f'article-{n}.html').exists() for n, _ in PAGES):
        return None
    rows, intros, opening = [], {}, []
    for n, book in PAGES:
        title, items = pb_page(base / f'article-{n}.html')
        front, chapter, text = [], None, []

        def close():
            if chapter and text:
                c1, c2 = chapter
                for c in range(c1, c2 + 1):
                    rows.append((SOURCE, book, c, 1, 999, '\n\n'.join(text)))
        for item in items:
            if item[0] == 'h':
                head = words(item[2])
                if re.fullmatch(r'book navigation', head, re.I) or head.startswith('©'):
                    break
                m = CHAPTER.match(head) if book else None
                if m:
                    close()
                    chapter, text = (int(m[1]), int(m[2] or m[1])), [head]
                    continue
                (text if chapter else front).append(head)
                continue
            para = words(item[1])
            if para:
                (text if chapter else front).append(para)
        if not book:
            opening = [title] + front
            continue
        close()
        intro = (opening if book == 'Genesis' else []) + front
        if intro:
            intros[book] = '\n\n'.join(intro)
    return (rows, intros) if rows else None


def load(db, folder, log, order=220, group=('Brethren and dispensational', 6)):
    found = commentary(folder)
    if not found:
        return 0
    rows, intros = found
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    db.executemany('INSERT INTO intros VALUES(?,?,?)', [(SOURCE, b, t) for b, t in intros.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'commentary', NAME, SHORT, LICENCE, len(rows), order))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, *group))
    log(f'{NAME}: {len(rows):,} comments, {len(intros)} book introductions')
    return 1
