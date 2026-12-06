"""Your own Bible study from the Obsidian vault (verse notes, research, lessons, notebooks) copied
into the study as notes, each on one passage it cites, filed in a notebook and tagged Obsidian.
The vault is never written; each note ends with the vault file it came from, which is also how
a second import knows what is already in.

The Mac app does the same from the `imports` table vault.py writes with `import_rows`: each
document's note text, notebook, the passages it could go on and the one chosen, worked out here
once so both apps bring a document in the same way (docs/native-plan.md, decision 21)."""
import json
import re
import sqlite3
from pathlib import Path

from server import library, vault
from server.organization import save_container
from server.store import chapter_data, save_note, utf16_length

KINDS = ('note', 'research', 'lesson', 'notebook')
NOTEBOOKS = {'note': 'Verse notes', 'research': 'Research', 'lesson': 'Lessons'}  # a notebook keeps its own name
TAG = 'Obsidian'
FOOTER = 'From Obsidian: '
MOST_VERSES = 12  # a longer passage is noted on its first verse, so the reader isn't underlined for a page
STOP = set('''the and for with from that this what where when your you are was were have has into about why how not
but his her its our their which who will would there than then them they these those research notes note principles
decision lesson lessons study studies verse verses'''.split())


def words(text):
    return {w for w in re.findall(r"[a-z’']{4,}", (text or '').lower()) if w not in STOP}


def note_body(row):
    """The document as note text: the note editor's small vocabulary (bold, italic, highlight),
    headings as bold lines, links as their words; Obsidian's callouts (machine status notes),
    embeds, images and rules left out; the vault file it came from at the end."""
    out, callout = [], False
    for line in row['body'].split('\n'):
        s = line.strip()
        if s.startswith('> [!'):
            callout = True
            continue
        if callout:
            if s.startswith('>'):
                continue
            callout = False
        if re.fullmatch(r'!\[\[[^\]]*\]\]|!\[[^\]]*\]\([^)]*\)|-{3,}|\*{3,}|_{3,}', s):
            continue
        if re.search(r'\[\[[^\]]*\.(?:pdf|png|jpe?g|gif|webp|canvas)(?:\|[^\]]*)?\]\]', s, re.I):
            continue  # a pointer to a scan or file in the vault
        if s.startswith('>'):
            line = s.lstrip('>').strip()  # a quotation: its words, without the marker the editor would show
            if not line:
                continue
        heading = re.match(r'^(#{1,6})\s+(.*)$', s)
        if heading:
            out.append((len(heading[1]), '**' + heading[2].replace('*', '').strip() + '**'))  # bold can't hold italics
        else:
            out.append((0, line))
    # A heading with nothing under it before the next heading of its level or above (its section
    # was only a picture or a file) is left out.
    kept = []
    for i, (level, line) in enumerate(out):
        if level:
            following = next((lv for lv, l in out[i + 1:] if l.strip()), None)
            if following is None or (following and following <= level):
                continue
        kept.append(line)
    text = '\n'.join(kept)
    text = re.sub(r'!\[\[[^\]]*\]\]', '', text)
    text = vault.WIKILINK.sub(vault.link_text, text)
    text = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', text)
    text = re.sub(r'</?[a-zA-Z][^>]*>', '', text).replace('`', '')
    text = re.sub(r'[ \t]+\n', '\n', text)
    text = re.sub(r'\n{3,}', '\n\n', text).strip()
    title = row['title'].strip()
    first = text.split('\n', 1)[0].strip('* ')
    if first.casefold() != title.casefold():
        text = f'**{title}**\n\n{text}'
    path = row['path'].replace('*', '')
    return f'{text}\n\n*{FOOTER}{path}*'


def brought_in(study):
    """{vault path: note id} for live notes whose text names the vault file they came from."""
    found = {}
    for r in study.execute('''SELECT n.id, r.body FROM notes n JOIN revisions r ON r.id=n.revision
            WHERE n.deleted_at IS NULL AND r.body LIKE ?''', ('%' + FOOTER + '%',)):
        for m in re.finditer(re.escape(FOOTER) + r'([^*\n]+)\*', r['body']):
            found.setdefault(m[1].strip(), r['id'])
    return found


def anchor(book, start, finish):
    """(chapter, first verse, last verse) a note goes on: the cited verses within their first
    chapter, or the first verse of a whole chapter or a long passage."""
    (c1, v1), (c2, v2) = library.unposition(start), library.unposition(finish)
    v1 = max(v1, 1)
    last = v2 if c2 == c1 else 999
    if last >= 999 or last - v1 + 1 > MOST_VERSES:
        last = v1
    return c1, v1, last


def documents(study, home):
    """Each of your own vault documents with the passages it cites, the one it would go on
    (the one its title names, else the one sharing its title's words, then cited most, then first), its notebook, and whether it is
    already in the study."""
    db = vault.connect(home)
    try:
        return planned(study, db, brought_in(study))
    finally:
        db.close()


def planned(study, db, have):
    """`documents` from an open vault database; `study` gives the passages' NASB95 words."""
    db.row_factory = sqlite3.Row
    rows = db.execute(f'''SELECT * FROM documents WHERE grp='mine' AND kind IN ({','.join('?' * len(KINDS))})
        ORDER BY ord''', KINDS).fetchall()
    refs = {}
    for r in db.execute(f'''SELECT doc,book,start,finish FROM refs WHERE doc IN
            (SELECT id FROM documents WHERE grp='mine' AND kind IN ({','.join('?' * len(KINDS))})) ORDER BY rowid''', KINDS):
        refs.setdefault(r['doc'], []).append((r['book'], r['start'], r['finish']))
    out = []
    for row in rows:
        title_words = words(row['title'])
        # "Micah 6:8 — …", "… Proverbs 13 4": a chapter and verse the title names.
        named = re.sub(r'\b(\d{1,3})[ .](\d{1,3})\b', r'\1:\2', row['title'])
        passages, order = {}, []
        for book, start, finish in refs.get(row['id'], []):
            chapter, first, last = anchor(book, start, finish)
            key = f'{book}|{chapter}|{first}|{last}'
            if key not in passages:
                order.append(key)
                text = ' '.join(t for (t,) in study.execute(
                    "SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse BETWEEN ? AND ? AND missing=0",
                    (book, chapter, first, last)))
                if not text:
                    continue  # not in NASB95 as numbered here
                passages[key] = {'key': key, 'label': library.label(book, library.position(chapter, first), library.position(chapter, last)),
                                 'count': 0, 'overlap': len(title_words & words(text)), 'text': text[:160],
                                 'named': bool(re.search(rf'(?<![\d:]){chapter}:{first}(?!\d)', named))}
            if key in passages:
                passages[key]['count'] += 1
        listed = [passages[k] for k in order if k in passages]
        best = max(listed, key=lambda p: (p['named'], p['overlap'], p['count'], -listed.index(p)), default=None)
        out.append({'id': row['id'], 'path': row['path'], 'kind': row['kind'], 'kind_name': vault.KIND_NAMES[row['kind']],
                    'title': row['title'], 'date': row['date'], 'words': row['words'],
                    'notebook': NOTEBOOKS.get(row['kind']) or row['collection'],
                    'excerpt': vault.plain(row['body'])[:240], 'passages': listed, 'passage': best and best['key'],
                    'note_id': have.get(row['path'].replace('*', '')),
                    'reason': None if listed else 'Names no passage to put it on', 'row': row})
    return out


def import_rows(db, home):
    """The `imports` table vault.py writes while building: (document, notebook, note text, its
    passages as JSON, the passage chosen, why none) for each of your own documents. Their words
    come from the web app's study when there is one (the same NASB95 the Mac app reads)."""
    path = Path(home) / 'study.sqlite3'
    if not path.exists():
        return []
    study = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        items = planned(study, db, {})
    finally:
        study.close()
    return [(d['id'], d['notebook'], note_body(d['row']),
             json.dumps([{k: p[k] for k in ('key', 'label', 'count', 'text')} for p in d['passages']], ensure_ascii=False),
             d['passage'], d['reason']) for d in items]


def candidates(study, home, data=None):
    """For the import panel: what would come in, where, and what is already in."""
    if not vault.installed(home):
        return {'installed': False, 'items': [], 'tag': TAG}
    return {'installed': True, 'tag': TAG,
            'items': [{k: v for k, v in d.items() if k != 'row'} for d in documents(study, home)]}


def notebook_for(study, name):
    for row in study.execute('SELECT id,name FROM notebooks WHERE deleted_at IS NULL'):
        if row['name'].casefold() == name.casefold():
            return row['id']
    return save_container(study, 'notebook', {'name': name})['id']


def bring_in(study, home, data):
    """Copy the chosen documents in, each as a new note through the same save as the editor's
    (validated anchor, first revision, filing and tag in one transaction). One that fails says
    why and the rest still come in; one already in is left alone."""
    items = data.get('items')
    if not isinstance(items, list) or not items or len(items) > 200:
        raise ValueError('Choose up to 200 documents to bring in')
    if not vault.installed(home):
        raise ValueError('The Obsidian vault isn’t read in yet')
    known = {d['id']: d for d in documents(study, home)}
    results, added = [], 0
    for item in items:
        if not isinstance(item, dict) or not isinstance(item.get('id'), int):
            raise ValueError('Each document needs its id')
        doc = known.get(item['id'])
        if not doc:
            results.append({'id': item['id'], 'error': 'Not one of your own documents in the vault'})
            continue
        if doc['note_id']:
            results.append({'id': doc['id'], 'note_id': doc['note_id'], 'already': True})
            continue
        key = item.get('passage') or doc['passage']
        if key not in {p['key'] for p in doc['passages']}:
            results.append({'id': doc['id'], 'error': doc['reason'] or 'Choose one of the passages it cites'})
            continue
        book, chapter, first, last = key.split('|')
        chapter, first, last = int(chapter), int(first), int(last)
        try:
            text = chapter_data(study, 'NASB95', book, chapter)
            verses = {v['verse']: v['text'] for v in text['verses']}
            saved = save_note(study, {
                'resource': 'NASB95', 'book': book, 'chapter': chapter, 'start': first, 'end': last,
                'source_hash': text['hash'], 'start_offset': 0, 'end_offset': utf16_length(verses[last]),
                'body': note_body(doc['row']), 'tags': [TAG], 'notebook_id': notebook_for(study, doc['notebook'])})
        except (ValueError, KeyError) as e:
            results.append({'id': doc['id'], 'error': str(e)})
            continue
        added += 1
        results.append({'id': doc['id'], 'note_id': saved['id']})
    return {'added': added, 'results': results}
