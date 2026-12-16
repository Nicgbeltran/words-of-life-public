"""scripts/changed_tests.py: a branch that deletes, turns off or weakens a test says why (lane lane-checks).

Each case is a throwaway repository: a first commit on main, then a branch. What is held: the
three ways a test is lost are listed, a reason line clears each, a test that now asserts something
is gone needs its decision, and a rename, a move or a reformat lists nothing.
"""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'scripts' / 'changed_tests.py'
sys.path.insert(0, str(ROOT / 'scripts'))
import changed_tests  # noqa: E402

SWIFT = 'native/Tests/NoteTests.swift'
UI = 'native/UITests/SermonToolsUITests.swift'
PY = 'tests/test_notes.py'
GATE = 'native/tools/release-gate.sh'

NOTE_TESTS = '''import XCTest

final class NoteTests: XCTestCase {
    func testTheNoteIsKept() throws {
        let note = try make("a { brace // not a comment")
        XCTAssertEqual(note.text, "a { brace // not a comment")
        XCTAssertTrue(note.saved, "saved")
    }

    func testTheTitleIsTrimmed() {
        XCTAssertEqual(title(" a "), "a")
    }

    private func make(_ text: String) throws -> Note { Note(text) }
}
'''

SERMON_TESTS = '''import XCTest

final class SermonToolsUITests: XCTestCase {
    func testAllToolsOpens() {
        let app = XCUIApplication()
        XCTAssertTrue(app.buttons["All Tools"].exists)
    }

    func testThePenWrites() {
        XCTAssertEqual(strokes(), 1)
    }
}
'''

PY_TESTS = '''import unittest


class NoteTests(unittest.TestCase):
    def test_the_note_is_kept(self):
        note = make('a')
        self.assertEqual(note.text, 'a')
        self.assertTrue(note.saved)

    def test_all_tools_is_listed(self):
        self.assertIn('All Tools', menu())
'''

GATE_SCRIPT = '''#!/bin/bash
# The queue. NoteLayerUITests is named here only in a comment.
mac_test mac -skip-testing:WordsOfLifeTests/PerformanceBaselineTests
add release populated SermonToolsUITests
add hooks empty PageWritingUITests
SMOKE="SermonToolsUITests PageWritingUITests/testWritingIsKept"
'''


class ChangedTestsCase(unittest.TestCase):
    maxDiff = None

    def setUp(self):
        self.repo = Path(tempfile.mkdtemp(prefix='wol-changed-tests-')).resolve()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
        self.env.update(GIT_AUTHOR_NAME='t', GIT_AUTHOR_EMAIL='t@example.com', GIT_COMMITTER_NAME='t', GIT_COMMITTER_EMAIL='t@example.com')
        self.git('init', '-q', '-b', 'main')
        self.commit('first', {SWIFT: NOTE_TESTS, UI: SERMON_TESTS, PY: PY_TESTS, GATE: GATE_SCRIPT,
                              'native/UITests/PageWritingUITests.swift': 'final class PageWritingUITests: XCTestCase {\n    func testWritingIsKept() {}\n}\n'})
        self.git('checkout', '-q', '-b', 'lane')

    def tearDown(self):
        shutil.rmtree(self.repo, ignore_errors=True)

    def git(self, *args):
        return subprocess.run(['git', '-C', str(self.repo), *args], check=True, capture_output=True, text=True, env=self.env).stdout

    def commit(self, message, files=None, remove=()):
        for path, text in (files or {}).items():
            full = self.repo / path
            full.parent.mkdir(parents=True, exist_ok=True)
            full.write_text(text)
        for path in remove:
            (self.repo / path).unlink()
        self.git('add', '-A')
        self.git('commit', '-q', '--allow-empty', '-m', message)

    def found(self):
        """{test: what} for everything listed, whether or not it has a reason."""
        return {f.shown: f.what for f in changed_tests.check(str(self.repo), 'main', 'lane')}

    def open_ones(self):
        return sorted(f.shown for f in changed_tests.check(str(self.repo), 'main', 'lane') if f.problem())

    def run_script(self, *args):
        return subprocess.run([sys.executable, str(SCRIPT), 'main', 'lane', '--repo', str(self.repo), *args], capture_output=True, text=True)


class SwiftTests(ChangedTestsCase):
    def test_a_deleted_test_is_listed_until_a_commit_says_why(self):
        self.commit('tidy', {SWIFT: NOTE_TESTS.replace('''    func testTheTitleIsTrimmed() {
        XCTAssertEqual(title(" a "), "a")
    }

''', '')})
        self.assertEqual(self.found(), {'NoteTests/testTheTitleIsTrimmed': 'deleted'})
        run = self.run_script()
        self.assertEqual(run.returncode, 1, run.stdout + run.stderr)
        self.assertIn('NoteTests/testTheTitleIsTrimmed (native/Tests/NoteTests.swift): deleted', run.stdout)
        self.assertIn('Test changed: NoteTests/testTheTitleIsTrimmed: <why>', run.stdout, 'it gives the line to add')

        self.commit('Why\n\nTest changed: testTheTitleIsTrimmed: titles are no longer trimmed, they are shown as typed')
        self.assertEqual(self.open_ones(), [])
        run = self.run_script()
        self.assertEqual((run.returncode, run.stdout), (0, ''), 'nothing to say once each has its reason')
        listed = self.run_script('--list')
        self.assertEqual(listed.returncode, 0)
        self.assertIn('reason: titles are no longer trimmed, they are shown as typed', listed.stdout)

    def test_a_rename_a_move_and_a_reformat_list_nothing(self):
        moved = NOTE_TESTS.replace('testTheTitleIsTrimmed', 'testATitleLosesItsSpaces').replace(
            '        XCTAssertTrue(note.saved, "saved")', '''        // Saved, as before.
        XCTAssertTrue(
            note.saved,
            "saved"
        )''').replace('final class NoteTests', '/* the notes */\nfinal class NoteTests')
        self.commit('rename, move, reformat', {'native/Tests/Notes/NoteTests.swift': moved}, remove=[SWIFT])
        self.assertEqual(self.found(), {})
        self.assertEqual(self.run_script().returncode, 0)

    def test_added_assertions_and_new_tests_list_nothing(self):
        more = NOTE_TESTS.replace('        XCTAssertTrue(note.saved, "saved")', '        XCTAssertTrue(note.saved, "saved")\n        XCTAssertNil(note.error)')
        more = more.replace('    private func make', '    func testANewOne() {\n        XCTAssertFalse(removed())\n    }\n\n    private func make')
        self.commit('more checks', {SWIFT: more})
        self.assertEqual(self.found(), {})

    def test_a_removed_or_changed_assertion_is_listed(self):
        self.commit('weaker', {SWIFT: NOTE_TESTS.replace('        XCTAssertTrue(note.saved, "saved")\n', '').replace('title(" a "), "a")', 'title(" a "), " a ")')})
        found = self.found()
        self.assertEqual(sorted(found), ['NoteTests/testTheNoteIsKept', 'NoteTests/testTheTitleIsTrimmed'])
        self.assertEqual(found['NoteTests/testTheNoteIsKept'], '1 assertion removed or changed: XCTAssertTrue(note.saved, "saved")')
        self.commit('Tests changed: `NoteTests.testTheNoteIsKept()`, testTheTitleIsTrimmed: saving moved to the page; titles keep their spaces')
        self.assertEqual(self.open_ones(), [], 'one line can name several')

    def test_a_test_turned_off_is_listed(self):
        off = NOTE_TESTS.replace('func testTheTitleIsTrimmed()', 'func disabled_testTheTitleIsTrimmed()').replace(
            '        let note = try make(', '        throw XCTSkip("flaky")\n        let note = try make(')
        self.commit('quiet', {SWIFT: off})
        found = self.found()
        self.assertIn('newly skipped', found['NoteTests/testTheNoteIsKept'])
        self.assertIn('turned off: it is now `disabled_testTheTitleIsTrimmed`', found['NoteTests/testTheTitleIsTrimmed'])

    def test_a_commented_out_test_is_deleted_and_a_class_setup_skip_names_the_class(self):
        out = SERMON_TESTS.replace('''    func testThePenWrites() {
        XCTAssertEqual(strokes(), 1)
    }''', '''    // func testThePenWrites() {
    //     XCTAssertEqual(strokes(), 1)
    // }
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WOL_X"] == "1")
    }''')
        self.commit('quiet', {UI: out})
        found = self.found()
        self.assertEqual(found['SermonToolsUITests/testThePenWrites'], 'deleted')
        self.assertIn('every test in it is newly skipped', found['SermonToolsUITests'])

    def test_a_deleted_file_is_one_line_and_its_class_name_is_reason_enough(self):
        self.commit('gone', remove=[UI], files={GATE: GATE_SCRIPT.replace('add release populated SermonToolsUITests\n', '').replace('SermonToolsUITests ', '')})
        self.assertEqual(self.found(), {'SermonToolsUITests': 'deleted, with its 2 tests'})
        self.commit('note', {'docs/lanes/one-pen.md': '# Lane one-pen\n\n- Test changed: SermonToolsUITests: the box replaces the scroll, BoxUITests covers both\n'})
        self.assertEqual(self.open_ones(), [], 'a pitch the branch touches can hold the reason')

    def test_a_test_changed_to_say_something_is_gone_needs_its_decision(self):
        gone = SERMON_TESTS.replace('XCTAssertTrue(app.buttons["All Tools"].exists)', 'XCTAssertFalse(app.buttons["All Tools"].exists, "All Tools is gone")')
        self.commit('one pen', {UI: gone})
        found = self.found()
        self.assertIn('now asserts something is gone', found['SermonToolsUITests/testAllToolsOpens'])
        self.commit('Test changed: testAllToolsOpens: the scroll has one pen')
        run = self.run_script()
        self.assertEqual(run.returncode, 1, 'a reason with no decision is not enough')
        self.assertIn('must name the decision', run.stdout)
        self.commit('Test changed: testAllToolsOpens: the scroll has one pen (decision 183, his yes on 2026-11-03)')
        self.assertEqual(self.run_script().returncode, 0)

    def test_a_new_negative_check_that_is_not_about_something_gone_needs_no_decision(self):
        self.commit('more', {UI: SERMON_TESTS.replace('        XCTAssertEqual(strokes(), 1)', '        XCTAssertEqual(strokes(), 1)\n        XCTAssertFalse(app.alerts.firstMatch.exists)')})
        self.assertEqual(self.found(), {})

    def test_a_change_it_cannot_read_is_not_a_verdict(self):
        run = subprocess.run([sys.executable, str(SCRIPT), 'main', 'no-such-branch', '--repo', str(self.repo)], capture_output=True, text=True)
        self.assertEqual(run.returncode, 2, 'exit 1 means tests with no reason, and land.sh refuses on it')
        self.assertIn('could not compare', run.stderr)

    def test_only_what_the_branch_changed_is_read(self):
        self.git('checkout', '-q', 'main')
        self.commit('main moves on', {SWIFT: NOTE_TESTS.replace('    private func make', '    func testAddedOnMain() {\n        XCTAssertTrue(true)\n    }\n\n    private func make')})
        self.git('checkout', '-q', 'lane')
        self.commit('a doc', {'docs/note.md': 'a note\n'})
        self.assertEqual(self.found(), {}, 'a test main gained since the branch began is not one the branch deleted')


class GateTests(ChangedTestsCase):
    def test_a_test_the_gate_stops_running_is_listed(self):
        gate = GATE_SCRIPT.replace('add hooks empty PageWritingUITests\n', '').replace(
            'PerformanceBaselineTests', 'PerformanceBaselineTests -skip-testing:WordsOfLifeTests/NoteTests/testTheNoteIsKept')
        self.commit('faster', {GATE: gate})
        found = self.found()
        self.assertEqual(sorted(found), ['NoteTests/testTheNoteIsKept', 'PageWritingUITests'])
        self.assertIn('-skip-testing', found['NoteTests/testTheNoteIsKept'])
        self.assertIn('only some of its tests', found['PageWritingUITests'], 'its smoke item is all the script still names')

    def test_a_class_out_of_the_queue_is_listed_and_comments_are_not_read(self):
        gate = GATE_SCRIPT.replace('add release populated SermonToolsUITests\n', '# SermonToolsUITests left out for now\n').replace('SermonToolsUITests ', '')
        self.commit('faster', {GATE: gate})
        self.assertIn('no gate run takes it', self.found()['SermonToolsUITests'])

    def test_a_smoke_item_dropped_and_a_comment_changed_list_nothing(self):
        self.commit('lighter', {GATE: GATE_SCRIPT.replace(' PageWritingUITests/testWritingIsKept', '').replace('The queue.', 'The queue, in order.')})
        self.assertEqual(self.found(), {}, 'the class is still queued whole')


class PythonTests(ChangedTestsCase):
    def test_deleted_skipped_and_renamed_tests_are_listed(self):
        self.commit('quiet', {PY: PY_TESTS.replace('    def test_the_note_is_kept', "    @unittest.skip('later')\n    def test_the_note_is_kept")
                              .replace('def test_all_tools_is_listed', 'def _test_all_tools_is_listed')})
        found = self.found()
        self.assertIn('newly skipped', found['NoteTests/test_the_note_is_kept'])
        self.assertIn('turned off: it is now `_test_all_tools_is_listed`', found['NoteTests/test_all_tools_is_listed'])
        self.commit('gone', {PY: PY_TESTS.split('    def test_all_tools_is_listed')[0]})
        self.assertEqual(self.found()['NoteTests/test_all_tools_is_listed'], 'deleted')

    def test_a_removed_assertion_is_listed_and_a_reformat_is_not(self):
        self.commit('reformat', {PY: PY_TESTS.replace("self.assertEqual(note.text, 'a')", 'self.assertEqual(\n            note.text,\n            "a",\n        )  # as before')})
        self.assertEqual(self.found(), {})
        self.commit('weaker', {PY: PY_TESTS.replace('        self.assertTrue(note.saved)\n', '')})
        self.assertEqual(self.found(), {'NoteTests/test_the_note_is_kept': '1 assertion removed or changed: self.assertTrue(note.saved)'})

    def test_a_class_skip_names_the_class(self):
        self.commit('quiet', {PY: PY_TESTS.replace('class NoteTests', "@unittest.skipUnless(False, 'x')\nclass NoteTests")})
        self.assertIn('every test in it is newly skipped', self.found()['NoteTests'])

    def test_a_test_changed_to_say_something_is_gone_needs_its_decision(self):
        self.commit('one pen', {PY: PY_TESTS.replace("self.assertIn('All Tools', menu())", "self.assertNotIn('All Tools', menu(), 'retired with the scroll')")})
        self.assertIn('now asserts something is gone', self.found()['NoteTests/test_all_tools_is_listed'])
        self.commit('Test changed: NoteTests.test_all_tools_is_listed: one pen')
        self.assertEqual(self.open_ones(), ['NoteTests/test_all_tools_is_listed'])
        self.commit('Test changed: NoteTests.test_all_tools_is_listed: one pen, Decision 183')
        self.assertEqual(self.open_ones(), [])

    def test_a_file_that_is_no_longer_a_test_file_loses_its_tests(self):
        self.git('mv', PY, 'tests/notes_helpers.py')
        self.commit('moved')
        self.assertEqual(self.found(), {'NoteTests': 'deleted, with its 2 tests'})


class RealRepositoryTests(unittest.TestCase):
    def test_the_real_test_files_read_without_losing_a_test(self):
        """The Swift reader finds what a plain search finds in every real test file (strings, comments
        and brackets that would throw it off would lose tests here first)."""
        import re
        missing = []
        files = sorted((ROOT / 'native' / 'Tests').rglob('*.swift')) + sorted((ROOT / 'native' / 'UITests').rglob('*.swift'))
        self.assertGreater(len(files), 100)
        for path in files:
            text = path.read_text(encoding='utf-8')
            functions, _ = changed_tests.swift_functions(str(path), text)
            read = {fn.name for fn in functions if fn.test}
            plain = set(re.findall(r'^\s*(?:@MainActor\s+)?func (test\w*)\(\)', text, re.M))
            if plain - read:
                missing.append(f'{path.name}: {sorted(plain - read)[:3]}')
        self.assertEqual(missing, [])


if __name__ == '__main__':
    unittest.main()
