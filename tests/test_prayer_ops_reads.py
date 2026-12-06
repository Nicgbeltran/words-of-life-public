"""Lane 5 transport and read regressions, entirely made-up study data."""
import io
import json
import unittest
from datetime import datetime, timezone
from types import SimpleNamespace
from unittest import mock
import test_store as fixture
import test_mcp
MODERN_META = test_mcp.MODERN_META
from server import cli, mcp, ops, prayer_record


class PrayerReadTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown
    exchange = test_mcp.McpTests.exchange

    def prayer_fixture(self):
        home = self.root / 'data'
        flags = [dict(id='request-ari', kind='request', purpose='prayer', label='Recovery', prayer_state='active'),
                 dict(id='monument-stella', kind='request', purpose='prayer', label='Thankful', prayer_state='answered',
                      answer='A made-up answer.', prayer_answered_on=None),
                 dict(id='answered-exact', kind='request', purpose='prayer', label='Provision', prayer_state='answered',
                      prayer_answered_on='2024-02-29')]
        (home / 'question_study.json').write_text(json.dumps(dict(version=1, questions=flags)))
        section = dict(version=1, details=[dict(id='request-ari', body='Made-up recovery words.', subject_kind='person',
                                                person_uid='fixture-person-ari', person_name='Ari')],
                       settings=[dict(id='prayer-settings', time_zone_id='America/Los_Angeles')],
                       hands=[dict(id='late', on='2026-10-12', candidate_uid='z', entries_json='[]'),
                              dict(id='imported', on='2026-10-12', candidate_uid='0/imported/imported',
                                   entries_json=json.dumps([dict(prayerUID='request-ari', label='Frozen recovery'),
                                                            dict(prayerUID=None, label='Unknown historical title')]),
                                   provenance_json=json.dumps(dict(version=1, rawEntries=[], blocks=[]))),
                              dict(id='empty', on='2026-10-11', candidate_uid='a', entries_json='[]')],
                       events=[dict(id='prayed/request-ari/2026-10-12', prayer_uid='request-ari', on='2026-10-12',
                                    evidence='imported')])
        (home / 'prayer_study.json').write_text(json.dumps(section))
        return home

    def test_cli_unifies_subjects_hand_wall_and_legacy_lists(self):
        home = self.prayer_fixture()
        result = cli.cmd_prayers(self.db, SimpleNamespace(answered=False, on='2026-10-12'), home)
        self.assertEqual([r['id'] for r in result['prayers']], ['request-ari'])
        self.assertEqual(result['requests'][0]['subject'], dict(kind='person', personUID='fixture-person-ari', personName='Ari'))
        self.assertEqual(result['requests'][0]['details']['body'], 'Made-up recovery words.')
        self.assertEqual(result['hand']['id'], 'imported')
        self.assertEqual(len(result['wall']), 2)
        text = cli.show_prayers(result)
        self.assertIn('Frozen recovery', text)
        self.assertIn('Standalone request', text)
        self.assertIn('Answered wall', text)
        self.assertEqual(cli.cmd_questions(self.db, SimpleNamespace(answered=True), home)['questions'], [])
        self.assertEqual(cli.cmd_actions(self.db, SimpleNamespace(done=True), home)['actions'], [])
        leap = cli.cmd_prayers(self.db, SimpleNamespace(answered=True, on='2028-02-29'), home)
        self.assertEqual([p['id'] for p in leap['on_this_day']], ['answered-exact'])
        self.assertEqual(cli.cmd_prayers(self.db, SimpleNamespace(on='2028-02-28'), home)['on_this_day'], [])

    def test_revision_reads_distinguish_accepted_import_base_from_later_writing(self):
        home = self.prayer_fixture()
        section = json.loads((home / 'prayer_study.json').read_text())
        section['revisions'] = [dict(id='import-base', prayer_uid='request-ari', body='Imported words', at='2026-07-01T00:00:00Z'),
                                dict(id='later-writing', prayer_uid='request-ari', base_uid='import-base', body='Later WoL words',
                                     author='the author', at='2026-10-12T00:00:00Z')]
        section['import_items'] = [dict(id='receipt', source_path='Prayer/Requests/Ari.md', fragment_key='request',
                                       content_hash='a' * 64, record_uid='request-ari', last_imported_revision_uid='import-base')]
        (home / 'prayer_study.json').write_text(json.dumps(section))
        result = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-12'), home)
        request = result['requests'][0]
        self.assertEqual(request['details']['body'], 'Later WoL words')
        self.assertEqual(request['details']['heads'], ['later-writing'])
        self.assertEqual([r['id'] for r in request['revisions']], ['later-writing', 'import-base'])
        self.assertEqual(result['import_items'][0]['last_imported_revision_uid'], 'import-base')

    def test_reading_hand_changes_nothing_and_distinguishes_absent_from_empty(self):
        home = self.prayer_fixture()
        before = {p.name: p.read_bytes() for p in home.iterdir() if p.is_file()}
        for day, expected in [('2026-10-11', []), ('2026-10-12', 'saved'), ('2026-10-13', None)]:
            result = cli.cmd_prayer_hand(self.db, SimpleNamespace(on=day), home)
            if expected == []:
                self.assertEqual(result['hand']['entries'], [])
            elif expected is None:
                self.assertIsNone(result['hand'])
            else:
                self.assertEqual(result['hand']['entries'][1]['prayerUID'], None)
        self.assertEqual(before, {p.name: p.read_bytes() for p in home.iterdir() if p.is_file()})
        self.assertFalse((home / 'Ops').exists())

    def test_shared_zone_and_strict_day_validation(self):
        home = self.prayer_fixture()
        self.assertEqual(prayer_record.day(home, now=datetime(2026, 10, 12, 1, tzinfo=timezone.utc)), '2026-10-11')
        for bad in ['2026-02-31', '2026-2-03', '20261012', '', 123]:
            with self.assertRaisesRegex(ValueError, 'exact date'):
                prayer_record.day(home, bad)
        (home / 'prayer_study.json').write_text(json.dumps(dict(settings=[dict(id='prayer-settings', time_zone_id='invalid-zone')])))
        with self.assertRaisesRegex(ValueError, 'Unknown shared'):
            prayer_record.day(home)

    def test_mcp_stdio_both_protocol_eras_read_prayer_data(self):
        self.prayer_fixture()
        for modern in (False, True):
            meta = {'_meta': MODERN_META} if modern else {}
            messages = [] if modern else [dict(jsonrpc='2.0', id='init', method='initialize',
                                                params=dict(protocolVersion='2025-11-25', capabilities={}))]
            messages += [dict(jsonrpc='2.0', id='p', method='tools/call',
                              params={**meta, 'name': 'prayers', 'arguments': {'on': '2026-10-12'}}),
                         dict(jsonrpc='2.0', id='h', method='tools/call',
                              params={**meta, 'name': 'prayer_hand', 'arguments': {'on': '2026-10-11'}}),
                         dict(jsonrpc='2.0', id='bad', method='tools/call',
                              params={**meta, 'name': 'prayer_hand', 'arguments': {'on': '2026-02-31'}})]
            replies = {r['id']: r for r in self.exchange(*messages)}
            self.assertFalse(replies['p']['result']['isError'])
            self.assertEqual(replies['p']['result']['structuredContent']['requests'][0]['subject']['personName'], 'Ari')
            self.assertEqual(replies['h']['result']['structuredContent']['hand']['entries'], [])
            self.assertTrue(replies['bad']['result']['isError'])
            self.assertEqual('resultType' in replies['p']['result'], modern)
        tool = next(t for t in mcp.tool_list() if t['name'] == 'prayer_hand')
        self.assertTrue(tool['annotations']['readOnlyHint'])

    def test_cli_command_is_routed_and_formats_saved_empty_hand(self):
        self.prayer_fixture()
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.root / 'data'), 'prayer-hand', '--on', '2026-10-11'], out, err), 0, err.getvalue())
        self.assertIn('(empty)', out.getvalue())

    def test_nonempty_canonical_and_legacy_hands_agree_in_cli_and_mcp(self):
        home = self.prayer_fixture()
        section = json.loads((home / 'prayer_study.json').read_text())
        for row in section['hands']:
            if row['id'] == 'imported':
                row['entries_json'] = json.dumps([
                    dict(prayerUID='request-ari', title='Dealt title'),
                    dict(prayerUID=None, label='Legacy unresolved title'),
                    dict(prayerUID=None, title='Canonical title', label='Obsolete alias')])
        (home / 'prayer_study.json').write_text(json.dumps(section))
        before = (home / 'prayer_study.json').read_bytes()
        expected = [dict(prayerUID='request-ari', title='Dealt title'),
                    dict(prayerUID=None, title='Legacy unresolved title'),
                    dict(prayerUID=None, title='Canonical title')]
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'prayer-hand', '--on', '2026-10-12'], out, err), 0, err.getvalue())
        for entry in expected:
            self.assertIn(entry['title'], out.getvalue())
        self.assertIn('✓ Dealt title', out.getvalue())
        self.assertNotIn('Obsolete alias', out.getvalue())
        result = cli.cmd_prayer_hand(self.db, SimpleNamespace(on='2026-10-12'), home)
        self.assertEqual(result['hand']['entries'], expected)
        for tool in ('prayer_hand', 'prayers'):
            response = self.exchange(dict(jsonrpc='2.0', id=tool, method='tools/call',
                params={'_meta': MODERN_META, 'name': tool, 'arguments': {'on': '2026-10-12'}}))[0]['result']
            self.assertFalse(response['isError'])
            self.assertEqual(response['structuredContent']['hand']['entries'], expected)
        self.assertEqual((home / 'prayer_study.json').read_bytes(), before)

    def test_native_archive_bridge_reads_saved_titles_through_both_tools(self):
        from test_native_export import NATIVE
        import subprocess
        import sys
        from pathlib import Path
        home = self.prayer_fixture()
        archive = json.loads(NATIVE.read_text())
        archive['question_study'] = json.loads((home / 'question_study.json').read_text())
        archive['prayer_study'] = json.loads((home / 'prayer_study.json').read_text())
        file = self.root / 'synthetic-native.json'
        file.write_text(json.dumps(archive))
        script = Path(__file__).parent / 'fixtures/read_prayer_archive.py'
        done = subprocess.run([sys.executable, str(script), str(file), str(self.source), '2026-10-12'],
                              capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 0, done.stderr)
        reads = json.loads(done.stdout)
        expected = [dict(prayerUID='request-ari', title='Frozen recovery'),
                    dict(prayerUID=None, title='Unknown historical title')]
        for key in ('prayer-hand', 'prayers', 'mcp_prayer_hand', 'mcp_prayers'):
            self.assertEqual(reads[key]['hand']['entries'], expected)
        self.assertIn('Frozen recovery', reads['text'])

    def test_date_only_and_undated_answers_stay_answered_in_question_and_action_reads(self):
        home = self.prayer_fixture()
        from server import question_record
        drawing = '11111111-2222-4333-8444-555555555555'
        for purpose, reader in [('question', question_record.questions), ('action', question_record.actions)]:
            for kind in ('ink', 'typed'):
                body = f'![Handwritten note](drawing:{drawing})' if kind == 'ink' else (
                    '? A made-up request' if purpose == 'question' else 'Action: A made-up request')
                notes = [dict(id='note', reference='Example 1:1', body=body)]
                for on in ('2026-10-12', None):
                    with self.subTest(purpose=purpose, kind=kind, on=on):
                        flag = dict(id='changed-kind', kind=kind, purpose=purpose, note_id='note', drawing_id=drawing,
                                    label='A made-up request', prayer_state='answered', answered_at=None,
                                    prayer_answered_on=on, answer='Kept story', answer_note_id='answer-note')
                        file = home / 'question_study.json'
                        file.write_text(json.dumps(dict(questions=[flag])))
                        before = file.read_bytes()
                        self.assertEqual(reader(notes, home), [])
                        row, = reader(notes, home, answered=True)
                        self.assertIs(row['is_answered'], True)
                        self.assertEqual(row['prayer_state'], 'answered')
                        self.assertEqual(row['prayer_answered_on'], on)
                        self.assertEqual((row['answer'], row['answer_note_id']), ('Kept story', 'answer-note'))
                        self.assertIsNone(row['answered_at'], 'never fabricate an instant from an exact day or no day')
                        self.assertEqual(file.read_bytes(), before, 'reading never changes the flag')
                        flag.update(prayer_state='active', prayer_answered_on=None)
                        file.write_text(json.dumps(dict(questions=[flag])))
                        reopened, = reader(notes, home)
                        self.assertEqual(reopened['id'], 'changed-kind')
                        self.assertIs(reopened['is_answered'], False)
                        self.assertIsNone(reopened['prayer_answered_on'])

    def test_shared_answer_rule_preserves_legacy_lines_and_explicit_reopening(self):
        from server import question_record
        home = self.prayer_fixture()
        notes = [dict(id='note', reference='Example 1:1', body='Answered: A made-up request')]
        file = home / 'question_study.json'
        file.write_text(json.dumps(dict(questions=[])))
        self.assertEqual(question_record.prayers(notes, home), [])
        row, = question_record.prayers(notes, home, answered=True)
        self.assertIs(row['is_answered'], True)
        self.assertTrue(row['answered_line'])
        self.assertIsNone(row['answered_at'])
        self.assertIsNone(row['prayer_answered_on'])
        # An explicit state overrides the legacy Answered: wording, as on the Swift side.
        file.write_text(json.dumps(dict(questions=[dict(id='reopened', kind='typed', purpose='prayer',
            note_id='note', label='A made-up request', prayer_state='active', answered_at=None)])))
        row, = question_record.prayers(notes, home)
        self.assertIs(row['is_answered'], False)
        self.assertEqual(prayer_record.prayers(notes, home)[0]['is_answered'], row['is_answered'])


class PrayerTransportTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_assumptions_survive_write_and_cli_transport_on_check_and_apply(self):
        payload = dict(ops=[dict(op='importPrayerUpdate', prayerUID='earlier-request')], assumeUIDs=['earlier-request'])
        folder = self.root / 'ops'
        for dry in (False, True):
            ident, path = ops.write(payload, 'local-import', 'Import synthetic prayers', dry_run=dry, folder=folder)
            data = json.loads(path.read_text())
            self.assertEqual(data['assumeUIDs'], ['earlier-request'])
            self.assertEqual(data['dryRun'], dry)
            args = SimpleNamespace(inbox='synthetic', ops_json=json.dumps(payload), file=None, dry_run=dry,
                                   model='local-import', request='Import synthetic prayers', author='the author', cite=[],
                                   timeout=0, no_open=True)
            with mock.patch('server.ops.apply', return_value={'status': 'sent'}) as apply:
                cli.cmd_ops(self.db, args, self.root / 'data')
            self.assertEqual(apply.call_args.args[0], payload)
        for assumptions in (None, False, 'parent', [None], [''], [123]):
            with self.assertRaisesRegex(ValueError, 'assumeUIDs'):
                ops.write(dict(payload, assumeUIDs=assumptions), 'm', 'r', folder=folder)

    def test_mcp_preserves_assumptions_and_rejects_bad_types(self):
        spec = mcp.TOOLS['change_study']
        given = dict(ops=[dict(op='prayed', personUID='fixture-person', on='2026-10-12')], assumeUIDs=['earlier'], model='m', request='r')
        translated = spec[5](given)
        self.assertEqual(json.loads(translated['ops_json']), {'ops': given['ops'], 'assumeUIDs': ['earlier']})
        self.assertIsNone(mcp.check_arguments(spec[2], given))
        self.assertIsNotNone(mcp.check_arguments(spec[2], dict(given, assumeUIDs=[123])))


if __name__ == '__main__':
    unittest.main()
