"""A landing's record is written from its own log folder (scripts/landing_record.py, lane paper).

Until 2026-12 a lane wrote docs/verification/<date>-<lane>.md by hand, and 33 of 309 landings were
only that file. These tests hold what the written record says, from a made-up log folder shaped
like the real ones under .local/land/ (land.log's lines, the gate's report.tsv and gate.log, the
green build's manifest and verdict files), and when no record is written: a light landing, and a
lane that has its own. How land.sh calls it is in tests/test_land_flow.py.
"""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'scripts' / 'landing_record.py'
sys.path.insert(0, str(ROOT / 'scripts'))
import landing_record as lr  # noqa: E402

FOLDER = '20261205-161602-claude-journal'
# The lines land.sh writes, as they stood in a real landing's log when its record is written.
LAND_LOG = """16:16:05 landing claude/journal: 99 files changed; native: yes, Python: yes
    track: standard   gate: area   files: 99 (61 built into the apps)
      why: native/WordsOfLife/Views/JournalView.swift: something he sees
    reaches: his build at the next release
16:16:05 version 0.170.0 (241)
16:16:05 resuming from 20261205-140204-claude-journal: what passed there, on these app inputs, isn't run again
16:16:06 release gate, the area tier (standard track; area: JournalUITests TodayNavigationUITests) (log: /Users/someone/Words Of Life/.local/land/20261205-161602-claude-journal/gate)
16:28:03 results in /Users/someone/Words Of Life/.local/land/20261205-161602-claude-journal/gate (11 min)
16:28:03 RELEASE GATE PASSED
16:28:03 GREEN e7b762dd1958b169940f4fff8244473b0a5f5c96: 0.170.0 (241) kept in /Users/someone/Words Of Life/.local/green/e7b762dd1958b169940f4fff8244473b0a5f5c96 (tier area)
16:28:17 Python suite: Ran 1674 tests in 111.117s OK (skipped=1)
16:28:17 decisions: 244 decisions, numbers used once, index complete
"""
REPORT = '\t'.join(['class', 'build', 'result', 'passed', 'failed', 'skipped', 'seconds', 'note']) + '\n' + '\n'.join('\t'.join(row) for row in [
    ['Mac logic suite', 'Debug', 'PASS', '3828', '0', '33', '352', ' passed in gate'],
    ['JournalUITests', 'hooks', 'PASS', '8', '0', '0', '426', ''],
    ['WordStudyUITests', 'hooks', 'PASS on rerun', '16', '0', '0', '526',
     'attempt 1: 1 passed, 1 failed, 0 skipped; XCTAssertEqual failed: ("In the beginning God created") is not equal to ("")'],
    ['TileDropUITests', 'release', 'PASS', '3', '0', '2', '368', ' passed in gate'],
]) + '\n'
GATE_LOG = """16:16:07 the area tier: smoke and JournalUITests TodayNavigationUITests
16:28:03 results in /Users/someone/Words Of Life/.local/land/20261205-161602-claude-journal/gate (11 min)
16:28:03 RELEASE GATE PASSED
"""


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    return path


class RecordTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='wol-record-')).resolve()
        self.addCleanup(lambda: subprocess.run(['rm', '-rf', str(self.tmp)]))
        self.logs = self.tmp / 'land' / FOLDER
        write(self.logs / 'land.log', LAND_LOG)
        write(self.logs / 'gate' / 'report.tsv', REPORT)
        write(self.logs / 'gate' / 'gate.log', GATE_LOG)
        self.green = self.tmp / 'green' / 'e7b762d'
        write(self.green / 'manifest.json', '{"commit": "e7b762d", "version": "0.170.0", "build": "241", "tier": "area"}')
        self.repo = self.tmp / 'repo'
        self.repo.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
        self.env.update(GIT_AUTHOR_NAME='t', GIT_AUTHOR_EMAIL='t@example.com', GIT_COMMITTER_NAME='t', GIT_COMMITTER_EMAIL='t@example.com')
        self.git('init', '-q', '-b', 'main')
        write(self.repo / 'README.md', 'a repository\n')
        self.git('add', '.')
        self.git('commit', '-q', '-m', 'first')

    def git(self, *args):
        return subprocess.run(['git', '-C', str(self.repo), *args], check=True, capture_output=True, text=True, env=self.env).stdout.strip()

    def commit(self, message, files=None):
        for path, text in (files or {}).items():
            write(self.repo / path, text)
        self.git('add', '.')
        self.git('commit', '-q', '--allow-empty', '-m', message)

    def run_write(self, *more, track='standard', branch='claude/journal'):
        done = subprocess.run([sys.executable, str(SCRIPT), 'write', '--logs', str(self.logs), '--branch', branch, '--track', track, '--tier', 'area',
                               '--green', str(self.green), '--repo', str(self.repo), '--base', 'main', '--head', 'HEAD', *more],
                              capture_output=True, text=True, env=self.env)
        return done

    def record(self, **more):
        return lr.record(self.logs, 'claude/journal', 'standard', 'area', green=self.green, **more)

    # MARK: What it says

    def test_it_says_the_branch_its_track_its_tier_and_what_ran_with_counts_and_times(self):
        text = self.record()
        for words in ('# Landing record: journal (2026-12-05)',
                      'Written by `land.sh` from its own log',
                      '- Branch: `claude/journal`, 99 files changed (native: yes, Python: yes)',
                      '- Track: standard. Gate: the area tier (JournalUITests TodayNavigationUITests)',
                      '- Version: 0.170.0 (241)',
                      f'- Log: `.local/land/{FOLDER}`, on the Mac that landed it',
                      '| Release gate, the area tier | PASSED | | 11 min |',
                      '| Mac logic suite (Debug) | PASS | 3828 passed, 0 failed, 33 skipped | 5 min 52 s |',
                      '| iPad UI tests: 3 items | 2 PASS, 1 PASS on rerun | 27 passed, 0 failed, 2 skipped | 15 min of simulator time, for the 2 run here |',
                      '| of those, not run again | 1 items | passed in an earlier gate on the same app inputs |',
                      '| Python suite | OK | 1674 tests, 1 skipped | 1 min 51 s |',
                      '| Decisions check | 244 decisions, numbers used once, index complete | | |',
                      'The gate resumed from `20261205-140204-claude-journal`',
                      '- Timing: measured after the push, so not known here.',
                      '- The rest of the gate (what the area tier left out) runs after the push.',
                      '## Not seen\n\nNothing recorded.'):
            self.assertIn(words, text)
        self.assertNotIn('/Users/', text, 'no home folder in a file that goes into git')

    def test_second_try_passes_are_named_without_anything_the_gate_quoted(self):
        text = self.record()
        self.assertIn('## Second-try passes\n\n- `WordStudyUITests` (hooks): attempt 1: 1 passed, 1 failed, 0 skipped; XCTAssertEqual failed', text)
        self.assertNotIn('In the beginning', text, "an assertion can quote the QA study's text: nothing quoted reaches the record")
        write(self.logs / 'gate' / 'report.tsv', REPORT.replace('PASS on rerun', 'PASS'))
        self.assertIn('## Second-try passes\n\nNone.', self.record())

    def test_the_timing_and_full_verdicts_are_there_when_the_files_are(self):
        write(self.logs / 'timing' / 'timing.verdict', 'FAILED\t23.17 to 25.18\tSpeedUITests: load 37.45 after waiting 45 s; XCTAssertLessThanOrEqual failed: ("0.51") is greater than ("0.5")\n')
        write(self.green / 'full.verdict', 'PASSED\t\n')
        text = self.record()
        self.assertIn('- Timing: FAILED (load 23.17 to 25.18)\n', text)
        self.assertNotIn('XCTAssertLessThanOrEqual', text, "the note beside a verdict can end with a speed test's own words, run on a copy of the real study")
        self.assertNotIn('37.45', text)
        self.assertIn('- The rest of the gate: PASSED', text)
        self.assertNotIn('measured after the push', text)

    def test_a_landing_gated_in_full_has_nothing_left_to_run(self):
        write(self.logs / 'land.log', LAND_LOG.replace('the area tier (standard track; area: JournalUITests TodayNavigationUITests)', 'the full tier (deep track)'))
        text = lr.record(self.logs, 'claude/journal', 'deep', 'full', green=self.green)
        self.assertIn('- Track: deep. Gate: the full tier\n', text)
        self.assertIn('- The rest of the gate: none left, this landing was gated in full.', text)

    def test_a_build_carried_over_says_no_gate_ran_and_reads_the_gate_that_passed_it(self):
        earlier = self.tmp / 'land' / '20261205-140204-claude-journal' / 'gate'
        (self.logs / 'gate').rename(self.tmp / 'moved')
        write(earlier / 'report.tsv', REPORT)
        write(earlier / 'gate.log', GATE_LOG)
        write(self.green / 'manifest.json', '{"version": "0.170.0", "build": "241", "tier": "smoke", "gate": "%s"}' % earlier)
        write(self.logs / 'land.log', "16:16:05 landing claude/journal: 99 files changed; native: yes, Python: no\n"
                                      "16:16:05 the apps' inputs are as green build e7b762d's: no gate, its apps carry over\n")
        text = lr.record(self.logs, 'claude/journal', 'standard', 'area', green=self.green)
        self.assertIn("| Release gate | not run again: the apps' inputs are green build e7b762d's, gated at the smoke tier | | |", text)
        self.assertIn('- Track: standard. Gate: the smoke tier\n', text, "the tier the build was gated at, not the one this landing would have asked for")
        self.assertIn('| Mac logic suite (Debug) | PASS |', text, 'from the gate folder the green build names')
        self.assertIn('- Version: 0.170.0 (241)', text)

    def test_a_gate_whose_report_is_gone_says_so(self):
        (self.logs / 'gate').rename(self.tmp / 'moved')
        text = self.record()
        self.assertIn("| The gate's report | not kept any more", text)
        self.assertIn('## Second-try passes\n\nNot known: no gate report to read.', text)

    def test_show_prints_a_past_landings_record_and_writes_nothing(self):
        write(self.logs / 'land.log', LAND_LOG + '16:28:18 LANDED claude/journal as e7b762d on main in 12 min; release with: bash native/tools/release.sh\n')
        done = subprocess.run([sys.executable, str(SCRIPT), 'show', str(self.logs), '--repo', str(self.repo)], capture_output=True, text=True, env=self.env)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('# Landing record: journal (2026-12-05)', done.stdout)
        self.assertIn('- Landed as e7b762d in 12 min', done.stdout)
        self.assertIn('- Track: standard. Gate: the area tier', done.stdout, "read from the sorter's line when nobody says")
        self.assertFalse((self.repo / 'docs').exists())

    # MARK: Not seen

    def test_not_seen_comes_from_the_pitch_and_the_commits_five_lines_at_most(self):
        self.git('checkout', '-q', '-b', 'claude/journal')
        self.commit('The journal', {'docs/lanes/journal.md': '# Lane journal\n\n## Proof\n\nA test.\n\n**Not seen:**\n\n- the iPad, on a real device\n'
                                                              '- a day with two entries,\n  written on both devices\n\n## Review\n\n- not this line\n'})
        self.commit('More\n\nNot seen: the iPhone\n- sync between two devices\n\nCo-Authored-By: someone\n')
        lines, more = lr.not_seen(self.repo, 'main', 'HEAD', 'journal')
        self.assertEqual(lines, ['the iPad, on a real device', 'a day with two entries, written on both devices', 'the iPhone', 'sync between two devices'])
        self.assertEqual(more, 0)
        text = self.record(repo=self.repo, base='main', head='HEAD')
        self.assertIn('## Not seen\n\n- the iPad, on a real device\n- a day with two entries, written on both devices\n- the iPhone\n- sync between two devices\n', text)
        self.assertIn('- Pitch: docs/lanes/journal.md', text)
        self.commit('Still more\n\nNot seen:\n- six\n- seven\n- eight\n')
        lines, more = lr.not_seen(self.repo, 'main', 'HEAD', 'journal')
        self.assertEqual((len(lines), more), (5, 2))
        self.assertIn("- (and 2 more in the lane's pitch or commits: a record holds 5)", self.record(repo=self.repo, base='main', head='HEAD'))

    def test_words_that_only_mention_not_seen_are_not_a_block(self):
        self.assertEqual(lr.not_seen_in('What was not seen is below.\n- a bullet\n\nThe iPad was not seen: true.\n'), [])
        self.assertEqual(lr.not_seen_in('Not seen:\n\n- one\n- two\n\n- after a gap, not part of it\n'), ['one', 'two'])
        self.assertEqual(lr.not_seen_in('  Not seen:\n  - one\n  - two\n  ```\n'), ['one', 'two'], 'a code fence ends it')

    # MARK: When none is written

    def test_write_makes_the_file_named_by_date_and_lane_and_prints_its_path(self):
        self.git('checkout', '-q', '-b', 'claude/journal')
        self.commit('The journal', {'native/WordsOfLife/Views/JournalView.swift': 'struct JournalView {}\n'})
        done = self.run_write()
        self.assertEqual((done.returncode, done.stdout.strip()), (0, 'docs/verification/2026-12-05-journal.md'), done.stderr)
        self.assertIn('# Landing record: journal (2026-12-05)', (self.repo / 'docs/verification/2026-12-05-journal.md').read_text())

    def test_a_light_landing_gets_no_record(self):
        done = self.run_write(track='light')
        self.assertEqual((done.returncode, done.stdout), (0, ''))
        self.assertIn('no record written: a light landing has no record', done.stderr)
        self.assertFalse((self.repo / 'docs').exists())

    def test_a_lane_with_its_own_record_keeps_it(self):
        self.git('checkout', '-q', '-b', 'claude/journal')
        own = 'docs/verification/2026-12-04-the-journal-0.170.0-b241.md'
        self.commit('The journal, with its record', {own: 'By hand.\n'})
        done = self.run_write()
        self.assertEqual((done.returncode, done.stdout), (0, ''), done.stderr)
        self.assertIn(f'the lane has its own record, kept as it is: {own}', done.stderr)
        self.assertEqual(sorted(p.name for p in (self.repo / 'docs/verification').iterdir()), [Path(own).name], 'a record its branch brings, whatever its name')

        self.git('checkout', '-q', 'main')
        self.commit('A record on main already', {'docs/verification/2026-12-05-journal.md': 'By hand, the same day.\n'})
        self.git('checkout', '-q', '-b', 'claude/journal-2')
        self.commit('The journal again', {'docs/note.md': 'a note\n'})
        done = subprocess.run([sys.executable, str(SCRIPT), 'write', '--logs', str(self.logs), '--branch', 'origin/claude/journal', '--track', 'deep',
                               '--repo', str(self.repo), '--base', 'main', '--head', 'HEAD'], capture_output=True, text=True, env=self.env)
        self.assertEqual((done.returncode, done.stdout), (0, ''), done.stderr)
        self.assertEqual((self.repo / 'docs/verification/2026-12-05-journal.md').read_text(), 'By hand, the same day.\n', 'the same date and lane: never replaced')

    def test_a_verdict_is_its_word_and_its_load_and_never_the_note_beside_it(self):
        note = 'the last line of the run: /Users/someone/Library/Application Support/Words of Life/Native/study.store a title he wrote'
        timing = write(self.tmp / 'timing.verdict', f'NOT MEASURED\t41.20\t{note}\n')
        full = write(self.tmp / 'full.verdict', f'FAILED\t{note}\n')
        self.assertEqual(lr.verdict_line(self.tmp / 'missing', timing), 'NOT MEASURED (load 41.20)')
        self.assertEqual(lr.verdict_line(full), 'FAILED')
        self.assertIsNone(lr.verdict_line(write(self.tmp / 'odd.verdict', 'a line that is no verdict\tx\ty\n')))
        self.assertEqual(lr.verdict_line(write(self.tmp / 'load.verdict', 'PASSED\tsomething he wrote\tnote\n')), 'PASSED', 'a load that is no load is left out')
        self.assertNotIn('someone', lr.safe('failed in /Users/someone/Library/Application Support/x'), 'and no home folder in a gate note')

    def test_a_lanes_second_landing_in_a_day_gets_its_own_record(self):
        self.git('checkout', '-q', '-b', 'claude/journal')
        self.commit('The journal', {'native/WordsOfLife/Views/JournalView.swift': 'struct JournalView {}\n'})
        first = self.run_write()
        self.assertEqual(first.stdout.strip(), 'docs/verification/2026-12-05-journal.md', first.stderr)
        self.commit('Record: claude/journal', {})  # (as land.sh commits it)
        again = self.run_write()
        self.assertEqual((again.returncode, again.stdout.strip()), (0, 'docs/verification/2026-12-05-journal-2.md'), again.stderr)
        third = self.run_write()
        self.assertEqual(third.stdout.strip(), 'docs/verification/2026-12-05-journal-3.md', third.stderr)

    def test_a_branch_that_only_edits_an_older_record_still_gets_its_own(self):
        old = 'docs/verification/2026-12-02-gate-repair.md'
        self.commit('An older lane, with its record', {old: 'By hand.\n'})
        self.git('checkout', '-q', '-b', 'claude/journal')
        self.commit('A follow-up amends the first record', {old: 'By hand.\n\nAmended.\n', 'native/WordsOfLife/Views/JournalView.swift': 'struct JournalView {}\n'})
        done = self.run_write()
        self.assertEqual((done.returncode, done.stdout.strip()), (0, 'docs/verification/2026-12-05-journal.md'), done.stderr)
        self.assertEqual((self.repo / old).read_text(), 'By hand.\n\nAmended.\n')

    def test_a_folder_it_cant_read_is_exit_1_and_never_a_traceback_land_sh_has_to_read(self):
        done = subprocess.run([sys.executable, str(SCRIPT), 'write', '--logs', str(self.tmp / 'nowhere'), '--branch', 'claude/x', '--track', 'deep',
                               '--repo', str(self.repo)], capture_output=True, text=True, env=self.env)
        self.assertEqual(done.returncode, 1)
        self.assertEqual(done.stdout, '')
        self.assertNotIn('Traceback', done.stderr)
        write(self.logs / 'gate' / 'report.tsv', 'not\ta\treport\n\x00\x01\n\t\t\n')
        write(self.logs / 'land.log', 'nothing land.sh wrote\n')
        self.assertIn('# Landing record: journal', self.record(), 'a log it can make nothing of is still a record, with what is known')

    def test_a_lane_is_named_from_its_branch(self):
        self.assertEqual([lr.lane_of(b) for b in ('claude/journal', 'origin/claude/ipad-freezes-ba9ad3', 'worktree-map-levels', 'other/a b')],
                         ['journal', 'ipad-freezes-ba9ad3', 'worktree-map-levels', 'other-a-b'])
        self.assertEqual(str(lr.day_of(Path('made-up'), '2026-12-09')), '2026-12-09')
        self.assertEqual((lr.took(55), lr.took(352), lr.took(660), lr.took(4321)), ('55 s', '5 min 52 s', '11 min', '72 min'))


if __name__ == '__main__':
    unittest.main()
