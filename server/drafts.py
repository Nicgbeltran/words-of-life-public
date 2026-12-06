"""Drafts proposed from outside the app (Claude through the CLI).

A draft is never a note: it waits for the author to accept, edit, or dismiss it in the app. Accepting
goes through store.save_note, so the new revision records the draft it came from.
"""
import json
import re
import uuid
from server.drawings import check_references
from server.store import (ANCHOR_KEYS, Conflict, clean_name, now, rows, save_note, utf16_length,
                          validate_anchor)

DRAFT_ANCHOR = ['resource', 'book', 'chapter', 'start', 'end', 'source_hash', 'quote', 'start_offset',
                'end_offset', 'context_before', 'context_after']


def provenance(data):
    body = str(data.get('body') or '').strip()
    if not body or len(body) > 100000:
        raise ValueError('Write a draft between 1 and 100,000 characters')
    author = ' '.join(str(data.get('author') or 'Claude').split())
    model = ' '.join(str(data.get('model') or '').split())
    request = str(data.get('request') or '').strip()
    sources = data.get('sources') or []
    if not 1 <= len(author) <= 60 or len(model) > 100:
        raise ValueError('Name the author (1–60 characters) and model (up to 100)')
    if not model:
        raise ValueError('Say which model wrote this draft (--model)')
    if not request or len(request) > 2000:
        raise ValueError("Give the request that led to this draft (--request, up to 2,000 characters)")
    if not isinstance(sources, list) or len(sources) > 50 or not all(isinstance(x, str) and len(x) <= 200 for x in sources):
        raise ValueError('Cite up to 50 sources, each up to 200 characters')
    return dict(body=body, author=author, model=model, request=request, sources_json=json.dumps(sources))


def insert_draft(db, values, same):
    # Proposing the same text for the same place again returns the draft already waiting.
    existing = db.execute(f"SELECT id FROM drafts WHERE status='pending' AND kind=? AND body=? AND "
                          + ' AND '.join(f'{k} IS ?' for k in same),
                          (values['kind'], values['body'], *[values[k] for k in same])).fetchone()
    if existing:
        return {'id': existing['id'], 'existing': True}
    ident = str(uuid.uuid4())
    values = {'id': ident, 'status': 'pending', 'created_at': now(), 'tags_json': '[]', **values}
    db.execute(f"INSERT INTO drafts ({','.join(values)}) VALUES ({','.join('?' for _ in values)})", tuple(values.values()))
    return {'id': ident}


def propose_note(db, data):
    """A new note on exact words. Filing names a live notebook and tag names; nothing is created yet."""
    meta = provenance(data)
    tags = data.get('tags') or []
    if not isinstance(tags, list) or len(tags) > 20:
        raise ValueError('Give up to 20 tags')
    tags = [clean_name(t, 40, 'Tag') for t in tags]
    check_references(db, meta['body'])  # a draft can keep a drawing, never invent one
    with db:
        db.execute('BEGIN IMMEDIATE')
        anchor = validate_anchor(db, data)
        highlight = data.get('highlight_id')
        if highlight:
            mark = db.execute('SELECT * FROM marks WHERE id=?', (highlight,)).fetchone()
            if not mark or any(mark[k] != anchor[k] for k in ANCHOR_KEYS):
                raise ValueError('That highlight is not on these exact words')
        notebook = data.get('notebook_id')
        if notebook and not db.execute('SELECT 1 FROM notebooks WHERE id=? AND deleted_at IS NULL', (notebook,)).fetchone():
            raise ValueError('That notebook was removed')
        return insert_draft(db, dict(kind='new-note', **anchor, highlight_id=highlight, notebook_id=notebook,
                                     tags_json=json.dumps(tags), **meta), DRAFT_ANCHOR)


def propose_edit(db, data):
    """A new version of an existing note, written against the revision its author read."""
    meta = provenance(data)
    check_references(db, meta['body'])
    with db:
        db.execute('BEGIN IMMEDIATE')
        note = db.execute('SELECT * FROM notes WHERE id=?', (data.get('note_id'),)).fetchone()
        if not note:
            raise ValueError('Note not found')
        if note['deleted_at']:
            raise ValueError('That note is in Trash')
        base = data.get('base_revision') or note['revision']
        read = db.execute('SELECT body FROM revisions WHERE id=? AND note_id=?', (base, note['id'])).fetchone()
        if not read:
            raise ValueError('That revision does not belong to this note')
        if read['body'].strip() == meta['body']:
            raise ValueError('The draft is the same as the note it starts from; nothing to propose')
        return insert_draft(db, dict(kind='note-edit', note_id=note['id'], base_revision=base, **meta),
                            ['note_id', 'base_revision'])


def accept_draft(db, data):
    """One-click accept from the app. Edits must name the revision the reviewer was looking at."""
    draft = db.execute("SELECT * FROM drafts WHERE id=? AND status='pending'", (data.get('id'),)).fetchone()
    if not draft:
        raise ValueError('This draft was already accepted or dismissed')
    if draft['kind'] == 'note-edit':
        note = db.execute('SELECT n.revision,r.body FROM notes n JOIN revisions r ON r.id=n.revision WHERE n.id=?',
                          (draft['note_id'],)).fetchone()
        if note and note['revision'] != data.get('base_revision'):
            raise Conflict('This note changed while you were reviewing. Look at the draft again before accepting it.')
        if note and note['body'].strip() == draft['body'].strip():
            raise ValueError('Your note already says exactly this. Dismiss the draft instead.')
        return save_note(db, dict(id=draft['note_id'], base_revision=data.get('base_revision'),
                                  body=draft['body'], draft_id=draft['id']))
    notebook = draft['notebook_id']
    if notebook and not db.execute('SELECT 1 FROM notebooks WHERE id=? AND deleted_at IS NULL', (notebook,)).fetchone():
        notebook = None  # a notebook removed since the draft was written: accept it unfiled
    linked = draft['highlight_id']
    if linked and not db.execute('SELECT 1 FROM marks WHERE id=?', (linked,)).fetchone():
        linked = None
    return save_note(db, {**{k: draft[k] for k in DRAFT_ANCHOR}, 'highlight_id': linked, 'body': draft['body'],
                          'notebook_id': notebook, 'tags': json.loads(draft['tags_json']), 'draft_id': draft['id']})


def dismiss_draft(db, data):
    old, new = ('dismissed', 'pending') if data.get('restore') else ('pending', 'dismissed')
    with db:
        changed = db.execute('UPDATE drafts SET status=?,decided_at=? WHERE id=? AND status=?',
                             (new, None if data.get('restore') else now(), data.get('id'), old)).rowcount
    if not changed:
        raise ValueError('This draft cannot be ' + ('restored' if data.get('restore') else 'dismissed'))
    return {'saved': True}


def draft_rows(db):
    """Drafts with what a reviewer needs: the note they would change and the text they started from."""
    drafts = rows(db, '''SELECT d.*, n.book AS note_book, n.chapter AS note_chapter, n.start AS note_start,
            n.end AS note_end, n.quote AS note_quote, n.revision AS note_revision, n.deleted_at AS note_deleted,
            n.resource AS note_resource, n.source_hash AS note_hash, n.start_offset AS note_start_offset,
            n.end_offset AS note_end_offset, cur.body AS current_body, base.body AS base_body
        FROM drafts d LEFT JOIN notes n ON n.id = d.note_id
        LEFT JOIN revisions cur ON cur.id = n.revision LEFT JOIN revisions base ON base.id = d.base_revision
        ORDER BY d.created_at DESC, d.id''')
    for d in drafts:
        d['tags'] = json.loads(d.pop('tags_json'))
        d['sources'] = json.loads(d.pop('sources_json'))
    return drafts


def fold_quotes(text):
    return text.replace('’', "'").replace('‘', "'").replace('“', '"').replace('”', '"')


def anchor_for_words(db, resource, book, chapter, start, end, words, occurrence=None):
    """Find exact words within verses start..end and return a validated anchor for them.

    Whitespace and line breaks between verses match any spacing, and curly and straight quotes
    match each other, but the anchor always holds the source's own text.
    """
    verses = rows(db, 'SELECT verse,text,missing FROM verses WHERE resource=? AND book=? AND chapter=? AND verse BETWEEN ? AND ? ORDER BY verse',
                  (resource, book, chapter, start, end))
    if not verses or any(v['missing'] for v in verses):
        raise ValueError('Choose verses that exist and are not missing from the source')
    joined, places = '', []  # places[i] = (verse, UTF-16 offset) of joined[i]
    for i, v in enumerate(verses):
        if i:
            joined += '\n'  # a verse break maps to the start of the next verse
            places.append((v['verse'], 0))
        offset = 0
        for ch in v['text']:
            places.append((v['verse'], offset))
            joined += ch
            offset += 2 if ord(ch) > 0xFFFF else 1
    places.append((verses[-1]['verse'], offset))
    pattern = r'\s+'.join(re.escape(part) for part in fold_quotes(words).split())
    if not pattern:
        raise ValueError('Give the words to anchor to')
    found = [m for m in re.finditer(pattern, fold_quotes(joined))]
    if not found:
        raise ValueError(f'Those words are not in {book} {chapter}:{start}' + (f'–{end}' if end != start else ''))
    if occurrence is None and len(found) > 1:
        raise ValueError(f'Those words appear {len(found)} times here; add --occurrence 1–{len(found)}')
    if occurrence is not None and not 1 <= occurrence <= len(found):
        raise ValueError(f'Choose an occurrence from 1 to {len(found)}')
    match = found[(occurrence or 1) - 1]
    (first, begin), (last, finish) = places[match.start()], places[match.end()]
    if finish == 0 and last > first:  # the match ended exactly at a verse break
        last -= 1
        finish = utf16_length(next(v['text'] for v in verses if v['verse'] == last))
    source = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?', (resource, book, chapter)).fetchone()
    return validate_anchor(db, dict(resource=resource, book=book, chapter=chapter, start=first, end=last,
                                    start_offset=begin, end_offset=finish, source_hash=source['hash']))
