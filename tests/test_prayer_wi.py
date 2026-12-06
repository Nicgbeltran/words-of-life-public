"""WI regressions: made-up fixture data, no installed app or real source access."""
import json
import unittest
from types import SimpleNamespace
from unittest import mock
from server import cli, prayer_import, prayer_record
import test_prayer_ops_reads as read_fixture
import test_prayer_import as import_fixture


class SnapshotReadTests(unittest.TestCase):
    setUp = read_fixture.PrayerReadTests.setUp
    tearDown = read_fixture.PrayerReadTests.tearDown
    prayer_fixture = read_fixture.PrayerReadTests.prayer_fixture

    def test_one_prayer_and_flag_snapshot_for_list_wall_and_hand(self):
        home = self.prayer_fixture()
        original = prayer_record.booknotes.read
        with mock.patch.object(prayer_record.booknotes, 'read', wraps=original) as reading:
            result = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-12'), home)
        paths = [str(call.args[0]) for call in reading.call_args_list]
        self.assertEqual(paths.count(str(home / prayer_record.FILE)), 1)
        self.assertEqual(paths.count(str(home / 'question_study.json')), 1)
        self.assertTrue(result['hand']['rows'][0]['is_prayed'])
        self.assertEqual(result['freshness']['state'], 'unknown')

    def test_scopes_cover_wall_events_receipts_and_hand_provenance(self):
        home = self.prayer_fixture()
        result = prayer_record.read([], home, on='2026-10-12', person='fixture-person-ari', detail='summary')
        self.assertEqual([r['id'] for r in result['prayers']], ['request-ari'])
        self.assertEqual(result['wall'], [])
        self.assertEqual(result['import_items'], [])
        self.assertEqual(len(result['hand']['rows']), 1)
        self.assertNotIn('provenance_json', result['hand'])
        self.assertNotIn('details', result['prayers'][0])
        self.assertEqual(prayer_record.read([], home, on='2026-10-12', request='missing')['prayers'], [])
        self.assertEqual(prayer_record.read([], home, on='2026-10-12', query='recovery')['wall'], [])

    def test_cursor_is_bounded_scoped_and_rejects_changed_source(self):
        home = self.prayer_fixture()
        first = prayer_record.read([], home, on='2026-10-12', answered=True, limit=1)
        self.assertEqual(len(first['prayers']), 1)
        second = prayer_record.read([], home, on='2026-10-12', answered=True, limit=1, cursor=first['next_cursor'])
        self.assertNotEqual(first['prayers'][0]['id'], second['prayers'][0]['id'])
        for args in (dict(limit=0), dict(limit=True), dict(detail='everything'), dict(status='unknown')):
            with self.assertRaises(ValueError):
                prayer_record.read([], home, on='2026-10-12', **args)
        with self.assertRaisesRegex(ValueError, 'cursor'):
            prayer_record.read([], home, on='2026-10-12', answered=True, limit=1, person='fixture-person-ari', cursor=first['next_cursor'])
        data = json.loads((home / prayer_record.FILE).read_text())
        data['details'][0]['body'] += ' Changed locally.'
        (home / prayer_record.FILE).write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'stale'):
            prayer_record.read([], home, on='2026-10-12', answered=True, limit=1, cursor=first['next_cursor'])

    def test_selected_request_history_has_a_separate_bounded_cursor(self):
        home = self.prayer_fixture()
        data = json.loads((home / prayer_record.FILE).read_text())
        data['updates'] = [dict(id=f'update-{i}', prayer_uid='request-ari', on='2026-10-12', text=f'Synthetic update {i}') for i in range(5)]
        (home / prayer_record.FILE).write_text(json.dumps(data))
        first = prayer_record.read([], home, on='2026-10-12', request='request-ari', limit=2)
        self.assertEqual(len(first['requests'][0]['updates']), 2)
        self.assertEqual(first['requests'][0]['updates_total'], 5)
        second = prayer_record.read([], home, on='2026-10-12', request='request-ari', limit=2, history_cursor=first['history_next_cursor'])
        self.assertEqual(second['requests'][0]['updates'][0]['id'], 'update-2')
        with self.assertRaisesRegex(ValueError, 'exact request'):
            prayer_record.read([], home, on='2026-10-12', limit=2, history_cursor=first['history_next_cursor'])

    def test_extra_prayer_evidence_survives_competing_or_absent_membership(self):
        home = self.prayer_fixture()
        data = json.loads((home / prayer_record.FILE).read_text())
        data['events'] += [dict(id='extra', prayer_uid='answered-exact', on='2026-10-12', evidence='tapped'),
                           dict(id='person', person_uid='fixture-person-ari', on='2026-10-12', evidence='tapped')]
        (home / prayer_record.FILE).write_text(json.dumps(data))
        result = prayer_record.read([], home, on='2026-10-12')
        self.assertEqual([r['entry']['prayerUID'] for r in result['hand']['also_prayed']], ['answered-exact', 'person-card/fixture-person-ari'])
        self.assertEqual(result['hand']['also_prayed'][0]['source_state'], 'answered')
        person = prayer_record.read([], home, on='2026-10-12', person='fixture-person-ari')
        self.assertEqual(len(person['events']), 2)
        self.assertEqual(result['hand']['candidate_uids'], ['0/imported/imported', 'z'])

    def test_hand_tombstone_wins_before_physical_copy_filtering(self):
        home = self.prayer_fixture()
        data = json.loads((home / prayer_record.FILE).read_text())
        original = next(r for r in data['hands'] if r['id'] == 'imported')
        data['hands'].append(dict(original, removed_at='2026-10-13T00:00:00Z', updated_at='2026-10-13T00:00:00Z'))
        (home / prayer_record.FILE).write_text(json.dumps(data))
        result = prayer_record.read([], home, on='2026-10-12')
        self.assertEqual(result['hand']['id'], 'late')
        self.assertEqual(result['hand']['candidate_uids'], ['z'])

    def test_failed_export_is_not_a_failed_mutation_or_fresh_read(self):
        home = self.prayer_fixture()
        (home / 'prayer_archive_status.json').write_text(json.dumps(dict(state='failed', revision='old-export',
            exported_at='2026-10-11T08:00:00Z', attempted_revision='new-save', retry=dict(op='retryPrayerArchive'))))
        result = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-12'), home)
        self.assertEqual(result['freshness']['revision'], 'old-export')
        self.assertIn('failed', cli.show_prayers(result))
        text = cli.show_ops(dict(id='synthetic', status='done', ran=True, dry_run=False, changed=1, results=[], problems=[], archive=result['freshness']))
        self.assertIn('failed', text)
        self.assertIn('retryPrayerArchive', text)

    def test_complete_scope_excludes_other_note_candidates_and_person_only_evidence(self):
        home = self.prayer_fixture()
        data = json.loads((home / 'question_study.json').read_text())
        data['questions'].append(dict(id='changed', kind='typed', purpose='prayer', note_id='missing-note', label='Earlier words'))
        (home / 'question_study.json').write_text(json.dumps(data))
        prayer = json.loads((home / prayer_record.FILE).read_text())
        prayer['details'].append(dict(id='changed', subject_kind='person', person_uid='fixture-person-ari', body='Retained words'))
        prayer['events'].append(dict(id='person', person_uid='fixture-person-ari', on='2026-10-12', evidence='tapped'))
        (home / prayer_record.FILE).write_text(json.dumps(prayer))
        notes = [dict(id='unrelated-note', reference='Made-up', body='Prayer: Unrelated private writing')]
        scoped = prayer_record.read(notes, home, on='2026-10-12', request='changed', person='fixture-person-ari')
        self.assertEqual(scoped['prayers'][0]['source_candidates'], [])
        self.assertNotIn('Unrelated private writing', json.dumps(scoped))
        self.assertEqual(scoped['events'], [])
        for scope in (dict(request='missing'), dict(status='answered'), dict(query='no-match')):
            self.assertEqual(prayer_record.read(notes, home, on='2026-10-12', person='fixture-person-ari', **scope)['events'], [])

    def test_hand_and_extra_rows_and_evidence_advance_independently(self):
        home = self.prayer_fixture()
        data = json.loads((home / prayer_record.FILE).read_text())
        winner = next(r for r in data['hands'] if r['id'] == 'imported')
        winner['entries_json'] = json.dumps([dict(prayerUID='request-ari', title='First'), dict(prayerUID=None, title='Unresolved second')])
        data['events'] += [dict(id='x', prayer_uid='answered-exact', on='2026-10-12', evidence='tapped'),
                           dict(id='y', prayer_uid='answered-undated', on='2026-10-12', evidence='imported')]
        (home / prayer_record.FILE).write_text(json.dumps(data))
        for hand_only in (False, True):
            seen = dict(rows=[], also_prayed=[], events=[])
            cursor = None
            for _ in range(20):
                page = prayer_record.read([], home, on='2026-10-12', hand_only=hand_only, limit=1, cursor=cursor)
                for key in ('rows', 'also_prayed'):
                    seen[key] += [r['id'] for r in page['hand'][key]]
                seen['events'] += [r['id'] for r in page['events']]
                cursor = page['next_cursor']
                if not cursor:
                    break
            self.assertFalse(cursor)
            self.assertEqual(len(seen['rows']), 2)
            self.assertEqual(len(seen['also_prayed']), 2)
            self.assertEqual(len(seen['events']), 3)
            for values in seen.values():
                self.assertEqual(len(values), len(set(values)))


class ReviewTests(unittest.TestCase):
    setUp = import_fixture.PrayerImportTests.setUp
    read = import_fixture.PrayerImportTests.read
    review = import_fixture.PrayerImportTests.review
    ops = import_fixture.PrayerImportTests.ops
    runner = import_fixture.PrayerImportTests.runner
    apply = import_fixture.PrayerImportTests.apply

    def test_review_contract_counts_and_selected_candidate_need_observed_import_base(self):
        prepared = self.review()
        review = prayer_import.review_model(prepared)
        self.assertEqual(review['expected'], len(prayer_import.planned_pairs(prepared['scanned'])))
        self.assertEqual(review['accepted'], 0)
        self.assertEqual(len(review['unresolved']), 1)
        payload = next(op for op in self.ops(prepared) if op['op'] == 'importPrayer')
        candidate = dict(ops=[payload], previousHash='a' * 64)
        with self.assertRaisesRegex(ValueError, 'base'):
            prayer_import.reviewed_candidate(candidate)
        accepted = prayer_import.reviewed_candidate(candidate, base='observed-import-base')
        self.assertEqual(accepted['base'], 'observed-import-base')
        self.assertEqual(accepted['fields'], ['body'])

    def test_edited_update_occurrence_is_reviewed_without_assigning_a_new_source_identity(self):
        prepared = self.review()
        self.assertEqual(self.apply(prepared)['status'], 'done')
        path = self.vault / 'Prayer/Requests/Ari- recovery.md'
        path.write_text(path.read_text().replace('A made-up development.', 'Explicitly changed update.'))
        held = prayer_import.prepare(self.vault, self.out)
        day = next(r for r in held['revisions'] if r.get('reason') == 'reconcile-day-updates')
        old = day['previousItems'][0]
        prayer_import.write_json(self.out / 'update-review.json', dict(version=1, days=[dict(reviewHash=day['reviewHash'],
            choices=[dict(recordUID=old['recordUID'], position=1)])]))
        reviewed = prayer_import.prepare(self.vault, self.out)
        acceptance = next(op for op in self.ops(reviewed) if op['op'] == 'acceptPrayerImport')
        self.assertEqual(acceptance['payload']['uid'], old['recordUID'])
        self.assertEqual(acceptance['previousHash'], old['contentHash'])
        self.assertEqual(acceptance['payload']['text'], 'Explicitly changed update.')
        self.assertFalse(any(r.get('reason') == 'reconcile-day-updates' for r in reviewed['revisions']))
        # Decisions are bound to the exact source/previous receipts; an intervening edit is held again.
        path.write_text(path.read_text().replace('Explicitly changed update.', 'Changed after review.'))
        again = prayer_import.prepare(self.vault, self.out)
        self.assertTrue(any(r.get('reason') == 'reconcile-day-updates' for r in again['revisions']))

    def test_entire_removed_update_day_requires_explicit_recoverable_removal(self):
        prepared = self.review(); self.apply(prepared)
        path = self.vault / 'Prayer/Requests/Ari- recovery.md'
        path.write_text(path.read_text().replace('- **2026-07-02** — A made-up development.\n', ''))
        held = prayer_import.prepare(self.vault, self.out)
        day = next(r for r in held['revisions'] if r.get('reason') == 'reconcile-day-updates' and r['on'] == '2026-07-02')
        prayer_import.write_json(self.out / 'update-review.json', dict(version=1, days=[dict(reviewHash=day['reviewHash'],
            choices=[dict(recordUID=r['recordUID'], position=None) for r in day['previousItems']])]))
        reviewed = prayer_import.prepare(self.vault, self.out)
        removal = next(op for op in self.ops(reviewed) if op.get('action') == 'removeUpdate')
        self.assertEqual(removal['update'], day['previousItems'][0]['recordUID'])
        self.assertNotIn('delete', json.dumps(removal))

    def test_native_confirmation_preserves_only_the_verified_prefix(self):
        prepared = self.review()
        path = prepared['files'][0]
        ops = prayer_import.load_json(path)['ops']
        report = dict(ran=True, dry_run=False, problems=['stopped'], results=[dict(index=1, op=ops[0]['op'], status='did', made=dict(importedBase='exact-base'))])
        result = prayer_import.confirm_native_report(self.out, prepared['scanned']['names'], path, report)
        self.assertEqual(result, dict(complete=False, confirmed=1))
        receipts = prayer_import.receipt_state(self.out)
        self.assertEqual(len(receipts['confirmed']), 1)
        self.assertEqual(receipts['records'][ops[0]['uid']]['lastImportedRevisionUID'], 'exact-base')
        with self.assertRaises(ValueError):
            prayer_import.confirm_native_report(self.out, {}, self.vault / 'escaped.ops.json', report)

    def test_historical_acceptance_skip_never_replaces_latest_hash_or_base(self):
        prepared = self.review()
        original = next(op for op in self.ops(prepared) if op['op'] == 'importPrayer')
        uid = original['uid']
        current = dict(original['source'], contentHash='f' * 64, recordUID=uid, lastImportedRevisionUID='latest-base')
        old = dict(original['source'], recordUID=uid, lastImportedRevisionUID='old-base')
        state = dict(version=1, namespace=prayer_import.NAMESPACE, confirmed={}, items={}, records={uid: current}, history={uid: {old['contentHash']: old, current['contentHash']: current}})
        prayer_import.write_json(self.out / 'receipts.json', state)
        replay = dict(op='acceptPrayerImport', payload=original, previousHash='e' * 64, base='old-base')
        path = self.out / 'historical.ops.json'
        prayer_import.write_json(path, dict(ops=[replay]))
        prayer_import.confirm_native_report(self.out, prepared['scanned']['names'], path,
            dict(ran=True, dry_run=False, problems=[], results=[dict(index=1, op='acceptPrayerImport', status='skip', made={})]))
        self.assertEqual(prayer_import.receipt_state(self.out)['records'][uid], current)
        _, candidates, _ = prayer_import.batches(prepared['scanned'], prayer_import.receipt_state(self.out))
        self.assertFalse(any(r.get('recordUID') == uid for r in candidates))

    def test_native_receipts_resume_review_and_ignore_later_alias_repair_clock(self):
        prepared = self.review()
        original = next(op for op in self.ops(prepared) if op['op'] == 'importPrayer')
        uid = original['uid']
        old = dict(original['source'], recordUID=uid, lastImportedRevisionUID='old-base', acceptedAt=10.001)
        latest = dict(old, contentHash='f' * 64, lastImportedRevisionUID='latest-base', acceptedAt=10.002)
        alias = dict(old, sourcePath='Prayer/Requests/Renamed.md', acceptedAt=99)
        state = prayer_import.reconcile_native_receipts(self.out, prepared['scanned']['names'], [alias, latest, old])
        self.assertEqual(state['records'][uid], latest)
        self.assertEqual(set(state['history'][uid]), {old['contentHash'], latest['contentHash']})
        path = self.vault / old['sourcePath']
        path.write_text(path.read_text().replace(original['body'].split('\n')[0], 'Changed after reopening.'))
        changed = prayer_import.prepare(self.vault, self.out)
        candidate = next(r for r in changed['revisions'] if r.get('recordUID') == uid)
        self.assertEqual(candidate['previousHash'], latest['contentHash'])
        # Losing the local receipt file is repaired entirely from persisted native provenance.
        (self.out / 'receipts.json').unlink()
        restored = prayer_import.reconcile_native_receipts(self.out, prepared['scanned']['names'], [old, latest])
        self.assertEqual(restored['records'][uid]['lastImportedRevisionUID'], 'latest-base')
