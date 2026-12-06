"""Read the device's derived handwriting index. Never create or modify that database."""
import json
import sqlite3
import unicodedata
from pathlib import Path
from datetime import datetime, timezone
from server import booknotes, journal, leaves

# The kinds a place's handwriting is listed under. A journal day's page is a sermon's leaf in the
# archive (server/journal.py) and reads as "Journal", never "Sermons".
JOURNAL = 'Journal'


def _fold(text):
    return ''.join(c for c in unicodedata.normalize('NFD', text.casefold()) if not unicodedata.combining(c))


def read(home, query='', where='', facet='', limit=100, offset=0):
    found = every(home, query=query, where=where, facet=facet)
    start = max(0, offset)
    return dict(found, hits=found['hits'][start:start + min(200, max(1, limit))])


def every(home, query='', where='', facet=''):
    """`read` with every hit, newest first (`read` gives a page of them)."""
    home = Path(home)
    study = booknotes.read(home / leaves.FILE)
    if not isinstance(study.get('writing_pieces'), list) or not isinstance(study.get('writing_changes'), list):
        return dict(state='unavailable', reason='The native writing snapshot is not available; refresh the archive cache.', total=0, hits=[])
    books = study.get('book_study') or {}
    sources = list({p['id']: p for p in study.get('writing_pieces', []) + books.get('pieces', [])}.values())
    changes = list({c['id']: c for c in study.get('writing_changes', []) + books.get('piece_changes', [])}.values())
    corrections = sorted(booknotes.read(home / booknotes.HANDWRITING).get('corrections', []), key=lambda c: (c.get('created_at', ''), c.get('id', '')), reverse=True)
    manifest = booknotes.read(home / 'handwriting_index.json')
    path = Path(manifest.get('path') or home / 'Handwriting/pieces.sqlite3')
    if not path.is_file():
        return dict(state='unavailable', reason='Handwriting has not been read on this device; an archive alone has no index.', total=0, hits=[])
    undone = {c.get('undoes') for c in changes if c.get('action') == 'restore'}
    active = [c for c in changes if c.get('action') == 'remove' and c.get('id') not in undone]
    removed = {e for c in active for e in c.get('element_ids', [])}
    erased = {e for c in active if not c.get('by_piece') for e in c.get('element_ids', [])}
    replacements = {}
    for piece in sources:
        for uid, old in piece.get('replaces', {}).items():
            replacements.setdefault(uid, set()).update(old)
    def erased_ancestor(uid, seen=frozenset()):
        return uid in erased or (uid not in seen and any(erased_ancestor(old, seen | {uid}) for old in replacements.get(uid, [])))
    def hidden(uid):
        return uid in removed or any(erased_ancestor(old, frozenset({uid})) for old in replacements.get(uid, []))
    # Shared N3 reader owns migration coverage, lineage roots, cross-note erases and continuation pages.
    live_pages = {}
    resources = {p.get('resource') for p in sources if p.get('resource', 'NASB95') != 'NASB95'}
    for scope in [None, *sorted(r for r in resources if isinstance(r, str))]:
        for leaf in leaves.read(home, book=scope):
            for page in leaf.get('pages', []):
                live_pages[(leaf['id'], page['id'])] = {e['id'] for e in page['elements']}
    leaf_rows = {l['id']: l for l in study.get('writing_leaves', []) + books.get('leaves', [])}
    sermons = study.get('sermon_study') or {}
    notes = {n['id']: n for n in study.get('notes', []) + books.get('notes', []) + sermons.get('notes', [])}
    drawings = {d['id']: leaves._json(d.get('data'), {}) for d in study.get('drawings', [])}
    revisions = study.get('revisions', []) + books.get('revisions', []) + sermons.get('revisions', [])
    # One row per id: a day two devices each made is live only if its winner is (server/journal.py).
    live_sermons = {s['id'] for s in journal.resolve(sermons.get('sermons', [])) if not s.get('deleted_at')}
    roots = {}
    for leaf in leaf_rows.values():
        # A sermon's leaf holds the writing of each of its pages, each root as the page it became (N4).
        session = leaf.get('session_id')
        owners = [leaf.get('note_id')] if leaf.get('note_id') else \
            [n['id'] for n in notes.values() if session and n.get('resource') == 'session:' + session]
        for uid in owners:
            note = notes.get(uid)
            history = leaves._history(note, revisions, drawings) if note else None
            if history:
                pages = {d: leaves._stored_page(uid, r, bool(session) and not leaf.get('note_id')) for d, r in history[1].items()}
                roots.setdefault(leaf['id'], {}).update({d: r for d, r in pages.items() if d not in roots.get(leaf['id'], {})})
    # The parent row decides whether this surface is shown; pieces alone retain erased history.
    ink_rows = {r['id']: r for r in (study.get('scripture_ink') or {}).get('inks', []) + books.get('ink', [])}
    writing_rows = {r['id']: r for r in (study.get('page_writing') or {}).get('writing', []) + books.get('writing', [])}
    grouped = {}
    for source in sources:
        kind = source.get('place_kind')
        if kind not in ('words', 'margin', 'room', 'leaf', 'sermon'):
            continue
        if kind in ('leaf', 'sermon'):
            leaf = leaf_rows.get(source.get('place_id'))
            note = notes.get(leaf.get('note_id')) if leaf else None
            if not leaf or leaf.get('removed_at') or (leaf.get('note_id') and (not note or note.get('deleted_at'))):
                continue
            # As the app's sermon rule: a page in the Trash, or its sermon, takes its writing off the leaf.
            session = leaf.get('session_id') or source.get('session_id')
            if session and (session not in live_sermons or (source.get('session_id') and source.get('note_id')
                                                             and notes.get(source['note_id'], {'deleted_at': True}).get('deleted_at'))):
                continue
            source = dict(source, book=leaf['book'], chapter=leaf['chapter'], start=leaf['after_verse'], end=leaf['after_verse'], note_id=leaf.get('note_id'),
                          resource=leaf.get('resource', 'NASB95'), title=(note or {}).get('title') or leaf.get('title', ''), session_id=leaf.get('session_id') or source.get('session_id'))
            if journal.is_journal(source['session_id']):
                # A journal day's page is on no chapter of the Bible, whatever its rows say.
                source.update(book='', chapter=0, start=0, end=0)
            if kind == 'sermon' or leaf.get('kind') == 'sermon':
                visible = {e['id'] for e in source.get('elements', []) if not hidden(e['id'])} if leaves._geometry_supported(source) else set()
            else:
                visible = live_pages.get((source['place_id'], source.get('page_id')), set())
        else:
            parent = (ink_rows if kind == 'words' else writing_rows).get(source.get('place_id'))
            if not parent or parent.get('removed_at'):
                continue
            visible = {e['id'] for e in source.get('elements', []) if not hidden(e['id'])}
        key = ('words|{resource}|{book}|{chapter}|{start}'.format(resource=source.get('resource', 'NASB95'), **{k: source.get(k) for k in ('book', 'chapter', 'start')})
               if kind == 'words' else source.get('place_id', '') + '|' + (source.get('page_id') or ''))
        record = grouped.setdefault(key, dict(sources=[], visible=set()))
        record['sources'].append(source); record['visible'].update(visible)
    terms = _fold(query).replace('"', '').split()
    hits, incomplete = [], 0
    try:
        db = sqlite3.connect(path.resolve().as_uri() + '?mode=ro', uri=True)
        try:
            db.execute('BEGIN')
            generation = db.execute("SELECT value FROM meta WHERE key='generation'").fetchone()
            for place, record in grouped.items():
                indexed = {r[0] for r in db.execute('SELECT element_id FROM place_elements WHERE place_uid=?', (place,))}
                if not db.execute('SELECT 1 FROM place_reads WHERE place_uid=?', (place,)).fetchone() or indexed != record['visible']:
                    incomplete += 1; continue
                source = max(record['sources'], key=lambda p: (p.get('created_at', ''), p['id']))
                category = JOURNAL if journal.is_journal(source.get('session_id')) else 'Sermons' if source.get('session_id') or source.get('place_kind') == 'sermon' else {'words': 'On the text', 'margin': 'Margins', 'room': 'Rooms', 'leaf': 'Leaves'}[source['place_kind']]
                if facet and category != facet:
                    continue
                if where and (source.get('resource', 'NASB95') != 'NASB95' or source.get('book') != where):
                    continue
                def append(ident, text, support, pieces, corrected, box=None, written_at=None):
                    if support and support <= record['visible'] and all(term in _fold(text) for term in terms):
                        hits.append(dict(id=ident, text=text, corrected=corrected, piece_ids=pieces, element_ids=sorted(support),
                                         place_id=source.get('place_id'), page_id=source.get('page_id'), session_id=source.get('session_id'), resource=source.get('resource', 'NASB95'),
                                         book=source.get('book'), chapter=source.get('chapter'), verse=source.get('start'), end_verse=source.get('end', source.get('start')), kind=category, created_at=datetime.fromtimestamp(written_at, timezone.utc).isoformat() if written_at is not None else source.get('created_at'), box=box))
                dates = {p['id']: booknotes.moment(p.get('created_at')) for p in record['sources']}
                owners = {e['id']: p['id'] for p in record['sources'] for e in p.get('elements', [])}
                direct = {}
                for c in corrections:
                    if c.get('piece_id') in owners.values():
                        direct.setdefault(c['piece_id'], c)
                legacy = next((c for c in corrections if not c.get('piece_id') and roots.get(source.get('place_id'), {}).get(c.get('drawing_id')) == source.get('page_id')), None) if not direct and source.get('page_id') else None
                for piece, c in direct.items():
                    if c.get('text'):
                        append(place + '|correction|' + c['id'], c['text'], {e for e, owner in owners.items() if owner == piece} & record['visible'], [piece], True, written_at=dates[piece].timestamp() if dates.get(piece) else None)
                if legacy and legacy.get('text'):
                    append(place + '|correction|' + legacy['id'], legacy['text'], record['visible'], [source['id']], True)
                else:
                    shadowed = {p for p, c in direct.items() if c.get('text')}
                    for (payload,) in db.execute('SELECT payload FROM lines WHERE place_uid=? ORDER BY line_number', (place,)):
                        line = json.loads(payload)
                        if shadowed.intersection(line.get('pieceUIDs', [])):
                            continue
                        append(line['id'], line['reading']['text'], set(line.get('elementIDs', [])), line.get('pieceUIDs', []), False, line['reading'], line.get('writtenAt'))
            db.rollback()
        finally:
            db.close()
    except (sqlite3.Error, ValueError, KeyError) as error:
        return dict(state='unavailable', reason=f'The handwriting index needs rebuilding: {error}', total=0, hits=[])
    hits.sort(key=lambda h: (h.get('created_at') or '', h['id']), reverse=True)
    return dict(state='incomplete' if incomplete else 'ready', waiting_places=incomplete, generation=generation[0] if generation else None,
                total=len(hits), hits=hits)
