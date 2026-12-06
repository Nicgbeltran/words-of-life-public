import sqlite3
import sys
import unittest
from pathlib import Path

from server import language, lexicons
from server.library import BOOKS

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import bdb_abbreviations as extract  # noqa: E402

# BDB's list's shapes (its 1906 front matter); the meanings are shortened.
FOUND = [{'a': 'Che', 'm': 'T. K. Cheyne.'}, {'a': 'Che Founders', 'm': 'Id., Founders of OT Criticism'},
         {'a': 'Wild(eb)', 'm': 'G. Wildeboer.'}, {'a': 'ZKW, or ZKWL', 'm': 'Z. f. kirchl. Wiss.'},
         {'a': 'VOJ', 'm': 'Vienna Oriental Journal.'}, {'a': 'WZKM', 'm': 'VOJ, q.v.'},
         {'a': 'Ps', 'm': 'Psalms, Psalmen.'}, {'a': 'Jer', 'm': 'Jerome; also Jerusalem.'}, {'a': 'The', 'm': 'O. Thenius.'},
         {'a': 'cstr.', 'm': 'construct.'}, {'a': 'J', 'm': 'Jehovist.'}, {'a': 'A', 'm': 'Alexandrine MS. of Septuagint.'},
         {'a': 'Kt', 'm': 'Kƒthibh.'}]


class Abbreviations(unittest.TestCase):
    def test_the_list_read_as_the_book_means_it(self):
        found = extract.resolve([dict(e) for e in FOUND])
        by = {e['a']: e['m'] for e in found}
        self.assertEqual(by['Che Founders'], 'T. K. Cheyne, Founders of OT Criticism')  # "Id." as the scholar
        self.assertEqual(by['Kt'], 'Kᵉthîbh.')  # the PDF's glyph for a raised e
        rows = {r[0]: r for r in lexicons.abbreviation_rows(found, BOOKS)}
        # Spellings: an optional part either way; "or" alternatives both.
        self.assertIn('Wild', rows)
        self.assertIn('Wildeb', rows)
        self.assertIn('ZKW', rows)
        self.assertIn('ZKWL', rows)
        self.assertEqual(rows['WZKM'][1], 'Vienna Oriental Journal.')  # "VOJ, q.v.": what VOJ is
        # Left out: a book of the Bible, Jerome (Jeremiah's references), words and initials.
        for gone in ('Ps', 'Jer', 'The', 'A'):
            self.assertNotIn(gone, rows)
        # Scholars' and works' sigla are dotted under; grammar's and the sources' only listed.
        self.assertEqual((rows['Che'][3], rows['cstr.'][3], rows['J'][3]), (1, 0, 0))

    def test_an_entry_names_the_ones_it_uses(self):
        db = sqlite3.connect(':memory:')
        db.executescript(language.SCHEMA)
        rows = lexicons.abbreviation_rows(extract.resolve([dict(e) for e in FOUND]), BOOKS)
        db.executemany('INSERT INTO language_abbreviations VALUES(?,?,?,?,?)', [('bdb', *r) for r in rows])
        found = language.abbreviations(db, 'bdb')
        text = 'cf. Che Founders 12; Che, cstr. (J) but J. Wellhausen and Cheyne; ZKWL 4'
        self.assertEqual([a for a, _ in language.abbreviations_in(text, found)], ['Che Founders', 'Che', 'cstr.', 'J', 'ZKWL'])
        self.assertIsNone(language.abbreviations(db, 'lsj'))


if __name__ == '__main__':
    unittest.main()
