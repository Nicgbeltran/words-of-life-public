"""Synthetic N3 histories; no Scripture, private notes or database input."""
import json
from collections import defaultdict
from server import leaves

DROP_COUNTS = [3472, 2029, 692] + [46] * 9 + [44]


def histories():
    for number, target in enumerate(DROP_COUNTS):
        count = [1200, 800, 300][number] if number < 3 else 16
        def stroke(index, version=0):
            x = 40 + index % 40 * 28
            y = round(40 + index // 40 * 28 + version / 10, 1)
            return dict(tool='pen', color='red', size=8, points=[[x, y, .5], [x + 12, y + 10, .5]])
        initial = [stroke(i) for i in range(count)]
        current, returned, snapshots = list(initial), [], [list(initial)]
        remaining = target - count
        quotas = [count] + [remaining // 11 + (i < remaining % 11) for i in range(11)]
        for step, quota in enumerate(quotas, 1):
            for i in range(quota):
                index = (step * 17 + i) % count
                current[index] = stroke(index, step)
            if step == 4:
                returned += initial[:count // 2]
            if step == 8:
                returned += initial[count // 2:]
            snapshots.append(list(current) + list(returned))
        drawings, revisions = [], []
        for step, strokes in enumerate(snapshots):
            uid = f'{number + 1:08x}-0000-0000-0000-{step + 1:012d}'
            drawings.append(dict(id=uid, data=dict(v=1, width=1300, height=2000, paper='grid', strokes=strokes)))
            revisions.append(dict(id=f'n{number}-r{step}', note_id=f'n{number}',
                                  parent=f'n{number}-r{step-1}' if step else None,
                                  body=f'![Handwritten note](drawing:{uid})',
                                  created_at=f'2026-01-01T00:00:{step + 1:02d}Z'))
        yield dict(note=f'n{number}', target=target, drawings=drawings, revisions=revisions)


def reference_rows(fixture):
    """The pre-batching contract: per-lineage set differences, one removal per ID.

    This retains the original per-element return rows as an independent visibility oracle.
    """
    note = fixture['note']; root = fixture['drawings'][0]['id']; place = note + '-leaf'
    pieces, changes, before, ever, drops, steps = [], [], set(), set(), defaultdict(list), []
    duplicate_active = unknown = 0
    active = set()
    for revision, drawing in zip(fixture['revisions'], fixture['drawings']):
        elements = list(leaves._legacy_elements(drawing['data'], note, root))
        after = {e['id'] for e in elements}; added = after - before - ever
        removed = before - after
        returned = ((after - before) & ever) | (after & drops.keys())
        duplicate_active += len(removed & active)
        unknown += len(removed - ever)
        source = 'leaf-revision/' + revision['id']; at = revision['created_at']
        if added:
            pieces.append(dict(id=revision['id']+'-piece', place_id=place, place_kind='leaf', page_id=root,
                               space='drawing-1000', note_id=note, resource='NASB95', created_at=at,
                               source_record_id=source, elements=[e for e in elements if e['id'] in added]))
        for element in sorted(removed):
            uid = revision['id']+'-drop-'+element
            changes.append(dict(id=uid, place_id=place, action='remove', element_ids=[element],
                                source_record_id=source, created_at=at))
            drops[element].append(uid)
        active |= removed
        for element in sorted(returned):
            for removal in drops[element]:
                changes.append(dict(id=revision['id']+'-return-'+removal, place_id=place, action='restore',
                                    undoes=removal, source_record_id=source, created_at=at))
            active.discard(element)
        steps.append(dict(id=revision['id'], removed=len(removed), returned=len(returned)))
        ever |= after; before = after
    study = dict(notes=[dict(id=note, revision=fixture['revisions'][-1]['id'])],
                 revisions=fixture['revisions'], drawings=fixture['drawings'], writing_pieces=pieces,
                 writing_changes=changes, writing_leaves=[dict(id=place, note_id=note, resource='NASB95',
                 book='Example', chapter=1, after_verse=2)])
    return study, dict(note=note, removals=sum(s['removed'] for s in steps), steps=steps,
                       duplicate_active=duplicate_active, unknown=unknown, copy_excluded=0)


if __name__ == '__main__':
    print(json.dumps(list(histories()), separators=(',', ':')))
