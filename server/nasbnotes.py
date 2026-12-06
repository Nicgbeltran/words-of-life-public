"""NASB's translators' notes ("Lit hour", "Or descendants", "Early mss do not contain this v"),
its italics (words the translators supplied), its section headings, psalm titles, Psalm 119's
stanzas and the Psalter's five books, for the reader. Built from the author's own NASB
1995 e-book by `scripts/nasb95_ebook.py notes` into `nasb95-notes.sqlite3` beside the study:
derived data, never exported, built again at any time. Each chapter's notes carry the hash of
the chapter text they were read against, and are served only while the study holds that very
text, since their offsets count its characters."""
import json
import sqlite3
from pathlib import Path


def database(home):
    return Path(home) / 'nasb95-notes.sqlite3'


def chapter_notes(study, home, data):
    path = database(home)
    if not path.exists():
        return {'installed': False, 'verses': []}
    book, chapter = data.get('book'), int(data.get('chapter'))
    current = study.execute("SELECT hash FROM chapters WHERE resource='NASB95' AND book=? AND chapter=?",
                            (book, chapter)).fetchone()
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        built = db.execute('SELECT hash FROM chapters WHERE book=? AND chapter=?', (book, chapter)).fetchone()
        attribution = db.execute('SELECT attribution FROM source').fetchone()[0]
        if not built or not current or built[0] != current[0]:
            return {'installed': True, 'current': False, 'attribution': attribution, 'verses': []}
        verses = {}
        for verse, start, end in db.execute('SELECT verse,start,"end" FROM italics WHERE book=? AND chapter=? ORDER BY verse,start',
                                            (book, chapter)):
            verses.setdefault(verse, {'verse': verse, 'italics': [], 'notes': []})['italics'].append([start, end])
        for verse, offset, letter, text in db.execute('''SELECT verse,"offset",letter,text FROM notes
                WHERE book=? AND chapter=? ORDER BY verse,"offset",letter''', (book, chapter)):
            verses.setdefault(verse, {'verse': verse, 'italics': [], 'notes': []})['notes'].append(
                {'offset': offset, 'letter': letter, 'text': text})
        try:  # a file built before 0.28 has no headings
            headings = [{'verse': verse, 'at': at, 'kind': kind, 'text': text, 'italics': json.loads(italics), 'notes': json.loads(notes)}
                        for verse, at, kind, text, italics, notes in db.execute(
                            'SELECT verse,"at",kind,text,italics,notes FROM headings WHERE book=? AND chapter=? ORDER BY position',
                            (book, chapter))]
        except sqlite3.OperationalError:
            headings = []
    finally:
        db.close()
    return {'installed': True, 'current': True, 'attribution': attribution, 'verses': [verses[v] for v in sorted(verses)],
            'headings': headings}
