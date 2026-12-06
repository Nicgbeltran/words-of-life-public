import sqlite3
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

from scripts import optimize_reference_dbs as opt
from server.ref_lock import atomic_publish_db, reference_db_lock

REPO_ROOT = Path(__file__).resolve().parent.parent


class WaveOneReferenceOptimizerTests(unittest.TestCase):
    def _make_sample_library(self, db_path: Path, wal: bool = False) -> None:
        conn = sqlite3.connect(str(db_path))
        try:
            conn.execute('PRAGMA page_size = 4096')
            if wal:
                conn.execute('PRAGMA journal_mode = WAL')
                conn.execute('PRAGMA wal_autocheckpoint = 0')
            conn.execute('CREATE TABLE comments(source TEXT, book TEXT, chapter INT, verse INT, last INT, body TEXT)')
            conn.execute('CREATE TABLE creed_proofs(creed TEXT, ref TEXT)')
            conn.execute('CREATE VIRTUAL TABLE docs_fts USING fts5(title, body)')
            conn.executemany(
                'INSERT INTO comments VALUES(?,?,?,?,?,?)',
                [('mhc', 'Romans', 8, i, i, f'Comment {i}') for i in range(1, 21)],
            )
            conn.executemany(
                'INSERT INTO creed_proofs VALUES(?,?)',
                [('wcf-1', f'Romans 8:{i}') for i in range(1, 6)],
            )
            conn.executemany(
                'INSERT INTO docs_fts VALUES(?,?)',
                [(f'Title {i}', f'Grace and peace {i}') for i in range(1, 11)],
            )
            conn.commit()
        finally:
            conn.close()

    def _tmp_files(self, home: Path) -> list[str]:
        return [p.name for p in home.iterdir() if p.name.endswith('.tmp')]

    def test_optimizes_reference_db_atomically_and_preserves_rows(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'library.sqlite3'
            self._make_sample_library(db_path)

            res = opt.optimize_one(db_path)
            self.assertEqual(res['status'], 'optimized')
            self.assertEqual(res['page_size'], 16384)
            self.assertEqual(res['indexes_added'], 2)

            conn = sqlite3.connect(str(db_path))
            try:
                self.assertEqual(conn.execute('PRAGMA page_size').fetchone()[0], 16384)
                self.assertEqual(conn.execute('PRAGMA quick_check').fetchone()[0], 'ok')
                self.assertEqual(conn.execute('SELECT COUNT(*) FROM comments').fetchone()[0], 20)
                self.assertEqual(conn.execute('SELECT COUNT(*) FROM creed_proofs').fetchone()[0], 5)
                self.assertEqual(conn.execute('SELECT COUNT(*) FROM docs_fts').fetchone()[0], 10)
                indexes = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='index'")}
                self.assertIn('comments_by_source', indexes)
                self.assertIn('creed_proofs_creed', indexes)
                stat1 = conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='sqlite_stat1'").fetchone()
                self.assertIsNotNone(stat1)
            finally:
                conn.close()

            # Second run without --force skips cleanly.
            again = opt.optimize_one(db_path)
            self.assertEqual(again['status'], 'already-optimized')
            self.assertEqual(self._tmp_files(home), [])

    def test_preserves_uncheckpointed_wal_rows_via_sqlite_backup(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'meaning.sqlite3'
            conn = sqlite3.connect(str(db_path))
            holder = None
            try:
                conn.execute('PRAGMA page_size = 4096')
                conn.execute('PRAGMA journal_mode = WAL')
                conn.execute('PRAGMA wal_autocheckpoint = 0')
                conn.execute('CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB)')
                conn.execute("INSERT INTO vectors VALUES('vault','doc-1','r1',X'0000803F')")
                conn.commit()
                # Keep a second reader connection open so WAL genuinely stays uncheckpointed during optimize_one.
                holder = sqlite3.connect(str(db_path))
                holder.execute('SELECT COUNT(*) FROM vectors').fetchone()
                conn.execute("INSERT INTO vectors VALUES('vault','doc-2','r2',X'0000803F')")
                conn.commit()
                conn.close()
                wal = Path(str(db_path) + '-wal')
                self.assertTrue(wal.exists() and wal.stat().st_size > 0)

                res = opt.optimize_one(db_path, force=True)
                self.assertEqual(res['status'], 'optimized')
            finally:
                if holder is not None:
                    holder.close()
                try:
                    conn.close()
                except sqlite3.Error:
                    pass

            check = sqlite3.connect(str(db_path))
            try:
                idents = [r[0] for r in check.execute('SELECT ident FROM vectors ORDER BY ident')]
                self.assertEqual(idents, ['doc-1', 'doc-2'])
                self.assertEqual(check.execute('PRAGMA page_size').fetchone()[0], 16384)
                self.assertEqual(check.execute('PRAGMA journal_mode').fetchone()[0].lower(), 'delete')
            finally:
                check.close()

    def test_producer_atomic_publish_waits_for_optimizer_lock_so_newer_build_survives(self) -> None:
        """A reference builder calling `atomic_publish_db` during the optimizer's final publish
        window blocks on `reference_db_lock` until `optimize_one` finishes replacing, then
        publishes the newer database so concurrent rebuilds are never overwritten."""
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'vault.sqlite3'
            conn = sqlite3.connect(str(db_path))
            try:
                conn.execute('PRAGMA page_size = 4096')
                conn.execute('CREATE TABLE documents(id INT, date TEXT, grp TEXT, kind TEXT)')
                conn.execute("INSERT INTO documents VALUES(1, '2026-01-01', 'sermons', 'sermon')")
                conn.commit()
            finally:
                conn.close()

            newer_tmp = home / 'vault.sqlite3.part'
            w = sqlite3.connect(str(newer_tmp))
            try:
                w.execute('PRAGMA page_size = 16384')
                w.execute('CREATE TABLE documents(id INT, date TEXT, grp TEXT, kind TEXT)')
                w.execute("INSERT INTO documents VALUES(1, '2026-01-01', 'sermons', 'sermon')")
                w.execute("INSERT INTO documents VALUES(2, '2026-11-26', 'sermons', 'sermon')")
                w.commit()
            finally:
                w.close()

            started = threading.Event()
            published_before_release = threading.Event()
            thread_errors: list[BaseException] = []

            def concurrent_rebuilder() -> None:
                started.set()
                try:
                    atomic_publish_db(newer_tmp, db_path)
                    published_before_release.set()
                except BaseException as exc:  # pragma: no cover
                    thread_errors.append(exc)

            worker = threading.Thread(target=concurrent_rebuilder)

            def launch_rebuilder_while_locked() -> None:
                worker.start()
                started.wait(timeout=2.0)
                # Give the worker thread a moment to block on `reference_db_lock`.
                self.assertFalse(
                    published_before_release.wait(timeout=0.15),
                    'atomic_publish_db must block while optimize_one holds reference_db_lock',
                )

            res = opt.optimize_one(db_path, force=True, before_replace=launch_rebuilder_while_locked)
            self.assertEqual(res['status'], 'optimized')
            worker.join(timeout=5.0)
            self.assertFalse(worker.is_alive())
            self.assertEqual(thread_errors, [])
            self.assertTrue(published_before_release.is_set())

            # The newer build published by the rebuilder must be the final on-disk database.
            check = sqlite3.connect(str(db_path))
            try:
                ids = [r[0] for r in check.execute('SELECT id FROM documents ORDER BY id')]
                self.assertEqual(ids, [1, 2])
            finally:
                check.close()
            self.assertEqual(self._tmp_files(home), [])

    def test_optimizer_aborts_immediately_when_producer_holds_lock(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'meaning.sqlite3'
            conn = sqlite3.connect(str(db_path))
            try:
                conn.execute('CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB)')
                conn.commit()
            finally:
                conn.close()

            with reference_db_lock(db_path, blocking=True):
                with self.assertRaises(RuntimeError):
                    opt.optimize_one(db_path, force=True)

    def test_optimizer_refuses_live_server_dbs_when_server_running(self) -> None:
        # Only touches a simulated check on DEFAULT_DATA_HOME path without opening real DBs.
        live_meaning = opt.DEFAULT_DATA_HOME / 'meaning.sqlite3'
        if live_meaning.is_file() and not live_meaning.is_symlink():
            with self.assertRaises(RuntimeError):
                opt.optimize_one(live_meaning, force=True, server_running=lambda: True)

    def test_aborts_when_concurrent_write_commits_after_backup(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'meaning.sqlite3'
            conn = sqlite3.connect(str(db_path))
            try:
                conn.execute('PRAGMA page_size = 4096')
                conn.execute('CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB)')
                conn.execute("INSERT INTO vectors VALUES('vault','doc-1','r1',X'0000803F')")
                conn.commit()
            finally:
                conn.close()

            def concurrent_writer() -> None:
                writer = sqlite3.connect(str(db_path))
                try:
                    writer.execute("INSERT INTO vectors VALUES('vault','doc-concurrent','r2',X'0000803F')")
                    writer.commit()
                finally:
                    writer.close()

            with self.assertRaises(RuntimeError):
                opt.optimize_one(db_path, force=True, before_replace=concurrent_writer)

            check = sqlite3.connect(str(db_path))
            try:
                idents = [r[0] for r in check.execute('SELECT ident FROM vectors ORDER BY ident')]
                self.assertEqual(idents, ['doc-1', 'doc-concurrent'])
            finally:
                check.close()
            self.assertEqual(self._tmp_files(home), [])

    def test_aborts_when_source_replaced_atomically_during_optimization(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'meaning.sqlite3'
            conn = sqlite3.connect(str(db_path))
            try:
                conn.execute('PRAGMA page_size = 4096')
                conn.execute('CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB)')
                conn.execute("INSERT INTO vectors VALUES('vault','old-doc','r1',X'0000803F')")
                conn.commit()
            finally:
                conn.close()

            def concurrent_replace() -> None:
                replacement = home / 'replacement.sqlite3'
                w = sqlite3.connect(str(replacement))
                try:
                    w.execute('CREATE TABLE vectors(kind TEXT, ident TEXT, revision TEXT, vec BLOB)')
                    w.execute("INSERT INTO vectors VALUES('vault','replaced-doc','r2',X'0000803F')")
                    w.commit()
                finally:
                    w.close()
                replacement.replace(db_path)

            with self.assertRaises(RuntimeError):
                opt.optimize_one(db_path, force=True, before_replace=concurrent_replace)

            check = sqlite3.connect(str(db_path))
            try:
                idents = [r[0] for r in check.execute('SELECT ident FROM vectors ORDER BY ident')]
                self.assertEqual(idents, ['replaced-doc'])
            finally:
                check.close()
            self.assertEqual(self._tmp_files(home), [])

    def test_refuses_non_reference_databases(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            study = home / 'study.sqlite3'
            study.write_bytes(b'')
            with self.assertRaises(ValueError):
                opt.optimize_one(study)
            with self.assertRaises(ValueError):
                opt.optimize_home(home, only=['Study.store'])

    def test_refuses_symlinks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            real = home / 'real.sqlite3'
            self._make_sample_library(real)
            link = home / 'library.sqlite3'
            link.symlink_to(real)
            with self.assertRaises(FileNotFoundError):
                opt.optimize_one(link)

    def test_direct_script_invocation_succeeds(self) -> None:
        proc = subprocess.run(
            [sys.executable, '-B', str(REPO_ROOT / 'scripts/optimize_reference_dbs.py'), '--help'],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn('--data-home', proc.stdout)

    def test_all_reference_db_writers_coordinate_via_ref_lock(self) -> None:
        expected = {
            'server/vault.py': 'atomic_publish_db',
            'server/books.py': 'reference_db_lock',
            'server/language.py': 'reference_db_lock',
            'server/tske.py': 'reference_db_lock',
            'server/verse_words.py': 'reference_db_lock',
            'server/differ.py': 'reference_db_lock',
            'server/meaning.py': '_write_db',
            'server/guide.py': '_write_db',
            'scripts/nasb95_ebook.py': 'atomic_publish_db',
            'server/cover_images.py': 'atomic_publish_db',
        }
        for rel, token in expected.items():
            text = (REPO_ROOT / rel).read_text()
            self.assertIn(token, text, f'{rel} must coordinate reference DB writes via {token}')

    def test_meaning_rank_acquires_producer_lock_before_model_reset(self) -> None:
        from unittest import mock
        from server import meaning

        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            db_path = home / 'meaning.sqlite3'
            conn = sqlite3.connect(str(db_path))
            try:
                conn.executescript(meaning.SCHEMA)
                conn.execute("INSERT INTO meta VALUES('model', 'older-model')")
                conn.execute("INSERT INTO vectors VALUES('vault','doc-1','r1',X'0000803F')")
                conn.commit()
            finally:
                conn.close()

            started = threading.Event()
            finished = threading.Event()
            errors: list[BaseException] = []

            def run_rank() -> None:
                started.set()
                try:
                    with mock.patch.object(meaning, 'embed_query', return_value=meaning.unit([1.0] * meaning.VERSE_DIM)):
                        meaning.rank(home, 'grace', kinds=('vault',), limit=5)
                except BaseException as exc:  # pragma: no cover
                    errors.append(exc)
                finally:
                    finished.set()

            with reference_db_lock(db_path, blocking=True):
                worker = threading.Thread(target=run_rank)
                worker.start()
                started.wait(timeout=2.0)
                self.assertFalse(
                    finished.wait(timeout=0.15),
                    'meaning.rank() must block on reference_db_lock before resetting model/vectors',
                )
            worker.join(timeout=5.0)
            self.assertEqual(errors, [])
            self.assertTrue(finished.is_set())

            check = sqlite3.connect(str(db_path))
            try:
                self.assertEqual(check.execute("SELECT value FROM meta WHERE key='model'").fetchone()[0], meaning.MODEL)
                self.assertEqual(check.execute('SELECT COUNT(*) FROM vectors').fetchone()[0], 0)
            finally:
                check.close()


if __name__ == '__main__':
    unittest.main()
