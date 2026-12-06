"""Synthetic schema-v2 reads through the same CLI/MCP snapshot projection."""
import json
import tempfile
import unittest
from pathlib import Path
from server import prayer_record

PERSON = '10000000-0000-4000-8000-000000000008'
OTHER = '10000000-0000-4000-8000-000000000009'
DAY = '2026-10-13'


class PrayerSchemaReadTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.data = dict(version=1, schema_revision=2, records={}, events=[], updates=[], details=[dict(id='r', body='Synthetic words')])
        self.flags = [dict(id='r', purpose='prayer', kind='request', label='Synthetic request', prayer_state='active')]

    def version(self, kind, uid, target, payload, base=None, merges=(), at=None):
        row = dict(id=uid, target_uid=target, payload_json=json.dumps(payload), base_uid=base,
                   merge_uids_json=json.dumps(list(merges)), created_at=at or '2026-10-13T10:00:00.000Z',
                   updated_at=at or '2026-10-13T10:00:00.000Z', rank=0, removed_at=None)
        self.data['records'].setdefault(kind, []).append(row)
        return row

    def save(self):
        (self.home / 'prayer_study.json').write_text(json.dumps(self.data))
        (self.home / 'question_study.json').write_text(json.dumps(dict(version=1, questions=self.flags)))

    def read(self, **kwargs):
        self.save()
        return prayer_record.read([], self.home, on=DAY, **kwargs)

    def test_cancellation_overrides_late_live_copy_and_unresolved_restore_until_explicit_merge(self):
        self.data['events'] = [dict(id='e', prayer_uid='r', on=DAY, evidence='tapped'), dict(id='late', prayer_uid='r', on=DAY, evidence='imported')]
        key = 'prayer/r/' + DAY
        self.version('PrayerEventChange', 'cancel', key, dict(cancelled=True, reason='Removed'))
        self.version('PrayerEventChange', 'restore', key, dict(cancelled=False), base='cancel')
        self.version('PrayerEventChange', 'offline-cancel', key, dict(cancelled=True), base='cancel')
        self.assertEqual(self.read()['events'], [])
        result = self.read(include_removed=True, request='r')
        self.assertIsNotNone(result['events'][0]['removed_at'])
        self.assertEqual({r['id'] for r in result['records']['PrayerEventChange']}, {'cancel', 'restore', 'offline-cancel'})
        self.version('PrayerEventChange', 'merged-restore', key, dict(cancelled=False), base='restore', merges=['offline-cancel'])
        self.assertIsNone(self.read()['events'][0]['removed_at'])
        self.assertEqual(prayer_record.events(self.home), prayer_record.events(prayer_record.Snapshot(self.home)))

    def test_day_correction_retains_cancelled_source_and_live_destination(self):
        self.data['events'] = [dict(id='old', prayer_uid='r', on='2026-10-12', evidence='tapped'), dict(id='new', prayer_uid='r', on=DAY, evidence='tapped')]
        self.version('PrayerEventChange', 'correct', 'prayer/r/2026-10-12', dict(cancelled=True, correctedTo=DAY, reason='Corrected day'))
        result = self.read(request='r')
        history = result['prayers'][0]['history']['events']
        self.assertEqual(len(history), 2)
        self.assertIsNotNone(history[0]['removed_at'])
        self.assertIsNone(history[1]['removed_at'])
        self.assertEqual(len(result['events']), 1)

    def test_answer_revisions_endings_and_amended_developments_keep_original_history(self):
        self.version('PrayerAnswerEpisode', 'episode', 'r', dict(prayerUID='r', on='2026-10-11', text='Original answer'))
        self.version('PrayerAnswerRevision', 'answer-edit', 'episode', dict(prayerUID='r', on=None, text='Corrected answer'), base='episode')
        self.version('PrayerStateChange', 'answered', 'r', dict(state='answered', on='2026-10-11', answerEpisodeUID='episode', explanation=''))
        self.data['updates'] = [dict(id='u', prayer_uid='r', on='2026-10-12', text='Original development')]
        self.version('PrayerUpdateAmendment', 'amend', 'u', dict(on=DAY, text='Corrected development', removed=True))
        result = self.read(request='r', answered=True, include_removed=True)
        prayer = result['prayers'][0]
        self.assertTrue(prayer['is_answered']); self.assertEqual(prayer['answer'], 'Corrected answer')
        self.assertIsNone(prayer['prayer_answered_on'])
        self.assertEqual(prayer['updates'][0]['original']['text'], 'Original development')
        self.assertEqual(prayer['updates'][0]['text'], 'Corrected development')
        self.assertEqual(prayer['history']['answer_episodes'][0]['original']['payload']['text'], 'Original answer')
        self.version('PrayerStateChange', 'ended', 'r', dict(state='situation-changed', on=DAY, explanation='Situation changed'), base='answered')
        result = self.read(request='r', status='situation-changed')
        self.assertFalse(result['prayers'][0]['is_answered']); self.assertEqual(result['wall'], [])
        self.assertEqual(result['prayers'][0]['answer'], 'Corrected answer')
        self.assertEqual(len(result['prayers'][0]['history']['answer_episodes']), 1)
        self.assertEqual(result['prayers'][0]['history']['original_updates'][0]['text'], 'Original development')

    def test_atomic_roles_old_pin_and_thanksgiving_link_match_native_authority(self):
        self.data['details'] = [dict(id='r', subject_kind='person', person_uid=OTHER, person_name='Wrong mirror',
            requested_by_uid=OTHER, requested_by_name='Wrong requester', pray_on_kind='none', pray_on_value='',
            thanksgiving_source_uid='original',
            association_json=json.dumps(dict(clock=10, subjectKind='person', personUID=PERSON, personName='Kept name')),
            requester_json=json.dumps(dict(clock=10, personUID=PERSON, name='Kept requester')),
            schedule_json=json.dumps(dict(clock=10, kind='weekday', value='tuesday')))]
        prayer = self.read(person=PERSON)['prayers'][0]
        self.assertEqual(prayer['subject']['personUID'], PERSON)
        self.assertEqual(prayer['subject']['personName'], 'Kept name')
        self.assertEqual(prayer['details']['requested_by_name'], 'Kept requester')
        self.assertEqual(prayer['details']['pray_on_value'], 'tuesday')
        self.assertEqual(prayer['details']['thanksgiving_source_uid'], 'original')

    def test_person_only_hand_manual_additions_and_history_do_not_create_requests_or_evidence(self):
        self.version('PrayerPersonCard', 'card', PERSON, dict(personUID=PERSON, name='Synthetic person', dailyEnabled=True, category='personal', priority='normal', removed=False))
        self.version('PrayerPersonCard', 'other-card', OTHER, dict(personUID=OTHER, name='Unselected private name', dailyEnabled=True, removed=False))
        self.version('PrayerSessionAddition', 'addition', DAY + '/' + PERSON, dict(on=DAY, personUID=PERSON, title='Added person', removed=False))
        self.version('PrayerSessionAddition', 'other-addition', DAY + '/' + OTHER, dict(on=DAY, personUID=OTHER, title='Unselected private addition', removed=False))
        self.data['hands'] = [dict(id='hand', on=DAY, candidate_uid='saved', entries_json=json.dumps([dict(prayerUID='person-card/' + PERSON, title='Original person label')]), provenance_json='{}')]
        self.data['events'] = [dict(id='person-e', person_uid=PERSON, on=DAY, evidence='tapped'), dict(id='request-e', prayer_uid=PERSON, on=DAY, evidence='tapped'), dict(id='older-person', person_uid=PERSON, on='2026-10-12', evidence='tapped')]
        result = self.read(person=PERSON)
        self.assertEqual(result['prayers'], [])
        self.assertEqual(result['hand']['rows'][0]['entry']['title'], 'Original person label')
        self.assertTrue(result['hand']['rows'][0]['is_prayed'])
        self.assertEqual(result['hand']['manual_rows'][0]['entry']['title'], 'Added person')
        self.assertEqual(len(result['person_events']), 2)
        self.assertEqual(result['events'][0]['id'], f'prayed/person/{PERSON}/{DAY}')
        self.assertNotIn('Unselected private', json.dumps(result))
        self.assertEqual(len(result['people']), 1)
        self.assertEqual(len(result['records']['PrayerSessionAddition']), 1)

    def test_all_new_version_collections_have_bounded_scoped_read_adapters_and_cursors(self):
        for n in range(3):
            self.version('PrayerWritingDraft', f'draft-{n}', 'draft', dict(kind='review', writing=f'Kept writing {n}', sourceUID='r', disposition='pending'))
            self.version('PrayerSchedule', f'schedule-{n}', 'r', dict(weekdays=[2], startsOn=DAY), base=f'schedule-{n-1}' if n else None)
        self.version('PrayerNamedView', 'view', 'view', dict(name='Unscoped view', definition={}, removed=False))
        pages = []; cursor = None
        while True:
            result = self.read(limit=1, cursor=cursor, request='r'); pages += result['records']['PrayerWritingDraft']
            self.assertLessEqual(len(result['records']['PrayerSchedule']), 1)
            self.assertEqual(result['records']['PrayerNamedView'], [])
            cursor = result['next_cursor']
            if not cursor: break
        self.assertEqual({r['id'] for r in pages}, {'draft-0', 'draft-1', 'draft-2'})
        result = self.read(request='r', limit=1)
        self.assertIsNotNone(result['history_next_cursor'])
        next_result = self.read(request='r', limit=1, history_cursor=result['history_next_cursor'])
        self.assertNotEqual(result['prayers'][0]['history']['PrayerSchedule'], next_result['prayers'][0]['history']['PrayerSchedule'])
        self.assertEqual(self.read()['records']['PrayerNamedView'][0]['payload']['name'], 'Unscoped view')

    def test_redirected_history_keeps_source_ids_and_original_hand_labels(self):
        self.version('PrayerRequestRedirect', 'redirect', 'old', dict(destinationUID='r', manifest={'updates': ['old-update']}, reason='Reviewed merge', removed=False))
        self.data['updates'] = [dict(id='old-update', prayer_uid='old', on=DAY, text='Original source development')]
        self.version('PrayerAnswerEpisode', 'old-answer', 'old', dict(prayerUID='old', on=None, text='Old answer'))
        result = self.read(request='r')
        row = result['prayers'][0]
        self.assertEqual(row['history_origins'], ['old', 'r'])
        self.assertEqual(row['updates'][0]['prayer_uid'], 'old')
        self.assertEqual(result['records']['PrayerAnswerEpisode'][0]['target_uid'], 'old')
        self.assertEqual(row['history']['answer_episodes'][0]['current']['prayerUID'], 'old')

    def test_malformed_version_payload_refuses_instead_of_guessing_live_evidence(self):
        self.data['events'] = [dict(id='e', prayer_uid='r', on=DAY, evidence='tapped')]
        row = self.version('PrayerEventChange', 'bad', 'prayer/r/' + DAY, dict(cancelled=True))
        row['payload_json'] = 'not json'
        self.save()
        with self.assertRaisesRegex(ValueError, 'cannot be read'):
            prayer_record.read([], self.home, on=DAY)

    def test_scoped_composite_passages_and_alias_overlay_keep_unrelated_boundaries_out(self):
        self.version('PrayerPassageAttachment', 'passage', 'r/Example/1/1-2', dict(resource='NASB95', book='Example', chapter=1, start=1, end=2, sourceHash='synthetic', removed=False))
        self.version('PrayerPassageAttachment', 'other-passage', 'other/Example/1/1-2', dict(resource='NASB95', book='Example', chapter=1, start=1, end=2, sourceHash='unselected', removed=False))
        self.version('PrayerDisclosureBoundary', 'global-boundary', 'unselected-global', dict(on=DAY, statement='Unselected private boundary', personUID=None, kinds=['contact'], removed=False))
        self.data['hands'] = [dict(id='hand', on=DAY, candidate_uid='saved', entries_json=json.dumps([dict(prayerUID=None, title='Original unresolved label')]), provenance_json='{}')]
        original = self.data['hands'][0]['entries_json']
        self.version('PrayerHandAlias', 'alias', 'hand/0', dict(handUID='hand', index=0, originalTitle='Original unresolved label', prayerUID='r', removed=False))
        result = self.read(request='r')
        self.assertEqual(result['hand']['rows'][0]['entry']['prayerUID'], 'r')
        self.assertEqual(result['hand']['rows'][0]['entry']['title'], 'Original unresolved label')
        self.assertIsNone(result['hand']['rows'][0]['entry']['original_prayer_uid'])
        self.assertEqual(self.data['hands'][0]['entries_json'], original)
        self.assertEqual(len(result['records']['PrayerPassageAttachment']), 1)
        self.assertEqual(len(result['prayers'][0]['history']['PrayerPassageAttachment']), 1)
        self.assertEqual(result['records']['PrayerDisclosureBoundary'], [])
        self.assertNotIn('Unselected private', json.dumps(result))
        self.assertEqual(result['record_heads']['PrayerPassageAttachment'], [dict(target_uid='r/Example/1/1-2', version_uid='passage')])

    def test_wrong_boolean_or_missing_cancellation_field_refuses_live_projection(self):
        self.data['events'] = [dict(id='e', prayer_uid='r', on=DAY, evidence='tapped')]
        row = self.version('PrayerEventChange', 'bad', 'prayer/r/' + DAY, {})
        for value in [{}, dict(cancelled='false'), dict(cancelled=None)]:
            with self.subTest(value=value):
                row['payload_json'] = json.dumps(value); self.save()
                with self.assertRaisesRegex(ValueError, 'cannot be read'):
                    prayer_record.events(self.home)
        row['payload_json'] = json.dumps(dict(cancelled=True)); row.pop('created_at'); self.save()
        with self.assertRaisesRegex(ValueError, 'cannot be read'):
            prayer_record.events(self.home)

    def test_atomic_pin_and_roles_survive_combined_history_projection(self):
        self.data['details'][0].update(
            subject_kind='topic', person_name='Wrong recipient mirror', requested_by_name='Wrong requester mirror',
            pray_on_kind='date', pray_on_value='2099-01-01',
            association_json=json.dumps(dict(clock=20, subjectKind='person', personUID=PERSON, personName='Atomic recipient')),
            requester_json=json.dumps(dict(clock=30, personUID=OTHER, name='Atomic requester')),
            schedule_json=json.dumps(dict(clock=40, kind='weekday', value='monday')))
        self.version('PrayerRequestRedirect', 'redirect', 'old', dict(destinationUID='r', manifest={'updates': ['old-update']}, removed=False))
        self.data['updates'] = [dict(id='old-update', prayer_uid='old', on=DAY, text='Original source development')]
        row = self.read(request='r')['prayers'][0]
        self.assertEqual(row['roles']['personName'], 'Atomic recipient')
        self.assertEqual(row['roles']['requestedByName'], 'Atomic requester')
        self.assertEqual(row['details']['pray_on_kind'], 'weekday')
        self.assertEqual(row['details']['pray_on_value'], 'monday')
        self.assertEqual(row['updates'][0]['prayer_uid'], 'old')
        self.assertEqual(row['history_origins'], ['old', 'r'])

    def test_redirected_request_scope_retains_source_evidence_and_boundary_without_other_writing(self):
        self.version('PrayerRequestRedirect', 'redirect', 'old', dict(destinationUID='r', manifest={}, removed=False))
        self.data['events'] = [dict(id='old-prayer', prayer_uid='old', on=DAY, evidence='tapped'),
                               dict(id='other-prayer', prayer_uid='other', on=DAY, evidence='tapped')]
        self.version('PrayerDisclosureBoundary', 'old-boundary', 'old', dict(on=DAY, statement='Source boundary', kinds=['sharing'], removed=False))
        self.version('PrayerDisclosureBoundary', 'other-boundary', 'other', dict(on=DAY, statement='Unselected private boundary', kinds=['sharing'], removed=False))
        result = self.read(request='r')
        self.assertEqual([e['prayer_uid'] for e in result['events']], ['old'])
        self.assertEqual([b['id'] for b in result['boundaries']], ['old-boundary'])
        self.assertEqual([b['id'] for b in result['records']['PrayerDisclosureBoundary']], ['old-boundary'])
        self.assertNotIn('Unselected private', json.dumps(result))
