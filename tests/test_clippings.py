import io
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

from server import cli, clippings, mcp
from server.cli import Problem
from server.native import native_home, write_book_study
from test_native_export import NATIVE
import test_store as fixture


def archive():
    return dict(version=1, collections=[dict(id='collection-a', title='Research', introduction='My introduction', rank=0, deleted_at=None),
                                        dict(id='collection-b', title='Removed', introduction='', rank=1, deleted_at='2026-10-13')],
                cards=[dict(id='card-b', collection_id='collection-a', rank=2, excerpt='Second invented paragraph', deleted_at=None,
                            source=dict(kind='article', resource='library:made-up', title='Invented Dictionary', author='A. Writer', place='Entry', key='ENTRY')),
                       dict(id='card-a', collection_id='collection-a', rank=0, excerpt='First invented paragraph', deleted_at=None,
                            source=dict(kind='anchor', resource='book:invented', title='Invented Work', place='Section 2',
                                        related=dict(book='Example', chapter=1, start=2, end=3))),
                       dict(id='gone', collection_id='collection-a', rank=1, excerpt='Removed excerpt', deleted_at='2026-10-13', source=dict(title='Invented Work'))],
                comments=[dict(id='r0', clipping_id='card-a', parent_id=None, comment='Original', created_at='2026-10-01'),
                          dict(id='r1', clipping_id='card-a', parent_id='r0', comment='From Mac', created_at='2026-10-02'),
                          dict(id='r2', clipping_id='card-a', parent_id='r0', comment='From iPad', created_at='2026-10-03')])


class ClippingsReadTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.home = Path(self.temp.name)
        write_book_study(self.home, {'clippings': archive()})

    def test_native_copy_keeps_sources_and_lists_live_collections(self):
        self.assertEqual(clippings.read(self.home), archive())
        self.assertEqual([(c['title'], c['cards']) for c in clippings.listing(self.home)['collections']], [('Research', 2)])
        self.assertEqual(len(clippings.listing(self.home, include_removed=True)['collections']), 2)

    def test_order_comments_and_markdown_attribution(self):
        result = clippings.listing(self.home, 'Research')
        self.assertEqual([c['id'] for c in result['cards']], ['card-a', 'card-b'])
        self.assertTrue(result['cards'][0]['comment_conflict'])
        self.assertEqual(result['cards'][0]['comment_revision'], 'r2')
        self.assertEqual({r['comment'] for r in result['cards'][0]['comment_versions']}, {'From Mac', 'From iPad'})
        self.assertIn('— Invented Dictionary · A. Writer, Entry', result['markdown'])
        self.assertIn('Related passage: Example 1:2–3', result['markdown'])
        self.assertIn('From Mac', result['markdown']); self.assertIn('From iPad', result['markdown'])
        self.assertNotIn('Removed excerpt', result['markdown'])

    def test_content_qualified_card_ids_keep_comment_ownership_in_cli_reads(self):
        value = archive()
        # An offline device first keeps Zebra. A later device brings Apple with
        # the same supplied origin; their full captured IDs are already distinct.
        original = dict(value['cards'][0], id='shared~' + 'a' * 64, excerpt='Zebra')
        incoming = dict(original, id='shared~' + 'b' * 64, excerpt='Apple', rank=-1)
        value['cards'] = [original, incoming]
        value['comments'] = [dict(id='z-comment', clipping_id=original['id'], parent_id=None,
                                  comment='Zebra writing', created_at='2026-10-14'),
                             dict(id='a-comment', clipping_id=incoming['id'], parent_id=None,
                                  comment='Apple writing', created_at='2026-10-14')]
        write_book_study(self.home, {'clippings': value})
        cards = clippings.listing(self.home, 'Research')['cards']
        self.assertEqual([(c['excerpt'], c['comment']) for c in cards], [('Apple', 'Apple writing'), ('Zebra', 'Zebra writing')])
        self.assertEqual({c['id'] for c in cards}, {original['id'], incoming['id']})

    def test_paging_and_trash_are_explicit(self):
        first = clippings.listing(self.home, 'collection-a', limit=1)
        self.assertEqual(first['total'], 2); self.assertEqual(first['next_offset'], 1)
        last = clippings.listing(self.home, 'collection-a', limit=1, offset=1)
        self.assertEqual(last['cards'][0]['id'], 'card-b'); self.assertIsNone(last['next_offset'])
        self.assertEqual(clippings.listing(self.home, 'collection-a', include_removed=True)['total'], 3)
        with self.assertRaises(Problem):
            clippings.listing(self.home, 'Removed')
        self.assertEqual(clippings.listing(self.home, 'Removed', include_removed=True)['collection']['id'], 'collection-b')
        for invalid in (0, 201, True):
            with self.assertRaises(Problem): clippings.listing(self.home, limit=invalid)

    def test_ambiguous_names_are_refused_and_no_data_is_changed(self):
        value = archive(); value['collections'][1]['title'] = 'Research'; value['collections'][1]['deleted_at'] = None
        (self.home / clippings.FILE).write_text(json.dumps(value))
        before = (self.home / clippings.FILE).read_bytes()
        with self.assertRaisesRegex(Problem, 'ambiguous'): clippings.listing(self.home, 'Research')
        self.assertEqual((self.home / clippings.FILE).read_bytes(), before)

    def test_bad_comment_graph_and_missing_parent_refuse(self):
        value = archive(); value['comments'][0]['parent_id'] = 'r1'
        (self.home / clippings.FILE).write_text(json.dumps(value))
        with self.assertRaisesRegex(Problem, 'cyclic'): clippings.read(self.home)
        value['comments'][0]['parent_id'] = 'missing'
        (self.home / clippings.FILE).write_text(json.dumps(value))
        with self.assertRaisesRegex(Problem, 'missing'): clippings.read(self.home)

    def test_absent_clippings_are_an_empty_shelf_and_refresh_clears_old_data(self):
        write_book_study(self.home, {})
        self.assertEqual(clippings.listing(self.home)['collections'], [])


class ClippingsCliTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_current_cache_marker_missing_clippings_sidecar_refreshes_on_upgrade(self):
        path = self.root / 'Native/Archive/study.json'
        path.parent.mkdir(parents=True)
        data = json.loads(NATIVE.read_text())
        data['clippings'] = archive()
        path.write_text(json.dumps(data))
        cache, inbox = self.root / 'cache', self.root / 'inbox'
        home = native_home(path, cache, self.source, inbox, self.root / 'no-reference')
        stamp = (cache / 'built-from').read_text()
        (home / clippings.FILE).unlink()  # Older MCP built all its known sidecars, with this marker.
        self.assertEqual(native_home(path, cache, self.source, inbox, self.root / 'no-reference'), home)
        self.assertEqual((cache / 'built-from').read_text(), stamp)
        self.assertEqual(clippings.listing(home, 'Research')['total'], 2)
        args = SimpleNamespace(collection='Research', include_removed=False, limit=100, offset=0)
        db = fixture.connect(home)
        try:
            self.assertEqual(cli.cmd_clippings(db, args, home)['cards'][0]['excerpt'], 'First invented paragraph')
        finally:
            db.close()

    def test_wol_and_mcp_read_the_same_source_records(self):
        write_book_study(self.root / 'data', {'clippings': archive()})
        args = SimpleNamespace(collection='Research', include_removed=False, limit=100, offset=0)
        result = cli.cmd_clippings(self.db, args, self.root / 'data')
        self.assertEqual(result['cards'][0]['source']['resource'], 'book:invented')
        with mock.patch.object(mcp, 'NATIVE', False):
            call = mcp.call_tool(self.root / 'data', 'clippings', {'collection': 'Research', 'limit': 1})
        self.assertFalse(call.get('isError', False), call)
        self.assertEqual(call['structuredContent']['cards'][0]['excerpt'], 'First invented paragraph')
        self.assertEqual(call['structuredContent']['next_offset'], 1)
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['--web', '--data-home', str(self.root / 'data'), 'clippings', 'Research', '--json'], out, err)
        self.assertEqual(code, 0, err.getvalue()); self.assertEqual(json.loads(out.getvalue())['total'], 2)


if __name__ == '__main__':
    unittest.main()
