"""A landing's verification record, written from the landing's own log folder (lane paper).

    python3 scripts/landing_record.py write --logs <landing log folder> --branch <branch> --track <track>
        [--tier <tier>] [--gate <gate folder>] [--green <green build folder>]
        [--repo .] [--base <rev>] [--head <rev>] [--date YYYY-MM-DD]
    python3 scripts/landing_record.py show <landing log folder>   # a past landing's record, printed, nothing written

Until 2026-12 a lane wrote docs/verification/<date>-<lane>.md by hand and often landed it in a
second landing: 33 of 309 landings were only a record. land.sh now calls `write` once every check
has passed and commits the file on the merged tree, so it lands with the lane
(docs/verification.md › "The landing's record").

`write` prints the file it wrote (its path under the repository) and exits 0. It prints nothing,
says why on stderr and still exits 0 when there is no record to write:
- a light landing (docs, Python, the tools): the commit is its record;
- a lane with its own record: a file its branch adds under docs/verification/, or one written by
  hand and already named <date>-<lane>.md. A record written by hand is never replaced; a lane's
  second landing in a day is <date>-<lane>-2.md.
Anything else that goes wrong is exit 1, and land.sh lands without a record: it never stops a landing.

What it reads, and nothing else:
- <logs>/land.log, the lines land.sh writes (team_metrics.read_landing reads the gate's and the
  landing's; here also the "landing <branch>: N files changed", "track:", "version", "resuming
  from", "Python suite", "decisions:" and "no gate, its apps carry over" lines);
- the gate's folder (<logs>/gate, or the one the green build's manifest names): report.tsv
  (class, build, result, passed, failed, skipped, seconds, note) and gate.log's verdict;
- the green build's manifest.json (version, build, tier) and, when they are there, timing.verdict
  and full.verdict beside it or in <logs>/timing: the verdict and the load, never the note;
- the lane's own words on what it didn't see: a block that starts with a line "Not seen:" in its
  pitch (docs/lanes/<lane>.md, or a pitch the branch changes) or in a commit message on the
  branch, five lines at most.

The record holds test names, counts and times. A note from the gate is kept without anything it
quotes: an assertion can quote the QA study's text, and nothing of a study goes into git.
"""
import argparse
import datetime
import json
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import team_metrics  # noqa: E402  (read_landing: the one reader of land.log's gate and landing lines)

RECORDS = 'docs/verification'
NOT_SEEN_LINES = 5
MAC_SUITE = 'Mac logic suite'
FILES = re.compile(r'^\d\d:\d\d:\d\d landing (\S+): (\d+) files changed; native: (\w+), Python: (\w+)')
SORTED = re.compile(r'^\s+track: (\w+)\s+gate: (\w+)')
VERSION = re.compile(r'^\d\d:\d\d:\d\d version (\S+) \((\d+)\)')
RESUMED = re.compile(r'^\d\d:\d\d:\d\d resuming from (\S+):')
AREA = re.compile(r'^\d\d:\d\d:\d\d release gate, the \w+ tier \([^;)]*; area: ([^)]*)\)')
CARRIED = re.compile(r"^\d\d:\d\d:\d\d the apps' inputs are as green build (\w+)'s: no gate")
PYTHON = re.compile(r'^\d\d:\d\d:\d\d Python suite: Ran (\d+) tests? in ([\d.]+)s (OK|FAILED)(?: \((.*?)\))?')
PYTHON_FAILED = re.compile(r'^\d\d:\d\d:\d\d Python suite FAILED: (.*)$')
DECISIONS = re.compile(r'^\d\d:\d\d:\d\d decisions: (.*)$')
RAISED = re.compile(r'^\d\d:\d\d:\d\d track raised from (\w+) to (\w+)')
IN_FULL = re.compile(r'^\d\d:\d\d:\d\d the full gate hasn.t run to the end for the last (\d+) landings')
LANDED = re.compile(r'^\d\d:\d\d:\d\d LANDED \S+ as (\w+) on main')
NOT_LANDED = re.compile(r'^\d\d:\d\d:\d\d NOT LANDED: (.*)$')
NOT_SEEN = re.compile(r'^[\s#>*_-]*Not seen[\s*_]*:[\s*_]*(.*)$', re.I)
BULLET = re.compile(r'^\s*[-*•]\s+(.*)$')
PITCH = re.compile(r'^docs/lanes/(?!TEMPLATE)[^/]+\.md$')


class NoRecord(Exception):
    """There is no record to write, and that is fine."""


def git(repo, *args):
    done = subprocess.run(['git', '-C', str(repo), *args], capture_output=True, text=True)
    return done.stdout if done.returncode == 0 else None


def lane_of(branch):
    """claude/journal → journal; origin/claude/x → x; anything else as a file name."""
    name = re.sub(r'^(origin/)?(claude/)?', '', branch.strip())
    return re.sub(r'[^A-Za-z0-9._-]+', '-', name).strip('-') or 'landing'


def day_of(logs, given=None):
    if given:
        return datetime.date.fromisoformat(given)
    m = re.match(r'^(\d{4})(\d\d)(\d\d)-\d{6}-', Path(logs).name)
    try:
        return datetime.date(int(m.group(1)), int(m.group(2)), int(m.group(3))) if m else datetime.date.today()
    except ValueError:
        return datetime.date.today()


def took(seconds):
    seconds = int(round(float(seconds)))
    if seconds < 90:
        return f'{seconds} s'
    return f'{seconds // 60} min' if seconds % 60 == 0 or seconds >= 600 else f'{seconds // 60} min {seconds % 60} s'


def safe(note, limit=160):
    """A gate note without what it quotes (an assertion can quote the QA study), on one line."""
    note = re.sub(r'"[^"]*"|“[^”]*”|\'[^\']{3,}\'', '…', note or '')
    note = re.sub(r'/(?:Users|private|var|tmp)/.*?\.local/', '.local/', note)  # (no home folder in a record)
    note = re.sub(r'/Users/[^/\s]+', '~', note)
    note = ' '.join(note.replace('|', '/').split()).strip(' ;')
    return note if len(note) <= limit else note[:limit - 1].rstrip() + '…'


def number(text):
    try:
        return int(text)
    except (TypeError, ValueError):
        return 0


# MARK: Reading

def read_log(text):
    """What land.sh said in land.log."""
    found = dict(team_metrics.read_landing(text), files=None, native=None, python_changed=None, track=None, tier=None,
                 version=None, resumed=None, area=None, carried=None, python=None, decisions=None, raised=None,
                 in_full=None, landed_as=None, why_not=None)
    for line in text.splitlines():
        if m := FILES.match(line):
            found.update(files=int(m.group(2)), native=m.group(3), python_changed=m.group(4))
        elif m := SORTED.match(line):
            found.update(track=m.group(1), tier=m.group(2))
        elif m := VERSION.match(line):
            found['version'] = f'{m.group(1)} ({m.group(2)})'
        elif m := RESUMED.match(line):
            found['resumed'] = m.group(1)
        elif m := AREA.match(line):
            found['area'] = m.group(1).strip()
        elif m := CARRIED.match(line):
            found['carried'] = m.group(1)
        elif m := PYTHON.match(line):
            found['python'] = {'result': m.group(3), 'tests': int(m.group(1)), 'seconds': float(m.group(2)), 'more': m.group(4) or ''}
        elif m := PYTHON_FAILED.match(line):
            found['python'] = {'result': 'FAILED', 'tests': None, 'seconds': None, 'more': safe(m.group(1))}
        elif m := DECISIONS.match(line):
            found['decisions'] = safe(m.group(1))
        elif m := RAISED.match(line):
            found['raised'] = (m.group(1), m.group(2))
        elif m := IN_FULL.match(line):
            found['in_full'] = int(m.group(1))
        elif m := LANDED.match(line):
            found['landed_as'] = m.group(1)
        elif m := NOT_LANDED.match(line):
            found['why_not'] = safe(m.group(1), 240)
    return found


def read_report(text):
    """report.tsv's rows: class, build, result, passed, failed, skipped, seconds, note."""
    rows = []
    for line in text.splitlines()[1:]:
        cells = line.split('\t')
        if len(cells) < 3 or not cells[0].strip():
            continue
        cells += [''] * (8 - len(cells))
        rows.append({'item': cells[0].strip(), 'build': cells[1].strip(), 'result': cells[2].strip(), 'passed': number(cells[3]),
                     'failed': number(cells[4]), 'skipped': number(cells[5]), 'seconds': number(cells[6]), 'note': cells[7],
                     # (the gate copies a row an earlier run passed on the same app inputs, with this note)
                     'before': bool(re.search(r'\bpassed in \S+\s*$', cells[7]))})
    return rows


def read_gate(folder):
    """A gate run's folder: its rows, its verdict and its minutes; None when it isn't there any more."""
    folder = Path(folder) if folder else None
    if not folder or not (folder / 'report.tsv').is_file():
        return None
    log = (folder / 'gate.log').read_text(errors='replace') if (folder / 'gate.log').is_file() else ''
    said = team_metrics.GATE_SAID.findall(log)
    minutes = [int(m.group(1)) for line in log.splitlines() if (m := team_metrics.GATE_MINUTES.search(line))]
    return {'rows': read_report((folder / 'report.tsv').read_text(errors='replace')),
            'verdict': team_metrics.GATE_WORD[said[-1]] if said else None, 'minutes': minutes[-1] if minutes else None}


def read_json(path):
    try:
        found = json.loads(Path(path).read_text())
        return found if isinstance(found, dict) else {}
    except (OSError, ValueError):
        return {}


def verdict_line(*paths):
    """The first verdict file that is there: 'FAILED (load 23 to 25)', or None.

    The verdict and the load, never the note beside them: a timing note can end with a line of the
    run's log or a speed test's own message, and those tests run on a copy of the real study."""
    for path in paths:
        try:
            cells = Path(path).read_text(errors='replace').split('\n', 1)[0].split('\t')
        except OSError:
            continue
        verdict = cells[0].strip()
        if not re.fullmatch(r'[A-Z][A-Z ]{1,30}', verdict):
            continue
        load = cells[1].strip() if len(cells) >= 3 else ''  # timing: verdict, load, note; the full step: verdict, note
        return verdict + (f' (load {load})' if re.fullmatch(r'[\d., to]+', load) else '')
    return None


def not_seen_in(text):
    """The lines of every "Not seen:" block in a pitch or a commit message."""
    lines, out, inside = text.splitlines(), [], False
    for line in lines:
        if m := NOT_SEEN.match(line):
            inside = True
            if m.group(1).strip():
                out.append(m.group(1).strip())
            continue
        if not inside:
            continue
        if line.strip().startswith('```'):
            inside = False  # the block was an example in a code fence
        elif m := BULLET.match(line):
            out.append(m.group(1).strip())
        elif line.strip() and line[:1].isspace() and out:
            out[-1] += ' ' + line.strip()  # a bullet that wraps
        elif line.strip() or out:
            inside = False  # a blank line after the bullets, or other words, ends the block
    return out


def not_seen(repo, base, head, lane):
    """(the lane's lines, at most five; how many more it wrote)."""
    if not repo or not head:
        return [], 0
    pitches = [f'docs/lanes/{lane}.md']
    if base:
        changed = git(repo, 'diff', '--name-only', '--diff-filter=d', f'{base}...{head}') or ''
        pitches += [path for path in changed.splitlines() if PITCH.match(path) and path not in pitches]
    texts = [git(repo, 'show', f'{head}:{path}') or '' for path in pitches]
    texts.append(git(repo, 'log', '--format=%B', f'{base}..{head}') or '' if base else '')
    found = []
    for text in texts:
        for line in not_seen_in(text):
            line = ' '.join(line.split())
            if line and line not in found:
                found.append(line if len(line) <= 240 else line[:239].rstrip() + '…')
    return found[:NOT_SEEN_LINES], max(len(found) - NOT_SEEN_LINES, 0)


GENERATED = 'Written by `land.sh` from its own log'


def generated(text):
    """A record this writer wrote: its header says so in its first lines."""
    return GENERATED in '\n'.join((text or '').splitlines()[:4])


def own_record(repo, base, head):
    """The record this lane wrote by hand: an .md its branch adds under docs/verification/.

    A branch that only edits an older record (a follow-up amending the first lane's) still gets its
    own, and a record land.sh wrote is never a lane's own."""
    if not (base and head):
        return None
    added = git(repo, 'diff', '--name-only', '--diff-filter=A', f'{base}...{head}', '--', RECORDS) or ''
    for path in added.splitlines():
        if path.endswith('.md') and not generated(git(repo, 'show', f'{head}:{path}')):
            return path
    return None


def free_name(repo, name):
    """This record's file name: <date>-<lane>.md, then -2, -3 for the lane's next landings that day.

    A file of that name written by hand is the lane's record (None: nothing is replaced)."""
    stem, n = name[:-len('.md')], 1
    while True:
        path = Path(repo) / RECORDS / (name if n == 1 else f'{stem}-{n}.md')
        if not path.exists():
            return path.name
        if not generated(path.read_text(errors='replace')):
            return None
        n += 1


# MARK: Writing

def gate_rows(gate):
    rows = []
    mac = [row for row in gate['rows'] if row['item'] == MAC_SUITE]
    ipad = [row for row in gate['rows'] if row['item'] != MAC_SUITE]
    for row in mac:
        rows.append((f"{MAC_SUITE} ({row['build']})", row['result'], f"{row['passed']} passed, {row['failed']} failed, {row['skipped']} skipped",
                     took(row['seconds'])))
    if ipad:
        results = {}
        for row in ipad:
            results[row['result']] = results.get(row['result'], 0) + 1
        said = ', '.join(f'{count} {result}' for result, count in sorted(results.items(), key=lambda pair: (not pair[0].startswith('PASS'), pair[0])))
        ran = [row for row in ipad if not row['before']]
        rows.append((f'iPad UI tests: {len(ipad)} items', said,
                     f"{sum(r['passed'] for r in ipad)} passed, {sum(r['failed'] for r in ipad)} failed, {sum(r['skipped'] for r in ipad)} skipped",
                     f"{took(sum(r['seconds'] for r in ran))} of simulator time" + ('' if len(ran) == len(ipad) else f', for the {len(ran)} run here')
                     if ran else ''))
        if len(ran) < len(ipad):
            rows.append(('of those, not run again', f'{len(ipad) - len(ran)} items', 'passed in an earlier gate on the same app inputs', ''))
    return rows


def record(logs, branch, track=None, tier=None, gate=None, green=None, repo=None, base=None, head=None, date=None):
    """The record's text."""
    logs = Path(logs)
    try:
        log = read_log((logs / 'land.log').read_text(errors='replace'))
    except OSError:
        raise SystemExit(f'no land.log in {logs}') from None
    lane, day = lane_of(branch), day_of(logs, date)
    manifest = read_json(Path(green) / 'manifest.json') if green else {}
    track = track or log['track'] or 'not said'
    ran_gate = log['gate'] is not None
    gate_folder = gate or (logs / 'gate' if (logs / 'gate' / 'report.tsv').is_file() else manifest.get('gate'))
    found = read_gate(gate_folder)
    # The tier land.sh gated at; for a build carried over, the tier that build was gated at.
    tier = (tier or log['gate']['tier']) if ran_gate else (manifest.get('tier') or tier or log['tier'])
    out = [f'# Landing record: {lane} ({day.isoformat()})', '',
           'Written by `land.sh` from its own log (`scripts/landing_record.py`), not by hand. The lines under',
           '"Not seen" are the lane\'s own, from its pitch or its commit messages.', '']
    changed = f", {log['files']} files changed (native: {log['native']}, Python: {log['python_changed']})" if log['files'] is not None else ''
    out.append(f'- Branch: `{re.sub(r"^origin/", "", branch)}`{changed}')
    how = f'the {tier} tier' if tier and tier != 'none' else 'none' if tier else 'not said'
    if log['area']:
        how += f" ({log['area']})"
    if log['raised']:
        how += f"; the track was raised from {log['raised'][0]} with `--track`"
    if log['in_full']:
        how += f"; in full because the rest of the gate hadn't run to the end for {log['in_full']} landings"
    out.append(f'- Track: {track}. Gate: {how}')
    version = log['version'] or (f"{manifest['version']} ({manifest.get('build', '?')})" if manifest.get('version') else None)
    if version:
        out.append(f'- Version: {version}')
    if repo and head and git(repo, 'cat-file', '-e', f'{head}:docs/lanes/{lane}.md') is not None:
        out.append(f'- Pitch: docs/lanes/{lane}.md')
    if log['landed_as']:
        out.append(f"- Landed as {log['landed_as']} in {log['minutes']} min")
    elif log['why_not']:
        out.append(f"- Not landed: {log['why_not']}")
    out.append(f'- Log: `.local/land/{logs.name}`, on the Mac that landed it')
    out += ['', '## What ran', '', '| What | Result | Tests | Time |', '|---|---|---|---|']
    if ran_gate:
        said = (log['gate']['verdict'] or 'no verdict').upper()
        minutes = log['gate']['minutes']
        out.append(f"| Release gate, the {tier} tier | {said} | | {f'{minutes} min' if minutes is not None else ''} |")
    elif log['carried'] or found:
        whose = f"green build {log['carried']}'s" if log['carried'] else 'an earlier green build\'s'
        out.append(f"| Release gate | not run again: the apps' inputs are {whose}{f', gated at the {tier} tier' if tier else ''} | | |")
    else:
        out.append('| Release gate | not run | | |')
    if found:
        out += [f'| {what} | {result} | {tests} | {time} |' for what, result, tests, time in gate_rows(found)]
    elif ran_gate or log['carried']:
        out.append('| The gate\'s report | not kept any more (land.sh keeps the eight newest) | | |')
    if log['python']:
        p = log['python']
        more = re.sub(r'(\w+)=(\d+)', r'\2 \1', p['more'])  # "skipped=1" as unittest writes it
        tests = f"{p['tests']} tests" + (f", {more}" if more else '') if p['tests'] is not None else more
        out.append(f"| Python suite | {p['result']} | {tests} | {took(p['seconds']) if p['seconds'] is not None else ''} |")
    if log['decisions']:
        out.append(f"| Decisions check | {log['decisions']} | | |")
    if log['resumed'] and ran_gate:
        out += ['', f"The gate resumed from `{log['resumed']}`: what passed there, on the same app inputs, was not run again."]
    out += ['', '## Second-try passes', '']
    again = [row for row in (found or {}).get('rows', []) if row['result'] != 'PASS' and row['result'].startswith('PASS')]
    failed = [row for row in (found or {}).get('rows', []) if not row['result'].startswith('PASS')]
    out += [f"- `{row['item']}` ({row['build']})" + (f": {note}" if (note := safe(re.sub(r'\bpassed in \S+\s*$', '', row['note']))) else '')
            for row in again] or ['None.' if found else 'Not known: no gate report to read.' if ran_gate or log['carried'] else 'No gate ran in this landing.']
    if failed:
        out += ['', '## Failed', ''] + [f"- `{row['item']}` ({row['build']}): {row['result']}" for row in failed]
    out += ['', '## Timing and the rest of the gate', '']
    timing = verdict_line(logs / 'timing' / 'timing.verdict', *([Path(green) / 'timing.verdict'] if green else []))
    out.append(f'- Timing: {timing}' if timing else
               '- Timing: measured after the push, so not known here. Its verdict is a row in `.local/timing/verdicts.tsv`, and `release.sh` reads it.')
    full = verdict_line(*([Path(green) / 'full.verdict'] if green else []))
    if full:
        out.append(f'- The rest of the gate: {full}')
    elif tier == 'full':
        out.append('- The rest of the gate: none left, this landing was gated in full.')
    elif tier in ('smoke', 'area'):
        out.append(f'- The rest of the gate (what the {tier} tier left out) runs after the push. Its verdict is a row in `.local/gate/full.tsv`, and `release.sh` reads it.')
    lines, more = not_seen(repo, base, head, lane)
    out += ['', '## Not seen', '']
    out += [f'- {line}' for line in lines] or ['Nothing recorded.']
    if more:
        out.append(f'- (and {more} more in the lane\'s pitch or commits: a record holds {NOT_SEEN_LINES})')
    return '\n'.join(out) + '\n'


def write(args):
    repo = Path(args.repo).resolve()
    if (args.track or '').lower() == 'light':
        raise NoRecord('a light landing has no record: its commit is the record')
    lane, day = lane_of(args.branch), day_of(args.logs, args.date)
    wanted = f'{day.isoformat()}-{lane}.md'
    kept = own_record(repo, args.base, args.head)
    name = None if kept else free_name(repo, wanted)
    if not name:
        raise NoRecord(f'the lane has its own record, kept as it is: {kept or f"{RECORDS}/{wanted}"}')
    text = record(args.logs, args.branch, args.track, args.tier, args.gate, args.green, repo, args.base, args.head, args.date)
    folder = repo / RECORDS
    folder.mkdir(parents=True, exist_ok=True)
    (folder / name).write_text(text)
    return f'{RECORDS}/{name}'


def main(argv=None):
    parser = argparse.ArgumentParser(description="A landing's verification record, from its log folder.")
    sub = parser.add_subparsers(dest='command', required=True)
    for command in ('write', 'show'):
        made = sub.add_parser(command)
        if command == 'show':
            made.add_argument('logs')
            made.add_argument('--branch')
        else:
            made.add_argument('--logs', required=True)
            made.add_argument('--branch', required=True)
        made.add_argument('--track')
        made.add_argument('--tier')
        made.add_argument('--gate')
        made.add_argument('--green')
        made.add_argument('--repo', default='.')
        made.add_argument('--base')
        made.add_argument('--head')
        made.add_argument('--date')
    args = parser.parse_args(argv)
    if args.command == 'show':
        branch = args.branch or re.sub(r'^\d{8}-\d{6}-', '', Path(args.logs).name).replace('claude-', 'claude/', 1)
        print(record(args.logs, branch, args.track, args.tier, args.gate, args.green, Path(args.repo).resolve(), args.base, args.head, args.date), end='')
        return 0
    try:
        print(write(args))
    except NoRecord as why:
        print(f'no record written: {why}', file=sys.stderr)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as why:  # land.sh lands without a record; it is never the landing's problem
        print(f'no record written: {type(why).__name__}: {why}', file=sys.stderr)
        sys.exit(1)
