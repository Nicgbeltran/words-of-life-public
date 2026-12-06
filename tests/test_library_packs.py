"""The public library as packs (lane library-packs, docs/lanes/library-packs.md): scripts/public_library.py
`--packs` writes each library file as one xz pack and `manifest.json`; `--packs-check` holds a packs folder
to its manifest. Everything here is a tiny made-up library (two SQLite files of invented rows), never a
real library file.
"""
from __future__ import annotations

import contextlib
import hashlib
import io
import json
import lzma
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))

import public_library  # noqa: E402

INVENTED = 'zebulon quark marmalade'   # a made-up phrase that must never reach a manifest


def made_up(path: Path, rows: int, word: str) -> None:
    db = sqlite3.connect(path)
    db.execute('CREATE TABLE IF NOT EXISTS things (id INTEGER PRIMARY KEY, label TEXT)')
    db.executemany('INSERT INTO things (label) VALUES (?)', [(f'{INVENTED} {word} {i}',) for i in range(rows)])
    db.commit()
    db.close()


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class Packs(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix='wol-packs-test-'))
        self.library = self.tmp / 'public-library'
        self.library.mkdir()
        made_up(self.library / 'alpha.sqlite3', 200, 'one')
        made_up(self.library / 'beta-two.sqlite3', 50, 'two')
        public_library.write_library_manifest(self.library, version='20261205T183000Z')
        self.packs = self.tmp / 'packs'

    def tearDown(self):
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_main(self, *argv: str) -> tuple[int, str]:
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = public_library.main(list(argv))
        return code, out.getvalue()

    def test_library_manifest_lists_each_file_with_size_and_hash(self):
        manifest = json.loads((self.library / 'library.json').read_text())
        self.assertEqual(manifest['format'], 1)
        self.assertEqual(manifest['version'], '20261205T183000Z')
        self.assertEqual([f['name'] for f in manifest['files']], ['alpha.sqlite3', 'beta-two.sqlite3'])
        for f in manifest['files']:
            path = self.library / f['name']
            self.assertEqual(f['bytes'], path.stat().st_size)
            self.assertEqual(f['sha256'], sha(path))
        self.assertRegex(public_library.new_version(), r'^\d{8}T\d{6}Z$')

    def test_packs_expand_to_the_files_and_the_manifest_holds_no_text(self):
        manifest = public_library.make_packs(self.library, self.packs)
        self.assertEqual(manifest['version'], '20261205T183000Z')
        on_disk = json.loads((self.packs / 'manifest.json').read_text())
        self.assertEqual(on_disk, manifest)
        for f in manifest['files']:
            pack = self.packs / f['url']
            self.assertTrue(pack.name.startswith(f['name'] + '.') and pack.name.endswith('.xz'))
            self.assertEqual(f['pack_bytes'], pack.stat().st_size)
            self.assertEqual(f['pack_sha256'], sha(pack))
            self.assertEqual(lzma.decompress(pack.read_bytes()), (self.library / f['name']).read_bytes())
            self.assertLess(f['pack_bytes'], f['bytes'])
        self.assertNotIn('zebulon', (self.packs / 'manifest.json').read_text())
        self.assertEqual(public_library.check_packs(self.packs), [])

    def test_unchanged_file_keeps_its_pack_and_a_changed_one_gets_a_new_name(self):
        first = {f['name']: f['url'] for f in public_library.make_packs(self.library, self.packs)['files']}
        made_up(self.library / 'beta-two.sqlite3', 10, 'more')   # adds rows to the same file
        public_library.write_library_manifest(self.library, version='20261206T000000Z')
        second = {f['name']: f['url'] for f in public_library.make_packs(self.library, self.packs)['files']}
        self.assertEqual(first['alpha.sqlite3'], second['alpha.sqlite3'])
        self.assertNotEqual(first['beta-two.sqlite3'], second['beta-two.sqlite3'])
        self.assertFalse((self.packs / first['beta-two.sqlite3']).exists(), 'the old pack is taken away')
        self.assertEqual(sorted(p.name for p in self.packs.iterdir()), sorted(['manifest.json', *second.values()]))
        self.assertEqual(public_library.check_packs(self.packs), [])

    def test_check_names_a_missing_pack(self):
        manifest = public_library.make_packs(self.library, self.packs)
        (self.packs / manifest['files'][1]['url']).unlink()
        problems = public_library.check_packs(self.packs)
        self.assertEqual(len(problems), 1)
        self.assertIn('beta-two.sqlite3', problems[0])
        self.assertIn('missing', problems[0])
        code, out = self.run_main('--packs-check', str(self.packs))
        self.assertEqual(code, 1)
        self.assertIn('packs check: FAILED', out)

    def test_check_finds_a_changed_pack_a_wrong_hash_and_a_stray_file(self):
        manifest = public_library.make_packs(self.library, self.packs)
        pack = self.packs / manifest['files'][0]['url']
        pack.write_bytes(lzma.compress(b'not the same', format=lzma.FORMAT_XZ))
        self.assertTrue(any('not the one the manifest describes' in p for p in public_library.check_packs(self.packs)))

        public_library.make_packs(self.library, self.packs)   # puts it right again
        self.assertEqual(public_library.check_packs(self.packs), [])
        listed = json.loads((self.packs / 'manifest.json').read_text())
        listed['files'][0]['sha256'] = '0' * 64
        (self.packs / 'manifest.json').write_text(json.dumps(listed))
        self.assertTrue(any('expands to something else' in p for p in public_library.check_packs(self.packs)))

        public_library.make_packs(self.library, self.packs)
        (self.packs / 'notes.txt').write_text('stray')
        self.assertIn('notes.txt is not in the manifest', public_library.check_packs(self.packs))

    def test_check_refuses_a_manifest_that_is_not_one(self):
        self.packs.mkdir()
        self.assertEqual(public_library.check_packs(self.packs), [f'no manifest.json in {self.packs.resolve()}'])
        (self.packs / 'manifest.json').write_text('{"format": 2, "version": "x", "files": []}')
        self.assertEqual(public_library.check_packs(self.packs), ['manifest.json is not format 1'])
        (self.packs / 'manifest.json').write_text(json.dumps({'format': 1, 'version': '20261205T183000Z',
            'files': [{'name': '../study.store', 'url': 'x'}]}))
        self.assertIn("'../study.store' is not a library file name", public_library.check_packs(self.packs))

    def test_packs_cli_writes_only_a_library_that_passes_the_licence_check(self):
        # The made-up library lacks the public files, so the licence check fails and nothing is written.
        code, out = self.run_main('--out', str(self.library), '--packs', str(self.packs))
        self.assertEqual(code, 1)
        self.assertIn('no packs written', out)
        self.assertFalse(self.packs.exists())

        with mock.patch.object(public_library, 'check', return_value=[]):
            code, out = self.run_main('--out', str(self.library), '--packs', str(self.packs))
        self.assertEqual(code, 0, out)
        self.assertIn('packs check: clean', out)
        self.assertNotIn('zebulon', out)
        code, out = self.run_main('--packs-check', str(self.packs))
        self.assertEqual((code, out.strip()), (0, 'packs check: clean'))

    def test_packs_refuse_a_folder_they_did_not_write_and_the_library_itself(self):
        self.packs.mkdir()
        (self.packs / 'someone-else.txt').write_text('keep')
        with self.assertRaises(SystemExit):
            public_library.make_packs(self.library, self.packs)
        self.assertTrue((self.packs / 'someone-else.txt').exists())
        with self.assertRaises(SystemExit):
            public_library.make_packs(self.library, self.library / 'packs')
        with self.assertRaises(SystemExit):
            public_library.make_packs(self.library, Path.home() / 'Library' / 'Application Support' / 'Words of Life' / 'packs')

    def test_a_library_whose_files_differ_from_its_list_is_refused(self):
        made_up(self.library / 'gamma.sqlite3', 5, 'three')
        with self.assertRaises(SystemExit):
            public_library.make_packs(self.library, self.packs)
        self.assertFalse((self.packs / 'manifest.json').exists())


if __name__ == '__main__':
    unittest.main()
