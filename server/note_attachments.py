"""Read explicit native note places without copying a note or changing its original anchor."""
import json
from datetime import datetime, timezone
from pathlib import Path

FILE = 'note_attachments.json'


def load(home):
    path = Path(home) / FILE
    if not path.exists():
        return []
    data = json.loads(path.read_text())
    if not isinstance(data, list):
        raise ValueError('The note attachments archive is not a record list')
    return data



def identity(row):
    """The parent and complete source anchor, matching NoteAttachments.Place in Swift."""
    from server.anchors import tail_identity
    return tail_identity(row) + legacy_identity(row)


def legacy_identity(row):
    """0.111's Place, reserved across removals until that client can be upgraded."""
    return tuple(row.get(key, default) for key, default in (
        ('note_id', ''), ('resource', 'NASB95'), ('book', ''), ('chapter', 0), ('start', 0), ('end', 0),
        ('source_hash', ''), ('quote', ''), ('start_offset', 0), ('end_offset', 0),
        ('context_before', ''), ('context_after', '')))


def instant(value):
    date = datetime.fromisoformat(value.replace('Z', '+00:00'))
    return (date if date.tzinfo else date.replace(tzinfo=timezone.utc)).timestamp()


def resolved(rows):
    """One reserved tail per legacy place, with the whole group's ordered removal state."""
    def order(row):
        version = row.get('state_version', 0)
        if isinstance(version, bool) or not isinstance(version, int) or version < 0:
            raise ValueError('The note attachment state version cannot be read')
        removed = bool(row.get('deleted_at'))
        return (max(version, int(removed)),
                instant(row.get('state_changed_at') or row.get('deleted_at') or row['created_at']),
                removed, row.get('state_change_id') or row['id'], row['id'])
    places = {}
    for row in rows:
        places.setdefault(legacy_identity(row), []).append(row)
    found = []
    for group in places.values():
        current = max(group, key=order)
        if len({identity(row) for row in group}) > 1:
            reserved = min(group, key=lambda row: (instant(row['created_at']), row['id']))
            current = dict(reserved, deleted_at=current.get('deleted_at'), state_version=current.get('state_version', 0),
                           state_changed_at=current.get('state_changed_at'), state_change_id=current.get('state_change_id', ''))
        found.append(current)
    return sorted(found, key=lambda row: (instant(row['created_at']), row['id']))

def add_to(payload, home):
    """One indexed pass; a deleted note stays hidden even if its places are still live."""
    by_note = {}
    for row in resolved(load(home)):
        if not row.get('deleted_at'):
            by_note.setdefault(row['note_id'], []).append(row)
    for note in payload['notes']:
        note['note_attachments'] = by_note.get(note['id'], []) if not note.get('deleted_at') else []
    return payload


def read(payload, home, *, note=None, passage=None, removed=False):
    """Saved attachment IDs, their places, and the current words of their one parent note."""
    from server.references import passage_contains
    notes = {n['id']: n for n in payload['notes']}
    if note and note not in notes:
        matches = [uid for uid in notes if len(note) >= 6 and uid.startswith(note)]
        if len(matches) != 1:
            raise ValueError('Give one note ID or its unique 6+ character prefix')
        note = matches[0]
    found = []
    for row in resolved(load(home)):
        parent = notes.get(row['note_id'])
        if not parent or parent.get('deleted_at') or (bool(row.get('deleted_at')) != removed):
            continue
        if note and row['note_id'] != note:
            continue
        if passage and not (row.get('resource') == 'NASB95' and passage_contains(passage, row)):
            continue
        found.append(dict(row, body=parent.get('body', ''), title=parent.get('title', ''),
                          origin=parent.get('place') or f"{parent['book']} {parent['chapter']}:{parent['start']}"))
    return {'attachments': found}
