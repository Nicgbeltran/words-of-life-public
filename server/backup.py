"""Copies of the study off this disk: iCloud Drive/Words of Life/Backups, one file per day.

The Archive beside the database is a readable mirror on the same disk, not a backup. Each day's
file is the study export (the same JSON `--restore` reads) and is replaced as the day goes on, at
most every few minutes, so it holds that day's last state; earlier days stay as they were. The
newest 30 days are kept, and the last copy of each of the 12 months before them (as the native
app's Backups). `WORDS_OF_LIFE_BACKUPS` names another folder; an empty value turns copies off.
"""
import json
import os
import time
from datetime import date
from pathlib import Path

ICLOUD_DRIVE = Path.home() / 'Library/Mobile Documents/com~apple~CloudDocs'
MIN_SECONDS = 300


def backup_folder():
    chosen = os.environ.get('WORDS_OF_LIFE_BACKUPS')
    if chosen is not None:
        return Path(chosen) if chosen.strip() else None
    return ICLOUD_DRIVE / 'Words of Life/Backups' if ICLOUD_DRIVE.is_dir() else None


def has_study(db):
    return any(db.execute(f'SELECT 1 FROM {t} LIMIT 1').fetchone() for t in ['notes', 'marks', 'bookmarks'])


def backup(db, folder, today=None, force=False):
    """Write today's copy if it is missing or older than MIN_SECONDS. Returns the file written, or None."""
    from server.store import export_study  # store imports this module
    if folder is None or not has_study(db):
        return None
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / f'study-{(today or date.today()).isoformat()}.json'
    if not force and target.exists() and time.time() - target.stat().st_mtime < MIN_SECONDS:
        return None
    temp = target.with_suffix('.tmp')
    temp.write_text(json.dumps(export_study(db), ensure_ascii=False, indent=1))
    temp.replace(target)
    prune(folder)
    return target


def prune(folder):
    names = sorted((p.name for p in Path(folder).glob('study-????-??-??.json')), reverse=True)
    keep = set(names[:30])
    months = set()
    for name in names[30:]:
        month = name[6:13]
        if len(months) < 12 and month not in months:
            months.add(month)
            keep.add(name)
    for name in names:
        if name not in keep:
            (Path(folder) / name).unlink()


def status(folder):
    if folder is None:
        return {'folder': None, 'latest': None, 'saved_at': None, 'copies': 0}
    names = sorted(p.name for p in Path(folder).glob('study-????-??-??.json')) if Path(folder).is_dir() else []
    latest = Path(folder) / names[-1] if names else None
    return {'folder': str(folder), 'latest': latest.name if latest else None,
            'saved_at': latest.stat().st_mtime if latest else None, 'copies': len(names)}
