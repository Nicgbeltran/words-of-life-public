"""An e-book calibre printed in one face, read by its font sizes (server/sized_pdf.py): chapters,
parts and their titles, writers' lines, subheadings, paragraphs, and endnotes put where they're
cited, chapter by chapter. Made-up text only."""
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from server import sized_pdf  # noqa: E402


def t(page, top, left, size, words, colour='#000000', bold=False, width=600):
    return (page, top, left, left + width, size, colour, bold, False, words)


RUNS = [
    t(1, 100, 300, 37, 'CONTENTS'),
    t(2, 100, 300, 37, 'INTRODUCTION', width=300), t(2, 180, 250, 25, 'A. WRITER', bold=True, width=400),
    t(2, 300, 150, 22, 'A made-up opening paragraph that runs on', width=500), t(2, 300, 650, 13, '1', colour='#0000ed', width=10),
    t(2, 325, 115, 22, 'over a second line.'),
    t(3, 100, 380, 32, 'PART ONE', bold=True, width=160), t(3, 180, 250, 37, 'A MADE-UP PART', width=400),
    t(4, 100, 300, 37, 'THE MAKER', width=300), t(4, 180, 300, 25, 'B. WRITER', bold=True, width=300),
    t(4, 300, 150, 22, 'The maker’s first paragraph.'), t(4, 300, 750, 13, '1', colour='#0000ed', width=10),
    t(4, 350, 115, 32, 'A Subheading'),
    t(4, 400, 150, 22, 'Another paragraph.'),
    t(5, 100, 380, 37, 'NOTES', colour='#0000ed', width=160),
    t(5, 150, 115, 32, 'Introduction'), t(5, 200, 127, 22, '1.', colour='#0000ed', width=20), t(5, 200, 156, 22, 'The opening’s made-up note.'),
    t(5, 250, 115, 32, 'The Maker'), t(5, 300, 127, 22, '1.', colour='#0000ed', width=20), t(5, 300, 156, 22, 'The maker’s note,'),
    t(5, 325, 156, 22, 'over two lines.'),
    t(6, 100, 300, 37, 'SELECTED WORKS', width=300),
]
SPEC = {'sized': True, 'start': 'INTRODUCTION', 'stop': 'SELECTED WORKS', 'notes': 'NOTES', 'title': 37, 'part': 32, 'byline': 25,
        'subheads': [32, 25], 'body': 22}


class SizedPdfTests(unittest.TestCase):
    def setUp(self):
        with mock.patch.object(sized_pdf, 'runs', return_value=RUNS):
            self.nodes = sized_pdf.read(Path('made-up.pdf'), SPEC)

    def test_chapters_parts_and_writers(self):
        self.assertEqual([(d, title) for d, title, _ in self.nodes],
                         [(0, 'Introduction (A. Writer)'), (0, 'Part One: A Made-up Part'), (1, 'The Maker (B. Writer)')])

    def test_paragraphs_subheadings_and_notes_where_cited(self):
        intro, maker = self.nodes[0][2], self.nodes[2][2]
        self.assertEqual(intro, '<p>A made-up opening paragraph that runs on<note>The opening’s made-up note.</note> over a second line.</p>')
        self.assertIn('<note>The maker’s note, over two lines.</note>', maker)
        self.assertIn('<h4>A Subheading</h4><p>Another paragraph.</p>', maker)


def r(page, top, left, right, size, words, colour='#000000', bold=False, italic=False):
    return (page, top, left, right, size, colour, bold, italic, words)


BLUE = '#0000ed'
# A made-up book whose titles aren't in capitals: a chapter's number over its title, parts with a
# label, sections without a number, notes after each section's text, headings in bold or bold
# italic, an opening quotation, and paragraphs told by where their lines sit.
MIXED = [
    r(1, 100, 380, 540, 37, 'Contents'), r(1, 150, 115, 300, 22, 'Preface', colour=BLUE),
    r(2, 100, 400, 518, 37, 'Preface', colour=BLUE),
    r(2, 200, 138, 790, 22, 'A made-up preface opening line that runs'), r(2, 195, 790, 802, 17, '1', colour=BLUE),
    r(2, 227, 115, 400, 22, 'to its end.'),
    r(2, 280, 129, 140, 13, '1', colour=BLUE), r(2, 280, 140, 700, 13, '. A made-up preface note,'),
    r(2, 297, 115, 300, 13, 'carried on.'),
    r(3, 100, 420, 498, 32, 'Part 1'),
    r(3, 200, 300, 618, 37, 'MADE-UP PART', bold=True), r(3, 250, 380, 538, 37, 'TITLE', bold=True),
    r(4, 100, 300, 618, 37, 'Introduction to Part 1', colour=BLUE), r(4, 150, 390, 528, 25, 'The Proposal'),
    r(4, 200, 115, 600, 22, 'The part’s made-up introduction.'),
    r(5, 100, 451, 467, 32, '1'),
    r(5, 200, 250, 668, 37, 'A Made-up Chapter', colour=BLUE), r(5, 250, 300, 618, 37, 'about Things', colour=BLUE),
    r(5, 330, 240, 678, 25, '“A made-up quotation'), r(5, 357, 330, 588, 25, 'over two lines.”'),
    r(5, 420, 115, 400, 25, 'Bold Heading', bold=True),
    r(5, 460, 115, 790, 22, 'First paragraph after the heading runs to the'), r(5, 455, 790, 802, 17, '1', colour=BLUE),
    r(5, 487, 115, 802, 22, 'margin and on'),
    r(5, 514, 115, 300, 22, 'to the end.'),
    r(5, 541, 138, 802, 22, 'Second paragraph, its first line indented,'),
    r(5, 568, 115, 500, 22, 'ends here.'),
    r(5, 609, 160, 780, 22, 'A quotation set in at both sides'),
    r(5, 636, 138, 780, 22, 'runs on'),
    r(5, 663, 138, 500, 22, 'and ends.'),
    r(5, 690, 138, 802, 22, 'A new paragraph after the quotation, out to the margin,'),
    r(5, 717, 115, 400, 22, 'is done.'),
    r(5, 758, 145, 700, 22, '1. a made-up item'), r(5, 785, 168, 500, 22, 'carried on'),
    r(5, 812, 145, 600, 22, '2. another item'),
    r(5, 860, 115, 600, 22, 'A Heading in the Body Size', bold=True, italic=True),
    r(5, 887, 115, 400, 22, 'over Two Lines', bold=True, italic=True),
    r(5, 930, 115, 500, 22, 'The last paragraph.'),
    r(5, 980, 129, 140, 13, '1', colour=BLUE), r(5, 980, 140, 700, 13, '. The chapter’s own note.'),
    r(6, 100, 380, 538, 37, 'Conclusion', colour=BLUE),
    r(6, 200, 115, 700, 22, 'A made-up conclusion.'), r(6, 195, 700, 712, 17, '1', colour=BLUE),
    r(6, 260, 129, 140, 13, '1', colour=BLUE), r(6, 260, 140, 700, 13, '. The conclusion’s note.'),
    r(7, 100, 360, 558, 37, 'General Index', colour=BLUE),
]
MIXED_SPEC = {'sized': True, 'start': 'Preface', 'start_nth': 2, 'stop': 'General Index', 'body': 22, 'title': 37, 'number': 32,
              'part': 32, 'part_label': r'Part \d', 'headings': r'Preface|Introduction to Part \d|Conclusion', 'heading_size': 25,
              'outside_parts': 'Preface|Conclusion', 'subtitle': [25], 'bold_subheads': [25], 'bold_italic_subheads': [22],
              'chapter_notes': 13, 'epigraph': 25, 'paragraphs': 'layout'}


class SizedMixedCaseTests(unittest.TestCase):
    def setUp(self):
        with mock.patch.object(sized_pdf, 'runs', return_value=MIXED):
            self.nodes = sized_pdf.read(Path('made-up.pdf'), MIXED_SPEC)
        self.chapter = self.nodes[3][2]

    def test_numbered_chapters_parts_and_sections_in_any_case(self):
        self.assertEqual([(d, title) for d, title, _ in self.nodes],
                         [(0, 'Preface'), (0, 'Part 1: Made-up Part Title'), (1, 'Introduction to Part 1: The Proposal'),
                          (1, 'Chapter 1. A Made-up Chapter about Things'), (0, 'Conclusion')])

    def test_notes_after_each_section_go_where_that_section_cites_them(self):
        self.assertEqual(self.nodes[0][2], '<p>A made-up preface opening line that runs<note>A made-up preface note, carried on.</note> '
                                           'to its end.</p>')
        self.assertIn('runs to the<note>The chapter’s own note.</note> margin and on to the end.</p>', self.chapter)
        self.assertEqual(self.nodes[4][2], '<p>A made-up conclusion.<note>The conclusion’s note.</note></p>')
        self.assertNotIn('note,', self.nodes[0][2].split('<note>')[0])  # the note's own lines aren't text

    def test_epigraph_and_headings_in_bold_or_bold_italic(self):
        self.assertTrue(self.chapter.startswith('<p>“A made-up quotation over two lines.”</p><h4>Bold Heading</h4>'))
        self.assertIn('<h4><i>A Heading in the Body Size</i> <i>over Two Lines</i></h4><p>The last paragraph.</p>', self.chapter)

    def test_paragraphs_by_layout(self):
        paragraphs = [p for p in self.chapter.split('</p>') if '<p>' in p]
        self.assertEqual([p.split('<p>')[1].split('<note>')[0][:30].strip() for p in paragraphs],
                         ['“A made-up quotation over two', 'First paragraph after the head', 'Second paragraph, its first li',
                          'A quotation set in at both sid', 'A new paragraph after the quot', '1. a made-up item carried on',
                          '2. another item', 'The last paragraph.'])
        self.assertIn('<p>A quotation set in at both sides runs on and ends.</p>', self.chapter)

    def test_a_spec_without_the_new_keys_reads_as_before(self):
        plain = {k: v for k, v in MIXED_SPEC.items() if k in ('sized', 'start', 'start_nth', 'stop', 'body', 'title')}
        with mock.patch.object(sized_pdf, 'runs', return_value=MIXED):
            nodes = sized_pdf.read(Path('made-up.pdf'), plain)
        self.assertEqual([title for _, title, _ in nodes], ['Made-up Part', 'Title'])  # only titles in capitals, as before


if __name__ == '__main__':
    unittest.main()
