#!/usr/bin/env python3
"""Write the Berean Standard Bible as the public edition's study chapters (lane public-edition).

The public edition studies the BSB (public domain since 2023, berean.bible) where the author's build
studies the NASB95 from his vault. This writes the BSB in the vault's chapter format, which the
app's ScriptureParser reads, one file per chapter at NASB95's verse numbers (the library keys every
translation there), into native/build/public-bible/, which the public targets bundle:

    python3 scripts/bsb_chapters.py [--library <library.sqlite3>] [--out <folder>]

Verse numbers the BSB leaves out of its text (Matthew 17:21, Acts 8:37 and the like: they are in its
footnotes) are written as missing lines, never filled. `manifest.txt` is the SHA-256 of every file,
so the app can tell when an update brings different chapters.
"""
from __future__ import annotations

import argparse
import hashlib
import shutil
import sqlite3
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from server.wordstudy import BOOKS  # noqa: E402  the 66 books in order, as the app names them

DEFAULT_LIBRARY = ROOT / 'native' / 'build' / 'public-library' / 'library.sqlite3'
OUT = ROOT / 'native' / 'build' / 'public-bible'
RESOURCE = 'BSB'
# Translations keyed at the same (NASB95) verse numbers, for how many verses each chapter has.
COUNTERS = ('BSB', 'KJV', 'WEB', 'ASV')
LEFT_OUT = 'Not in the text of the Berean Standard Bible; see its footnotes.'
NEW_TESTAMENT_FROM = BOOKS.index('Matthew')


def clearable(out: Path, marker: str) -> None:
    """Refuses to clear a folder this script didn't make: one beside or inside the author's data
    home, his vault, his home or the repository, or one that holds anything but its own output."""
    out = out.expanduser().resolve()
    home = Path.home().resolve()
    private = [Path.home() / 'Library' / 'Application Support' / 'Words of Life', Path.home() / '40 Notes 3.0 (obsidian)',
               Path.home() / 'Downloads' / 'Words of Life data']
    for place in private:
        place = place.resolve()
        if out == place or place in out.parents or out in place.parents:
            raise SystemExit(f'refusing to write into {out}: it overlaps {place}')
    if out in (home, ROOT.resolve()) or out in home.parents:
        raise SystemExit(f'refusing to clear {out}')
    if out.exists() and any(out.iterdir()) and not (out / marker).exists():
        raise SystemExit(f'refusing to clear {out}: it holds files this script did not write (no {marker})')


def chapter_file(book: str, chapter: int, order: int, expected: int, verses: dict[int, str]) -> str:
    testament = 'NT' if order > NEW_TESTAMENT_FROM else 'OT'
    lines = ['---', f'book: {book}', f'chapter: {chapter}', f'testament: {testament}', f'book_order: {order}',
             f'verses: {expected}', f'translation: {RESOURCE}', 'type: scripture', '---', f'# {book} {chapter}']
    for n in range(1, expected + 1):
        text = ' '.join((verses.get(n) or '').split())
        if text:
            lines.append(f'{book} {chapter}:{n} — {text} ^v{n}')
        else:
            lines.append(f'> [!missing] {book} {chapter}:{n} — {LEFT_OUT} ^v{n}')
    return '\n'.join(lines) + '\n'


def build(library: Path, out: Path) -> dict:
    db = sqlite3.connect(f'file:{library}?mode=ro', uri=True)
    marks = ','.join('?' * len(COUNTERS))
    counts = {(b, c): n for b, c, n in db.execute(
        f'SELECT book, chapter, MAX(verse) FROM bible WHERE source IN ({marks}) GROUP BY book, chapter', COUNTERS)}
    text: dict[tuple[str, int], dict[int, str]] = {}
    for book, chapter, verse, body in db.execute('SELECT book, chapter, verse, text FROM bible WHERE source=?', (RESOURCE,)):
        text.setdefault((book, chapter), {})[verse] = body
    db.close()
    clearable(out, 'manifest.txt')
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    digest = hashlib.sha256()
    written = missing = 0
    for order, book in enumerate(BOOKS, 1):
        chapters = sorted(c for (b, c) in counts if b == book)
        if not chapters:
            raise SystemExit(f'no chapters for {book}')
        folder = out / f'{order:02d} {book}'
        folder.mkdir()
        for chapter in chapters:
            verses = text.get((book, chapter), {})
            expected = max(counts[(book, chapter)], max(verses, default=0))
            body = chapter_file(book, chapter, order, expected, verses)
            missing += sum(1 for n in range(1, expected + 1) if not (verses.get(n) or '').strip())
            path = folder / f'{book} {chapter:02d}.md'
            path.write_text(body, encoding='utf-8')
            written += 1
    for path in sorted(out.rglob('*.md')):
        digest.update(path.relative_to(out).as_posix().encode() + b'\0' + path.read_bytes())
    (out / 'manifest.txt').write_text(digest.hexdigest() + '\n')
    return {'chapters': written, 'missing': missing, 'manifest': digest.hexdigest()}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--library', type=Path, default=DEFAULT_LIBRARY)
    parser.add_argument('--out', type=Path, default=OUT)
    args = parser.parse_args()
    report = build(args.library, args.out)
    print(f"{report['chapters']} chapters, {report['missing']} verse numbers left out by the BSB, manifest {report['manifest'][:12]}")
    return 0 if report['chapters'] == 1189 else 1


if __name__ == '__main__':
    raise SystemExit(main())
