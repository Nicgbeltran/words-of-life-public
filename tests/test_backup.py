import io
import json
import os
import time
import unittest
from contextlib import redirect_stdout
from datetime import date
from pathlib import Path
from unittest import mock
import test_store as fixture
from server import app, backup
from server.store import connect, import_source, save_note, highlight


class BackupTests(unittest.TestCase):
    """Daily copies off the disk (server/backup.py), and the restore check that proves one works."""
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def test_nothing_to_copy_until_there_is_study(self):
        self.assertIsNone(backup.backup(self.db, self.root / 'copies'))
        self.assertFalse((self.root / 'copies').exists())

    def test_one_file_a_day_replaced_as_the_day_goes_on(self):
        folder = self.root / 'copies'
        save_note(self.db, {**self.anchor, 'body': 'First'})
        written = backup.backup(self.db, folder, today=date(2026, 10, 4))
        self.assertEqual(written.name, 'study-2026-10-04.json')
        save_note(self.db, {**self.anchor, 'body': 'Second'})
        # Within a few minutes the copy is left alone, then it is replaced with the day's latest.
        self.assertIsNone(backup.backup(self.db, folder, today=date(2026, 10, 4)))
        old = time.time() - backup.MIN_SECONDS - 5
        os.utime(written, (old, old))
        backup.backup(self.db, folder, today=date(2026, 10, 4))
        self.assertEqual(len(json.loads(written.read_text())['notes']), 2)
        self.assertEqual(backup.status(folder)['latest'], 'study-2026-10-04.json')
        self.assertFalse(list(folder.glob('*.tmp')))

    def test_keeps_thirty_days_and_twelve_months(self):
        folder = self.root / 'copies'
        folder.mkdir()
        for month in range(1, 13):
            for day in (1, 15):
                (folder / f'study-2025-{month:02d}-{day:02d}.json').write_text('{}')
        for day in range(1, 31):
            (folder / f'study-2026-09-{day:02d}.json').write_text('{}')
        (folder / 'notes.txt').write_text('not a copy')
        backup.prune(folder)
        names = sorted(p.name for p in folder.glob('study-*.json'))
        self.assertEqual(len(names), 30 + 12)
        self.assertIn('study-2025-12-15.json', names)  # the last copy of each earlier month
        self.assertNotIn('study-2025-12-01.json', names)
        self.assertTrue((folder / 'notes.txt').exists())

    def test_folder_choice(self):
        with mock.patch.dict(os.environ, {'WORDS_OF_LIFE_BACKUPS': str(self.root / 'x')}):
            self.assertEqual(backup.backup_folder(), self.root / 'x')
        with mock.patch.dict(os.environ, {'WORDS_OF_LIFE_BACKUPS': ''}):
            self.assertIsNone(backup.backup_folder())

    def test_a_copy_restores_into_a_new_store(self):
        save_note(self.db, {**self.anchor, 'body': 'Kept off the disk'})
        highlight(self.db, {**self.anchor, 'color': 'gold'})
        written = backup.backup(self.db, self.root / 'copies')
        with mock.patch.object(app, 'DEFAULT_SOURCE', self.source), redirect_stdout(io.StringIO()) as out:
            counts = app.verify_backup(written)
        self.assertEqual((counts['notes'], counts['revisions'], counts['marks']), (1, 1, 1))
        self.assertIn('restores: 1 notes', out.getvalue())


if __name__ == '__main__':
    unittest.main()
