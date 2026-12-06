"""Value-only projection of native append-only prayer versions; no store writes."""
import json
from datetime import date, datetime, timezone


def stamp(value):
    try:
        parsed = datetime.fromisoformat(value.replace('Z', '+00:00'))
        return (parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)).timestamp()
    except (ValueError, TypeError, AttributeError):
        return 0


class Versions:
    def __init__(self, section):
        self.groups = {}
        records = section.get('records', {})
        if not isinstance(records, dict):
            raise ValueError('Prayer version records are not an object; retry the archive')
        for kind, rows in records.items():
            if not isinstance(rows, list):
                raise ValueError('Prayer version records are not a list; retry the archive')
            unique = {}
            for row in rows:
                try:
                    payload = json.loads(row['payload_json'])
                    merges = json.loads(row.get('merge_uids_json', '[]'))
                    if not all(isinstance(row.get(key), str) and row[key] for key in ('id', 'target_uid')):
                        raise ValueError()
                    for key in ('created_at', 'updated_at'):
                        if not isinstance(row.get(key), str) or datetime.fromisoformat(row[key].replace('Z', '+00:00')).tzinfo is None:
                            raise ValueError()
                    if not isinstance(payload, dict) or not isinstance(merges, list):
                        raise ValueError()
                    if not all(isinstance(parent, str) for parent in merges):
                        raise ValueError()
                    self.validate(kind, payload)
                    value = {**row, 'payload': payload}
                    old = unique.get(row['id'])
                    if old is None or (stamp(row.get('updated_at')), row['payload_json']) > (stamp(old.get('updated_at')), old['payload_json']):
                        unique[row['id']] = value
                except (KeyError, ValueError, TypeError):
                    raise ValueError('A prayer version cannot be read; retry the archive') from None
            groups = {}
            for row in unique.values():
                groups.setdefault(row['target_uid'], []).append(row)
            self.groups[kind] = groups

    @staticmethod
    def validate(kind, p):
        # Refuse corrupt decision fields rather than guessing that evidence is live.
        required = {
            'PrayerEventChange': {'cancelled': bool},
            'PrayerStateChange': {'state': str},
            'PrayerAnswerEpisode': {'prayerUID': str, 'text': str},
            'PrayerAnswerRevision': {'prayerUID': str, 'text': str},
            'PrayerUpdateAmendment': {'on': str, 'text': str},
            'PrayerPersonCard': {'personUID': str, 'name': str},
            'PrayerSessionAddition': {'on': str, 'title': str},
            'PrayerSchedule': {'weekdays': list},
            'PrayerNamedView': {'name': str, 'definition': dict},
            'PrayerWritingDraft': {'kind': str, 'writing': str, 'disposition': str},
            'PrayerRequestRedirect': {'destinationUID': str, 'manifest': dict},
            'PrayerHandAlias': {'handUID': str, 'index': int, 'originalTitle': str, 'prayerUID': str},
            'PrayerPassageAttachment': {'resource': str, 'book': str, 'chapter': int, 'start': int, 'end': int, 'sourceHash': str},
        }
        for key, expected in required.get(kind, {}).items():
            if type(p.get(key)) is not expected:
                raise ValueError()
        for key in ('on', 'resumeOn', 'correctedTo', 'startsOn', 'endsOn', 'dailyFrom', 'dailyThrough', 'expiresOn'):
            value = p.get(key)
            if value is not None and (not isinstance(value, str) or date.fromisoformat(value).isoformat() != value):
                raise ValueError()
        if kind == 'PrayerStateChange' and p['state'] not in ('active', 'resting', 'answered', 'situation-changed', 'no-longer-current'):
            raise ValueError()
        if kind == 'PrayerWritingDraft' and p['disposition'] not in ('pending', 'applied', 'dismissed'):
            raise ValueError()
        if kind == 'PrayerSchedule' and any(type(day) is not int or day not in range(1, 8) for day in p['weekdays']):
            raise ValueError()
        if kind == 'PrayerSessionAddition' and (p.get('prayerUID') is None) == (p.get('personUID') is None):
            raise ValueError()
        for key in ('removed', 'dailyEnabled', 'cancelled'):
            if key in p and type(p[key]) is not bool:
                raise ValueError()

    def history(self, kind, target):
        return sorted(self.groups.get(kind, {}).get(target, []),
                      key=lambda r: (stamp(r.get('created_at')), r['id']), reverse=True)

    def heads(self, kind, target):
        rows = self.history(kind, target)
        replaced = {r['base_uid'] for r in rows if r.get('base_uid')}
        for r in rows:
            replaced.update(json.loads(r.get('merge_uids_json', '[]')))
        return [r for r in rows if r['id'] not in replaced]

    def choices(self, kind):
        return [dict(id=target, heads=self.heads(kind, target))
                for target in sorted(self.groups.get(kind, {}))]

    def answer_episodes(self, uid):
        result = []
        for episode in self.history('PrayerAnswerEpisode', uid):
            heads = self.heads('PrayerAnswerRevision', episode['id']) or [episode]
            result.append(dict(id=episode['id'], original=episode, heads=heads,
                               current=heads[0]['payload'], revisions=self.history('PrayerAnswerRevision', episode['id'])))
        return result

    @staticmethod
    def passage_parent(row):
        p = row['payload']
        suffix = f"/{p.get('book')}/{p.get('chapter')}/{p.get('start')}-{p.get('end')}"
        return row['target_uid'][:-len(suffix)] if row['target_uid'].endswith(suffix) else None

    def state(self, uid):
        heads = self.heads('PrayerStateChange', uid)
        return heads[0]['payload'] if heads else None

    def merged_into(self, uid):
        result = {uid}
        changed = True
        while changed:
            changed = False
            for target in self.groups.get('PrayerRequestRedirect', {}):
                heads = self.heads('PrayerRequestRedirect', target)
                if heads and not heads[0]['payload'].get('removed') and heads[0]['payload'].get('destinationUID') in result and target not in result:
                    result.add(target); changed = True
        return result

    def additions(self, day):
        result = []
        for choice in self.choices('PrayerSessionAddition'):
            # Native overlays omit conflicts until the human compares them.
            if len(choice['heads']) == 1:
                head = choice['heads'][0]
                if head['payload'].get('on') == day and not head['payload'].get('removed', False):
                    result.append(dict(id=choice['id'], version=head['id'], **head['payload']))
        return result
