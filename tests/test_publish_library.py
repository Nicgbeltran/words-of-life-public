"""Putting the public library's packs on R2 (scripts/publish_library.py, lane library-packs): the keys file,
the upload's order and refusals, keys kept out of everything printed, and reading the public copy back.
A stand-in rclone and a local HTTP server stand for R2; the library is two tiny made-up SQLite files.
"""
from __future__ import annotations

import contextlib
import functools
import http.server
import io
import json
import os
import sqlite3
import stat
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))

import public_library  # noqa: E402
import publish_library  # noqa: E402

SECRET = 'made-up-secret-0123456789abcdef'
KEY_ID = 'made-up-key-id-4242'

STAND_IN = r'''#!/usr/bin/env python3
import json, os, shutil, sys
from pathlib import Path
log = Path(os.environ['STAND_IN_LOG'])
with log.open('a') as f:
    f.write(json.dumps({'argv': sys.argv[1:], 'key_in_env': os.environ.get('RCLONE_CONFIG_WOLR2_SECRET_ACCESS_KEY')}) + '\n')
if os.environ.get('STAND_IN_FAIL'):
    sys.stderr.write('AccessDenied for ' + os.environ['RCLONE_CONFIG_WOLR2_SECRET_ACCESS_KEY'] + '\n')
    sys.exit(1)
args = [a for a in sys.argv[1:]]
if 'copyto' in args:
    i = args.index('copyto')
    src, dst = args[i + 1], args[i + 2]
    target = Path(os.environ['STAND_IN_BUCKET']) / dst.split(':', 1)[1]
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, target)
'''


def made_up(path: Path, rows: int, word: str) -> None:
    db = sqlite3.connect(path)
    db.execute('CREATE TABLE things (id INTEGER PRIMARY KEY, label TEXT)')
    db.executemany('INSERT INTO things (label) VALUES (?)', [(f'invented {word} {i}',) for i in range(rows)])
    db.commit()
    db.close()


class Publish(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='wol-publish-test-'))
        library = self.tmp / 'public-library'
        library.mkdir()
        made_up(library / 'alpha.sqlite3', 200, 'one')
        made_up(library / 'beta-two.sqlite3', 50, 'two')
        public_library.write_library_manifest(library, version='20261206T120000Z')
        self.packs = self.tmp / 'packs'
        public_library.make_packs(library, self.packs)
        self.manifest = json.loads((self.packs / 'manifest.json').read_text())
        self.bucket = self.tmp / 'bucket'
        self.log = self.tmp / 'rclone.log'
        bin_dir = self.tmp / 'bin'
        bin_dir.mkdir()
        stand_in = bin_dir / 'rclone'
        stand_in.write_text(STAND_IN)
        stand_in.chmod(0o755)
        self.env = mock.patch.dict(os.environ, {
            'PATH': f'{bin_dir}{os.pathsep}{os.environ.get("PATH", "")}',
            'STAND_IN_LOG': str(self.log), 'STAND_IN_BUCKET': str(self.bucket),
            'WOL_R2_ENV': str(self.tmp / 'r2.env')})
        self.env.start()
        self.keys = {'R2_ACCOUNT_ID': 'acct', 'R2_ACCESS_KEY_ID': KEY_ID, 'R2_SECRET_ACCESS_KEY': SECRET,
                     'R2_BUCKET': 'library', 'R2_PUBLIC_URL': 'https://packs.example.org'}

    def tearDown(self):
        self.env.stop()
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)

    def calls(self) -> list[dict]:
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def run_main(self, *argv: str) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = publish_library.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def write_keys(self, **changes: str) -> None:
        keys = {**self.keys, **changes}
        (self.tmp / 'r2.env').write_text(''.join(f'{k}={v}\n' for k, v in keys.items()))

    def test_init_writes_a_private_file_and_never_replaces_a_filled_field(self):
        path = self.tmp / 'conf' / 'r2.env'
        said = publish_library.init(path, account_id='acct', bucket='library')
        self.assertIn('R2_ACCESS_KEY_ID', said)
        self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
        path.write_text(path.read_text().replace(f'R2_SECRET_ACCESS_KEY={publish_library.PLACEHOLDER}',
                                                 f'R2_SECRET_ACCESS_KEY={SECRET}'))
        publish_library.init(path, bucket='another')
        keys = publish_library.read_keys(path, require=False)
        self.assertEqual(keys['R2_SECRET_ACCESS_KEY'], SECRET)
        self.assertEqual(keys['R2_BUCKET'], 'library', 'a filled field is kept')
        with self.assertRaises(publish_library.Refused) as refused:
            publish_library.read_keys(path)
        self.assertNotIn(SECRET, str(refused.exception))

    def test_the_public_address_must_be_https(self):
        for url in ('http://packs.example.org', 'ftp://x', 'https://packs.example.org/?a=1', 'packs.example.org'):
            with self.assertRaises(publish_library.Refused):
                publish_library.public_address({'R2_PUBLIC_URL': url})
        self.assertEqual(publish_library.public_address({'R2_PUBLIC_URL': 'https://packs.example.org/'}),
                         'https://packs.example.org')
        self.assertEqual(publish_library.public_address({'R2_PUBLIC_URL': 'http://127.0.0.1:8080'}),
                         'http://127.0.0.1:8080', "this Mac only, for the script's own check")

    def test_upload_sends_every_pack_before_the_manifest_and_keeps_keys_out_of_arguments(self):
        self.write_keys()
        code, out, err = self.run_main('upload', str(self.packs))
        self.assertEqual(code, 0, err)
        calls = self.calls()
        targets = [c['argv'][c['argv'].index('copyto') + 2] for c in calls]
        packs = [f'wolr2:library/{f["url"]}' for f in self.manifest['files']]
        self.assertEqual(targets, packs + ['wolr2:library/manifest.json'])
        for call in calls:
            self.assertEqual(call['argv'][:2], ['--config', ''], 'no config file read or written')
            self.assertNotIn(SECRET, json.dumps(call['argv']))
            self.assertEqual(call['key_in_env'], SECRET)
        self.assertIn('Cache-Control: no-cache', calls[-1]['argv'])
        self.assertIn('Cache-Control: public, max-age=31536000, immutable', calls[0]['argv'])
        for f in self.manifest['files']:
            self.assertEqual((self.bucket / 'library' / f['url']).read_bytes(), (self.packs / f['url']).read_bytes())
        self.assertNotIn(SECRET, out + err)
        self.assertNotIn(KEY_ID, out + err)

    def test_a_folder_that_fails_its_check_sends_nothing(self):
        self.write_keys()
        pack = self.packs / self.manifest['files'][0]['url']
        pack.write_bytes(pack.read_bytes()[:-10])
        code, out, err = self.run_main('upload', str(self.packs))
        self.assertEqual(code, 2)
        self.assertIn('nothing sent', err)
        self.assertEqual(self.calls(), [])

    def test_unfilled_keys_send_nothing(self):
        self.write_keys(R2_SECRET_ACCESS_KEY=publish_library.PLACEHOLDER)
        code, out, err = self.run_main('upload', str(self.packs))
        self.assertEqual(code, 2)
        self.assertIn('R2_SECRET_ACCESS_KEY', err)
        self.assertEqual(self.calls(), [])

    def test_rclone_messages_have_the_keys_cut_out(self):
        self.write_keys()
        with mock.patch.dict(os.environ, {'STAND_IN_FAIL': '1'}):
            code, out, err = self.run_main('upload', str(self.packs))
        self.assertEqual(code, 2)
        self.assertIn('AccessDenied for <hidden>', err)
        self.assertNotIn(SECRET, out + err)
        self.assertEqual(len(self.calls()), 1, 'stops at the first failure: the manifest never goes up alone')

    def serve(self, folder: Path) -> str:
        class Quiet(http.server.SimpleHTTPRequestHandler):
            def log_message(self, *args, **kwargs):
                pass
        handler = functools.partial(Quiet, directory=str(folder))
        server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return f'http://127.0.0.1:{server.server_address[1]}'

    def test_verify_reads_the_public_copy_back_and_names_a_wrong_pack(self):
        self.write_keys()
        self.assertEqual(self.run_main('upload', str(self.packs))[0], 0)
        base = self.serve(self.bucket / 'library')
        self.assertEqual(publish_library.verify(self.packs, base, say=lambda *_: None), [])
        self.assertEqual(publish_library.verify(self.packs, base, full=True, say=lambda *_: None), [])
        # A pack of the right size but other bytes: only the full check sees it.
        name = self.manifest['files'][0]['url']
        served = self.bucket / 'library' / name
        served.write_bytes(bytes(len(served.read_bytes())))
        self.assertEqual(publish_library.verify(self.packs, base, say=lambda *_: None), [])
        problems = publish_library.verify(self.packs, base, full=True, say=lambda *_: None)
        self.assertEqual(len(problems), 1)
        self.assertIn(name, problems[0])
        # A manifest that isn't the folder's.
        (self.bucket / 'library' / 'manifest.json').write_text('{}')
        self.assertTrue(any('manifest.json' in p for p in publish_library.verify(self.packs, base, say=lambda *_: None)))


if __name__ == '__main__':
    unittest.main()
