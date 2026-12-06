"""Synthetic native prayer archives; no vault, real study or network."""
import hashlib
import json
import tempfile
import unittest
from pathlib import Path
from server import native, prayer_record, question_record


class PrayerRecordTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.study = {'prayer_study': {'version': 1}, 'question_study': {'version': 1, 'questions': []}}
        self.notes = [{'id': 'note', 'reference': 'Example 1:1', 'quote': 'Made-up words',
                       'body': 'Prayer: Courage for Robin\nAnswered: A thankful story\n? Why now?\nAction: Call Robin\n![Handwritten note](drawing:11111111-2222-4333-8444-555555555555)'}]

    def save(self):
        native.write_book_study(self.home, self.study)

    def flag(self, uid='request', **values):
        row = {'id': uid, 'purpose': 'prayer', 'kind': 'request', 'label': 'A made-up request',
               'note_id': '', 'drawing_id': '', 'prayer_state': 'active', 'answered_at': None,
               'created_at': '2026-10-01T00:00:00.000Z', 'updated_at': '2026-10-12T00:00:00.000Z', **values}
        self.study['question_study']['questions'].append(row)
        return row

    def test_native_writes_prayer_section_alongside_questions(self):
        self.study['prayer_study']['details'] = [{'id': 'request', 'body': 'Made-up text'}]
        self.save()
        self.assertEqual(prayer_record.section(self.home), self.study['prayer_study'])
        self.assertEqual(question_record.section(self.home), self.study['question_study'])

    def test_native_cache_from_before_prayers_gets_the_section_without_rebuilding(self):
        import test_store as fixture
        archive = self.home / 'study.json'
        source = self.home / 'source'
        source.mkdir()
        (source / 'Example 01.md').write_text(fixture.SOURCE)
        # A new synthetic archive avoids reading any real study or reference folder.
        archive.write_text(json.dumps({'schema_version': 8, 'notes': [], 'revisions': [], 'highlights': [],
                                       'prayer_study': {'version': 1, 'details': [{'id': 'r', 'body': 'Synthetic'}]}}))
        cache = self.home / 'cache'
        home = native.native_home(archive=archive, cache=cache, source=source,
                                  inbox=self.home / 'inbox', reference=self.home / 'reference')
        stamp = (cache / 'built-from').read_text()
        (home / prayer_record.FILE).unlink()
        native.native_home(archive=archive, cache=cache, source=source,
                           inbox=self.home / 'inbox', reference=self.home / 'reference')
        self.assertEqual((cache / 'built-from').read_text(), stamp)
        self.assertEqual(prayer_record.details(home)[0]['body'], 'Synthetic')

    def test_requests_dont_break_legacy_question_prayer_or_action_readers(self):
        self.flag()
        self.flag('monument', prayer_state='answered')
        self.save()
        self.assertEqual([r['question'] for r in question_record.questions(self.notes, self.home)], ['Why now?'])
        self.assertEqual([r['action'] for r in question_record.actions(self.notes, self.home)], ['Call Robin'])
        self.assertEqual([r['prayer'] for r in question_record.prayers(self.notes, self.home)], ['Courage for Robin'])
        prayers = prayer_record.prayers(self.notes, self.home)
        self.assertEqual([r['kind'] for r in prayers], ['typed', 'request'])
        wall = prayer_record.wall(self.notes, self.home)
        self.assertEqual([r['prayer'] for r in wall], ['A thankful story', 'A made-up request'])
        self.assertEqual((wall[0]['answer'], wall[0]['answered_at'], wall[0]['answer_note_id']), ('', None, None))
        self.assertEqual(prayer_record.wall(self.notes, self.home, on='2027-10-12'), [], 'undated answers have no anniversary')

    def test_legacy_ink_prayer_and_promoted_typed_share_the_flag_answer_rule(self):
        typed = 'typed/note/prayer-' + hashlib.sha256(b'courage for robin').hexdigest()[:12]
        self.flag(typed, kind='typed', note_id='note', label='Courage for Robin', prayer_state='answered', answer='A story')
        self.flag('ink-prayer', kind='ink', note_id='note', drawing_id='11111111-2222-4333-8444-555555555555', label='For the church',
                  prayer_state='', answered_at='2026-10-12T01:00:00.000Z')
        self.study['prayer_study']['details'] = [{'id': typed, 'body': 'Courage for Robin', 'daily_enabled': True}]
        self.save()
        self.assertEqual(prayer_record.prayers(self.notes, self.home), [])
        all_rows = prayer_record.prayers(self.notes, self.home, answered=True)
        self.assertEqual([r['prayer'] for r in all_rows], ['Courage for Robin', 'A thankful story', 'For the church'])
        self.assertTrue(all(r['is_answered'] for r in all_rows))
        self.assertEqual(all_rows[0]['details']['id'], typed)

    def test_events_group_by_target_day_with_any_live_and_tapped_precedence(self):
        self.study['prayer_study']['events'] = [
            {'id': 'first', 'prayer_uid': 'r', 'on': '2026-10-12', 'evidence': 'imported', 'removed_at': None},
            {'id': 'second', 'prayer_uid': 'r', 'on': '2026-10-12', 'evidence': 'tapped', 'removed_at': '2026-10-13T00:00:00Z'},
            {'id': 'third', 'person_uid': 'robin', 'on': '2026-10-12', 'evidence': 'tapped'},
            {'id': 'fourth', 'prayer_uid': 'removed', 'on': '2026-10-11', 'evidence': 'imported', 'removed_at': '2026-10-12T00:00:00Z'},
        ]
        self.save()
        rows = prayer_record.events(self.home)
        self.assertEqual([r['id'] for r in rows], ['prayed/person/robin/2026-10-12', 'prayed/r/2026-10-12'])
        self.assertTrue(all(r['evidence'] == 'tapped' and r['removed_at'] is None for r in rows))
        self.assertEqual(len(prayer_record.events(self.home, include_removed=True)), 3)
        self.assertEqual(prayer_record.events(self.home, on='2026-10-11'), [])
        self.study['prayer_study']['events'].reverse()
        self.save()
        self.assertEqual(prayer_record.events(self.home), rows)

    def test_duplicate_details_merge_per_field_including_explicit_empty_value(self):
        self.study['prayer_study']['details'] = [
            {'id': 'r', 'body': 'Old words', 'category': 'church', 'person_name': 'Robin',
             'updated_at': '2026-10-11T00:00:00Z',
             'field_updated_at_json': json.dumps({'category': 3, 'personName': 1})},
            {'id': 'r', 'body': 'New words', 'category': 'family', 'person_name': '',
             'updated_at': '2026-10-12T00:00:00Z',
             'field_updated_at_json': json.dumps({'category': 1, 'personName': 2})},
        ]
        self.save()
        merged = prayer_record.details(self.home)
        self.assertEqual((merged[0]['body'], merged[0]['category'], merged[0]['person_name']), ('New words', 'church', ''))
        self.study['prayer_study']['details'].reverse()
        self.save()
        self.assertEqual(prayer_record.details(self.home), merged)

    def test_equal_timestamp_field_ties_are_deterministic(self):
        self.study['prayer_study']['details'] = [{'id': 'r', 'body': 'A'}, {'id': 'r', 'body': 'B'}]
        self.save()
        forward = prayer_record.details(self.home)
        self.study['prayer_study']['details'].reverse()
        self.save()
        self.assertEqual(prayer_record.details(self.home), forward)

    def test_settings_one_logical_record_and_defaults(self):
        self.save()
        self.assertEqual(prayer_record.settings(self.home)['quota'], 5)
        self.assertEqual(prayer_record.settings(self.home)['per_category'], 1)
        self.study['prayer_study']['settings'] = [
            {'id': 'prayer-settings', 'time_zone_id': 'America/Los_Angeles', 'quota': 3,
             'field_updated_at_json': json.dumps({'timeZoneID': 3, 'quota': 1})},
            {'id': 'prayer-settings', 'time_zone_id': 'UTC', 'quota': 5,
             'field_updated_at_json': json.dumps({'timeZoneID': 1, 'quota': 2})},
            {'id': 'wrong-id', 'quota': 99},
        ]
        self.save()
        settings = prayer_record.settings(self.home)
        self.assertEqual((settings['id'], settings['time_zone_id'], settings['quota']), ('prayer-settings', 'America/Los_Angeles', 5))

    def test_revision_heads_retain_branches_until_explicit_merge(self):
        rows = [
            {'id': 'base', 'prayer_uid': 'r', 'body': 'First', 'at': '2026-10-01'},
            {'id': 'a', 'prayer_uid': 'r', 'base_uid': 'base', 'body': 'Mac words', 'at': '2026-10-02'},
            {'id': 'b', 'prayer_uid': 'r', 'base_uid': 'base', 'body': 'iPad words', 'at': '2026-10-03'},
        ]
        self.assertEqual([r['id'] for r in prayer_record.heads(rows)], ['b', 'a'])
        self.study['prayer_study'].update(details=[{'id': 'r', 'body': 'Stale cache'}], revisions=rows)
        self.save()
        self.assertEqual(prayer_record.details(self.home)[0]['body'], 'iPad words')
        rows.append({'id': 'merged', 'prayer_uid': 'r', 'base_uid': 'b', 'merge_uids_json': '["a"]', 'body': 'Both', 'at': '2026-10-04'})
        self.assertEqual([r['id'] for r in prayer_record.heads(rows)], ['merged'])

    def test_promoted_source_changes_keep_identity_and_never_move_history(self):
        self.flag('typed/old/prayer-id', kind='typed', note_id='old', label='Original words')
        self.study['prayer_study']['details'] = [{'id': 'typed/old/prayer-id', 'body': 'Original words'}]
        self.save()
        rows = prayer_record.prayers([], self.home)
        self.assertEqual(rows[0]['id'], 'typed/old/prayer-id')
        self.assertTrue(rows[0]['source_changed'])
        self.assertEqual(rows[0]['prayer'], 'Original words')

    def test_explicit_relink_uses_the_canonical_id_and_suppresses_its_former_source(self):
        uid = 'typed/old/prayer-' + hashlib.sha256(b'original words').hexdigest()[:12]
        self.flag(uid, kind='typed', note_id='new', label='Revised words')
        self.study['prayer_study']['details'] = [{'id': uid, 'body': 'Original words'}]
        self.save()
        notes = [{'id': 'old', 'body': 'Prayer: Original words', 'reference': 'Example 1:1'},
                 {'id': 'new', 'body': 'Prayer: Revised words', 'reference': 'Example 1:2'}]
        rows = prayer_record.prayers(notes, self.home)
        self.assertEqual([(r['id'], r['prayer'], r['note_id']) for r in rows], [(uid, 'Revised words', 'new')])
        # If the new source is missing/trashed, the promoted canonical request still survives.
        detached = prayer_record.prayers(notes[:1], self.home)
        self.assertEqual(detached[0]['id'], uid)
        self.assertTrue(detached[0]['source_changed'])

    def test_removed_relinked_typed_prayer_still_owns_its_target_line(self):
        uid = 'typed/old/prayer-' + hashlib.sha256(b'original words').hexdigest()[:12]
        self.flag(uid, kind='typed', note_id='old', label='Original words', updated_at='2026-10-10T00:00:00Z')
        self.flag(uid, kind='typed', note_id='new', label='Revised words', removed_at='2026-10-12T00:00:00Z')
        notes = [{'id': 'old', 'body': 'Prayer: Original words', 'reference': 'Example 1:1'},
                 {'id': 'new', 'body': 'Prayer: Revised words', 'reference': 'Example 1:2'}]
        # A typed tombstone must work even without a daily-prayer companion.
        for order in (self.study['question_study']['questions'][:], list(reversed(self.study['question_study']['questions']))):
            self.study['question_study']['questions'] = order
            self.save()
            self.assertEqual(prayer_record.prayers(notes, self.home), [])
            self.assertEqual(prayer_record.prayers(notes, self.home, answered=True), [])
            removed = prayer_record.prayers(notes, self.home, include_removed=True)
            self.assertEqual([(r['id'], r['note_id'], r['prayer']) for r in removed], [(uid, 'new', 'Revised words')])
            self.assertIsNotNone(removed[0]['removed_at'])

    def test_unflagged_typed_prayers_always_have_the_native_canonical_identity(self):
        self.save()
        notes = [{'id': 'note', 'body': 'Prayer: Courage', 'reference': 'Example 1:1'}]
        uid = 'typed/note/prayer-' + hashlib.sha256(b'courage').hexdigest()[:12]
        row = prayer_record.prayers(notes, self.home)[0]
        self.assertEqual(row['id'], uid)
        self.assertFalse(row['is_answered'])
        notes[0]['body'] = '**Prayer:**  COURAGE'
        self.assertEqual(prayer_record.prayers(notes, self.home)[0]['id'], uid)
        self.flag(uid, kind='typed', note_id='note', label='Courage', prayer_state='answered', answer='A visit')
        self.save()
        self.assertEqual(prayer_record.prayers(notes, self.home), [])
        self.assertEqual(prayer_record.prayers(notes, self.home, answered=True)[0]['id'], uid)

    def test_duplicate_ink_flags_use_newest_answer_and_tombstone_before_page_order(self):
        drawing = '11111111-2222-4333-8444-555555555555'
        self.flag('answered-ink', kind='ink', note_id='note', drawing_id=drawing, y=10,
                  label='Old words', answer='Stale answer', updated_at='2026-10-10T00:00:00Z')
        self.flag('answered-ink', kind='ink', note_id='note', drawing_id=drawing, y=100,
                  label='Later words', answer='Later answer', prayer_state='answered', prayer_answered_on='2026-10-12')
        self.flag('removed-ink', kind='ink', note_id='note', drawing_id=drawing, y=20,
                  updated_at='2026-10-10T00:00:00Z')
        self.flag('removed-ink', kind='ink', note_id='note', drawing_id=drawing, y=200, removed_at='2026-10-12T00:00:00Z')
        notes = [{'id': 'note', 'body': f'![Handwritten note](drawing:{drawing})', 'reference': 'Example 1:1'}]
        self.save()
        self.assertEqual(prayer_record.prayers(notes, self.home), [])
        rows = prayer_record.prayers(notes, self.home, answered=True)
        self.assertEqual([(r['id'], r['prayer'], r['answer'], r['prayer_answered_on']) for r in rows],
                         [('answered-ink', 'Later words', 'Later answer', '2026-10-12')])
        self.study['question_study']['questions'].reverse()
        self.save()
        self.assertEqual(prayer_record.prayers(notes, self.home, answered=True), rows)
        self.assertEqual(len(prayer_record.prayers(notes, self.home, answered=True, include_removed=True)), 2)

    def test_equal_clock_typed_tombstone_wins_in_both_orders(self):
        uid = 'typed/note/prayer-' + hashlib.sha256(b'courage').hexdigest()[:12]
        self.flag(uid, kind='typed', note_id='note', label='Courage')
        self.flag(uid, kind='typed', note_id='note', label='Courage', removed_at='2026-10-12T00:00:00Z')
        notes = [{'id': 'note', 'body': 'Prayer: Courage', 'reference': 'Example 1:1'}]
        for _ in range(2):
            self.study['question_study']['questions'].reverse()
            self.save()
            self.assertEqual(prayer_record.prayers(notes, self.home), [])
            self.assertEqual(prayer_record.prayers(notes, self.home, include_removed=True)[0]['id'], uid)

    def test_removed_requests_and_details_stay_out_until_explicit_restore(self):
        self.flag('removed', removed_at='2026-10-12')
        self.flag('removed-details')
        self.study['prayer_study']['details'] = [{'id': 'removed-details', 'removed_at': '2026-10-12'}]
        self.save()
        self.assertEqual(prayer_record.prayers([], self.home), [])
        self.assertEqual(len(prayer_record.prayers([], self.home, include_removed=True)), 2)

    def test_hands_preserve_title_snapshots_unresolved_entries_and_dont_create_events(self):
        provenance = '{ "rawEntries": [{"label":"Unresolved","position":1},{"label":"Unresolved","position":2}], "blocks": [{"text":"mode: hand\\nhand: []\\n"}], "future": true }'
        self.study['prayer_study']['hands'] = [
            {'id': 'loser', 'on': '2026-10-12', 'candidate_uid': 'z', 'entries_json': '[{"prayerUID":"r","title":"Old title"}]'},
            {'id': 'winner', 'on': '2026-10-12', 'candidate_uid': 'a', 'source': 'imported', 'entries_json': '[{"prayerUID":null,"title":"Unresolved"}]',
             'provenance_json': provenance},
            {'id': 'empty', 'on': '2026-10-11', 'candidate_uid': 'a', 'entries_json': '[]'},
        ]
        self.save()
        self.assertEqual(prayer_record.hand(self.home, '2026-10-12')['entries'], [{'prayerUID': None, 'title': 'Unresolved'}])
        self.assertEqual(prayer_record.hand(self.home, '2026-10-12')['provenance_json'], provenance)
        self.assertEqual(prayer_record.hand(self.home, '2026-10-11')['entries'], [])
        self.assertEqual(prayer_record.hand(self.home, '2026-10-11')['provenance_json'], '{}')
        self.assertIsNone(prayer_record.hand(self.home, '2026-10-10'))
        self.assertEqual(prayer_record.events(self.home), [])

    def test_wall_exact_days_only_and_february_29_is_not_shifted(self):
        self.flag('leap', prayer_state='answered', prayer_answered_on='2024-02-29')
        self.flag('undated', prayer_state='answered')
        self.flag('other-day', prayer_state='answered', prayer_answered_on='2024-03-01')
        self.save()
        self.assertEqual([r['id'] for r in prayer_record.wall([], self.home, on='2028-02-29')], ['leap'])
        self.assertEqual([r['id'] for r in prayer_record.wall([], self.home, on='2027-03-01')], ['other-day'])


if __name__ == '__main__':
    unittest.main()
