"""Final data-review regressions, using only synthetic archive fixtures."""
import json
import unittest
from server import cli, prayer_record
import test_prayer_schema_reads as fixture

DAY = fixture.DAY


class PrayerFinalDataFixTests(unittest.TestCase):
    setUp = fixture.PrayerSchemaReadTests.setUp
    version = fixture.PrayerSchemaReadTests.version
    save = fixture.PrayerSchemaReadTests.save
    read = fixture.PrayerSchemaReadTests.read

    def hand(self, uid='r', title='Frozen label', candidate='winner', ident='hand'):
        row = dict(id=ident, on=DAY, candidate_uid=candidate,
                   entries_json=json.dumps([dict(prayerUID=uid, title=title)]), provenance_json='{}')
        self.data.setdefault('hands', []).append(row)
        return row

    def redirect(self, source, destination, base=None):
        return self.version('PrayerRequestRedirect', 'redirect-' + source, source,
                            dict(destinationUID=destination, manifest={'events': []}, reason='Reviewed merge', removed=False), base=base)

    def test_merged_evidence_checks_both_old_and_destination_hand_entries_without_rewriting_them(self):
        self.redirect('old', 'r')
        self.data['events'] = [dict(id='original', prayer_uid='old', on=DAY, evidence='tapped')]
        saved = self.hand()
        original = saved['entries_json']
        for uid in ('r', 'old'):
            with self.subTest(uid=uid):
                saved['entries_json'] = json.dumps([dict(prayerUID=uid, title='Frozen label')])
                result = self.read(request='r', hand_only=True)
                row = result['hand']['rows'][0]
                self.assertTrue(row['is_prayed'])
                self.assertEqual(row['prayer']['id'], 'r')
                self.assertEqual(row['entry'], dict(prayerUID=uid, title='Frozen label'))
                self.assertEqual(row['recorded_event']['prayer_uid'], 'old')
                self.assertEqual(row['recorded_event']['id'], 'prayed/old/' + DAY)
                self.assertEqual(result['hand']['also_prayed'], [])
                self.assertIn('✓ Frozen label', cli.show_prayer_hand(result))
        self.assertEqual(self.data['events'][0]['prayer_uid'], 'old')
        saved['entries_json'] = original

    def test_chained_merge_extras_keep_losing_frozen_labels_and_original_event_ids(self):
        self.redirect('first', 'old')
        self.redirect('old', 'r')
        self.hand(None, 'Unresolved winner', 'a')
        losing = self.hand('first', 'Frozen source title', 'z', 'losing')
        frozen = losing['entries_json']
        self.data['events'] = [dict(id='source', prayer_uid='first', on=DAY, evidence='imported'),
                               dict(id='destination', prayer_uid='r', on=DAY, evidence='tapped')]
        result = self.read()
        extras = result['hand']['also_prayed']
        self.assertEqual(len(extras), 1)
        self.assertEqual(extras[0]['entry'], dict(prayerUID='first', title='Frozen source title'))
        self.assertEqual(extras[0]['prayer']['id'], 'r')
        self.assertEqual(extras[0]['recorded_event']['id'], 'prayed/first/' + DAY)
        self.assertEqual(losing['entries_json'], frozen)
        self.assertEqual(len(result['events']), 2)
        # Without a losing label, the extra retains the source event's target identity.
        self.data['hands'].pop()
        self.data['events'].pop()
        extra = self.read()['hand']['also_prayed'][0]
        self.assertEqual(extra['entry']['prayerUID'], 'first')
        self.assertEqual(extra['entry']['title'], 'Synthetic request')

    def test_live_merged_evidence_is_preferred_over_cancelled_destination(self):
        self.redirect('old', 'r')
        self.hand()
        self.data['events'] = [dict(id='source', prayer_uid='old', on=DAY, evidence='tapped'),
                               dict(id='destination', prayer_uid='r', on=DAY, evidence='tapped')]
        self.version('PrayerEventChange', 'cancel', 'prayer/r/' + DAY, dict(cancelled=True))
        row = self.read()['hand']['rows'][0]
        self.assertTrue(row['is_prayed'])
        self.assertIsNone(row['recorded_event']['removed_at'])
        self.assertEqual(row['recorded_event']['prayer_uid'], 'old')

    def test_conflicting_historical_aliases_keep_original_entry_and_both_review_versions(self):
        saved = self.hand(None, 'Historical words')
        frozen = saved['entries_json']
        payload = dict(handUID='hand', index=0, originalTitle='Historical words', prayerUID='r', removed=False)
        self.version('PrayerHandAlias', 'base', 'hand/0', payload)
        self.version('PrayerHandAlias', 'device-a', 'hand/0', payload, base='base')
        self.version('PrayerHandAlias', 'device-b', 'hand/0', dict(payload, prayerUID='other'), base='base')
        result = self.read()
        row = result['hand']['rows'][0]
        self.assertEqual(row['entry'], dict(prayerUID=None, title='Historical words'))
        self.assertEqual(row['source_state'], 'unresolved')
        self.assertIsNone(row['prayer'])
        self.assertEqual(saved['entries_json'], frozen)
        aliases = result['records']['PrayerHandAlias']
        self.assertEqual({a['id'] for a in aliases}, {'base', 'device-a', 'device-b'})
        self.assertEqual({a['version_uid'] for a in result['record_heads']['PrayerHandAlias']}, {'device-a', 'device-b'})
        self.version('PrayerHandAlias', 'resolved', 'hand/0', payload, base='device-a', merges=['device-b'])
        self.assertEqual(self.read()['hand']['rows'][0]['entry']['prayerUID'], 'r')

    def test_paginated_cli_hand_checkmarks_use_resolved_rows_for_requests_and_people(self):
        for uid, event in [('r', dict(prayer_uid='r')), ('person-card/' + fixture.PERSON, dict(person_uid=fixture.PERSON))]:
            with self.subTest(uid=uid):
                self.data['hands'] = []
                self.hand(uid, 'Prayed second event')
                self.data['events'] = [dict(id='first', prayer_uid='aaa', on=DAY, evidence='tapped'),
                                       dict(id='second', on=DAY, evidence='tapped', **event)]
                result = self.read(hand_only=True, limit=1)
                self.assertEqual(len(result['events']), 1)
                self.assertEqual(result['events'][0]['prayer_uid'], 'aaa')
                self.assertTrue(result['hand']['rows'][0]['is_prayed'])
                self.assertIn('✓ Prayed second event', cli.show_prayer_hand(result))

    def test_redirect_cycles_and_conflicts_refuse_a_misleading_hand(self):
        self.hand()
        self.redirect('old', 'r')
        self.redirect('r', 'old')
        with self.assertRaisesRegex(ValueError, 'cycle'):
            self.read()
        self.data['records']['PrayerRequestRedirect'].pop()
        self.version('PrayerRequestRedirect', 'competing', 'old', dict(destinationUID='other', manifest={'events': []}, removed=False))
        with self.assertRaisesRegex(ValueError, 'Conflicting prayer merges'):
            self.read()
