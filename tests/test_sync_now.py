"""Lane sync-now's rules: what sends a held change on the author's Mac, and where it may never be built."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'native' / 'WordsOfLife'
GUARD = '#if os(macOS) && (SYNC_NOW_TESTS || (CLOUD_SYNC && (!PUBLIC_EDITION || DEBUG)))'
PRIVATE = ('NSCloudKitMirroringExportRequest', 'NSCloudKitMirroringImportRequest', 'setDiscretionaryNetworkBehavior', 'NSPersistentStoreMirroringOptionsKey')


class SyncNow(unittest.TestCase):
    def test_private_names_stay_out_of_the_public_release_and_ios(self):
        """Apple refuses an app that uses them, and TestFlight gets the public edition's Release build."""
        found = set()
        for path in APP.rglob('*.swift'):
            text = path.read_text()
            if any(name in text for name in PRIVATE):
                found.add(path.name)
                lines = text.strip().splitlines()
                self.assertEqual(lines[0], GUARD, path.name)
                self.assertEqual(lines[-1], '#endif', path.name)
                self.assertNotRegex(text, r'(?m)^#(else|elseif)', path.name)
        self.assertEqual(found, {'SyncPriority.swift', 'SyncNudge.swift'})

    def test_the_tests_flag_is_the_tests_alone(self):
        spec = (ROOT / 'native' / 'project.yml').read_text()
        self.assertEqual(len(re.findall(r'SWIFT_ACTIVE_COMPILATION_CONDITIONS:.*SYNC_NOW_TESTS', spec)), 1)
        tests = spec.split('\n  WordsOfLifeTests:\n', 1)[1].split('\n  WordsOfLifeHandwritingTests:\n', 1)[0]
        self.assertIn('LIBRARY_PACKS_TESTS SYNC_NOW_TESTS', tests)

    def test_every_save_asks_for_its_send(self):
        """A save told to the ledger alone read "not sent yet" and was asked for by nothing."""
        told = {}
        for path in APP.rglob('*.swift'):
            n = len(re.findall(r'ledger\.changed\(at:', path.read_text()))
            if n and path.name != 'DebugAway.swift':
                told[path.name] = n
        self.assertEqual(told, {'AppModel.swift': 1})
        calls = sum(len(re.findall(r'(?<!func )changedForSync\(', p.read_text())) for p in APP.rglob('*.swift'))
        self.assertEqual(calls, 3, "the main context's saves, the isolated ones, and the prayer reminders' own")

    def test_a_send_is_asked_for_only_after_a_download(self):
        """A send from a Mac that is behind put back what another device had just changed (2026-12-13)."""
        text = (APP / 'Model' / 'SyncNudge.swift').read_text()
        self.assertEqual(re.findall(r'SyncRequest\.(\w+)\(on:', text), ['downloadThenSend'])
        self.assertEqual(text.count('run(.send,'), 1)
        self.assertRegex(text, r'run\(\.download, on: coordinator\) \{[^}]*guard worked else \{ return done\(false,[^}]*\}\s*run\(\.send,')

    def test_only_a_study_opened_with_icloud_is_asked(self):
        app = (APP / 'WordsOfLifeApp.swift').read_text()
        before, after = app.split('= Store.makeContainer()', 1)
        self.assertIn('SyncPriority.installAtLaunch()', before)
        self.assertIn('SyncNudge.shared.watchOpening(', before)
        self.assertIn('SyncNudge.shared.opened(syncing: startup.syncEnabled && syncProblem == nil && storeProblem == nil)', after)


if __name__ == '__main__':
    unittest.main()
