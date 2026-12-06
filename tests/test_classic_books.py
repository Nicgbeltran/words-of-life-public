"""server/classic_books.py: the readers lane content-puritans added, on made-up text only."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from server import books, classic_books  # noqa: E402


class PartingTests(unittest.TestCase):
    def test_a_long_section_parts_at_its_divisions(self):
        filler = 'Then ' + ' '.join(['word'] * 40)
        markup = (f'<p>The opening text. {filler}</p>'
                  f'<p>I. The first head is here. {filler}</p><p>More of it. {filler}</p>'
                  f'<p>Use II. Of exhortation. {filler}</p>')
        nodes = classic_books.part_long([(0, 'Discourse I', markup)], classic_books.CHARNOCK_DIVISIONS, most=50)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Discourse I'), (1, 'I. The first head is here'), (1, 'Use II. Of exhortation')])
        self.assertIn('More of it.', nodes[1][2])
        self.assertEqual(''.join(m for _, _, m in nodes), markup)

    def test_a_short_section_stays_whole(self):
        nodes = [(0, 'Short', '<p>I. A head.</p><p>II. Another.</p>')]
        self.assertEqual(classic_books.part_long(nodes, classic_books.CHARNOCK_DIVISIONS), nodes)

    def test_a_long_first_sentence_is_cut_at_a_word(self):
        title = classic_books.first_sentence('<p>II. ' + 'very ' * 40 + 'long.</p>', most=30)
        self.assertTrue(title.startswith('II. very') and title.endswith('…') and len(title) < 45)


class NotesTests(unittest.TestCase):
    def test_offors_notes_are_linked_to_their_marks(self):
        text = ('<h2>A TREATISE;</h2><p>Some text.[1] More text.[2]</p><h5>FOOTNOTES:</h5>'
                '<p>1. The first note.—Ed.</p><p>2. The second note.</p>'
                '<h2>ANOTHER;</h2><p>Again.[1]</p><h5>FOOTNOTES:</h5><p>1. Its own first note.</p>')
        out = classic_books.offor_notes(text)
        self.assertIn('Some text.<a href="#onote-1">1</a>', out)
        self.assertIn('<p id="onote-2">2. The second note.</p>', out)
        self.assertIn('Again.<a href="#onote-3">1</a>', out)
        self.assertIn('<p id="onote-3">1. Its own first note.</p>', out)

    def test_table_notes_become_paragraphs(self):
        text = ('<table><tr id="fn_7"><td class="ft_nmbr"><a href="#x">7</a> –</td>'
                '<td class="ft_text">Job i. 5.</td></tr></table>')
        self.assertIn('<p id="fn_7">Job i. 5.</p>', classic_books.table_notes(text))


class OfforTests(unittest.TestCase):
    def setUp(self):
        classic_books._offor.update(treatise=None, skipping=False)

    def test_treatises_parts_and_a_left_out_treatise(self):
        depth = classic_books.offor_depth
        self.assertEqual(depth('Saved by Grace;'), 0)
        self.assertIsNone(depth('Or,'))
        self.assertEqual(depth('Quest. I.—What Is It to Be Saved?'), 1)
        self.assertIsNone(depth('Saved by Grace.'))  # its title again, over its text
        self.assertEqual(depth('Grace Abounding to the Chief of Sinners:'), 0)
        self.assertIsNone(depth('[His Conversion.]'))  # inside the treatise left out
        self.assertEqual(depth('The Strait Gate;'), 0)
        self.assertEqual(depth('[Reasons Why Few Are Saved.]'), 1)

    def test_titles(self):
        self.assertEqual(classic_books.offor_title('[bunyan’s account of himself.]'), 'Bunyan’s account of himself')
        self.assertEqual(classic_books.offor_title('Quest. Ii.—Who?'), 'Quest. II.—Who?')
        self.assertEqual(classic_books.offor_title('A Relaton of the Imprisonment of Mr. John Bunyan, Minister'),
                         'A Relation of the Imprisonment of Mr. John Bunyan')


class ScanTests(unittest.TestCase):
    """archive.org's OCR, made up: running heads, page numbers, notes at a page's foot."""
    OCR = (
        "PREFACE.\n\nA preface.\n\nCONTENTS.\n\nTHE FIRST TALK . . 1\n\nTHE SECOND TALK . . 9\n\n"
        "THE FIRST TALK.\n\nThe first talk begins here and it runs on to the end of\nthe page without a stop and\n\n"
        "12 MADE-UP BOOK.\n\n"
        "goes on over the page, as the OCR read it. A word is bro-\nken at a line's end.\n\n"
        "* A note at the foot of the page.\n\n"
        "THE FIRST TALK. 13\n\nMore of the first talk.\n\n"
        "THE SECOND TALK.\n\nThe second talk.\n\nxiv\n\nDIRECTION II. That we may be holy. And the rest of it, "
        "which runs on for a long while, as a direction's own words do, until the OCR has run the heading and its first "
        "paragraph well past the length of any heading.\n\n"
        "Its next paragraph.\n\nINDEX.\n\nAaron, 3.")

    def write(self, temp, text):
        path = Path(temp) / 'madeupbook00test_djvu.txt'
        path.write_text(text, encoding='utf-8')
        return path

    def test_blocks(self):
        blocks = classic_books.scan_blocks(self.OCR)
        texts = [b for b, _ in blocks]
        self.assertNotIn('12 MADE-UP BOOK.', texts)
        self.assertNotIn('xiv', texts)
        joined = next(b for b in blocks if b[0].startswith('The first talk begins'))
        self.assertIn('without a stop and goes on over the page', joined[0])
        self.assertIn('broken at', joined[0])
        self.assertEqual(joined[1], ['A note at the foot of the page.'])
        self.assertTrue(classic_books.running_head('lii APPENDIX TO MEMOIR.'))
        self.assertFalse(classic_books.running_head('LECTURE IV.'))
        self.assertFalse(classic_books.running_head('The first talk.'))

    def test_a_book_read_by_its_spec(self):
        with tempfile.TemporaryDirectory() as temp:
            path = self.write(temp, self.OCR)
            nodes = classic_books.read_scan([path], {
                'start': r'^PREFACE\.$', 'cut': [(r'^CONTENTS\.$', r'^THE FIRST TALK\.$')],
                'sequence': [(r'^THE FIRST TALK\.$', 'The First Talk'), (r'^THE SECOND TALK\.$', 'The Second Talk')],
                'heads': [(r'^DIRECTION [IVX]+\.', 0)], 'long_heads': True, 'stop': r'^INDEX\.$'})
        titles = [t for _, t, _ in nodes]
        self.assertEqual(titles, ['Preface', 'The First Talk', 'The Second Talk', 'Direction II. That we may be holy'])
        self.assertNotIn('SECOND TALK . .', nodes[0][2])
        self.assertIn('<note>A note at the foot of the page.</note>', nodes[1][2])
        self.assertIn('More of the first talk.', nodes[1][2])
        self.assertIn('And the rest of it', nodes[3][2])
        self.assertNotIn('Aaron', ''.join(m for _, _, m in nodes))

    def test_running_heads_begin_chapters(self):
        page = 'Words of the chapter, a whole paragraph of them.'
        text = '\n\n'.join(['OLD BOOK.', 'Its opening words.', 'FIRST MATTER.', page, 'OLD BOOK.', page, 'FIRST MATTER.', page, 'OLD BOOK.', page,
                            'FIRST MATTER.', page, 'SECOND MATTER.', page, 'OLD BOOK.', page, 'SECOND MATTER.', page, 'SECOND MATTER.', page])
        with tempfile.TemporaryDirectory() as temp:
            nodes = classic_books.read_scan([self.write(temp, text)], {'start': r'^OLD BOOK\.$', 'running': True})
        self.assertEqual([t for _, t, _ in nodes if t != 'Old Book'], ['First Matter', 'Second Matter'])


class ManifestTests(unittest.TestCase):
    def test_the_lanes_books_are_read_here_and_downloaded(self):
        for bid, numbers, *_ in books.PURITAN_GUTENBERG:
            entry = next(b for b in books.BOOKS if b[0] == bid)
            self.assertIn(bid, books.NOTED)
            self.assertIn(bid, books.WRITTEN_REFS)
            for n in numbers:
                self.assertIn(f'pg{n}', classic_books.SPECS)
                self.assertIn(f'Gutenberg/pg{n}.html', books.DOWNLOADS)
            self.assertIn('Public domain', entry[6])
        for bid, ids, *_ in books.PURITAN_SCANS:
            entry = next(b for b in books.BOOKS if b[0] == bid)
            self.assertIn(bid, books.WRITTEN_REFS)
            self.assertIn(ids[0], classic_books.SCANS)
            self.assertTrue(all(f'Archive/{i}_djvu.txt' in books.DOWNLOADS for i in ids))
            self.assertIn('OCR', entry[6])
            self.assertIn('Public domain', entry[6])

    def test_several_files_make_volumes(self):
        page = ('<html><body><h2>CHAPTER I</h2><h3>THE START</h3><p>Text of the first volume.</p>'
                '</body></html>')
        with tempfile.TemporaryDirectory() as temp:
            paths = []
            for n in (9990001, 9990002):
                path = Path(temp) / f'pg{n}.html'
                path.write_text(page, encoding='utf-8')
                paths.append(path)
                classic_books.SPECS[path.stem] = {'start': r'^chapter i$', 'levels': {2: 0, 3: 0}, 'volume': f'Volume {n}'}
            try:
                nodes = classic_books.read(paths)
            finally:
                for path in paths:
                    del classic_books.SPECS[path.stem]
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Volume 9990001'), (1, 'Chapter I. The Start'), (0, 'Volume 9990002'), (1, 'Chapter I. The Start')])


if __name__ == '__main__':
    unittest.main()
