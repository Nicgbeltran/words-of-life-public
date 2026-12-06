"""Readable study documents: chosen notes and highlights in Bible order, as data and as Markdown.

Building a document only reads the store. The same builder serves the app's print view,
Markdown downloads, and the Archive/Notebooks mirror.
"""
import base64
import re
from datetime import datetime
from pathlib import Path
from server.drawings import REFERENCE, load_drawing, render_svg
from server.store import ANCHOR_KEYS, ITEM_TABLES, STYLE_CATALOG, rows, utf16_length, utf16_slice

COLOR_NAMES = {'gold': 'Yellow', 'green': 'Green', 'blue': 'Blue', 'rose': 'Pink', 'purple': 'Purple',
               'orange': 'Orange', 'red': 'Red', 'gray': 'Gray', 'brown': 'Brown'}
STYLE_LABELS = {s['id']: s['label'] for s in STYLE_CATALOG}
ITEM_LIMIT = 2000
COPYRIGHT = 'NASB 1995 © The Lockman Foundation. Personal study, exported from Words of Life.'


def chunked_rows(db, sql, ids):
    found = []
    ids = list(ids)
    for i in range(0, len(ids), 500):
        part = ids[i:i + 500]
        found += rows(db, sql.replace('(?)', '(' + ','.join('?' for _ in part) + ')'), part)
    return found


def choose_items(db, data):
    """Explicit items (what the app is showing), one notebook, one tag, or everything."""
    if data.get('items') is not None:
        items = data['items']
        if not isinstance(items, list) or len(items) > ITEM_LIMIT:
            raise ValueError(f'Choose up to {ITEM_LIMIT:,} notes and highlights')
        wanted = {'note': set(), 'highlight': set()}
        for item in items:
            if not isinstance(item, dict) or item.get('type') not in ITEM_TABLES or not isinstance(item.get('id'), str):
                raise ValueError('Unknown study item')
            wanted[item['type']].add(item['id'])
        return wanted, None
    if data.get('notebook_id'):
        scope = db.execute('SELECT * FROM notebooks WHERE id=? AND deleted_at IS NULL', (data['notebook_id'],)).fetchone()
        if not scope:
            raise ValueError('That notebook was removed')
        assigned = db.execute('SELECT item_type,item_id FROM item_notebooks WHERE notebook_id=?', (scope['id'],))
    elif data.get('tag_id'):
        scope = db.execute('SELECT * FROM tags WHERE id=? AND deleted_at IS NULL', (data['tag_id'],)).fetchone()
        if not scope:
            raise ValueError('That tag was removed')
        assigned = db.execute('SELECT item_type,item_id FROM item_tags WHERE tag_id=?', (scope['id'],))
    else:
        return {'note': {r[0] for r in db.execute('SELECT id FROM notes')},
                'highlight': {r[0] for r in db.execute('SELECT id FROM marks')}}, None
    wanted = {'note': set(), 'highlight': set()}
    for kind, ident in assigned:
        wanted[kind].add(ident)
    return wanted, dict(scope)


def embedded_drawing(db):
    # A downloaded document stands alone, so its drawings travel inside it.
    def link(ident):
        return 'data:image/svg+xml;base64,' + base64.b64encode(render_svg(load_drawing(db, ident)).encode()).decode()
    return link


def study_document(db, data, drawing_link=None):
    wanted, scope = choose_items(db, data)
    full_verses = bool(data.get('full_verses'))
    include_marks = data.get('include_marks', True) is not False
    notes = chunked_rows(db, '''SELECT n.*,r.body,r.created_at AS modified_at FROM notes n
        JOIN revisions r ON r.id=n.revision WHERE n.id IN (?)''', wanted['note'])
    marks = chunked_rows(db, 'SELECT * FROM marks WHERE id IN (?)', wanted['highlight'])
    if data.get('items') is not None and len(notes) + len(marks) < sum(map(len, wanted.values())):
        raise ValueError('Some of these notes or highlights no longer exist. Reload and try again.')
    notes = [n for n in notes if not n['deleted_at']]  # Trash never goes into a study document.
    order = {r['book']: r['book_order'] for r in db.execute('SELECT DISTINCT book,book_order FROM chapters')}
    notebook_names = {r['id']: r['name'] for r in db.execute('SELECT id,name FROM notebooks WHERE deleted_at IS NULL')}
    tag_names = {r['id']: r['name'] for r in db.execute('SELECT id,name FROM tags WHERE deleted_at IS NULL')}
    notebook_of = {(r['item_type'], r['item_id']): notebook_names.get(r['notebook_id'])
                   for r in db.execute('SELECT * FROM item_notebooks')}
    tags_of = {}
    for r in db.execute('SELECT * FROM item_tags'):
        if r['tag_id'] in tag_names:
            tags_of.setdefault((r['item_type'], r['item_id']), []).append(tag_names[r['tag_id']])

    marks_by_id = {m['id']: m for m in marks}
    shown_with_note = set()

    def style(mark):
        return dict(color=mark['color'], style=mark['style'], color_name=COLOR_NAMES.get(mark['color'], mark['color']),
                    style_label=STYLE_LABELS.get(mark['style'], mark['style']), preset_name=mark['preset_name'] or '')

    def entry(kind, item, mark=None):
        # A note shown with its highlight lists both items' tags.
        found = tags_of.get((kind, item['id']), []) + (tags_of.get(('highlight', mark['id']), []) if mark else [])
        tags = sorted(set(found), key=str.casefold)
        result = dict(type=kind, id=item['id'], book=item['book'], chapter=item['chapter'], start=item['start'],
                      end=item['end'], start_offset=item['start_offset'], end_offset=item['end_offset'],
                      reference=f"{item['book']} {item['chapter']}:{item['start']}" + (f"–{item['end']}" if item['end'] != item['start'] else ''),
                      quote=item['quote'], body=item.get('body'), highlight=style(mark) if mark else None,
                      notebook=notebook_of.get((kind, item['id'])), tags=tags,
                      date=item.get('modified_at') or item.get('updated_at') or item.get('created_at'))
        if full_verses:
            result['verses'] = verse_context(db, item)
        return result

    entries = []
    for note in notes:
        # A note shows the highlight on its words, so the pair reads as one entry.
        mark = marks_by_id.get(note['highlight_id']) or next(
            (m for m in marks if all(m[k] == note[k] for k in ANCHOR_KEYS)), None)
        if mark:
            shown_with_note.add(mark['id'])
        entries.append(entry('note', note, mark))
    if include_marks:
        entries += [entry('highlight', m, m) for m in marks if m['id'] not in shown_with_note]
    entries.sort(key=lambda e: (order.get(e['book'], 999), e['chapter'], e['start'], e['start_offset'] or 0,
                                e['type'] != 'note', e['date'] or ''))
    sections = []
    for e in entries:
        if not sections or (sections[-1]['book'], sections[-1]['chapter']) != (e['book'], e['chapter']):
            sections.append(dict(book=e['book'], chapter=e['chapter'], title=f"{e['book']} {e['chapter']}", entries=[]))
        sections[-1]['entries'].append(e)

    title = ' '.join(str(data.get('title') or '').split())[:120]
    if not title:
        title = (scope['name'] if data.get('notebook_id') else '#' + scope['name']) if scope else 'Notes & highlights'
    # A notebook's or tag's introduction (your own words about the topic) opens its document.
    introduction = data.get('introduction')
    if introduction is None:
        introduction = scope['description'] if scope and 'description' in scope.keys() else ''
    if not isinstance(introduction, str) or len(introduction) > 20000:
        raise ValueError('Keep the introduction to 20,000 characters')
    counts = dict(notes=sum(e['type'] == 'note' for e in entries),
                  highlights=sum(e['highlight'] is not None for e in entries))
    document = dict(title=title, resource='NASB95', generated_at=datetime.now().astimezone().isoformat(),
                    introduction=introduction.strip(), counts=counts, sections=sections, filename=safe_filename(title) + '.md',
                    # Label notebooks only when the entries are not all from the same one.
                    show_notebook=len({e['notebook'] for e in entries}) > 1, copyright=COPYRIGHT)
    document['markdown'] = to_markdown(document, drawing_link or embedded_drawing(db))
    return document


def verse_context(db, item):
    """Whole verses around an annotation, with the UTF-16 range of its exact words in each."""
    verses = rows(db, 'SELECT verse,text FROM verses WHERE resource=? AND book=? AND chapter=? AND verse BETWEEN ? AND ? AND missing=0 ORDER BY verse',
                  (item['resource'], item['book'], item['chapter'], item['start'], item['end']))
    for v in verses:
        v['from'] = item['start_offset'] if v['verse'] == item['start'] else 0
        v['to'] = item['end_offset'] if v['verse'] == item['end'] else utf16_length(v['text'])
    return verses


def safe_filename(name):
    name = re.sub(r'[\x00-\x1f/\\:*?"<>|]+', '-', name).strip(' .-')
    return name[:80] or 'Study'


MARKDOWN_SPECIAL = re.compile(r'([\\`*_\[\]<>|=#~])')


def escape(text):
    """Scripture and quotes are literal text; keep Markdown from reading them as markup."""
    text = MARKDOWN_SPECIAL.sub(r'\\\1', text)
    return re.sub(r'^(\s*\d+)\.', r'\1\\.', re.sub(r'^(\s*)([-+])(\s)', r'\1\\\2\3', text))


def emphasize(text):
    # Bold markers must touch the words: "**no **" is not bold in Markdown.
    core = text.strip()
    if not core:
        return text
    start = text.index(core)
    return f'{text[:start]}**{core}**{text[start + len(core):]}'


def to_markdown(doc, drawing_link=lambda ident: f'../Drawings/{ident}.svg'):
    when = datetime.fromisoformat(doc['generated_at'])
    counts = doc['counts']
    lines = [f"# {' '.join(doc['title'].split())}", '',
             f"NASB95 · {counts['notes']} {'note' if counts['notes'] == 1 else 'notes'} · "
             f"{counts['highlights']} {'highlight' if counts['highlights'] == 1 else 'highlights'} · "
             f"Exported {when.strftime('%-d %B %Y')}", '']
    if doc.get('introduction'):
        lines += [REFERENCE.sub(lambda m: f'![{m[1]}]({drawing_link(m[2])})', doc['introduction']), '']
    if not doc['sections']:
        lines += ['_Nothing to show yet._', '']
    for section in doc['sections']:
        lines += [f"## {section['title']}", '']
        for e in section['entries']:
            lines += [f"### {e['reference']}", '']
            if e.get('verses'):
                for v in e['verses']:
                    before = utf16_slice(v['text'], 0, v['from'])
                    words = utf16_slice(v['text'], v['from'], v['to'])
                    after = utf16_slice(v['text'], v['to'])
                    lines.append(f"> **{v['verse']}** {escape(before)}{emphasize(escape(words))}{escape(after)}")
                    lines.append('>')
                lines.pop()
            else:
                lines += ['> ' + escape(line) for line in e['quote'].splitlines()]
            lines.append('')
            meta = []
            if e['highlight']:
                h = e['highlight']
                meta.append((h['preset_name'] + ': ' if h['preset_name'] else '') + f"{h['color_name']} {h['style_label'].lower()}")
            if e['notebook'] and doc['show_notebook']:
                meta.append('Notebook: ' + e['notebook'])
            if e['tags']:
                meta.append('Tags: ' + ', '.join(e['tags']))
            if meta:
                lines += ['_' + escape(' · '.join(meta)) + '_', '']
            if e['body']:
                lines += [REFERENCE.sub(lambda m: f'![{m[1]}]({drawing_link(m[2])})', e['body'].strip()), '']
    lines += ['---', '', doc['copyright'], '']
    return '\n'.join(lines)


def write_notebook_documents(db, directory):
    """Mirror each live notebook as a readable Markdown study; files for removed or renamed notebooks go."""
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    written = set()
    for notebook in rows(db, 'SELECT id,name FROM notebooks WHERE deleted_at IS NULL ORDER BY created_at,id'):
        name = safe_filename(notebook['name'])
        if name.casefold() + '.md' in {w.casefold() for w in written}:
            name += f" ({notebook['id'][:8]})"
        target = directory / (name + '.md')
        temp = target.with_name(target.name + '.tmp')
        temp.write_text(study_document(db, {'notebook_id': notebook['id']}, lambda ident: f'../Drawings/{ident}.svg')['markdown'])
        temp.replace(target)
        written.add(target.name)
    for stale in directory.glob('*.md'):
        if stale.name not in written:
            stale.unlink()
