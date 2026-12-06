"""Cross-references from OpenBible.info (CC BY: "Cross-references from OpenBible.info"), drawn
from the public-domain Treasury of Scripture Knowledge and ranked by readers' votes.

They are reference data, not study content: they live in their own database beside the study
(`crossrefs.sqlite3` in the data home), are never exported, and can be loaded again at any time:

    python3 -m server.crossrefs ~/Downloads/cross-references.zip

The file is OpenBible's `cross_references.txt` (or the zip it comes in): a header line, then
`From Verse<TAB>To Verse<TAB>Votes` with OSIS references such as `Gen.1.1` and `Prov.8.22-Prov.8.30`.
Only the text of your own library is ever shown with them.
"""
import argparse
import io
import sqlite3
import sys
import zipfile
from pathlib import Path

ATTRIBUTION = 'Cross-references from OpenBible.info, CC BY'
OSIS = {
    'Gen': 'Genesis', 'Exod': 'Exodus', 'Lev': 'Leviticus', 'Num': 'Numbers', 'Deut': 'Deuteronomy',
    'Josh': 'Joshua', 'Judg': 'Judges', 'Ruth': 'Ruth', '1Sam': '1 Samuel', '2Sam': '2 Samuel',
    '1Kgs': '1 Kings', '2Kgs': '2 Kings', '1Chr': '1 Chronicles', '2Chr': '2 Chronicles', 'Ezra': 'Ezra',
    'Neh': 'Nehemiah', 'Esth': 'Esther', 'Job': 'Job', 'Ps': 'Psalms', 'Prov': 'Proverbs',
    'Eccl': 'Ecclesiastes', 'Song': 'Song of Solomon', 'Isa': 'Isaiah', 'Jer': 'Jeremiah',
    'Lam': 'Lamentations', 'Ezek': 'Ezekiel', 'Dan': 'Daniel', 'Hos': 'Hosea', 'Joel': 'Joel', 'Amos': 'Amos',
    'Obad': 'Obadiah', 'Jonah': 'Jonah', 'Mic': 'Micah', 'Nah': 'Nahum', 'Hab': 'Habakkuk', 'Zeph': 'Zephaniah',
    'Hag': 'Haggai', 'Zech': 'Zechariah', 'Mal': 'Malachi', 'Matt': 'Matthew', 'Mark': 'Mark', 'Luke': 'Luke',
    'John': 'John', 'Acts': 'Acts', 'Rom': 'Romans', '1Cor': '1 Corinthians', '2Cor': '2 Corinthians',
    'Gal': 'Galatians', 'Eph': 'Ephesians', 'Phil': 'Philippians', 'Col': 'Colossians',
    '1Thess': '1 Thessalonians', '2Thess': '2 Thessalonians', '1Tim': '1 Timothy', '2Tim': '2 Timothy',
    'Titus': 'Titus', 'Phlm': 'Philemon', 'Heb': 'Hebrews', 'Jas': 'James', '1Pet': '1 Peter', '2Pet': '2 Peter',
    '1John': '1 John', '2John': '2 John', '3John': '3 John', 'Jude': 'Jude', 'Rev': 'Revelation',
}
SHOWN = 12


def database(home):
    return Path(home) / 'crossrefs.sqlite3'


def parse_osis(text):
    """`Rom.8.28` -> (book, chapter, verse); None for anything else."""
    parts = text.strip().split('.')
    if len(parts) != 3 or parts[0] not in OSIS or not parts[1].isdigit() or not parts[2].isdigit():
        return None
    chapter, verse = int(parts[1]), int(parts[2])
    return (OSIS[parts[0]], chapter, verse) if chapter >= 1 and verse >= 1 else None


def parse_line(line):
    """One row: (from_book, from_chapter, from_verse, to_book, to_chapter, to_start, to_end_chapter, to_end, votes)."""
    fields = line.rstrip('\n').split('\t')
    if len(fields) < 3:
        return None
    source = parse_osis(fields[0])
    span = fields[1].split('-')
    first = parse_osis(span[0])
    last = parse_osis(span[1]) if len(span) == 2 else first
    try:
        votes = int(fields[2])
    except ValueError:
        return None
    if not source or not first or not last or len(span) > 2:
        return None
    if last[0] != first[0]:
        # A span into the next book (2 Chr 36:22–Ezra 1:3) is kept from its first verse, marked as
        # continuing past its chapter.
        return (*source, *first, first[1] + 1, 0, votes)
    if (last[1], last[2]) < (first[1], first[2]):
        return None
    return (*source, *first, last[1], last[2], votes)


def read_text(path):
    path = Path(path)
    if path.suffix.lower() == '.zip':
        with zipfile.ZipFile(path) as archive:
            names = [n for n in archive.namelist() if n.endswith('.txt')]
            if not names:
                raise ValueError('No cross_references.txt in that zip')
            return archive.read(names[0]).decode('utf-8')
    return path.read_text(encoding='utf-8')


def load(home, path):
    """Replaces the cross-references with the file's. Returns (kept, skipped)."""
    rows, skipped = [], 0
    for number, line in enumerate(io.StringIO(read_text(path))):
        if number == 0 and line.startswith('From'):
            continue
        if not line.strip():
            continue
        row = parse_line(line)
        if row is None:
            skipped += 1
        else:
            rows.append(row)
    if not rows:
        raise ValueError('No cross-references found in that file')
    target = database(home)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        db.executescript('''
            CREATE TABLE crossrefs(from_book TEXT, from_chapter INTEGER, from_verse INTEGER, to_book TEXT,
              to_chapter INTEGER, to_start INTEGER, to_end_chapter INTEGER, to_end INTEGER, votes INTEGER);
            CREATE TABLE source(name TEXT, rows INTEGER, attribution TEXT);''')
        db.executemany('INSERT INTO crossrefs VALUES(?,?,?,?,?,?,?,?,?)', rows)
        db.execute('CREATE INDEX crossrefs_from ON crossrefs(from_book,from_chapter,from_verse)')
        db.execute('INSERT INTO source VALUES(?,?,?)', (Path(path).name, len(rows), ATTRIBUTION))
        # The Treasury of Scripture Knowledge, Enhanced (server/tske.py) stays when OpenBible's are loaded again.
        if target.exists():
            from server import tske
            old = sqlite3.connect(f'file:{target}?mode=ro', uri=True)
            try:
                tske.copy_into(db, old)
            finally:
                old.close()
        db.commit()
    finally:
        db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return len(rows), skipped


def installed(home):
    return database(home).exists()


def for_verses(study, home, data):
    """The strongest cross-references from the chosen verses, with your library's text of each."""
    if not installed(home):
        return {'installed': False, 'references': []}
    book, chapter = data.get('book'), int(data.get('chapter'))
    start = int(data.get('start'))
    end = int(data.get('end') or start)
    if not 1 <= start <= end or end - start > 50:
        raise ValueError('Choose up to 50 verses')
    limit = min(50, int(data.get('limit') or SHOWN))
    refs = sqlite3.connect(database(home))
    refs.row_factory = sqlite3.Row
    try:
        found = refs.execute('''SELECT to_book,to_chapter,to_start,to_end_chapter,to_end,MAX(votes) AS votes,
              MIN(from_verse) AS from_verse FROM crossrefs WHERE from_book=? AND from_chapter=? AND from_verse BETWEEN ? AND ?
              GROUP BY to_book,to_chapter,to_start,to_end_chapter,to_end ORDER BY votes DESC,to_book,to_chapter,to_start''',
                             (book, chapter, start, end)).fetchall()
    finally:
        refs.close()
    result = []
    for r in found:
        # Shown within one chapter (the reader's unit); a span into the next chapter shows to the chapter's end.
        last = r['to_end'] if r['to_end_chapter'] == r['to_chapter'] else 999
        verses = [dict(v) for v in study.execute('''SELECT verse,text FROM verses WHERE resource='NASB95' AND book=?
            AND chapter=? AND verse BETWEEN ? AND ? AND missing=0 ORDER BY verse''', (r['to_book'], r['to_chapter'], r['to_start'], last))]
        if not verses:
            continue  # a verse this edition numbers differently
        result.append({'book': r['to_book'], 'chapter': r['to_chapter'], 'start': r['to_start'],
                       'end': verses[-1]['verse'], 'votes': r['votes'], 'from_verse': r['from_verse'],
                       'continues': r['to_end_chapter'] != r['to_chapter'], 'verses': verses})
        if len(result) >= limit:
            break
    return {'installed': True, 'references': result, 'total': len(found), 'attribution': ATTRIBUTION}


def main(argv=None):
    parser = argparse.ArgumentParser(description='Load OpenBible.info cross-references into Words of Life.')
    parser.add_argument('file', type=Path, help='cross_references.txt, or the zip it comes in')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    import os
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    kept, skipped = load(home, args.file)
    print(f'Loaded {kept:,} cross-references' + (f' ({skipped:,} lines skipped)' if skipped else '') + f'. {ATTRIBUTION}.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
