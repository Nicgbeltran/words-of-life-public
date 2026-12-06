"""The IVP Bible Background Commentary in the library: its notes on the verses (the commentary `ivp`),
each section's heading and opening paragraphs, the New Testament's introductions to its books and the
Psalms' common concepts (book introductions), its essays and the Old Testament's boxed sidebars (the
dictionary `ivp-articles`, a sidebar on the passage it's printed beside), both glossaries
(`ivp-glossary`, which the notes' starred words open) and the maps and charts (pictures `ivp-maps`).

Loaded by `server.library` from `IVP/ivp.json` and `IVP/pictures/` in the downloads folder, which
`scripts/ivp_ebook.py extract` reads out of the two PDFs. The text is InterVarsity Press's (all
rights reserved): it is in the library for the author's own study on his own devices, and like the rest
of the library it is never exported.

Every note keeps the book's look as styled blocks in `styled` (kind 'comment', keyed by the comment's
rowid; 'intro' by "source|book"; 'article' by the article's id), zlib-compressed JSON in the
language entries' format (server/language.py): headings, paragraphs, tables, and spans in bold,
italic, small capitals or superscript, with {"gl": key, "t": words} for a starred glossary word. The
plain text beside it in `comments`, `intros` and `articles` is for search, the meaning index, `wol`
and anything that shows words alone.
"""
import json
import re
import zlib

from server.macarthur import MOST_CHAPTERS, position, references

SOURCE = 'ivp'
ARTICLES = 'ivp-articles'
GLOSSARY = 'ivp-glossary'
PICTURES = 'ivp-maps'
LICENCE = ('The IVP Bible Background Commentary: Old Testament © 2000 John H. Walton, Victor H. Matthews and Mark W. '
           'Chavalas; New Testament, second edition © 2014 Craig S. Keener; InterVarsity Press, all rights reserved. Read '
           'from the PDFs in the author’s Downloads for his own study; never exported')
STYLED = '''CREATE TABLE IF NOT EXISTS styled(source TEXT, kind TEXT, key TEXT, body BLOB, PRIMARY KEY(kind, key));'''
SMALL = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'from', 'in', 'into', 'of', 'on', 'or', 'over', 'the', 'to',
         'with', 'about'}


def words_of(spans):
    return ''.join(s if isinstance(s, str) else s.get('t', '') for s in spans)


def plain(blocks):
    """Blocks as plain paragraphs (blank lines between), a table a line a row."""
    out = []
    for b in blocks:
        if b.get('t') == 'tb':
            rows = [' | '.join(words_of(c['s']) for c in row) for row in b['rows']]
            out.append('\n'.join(([words_of(b['c'])] if b.get('c') else []) + rows))
        elif b.get('t') == 'h':
            out.append(' '.join(x for x in (b.get('m', ''), words_of(b['s'])) if x))
        else:
            out.append(words_of(b.get('s', [])))
    return '\n\n'.join(p.strip() for p in out if p.strip())


def packed(blocks):
    return zlib.compress(json.dumps(blocks, ensure_ascii=False, separators=(',', ':')).encode())


def title_case(caps):
    """A sidebar's capitals as a title: "THE DATE OF THE EXODUS" -> "The Date of the Exodus";
    Roman numerals and dates stay as they are ("Tiglath-Pileser III, 734-732")."""
    out = []
    for n, word in enumerate(caps.split()):
        bare = re.sub(r'\W', '', word)
        if re.fullmatch(r'[IVXL]+', bare) and len(bare) > 1 or bare.isdigit():
            out.append(word)
        elif n and bare.lower() in SMALL:
            out.append(word.lower())
        else:
            out.append('-'.join(p[:1].upper() + p[1:].lower() for p in word.split('-')))
    return ' '.join(out).replace('’S', '’s')


def with_lemma(note):
    """A note's blocks with its Old Testament lemma run into the first paragraph, bold, as printed."""
    blocks = [dict(b) for b in note['blocks']]
    lemma = note.get('lemma') or []
    if not lemma:
        return blocks
    head = [s if isinstance(s, dict) and 'gl' in s else
            {'t': s if isinstance(s, str) else s.get('t', ''), 'y': ('b' + ('i' if isinstance(s, dict) and 'i' in s.get('y', '') else ''))}
            for s in lemma]
    first = next((i for i, b in enumerate(blocks) if b.get('t') == 'p'), None)
    if first is None:
        return [{'t': 'p', 's': head}] + blocks
    blocks[first] = {**blocks[first], 's': head + [' '] + list(blocks[first]['s'])}
    return blocks


def heading(section):
    """A section's heading as the book sets it: its passage ("18:1-11", "13:23—14:48") over its title."""
    c1, v1, c2, v2 = section['range']
    numbers = f'{c1}:{v1}' + ('' if (c2, v2) == (c1, v1) else (f'—{c2}:{v2}' if c2 != c1 else f'-{v2}'))
    if v2 >= 999:
        numbers = f'Psalms {c1}' + (f'—{c2}' if c2 != c1 else '')
    return {'t': 'h', 'm': numbers, 's': [section['title']]}


def rows_for(book, places, text):
    """A note's rows: one on each chapter it covers (as MacArthur's notes are kept)."""
    rows = []
    for c1, v1, c2, v2 in places:
        v1, v2 = max(v1, 1), max(v2, 1)
        for c in range(c1, min(c2, c1 + MOST_CHAPTERS - 1) + 1):
            rows.append((SOURCE, book, c, v1 if c == c1 else 1, v2 if c == c2 else 999, text))
    return rows


def comment(db, row, blocks):
    cur = db.execute('INSERT INTO comments VALUES(?,?,?,?,?,?)', row)
    db.execute('INSERT INTO styled VALUES(?,?,?,?)', (SOURCE, 'comment', str(cur.lastrowid), packed(blocks)))


def article(db, source, key, title, blocks, books, main=()):
    text = plain(blocks)
    found = list(dict.fromkeys((b, s, f) for _, b, s, f in references(text, books)))
    refs = list(dict.fromkeys(list(main) + found))
    cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)', (source, key, title, text, len(refs)))
    db.executemany('INSERT INTO article_refs VALUES(?,?,?,?,?)', [(cur.lastrowid, b, s, f, int((b, s, f) in main)) for b, s, f in refs])
    db.execute('INSERT INTO styled VALUES(?,?,?,?)', (source, 'article', str(cur.lastrowid), packed(blocks)))
    return len(refs)


def load(db, folder, log, books):
    path = folder / 'IVP' / 'ivp.json'
    if not path.exists():
        return 0
    data = json.loads(path.read_text(encoding='utf-8'))
    db.executescript(STYLED)
    parts = 0

    # The notes, verse by verse; a section's heading and opening paragraphs on its whole passage, or
    # (with none) its heading over its first note, as the book prints it once.
    count = intros = 0
    for b in data['books']:
        book = b['book']
        for section in b['sections']:
            head = heading(section) if section['title'] else None
            if section['intro']:
                blocks = ([head] if head else []) + section['intro']
                c1, v1, c2, v2 = section['range']
                for row in rows_for(book, [(c1, v1, c2, v2)], plain(blocks)):
                    comment(db, row, blocks)
                    count += 1
                head = None
            for note in section['notes']:
                blocks = with_lemma(note)
                words = plain(blocks)  # the note's own words (a heading over it is the section's)
                for n, row in enumerate(rows_for(book, [tuple(p) for p in note['places']], words)):
                    # The heading over the note's first place only, as printed.
                    comment(db, row, [head] + blocks if head and n == 0 else blocks)
                    count += 1
                head = None
        if b['intro']:
            db.execute('INSERT INTO intros VALUES(?,?,?)', (SOURCE, book, plain(b['intro'])))
            db.execute('INSERT INTO styled VALUES(?,?,?,?)', (SOURCE, 'intro', f'{SOURCE}|{book}', packed(b['intro'])))
            intros += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (SOURCE, 'commentary', 'The IVP Bible Background Commentary', 'IVP Background', LICENCE, count, -1))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, 'Study notes', 0))
    log(f'IVP Bible Background Commentary: {count:,} comments, {intros} book introductions')
    parts += 1

    # Essays and sidebars, on the passages they cite; a sidebar also on the section it's printed beside.
    chapters = dict(books)
    n = refs = 0
    for e in data['essays']:
        refs += article(db, ARTICLES, e['title'], e['title'], e['blocks'], books)
        n += 1
    for s in data['sidebars']:
        title = title_case(s['title'])
        main = []
        if s.get('book') in chapters:
            # The section it's printed beside ("at": its passage, or an older extraction's first verse).
            c1, v1, c2, v2 = (s['at'] + [s['at'][0], 999])[:4] if len(s['at']) == 2 else s['at']
            main = [(s['book'], position(c1, v1), position(c2, v2))]
        refs += article(db, ARTICLES, title, title, s['blocks'], books, main)
        n += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (ARTICLES, 'dictionary', 'IVP Bible Background Commentary essays and sidebars', 'IVP Background', LICENCE, n, -3))
    log(f'IVP Bible Background Commentary essays and sidebars: {n} articles, {refs:,} references')
    parts += 1

    # The glossaries, which the starred words open (by key, "nt:Messiah").
    g = 0
    for e in data['glossary']:
        article(db, GLOSSARY, e['key'], e['term'], e['blocks'], books)
        g += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (GLOSSARY, 'dictionary', 'IVP Bible Background Commentary glossaries', 'IVP glossary', LICENCE, g, 6))
    log(f'IVP Bible Background Commentary glossaries: {g} entries')
    parts += 1

    # The maps and charts, on the passages they draw.
    count = 0
    for order, picture in enumerate(data['pictures']):
        image = folder / 'IVP' / picture['file']
        if not image.exists():
            continue
        found = [(book, position(c1, 1), position(c2, 999)) for book, c1, c2 in picture['places'] if book in chapters]
        cur = db.execute('INSERT INTO pictures(source,title,image,ord) VALUES(?,?,?,?)',
                         (PICTURES, picture['title'], image.read_bytes(), order))
        db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(found)])
        count += 1
    if count:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (PICTURES, 'maps', 'IVP Bible Background Commentary maps and charts', 'IVP Background', LICENCE, count, 3))
        log(f'IVP Bible Background Commentary maps and charts: {count} pictures')
        parts += 1
    return parts
