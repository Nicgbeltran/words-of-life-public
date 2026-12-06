"""Piper's Advent books, read by their fonts (server/piper_advent.py). Made-up text only: the books
themselves are his copies and stay out of Git and tests."""
import unittest

from server import devotionals, library, piper_advent

FONTS = '''
<fontspec id="1" size="27" family="ABCDEF+AGaramondPro" color="#ad8f6f"/>
<fontspec id="2" size="18" family="ABCDEF+AGaramondPro" color="#ad8f6f"/>
<fontspec id="3" size="17" family="ABCDEF+AGaramondPro" color="#ffffff"/>
<fontspec id="4" size="17" family="ABCDEF+AGaramondPro" color="#000000"/>
<fontspec id="5" size="14" family="ABCDEF+AGaramondPro" color="#ad8f6f"/>
<fontspec id="6" size="53" family="ABCDEF+AGaramondPro" color="#ad8f6f"/>
<fontspec id="7" size="10" family="ABCDEF+AGaramondPro" color="#000000"/>
<fontspec id="8" size="12" family="ABCDEF+AGaramondPro" color="#000000"/>
<fontspec id="9" size="17" family="ABCDEF+AGaramondPro-SemiboldItalic" color="#ad8f6f"/>
'''


def text(top, left, font, words, width=300):
    return f'<text top="{top}" left="{left}" width="{width}" height="20" font="{font}">{words}</text>'


def page(n, *texts):
    return f'<page number="{n}" position="absolute" top="0" left="0" height="810" width="594">{"".join(texts)}</page>'


BOOK = '<pdf2xml>' + FONTS + ''.join([
    page(1, text(100, 80, 1, 'Contents'), text(150, 80, 4, 'Preface'), text(150, 300, 5, '9')),
    page(2, text(127, 200, 1, 'Preface'), text(240, 80, 6, 'A', 20), text(250, 114, 4, 'lpha words begin the pre-'),
         text(274, 80, 4, 'face here.'), text(298, 96, 4, 'A second paragraph.'), text(699, 260, 5, '9')),
    page(3, text(47, 240, 5, 'Preface'), text(94, 97, 4, 'A line of verse,'), text(118, 97, 4, 'another line;'),
         text(142, 97, 4, 'and the last.', 120), text(143, 218, 7, '1', 5), text(190, 96, 4, 'Prose again after the verse,'), text(214, 80, 4, 'on the next line.'),
         text(659, 80, 7, '1', 5), text(659, 86, 8, ' A made-up hymn, 1900.')),
    page(4, text(300, 106, 3, '<i>A made-up passage about the coming </i>'), text(324, 110, 3, '<i>of the King to his people.</i>'),
         text(372, 220, 3, 'Luke 1:16–17')),
    page(5, text(117, 248, 2, 'Day 1'), text(151, 185, 1, 'A Made-Up Title'), text(274, 133, 4, 'First words of the day.'),
         text(298, 96, 4, 'Then a <i>second</i> one, broken at a hy-'), text(322, 80, 4, 'phen and joined.'),
         text(370, 80, 9, '<i><b>A Heading</b></i>'), text(418, 96, 4, 'After the heading,'), text(442, 80, 4, 'and onward.')),
    page(6, text(140, 190, 1, 'Scripture Index'), text(200, 80, 4, 'Genesis 1')),
]) + '</pdf2xml>'


class PiperAdventTests(unittest.TestCase):
    def setUp(self):
        self.parts = piper_advent.read_xml(BOOK, 'good-news')

    def test_parts_and_their_passages(self):
        self.assertEqual([(p['label'], p['title']) for p in self.parts], [('', 'Preface'), ('Day 1', 'A Made-Up Title')])
        day = self.parts[1]
        self.assertEqual(day['ref'], 'Luke 1:16–17')
        self.assertFalse(day['poetry'])
        self.assertEqual(piper_advent.passage_text(day), 'A made-up passage about the coming of the King to his people.')

    def test_paragraphs_quotations_notes_and_headings(self):
        preface, day = self.parts
        self.assertEqual(preface['blocks'][0], ('p', 'Alpha words begin the preface here.'))
        self.assertEqual(preface['blocks'][1], ('p', 'A second paragraph.'))
        self.assertEqual(preface['blocks'][2], ('q', 'A line of verse,\nanother line;\nand the last.<note>A made-up hymn, 1900.</note>'))
        self.assertEqual(preface['blocks'][3], ('p', 'Prose again after the verse, on the next line.'))
        self.assertEqual(day['blocks'], [('p', 'First words of the day.'), ('p', 'Then a <i>second</i> one, broken at a hyphen and joined.'),
                                         ('h', 'A Heading'), ('p', 'After the heading, and onward.')])

    def test_the_book_and_the_card(self):
        book = piper_advent.book_nodes(self.parts)
        self.assertEqual([title for _, title, _ in book], ['Preface', 'Day 1: A Made-Up Title'])
        self.assertTrue(book[1][2].startswith('<lg><i>A made-up passage'))
        self.assertIn('<p>Luke 1:16–17</p>', book[1][2])
        self.assertIn('<h4>A Heading</h4>', book[1][2])
        self.assertIn('<lg>A line of verse,<br/>another line;', book[0][2])
        rows = piper_advent.rows(self.parts, 'piper-test', lambda ref: devotionals.piper_range(ref, [(b, 150) for b in library.BOOKS]))
        self.assertEqual(len(rows), 1)
        source, day, time, title, quote, bk, start, finish, words = rows[0]
        self.assertEqual((source, day, time, title, bk, start, finish), ('piper-test', '12-01', 'day', 'A Made-Up Title', 'Luke', 1016, 1017))
        self.assertTrue(quote.startswith('A made-up passage'))
        self.assertNotIn('<', words)
        self.assertEqual(words.split('\n\n')[2], 'A Heading')

    def test_days_on_the_card(self):
        self.assertEqual(piper_advent.day_of('Day 7'), '12-07')
        self.assertEqual(piper_advent.day_of('December 25'), '12-25')
        self.assertEqual(piper_advent.day_of('Introduction'), '11-30')
        self.assertEqual(piper_advent.day_of('Conclusion'), '12-25')
        self.assertIsNone(piper_advent.day_of('Appendix'))
        self.assertIsNone(piper_advent.day_of('Day 26'))

    def test_labels_and_references_as_printed(self):
        self.assertEqual(piper_advent.label_of('DEC EMBER 2 0'), 'December 20')
        self.assertEqual(piper_advent.label_of('C ONC LUSION'), 'Conclusion')
        self.assertEqual(piper_advent.ref_of('JOHN 1:14 –16'), 'John 1:14–16')
        self.assertEqual(piper_advent.ref_of('1 JOHN 3:5, 8'), '1 John 3:5, 8')
        counts = [(b, 150) for b in library.BOOKS]
        self.assertEqual(devotionals.piper_range('Matthew 2:1–2 (NASB)', counts), ('Matthew', 2001, 2002))
        self.assertEqual(devotionals.piper_range('1 John 2:1–2; 3:7–8', counts), ('1 John', 2001, 2002))

    def test_verse_or_prose(self):
        self.assertTrue(piper_advent.poetic(['One line,', 'two lines;', 'three.'], [97, 97, 97]))
        self.assertFalse(piper_advent.poetic(['came not to be served,', 'but to serve.'], [97, 97]))
        self.assertFalse(piper_advent.poetic(['a word bro-', 'ken here,', 'and on.'], [97, 97, 97]))
        self.assertFalse(piper_advent.poetic(['centred line one', 'and two, they', 'run on.'], [100, 130, 160], centred=True))


class TrippAdventTests(unittest.TestCase):
    """Tripp's Come, Let Us Adore Him on the card (devotionals.tripp_rows), from made-up sections."""

    def test_days_themes_and_passages(self):
        from server import books
        counts = [(b, 150) for b in library.BOOKS]
        nodes = [(0, 'Introduction', '<p>A made-up opening.</p>'),
                 (0, 'December 1', '<p>A made-up summary.</p><p>More words.</p><h4>For further study: Luke 2:13–14; Revelation 5:8–11</h4>'
                                   '<h4>Central theme: Singing</h4><p>Talk about songs.</p>'),
                 (0, 'December 31', '<p>The last day.</p><h4>Central theme: Endings</h4>'),
                 (0, 'A Word After', '<p>Not on the card.</p>')]
        rows = devotionals.tripp_rows(nodes, counts, books.blocks_of)
        self.assertEqual([(r[1], r[3], r[5], r[6], r[7]) for r in rows],
                         [('11-30', 'Introduction', None, None, None), ('12-01', 'Singing', 'Luke', 2013, 2014),
                          ('12-31', 'Endings', None, None, None)])
        self.assertEqual(rows[1][8].split('\n\n')[:2], ['A made-up summary.', 'More words.'])
        self.assertTrue(all(r[0] == 'tripp-adore' and r[2] == 'day' and r[4] == '' for r in rows))


if __name__ == '__main__':
    unittest.main()
