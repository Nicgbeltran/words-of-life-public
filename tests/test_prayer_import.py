import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import unicodedata
from pathlib import Path
from unittest import mock

from server import prayer_import as importer

TESTS = Path(__file__).resolve().parent
REPO = TESTS.parent
FIXTURE = TESTS / 'fixtures/prayer-vault'
FAKE_WOL = TESTS / 'fixtures/fake_prayer_wol.py'
PERSON_IDS = {'Ari': 'aaaaaaaa-0000-4000-8000-000000000001', 'Al': 'bbbbbbbb-0000-4000-8000-000000000002'}


class PrayerImportTests(unittest.TestCase):
    def setUp(self):
        # Every fixture vault (including generated large ones) is under tests/.
        self.temp = tempfile.TemporaryDirectory(prefix='.prayer-import-', dir=TESTS)
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.vault, self.out = self.root / 'vault', self.root / 'out'
        shutil.copytree(FIXTURE, self.vault)

    def read(self, name):
        return json.loads((self.out / name).read_text())

    def review(self):
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        names = self.read('names.json')
        for row in names['names']:
            row['kind'] = 'self' if row['name'] == 'Me-' else 'person' if row['name'] in ('Ari', 'Al') else 'topic'
            if row['kind'] == 'person':
                row['personName'] = 'Ariana' if row['name'] == 'Ari' else 'Althea'
                row['personUID'] = PERSON_IDS[row['name']]
        dates = self.read('dates.json')
        for row in dates['dates']:
            row['choice'] = '2026-09-17'
        importer.write_json(self.out / 'names.json', names)
        importer.write_json(self.out / 'dates.json', dates)
        return importer.prepare(self.vault, self.out)

    def ops(self, prepared):
        return [op for file in prepared['files'] for op in json.loads(file.read_text())['ops']]

    def test_reviewed_person_ids_reject_noncanonical_uuid_shapes(self):
        self.review()
        names = self.read('names.json')
        row = next(r for r in names['names'] if r['name'] == 'Ari')
        for value in ['not-a-uuid', '', ' ', 42, PERSON_IDS['Ari'].replace('-', ''),
                      '{' + PERSON_IDS['Ari'] + '}', 'urn:uuid:' + PERSON_IDS['Ari'],
                      ' ' + PERSON_IDS['Ari'], PERSON_IDS['Ari'] + '\n']:
            with self.subTest(value=value):
                row['personUID'] = value
                importer.write_json(self.out / 'names.json', names)
                with self.assertRaisesRegex(ValueError, 'canonical UUID'):
                    importer.prepare(self.vault, self.out)

    def test_reviewed_uuid_normalizes_case_and_checks_absent_decisions(self):
        self.review()
        names = self.read('names.json')
        row = next(r for r in names['names'] if r['name'] == 'Ari')
        row['personUID'] = PERSON_IDS['Ari'].upper()
        importer.write_json(self.out / 'names.json', names)
        prepared = importer.prepare(self.vault, self.out)
        subject = next(o['subject'] for o in self.ops(prepared) if o['op'] == 'importPrayer' and o['label'] == 'Ari- recovery')
        self.assertEqual(subject['personUID'], PERSON_IDS['Ari'])
        self.assertEqual(next(r['personUID'] for r in self.read('names.json')['names'] if r['name'] == 'Ari'), PERSON_IDS['Ari'])
        names['names'].append(dict(name='Absent synthetic person', paths=['Prayer/Requests/Absent.md'],
                                   kind='person', personUID='not-a-uuid'))
        importer.write_json(self.out / 'names.json', names)
        with self.assertRaisesRegex(ValueError, 'canonical UUID'):
            importer.prepare(self.vault, self.out)

    def snapshot(self):
        return {p.relative_to(self.vault).as_posix(): (p.read_bytes(), p.stat().st_mtime_ns, p.stat().st_mode)
                for p in self.vault.rglob('*') if p.is_file()}

    def runner(self, command, **kwargs):
        # Execute the actual fake CLI without requiring executable permission in Git.
        return subprocess.run([sys.executable, str(FAKE_WOL), *command[1:]], **kwargs)

    def apply(self, prepared, **env):
        with mock.patch.dict(os.environ, {'PRAYER_FAKE_WOL_STATE': str(self.root / 'fake.json'), **env}):
            return importer.apply_batches(prepared, 'fake-wol', runner=self.runner)

    def test_dry_run_counts_names_dates_and_no_private_prose(self):
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        c = prepared['scanned']['counts']
        self.assertEqual(c, dict(requests=6, byStatus={'active': 3, 'answered': 2, 'resting': 1},
                                 byCategory={'church': 2, 'personal': 2, 'world': 1, 'family': 1},
                                 monuments=1, updates=2, answers=1, journalDays=2, handItems=4,
                                 displayItems=3, unresolvedItems=1, oldFolderItems=4, oldFolderRequests=1,
                                 handBlocks=2, repeatedHandBlocks=1, emptyHandBlocks=1, unresolvedBlocks=0))
        names = self.read('names.json')
        self.assertEqual({r['name'] for r in names['names']}, {'Ari', 'Me-', 'River', 'Al', 'Stella'})
        self.assertEqual(len(next(r for r in names['names'] if r['name'] == 'Ari')['paths']), 2)
        self.assertTrue(all(r['kind'] is None for r in names['names']))
        self.assertEqual(self.read('dates.json')['dates'], [dict(sourcePath='Prayer/Requests/Me- patience.md',
                                                                field='last_prayed', raw='2026-09-10 2026-09-17', choice=None)])
        self.assertEqual(prepared['files'], [])
        self.assertIn('Duplicate title candidates', (self.out / 'report.md').read_text())
        self.assertNotIn('PRIVATE JOURNAL SENTINEL', ''.join(p.read_text() for p in self.out.iterdir()))

    def test_title_only_request_uses_its_title_as_the_prayer(self):
        # Ebenezer allows a request that is its title alone; the app needs writing, so the title is the body.
        (self.vault / 'Prayer/Requests/Ari- open up to people.md').write_text(
            "---\ntype: prayer\nstatus: active\ncategory: church\npriority: normal\ncreated: '2026-07-01'\n---\n"
            "# Ari- open up to people\n\n## Updates\n", encoding='utf-8')
        records = self.ops(self.review())[::2]
        request = next(r for r in records if r.get('label') == 'Ari- open up to people')
        self.assertEqual(request['body'], 'Ari- open up to people')
        written = next(r for r in records if r.get('label') == 'Ari- recovery' and r['category'] == 'church')
        self.assertTrue(written['body'].startswith('A wholly made-up request'))

    def test_exact_ops_dependency_order_and_one_tracker_per_record(self):
        prepared = self.review()
        ops = self.ops(prepared)
        records = ops[::2]
        self.assertEqual([r['op'] for r in records[:6]], ['importPrayer'] * 6)
        self.assertEqual(len([r for r in records if r['op'] == 'importPrayerEvent']), 3)
        self.assertEqual(len([r for r in records if r['op'] == 'importPrayerUpdate']), 2)
        request = next(r for r in records if r.get('label') == 'Ari- recovery' and r['category'] == 'church')
        self.assertEqual(set(request), {'op', 'uid', 'label', 'body', 'category', 'priority', 'prayOn', 'created',
                                       'status', 'answeredOn', 'answer', 'isMonument', 'dealKey', 'subject', 'source'})
        self.assertEqual(request['subject'], dict(kind='person', personUID=PERSON_IDS['Ari'], personName='Ariana'))
        self.assertEqual(request['body'], 'A wholly made-up request for recovery.\n\nKeep both of these paragraphs.')
        self.assertEqual(request['prayOn'], 'Monday')
        monument = next(r for r in records if r.get('isMonument'))
        self.assertEqual((monument['status'], monument['answeredOn'], monument['priority']), ('answered', None, 'normal'))
        for record, tracker in zip(records, ops[1::2]):
            self.assertEqual(tracker, dict(op='recordImportItem', **record['source'], recordUID=record['uid']))
            self.assertEqual(record['source']['contentHash'], importer.digest({k: v for k, v in record.items() if k != 'source'}))
        known = {r['uid'] for r in records[:6]}
        self.assertTrue(all(r['prayerUID'] in known for r in records if 'prayerUID' in r))
        self.assertTrue(all(r['evidence'] == 'imported' for r in records if r['op'] == 'importPrayerEvent'))

    def test_events_use_canonical_prayed_uid_and_keep_structural_provenance(self):
        events = [o for o in self.ops(self.review()) if o['op'] == 'importPrayerEvent']
        self.assertTrue(events)
        for event in events:
            self.assertEqual(event['uid'], f"prayed/{event['prayerUID']}/{event['on']}")
            self.assertEqual(event['source']['fragmentKey'], 'last_prayed/' + event['on'])
            self.assertNotEqual(event['uid'], importer.source_uid(event['prayerUID'], event['source']['fragmentKey']))

    def test_contract_json_examples_match_generated_operation_and_provenance_shapes(self):
        contract = (REPO / 'docs/prayer/import-ops.md').read_text()
        examples = [json.loads(text) for text in re.findall(r'```json\n(.*?)\n```', contract, re.S)]
        ops = self.ops(self.review())
        for example in examples:
            if 'op' in example:
                generated = next(o for o in ops if o['op'] == example['op'])
                self.assertEqual(set(example), set(generated), example['op'])
                if example['op'] == 'importPrayerEvent':
                    self.assertEqual(example['uid'], f"prayed/{example['prayerUID']}/{example['on']}")
                if example['op'] == 'importPrayerUpdate':
                    self.assertTrue(example['uid'].startswith('obsidian-'))
        provenance = [e for e in examples if e.get('version') == 1 and 'rawEntries' in e]
        self.assertEqual(len(provenance), 2)
        for example in provenance:
            self.assertEqual(set(example), {'version', 'rawEntries', 'blocks'})
            for block in example['blocks']:
                self.assertEqual(set(block), {'sourcePath', 'block', 'text'})
            for entry in example['rawEntries']:
                self.assertEqual(set(entry), {'prayerUID', 'label', 'sourcePath', 'block', 'list', 'position', 'folder'})
        empty = next(e for e in provenance if not e['rawEntries'])
        self.assertEqual(empty['blocks'], [dict(sourcePath='Journals/2026/2026-07-04.md', block=1, text='')])

    def test_duplicate_hand_keys_empty_blocks_and_explicit_old_folder(self):
        ops = self.ops(self.review())
        hands = [o for o in ops if o['op'] == 'importPrayerHand']
        first, empty = hands
        self.assertEqual(len(first['entries']), 3)
        self.assertLess(first['candidateUID'], '00000000-0000-0000-0000-000000000000')
        self.assertEqual(len(first['rawEntries']), 4)
        self.assertEqual([e['list'] for e in first['rawEntries']], [1, 1, 2, 2])
        old = next(o for o in ops if o['op'] == 'importPrayer' and o['category'] == 'family')
        self.assertEqual(first['entries'][0]['prayerUID'], old['uid'])
        self.assertEqual(first['entries'][1], dict(prayerUID=None, label='Missing historical title'))
        self.assertEqual(empty['entries'], [])
        self.assertEqual(empty['rawEntries'], [])
        self.assertEqual(len(empty['blocks']), 1)  # The verse fence is not a hand.
        self.assertEqual(empty['blocks'][0]['block'], 2)
        self.assertNotIn('PRIVATE JOURNAL SENTINEL', json.dumps(hands))

    def test_bare_verse_mode_has_no_hand(self):
        for text in ('verse', '  VeRsE  \n', '# A comment\n\tVERSE\t\n'):
            with self.subTest(text=text):
                self.assertIsNone(importer.hand_block(text))

    def test_bare_hand_mode_keeps_an_empty_hand(self):
        for text in ('hand', '  HaNd  \n', '# A comment\n\tHAND\t\n'):
            with self.subTest(text=text):
                self.assertEqual(importer.hand_block(text), (importer.REQUEST_ROOTS[0], []))

    def test_unindented_hand_items_keep_complete_labels(self):
        labels = ['Avery', 'Me- See people the way Christ does',
                  "Blake- open up to people, heal what's broken within",
                  'Give me the heart to love how you love']
        text = 'hand:\n' + ''.join('- ' + label + '\n' for label in labels)
        self.assertEqual(importer.hand_block(text), (importer.REQUEST_ROOTS[0], [labels]))

    def test_indented_hand_items_still_work_at_any_depth(self):
        text = 'hand:\n  - Avery\n\t- Blake- courage\n    - Me- patience\n'
        self.assertEqual(importer.hand_block(text),
                         (importer.REQUEST_ROOTS[0], [['Avery', 'Blake- courage', 'Me- patience']]))

    def test_dash_item_without_an_active_list_is_a_located_error(self):
        for text, line in [('- PRIVATE BLOCK SENTINEL', 1),
                           ('hand\n- PRIVATE BLOCK SENTINEL', 2),
                           ('hand:\n- Al\nquota: 5\n- PRIVATE BLOCK SENTINEL', 4)]:
            with self.subTest(text=text), self.assertRaises(ValueError) as error:
                importer.hand_block(text)
            self.assertIn('active hand list', str(error.exception))
            self.assertIn(f'line {line}', str(error.exception))
            self.assertNotIn('PRIVATE BLOCK SENTINEL', str(error.exception))

    def test_unknown_bare_word_reports_its_line_without_source_text(self):
        with self.assertRaises(ValueError) as error:
            importer.hand_block('\n# A comment\nPRIVATE_BARE_SENTINEL\n')
        self.assertIn('bare word', str(error.exception))
        self.assertIn('line 3', str(error.exception))
        self.assertNotIn('PRIVATE_BARE_SENTINEL', str(error.exception))

    def test_mixed_bare_mode_keys_and_list_indentation(self):
        text = ('  HaNd  \nfolder: ' + importer.REQUEST_ROOTS[1] + '\nmode: HAND\n'
                'quota: 5\nhand:\n- Al\n  - Me- patience\nhand: ["Avery"]\n')
        self.assertEqual(importer.hand_block(text),
                         (importer.REQUEST_ROOTS[1], [['Al', 'Me- patience'], ['Avery']]))
        self.assertIsNone(importer.hand_block('folder: Prayer/Requests\nVERSE\nmode: verse\n'))
        for text in ('hand\nmode: verse\n', 'mode: verse\nhand\n'):
            with self.subTest(text=text), self.assertRaisesRegex(ValueError, 'line 2.*Conflicting'):
                importer.hand_block(text)

    def test_other_block_parse_errors_have_line_numbers_and_no_rejected_text(self):
        for text, line in [('# A comment\nhand: PRIVATE_LIST_SENTINEL\n', 2),
                           ('hand: []\nmode: PRIVATE_MODE_SENTINEL\n', 2),
                           ('hand: []\nfolder: ../PRIVATE_FOLDER_SENTINEL\n', 2)]:
            with self.subTest(text=text), self.assertRaisesRegex(ValueError, f'line {line}') as error:
                importer.hand_block(text)
            self.assertNotIn('SENTINEL', str(error.exception))

    def test_hand_request_labels_use_reviewed_name_candidates_and_keep_orphans(self):
        labels = ['Avery- recovery', 'Me- See people the way Christ does',
                  "Blake- open up to people, heal what's broken within"]
        orphan = 'Cedar- A made-up historical request without a source file'
        for label in labels:
            (self.vault / 'Prayer/Requests' / (label + '.md')).write_text('Fictional request body.\n')
        journal = self.vault / 'Journals/2026/2026-06-16.md'
        journal.write_text('```prayer\nhand\nhand:\n' +
                           ''.join('- ' + label + '\n' for label in [*labels, orphan]) + '```\n')
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        rows = self.read('names.json')['names']
        for label, candidate in zip(labels, ('Avery', 'Me-', 'Blake')):
            row = next(r for r in rows if r['name'] == candidate)
            self.assertIn('Prayer/Requests/' + label + '.md', row['paths'])
            self.assertIsNone(row['kind'])
        self.assertFalse(any(r['name'] in [*labels, orphan, 'Cedar'] for r in rows))
        self.review()
        names = self.read('names.json')
        for row in names['names']:
            if row['name'] in ('Avery', 'Blake'):
                row.update(kind='person', personUID=None, personName=row['name'])
        importer.write_json(self.out / 'names.json', names)
        prepared = importer.prepare(self.vault, self.out)
        requests = {o['label']: o for o in self.ops(prepared) if o['op'] == 'importPrayer'}
        day = next(d for d in prepared['scanned']['days'] if d['on'] == '2026-06-16')
        self.assertEqual([e['label'] for e in day['rawEntries']], [*labels, orphan])
        self.assertEqual([e['prayerUID'] for e in day['entries']],
                         [*(requests[label]['uid'] for label in labels), None])
        self.assertEqual(requests[labels[1]]['subject']['kind'], 'self')
        for label, candidate in ((labels[0], 'Avery'), (labels[2], 'Blake')):
            self.assertEqual(requests[label]['subject'],
                             dict(kind='person', personUID=None, personName=candidate))
        self.assertTrue(all(requests[label]['body'] == 'Fictional request body.' for label in labels))

    def test_invalid_blocks_are_skipped_and_reported_while_valid_blocks_survive(self):
        journal = self.vault / 'Journals/2026/2026-06-16.md'
        journal.write_text('PRIVATE JOURNAL SENTINEL\n```prayer\nhand:\n- Al\n```\n'
                           '```prayer\n# A comment\nPRIVATE_BARE_SENTINEL\n```\n'
                           '```prayer\n- PRIVATE BLOCK SENTINEL\n```\n'
                           '```prayer\nverse\n```\n```prayer\nhand\n```\n')
        unclosed = self.vault / 'Journals/2026/2026-06-17.md'
        unclosed.write_text('```prayer\nhand:\n- Al\n```\n'
                            '```prayer\n# A comment\nhand:\n- PRIVATE UNCLOSED SENTINEL\n')
        before = self.snapshot()
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        scanned = prepared['scanned']
        errors = scanned['blockErrors']
        self.assertEqual([(e['sourcePath'], e['block'], e['line']) for e in errors],
                         [('Journals/2026/2026-06-16.md', 2, 2),
                          ('Journals/2026/2026-06-16.md', 3, 1),
                          ('Journals/2026/2026-06-17.md', 2, 4)])
        self.assertIn('bare word', errors[0]['reason'])
        self.assertIn('active hand list', errors[1]['reason'])
        self.assertIn('Unclosed prayer fence', errors[2]['reason'])
        day = next(d for d in scanned['days'] if d['on'] == '2026-06-16')
        self.assertEqual([b['block'] for b in day['blocks']], [1, 5])
        self.assertEqual([e['label'] for e in day['entries']], ['Al'])
        self.assertTrue(any(d['on'] == '2026-06-17' for d in scanned['days']))
        self.assertEqual(scanned['counts']['unresolvedBlocks'], 3)
        report = (self.out / 'report.md').read_text()
        for error in errors:
            self.assertIn(f"{error['sourcePath']}: block {error['block']}, line {error['line']}", report)
            self.assertIn(error['reason'], report)
        self.assertNotIn('SENTINEL', ''.join(p.read_text() for p in self.out.iterdir()))
        self.assertEqual(prepared['files'], [])
        self.assertEqual(self.snapshot(), before)

    def test_unresolved_blocks_remove_stale_batches_and_refuse_apply_until_fixed(self):
        self.assertTrue(self.review()['files'])
        journal = self.vault / 'Journals/2026/2026-06-16.md'
        journal.write_text('```prayer\nUNKNOWN\n```\n')
        prepared = importer.prepare(self.vault, self.out)
        self.assertEqual(len(prepared['scanned']['pending']), 1)
        self.assertEqual(list(self.out.glob('prayer-import-*.ops.json')), [])
        runner = mock.Mock()
        for dry_run in (False, True):
            with self.subTest(dry_run=dry_run), self.assertRaisesRegex(ValueError, 'report.md'):
                importer.apply_batches(prepared, 'fake-wol', dry_run=dry_run, runner=runner)
        runner.assert_not_called()
        journal.write_text('```prayer\nverse\n```\n')
        fixed = importer.prepare(self.vault, self.out)
        self.assertEqual(fixed['scanned']['blockErrors'], [])
        self.assertEqual(fixed['scanned']['pending'], [])
        self.assertTrue(fixed['files'])

    def test_cli_reports_bad_blocks_and_never_calls_wol_for_apply(self):
        self.review()
        journal = self.vault / 'Journals/2026/2026-06-16.md'
        journal.write_text('```prayer\nUNKNOWN\n```\n')
        base = [sys.executable, str(REPO / 'scripts/import_prayer.py'),
                '--vault', str(self.vault), '--out', str(self.out), '--wol', str(FAKE_WOL)]
        state = self.root / 'fake.json'
        for flags, code, status in [(['--dry-run'], 0, 'review'), ([], 1, 'needs-review'),
                                    (['--apply'], 1, 'needs-review'),
                                    (['--dry-run', '--apply'], 1, 'needs-review')]:
            with self.subTest(flags=flags):
                done = subprocess.run([*base, *flags], capture_output=True, text=True,
                                      env={**os.environ, 'PRAYER_FAKE_WOL_STATE': str(state)})
                self.assertEqual(done.returncode, code, done.stderr)
                self.assertEqual(json.loads(done.stdout)['status'], status)
                self.assertEqual(json.loads(done.stdout)['counts']['unresolvedBlocks'], 1)
                self.assertFalse(state.exists())
                self.assertFalse((self.out / 'receipts').exists())
                self.assertIn('block 1, line 1', (self.out / 'report.md').read_text())

    def test_saved_hand_provenance_keeps_raw_occurrences_and_empty_fences(self):
        prepared = self.review()
        hands = [o for o in self.ops(prepared) if o['op'] == 'importPrayerHand']
        self.assertEqual(self.apply(prepared)['status'], 'done')
        records = json.loads((self.root / 'fake.json').read_text())['records']
        for hand in hands:
            saved = records[hand['uid']]
            self.assertEqual(json.loads(saved['entriesJSON']), hand['entries'])
            self.assertEqual(json.loads(saved['provenanceJSON']),
                             dict(version=1, rawEntries=hand['rawEntries'], blocks=hand['blocks']))
        empty = next(h for h in hands if not h['entries'])
        provenance = json.loads(records[empty['uid']]['provenanceJSON'])
        self.assertEqual(provenance['rawEntries'], [])
        self.assertEqual(provenance['blocks'][0]['text'], 'mode: hand\nfolder: Prayer/Requests\nhand:\n')
        self.assertEqual(len(provenance['blocks']), 1)

    def test_seventeen_old_folder_occurrences_are_accounted_for(self):
        path = self.vault / 'Journals/2026/2026-06-16.md'
        path.write_text('```prayer\nfolder: ' + importer.REQUEST_ROOTS[1] + '\nhand:\n' + '  - Ari- recovery\n' * 17 + '```\n')
        scanned = importer.scan(self.vault)
        day = next(d for d in scanned['days'] if d['on'] == '2026-06-16')
        self.assertEqual(len(day['rawEntries']), 17)
        self.assertEqual(len(day['entries']), 1)
        self.assertEqual(scanned['counts']['oldFolderItems'], 21)
        self.assertTrue(all(e['prayerUID'] == day['entries'][0]['prayerUID'] for e in day['rawEntries']))

    def test_alias_rename_preserves_uid_deal_key_and_historical_hand(self):
        prepared = self.review()
        old = 'Prayer/Requests/Al.md'
        new = 'Prayer/Requests/Al- new title.md'
        original = next(o for o in self.ops(prepared) if o['op'] == 'importPrayer' and o['label'] == 'Al')
        (self.vault / old).rename(self.vault / new)
        names = self.read('names.json')
        names['requestPathAliases'][new] = old
        importer.write_json(self.out / 'names.json', names)
        rerun = importer.prepare(self.vault, self.out)
        renamed = next(o for o in self.ops(rerun) if o['op'] == 'importPrayer' and o['label'] == 'Al- new title')
        self.assertEqual((renamed['uid'], renamed['dealKey'], renamed['subject']),
                         (original['uid'], original['dealKey'], original['subject']))
        hand = next(o for o in self.ops(rerun) if o['op'] == 'importPrayerHand' and o['entries'])
        self.assertEqual(hand['entries'][-1]['prayerUID'], original['uid'])

    def test_alias_cycles_traversal_and_colliding_existing_sources_rejected(self):
        old, new = 'Prayer/Requests/Al.md', 'Prayer/Requests/Ari- recovery.md'
        for aliases in ({old: new, new: old}, {old: '../Private.md'}, {old: 'Church Area/People/Al.md'}, {new: old}):
            with self.subTest(aliases=aliases), self.assertRaises(ValueError):
                importer.scan(self.vault, dict(requestPathAliases=aliases))

    def test_source_uid_namespace_case_unicode_and_structural_children(self):
        import hashlib
        path = 'Prayer/Requests/Al.md'
        expected = 'obsidian-' + hashlib.sha256((importer.NAMESPACE + '\0' + path).encode()).hexdigest()
        self.assertEqual(importer.source_uid(importer.NAMESPACE, path), expected)
        self.assertNotEqual(expected, importer.source_uid(importer.NAMESPACE, path.lower()))
        self.assertEqual(importer.source_uid(importer.NAMESPACE, 'é'), importer.source_uid(importer.NAMESPACE, 'e' + chr(0x301)))
        self.assertEqual(importer.source_uid('é', 'request'), importer.source_uid('e' + chr(0x301), 'request'))
        self.assertEqual(importer.source_uid('parent', 'update/é'), importer.source_uid('parent', 'update/e' + chr(0x301)))
        records = [o for o in self.ops(self.review()) if o['op'] == 'importPrayerUpdate']
        self.assertEqual(records[0]['uid'], importer.source_uid(records[0]['prayerUID'], 'update/2026-07-02/0001'))

    def test_nfc_paths_labels_names_and_review_choices_replay_one_identity(self):
        composed, decomposed = chr(0xE9), 'e' + chr(0x301)

        def vault(spelling, name):
            root = self.root / name
            request = root / f'Prayer/Requests/{spelling}- recovery.md'
            request.parent.mkdir(parents=True)
            request.write_text('---\ntype: prayer\ncreated: uncertain\nlast_prayed: 2026-07-03\n---\n'
                               '# Synthetic recovery\nA made-up request.\n\n## Updates\n'
                               '- **2026-07-02** — A made-up development.\n', encoding='utf-8')
            journal = root / f'Journals/{spelling}/2026-07-04.md'
            journal.parent.mkdir(parents=True)
            journal.write_text('```prayer\nhand:\n'
                               f'  - [[Prayer/Requests/{spelling}- recovery]]\n'
                               f'  - Unknown {spelling}\n  - Unknown {decomposed}\n  - Unknown {composed}\n```\n', encoding='utf-8')
            return root

        first = vault(decomposed, 'nfd-vault')
        importer.prepare(first, self.out, dry_run=True)
        names, dates = self.read('names.json'), self.read('dates.json')
        self.assertEqual(names['names'][0]['name'], composed)
        self.assertEqual(names['names'][0]['paths'], [f'Prayer/Requests/{composed}- recovery.md'])
        # Reviewed decisions supplied with the other composition must still bind to the source.
        names['names'][0].update(name=decomposed, paths=[f'Prayer/Requests/{decomposed}- recovery.md'],
                                 kind='person', personUID=PERSON_IDS['Ari'].upper(), personName=f'Synthetic {decomposed}')
        dates['dates'][0].update(sourcePath=f'Prayer/Requests/{decomposed}- recovery.md', choice='2026-07-01')
        importer.write_json(self.out / 'names.json', names)
        importer.write_json(self.out / 'dates.json', dates)
        prepared = importer.prepare(first, self.out)
        self.assertFalse(prepared['scanned']['pending'])
        ops = self.ops(prepared)
        self.assertEqual(len(ops), 8)
        request = ops[0]
        self.assertEqual(request['label'], f'{composed}- recovery')
        self.assertEqual(request['dealKey'], f'{composed}- recovery')
        self.assertEqual(request['subject'], dict(kind='person', personUID=PERSON_IDS['Ari'], personName=f'Synthetic {composed}'))
        self.assertEqual(request['created'], '2026-07-01')
        hand = next(o for o in ops if o['op'] == 'importPrayerHand')
        self.assertEqual(len(hand['entries']), 2)
        self.assertEqual(len(hand['rawEntries']), 4)
        self.assertEqual(hand['entries'][0]['prayerUID'], request['uid'])
        self.assertEqual(hand['entries'][1], dict(prayerUID=None, label=f'Unknown {composed}'))
        self.assertTrue(all(r['label'] == f'Unknown {composed}' for r in hand['rawEntries'][1:]))
        self.assertIn(f'Unknown {decomposed}', hand['blocks'][0]['text'], 'Fence text retains the original writing')
        self.assertEqual(self.apply(prepared)['status'], 'done')
        accepted = json.loads((self.root / 'fake.json').read_text())
        receipts = self.read('receipts.json')
        self.assertEqual(len(receipts['items']), 4)

        # Local receipts and review files from another writer may carry decomposed metadata.
        def decomposed_values(value):
            if isinstance(value, str):
                return unicodedata.normalize('NFD', value)
            if isinstance(value, list):
                return [decomposed_values(v) for v in value]
            if isinstance(value, dict):
                return {decomposed_values(k): decomposed_values(v) for k, v in value.items()}
            return value
        for filename in ('receipts.json', 'names.json', 'dates.json'):
            importer.write_json(self.out / filename, decomposed_values(self.read(filename)))
        second = vault(composed, 'nfc-vault')
        rerun = importer.prepare(second, self.out)
        self.assertFalse(rerun['scanned']['pending'])
        self.assertEqual((rerun['files'], rerun['revisions'], rerun['skipped']), ([], [], 4))
        self.assertEqual(self.apply(rerun)['status'], 'done')
        self.assertEqual(json.loads((self.root / 'fake.json').read_text()), accepted)

        # Losing local receipts still replays the same IDs/hashes into durable native provenance.
        (self.out / 'receipts.json').unlink()
        replay = importer.prepare(second, self.out)
        replay_ops = self.ops(replay)
        self.assertEqual([o.get('uid') for o in replay_ops], [o.get('uid') for o in ops])
        self.assertEqual([o.get('contentHash', o.get('source', {}).get('contentHash')) for o in replay_ops],
                         [o.get('contentHash', o.get('source', {}).get('contentHash')) for o in ops])
        self.assertEqual(self.apply(replay)['status'], 'done')
        after = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(after['records'], accepted['records'])
        self.assertEqual(after['imports'], accepted['imports'])
        self.assertEqual(importer.prepare(second, self.out)['files'], [])

    def test_nfc_identity_paths_fragments_aliases_and_hashes(self):
        composed, decomposed = chr(0xE9), 'e' + chr(0x301)
        path = f'Prayer/Requests/{composed}.md'
        other = f'Prayer/Requests/{decomposed}.md'
        self.assertEqual(importer.relative_path(other), path)
        self.assertEqual(importer.state_key(path, composed), importer.state_key(other, decomposed))
        self.assertEqual(importer.checked_aliases(dict(requestPathAliases={other: path})), {})
        renamed = 'Prayer/Requests/Renamed.md'
        self.assertEqual(importer.checked_aliases(dict(requestPathAliases={renamed: other})), {renamed: path})
        with self.assertRaisesRegex(ValueError, 'Conflicting request path aliases'):
            importer.checked_aliases(dict(requestPathAliases={path: renamed, other: 'Prayer/Requests/Other.md'}))
        payload = dict(op='importPrayerHand', uid='synthetic', entries=[dict(prayerUID=None, label=decomposed)],
                       blocks=[dict(sourcePath=f'Journals/{decomposed}/2026-07-04.md', block=1, text=f'hand: [{decomposed}]\n')])
        pair = importer.import_pair(payload, other, decomposed)
        self.assertEqual(pair[0]['entries'][0]['label'], composed)
        self.assertEqual(pair[0]['source']['sourcePath'], path)
        self.assertEqual(pair[0]['source']['fragmentKey'], composed)
        self.assertEqual(pair[0]['blocks'][0]['text'], f'hand: [{decomposed}]\n')
        canonical_payload = json.loads(unicodedata.normalize('NFC', importer.canonical(payload)))
        self.assertEqual(importer.digest(payload), importer.digest(canonical_payload))
        self.assertNotEqual(importer.digest(payload), importer.digest(dict(payload, uid='different')))

    def test_nfc_names_group_equivalent_candidates_without_merging_request_paths(self):
        composed, decomposed = chr(0xE9), 'e' + chr(0x301)
        for title in (f'{composed}- first', f'{decomposed}- second'):
            (self.vault / f'Prayer/Requests/{title}.md').write_text('---\ntype: prayer\n---\nSynthetic request.\n')
        names = importer.scan(self.vault)['names']['names']
        matches = [row for row in names if row['name'] == composed]
        self.assertEqual(len(matches), 1)
        self.assertEqual(set(matches[0]['paths']), {f'Prayer/Requests/{composed}- first.md', f'Prayer/Requests/{composed}- second.md'})

    def test_nfc_receipt_keys_collapse_identical_values_and_refuse_conflicting_hashes(self):
        composed, decomposed = chr(0xE9), 'e' + chr(0x301)
        paths = [f'Prayer/Requests/{s}.md' for s in (composed, decomposed)]
        rows = [dict(sourcePath=p, fragmentKey=s, contentHash='a' * 64, recordUID=s)
                for p, s in zip(paths, (composed, decomposed))]
        state = dict(version=1, namespace=importer.NAMESPACE, confirmed={},
                     items={p + '\0' + s: r for p, s, r in zip(paths, (composed, decomposed), rows)},
                     records=dict(zip((composed, decomposed), rows)))
        self.out.mkdir()
        importer.write_json(self.out / 'receipts.json', state)
        normalized = importer.receipt_state(self.out)
        self.assertEqual(len(normalized['items']), 1)
        self.assertEqual(normalized['records'], {composed: rows[0]})
        rows[1]['contentHash'] = 'b' * 64
        importer.write_json(self.out / 'receipts.json', state)
        with self.assertRaisesRegex(ValueError, 'Conflicting NFC receipt identity'):
            importer.receipt_state(self.out)

    def test_malformed_date_never_guessed_and_choices_are_source_bound(self):
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        request = next(r for r in prepared['scanned']['requests'] if r['label'] == 'Me- patience')
        self.assertIsNone(request['lastPrayed'])
        self.review()
        path = self.vault / 'Prayer/Requests/Me- patience.md'
        path.write_text(path.read_text().replace('2026-09-10 2026-09-17', '2026-02-30'))
        prepared = importer.prepare(self.vault, self.out)
        self.assertEqual(prepared['files'], [])
        self.assertIsNone(self.read('dates.json')['dates'][0]['choice'])
        self.assertTrue(prepared['scanned']['pending'])

    def test_quoted_duplicate_conflicting_impossible_dates_and_omission(self):
        path = self.vault / 'Prayer/Requests/Al.md'
        path.write_text(path.read_text().replace('answered: 2026-08-01', 'answered: "2026-08-01"\nanswered: 2026-08-01')
                        .replace('created: 2026-07-04', 'created: 2026-02-30'))
        prepared = self.review()
        self.assertEqual(next(r for r in prepared['scanned']['requests'] if r['label'] == 'Al')['created'], '2026-09-17')
        path.write_text(path.read_text().replace('answered: "2026-08-01"', 'answered: "2026-08-02"'))
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        conflict = next(r for r in self.read('dates.json')['dates'] if r['field'] == 'answered')
        self.assertEqual(conflict['raw'], ['2026-08-02', '2026-08-01'])
        dates = self.read('dates.json')
        next(r for r in dates['dates'] if r['field'] == 'answered')['choice'] = ''
        importer.write_json(self.out / 'dates.json', dates)
        prepared = importer.prepare(self.vault, self.out)
        self.assertFalse(prepared['scanned']['pending'])
        self.assertIsNone(next(r for r in prepared['scanned']['requests'] if r['label'] == 'Al')['answeredOn'])

    def test_quoted_scalars_inline_comments_and_nullable_person_link(self):
        self.assertEqual(importer.scalar('"2026-09-17" # a comment'), '2026-09-17')
        self.assertEqual(importer.scalar("'2026-09-17' # a comment"), '2026-09-17')
        self.assertEqual(importer.scalar('"Name # within quotes"'), 'Name # within quotes')
        self.review()
        names = self.read('names.json')
        row = next(r for r in names['names'] if r['name'] == 'Al')
        row['personUID'] = None
        importer.write_json(self.out / 'names.json', names)
        al = next(o for o in self.ops(importer.prepare(self.vault, self.out)) if o['op'] == 'importPrayer' and o['label'] == 'Al')
        self.assertEqual(al['subject'], dict(kind='person', personUID=None, personName='Althea'))

    def test_undated_update_and_bad_journal_day_require_review(self):
        path = self.vault / 'Prayer/Requests/River wisdom.md'
        path.write_text(path.read_text() + '\n## Updates\nAn undated synthetic development.\n')
        path = self.vault / 'Journals/2026/2026-02-30.md'
        path.write_text('```prayer\nhand: []\n```\n')
        prepared = importer.prepare(self.vault, self.out, dry_run=True)
        keys = {d['field'] for d in self.read('dates.json')['dates']}
        self.assertIn('update/0001/on', keys)
        self.assertIn('journalDay', keys)
        self.assertEqual(prepared['files'], [])

    def test_no_substring_resolution_ambiguous_titles_and_wikilinks(self):
        path = self.vault / 'Journals/2026/2026-07-05.md'
        path.write_text('```prayer\nfolder: Prayer/Requests/Missing\nhand: ["Ari- recovery", "Ari", "[[Prayer/Requests/Al|a nickname]]"]\n```\n')
        day = next(d for d in importer.scan(self.vault)['days'] if d['on'] == '2026-07-05')
        self.assertIsNone(day['entries'][0]['prayerUID'])
        self.assertIsNone(day['entries'][1]['prayerUID'])
        self.assertIsNotNone(day['entries'][2]['prayerUID'])
        self.assertEqual(importer.inline_list('["Title, with comma", \'Other title\', [[Al|A]] ]'),
                         ['Title, with comma', 'Other title', '[[Al|A]]'])

    def test_fully_qualified_current_link_in_old_fence_counts_current(self):
        path = self.vault / 'Journals/2026/2026-07-05.md'
        path.write_text('```prayer\nfolder: ' + importer.REQUEST_ROOTS[1] + '\nhand:\n  - [[Prayer/Requests/Al]]\n```\n')
        scanned = importer.scan(self.vault)
        self.assertEqual(scanned['counts']['oldFolderItems'], 4)

    def test_multiple_hand_fences_same_day_keep_raw_order_and_empty_fences(self):
        path = self.vault / 'Journals/2026/2026-06-15.md'
        path.write_text(path.read_text() + '\n```prayer\nhand: ["Al", "Me- patience"]\n```\n\n```prayer\n```\n')
        day = importer.scan(self.vault)['days'][0]
        self.assertEqual([e['label'] for e in day['entries']], ['Ari- recovery', 'Missing historical title', 'Al', 'Me- patience'])
        self.assertEqual(len(day['rawEntries']), 6)
        self.assertEqual(len(day['blocks']), 3)
        self.assertEqual(day['blocks'][-1]['text'], '')

    def test_no_vault_writes_or_execution_or_other_collections(self):
        other = self.vault / 'Church Area/People/forbidden.md'
        other.parent.mkdir(parents=True)
        other.write_text('No person note is permitted in lane six.')
        outside = self.vault / 'outside.md'
        outside.write_text('Not an allowed source.')
        before = self.snapshot()
        with mock.patch.object(Path, 'open', autospec=True, side_effect=Path.open) as opened:
            prepared = self.review()
            for call in opened.call_args_list:
                if call.args[0].is_relative_to(self.vault):
                    self.assertNotIn(call.args[0], (other, outside))
                    mode = call.args[1] if len(call.args) > 1 else call.kwargs.get('mode', 'r')
                    self.assertFalse(any(c in mode for c in 'wax+'))
        self.apply(prepared)
        self.assertEqual(self.snapshot(), before)

    def test_symlink_escapes_and_cycles_fail_before_opening_target(self):
        target = self.root / 'private.md'
        target.write_text('Must not read this.')
        link = self.vault / 'Prayer/Requests/escape.md'
        link.symlink_to(target)
        with self.assertRaisesRegex(ValueError, 'Symlink leaves'):
            importer.scan(self.vault)
        link.unlink()
        hidden = self.vault / 'Prayer/Requests/.escape.md'
        hidden.symlink_to(target)
        with self.assertRaisesRegex(ValueError, 'Symlink leaves'):
            importer.scan(self.vault)
        hidden.unlink()
        (self.vault / 'Journals/escape').symlink_to(self.root, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'Symlink leaves'):
            importer.scan(self.vault)
        (self.vault / 'Journals/escape').unlink()
        (self.vault / 'Prayer/Requests/cycle').symlink_to(self.vault / 'Prayer/Requests', target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'Symlink cycle'):
            importer.scan(self.vault)

    def test_root_symlink_and_output_inside_vault_rejected(self):
        with self.assertRaisesRegex(ValueError, 'outside the vault'):
            importer.prepare(self.vault, self.vault / 'output', dry_run=True)
        shutil.rmtree(self.vault / 'Prayer/Requests')
        (self.vault / 'Prayer/Requests').symlink_to(self.root, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'Symlink leaves'):
            importer.scan(self.vault)

    def test_review_files_output_symlinks_and_bad_block_paths_rejected(self):
        importer.prepare(self.vault, self.out, dry_run=True)
        names = self.out / 'names.json'
        names.unlink()
        names.symlink_to(self.vault / 'Prayer/Requests/Al.md')
        with self.assertRaisesRegex(ValueError, 'outside the vault'):
            importer.prepare(self.vault, self.out)
        names.unlink()
        output = self.out / 'report.md'
        output.unlink()
        output.symlink_to(self.vault / 'Prayer/Requests/Al.md')
        with self.assertRaisesRegex(ValueError, 'must not be a symlink'):
            importer.prepare(self.vault, self.out, dry_run=True)
        with self.assertRaisesRegex(ValueError, 'Outside the prayer import roots'):
            importer.hand_block('folder: Church Area/People\nhand: ["Al"]')

    def test_review_inputs_fail_clearly_on_duplicate_or_malformed_decisions(self):
        for names in ([], {'names': 'bad'}, {'names': [{}]}, {'names': [{'paths': 'bad'}]}):
            with self.subTest(names=names), self.assertRaises(ValueError):
                importer.scan(self.vault, names=names)
        row = dict(sourcePath='Prayer/Requests/Al.md', field='created', raw='bad', choice=None)
        for dates in ([], {'dates': 'bad'}, {'dates': [{}]}, {'dates': [row, row]}):
            with self.subTest(dates=dates), self.assertRaises(ValueError):
                importer.scan(self.vault, dates=dates)

    def test_allowlist_is_exactly_unchanged(self):
        # Read only module source, so no vault/data defaults can be opened.
        import ast
        tree = ast.parse((REPO / 'server/vault.py').read_text())
        assignment = next(n for n in tree.body if isinstance(n, ast.Assign) and any(isinstance(t, ast.Name) and t.id == 'COLLECTIONS' for t in n.targets))
        self.assertEqual(ast.literal_eval(assignment.value), [
            ('04 Research', 'research', 'mine'), ('05 Lessons', 'lesson', 'mine'), ('07 Notebooks', 'notebook', 'mine'),
            ('90 Inbox/migrated-bible-on-topics', 'note', 'mine'), ('00 Index/Topics', 'topic', 'mine'),
            ('02 Reference', 'reference', 'mine'), ('06 Media', 'sermon', 'sermon'), ('03 Books', 'book', 'book')])

    def test_rerun_idempotence_changed_sources_offered_not_overwritten(self):
        prepared = self.review()
        self.assertEqual(self.apply(prepared)['status'], 'done')
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['files'], [])
        self.assertGreater(rerun['skipped'], 0)
        path = self.vault / 'Prayer/Requests/Al.md'
        path.write_text(path.read_text().replace('A synthetic request', 'A changed synthetic request'))
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['files'], [])
        self.assertEqual(len(rerun['revisions']), 1)
        candidate = self.read('revisions.json')[0]
        self.assertNotEqual(candidate['previousHash'], candidate['contentHash'])
        self.assertEqual(candidate['ops'][0]['op'], 'importPrayer')
        self.assertEqual(self.apply(rerun)['status'], 'done')
        self.assertEqual(len(json.loads((self.root / 'fake.json').read_text())['calls']), 2)

    def test_journal_prose_change_is_ignored_but_hand_change_is_offered(self):
        prepared = self.review()
        self.apply(prepared)
        path = self.vault / 'Journals/2026/2026-06-15.md'
        path.write_text('A new general journal sentence.\n' + path.read_text())
        self.assertEqual(importer.prepare(self.vault, self.out)['revisions'], [])
        path.write_text(path.read_text().replace('Missing historical title', 'Changed historical title'))
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(len(rerun['revisions']), 1)
        self.assertEqual(rerun['revisions'][0]['ops'][0]['op'], 'importPrayerHand')

    def test_prepend_update_on_a_new_day_keeps_earlier_update_identities(self):
        prepared = self.review()
        self.apply(prepared)
        path = self.vault / 'Prayer/Requests/Ari- recovery.md'
        path.write_text(path.read_text().replace('## Updates', '## Updates\n- **2026-08-12** — A new synthetic update.'))
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['revisions'], [])
        ops = self.ops(rerun)
        self.assertEqual([o['op'] for o in ops], ['importPrayerUpdate', 'recordImportItem'])
        self.assertEqual(ops[0]['on'], '2026-08-12')

    def write_same_day_updates(self, texts):
        path = self.vault / 'Prayer/Requests/Ari- recovery.md'
        body = path.read_text().split('## Updates', 1)[0]
        path.write_text(body + '## Updates\n' + '\n'.join('- **2026-07-02** — ' + text for text in texts)
                        + '\n\n## Answer\n')

    def test_same_day_prepend_keeps_accepted_identity_and_imports_only_new_update(self):
        self.write_same_day_updates(['Synthetic update A.'])
        prepared = self.review()
        original = next(o for o in self.ops(prepared) if o['op'] == 'importPrayerUpdate')
        self.assertEqual(self.apply(prepared)['status'], 'done')
        self.write_same_day_updates(['Synthetic update B.', 'Synthetic update A.'])
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['revisions'], [])
        ops = self.ops(rerun)
        self.assertEqual([o['op'] for o in ops], ['importPrayerUpdate', 'recordImportItem'])
        self.assertEqual(ops[0]['text'], 'Synthetic update B.')
        self.assertNotEqual(ops[0]['uid'], original['uid'])
        self.assertEqual(ops[0]['source']['fragmentKey'], 'update/2026-07-02/0002')
        self.assertEqual(self.apply(rerun)['status'], 'done')
        self.assertEqual(importer.prepare(self.vault, self.out)['files'], [])
        updates = [r for r in json.loads((self.root / 'fake.json').read_text())['records'].values()
                   if r['op'] == 'importPrayerUpdate']
        self.assertEqual(len(updates), 2)
        self.assertEqual(next(r for r in updates if r['text'] == original['text'])['uid'], original['uid'])

    def test_same_day_reorder_and_duplicates_keep_assigned_identities(self):
        self.write_same_day_updates(['Synthetic update A.', 'Synthetic update B.', 'Synthetic update A.'])
        prepared = self.review()
        original = {o['uid']: o['text'] for o in self.ops(prepared) if o['op'] == 'importPrayerUpdate'}
        self.assertEqual(len(original), 3)
        self.assertEqual(self.apply(prepared)['status'], 'done')
        self.write_same_day_updates(['Synthetic update B.', 'Synthetic update A.', 'Synthetic update A.'])
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['revisions'], [])
        self.assertEqual(rerun['files'], [])
        saved = json.loads((self.root / 'fake.json').read_text())['records']
        self.assertEqual({uid: saved[uid]['text'] for uid in original}, original)

    def test_same_day_edit_or_removal_holds_all_updates_for_reconciliation(self):
        self.write_same_day_updates(['Synthetic update A.', 'Synthetic update B.'])
        prepared = self.review()
        self.apply(prepared)
        for texts in (['New update C.', 'Edited update A.', 'Synthetic update B.'],
                      ['New update C.', 'Synthetic update B.']):
            with self.subTest(texts=texts):
                self.write_same_day_updates(texts)
                rerun = importer.prepare(self.vault, self.out)
                self.assertFalse(any(o['op'] == 'importPrayerUpdate' for o in self.ops(rerun)))
                self.assertEqual(len(rerun['revisions']), 1)
                held = rerun['revisions'][0]
                self.assertEqual((held['reason'], held['on']), ('reconcile-day-updates', '2026-07-02'))
                self.assertEqual(len(held['previousItems']), 2)
                self.assertEqual([o['text'] for o in held['updates']], texts)
                self.assertNotIn('ops', held)

    def test_same_day_prepend_after_partial_mutation_or_rename_keeps_identity(self):
        self.write_same_day_updates(['Synthetic update A.'])
        prepared = self.review()
        original = next(o for o in self.ops(prepared) if o['op'] == 'importPrayerUpdate')
        stop = self.ops(prepared).index(original) + 2  # Fail its following repair op.
        self.assertEqual(self.apply(prepared, PRAYER_FAKE_STOP_AT=str(stop))['status'], 'stopped')
        self.write_same_day_updates(['Synthetic update B.', 'Synthetic update A.'])
        old = original['source']['sourcePath']
        new = 'Prayer/Requests/Ari- renamed.md'
        (self.vault / old).rename(self.vault / new)
        names = self.read('names.json')
        names['requestPathAliases'][new] = old
        importer.write_json(self.out / 'names.json', names)
        rerun = importer.prepare(self.vault, self.out)
        children = [o for o in self.ops(rerun) if o['op'] == 'importPrayerUpdate' and o['on'] == original['on']]
        self.assertEqual([o['text'] for o in children], ['Synthetic update B.'])
        self.assertEqual(children[0]['source']['fragmentKey'], 'update/2026-07-02/0002')
        self.assertTrue(any(o['op'] == 'recordImportItem' and o['recordUID'] == original['uid']
                            for o in self.ops(rerun)))

    def test_same_day_changes_without_local_receipts_refuse_before_any_mutation(self):
        self.write_same_day_updates(['Synthetic update A.', 'Synthetic update B.'])
        prepared = self.review()
        self.apply(prepared)
        before = json.loads((self.root / 'fake.json').read_text())
        (self.out / 'receipts.json').unlink()
        for texts in (['New update C.', 'Synthetic update A.', 'Synthetic update B.'],
                      ['Synthetic update B.', 'Synthetic update A.']):
            with self.subTest(texts=texts):
                self.write_same_day_updates(texts)
                outcome = self.apply(importer.prepare(self.vault, self.out))
                self.assertEqual((outcome['status'], outcome['phase']), ('stopped', 'check'))
                after = json.loads((self.root / 'fake.json').read_text())
                self.assertEqual(after['records'], before['records'])
                self.assertEqual(after['imports'], before['imports'])
                self.assertEqual(after['applied'], before['applied'])

    def test_stopped_batch_exit_zero_resumes_mutation_without_tracker(self):
        prepared = self.review()
        original_count = len(self.ops(prepared))
        stopped = self.apply(prepared, PRAYER_FAKE_STOP_AT='2')
        self.assertEqual((stopped['status'], stopped['confirmed']), ('stopped', 1))
        state = self.read('receipts.json')
        self.assertEqual(len(state['confirmed']), 1)
        self.assertEqual(state['items'], {})
        remaining = importer.prepare(self.vault, self.out)
        self.assertEqual(self.ops(remaining)[0]['op'], 'recordImportItem')
        self.assertEqual(self.apply(remaining)['status'], 'done')
        self.assertEqual(importer.prepare(self.vault, self.out)['files'], [])
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(len(fake['applied']), original_count)
        first = fake['calls'][1]['ops'][0]
        self.assertEqual(fake['applied'].count(first), 1)

    def test_changed_source_after_saved_mutation_before_tracker_is_revision(self):
        prepared = self.review()
        first = self.ops(prepared)[0]
        self.assertEqual(self.apply(prepared, PRAYER_FAKE_STOP_AT='2')['status'], 'stopped')
        path = self.vault / first['source']['sourcePath']
        path.write_text(path.read_text().replace(first['body'], first['body'] + '\n\nA changed paragraph.'))
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(len(rerun['revisions']), 1)
        self.assertEqual(rerun['revisions'][0]['recordUID'], first['uid'])
        self.assertFalse(any(op.get('uid') == first['uid'] for op in self.ops(rerun)))

    def test_lost_receipts_replay_stable_ids_and_skip_app_confirmed_records(self):
        prepared = self.review()
        self.apply(prepared)
        initial = json.loads((self.root / 'fake.json').read_text())['applied']
        (self.out / 'receipts.json').unlink()
        replay = importer.prepare(self.vault, self.out)
        self.assertEqual(self.ops(replay), initial)
        self.assertEqual(self.apply(replay)['status'], 'done')
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(fake['applied'], initial)
        self.assertEqual(importer.prepare(self.vault, self.out)['files'], [])

    def test_atomic_provenance_survives_failed_tracker_lost_receipts_and_wol_edit(self):
        prepared = self.review()
        first = self.ops(prepared)[0]
        self.assertEqual(self.apply(prepared, PRAYER_FAKE_STOP_AT='2')['confirmed'], 1)
        fake_path = self.root / 'fake.json'
        fake = json.loads(fake_path.read_text())
        accepted = dict(fake['imports'][first['uid']])
        self.assertEqual(accepted['contentHash'], first['source']['contentHash'])
        imported_base = accepted['lastImportedRevisionUID']
        self.assertTrue(imported_base)
        fake['records'][first['uid']].update(body='New words written in WoL.', revisionUID='wol-edit-fixture')
        importer.write_json(fake_path, fake)
        (self.out / 'receipts.json').unlink()
        path = self.vault / first['source']['sourcePath']
        original = path.read_text()
        path.write_text(original.replace(first['body'], 'Different Obsidian writing.'))
        changed = importer.prepare(self.vault, self.out)
        outcome = self.apply(changed)
        self.assertEqual((outcome['status'], outcome['phase']), ('stopped', 'check'))
        report = sorted((self.out / 'receipts').glob('*.json'))[-1]
        self.assertIn(imported_base, json.loads(report.read_text())['problems'][0])
        self.assertFalse((self.out / 'receipts.json').exists())
        # Replaying the original repairs the local receipts without replacing the WoL head.
        path.write_text(original)
        self.assertEqual(self.apply(importer.prepare(self.vault, self.out))['status'], 'done')
        fake = json.loads(fake_path.read_text())
        self.assertEqual(fake['records'][first['uid']]['body'], 'New words written in WoL.')
        self.assertEqual(fake['records'][first['uid']]['revisionUID'], 'wol-edit-fixture')
        self.assertEqual(fake['imports'][first['uid']], accepted)
        tracker = next(o for o in self.ops(prepared) if o['op'] == 'recordImportItem')
        self.assertEqual(fake['applied'].count(first), 1)
        self.assertEqual(fake['applied'].count(tracker), 1)

    def test_record_import_item_repair_is_idempotent_and_rejects_unaccepted_hash(self):
        prepared = self.review()
        tracker = self.ops(prepared)[1]
        self.assertEqual(self.apply(prepared, PRAYER_FAKE_STOP_AT='2')['confirmed'], 1)
        fake_path = self.root / 'fake.json'
        accepted = json.loads(fake_path.read_text())['imports'][tracker['recordUID']]
        repair_path = self.out / 'repair.ops.json'
        importer.write_json(repair_path, dict(ops=[tracker]))
        repair = dict(prepared, files=[repair_path])
        for _ in range(2):
            self.assertEqual(self.apply(repair)['status'], 'done')
            fake = json.loads(fake_path.read_text())
            self.assertEqual(fake['imports'][tracker['recordUID']], accepted)
            self.assertEqual(fake['applied'].count(tracker), 1)
        importer.write_json(repair_path, dict(ops=[dict(tracker, contentHash='0' * 64)]))
        rejected = self.apply(repair)
        self.assertEqual((rejected['status'], rejected['phase']), ('stopped', 'check'))
        self.assertEqual(json.loads(fake_path.read_text())['imports'][tracker['recordUID']], accepted)

    def test_removed_source_never_emits_a_delete_or_recreates_confirmed_record(self):
        prepared = self.review()
        self.apply(prepared)
        path = self.vault / 'Prayer/Requests/Al.md'
        original = path.read_text()
        path.unlink()
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['files'], [])  # The changed hand is only a revision candidate.
        path.write_text(original)
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(rerun['files'], [])
        self.assertFalse(rerun['scanned']['pending'])

    def test_reports_require_all_indexed_outcomes_and_correct_phase(self):
        ops = [{'op': 'importPrayer'}, {'op': 'recordImportItem'}]
        good = dict(ran=True, dry_run=False, problems=[], results=[dict(index=i, op=o['op'], status='did') for i, o in enumerate(ops, 1)])
        self.assertTrue(importer.verified_results(good, ops, False)[1])
        self.assertTrue(importer.verified_results(dict(good, results=[dict(r, status='skip') for r in good['results']]), ops, False)[1])
        for bad in (dict(status='done'), dict(good, results=good['results'][:1]), dict(good, results=good['results'] * 2),
                    dict(good, results=[dict(good['results'][0], index=True)]), dict(good, ran=False), dict(good, dry_run=True),
                    dict(good, problems=['refused']), dict(good, results=[dict(r, op='different') for r in good['results']])):
            with self.subTest(report=bad):
                self.assertFalse(importer.verified_results(bad, ops, False)[1])
        self.assertEqual(len(importer.verified_results(dict(good, results=good['results'][:1]), ops, False)[0]), 1)

    def test_apply_check_only_saves_no_confirmation_and_check_failure_never_applies(self):
        prepared = self.review()
        with mock.patch.dict(os.environ, {'PRAYER_FAKE_WOL_STATE': str(self.root / 'fake.json')}):
            checked = importer.apply_batches(prepared, 'fake', dry_run=True, runner=self.runner)
        self.assertEqual(checked['status'], 'checked')
        self.assertFalse((self.out / 'receipts.json').exists())
        self.assertTrue(importer.prepare(self.vault, self.out)['files'])
        bad_runner = mock.Mock(return_value=subprocess.CompletedProcess([], 0, json.dumps(dict(status='checked')), ''))
        self.assertEqual(importer.apply_batches(prepared, 'fake', runner=bad_runner)['status'], 'stopped')
        self.assertEqual(bad_runner.call_count, 1)

    def test_waiting_invalid_json_transport_failure_and_nonzero_exit_stop(self):
        prepared = self.review()
        for output, code in ((json.dumps(dict(status='waiting')), 0), ('not json', 0)):
            runner = mock.Mock(return_value=subprocess.CompletedProcess([], code, output, ''))
            self.assertEqual(importer.apply_batches(prepared, 'fake', runner=runner)['status'], 'stopped')
            self.assertEqual(runner.call_count, 1)
        runner = mock.Mock(side_effect=subprocess.TimeoutExpired('fake', 90))
        self.assertEqual(importer.apply_batches(prepared, 'fake', runner=runner)['status'], 'stopped')
        ops = self.ops(prepared)
        report = dict(ran=False, dry_run=True, results=[dict(index=i, op=o['op'], status='would') for i, o in enumerate(ops, 1)], problems=[])
        runner = mock.Mock(return_value=subprocess.CompletedProcess([], 1, json.dumps(report), ''))
        self.assertEqual(importer.apply_batches(prepared, 'fake', runner=runner)['status'], 'stopped')
        self.assertEqual(runner.call_count, 1)

    def test_batch_limit_dependency_order_and_no_next_batch_after_failure(self):
        shutil.rmtree(self.vault)
        requests = self.vault / 'Prayer/Requests'
        requests.mkdir(parents=True)
        for i in range(252):
            (requests / f'Example{i}- synthetic.md').write_text('---\ntype: prayer\n---\nA made-up request.\n')
        prepared = self.review()
        self.assertEqual([len(json.loads(p.read_text())['ops']) for p in prepared['files']], [500, 4])
        self.assertEqual(self.apply(prepared, PRAYER_FAKE_STOP_AT='500')['status'], 'stopped')
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(len(fake['calls']), 2)
        rerun = importer.prepare(self.vault, self.out)
        self.assertEqual(len(self.ops(rerun)), 5)
        self.assertEqual(self.apply(rerun)['status'], 'done')

    def test_dependent_check_only_batches_assume_earlier_uids_without_saving(self):
        shutil.rmtree(self.vault)
        requests = self.vault / 'Prayer/Requests'
        requests.mkdir(parents=True)
        for i in range(251):
            (requests / f'Example{i:03d}- synthetic.md').write_text('---\ntype: prayer\n---\nA made-up request.\n')
        first_path = requests / 'Example000- synthetic.md'
        first_path.write_text(first_path.read_text() + '\n## Updates\n- **2026-07-02** — A dependent update.\n')
        prepared = self.review()
        batches = [json.loads(p.read_text()) for p in prepared['files']]
        self.assertEqual([len(b['ops']) for b in batches], [500, 4])
        self.assertNotIn('assumeUIDs', batches[0])
        earlier = {op['uid'] for op in batches[0]['ops'] if op['op'] != 'recordImportItem'}
        self.assertEqual(set(batches[1]['assumeUIDs']), earlier)
        child = next(o for o in batches[1]['ops'] if o['op'] == 'importPrayerUpdate')
        self.assertIn(child['prayerUID'], earlier)
        with mock.patch.dict(os.environ, {'PRAYER_FAKE_WOL_STATE': str(self.root / 'fake.json')}):
            checked = importer.apply_batches(prepared, 'fake', dry_run=True, runner=self.runner)
        self.assertEqual(checked['status'], 'checked')
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(len(fake['calls']), 2)
        self.assertTrue(all(c['check'] for c in fake['calls']))
        self.assertEqual((fake['records'], fake['imports'], fake['applied']), ({}, {}, []))
        self.assertFalse((self.out / 'receipts.json').exists())
        # The hint cannot authorize a real mutation or fill a missing native parent.
        only_second = dict(prepared, files=prepared['files'][1:])
        stopped = self.apply(only_second)
        self.assertEqual((stopped['status'], stopped['phase']), ('stopped', 'apply'))
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual((fake['records'], fake['imports'], fake['applied']), ({}, {}, []))
        # Applying the full dependency-ordered import works and makes all parents.
        self.assertEqual(self.apply(importer.prepare(self.vault, self.out))['status'], 'done')
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(fake['records'][child['uid']]['prayerUID'], child['prayerUID'])

    def test_missing_dependency_without_assume_uids_is_refused_in_check(self):
        prepared = self.review()
        child = next(o for o in self.ops(prepared) if o['op'] == 'importPrayerUpdate')
        pair = importer.import_pair({k: v for k, v in child.items() if k != 'source'},
                                    child['source']['sourcePath'], child['source']['fragmentKey'])
        importer.write_json(prepared['files'][0], dict(ops=pair))
        self.assertEqual(self.apply(prepared)['phase'], 'check')
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual(fake['records'], {})
        self.assertEqual(len(fake['calls']), 1)

    def test_assumed_uid_cannot_supply_accepted_provenance_to_tracker(self):
        prepared = self.review()
        tracker = self.ops(prepared)[1]
        importer.write_json(prepared['files'][0], dict(ops=[tracker], assumeUIDs=[tracker['recordUID']]))
        with mock.patch.dict(os.environ, {'PRAYER_FAKE_WOL_STATE': str(self.root / 'fake.json')}):
            checked = importer.apply_batches(prepared, 'fake', dry_run=True, runner=self.runner)
        self.assertEqual((checked['status'], checked['phase']), ('stopped', 'check'))
        fake = json.loads((self.root / 'fake.json').read_text())
        self.assertEqual((fake['records'], fake['imports'], fake['applied']), ({}, {}, []))
        self.assertFalse((self.out / 'receipts.json').exists())

    def test_cli_needs_review_and_fake_wol_json_transport(self):
        script = REPO / 'scripts/import_prayer.py'
        base = [sys.executable, str(script), '--vault', str(self.vault), '--out', str(self.out)]
        dry = subprocess.run([*base, '--dry-run'], capture_output=True, text=True)
        self.assertEqual(dry.returncode, 0, dry.stderr)
        blocked = subprocess.run(base, capture_output=True, text=True)
        self.assertEqual(blocked.returncode, 1)
        self.assertEqual(json.loads(blocked.stdout)['status'], 'needs-review')
        self.review()
        fake = self.root / 'fake-wol'
        shutil.copyfile(FAKE_WOL, fake)
        fake.chmod(0o755)
        result = subprocess.run([*base, '--apply', '--wol', str(fake)], capture_output=True, text=True,
                                env={**os.environ, 'PRAYER_FAKE_WOL_STATE': str(self.root / 'fake.json')})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)['status'], 'done')


if __name__ == '__main__':
    unittest.main()
