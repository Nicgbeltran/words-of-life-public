"""N7 archive reads: synthetic data only, independent of the installed study."""
import json
import os
import random
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch
from server import history


def date(second):
    return f'2026-01-01T00:00:{second:02d}.000Z'


def piece(uid, second, replaces=None, resource='NASB95'):
    return dict(id=uid, place_id='room', place_kind='room', space='page-ref18', resource=resource,
                book='Example', chapter=1, start=2, end=2, created_at=date(second),
                elements=[dict(id=uid, kind='stroke', body='{}')], replaces=replaces or {})


def field(uid, second, item, values, predecessor=None, family='place'):
    return dict(id=uid, kind='history-field', item_id=item, created_at=date(second),
                detail=json.dumps(dict(family=family, values=values, predecessor=predecessor)))


class HistoryTests(unittest.TestCase):
    def test_dated_original_anchors_never_follow_later_copy_or_revision_birth(self):
        first = dict(id='n', resource='NASB95', book='Example', chapter=1, start=1, end=1, created_at=date(1))
        later = dict(first, start=3, end=3, created_at=date(5))
        data = dict(revisions=[dict(id='r1', note_id='n', body='Earlier words', created_at=date(1)),
                               dict(id='r5', note_id='n', parent='r1', body='Later words', created_at=date(5))])
        def page(verse, second=3):
            return history.page_state(data, history.instant(date(second)), dict(book='Example', chapter=1, verse=verse))['notes']
        events = [field('first', 1, 'n', dict(created_at=date(1), removed='false'), family='note'),
                  field('later', 5, 'n', dict(created_at=date(5), removed='false'), family='note')]
        for rows in [[first, later], [later, first]]:
            data['notes'] = rows
            for fields in [[], events, events[::-1]]:
                data['retained_study_context'] = dict(events=fields)
                self.assertEqual([(n['body'], n['anchor']['start']) for n in page(1)], [('Earlier words', 1)])
                self.assertEqual(page(3), [])
                self.assertEqual([n['anchor']['start'] for n in page(3, 6)], [3])
                self.assertEqual(page(1, 6), [])
        data['notes'] = [later]; data['retained_study_context'] = dict(events=[])
        self.assertEqual(page(3), [], 'revision birth does not establish a missing original anchor')
        self.assertEqual(page(1), [])
        data['note_attachments'] = [dict(id='a', note_id='n', resource='NASB95', book='Example', chapter=1, start=2, end=2, created_at=date(2))]
        shown = page(2)
        self.assertEqual([n['body'] for n in shown], ['Earlier words'])
        self.assertIsNone(shown[0]['anchor'], 'a winner-only archive must disclose the unavailable original, not supply its future anchor')

    def test_note_metadata_and_attachments_use_their_own_dated_evidence(self):
        first = dict(id='n', resource='NASB95', book='Example', chapter=1, start=1, end=1, title='Early title',
                     notebook_id='early-book', created_at=date(1))
        later = dict(first, start=3, end=3, title='Future title', notebook_id='future-book', created_at=date(5),
                     deleted_at=date(5), state_version=1, state_changed_at=date(5), state_change_id='future-trash')
        events = [field('initial', 1, 'n', dict(created_at=date(1), title='Early title', notebook_id='early-book', removed='false'), family='note'),
                  field('future', 5, 'n', dict(created_at=date(5), title='Future title', notebook_id='future-book',
                      removed='true', deleted_at=date(5), state_version='1', state_changed_at=date(5)), 'initial', family='note')]
        data = dict(notes=[first, later], revisions=[dict(id='r', note_id='n', body='Earlier words', created_at=date(1))],
                    retained_study_context=dict(events=events), note_attachments=[
                        dict(id='old-place', note_id='n', resource='NASB95', book='Example', chapter=1, start=2, end=2,
                             created_at=date(2), deleted_at=date(2)),
                        dict(id='future-place', note_id='n', resource='NASB95', book='Example', chapter=1, start=4, end=4, created_at=date(5))])
        def page(verse, second=3):
            return history.page_state(data, history.instant(date(second)), dict(book='Example', chapter=1, verse=verse))['notes']
        self.assertEqual([(n.get('title'), n.get('notebook_id')) for n in page(1)], [('Early title', 'early-book')])
        self.assertEqual(page(2), []); self.assertEqual(page(4), [])
        self.assertEqual(page(3, 6), [])
        data['retained_study_context']['events'] = []
        shown = page(1)
        self.assertEqual(len(shown), 1, 'a future copy removal cannot hide the earlier eligible copy')
        self.assertIsNone(shown[0].get('title')); self.assertIsNone(shown[0].get('notebook_id'))

    def test_original_follows_cutoff_lifecycle_and_ambiguous_births_stay_unknown(self):
        early = dict(id='n', resource='NASB95', book='Example', chapter=1, start=1, end=1, created_at=date(1))
        later = dict(early, start=3, end=3, created_at=date(5))
        state = dict(created_at=date(1), state_version='2', state_changed_at=date(2), state_change_id='restored', removed='false',
                     original_anchor=json.dumps(history.anchor_value(early)))
        late = dict(created_at=date(5), removed='false', original_anchor=json.dumps(history.anchor_value(later)))
        data = dict(notes=[later], revisions=[dict(id='r', note_id='n', body='Earlier words', created_at=date(1))],
                    retained_study_context=dict(events=[field('restored', 2, 'n', state, family='note'), field('late', 5, 'n', late, family='note')]))
        ref = dict(book='Example', chapter=1)
        self.assertEqual([n['anchor']['start'] for n in history.page_state(data, history.instant(date(6)), ref)['notes']], [1])
        # Even winner-only archives can carry explicitly paired immutable anchor evidence.
        self.assertEqual([n['anchor']['start'] for n in history.page_state(data, history.instant(date(3)), ref)['notes']], [1])
        data['retained_study_context']['events'] = []
        data['notes'] = [early, dict(later, created_at=date(1))]
        self.assertEqual(history.page_state(data, history.instant(date(3)), ref)['notes'], [])
        data['note_attachments'] = [dict(early, id='p', note_id='n', start=2, end=2, created_at=date(2))]
        shown = history.page_state(data, history.instant(date(3)), ref)
        self.assertIsNone(shown['notes'][0]['anchor'])
        self.assertIn('Earlier original note place unavailable', shown['unavailable'])

    def test_eligible_restored_copy_beats_stale_tombstone_without_retained_fields(self):
        removed = dict(id='n', resource='NASB95', book='Example', chapter=1, start=1, end=1, created_at=date(1),
                       deleted_at=date(3), state_version=1, state_changed_at=date(3), state_deleted=True)
        restored = dict(removed, start=2, end=2, created_at=date(2), deleted_at=None,
                        state_version=2, state_changed_at=date(4), state_deleted=False)
        data = dict(revisions=[dict(id='r', note_id='n', body='Earlier words', created_at=date(1))])
        for copies in [[removed, restored], [restored, removed]]:
            data['notes'] = copies
            self.assertEqual([n['anchor']['start'] for n in history.page_state(data, history.instant(date(5)), dict(book='Example', chapter=1))['notes']], [2])
            self.assertEqual(history.page_state(data, history.instant(date(3)), dict(book='Example', chapter=1))['notes'][0]['anchor']['start'], 2)

    def test_future_legacy_deletion_cannot_ride_an_earlier_restore_stamp(self):
        future = dict(id='n', resource='NASB95', book='Example', chapter=1, start=1, end=1, created_at=date(1),
                      state_version=2, state_changed_at=date(2), state_deleted=False, deleted_at=date(10))
        sibling = dict(future, start=2, end=2, created_at=date(2), state_version=1, deleted_at=None)
        data = dict(revisions=[dict(id='r', note_id='n', body='Earlier words', created_at=date(1))])
        for intended in [False, True]:
            future['state_deleted'] = intended
            for copies in [[future, sibling], [sibling, future]]:
                data['notes'] = copies
                self.assertEqual([n['anchor']['start'] for n in history.page_state(data, history.instant(date(3)), dict(book='Example', chapter=1))['notes']], [] if intended else [1])
                self.assertEqual(history.page_state(data, history.instant(date(11)), dict(book='Example', chapter=1))['notes'], [])

    def test_later_capture_copy_preserves_earlier_attached_visibility_and_words(self):
        first = dict(id='n', resource='thought:n', book='', chapter=1, start=1, end=1, title='First device', created_at=date(1))
        later = dict(first, title='Later current copy', created_at=date(5))
        revisions = [dict(id='r1', note_id='n', body='Written at t1', created_at=date(1)),
                     dict(id='r5', note_id='n', parent='r1', body='Written at t5', created_at=date(5))]
        data = dict(notes=[], revisions=revisions, note_attachments=[dict(id='a', note_id='n', resource='NASB95', book='Example',
                                                                        chapter=1, start=2, end=2, created_at=date(2))])
        ref = dict(book='Example', chapter=1, verse=2)
        for rows in [[first, later], [later, first], [later]]:
            data['notes'] = rows
            page = history.page_state(data, history.instant(date(3)), ref)
            self.assertEqual([(n['id'], n['body']) for n in page['notes']], [('n', 'Written at t1')])
            self.assertEqual(history.note_rows(data)[0]['created_at'], date(5), 'birth evidence must not change current-state ordering')
            self.assertEqual(history.page_state(data, history.instant(date(2)), ref)['notes'], [], 'the attachment starts at t2')
        data['revisions'] = revisions[1:]
        self.assertEqual(history.page_state(data, history.instant(date(3)), ref)['notes'], [], 'missing earlier words remain unavailable')

    def test_attachment_projection_indexes_retained_events_once_per_query(self):
        class CountingEvents(list):
            visits = 0
            scans = 0
            def __iter__(self):
                self.scans += 1
                for row in super().__iter__():
                    self.visits += 1
                    yield row
        count = 400
        events = CountingEvents([field('e' + str(i), 2, 'a' + str(i), {'removed': 'true'}, family='attachment') for i in range(count)])
        attachments = [dict(id='a' + str(i), note_id='n' + str(i), resource='NASB95', book='Elsewhere', chapter=1,
                            start=1, end=1, created_at=date(1)) for i in range(count)]
        # Duplicate deliveries must reuse the one resolved state, including across groups.
        data = dict(note_attachments=attachments + attachments, retained_study_context=dict(events=events))
        with patch.object(history.json, 'loads', wraps=json.loads) as decode, patch.object(history, 'resolved_field', wraps=history.resolved_field) as resolve:
            self.assertEqual(history.page_state(data, history.instant(date(3)), dict(book='Empty', chapter=1))['notes'], [])
            self.assertEqual(events.scans, 1)
            self.assertEqual(events.visits, count)
            self.assertEqual(decode.call_count, count)
            self.assertEqual(sum(len(call.args[1]) for call in resolve.call_args_list), count, 'each resolver receives only its own item bucket')
        events.scans = events.visits = 0
        history.verse_story(data, dict(book='Empty', chapter=1, verse=1))
        self.assertEqual((events.scans, events.visits), (1, count))

    def test_later_observation_keeps_creation_evidence_without_backdating_lifecycle(self):
        note = dict(id='n', resource='NASB95', book='Example', chapter=1, start=2, end=2, title='Future title',
                    created_at=date(5), deleted_at=date(40))
        data = dict(notes=[note], revisions=[dict(id='r', note_id='n', body='Earlier words', created_at=date(2))],
                    retained_study_context=dict(events=[field('observed', 40, 'n', dict(created_at=date(1), original_anchor=json.dumps(history.anchor_value(note)), title='Future title',
                        removed='true', state_version='1', state_changed_at=date(40)), family='note')]))
        ref = dict(book='Example', chapter=1, verse=2)
        fields = history.FieldIndex(data, history.instant(date(3)))
        self.assertEqual(history.note_births(data, fields)['n'], history.instant(date(1)))
        self.assertIsNone(fields.state('n'), 'later mutable lifecycle evidence stays outside the cutoff')
        self.assertEqual([n['body'] for n in history.page_state(data, history.instant(date(3)), ref)['notes']], ['Earlier words'])
        self.assertEqual(history.page_state(data, history.instant(date(41)), ref)['notes'], [])

    def test_note_lifecycle_at_cutoff_uses_ordered_state_not_latest_timestamp(self):
        note = dict(id='note', resource='NASB95', book='Example', chapter=1, start=2, end=2, created_at=date(1),
                    state_version=2, state_changed_at=date(20), state_change_id='restored', state_deleted=False)
        def state(title, version, changed, removed, change):
            return dict(title=title, state_version=str(version), state_changed_at=date(changed), state_change_id=change,
                        state_deleted=str(removed).lower(), removed=str(removed).lower(), created_at=date(1),
                        deleted_at=date(changed) if removed else '', notebook_id='', highlight_id='')
        fields = [field('trash', 10, 'note', state('First trash', 1, 10, True, 'trash'), family='note'),
                  field('restore', 20, 'note', state('Restored', 2, 20, False, 'restore'), 'trash', family='note'),
                  field('offline', 30, 'note', state('Offline trash', 1, 30, True, 'offline'), family='note')]
        data = dict(notes=[note], revisions=[dict(id='r', note_id='note', body='Kept words', created_at=date(1))],
                    retained_study_context=dict(events=fields))
        ref = dict(book='Example', chapter=1)
        for events in [fields, fields[::-1]]:
            data['retained_study_context']['events'] = events
            for second, ids in [(15, []), (25, ['note']), (35, ['note'])]:
                self.assertEqual([n['id'] for n in history.page_state(data, history.instant(date(second)), ref)['notes']], ids)
            self.assertEqual(history.field_state(data, 'note', history.instant(date(35)))['title'], 'Restored')

    def test_note_state_ties_match_schema_and_causal_retitle_wins(self):
        initial = dict(title='A', state_version='2', state_changed_at=date(10), state_change_id='same', state_deleted='false',
                       removed='false', created_at=date(1), deleted_at='', notebook_id='', highlight_id='')
        for second, expected in [(dict(initial, title='Legacy trash', removed='true', deleted_at=date(15)), 'Legacy trash'),
                                 (dict(initial, title='Z'), 'Z'), (dict(initial, title='Change ID', state_change_id='zz'), 'Change ID')]:
            events = [field('zz-event', 20, 'n', initial, family='note'), field('aa-event', 20, 'n', second, family='note')]
            for rows in [events, events[::-1]]:
                data = dict(retained_study_context=dict(events=rows))
                self.assertEqual(history.field_state(data, 'n', history.instant(date(30)))['title'], expected)
        events = [field('old', 20, 'n', dict(initial, title='Z'), family='note'),
                  field('new', 21, 'n', initial, 'old', family='note')]
        self.assertEqual(history.field_state(dict(retained_study_context=dict(events=events)), 'n', history.instant(date(30)))['title'], 'A')

    def test_note_stamps_preserve_submillisecond_order_and_all_observed_heads(self):
        state = dict(title='Earlier', state_version='2', state_changed_at='10.0001', state_change_id='z', state_deleted='false',
                     removed='false', created_at='1.0', deleted_at='', notebook_id='', highlight_id='')
        later = dict(state, title='Later', state_changed_at='10.0002', state_change_id='a')
        events = [field('first', 20, 'n', state, family='note'), field('second', 20, 'n', later, family='note')]
        data = dict(retained_study_context=dict(events=events))
        self.assertEqual(history.field_state(data, 'n', history.instant(date(25)))['title'], 'Later')
        events = [field('z-head', 10, 'n', dict(state, title='Z'), family='note'),
                  field('y-head', 20, 'n', dict(state, title='Y'), family='note'),
                  field('new', 30, 'n', dict(state, title='A'), 'y-head', family='note')]
        payload = json.loads(events[-1]['detail']); payload['predecessors'] = ['z-head']
        events[-1]['detail'] = json.dumps(payload)
        for rows in [events, events[::-1]]:
            data['retained_study_context']['events'] = rows
            self.assertEqual(history.field_state(data, 'n', history.instant(date(25)))['title'], 'Z')
            self.assertEqual(history.field_state(data, 'n', history.instant(date(35)))['title'], 'A')

    def test_old_note_fields_remain_unavailable_before_prospective_ordered_observation(self):
        note = dict(id='n', resource='NASB95', book='Example', chapter=1, start=2, end=2, created_at=date(1))
        events = [field('old-live', 20, 'n', dict(removed='false', title='Restored'), family='note'),
                  field('old-removed', 30, 'n', dict(removed='true', title='Offline'), family='note'),
                  field('observed', 40, 'n', dict(removed='false', title='Restored', state_version='2', state_changed_at=date(20),
                                                state_change_id='restore', state_deleted='false', created_at=date(1)), 'old-removed', family='note')]
        payload = json.loads(events[-1]['detail']); payload['predecessors'] = ['old-live']; events[-1]['detail'] = json.dumps(payload)
        data = dict(notes=[note], revisions=[dict(id='r', note_id='n', body='Kept', created_at=date(1))],
                    retained_study_context=dict(events=events))
        ref = dict(book='Example', chapter=1)
        earlier = history.page_state(data, history.instant(date(35)), ref)
        self.assertIn('Earlier ordered note lifecycle unavailable', earlier['unavailable'])
        self.assertEqual([n['id'] for n in history.page_state(data, history.instant(date(45)), ref)['notes']], ['n'])

    def test_attachment_order_uses_removal_before_change_id_and_keeps_clock_precision(self):
        attachment = dict(id='z-live', note_id='n', resource='NASB95', book='Example', chapter=1, start=2, end=2, created_at=date(2),
                          state_version=1, state_changed_at=date(10), state_change_id='z')
        removed = dict(attachment, id='a-removed', deleted_at=date(10), state_change_id='a')
        note = dict(id='n', resource='thought:n', book='', chapter=1, start=1, end=1, created_at=date(1))
        data = dict(notes=[note], revisions=[dict(id='r', note_id='n', body='Kept', created_at=date(1))])
        ref = dict(book='Example', chapter=1, verse=2)
        for rows in [[attachment, removed], [removed, attachment]]:
            data['note_attachments'] = rows
            self.assertEqual(history.page_state(data, history.instant(date(20)), ref)['notes'], [])
        # A strictly later same-generation restore beats removal before any ID tie break.
        attachment['state_changed_at'] = '10.0002'
        removed['state_changed_at'] = '10.0001'
        self.assertEqual([n['id'] for n in history.page_state(data, history.instant(date(20)), ref)['notes']], ['n'])

    def test_continuations_overlap_each_covered_chapter_and_story_boundary(self):
        continuation = dict(resource='NASB95', book='Example', chapter=7, start=24, end=25, end_chapter=8, end_verse=2,
                            end_verse_offset=8, tail_quote='Invented continuation', tail_context_after='',
                            tail_source_hashes=[dict(chapter=8, hash='synthetic')])
        own = dict(continuation, id='own', created_at=date(1))
        elsewhere = dict(id='elsewhere', resource='NASB95', book='Other', chapter=1, start=1, end=1, created_at=date(1))
        attachment = dict(continuation, id='attach', note_id='elsewhere', created_at=date(5))
        data = dict(notes=[own, elsewhere], revisions=[dict(id=n['id'] + '-r', note_id=n['id'], body='Synthetic', created_at=date(1)) for n in [own, elsewhere]],
                    note_attachments=[attachment])
        for verse in [1, 2]:
            ref = dict(book='Example', chapter=8, verse=verse)
            self.assertEqual({n['id'] for n in history.page_state(data, history.instant(date(10)), ref)['notes']}, {'own', 'elsewhere'})
            self.assertEqual({r['item'] for r in history.verse_story(data, ref)}, {'own', 'elsewhere'})
        for ref in [dict(book='Example', chapter=8, verse=3), dict(book='Example', chapter=7, verse=23),
                    dict(resource='book:other', book='Example', chapter=8, verse=1)]:
            self.assertEqual(history.page_state(data, history.instant(date(10)), ref)['notes'], [])
            self.assertEqual(history.verse_story(data, ref), [])

    def test_attachment_history_resolves_legacy_group_before_reserved_tail(self):
        anchor = dict(resource='NASB95', book='Example', chapter=7, start=24, end=25, end_chapter=8, end_verse=2,
                      end_verse_offset=8, tail_quote='Invented tail', tail_context_after='', tail_source_hashes=[dict(chapter=8, hash='synthetic')])
        reserved = dict(anchor, id='a', note_id='n', created_at=date(2))
        sibling = dict(anchor, id='b', note_id='n', created_at=date(3), end_verse=5, deleted_at=date(5),
                       state_version=1, state_changed_at=date(5), state_change_id='removed')
        fields = [field('a-live', 2, 'a', dict(removed='false', state_version='0', created_at=date(2)), family='attachment'),
                  field('b-live', 3, 'b', dict(removed='false', state_version='0', created_at=date(3)), family='attachment'),
                  field('b-remove', 5, 'b', dict(removed='true', state_version='1', state_changed_at=date(5), state_change_id='removed',
                                                deleted_at=date(5), created_at=date(3)), 'b-live', family='attachment')]
        data = dict(notes=[dict(id='n', resource='thought:n', book='', chapter=1, start=1, end=1, created_at=date(1))],
                    revisions=[dict(id='r', note_id='n', body='Before attachment', created_at=date(1))],
                    retained_study_context=dict(events=fields))
        for rows in [[reserved, sibling], [sibling, reserved]]:
            data['note_attachments'] = rows
            ref = dict(book='Example', chapter=7, verse=24)
            self.assertEqual([n['id'] for n in history.page_state(data, history.instant(date(4)), ref)['notes']], ['n'])
            self.assertEqual(history.page_state(data, history.instant(date(6)), ref)['notes'], [])
            self.assertEqual(history.verse_story(data, dict(book='Example', chapter=8, verse=5)), [])
            self.assertEqual([r['item'] for r in history.verse_story(data, dict(book='Example', chapter=8, verse=1))], ['n'])

    def test_book_study_unplaced_note_and_revisions_join_attached_history(self):
        note = dict(id='unplaced', resource='thought:unplaced', book='', chapter=1, start=1, end=1, created_at=date(1))
        data = dict(book_study=dict(notes=[note], revisions=[dict(id='r', note_id='unplaced', body='Before it had a place', created_at=date(1))]),
                    note_attachments=[dict(id='place', note_id='unplaced', resource='NASB95', book='Example', chapter=8,
                                           start=1, end=1, created_at=date(5))])
        ref = dict(book='Example', chapter=8, verse=1)
        self.assertEqual(history.page_state(data, history.instant(date(4)), ref)['notes'], [])
        page = history.page_state(data, history.instant(date(6)), ref)
        self.assertEqual([(n['id'], n['body']) for n in page['notes']], [('unplaced', 'Before it had a place')])
        self.assertEqual([(r['item'], r['body']) for r in history.verse_story(data, ref)], [('unplaced', 'Before it had a place')])
        self.assertEqual(history.page_state(data, history.instant(date(6)), dict(ref, resource='book:other'))['notes'], [])

    def test_place_dates_ignore_arrival_order_duplicate_deliveries_and_late_rows(self):
        pieces = [piece('a', 1), piece('b', 2, {'b': ['a']}), piece('c', 5)]
        changes = [dict(id='move', place_id='room', action='remove', element_ids=['a'], by_piece='b', created_at=date(2)),
                   dict(id='erase', place_id='room', action='remove', element_ids=['a'], created_at=date(3)),
                   dict(id='undo', place_id='room', action='restore', undoes='erase', created_at=date(4))]
        rng = random.Random(71030)
        for _ in range(100):
            rng.shuffle(pieces); rng.shuffle(changes)
            data = dict(writing_pieces=pieces + pieces, writing_changes=changes + changes)
            for second, expected in [(2, ['a']), (3, ['b']), (4, []), (5, ['b']), (6, ['b', 'c'])]:
                self.assertEqual([r['id'] for r in history.place_state(data, 'room', history.instant(date(second)))], expected)
        self.assertEqual(len(history.place_moments(data, 'room')), 6)

    def test_history_remove_hides_only_named_elements_and_unknown_actions_hide_nothing(self):
        data = dict(writing_pieces=[piece('a', 1), piece('moved', 2, {'moved': ['a']})], writing_changes=[
            dict(id='history', place_id='room', action='history-remove', element_ids=['a'], created_at=date(3)),
            dict(id='future', place_id='room', action='future-action', element_ids=['moved'], created_at=date(3))])
        self.assertEqual([r['id'] for r in history.place_state(data, 'room', history.instant(date(4)))], ['moved'])
        data['writing_changes'].append(dict(id='undo', place_id='room', action='restore', undoes='history', created_at=date(4)))
        self.assertEqual([r['id'] for r in history.place_state(data, 'room', history.instant(date(5)))], ['a', 'moved'])

    def test_same_millisecond_field_snapshots_follow_causality_after_json_round_trip(self):
        events = [field('zz-first', 1, 'room', {'text': 'first'}), field('aa-last', 1, 'room', {'text': 'last'}, 'zz-first')]
        data = json.loads(json.dumps(dict(retained_study_context=dict(events=events))))
        self.assertEqual(history.field_state(data, 'room', history.instant(date(2)))['text'], 'last')
        self.assertIsNone(history.field_state(data, 'room', history.instant(date(1))))

    def test_asof_hides_added_later_and_shows_erased_after_date_with_earlier_link_annotation(self):
        data = dict(writing_pieces=[piece('a', 1), piece('later', 9)], writing_changes=[
            dict(id='erase', place_id='room', action='remove', element_ids=['a'], created_at=date(5))],
            page_writing=dict(writing=[dict(id='room', book='Example', chapter=1, start=2, end=2, created_at=date(1))]),
            scripture_ink=dict(inks=[dict(id='ink', book='Example', chapter=1, start=2, end=2, created_at=date(1), removed_at=date(5))]),
            passage_links=[dict(id='link', created_at=date(1), from_book='Example', from_chapter=1, from_start=2, from_end=2,
                                to_book='Other', to_chapter=1, to_start=1, to_end=1, note='future')],
            retained_study_context=dict(events=[field('r', 1, 'room', {'text': 'old', 'removed': 'false'}),
                                                field('l', 1, 'link', {'note': 'earlier', 'removed': 'false'}),
                                                field('lf', 5, 'link', {'note': 'future', 'removed': 'false'}, 'l')]))
        ref = dict(book='Example', chapter=1)
        page = history.page_state(data, history.instant(date(4)), ref)
        self.assertEqual(page['writing'][0]['elements'][0]['id'], 'a')
        self.assertEqual(page['links'][0]['note'], 'earlier')
        self.assertEqual(len(page['writing']), 2)
        after = history.page_state(data, history.instant(date(6)), ref)
        self.assertEqual(after['writing'][0]['elements'], [])
        self.assertEqual(len(after['writing']), 1, 'erased group must not reappear')

    def test_unrecorded_settings_are_unavailable_never_backdated(self):
        place = dict(id='room', created_at=date(1), book='Example', chapter=1, start=2, end=2, text='future')
        page = history.page_state(dict(page_writing=dict(writing=[place])), history.instant(date(3)))
        self.assertIsNone(page['writing'][0]['settings'])
        self.assertIn('Earlier typed text and place settings unavailable', page['unavailable'])

    def test_meaning_name_at_assignment_and_removed_mark_at_cutoff(self):
        anchor = dict(resource='NASB95', book='Example', chapter=1, start=2, end=2)
        snapshot = json.dumps(dict(anchor=anchor, meaningUID='meaning/holy'))
        versions = [dict(id='v1', mark_id='mark', base=None, merges=[], snapshot=snapshot, created_at=date(2), meaning_assigned_at=date(2)),
                    dict(id='v2', mark_id='mark', base='v1', merges=[], snapshot=snapshot, created_at=date(5), removed=True)]
        data = dict(mark_versions=versions, meaning_versions=[dict(id='m1', meaning_id='meaning/holy', name='Holy', created_at=date(1)),
                                                             dict(id='m2', meaning_id='meaning/holy', name='Future', created_at=date(4))])
        page = history.page_state(data, history.instant(date(4)), dict(book='Example', chapter=1))
        self.assertEqual(page['marks'][0]['meaning_name'], 'Holy')
        self.assertEqual(history.page_state(data, history.instant(date(6)))['marks'], [])
        self.assertEqual(history.verse_story(data, dict(book='Example', chapter=1, verse=2))[0]['meaning_name'], 'Holy')

    def test_story_each_kind_once_newest_first_and_resource_scoped(self):
        data = dict(notes=[dict(id='n', book='Example', chapter=1, start=2, end=2)],
                    revisions=[dict(id='r', note_id='n', body='Synthetic', created_at=date(1))],
                    writing_pieces=[piece('p', 2), dict(piece('i', 3), place_kind='words')],
                    reading_log=[dict(id='read1', book='Example', chapter=1, read_on='2026-01-01', created_at=date(4)),
                                 dict(id='read2', book='Example', chapter=1, read_on='2026-01-01', created_at=date(4))],
                    passage_links=[dict(id='l', from_book='Example', from_chapter=1, from_start=2, from_end=2,
                                        to_book='Example', to_chapter=1, to_start=2, to_end=2, created_at=date(5))],
                    sermon_study=dict(passages=[dict(id='s1', sermon_id='s', book='Example', chapter=1, verse=2, created_at=date(6))],
                                      entries=[dict(id='s2', sermon_id='s', note_id='n', created_at=date(6))]))
        story = history.verse_story(data, dict(book='Example', chapter=1, verse=2))
        self.assertEqual([r['kind'] for r in story], ['sermon', 'link', 'reading', 'ink', 'writing', 'note'])
        self.assertEqual(history.verse_story(data, dict(resource='book:test', book='Example', chapter=1, verse=2)), [])

    def test_asof_includes_attached_notes_with_dated_lifecycle_and_deduplication(self):
        note = dict(id='note', resource='NASB95', book='Genesis', chapter=1, start=1, end=1, created_at=date(1))
        attached = dict(id='attach', note_id='note', resource='NASB95', book='John', chapter=3, start=16, end=16,
                        created_at=date(2), state_version=2, state_changed_at=date(6))
        data = dict(notes=[note], revisions=[dict(id='r', note_id='note', body='earlier', created_at=date(1))],
                    note_attachments=[attached, dict(attached, id='duplicate', state_version=0)],
                    retained_study_context=dict(events=[field('a1', 2, 'attach', {'removed': 'false'}),
                        field('a2', 4, 'attach', {'removed': 'true'}, 'a1'), field('a3', 6, 'attach', {'removed': 'false'}, 'a2')]))
        ref = dict(book='John', chapter=3, verse=16)
        self.assertEqual([n['id'] for n in history.page_state(data, history.instant(date(3)), ref)['notes']], ['note'])
        self.assertEqual(history.page_state(data, history.instant(date(5)), ref)['notes'], [])
        self.assertEqual([n['id'] for n in history.page_state(data, history.instant(date(7)), ref)['notes']], ['note'])
        self.assertEqual(history.page_state(data, history.instant(date(2)), ref)['notes'], [])
        self.assertEqual(history.page_state(data, history.instant(date(7)), dict(ref, resource='book:other'))['notes'], [])
        note['deleted_at'] = date(5)
        self.assertEqual(history.page_state(data, history.instant(date(7)), ref)['notes'], [])

    def test_calendar_cutoff_uses_local_dst_boundary(self):
        with patch.dict(os.environ, {'TZ': 'America/Los_Angeles'}):
            time.tzset()
            self.assertEqual(history.cutoff('2026-03-08') - history.cutoff('2026-03-07'), 23 * 3600)
            self.assertEqual(history.cutoff('2026-11-01') - history.cutoff('2026-10-31'), 25 * 3600)
        time.tzset()
        with self.assertRaises(ValueError):
            history.cutoff('not a date')

    def test_snapshot_read_never_falls_back_to_the_real_study(self):
        with tempfile.TemporaryDirectory() as folder:
            with self.assertRaisesRegex(ValueError, 'no kept history'):
                history.read(folder)
            Path(folder, history.FILE).write_text(json.dumps(dict(notes=[], page_writing=None)))
            self.assertEqual(history.read(folder), dict(notes=[]))


if __name__ == '__main__':
    unittest.main()
