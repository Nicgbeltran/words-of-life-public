"""Read the native prayer_study archive beside question_study, without opening SwiftData.

Prayer flags remain the answer authority. Physical CloudKit duplicates resolve on read;
request words use immutable revision heads. This module never changes a study or deals a hand.
The CLI/MCP routing is owned by the prayer Claude lane.
"""
import hashlib
import json
from datetime import date, datetime, timezone
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
from pathlib import Path
from server import booknotes, question_record
from server.prayer_schema_read import Versions

FILE = 'prayer_study.json'
DETAIL_FIELDS = {
    'rank': 0, 'subject_kind': 'topic', 'person_uid': None, 'person_name': '', 'body': '',
    'category': 'personal', 'priority': 'normal', 'pray_on_kind': 'none', 'pray_on_value': '',
    'created_on': None, 'deal_key': '', 'is_monument': False, 'daily_enabled': True, 'removed_at': None,
    'requested_by_uid': None, 'requested_by_name': '', 'topic_name': '', 'thanksgiving_source_uid': None,
}
SETTINGS_FIELDS = {'rank': 0, 'time_zone_id': 'UTC', 'quota': 5, 'per_category': 1, 'removed_at': None}
# Field clocks in the native store use Swift property names; archive values use snake_case.
CLOCK_KEYS = {
    'subject_kind': 'subjectKind', 'person_uid': 'personUID', 'person_name': 'personName',
    'pray_on_kind': 'prayOnKind', 'pray_on_value': 'prayOnValue', 'created_on': 'createdOn',
    'deal_key': 'dealKey', 'is_monument': 'isMonument', 'daily_enabled': 'dailyEnabled',
    'removed_at': 'removedAt', 'time_zone_id': 'timeZoneID', 'per_category': 'perCategory',
    'requested_by_uid': 'requestedByUID', 'requested_by_name': 'requestedByName',
    'topic_name': 'topicName', 'thanksgiving_source_uid': 'thanksgivingSourceUID',
}


class Snapshot:
    """One immutable read per archive section, with indexes reused for this request."""
    def __init__(self, home):
        self.home = Path(home)
        self.data = booknotes.read(self.home / FILE)
        self.flag_data = question_record.section(self.home)
        self.versions = Versions(self.data)
        self.by_update = _group(question_record.newest(self.data.get('updates', [])), lambda r: r.get('prayer_uid'))
        self.by_revision = _group(question_record.newest(self.data.get('revisions', [])), lambda r: r.get('prayer_uid'))
        self.by_hand = _group(resolved_hands(self.data.get('hands', [])), lambda r: r.get('on'))
        self.role_alternatives = {
            uid: [json.loads(value) for value in sorted({json.dumps(role_value(row), sort_keys=True) for row in rows})]
            for uid, rows in _group(self.data.get('details', []), lambda row: row.get('id')).items()
        }
        self.resolved_details = details(self)
        self.resolved_settings = settings(self)
        self.resolved_events = events(self, include_removed=True)
        self.resolved_flags = _flags(self)
        self.freshness = booknotes.read(self.home / 'prayer_archive_status.json') or {
            'state': 'unknown', 'revision': None, 'exported_at': None,
            'note': 'Archive delivery is unverified; this read is not a receipt for a saved edit.'}


def section(home):
    return home.data if isinstance(home, Snapshot) else booknotes.read(Path(home) / FILE)


def versions(home):
    return home.versions if isinstance(home, Snapshot) else Versions(section(home))


def _timestamp(value):
    try:
        parsed = datetime.fromisoformat(value.replace('Z', '+00:00'))
        return (parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)).timestamp()
    except (ValueError, TypeError, AttributeError):
        return 0


def _json(value, fallback):
    if isinstance(value, str):
        try:
            return json.loads(value)
        except ValueError:
            pass
    return fallback


def _group(rows, key):
    result = {}
    for row in rows:
        if isinstance(row, dict) and (ident := key(row)):
            result.setdefault(ident, []).append(row)
    return result


def _merge_fields(rows, fields):
    """Newest timestamp for each field, with deterministic value ties and legacy updated_at fallback."""
    stamps = {}

    def clock(row, field):
        clocks = _json(row.get('field_updated_at_json'), {})
        value = clocks.get(CLOCK_KEYS.get(field, field)) if isinstance(clocks, dict) else None
        return value if isinstance(value, (float, int)) else _timestamp(row.get('updated_at'))

    result = {'id': rows[0]['id']}
    for field, default in fields.items():
        winner = max(rows, key=lambda row: (clock(row, field), json.dumps(row.get(field, default), sort_keys=True)))
        result[field] = winner.get(field, default)
        stamps[CLOCK_KEYS.get(field, field)] = clock(winner, field)
    result['created_at'] = min((r.get('created_at') or '' for r in rows)) or None
    result['updated_at'] = max((r.get('updated_at') or '' for r in rows)) or None
    result['field_updated_at_json'] = json.dumps(stamps, sort_keys=True)
    return result


def heads(rows):
    """Immutable revision heads: keep offline branches until an explicit parent/merge closes them."""
    unique = question_record.newest(rows)
    replaced = {r['base_uid'] for r in unique if r.get('base_uid')}
    for row in unique:
        replaced.update(_json(row.get('merge_uids_json'), []))
    return sorted((r for r in unique if r['id'] not in replaced),
                  key=lambda r: (r.get('at') or '', r['id']), reverse=True)


def role_value(row):
    """Resolve each encrypted atomic tuple as a whole, with legacy mirror fallback."""
    def atomic(key):
        raw = row.get(key)
        if raw in (None, ''):
            return None
        value = _json(raw, None)
        if not isinstance(value, dict) or type(value.get('clock')) not in (int, float):
            raise ValueError('A prayer role tuple cannot be read; refresh the archive')
        return value
    association, requester = atomic('association_json'), atomic('requester_json')
    return dict(subjectKind=association['subjectKind'] if association else row.get('subject_kind', 'topic'),
                personUID=association.get('personUID') if association else row.get('person_uid'),
                personName=association['personName'] if association else row.get('person_name', ''),
                requestedByUID=requester.get('personUID') if requester else row.get('requested_by_uid'),
                requestedByName=requester['name'] if requester else row.get('requested_by_name', ''),
                topicName=row.get('topic_name', ''))


def _role_clock(row, requester=False):
    raw = row.get('requester_json' if requester else 'association_json')
    if raw:
        value = _json(raw, None)
        if not isinstance(value, dict) or type(value.get('clock')) not in (int, float):
            raise ValueError('A prayer role clock cannot be read; refresh the archive')
        return value['clock']
    clocks = _json(row.get('field_updated_at_json'), {})
    keys = ('requester', 'requestedByUID', 'requestedByName') if requester else ('association', 'subjectKind', 'personUID', 'personName')
    values = [clocks[key] for key in keys if type(clocks.get(key)) in (int, float)]
    return max(values) if values else _timestamp(row.get('updated_at'))


def boundary_scope(target, value):
    person = value.get('personUID')
    if person:
        if target.startswith('boundary/request/'):
            raise ValueError('A boundary has conflicting scopes')
        return dict(kind='person', personUID=person)
    if target.startswith('boundary/person/'):
        raise ValueError('A person boundary is missing its identity')
    if target.startswith('boundary/request/'):
        import base64
        import uuid
        try:
            ident, encoded = target[len('boundary/request/'):].split('/', 1)
            uuid.UUID(ident)
            prayer = base64.b64decode(encoded, validate=True).decode('utf-8')
            if not prayer:
                raise ValueError()
        except (ValueError, UnicodeError):
            raise ValueError('A boundary request scope cannot be read') from None
    else:
        prayer = target  # Legacy request-scoped statement.
    return dict(kind='request', prayerUID=prayer)


def join_records(snapshot, requests, people, *, unscoped=False, include_removed=False, include_shared=True):
    """Local full reads expose reviewed heads/values, never an unscoped summary payload."""
    result = {name: [] for name in ('passages', 'boundaries', 'shared_reading')}
    mapping = {'PrayerPassageAttachment': 'passages', 'PrayerDisclosureBoundary': 'boundaries', 'PrayerSharedReading': 'shared_reading'}
    records = snapshot.data.get('records', {})
    if not isinstance(records, dict):
        raise ValueError('Prayer feature records cannot be read')
    for model, output in mapping.items():
        if model == 'PrayerSharedReading' and not include_shared:
            continue
        rows = records.get(model, [])
        if not isinstance(rows, list):
            raise ValueError('Prayer feature records must be a list')
        for target, versions in _group(rows, lambda row: row.get('target_uid')).items():
            current = heads([{**row, 'at': row.get('created_at')} for row in versions])
            observed = [row['id'] for row in current]
            for row in current:
                value = _json(row.get('payload_json'), None)
                if not isinstance(value, dict):
                    raise ValueError('Prayer feature writing cannot be read')
                if value.get('removed') and not include_removed and len(current) == 1:
                    continue
                scope = None
                if model == 'PrayerDisclosureBoundary':
                    scope = boundary_scope(target, value)
                    matches = scope.get('prayerUID') in requests if scope['kind'] == 'request' else scope.get('personUID') in people
                elif model == 'PrayerSharedReading':
                    matches = bool(people.intersection(value.get('personUIDs', [])))
                else:
                    suffix = '/' + value['book'] + '/' + str(value['chapter']) + '/' + str(value['start']) + '-' + str(value['end'])
                    matches = any(target == uid + suffix for uid in requests)
                if matches or (unscoped and (model == 'PrayerSharedReading' or model == 'PrayerDisclosureBoundary' and scope['kind'] == 'person')):
                    result[output].append({**row, 'value': value, 'observed': observed, **({'scope': scope} if scope else {})})
        result[output].sort(key=lambda row: (row['target_uid'], row['id']))
    return result


def details(home):
    if isinstance(home, Snapshot) and hasattr(home, "resolved_details"):
        return home.resolved_details
    data = section(home)
    revisions = _group(data.get('revisions', []), lambda r: r.get('prayer_uid'))
    found = []
    for uid, rows in sorted(_group(data.get('details', []), lambda r: r.get('id')).items()):
        row = _merge_fields(rows, DETAIL_FIELDS)
        recipient = max(rows, key=lambda r: (_role_clock(r), json.dumps(role_value(r), sort_keys=True)))
        requester = max(rows, key=lambda r: (_role_clock(r, True), json.dumps(role_value(r), sort_keys=True)))
        a, b = role_value(recipient), role_value(requester)
        row.update(subject_kind=a['subjectKind'], person_uid=a['personUID'], person_name=a['personName'],
                   requested_by_uid=b['requestedByUID'], requested_by_name=b['requestedByName'])
        for wire, group, fields, mapping in (
            ('schedule_json', 'schedule', ['prayOnKind', 'prayOnValue'], {'kind': 'pray_on_kind', 'value': 'pray_on_value'}),):
            def tuple_value(copy):
                atomic = _json(copy.get(wire), {})
                if atomic:
                    return atomic
                return {key: copy.get(field, DETAIL_FIELDS[field]) for key, field in mapping.items()}
            def tuple_clock(copy):
                atomic = _json(copy.get(wire), {})
                if atomic and isinstance(atomic.get('clock'), (int, float)):
                    return atomic['clock']
                clocks = _json(copy.get('field_updated_at_json'), {})
                return max((clocks[k] for k in [group] + fields if isinstance(clocks.get(k), (int, float))), default=_timestamp(copy.get('updated_at')))
            winner = max(rows, key=lambda copy: (tuple_clock(copy), json.dumps(tuple_value(copy), sort_keys=True)))
            value = tuple_value(winner)
            row.update({field: value.get(key, DETAIL_FIELDS[field]) for key, field in mapping.items()})
        current = heads(revisions.get(uid, []))
        if current:
            row['body'] = current[0].get('body', '')
        row['heads'] = [r['id'] for r in current]
        found.append(row)
    return found


def settings(home):
    if isinstance(home, Snapshot) and hasattr(home, "resolved_settings"):
        return home.resolved_settings
    rows = [r for r in section(home).get('settings', []) if r.get('id') == 'prayer-settings']
    return _merge_fields(rows, SETTINGS_FIELDS) if rows else {'id': 'prayer-settings', **SETTINGS_FIELDS}


def events(home, on=None, include_removed=False):
    """One target/day; append-only cancellation heads override late live physical copies."""
    def key(row):
        target = row.get('prayer_uid') or row.get('person_uid')
        return ('prayer' if row.get('prayer_uid') else 'person', target, row.get('on')) if target and row.get('on') else None

    if isinstance(home, Snapshot) and hasattr(home, "resolved_events"):
        return [r for r in home.resolved_events if (on is None or r["on"] == on) and (include_removed or not r["removed_at"])]
    found = []
    data = section(home)
    graph = home.versions if isinstance(home, Snapshot) else Versions(data)
    for (kind, uid, day), copies in _group(data.get('events', []), key).items():
        live = any(not r.get('removed_at') for r in copies)
        changes = graph.heads('PrayerEventChange', f'{kind}/{uid}/{day}')
        if changes:
            live = not any(r['payload'].get('cancelled') for r in changes)
        if (not live and not include_removed) or (on is not None and day != on):
            continue
        found.append({
            'id': f'prayed/{"person/" if kind == "person" else ""}{uid}/{day}',
            'rank': max(copies, key=lambda r: (r.get('updated_at') or '', r.get('rank') or 0)).get('rank', 0), 'prayer_uid': uid if kind == 'prayer' else None,
            'person_uid': uid if kind == 'person' else None, 'on': day,
            'evidence': 'tapped' if any(r.get('evidence') == 'tapped' for r in copies) else 'imported',
            'created_at': min((r.get('created_at') or '' for r in copies)) or None,
            'updated_at': max((r.get('updated_at') or '' for r in copies)) or None,
            'removed_at': None if live else (max((r.get('created_at') or '' for r in changes)) if changes else max(r['removed_at'] for r in copies)),
            'changes': changes,
        })
    return sorted(found, key=lambda r: (r['on'], r['id'], r.get('person_uid') or ''))


def is_answered(flag, by_line=False):
    return question_record.is_answered(flag, by_line)


def _flag_order(row):
    return (_timestamp(row.get('updated_at') or row.get('created_at')), bool(row.get('removed_at')),
            json.dumps(row, sort_keys=True, ensure_ascii=False, separators=(',', ':')))


def _flags(home):
    """Resolve before source matching/removal, as native Questions.resolvedFlags does."""
    if isinstance(home, Snapshot) and hasattr(home, "resolved_flags"):
        return home.resolved_flags
    data = home.flag_data if isinstance(home, Snapshot) else question_record.section(home)
    resolved = {uid: max(copies, key=_flag_order) for uid, copies in
                _group(data.get('questions', []), lambda r: r.get('id')).items()}
    graph = versions(home)
    for uid, row in list(resolved.items()):
        if question_record.purpose_of(row) != 'prayer':
            continue
        row = dict(row)
        state = graph.state(uid)
        if state:
            row['prayer_state'] = state['state']
            row['resume_on'] = state.get('resumeOn')
            if state['state'] != 'answered':
                row['answered_at'] = None
                row['prayer_answered_on'] = None
        episodes = graph.answer_episodes(uid)
        episode = next((e for e in episodes if state and e['id'] == state.get('answerEpisodeUID')), episodes[0] if episodes else None)
        if episode:
            answer = episode['current']
            row['answer'] = answer.get('text', '')
            row['answer_note_id'] = answer.get('noteUID')
            if row.get('prayer_state') == 'answered':
                row['prayer_answered_on'] = answer.get('on')
        resolved[uid] = row
    return {uid: row for uid, row in resolved.items() if question_record.purpose_of(row) == 'prayer'}


def _note_prayers(notes, flags):
    # Tombstones still own their typed source binding, including a relinked canonical UID.
    typed = {}
    for flag in sorted(flags.values(), key=_flag_order):
        if flag.get('kind') == 'typed':
            typed[(flag.get('note_id'), question_record.fold(flag.get('label') or ''))] = flag
    ink = [r for r in flags.values() if r.get('kind') == 'ink']
    for note in notes:
        common = {'note_id': note['id'], 'reference': note['reference'], 'quote': note.get('quote', ''), 'key': note.get('key')}
        body = note.get('body') or ''
        for text, by_line in question_record.typed_lines(body, 'prayer'):
            flag = typed.get((note['id'], question_record.fold(text)))
            yield {**common, 'kind': 'typed', 'purpose': 'prayer', 'prayer': text,
                   'id': flag['id'] if flag else None, **({'answered_line': True} if by_line else {})}
        drawings = question_record.references(body)
        for flag in sorted(ink, key=lambda r: (r.get('y') or 0, r.get('x') or 0, r['id'])):
            if flag.get('drawing_id') not in drawings or (flag.get('note_id') and flag['note_id'] != note['id']):
                continue
            yield {**common, 'kind': 'ink', 'purpose': 'prayer', 'prayer': flag.get('label') or question_record.UNLABELLED['prayer'],
                   'label_origin': flag.get('label_origin') or '', 'raw_label': flag.get('raw_label') or '',
                   'label_suggestion': flag.get('label_suggestion') or '', 'reading_version': flag.get('reading_version') or 0,
                   'id': flag['id'], 'drawing_id': flag['drawing_id'], 'drawing': drawings.index(flag['drawing_id']) + 1,
                   'region': [flag.get(k) or 0 for k in ('x', 'y', 'width', 'height')],
                   **({'outline': question_record.outline(flag)} if question_record.outline(flag) else {}),
                   'flagged_at': flag.get('created_at')}


def prayers(notes, home, answered=False, include_removed=False):
    """Legacy typed/ink prayers plus standalone/promoted requests. The same flag answers them all."""
    flags = _flags(home)
    companions = {r['id']: r for r in details(home)}
    # Read all note rows first, then apply the shared answer/removal rule, including undated flags.
    rows = _note_prayers(notes, flags)
    seen = set()
    found = []
    for row in rows:
        uid = row.get('id') or 'typed/' + row['note_id'] + '/prayer-' + hashlib.sha256(question_record.fold(row['prayer']).encode()).hexdigest()[:12]
        flag = flags.get(uid)
        companion = companions.get(uid)
        if flag and flag.get('kind') == 'typed' and (flag.get('note_id') != row['note_id']
                or question_record.fold(flag.get('label') or '') != question_record.fold(row['prayer'])):
            continue  # Former source of an explicitly relinked canonical prayer.
        seen.add(uid)
        removed = (flag or {}).get('removed_at') or (companion or {}).get('removed_at')
        if (removed and not include_removed) or (not answered and is_answered(flag, row.get('answered_line', False))):
            continue
        row = dict(row)
        row['id'] = uid
        if flag:
            row.update(answer=flag.get('answer', ''), answered_at=flag.get('answered_at'),
                       answer_note_id=flag.get('answer_note_id'), prayer_state=flag.get('prayer_state', ''),
                       prayer_answered_on=flag.get('prayer_answered_on'), resume_on=flag.get('resume_on'))
        elif row.get('answered_line'):
            row.update(answer='', answered_at=None, answer_note_id=None)
        if companion:
            row['details'] = companion
        row['is_answered'] = is_answered(flag, row.get('answered_line', False))
        row['removed_at'] = removed
        found.append(row)
    for uid, flag in sorted(flags.items()):
        if uid in seen or (flag.get('kind') != 'request' and uid not in companions
                           and not (include_removed and flag.get('removed_at'))):
            continue
        companion = companions.get(uid)
        removed = flag.get('removed_at') or (companion or {}).get('removed_at')
        if (removed and not include_removed) or (not answered and is_answered(flag)):
            continue
        found.append({
            'id': uid, 'kind': flag.get('kind'), 'purpose': 'prayer', 'prayer': flag.get('label') or question_record.UNLABELLED['prayer'],
            'note_id': flag.get('note_id') or None, 'reference': '', 'quote': '', 'details': companion,
            'is_answered': is_answered(flag), 'prayer_state': flag.get('prayer_state', ''),
            'prayer_answered_on': flag.get('prayer_answered_on'), 'answered_at': flag.get('answered_at'),
            'answer': flag.get('answer', ''), 'answer_note_id': flag.get('answer_note_id'),
            'resume_on': flag.get('resume_on'),
            'removed_at': removed, 'source_changed': flag.get('kind') != 'request',
        })
    return found


def updates(home, prayer_uid, include_removed=False):
    data = section(home)
    graph = home.versions if isinstance(home, Snapshot) else Versions(data)
    found = []
    originals = home.by_update.get(prayer_uid, []) if isinstance(home, Snapshot) else question_record.newest(data.get('updates', []))
    for original in originals:
        if original.get('prayer_uid') != prayer_uid:
            continue
        row = dict(original)
        current = graph.heads('PrayerUpdateAmendment', row['id'])
        if current:
            value = current[0]['payload']
            row.update(on=value['on'], text=value['text'], removed_at=current[0].get('created_at') if value.get('removed') else None)
        row.update(original=original, heads=current, amendments=graph.history('PrayerUpdateAmendment', row['id']))
        if include_removed or not row.get('removed_at'):
            found.append(row)
    return sorted(found, key=lambda r: (r.get('on') or '', r.get('created_at') or '', r['id']))


def revisions(home, prayer_uid):
    return sorted((r for r in (home.by_revision.get(prayer_uid, []) if isinstance(home, Snapshot) else question_record.newest(section(home).get('revisions', [])))
                   if r.get('prayer_uid') == prayer_uid), key=lambda r: (r.get('at') or '', r['id']), reverse=True)


def import_items(home):
    """Accepted source hashes and imported bases, including receipts kept after removal."""
    return sorted(question_record.newest(section(home).get('import_items', [])),
                  key=lambda r: (r.get('source_path') or '', r.get('fragment_key') or '', r['id']))


def resolved_hands(rows):
    """Resolve physical copies before removal, with the native immutable payload tie."""
    found = []
    for copies in _group(rows, lambda r: r.get('id')).values():
        found.append(min(copies, key=lambda r: (-_timestamp(r.get('updated_at')), -bool(r.get('removed_at')),
                                                r.get('candidate_uid') or '', r.get('entries_json') or '[]')))
    return found


def hand(home, on):
    """Read an already saved hand. Selecting the smallest candidate never deals or records prayer."""
    rows = [r for r in (home.by_hand.get(on, []) if isinstance(home, Snapshot) else resolved_hands(section(home).get('hands', []))) if r.get('on') == on and not r.get('removed_at')]
    if not rows:
        return None
    winner = min(rows, key=lambda r: (r.get('candidate_uid') or '', r.get('id') or '', r.get('entries_json') or '[]'))
    entries = [{**{k: v for k, v in entry.items() if k != 'label'},
                'title': entry.get('title', entry.get('label', 'Prayer'))}
               for entry in _json(winner.get('entries_json'), [])]
    return {**winner, 'entries': entries,
            'provenance_json': winner.get('provenance_json', '{}')}


def wall(notes, home, on=None):
    """Exact answer-day anniversaries only; an undated monument is answered but has no anniversary."""
    rows = [r for r in prayers(notes, home, answered=True) if r['is_answered']]
    if on is None:
        return rows
    return [r for r in rows if (day := r.get('prayer_answered_on')) and day < on and day[5:] == on[5:]]


def day(home, on=None, now=None):
    """An explicit exact day, or today in the synced prayer time zone. No device-local fallback."""
    if on is not None:
        try:
            if not isinstance(on, str) or date.fromisoformat(on).isoformat() != on:
                raise ValueError()
        except ValueError:
            raise ValueError('A prayer day is an exact date, YYYY-MM-DD') from None
        return on
    zone = settings(home)['time_zone_id']
    try:
        return (now or datetime.now(timezone.utc)).astimezone(ZoneInfo(zone)).date().isoformat()
    except (ZoneInfoNotFoundError, ValueError, TypeError):
        raise ValueError(f'Unknown shared prayer time zone: {zone}') from None


def resolved_hand(snapshot, on, all_prayers, detail=True, limit=200):
    """Frozen title snapshots, current availability, all extra prayer evidence and candidate IDs."""
    saved = hand(snapshot, on)
    if saved is None:
        return None
    redirects = {}
    for choice in snapshot.versions.choices('PrayerRequestRedirect'):
        if len(choice['heads']) > 1:
            raise ValueError('Conflicting prayer merges need review')
        if choice['heads']:
            value = choice['heads'][0]['payload']
            if not value.get('removed'):
                redirects[choice['id']] = value['destinationUID']
    def canonical(uid):
        seen = set()
        while uid in redirects:
            if uid in seen:
                raise ValueError('Prayer redirects form a cycle; review merges first')
            seen.add(uid)
            uid = redirects[uid]
        return uid
    for uid in redirects:
        canonical(uid)
    by_uid = {p['id']: p for p in all_prayers}
    for index, entry in enumerate(saved['entries']):
        aliases = snapshot.versions.heads('PrayerHandAlias', saved['id'] + '/' + str(index))
        if len(aliases) == 1:
            alias = aliases[0]['payload']
            if not alias.get('removed') and alias.get('originalTitle') == entry['title']:
                saved['entries'][index] = dict(entry, prayerUID=alias['prayerUID'], original_prayer_uid=entry.get('prayerUID'), alias_version=aliases[0]['id'])
    today_events = events(snapshot, on, include_removed=True)
    def target(e):
        return canonical(e.get('prayer_uid')) or ('person-card/' + e['person_uid'] if e.get('person_uid') else None)
    def recorded_event(uid):
        return min((e for e in today_events if target(e) == canonical(uid)),
                   key=lambda e: (bool(e.get('removed_at')), e['id']), default=None)
    prayed = {target(e) for e in today_events if not e['removed_at']}
    people = {c['id']: c for c in snapshot.versions.choices('PrayerPersonCard')}
    def row(entry, ident):
        prayer = by_uid.get(canonical(entry.get('prayerUID')))
        person_uid = entry.get('prayerUID', '') or ''
        card = people.get(person_uid.removeprefix('person-card/')) if person_uid.startswith('person-card/') else None
        state = 'unresolved' if not entry.get('prayerUID') else 'unavailable' if prayer is None else (
            'removed' if prayer.get('removed_at') else 'answered' if prayer.get('is_answered') else
            'resting' if prayer.get('prayer_state') == 'resting' else 'active')
        if card:
            state = 'removed' if card['heads'][0]['payload'].get('removed') else 'person'
        recorded = recorded_event(entry.get('prayerUID'))
        if recorded:
            recorded = dict(recorded, changes=recorded['changes'][:limit], changes_total=len(recorded['changes']))
        return dict(id=ident, entry=entry, prayer=prayer, person_uid=person_uid.removeprefix('person-card/') if person_uid.startswith('person-card/') else None,
                    is_prayed=canonical(entry.get('prayerUID')) in prayed, recorded_event=recorded, source_state=state)
    saved['rows'] = [row(e, f"{saved.get('candidate_uid')}/{i}") for i, e in enumerate(saved['entries'])]
    saved['manual_rows'] = [row(dict(prayerUID=p.get('prayerUID') or 'person-card/' + p['personUID'], title=p['title']), 'manual/' + p['id'])
                            for p in snapshot.versions.additions(on)]
    seen = {canonical(e.get('prayerUID')) for e in saved['entries']}
    frozen = {}
    for candidate in sorted(snapshot.by_hand.get(on, []), key=lambda r: (r.get('candidate_uid') or '', r.get('id') or '')):
        if candidate.get('removed_at'):
            continue
        for e in _json(candidate.get('entries_json'), []):
            if isinstance(e, dict) and e.get('prayerUID'):
                frozen.setdefault(canonical(e['prayerUID']), dict(prayerUID=e['prayerUID'], title=e.get('title', e.get('label', 'Prayer'))))
    saved['also_prayed'] = []
    for uid in sorted(prayed - seen):
        event = recorded_event(uid)
        original_uid = event.get('prayer_uid') or 'person-card/' + event['person_uid']
        entry = frozen.get(uid) or dict(prayerUID=original_uid,
            title=(by_uid.get(uid) or {}).get('prayer', 'Prayer for this person' if uid.startswith('person-card/') else 'Prayer'))
        saved['also_prayed'].append(row(entry, 'also/' + uid))
    saved['candidate_uids'] = sorted({r.get('candidate_uid') for r in snapshot.by_hand.get(on, [])
                                     if r.get('candidate_uid') and not r.get('removed_at')})
    saved['freshness'] = snapshot.freshness
    if not detail:
        saved.pop('provenance_json', None)
        saved.pop('entries_json', None)
    return saved


def read(notes, home, *, on=None, answered=False, person=None, request=None, status=None, query=None,
         cursor=None, history_cursor=None, limit=50, detail='full', include_removed=False, hand_only=False):
    """Bound every collection and carry one query scope through all returned sections."""
    if type(limit) is not int or not 1 <= limit <= 200:
        raise ValueError('limit is a whole number from 1 to 200')
    if detail not in ('summary', 'full'):
        raise ValueError('detail is summary or full')
    if status not in (None, 'active', 'resting', 'answered', 'removed', 'situation-changed', 'no-longer-current'):
        raise ValueError('Unknown prayer status')
    if any(value is not None and (not isinstance(value, str) or not value.strip()) for value in (person, request, query)):
        raise ValueError('person, request and query are nonempty text')
    for token in (cursor, history_cursor):
        if token is not None and (not isinstance(token, str) or not token or len(token) > 4096):
            raise ValueError('A prayer cursor is nonempty bounded text')
    if history_cursor and (not request or detail != 'full'):
        raise ValueError('A history cursor needs one exact request with full detail')
    snapshot = home if isinstance(home, Snapshot) else Snapshot(home)
    on = day(snapshot, on)
    all_rows = prayers(notes, snapshot, answered=True, include_removed=True)
    def match(p):
        d = p.get('details') or {}
        current = 'removed' if p.get('removed_at') else 'answered' if p.get('is_answered') else p.get('prayer_state') or 'active'
        return ((include_removed or status == 'removed' or current != 'removed') and
                (not person or person in (d.get('person_uid'), d.get('requested_by_uid'))) and (not request or p['id'] == request) and
                (not status or current == status) and (not query or query.casefold() in ' '.join(
                    str(v or '') for v in (p.get('prayer'), d.get('body'), d.get('person_name'), p.get('answer'))).casefold()))
    scoped = sorted((p for p in all_rows if match(p)), key=lambda p: p.get('key') or (2, 0, 0, 0, p['id']))
    signature = hashlib.sha256(json.dumps([on, person, request, status, query, answered, include_removed, detail, limit, hand_only], ensure_ascii=False).encode()).hexdigest()[:16]
    stamp = hashlib.sha256(json.dumps([snapshot.data, snapshot.flag_data, notes], sort_keys=True, default=list).encode()).hexdigest()
    positions = {}
    next_positions = {}
    more = False
    history_offset = 0
    history_next = None
    if history_cursor:
        import base64
        try:
            token = json.loads(base64.urlsafe_b64decode(history_cursor.encode()))
            if token['scope'] != signature or token['snapshot'] != stamp or type(token['offset']) is not int or token['offset'] < 0:
                raise ValueError()
            history_offset = token['offset']
        except (ValueError, KeyError, TypeError, UnicodeError):
            raise ValueError('This prayer history cursor is invalid or stale; restart the selected request read') from None
    if cursor:
        import base64
        try:
            token = json.loads(base64.urlsafe_b64decode(cursor.encode()))
            if token['scope'] != signature or token['snapshot'] != stamp or not isinstance(token['positions'], dict):
                raise ValueError()
            positions = token['positions']
            if any(type(v) is not int or v < 0 for v in positions.values()):
                raise ValueError()
        except (ValueError, KeyError, TypeError, UnicodeError):
            raise ValueError('This prayer cursor is invalid or stale; restart the scoped read') from None
    listing = [p for p in scoped if answered or status or not p.get('is_answered')]
    total = len(listing)
    def paginate(key, rows):
        nonlocal more
        offset = positions.get(key, 0)
        if offset > len(rows):
            raise ValueError('This prayer cursor is outside its scope; restart the scoped read')
        next_positions[key] = min(offset + limit, len(rows))
        more = more or next_positions[key] < len(rows)
        return rows[offset:offset + limit]
    page = paginate('prayers', listing) if not hand_only else []
    decorated_cache = {}
    def decorate(p):
        nonlocal history_next
        if p["id"] in decorated_cache:
            return decorated_cache[p["id"]]
        p = dict(p)
        p.pop('key', None)
        d = p.get('details') or {}
        p['subject'] = dict(kind=d.get('subject_kind', 'topic'), personUID=d.get('person_uid'), personName=d.get('person_name', ''))
        if detail == 'full':
            import unicodedata
            origins = snapshot.versions.merged_into(p['id'])
            all_updates = [u for uid in sorted(origins) for u in updates(snapshot, uid, True)]
            history_updates = [u for u in all_updates if include_removed or not u.get('removed_at')]
            history_revisions = [r for uid in sorted(origins) for r in revisions(snapshot, uid)]
            collections = {kind: [v for uid in sorted(origins) for v in snapshot.versions.history(kind, uid)] for kind in
                           ('PrayerStateChange', 'PrayerMetadataVersion', 'PrayerSchedule', 'PrayerSharingPermission', 'PrayerPassageAttachment', 'PrayerRequestRedirect')}
            collections['answer_episodes'] = [e for uid in sorted(origins) for e in snapshot.versions.answer_episodes(uid)]
            collections['events'] = [dict(e) for e in events(snapshot, include_removed=True) if e.get('prayer_uid') in origins]
            collections['PrayerAnswerRevision'] = [v for episode in collections['answer_episodes'] for v in snapshot.versions.history('PrayerAnswerRevision', episode['id'])]
            collections['PrayerEventChange'] = [v for event in collections['events'] for v in snapshot.versions.history('PrayerEventChange', f"prayer/{event['prayer_uid']}/{event['on']}")]
            collections['PrayerPassageAttachment'] = [row for target in snapshot.versions.groups.get('PrayerPassageAttachment', {})
                                                    for row in snapshot.versions.history('PrayerPassageAttachment', target) if snapshot.versions.passage_parent(row) in origins]
            collections['original_updates'] = [u['original'] for u in all_updates]
            collections['PrayerUpdateAmendment'] = [v for u in all_updates for v in snapshot.versions.history('PrayerUpdateAmendment', u['id'])]
            p['history_origins'] = sorted(origins)
            for kind, key in [('PrayerStateChange', 'state_heads'), ('PrayerSchedule', 'schedule_heads')]:
                ids = [v['id'] for v in snapshot.versions.heads(kind, p['id'])]
                p[key] = ids[:limit]; p[key + '_total'] = len(ids)
            p['history'] = {key: rows[history_offset:history_offset + limit] for key, rows in collections.items()}
            p['history_totals'] = {key: len(rows) for key, rows in collections.items()}
            for episode in p['history']['answer_episodes']:
                episode['heads_total'] = len(episode['heads']); episode['heads'] = episode['heads'][:limit]
                episode['revisions_total'] = len(episode['revisions']); episode['revisions'] = episode['revisions'][:limit]
            for event in p['history']['events']:
                event['changes'] = event['changes'][:limit]
            p['roles'] = dict(subjectKind=d.get('subject_kind', 'topic'), personUID=d.get('person_uid'), personName=d.get('person_name', ''),
                              requestedByUID=d.get('requested_by_uid'), requestedByName=d.get('requested_by_name', ''), topicName=d.get('topic_name', ''))
            p['role_alternatives'] = snapshot.role_alternatives.get(p['id'], [])
            p['updates'] = history_updates[history_offset:history_offset + limit]
            p['updates'] = [{**u, 'base_text_hash': hashlib.sha256(unicodedata.normalize('NFC', u.get('on', '') + '\0' + u.get('text', '')).encode()).hexdigest()} for u in p['updates']]
            p['updates'] = [{**u, 'heads': u['heads'][:limit], 'amendments': u['amendments'][:limit]} for u in p['updates']]
            p['revisions'] = history_revisions[history_offset:history_offset + limit]
            p['updates_total'] = len(history_updates)
            p['revisions_total'] = len(history_revisions)
            if request and max([len(history_updates), len(history_revisions)] + [len(rows) for rows in collections.values()]) > history_offset + limit:
                import base64
                history_next = base64.urlsafe_b64encode(json.dumps(dict(scope=signature, snapshot=stamp, offset=history_offset + limit)).encode()).decode()
            token = dict(title=str(p['prayer']) if p.get('kind') == 'request' else str(p['prayer'])[:300], body=d.get('body', p['prayer']),
                         subject=dict(kind=d.get('subject_kind', 'topic'), personUID=d.get('person_uid'), personName=d.get('person_name', '')),
                         category=d.get('category', 'personal'), priority=d.get('priority', 'normal'),
                         prayOnKind=d.get('pray_on_kind', 'none'), prayOnValue=d.get('pray_on_value', ''), created=d.get('created_on'),
                         isMonument=d.get('is_monument', False), dailyEnabled=d.get('daily_enabled', True),
                         status='answered' if p.get('is_answered') else p.get('prayer_state') or 'active',
                         answer=p.get('answer', ''), answeredOn=p.get('prayer_answered_on'))
            p['review_token'] = hashlib.sha256(unicodedata.normalize('NFC', json.dumps(token, sort_keys=True, separators=(',', ':'), ensure_ascii=False)).encode()).hexdigest()
            if p.get('source_changed') and p.get('kind') == 'typed':
                p['source_candidates'] = [dict(id=r['id'], note_id=r.get('note_id'), words=r['prayer']) for r in scoped
                                          if r.get('kind') == 'typed' and r['id'] not in snapshot.resolved_flags and not r.get('details')][:limit]
        else:
            p.pop('details', None)
            for field in ('answer', 'quote', 'region', 'outline'):
                p.pop(field, None)
        decorated_cache[p["id"]] = p
        return p
    winning = resolved_hand(snapshot, on, all_rows, detail == 'full', limit)
    allowed = {p['id'] for p in scoped}
    allowed_records = set().union(*(snapshot.versions.merged_into(uid) for uid in allowed)) if allowed else set()
    scoped_filter = any(v is not None for v in (person, request, status, query))
    if winning:
        for key in ('rows', 'also_prayed', 'manual_rows'):
            rows = winning[key]
            if scoped_filter:
                rows = [r for r in rows if r['entry'].get('prayerUID') in allowed_records or
                        (person and not any((request, status, query)) and r.get('person_uid') == person)]
            winning[key] = [{**r, 'prayer': decorate(r['prayer']) if r['prayer'] else None} for r in paginate(key, rows)]
        winning['entries'] = [r['entry'] for r in winning['rows']]
        # A scope must not leak other people's labels through raw provenance.
        if scoped_filter:
            winning.pop('provenance_json', None)
            winning.pop('entries_json', None)
    today_events = [e for e in events(snapshot, on, include_removed) if not scoped_filter or
                    e.get('prayer_uid') in allowed_records or (person and not any((request, status, query)) and e.get('person_uid') == person)]
    def visible_event(event):
        return dict(event, changes=event['changes'][:limit], changes_total=len(event['changes']))
    result = dict(on=on, hand=winning, events=[visible_event(e) for e in paginate('events', today_events)], freshness=snapshot.freshness,
                  total=total, settings=settings(snapshot))
    related_people = {uid for p in scoped for uid in ((p.get('details') or {}).get('person_uid'), (p.get('details') or {}).get('requested_by_uid')) if uid}
    # The same role alternatives govern both the generic versions and WJ's joined reads.
    for row in snapshot.data.get('details', []):
        if row.get('id') in allowed_records:
            role = role_value(row)
            related_people.update(uid for uid in (role['personUID'], role['requestedByUID']) if uid)
    if person:
        related_people.add(person)
    update_ids = {u['id'] for uid in allowed_records for u in snapshot.by_update.get(uid, [])}
    episode_ids = {e['id'] for uid in allowed_records for e in snapshot.versions.history('PrayerAnswerEpisode', uid)}
    hand_ids = {r.get('id') for candidates in snapshot.by_hand.values() for r in candidates}
    def record_allowed(kind, row):
        if not scoped_filter:
            return True
        target, p = row['target_uid'], row['payload']
        if kind == 'PrayerPersonCard': return target in related_people
        if kind == 'PrayerSessionAddition': return p.get('prayerUID') in allowed_records or (person and p.get('personUID') == person and not any((request, status, query)))
        if kind == 'PrayerAnswerRevision': return target in episode_ids
        if kind == 'PrayerUpdateAmendment': return target in update_ids
        if kind == 'PrayerWritingDraft': return p.get('sourceUID') in allowed_records
        if kind == 'PrayerEventChange': return any(target == f"prayer/{uid}/{target[-10:]}" for uid in allowed_records) or (person and target.startswith(f'person/{person}/') and not any((request, status, query)))
        if kind == 'PrayerHandAlias': return p.get('prayerUID') in allowed_records and p.get('handUID') in hand_ids
        if kind == 'PrayerPassageAttachment': return snapshot.versions.passage_parent(row) in allowed_records
        if kind == 'PrayerDisclosureBoundary':
            scope = boundary_scope(target, p)
            return scope.get('prayerUID') in allowed_records if scope['kind'] == 'request' else scope.get('personUID') in related_people
        if kind == 'PrayerSharedReading': return not any((request, status, query)) and bool(related_people.intersection(p.get('personUIDs', [])))
        return target in allowed_records
    if detail == 'full':
        result['records'] = {kind: paginate('records/' + kind, [row for target in sorted(groups) for row in snapshot.versions.history(kind, target) if record_allowed(kind, row)])
                             for kind, groups in sorted(snapshot.versions.groups.items())}
        result['record_heads'] = {kind: paginate('record_heads/' + kind, [dict(target_uid=target, version_uid=row['id']) for target in sorted(groups)
                                                                       for row in snapshot.versions.heads(kind, target) if record_allowed(kind, row)])
                                  for kind, groups in sorted(snapshot.versions.groups.items())}
    cards = [choice for choice in snapshot.versions.choices('PrayerPersonCard') if not scoped_filter or choice['id'] in related_people]
    result['people'] = [dict(id=c['id'], heads=c['heads'][:limit], heads_total=len(c['heads'])) for c in paginate('people', cards)]
    result['person_events'] = [visible_event(e) for e in paginate('person_events', [e for e in events(snapshot, include_removed=include_removed) if e.get('person_uid') and
                                                      (not scoped_filter or (person == e['person_uid'] and not any((request, status, query))))])]
    result['session_additions'] = paginate('session_additions', [p for p in snapshot.versions.additions(on) if not scoped_filter or
                                                              p.get('prayerUID') in allowed_records or (person and p.get('personUID') == person and not any((request, status, query)))])
    if not hand_only:
        decorated = [decorate(p) for p in page]
        wall_rows = [p for p in scoped if p.get('is_answered')]
        result.update(prayers=decorated, requests=[p for p in decorated if p.get('kind') == 'request' or p['id'] in {d['id'] for d in snapshot.resolved_details}],
                      wall=[decorate(p) for p in paginate('wall', wall_rows)],
                      on_this_day=[decorate(p) for p in paginate('on_this_day', [p for p in wall_rows if p.get('prayer_answered_on') and
                                   p['prayer_answered_on'] < on and p['prayer_answered_on'][5:] == on[5:]])],
                      import_items=paginate('import_items', [r for r in import_items(snapshot) if r.get('record_uid') in allowed or any(
                          u['id'] == r.get('record_uid') for p in scoped for u in snapshot.by_update.get(p['id'], []))]) if detail == 'full' else [])
    if detail == 'full':
        feature_rows = join_records(snapshot, allowed_records, related_people, unscoped=not scoped_filter, include_removed=include_removed,
                                    include_shared=not any((request, status, query)))
        result.update({key: paginate(key, rows) for key, rows in feature_rows.items()})
    # Each returned collection advances independently, including hand-only reads.
    result['next_cursor'] = None
    if more:
        import base64
        result['next_cursor'] = base64.urlsafe_b64encode(json.dumps(dict(scope=signature, snapshot=stamp, positions=next_positions)).encode()).decode()
    result["history_next_cursor"] = history_next
    return result
