"""The NKJV Study Bible in the library: its study notes (the commentary `nkjv-notes`) and its
introductions to the books, its articles and the front matter's essays (dictionary `nkjv-articles`),
its Bible Times & Culture Notes (dictionary `nkjv-culture`) and its Word Focus studies (dictionary
`nkjv-words`, each on its Hebrew or Greek word's Strong's number, so a word study shows it).

Loaded by `server.library` from `NKJV/nkjv.json` in the downloads folder, which `scripts/nkjv_pdf.py
extract` reads out of the PDF. The notes and helps are Thomas Nelson's (all rights reserved): in the
library for the author's own study on his own devices, and never exported. The NKJV text itself isn't
read from here.

Each note keeps the book's look in the `styled` table (server/ivp.py's blocks): the words it explains
bold, as printed. An article, culture note or Word Focus is also on the verses whose notes are
printed on its page (its own passage, `main`), besides every verse it cites; a reference without a
book ("1:1, 26") is its own book's.
"""
import json
import re

from server.ivp import STYLED, packed, plain
from server.lasb import comment_rows
from server.macarthur import CITED, position, references

NOTES = 'nkjv-notes'
ARTICLES = 'nkjv-articles'
CULTURE = 'nkjv-culture'
WORDS = 'nkjv-words'
LICENCE = ('Study notes and helps from The NKJV Study Bible, Full Color Edition © 1997, 2007, 2014 by Thomas Nelson '
           '(Earl D. Radmacher, general editor). All rights reserved. Read from the PDF in the author’s Downloads for '
           'his own study; never exported')
# A reference with no book of its own: "1:1, 26", "12:3–5" (chapter and verse, so never a year).
# What may stand between a named reference and a bare one that is still its book's: its list's
# separators, more references and "and"/"or" ("John 3:16 and 5:24", "Rom. 8:28; 9:1, 2").
LIST_GAP = re.compile(r'(?:[\s;,:\d–-]|\band\b|\bor\b)*')
# A paragraph that ends as a sentence (or a clause) does; one that doesn't, before one that starts in
# lower case, is a line break the PDF read as a paragraph's.
SENTENCE_END = re.compile(r'[.!?;:”"’)\]—–]\s*$')
PASSAGE = re.compile(r'\d{1,3}:\d{1,3}(?:[–—-]\d{1,3}(?::\d{1,3})?)?')
BARE = re.compile(r'(?<![\w:.–—-])(\d{1,3}:\d{1,3}(?:[–-]\d{1,3}(?::\d{1,3})?)?(?:,\s?\d{1,3}(?![:\d])(?:[–-]\d{1,3})?)*)')
LANGUAGE = re.compile(r'\((?:Heb|Gk|Aram)\.\s*(?:pl\.\s*)?([^)]+)\)')


def cited(text, book, books):
    """(book, start, finish) for every reference in the text, in order; one without a book is the
    book's of the named reference its list follows ("John 3:16 and 5:24"), else the text's own book's.
    The book's em dash between chapters ("1:1—2:3") reads as a range."""
    text = re.sub(r'(?<=\d)—(?=\d)', '–', text or '')
    found, named = [], []
    for start, b, s, f in references(text, books):
        found.append((b, s, f))
        m = CITED.match(text, start)
        if m:
            named.append((m.start(), m.end(), b))
    names = dict(books)
    for m in BARE.finditer(text):
        if any(a <= m.start() < z for a, z, _ in named):
            continue
        owner = book
        before = [n for n in named if n[1] <= m.start()]
        if before:
            _, end, last = max(before, key=lambda n: n[1])
            if LIST_GAP.fullmatch(text[end:m.start()]):
                owner = last
        if owner in names:
            found += [(b, s, f) for _, b, s, f in references(f'{owner} {m[1]}', books)]
    return list(dict.fromkeys(found))


def joined(blocks):
    """The paragraphs as the book has them: one split mid-sentence by a line break is one again, and an
    outline entry whose passage wrapped onto a line of its own ("C. The made-up part" / "8:2—11:19")
    keeps it."""
    out = []
    for b in blocks:
        b = dict(b)
        if out and out[-1].get('t') == 'p' and b.get('t') == 'p':
            before, text = plain([out[-1]]), plain([b]).strip()
            if (before and text[:1].islower() and not SENTENCE_END.search(before)) or PASSAGE.fullmatch(text):
                out[-1] = {**out[-1], 's': list(out[-1]['s']) + ([] if before.endswith(' ') else [' ']) + list(b['s'])}
                continue
        out.append(b)
    return out


def note_blocks(note, on=None):
    blocks = joined(note.get('blocks') or []) or [{'t': 'p', 's': ['']}]
    if on:
        blocks[0] = {'t': 'p', 's': [{'t': on + ' ', 'y': 'i'}] + list(blocks[0]['s'])}
    return blocks


def word_title(study):
    """A Word Focus as its English words and the words they explain: "Made-up (’madeup)"; a box on
    two words "Made-up (madeupos); other (otheros)"."""
    out = []
    for w in study.get('words') or [{'word': study.get('title'), 'info': study.get('info')}]:
        m = LANGUAGE.search(w.get('info') or '')
        if w.get('word'):
            out.append(f"{w['word']} ({m[1].strip()})" if m else w['word'])
    return '; '.join(out)


def printed_on(data, chapters):
    """Where each page's notes are: (book, page) → (book, start, finish) from its first note's verse
    to its last's. A note over three chapters or more (a section's overview, "16:1—31:13") says
    nothing about where the page is, so it's left out."""
    spans = {}
    for b in data['books']:
        for note in b.get('notes', []):
            for c1, v1, c2, v2 in note.get('places', []):
                if not 1 <= c1 <= chapters.get(b['book'], 150) or c2 - c1 >= 2:
                    continue
                key = (b['book'], note.get('page'))
                s, f = position(c1, max(v1, 1)), position(min(c2, chapters.get(b['book'], 150)), max(v2, 1))
                old = spans.get(key)
                spans[key] = (min(old[0], s), max(old[1], f)) if old else (s, f)
    return spans


def own_passage(item, spans):
    """The verses whose notes are printed on an article's page (or, a page of its own, beside it)."""
    book, page = item.get('book'), item.get('page')
    for p in (page, page - 1 if page else None, page + 1 if page else None):
        if (book, p) in spans:
            s, f = spans[(book, p)]
            return [(book, s, f)]
    return []


def insert_article(db, source, title, blocks, main, refs):
    blocks = joined(blocks)
    text = plain(blocks)
    refs = list(dict.fromkeys(list(main) + list(refs)))
    cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)', (source, title, title, text, len(refs)))
    db.executemany('INSERT INTO article_refs VALUES(?,?,?,?,?)', [(cur.lastrowid, b, s, f, int((b, s, f) in main)) for b, s, f in refs])
    db.execute('INSERT INTO styled VALUES(?,?,?,?)', (source, 'article', str(cur.lastrowid), packed(blocks)))
    return cur.lastrowid, len(refs)


def load(db, folder, log, books):
    path = folder / 'NKJV' / 'nkjv.json'
    if not path.exists():
        return 0
    data = json.loads(path.read_text(encoding='utf-8'))
    chapters = dict(books)
    db.executescript(STYLED)
    parts = 0

    count = intros = 0
    for b in data['books']:
        book = b['book']
        last = chapters.get(book, 150)
        for note in b.get('notes', []):
            places = [p for p in note.get('places', []) if 1 <= p[0] <= last]
            words = plain(note_blocks(note))
            if not (places and words):
                continue
            for row in comment_rows(NOTES, book, places, words):
                # A note over several chapters opens "On 1:3–2:7." there too (comment_rows' plain words).
                on = re.match(r'On [^ ]+\.', row[5])[0] if row[5] != words else None
                cur = db.execute('INSERT INTO comments VALUES(?,?,?,?,?,?)', row)
                db.execute('INSERT INTO styled VALUES(?,?,?,?)', (NOTES, 'comment', str(cur.lastrowid), packed(note_blocks(note, on))))
                count += 1
        if b.get('intro'):
            intro = joined(b['intro'])
            db.execute('INSERT INTO intros VALUES(?,?,?)', (NOTES, book, plain(intro)))
            db.execute('INSERT INTO styled VALUES(?,?,?,?)', (NOTES, 'intro', f'{NOTES}|{book}', packed(intro)))
            intros += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (NOTES, 'commentary', 'The NKJV Study Bible notes', 'NKJV Study Bible', LICENCE, count, -1))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (NOTES, 'Study notes', 0))
    log(f'NKJV Study Bible notes: {count:,} comments, {intros} book introductions')
    parts += 1

    spans = printed_on(data, chapters)
    for source, groups, name, short in [
            (ARTICLES, ('article', 'essay'), 'The NKJV Study Bible articles', 'NKJV Study Bible'),
            (CULTURE, ('culture',), 'The NKJV Study Bible: Bible Times & Culture Notes', 'NKJV culture note')]:
        found = refs = 0
        for a in data.get('articles', []):
            if a.get('group') not in groups or not (a.get('title') and a.get('blocks')):
                continue
            book = a.get('book') if a.get('book') in chapters else None
            _, n = insert_article(db, source, a['title'], a['blocks'], own_passage(a, spans) if book else [],
                                  cited(plain(a['blocks']), book, books))
            found += 1
            refs += n
        if found:
            db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (source, 'dictionary', name, short, LICENCE, found, -2))
            log(f'{name}: {found} articles, {refs:,} references')
            parts += 1

    # The Word Focus studies: the references in its heading ("(3:4, 6; Ruth 1:2)") are its own,
    # else the verses printed beside it; each on its Strong's numbers.
    found = refs = 0
    for w in data.get('words', []):
        title = word_title(w)
        if not (title and w.get('blocks')):
            continue
        book = w.get('book') if w.get('book') in chapters else None
        main = cited(w.get('info'), book, books) or (own_passage(w, spans) if book else [])
        article, n = insert_article(db, WORDS, title, w['blocks'], main, cited(plain(w['blocks']), book, books))
        strongs = [s for s in dict.fromkeys(w.get('strongs') or []) if re.fullmatch(r'[GH]\d{4}', s)]
        db.executemany('INSERT INTO article_strongs VALUES(?,?)', [(article, s) for s in strongs])
        found += 1
        refs += n
    if found:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (WORDS, 'dictionary', 'The NKJV Study Bible: Word Focus', 'NKJV Word Focus', LICENCE, found, -2))
        log(f'NKJV Study Bible Word Focus: {found} word studies, {refs:,} references')
        parts += 1
    return parts
