"""What was slow lately, from the timing logs the apps write in real use (native/WordsOfLife/Model/TimingLog.swift).

Timing and the names of screens and actions only; no study content is in these files and no network
call is made. Each device writes one file of JSON lines, and iCloud Drive brings them to this Mac.
"""
import json
import math
import re
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

from server import identity

# The app's iCloud Drive folder on this Mac: its container's name with tildes for dots (docs/identity.md).
FOLDER = Path.home() / 'Library/Mobile Documents' / identity.ICLOUD_DRIVE_FOLDER / 'Timing'
# A stall further than this from the last named action is the screen's, not that action's.
NEAR = 2.0
UNNAMED = 'no named action near it'
# Counted for how often; they say little of which button it was, so they're marked.
COARSE = ('sidebar.page', 'toolbar.page', 'menu.action')
TOKEN = re.compile(r'[A-Za-z0-9][A-Za-z0-9 ._,-]{0,39}')
KINDS = ('mac', 'ipad', 'iphone')


def period(since):
    if not isinstance(since, str) or not re.fullmatch(r'[1-9][0-9]*[dh]', since):
        raise ValueError('Use a period such as 7d or 24h')
    amount = int(since[:-1])
    if amount > 36500:
        raise ValueError('Use a shorter period')
    return timedelta(days=amount) if since.endswith('d') else timedelta(hours=amount)


def when(text):
    return datetime.fromisoformat(text.replace('Z', '+00:00'))


def lines_of(path):
    """A file's entries; a line that isn't a whole entry (torn by a copy) is left out."""
    with path.open(encoding='utf-8', errors='replace') as file:
        for line in file:
            try:
                row = json.loads(line)
                if isinstance(row, dict) and isinstance(row.get('e'), str):
                    row['_at'] = when(row['t'])
                    if row['_at'].tzinfo is not None:
                        yield row
            except (ValueError, TypeError, KeyError, AttributeError):
                continue


def ranked(values, share):
    """The nearest-rank percentile of sorted values."""
    return values[max(0, math.ceil(share * len(values)) - 1)]


def summary(name, stalls):
    times = sorted(row['d'] for row in stalls)
    return dict(name=name, count=len(times), total=round(sum(times), 3), median=ranked(times, 0.5),
                p95=ranked(times, 0.95), longest=times[-1])


def grouped(stalls, key):
    groups = defaultdict(list)
    for row in stalls:
        groups[key(row)].append(row)
    return sorted((summary(name, rows) for name, rows in groups.items()), key=lambda r: (-r['total'], r['name']))


def token(value, fallback='other'):
    """A name as the app writes it, or `fallback`: nothing but a short name is ever printed or handed on."""
    return value if isinstance(value, str) and TOKEN.fullmatch(value) else fallback


def screen_of(row):
    return token(row.get('scr'))


def action_of(row):
    ago = row.get('ago')
    act = row.get('act')
    if not act or not isinstance(ago, (int, float)) or ago > NEAR:
        return f'{UNNAMED} ({screen_of(row)})'
    act = token(act)
    return f'{act} (coarse)' if act in COARSE or act.startswith('note.way.') else act


def values_summary(name, values):
    times = sorted(values)
    return dict(name=name, count=len(times), total=round(sum(times), 3), median=ranked(times, 0.5),
                p95=ranked(times, 0.95), longest=times[-1])


def spans_by_name(stalls):
    """Which main-thread work ran in the felt stalls (lane w1-ink): each stall's `w` holds its largest spans by the names
    written in native/WordsOfLife/Model/TimingWork.swift, as a launch row's `sp` holds a launch's. Each span name with
    how often it ran in a stall and its seconds there, plus "other": the stall's time no named span covers (spans nest,
    so a stall whose spans add up past its length has none). Rows without `w` (before 0.162) aren't counted."""
    groups = defaultdict(list)
    for row in stalls:
        spans = named(row.get('w'))
        if not spans:
            continue
        for name, spent in spans.items():
            groups[name].append(spent)
        other = row['d'] - sum(spans.values())
        if other > 0.0005:
            groups['other'].append(round(other, 3))
    return sorted((values_summary(name, values) for name, values in groups.items()), key=lambda r: (-r['total'], r['name']))


def spans_by_action(stalls, most=3):
    """For each named action whose stalls carry spans, its largest spans by seconds in all."""
    groups = defaultdict(list)
    for row in stalls:
        if named(row.get('w')):
            groups[action_of(row)].append(row)
    out = [dict(name=name, stalls=len(rows), spans=spans_by_name(rows)[:most]) for name, rows in groups.items()]
    return sorted(out, key=lambda r: (-sum(s['total'] for s in r['spans']), r['name']))


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value >= 0


def named(value, kind=number):
    """A row's {name: number} field: short names and plain numbers only, whatever the line held."""
    if not isinstance(value, dict):
        return {}
    return {name: amount for name, amount in value.items() if token(name, None) and kind(amount)}


def whole(value):
    return isinstance(value, int) and not isinstance(value, bool) and 0 <= value < 10 ** 12


def phased(row):
    """Where one launch's time went (native/WordsOfLife/Model/LaunchPhases.swift), or None for a row without it:
    the points it reached, in seconds from where its time counts from, what ran before its row and for how long,
    and what was counted and noted."""
    reached, spent = named(row.get('ph')), named(row.get('sp'))
    if not reached and not spent:
        return None
    times, counts = named(row.get('n'), whole), named(row.get('c'), whole)
    facts = row.get('f') if isinstance(row.get('f'), list) else []
    detail = dict(
        at=row['t'], seconds=row['d'], version=row['v'], build=row['b'], first=row.get('first') is True,
        late=row.get('late') is True, prewarm=row.get('prewarm') is True,
        reached=sorted(([name, at] for name, at in reached.items()), key=lambda pair: (pair[1], pair[0])),
        spent=sorted(([name, seconds_, times.get(name, 0)] for name, seconds_ in spent.items()), key=lambda item: (-item[1], item[0])),
        counted=dict(sorted(counts.items())), noted=sorted(name for name in facts if token(name, None)))
    if number(row.get('up')):
        detail['up'] = row['up']
    for key, field in (('last', 'last'), ('running', 'in'), ('end', 'end')):
        if token(row.get(field), None):
            detail[key] = row[field]
    return detail


def launches(rows, event):
    """A launch time's figures, prewarmed launches left out of them (they are timed from the app's first line, not
    the process's start). Rows that say where the time went add the latest and the slowest of them, a prewarmed
    one too: each says so itself."""
    timed = [row for row in rows if row['e'] == event and not row.get('prewarm')]
    times = sorted(row['d'] for row in timed)
    prewarmed = sum(1 for row in rows if row['e'] == event and row.get('prewarm'))
    result = dict(count=len(times), prewarmed=prewarmed)
    if times:
        result.update(median=ranked(times, 0.5), longest=times[-1], last=timed[-1]['d'])
    detailed = [detail for detail in map(phased, (row for row in rows if row['e'] == event)) if detail]
    if detailed:
        result['latest'] = detailed[-1]
        result['slowest'] = max(detailed, key=lambda detail: detail['seconds'])
    return result


CUT_SHORT_SHOWN = 5


def cut_short(rows):
    """Launches that were ended (by the system, or by him) while they were still being timed: what each had
    reached, the newest last. One with a `frame` among what it reached ended after its first frame. A prewarmed
    start that never had a window is not a launch anyone waited for: counted apart, and not shown."""
    cut = [detail for detail in map(phased, (row for row in rows if row['e'] == 'launch-cut-short')) if detail]
    for detail in cut:
        detail['after_frame'] = any(name == 'frame' for name, _ in detail['reached'])
    unseen = [detail for detail in cut if detail['prewarm'] and not any(name == 'window' for name, _ in detail['reached'])]
    cut = [detail for detail in cut if detail not in unseen]
    return dict(count=len(cut), launches=cut[-CUT_SHORT_SHOWN:], prewarmed_without_window=len(unseen))


def read(folder=None, since='7d', device=None, version=None, now=None):
    now = now or datetime.now(timezone.utc)
    lower = now - period(since)
    if device is not None and device not in KINDS:
        raise ValueError('Use a device of mac, ipad or iphone')
    folder = Path(folder) if folder else FOLDER
    if not folder.is_dir():
        return dict(folder=str(folder), since=since, found=False, unreadable=[], devices=[])
    unreadable, devices = [], []
    try:
        paths = sorted(folder.glob('*.jsonl'))
    except OSError:
        return dict(folder=str(folder), since=since, found=False, unreadable=[], devices=[])
    for path in paths:
        try:
            rows = [row for row in lines_of(path) if row['_at'] >= lower and number(row.get('d'))]
        except OSError:
            unreadable.append(path.name)
            continue
        for row in rows:
            for key in ('kind', 'model', 'os', 'v', 'b'):
                row[key] = token(row.get(key), '?')
        rows = [row for row in rows if (device is None or row['kind'] == device) and (version is None or row['v'] == version)]
        if not rows:
            continue
        rows.sort(key=lambda row: row['_at'])
        stalls = [row for row in rows if row['e'] == 'stall']
        felt = [row for row in stalls if row.get('front') is not False]
        versions = defaultdict(list)
        for row in felt:
            versions[row['v']].append(row)
        last = rows[-1]
        devices.append(dict(
            file=path.name, device=last['kind'], model=last['model'], os=last['os'], version=last['v'],
            build=last['b'], newest=rows[-1]['t'], oldest=rows[0]['t'], stalls=len(felt), total=round(sum(r['d'] for r in felt), 3),
            longest=max((r['d'] for r in felt), default=None), away=len(stalls) - len(felt),
            by_version=[dict(summary(name, group)) for name, group in sorted(versions.items())],
            by_action=grouped(felt, action_of), by_screen=grouped(felt, screen_of),
            by_span=spans_by_name(felt), spans_by_action=spans_by_action(felt),
            with_spans=sum(1 for row in felt if named(row.get('w'))),
            first_frame=launches(rows, 'first-frame'), first_content=launches(rows, 'first-content'),
            window_frame=launches(rows, 'window-frame'), window_content=launches(rows, 'window-content'),
            settled=launches(rows, 'launch-settled'), window_settled=launches(rows, 'window-settled'),
            background=launches(rows, 'launch-background'), cut_short=cut_short(rows)))
    return dict(folder=str(folder), since=since, found=True, unreadable=unreadable, devices=devices)


def seconds(value):
    return f'{value:.2f} s'


def rows_text(rows, limit=12):
    out = [f"  {r['name']}: {r['count']} · median {seconds(r['median'])} · 95th {seconds(r['p95'])} · longest {seconds(r['longest'])} · {seconds(r['total'])} in all"
           for r in rows[:limit]]
    if len(rows) > limit:
        out.append(f'  … and {len(rows) - limit} more')
    return out


def launch_text(label, data):
    if not data['count']:
        return f"  {label}: none timed" + (f" ({data['prewarmed']} prewarmed)" if data['prewarmed'] else '')
    return f"  {label}: {data['count']} launches · median {seconds(data['median'])} · longest {seconds(data['longest'])} · last {seconds(data['last'])}" \
        + (f" ({data['prewarmed']} prewarmed left out)" if data['prewarmed'] else '')


def phase_text(detail, label, indent='    '):
    """One launch's phases, as lines under its launch time."""
    words = [f"{detail['version']} ({detail['build']})", detail['at']]
    if detail['first']:
        words.append('first launch of this build')
    if detail['prewarm']:
        words.append("prewarmed: timed from the app's first line")
    if detail.get('up') is not None:
        words.append(f"the app had been running {seconds(detail['up'])}")
    if detail.get('end'):
        words.append(f"over by {detail['end']}")
    if detail.get('running'):
        words.append(f"in {detail['running']}")
    elif detail.get('last'):
        words.append(f"last reached {detail['last']}")
    lines = [f"{indent}{label}, {seconds(detail['seconds'])} ({', '.join(words)}):"]
    if detail['reached']:
        lines.append(f"{indent}  reached: " + ' · '.join(f'{name} {at:.2f}' for name, at in detail['reached']))
    if detail['spent']:
        lines.append(f"{indent}  spent: " + ' · '.join(f'{name} {seconds(spent)} ({times})' for name, spent, times in detail['spent']))
    if detail['counted']:
        lines.append(f"{indent}  counted: " + ' · '.join(f'{name} {count}' for name, count in detail['counted'].items()))
    # `background`: the app wasn't in front (LaunchPhases.Fact.background): nobody was watching, and iOS throttles it.
    noted = ['the app was not in front' if name == 'background' else name for name in detail['noted']]
    reached = dict(detail['reached'])
    if 'layout' in reached and not detail['late']:
        noted.append('every piece decoded before the first layout' if reached.get('warmed', math.inf) <= reached['layout']
                     else 'the first layout began before the worker had decoded every piece')
    if noted:
        lines.append(f"{indent}  noted: " + ' · '.join(noted))
    return lines


def launch_lines(label, data, always=True):
    """A launch time's line, then the latest and the slowest launch that said where the time went."""
    if not data['count'] and not data['prewarmed'] and not data.get('latest') and not always:
        return []
    lines = [launch_text(label, data)]
    latest, slowest = data.get('latest'), data.get('slowest')
    if latest and slowest and latest == slowest:
        lines.extend(phase_text(latest, 'latest and slowest'))
    else:
        if latest:
            lines.extend(phase_text(latest, 'latest'))
        if slowest:
            lines.extend(phase_text(slowest, 'slowest'))
    return lines


def show(result):
    if not result.get('found'):
        return f"No timing logs yet ({result['folder']} isn't there)."
    lines = [f"Timing from real use, the last {result['since']} ({result['folder']})."]
    for name in result['unreadable']:
        lines.append(f'Could not read {name}.')
    if not result['devices']:
        lines.append('Nothing logged in that period.')
    for d in result['devices']:
        lines.append('')
        lines.append(f"{d['device']} ({d['model']}, {d['os']}) · {d['version']} ({d['build']}) · {d['oldest']} to {d['newest']}")
        longest = f", longest {seconds(d['longest'])}" if d['longest'] is not None else ''
        lines.append(f"Felt stalls: {d['stalls']}, {seconds(d['total'])} in all{longest}" + (f" ({d['away']} more with the app not in front)" if d['away'] else ''))
        if len(d['by_version']) > 1:
            lines.extend(f"  on {v['name']}: {v['count']} · median {seconds(v['median'])} · longest {seconds(v['longest'])}" for v in d['by_version'])
        lines.extend(launch_lines('First frame', d['first_frame']))
        lines.extend(launch_lines("Bible's text", d['first_content']))
        # The launch's end: its last felt stall, with everything it reached (what ran after the frame too).
        lines.extend(launch_lines('Launch over (its last felt stall)', d['settled'], always=False))
        # A window made long after the app began (a push woke it, he opened it later), timed from the window.
        lines.extend(launch_lines('Window opened later, to its first frame', d['window_frame'], always=False))
        lines.extend(launch_lines("Window opened later, to the Bible's text", d['window_content'], always=False))
        lines.extend(launch_lines('Window opened later, over (its last felt stall)', d['window_settled'], always=False))
        # A launch nobody watched (a push woke the iPad, the Mac opened behind another app): no launch time, but
        # where its time went up to its first frame's moment (lane launch-speed).
        lines.extend(launch_lines("Launched out of sight, to its first frame's moment (not a launch he waited for)", d['background'], always=False))
        cut = d['cut_short']
        if cut['count']:
            lines.append(f"  Launches ended while still being timed: {cut['count']} (by the system, a crash, or a quit: the log can't tell which)")
            for launch in cut['launches']:
                lines.extend(phase_text(launch, 'ended after its first frame, having reached' if launch['after_frame'] else 'cut short before its first frame, having reached'))
        if cut['prewarmed_without_window']:
            lines.append(f"  ({cut['prewarmed_without_window']} prewarmed starts that never had a window are left out: nobody waited for them)")
        if d['by_action']:
            lines.append('By named action:')
            lines.extend(rows_text(d['by_action']))
        if d['by_screen']:
            lines.append('By screen:')
            lines.extend(rows_text(d['by_screen']))
        if d['by_span']:
            # Lane w1-ink: the main-thread work named in each stall (TimingWork.swift); "other" is what no span covers.
            lines.append(f"By span (what ran in the {d['with_spans']} stalls that name it):")
            lines.extend(rows_text(d['by_span']))
            for action in d['spans_by_action'][:8]:
                lines.append(f"  in {action['name']} ({action['stalls']}): "
                             + ' · '.join(f"{s['name']} {seconds(s['total'])} ({s['count']})" for s in action['spans']))
    return '\n'.join(lines)
