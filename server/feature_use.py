"""Read weekly native feature tallies. No content and no network calls."""
import json
import re
from collections import defaultdict
from datetime import date, datetime, timedelta
from pathlib import Path

CATALOG = json.loads((Path(__file__).parent.parent / 'shared/feature-catalog.json').read_text())['features']


def read(home, since=None, now=None):
    now = now or datetime.now().astimezone()
    lower = None
    if since:
        if not isinstance(since, str) or not re.fullmatch(r'[1-9][0-9]*d', since):
            raise ValueError('Use a period such as 90d')
        days = int(since[:-1])
        if days > 36500:
            raise ValueError('Use a period up to 36500d')
        lower = now.date() - timedelta(days=days)
    path = Path(home) / 'feature_use.json'
    data = json.loads(path.read_text()) if path.exists() else {}
    raw, starts = data.get('counts', []), data.get('started', [])
    known = {row['id'] for row in CATALOG}
    by_uid = {}
    used = set()
    weeks = set()
    for row in raw:
        if row.get('feature_id') not in known:
            continue
        try:
            year, week = row['bucket'].split('-W')
            monday = date.fromisocalendar(int(year), int(week), 1)
        except (KeyError, TypeError, ValueError):
            raise ValueError('The usage archive has an invalid week') from None
        if monday > now.date():
            continue
        feature, device, kind, count = (row.get(k) for k in ('feature_id', 'device_id', 'device_kind', 'count'))
        uid = f"{feature}|{device}|{row['bucket']}"
        if row.get('id') != uid or not isinstance(device, str) or not device or kind not in ('mac', 'ipad', 'iphone') \
                or type(count) is not int or count < 0:
            raise ValueError('The usage archive has an invalid count')
        if count:
            used.add(feature)
        if lower and monday + timedelta(days=7) <= lower:
            continue
        if uid not in by_uid or by_uid[uid]['count'] < count:
            by_uid[uid] = row
        weeks.add(row['bucket'])
    totals = defaultdict(int)
    kinds = defaultdict(lambda: defaultdict(int))
    for row in by_uid.values():
        totals[row['feature_id']] += row['count']
        kinds[row['feature_id']][row['device_kind']] += row['count']
    dates = [row['started_at'] for row in starts if isinstance(row.get('started_at'), str)]
    started = min(dates, key=lambda s: datetime.fromisoformat(s.replace('Z', '+00:00'))) if dates else None
    covered = []
    if lower:
        first = lower - timedelta(days=lower.weekday())
        cursor = first
        while cursor <= now.date():
            year, week, _ = cursor.isocalendar()
            covered.append(f'{year:04d}-W{week:02d}'); cursor += timedelta(days=7)
    else:
        covered = sorted(weeks)
    return dict(counting_started_at=started, covered_weeks=covered, features=[
        dict(feature_id=row['id'], total=totals[row['id']], by_device_kind=dict(kinds[row['id']]),
             status='counted' if row['id'] in used else 'not used' if row['counted'] and started else 'not counted') for row in CATALOG])


def show(result):
    start = result['counting_started_at'] or 'unknown (this archive has no counting-start record)'
    weeks = result['covered_weeks']
    lines = [f"Weeks covered: {weeks[0]} through {weeks[-1]} (whole intersecting weeks)." if weeks else 'No counted weeks in this archive.']
    for row in result['features']:
        if row['status'] == 'not counted':
            detail = 'not counted'
        elif row['status'] == 'not used':
            detail = f'not used since counting began on {start}'
        elif row['total'] == 0:
            detail = '0 uses in the covered weeks'
        else:
            detail = f"{row['total']} uses · " + ', '.join(f'{kind} {count}' for kind, count in sorted(row['by_device_kind'].items()))
        lines.append(f"{row['feature_id']}: {detail}")
    return '\n'.join(lines)
