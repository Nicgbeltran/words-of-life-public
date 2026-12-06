"""Two open study-note sets from the Bible Aquifer (github.com/BibleAquifer), each a commentary in
library.sqlite3, read from their English JSON (one `NN.content.json` per book, NN the book's number
in the Protestant canon) at the commit checked:

- Biblica Study Notes (`biblica`, among the study notes, so the Library shelves it with the Study
  Bibles): a short note on each section of every book, keyed by its passage (`43001001-43001018`).
  Its key-term links (`<data class="resource-ref">`) point to a separate Aquifer resource the app
  doesn't have, so they become plain words.
- SIL's Open Translator's Notes (`sil-translators-notes`, beside unfoldingWord's Translation Notes):
  notes on each verse for Bible translators, in 36 books (Joshua, Ruth, Esther, Proverbs, Song of
  Songs, Daniel, Hosea, Jonah, Micah, Malachi and the New Testament but Acts). A section's opening
  notes are kept on the section's verses; the words a translation option adds as implied are shown
  in brackets, as SIL's own display marks them apart. It comes last in the library's order, so At a
  glance (its first five works) reaches it only once he picks it, and it is in none of Your works
  until he adds it.

Both are CC BY-SA 4.0 and adapted here (markup and links removed), as their licence lets with
attribution; nothing is generated.
"""
import json
import re
from pathlib import Path

from server import sword
from server.lasb import comment_rows

RAW = 'https://raw.githubusercontent.com/BibleAquifer/'
BIBLICA = 'biblica'
SIL = 'sil-translators-notes'
# (repository, commit checked 2026-11-21, books it has in English)
RESOURCES = {
    BIBLICA: ('BiblicaStudyNotes', '1a4501d9571f021bc99d07efb14c7bac79e5e13f', list(range(1, 67))),
    SIL: ('SILOpenTranslatorsNotes', '0ba58c2954c13f1ca8f3c9299d7a3ee62143ee93',
          [6, 8, 17, 20, 22, 27, 28, 32, 33, 39] + [40, 41, 42, 43] + list(range(45, 67))),
}
NAMES = {
    BIBLICA: ('Biblica Study Notes', 'Biblica',
              'Biblica Study Notes © 2023 Biblica Inc. (biblica.com), licensed under CC BY-SA 4.0. Adapted (markup and '
              'key-term links removed) from the Bible Aquifer’s English edition, github.com/BibleAquifer/BiblicaStudyNotes'),
    SIL: ('Open Translator’s Notes (SIL)', 'SIL notes',
          'Open Translator’s Notes © 2024 SIL International (opentn.bible), licensed under CC BY-SA 4.0. Adapted (markup '
          'removed; implied words in brackets) from the Bible Aquifer’s English edition, '
          'github.com/BibleAquifer/SILOpenTranslatorsNotes'),
}
# Their place in the library's order (sources.ord): after every other commentary (at most about a
# hundred), Biblica's before SIL's.
ORDER = {BIBLICA: 500, SIL: 900}


def folder_of(sid):
    repo, commit, _ = RESOURCES[sid]
    return f'Aquifer/{repo}-{commit[:12]}'


DOWNLOADS = {}
for _sid, (_repo, _commit, _books) in RESOURCES.items():
    DOWNLOADS[f'{folder_of(_sid)}/eng/metadata.json'] = f'{RAW}{_repo}/{_commit}/eng/metadata.json'
    for _n in _books:
        DOWNLOADS[f'{folder_of(_sid)}/eng/json/{_n:02}.content.json'] = f'{RAW}{_repo}/{_commit}/eng/json/{_n:02}.content.json'


def bcv(code):
    """`43001018` as (book number, chapter, verse); SIL's ids (`1058001003`) carry a leading 10."""
    code = str(code)[-8:]
    return int(code[:2]), int(code[2:5]), int(code[5:])


def note_text(markup):
    """An Aquifer note as plain paragraphs: list items as bullets, implied words in brackets."""
    markup = re.sub(r'<span\b[^>]*data-bnType="implied"[^>]*>(.*?)</span>', r'[\1]', markup or '', flags=re.S)
    markup = re.sub(r'<li\b[^>]*>', '<p>• ', markup)
    text = sword.plain(markup)
    # "• \n\nwords" (an item whose words are in their own paragraph) as one line.
    text = re.sub(r'•\s*\n\n', '• ', text)
    return re.sub(r'\[\s*\]', '', text).strip()


def passages(item):
    """An item's passages as (book number, c1, v1, c2, v2)."""
    out = []
    for p in (item.get('associations') or {}).get('passage') or []:
        if p.get('start_ref') and p.get('end_ref'):
            (b1, c1, v1), (b2, c2, v2) = bcv(p['start_ref']), bcv(p['end_ref'])
            if b1 == b2:
                out.append((b1, c1, v1, c2, v2))
    if not out and item.get('index_reference'):
        parts = str(item['index_reference']).split('-')
        (b1, c1, v1), (b2, c2, v2) = bcv(parts[0]), bcv(parts[-1])
        if b1 == b2:
            out.append((b1, c1, v1, c2, v2))
    return out


BLOCK = re.compile(r'<div\b[^>]*data-bnType="OpenTranslatorsNotes(?:Section|Paragraph)"[^>]*'
                   r'data-startVerseId="(\d+)"[^>]*data-endVerseId="(\d+)"[^>]*>')


def sil_blocks(markup):
    """SIL's item markup as ([(start id, end id, block markup)], the rest): every verse's item repeats
    its section's and paragraph's opening notes, which belong once to their verses."""
    blocks, rest, at = [], [], 0
    for m in BLOCK.finditer(markup):
        if m.start() < at:
            continue
        depth, end = 1, len(markup)
        for t in re.finditer(r'<(/?)div\b[^>]*>', markup[m.end():]):
            depth += -1 if t[1] else 1
            if not depth:
                end = m.end() + t.end()
                break
        rest.append(markup[at:m.start()])
        blocks.append((m[1], m[2], markup[m.end():end]))
        at = end
    rest.append(markup[at:])
    return blocks, ''.join(rest)


def read(folder, sid, books, chapters):
    """Comment rows (source, book, chapter, verse, last, text) of one resource, or [] when it isn't
    downloaded. `books` is the 66 books' names in order, `chapters` {book: chapters}."""
    base = Path(folder) / folder_of(sid) / 'eng' / 'json'
    if not base.exists():
        return []
    rows, seen = [], set()

    def add(number, c1, v1, c2, v2, text):
        if not text or not 1 <= number <= len(books):
            return
        book = books[number - 1]
        most = chapters.get(book, 150)
        if not 1 <= c1 <= most or (book, c1, v1, c2, v2, text) in seen:
            return
        seen.add((book, c1, v1, c2, v2, text))
        rows.extend(comment_rows(sid, book, [(c1, max(v1, 1), min(max(c2, c1), most), v2 or 999)], text))

    for path in sorted(base.glob('*.content.json')):
        for item in json.loads(path.read_text(encoding='utf-8')):
            markup = item.get('content', '')
            for number, c1, v1, c2, v2 in passages(item):
                if sid == SIL:
                    blocks, markup = sil_blocks(markup)
                    for start, end, block in blocks:
                        (_, s1, w1), (_, s2, w2) = bcv(start), bcv(end)
                        add(number, s1, w1, s2, w2, note_text(block))
                add(number, c1, v1, c2, v2, note_text(markup))
    return rows


def load(db, folder, log, counts):
    """Both resources as commentaries; `counts` is [(book, chapters)] for the 66 books."""
    books = [b for b, _ in counts]
    chapters = dict(counts)
    parts = 0
    for sid, (name, short, licence) in NAMES.items():
        rows = read(folder, sid, books, chapters)
        if not rows:
            continue
        db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'commentary', name, short, licence, len(rows), ORDER[sid]))
        db.execute('INSERT INTO source_groups VALUES(?,?,?)', (sid, 'Study notes', 0))
        log(f'{name}: {len(rows):,} comments in {len({r[1] for r in rows})} books')
        parts += 1
    return parts
