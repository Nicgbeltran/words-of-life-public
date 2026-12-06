"""Regression tests for Mac & iPad fixes in server/, scripts/, and native/tools/."""
import sqlite3
import subprocess
import tempfile
import unittest
from pathlib import Path

from server import app, books, library, sermons, vault

ROOT = Path(__file__).resolve().parent.parent


class ServerAndToolingFixesTests(unittest.TestCase):
    def test_retired_vite_host_rejected(self):
        class DummyServer:
            server_port = 4317

        def check(host, origin=None):
            h = app.Handler.__new__(app.Handler)
            h.server = DummyServer()
            h.headers = {'Host': host}
            if origin is not None:
                h.headers['Origin'] = origin
            h.check_host()

        check('127.0.0.1:4317')
        check('localhost:4317')
        with self.assertRaises(PermissionError):
            check('127.0.0.1:5173')
        with self.assertRaises(PermissionError):
            check('localhost:5173')
        with self.assertRaises(PermissionError):
            check('127.0.0.1:4317', origin='http://localhost:5173')
        with self.assertRaises(PermissionError):
            check('evil.example.com:4317')

    def test_server_uses_threading_http_server_and_socket_timeout(self):
        src = (ROOT / 'server/app.py').read_text()
        self.assertIn('ThreadingHTTPServer', src)
        self.assertIn('settimeout(15)', src)
        self.assertIn('WRITE_LOCK = threading.RLock()', src)
        self.assertIn('with WRITE_LOCK:', src)
        # /api/export must serialize with WRITE_LOCK so concurrent POSTs cannot split notes and revisions.
        export_idx = src.index("if url.path == '/api/export':")
        self.assertIn('with WRITE_LOCK:', src[export_idx:export_idx + 120])

    def test_launch_script_rotates_log_and_allows_headless_restart(self):
        src = (ROOT / 'scripts/launch.py').read_text()
        self.assertIn('5 * 1024 * 1024', src)
        self.assertIn('not restart and not no_open and not built()', src)

    def test_release_and_nightly_scripts_syntax_and_hardening(self):
        for rel in ('native/tools/release.sh', 'native/tools/speed-nightly.sh'):
            path = ROOT / rel
            res = subprocess.run(['bash', '-n', str(path)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, f'{rel} syntax error: {res.stderr}')

        release = (ROOT / 'native/tools/release.sh').read_text()
        self.assertNotIn('/tmp/wol-release-$STAMP', release)
        self.assertIn('mktemp -d', release)
        self.assertIn('chmod 700 "$TMP"', release)
        self.assertIn('.Study_SUPPORT', release)
        self.assertIn('device info files', release)
        self.assertIn('ok=0', release)
        self.assertIn('--iphone)', release)

        nightly = (ROOT / 'native/tools/speed-nightly.sh').read_text()
        self.assertIn('umask 077', nightly)
        self.assertIn('Battery Power', nightly)

    def test_sqlite_builders_define_new_indexes_and_16k_pages_and_analyze(self):
        self.assertIn('comments_by_source ON comments(source, book, chapter, verse, last)', library.INDEXES)
        self.assertIn('creed_proofs_creed ON creed_proofs(creed)', library.INDEXES)
        self.assertIn('section_refs_range ON section_refs(book, start, finish, section)', books.INDEXES)
        self.assertIn('sermons_volume ON sermons(volume, id)', sermons.INDEXES)
        self.assertIn('documents_date ON documents(date)', vault.INDEXES)
        self.assertIn('documents_grp_kind ON documents(grp, kind)', vault.INDEXES)

        for mod_path in ('server/library.py', 'server/books.py', 'server/sermons.py', 'server/vault.py'):
            src = (ROOT / mod_path).read_text()
            self.assertIn('PRAGMA page_size = 16384', src, mod_path)
            self.assertIn("db.execute('ANALYZE')", src, mod_path)

        # Verify vault SCHEMA + INDEXES execute cleanly on a real SQLite DB with 16 KiB page size.
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / 'v.sqlite3'
            db = sqlite3.connect(p)
            try:
                db.execute('PRAGMA page_size = 16384')
                db.executescript(vault.SCHEMA)
                db.executescript(vault.INDEXES)
                db.execute('ANALYZE')
                page_size = db.execute('PRAGMA page_size').fetchone()[0]
                self.assertEqual(page_size, 16384)
            finally:
                db.close()


if __name__ == '__main__':
    unittest.main()
