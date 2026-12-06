"""The NIV Quest Study Bible in the library: its notes (the commentary `quest`), each question set
bold over its answer and each Link note under its short title, its introductions to the books, and
its articles (dictionary `quest-articles`) and its maps and charts drawn from the pages (pictures
`quest-maps`, a chart running over pages as "… (continued)"), if the extract has them.

Loaded by `server.library` from `Quest/quest.json` and `Quest/pictures/` in the downloads folder, which
`scripts/quest_pdf.py extract` reads out of the PDF. The notes are Zondervan's (all rights
reserved): in the library for the author's own study on his own devices, and never exported. The NIV
text itself comes from the Life Application Study Bible's e-book (server/lasb.py), not from here.

A note's text is paragraphs; its first line is its question ("Which twin was the firstborn?") or
"Link: <its title>", which the apps show bold, run in.
"""
import json
import re

from server.ivp import STYLED, packed, title_case
from server.lasb import comment_rows
from server.macarthur import position, references

NOTES = 'quest'
ARTICLES = 'quest-articles'
PICTURES = 'quest-maps'
LICENCE = ('Notes and study helps from the NIV Quest Study Bible © 1994, 2003, 2011 by Zondervan. All rights '
           'reserved. Read from the PDF in the author’s Downloads for his own study; never exported')


ALWAYS = {'god', 'jesus', 'christ', 'lord', 'holy', 'spirit', 'israel', 'israelites', 'jews', 'jewish', 'i',
          'messiah', 'bible', 'old', 'new', 'testament', 'gospel', 'gospels', 'satan', 'sabbath', 'egypt', 'jerusalem'}


def names(texts):
    """The words the notes write only with a capital (Potiphar, Pharaoh, Bethel): names."""
    capital, lower = set(), set()
    for text in texts:
        for word in re.findall(r"[A-Za-z][a-z]+", text or ''):
            (capital if word[0].isupper() else lower).add(word.lower())
    return {w.capitalize() for w in capital - lower}


def sentence_case(caps, named):
    """"WHICH TWIN DID PEREZ FOLLOW?" as a sentence: "Which twin did Perez follow?". A word keeps its
    capital where the notes only ever write it so (a name), or it's always capitalized."""
    if not caps.isupper():
        return caps
    out = []
    for i, word in enumerate(caps.split(' ')):
        lower = word.lower()
        core = re.sub(r'[^\w’\']', '', lower)
        stem = re.sub(r'[’\']s$', '', core)
        if i == 0 or stem in ALWAYS or stem.capitalize() in named or core.capitalize() in named:
            out.append(re.sub(r'[a-z]', lambda m: m[0].upper(), lower, count=1))
        else:
            out.append(lower)
    return ' '.join(out)


def heading(note, named=frozenset()):
    """A note's bold first line: its question, or "Link: <title>"."""
    title = sentence_case((note.get('title') or '').strip(), named)
    if note.get('kind') == 'link':
        return f'Link: {title}' if title else 'Link'
    return title


def spans(text, style=''):
    """Words with the extract's *italics* as styled spans (server/language.py's format)."""
    out = []
    for n, piece in enumerate(re.split(r'\*([^*]+)\*', text)):
        if not piece:
            continue
        y = style + ('i' if n % 2 else '')
        out.append({'t': piece, 'y': y} if y else piece)
    return out


def unstarred(text):
    return re.sub(r'\*([^*]+)\*', r'\1', text or '')


def note_text(note, named=frozenset()):
    """The note as plain paragraphs, its question (or Link title) as the first line, for search and wol."""
    head, body = unstarred(heading(note, named)), unstarred(note.get('text') or '').strip()
    if not head:
        return body
    first, sep, rest = body.partition('\n\n')
    return f'{head}\n{first}' + (sep + rest if rest else '')


def note_blocks(note, named=frozenset(), on=None):
    """The note as the book sets it: its question bold, run into the answer; italics kept."""
    head = heading(note, named)
    paragraphs = [p for p in (note.get('text') or '').strip().split('\n\n') if p.strip()] or ['']
    blocks = [{'t': 'p', 's': spans(p.strip())} for p in paragraphs]
    lead = ([{'t': on + ' ', 'y': 'i'}] if on else []) + (spans(head, 'b') + [' '] if head else [])
    blocks[0] = {'t': 'p', 's': lead + blocks[0]['s']}
    return blocks


def load(db, folder, log, books):
    path = folder / 'Quest' / 'quest.json'
    if not path.exists():
        return 0
    data = json.loads(path.read_text(encoding='utf-8'))
    chapters = dict(books)
    parts = 0

    named = names(n.get('text') for b in data['books'] for n in b.get('notes', []))
    db.executescript(STYLED)
    count = intros = 0
    for b in data['books']:
        book = b['book']
        for note in b.get('notes', []):
            places = [p for p in note.get('places', []) if 1 <= p[0] <= chapters.get(book, 150)]
            text = note_text(note, named)
            if not (places and text):
                continue
            for row in comment_rows(NOTES, book, places, text):
                # A note over several chapters opens "On 1:3–2:7." there too (comment_rows' plain words).
                on = re.match(r'On [^ ]+\.', row[5])[0] if row[5] != text else None
                cur = db.execute('INSERT INTO comments VALUES(?,?,?,?,?,?)', row)
                db.execute('INSERT INTO styled VALUES(?,?,?,?)', (NOTES, 'comment', str(cur.lastrowid), packed(note_blocks(note, named, on))))
                count += 1
        if b.get('intro'):
            db.execute('INSERT INTO intros VALUES(?,?,?)', (NOTES, book, unstarred(b['intro'])))
            intros += 1
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
               (NOTES, 'commentary', 'Quest Study Bible (NIV) notes', 'Quest', LICENCE, count, -1))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (NOTES, 'Study notes', 0))
    log(f'Quest Study Bible notes: {count:,} comments, {intros} book introductions')
    parts += 1

    # The maps and charts, drawn from the pages, on the chapters they draw.
    count = 0
    for order, picture in enumerate(data.get('pictures', [])):
        image = folder / 'Quest' / picture['file']
        book = picture.get('book')
        if not image.exists() or book not in chapters:
            continue
        found = [(book, position(c1, 1), position(c2, 999)) for c1, _, c2, _ in picture.get('places', [])
                 if 1 <= c1 <= c2 <= chapters[book]]
        if not found:
            found = [(book, position(1, 1), position(chapters[book], 999))]
        base, more = re.match(r'(.*?)(\s*\(continued\))?$', picture['title']).groups()
        title = title_case(base) + (' (continued)' if more else '')
        cur = db.execute('INSERT INTO pictures(source,title,image,ord) VALUES(?,?,?,?)',
                         (PICTURES, title, image.read_bytes(), order))
        db.executemany('INSERT INTO picture_refs VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in dict.fromkeys(found)])
        count += 1
    if count:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (PICTURES, 'maps', 'Quest Study Bible maps and charts', 'Quest', LICENCE, count, 3))
        log(f'Quest Study Bible maps and charts: {count} pictures')
        parts += 1

    articles = [a for a in data.get('articles', []) if a.get('title') and a.get('text')]
    if articles:
        refs = 0
        for article in articles:
            found = list(dict.fromkeys((b, s, f) for _, b, s, f in references(article['text'], books)))
            cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                             (ARTICLES, article['title'], article['title'], unstarred(article['text']), len(found)))
            db.executemany('INSERT INTO article_refs VALUES(?,?,?,?,?)',
                           [(cur.lastrowid, b, s, f, int(b == article.get('book'))) for b, s, f in found])
            refs += len(found)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (ARTICLES, 'dictionary', 'Quest Study Bible articles', 'Quest', LICENCE, len(articles), -2))
        log(f'Quest Study Bible articles: {len(articles)} articles, {refs:,} references')
        parts += 1
    return parts
