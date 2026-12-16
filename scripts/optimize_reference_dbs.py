"""Atomically optimize read-only reference *.sqlite3 files in the Words of Life data home.

Coordinates with all reference database builders and writers (`server/ref_lock.py`) via an
exclusive per-database advisory `fcntl.flock` lock held across snapshot, optimization,
verification, and atomic publication. Snapshots via SQLite's online `backup()` API (preserving
committed WAL pages), applies 16 KiB pages, missing builder indexes, FTS5 `'optimize'`,
`VACUUM`, and `ANALYZE`, verifies `PRAGMA quick_check == ok`, `page_size == 16384`,
`sqlite_stat1` presence, and exact per-table row counts, closes all SQLite handles to the
source before `os.replace` (avoiding SQLite's open-database rename hazard), and aborts without
replacing if the source changed concurrently or if the local helper server on 127.0.0.1:4317
is running against production live-written databases (`meaning.sqlite3`, `vault.sqlite3`).

Never touches `study.sqlite3`, `before-*.sqlite3`, or `Native/Study.store`.
"""
from __future__ import annotations

import argparse
import os
import socket
import sqlite3
import sys
import tempfile
from pathlib import Path
from typing import Callable

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from server.ref_lock import reference_db_lock

DEFAULT_DATA_HOME = Path.home() / 'Library/Application Support/Words of Life'
SERVER_WRITTEN_DBS: frozenset[str] = frozenset({'meaning.sqlite3', 'vault.sqlite3'})

# Strict allowlist matching ReferenceSync.files (*.sqlite3 only; never user study databases).
REFERENCE_DBS: tuple[str, ...] = (
    'atlas.sqlite3',
    'books.sqlite3',
    'crossrefs.sqlite3',
    'differ.sqlite3',
    'facsimiles.sqlite3',
    'library.sqlite3',
    'linguistics.sqlite3',
    'meaning.sqlite3',
    'nasb95-notes.sqlite3',
    'nasb_align.sqlite3',
    'people.sqlite3',
    'renderings.sqlite3',
    'sermonindex.sqlite3',
    'sermons.sqlite3',
    'subjects.sqlite3',
    'variants.sqlite3',
    'vault.sqlite3',
    'wordstudy.sqlite3',
)

# Missing indexes added in 0.157.0 builders (table -> index creation DDL).
EXTRA_INDEXES: dict[str, tuple[tuple[str, str], ...]] = {
    'library.sqlite3': (
        ('comments', 'CREATE INDEX IF NOT EXISTS comments_by_source ON comments(source, book, chapter, verse, last)'),
        ('creed_proofs', 'CREATE INDEX IF NOT EXISTS creed_proofs_creed ON creed_proofs(creed)'),
    ),
    'books.sqlite3': (
        ('section_refs', 'CREATE INDEX IF NOT EXISTS section_refs_range ON section_refs(book, start, finish, section)'),
    ),
    'sermons.sqlite3': (
        ('sermons', 'CREATE INDEX IF NOT EXISTS sermons_volume ON sermons(volume, id)'),
    ),
    'vault.sqlite3': (
        ('documents', 'CREATE INDEX IF NOT EXISTS documents_date ON documents(date)'),
        ('documents', 'CREATE INDEX IF NOT EXISTS documents_grp_kind ON documents(grp, kind)'),
    ),
    'linguistics.sqlite3': (
        ('units', 'CREATE INDEX IF NOT EXISTS units_phrase ON units(phrase)'),
    ),
}


def _server_is_running(host: str = '127.0.0.1', port: int = 4317) -> bool:
    try:
        with socket.create_connection((host, port), timeout=0.2):
            return True
    except OSError:
        return False


def _stat_key(p: Path) -> tuple[int, int, int, int] | None:
    try:
        st = os.lstat(p)
    except FileNotFoundError:
        return None
    return (st.st_dev, st.st_ino, st.st_mtime_ns, st.st_size)


def _source_fingerprint(path: Path) -> tuple[tuple[int, int, int, int] | None, tuple[int, int, int, int] | None]:
    return (_stat_key(path), _stat_key(Path(str(path) + '-wal')))


def _table_row_counts(conn: sqlite3.Connection) -> dict[str, int]:
    """Return row counts for every real non-FTS-shadow table."""
    rows = conn.execute(
        "SELECT name, sql FROM sqlite_master WHERE type='table' "
        "AND name NOT LIKE 'sqlite_%'"
    ).fetchall()
    fts_roots: set[str] = set()
    for name, sql in rows:
        if sql and 'using fts5' in sql.lower():
            fts_roots.add(name)
    counts: dict[str, int] = {}
    for name, _ in rows:
        if any(name.startswith(root + '_') for root in fts_roots):
            continue
        qname = '"' + name.replace('"', '""') + '"'
        counts[name] = conn.execute(f'SELECT COUNT(*) FROM {qname}').fetchone()[0]
    return counts


def _fts5_tables(conn: sqlite3.Connection) -> list[str]:
    rows = conn.execute(
        "SELECT name, sql FROM sqlite_master WHERE type='table' AND sql IS NOT NULL"
    ).fetchall()
    return [name for name, sql in rows if 'using fts5' in sql.lower()]


def _has_stat1(conn: sqlite3.Connection) -> bool:
    return bool(conn.execute(
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='sqlite_stat1'"
    ).fetchone())


def _backup_database(src_path: Path, dst_path: Path) -> tuple[dict[str, int], int, bool, list[str], tuple]:
    """Snapshot `src_path` via SQLite's online backup API (capturing committed WAL pages)
    and return `(row_counts, page_size, has_stat1, needed_indexes, fingerprint)`.
    """
    src_conn = sqlite3.connect(f'file:{src_path}?mode=ro', uri=True, timeout=5.0)
    try:
        src_page = src_conn.execute('PRAGMA page_size').fetchone()[0]
        # Capture fingerprint after SQLite initializes any read-only WAL/SHM state.
        fp_before = _source_fingerprint(src_path)
        src_stat1 = _has_stat1(src_conn)
        src_tables = {
            r[0] for r in src_conn.execute("SELECT name FROM sqlite_master WHERE type='table'")
        }
        src_indexes = {
            r[0] for r in src_conn.execute("SELECT name FROM sqlite_master WHERE type='index'")
        }
        needed_indexes = [
            ddl for tbl, ddl in EXTRA_INDEXES.get(src_path.name, ())
            if tbl in src_tables and ddl.split()[5] not in src_indexes
        ]
        dst_conn = sqlite3.connect(str(dst_path))
        try:
            src_conn.backup(dst_conn)
            before_counts = _table_row_counts(dst_conn)
        finally:
            dst_conn.close()
        fp_after = _source_fingerprint(src_path)
    finally:
        src_conn.close()
    if fp_after != fp_before:
        raise RuntimeError(f'{src_path.name} changed while taking backup snapshot; aborting')
    return before_counts, src_page, src_stat1, needed_indexes, fp_after


def optimize_one(
    path: Path,
    force: bool = False,
    before_replace: Callable[[], None] | None = None,
    server_running: Callable[[], bool] = _server_is_running,
) -> dict[str, object]:
    """Optimize a single allowed reference SQLite database atomically under its producer lock."""
    if path.name not in REFERENCE_DBS:
        raise ValueError(f'Refusing to touch non-reference database: {path.name}')
    if not path.is_file() or path.is_symlink():
        raise FileNotFoundError(f'Reference database missing or symlink: {path}')
    if path.name in SERVER_WRITTEN_DBS and path.parent.resolve() == DEFAULT_DATA_HOME.resolve():
        if server_running():
            raise RuntimeError(
                f'Words of Life server on 127.0.0.1:4317 is running; stop it before optimizing {path.name}'
            )

    with reference_db_lock(path, blocking=False):
        if not path.is_file() or path.is_symlink():
            raise FileNotFoundError(f'Reference database missing or symlink: {path}')
        src_size = path.stat().st_size

        # Fast skip check when already 16 KiB, analyzed, no missing indexes, and not forced.
        if not force:
            check_conn = sqlite3.connect(f'file:{path}?mode=ro', uri=True, timeout=5.0)
            try:
                src_page = check_conn.execute('PRAGMA page_size').fetchone()[0]
                src_stat1 = _has_stat1(check_conn)
                src_tables = {
                    r[0] for r in check_conn.execute("SELECT name FROM sqlite_master WHERE type='table'")
                }
                src_indexes = {
                    r[0] for r in check_conn.execute("SELECT name FROM sqlite_master WHERE type='index'")
                }
                needed = [
                    ddl for tbl, ddl in EXTRA_INDEXES.get(path.name, ())
                    if tbl in src_tables and ddl.split()[5] not in src_indexes
                ]
                if src_page == 16384 and src_stat1 and not needed:
                    return {
                        'name': path.name,
                        'status': 'already-optimized',
                        'before_bytes': src_size,
                        'after_bytes': src_size,
                        'page_size': src_page,
                        'indexes_added': 0,
                    }
            finally:
                check_conn.close()

        fd, tmp_name = tempfile.mkstemp(prefix=f'.{path.name}.', suffix='.opt.tmp', dir=str(path.parent))
        os.close(fd)
        tmp_path = Path(tmp_name)
        try:
            before_counts, _, _, needed_indexes, snapshot_fp = _backup_database(path, tmp_path)

            conn = sqlite3.connect(str(tmp_path))
            try:
                # Ensure standalone non-WAL mode for clean read-only distribution.
                conn.execute('PRAGMA journal_mode=DELETE')
                conn.execute('PRAGMA synchronous=OFF')
                for ddl in needed_indexes:
                    conn.execute(ddl)
                for fts in _fts5_tables(conn):
                    qfts = '"' + fts.replace('"', '""') + '"'
                    conn.execute(f"INSERT INTO {qfts}({qfts}) VALUES('optimize')")
                conn.commit()
                conn.execute('PRAGMA page_size = 16384')
                conn.execute('VACUUM')
                conn.execute('ANALYZE')
                conn.commit()

                check = conn.execute('PRAGMA quick_check').fetchone()[0]
                if check != 'ok':
                    raise RuntimeError(f'{path.name} failed quick_check after optimization: {check}')
                after_page = conn.execute('PRAGMA page_size').fetchone()[0]
                if after_page != 16384:
                    raise RuntimeError(f'{path.name} page_size is {after_page}, expected 16384')
                after_counts = _table_row_counts(conn)
                if after_counts != before_counts:
                    raise RuntimeError(f'{path.name} row counts changed: {before_counts} != {after_counts}')
            finally:
                conn.close()

            # Remove any leftover -wal/-shm sidecars beside the temp file before atomic swap.
            for suffix in ('-wal', '-shm'):
                side = Path(str(tmp_path) + suffix)
                if side.exists():
                    side.unlink()

            if before_replace is not None:
                before_replace()

            # Re-verify source counts and fingerprint while holding `reference_db_lock(path)`,
            # closing the read-only verification connection BEFORE `os.replace` so no SQLite
            # handle remains open across pathname replacement.
            verify_conn = sqlite3.connect(f'file:{path}?mode=ro', uri=True, timeout=5.0)
            try:
                live_counts = _table_row_counts(verify_conn)
            finally:
                verify_conn.close()
            if live_counts != before_counts:
                raise RuntimeError(
                    f'{path.name} row counts changed concurrently during optimization; aborting'
                )
            if path.is_symlink():
                raise RuntimeError(f'{path.name} became a symlink before replace; aborting')
            if _source_fingerprint(path) != snapshot_fp:
                raise RuntimeError(
                    f'{path.name} changed concurrently during optimization; aborting without replacing'
                )

            os.replace(tmp_path, path)

            # Clean any stale -wal/-shm left over from the replaced inode now that `path` is DELETE mode.
            for suffix in ('-wal', '-shm'):
                side = Path(str(path) + suffix)
                if side.exists():
                    side.unlink()

            after_size = path.stat().st_size
            return {
                'name': path.name,
                'status': 'optimized',
                'before_bytes': src_size,
                'after_bytes': after_size,
                'page_size': 16384,
                'indexes_added': len(needed_indexes),
            }
        except Exception:
            for candidate in (tmp_path, Path(str(tmp_path) + '-wal'), Path(str(tmp_path) + '-shm')):
                if candidate.exists():
                    candidate.unlink()
            raise


def optimize_home(data_home: Path = DEFAULT_DATA_HOME, only: list[str] | None = None, force: bool = False) -> list[dict[str, object]]:
    targets = only or list(REFERENCE_DBS)
    results: list[dict[str, object]] = []
    for name in targets:
        if name not in REFERENCE_DBS:
            raise ValueError(f'Not an allowed reference database: {name}')
        p = data_home / name
        if not p.exists():
            continue
        res = optimize_one(p, force=force)
        results.append(res)
    return results


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description='Atomically optimize reference *.sqlite3 files.')
    parser.add_argument('--data-home', type=Path, default=DEFAULT_DATA_HOME)
    parser.add_argument('--only', nargs='+', help='Specific reference DB filenames to optimize')
    parser.add_argument('--force', action='store_true', help='Re-run even if already 16 KiB + analyzed')
    args = parser.parse_args(argv)

    results = optimize_home(args.data_home, only=args.only, force=args.force)
    saved = 0
    for r in results:
        delta = int(r['before_bytes']) - int(r['after_bytes'])
        saved += delta
        print(
            f"{r['name']:24s} {r['status']:18s} "
            f"{int(r['before_bytes'])/1e6:7.1f} MB -> {int(r['after_bytes'])/1e6:7.1f} MB "
            f"(page={r['page_size']}, +indexes={r['indexes_added']})",
            flush=True,
        )
    print(f'Done: {len(results)} database(s), net saved {saved/1e6:.1f} MB', flush=True)
    return 0


if __name__ == '__main__':
    sys.exit(main())
