"""MacDonald's Believer's Bible Commentary read from the e-book's text positions (server/bbc.py), on
made-up text in pdftohtml's XML: never the book's own words."""
import io
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from server import bbc  # noqa: E402

FONTS = '''<fontspec id="0" size="45" family="TimesNewRomanPSMT" color="#0000ff"/>
<fontspec id="1" size="32" family="TimesNewRomanPSMT" color="#0000ff"/>
<fontspec id="2" size="25" family="TimesNewRomanPS" color="#0000ff"/>
<fontspec id="3" size="22" family="TimesNewRomanPSMT" color="#000000"/>
<fontspec id="4" size="22" family="TimesNewRomanPS" color="#000000"/>
<fontspec id="5" size="22" family="TimesNewRomanPS" color="#0000ff"/>
<fontspec id="6" size="17" family="TimesNewRomanPSMT" color="#0000ff"/>
<fontspec id="7" size="17" family="TimesNewRomanPS" color="#000000"/>
<fontspec id="8" size="17" family="TimesNewRomanPSMT" color="#000000"/>'''


def text(top, left, font, markup):
    return f'<text top="{top}" left="{left}" width="100" height="25" font="{font}">{markup}</text>'


def page(number, *texts):
    return f'<page number="{number}" position="absolute" top="0" left="0" height="1188" width="918">\n' + '\n'.join(texts) + '\n</page>'


LINK = '<a href="x.html#5">{}</a>'


def para(top, first, *more):
    """A paragraph: its first line indented (left 138), the rest at the text's margin (left 115)."""
    return [text(top, 138, 3, first)] + [text(top + 26 * (i + 1), 115, 3, line) for i, line in enumerate(more)]


XML = '<pdf2xml>\n' + FONTS + '\n' + '\n'.join([
    page(1, text(110, 195, 0, '<b>A Made-Up Cover</b>')),
    page(43, text(109, 400, 1, LINK.format('GENESIS')), text(174, 346, 0, LINK.format('I')),
         text(240, 300, 2, LINK.format('<b>I. U</b>')), text(240, 360, 2, LINK.format('<b> P</b>')),
         text(240, 400, 2, LINK.format('<b>   </b>')), text(240, 420, 2, LINK.format('<b> C</b>')),
         *para(300, 'A made-up opening of the introduction', 'that runs on', 'to the margin.'),
         text(380, 400, 2, LINK.format('<b>OUTLINE</b>')),
         # The outline's entries are linked lines of one size: each its own entry, not one wrapped heading.
         text(420, 138, 5, LINK.format('I. A MADE-UP DIVISION (Chaps. 1, 2)')),
         text(446, 138, 5, LINK.format('II. THE OTHER DIVISION (Chaps. 3-9)')),
         # Entries set in as body lines: the next one starts its own paragraph, even over a page.
         text(472, 170, 3, 'A. A Made-Up Part (1:1-2:3)')),
    page(44, text(110, 170, 3, 'B. Another Part (2:4-25)')),
    page(49, text(138, 359, 0, LINK.format('C')),
         text(231, 207, 2, LINK.format('<b>I. A MADE-UP DIVISION (C</b>')), text(231, 600, 2, LINK.format('<b>. 1, 2)</b>')),
         text(294, 322, 5, '<a href="x.html#46"><i><b>A. A Made-Up Part (Chap. 1)</b></i></a>'),
         text(335, 138, 3, '1:1 '), text(335, 174, 4, '<b>Made-up words</b>'), text(335, 300, 3, ' of the first comment, and the L'),
         text(340, 600, 7, '<b>ORD</b>'), text(335, 640, 3, ' made it,'), text(361, 115, 3, 'as 2 Corinthians'),
         text(387, 115, 3, '4:6 says in a made-up way.'), text(384, 400, 6, '<a href="x.html#4048">3</a>'),
         # A line ending in a linked endnote's own punctuation is still the text, not a heading.
         *para(430, '1:3-5 A second made-up comment', 'quoting "a made-up line<a href="x.html#4274">."</a>'),
         text(453, 400, 6, '<a href="x.html#4274">4</a>'),
         *para(482, 'And a closing paragraph', 'of the same comment.'),
         text(550, 196, 2, LINK.format('<b>A MADE-UP ESSAY</b>')),
         *para(600, 'An essay', 'paragraph', 'in made-up words.'),
         *para(690, '1:31-2:3 A comment over', 'two chapters.'),
         # A list item's next line hangs further in: still the item.
         text(742, 138, 3, '1. A made-up item that'), text(768, 160, 3, 'runs on.'), text(794, 138, 3, '2. A second item.'),
         *para(830, '20:9 Not a label: out of step', 'with the comments before it.')),
    page(120, text(138, 317, 0, LINK.format('BIBLIOGRAPHY')), *para(200, 'A made-up book', 'in a list.')),
    page(781, text(109, 309, 1, LINK.format('THE BOOK OF PSALMS')), text(137, 358, 0, LINK.format('C')),
         text(200, 300, 5, '<a href="x.html#786"><i><b>Psalm 2: A Made-Up Title</b></i></a>'),
         *para(240, 'A made-up word', 'on the whole psalm.'),
         text(320, 200, 4, '<i><b>2:1 Why do the made-up nations rage,</b></i>'),
         *para(360, 'A made-up comment', 'on the verse.')),
    page(3461, text(109, 275, 1, LINK.format('THE EPISTLE TO PHILEMON')), text(137, 358, 0, LINK.format('C')),
         *para(296, 'V. 1 A made-up', 'word in 60 '),
         # Small capitals opening a line sit lower than the line: no new paragraph.
         text(353, 115, 8, 'B.C.'), text(348, 160, 3, ' on the first verse.')),
]) + '\n</pdf2xml>'

VERSES = {'Genesis': [31, 25, 24, 26, 32, 22, 24, 22, 29] + [30] * 41, 'Psalms': [6, 12, 8], 'Philemon': [25]}


class BelieversBibleCommentaryTests(unittest.TestCase):
    def read(self):
        return bbc.read(io.StringIO(XML), VERSES)

    def test_comments_are_placed_by_their_labels(self):
        comments, _, _ = self.read()
        self.assertEqual([c[:5] for c in comments], [
            ('Genesis', 1, 1, 1, 1), ('Genesis', 1, 3, 1, 5), ('Genesis', 1, 31, 2, 3),
            ('Psalms', 2, 1, 2, 12), ('Psalms', 2, 1, 2, 1), ('Philemon', 1, 1, 1, 1)])

    def test_a_comment_keeps_its_heading_and_drops_its_label(self):
        comments, _, _ = self.read()
        first = comments[0][5]
        self.assertEqual(first, 'A. A Made-Up Part (Chap. 1)\nMade-up words of the first comment, and the LORD made it, '
                                'as 2 Corinthians 4:6 says in a made-up way.')  # no endnote mark, no false label
        self.assertEqual(comments[1][5], 'A second made-up comment quoting "a made-up line."\n\nAnd a closing paragraph of the same comment.')
        self.assertEqual(comments[2][5], 'A comment over two chapters.\n\n1. A made-up item that runs on.\n\n2. A second item.\n\n'
                                         '20:9 Not a label: out of step with the comments before it.')
        self.assertEqual(comments[5][5], 'A made-up word in 60 B.C. on the first verse.')

    def test_a_psalm_without_labels_and_a_verse_set_in_bold_italic(self):
        comments, _, _ = self.read()
        self.assertEqual(comments[3][5], 'Psalm 2: A Made-Up Title\nA made-up word on the whole psalm.')
        self.assertEqual(comments[4][5], 'Why do the made-up nations rage,\nA made-up comment on the verse.')

    def test_introductions_and_essays(self):
        _, intros, articles = self.read()
        self.assertEqual(intros['Genesis'].split('\n\n'), [
            'I. Unique Place in the Canon', 'A made-up opening of the introduction that runs on to the margin.',
            'Outline', 'I. A Made-Up Division (Chaps. 1, 2)', 'II. The Other Division (Chaps. 3-9)',
            'A. A Made-Up Part (1:1-2:3)', 'B. Another Part (2:4-25)'])
        self.assertEqual(articles, [('Genesis/A Made-Up Essay', 'A Made-Up Essay', 'An essay paragraph in made-up words.')])

    def test_rows_split_a_comment_over_chapters(self):
        rows, _, _ = bbc.commentary(io.StringIO(XML), VERSES)
        over = [r for r in rows if 'two chapters' in r[5]]
        self.assertEqual([r[:5] for r in over], [('macdonald-bbc', 'Genesis', 1, 31, 999), ('macdonald-bbc', 'Genesis', 2, 1, 3)])
        self.assertTrue(over[0][5].startswith('On 1:31–2:3.'))

    def test_labels_headings_and_titles(self):
        self.assertEqual(bbc.places('6:6, 7', 'Genesis', VERSES), [(6, 6, 6, 7)])
        self.assertEqual(bbc.places('3:1, 5-8', 'Genesis', VERSES), [(3, 1, 3, 8)])
        self.assertIsNone(bbc.places('1:40', 'Genesis', VERSES))
        self.assertEqual(bbc.places('Vv. 3-5', 'Philemon', VERSES), [(1, 3, 1, 5)])
        self.assertEqual(bbc.passage('A. Abraham (1:1-2:3)', 'Genesis', VERSES), (1, 1, 2, 3))
        self.assertEqual(bbc.passage('I. Salutation (Vv. 1-3)', 'Philemon', VERSES), (1, 1, 1, 3))
        self.assertEqual(bbc.heading("I. EARTH'S MADE-UP AGES (C . 1-11)"), "I. Earth's Made-Up Ages (Chaps. 1-11)")
        self.assertEqual(bbc.heading('III. A MADE-UP THING (C. 2)'), 'III. A Made-Up Thing (Chap. 2)')
        self.assertIsNone(bbc.heading('VI. C'))
        self.assertEqual(bbc.book_of('THE FIRST EPISTLE TO THE CORINTHIANS'), '1 Corinthians')
        self.assertEqual(bbc.book_of('SECOND KINGS'), '2 Kings')
        self.assertEqual(bbc.book_of('THE GOSPEL ACCORDING TO JOHN'), 'John')
        self.assertIsNone(bbc.book_of('INTRODUCTION TO THE GOSPELS'))


if __name__ == '__main__':
    unittest.main()
