"""Synthetic archive addresses only; never opens a study or vault outside temporary folders."""
import json
import unittest
from pathlib import Path
from types import SimpleNamespace
from server import native, sermon_record, cli
if __package__:
    from . import test_store as fixture
else:
    import test_store as fixture


class ListeningRecordingTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def archive(self):
        return dict(sermon_study=dict(sermons=[dict(id='talk', title='Synthetic talk', held_on='2026-10-30', started_at='2026-10-30T09:00:00Z')]),
                    sermon_recordings=[dict(id='recording/talk', session_id='talk',
                        choice_json=json.dumps(dict(kind='audio', link='https://example.invalid/talk.mp3', vaultDocument='', startsAt=74)),
                        created_at='2026-10-30T09:00:00Z', updated_at='2026-10-30T09:00:00Z', removed_at=None)],
                    listening_spans=[dict(id='start', session_id='talk', recording_id='recording/talk#source',
                        edge='start', span_id='start', at='2026-10-30T09:00:00Z', seconds=74, rate=1.5, device='test')])

    def test_native_sidecars_and_sermon_cli_read(self):
        home = self.root / 'copy'
        home.mkdir()
        archive = self.archive()
        native.write_book_study(home, archive)
        self.assertEqual(json.loads((home / 'sermon_recordings.json').read_text()), archive['sermon_recordings'])
        self.assertEqual(json.loads((home / 'listening_spans.json').read_text()), archive['listening_spans'])
        result = cli.cmd_my_sermons(self.db, SimpleNamespace(sermon='talk'), home)
        self.assertEqual(result['sermon']['recording']['choice']['startsAt'], 74)
        self.assertEqual(result['sermon']['started_at'], '2026-10-30T09:00:00Z')
        self.assertIn('Starts at 1:14', cli.show_my_sermons(result))
        self.assertIn('example.invalid/talk.mp3', cli.show_my_sermons(result))

    def test_whole_row_selection_including_tombstones_and_equal_time(self):
        rows = self.archive()['sermon_recordings']
        removed = dict(rows[0], removed_at='2026-10-30T09:01:00Z', updated_at='2026-10-30T09:01:00Z')
        for order in [rows + [removed], [removed] + rows]:
            self.assertTrue(sermon_record.recording(order, 'talk')['removed_at'])
        equal_time = dict(removed, updated_at=rows[0]['updated_at'])
        self.assertEqual(sermon_record.recording(rows + [equal_time], 'talk'), sermon_record.recording([equal_time] + rows, 'talk'))
        self.assertTrue(sermon_record.recording(rows + [equal_time], 'talk')['removed_at'])

    def test_sermon_command_alias_uses_the_existing_read(self):
        args = cli.parser().parse_args(['sermon', 'talk'])
        self.assertEqual(args.sermon, 'talk')
        self.assertEqual(args.command, 'sermon')

    def test_precise_order_survives_same_millisecond_iso_strings(self):
        live = self.archive()['sermon_recordings'][0]
        live['updated_at_reference'] = 1000.0002
        removed = dict(live, updated_at_reference=1000.0004, removed_at=live['updated_at'])
        self.assertTrue(sermon_record.recording([live, removed], 'talk')['removed_at'])

    def test_web_restore_ignores_both_families(self):
        from server.store import export_study, restore_study
        study = export_study(self.db)
        study.update({key: value for key, value in self.archive().items() if key != 'sermon_study'})
        restore_study(self.db, study)
        restored = export_study(self.db)
        self.assertNotIn('sermon_recordings', restored)
        self.assertNotIn('listening_spans', restored)
