"""The numbers to watch and the triggers they fire (scripts/team_metrics.py).

Since 2026-12-02 each periodic check fires from a number, not a calendar, and land.sh prints the
triggers at every landing. So every number is computed here from small fixture folders and a
fixture git history made in a temporary folder, never from this Mac's .local; the triggers are
tried at their boundaries (exactly 30%, 90%, 20 minutes, 120 tasks, 25,000 tokens, 48 hours and
five branches do not fire); and a missing folder is a line "not measured", never an error.
"""

import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from datetime import date, datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
import team_metrics as tm  # noqa: E402

NOW = datetime(2026, 12, 5, 18, 0, 0)
TOOLS = ROOT / 'native' / 'tools'


def write(path: Path, text: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return path


def git(repo: Path, *args: str, when: datetime | None = None) -> str:
    env = dict(os.environ, GIT_CONFIG_GLOBAL='/dev/null', GIT_CONFIG_SYSTEM='/dev/null')
    if when:
        env['GIT_AUTHOR_DATE'] = env['GIT_COMMITTER_DATE'] = when.strftime('%Y-%m-%dT%H:%M:%S')
    done = subprocess.run(['git', '-C', str(repo), '-c', 'user.name=t', '-c', 'user.email=t@example.com',
                           '-c', 'commit.gpgsign=false', *args], capture_output=True, text=True, env=env)
    assert done.returncode == 0, done.stderr
    return done.stdout.strip()


def commit(repo: Path, title: str, when: datetime | None = None) -> str:
    git(repo, 'commit', '-q', '--allow-empty', '-m', title, when=when)
    return git(repo, 'rev-parse', 'HEAD')


def new_repo(folder: Path) -> Path:
    folder.mkdir(parents=True, exist_ok=True)
    git(folder, 'init', '-q', '-b', 'main')
    return folder


def land_log(land: Path, name: str, lines: list[str]) -> None:
    write(land / name / 'land.log', '\n'.join(lines) + '\n')


GATE_START = '10:00:10 release gate (log: /somewhere/gate)'


def passed(minutes: int) -> list[str]:
    return ['10:00:00 landing claude/x: 3 files changed; native: yes, Python: yes', GATE_START,
            f'10:{minutes:02d}:10 results in /somewhere/gate ({minutes} min)', f'10:{minutes:02d}:10 RELEASE GATE PASSED',
            f'10:{minutes:02d}:20 LANDED claude/x as abc1234 on main in {minutes + 1} min; release with: bash native/tools/release.sh']


def failed(minutes: int) -> list[str]:
    return ['10:00:00 landing claude/x: 3 files changed; native: yes, Python: yes', GATE_START,
            'SomeUITests    hooks    FAIL    0    1    0    548    attempt 1: 0 passed, 1 failed, 0 skipped;',
            f'10:{minutes:02d}:10 results in /somewhere/gate ({minutes} min)', f'10:{minutes:02d}:10 RELEASE GATE FAILED',
            f'10:{minutes:02d}:20 NOT LANDED: checks failed (logs in /somewhere); main is unchanged']


class LandingsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.land = Path(self.tmp.name) / 'land'
        self.land.mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def test_gate_runs_pass_rate_and_median_come_from_the_land_logs_of_the_last_fourteen_days(self):
        land_log(self.land, '20261205-100000-claude-a', passed(11))
        land_log(self.land, '20261204-100000-claude-b', passed(31))
        land_log(self.land, '20261203-100000-claude-c', failed(70))
        land_log(self.land, '20261101-100000-claude-old', failed(90))  # before the window
        got = tm.landings(self.land, days=14, now=NOW)
        gate = got['gates']['full']
        self.assertEqual((gate['runs'], gate['passed'], gate['failed'], gate['stopped']), (3, 2, 1, 0))
        self.assertAlmostEqual(gate['pass_rate'], 2 / 3)
        self.assertEqual(gate['median_minutes'], 31)
        self.assertEqual((got['runs'], got['landed'], got['not_landed']), (3, 2, 1))
        self.assertEqual(got['median_minutes_to_land'], 22)  # 12 and 32

    def test_a_stopped_gate_is_a_run_that_did_not_pass_timed_from_its_own_lines(self):
        land_log(self.land, '20261205-160537-claude-fast-lane', [
            '16:05:40 landing claude/fast-lane: 22 files changed; native: yes, Python: yes',
            '16:05:41 release gate, the smoke tier (quick track) (log: /somewhere/gate)',
            "16:16:02 GATE STOPPED: couldn't create and boot a simulator",
            '16:16:02 NOT LANDED: checks failed (logs in /somewhere); main is unchanged'])
        got = tm.landings(self.land, now=NOW)
        self.assertNotIn('full', got['gates'])
        smoke = got['gates']['smoke']
        self.assertEqual((smoke['runs'], smoke['passed'], smoke['stopped']), (1, 0, 1))
        self.assertEqual(smoke['median_minutes'], 10)

    def test_fresh_and_resumed_runs_and_why_the_rest_did_not_pass_are_said_under_an_unchanged_headline(self):
        # 2026-12-12: 31 of 67 mixed 15 resumed runs with fresh ones, and a stopped gate with a failed test.
        resuming = '10:00:05 resuming from 20261204-x: what passed there, on these app inputs, isn\'t run again'
        stopped = lambda why: [passed(1)[0], GATE_START, f'10:20:10 GATE STOPPED: {why}', '10:20:20 NOT LANDED: checks failed']
        land_log(self.land, '20261205-100000-claude-a', passed(11))
        land_log(self.land, '20261205-110000-claude-b', [passed(9)[0], resuming, *passed(9)[1:]])
        land_log(self.land, '20261204-100000-claude-c', [failed(70)[0], resuming, *failed(70)[1:]])
        land_log(self.land, '20261204-110000-claude-d', stopped("couldn't create and boot a simulator"))
        land_log(self.land, '20261204-120000-claude-e', stopped('a build failed: hooks FAILED (build-hooks.log) '))
        land_log(self.land, '20261204-130000-claude-f', failed(70))
        write(self.land / '20261204-130000-claude-f/gate-run.log', '\n'.join([
            '10:30:00 why: hooks SomeUITests, try 1: its tests ended (status 65) after 60 s; load 12.50',
            '10:40:00 why: hooks SomeUITests, try 2: stopped at its 600 s limit; load 88.10',
            '10:41:00 why: hooks FineUITests, try 1: stopped at its 600 s limit; load 88.10',
            'Mac logic suite          Debug    FAIL           4057  1  37  596',
            'SomeUITests              hooks    FAIL           0     1  0   1153  attempt 1: 0 passed',
            'FineUITests              hooks    PASS on rerun  1     0  0   100   attempt 1: 0 passed, then FAIL was his word',
            '11:10:10 RELEASE GATE FAILED']) + '\n')
        land_log(self.land, '20261204-140000-claude-g', stopped("the QA study couldn't be copied whole"))
        got = tm.landings(self.land, now=NOW)
        gate, detail = got['gates']['full'], got['gate_detail']['full']
        self.assertEqual((gate['runs'], gate['passed'], gate['failed'], gate['stopped']), (7, 2, 2, 3), "the headline counts what it always has")
        self.assertEqual(detail['fresh'], {'runs': 5, 'passed': 1})
        self.assertEqual(detail['resumed'], {'runs': 2, 'passed': 1})
        self.assertEqual(detail['not_passed'], {'no simulator': 1, 'a build failed': 1, 'the Mac suite': 1, 'an iPad item': 2,
                                                'stopped at its time limit': 1, 'stopped for something else': 1})
        lines = tm.table({'landings': got})
        headline = next(n for n, line in enumerate(lines) if line.startswith('Landing gate, full tier, last 14 days: 7 runs, 2 passed (29%)'))
        self.assertEqual(lines[headline + 1], '  5 fresh runs, 1 passed; 2 resumed from an earlier gate, 1 passed. Not passed, by what the logs say (a run can be '
                         'in two): an iPad item 2, a build failed 1, no simulator 1, stopped at its time limit 1, stopped for something else 1, the Mac suite 1')
        self.assertEqual(tm.GATE_PASS_LIMIT, 0.90)

    def test_a_run_whose_log_names_nothing_says_so(self):
        land_log(self.land, '20261205-100000-claude-a', [passed(1)[0], GATE_START, '10:20:10 RELEASE GATE FAILED'])
        detail = tm.landings(self.land, now=NOW)['gate_detail']['full']
        self.assertEqual(detail['not_passed'], {'not said': 1})

    def test_a_landing_without_a_gate_and_one_still_running_are_counted_apart(self):
        land_log(self.land, '20261205-140151-claude-docs', [
            '14:01:52 landing claude/docs: 6 files changed; native: no, Python: no',
            '14:01:53 LANDED claude/docs as 73c5d11 on main in 0 min; release with: bash native/tools/release.sh'])
        land_log(self.land, '20261205-135916-claude-conflict', [
            "13:59:17 NOT LANDED: claude/conflict doesn't merge cleanly onto main: merge origin/main into it"])
        land_log(self.land, '20261205-172741-claude-running', [
            '17:27:42 landing claude/running: 22 files changed; native: yes, Python: yes', GATE_START])
        (self.land / 'scroll-pens.log').write_text('not a landing folder\n')
        got = tm.landings(self.land, now=NOW)
        self.assertEqual((got['runs'], got['landed'], got['not_landed'], got['unfinished']), (3, 1, 1, 1))
        self.assertEqual(got['gates'], {})
        self.assertEqual(got['gate_unfinished'], 1)

    def test_a_missing_folder_is_not_measured(self):
        with self.assertRaises(tm.NotMeasured):
            tm.landings(self.land / 'nowhere', now=NOW)


class HandGatesTests(unittest.TestCase):
    def test_by_hand_runs_are_read_from_each_gate_log(self):
        with tempfile.TemporaryDirectory() as tmp:
            gates = Path(tmp)
            write(gates / 'a' / 'gate.log', '10:00:00 building\n10:12:00 results in /x/a (12 min)\n10:12:00 RELEASE GATE PASSED\n')
            write(gates / 'b' / 'gate.log', '10:00:00 building\n10:30:00 results in /x/b (30 min)\n10:30:00 RELEASE GATE FAILED\n')
            write(gates / 'c' / 'gate.log', '10:00:00 building\n10:05:00 results in /x/c (5 min)\n10:05:00 PARTIAL RUN PASSED (not a gate pass: steps hooks)\n')
            write(gates / 'd' / 'gate.log', '10:00:00 building\n10:01:00 GATE STOPPED: WOL_GATE_ONLY matched nothing\n')
            old = write(gates / 'old' / 'gate.log', '10:00:00 results in /x/old (9 min)\n10:00:00 RELEASE GATE PASSED\n')
            long_ago = (NOW - timedelta(days=30)).timestamp()
            os.utime(old, (long_ago, long_ago))
            for name in 'abcd':
                recent = (NOW - timedelta(days=1)).timestamp()
                os.utime(gates / name / 'gate.log', (recent, recent))
            write(gates / 'flaky.tsv', '')
            got = tm.hand_gates(gates, days=14, now=NOW)
        self.assertEqual((got['runs'], got['passed'], got['partial'], got['failed'], got['stopped']), (4, 1, 1, 1, 1))
        self.assertEqual(got['with_report'], 3)

    def test_a_missing_folder_is_not_measured(self):
        with self.assertRaises(tm.NotMeasured):
            tm.hand_gates(Path('/nonexistent/release-gate'), now=NOW)


class SecondTriesTests(unittest.TestCase):
    def test_second_try_passes_per_gate_run_and_the_five_worst_items(self):
        rows = []
        for item, reruns, fails in (('A (hooks)', 6, 1), ('B (hooks)', 5, 0), ('C (release)', 4, 0), ('D (hooks)', 3, 2),
                                    ('E (hooks)', 2, 0), ('F (hooks)', 1, 0)):
            for n in range(reruns):
                rows.append(f'2026-12-0{1 + n % 4}T10:0{n}:00-08:00\tabc\t{item}\tPASS on rerun')
            for n in range(fails):
                rows.append(f'2026-12-04T11:0{n}:00-08:00\tabc\t{item}\tFAIL')
        rows.append('2026-11-01T10:00:00-07:00\tabc\tA (hooks)\tPASS on rerun')  # before the window
        with tempfile.TemporaryDirectory() as tmp:
            ledger = write(Path(tmp) / 'flaky.tsv', '\n'.join(rows) + '\n')
            got = tm.second_tries(ledger, gate_runs=14, days=14, now=NOW)
        self.assertEqual((got['second_try_passes'], got['failures'], got['gate_runs']), (21, 3, 14))
        self.assertEqual(got['per_gate_run'], 1.5)
        self.assertEqual([row[0] for row in got['worst']], ['A (hooks)', 'B (hooks)', 'C (release)', 'D (hooks)', 'E (hooks)'])
        self.assertEqual(got['worst'][3], ['D (hooks)', 3, 2])

    def test_no_gate_runs_gives_no_rate_and_a_missing_ledger_is_not_measured(self):
        with tempfile.TemporaryDirectory() as tmp:
            ledger = write(Path(tmp) / 'flaky.tsv', '2026-12-04T11:00:00-08:00\tabc\tA (hooks)\tPASS on rerun\n')
            self.assertIsNone(tm.second_tries(ledger, gate_runs=0, now=NOW)['per_gate_run'])
            with self.assertRaises(tm.NotMeasured):
                tm.second_tries(Path(tmp) / 'none.tsv', gate_runs=3, now=NOW)


class GitFixture(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.repo = new_repo(Path(cls.tmp.name) / 'repo')

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()


class TimingTests(GitFixture):
    def test_the_last_five_verdicts_and_whether_a_failed_one_stands(self):
        first = commit(self.repo, 'one')
        second = commit(self.repo, 'two')
        third = commit(self.repo, 'three')
        ledger = Path(self.tmp.name) / 'verdicts.tsv'
        rows = [f'2026-12-0{n}T10:00:00-08:00\t{first}\tPASSED\t3.0 to 4.0\t' for n in range(1, 5)]
        rows.append(f'2026-12-05T10:00:00-08:00\t{second}\tFAILED\t23.85 to 17.81\tSpeedUITests: attempt 1: 7 passed, 1 failed')
        ledger.write_text('\n'.join(rows) + '\n')
        got = tm.timing(ledger, third, self.repo, TOOLS)
        self.assertTrue(got['failed_stands'])
        self.assertEqual(len(got['last']), 5)
        self.assertEqual(got['last'][-1], {'when': '2026-12-05T10:00:00-08:00', 'commit': second[:7], 'verdict': 'FAILED', 'load': '23.85 to 17.81'})
        self.assertNotIn('SpeedUITests', json.dumps(got))  # the notes stay in the ledger

        with ledger.open('a') as out:
            out.write(f'2026-12-05T12:00:00-08:00\t{third}\tACCEPTED\t\tTheAuthor: the Mac was swamped\n')
        got = tm.timing(ledger, third, self.repo, TOOLS)
        self.assertFalse(got['failed_stands'])
        self.assertEqual(len(got['last']), 5)
        self.assertNotIn('swamped', json.dumps(got))

    def test_a_missing_ledger_is_not_measured(self):
        with self.assertRaises(tm.NotMeasured):
            tm.timing(Path(self.tmp.name) / 'none.tsv', 'abc', self.repo, TOOLS)


class RepairShareTests(unittest.TestCase):
    def history(self, releases: list[tuple[str, list[str]]]) -> Path:
        """A main whose releases are (version title, the branches landed before it, oldest first)."""
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        repo = new_repo(Path(self.tmp.name) / 'repo')
        commit(repo, 'the first commit')
        for title, branches in releases:
            for branch in branches:
                commit(repo, f'Land {branch} on main')
            commit(repo, title)
        git(repo, 'update-ref', 'refs/remotes/origin/main', 'HEAD')
        return repo

    def test_a_repair_is_a_release_whose_own_lane_is_named_as_a_fix(self):
        repo = self.history([
            ('0.1.0 (1)', ['claude/reader']),
            ('0.2.0 (2)', ['claude/journal']),
            ('0.2.0 (3)', ['claude/docs-only', 'claude/ipad-freezes-ba9ad3']),  # the lane under the version commit
            ('0.3.0 (4)', ['claude/library-fixes', 'claude/exchange']),          # a fix landed, but the release is exchange's
            ('0.3.1 (5)', ['claude/old-findings']),
            ('0.4.0 (6)', ['worktree-map-levels']),
            ('0.4.0 (7)', ['claude/changes-to-hangar']),                         # "hang" and "fix" inside other words
            ('0.5.0 (8)', ['claude/speed-audit-3']),
            ('0.6.0 (9)', ['claude/gate-repair']),
            ('0.7.0 (10)', ['claude/prefix-tree']),
            ('0.8.0 (11)', ['claude/sermon-box']),
        ])
        got = tm.repair_share(repo, 'origin/main', last=10)
        self.assertEqual(got['releases'], 10)
        self.assertEqual(got['repair_lanes'], ['ipad-freezes-ba9ad3', 'old-findings', 'speed-audit-3', 'gate-repair'])
        self.assertEqual((got['repairs'], got['repair_share']), (4, 0.4))
        # The patch-release share, labelled as that: a new build under an unchanged version, or Z > 0.
        self.assertEqual((got['patch_releases'], got['patch_share']), (3, 0.3))  # (3), 0.3.1 (5) and (7)
        self.assertEqual(got['list'][-1], {'version': '0.8.0', 'build': 11, 'lane': 'sermon-box', 'repair': False, 'patch': False})

    def test_fewer_than_ten_releases_are_all_counted_and_none_is_not_measured(self):
        repo = self.history([('0.1.0 (1)', ['claude/a']), ('0.1.0 (2)', ['claude/tabs-fixes'])])
        got = tm.repair_share(repo, 'origin/main')
        self.assertEqual((got['releases'], got['repairs'], got['patch_releases']), (2, 1, 1))
        empty = self.history([])
        with self.assertRaises(tm.NotMeasured):
            tm.repair_share(empty, 'origin/main')


class OpenLanesTests(GitFixture):
    def test_unmerged_branches_worktrees_and_pitches_that_say_built(self):
        repo = self.repo
        base = commit(repo, 'main so far', when=NOW - timedelta(days=9))
        refs = {}
        for name, hours in (('claude/waits', 50), ('claude/fresh', 2), ('claude/other', 1), ('friend/android', 900), ('friend/base', 900)):
            git(repo, 'checkout', '-q', '--detach', base)
            refs[name] = commit(repo, f'work on {name}', when=NOW - timedelta(hours=hours))
            git(repo, 'update-ref', f'refs/remotes/origin/{name}', refs[name])
        git(repo, 'checkout', '-q', 'main')
        git(repo, 'update-ref', 'refs/remotes/origin/claude/landed-long-ago', base)
        git(repo, 'update-ref', 'refs/remotes/origin/main', base)
        git(repo, 'worktree', 'add', '-q', '--detach', str(Path(self.tmp.name) / 'tree'), base)
        lanes = Path(self.tmp.name) / 'lanes'
        write(lanes / 'TEMPLATE.md', '# Lane\n\nStatus: **pitch** / **building** / **landed as <sha> in <version>** / **dropped (why)**.\n')
        write(lanes / 'waits.md', '# Lane waits\n\nStatus: **built, waiting to land** (branch `claude/waits`).\n')
        write(lanes / 'fresh.md', '# Lane fresh\n\nStatus: **built** (2026-12-05), waiting for the merger to land it.\n')
        write(lanes / 'stale.md', '# Lane stale\n\nStatus: **built, waiting for the merger** (not landed, not released). Branch\n`claude/landed-long-ago`.\n')
        write(lanes / 'gone.md', '# Lane gone\n\nStatus: **ready to land** (branch `claude/never-pushed`).\n')
        write(lanes / 'done.md', '# Lane done\n\nSome words. Status: **landed** in batch 2 as 0.114.0 (145); before that: **built and reviewed**.\n')
        write(lanes / 'pitch.md', '# Lane pitch\n\nStatus: **pitch, revised after review**.\n')
        write(lanes / 'building.md', '# Lane building\n\nStatus: **building** (the author: "Go: build it"; the first half is\nbuilt and waiting for the second).\n')
        write(lanes / 'plain.md', '# Lane plain\n\nStatus: built on `claude/other` (2026-12-05). Worker: words. It landed nothing yet.\n')
        write(lanes / 'wrapped.md', '# Lane wrapped\n\nStatus: **built in\nits own worktree, waiting to land** on `claude/wrapped`.\n')
        write(lanes / 'old.md', '# Lane old\n\nNo status line at all.\n')
        got = tm.open_lanes(repo, lanes, now=NOW)
        self.assertEqual(got['unmerged'], ['claude/fresh', 'claude/other', 'claude/waits'])
        self.assertEqual((got['unmerged_branches'], got['tori_left_out']), (3, 2))
        self.assertEqual(got['worktrees'], 1)  # besides the main checkout
        built = {row['name']: row for row in got['built_not_landed']}
        self.assertEqual(sorted(built), ['fresh', 'gone', 'plain', 'stale', 'waits', 'wrapped'])
        self.assertEqual((built['plain']['branch'], built['plain']['state'], built['plain']['hours']), ('claude/other', 'waiting', 1))
        self.assertEqual(built['wrapped']['state'], 'no branch')
        self.assertEqual((built['waits']['state'], built['waits']['hours']), ('waiting', 50))
        self.assertEqual((built['fresh']['state'], built['fresh']['hours']), ('waiting', 2))
        self.assertEqual(built['stale']['state'], 'in main')
        self.assertEqual(built['gone']['state'], 'no branch')

    def test_a_folder_that_is_not_a_repository_is_not_measured(self):
        with tempfile.TemporaryDirectory() as tmp, self.assertRaises(tm.NotMeasured):
            tm.open_lanes(Path(tmp), Path(tmp) / 'lanes', now=NOW)


TRIALS = """# Trials

Words before the table.

| Decision | Feature | Landed | Counter | Review by | Outcome |
|---|---|---|---|---|---|
| 234 | Add a Book | 2026-12-01 | none yet | 2026-12-04 | |
| 235 | Read aloud | 2026-12-01 | read-aloud.play | 2026-12-05 | |
| 237 | Zones | 2026-12-02 | zones.add | 2027-01-05 | |
| 238 | All days | 2026-11-02 | | 2026-12-01 | kept |
| 239 | Listen links | 2026-11-02 | listen.open | 2026-12-02 | removed, decision 250 |
"""


class TrialsTests(unittest.TestCase):
    def test_on_trial_past_their_date_and_with_no_counter(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = write(Path(tmp) / 'trials.md', TRIALS)
            got = tm.trials(path, today=date(2026, 12, 5))
            self.assertEqual(got, {'on_trial': 3, 'past_date': ['234'], 'no_counter': 1})  # 235's date is today: not past
            self.assertEqual(tm.trials(path, today=date(2026, 12, 6))['past_date'], ['234', '235'])
            self.assertIsNone(tm.trials(Path(tmp) / 'none.md', today=date(2026, 12, 5)))
            tight = write(Path(tmp) / 'tight.md', '|Decision|Feature|Landed|Counter|Review by|Outcome|\n|---|---|---|---|---|---|\n|300|A thing|2026-11-01|none yet|2026-12-01||\n')
            self.assertEqual(tm.trials(tight, today=date(2026, 12, 5)), {'on_trial': 1, 'past_date': ['300'], 'no_counter': 1})
            with self.assertRaises(tm.NotMeasured):
                tm.trials(write(Path(tmp) / 'prose.md', '# Trials\n\nNo table here.\n'), today=date(2026, 12, 5))
            # A feature with no decision is under its lane (lane paper); the header says so.
            lanes = write(Path(tmp) / 'lanes.md', '| Decision or lane | Feature | Landed | Counter | Review by | Outcome |\n|---|---|---|---|---|---|\n'
                          '| lane journal | The journal | 2026-11-01 | page.journal | 2026-12-01 | |\n| 301 | A thing | 2026-11-01 | a.b | 2026-12-01 | |\n')
            got = tm.trials(lanes, today=date(2026, 12, 5))
            self.assertEqual(got, {'on_trial': 2, 'past_date': ['lane journal', '301'], 'no_counter': 0})
            self.assertIn('trials past their date: 2 (decision 301, lane journal) →', tm.triggers({'trials': got})[0])
            self.assertEqual(tm.trial_names(['1', '2']), 'decisions 1, 2')


class OpenTasksTests(unittest.TestCase):
    def test_the_count_comes_from_the_task_manager_and_nothing_else_is_kept(self):
        answer = json.dumps({'counts': {'openTasks': 118}, 'tasks': {'total': 118, 'items': [{'title': 'a private title'}]}})
        self.assertEqual(tm.open_tasks([sys.executable, '-c', f'print({answer!r})']), 118)

    def test_a_slow_or_failing_task_manager_is_not_measured(self):
        with self.assertRaises(tm.NotMeasured):
            tm.open_tasks([sys.executable, '-c', 'import time; time.sleep(5)'], timeout=0.2)
        with self.assertRaises(tm.NotMeasured):
            tm.open_tasks([sys.executable, '-c', 'import sys; sys.exit(3)'])
        with self.assertRaises(tm.NotMeasured):
            tm.open_tasks([sys.executable, '-c', 'print("not json")'])


def quiet() -> dict:
    """Every number at its limit: nothing fires."""
    releases = [{'repair': n < 3} for n in range(10)]
    return {
        'repairs': {'releases': 10, 'repairs': 3, 'repair_share': 0.3, 'repair_lanes': ['a', 'b', 'c'], 'list': releases},
        'landings': {'days': 14, 'gates': {'full': {'runs': 10, 'passed': 9, 'failed': 1, 'stopped': 0, 'pass_rate': 0.9, 'median_minutes': 20}}},
        'trials': {'on_trial': 2, 'past_date': [], 'no_counter': 2},
        'open_tasks': 120,
        'session_start': {'tokens_estimate': 25000},
        'lanes': {'unmerged_branches': 5, 'built_not_landed': [{'name': 'waits', 'state': 'waiting', 'hours': 48},
                                                              {'name': 'stale', 'state': 'in main', 'hours': None}]},
    }


class TriggersTests(unittest.TestCase):
    def fired(self, **changes) -> list[str]:
        result = quiet()
        result.update(changes)
        return tm.triggers(result)

    def test_nothing_fires_at_the_limits(self):
        self.assertEqual(tm.triggers(quiet()), [])

    def test_repairs_over_thirty_percent(self):
        lines = self.fired(repairs={'releases': 10, 'repairs': 4, 'repair_share': 0.4, 'repair_lanes': ['a', 'b', 'c', 'd']})
        self.assertEqual(len(lines), 1)
        self.assertIn('4 of the last 10 releases', lines[0])
        self.assertIn('cool-down: fixes and removals only', lines[0])

    def test_gate_pass_rate_under_ninety_percent_names_its_gate(self):
        gate = {'runs': 10, 'passed': 8, 'failed': 1, 'stopped': 1, 'pass_rate': 0.8, 'median_minutes': 20}
        lines = self.fired(landings={'days': 14, 'gates': {'full': gate}})
        self.assertEqual(len(lines), 1)
        self.assertIn('full tier', lines[0])
        self.assertIn('8 of 10', lines[0])
        self.assertIn('the next lane fixes the gate', lines[0])
        self.assertNotIn('median', lines[0])

    def test_gate_median_over_twenty_minutes_names_its_gate(self):
        slow = {'runs': 10, 'passed': 10, 'failed': 0, 'stopped': 0, 'pass_rate': 1.0, 'median_minutes': 20.5}
        fine = {'runs': 10, 'passed': 10, 'failed': 0, 'stopped': 0, 'pass_rate': 1.0, 'median_minutes': 3}
        lines = self.fired(landings={'days': 14, 'gates': {'smoke': slow, 'full': fine}})
        self.assertEqual(len(lines), 1)
        self.assertIn('smoke tier', lines[0])
        self.assertIn('median 20.5 min', lines[0])
        self.assertNotIn('full tier', lines[0])

    def test_a_gate_with_fewer_than_five_runs_judges_nothing(self):
        few = {'runs': 4, 'passed': 0, 'failed': 4, 'stopped': 0, 'pass_rate': 0.0, 'median_minutes': 70}
        self.assertEqual(self.fired(landings={'days': 14, 'gates': {'full': few}}), [])
        five = dict(few, runs=5, failed=5)
        self.assertEqual(len(self.fired(landings={'days': 14, 'gates': {'full': five}})), 1)

    def test_a_trial_past_its_date(self):
        lines = self.fired(trials={'on_trial': 2, 'past_date': ['234'], 'no_counter': 2})
        self.assertEqual(len(lines), 1)
        self.assertIn('234', lines[0])
        self.assertIn('keep, change or remove', lines[0])

    def test_open_tasks_over_120_only_when_they_were_counted(self):
        lines = self.fired(open_tasks=121)
        self.assertEqual(len(lines), 1)
        self.assertIn('121', lines[0])
        self.assertIn('triage session before any new lane', lines[0])
        result = quiet()
        del result['open_tasks']
        self.assertEqual(tm.triggers(result), [])

    def test_instructions_over_25000_tokens(self):
        lines = self.fired(session_start={'tokens_estimate': 25001})
        self.assertEqual(len(lines), 1)
        self.assertIn('25,001', lines[0])
        self.assertIn('gardening session', lines[0])

    def test_a_lane_built_and_not_landed_for_over_48_hours(self):
        lines = self.fired(lanes={'unmerged_branches': 5, 'built_not_landed': [{'name': 'waits', 'state': 'waiting', 'hours': 49},
                                                                               {'name': 'stale', 'state': 'in main', 'hours': None}]})
        self.assertEqual(len(lines), 1)
        self.assertIn('waits', lines[0])
        self.assertNotIn('stale', lines[0])
        self.assertIn('land or drop before starting another', lines[0])

    def test_more_than_five_unmerged_branches(self):
        lines = self.fired(lanes={'unmerged_branches': 6, 'built_not_landed': []})
        self.assertEqual(len(lines), 1)
        self.assertIn('6 unmerged branches', lines[0])

    def test_everything_at_once_is_six_lines_and_what_was_not_measured_fires_nothing(self):
        result = quiet()
        result.update(repairs={'releases': 10, 'repairs': 5, 'repair_share': 0.5, 'repair_lanes': list('abcde')},
                      landings={'days': 14, 'gates': {'full': {'runs': 6, 'passed': 3, 'failed': 3, 'stopped': 0, 'pass_rate': 0.5, 'median_minutes': 40},
                                                      'smoke': {'runs': 6, 'passed': 3, 'failed': 3, 'stopped': 0, 'pass_rate': 0.5, 'median_minutes': 40}}},
                      trials={'on_trial': 1, 'past_date': ['1', '2'], 'no_counter': 0}, open_tasks=500,
                      session_start={'tokens_estimate': 90000}, lanes={'unmerged_branches': 40, 'built_not_landed': []})
        self.assertEqual(len(tm.triggers(result)), 6)
        for key in ('repairs', 'landings', 'trials', 'open_tasks', 'session_start', 'lanes'):
            unmeasured = quiet()
            unmeasured[key] = {'not_measured': 'something'}
            self.assertEqual(tm.triggers(unmeasured), [], key)
        self.assertEqual(tm.triggers(dict(quiet(), trials=None)), [])  # no trial list yet


class CommandTests(unittest.TestCase):
    """The command land.sh calls, on a repository and a scratch folder made here."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        top = Path(cls.tmp.name)
        cls.root = new_repo(top / 'repo')
        write(cls.root / 'CLAUDE.md', 'short instructions\n')
        write(cls.root / 'native/tools/timing-verdict.py', (TOOLS / 'timing-verdict.py').read_text())
        write(cls.root / 'docs/lanes/one.md', '# Lane one\n\nStatus: **landed** as abc1234.\n')
        git(cls.root, 'add', 'CLAUDE.md', 'native', 'docs')
        git(cls.root, 'commit', '-q', '-m', 'Land claude/one on main')
        commit(cls.root, '0.1.0 (1)')
        cls.head = git(cls.root, 'rev-parse', 'HEAD')
        git(cls.root, 'update-ref', 'refs/remotes/origin/main', 'HEAD')
        cls.home = top / 'home'
        cls.home.mkdir()
        cls.local = top / 'local'
        for n in range(6):
            land_log(cls.local / 'land', f'2026120{n % 5 + 1}-10000{n}-claude-x', passed(10 + n))
        write(cls.local / 'release-gate/flaky.tsv', f'2026-12-04T11:00:00-08:00\t{cls.head}\tA (hooks)\tPASS on rerun\n')
        write(cls.local / 'timing/verdicts.tsv', f'2026-12-04T11:00:00-08:00\t{cls.head}\tPASSED\t3.0 to 4.0\t\n')

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def run_main(self, *argv: str, local: Path | None = None) -> tuple[int, str]:
        out = io.StringIO()
        with redirect_stdout(out):
            code = tm.main(list(argv), root=self.root, home=self.home, local=local or self.local, now=NOW)
        return code, out.getvalue()

    def test_triggers_prints_nothing_when_nothing_is_true(self):
        self.assertEqual(self.run_main('--triggers'), (0, ''))

    def test_triggers_prints_one_line_for_each_that_is_true(self):
        land_log(self.local / 'land', '20261205-110000-claude-y', failed(70))
        land_log(self.local / 'land', '20261205-120000-claude-y', failed(70))
        try:
            code, out = self.run_main('--triggers')
        finally:
            for name in ('20261205-110000-claude-y', '20261205-120000-claude-y'):
                (self.local / 'land' / name / 'land.log').unlink()
                (self.local / 'land' / name).rmdir()
        self.assertEqual(code, 0)
        self.assertEqual(len(out.splitlines()), 1, out)
        self.assertIn('landing gate, full tier: 6 of 8 runs passed', out)

    def test_a_missing_scratch_folder_is_not_measured_and_never_an_error(self):
        nowhere = Path(self.tmp.name) / 'no-such-local'
        code, out = self.run_main('--triggers', local=nowhere)
        self.assertEqual(code, 0)
        self.assertEqual(out.splitlines(), ['not measured: landing gate (no folder no-such-local/land)'])
        code, out = self.run_main(local=nowhere)
        self.assertEqual(code, 0)
        for what in ('landing gate', 'by-hand gate runs', 'second-try passes', 'timing verdicts'):
            self.assertRegex(out, rf'(?m)^not measured: {what} \(')

    def test_outside_a_repository_every_line_is_not_measured_and_the_exit_is_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = io.StringIO()
            with redirect_stdout(out):
                code = tm.main(['--triggers'], root=Path(tmp), home=self.home, local=Path(tmp) / 'local', now=NOW)
        self.assertEqual(code, 0)
        self.assertTrue(out.getvalue().strip())
        for line in out.getvalue().splitlines():
            self.assertTrue(line.startswith('not measured: '), line)

    def test_the_table_has_each_new_number_and_no_trial_list_yet(self):
        code, out = self.run_main()
        self.assertEqual(code, 0)
        self.assertIn('Landing gate, full tier, last 14 days: 6 runs, 6 passed (100%), median 12.5 min', out)
        self.assertIn('Second-try passes: 1 in 6 gate runs', out)
        self.assertIn('no uncleared FAILED', out)
        self.assertIn('Repairs: 0 of the last 1 release', out)
        self.assertIn('Open lanes: 0 unmerged branches on origin', out)
        self.assertIn('Trials: no trial list yet', out)
        self.assertNotIn('Open tasks', out)  # only with --tasks

    def test_json_carries_everything_new(self):
        code, out = self.run_main('--json')
        self.assertEqual(code, 0)
        got = json.loads(out)
        for key in ('session_start', 'releases', 'reviews', 'rules', 'landings', 'hand_gates', 'second_tries', 'timing',
                    'repairs', 'lanes', 'trials', 'triggers'):
            self.assertIn(key, got)
        self.assertEqual(got['landings']['gates']['full']['runs'], 6)
        self.assertEqual(got['triggers'], [])
        self.assertIsNone(got['trials'])
        self.assertNotIn('open_tasks', got)

    def test_the_real_command_exits_zero_and_says_little(self):
        # Whatever this checkout and this Mac hold (nothing is asserted of the numbers): land.sh
        # calls it at every landing, so it must never fail and never fill the screen.
        done = subprocess.run([sys.executable, str(ROOT / 'scripts/team_metrics.py'), '--triggers'], capture_output=True, text=True, timeout=60)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stderr, '')
        self.assertLess(len(done.stdout.splitlines()), 12)


if __name__ == '__main__':
    unittest.main()
