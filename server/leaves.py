"""Native leaves, read without changing the study. Fold is this device's view state only."""
import hashlib
import json
import math
import re
from collections import Counter
from datetime import datetime, timezone
from decimal import Decimal
from functools import lru_cache
from pathlib import Path
from server import journal
from server.references import passage_contains
from server.drawings import MAX_HEIGHT, OLD_MAX_HEIGHT, TEXT_STYLE, shape_outline, text_layout

FILE = 'writing_leaves.json'
LINK = re.compile(r'!\[[^\]\n]*\]\(drawing:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\)')


@lru_cache(maxsize=8192)
def time_key(value):
    """Compare writing ISO dates without losing submicrosecond order or mixing ISO widths."""
    match = re.fullmatch(r'(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d+))?(Z|[+-]\d\d:?\d\d)?', value or '')
    if not match:
        return (0, Decimal(0), value or '')
    try:
        whole = datetime.fromisoformat(match[1] + (match[3] or '+00:00').replace('Z', '+00:00'))
        span = whole.astimezone(timezone.utc) - datetime(1970, 1, 1, tzinfo=timezone.utc)
        return (1, Decimal(span.days * 86400 + span.seconds) + Decimal('0.' + (match[2] or '0')), '')
    except ValueError:
        return (0, Decimal(0), value or '')


def _json(value, default):
    if isinstance(value, str):
        try:
            return json.loads(value)
        except ValueError:
            return default
    return value if value is not None else default


def _canonical_json(value):
    """WritingElement.normal's JSONSerialization bytes for a drawing element.

    Foundation prints binary doubles with 17 significant digits, rather than Python's
    shortest spelling, normalizes signed zero, and escapes slashes. Those bytes are hashed
    into legacy IDs. Do not quantize stored coordinates/pressure again: Swift's migration
    decodes DrawingData without rerunning DrawingFormat.checked.
    """
    if isinstance(value, dict):
        return '{' + ','.join(_canonical_json(k) + ':' + _canonical_json(value[k]) for k in sorted(value)) + '}'
    if isinstance(value, list):
        return '[' + ','.join(_canonical_json(v) for v in value) + ']'
    if isinstance(value, float) and math.isfinite(value):
        return format(value, '.17g') if value else '0'
    return json.dumps(value, ensure_ascii=False, separators=(',', ':')).replace('/', r'\/')


def _canonical(element):
    body = dict(element.get('body', {}))
    defaults = dict(TEXT_STYLE) if element.get('kind') == 'text' else {'pattern': ''} if element.get('kind') == 'tape' else {}
    for key, value in defaults.items():
        if body.get(key) == value:
            body.pop(key, None)
    for key in ('dash', 'fill'):
        if body.get(key) is None:
            body.pop(key, None)
    return _canonical_json(body)


def _legacy_elements(drawing, note, root):
    """The migration's deterministic identities, including ink withheld by a standing erase.

    These are ancestry roots only. They never enter a page's additions or its coverage count.
    The canonical body must match WritingElement.make/normal byte for byte.
    """
    counts = Counter()
    for kind, key in (('stroke', 'strokes'), ('text', 'texts'), ('shape', 'shapes'), ('tape', 'tapes')):
        for body in drawing.get(key, []):
            element = dict(kind=kind, body=body)
            canonical = _canonical(element)
            occurrence = counts[canonical]
            counts[canonical] += 1
            element['id'] = 'L-' + hashlib.sha256(chr(1).join([note, root, str(occurrence), canonical]).encode()).hexdigest()
            yield element


def _history(note, revisions, drawings):
    """Recover only lineage proved by stored text or the approved canonical overlap rule."""
    rows = {}
    for r in revisions:
        if r.get('note_id') != note['id']:
            continue
        if r['id'] in rows and rows[r['id']] != r:
            return None
        rows[r['id']] = r
    waiting, pages, roots, past, retained = set(rows), {}, {}, {}, {}
    while waiting:
        ready = sorted((rows[uid] for uid in waiting if all(p in pages for p in [rows[uid].get('parent'), *rows[uid].get('merges', [])] if p)),
                       key=lambda r: (r.get('created_at', ''), r['id']))
        if not ready:
            return None
        for revision in ready:
            refs = LINK.findall(revision.get('body', ''))
            parents = [p for p in [revision.get('parent'), *revision.get('merges', [])] if p]
            ancestors, visit = set(), list(parents)
            while visit:
                p = visit.pop()
                if p not in ancestors:
                    ancestors.add(p)
                    visit.extend(x for x in [rows[p].get('parent'), *rows[p].get('merges', [])] if x)
            candidates = {}
            for ancestor in sorted(ancestors):
                for root, drawing in pages[ancestor]:
                    candidates.setdefault(root, []).append((ancestor, drawing))
            last = {root: [d for a, d in values if not any(a in past[b] for b, _ in values if b != a)]
                    for root, values in candidates.items()}
            surviving = {root for p in parents for root, drawing in pages[p] if drawing in refs}
            for i, drawing in enumerate(refs):
                if not isinstance(drawings.get(drawing), dict) or not {'v', 'height', 'paper', 'strokes'} <= drawings[drawing].keys():
                    return None
                if drawing in roots:
                    continue
                predecessor = {roots[LINK.findall(rows[p].get('body', ''))[i]] for p in parents
                               if LINK.sub('_page_', rows[p].get('body', '')) == LINK.sub('_page_', revision.get('body', ''))
                               and i < len(LINK.findall(rows[p].get('body', '')))}
                if len(predecessor) > 1:
                    return None
                if predecessor:
                    roots[drawing] = next(iter(predecessor))
                    continue
                current = _contents(drawings[drawing])
                scores = {}
                for root, versions in last.items():
                    if root in surviving:
                        continue
                    contents = [_contents(drawings[old]) for old in versions]
                    if any(value != contents[0] for value in contents):
                        return None
                    scores[root] = sum((current & contents[0]).values())
                high = max(scores.values(), default=0)
                matches = [root for root, score in scores.items() if score == high and high > 0]
                if len(matches) > 1:
                    return None
                roots[drawing] = matches[0] if matches else drawing
            pages[revision['id']] = [(roots[d], d) for d in refs]
            current_roots = {root for root, _ in pages[revision['id']]}
            last_pages = []
            for root, versions in last.items():
                if root in current_roots:
                    continue
                spaces = {(drawings[d].get('width', 1000), drawings[d]['height'], drawings[d]['paper']) for d in versions}
                if len(spaces) != 1:
                    return None  # Concurrent last spaces have no stored winner: hold, never guess.
                last_pages.append((root, versions[0]))
            retained[revision['id']] = pages[revision['id']] + last_pages
            past[revision['id']] = ancestors
            if len({p[0] for p in pages[revision['id']]}) != len(refs):
                return None
            waiting.remove(revision['id'])
    head = note.get('revision')
    return pages.get(head, []), roots, dict(retained.get(head, []))


def _contents(drawing):
    return Counter(_canonical(dict(kind=kind[:-1], body=e)) for kind in ('strokes', 'texts', 'shapes', 'tapes') for e in drawing.get(kind, []))


def _uid(parts):
    return hashlib.sha256(chr(1).join(parts).encode()).hexdigest()


def _move_snapshots(pieces):
    """Elect content-addressed completion snapshots; shorter coverage wins, then ID."""
    snapshots, completed, proofs = {}, set(), []
    for p in pieces:
        note = p.get('note_id')
        if not note or p.get('source_record_id') != 'leaf-moved/' + note:
            continue
        snapshot = _json(p.get('leaf_move_raw'), {})
        valid = (isinstance(snapshot, dict) and isinstance(snapshot.get('requiredPieces'), list)
                 and all(isinstance(snapshot.get(key), dict) for key in ('revisions', 'roots', 'pages', 'geometries', 'firstPages')))
        identity = _uid(['leaf-moved', note, _canonical_json(snapshot)]) if valid else None
        if not valid or p.get('id') != identity:
            continue
        completed.add(note)
        proofs.append((note, snapshot))
        key = (len(snapshot['revisions']), identity)
        if note not in snapshots or key < snapshots[note][0]:
            snapshots[note] = key, snapshot
    return {note: value[1] for note, value in snapshots.items()}, completed, proofs


def _stored_page(note, root, session=False):
    return 'sermon-page/' + _uid([note,root]) if session else root


def _piece_root(piece, snapshot):
    page = piece.get('page_id')
    if not piece.get('session_id'):
        return page
    return next((root for root in snapshot.get('roots', {}).values()
                 if _stored_page(piece['note_id'],root,True) == page), None)


def _accepted_piece(piece, snapshots, proof_pages=None):
    snapshot = snapshots.get(piece.get('note_id'))
    source = piece.get('source_record_id') or ''
    if not snapshot or not source.startswith('leaf-revision/'):
        return True
    step = source[len('leaf-revision/'):]
    if step not in snapshot.get('revisions', {}):
        return False
    # These two producers also use leaf-revision provenance, but aren't migration additions.
    uuid = r'[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}'
    leaf_row = piece.get('place_kind') == 'leaf' and piece.get('space') == 'drawing-1000'
    if (leaf_row and not piece.get('session_id') and not piece.get('leaf_move_raw')
            and piece.get('place_id') == 'leaf/' + _uid([piece['note_id']])
            and re.fullmatch(uuid,piece.get('id') or '') and re.fullmatch(uuid,piece.get('page_id') or '')
            and isinstance(piece.get('page_geometry'),dict) and _geometry_supported(piece)):
        return True  # LeafEntry's Save as a New Note: UUID piece and page, checked native space.
    drawings = ((proof_pages or {}).get(piece['note_id'], {}).get(step)
                or {d for d,s in snapshot.get('firstPages', {}).items() if s == step})
    if (leaf_row and not piece.get('leaf_move_raw') and piece.get('elements') == [] and piece.get('replaces')
            and piece.get('place_id') == 'leaf/' + _uid([piece.get('session_id') or piece['note_id']])
            and piece.get('page_geometry') is None and piece.get('page_geometry_raw') is None
            and any(piece.get('page_id') == _stored_page(piece['note_id'],d,bool(piece.get('session_id')))
                    and piece['id'] == _uid(['leaf-copy-proof',piece['note_id'],d,_canonical_json(piece['replaces'])]) for d in drawings)):
        return True  # Exact immutable proof producer; no arbitrary row may claim this exception.
    root = _piece_root(piece,snapshot)
    if root is None:
        return False
    identity = _uid(['leaf-piece', piece['note_id'], step, root, *sorted(e['id'] for e in piece.get('elements', []))])
    return piece['id'] == identity and identity in snapshot['requiredPieces']


def _accepted_change(change, snapshots, places):
    source = change.get('source_record_id') or ''
    if not source.startswith('leaf-revision/'):
        return True
    step = source[len('leaf-revision/'):]
    owners = places.get(step)
    if owners:
        return any(owner not in snapshots or step in snapshots[owner]['revisions'] for owner in owners)
    return not any(owner in snapshots for owner in places.get(change.get('place_id'), ()))


def _late_copy_ancestry(note, snapshot, snapshots, source_snapshots, revisions, pieces):
    """Shared immutable Drawing proof over first-move content; no legacy replay/assets.

    Returned seeds are undrawn and their edges can reach N3 descendants. A matching body
    without a shared Drawing identity never proves that two independent notes are copies.
    """
    first = snapshot['firstPages']
    foreign = {}
    for owner, coverage in source_snapshots:
        if owner != note:
            for drawing, root in coverage.get('roots', {}).items():
                foreign.setdefault(drawing, set()).add((owner, root))
    for r in revisions:
        owner = r.get('note_id')
        if not owner or owner == note:
            continue
        for drawing in LINK.findall(r.get('body', '')):
            root = snapshots.get(owner, {}).get('roots', {}).get(drawing)
            if root is None and not r.get('parent') and not r.get('merges'):
                root = drawing
            if root is not None:
                foreign.setdefault(drawing, set()).add((owner, root))
    seeds, edges = [], {}
    for drawing, step in first.items():
        if drawing not in foreign:
            continue
        root = snapshot.get('roots', {}).get(drawing, drawing)
        elements = list({e['id']: e for p in pieces if p.get('note_id') == note and _piece_root(p,snapshot) == root
                         and p.get('source_record_id') == 'leaf-revision/' + step and p['id'] in snapshot.get('requiredPieces', [])
                         for e in p.get('elements', [])}.values())
        counts = Counter()
        for e in elements:
            body = _canonical(e); occurrence = str(counts[body]); counts[body] += 1
            seeds.append((root,e))
            edges[e['id']] = ['L-' + _uid([owner, source_root, occurrence, body]) for owner, source_root in sorted(foreign[drawing])]
    return seeds, edges


def _copied_legacy_elements(note, revisions, drawings, pieces=(), source_snapshots=()):
    """First-change seeds proved by shared Drawing IDs or retained cross-note identity edges."""
    foreign = {uid for r in revisions if r.get('note_id') != note['id'] for uid in LINK.findall(r.get('body', ''))}
    foreign.update(d for owner, snapshot in source_snapshots if owner != note['id'] for d in snapshot.get('roots', {}))
    owners = {e['id'] for p in pieces if p.get('note_id') != note['id'] for e in p.get('elements', [])}
    proved = {uid for p in pieces if p.get('note_id') == note['id'] for uid, old in p.get('replaces', {}).items() if owners.intersection(old)}
    return [(uid, e) for r in revisions if r.get('note_id') == note['id'] and not r.get('parent') and not r.get('merges')
            for uid in LINK.findall(r.get('body', '')) if isinstance(drawings.get(uid), dict)
            for e in _legacy_elements(drawings[uid], note['id'], uid) if uid in foreign or e['id'] in proved]


def _ambiguous_legacy_copy(note, revisions, drawings, erased_by_note, pieces, source_snapshots=()):
    """A fresh 0.111 Drawing UUID has no copy pointer. Equal content only authorizes a hold."""
    if not any(owner and owner != note['id'] and erased for owner, erased in erased_by_note.items()):
        return False
    copied = {e['id'] for _, e in _copied_legacy_elements(note, revisions, drawings, pieces, source_snapshots)}
    first = {uid for r in revisions if r.get('note_id') == note['id'] and not r.get('parent') and not r.get('merges')
             for uid in LINK.findall(r.get('body', ''))}
    for uid in first:
        content = {_canonical(e) for e in _legacy_elements(drawings[uid], note['id'], uid) if e['id'] not in copied}
        for owner, erased in erased_by_note.items():
            matches = content & erased
            if not owner or owner == note['id'] or not matches:
                continue
            stored = [r for r in revisions if r.get('note_id') == owner]
            known = {r['id'] for r in stored}
            missing_parent = any(p not in known for r in stored for p in [r.get('parent'), *r.get('merges', [])] if p)
            missing_step = any(p.get('note_id') == owner and (p.get('source_record_id') or '').startswith('leaf-revision/')
                               and p['source_record_id'][len('leaf-revision/'):] not in known for p in pieces)
            if not stored or missing_parent or missing_step:
                return True
            sources = {d for r in stored for d in LINK.findall(r.get('body', ''))}
            for source in sources:
                value = drawings.get(source)
                if not isinstance(value, dict) or not {'v', 'height', 'paper', 'strokes'} <= value.keys():
                    return True
                if matches & _contents(value).keys():
                    return True
    return False


def _geometry_supported(piece):
    if 'page_geometry_raw' in piece:
        return False
    value = piece.get('page_geometry')
    # A study board's zone page or open area (the native app's lane study-board-zones): its own size, paper "zone".
    if isinstance(value, dict) and value.get('paper') in ('zone', 'zone-lined', 'zone-grid', 'zone-dotted'):
        return (type(value.get('width')) is int and 200 <= value['width'] <= 6000 and type(value.get('height')) is int
                and 100 <= value['height'] <= MAX_HEIGHT and value.get('continuationOf') is None)
    return value is None or (isinstance(value, dict)
                            and type(value.get('width')) is int and 1000 <= value['width'] <= 6000
                            and type(value.get('height')) is int and 100 <= value['height'] <= MAX_HEIGHT
                            and value.get('paper') in ('plain', 'lined', 'grid', 'dotted')
                            and (value.get('continuationOf') is None or isinstance(value['continuationOf'], str) and bool(value['continuationOf'])))


def _own_lowest(elements):
    """How far down a page's elements stand by their own coordinates: a stroke's, shape's or tape's
    points, a text box's origin. Never an outline (the native app's WritingLeaves.ownLowest)."""
    lowest = 0
    for e in elements:
        body = e.get('body', {})
        for point in body.get('points', []):
            if len(point) > 1:
                lowest = max(lowest, point[1])
        if e.get('kind') == 'text':
            lowest = max(lowest, body.get('y', 0))
    return lowest


def _read_height(stored, elements, bounds):
    """A leaf page's height as it reads (the native app's WritingLeaves.readHeight): its stored
    height, or more when what's on it reaches lower. A page that never grew past the old limit reads
    its ink's outline, at most 6000 (a stroke split at the join ends at y 6000 and is drawn half its
    width lower; such a page still reads 6000). A tall page (stored past 6000, or an element's own
    coordinate past it) reads the lowest of its elements' own coordinates, at most 24000, never the
    outline."""
    lowest = max(100, math.ceil(bounds[3])) if bounds else 100
    if lowest <= OLD_MAX_HEIGHT:
        return max(stored, lowest)
    own = _own_lowest(elements)
    if stored <= OLD_MAX_HEIGHT and own <= OLD_MAX_HEIGHT:
        return max(stored, OLD_MAX_HEIGHT)
    return max(stored, min(MAX_HEIGHT, math.ceil(own)))


def _bounds(elements):
    boxes = []
    for e in elements:
        body = e.get('body', {})
        points = body.get('points', [])
        if e.get('kind') == 'shape':
            points = [point for line in shape_outline(body) for point in line]
        if points:
            xs, ys = [p[0] for p in points], [p[1] for p in points]
            radius = (max(1, body.get('size', 0)) if e.get('kind') == 'shape' else body.get('size', 0)) / 2
            boxes.append([min(xs)-radius, min(ys)-radius, max(xs)+radius, max(ys)+radius])
        elif e.get('kind') == 'text':
            x, y = body.get('x', 0), body.get('y', 0)
            width = body.get('width', 0)
            height = max(len(text_layout(body)) * body.get('spacing', 1.25) * body['size'], body.get('height') or 0)
            pad = body.get('padding', 16)
            cx, cy, angle = x + width / 2, y + height / 2, math.radians(body.get('angle', 0))
            def turn(px, py):
                dx, dy = px-cx, py-cy
                return cx+dx*math.cos(angle)-dy*math.sin(angle), cy+dx*math.sin(angle)+dy*math.cos(angle)
            corners = [turn(px, py) for px in (x-pad, x+width+pad) for py in (y-pad, y+height+pad)]
            boxes.append([min(p[0] for p in corners), min(p[1] for p in corners), max(p[0] for p in corners), max(p[1] for p in corners)])
    return [min(x[0] for x in boxes), min(x[1] for x in boxes), max(x[2] for x in boxes), max(x[3] for x in boxes)] if boxes else None


def read(home, ref=None, book=None, removed=False, leaf=None, session=None):
    try:
        study = json.loads((Path(home) / FILE).read_text())
    except (OSError, ValueError):
        return []
    return project(study, ref=ref, book=book, removed=removed, leaf=leaf, session=session)


def project(study, ref=None, book=None, removed=False, leaf=None, session=None):
    """The common pure live/date projection; history bounds the rows before calling it."""
    books = study.get('book_study') or {}
    sermons = study.get('sermon_study') or {}
    # A study board's zones and open area (lane study-board-zones), read with book "board:<id>" or the board's id.
    boards = study.get('board_writing') or {}
    if not study.get('writing_leaves') and not books.get('leaves') and not boards.get('leaves'):
        return []
    all_pieces = study.get('writing_pieces', []) + books.get('pieces', []) + boards.get('pieces', [])
    snapshots, completed_notes, source_snapshots = _move_snapshots(all_pieces)
    proof_pages = {}
    for note_id, frozen in source_snapshots:
        for drawing, step in frozen['firstPages'].items():
            proof_pages.setdefault(note_id,{}).setdefault(step,set()).add(drawing)
    all_pieces = [p for p in all_pieces if _accepted_piece(p, snapshots, proof_pages)]
    places = {}
    for p in all_pieces:
        if p.get('note_id'):
            places.setdefault(p.get('place_id'),set()).add(p['note_id'])
        source = p.get('source_record_id') or ''
        if p.get('note_id') and source.startswith('leaf-revision/'):
            places.setdefault(source[14:],set()).add(p['note_id'])
    for note_id, frozen in source_snapshots:
        for step in frozen['revisions']:
            places.setdefault(step,set()).add(note_id)
    changes = [c for c in study.get('writing_changes', []) + books.get('piece_changes', []) + boards.get('piece_changes', []) if _accepted_change(c, snapshots, places)]
    changes = list({c['id']: c for c in changes}.values())
    undone = {c.get('undoes') for c in changes if c.get('action') == 'restore'}
    active = [c for c in changes if c.get('action') in ('remove', 'history-remove') and c['id'] not in undone]
    erased = {e for c in active if c.get('action') == 'remove' and not c.get('by_piece') for e in c.get('element_ids', [])}
    removed_ids = {e for c in active for e in c.get('element_ids', [])}
    user_erases = {e for c in active if c.get('action') == 'remove' and not c.get('by_piece') and not c.get('source_record_id') for e in c.get('element_ids', [])}
    erased_by_note = {}
    owners = {}
    for p in all_pieces:
        for e in p.get('elements', []):
            owners.setdefault(e['id'], set()).add((p.get('note_id'), p.get('place_id')))
            if e['id'] in user_erases:
                erased_by_note.setdefault(p.get('note_id'), set()).add(_canonical(e))
    notes = {n['id']: n for n in study.get('notes', []) + books.get('notes', []) + sermons.get('notes', [])}
    revisions = study.get('revisions', []) + books.get('revisions', []) + sermons.get('revisions', [])
    drawings = {}
    for d in study.get('drawings', []):
        value = _json(d.get('data'), {})
        drawings[d['id']] = None if d['id'] in drawings and drawings[d['id']] != value else value
    rows = {}
    for row in study.get('writing_leaves', []) + books.get('leaves', []) + boards.get('leaves', []):
        if row['id'] not in rows or row.get('updated_at', '') > rows[row['id']].get('updated_at', ''):
            rows[row['id']] = row
    # One row per sermon id (two devices may each have made a journal day): server/journal.py's winner.
    sessions = {s['id']: s for s in journal.resolve(sermons.get('sermons', []))}
    result = []
    for row in rows.values():
        row = dict(row)
        if row.get('session_id'):
            owner = sessions.get(row['session_id'])
            if not owner or owner.get('deleted_at'):
                continue
            # Effective position of the unplaced leaf is derived even if the two rows synced apart.
            unplaced = 'leaf/' + hashlib.sha256(row['session_id'].encode()).hexdigest()
            if journal.is_journal(row['session_id']):
                # A journal day's page is on no chapter of the Bible, whatever a row says: it has no main
                # passage to place it, and a stray one (or a stored anchor) never puts it on a verse.
                row.update(book='', chapter=0, after_verse=0)
            elif row['id'] == unplaced:
                book_name = owner.get('passage_book', '')
                row.update(book=book_name, chapter=owner.get('passage_chapter', 0), after_verse=owner.get('passage_verse') or (1 if book_name else 0))
        resource = row.get('resource', 'NASB95')
        if session is not None and row.get('session_id') != session:
            continue
        if session is None and ((book is None and resource != 'NASB95') or (book is not None and book not in (resource, resource.partition(':')[2]))):
            continue
        if leaf and not row['id'].startswith(leaf):
            continue
        if bool(row.get('removed_at')) != removed:
            continue
        note = notes.get(row.get('note_id'))
        if row.get('note_id') and (not note or note.get('deleted_at')):
            continue
        if ref and not passage_contains(ref, dict(row, start=row['after_verse'], end=row['after_verse'])):
            continue
        # Completion is monotonic and archived in an empty immutable piece, just as in Swift.
        completed = bool(note and note['id'] in completed_notes)
        snapshot = snapshots.get(note['id'], {}) if note else {}
        if completed:
            # Never replay a completed note, even when a later graph is incomplete or tied.
            roots = snapshot.get('roots', {})
            head = snapshot.get('head')
            moved = [(page, next((d for d, root in roots.items() if root == page), page))
                     for page in snapshot.get('pages', {}).get(head, [])]
            retained = {}
            history = moved, roots, retained
        else:
            history = _history(note, revisions, drawings) if note else ([], {}, {})
            if history is None:
                result.append(dict(row, held=True, pages=[]))
                continue
        if not completed and note and _ambiguous_legacy_copy(note, revisions, drawings, erased_by_note, all_pieces, source_snapshots):
            result.append(dict(row, held=True, pages=[]))
            continue
        moved, roots, retained = history
        space_pieces = [p for p in all_pieces if p.get('place_id') == row['id'] and p.get('place_kind') == 'leaf'
                        and p.get('space') == 'drawing-1000' and p.get('page_id') and (not p.get('session_id') or p.get('session_id') == row.get('session_id'))]
        page_pieces = [p for p in space_pieces if not p.get('session_id') or not p.get('note_id')
                       or p.get('note_id') in notes and not notes[p['note_id']].get('deleted_at')]
        blocked_pages = {p['page_id'] for p in space_pieces if not _geometry_supported(p)}
        pieces = sorted({p['id']: p for p in page_pieces if p['page_id'] not in blocked_pages}.values(),
                        key=lambda p: (time_key(p.get('created_at', '')), p['id']))
        def erased_elsewhere(note_id):
            return set().union(*(values for uid, values in erased_by_note.items() if uid != note_id)) if erased_by_note else set()
        global_erased = erased_elsewhere(row.get('note_id'))
        contributors = {p['note_id'] for p in all_pieces if p.get('place_id') == row['id'] and p.get('note_id')}
        if note:
            contributors.add(note['id'])
        seeds, late_edges = [], {}
        for note_id in contributors:
            source, frozen = notes.get(note_id), snapshots.get(note_id)
            if source and not frozen:
                seeds += [(note_id, root, e) for root,e in _copied_legacy_elements(source, revisions, drawings, all_pieces, source_snapshots)]
            seeds += [(note_id,None,e) for p in all_pieces if p.get('note_id') == note_id and p.get('place_id') == row['id']
                      and p.get('source_record_id') == 'leaf-copy-seed/' + note_id for e in p.get('elements', [])]
            if frozen:
                late, edges = _late_copy_ancestry(note_id, frozen, snapshots, source_snapshots, revisions, all_pieces)
                seeds += [(note_id,root,e) for root,e in late]
                late_edges.update(edges)
        copied_ids = {e['id'] for _,_,e in seeds}
        copied_bodies = {(root,_canonical(e)) for _,root,e in seeds}
        # A leaf-only copy carries the actual foreign IDs, including source replacements.
        copied_ids.update(e['id'] for p in pieces for e in p.get('elements', [])
                          if any(any(note_id != p.get('note_id') and
                                     (place_id is None or p.get('place_id') is None or place_id != p.get('place_id'))
                                     for note_id, place_id in owners.get(old, ()))
                                 for old in p.get('replaces', {}).get(e['id'], [])))
        covered = Counter()
        counted = set()
        for p in pieces:
            for e in p.get('elements', []):
                if e['id'] not in counted:
                    covered[(p['page_id'], _canonical(e))] += 1
                    counted.add(e['id'])
        if not completed and any(covered[(root, body)] < count for drawing, root in roots.items()
               for body, count in _contents(drawings[drawing]).items()
               if body not in global_erased or (root, body) not in copied_bodies):
            result.append(dict(row, held=True, pages=[]))
            continue
        replaced = {uid: set(old) for uid, old in late_edges.items()}
        for p in pieces:
            for uid, old in p.get('replaces', {}).items():
                replaced.setdefault(uid, set()).update(old)
        excluded = {e['id'] for p in pieces for e in p.get('elements', [])
                    if e['id'] in copied_ids and _canonical(e) in erased_elsewhere(p.get('note_id'))}
        excluded.update(e['id'] for note_id,_,e in seeds if _canonical(e) in erased_elsewhere(note_id))
        local_ids = {e['id'] for p in pieces for e in p.get('elements', [])} | {e['id'] for _,_,e in seeds}
        if note and not completed:
            local_ids.update(e['id'] for drawing,root in roots.items() for e in _legacy_elements(drawings[drawing],note['id'],root))
        def hidden(uid, seen=frozenset()):
            return uid in excluded or (uid not in seen and any(old in (erased if old in local_ids else user_erases) or hidden(old, seen | {uid}) for old in replaced.get(uid, [])))
        pages, first = {}, {}
        seen = set()
        for p in pieces:
            page = p['page_id']; pages.setdefault(page, []); first.setdefault(page, p.get('created_at', ''))
            for e in p.get('elements', []):
                if e['id'] in seen:
                    continue
                seen.add(e['id'])
                if e['id'] in removed_ids or hidden(e['id']):
                    continue
                pages[page].append(e)
        originals = dict(moved)
        ordered = list(originals) + sorted((p for p in pages if p not in originals and (p not in set(roots.values()) or pages[p])), key=lambda p: (time_key(first[p]), p))
        frozen_geometry = dict(snapshot.get('geometries', {}).get(snapshot.get('head'), {}))
        if row.get('session_id'):
            entries = {e['note_id']: e for e in sermons.get('entries', []) if e.get('sermon_id') == row['session_id'] and not e.get('removed_at')}
            sources = sorted((n for n in notes.values() if n['id'] in contributors and n.get('resource') == 'session:' + row['session_id'] and not n.get('deleted_at')),
                             key=lambda n: (entries.get(n['id'], {}).get('position', 0), time_key(n.get('created_at', '')), n['id']))
            legacy_order, moved_roots = [], set()
            for source in sources:
                frozen = snapshots.get(source['id'])
                if not frozen:
                    continue
                def page(root): return _stored_page(source['id'],root,True)
                moved_roots.update(page(root) for root in frozen['roots'].values())
                for root in frozen['pages'].get(frozen.get('head'), []):
                    legacy_order.append(page(root))
                    originals[page(root)] = None
                frozen_geometry.update({page(root):geometry for root,geometry in frozen['geometries'].get(frozen.get('head'), {}).items()})
            ordered = legacy_order + [p for p in ordered if p not in legacy_order and (p not in moved_roots or pages.get(p))]
        geometries = {p['page_id']: p['page_geometry'] for p in sorted(space_pieces,key=lambda p:(time_key(p.get('created_at','')),p['id'])) if isinstance(p.get('page_geometry'), dict)}
        parents = {page: g['continuationOf'] for page, g in geometries.items() if g.get('continuationOf')}
        ordered += sorted({parent for parent in parents.values() if parent not in ordered and parent not in blocked_pages
                           and (parent in pages or parent in originals or parent in retained)})
        ordered = [page for page in ordered if page not in blocked_pages]
        children = {}
        for page in ordered:
            if parents.get(page) in ordered:
                children.setdefault(parents[page], []).append(page)
        visited, placed = set(), []
        def place(page):
            if page in visited:
                return
            visited.add(page); placed.append(page)
            for child in children.get(page, []):
                place(child)
        for page in ordered:
            if page not in parents:
                place(page)
        shown = []
        for page in placed:
            if page in blocked_pages:
                continue
            elements = pages.get(page, []); bounds = _bounds(elements)
            original = (drawings.get(originals.get(page, retained.get(page, page))) or {}) if not snapshot else {}
            geometry = geometries.get(page, {})
            original = dict(original, **frozen_geometry.get(page, {}))
            original = dict(original, **geometry)
            if original.get('paper') in ('zone', 'zone-lined', 'zone-grid', 'zone-dotted'):
                # A zone's page is the zone's own size whatever its ink reaches (WritingLeaves.drawing in Swift).
                shown.append(dict(id=page, width=original['width'], height=original['height'], paper=original['paper'], elements=elements, bounds=bounds))
                continue
            shown.append(dict(id=page, width=max(1000, original.get('width', 1000), bounds[2] if bounds else 0),
                              height=_read_height(original.get('height', 100), elements, bounds), paper=original.get('paper', 'plain'), elements=elements, bounds=bounds))
            if geometry.get('continuationOf'):
                shown[-1]['continuation_of'] = geometry['continuationOf']
        older = False
        for note_id in sorted(contributors):
            snapshot = snapshots.get(note_id)
            if not snapshot or notes.get(note_id, {}).get('deleted_at'):
                continue
            roots = snapshot['roots']
            note = notes.get(note_id) or {'id':note_id}
            own = [r for r in revisions if r.get('note_id') == note['id']]
            parents = {p for r in own for p in [r.get('parent'), *r.get('merges', [])] if p}
            heads = sorted((r for r in own if r['id'] not in parents), key=lambda r: (r.get('created_at', ''), r['id']), reverse=True)
            refs = list(dict.fromkeys(uid for r in heads for uid in LINK.findall(r.get('body', ''))))
            def fingerprint(r):
                return hashlib.sha256(chr(1).join([r.get('body', ''), *sorted(p for p in [r.get('parent'), *r.get('merges', [])] if p)]).encode()).hexdigest()
            frozen = snapshot['revisions']
            changed = any((fingerprint(r) != frozen[r['id']]) if r['id'] in frozen else not r.get('leaf_version', 0) for r in own) or any(d not in roots for d in refs)
            arrived = set()
            for piece in page_pieces:
                source = piece.get('source_record_id') or ''
                elements = piece.get('elements', [])
                if not _geometry_supported(piece) or piece.get('note_id') != note['id'] or not source.startswith('leaf-revision/') or any(_bounds([e]) is None for e in elements):
                    continue
                root = _piece_root(piece,snapshot)
                if root is None:
                    continue
                identity = hashlib.sha256(chr(1).join(['leaf-piece', note['id'], source[len('leaf-revision/'):], root, *sorted(e['id'] for e in elements)]).encode()).hexdigest()
                if piece['id'] == identity:
                    arrived.add(identity)
            complete = set(snapshot['requiredPieces']) <= arrived
            older = older or changed
            raw = refs if changed or not complete else []
            for uid in raw:
                drawing = drawings.get(uid)
                if not isinstance(drawing, dict):
                    shown.append(dict(id=uid, legacy=True, unavailable=True, width=1000, height=100, paper='plain', elements=[], bounds=None))
                    continue
                elements = list(_legacy_elements(drawing, note['id'], uid))
                bounds = _bounds(elements)
                shown.append(dict(id=uid, legacy=True, width=max(1000,drawing.get('width',1000),math.ceil(bounds[2]) if bounds else 0),
                                  height=max(drawing.get('height',100),math.ceil(bounds[3]) if bounds else 100),
                                  paper=drawing.get('paper','plain'),elements=elements,bounds=bounds))
        flags = []
        for flag in (study.get('question_study') or {}).get('questions', []):
            if flag.get('leaf_id') != row['id'] or flag.get('removed_at'):
                continue
            ids = set(_json(flag.get('element_ids_json'), []))
            growing = True
            while growing:
                growing = False
                for new, old in replaced.items():
                    if new not in ids and ids.intersection(old):
                        ids.add(new); growing = True
            page_elements = next((p['elements'] for p in shown if p['id'] == flag.get('page_id')), [])
            flags.append(dict(flag, resolved_bounds=_bounds([e for e in page_elements if e['id'] in ids])))
        result.append(dict(row, held=False, older_device=older, pages=shown, flags=flags))
    return sorted(result, key=lambda r: (r.get('book', ''), r.get('chapter', 0), r['after_verse'], r.get('order', 0), r['id']))
