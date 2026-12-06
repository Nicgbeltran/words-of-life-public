import io
import json
import threading
import time
import unittest
from unittest import mock
import test_store as fixture
from server import cli, mcp, ops
from test_native_export import NATIVE


def fake_app(folder, seen):
    """Stands in for the Mac app (ClaudeOps.swift, tested in native/Tests/ClaudeOpsTests.swift): takes each
    ops file, reports on it and removes it."""
    stop = threading.Event()

    def run():
        while not stop.is_set():
            for path in sorted(folder.glob('*.json')) if folder.exists() else []:
                data = json.loads(path.read_text())
                seen.append(data)
                status = 'would' if data['dryRun'] else 'did'
                report = dict(id=data['id'], ran=not data['dryRun'], dry_run=data['dryRun'], problems=[],
                              changed=0 if data['dryRun'] else len(data['ops']),
                              results=[dict(index=i + 1, op=o['op'], status=status, detail='ok', made={})
                                       for i, o in enumerate(data['ops'])])
                (folder / 'Reports').mkdir(exist_ok=True)
                (folder / 'Reports' / f"{data['id']}.json").write_text(json.dumps(report))
                path.unlink()
            time.sleep(0.02)

    thread = threading.Thread(target=run, daemon=True)
    thread.start()
    return stop


class NativeOpsTests(unittest.TestCase):
    """wol ops and the MCP tool change_study send changes for the Mac app to check and make."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_ops_are_checked_written_whole_and_reported(self):
        folder = self.root / 'Native/Ops'
        for bad in ([], {}, [{'name': 'x'}], [1], [{'op': ''}]):
            with self.assertRaises(ValueError):
                ops.checked(bad)
        self.assertEqual(ops.checked({'ops': [{'op': 'notebook'}]}), [{'op': 'notebook'}])
        with self.assertRaisesRegex(ValueError, 'which model'):
            ops.write([{'op': 'notebook', 'name': 'N'}], '', 'make it', folder=folder)
        # Nothing running: sent, or waiting once the time is up; the file stays for the app.
        sent = ops.apply([{'op': 'notebook', 'name': 'N'}], 'claude-opus-5-5', 'make it', folder=folder, timeout=0)
        self.assertEqual(sent['status'], 'sent')
        waiting = ops.apply([{'op': 'notebook', 'name': 'N'}], 'claude-opus-5-5', 'make it', folder=folder, timeout=0.3,
                            open_app=False)
        self.assertEqual(waiting['status'], 'waiting')
        self.assertEqual(len(list(folder.glob('*.json'))), 2)
        self.assertEqual(list(folder.glob('.*')), [])  # written whole, then renamed
        # With the app there: the report comes back.
        seen = []
        stop = fake_app(folder, seen)
        self.addCleanup(stop.set)
        done = ops.apply([{'op': 'notebook', 'name': 'Study methods'}], 'claude-opus-5-5', 'file my notes',
                         cites=['Ps 1:1-3'], folder=folder, timeout=5, open_app=False)
        self.assertEqual(done['status'], 'done')
        self.assertEqual(done['results'][0]['status'], 'did')
        mine = next(d for d in seen if d['id'] == done['id'])
        self.assertEqual([mine['author'], mine['model'], mine['request'], mine['cites']],
                         ['Claude', 'claude-opus-5-5', 'file my notes', ['Ps 1:1-3']])
        checked = ops.apply([{'op': 'bookmark', 'passage': 'Example 1'}], 'claude-opus-5-5', 'check', dry_run=True,
                            folder=folder, timeout=5, open_app=False)
        self.assertEqual([checked['status'], checked['results'][0]['status']], ['checked', 'would'])

    def test_wol_ops_and_the_mcp_tool_send_to_the_mac_app(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        folder = self.root / 'Native/Ops'
        patches = [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', self.root / 'cache'),
                   mock.patch('server.native.INBOX', self.root / 'Native/Inbox'),
                   mock.patch('server.native.DEFAULT_SOURCE', self.source), mock.patch('server.native.REFERENCE', self.root / 'data'),
                   mock.patch('server.ops.OPS', folder)]
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)
        seen = []
        stop = fake_app(folder, seen)
        self.addCleanup(stop.set)
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['ops', '--model', 'claude-opus-5-5', '--request', 'make a notebook', '--no-open',
                         '--ops', '[{"op": "notebook", "name": "Study methods"}]'], out, err)
        self.assertEqual(code, 0, err.getvalue())
        self.assertIn('Done', out.getvalue())
        self.assertIn('did     notebook', out.getvalue())
        # The browser app's study is frozen: changes go only to the Mac app's.
        err = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.root / 'web'), 'ops', '--model', 'm', '--request', 'r',
                                   '--ops', '[{"op": "x"}]'], io.StringIO(), err), 2)
        self.assertIn("Mac app's study", err.getvalue())
        mcp.NATIVE = True
        try:
            with mock.patch('server.ops.running', return_value=True):
                result = mcp.call_tool(self.root / 'unused', 'change_study', {
                    'ops': [{'op': 'file', 'items': {'tag': 'Study methods'}, 'notebook': 'Study methods'}],
                    'model': 'claude-opus-5-5', 'request': 'file my notes', 'wait_seconds': 5})
            self.assertFalse(result['isError'], result)
            self.assertEqual(result['structuredContent']['status'], 'done')
            self.assertEqual(seen[-1]['ops'][0]['items'], {'tag': 'Study methods'})
            refused = mcp.call_tool(self.root / 'unused', 'change_study', {'ops': ['notebook'], 'model': 'm', 'request': 'r'})
            self.assertTrue(refused['isError'])
            self.assertIn('list of objects', refused['content'][0]['text'])
            marks = mcp.call_tool(self.root / 'unused', 'list_bookmarks', {})
            self.assertIn('bookmarks', marks['structuredContent'])
        finally:
            mcp.NATIVE = False
        tool = next(t for t in mcp.tool_list() if t['name'] == 'change_study')
        self.assertTrue(tool['annotations']['destructiveHint'])
        self.assertIn('addNote', tool['description'])
        self.assertIn('changeQuestionKind', tool['description'])


if __name__ == '__main__':
    unittest.main()
