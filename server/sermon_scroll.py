"""The native sermon scroll is a projection of dated pieces, never a stored collection."""
import json
from pathlib import Path
from server import leaves, history


def read(home, sermon):
    try:
        study = json.loads((Path(home) / leaves.FILE).read_text())
    except (OSError, ValueError):
        study = {}
    books = study.get('book_study') or {}
    rows = study.get('writing_pieces', []) + books.get('pieces', [])
    snapshots, _, _ = leaves._move_snapshots(rows)
    pieces = sorted({p['id']: p for p in rows if p.get('session_id') == sermon['id'] and leaves._accepted_piece(p,snapshots)}.values(),
                    key=lambda p: (leaves.time_key(p.get('created_at', '')), p['id']))
    changes = {c['id']: c for c in study.get('writing_changes', []) + books.get('piece_changes', [])}
    restored = {c.get('undoes') for c in changes.values() if c.get('action') == 'restore'}
    removed = {e for c in changes.values() if c.get('action') in ('remove', 'history-remove')
               and c['id'] not in restored for e in c.get('element_ids', [])}
    projected = leaves.read(home, session=sermon['id'])
    pages = [dict(page, leaf_id=leaf['id']) for leaf in projected for page in leaf['pages'] if not page.get('legacy')]
    live_inks = {i['id'] for i in (study.get('scripture_ink') or {}).get('inks', []) if not i.get('removed_at')}
    visible = {}
    words = []
    for piece in pieces:
        if piece.get('place_kind') != 'words' or piece.get('place_id') not in live_inks:
            continue
        place = piece['place_id']
        if place not in visible:
            visible[place] = {e['id'] for e in history.place_state(study, place)}
        elements = [e for e in piece.get('elements', []) if e['id'] in visible[place]]
        if elements:
            words.append(dict(piece, elements=elements))
    stretches = []
    geometry = {p.get('page_id'): p['page_geometry'] for p in pieces if isinstance(p.get('page_geometry'), dict)}
    def kept_from(page):
        # A kept-aside page (kept/<hash>/<page written on>) belongs to the stretch it was written in.
        if not isinstance(page, str) or not page.startswith('kept/'):
            return None
        _, slash, written = page[len('kept/'):].partition('/')
        return written or None if slash else None
    def root(page):
        seen = set()
        while page not in seen:
            seen.add(page)
            parent = geometry.get(page, {}).get('continuationOf') or kept_from(page)
            if not parent:
                break
            page = parent
        return page
    drops = [p for p in pieces if p.get('place_kind') == 'scroll' and p.get('place_id') == sermon['id']]
    for drop in drops:
        verse = next((e for e in drop.get('elements', []) if e.get('kind') == 'verse'), None)
        if verse is None:
            continue
        found = [p for p in pages if root(p['id']) == drop['id']]
        stretches.append(dict(id=drop['id'], created_at=drop.get('created_at'), drop=verse['body'],
            removed=verse['id'] in removed, leaf_id=found[0]['leaf_id'] if found else None, pages=found,
            words=[p for p in words if p.get('page_id') == drop['id']]))
    assigned = {d['id'] for d in drops}
    initial = [p for p in pages if root(p['id']) not in assigned]
    initial_words = [p for p in words if p.get('page_id') not in assigned]
    if initial or initial_words:
        dates = [p.get('created_at') for p in pieces if p.get('place_kind') != 'scroll' and p.get('created_at')]
        stretches.append(dict(id='start', created_at=min(dates, key=leaves.time_key, default=''), drop=None,
            removed=False, leaf_id=initial[0]['leaf_id'] if initial else None, pages=initial, words=initial_words))
    stretches.sort(key=lambda s: (leaves.time_key(s.get('created_at')), s['id']))
    starts = [p['created_at'] for p in pieces if p.get('created_at')]
    if sermon.get('started_at'):
        starts.append(sermon['started_at'])
    return dict(started_at=min(starts, key=leaves.time_key, default=None), main_passage=sermon.get('passage'), stretches=stretches)
