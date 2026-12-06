import io
import json
import unittest
from contextlib import closing
from unittest import mock

import test_store as fixture
from server import cli, mcp, native, note_attachments
from server.store import connect
from test_native_export import NATIVE


class NoteAttachmentTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_offline_tail_collision_has_one_reserved_place_and_shared_removal_state(self):
        from copy import deepcopy
        row = deepcopy(json.loads(NATIVE.read_text())['note_attachments'][0])
        row.update(end_chapter=2, end_verse=2, end_verse_offset=20, tail_quote='Invented tail',
                   tail_context_after='', tail_source_hashes=[{'chapter': 2, 'hash': 'a' * 64}])
        row.update(id='first-tail', created_at='2026-10-29T11:00:00Z')
        longer = dict(row, id='longer-tail', created_at='2026-10-29T11:01:00Z',
                      end_verse=4, tail_quote='Longer invented tail')
        removed = dict(row, id='removed-copy', state_version=1, deleted_at='2026-10-29T12:00:00Z',
                       state_changed_at='2026-10-29T12:00:00Z', state_change_id='remove-short-tail')
        self.assertNotEqual(note_attachments.identity(row), note_attachments.identity(longer))
        resolved = note_attachments.resolved([row, longer, removed])
        self.assertEqual(len(resolved), 1)
        self.assertEqual(resolved[0]['id'], 'first-tail')
        self.assertEqual(resolved[0]['state_version'], 1)
        self.assertTrue(resolved[0]['deleted_at'])
        restored = dict(longer, deleted_at=None, state_version=2,
                        state_changed_at='2026-10-29T12:01:00Z', state_change_id='restore')
        for rows in ([row, removed, restored], [restored, removed, row]):
            found = note_attachments.resolved(rows)
            self.assertEqual(len(found), 1)
            self.assertEqual(found[0]['id'], 'first-tail')
            self.assertEqual(found[0]['end_verse'], 2)
            self.assertIsNone(found[0]['deleted_at'])
            self.assertEqual(found[0]['state_version'], 2)
        self.assertEqual(row['end_verse'], 2, 'Read resolution never mutates archived rows')
        self.assertEqual(longer['end_verse'], 4)

    def home(self, data=None):
        data = data or json.loads(NATIVE.read_text())
        self.archive = self.root / 'native/study.json'
        self.archive.parent.mkdir(exist_ok=True)
        self.archive.write_text(json.dumps(data))
        return native.native_home(self.archive, self.root / 'cache', self.source,
                                  inbox=self.root / 'inbox', reference=self.root / 'reference')

    def search(self, home, query):
        output = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'search', query, '--json'], output, io.StringIO()), 0)
        return json.loads(output.getvalue())

    def test_native_cache_keeps_attachments_and_search_finds_one_current_note(self):
        home = self.home()
        saved = note_attachments.load(home)
        self.assertEqual(len(saved), 1)
        self.assertEqual(saved[0]['start'], 4)
        result = self.search(home, 'Example 1:4')
        self.assertEqual(result['total'], 1)
        self.assertEqual(result['results'][0]['id'], saved[0]['note_id'])
        self.assertEqual(result['results'][0]['note_attachments'][0]['id'], saved[0]['id'])
        self.assertIn('Written natively, then edited', result['results'][0]['body'])
        self.assertEqual(sum(r['id'] == saved[0]['note_id'] for r in self.search(home, 'Example 1:1')['results']), 1)
        self.assertEqual(self.search(home, 'Example 1')['total'], 2, 'The existing sermon note and Bible note appear once each')

    def test_detach_restore_and_parent_trash(self):
        data = json.loads(NATIVE.read_text())
        row = data['note_attachments'][0]
        row['deleted_at'] = '2026-10-13T12:00:00Z'
        home = self.home(data)
        self.assertEqual(self.search(home, 'Example 1:4')['total'], 0)
        with closing(connect(home)) as db:
            payload = cli.with_books(db, home)
            self.assertEqual(len(note_attachments.read(payload, home, removed=True)['attachments']), 1)
        row['deleted_at'] = None
        home = self.home(data)
        self.assertEqual(self.search(home, 'Example 1:4')['total'], 1)
        data['notes'][0]['deleted_at'] = '2026-10-13T12:00:00Z'
        home = self.home(data)
        self.assertEqual(self.search(home, 'Example 1:4')['total'], 0)

    def test_book_note_attached_to_bible_and_resource_boundaries(self):
        data = json.loads(NATIVE.read_text())
        row = data['note_attachments'][0]
        row['note_id'] = data['sermon_study']['notes'][0]['id']
        home = self.home(data)
        result = self.search(home, 'Example 1:4')
        self.assertEqual(result['total'], 1)
        self.assertEqual(result['results'][0]['id'], row['note_id'])
        row['resource'] = 'commentary:made-up'
        home = self.home(data)
        self.assertEqual(self.search(home, 'Example 1:4')['total'], 0)

    def test_cli_and_mcp_read_ids_removed_places_and_current_words(self):
        home = self.home()
        output = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'attachments', '--passage', 'Example 1:4', '--json'], output, io.StringIO()), 0)
        result = json.loads(output.getvalue())
        self.assertEqual(len(result['attachments']), 1)
        self.assertIn('body', result['attachments'][0])
        # Exercise the connected MCP command route using a temporary data home.
        with mock.patch('server.native.native_home', return_value=home):
            response = mcp.call_tool(home, 'note_attachments', {'passage': 'Example 1:4'})
        self.assertFalse(response.get('isError', False), response)

    def test_disjoint_words_keep_two_places_and_remove_independently(self):
        data = json.loads(NATIVE.read_text())
        full = data['note_attachments'][0]
        text = full['quote']
        first = dict(full, id='first-words', quote='Grace', start_offset=0, end_offset=5,
                     context_before='', context_after=text[5:])
        offset = text.index('words')
        second = dict(full, id='second-words', quote='words', start_offset=offset, end_offset=offset + 5,
                      context_before=text[:offset], context_after=text[offset + 5:])
        data['note_attachments'] = [first, second, dict(first, id='synced-first-copy')]
        home = self.home(data)
        with closing(connect(home)) as db:
            found = note_attachments.read(cli.with_books(db, home), home)['attachments']
        self.assertEqual({row['quote'] for row in found}, {'Grace', 'words'})
        self.assertEqual(len(found), 2)
        result = self.search(home, 'Example 1:4')
        self.assertEqual(result['total'], 1)
        self.assertEqual(len(result['results'][0]['note_attachments']), 2)
        first['deleted_at'] = '2026-10-13T12:01:00Z'
        home = self.home(data)
        result = self.search(home, 'Example 1:4')
        self.assertEqual([row['quote'] for row in result['results'][0]['note_attachments']], ['words'])
        with closing(connect(home)) as db:
            removed = note_attachments.read(cli.with_books(db, home), home, removed=True)['attachments']
        self.assertEqual([row['quote'] for row in removed], ['Grace'])

    def test_late_initial_copy_stays_removed_and_late_removal_cannot_undo_restore(self):
        data = json.loads(NATIVE.read_text())
        removed = data['note_attachments'][0]
        late = dict(removed, id='late-initial', created_at='2099-10-13T12:00:00Z')
        removed.update(deleted_at='2026-10-13T12:01:00Z', state_version=1,
                       state_changed_at='2026-10-13T12:01:00Z', state_change_id='remove')
        data['note_attachments'] = [removed, late]
        home = self.home(data)
        self.assertEqual(self.search(home, 'Example 1:4')['total'], 0)
        with closing(connect(home)) as db:
            payload = cli.with_books(db, home)
            self.assertEqual(len(note_attachments.read(payload, home, removed=True)['attachments']), 1)
        late_removal = dict(removed, id='late-removal', state_changed_at='2099-10-13T12:01:00Z')
        removed.update(deleted_at=None, state_version=2, state_changed_at='2026-10-13T12:02:00Z', state_change_id='restore')
        data['note_attachments'].append(late_removal)
        home = self.home(data)
        result = self.search(home, 'Example 1:4')
        self.assertEqual(result['total'], 1)
        self.assertEqual([row['id'] for row in result['results'][0]['note_attachments']], [removed['id']])
        output = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'note', removed['note_id'], '--json'], output, io.StringIO()), 0)
        self.assertEqual([row['id'] for row in json.loads(output.getvalue())['note_attachments']], [removed['id']])
        self.assertEqual(note_attachments.resolved(data['note_attachments']),
                         note_attachments.resolved(list(reversed(data['note_attachments']))))

    def test_complete_anchor_identity_keeps_source_and_context(self):
        base = json.loads(NATIVE.read_text())['note_attachments'][0]
        rows = [base]
        for key, value in [('start_offset', 1), ('end_offset', 2), ('source_hash', 'different-source'),
                           ('quote', 'different words'), ('context_before', 'different before'), ('context_after', 'different after')]:
            rows.append(dict(base, id='different-' + key, **{key: value}))
        self.assertEqual(len(note_attachments.resolved(rows)), len(rows))

    def test_old_cache_without_attachment_sidecar_is_refreshed(self):
        home = self.home()
        (home / note_attachments.FILE).unlink()
        refreshed = native.native_home(self.archive, self.root / 'cache', self.source,
                                       inbox=self.root / 'inbox', reference=self.root / 'reference')
        self.assertEqual(len(note_attachments.load(refreshed)), 1)
