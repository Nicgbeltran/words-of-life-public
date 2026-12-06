"""Read-only research clippings from the native archive; no personal reference text in this repo."""
import json
import math
from pathlib import Path
from server.cli import Problem

FILE = 'clippings.json'


def read(home):
    path = Path(home) / FILE
    if not path.exists():
        return dict(version=1, collections=[], cards=[], comments=[])
    value = json.loads(path.read_text())
    if not value:
        return dict(version=1, collections=[], cards=[], comments=[])
    if not isinstance(value, dict) or value.get('version') != 1:
        raise Problem('Unsupported clippings archive version')
    for key in ('collections', 'cards', 'comments'):
        rows = value.get(key)
        if not isinstance(rows, list) or any(not isinstance(r, dict) or not isinstance(r.get('id'), str) or not r['id'] for r in rows):
            raise Problem(f'The clippings archive has invalid {key}')
        if len({r['id'] for r in rows}) != len(rows):
            raise Problem(f'The clippings archive repeats a {key} ID')
    for r in value['collections'] + value['cards']:
        if isinstance(r.get('rank'), bool) or not isinstance(r.get('rank'), (int, float)) or not math.isfinite(r['rank']):
            raise Problem('The clippings archive has an invalid rank')
    collection_ids = {r['id'] for r in value['collections']}
    for card in value['cards']:
        if card.get('collection_id') not in collection_ids or not isinstance(card.get('excerpt'), str) or not isinstance(card.get('source'), dict):
            raise Problem('The clippings archive has an incomplete card')
    cards = {r['id'] for r in value['cards']}
    revisions = {r['id']: r for r in value['comments']}
    for r in value['comments']:
        if r.get('clipping_id') not in cards or not isinstance(r.get('comment'), str):
            raise Problem('The clippings archive has an incomplete comment')
        parent = r.get('parent_id')
        if parent is not None and (parent not in revisions or revisions[parent]['clipping_id'] != r['clipping_id']):
            raise Problem('A clipping comment has a missing or unrelated parent')
        seen = {r['id']}
        while parent is not None:
            if parent in seen:
                raise Problem('A clipping comment has a cyclic history')
            seen.add(parent)
            parent = revisions[parent].get('parent_id')
    return value


def heads(rows):
    parents = {r['parent_id'] for r in rows if r.get('parent_id')}
    return sorted((r for r in rows if r['id'] not in parents), key=lambda r: (r.get('created_at') or '', r['id']), reverse=True)


def listing(home, collection=None, include_removed=False, limit=100, offset=0):
    if isinstance(limit, bool) or not isinstance(limit, int) or not 1 <= limit <= 200 or isinstance(offset, bool) or not isinstance(offset, int) or offset < 0:
        raise Problem('Use a limit of 1–200 and an offset of zero or more')
    archive = read(home)
    available = sorted((c for c in archive['collections'] if include_removed or not c.get('deleted_at')), key=lambda c: (c['rank'], c['id']))
    result = dict(collections=[dict(c, cards=sum(k['collection_id'] == c['id'] and (include_removed or not k.get('deleted_at')) for k in archive['cards'])) for c in available])
    if collection is None:
        return result
    exact = [c for c in available if c['id'] == collection]
    matching = exact or [c for c in available if c['id'].startswith(collection) or c.get('title', '').casefold() == collection.casefold()]
    if not matching:
        raise Problem(f'No clippings collection “{collection}” (include removed collections to read Trash)')
    if len(matching) != 1:
        raise Problem('That collection name or ID is ambiguous; use its complete ID')
    chosen = matching[0]
    rows = sorted((k for k in archive['cards'] if k['collection_id'] == chosen['id'] and (include_removed or not k.get('deleted_at'))), key=lambda k: (k['rank'], k['id']))
    comments = {}
    for r in archive['comments']:
        comments.setdefault(r['clipping_id'], []).append(r)
    cards = []
    for row in rows[offset:offset + limit]:
        versions = heads(comments.get(row['id'], []))
        cards.append(dict(row, comment=versions[0]['comment'] if versions else '', comment_revision=versions[0]['id'] if versions else None,
                          comment_versions=versions, comment_conflict=len(versions) > 1))
    result.update(collection=chosen, cards=cards, total=len(rows), next_offset=offset + limit if offset + limit < len(rows) else None)
    # Markdown contains the same page as the returned cards; pagination is explicit.
    result['markdown'] = markdown(chosen, cards)
    return result


def markdown(collection, cards):
    lines = ['# ' + collection['title'], '', collection.get('introduction', ''), '']
    for card in cards:
        source = card['source']
        attribution = source.get('title', 'Source unavailable') + (' · ' + source['author'] if source.get('author') else '')
        lines += ['\n'.join('> ' + line for line in card['excerpt'].split('\n')), '', '— ' + attribution + (', ' + source['place'] if source.get('place') else ''), '']
        related = source.get('related')
        if related:
            label = f"{related['book']} {related['chapter']}:{related['start']}" + (f"–{related['end']}" if related['end'] != related['start'] else '')
            lines += ['Related passage: ' + label, '']
        for head in card['comment_versions']:
            if head['comment']:
                if len(card['comment_versions']) > 1:
                    lines += ['Comment version ' + head['id'] + ':', '']
                lines += [head['comment'], '']
    return '\n'.join(lines)
