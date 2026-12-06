import sqlite3
import tempfile
import unittest
from pathlib import Path

from server import crossrefs, tske

# A MySword module in the TSKe's shapes, with made-up words; the references point at real verses.
ROM_8_28 = ("<p> <strong>made up: </strong>\n<br/><a class='bible' href='#b45.8.35-45.8.39'>Rom 8:35-39</a>; "
            "<a class='bible' href='#b45.5.3-45.5.4'>5:3-4</a> \n<br/><a class='bible' href='#b1.50.20'>Gen 50:20</a> "
            "\n<br/><a class='bible' href='#b10.15.1'>2Sa 15:1</a>-<a class='bible' href='#b10.18.33'>2Sa 18:33</a> "
            "\n<br/><a class='bible' href='#b45.8.28'>Rom 8:28</a> \n<br/> \n<br/><strong>other words: </strong>"
            "\n<br/><a class='bible' href='#b19.3.0'>Psa 3:0</a>, <a class='strong' href='#sH2053'>H2053</a> "
            "\n<br/> \n<br/><strong>Reciprocal: </strong>\n<br/><a class='bible' href='#b1.42.36'>Gen 42:36</a> - made-up words "
            "\n<br/><a class='bible' href='#b19.20.4'>Psa 20:4</a> - <em>General </em> </p>")
PSALM_TITLE = ("<p> AM 1, BC 2 <strong>Title </strong>\n<br/>A made-up note, <em>slanted</em>. \n<br/> \n<br/>"
               "<strong>when: </strong>\n<br/><a class='bible' href='#b10.15.1'>2Sa 15:1</a> </p>")
TABLE = ("<p> Made-up census.</p><table><tr><td> </p><p><strong>\n</strong></p><p>Tribe</td><td>\n<strong>First</td><td>"
         "\n</strong></td><td></td></tr><tr><td>\n<strong>Judah</td><td>\n</strong>1</td><td></td></tr></table></strong>"
         "<br/><p>After it.</p>")
OVERVIEW = "<p> <strong>Overview </strong>\n<br/><a class='bible' href='#b45.8.1'>Rom 8:1</a>, made up; </p>"


def module(path, rows):
    db = sqlite3.connect(path)
    db.executescript('''CREATE TABLE commentary(id INTEGER PRIMARY KEY AUTOINCREMENT, book INTEGER, chapter INTEGER,
                          fromverse INTEGER, toverse INTEGER, data TEXT);
                        CREATE TABLE details(title TEXT, abbreviation TEXT, description TEXT, comments TEXT, author TEXT,
                          version TEXT);''')
    db.execute("INSERT INTO details VALUES('TSKe','TSKe','','','','1.2')")
    db.executemany('INSERT INTO commentary(book,chapter,fromverse,toverse,data) VALUES(?,?,?,?,?)', rows)
    db.commit()
    db.close()


class Parsing(unittest.TestCase):
    def test_groups_lines_and_references(self):
        groups = tske.parse(ROM_8_28)
        self.assertEqual([(g['k'], g['h']) for g in groups], [('phrase', 'made up'), ('phrase', 'other words'), ('reciprocal', '')])
        first = groups[0]['lines']
        self.assertEqual(first[0], [{'r': ['Romans', 8, 35, 8, 39], 'l': 'Rom 8:35-39'}, {'t': '; '},
                                    {'r': ['Romans', 5, 3, 5, 4], 'l': '5:3-4'}])
        # Two links joined by a dash are one passage over chapters.
        self.assertEqual(first[2], [{'r': ['2 Samuel', 15, 1, 18, 33], 'l': '2Sa 15:1-2Sa 18:33'}])
        # A psalm's title (verse 0) is its first verse; a Strong's number stays a number.
        self.assertEqual(groups[1]['lines'][0], [{'r': ['Psalms', 3, 1, 3, 1], 'l': 'Psa 3:0'}, {'t': ', '}, {'s': 'H2053'}])
        self.assertEqual(groups[2]['lines'][1], [{'r': ['Psalms', 20, 4, 20, 4], 'l': 'Psa 20:4'}, {'t': ' - '},
                                                 {'t': 'General', 'y': 'i'}])

    def test_notes_tables_and_outlines(self):
        groups = tske.parse(PSALM_TITLE)
        self.assertEqual(groups[0]['k'], 'note')
        self.assertEqual(groups[0]['lines'][0], [{'t': 'AM 1, BC 2 '}, {'t': 'Title', 'y': 'b'}])
        self.assertEqual(groups[0]['lines'][1], [{'t': 'A made-up note, '}, {'t': 'slanted', 'y': 'i'}, {'t': '.'}])
        table = tske.parse(TABLE)
        self.assertEqual(tske.plain(table), 'Made-up census. / Tribe ·  First / Judah ·  1 / After it.')
        self.assertEqual(tske.parse(OVERVIEW)[0]['k'], 'overview')

    def test_references_leave_out_the_verse_itself(self):
        found = list(tske.references(tske.parse(ROM_8_28)))
        self.assertIn((['Romans', 8, 28, 8, 28], False), found)  # read_module drops it for Rom 8:28 itself
        self.assertIn((['Genesis', 42, 36, 42, 36], True), found)


class Loading(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)
        self.module = self.home / 'tske.cmt.mybible'
        rows = [(45, 8, 28, 28, ROM_8_28), (19, 3, 1, 1, PSALM_TITLE), (45, 8, 0, 0, OVERVIEW), (4, 1, 21, 21, TABLE)]
        # Enough made-up entries for the loader to believe it's the TSKe.
        rows += [(1, c, v, v, f"<p> <strong>w: </strong>\n<br/><a class='bible' href='#b2.{c}.{v}'>Ex {c}:{v}</a>; "
                               f"<a class='bible' href='#b3.{c}.{v}'>Lev {c}:{v}</a>; <a class='bible' href='#b4.{c}.{v}'>Nu {c}:{v}</a>; "
                               f"<a class='bible' href='#b5.{c}.{v}'>De {c}:{v}</a>; <a class='bible' href='#b6.{c}.{v}'>Jos {c}:{v}</a>"
                               f"; <a class='bible' href='#b7.{c}.{v}'>Jud {c}:{v}</a>; <a class='bible' href='#b8.{c}.{v}'>Ru {c}:{v}"
                               f"</a>; <a class='bible' href='#b9.{c}.{v}'>1Sa {c}:{v}</a>; <a class='bible' href='#b10.{c}.{v}'>2Sa "
                               f"{c}:{v}</a>; <a class='bible' href='#b11.{c}.{v}'>1Ki {c}:{v}</a></p>")
                 for c in range(1, 41) for v in range(1, 31)]
        module(self.module, rows)
        (self.home / 'openbible.txt').write_text('From Verse\tTo Verse\tVotes\nRom.8.28\tEph.1.11\t52\n')
        crossrefs.load(self.home, self.home / 'openbible.txt')

    def tearDown(self):
        self.tmp.cleanup()

    def test_load_keep_and_read(self):
        verses, refs = tske.load(self.home, self.module)
        self.assertEqual(verses, 1204)
        db = sqlite3.connect(crossrefs.database(self.home))
        got = db.execute("SELECT to_book,to_chapter,to_start,to_end_chapter,to_end,reciprocal FROM tsk_refs "
                         "WHERE from_book='Romans' AND from_chapter=8 AND from_verse=28 ORDER BY rowid").fetchall()
        db.close()
        # Every reference once, the verse itself left out, the reciprocals marked.
        self.assertEqual(got, [('Romans', 8, 35, 8, 39, 0), ('Romans', 5, 3, 5, 4, 0), ('Genesis', 50, 20, 50, 20, 0),
                               ('2 Samuel', 15, 1, 18, 33, 0), ('Psalms', 3, 1, 3, 1, 0), ('Genesis', 42, 36, 42, 36, 1),
                               ('Psalms', 20, 4, 20, 4, 1)])
        self.assertEqual([g['h'] for g in tske.entry(self.home, 'Romans', 8, 28)], ['made up', 'other words', ''])
        self.assertEqual(tske.entry(self.home, 'Romans', 8, 0)[0]['k'], 'overview')
        self.assertIsNone(tske.entry(self.home, 'Romans', 8, 27))
        # OpenBible's loaded again: the TSKe stays.
        crossrefs.load(self.home, self.home / 'openbible.txt')
        self.assertTrue(tske.installed(self.home))
        self.assertEqual(len(tske.entry(self.home, 'Romans', 8, 28)), 3)

    def test_refuses_what_isnt_the_tske(self):
        small = self.home / 'small.mybible'
        module(small, [(45, 8, 28, 28, ROM_8_28)])
        with self.assertRaises(ValueError):
            tske.load(self.home, small)
        self.assertFalse(tske.installed(self.home))


if __name__ == '__main__':
    unittest.main()
