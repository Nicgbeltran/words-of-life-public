"""scripts/fetch_library.py: the free library, downloaded for the public edition, whole and checked or not at all."""
from __future__ import annotations

import contextlib
import io
import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / 'scripts'))

import fetch_library  # noqa: E402
import public_library  # noqa: E402


class FetchLibrary(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.made, self.packs, self.out = root / 'made', root / 'packs', root / 'out' / 'public-library'
        self.made.mkdir()
        for name in public_library.FILES:
            with contextlib.closing(sqlite3.connect(self.made / f'{name}.sqlite3')) as db:
                db.execute('CREATE TABLE t(x)')
                db.execute('INSERT INTO t VALUES(?)', (name,))
                db.commit()
        public_library.write_library_manifest(self.made, version='20261215T120000Z')
        public_library.make_packs(self.made, self.packs)
        self.pin = fetch_library.write_pin(self.packs, 1, root / 'pin.json')

    def fetch(self):
        with contextlib.redirect_stdout(io.StringIO()):
            fetch_library.fetch(self.pin, self.out, self.packs)

    def test_brings_the_library_as_built(self):
        self.assertEqual(self.pin['tag'], 'library-20261215T120000Z')
        self.fetch()
        for name in public_library.FILES:
            self.assertEqual((self.out / f'{name}.sqlite3').read_bytes(), (self.made / f'{name}.sqlite3').read_bytes())
        self.assertEqual(json.loads((self.out / 'library.json').read_text()), json.loads((self.made / 'library.json').read_text()))

    def test_refuses_a_pack_that_is_not_the_pinned_one(self):
        pack = self.packs / self.pin['files'][0]['url']
        pack.write_bytes(pack.read_bytes()[:-1] + b'x')
        with self.assertRaises(SystemExit):
            self.fetch()
        self.assertFalse((self.out / self.pin['files'][0]['name']).exists())

    def test_refuses_names_that_leave_its_folder(self):
        self.pin['files'][0]['name'] = '../study.sqlite3'
        with self.assertRaises(SystemExit):
            self.fetch()

    def test_the_pin_in_the_repository_is_whole(self):
        pin = fetch_library.checked(json.loads(fetch_library.PIN.read_text()))
        self.assertEqual({e['name'] for e in pin['files']}, {f'{n}.sqlite3' for n in public_library.FILES})
        self.assertEqual(pin['tag'], 'library-' + pin['version'])


if __name__ == '__main__':
    unittest.main()
