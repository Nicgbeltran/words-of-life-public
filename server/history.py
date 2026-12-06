"""Read-only date projections over the native archive's kept rows (lane N7)."""
import json
import math
from datetime import datetime, timedelta, timezone
from pathlib import Path
from server import anchors, highlight_meanings as meanings, note_attachments, leaves, journal

FILE = 'history.json'
KEYS = ('notes', 'revisions', 'highlights', 'removed_highlights', 'mark_versions', 'meaning_versions',
        'writing_pieces', 'writing_changes', 'page_writing', 'scripture_ink', 'passage_links',
        'reading_log', 'note_attachments', 'sermon_study', 'retained_study_context', 'book_study', 'writing_leaves', 'drawings', 'question_study')


def read(home):
    try:
        value = json.loads((Path(home) / FILE).read_text())
    except FileNotFoundError:
        raise ValueError('History needs the native archive; this data copy has no kept history rows')
    if not isinstance(value, dict):
        raise ValueError('The history snapshot cannot be read')
    return {k: v for k, v in value.items() if v is not None}


def instant(value):
    # Retained lifecycle stamps keep the full clock value; archive row dates remain ISO.
    try:
        seconds = float(value)
        if math.isfinite(seconds):
            return seconds
    except (ValueError, TypeError):
        pass
    return meanings.instant(value)


def cutoff(day):
    """Exclusive next local midnight; each boundary gets that date's actual UTC offset."""
    parsed = datetime.strptime(day, '%Y-%m-%d')
    return (parsed + timedelta(days=1)).astimezone().timestamp()


def unique(rows):
    return meanings.unique(rows)


def at_or_before(row, end):
    return instant(row.get('created_at')) < end


def place_state(data, place, end=float('inf'), through=None):
    def included(row):
        date = instant(row.get('created_at'))
        return date < end or through is not None and date == end and row['id'] <= through
    if any(r.get('place_id') == place and r.get('place_kind') == 'leaf' for r in data.get('writing_pieces', []) + (data.get('book_study') or {}).get('pieces', [])):
        dated = leaf_data(data, end, through=through)
        rows = leaves.project(dated)
        rows += [row for resource in {r.get('resource') for r in (dated.get('book_study') or {}).get('leaves', [])} if resource
                 for row in leaves.project(dated, book=resource)]
        return [e for row in rows if row['id'] == place and not row['held'] for page in row['pages'] for e in page['elements']]
    pieces = unique([r for r in data.get('writing_pieces', []) if r.get('place_id') == place and included(r)
                     and r.get('place_kind') in ('words', 'margin', 'room')
                     and r.get('space') in ('word-em', 'page-ref18') and (not r.get('page_id') or r.get('place_kind') == 'words' and r.get('session_id'))])
    changes = unique([r for r in data.get('writing_changes', []) if r.get('place_id') == place and included(r)])
    restored = {r.get('undoes') for r in changes if r.get('action') == 'restore'}
    removed, erased = set(), set()
    for row in changes:
        if row.get('action') in ('remove', 'history-remove') and row['id'] not in restored:
            removed.update(row.get('element_ids', []))
            if row.get('action') == 'remove' and not row.get('by_piece'):
                erased.update(row.get('element_ids', []))
    parents = {}
    for piece in pieces:
        for new, old in piece.get('replaces', {}).items():
            parents.setdefault(new, []).extend(old)
    memo = {}
    def hidden(uid, seen=frozenset()):
        if uid in memo:
            return memo[uid]
        if uid in seen:
            return False
        result = any(old in erased or hidden(old, seen | {uid}) for old in parents.get(uid, []))
        memo[uid] = result
        return result
    result, seen = [], set()
    for piece in meanings.ordered(pieces):
        for element in piece.get('elements', []):
            uid = element['id']
            if uid not in seen and uid not in removed and not hidden(uid):
                result.append(element)
            seen.add(uid)
    return result


def leaf_data(data, end, through=None, fields=None):
    """Bound all erase sources and legacy parents together, before N3's shared leaf rule."""
    def included(row):
        date = instant(row.get('created_at'))
        return date < end or through is not None and date == end and row['id'] <= through
    fields = fields if fields is not None else FieldIndex(data, end)
    dated = dict(data)
    # N7 has no retained flag-label/region versions; never present their current values as earlier evidence.
    dated['question_study'] = dict(version=1, questions=[])
    def identity_included(row):
        date = instant(row.get('created_at'))
        return date < end or through is not None and date == end
    books = dict(data.get('book_study') or {}); dated['book_study'] = books
    for section, source, pk, ck, lk in [(dated, data, 'writing_pieces', 'writing_changes', 'writing_leaves'),
                                      (books, data.get('book_study') or {}, 'pieces', 'piece_changes', 'leaves')]:
        section[pk] = [r for r in source.get(pk, []) if included(r)]
        section[ck] = [r for r in source.get(ck, []) if included(r)]
        section['revisions'] = [r for r in source.get('revisions', []) if identity_included(r)]
        section['notes'] = []
        for note in source.get('notes', []):
            own = [dict(r, base=r.get('parent')) for r in section['revisions'] if r.get('note_id') == note['id']]
            if instant(note.get('created_at')) >= end and not own:
                continue
            state = fields.state(note['id'])
            gone = (state or {}).get('removed') == 'true' if state is not None else bool(note.get('deleted_at')) and instant(note['deleted_at']) < end
            heads = meanings.heads(own)
            section['notes'].append(dict(note, revision=heads[0]['id'] if heads else None, deleted_at=note.get('deleted_at') or 'removed' if gone else None))
        section[lk] = []
        for leaf in source.get(lk, []):
            if not identity_included(leaf):
                continue
            state = fields.state(leaf['id'])
            removed = (state or {}).get('removed') == 'true' if state is not None else bool(leaf.get('removed_at')) and instant(leaf['removed_at']) < end
            row = dict(leaf, removed_at='removed' if removed else None)
            if state is not None:
                row.update(title=state.get('title',''), min_height=float(state.get('height') or 0), order=float(state.get('order') or 0))
                if state.get('anchor'):
                    row.update(json.loads(state['anchor']))
                    row['after_verse'] = row['end']
            else:
                row.update(title='', min_height=0, order=0, settings_unavailable=True)
            section[lk].append(row)
    return dated


def place_moments(data, place):
    rows = [dict(id=p['id'], created_at=p['created_at'], device=p.get('device', ''), kind='writing')
            for p in data.get('writing_pieces', []) if p.get('place_id') == place]
    rows += [dict(id=p['id'], created_at=p['created_at'], device=p.get('device', ''), kind=p['action'])
             for p in data.get('writing_changes', []) if p.get('place_id') == place]
    return list(reversed(meanings.ordered(rows)))


def flag(value):
    return value is True or value == 'true'


def note_order(values, observed=None):
    """NoteRows' complete ordered state, using only this dated snapshot's metadata."""
    removed = flag(values['removed']) if 'removed' in values else bool(values.get('deleted_at'))
    stamped = values.get('state_deleted')
    return (max(int(values.get('state_version') or 0), int(removed)),
            instant(values.get('state_changed_at') or values.get('deleted_at') or values.get('created_at') or observed),
            values.get('state_change_id') or '',
            stamped not in (None, '') and flag(stamped) != removed, removed,
            instant(values['deleted_at']) if values.get('deleted_at') else float('-inf'),
            instant(values.get('created_at') or observed), values.get('title') or '',
            values.get('notebook_id') or '', values.get('highlight_id') or '')


ANCHOR_KEYS = ('resource', 'book', 'chapter', 'start', 'end', 'source_hash', 'quote', 'start_offset', 'end_offset',
               'context_before', 'context_after', *anchors.TAIL_KEYS)
ANCHOR_ALIASES = dict(sourceHash='source_hash', startOffset='start_offset', endOffset='end_offset', contextBefore='context_before',
                      contextAfter='context_after', endChapter='end_chapter', endVerse='end_verse', endVerseOffset='end_verse_offset',
                      tailQuote='tail_quote', tailContextAfter='tail_context_after', tailSourceHashes='tail_source_hashes')


def anchor_value(row):
    row = {ANCHOR_ALIASES.get(k, k): v for k, v in row.items()}
    return {k: row[k] for k in ANCHOR_KEYS if k in row}


def original_evidence(values, observed):
    try:
        text = values.get('original_anchor')
        if not text:
            return None
        anchor = anchor_value(json.loads(text))
        if not all(k in anchor for k in ('book', 'chapter', 'start', 'end')):
            return None
        anchors.check_tail(anchor)
        return dict(anchor=anchor, created_at=values.get('created_at') or observed)
    except (ValueError, TypeError, KeyError, AttributeError):
        return None


def resolved_field(rows, states, item):
    try:
        parents = {p for v in states.values() for p in [v.get('predecessor'), *(v.get('predecessors') or [])] if p}
        heads = [r for r in rows if r['id'] not in parents]
        if not heads:
            return None
        if any(states[r['id']].get('family') == 'note' for r in heads):
            head = max(heads, key=lambda r: (*note_order(states[r['id']]['values'], r.get('created_at')), r['id']))
        elif any(states[r['id']].get('family') == 'attachment' for r in heads):
            head = max(heads, key=lambda r: (*attachment_order(states[r['id']]['values'], dict(id=item), r.get('created_at')),
                                            instant(r.get('created_at')), r['id']))
        else:
            head = meanings.ordered(heads)[-1]
        return head, states[head['id']]['values']
    except (ValueError, TypeError, KeyError, IndexError, AttributeError):
        return None


class FieldIndex:
    """One cutoff's item buckets and resolved states, shared by every projection consumer."""
    def __init__(self, data, end):
        groups, states, invalid, seen = {}, {}, set(), set()
        self.note_births = {}
        self.note_originals, self.originals = {}, {}
        for row in (data.get('retained_study_context') or {}).get('events', []):
            if row.get('kind') != 'history-field' or row['id'] in seen:
                continue
            seen.add(row['id'])
            item = row.get('item_id')
            try:
                state = json.loads(row['detail'])
                if state.get('family') == 'note':
                    # Immutable creation evidence may be observed later; mutable lifecycle
                    # candidates below remain strictly bounded by this projection's cutoff.
                    for value in (state['values'].get('created_at'), row.get('created_at')):
                        if value not in (None, ''):
                            self.note_births[item] = min(self.note_births.get(item, float('inf')), instant(value))
                    # Anchor evidence belongs to its physical copy's creation, not to the
                    # earliest revision of this uid. Mutable fields still use observation time.
                    original = original_evidence(state['values'], row.get('created_at'))
                    if original:
                        self.note_originals.setdefault(item, []).append(original)
                        self.originals[row['id']] = original
                if at_or_before(row, end) and (state.get('family') != 'note' or instant(state['values'].get('created_at') or row.get('created_at')) < end):
                    groups.setdefault(item, []).append(row)
                    states.setdefault(item, {})[row['id']] = state
            except (ValueError, TypeError, KeyError, AttributeError):
                if at_or_before(row, end):
                    invalid.add(item)
        self.events = {item: resolved_field(rows, states[item], item) if item not in invalid else None for item, rows in groups.items()}

    def event(self, item):
        return self.events.get(item)

    def state(self, item):
        event = self.event(item)
        return event[1] if event else None


def field_event(data, item, end):
    return FieldIndex(data, end).event(item)


def field_state(data, item, end):
    event = field_event(data, item, end)
    return event[1] if event else None


def attachment_order(values, row, observed=None):
    removed = flag(values['removed']) if 'removed' in values else bool(values.get('deleted_at'))
    return (max(int(values.get('state_version') or 0), int(removed)),
            instant(values.get('state_changed_at') or values.get('deleted_at') or values.get('created_at') or observed),
            removed, values.get('state_change_id') or row['id'], row['id'])


def attachment_states(data, end, fields=None):
    """Date each raw sibling, then resolve its whole legacy place and reserved full anchor."""
    fields = fields if fields is not None else FieldIndex(data, end)
    rows = []
    for row in data.get('note_attachments', []):
        if not at_or_before(row, end):
            continue
        projected = dict(row)
        event = fields.event(row['id'])
        if event:
            observation, values = event
            removed = flag(values.get('removed'))
            projected.update(deleted_at=(values.get('deleted_at') or observation['created_at']) if removed else None,
                             state_version=int(values.get('state_version') or 0),
                             state_changed_at=values.get('state_changed_at') or (observation['created_at'] if 'state_version' not in values else None),
                             state_change_id=values.get('state_change_id') or '')
        else:
            if row.get('state_changed_at') and instant(row['state_changed_at']) >= end:
                projected.update(state_version=0, state_changed_at=None, state_change_id='')
            if row.get('deleted_at') and instant(row['deleted_at']) >= end:
                projected['deleted_at'] = None
        rows.append(projected)
    groups = {}
    for row in rows:
        groups.setdefault(note_attachments.legacy_identity(row), []).append(row)
    resolved = []
    for group in groups.values():
        current = max(group, key=lambda r: attachment_order(r, r))
        if len({note_attachments.identity(r) for r in group}) > 1:
            reserved = min(group, key=lambda r: (instant(r['created_at']), r['id']))
            current = dict(reserved, **{key: current.get(key) for key in ('deleted_at', 'state_version', 'state_changed_at', 'state_change_id')})
        resolved.append(current)
    return sorted(resolved, key=lambda r: (instant(r['created_at']), r['id']))


def note_rows(data):
    rows = data.get('notes', []) + (data.get('book_study') or {}).get('notes', [])
    groups = {}
    for row in rows:
        groups.setdefault(row['id'], []).append(row)
    return [max(group, key=note_order) for group in groups.values()]


def note_revisions(data):
    return unique(data.get('revisions', []) + (data.get('book_study') or {}).get('revisions', []))


def note_births(data, fields):
    """Logical existence evidence; never changes the winner's current-state ordering key."""
    births = dict(fields.note_births)
    evidence = [(r['id'], r.get('created_at')) for r in data.get('notes', []) + (data.get('book_study') or {}).get('notes', [])]
    evidence += [(r.get('note_id'), r.get('created_at')) for r in note_revisions(data) + data.get('note_attachments', [])]
    for uid, value in evidence:
        if uid and value not in (None, ''):
            births[uid] = min(births.get(uid, float('inf')), instant(value))
    return births


def note_originals(data, fields):
    groups = {uid: list(rows) for uid, rows in fields.note_originals.items()}
    for row in data.get('notes', []) + (data.get('book_study') or {}).get('notes', []):
        groups.setdefault(row['id'], []).append(dict(anchor=anchor_value(row), created_at=row.get('created_at'), deleted_at=row.get('deleted_at'), state=row))
    return groups


def original_order(original, end):
    state = dict(original.get('state') or original)
    if state.get('deleted_at') and instant(state['deleted_at']) >= end:
        prior = state.get('state_changed_at') if flag(state.get('state_deleted')) else None
        state['deleted_at'] = prior if prior and instant(prior) < end else None
        state['removed'] = 'true' if state['deleted_at'] else 'false'
    order = note_order(state)
    # Mutable names and filing cannot decide which original place existed earlier.
    return (*order[:-3], '', '', '')


def original_anchor(uid, candidates, fields, end):
    candidates = [r for r in candidates if at_or_before(r, end)]
    event = fields.event(uid)
    if event:
        own = fields.originals.get(event[0]['id'])
        if own and at_or_before(own, end):
            return own['anchor']
        created = event[1].get('created_at')
        matching = [r['anchor'] for r in candidates if created and instant(r.get('created_at')) == instant(created)]
        if matching and all(a == matching[0] for a in matching):
            return matching[0]
    if not candidates:
        return None
    dated = [r for r in candidates if original_order(r, end)[1] < end]
    if dated:
        winner = max(original_order(r, end) for r in dated)
        matching = [r['anchor'] for r in dated if original_order(r, end) == winner]
    else:
        latest = max(instant(r.get('created_at')) for r in candidates)
        matching = [r['anchor'] for r in candidates if instant(r.get('created_at')) == latest]
    return matching[0] if all(a == matching[0] for a in matching) else None


def same_page(row, reference):
    return row.get('resource', 'NASB95') == reference.get('resource', 'NASB95') and row.get('book') == reference['book'] and row.get('chapter') == reference['chapter']


def overlaps(row, reference):
    start = reference.get('verse', reference.get('start', 1)) or 1
    end = reference.get('end_verse', reference.get('end', start if reference.get('verse') else float('inf'))) or float('inf')
    first, number = row.get('chapter', 0), reference['chapter']
    last = row.get('end_chapter', row.get('endChapter')) or first
    if row.get('resource', 'NASB95') != reference.get('resource', 'NASB95') or row.get('book') != reference['book'] or not first <= number <= last:
        return False
    lower = row.get('start', 1) if number == first else 1
    upper = row.get('end', row.get('start', 1)) if number == first else (row.get('end_verse', row.get('endVerse')) or 0) if number == last else float('inf')
    return lower <= end and upper >= start


def page_state(data, end, reference=None):
    unavailable, marks, notes, writing, links = [], [], [], [], []
    fields = FieldIndex(data, end)
    births = note_births(data, fields)
    originals = note_originals(data, fields)
    graph = [r for r in data.get('mark_versions', []) if at_or_before(r, end)]
    identities = sorted({r['mark_id'] for r in graph})
    for identity in identities:
        own = [r for r in graph if r['mark_id'] == identity]
        heads = meanings.heads(own)
        head = heads[0]
        by_id = {r['id']: r for r in own}
        explicit_restore = by_id.get(head.get('base'), {}).get('removed', False)
        removed = head.get('removed', False) or any(r.get('removed') for r in heads) and not explicit_restore
        if removed:
            continue
        snapshot = json.loads(head['snapshot'])
        anchor = snapshot.get('anchor', {})
        if reference and not overlaps(anchor, reference):
            continue
        known, meaning, assigned = meanings._meaning_state(head, graph)
        versions = meanings.ordered([r for r in data.get('meaning_versions', []) if r.get('meaning_id') == meaning and at_or_before(r, end)])
        named = [r for r in versions if instant(r.get('created_at')) <= instant(assigned)]
        name = (named[-1] if named else versions[0])['name'] if versions else None
        marks.append(dict(id=identity, version=head['id'], snapshot=snapshot, meaning=meaning if known else None, meaning_name=name))
    versioned = {r['mark_id'] for r in data.get('mark_versions', [])}
    for row in data.get('highlights', []):
        if row['id'] not in versioned and at_or_before(row, end) and (not reference or overlaps(row, reference)):
            if instant(row.get('updated_at')) < end:
                marks.append(dict(id=row['id'], snapshot=row, meaning_name=None))
            else:
                unavailable.append('Earlier unversioned highlight unavailable')
    # Resolve duplicate logical places before filtering removals, so a late initial copy
    # cannot revive an attachment. Retained state supplies the lifecycle at this cutoff.
    attached = set()
    for attachment in attachment_states(data, end, fields):
        if reference and not overlaps(attachment, reference):
            continue
        if not attachment.get('deleted_at'):
            attached.add(attachment['note_id'])
    revisions = {}
    for row in note_revisions(data):
        if at_or_before(row, end):
            revisions.setdefault(row.get('note_id'), []).append(dict(row, base=row.get('parent')))
    for note in note_rows(data):
        candidates = originals.get(note['id'], [])
        original = original_anchor(note['id'], candidates, fields, end)
        if births.get(note['id'], instant(note.get('created_at'))) >= end or reference and not (original and overlaps(original, reference) or note['id'] in attached):
            continue
        state = fields.state(note['id'])
        if state is not None and 'state_version' not in state:
            unavailable.append('Earlier ordered note lifecycle unavailable')
        legacy = [r for r in candidates if at_or_before(r, end) and original_order(r, end)[1] < end]
        legacy_removed = bool(legacy) and original_order(max(legacy, key=lambda r: original_order(r, end)), end)[4]
        if state and flag(state.get('removed')) or state is None and legacy_removed:
            continue
        own = revisions.get(note['id'], [])
        if own:
            head = meanings.heads(own)[0]
            notes.append(dict(id=note['id'], revision=head['id'], body=head['body'], anchor=original,
                              title=state.get('title') if state else None, notebook_id=(state.get('notebook_id') or None) if state else None,
                              highlight_id=(state.get('highlight_id') or None) if state else None))
            if original is None:
                unavailable.append('Earlier original note place unavailable')
            if state is None:
                unavailable.append('Earlier note title and lifecycle unavailable')
    for place in (data.get('page_writing') or {}).get('writing', []):
        if not at_or_before(place, end) or reference and not overlaps(place, reference):
            continue
        state = fields.state(place['id'])
        if state and state.get('removed') == 'true' or state is None and place.get('removed_at') and instant(place['removed_at']) < end:
            continue
        if state is None:
            unavailable.append('Earlier typed text and place settings unavailable')
        writing.append(dict(id=place['id'], settings=state, elements=place_state(data, place['id'], end)))
    for ink in (data.get('scripture_ink') or {}).get('inks', []):
        if at_or_before(ink, end) and (not reference or overlaps(ink, reference)):
            state = fields.state(ink['id'])
            if state and state.get('removed') == 'true' or state is None and ink.get('removed_at') and instant(ink['removed_at']) < end:
                continue
            if state is None:
                unavailable.append('Earlier ink lifecycle unavailable')
            writing.append(dict(id=ink['id'], kind='ink', settings=state, elements=place_state(data, ink['id'], end)))
    for link in data.get('passage_links', []):
        if not at_or_before(link, end):
            continue
        touching = any(same_page(dict(resource=link.get('resource', 'NASB95'), book=link.get(side + '_book'), chapter=link.get(side + '_chapter')), reference)
                       for side in ('from', 'to')) if reference else True
        if not touching:
            continue
        state = fields.state(link['id'])
        if state is None:
            unavailable.append('Earlier link state unavailable')
        elif state.get('removed') != 'true':
            links.append(dict(id=link['id'], note=state.get('note', ''), **{k: v for k, v in link.items() if k.startswith(('from_', 'to_'))}))
    leaf_rows = leaves.project(leaf_data(data, end, fields=fields))
    if reference:
        leaf_rows = [r for r in leaf_rows if overlaps(dict(r, start=r['after_verse'], end=r['after_verse']), reference)]
    if any(r.get('held') for r in leaf_rows):
        unavailable.append('This note is still on its legacy picture; leaf history waits until its writing moves')
    if any(r.get('settings_unavailable') for r in leaf_rows):
        unavailable.append('Earlier leaf settings unavailable')
    return dict(marks=marks, notes=notes, writing=writing, links=links, unavailable=sorted(set(unavailable)), leaves=leaf_rows)


def verse_story(data, reference):
    result = []
    def add(kind, uid, at, **values):
        result.append(dict(kind=kind, id=kind + '/' + uid, item=values.pop('item', uid), created_at=at, **values))
    identities = {r['id']: r for r in note_rows(data)}
    # Story retains every version through a reserved place, including words written before
    # attaching it and places since detached. This is historical evidence, not live visibility.
    attachments = attachment_states(data, float('inf'), FieldIndex(data, float('inf')))
    attached = {a.get('note_id') for a in attachments if overlaps(a, reference)}
    for row in note_revisions(data):
        note = identities.get(row.get('note_id'))
        if note and (overlaps(note, reference) or row.get('note_id') in attached):
            add('note', row['id'], row['created_at'], item=note['id'], body=row['body'])
    for row in data.get('mark_versions', []):
        snapshot = json.loads(row['snapshot'])
        if overlaps(snapshot.get('anchor', {}), reference):
            bounded = [r for r in data.get('mark_versions', []) if instant(r.get('created_at')) <= instant(row.get('created_at'))]
            _, meaning, assigned = meanings._meaning_state(row, bounded)
            versions = meanings.ordered([r for r in data.get('meaning_versions', []) if r.get('meaning_id') == meaning and instant(r.get('created_at')) <= instant(row.get('created_at'))])
            names = [r for r in versions if instant(r.get('created_at')) <= instant(assigned)]
            add('highlight', row['id'], row['created_at'], item=row['mark_id'], removed=row.get('removed', False),
                meaning_name=(names[-1] if names else versions[0])['name'] if versions else None)
    # A journal day (server/journal.py) is on no chapter of the Bible: its page's writing, the passages
    # cited on it and the notes in it are never events of a verse's story.
    for row in data.get('writing_pieces', []):
        if overlaps(row, reference) and not journal.is_journal(row.get('session_id')):
            add('ink' if row.get('place_kind') == 'words' else 'writing', row['id'], row['created_at'], item=row['place_id'])
    places = {r['id']: r for r in (data.get('page_writing') or {}).get('writing', []) + (data.get('scripture_ink') or {}).get('inks', []) + [dict(r, start=r['after_verse'], end=r['after_verse']) for r in data.get('writing_leaves', []) if not journal.is_journal(r.get('session_id'))]}
    for row in data.get('writing_changes', []):
        place = places.get(row.get('place_id'))
        if place and overlaps(place, reference):
            add('ink' if row.get('place_id') in {r['id'] for r in (data.get('scripture_ink') or {}).get('inks', [])} else 'writing',
                row['id'], row['created_at'], item=row['place_id'], action=row.get('action'))
    for row in data.get('reading_log', []):
        if same_page(row, reference):
            add('reading', '/'.join([row.get('resource', 'NASB95'), row['book'], str(row['chapter']), row['read_on']]), row['created_at'], day=row['read_on'])
    for row in data.get('passage_links', []):
        if any(overlaps(dict(resource=row.get('resource', 'NASB95'), book=row.get(s + '_book'), chapter=row.get(s + '_chapter'), start=row.get(s + '_start', 1), end=row.get(s + '_end', 999)), reference) for s in ('from', 'to')):
            add('link', row['id'], row['created_at'])
    sermons = data.get('sermon_study') or {}
    for row in sermons.get('passages', []):
        if journal.is_journal(row.get('sermon_id')):
            continue
        first = row.get('chapter', 0)
        last = row.get('end_chapter') or first
        number = reference['chapter']
        if row.get('book') == reference['book'] and reference.get('resource', 'NASB95') == 'NASB95' and first <= number <= last:
            converted = dict(row, chapter=number, start=(row.get('verse') or 1) if number == first else 1,
                             end=(row.get('end_verse') or row.get('verse') or 999) if number == last and first == last else (row.get('end_verse') or 999) if number == last else 999)
            if overlaps(converted, reference):
                add('sermon', row['sermon_id'], row['created_at'])
    for row in sermons.get('entries', []):
        note = identities.get(row.get('note_id'))
        if note and overlaps(note, reference) and not journal.is_journal(row.get('sermon_id')):
            add('sermon', row['sermon_id'], row['created_at'])
    return unique(sorted(result, key=lambda r: (instant(r.get('created_at')), r['id']), reverse=True))
