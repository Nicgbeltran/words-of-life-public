import sqlite3
import tempfile
import unittest
from pathlib import Path

from server import nasb_align as na
from server import bible_renderings as r

# Made-up verses, glosses and tags (none is Scripture or real TTESV data).


def word(position, strong, gloss, bsb=None):
    w = {'position': position, 'strong': strong, 'gloss': gloss, 'order': 0.0}
    if bsb is not None:
        w['bsb'] = bsb
    return w


class PhraseTests(unittest.TestCase):
    def test_small_words_come_off_either_end_while_a_word_with_more_stays(self):
        self.assertEqual(r.phrase(['to', 'the', 'LORD']), 'LORD')
        self.assertEqual(r.phrase(['kindness', 'of', 'the']), 'kindness')
        self.assertEqual(r.phrase(['shall', 'not', 'perish']), 'perish')
        self.assertEqual(r.phrase(['in']), 'in')

    def test_numbers_are_written_as_the_app_writes_them(self):
        self.assertEqual(r.bare('H2617A'), 'H2617')
        self.assertEqual(r.bare('G25'), 'G0025')
        self.assertEqual(r.bare('H07225'), 'H7225')
        self.assertIsNone(r.bare('G0100419'))

    def test_every_book_of_the_library_has_its_ttesv_name(self):
        self.assertEqual(len(r.BOOKS), 66)
        self.assertEqual(len(set(r.BOOK_OF)), 66)
        self.assertEqual(r.BOOK_OF['Jhn'], 'John')
        self.assertEqual(r.BOOK_OF['Song'], 'Song of Solomon')


class RowsTests(unittest.TestCase):
    def test_one_row_per_original_word_its_words_in_english_order(self):
        words = ['The', 'heron', 'waded', 'through', 'the', 'marsh']
        links = {1: (1, 'G9001', 'here'), 2: (2, 'G9002', 'here'), 3: (3, 'G9003', 'between'), 5: (3, 'G9003', 'here')}
        rows = r.rows_for_verse('NIV', 'John', 1, 1, words, links)
        self.assertEqual([(row[1], row[5], row[6], row[7]) for row in rows],
                         [('G9001', 1, 'heron', 0), ('G9002', 2, 'waded', 0), ('G9003', 3, 'through marsh', 2)])

    def test_an_unlinked_word_has_no_row(self):
        rows = r.rows_for_verse('NIV', 'John', 1, 1, ['The', 'heron'], {})
        self.assertEqual(rows, [])

    def test_a_pronoun_alone_is_dropped_unless_the_word_is_rendered_so(self):
        small = r.SmallWords()
        for _ in range(3):
            small.add('G9005', 'in')
            small.add('G9004', 'house')
        links = {0: (1, 'G9004', 'here'), 1: (2, 'G9005', 'here')}
        rows = r.rows_for_verse('NIV', 'John', 1, 1, ['your', 'in'], links, small)
        self.assertEqual([row[6] for row in rows], ['in'])

    def test_a_small_word_carrying_a_rendering_doesnt_make_it_one(self):
        small = r.SmallWords()
        for _ in range(5):
            small.add('H9006', '[the] loving devotion')
        rows = r.rows_for_verse('NASB95', 'Psalms', 1, 1, ['the'], {0: (1, 'H9006', 'here')}, small)
        self.assertEqual(rows, [])


class TtesvTests(unittest.TestCase):
    def write(self, text):
        folder = Path(tempfile.mkdtemp())
        path = folder / 'ttesv.txt'
        path.write_text(text, encoding='utf-8')
        return path

    def test_cells_name_places_and_numbers(self):
        path = self.write('header line\n$Jhn 1:1\t01=<9001>\t02+03=<9002>\t04=<9003>+<9004>\t930=<9005>\t\n'
                          '$Gen 1:1\t01=<09001>\n')
        tags = r.parse_ttesv(path)
        self.assertEqual(tags[('John', 1, 1)], [([1], ['G9001']), ([2, 3], ['G9002']), ([4], ['G9003', 'G9004'])])
        self.assertEqual(tags[('Genesis', 1, 1)], [([1], ['H9001'])])

    def test_tags_land_on_the_words_their_numbers_are_rendered_by(self):
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9002', 'waded'), word(3, 'G9003', 'marsh')]
        tags = [([1], ['G9001']), ([2], ['G9002']), ([4], ['G9003'])]
        placed = r.place_ttesv('heron waded the marsh', tags, originals, na.Renderings())
        self.assertEqual(placed, {0: (1, 'G9001', 'tagged'), 1: (2, 'G9002', 'tagged'), 3: (3, 'G9003', 'tagged')})

    def test_ttesv_counts_hyphens_and_possessives_as_words_of_their_own(self):
        text = "Ada's heron-in-reeds waded"
        self.assertEqual([(w, k) for w, k, _, _ in r.ttesv_words(text)],
                         [('Ada', 0), ("'s", 0), ('heron', 1), ('in', 1), ('reeds', 1), ('waded', 2)])
        originals = [word(1, 'G9001', 'Ada'), word(2, 'G9002', 'heron'), word(3, 'G9003', 'waded')]
        tags = [([1, 2], ['G9001']), ([3, 5], ['G9002']), ([6], ['G9003'])]
        placed = r.place_ttesv(text, tags, originals, na.Renderings())
        words = r.ttesv_words(text)
        self.assertEqual(r.token_links(words, placed), {0: (1, 'G9001', 'tagged'), 1: (2, 'G9002', 'tagged'), 2: (3, 'G9003', 'tagged')})
        rows = r.rows_for_spans('ESV', 'John', 1, 1, text, words, placed)
        self.assertEqual([(row[1], row[6]) for row in rows], [('G9001', "Ada's"), ('G9002', 'heron reeds'), ('G9003', 'waded')])

    def test_the_parts_of_one_word_keep_their_own_original_words(self):
        text = 'heron-in-reeds waded'
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9004', 'reeds'), word(3, 'G9003', 'waded')]
        tags = [([1], ['G9001']), ([3], ['G9004']), ([4], ['G9003'])]
        words = r.ttesv_words(text)
        placed = r.place_ttesv(text, tags, originals, na.Renderings())
        rows = r.rows_for_spans('ESV', 'John', 1, 1, text, words, placed)
        self.assertEqual([(row[1], row[5], row[6]) for row in rows], [('G9001', 1, 'heron'), ('G9004', 2, 'reeds'), ('G9003', 3, 'waded')])

    def test_tags_moved_along_by_an_extra_word_at_the_end_are_dropped(self):
        # TTESV's text "heron waded marsh reeds"; this one has a word more before the last.
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9002', 'waded'), word(3, 'G9003', 'marsh'), word(4, 'G9004', 'reeds')]
        tags = [([1], ['G9001']), ([2], ['G9002']), ([3], ['G9003']), ([4], ['G9004'])]
        placed = r.place_ttesv('heron waded marsh tall reeds', tags, originals, na.Renderings())
        self.assertEqual(placed, {0: (1, 'G9001', 'tagged'), 1: (2, 'G9002', 'tagged'), 2: (3, 'G9003', 'tagged')})

    def test_a_rare_rendering_between_agreeing_tags_is_kept(self):
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9002', 'waded'), word(3, 'G9003', 'marsh')]
        tags = [([1], ['G9001']), ([2], ['G9002']), ([3], ['G9003'])]
        placed = r.place_ttesv('heron splashed marsh', tags, originals, na.Renderings())
        self.assertEqual(placed[1], (2, 'G9002', 'tagged'))

    def test_places_are_never_shifted_to_fit(self):
        # One word more in this text than TTESV's: the verse is left out, not moved along.
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9002', 'waded')]
        tags = [([1], ['G9001']), ([2], ['G9002'])]
        self.assertIsNone(r.place_ttesv('Then heron waded', tags, originals, na.Renderings()))

    def test_two_tags_for_one_original_word_are_one_use(self):
        originals = [word(1, 'H9001', 'he'), word(2, 'H9002', 'treat well')]
        tags = [([1], ['H9001']), ([2], ['H9002']), ([3], ['H9002'])]
        placed = r.place_ttesv('he treated well', tags, originals, na.Renderings())
        self.assertEqual(placed, {0: (1, 'H9001', 'tagged'), 1: (2, 'H9002', 'tagged'), 2: (2, 'H9002', 'tagged')})
        rows = r.rows_for_verse('ESV', 'Genesis', 1, 1, ['he', 'treated', 'well'], placed)
        self.assertEqual([(row[1], row[6]) for row in rows], [('H9001', 'he'), ('H9002', 'treated well')])

    def test_a_number_not_in_the_verse_makes_no_use(self):
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9002', 'waded')]
        tags = [([1], ['G9001']), ([2], ['G9002']), ([3], ['G9099'])]
        placed = r.place_ttesv('heron waded far', tags, originals, na.Renderings())
        self.assertEqual(placed, {0: (1, 'G9001', 'tagged'), 1: (2, 'G9002', 'tagged')})

    def test_a_verse_whose_tags_dont_line_up_is_left_out(self):
        originals = [word(1, 'G9001', 'heron'), word(2, 'G9002', 'waded')]
        tags = [([1], ['G9001']), ([2], ['G9002'])]
        self.assertIsNone(r.place_ttesv('reeds bent low', tags, originals, na.Renderings()))

    def test_of_two_numbers_behind_one_word_the_one_it_renders_wins(self):
        originals = [word(1, 'G9010', 'because'), word(2, 'G9011', 'light')]
        placed = r.place_ttesv('light', [([1], ['G9010', 'G9011'])], originals, na.Renderings())
        self.assertEqual(placed, {0: (2, 'G9011', 'tagged')})


class BuildTests(unittest.TestCase):
    def test_build_writes_each_bible_and_keeps_the_others_when_asked_for_one(self):
        home = Path(tempfile.mkdtemp())
        words = sqlite3.connect(home / 'wordstudy.sqlite3')
        words.execute('CREATE TABLE words(book TEXT, chapter INT, verse INT, position INT, strong TEXT, gloss TEXT)')
        words.executemany('INSERT INTO words VALUES(?,?,?,?,?,?)',
                          [('John', 1, 1, 1, 'G9001', 'heron'), ('John', 1, 1, 2, 'G9002', 'waded')])
        words.commit()
        lib = sqlite3.connect(home / 'library.sqlite3')
        lib.execute('CREATE TABLE bsb_words(book TEXT, chapter INT, verse INT, position INT, original_order INT, strong TEXT, english TEXT)')
        lib.execute('CREATE TABLE bible(source TEXT, book TEXT, chapter INT, verse INT, text TEXT)')
        lib.executemany('INSERT INTO bible VALUES(?,?,?,?,?)',
                        [('ESV', 'John', 1, 1, 'The heron waded'), ('NIV', 'John', 1, 1, 'A heron waded')])
        lib.commit()
        ttesv = home / 'ttesv.txt'
        ttesv.write_text('$Jhn 1:1\t02=<9001>\t03=<9002>\n', encoding='utf-8')
        out = home / r.FILE_NAME
        r.build(home, out, ttesv, log=lambda *_: None)
        db = sqlite3.connect(out)
        got = sorted(db.execute('SELECT bible, strong, english, method FROM renderings'))
        self.assertEqual(got, [('ESV', 'G9001', 'heron', 3), ('ESV', 'G9002', 'waded', 3),
                               ('NIV', 'G9001', 'heron', 0), ('NIV', 'G9002', 'waded', 0)])
        self.assertEqual(db.execute("SELECT word, position, strong FROM links l JOIN verses v ON v.id=l.verse "
                                    "WHERE v.bible='ESV' ORDER BY word").fetchall(), [(1, 1, 'G9001'), (2, 2, 'G9002')])
        db.close()
        r.build(home, out, None, only=['NIV'], log=lambda *_: None)
        db = sqlite3.connect(out)
        self.assertEqual(db.execute("SELECT count(*) FROM renderings WHERE bible='ESV'").fetchone()[0], 2)
        self.assertEqual(db.execute("SELECT count(*) FROM links").fetchone()[0], 4)
        self.assertEqual(r.renderings_of(home, 'G9001', 'ESV'), ({'heron': 1}, 1))
        db.close()
        from server import cli, wordstudy
        found = wordstudy.bible_renderings(home, 'G9001')
        self.assertEqual(sorted(found), ['ESV', 'NIV'])
        self.assertEqual(found['ESV']['renderings'], [{'english': 'heron', 'count': 1}])
        shown = cli.show_word(dict(strong='G9001', entry={}, occurrences=1, verses=1, glosses=[], notes=[], page=[],
                                   bsb_renderings={}, bible_renderings=found, attribution=''))
        self.assertIn('ESV renderings — 1 occurrences linked', shown)
        self.assertIn('“heron” 1', shown)
        self.assertEqual(wordstudy.bible_renderings(home / 'nowhere', 'G9001'), {})


class NasbTests(unittest.TestCase):
    def home(self, made_for):
        """A data home whose nasb_align links were made for `made_for`, beside the Mac app's verses."""
        home = Path(tempfile.mkdtemp())
        (home / 'Native').mkdir()
        lib = sqlite3.connect(home / 'Native' / 'Library.sqlite')
        lib.execute('CREATE TABLE verses(resource TEXT, book TEXT, chapter INT, verse INT, text TEXT, missing INT)')
        lib.executemany('INSERT INTO verses VALUES(?,?,?,?,?,0)',
                        [('NASB95', 'John', 1, 1, 'The heron waded'), ('LSV', 'John', 1, 1, 'A marsh bird stood')])
        lib.commit()
        align = sqlite3.connect(home / 'nasb_align.sqlite3')
        align.executescript(na.SCHEMA)
        align.execute('INSERT INTO verses VALUES(1, ?, 1, 1, 3, ?)', ('John', na.verse_hash(made_for)))
        align.executemany('INSERT INTO links VALUES(1,?,?,?,0)', [(1, 1, 'G9001'), (2, 2, 'G9002')])
        align.commit()
        return home

    def test_nasb95_rows_come_from_its_links_on_the_text_they_were_made_for(self):
        rows, verses, _ = r.nasb_rows(self.home('The heron waded'), None, lambda *_: None)
        self.assertEqual(verses, 1)
        self.assertEqual([(row[1], row[6]) for row in rows], [('G9001', 'heron'), ('G9002', 'waded')])

    def test_a_verse_changed_since_its_links_were_made_gives_no_rows(self):
        rows, verses, _ = r.nasb_rows(self.home('The egret waded'), None, lambda *_: None)
        self.assertEqual((rows, verses), ([], 0))


class CompareTests(unittest.TestCase):
    def test_uses_line_up_by_the_original_place_and_the_bsbs_nth_use(self):
        home = Path(tempfile.mkdtemp())
        words = sqlite3.connect(home / 'wordstudy.sqlite3')
        words.execute('CREATE TABLE words(book TEXT, chapter INT, verse INT, position INT, strong TEXT, gloss TEXT)')
        # The word twice in John 1:1 (places 3 and 8), once in John 1:2 (place 5).
        words.executemany('INSERT INTO words VALUES(?,?,?,?,?,?)', [('John', 1, 1, 3, 'G9001A', 'heron'),
                          ('John', 1, 1, 8, 'G9001B', 'heron'), ('John', 1, 2, 5, 'G9001A', 'heron')])
        words.commit()
        lib = sqlite3.connect(home / 'library.sqlite3')
        lib.execute('CREATE TABLE bsb_words(book TEXT, chapter INT, verse INT, position INT, original_order INT, strong TEXT, english TEXT)')
        lib.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?)', [('John', 1, 1, 1, 1, 'G9001', '-'),
                        ('John', 1, 1, 2, 2, 'G9001', 'heron'), ('John', 1, 2, 1, 1, 'G9001', 'heron')])
        lib.commit()
        out = sqlite3.connect(home / r.FILE_NAME)
        out.executescript(r.SCHEMA)
        out.executemany('INSERT INTO renderings VALUES(?,?,?,?,?,?,?,?)', [
            ('ESV', 'G9001', 'John', 1, 1, 3, 'egret', 3), ('ESV', 'G9001', 'John', 1, 1, 8, 'heron', 3),
            ('ESV', 'G9001', 'John', 1, 2, 5, 'Heron', 3), ('NIV', 'G9001', 'John', 1, 2, 5, 'wader', 0)])
        out.commit()
        found = r.compare(home, 'G9001A', ['esv', 'NIV', 'BSB', 'NASB95', 'KJV'])
        self.assertEqual(found['bibles'], ['ESV', 'NIV', 'BSB'], 'three at most, unknown ones dropped')
        rows = {(x['verse'], x['position']): x for x in found['rows']}
        self.assertEqual(rows[(1, 3)]['english'], {'ESV': 'egret'}, "the BSB's first use has no English of its own")
        self.assertEqual(rows[(1, 8)]['english'], {'ESV': 'heron', 'BSB': 'heron'})
        self.assertFalse(rows[(1, 8)]['differs'])
        self.assertEqual(rows[(2, 5)]['english'], {'ESV': 'Heron', 'NIV': 'wader', 'BSB': 'heron'})
        self.assertTrue(rows[(2, 5)]['differs'])
        self.assertEqual([x['reference'] for x in found['rows']], ['John 1:1', 'John 1:1', 'John 1:2'])
        from server import cli, wordstudy
        self.assertIsNone(wordstudy.compared(home, 'G9001', None))
        shown = cli.show_word(dict(strong='G9001', entry={}, occurrences=3, verses=2, glosses=[], notes=[], page=[],
                                   bsb_renderings={}, compare=wordstudy.compared(home, 'G9001', 'ESV,NIV'), attribution=''))
        self.assertIn('Side by side — ESV · NIV: 3 uses, the English differs in 1.', shown)
        self.assertIn('• John 1:2: Heron | wader', shown)
        self.assertIn('John 1:1: egret | —', shown)


    def test_a_joined_verses_two_words_at_one_place_stay_two_uses(self):
        home = Path(tempfile.mkdtemp())
        words = sqlite3.connect(home / 'wordstudy.sqlite3')
        words.execute('CREATE TABLE words(book TEXT, chapter INT, verse INT, position INT, strong TEXT, gloss TEXT)')
        words.executemany('INSERT INTO words VALUES(?,?,?,?,?,?)', [('1 John', 2, 13, 1, 'G9125', 'write'),
                          ('1 John', 2, 13, 1, 'G9125', 'write'), ('1 John', 2, 13, 9, 'G9125', 'write')])
        words.commit()
        lib = sqlite3.connect(home / 'library.sqlite3')
        lib.execute('CREATE TABLE bsb_words(book TEXT, chapter INT, verse INT, position INT, original_order INT, strong TEXT, english TEXT)')
        lib.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?)', [('1 John', 2, 13, 1, 1, 'G9125', 'wrote'),
                        ('1 John', 2, 13, 2, 2, 'G9125', 'write'), ('1 John', 2, 13, 3, 3, 'G9125', 'wrote')])
        lib.commit()
        out = sqlite3.connect(home / r.FILE_NAME)
        out.executescript(r.SCHEMA)
        out.executemany('INSERT INTO renderings VALUES(?,?,?,?,?,?,?,?)', [
            ('ESV', 'G9125', '1 John', 2, 13, 1, 'write', 3), ('ESV', 'G9125', '1 John', 2, 13, 9, 'wrote', 3)])
        out.commit()
        found = r.compare(home, 'G9125', ['BSB', 'ESV'])
        self.assertEqual([(x['token'], x['english']) for x in found['rows']],
                         [(0, {'BSB': 'wrote'}), (1, {'BSB': 'write'}), (2, {'BSB': 'wrote', 'ESV': 'wrote'})],
                         'three uses; the ESV row at the shared place is unlinked')

    def test_a_joined_verse_keeps_the_texts_own_order(self):
        # The word at places 1, 9, 1, in that order (a verse joined from two): the BSB's second use is at 9.
        home = Path(tempfile.mkdtemp())
        words = sqlite3.connect(home / 'wordstudy.sqlite3')
        words.execute('CREATE TABLE words(book TEXT, chapter INT, verse INT, position INT, strong TEXT, gloss TEXT)')
        words.executemany('INSERT INTO words VALUES(?,?,?,?,?,?)', [('1 John', 2, 13, 1, 'G9125', 'write'),
                          ('1 John', 2, 13, 9, 'G9125', 'write'), ('1 John', 2, 13, 1, 'G9125', 'write')])
        words.commit()
        lib = sqlite3.connect(home / 'library.sqlite3')
        lib.execute('CREATE TABLE bsb_words(book TEXT, chapter INT, verse INT, position INT, original_order INT, strong TEXT, english TEXT)')
        lib.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?)', [('1 John', 2, 13, 1, 1, 'G9125', 'wrote'),
                        ('1 John', 2, 13, 2, 2, 'G9125', 'write'), ('1 John', 2, 13, 3, 3, 'G9125', 'wrote')])
        lib.commit()
        out = sqlite3.connect(home / r.FILE_NAME)
        out.executescript(r.SCHEMA)
        out.execute("INSERT INTO renderings VALUES('ESV', 'G9125', '1 John', 2, 13, 9, 'write', 3)")
        out.commit()
        rows = r.compare(home, 'G9125', ['BSB', 'ESV'])['rows']
        self.assertEqual(rows[1]['english'], {'BSB': 'write', 'ESV': 'write'})
        self.assertEqual(rows[1]['position'], 9)

    def test_no_bsb_table_leaves_the_bsb_out_and_keeps_the_rest(self):
        home = Path(tempfile.mkdtemp())
        words = sqlite3.connect(home / 'wordstudy.sqlite3')
        words.execute('CREATE TABLE words(book TEXT, chapter INT, verse INT, position INT, strong TEXT, gloss TEXT)')
        words.execute("INSERT INTO words VALUES('John', 1, 1, 3, 'G9001', 'heron')")
        words.commit()
        sqlite3.connect(home / 'library.sqlite3').execute('CREATE TABLE bible(source TEXT)')
        out = sqlite3.connect(home / r.FILE_NAME)
        out.executescript(r.SCHEMA)
        out.execute("INSERT INTO renderings VALUES('ESV', 'G9001', 'John', 1, 1, 3, 'heron', 3)")
        out.commit()
        found = r.compare(home, 'G9001', ['ESV', 'BSB'])
        self.assertEqual([x['english'] for x in found['rows']], [{'ESV': 'heron'}])


if __name__ == '__main__':
    unittest.main()
