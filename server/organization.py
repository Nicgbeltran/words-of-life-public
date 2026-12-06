"""Notebooks, tags, bookmarks and recent passages. Organizing never edits a note, revision or mark."""
import uuid
import json
from server.drafts import draft_rows
from server.filters import check_definition
from server.store import (ITEM_TABLES, apply_organization, check_name_free, check_passage, clean_name,
                          latest_highlight_action, now, rows)

CONTAINERS = {'notebook': ('notebooks', 'Notebook', 80), 'tag': ('tags', 'Tag', 40)}
RECENT_LIMIT = 30


def save_container(db, kind, data):
    table, label, limit = CONTAINERS[kind]
    name = clean_name(data.get('name'), limit, label)
    with db:
        db.execute('BEGIN IMMEDIATE')
        ident = data.get('id')
        if ident and not db.execute(f'SELECT 1 FROM {table} WHERE id=? AND deleted_at IS NULL', (ident,)).fetchone():
            raise ValueError(f'This {label.lower()} was removed. Restore it from Trash first.')
        check_name_free(db, table, label, name, ident)
        stamp = now()
        if ident:
            db.execute(f'UPDATE {table} SET name=?,updated_at=? WHERE id=?', (name, stamp, ident))
        else:
            ident = str(uuid.uuid4())
            db.execute(f'INSERT INTO {table}(id,name,created_at,updated_at) VALUES(?,?,?,?)', (ident, name, stamp, stamp))
    return {'id': ident, 'name': name}


def remove_container(db, kind, data):
    """Hide a notebook or tag. Its notes and highlights stay, shown as unfiled/untagged until restored."""
    table, label, _ = CONTAINERS[kind]
    column = 'notebook_id' if kind == 'notebook' else 'tag_id'
    with db:
        db.execute('BEGIN IMMEDIATE')
        if not db.execute(f'SELECT 1 FROM {table} WHERE id=? AND deleted_at IS NULL', (data['id'],)).fetchone():
            raise ValueError(f'This {label.lower()} was already removed')
        db.execute(f'UPDATE {table} SET deleted_at=?,updated_at=? WHERE id=?', (now(), now(), data['id']))
        items = db.execute(f'SELECT COUNT(*) FROM item_{table} WHERE {column}=?', (data['id'],)).fetchone()[0]
    return {'saved': True, 'items': items}


def restore_container(db, kind, data):
    table, label, _ = CONTAINERS[kind]
    with db:
        db.execute('BEGIN IMMEDIATE')
        row = db.execute(f'SELECT * FROM {table} WHERE id=? AND deleted_at IS NOT NULL', (data['id'],)).fetchone()
        if not row:
            raise ValueError(f'This {label.lower()} is not in Trash')
        try:
            check_name_free(db, table, label, row['name'])
        except ValueError:
            raise ValueError(f'Rename the current “{row["name"]}” {label.lower()} before restoring this one') from None
        db.execute(f'UPDATE {table} SET deleted_at=NULL,updated_at=? WHERE id=?', (now(), data['id']))
    return {'saved': True}


def purge_container(db, kind, data):
    """Delete a removed notebook or tag for good: only when nothing of yours goes with it, that is
    nothing filed or tagged with it (a note in Trash counts), no draft waiting to file into it, and
    no introduction written for it. The daily copies keep it, as they keep everything."""
    table, label, _ = CONTAINERS[kind]
    column = 'notebook_id' if kind == 'notebook' else 'tag_id'
    with db:
        db.execute('BEGIN IMMEDIATE')
        row = db.execute(f'SELECT * FROM {table} WHERE id=? AND deleted_at IS NOT NULL', (data.get('id'),)).fetchone()
        if not row:
            raise ValueError(f'Only a {label.lower()} in Trash can be deleted for good')
        items = db.execute(f'SELECT COUNT(*) FROM item_{table} WHERE {column}=?', (row['id'],)).fetchone()[0]
        if items:
            raise ValueError(f'{items} note{"s" if items != 1 else ""} or highlight{"s" if items != 1 else ""} '
                             f'{"are" if items != 1 else "is"} still filed with it. Restore it to see them.')
        if kind == 'notebook' and db.execute("SELECT 1 FROM drafts WHERE notebook_id=? AND status='pending'", (row['id'],)).fetchone():
            raise ValueError('A draft waiting for review would be filed in it')
        if kind == 'tag' and any(row['name'] in json.loads(d[0] or '[]') for d in
                                 db.execute("SELECT tags_json FROM drafts WHERE status='pending'")):
            raise ValueError('A draft waiting for review would be tagged with it')
        if (row['description'] or '').strip():
            raise ValueError('It has an introduction you wrote. Restore it to keep or clear that first.')
        db.execute(f'DELETE FROM {table} WHERE id=?', (row['id'],))
    return {'deleted': True}


def organize(db, data):
    items = data.get('items')
    if not isinstance(items, list) or not 1 <= len(items) <= 500:
        raise ValueError('Choose notes or highlights to organize')
    checked = []
    for item in items:
        kind, ident = item.get('type'), item.get('id')
        if kind not in ITEM_TABLES or not isinstance(ident, str):
            raise ValueError('Unknown study item')
        checked.append((kind, ident))
    with db:
        db.execute('BEGIN IMMEDIATE')
        for kind, ident in checked:
            if not db.execute(f'SELECT 1 FROM {ITEM_TABLES[kind]} WHERE id=?', (ident,)).fetchone():
                raise ValueError('This note or highlight no longer exists. Reopen the passage.')
        apply_organization(db, checked, data)
    return {'saved': True}


def save_bookmark(db, data):
    label = ' '.join(str(data.get('label') or '').split())
    if len(label) > 80:
        raise ValueError('Bookmark names must be 80 characters or fewer')
    with db:
        db.execute('BEGIN IMMEDIATE')
        stamp = now()
        if data.get('id'):
            if not db.execute('SELECT 1 FROM bookmarks WHERE id=?', (data['id'],)).fetchone():
                raise ValueError('This bookmark was removed')
            db.execute('UPDATE bookmarks SET label=?,updated_at=? WHERE id=?', (label, stamp, data['id']))
            return {'id': data['id']}
        passage = check_passage(db, data)
        same = db.execute('SELECT id FROM bookmarks WHERE resource=? AND book=? AND chapter=? AND start IS ? AND end IS ?',
                          tuple(passage.values())).fetchone()
        if same:
            return {'id': same['id']}
        ident = str(uuid.uuid4())
        db.execute('INSERT INTO bookmarks VALUES(?,?,?,?,?,?,?,?,?)', (ident, *passage.values(), label, stamp, stamp))
    return {'id': ident}


def remove_bookmark(db, data):
    with db:
        db.execute('DELETE FROM bookmarks WHERE id=?', (data['id'],))
    return {'saved': True}


def recent_passages(db):
    return rows(db, 'SELECT * FROM recent_passages ORDER BY visited_at DESC LIMIT ?', (RECENT_LIMIT,))


def record_visit(db, data):
    # Reading position is the one place where the latest write simply wins.
    passage = check_passage(db, {**data, 'start': data.get('verse'), 'end': None})
    with db:
        db.execute('INSERT OR REPLACE INTO recent_passages VALUES(?,?,?,?,?)',
                   (passage['resource'], passage['book'], passage['chapter'], passage['start'], now()))
        db.execute('DELETE FROM recent_passages WHERE rowid NOT IN (SELECT rowid FROM recent_passages ORDER BY visited_at DESC LIMIT ?)',
                   (RECENT_LIMIT,))
    return {'recent': recent_passages(db)}


def save_filter(db, data):
    """Create or update a saved filter (a named view). Names are unique, ignoring case."""
    name = clean_name(data.get('name'), 60, 'Filter')
    definition = json.dumps(check_definition(db, data.get('definition')), sort_keys=True)
    with db:
        db.execute('BEGIN IMMEDIATE')
        ident = data.get('id')
        if ident and not db.execute('SELECT 1 FROM saved_filters WHERE id=?', (ident,)).fetchone():
            raise ValueError('This saved filter was removed')
        for row in db.execute('SELECT id,name FROM saved_filters'):
            if row['id'] != ident and row['name'].casefold() == name.casefold():
                raise ValueError(f'A saved filter named “{row["name"]}” already exists')
        stamp = now()
        if ident:
            db.execute('UPDATE saved_filters SET name=?,definition=?,updated_at=? WHERE id=?', (name, definition, stamp, ident))
        else:
            ident = str(uuid.uuid4())
            db.execute('INSERT INTO saved_filters VALUES(?,?,?,?,?)', (ident, name, definition, stamp, stamp))
    return {'id': ident, 'name': name}


def remove_filter(db, data):
    # A saved filter holds no notes or highlights, so removing it loses nothing but the view.
    with db:
        if not db.execute('DELETE FROM saved_filters WHERE id=?', (data.get('id'),)).rowcount:
            raise ValueError('This saved filter was already removed')
    return {'saved': True}


def study_payload(db):
    """Everything the study views need, with each item's live notebook and tags attached."""
    notebook_of = {(r['item_type'], r['item_id']): r['notebook_id'] for r in db.execute(
        'SELECT a.* FROM item_notebooks a JOIN notebooks n ON n.id=a.notebook_id WHERE n.deleted_at IS NULL')}
    tags_of = {}
    for r in db.execute('''SELECT a.* FROM item_tags a JOIN tags t ON t.id=a.tag_id
                           WHERE t.deleted_at IS NULL ORDER BY t.name COLLATE NOCASE'''):
        tags_of.setdefault((r['item_type'], r['item_id']), []).append(r['tag_id'])

    def filed(kind, items):
        for item in items:
            item['notebook_id'] = notebook_of.get((kind, item['id']))
            item['tag_ids'] = tags_of.get((kind, item['id']), [])
        return items

    return dict(
        notes=filed('note', rows(db, '''SELECT n.*,r.body,r.created_at AS modified_at,r.draft_id AS revision_draft FROM notes n
            JOIN revisions r ON n.revision=r.id ORDER BY r.created_at DESC''')),
        highlights=filed('highlight', rows(db, 'SELECT * FROM marks ORDER BY updated_at DESC,id')),
        presets=rows(db, 'SELECT * FROM style_presets ORDER BY palette,name'),
        undo_id=latest_highlight_action(db),
        # `filed`: how many notes and highlights are filed with each (a removed one shows them unfiled).
        notebooks=rows(db, '''SELECT n.*,(SELECT COUNT(*) FROM item_notebooks a WHERE a.notebook_id=n.id) AS filed
            FROM notebooks n ORDER BY name COLLATE NOCASE'''),
        tags=rows(db, '''SELECT t.*,(SELECT COUNT(*) FROM item_tags a WHERE a.tag_id=t.id) AS filed
            FROM tags t ORDER BY name COLLATE NOCASE'''),
        bookmarks=rows(db, 'SELECT * FROM bookmarks ORDER BY created_at DESC'),
        recent=recent_passages(db),
        drafts=draft_rows(db),
        saved_filters=[{**f, 'definition': json.loads(f['definition'])}
                       for f in rows(db, 'SELECT * FROM saved_filters ORDER BY name COLLATE NOCASE')])
