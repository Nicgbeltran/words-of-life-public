import sqlite3
import tempfile
import unittest
from pathlib import Path

from server import nasb_align as na

# Made-up verses and glosses (none is Scripture): each original word is a dict as load_originals makes it.


def word(position, strong, gloss, bsb=None, order=0.0):
    w = {'position': position, 'strong': strong, 'gloss': gloss, 'order': order}
    if bsb is not None:
        w['bsb'] = bsb
    return w


class NasbAlignTests(unittest.TestCase):
    def test_words_are_counted_as_the_app_counts_them(self):
        self.assertEqual(na.tokens('“The heron’s well-being, O LORD.'), ['The', 'heron’s', 'well-being', 'O', 'LORD'])

    def test_a_word_meets_the_original_whose_english_here_agrees(self):
        originals = [word(1, 'G9001', 'heron', 'the heron', 0.0), word(2, 'G9002', 'waded', 'waded', 1.0)]
        found = na.align_verse('The heron waded', originals, na.Renderings())
        self.assertEqual(found[1][:3], (1, 'G9001', 'here'))
        self.assertEqual(found[2][:3], (2, 'G9002', 'here'))

    def test_nasb_words_reach_the_plainer_english_others_use(self):
        originals = [word(1, 'H9001', 'covenant loyalty his', 'His loving devotion', 0.5)]
        found = na.align_verse('His lovingkindness', originals, na.Renderings())
        self.assertEqual(found[1][0], 1)

    def test_how_a_word_is_rendered_elsewhere_places_it(self):
        renderings = na.Renderings()
        for _ in range(3):
            renderings.add('G9003', 'marsh')
        originals = [word(1, 'G9003', 'wetland', 'wetland', 0.0)]
        self.assertEqual(na.align_verse('marsh', originals, renderings)[0][2], 'elsewhere')

    def test_of_two_small_words_the_nearer_one_wins(self):
        originals = [word(1, 'G3588', 'the', 'the', 0.0), word(2, 'G9004', 'heron', 'heron', 0.25),
                     word(3, 'G3588', 'the', 'the', 0.75), word(4, 'G9005', 'reed', 'reed', 1.0)]
        found = na.align_verse('the heron and the reed', originals, na.Renderings())
        self.assertEqual(found[0][0], 1)
        self.assertEqual(found[3][0], 3)
        self.assertNotIn(2, found)  # "and" has no original here

    def test_the_one_word_left_between_placed_words_meets_the_one_original_left(self):
        originals = [word(1, 'G9006', 'heron', 'heron', 0.0), word(2, 'G9007', 'zzz', 'zzz', 0.5),
                     word(3, 'G9008', 'reed', 'reed', 1.0)]
        found = na.align_verse('heron sedge reed', originals, na.Renderings())
        self.assertEqual(found[1][:3], (2, 'G9007', 'between'))

    def test_a_word_nothing_supports_gets_no_link(self):
        originals = [word(1, 'G9009', 'heron', 'heron', 0.0)]
        self.assertEqual(na.align_verse('heron sedge', originals, na.Renderings()), {0: (1, 'G9009', 'here', 3.0)})

    def test_a_word_in_italics_gets_no_link(self):
        originals = [word(1, 'G9012', 'heron is', 'heron is', 0.5)]
        found = na.align_verse('heron is', originals, na.Renderings(), italics=[(6, 8)])
        self.assertEqual(sorted(found), [0])

    def test_build_writes_links_with_each_verses_hash(self):
        with tempfile.TemporaryDirectory() as d:
            home = Path(d)
            w = sqlite3.connect(home / 'wordstudy.sqlite3')
            w.execute('CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT,'
                      ' original TEXT, translit TEXT, gloss TEXT, strong TEXT, grammar TEXT)')
            w.executemany('INSERT INTO words VALUES(?,?,?,?,?,?,?,?,?,?)', [
                ('Mark', 1, 1, 1, 'Greek', 'α', 'a', 'heron', 'G9010', ''), ('Mark', 1, 1, 2, 'Greek', 'β', 'b', 'waded', 'G9011', '')])
            w.commit()
            lib = sqlite3.connect(home / 'library.sqlite3')
            lib.execute('CREATE TABLE bsb_words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, original_order INTEGER,'
                        ' language TEXT, original TEXT, translit TEXT, parsing TEXT, strong TEXT, english TEXT, punct TEXT)')
            lib.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', [
                ('Mark', 1, 1, 1, 1, 'Greek', 'α', 'a', '', 'G9010', 'The heron', ''),
                ('Mark', 1, 1, 2, 2, 'Greek', 'β', 'b', '', 'G9011', 'waded', '')])
            lib.commit()
            nasb = sqlite3.connect(home / 'Library.sqlite')
            nasb.execute('CREATE TABLE verses(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, missing INTEGER)')
            nasb.execute("INSERT INTO verses VALUES('NASB95','Mark',1,1,'The heron waded.',0)")
            nasb.commit()
            out = home / 'nasb_align.sqlite3'
            self.assertEqual(na.build(home, home / 'Library.sqlite', out, log=lambda _: None), 3)
            db = sqlite3.connect(out)
            self.assertEqual(db.execute('SELECT book, words, hash FROM verses').fetchone(),
                             ('Mark', 3, na.verse_hash('The heron waded.')))
            self.assertEqual(db.execute('SELECT word, position, strong, method FROM links ORDER BY word').fetchall(),
                             [(0, 1, 'G9010', 0), (1, 1, 'G9010', 0), (2, 2, 'G9011', 0)])


if __name__ == '__main__':
    unittest.main()
