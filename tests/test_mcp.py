import json
import os
import subprocess
import sys
import unittest
from pathlib import Path
import test_store as fixture
from server.store import save_note

ROOT = Path(__file__).resolve().parents[1]
MODERN_META = {'io.modelcontextprotocol/protocolVersion': '2026-07-28', 'io.modelcontextprotocol/clientCapabilities': {},
               'io.modelcontextprotocol/clientInfo': {'name': 'test', 'version': '1'}}


class McpTests(unittest.TestCase):
    """Drive the real stdio server process with JSON-RPC lines, as an MCP client would."""
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def exchange(self, *messages):
        lines = '\n'.join(m if isinstance(m, str) else json.dumps(m) for m in messages) + '\n'
        done = subprocess.run([sys.executable, '-m', 'server.mcp', '--data-home', str(self.root / 'data')], input=lines,
                              capture_output=True, text=True, timeout=30, cwd=ROOT, env={**os.environ, 'PYTHONPATH': str(ROOT)})
        self.assertEqual(done.returncode, 0, done.stderr)
        replies = [json.loads(line) for line in done.stdout.splitlines()]
        self.assertTrue(all('\n' not in line for line in done.stdout.splitlines()))
        return replies

    def test_legacy_handshake_lists_and_calls_tools(self):
        replies = self.exchange(
            {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '2025-06-18', 'capabilities': {},
                                                                         'clientInfo': {'name': 'old', 'version': '1'}}},
            {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
            {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
            {'jsonrpc': '2.0', 'id': 3, 'method': 'tools/call', 'params': {'name': 'read_passage', 'arguments': {'reference': 'Example 1:3-4'}}},
            {'jsonrpc': '2.0', 'id': 4, 'method': 'ping'})
        self.assertEqual([r['id'] for r in replies], [1, 2, 3, 4])  # the notification got no reply
        self.assertEqual(replies[0]['result']['protocolVersion'], '2025-06-18')
        self.assertEqual(replies[0]['result']['capabilities'], {'tools': {'listChanged': False}})
        names = [t['name'] for t in replies[1]['result']['tools']]
        self.assertEqual(names[:3], ['study_status', 'read_passage', 'search_bible'])
        self.assertIn('propose_note', names)
        for tool in replies[1]['result']['tools']:
            self.assertEqual(tool['inputSchema']['type'], 'object')
        verses = replies[2]['result']['structuredContent']['chapters'][0]['verses']
        self.assertEqual(verses[0], {'verse': 3, 'text': None, 'missing': True})
        self.assertEqual(json.loads(replies[2]['result']['content'][0]['text']), replies[2]['result']['structuredContent'])
        self.assertNotIn('resultType', replies[2]['result'])
        self.assertEqual(replies[3]['result'], {})
        unknown = self.exchange({'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {'protocolVersion': '1999-01-01'}})
        self.assertEqual(unknown[0]['result']['protocolVersion'], '2025-11-25')

    def test_modern_requests_are_stateless_and_validated(self):
        replies = self.exchange(
            {'jsonrpc': '2.0', 'id': 'd', 'method': 'server/discover', 'params': {'_meta': MODERN_META}},
            {'jsonrpc': '2.0', 'id': 'l', 'method': 'tools/list', 'params': {'_meta': MODERN_META}},
            {'jsonrpc': '2.0', 'id': 'v', 'method': 'tools/list', 'params': {'_meta': {**MODERN_META, 'io.modelcontextprotocol/protocolVersion': '1900-01-01'}}},
            {'jsonrpc': '2.0', 'id': 'c', 'method': 'tools/list', 'params': {'_meta': {'io.modelcontextprotocol/protocolVersion': '2026-07-28'}}},
            {'jsonrpc': '2.0', 'id': 'u', 'method': 'tools/call', 'params': {'_meta': MODERN_META, 'name': 'delete_everything', 'arguments': {}}},
            {'jsonrpc': '2.0', 'id': 'm', 'method': 'resources/list', 'params': {'_meta': MODERN_META}},
            {'jsonrpc': '2.0', 'id': 'x', 'method': 'server/discover'})
        by = {r['id']: r for r in replies}
        discover = by['d']['result']
        self.assertEqual((discover['resultType'], discover['supportedVersions'], discover['capabilities']), ('complete', ['2026-07-28'], {'tools': {}}))
        self.assertEqual(discover['_meta']['io.modelcontextprotocol/serverInfo']['name'], 'words-of-life')
        self.assertIn('drafts', discover['instructions'])
        self.assertEqual(by['l']['result']['resultType'], 'complete')
        self.assertEqual(by['v']['error']['code'], -32022)
        self.assertEqual(by['v']['error']['data'], {'supported': ['2026-07-28', '2025-11-25', '2025-06-18', '2025-03-26', '2024-11-05'],
                                                    'requested': '1900-01-01'})
        self.assertEqual(by['c']['error']['code'], -32602)
        self.assertEqual(by['u']['error'], {'code': -32602, 'message': 'Unknown tool: delete_everything'})
        self.assertEqual(by['m']['error']['code'], -32601)
        self.assertEqual(by['x']['error']['code'], -32601)  # discover is a modern-only method

    def test_tool_errors_are_reported_to_the_model_and_bad_json_survives(self):
        call = lambda ident, name, arguments: {'jsonrpc': '2.0', 'id': ident, 'method': 'tools/call',
                                               'params': {'_meta': MODERN_META, 'name': name, 'arguments': arguments}}
        replies = self.exchange(
            'this is not json',
            call(1, 'read_passage', {}),
            call(2, 'read_passage', {'reference': 'Example 1:1', 'extra': 1}),
            call(3, 'search_bible', {'query': 'grace', 'offset': -1}),
            call(4, 'search_notes', {'kind': 'verse'}),
            call(5, 'read_passage', {'reference': 'not a reference'}),
            call(6, 'propose_note', {'reference': 'Example 1:1-2', 'words': 'phrase', 'body': 'x', 'model': 'm', 'request': 'r'}),
            call(7, 'propose_note', {'reference': 'Example 1:2', 'body': 'x', 'model': 'm', 'request': 'r', 'tags': 'one'}),
            [call(8, 'study_status', {}), {'jsonrpc': '2.0', 'method': 'notifications/cancelled'}])
        self.assertEqual(replies[0]['error']['code'], -32700)
        texts = [r['result']['content'][0]['text'] for r in replies[1:8]]
        self.assertTrue(all(r['result']['isError'] for r in replies[1:8]))
        self.assertEqual(texts[:4], ['Missing required argument: reference', 'Unknown argument: extra',
                                     'offset must be a whole number from 0', 'kind must be one of note, highlight'])
        self.assertIn('not a Bible reference', texts[4])
        self.assertIn('appear 2 times', texts[5])
        self.assertEqual(texts[6], 'tags must be a list of strings')
        self.assertEqual(replies[8][0]['result']['structuredContent']['notes'], 0)  # a batch reply, notification skipped

    def test_reads_change_nothing_and_proposals_only_make_drafts(self):
        note = save_note(self.db, {**self.anchor, 'end': 1, 'start_offset': 6, 'end_offset': 12, 'body': 'Mine'})
        counts = lambda: [self.db.execute(f'SELECT COUNT(*) FROM {t}').fetchone()[0] for t in ['notes', 'revisions', 'marks', 'drafts']]
        before = counts()
        call = lambda ident, name, arguments: {'jsonrpc': '2.0', 'id': ident, 'method': 'tools/call',
                                               'params': {'_meta': MODERN_META, 'name': name, 'arguments': arguments}}
        replies = self.exchange(call(1, 'search_notes', {'query': 'mine'}), call(2, 'get_note', {'id': note['id'][:8], 'history': True}),
                                call(3, 'export_study', {'passage': 'Example 1'}), call(4, 'list_notebooks', {}),
                                call(5, 'list_drafts', {'status': 'pending'}), call(6, 'search_bible', {'query': '"of grace"'}))
        self.assertEqual(counts(), before)
        self.assertEqual(replies[0]['result']['structuredContent']['results'][0]['id'], note['id'])
        self.assertEqual(replies[1]['result']['structuredContent']['body'], 'Mine')
        self.assertNotIn('markdown', replies[1]['result']['structuredContent'])
        self.assertIn('# Example 1', replies[2]['result']['structuredContent']['markdown'])
        self.assertEqual(replies[5]['result']['structuredContent']['total'], 1)
        proposals = self.exchange(
            call(1, 'propose_note', {'reference': 'Example 1:2', 'words': 'phrase of grace', 'body': 'Draft', 'model': 'claude-test',
                                     'request': 'Draft a note', 'cites': ['Example 1:4'], 'tags': ['new tag']}),
            call(2, 'propose_edit', {'note_id': note['id'], 'body': 'Mine, improved', 'model': 'claude-test', 'request': 'Improve',
                                     'base_revision': note['revision']}),
            call(3, 'propose_note', {'reference': 'Example 1:2', 'words': 'phrase of grace', 'body': 'Draft', 'model': 'claude-test',
                                     'request': 'Again'}))
        self.assertFalse(any(r['result']['isError'] for r in proposals))
        self.assertEqual(proposals[2]['result']['structuredContent']['existing'], True)
        self.assertEqual(counts(), [before[0], before[1], before[2], 2])
        self.assertEqual(self.db.execute('SELECT body FROM revisions').fetchone()[0], 'Mine')


if __name__ == '__main__':
    unittest.main()
