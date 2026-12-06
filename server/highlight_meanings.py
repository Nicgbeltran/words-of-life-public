"""Native highlight meanings and their dated names; the web database remains unchanged."""
import json
from datetime import datetime, timezone
from pathlib import Path

FILE = 'highlight_meanings.json'


def read(home):
    try:
        value = json.loads((Path(home) / FILE).read_text())
        return value if isinstance(value, dict) else {}
    except (OSError, ValueError):
        return {}


def unique(rows):
    found = {}
    for row in rows:
        found.setdefault(row['id'], row)
    return list(found.values())


def instant(text):
    try:
        return datetime.fromisoformat(text).astimezone(timezone.utc).timestamp()
    except (ValueError, TypeError):
        return 0


def ordered(rows):
    return sorted(unique(rows), key=lambda r: (instant(r.get('created_at')), r['id']))


def heads(rows):
    rows = unique(rows)
    named = {uid for row in rows for uid in [row.get('base'), *row.get('merges', [])] if uid}
    return list(reversed(ordered([row for row in rows if row['id'] not in named])))


def _meaning_state(row, versions, seen=frozenset(), include_concurrent=True):
    """An identity and its original assignment date from immutable graph data only."""
    unknown = (False, None, None)
    if row['id'] in seen:
        return unknown
    seen = seen | {row['id']}
    by_id = {r['id']: r for r in unique(versions)}

    def snapshot(value):
        try:
            return json.loads(value['snapshot'])
        except (ValueError, KeyError, TypeError):
            return {}

    def ancestors(value, visited=frozenset()):
        if value['id'] in visited:
            return set()
        visited = visited | {value['id']}
        parents = [by_id[uid] for uid in [value.get('base'), *value.get('merges', [])]
                   if uid in by_id and by_id[uid].get('mark_id') == value.get('mark_id')]
        return {p['id'] for p in parents} | {uid for p in parents for uid in ancestors(p, visited)}

    snap = snapshot(row)
    if 'meaningUID' in snap:
        identity = snap['meaningUID']
        if identity is None:
            return (True, None, None)
        source = by_id.get(row.get('meaning_source_id'))
        if source and source.get('mark_id') == row.get('mark_id'):
            prior = _meaning_state(source, versions, seen)
            if prior[0] and prior[1] == identity:
                return prior
        if row.get('meaning_assigned_at'):
            return (True, identity, row['meaning_assigned_at'])
        for uid in [row.get('base'), *row.get('merges', [])]:
            if uid in by_id:
                prior = _meaning_state(by_id[uid], versions, seen, include_concurrent=False)
                if prior[0] and prior[1] == identity:
                    return prior
        result = (True, identity, row.get('created_at'))
    elif not include_concurrent:
        for uid in [row.get('base'), *row.get('merges', [])]:
            if uid in by_id:
                prior = _meaning_state(by_id[uid], versions, seen, include_concurrent=False)
                if prior[0]:
                    return prior
        result = unknown
    else:
        candidates = [v for v in by_id.values() if v.get('mark_id') == row.get('mark_id') and v['id'] not in seen
                      and 'meaningUID' in snapshot(v) and row['id'] not in ancestors(v)]
        superseded = {uid for v in candidates for uid in ancestors(v)}
        candidates = [v for v in candidates if v['id'] not in superseded]
        if candidates:
            return _meaning_state(ordered(candidates)[-1], versions, seen)
        result = unknown
    source = row.get('source_mark_id')
    if source:
        bounded = [v for v in versions if v.get('mark_id') != source or instant(v.get('created_at')) <= instant(row.get('created_at'))]
        source_heads = heads([v for v in bounded if v.get('mark_id') == source])
        if source_heads:
            prior = _meaning_state(source_heads[0], bounded, seen)
            if prior[0] and (not result[0] or prior[1] == result[1]):
                return prior
    return result


def meaning_state(mark, versions):
    own = heads([v for v in versions if v.get('mark_id') == mark])
    return _meaning_state(own[0], versions) if own else (False, None, None)


def assigned_at(mark, identity, versions):
    state = meaning_state(mark, versions)
    return state[2] if state[0] and state[1] == identity else None


def listing(home, removed=False):
    versions = ordered(read(home).get('meaning_versions', []))
    identities = sorted({v['meaning_id'] for v in versions})
    meanings = []
    for identity in identities:
        own = [v for v in versions if v['meaning_id'] == identity]
        current = heads(own)
        if current and (removed or not current[0].get('removed')):
            meanings.append(dict(current[0], heads=current, names=list(dict.fromkeys(v['name'] for v in own))))
    meanings.sort(key=lambda v: (v.get('order', 0), v['meaning_id']))
    return dict(meanings=meanings, meaning_versions=versions, marked_words=marked_words(home))


def marked_words(home):
    """Words highlighted through a book (lane w1-inductive), newest copy of each, not put away."""
    newest = {}
    for row in read(home).get('marked_words', []):
        if isinstance(row, dict) and row.get('id'):
            kept = newest.get(row['id'])
            if kept is None or instant(row.get('updated_at')) >= instant(kept.get('updated_at')):
                newest[row['id']] = row
    return sorted((r for r in newest.values() if not r.get('removed_at')),
                  key=lambda r: (r.get('book', ''), r.get('word', '').lower(), r['id']))


def add_to(payload, home):
    saved = read(home)
    versions = ordered(saved.get('meaning_versions', []))
    mark_versions = saved.get('mark_versions', [])
    marks = {m['id']: m for m in saved.get('highlights', [])}
    presets = {p['id']: p.get('palette', '') for p in saved.get('style_presets', [])}
    preset_meanings = {}
    for version in versions:
        if version.get('from_preset_id'):
            preset_meanings[version['from_preset_id']] = version['meaning_id']
    # The latest answer overrides the style's original fold, including an explicit Just colour.
    for answer in ordered(saved.get('review_answers', [])):
        try:
            detail = json.loads(answer['detail'])
            if answer['item_id'].startswith('preset/') and 'meaning' in detail:
                preset_meanings[answer['item_id'][7:]] = detail['meaning']
        except (ValueError, KeyError, TypeError):
            continue
    result = dict(payload)
    result['highlights'] = []
    for original in payload.get('highlights', []):
        mark = dict(original)
        state = meaning_state(mark['id'], mark_versions)
        has_versions = any(v.get('mark_id') == mark['id'] for v in mark_versions)
        identity = state[1] if has_versions else marks.get(mark['id'], mark).get('meaning')
        mark['meaning'] = identity
        mark['meaning_name'] = None
        own = [v for v in versions if v['meaning_id'] == identity]
        mark['meaning_names'] = list(dict.fromkeys(v['name'] for v in own))
        palettes = {presets[preset] for preset, meaning in preset_meanings.items()
                    if identity is not None and meaning == identity and preset in presets}
        mark['meaning_palettes'] = sorted(palettes)
        if own:
            at = instant(state[2])
            force = [v for v in own if instant(v['created_at']) <= at]
            mark['meaning_name'] = (force[-1] if force else own[0])['name']
        result['highlights'].append(mark)
    return result
