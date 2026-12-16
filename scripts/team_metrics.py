"""The numbers docs/team.md says to watch, measured from the repository and this Mac.

    python3 scripts/team_metrics.py             # a table
    python3 scripts/team_metrics.py --json      # the same as JSON, for a retro to compare
    python3 scripts/team_metrics.py --triggers  # only the triggers that are true: nothing when none is
    python3 scripts/team_metrics.py --tasks     # also count the open tasks (it can start the task tracker)

It prints counts, times, and the names of tests, lanes and branches. Nothing of the study. A file
or folder it can't read is a line "not measured: <what>", and it always exits 0: land.sh calls
`--triggers` at every landing.

What it measures (docs/team.md › "Measuring"):
- what a fresh chat in this project loads before its first tool call: the instruction files that
  always load (the global CLAUDE.md, this repo's CLAUDE.md and AGENTS.md, the auto-memory index and
  every rule file without `paths:`), in bytes and an estimate of tokens (bytes / 4). The harness's
  own prompt, tools and skill list come on top; `/context` in a live chat is the real figure.
- releases: versions in native/project.yml's history, how many were patch releases (X.Y.Z with
  Z > 0), and tags on installed builds (v<version>-b<build>).
- review findings: P0 and P1 counts in each Codex review under .local/reviews/*/last.md.
- reliability rules still enforced only in prose: "Rule:" lines in the reliability log (its index
  and docs/reliability/),
  beside the number of source guards in tests/test_native_source.py.

And the numbers the triggers read (the plan of 2026-12-02: a check fires from a number, not a date).
`.local` is the main checkout's; the window is the last 14 days.

- Landings and the landing gate: `.local/land/<YYYYMMDD-HHMMSS>-<branch>/land.log`, one folder a
  land.sh run, dated by its name. In land.log, these lines of land.sh's:
    "HH:MM:SS LANDED <branch> as <sha> on main in N min"   the run landed, in N minutes
    "HH:MM:SS NOT LANDED: <why>"                            it didn't
    "HH:MM:SS release gate (log: …)"                        its gate began: the full tier
    "HH:MM:SS release gate, the <tier> tier (…) (log: …)"   the same, at the smoke or area tier
    "HH:MM:SS RELEASE GATE PASSED" / "RELEASE GATE FAILED"  the gate's verdict
    "HH:MM:SS GATE STOPPED: <why>"                          the gate couldn't run: counted as not passed
    "HH:MM:SS results in <folder> (N min)"                  the gate's own minutes (for a stopped
                                                            gate, the time between its two lines)
  A run with none of the first two is unfinished (running now, or killed); a gate with a first
  line and no verdict likewise. Pass rate is passed / (passed + failed + stopped), a tier at a
  time; the median is over every run with a verdict, passed or not, since a landing waits for both.
  Under it, and read by no trigger: the runs that resumed an earlier gate ("resuming from …" in
  land.log) apart from the fresh ones, and why the rest didn't pass, by what the run's own log
  (gate-run.log beside land.log, or the lines land.log copies from it) states outright: its "GATE
  STOPPED" line, its report's FAIL rows, and "stopped at its N s limit" on a failed item's second
  try. Whether a failure was the lane's fault or a flake is a judgement no log makes, so none is made.
- By-hand gate runs: `.local/release-gate/<run>/gate.log` changed in the window: its last
  "RELEASE GATE PASSED", "RELEASE GATE FAILED", "PARTIAL RUN PASSED" or "GATE STOPPED" line, and
  whether it has a "results in … (N min)" line (it reached its report). report.tsv isn't read:
  gate-flaky.py has already counted it.
- Second-try passes: `.local/release-gate/flaky.tsv` (native/tools/gate-flaky.py: when, commit,
  item, result), the rows "PASS on rerun" and "FAIL" in the window, over the gate runs that reached
  a report (landing gates with PASSED or FAILED, and by-hand runs with a "results in" line). The
  timing step after a landing writes to the ledger too and isn't among those runs, so the rate
  leans high. The five worst items are the five with the most second-try passes.
- Timing verdicts: the last five rows of `.local/timing/verdicts.tsv` (when, commit, verdict,
  load; the note stays in the ledger), and native/tools/timing-verdict.py's own `check` for
  origin/main: a FAILED stands until a later PASSED or ACCEPTED on that commit or one after it.
- Repairs among the last ten releases. A release is a commit on origin/main's first-parent line
  titled "X.Y.Z (build)"; its lane is the branch in the nearest "Land <branch> on main" under it
  (land.sh merges the branch, then commits the build number). The titles say nothing else, so the
  rule is the lane's name: a release is a repair when a word of its lane's name starts with fix,
  repair, freez, crash, hotfix, revert or regress, or is bug(s), hang(s), finding(s), leftover(s)
  or speed. A repair landed under another name isn't seen, so this is a floor. Beside it, labelled
  as what it is, the patch-release share: a new build under an unchanged version, or Z > 0. That
  one is a ceiling at best (features land under an unchanged version here), so no trigger reads it.
- Open lanes: branches on origin not merged into origin/main (`friend/*` left out: the release for
  a friend is its own line of work), git worktrees besides the main checkout, and the pitches in
  docs/lanes/ whose first "Status:" (up to "; before that") says built, waiting, ready to land or
  not landed, and not landed, shipped, dropped or released. Each is looked up by its branch (the
  first `claude/…` its status names, else claude/<file name>): unmerged on origin (waiting, for
  the hours since the branch's last commit), already in main (the status was never updated), or
  not on origin (can't be told).
- Trials: docs/trials.md's table (| Decision or lane | Feature | Landed | Counter | Review by | Outcome |):
  a row is under a decision's number or, with no decision, its lane ("lane journal");
  rows with no Outcome are on trial; of those, the ones whose Review by is before today, and the
  ones whose Counter is empty or starts with "none".
- Open tasks, with --tasks only: `counts.openTasks` from the task tracker's read-only
  `cli.py context 'Personal › Spiritual Health › Words of Life'`, 20 seconds at most. The count
  alone; no title is kept or printed.

The triggers (`--triggers`, one line each, at most six):
  repairs over 30% of the last ten releases        → the next lane is a cool-down
  a gate tier's pass rate under 90%, or its median
    over 20 minutes (five runs or more in the window) → the next lane fixes the gate
  a trial past its date                            → keep, change or remove: the author's answer
  open tasks over 120 (with --tasks)               → a triage session before any new lane
  instructions over 25,000 tokens                  → a gardening session
  a lane built and not landed for over 48 hours,
    or more than five unmerged branches            → land or drop before starting another
"""
import importlib.util
import json
import re
import statistics
import subprocess
import sys
from collections import Counter
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HOME = Path.home()

WINDOW_DAYS = 14
REPAIR_SHARE_LIMIT = 0.30
GATE_PASS_LIMIT = 0.90
GATE_MINUTES_LIMIT = 20
GATE_MIN_RUNS = 5  # fewer runs than this in the window say nothing about a gate
TASKS_LIMIT = 120
TOKENS_LIMIT = 25_000
WAITING_HOURS_LIMIT = 48
UNMERGED_LIMIT = 5
TASK_PLACE = 'Personal › Spiritual Health › Words of Life'
TASKS_TIMEOUT = 20


class NotMeasured(Exception):
    """A number that can't be had here: the reason, in a few words."""


def git(*args, repo=None):
    return subprocess.run(['git', '-C', str(repo or ROOT), *args], capture_output=True, text=True).stdout


def git_or_not(repo, *args):
    done = subprocess.run(['git', '-C', str(repo), *args], capture_output=True, text=True)
    if done.returncode != 0:
        raise NotMeasured(f"git {args[0]} didn't answer")
    return done.stdout


def main_checkout(root=None):
    root = Path(root or ROOT)
    common = git('rev-parse', '--git-common-dir', repo=root).strip()
    if not common:
        return root
    common = Path(common)
    return (common if common.is_absolute() else root / common).resolve().parent


def short(path):
    return '/'.join(Path(path).parts[-2:])


def local_time(text):
    """A ledger's ISO time as this Mac's wall time (the land folders' names are wall time too)."""
    when = datetime.fromisoformat(text)
    return when.astimezone().replace(tzinfo=None) if when.tzinfo else when


# MARK: What a fresh chat loads, releases, reviews, rules

def memory_index(home=None, main=None):
    """The auto-memory index Claude Code loads for chats in this project (keyed by the main checkout)."""
    return (home or HOME) / '.claude/projects' / str(main or main_checkout()).replace('/', '-').replace(' ', '-') / 'memory/MEMORY.md'


def always_loaded_rules(folder):
    """Rule files in `folder` without a `paths:` front matter (those load in every chat)."""
    found = []
    for path in sorted(folder.glob('*.md')) if folder.is_dir() else []:
        head = path.read_text(errors='replace')[:600]
        if not (head.startswith('---') and re.search(r'^paths:', head.split('---', 2)[1] if head.count('---') >= 2 else '', re.M)):
            found.append(path)
    return found


def imports(path, seen):
    """`path` and every file it @-imports, once each."""
    if not path.is_file() or path in seen:
        return
    seen.add(path)
    for line in path.read_text(errors='replace').splitlines():
        m = re.match(r'^@(\S+)\s*$', line.strip())
        if m:
            target = Path(m.group(1)).expanduser()
            imports(target if target.is_absolute() else path.parent / target, seen)


def session_start(root=None, home=None):
    root, home = Path(root or ROOT), Path(home or HOME)
    seen = set()
    for path in (home / '.claude/CLAUDE.md', root / 'CLAUDE.md', memory_index(home, main_checkout(root))):
        imports(path, seen)
    for path in always_loaded_rules(home / '.claude/rules') + always_loaded_rules(root / '.claude/rules'):
        seen.add(path)
    files = {str(p).replace(str(home), '~'): p.stat().st_size for p in sorted(seen)}
    total = sum(files.values())
    return {'files': files, 'bytes': total, 'tokens_estimate': total // 4}


def releases(root=None):
    root = root or ROOT
    versions = []
    for line in git('log', '--reverse', '-p', '--format=', 'origin/main', '--', 'native/project.yml', repo=root).splitlines():
        m = re.match(r'^\+\s*MARKETING_VERSION: "?(\d+)\.(\d+)(?:\.(\d+))?"?', line)
        if m:
            v = (int(m.group(1)), int(m.group(2)), int(m.group(3) or 0))
            if not versions or versions[-1] != v:
                versions.append(v)
    unique = sorted(set(versions))
    patches = [v for v in unique if v[2] > 0]
    tags = sorted(t for t in git('tag', '--list', 'v*-b*', repo=root).split() if t)
    return {'versions': len(unique), 'patch_releases': len(patches),
            'latest': '.'.join(map(str, unique[-1])) if unique else None, 'install_tags': tags}


def reviews(local=None):
    local = Path(local) if local else main_checkout() / '.local'
    found = {}
    for last in sorted((local / 'reviews').glob('*/last.md')):
        text = last.read_text(errors='replace')
        # A finding is a numbered, bulleted or heading line that starts with its severity ("1. **P1 — …"),
        # so "No P0 or P1 findings" counts nothing.
        severities = re.findall(r'^\s*(?:\d+\.|[-*]|#{1,6})\s+\**\s*(P[0-2])\b', text, re.M)
        found[last.parent.name] = {'P0': severities.count('P0'), 'P1': severities.count('P1'),
                                   'verdict': 'fix first' if re.search(r'fix first', text, re.I) else
                                   'land' if re.search(r'\bland\b', text, re.I) else '?'}
    return found


def rules_in_prose(root=None):
    root = Path(root or ROOT)
    logs = [root / 'docs/ipad-reliability.md', *sorted((root / 'docs/reliability').glob('*.md'))]
    guards = root / 'tests/test_native_source.py'
    return {'rule_lines_in_reliability_log': sum(len(re.findall(r'\bRule:', p.read_text())) for p in logs if p.is_file()),
            'source_guard_tests': len(re.findall(r'^\s+def test_', guards.read_text(), re.M)) if guards.is_file() else None}


# MARK: Landings and the gate

LAND_FOLDER = re.compile(r'^(\d{8}-\d{6})-(.+)$')
CLOCK = re.compile(r'^(\d\d):(\d\d):(\d\d) ')
GATE_BEGAN = re.compile(r'^\d\d:\d\d:\d\d release gate(?:, the (\w+) tier)?[ (]')
GATE_SAID = re.compile(r'RELEASE GATE PASSED|RELEASE GATE FAILED|GATE STOPPED')
GATE_MINUTES = re.compile(r'results in .* \((\d+) min\)\s*$')
GATE_WORD = {'RELEASE GATE PASSED': 'passed', 'RELEASE GATE FAILED': 'failed', 'GATE STOPPED': 'stopped',
             'PARTIAL RUN PASSED': 'partial'}


def seconds_of(line):
    m = CLOCK.match(line)
    return int(m.group(1)) * 3600 + int(m.group(2)) * 60 + int(m.group(3)) if m else None


def median(numbers):
    return statistics.median(numbers) if numbers else None


def read_landing(text):
    """One land.log: how the run ended, its minutes, and its gate (tier, verdict, minutes) if it ran one."""
    lines = text.splitlines()
    outcome, minutes = 'unfinished', None
    for line in lines:
        m = re.match(r'^\d\d:\d\d:\d\d LANDED \S+ as \w+ on main in (\d+) min', line)
        if m:
            outcome, minutes = 'landed', int(m.group(1))
        elif re.match(r'^\d\d:\d\d:\d\d NOT LANDED: ', line):
            outcome = 'not landed'
        elif re.match(r'^\d\d:\d\d:\d\d done in \d+ min, nothing pushed', line) and outcome == 'unfinished':
            outcome = 'not pushed'
    gate = None
    began = next((n for n, line in enumerate(lines) if GATE_BEGAN.match(line)), None)
    if began is not None:
        gate = {'tier': GATE_BEGAN.match(lines[began]).group(1) or 'full', 'verdict': None, 'minutes': None}
        for line in lines[began + 1:]:
            took = GATE_MINUTES.search(line)
            if took:
                gate['minutes'] = int(took.group(1))
            said = GATE_SAID.search(line)
            if said:
                gate['verdict'] = GATE_WORD[said.group(0)]
                if gate['minutes'] is None and seconds_of(line) is not None and seconds_of(lines[began]) is not None:
                    gate['minutes'] = ((seconds_of(line) - seconds_of(lines[began])) % 86400) // 60
                break
    return {'outcome': outcome, 'minutes': minutes, 'gate': gate}


RESUMED = re.compile(r'^\d\d:\d\d:\d\d resuming from ', re.M)
FAILED_ROW = re.compile(r'^(\S.*?)\s{2,}(release|hooks|Debug)\s+FAIL(?:\s|$)', re.M)  # a row of the gate's printed report
FAILED_MAC = re.compile(r'^\d\d:\d\d:\d\d Mac: FAIL \(', re.M)
AT_LIMIT = re.compile(r'^\d\d:\d\d:\d\d why: (release|hooks) (.+), try 2: stopped at its \d+ s limit;', re.M)


def why_not_passed(text):
    """What a gate's log says stopped it, each once: nothing here is judged flaky or real."""
    stopped = re.search(r'GATE STOPPED: (.*)', text)
    why = set()
    if stopped:
        why.add('no simulator' if 'boot a simulator' in stopped.group(1) else 'a build failed' if 'build failed' in stopped.group(1)
                else 'stopped for something else')
    rows = {(m.group(2), m.group(1)) for m in FAILED_ROW.finditer(text)}
    if FAILED_MAC.search(text) or any(name == 'Mac logic suite' for _, name in rows):
        why.add('the Mac suite')
    items = {row for row in rows if not row[1].startswith('Mac ')}
    if items:
        why.add('an iPad item')
    if items & {(m.group(1), m.group(2)) for m in AT_LIMIT.finditer(text)}:
        why.add('stopped at its time limit')
    return why or {'not said'}


def landings(land_dir, days=WINDOW_DAYS, now=None):
    land_dir = Path(land_dir)
    if not land_dir.is_dir():
        raise NotMeasured(f'no folder {short(land_dir)}')
    now = now or datetime.now()
    since = now - timedelta(days=days)
    runs = []
    for entry in sorted(land_dir.iterdir()):
        m = LAND_FOLDER.match(entry.name)
        if not m:
            continue
        try:
            when = datetime.strptime(m.group(1), '%Y%m%d-%H%M%S')
        except ValueError:
            continue
        if not since <= when <= now:
            continue
        try:
            text = (entry / 'land.log').read_text(errors='replace')
        except OSError:
            continue  # a folder made a moment ago, or one without a log
        runs.append(read_landing(text))
        gate = runs[-1]['gate']
        if gate:
            gate['resumed'] = bool(RESUMED.search(text))
            if gate['verdict'] in ('failed', 'stopped'):
                try:
                    text += '\n' + (entry / 'gate-run.log').read_text(errors='replace')
                except OSError:
                    pass  # land.log's own copy of its last lines
                gate['why'] = why_not_passed(text)
    gates, detail = {}, {}
    for tier in sorted({run['gate']['tier'] for run in runs if run['gate'] and run['gate']['verdict']}):
        mine = [run['gate'] for run in runs if run['gate'] and run['gate']['tier'] == tier and run['gate']['verdict']]
        count = Counter(gate['verdict'] for gate in mine)
        gates[tier] = {'runs': len(mine), 'passed': count['passed'], 'failed': count['failed'], 'stopped': count['stopped'],
                       'pass_rate': count['passed'] / len(mine),
                       'median_minutes': median([gate['minutes'] for gate in mine if gate['minutes'] is not None])}
        detail[tier] = {kind: {'runs': len(part), 'passed': sum(gate['verdict'] == 'passed' for gate in part)}
                        for kind, part in (('fresh', [gate for gate in mine if not gate['resumed']]), ('resumed', [gate for gate in mine if gate['resumed']]))}
        detail[tier]['not_passed'] = dict(Counter(why for gate in mine for why in gate.get('why', ())))
    ended = Counter(run['outcome'] for run in runs)
    return {'days': days, 'runs': len(runs), 'landed': ended['landed'], 'not_landed': ended['not landed'],
            'not_pushed': ended['not pushed'], 'unfinished': ended['unfinished'],
            'median_minutes_to_land': median([run['minutes'] for run in runs if run['outcome'] == 'landed']),
            'gates': gates, 'gate_detail': detail, 'gate_unfinished': sum(1 for run in runs if run['gate'] and not run['gate']['verdict'])}


def hand_gates(gate_dir, days=WINDOW_DAYS, now=None):
    """The gate runs lanes start by hand: each run folder's gate.log, by when it last changed."""
    gate_dir = Path(gate_dir)
    if not gate_dir.is_dir():
        raise NotMeasured(f'no folder {short(gate_dir)}')
    now = now or datetime.now()
    since = (now - timedelta(days=days)).timestamp()
    count, runs, reported = Counter(), 0, 0
    for log in gate_dir.glob('*/gate.log'):
        try:
            if not since <= log.stat().st_mtime <= now.timestamp():
                continue
            text = log.read_text(errors='replace')
        except OSError:
            continue
        runs += 1
        said = re.findall(r'RELEASE GATE PASSED|RELEASE GATE FAILED|PARTIAL RUN PASSED|GATE STOPPED', text)
        count[GATE_WORD[said[-1]] if said else 'no verdict'] += 1
        reported += bool(re.search(r'results in .* \(\d+ min\)\s*$', text, re.M))
    return {'days': days, 'runs': runs, 'passed': count['passed'], 'partial': count['partial'], 'failed': count['failed'],
            'stopped': count['stopped'], 'no_verdict': count['no verdict'], 'with_report': reported}


def second_tries(ledger, gate_runs, days=WINDOW_DAYS, now=None):
    """gate-flaky.py's ledger in the window: second-try passes for each gate run, and the worst items."""
    ledger = Path(ledger)
    if not ledger.is_file():
        raise NotMeasured(f'no file {short(ledger)}')
    now = now or datetime.now()
    since = now - timedelta(days=days)
    reruns, fails, whens = Counter(), Counter(), set()
    for line in ledger.read_text(errors='replace').splitlines():
        parts = line.split('\t')
        if len(parts) < 4:
            continue
        try:
            when = local_time(parts[0])
        except ValueError:
            continue
        if not since <= when <= now:
            continue
        whens.add(parts[0])
        (reruns if parts[3] == 'PASS on rerun' else fails)[parts[2]] += 1
    worst = sorted(reruns.items(), key=lambda row: (-row[1], row[0]))[:5]
    total = sum(reruns.values())
    return {'days': days, 'second_try_passes': total, 'failures': sum(fails.values()), 'runs_with_one': len(whens),
            'gate_runs': gate_runs, 'per_gate_run': round(total / gate_runs, 2) if gate_runs else None,
            'worst': [[item, count, fails[item]] for item, count in worst]}


def timing(ledger, commit, repo, tools):
    """The last five timing verdicts, and timing-verdict.py's own answer for `commit`: does a FAILED stand?"""
    ledger, tool = Path(ledger), Path(tools) / 'timing-verdict.py'
    if not ledger.is_file():
        raise NotMeasured(f'no file {short(ledger)}')
    if not tool.is_file():
        raise NotMeasured(f'no {short(tool)}')
    spec = importlib.util.spec_from_file_location('timing_verdict', tool)
    verdicts = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(verdicts)
    last = [{'when': row['when'], 'commit': row['commit'][:7], 'verdict': row['verdict'], 'load': row['load']}
            for row in verdicts.rows(ledger)[-5:]]
    fine, text = verdicts.check(ledger, commit, Path(repo))
    said = text.split('\n')[0]
    return {'last': last, 'failed_stands': not fine, 'says': said.split('): ')[0] + ')' if '): ' in said else said}


# MARK: Repairs, lanes, trials, tasks

VERSION_TITLE = re.compile(r'^(\d+)\.(\d+)(?:\.(\d+))? \((\d+)\)$')
LAND_TITLE = re.compile(r'^Land (\S+) on main$')
REPAIR_STARTS = ('fix', 'repair', 'freez', 'crash', 'hotfix', 'revert', 'regress')
REPAIR_WORDS = {'bug', 'bugs', 'hang', 'hangs', 'finding', 'findings', 'leftover', 'leftovers', 'speed'}


def named_a_repair(lane):
    words = [word for word in re.split(r'[^a-z0-9]+', (lane or '').lower()) if word]
    return any(word.startswith(REPAIR_STARTS) or word in REPAIR_WORDS for word in words)


def repair_share(repo, ref='origin/main', last=10):
    """The last releases on `ref`, each with its lane, whether that lane is named a repair, and whether it is a patch release."""
    titles = git_or_not(repo, 'log', '--first-parent', '--format=%s', '-n', '1500', ref).splitlines()
    found = []  # newest first
    for n, title in enumerate(titles):
        m = VERSION_TITLE.match(title)
        if not m:
            continue
        lane = None
        for under in titles[n + 1:]:
            if VERSION_TITLE.match(under):
                break
            landed = LAND_TITLE.match(under)
            if landed:
                lane = landed.group(1).split('/', 1)[-1]
                break
        found.append({'version': (int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)), 'build': int(m.group(4)), 'lane': lane})
        if len(found) > last:
            break
    if not found:
        raise NotMeasured(f'no release commits on {ref}')
    rows = []
    for n, release in enumerate(found[:last]):
        before = found[n + 1]['version'] if n + 1 < len(found) else None
        rows.append({'version': '.'.join(map(str, release['version'])), 'build': release['build'], 'lane': release['lane'],
                     'repair': named_a_repair(release['lane']), 'patch': release['version'][2] > 0 or release['version'] == before})
    rows.reverse()
    repairs = [row['lane'] for row in rows if row['repair']]
    patches = sum(1 for row in rows if row['patch'])
    return {'releases': len(rows), 'repairs': len(repairs), 'repair_share': len(repairs) / len(rows), 'repair_lanes': repairs,
            'patch_releases': patches, 'patch_share': patches / len(rows), 'list': rows}


def pitch_status(text):
    """A pitch's current status, as (what it says first, the whole paragraph).

    What it says first is the bold words its first "Status:" opens with, or else its first
    sentence, without what it said before ("; before that: …"): the rest of the paragraph is
    reviews, dates and quotes, where "built" and "landed" mean other things.
    """
    m = re.search(r'Status:(.*?)(?:\n\s*\n|\Z)', text, re.S)
    if not m:
        return None, ''
    whole = ' '.join(m.group(1).split())
    now = whole.split('; before that')[0]
    bold = re.match(r'\*\*(.+?)\*\*', now)
    return (bold.group(1) if bold else re.split(r'\.(?:\s|$)', now, maxsplit=1)[0]), whole


def says_built_not_landed(head):
    low = (head or '').lower()
    if re.search(r'\bnot landed\b', low):
        return True
    if re.search(r'\b(landed|shipped|dropped|released)\b', low):
        return False
    return bool(re.search(r'\bbuilt\b|\bwaiting\b|\bready to land\b|\bready for the merger\b', low))


def open_lanes(repo, lanes_dir, now=None, ref='origin/main', remote='origin'):
    now = now or datetime.now()
    tips = {}
    for line in git_or_not(repo, 'for-each-ref', '--format=%(refname:short)\t%(committerdate:unix)', f'refs/remotes/{remote}').splitlines():
        name, _, stamp = line.partition('\t')
        tips[name] = int(stamp) if stamp.isdigit() else None
    prefix = f'{remote}/'
    not_merged = [name[len(prefix):] for name in
                  git_or_not(repo, 'for-each-ref', '--no-merged', ref, '--format=%(refname:short)', f'refs/remotes/{remote}').split()
                  if name.startswith(prefix) and name != f'{remote}/HEAD']
    unmerged = sorted(name for name in not_merged if not name.startswith('friend/'))
    worktrees = sum(1 for line in git_or_not(repo, 'worktree', 'list', '--porcelain').splitlines() if line.startswith('worktree '))
    built = []
    lanes_dir = Path(lanes_dir)
    for pitch in sorted(lanes_dir.glob('*.md')) if lanes_dir.is_dir() else []:
        if pitch.name == 'TEMPLATE.md':
            continue
        head, whole = pitch_status(pitch.read_text(errors='replace'))
        if not says_built_not_landed(head):
            continue
        named = re.search(r'claude/[A-Za-z0-9._-]+', whole)
        branch = named.group(0).rstrip('.') if named else f'claude/{pitch.stem}'
        row = {'name': pitch.stem, 'branch': branch, 'state': 'no branch', 'hours': None}
        if branch in unmerged:
            tip = tips.get(prefix + branch)
            row.update(state='waiting', hours=int((now - datetime.fromtimestamp(tip)).total_seconds() // 3600) if tip else None)
        elif prefix + branch in tips:
            row['state'] = 'in main'
        built.append(row)
    return {'unmerged_branches': len(unmerged), 'unmerged': unmerged, 'tori_left_out': len(not_merged) - len(unmerged),
            'worktrees': max(worktrees - 1, 0), 'pitches': lanes_dir.is_dir(), 'built_not_landed': built}


def trials(path, today=None):
    """docs/trials.md's table; None when there is no trial list yet."""
    path = Path(path)
    if not path.is_file():
        return None
    today = today or date.today()
    on_trial, past, no_counter, seen = 0, [], 0, False
    for line in path.read_text(errors='replace').splitlines():
        line = line.strip()
        if not (line.startswith('|') and line.endswith('|') and len(line) > 1):
            continue
        cells = [cell.strip() for cell in line[1:-1].split('|')]
        if len(cells) < 6:
            continue
        if cells[0].lower().startswith('decision'):
            seen = True
            continue
        if not seen or set(cells[0]) <= set('-: ') or cells[5]:
            continue
        on_trial += 1
        no_counter += not cells[3] or cells[3].lower().startswith('none')
        try:
            if date.fromisoformat(cells[4]) < today:
                past.append(cells[0])
        except ValueError:
            pass
    if not seen:
        raise NotMeasured(f'no trial table in {short(path)}')
    return {'on_trial': on_trial, 'past_date': past, 'no_counter': no_counter}


def trial_names(names):
    """Rows by what they are under: 'decisions 234, 235, lane journal'."""
    numbers, lanes = [name for name in names if name.isdigit()], [name for name in names if not name.isdigit()]
    said = [f"decision{'s' if len(numbers) > 1 else ''} {', '.join(numbers)}"] if numbers else []
    return ', '.join(said + lanes)


def tasks_command(home=None):
    return [sys.executable, '-I', str(Path(home or HOME) / 'Library/Application Support/TaskTracker/Agent/tools/cli.py'), 'context', TASK_PLACE]


def open_tasks(command, timeout=TASKS_TIMEOUT):
    """The open tasks on the project's page in the task tracker: the count, and nothing else of the answer."""
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise NotMeasured(f"the task tracker didn't answer in {timeout:g} s") from None
    except OSError:
        raise NotMeasured("The task tracker's tool couldn't be started") from None
    if done.returncode != 0:
        raise NotMeasured(f"the task tracker's tool ended with {done.returncode}")
    try:
        answer = json.loads(done.stdout)
        count = answer.get('counts', {}).get('openTasks')
        return int(count if count is not None else answer['tasks']['total'])
    except (ValueError, KeyError, TypeError, AttributeError):
        raise NotMeasured("The task tracker's answer had no count") from None


# MARK: The triggers

def measured(result, key):
    value = result.get(key)
    return value if isinstance(value, dict) and 'not_measured' not in value else None


def percent(share):
    return f'{share * 100:.0f}%'


def triggers(result):
    """One line for each trigger that is true, saying the number and what happens next."""
    lines = []
    r = measured(result, 'repairs')
    if r and r['repair_share'] > REPAIR_SHARE_LIMIT:
        lines.append(f"repairs: {r['repairs']} of the last {r['releases']} releases ({percent(r['repair_share'])}, over {percent(REPAIR_SHARE_LIMIT)}) "
                     '→ the next lane is a cool-down: fixes and removals only')
    landed = measured(result, 'landings')
    said = []
    for tier, gate in (landed or {}).get('gates', {}).items():
        if gate['runs'] < GATE_MIN_RUNS:
            continue
        mine = []
        if gate['pass_rate'] < GATE_PASS_LIMIT:
            mine.append(f"{gate['passed']} of {gate['runs']} runs passed ({percent(gate['pass_rate'])}, under {percent(GATE_PASS_LIMIT)})")
        if gate['median_minutes'] is not None and gate['median_minutes'] > GATE_MINUTES_LIMIT:
            mine.append(f"median {gate['median_minutes']:g} min (over {GATE_MINUTES_LIMIT})")
        if mine:
            said.append(f"{tier} tier: {', '.join(mine)}")
    if said:
        lines.append(f"landing gate, {'; '.join(said)}, last {landed.get('days', WINDOW_DAYS)} days → the next lane fixes the gate")
    t = measured(result, 'trials')
    if t and t['past_date']:
        lines.append(f"trials past their date: {len(t['past_date'])} ({trial_names(t['past_date'])}) "
                     "→ keep, change or remove: the author's answer")
    tasks = result.get('open_tasks')
    if isinstance(tasks, int) and tasks > TASKS_LIMIT:
        lines.append(f'open tasks: {tasks} (over {TASKS_LIMIT}) → a triage session before any new lane')
    s = measured(result, 'session_start')
    if s and s['tokens_estimate'] > TOKENS_LIMIT:
        lines.append(f"a fresh chat loads about {s['tokens_estimate']:,} tokens of instructions (over {TOKENS_LIMIT:,}) → a gardening session")
    lanes = measured(result, 'lanes')
    if lanes:
        mine = []
        late = [row for row in lanes['built_not_landed'] if row['state'] == 'waiting' and (row['hours'] or 0) > WAITING_HOURS_LIMIT]
        if late:
            mine.append(', '.join(f"{row['name']} built and not landed for {row['hours']} hours" for row in late[:3])
                        + (f' and {len(late) - 3} more' if len(late) > 3 else '') + f' (over {WAITING_HOURS_LIMIT})')
        if lanes['unmerged_branches'] > UNMERGED_LIMIT:
            mine.append(f"{lanes['unmerged_branches']} unmerged branches (over {UNMERGED_LIMIT})")
        if mine:
            lines.append(f"lanes: {'; '.join(mine)} → land or drop before starting another")
    return lines


# MARK: The command

NAMES = {'session_start': 'what a fresh chat loads', 'releases': 'releases', 'reviews': 'reviews', 'rules': 'reliability rules',
         'landings': 'landing gate', 'hand_gates': 'by-hand gate runs', 'second_tries': 'second-try passes',
         'timing': 'timing verdicts', 'repairs': 'repairs', 'lanes': 'open lanes', 'trials': 'trials', 'open_tasks': 'open tasks'}
FOR_TRIGGERS = ('session_start', 'landings', 'repairs', 'lanes', 'trials')


def measure(root=None, home=None, local=None, now=None, tasks=False, only=None):
    """Every number, each on its own: one that can't be had is {'not_measured': why}, never an error."""
    root, home = Path(root or ROOT), Path(home or HOME)
    local = Path(local) if local else main_checkout(root) / '.local'
    now = now or datetime.now()
    result = {}

    def take(key, work):
        if only and key not in only:
            return
        try:
            result[key] = work()
        except NotMeasured as why:
            result[key] = {'not_measured': str(why)}
        except Exception as why:  # a number is never worth failing a landing for
            result[key] = {'not_measured': type(why).__name__}

    def gate_runs():
        landed, by_hand = measured(result, 'landings'), measured(result, 'hand_gates')
        return (sum(gate['passed'] + gate['failed'] for gate in landed['gates'].values()) if landed else 0) + (by_hand['with_report'] if by_hand else 0)

    take('session_start', lambda: session_start(root, home))
    take('releases', lambda: releases(root))
    take('reviews', lambda: reviews(local))
    take('rules', lambda: rules_in_prose(root))
    take('landings', lambda: landings(local / 'land', now=now))
    take('hand_gates', lambda: hand_gates(local / 'release-gate', now=now))
    take('second_tries', lambda: second_tries(local / 'release-gate/flaky.tsv', gate_runs(), now=now))
    take('timing', lambda: timing(local / 'timing/verdicts.tsv', git_or_not(root, 'rev-parse', 'origin/main').strip(), root, root / 'native/tools'))
    take('repairs', lambda: repair_share(root))
    take('lanes', lambda: open_lanes(root, root / 'docs/lanes', now=now))
    take('trials', lambda: trials(root / 'docs/trials.md', today=now.date()))
    if tasks:
        take('open_tasks', lambda: open_tasks(tasks_command(home)))
    result['triggers'] = triggers(result)
    return result


def not_measured(result, keys=None):
    return [f"not measured: {NAMES[key]} ({value['not_measured']})" for key, value in result.items()
            if isinstance(value, dict) and 'not_measured' in value and (keys is None or key in keys)]


def plural(count, word, many=None):
    return f'{count} {word}' if count == 1 else f'{count} {many or word + "s"}'


def table(result):
    lines = []
    s = measured(result, 'session_start')
    if s:
        lines.append(f"Fresh chat loads {s['bytes']:,} bytes of instructions (about {s['tokens_estimate']:,} tokens), plus the harness:")
        lines += [f'  {size:>8,}  {name}' for name, size in s['files'].items()]
    r = measured(result, 'releases')
    if r:
        lines.append(f"Native releases: {r['versions']} versions in project.yml to {r['latest']}, {r['patch_releases']} of them patch releases; "
                     f"{len(r['install_tags'])} install tags ({', '.join(r['install_tags'][-3:]) or 'none'})")
    found = result.get('reviews')
    if isinstance(found, dict) and 'not_measured' not in found:
        lines.append(f'Codex reviews in .local/reviews: {len(found)}')
        lines += [f"  {name}: P0 {v['P0']}, P1 {v['P1']}, {v['verdict']}" for name, v in found.items()]
    q = measured(result, 'rules')
    if q:
        lines.append(f"Reliability rules written as 'Rule:' in the log: {q['rule_lines_in_reliability_log']}; "
                     f"source guard tests: {q['source_guard_tests']}")

    landed = measured(result, 'landings')
    if landed:
        days = landed['days']
        took = f", median {landed['median_minutes_to_land']:g} min to land" if landed['median_minutes_to_land'] is not None else ''
        lines.append(f"Landings, last {days} days: {plural(landed['runs'], 'run')} of land.sh, {landed['landed']} landed, "
                     f"{landed['not_landed']} not landed, {landed['unfinished'] + landed['not_pushed']} unfinished or not pushed{took}")
        for tier, gate in landed['gates'].items():
            took = f", median {gate['median_minutes']:g} min" if gate['median_minutes'] is not None else ''
            lines.append(f"Landing gate, {tier} tier, last {days} days: {plural(gate['runs'], 'run')}, {gate['passed']} passed ({percent(gate['pass_rate'])}){took}"
                         f" ({gate['failed']} failed, {gate['stopped']} stopped)")
            more = landed['gate_detail'][tier]
            said = ', '.join(f'{why} {count}' for why, count in sorted(more['not_passed'].items(), key=lambda row: (-row[1], row[0])))
            lines.append(f"  {plural(more['fresh']['runs'], 'fresh run')}, {more['fresh']['passed']} passed; {more['resumed']['runs']} resumed from an earlier gate, "
                         f"{more['resumed']['passed']} passed" + (f'. Not passed, by what the logs say (a run can be in two): {said}' if said else ''))
        if not landed['gates']:
            lines.append(f'Landing gate, last {days} days: no run with a verdict')
        if landed['gate_unfinished']:
            lines.append(f"  {plural(landed['gate_unfinished'], 'gate')} began and left no verdict (running now, or stopped by hand)")
    h = measured(result, 'hand_gates')
    if h:
        lines.append(f"By-hand gate runs, last {h['days']} days: {h['runs']} ({h['passed']} passed, {h['partial']} partial runs passed, "
                     f"{h['failed']} failed, {h['stopped']} stopped, {h['no_verdict']} without a verdict)")
    f = measured(result, 'second_tries')
    if f:
        rate = f" ({f['per_gate_run']:g} a run)" if f['per_gate_run'] is not None else ''
        lines.append(f"Second-try passes: {f['second_try_passes']} in {plural(f['gate_runs'], 'gate run')}{rate}, last {f['days']} days; "
                     f"{f['failures']} failures; {plural(f['runs_with_one'], 'run')} had either")
        lines += [f'  {count:>3} second-try passes, {fails} failures: {item}' for item, count, fails in f['worst']]
    t = measured(result, 'timing')
    if t:
        lines.append(f"Timing verdicts: {'an uncleared FAILED stands' if t['failed_stands'] else 'no uncleared FAILED'} ({t['says']}); the last {len(t['last'])}:")
        lines += [f"  {row['when'][:16].replace('T', ' ')}  {row['commit']}  {row['verdict']}{'  load ' + row['load'] if row['load'] else ''}" for row in t['last']]
    p = measured(result, 'repairs')
    if p:
        n = p['releases']
        lines.append(f"Repairs: {p['repairs']} of the last {plural(n, 'release')} ({percent(p['repair_share'])}) by the lane's name"
                     f"{' (' + ', '.join(p['repair_lanes']) + ')' if p['repair_lanes'] else ''}; "
                     f"patch releases (a new build under an unchanged version, or Z > 0): {p['patch_releases']} of {n} ({percent(p['patch_share'])})")
    lanes = measured(result, 'lanes')
    if lanes:
        lines.append(f"Open lanes: {plural(lanes['unmerged_branches'], 'unmerged branch', 'unmerged branches')} on origin "
                     f"(friend/* left out: {lanes['tori_left_out']}); {plural(lanes['worktrees'], 'worktree')} besides the main checkout")
        if lanes['unmerged']:
            lines.append(f"  {', '.join(lanes['unmerged'])}")
        built = lanes['built_not_landed']
        groups = {state: [row for row in built if row['state'] == state] for state in ('waiting', 'in main', 'no branch')}
        lines.append(f"Pitches that say built and not landed: {len(built)}" if lanes['pitches'] else 'Pitches: no docs/lanes folder')
        if groups['waiting']:
            lines.append('  waiting on an unmerged branch: ' + ', '.join(f"{row['name']} ({row['hours']} h)" for row in groups['waiting']))
        if groups['in main']:
            lines.append('  their branch is already in main (the status was never updated): ' + ', '.join(row['name'] for row in groups['in main']))
        if groups['no branch']:
            lines.append("  no branch on origin (can't be told): " + ', '.join(row['name'] for row in groups['no branch']))
    if 'trials' in result and result['trials'] is None:
        lines.append('Trials: no trial list yet')
    trial = measured(result, 'trials')
    if trial:
        late = f" ({trial_names(trial['past_date'])})" if trial['past_date'] else ''
        lines.append(f"Trials: {trial['on_trial']} on trial, {len(trial['past_date'])} past their date without an outcome{late}, {trial['no_counter']} with no counter")
    if isinstance(result.get('open_tasks'), int):
        lines.append(f"Open tasks in the task tracker › Words of Life: {result['open_tasks']}")
    lines += not_measured(result)
    if result.get('triggers'):
        lines.append('Triggers:')
        lines += [f'  {line}' for line in result['triggers']]
    else:
        lines.append('Triggers: none is true')
    return lines


def main(argv=None, root=None, home=None, local=None, now=None):
    argv = sys.argv[1:] if argv is None else argv
    try:
        if hasattr(sys.stdout, 'reconfigure'):
            sys.stdout.reconfigure(errors='replace')  # a terminal that can't show an arrow still gets the line
        only_triggers = '--triggers' in argv
        result = measure(root, home, local, now, tasks='--tasks' in argv,
                         only=FOR_TRIGGERS + ('open_tasks',) if only_triggers else None)
        if '--json' in argv:
            print(json.dumps(result, indent=1))
        elif only_triggers:
            for line in result['triggers'] + not_measured(result):
                print(line)
        else:
            print('\n'.join(table(result)))
    except Exception as why:  # never the caller's problem
        print(f'not measured: the numbers to watch ({type(why).__name__})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
