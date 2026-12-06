"""A printed book scanned and read by OCR (server/scanned_pdf.py): sections and subheadings named
from the contents and found by their letters where the OCR spaced them, running heads and page
numbers left out, paragraphs carried over a page. Made-up text only."""
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from server import localbooks, scanned_pdf  # noqa: E402

PAGES = [
    'CONTENTS\n\nForeword\nPART ONE\nTHE MADE-UP WAYS\n1. The Art of Making Up\n',
    'FOREWORD\n\nA made-up foreword that is short.\n\nA. WRITER\n',
    'MADE UP\n',
    'PART O N E\n\nThe Made-up\nWays\n',
    '1\nTH E ART OF\nMAKI N G UP\n\nThe first paragraph of the made-up chapter runs on over a line\n'
    'and ends here.\nThe second paragraph is broken at the foot of the page with a soft hy\xad\n'
    'phen and runs on over the\n\n3\n',
    '4\n\nMADE-UP B OOK\n\nnext page, where it ends.\nFinding Thi ngs\n'
    'A paragraph under the subheading.\n',
    'The Art of Making Up\n\n5\n\nThe Art of Making Up was named again in the running head above.\n\n'
    'APPEN DIX A\nA LIST OF TH I NGS\n\nOne made-up thing.\n',
    'I N DEX\n\nart, 4\n',
]
SPEC = {'scanned': True, 'start': 'FOREWORD', 'start_title': 'Foreword', 'stop': r'I\s*N\s*D\s*E\s*X',
        'heads': ['MADE-UP BOOK', 'Appendix A'], 'drop': 'MADE UP',
        'contents': [['part', 'Part One: The Made-up Ways'], ['chapter', '1. The Art of Making Up'], ['sub', 'Finding Things'],
                     ['sub', 'A Subheading Not in the Text'], ['section', 'Appendix A. A List of Things']]}


class ScannedPdfTests(unittest.TestCase):
    def setUp(self):
        with mock.patch.object(scanned_pdf, 'text', return_value='\f'.join(PAGES)):
            self.nodes = scanned_pdf.read(Path('made-up.pdf'), SPEC)
            self.missed = scanned_pdf.missed(Path('made-up.pdf'), SPEC)
        self.by_title = {title: (depth, markup) for depth, title, markup in self.nodes}

    def test_sections_are_named_from_the_contents(self):
        self.assertEqual([(d, t) for d, t, _ in self.nodes], [
            (0, 'Foreword'), (0, 'Part One: The Made-up Ways'), (1, '1. The Art of Making Up'),
            (0, 'Appendix A. A List of Things')])

    def test_the_text_starts_at_start_and_ends_before_stop(self):
        markup = ''.join(m for _, _, m in self.nodes)
        self.assertNotIn('CONTENTS', markup)
        self.assertNotIn('art, 4', markup)
        self.assertIn('<p>A made-up foreword that is short.</p>', self.by_title['Foreword'][1])

    def test_a_half_title_is_dropped(self):
        self.assertNotIn('MADE UP', self.by_title['Foreword'][1])

    def test_running_heads_and_page_numbers_are_left_out(self):
        markup = self.by_title['1. The Art of Making Up'][1]
        self.assertNotIn('B OOK', markup)
        self.assertNotIn('>3', markup)
        self.assertNotIn(' 5 ', markup)
        self.assertNotIn('<p>The Art of Making Up</p>', markup)

    def test_a_paragraph_runs_on_over_a_page_and_a_soft_hyphen_joins_its_word(self):
        markup = self.by_title['1. The Art of Making Up'][1]
        self.assertIn('<p>The second paragraph is broken at the foot of the page with a soft hyphen and runs on over '
                      'the next page, where it ends.</p>', markup)
        self.assertIn('<p>The first paragraph of the made-up chapter runs on over a line and ends here.</p>', markup)

    def test_a_subheading_is_found_by_its_letters_and_named_from_the_contents(self):
        markup = self.by_title['1. The Art of Making Up'][1]
        self.assertIn('<h4>Finding Things</h4><p>A paragraph under the subheading.</p>', markup)

    def test_a_head_in_small_letters_is_told_from_the_heading_in_capitals(self):
        # "Appendix A" is a running head; "APPEN DIX A" opens the appendix.
        self.assertIn('<p>One made-up thing.</p>', self.by_title['Appendix A. A List of Things'][1])

    def test_a_title_missing_from_the_text_does_not_stop_the_rest(self):
        self.assertEqual(self.missed, ['A Subheading Not in the Text'])

    def test_a_misread_letter_still_matches_a_long_title(self):
        self.assertTrue(scanned_pdf.similar(scanned_pdf.letters('l nspectional Readi ng'), scanned_pdf.letters('Inspectional Reading')))
        self.assertFalse(scanned_pdf.similar(scanned_pdf.letters('Active'), scanned_pdf.letters('Actor')))

    def test_local_books_read_a_scanned_spec(self):
        with mock.patch.object(scanned_pdf, 'read', return_value=[(0, 'X', '')]) as read:
            self.assertEqual(localbooks.read_with(Path('made-up.pdf'), SPEC), [(0, 'X', '')])
        read.assert_called_once()


# An e-book read by the same reader (The Justification of God's shape, 2026-11-28): no running heads,
# a one-line title at the top of a page, endnotes in brackets listed at the back under chapter labels.
EBOOK = [
    'Contents\nPreface\nI. Introduction\nII. The Made-up Chapter\nNotes\n',
    'Preface\nA made-up preface.\n',
    '1\nIntroduction\nThe opening words of the made-up introduction.\n',
    '2\nThe Made-up\nChapter\n1. A made-up subhead[1]\nA made-up claim cited here.[2] A verse numbered two ways, Exod 8:15[19],\n'
    'is no mark, while Ps Sol 9:4,5[59] would be one.\n\nA made-up line closing on its mark.\n[3]\n2. The second subhead\n'
    'The last made-up words.[4]\n',
    'Index of Passages\nGen 1:1 4\n',
    'Notes\nChapter 2: The Made-up\nChapter\n[1]. A note on a heading.\n[2]. A made-up note\nrunning on over a line.\n'
    '[3]. A lone mark’s note.\n[4]. The last note.\n',
]
EBOOK_SPEC = {'scanned': True, 'start': 'Preface', 'start_nth': 2, 'start_title': 'Preface', 'stop': 'Index of Passages',
              'title_heads': False, 'notes': 'Notes', 'chapter_notes': r'Chapter (\d+): .+', 'note_marks': 'brackets',
              'contents': [['chapter', 'Chapter 1. Introduction', 'Introduction'],
                           ['chapter', 'Chapter 2. The Made-up Chapter', 'The Made-up Chapter'],
                           ['sub', '1. A made-up subhead'], ['sub', '2. The second subhead']]}


class EbookTests(unittest.TestCase):
    def read(self, pages, spec):
        with mock.patch.object(scanned_pdf, 'text', return_value='\f'.join(pages)):
            return scanned_pdf.read(Path('made-up.pdf'), spec)

    def test_a_title_at_a_page_top_is_its_heading_without_title_heads(self):
        titles = [t for _, t, _ in self.read(EBOOK, EBOOK_SPEC)]
        self.assertEqual(titles, ['Preface', 'Chapter 1. Introduction', 'Chapter 2. The Made-up Chapter'])
        # By default a page-top line reading like a title is a running head: the introduction runs into the preface.
        default = [t for _, t, _ in self.read(EBOOK, {**EBOOK_SPEC, 'title_heads': True})]
        self.assertNotIn('Chapter 1. Introduction', default)

    def test_bracketed_endnotes_go_where_they_are_cited_in_turn(self):
        chapter = self.read(EBOOK, EBOOK_SPEC)[2][2]
        self.assertEqual(chapter, '<h4>1. A made-up subhead</h4>'
                                  '<p><note>A note on a heading.</note>A made-up claim cited here.<note>A made-up note running '
                                  'on over a line.</note> A verse numbered two ways, Exod 8:15[19], is no mark, while Ps Sol '
                                  '9:4,5[59] would be one.</p><p>A made-up line closing on its mark.<note>A lone mark’s note.'
                                  '</note></p><h4>2. The second subhead</h4><p>The last made-up words.<note>The last note.</note></p>')

    def test_the_notes_list_is_not_read_as_text(self):
        markup = ''.join(m for _, _, m in self.read(EBOOK, EBOOK_SPEC))
        self.assertNotIn('[2].', markup)
        self.assertNotIn('Gen 1:1', markup)

    def test_numbered_endnotes_under_spaced_labels(self):
        """Notes "1. …" under labels pdftotext spaced ("C HAPTER T WO"), a running head and a page number
        among them left out, a line starting with a book's number running a note on, a lost mark's note
        going with the next, and a mark read before its chapter's heading (an epigraph) given that
        chapter's note."""
        pages = [
            'FOREWORD\nA made-up foreword.\n',
            'ONE\nThe made-up first chapter cites a note.1 Then another.2\n'
            'An epigraph for the next chapter.1\n',
            'TWO\nIts words lost a mark here and cite the next.3 The end.\n',
            'Notes\nCHAPTER ONE\nTHE FIRST\n1. First note.\n2. Second note, citing\n2 Corinthians 4:17 on its line.\n'
            'C HAPTER T WO\nTHE SECOND\n1. The epigraph’s note.\n',
            '236 = Notes from pages 1 – 9\n2. A note whose mark was lost.\n3. The third note.\n9\n',
        ]
        spec = {'scanned': True, 'start': 'FOREWORD', 'start_title': 'Foreword', 'notes': 'Notes', 'chapter_notes': r'C ?HAPTER [A-Z ]+',
                'drop': r'\d+ = Notes from pages .+', 'contents': [['chapter', 'Chapter 1', 'ONE'], ['chapter', 'Chapter 2', 'TWO']]}
        nodes = self.read(pages, spec)[1:]
        self.assertEqual([t for _, t, _ in nodes], ['Chapter 1', 'Chapter 2'])
        self.assertEqual(nodes[0][2], '<p>The made-up first chapter cites a note.<note>First note.</note> Then another.'
                                      '<note>Second note, citing 2 Corinthians 4:17 on its line.</note> An epigraph for the next '
                                      'chapter.<note>The epigraph’s note.</note></p>')
        self.assertEqual(nodes[1][2], '<p>Its words lost a mark here and cite the next.<note>A note whose mark was lost.</note>'
                                      '<note>The third note.</note> The end.</p>')

    def test_drop_capitals_join_their_words(self):
        """A capital alone before the rest of its word ("C" + "hristian"), "I" before a word of its own
        ("I hope"), and a capital pdftotext set after the paragraph it opens, put on the first word it
        makes a word with (a poem's line in small letters passed over)."""
        pages = [
            'ONE\nC\nhristian made-up words open the chapter. Christian again.\n',
            'TWO\nI\nhope this made-up line reads. Hope again.\n',
            'THREE\nyet a poem’s line set first;\n\nesus is the word it opens, and this made-up line ends here.\n\n'
            'Another made-up paragraph, Jesus named.\nJ\n',
        ]
        spec = {'scanned': True, 'start': 'ONE', 'start_title': 'One', 'dropcaps': True,
                'contents': [['chapter', 'Two', 'TWO'], ['chapter', 'Three', 'THREE']]}
        nodes = self.read(pages, spec)
        self.assertEqual(nodes[0][2], '<p>Christian made-up words open the chapter. Christian again.</p>')
        self.assertEqual(nodes[1][2], '<p>I hope this made-up line reads. Hope again.</p>')
        self.assertEqual(nodes[2][2], '<p>yet a poem’s line set first;</p><p>Jesus is the word it opens, and this made-up line '
                                      'ends here.</p><p>Another made-up paragraph, Jesus named.</p>')
        # Off unless asked: the capital stays where pdftotext put it.
        self.assertIn('C hristian', self.read(pages, {**spec, 'dropcaps': False})[0][2])

    def test_a_reference_line_ends_its_paragraph(self):
        pages = ['ONE\nA made-up epigraph that runs on\nMade 5:2\nThe opening paragraph, which is long enough to run.\n']
        spec = {'scanned': True, 'start': 'ONE', 'start_title': 'One', 'paragraph_ends': r'[A-Z][a-z]+ \d+:\d+'}
        self.assertEqual(self.read(pages, spec)[0][2],
                         '<p>A made-up epigraph that runs on Made 5:2</p><p>The opening paragraph, which is long enough to run.</p>')
        self.assertIn('Made 5:2 The opening', self.read(pages, {**spec, 'paragraph_ends': None})[0][2])


class NoteMarkTests(unittest.TestCase):
    def test_a_verse_number_is_no_mark_when_asked(self):
        from server import htmlbooks
        self.assertTrue(htmlbooks.note_mark(4).search('Made 3:24'))  # read_pdf_book's epigraph mark ("Micah 6:815")
        self.assertIsNone(htmlbooks.note_mark(4, after_verse=False).search('Made 3:24'))
        self.assertTrue(htmlbooks.note_mark(4, after_verse=False).search('a made-up word.4 Then'))


if __name__ == '__main__':
    unittest.main()
