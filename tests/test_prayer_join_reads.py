"""WJ2 reviewed feature reads/transport, using only the repo's synthetic fixtures."""
import base64
import json
import unittest
from types import SimpleNamespace
from server import cli, mcp, ops
import test_prayer_ops_reads as prayer_read_fixture


class PrayerJoinReadTests(unittest.TestCase):
    setUp = prayer_read_fixture.PrayerReadTests.setUp
    tearDown = prayer_read_fixture.PrayerReadTests.tearDown
    prayer_fixture = prayer_read_fixture.PrayerReadTests.prayer_fixture
    person = '00000000-0000-4000-8000-000000000003'
    requester = '00000000-0000-4000-8000-000000000004'

    def fixture(self):
        home = self.prayer_fixture()
        data = json.loads((home / 'prayer_study.json').read_text())
        data['details'][0].update(person_uid=self.person, requested_by_uid=self.requester, requested_by_name='Requester', topic_name='Synthetic topic')
        target = 'boundary/request/00000000-0000-4000-8000-000000000005/' + base64.b64encode(b'request-ari').decode()
        passage = dict(resource='NASB95', book='Example', chapter=1, start=1, end=2, sourceHash='synthetic-source')
        def version(uid, target, value, base=None):
            return dict(id=uid, target_uid=target, payload_json=json.dumps(value), base_uid=base,
                        merge_uids_json='[]', created_at='2026-10-13T00:00:00Z', updated_at='2026-10-13T00:00:00Z')
        data['records'] = {
            'PrayerDisclosureBoundary': [version('boundary-one', target, dict(statement='No sharing', on='2026-10-13', kinds=['sharing'])),
                                         version('boundary-person', 'boundary/person/fixture', dict(personUID=self.requester, statement='No invitations', on='2026-10-13', kinds=['invitation'])),
                                         version('boundary-other', 'unrelated-request', dict(statement='Unrelated private boundary', on='2026-10-13', kinds=['sharing']))],
            'PrayerPassageAttachment': [version('passage-one', 'request-ari/Example/1/1-2', passage)],
            'PrayerSharedReading': [version('shared-one', 'agreement', dict(agreementUID='agreement', personUIDs=[self.person], passage=passage, writing='Private synthetic study')),
                                    version('shared-other', 'other-agreement', dict(agreementUID='other-agreement', personUIDs=['unrelated-person'], passage=passage, writing='Unrelated private study'))],
        }
        (home / 'prayer_study.json').write_text(json.dumps(data))
        return home, data, target

    def test_full_scoped_read_exposes_roles_and_exact_statement_heads(self):
        home, data, target = self.fixture()
        before = (home / 'prayer_study.json').read_bytes()
        result = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-13', request='request-ari'), home)
        self.assertEqual(result['requests'][0]['roles']['requestedByUID'], self.requester)
        self.assertEqual(result['requests'][0]['role_alternatives'][0]['topicName'], 'Synthetic topic')
        self.assertEqual(len(result['boundaries']), 2)
        statement = next(row for row in result['boundaries'] if row['target_uid'] == target)
        self.assertEqual(statement['scope'], dict(kind='request', prayerUID='request-ari'))
        self.assertEqual(statement['observed'], ['boundary-one'])
        self.assertEqual([r['id'] for r in result['passages']], ['passage-one'])
        self.assertEqual(result['shared_reading'], [], 'Agreements have no prayer UID; request scope must not infer a link')
        self.assertEqual(result['records']['PrayerSharedReading'], [])
        self.assertEqual(len(result['records']['PrayerDisclosureBoundary']), 2)
        self.assertNotIn('Private synthetic study', json.dumps(result))
        person_result = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-13', person=self.person), home)
        self.assertEqual([r['id'] for r in person_result['shared_reading']], ['shared-one'])
        self.assertEqual(before, (home / 'prayer_study.json').read_bytes())

    def test_summary_omits_private_feature_records_and_full_cursors_reach_all(self):
        home, _, _ = self.fixture()
        summary = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-13', detail='summary'), home)
        self.assertNotIn('boundaries', summary)
        self.assertNotIn('roles', summary['requests'][0])
        self.assertNotIn('Private synthetic study', json.dumps(summary))
        args = dict(on='2026-10-13', request='request-ari', limit=1)
        first = cli.cmd_prayers(self.db, SimpleNamespace(**args), home)
        second = cli.cmd_prayers(self.db, SimpleNamespace(**args, cursor=first['next_cursor']), home)
        self.assertEqual(len(first['boundaries']) + len(second['boundaries']), 2)
        self.assertNotEqual(first['boundaries'][0]['id'], second['boundaries'][0]['id'])

    def test_atomic_role_read_matches_native_roles_instead_of_fieldwise_mirrors(self):
        home, data, _ = self.fixture()
        data['details'][0].update(association_json=json.dumps(dict(clock=20, subjectKind='person', personUID=self.person, personName='Atomic recipient')),
                                  requester_json=json.dumps(dict(clock=30, personUID=self.requester, name='Atomic requester')))
        duplicate = {**data['details'][0], 'person_name': 'Wrong mirror', 'requested_by_name': 'Wrong requester mirror',
                     'updated_at': '2030-01-01T00:00:00Z', 'association_json': json.dumps(dict(clock=10, subjectKind='self', personName='')),
                     'requester_json': json.dumps(dict(clock=10, name='Older requester'))}
        data['details'].append(duplicate)
        (home / 'prayer_study.json').write_text(json.dumps(data))
        result = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-13', request='request-ari'), home)
        role = result['requests'][0]['roles']
        self.assertEqual(role['personName'], 'Atomic recipient')
        self.assertEqual(role['requestedByName'], 'Atomic requester')
        self.assertEqual(len(result['requests'][0]['role_alternatives']), 2)

    def test_conflicting_removed_statement_remains_available_for_exact_resolution(self):
        home, data, target = self.fixture()
        original = data['records']['PrayerDisclosureBoundary'][0]
        value = json.loads(original['payload_json']); value['removed'] = True
        data['records']['PrayerDisclosureBoundary'].extend([
            {**original, 'id': 'live-branch', 'base_uid': original['id']},
            {**original, 'id': 'removed-branch', 'base_uid': original['id'], 'payload_json': json.dumps(value)},
        ])
        (home / 'prayer_study.json').write_text(json.dumps(data))
        rows = cli.cmd_prayers(self.db, SimpleNamespace(on='2026-10-13', request='request-ari'), home)['boundaries']
        branches = [row for row in rows if row['target_uid'] == target]
        self.assertEqual(len(branches), 2)
        self.assertEqual(set(branches[0]['observed']), {'live-branch', 'removed-branch'})

    def test_ops_transport_preserves_reviewed_feature_payloads_without_launching(self):
        home, _, target = self.fixture()
        payloads = [dict(op=name, target=target, observed=['version'], base='version', value={'made-up': True})
                    for name in ('prayerRoles', 'prayerCapture', 'prayerPassage', 'prayerBoundary', 'sharedReading')]
        _, path = ops.write(payloads, 'synthetic-model', 'Synthetic review', folder=home / 'synthetic-ops')
        self.assertEqual(json.loads(path.read_text())['ops'], payloads)
        for name in ('prayerRoles', 'prayerCapture', 'prayerPassage', 'prayerBoundary', 'sharedReading'):
            self.assertIn(name, mcp.OPS_HELP)
