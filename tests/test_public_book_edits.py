"""What modern editors added to old books stays out of the shared library (scripts/public_book_edits.py).
Every text here is made up or from before 1900."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import public_book_edits as edits  # noqa: E402


class Institutes(unittest.TestCase):
    def test_a_note_is_cut_and_calvins_sentence_goes_on(self):
        was = ('<p>all men forsook him. Where then was Peter? 114 D114 A made-up modern note (<scripRef passage="2 Tim. 4:17">'
               '2 Tim. 4:17). Where then was Peter? More of it. If they say that he was at Rome, how disgraceful</p>')
        self.assertEqual(edits.institutes(['Chapter 6'], was),
                         '<p>all men forsook him. Where then was Peter? If they say that he was at Rome, how disgraceful</p>')

    def test_two_notes_in_one_paragraph(self):
        was = 'One. 110 D110 note. How long he remained here is uncertain. 111 D111 note. For our Lord suffered in the eighteenth year'
        self.assertEqual(edits.institutes(['Chapter 6'], was),
                         'One. How long he remained here is uncertain. For our Lord suffered in the eighteenth year')

    def test_beveridges_own_numbered_notes_stay(self):
        was = '<p>as Seneca says. 12 French, “Dieu.” 13 See August.</p>'
        self.assertEqual(edits.institutes(['Chapter 1'], was), was)

    def test_a_reference_left_open_ends_where_its_label_does(self):
        was = 'grace (<scripRef passage="Ep. 39">Ep. 39. He himself, when admonished (<scripRef passage="John 1:1">John 1:1</scripRef>)'
        self.assertEqual(edits.institutes(['Chapter 11'], was),
                         'grace (<scripRef passage="Ep. 39">Ep. 39</scripRef>. He himself, when admonished '
                         '(<scripRef passage="John 1:1">John 1:1</scripRef>)')

    def test_the_modern_front_matter_goes(self):
        self.assertIsNone(edits.institutes(['Introduction'], 'By the Rev. John Murray'))
        self.assertIsNone(edits.institutes(['Preface to the Electronic Edition'], 'x'))

    def test_it_stops_when_the_file_has_changed(self):
        with self.assertRaises(SystemExit):
            edits.institutes(['Chapter 6'], 'Peter? 114 D114 A note with no known end.')

    def test_every_note_has_its_end(self):
        self.assertEqual(sorted(edits.CALVIN_GOES_ON), list(range(100, 135)))


class OtherBooks(unittest.TestCase):
    def test_walther_keeps_the_sermons_given_away(self):
        self.assertIsNone(edits.walther(['Sermons Part 2', 'A Sermon'], 'x'))
        self.assertEqual(edits.walther(['Sermons', 'A Sermon'], 'x'), 'x')

    def test_readings_with_other_peoples_words_go(self):
        self.assertIsNone(edits.macdonald_days(['August', 'August 7'], 'x'))
        self.assertIsNone(edits.macdonald_days(['Acknowledgements'], 'x'))
        self.assertEqual(edits.macdonald_days(['August', 'August 8'], 'x'), 'x')

    def test_a_reprints_title_page_goes_and_the_book_stays(self):
        was = '<h1>HOW TO PRAY</h1> <h4 id="a">SPIRE BOOKS, A CITY</h4> <h4>A Spire Book, Fifth printing March, 1975</h4> <h4>CHAPTER ONE</h4>'
        self.assertEqual(' '.join(edits.torrey(['Title Page'], was).split()), '<h1>HOW TO PRAY</h1> <h4>CHAPTER ONE</h4>')

    def test_cut_refuses_a_start_it_cannot_place(self):
        with self.assertRaises(SystemExit):
            edits.cut('a b a', 'a', 'b')


class Expositor(unittest.TestCase):
    def test_the_pasted_passages_go(self):
        one = 'in the house." Mark 2:1 (R.V.) [And when He had come back to Capernaum made up. Mark 2:1-12 NASB]\n\nJESUS returns'
        self.assertEqual(edits.expositor(one), 'in the house." Mark 2:1 (R.V.)\n\nJESUS returns')
        two = 'rebuke Him.". . . . "But when He had turned around and looked at His disciples made up"(NKJV) . . . ."And He said'
        self.assertEqual(edits.expositor(two), 'rebuke Him.". . . . "And He said')


class Telltales(unittest.TestCase):
    def test_they_find_what_must_not_be_there(self):
        for words in ('him. 114 D114 In', 'By Spiros Zodhiates © 1992', 'translated by the Rev. Donald E. Heck (1960)'):
            self.assertTrue(edits.TELLTALES.search(words), words)
        self.assertTrue(edits.PASTED_BIBLE.search('holy angels."(NKJV) .'))
        self.assertIsNone(edits.TELLTALES.search('12 French, “Dieu.” The Authorised Version'))


if __name__ == '__main__':
    unittest.main()
