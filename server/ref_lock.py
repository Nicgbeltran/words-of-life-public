"""Advisory per-database file lock coordinating reference `*.sqlite3` publishers and optimizers.

Every reference database builder (`vault.py`, `library.py`, `books.py`, `sermons.py`, `meaning.py`,
etc.) and `scripts/optimize_reference_dbs.py` serialize writes and atomic pathname replacements
through `<parent>/.<db_name>.lock` via `fcntl.flock`, eliminating rename/overwrite races without
blocking read-only `?mode=ro` readers.
"""
from __future__ import annotations

import contextlib
import fcntl
import os
from pathlib import Path
from typing import Iterator


@contextlib.contextmanager
def reference_db_lock(db_path: Path, *, blocking: bool = True) -> Iterator[None]:
    """Acquire an exclusive advisory lock on `<parent>/.<db_name>.lock`."""
    target = Path(db_path)
    lock_path = target.parent / f'.{target.name}.lock'
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        flags = fcntl.LOCK_EX if blocking else (fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            fcntl.flock(fd, flags)
        except BlockingIOError as exc:
            raise RuntimeError(f'{target.name} is locked by another producer; aborting') from exc
        try:
            yield
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
    finally:
        os.close(fd)


def atomic_publish_db(temp: Path, target: Path) -> None:
    """Atomically replace `target` with `temp` under `target`'s advisory producer lock."""
    with reference_db_lock(target, blocking=True):
        os.replace(temp, target)
