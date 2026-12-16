"""server/classic_books.py: the readers lane content-puritans added, on made-up text only."""
import re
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

    def test_a_lexicon_and_headings_that_begin_alike(self):
        # A paragraph opening with a quote mark is a footnote when it's short, so the Latin-lettered word's is long.
        text = '\n\n'.join(['FRONT.', 'Its opening words.', 'THE SECTION.-CHAP. I. 1-3.', 'On the first passage.', 'THE SECTION-CHAP. II. 4-6.',
                            'On the second, whose heading begins like the first.', 'LEXICON',
                            'Λόγος, ὁ, word, a made-up entry. Its text.', 'More on λόγος.', 'Λόγος 12 Λόγος',
                            '“Ayios, holy, a word the OCR read in Latin letters, ' + 'holy ' * 130 + 'and so on.', 'Ζωή, ἡ, life.'])
        heads = [(r'^(?:THE SECTION\S{0,3}\s?)?CHAP', 0), (r'^LEXICON$', 0)]
        with tempfile.TemporaryDirectory() as temp:
            path = self.write(temp, text)
            spec = {'start': r'^FRONT\.$', 'heads': heads, 'drop': r'^\S{1,25}\s+\d{1,4}\s+\S{1,25}$',
                    'entry': r'^([Α-Ωἀ-ῼ][Ͱ-Ͽἀ-῿]{1,20}|[“"]\s?[A-Z][a-z]{1,15})(?=[,.]\s)'}
            alike = classic_books.read_scan([path], spec)
            every = classic_books.read_scan([path], {**spec, 'every_head': True})
        self.assertEqual([t for _, t, _ in alike], ['Front', 'The Section.-Chap. I. 1-3', 'Lexicon', 'Λόγος', 'Ayios', 'Ζωή'])
        self.assertEqual([(d, t) for d, t, _ in every][1:4], [(0, 'The Section.-Chap. I. 1-3'), (0, 'The Section-Chap. II. 4-6'), (0, 'Lexicon')])
        self.assertEqual([d for d, _, _ in every][4:], [1, 1, 1])
        self.assertIn('More on λόγος.', every[4][2])
        self.assertNotIn('Λόγος 12', every[4][2])


class OcrPageTests(unittest.TestCase):
    """ocr_blocks: the printed page read from the OCR's lines (made-up text in the shape of Fairbairn's and Hengstenberg's scans:
    the text's lines about 40 letters, the notes' smaller type over 50)."""
    PAGES = [
        'THE BOOK.',
        'The made-up text of the book begins here\nand it runs on for a while as text does,\n'
        'line after line of plain words in a row,\nuntil the page comes to its end with the',
        '1 A made-up note in the smaller type, which runs wider\nthan the text above it does, and it goes on over more\n'
        'than two lines of the page.',
        '12 THE BOOK OF MADE-UP THINGS.',
        'which the note goes on with at the top of the next page\nbefore the text itself comes back again under it here,\nand ends.',
        'page, and so the sentence is whole again.',
        'Another paragraph of the made-up text is\nhere, and its last line has a note which\n'
        'the OCR ran onto it at the foot of a page\n2 Compare the made-up work, page twelve.',
        'THE BOOK OF MADE-UP THINGS.',
        'which ends this sentence over the page.',
        'A third paragraph runs to the end of its\npage with a full line that stops on the',
        'Messiah, and goes on with a capital here\nafter the page is turned, as it may do.',
        'A fourth paragraph cites a text from the\napostle, which the OCR set apart in the',
        '" Rom. vi. 14.',
        'margin of the page, and so it goes on.',
        'VOL.  I.  B',
        'A last paragraph speaks of the adapta\ntion of the text, which is well-\nknown.']
    SPEC = {'start': r'^THE BOOK\.$', 'ocr': {'note_width': 50, 'footnote': classic_books.SCAN_FOOTNOTE}}

    def blocks(self, **ocr):
        return classic_books.ocr_blocks('\n\n'.join(self.PAGES), {**self.SPEC, 'ocr': {**self.SPEC['ocr'], **ocr}})

    def test_notes_by_their_type_and_paragraphs_made_whole(self):
        blocks = self.blocks()
        texts = [b for b, _ in blocks]
        first = next(b for b in blocks if b[0].startswith('The made-up text'))
        self.assertTrue(first[0].endswith('its end with the page, and so the sentence is whole again.'))
        self.assertEqual(len(first[1]), 1)  # the note in the smaller type, its mark off, going on over the page
        self.assertTrue(first[1][0].startswith('A made-up note in the smaller type'))
        self.assertTrue(first[1][0].endswith('lines of the page. which the note goes on with at the top of the next page before '
                                             'the text itself comes back again under it here, and ends.'))
        self.assertEqual(first[1][0].raw[:4], '1 A ')
        self.assertFalse(any('MADE-UP THINGS' in t or 'VOL.' in t for t in texts))

    def test_a_note_on_a_paragraphs_last_line_and_a_lost_running_head(self):
        blocks = self.blocks()
        another = next(b for b in blocks if b[0].startswith('Another paragraph'))
        self.assertTrue(another[0].endswith('at the foot of a page which ends this sentence over the page.'))
        self.assertEqual(another[1], ['Compare the made-up work, page twelve.'])
        fourth = next(b for b in blocks if b[0].startswith('A fourth paragraph'))
        self.assertTrue(fourth[0].endswith('set apart in the margin of the page, and so it goes on.'))
        self.assertEqual(fourth[1], ['Rom. vi. 14.'])  # a reference whose mark the OCR garbled, kept as a note

    def test_a_paragraph_going_on_in_a_capital_after_a_full_line(self):
        third = next(b for b, _ in self.blocks() if b.startswith('A third paragraph'))
        self.assertIn('stops on the Messiah, and goes on with a capital here after the page is turned', third)

    def test_words_broken_at_a_lines_end(self):
        words = ({'adaptation', 'well', 'known'}, {'well', 'known', 'of', 'the'})
        self.assertTrue(classic_books.broken('adapta', 'tion', words))
        self.assertFalse(classic_books.broken('of', 'the', words))
        self.assertEqual(classic_books.join_ocr('the adapta', 'tion of it', words), 'the adaptation of it')
        self.assertEqual(classic_books.join_ocr('is well-', 'known.', words), 'is well-known.')
        self.assertEqual(classic_books.join_ocr('the adapta', 'tion of it'), 'the adapta tion of it')  # only with `words`
        wholes, halves = classic_books.vocabulary([['a zorbleflux b c', 'a zorbleflux b c']])
        self.assertIn('zorbleflux', wholes)
        self.assertNotIn('zorbleflux', halves)

    def test_running_heads_as_the_ocr_read_them(self):
        self.assertTrue(classic_books.running_head('4G5 THE TYPOLOGY OF SCRIPTURE.', ocr=True))
        self.assertTrue(classic_books.running_head('VOL.  I.  B', ocr=True))
        self.assertTrue(classic_books.running_head('360 APPENDIX IV.', ocr=True))
        self.assertFalse(classic_books.running_head('APPENDIX C.', ocr=True))
        self.assertFalse(classic_books.running_head('ON SACRIFICIAL WORSHIP.— P. 299.', ocr=True))
        self.assertTrue(classic_books.running_head('1. THE VISION OF THE HORSES.', ocr=True))
        self.assertFalse(classic_books.running_head('1. THE VISION OF THE HORSES.', ocr=True, keep=[re.compile(r'^\d\. [A-Z]')]))
        self.assertTrue(re.search(classic_books.TYPOLOGY_HEAD, '4G5 THE TYPOLOGY OF SCEIPTURE.'))
        self.assertFalse(re.search(classic_books.TYPOLOGY_HEAD, 'THE TYPOLOGY OF SCRIPTURE IN ITS MADE-UP BEARINGS'))

    def test_girdlestones_running_heads_and_marks(self):
        ocr = classic_books.SCANS['synonymsofoldtes00gird']['ocr']
        drop, footnote = re.compile(ocr['drop_lines']), re.compile(ocr['footnote'])
        for line in ['§ 4.] Repentance and Made-up Words.', '76 Made-up Words for Sin. [Ch. VI.', '[Ch. VI.', 'xii Preface.', 'B 2']:
            self.assertTrue(drop.search(line), line)
        for line in ['§ 3. The word is rendered made-up in Gen. 4. 7.', "1 Sam. 15. 22, ' Hath the Lord made up'"]:
            self.assertFalse(drop.search(line), line)
        self.assertFalse(footnote.match('§ 2. The word'))  # a section of a chapter, not a note
        self.assertFalse(footnote.match('1 Sam. 15. 22, a text'))
        self.assertTrue(footnote.match('* A made-up note.'))
        self.assertTrue(footnote.match('1 A made-up note.'))


class ScanSpecTests(unittest.TestCase):
    def write(self, temp, text):
        path = Path(temp) / 'madeupbook00test_djvu.txt'
        path.write_text(text, encoding='utf-8')
        return path

    def test_a_note_under_a_heading_is_kept(self):
        text = '\n\n'.join(['THE BOOK.', 'Its opening words.', 'CHAPTER I.', 'THE MADE-UP TEXT.',
                            '"All of it is made up for the test." — 2 Tim. iii. 16.', '* •', 'The chapter begins.'])
        with tempfile.TemporaryDirectory() as temp:
            nodes = classic_books.read_scan([self.write(temp, text)], {'start': r'^THE BOOK\.$', 'heads': [(r'^CHAPTER [IVX]+\.$', 0)]})
        self.assertEqual([t for _, t, _ in nodes][1:], ['Chapter I. The Made-Up Text'])
        self.assertIn('<p>"All of it is made up for the test." — 2 Tim. iii. 16.</p><p>The chapter begins.</p>', nodes[1][2])

    def test_a_long_title_under_a_bare_number_and_depths_in_a_sequence(self):
        below = ('THE PROPER NATURE OF THE MADE-UP SUBJECT, WHICH RUNS ON IN CAPITALS FOR A LONG WHILE AS THE OCR READ IT — '
                 '1. ITS FIRST PART — AND THE REST OF IT IN CAPITALS TOO, PAST THE LENGTH OF ANY TITLE')
        text = '\n\n'.join(['THE BOOK.', 'Its opening words.', 'PART ONE.', 'A paragraph.', 'CHAPTER SECOND.', below,
                            'The chapter begins.', 'A SUBJECT.', 'Another paragraph.'])
        spec = {'start': r'^THE BOOK\.$', 'heads': [(r'^CHAPTER [A-Z]+\.$', 1)], 'bare': r'^Chapter [A-Za-z]+\.?$', 'bare_most': 300,
                'sequence': [(r'^PART ONE\.$', 'Part One'), (r'^A SUBJECT\.$', 'A Subject', 1)], 'titles': [(r'^Part One$', 'Part the First')]}
        with tempfile.TemporaryDirectory() as temp:
            nodes = classic_books.read_scan([self.write(temp, text)], spec)
        self.assertEqual([d for d, _, _ in nodes], [0, 0, 1, 1])
        self.assertEqual(nodes[1][1], 'Part the First')
        self.assertTrue(nodes[2][1].startswith('Chapter Second'), nodes[2][1])
        self.assertIn('First Part', nodes[2][1])
        self.assertNotIn('REST OF IT', nodes[2][1].upper())
        self.assertIn('AND THE REST OF IT IN CAPITALS TOO', nodes[2][2])  # the whole kept as the chapter's first paragraph
        self.assertEqual(nodes[3][1], 'A Subject')

    def test_clean_parts_begin_where_a_paragraph_opens_well(self):
        paragraphs = ['<p>The first paragraph of a long made-up section has eleven words.</p>',
                      '<p>going on from a page the OCR broke, ten words in all.</p>',
                      '<p>A new sentence opens this paragraph well enough for a part.</p>',
                      '<p>Its last paragraph has a few more words in it too.</p>']
        nodes = [(0, 'Long', ''.join(paragraphs))]
        plain = classic_books.part_every(nodes, 10)
        clean = classic_books.part_every(nodes, 10, clean=True)
        self.assertTrue(plain[1][2].startswith(paragraphs[1]))
        self.assertTrue(clean[1][2].startswith(paragraphs[2]))
        self.assertEqual(clean[1][1], 'A new sentence opens this paragraph well enough for a part')

    def test_a_lexicons_headwords_made_right_from_its_index_and_running_heads(self):
        # Cremer's own patterns, on a made-up lexicon: an entry in Greek, one the OCR read in Latin letters ("“Zwn" for
        # ζωή), one with a slip ("Δέκη" for δίκη), a page's running head naming its words, and paragraphs that open
        # with a name or an English word, not a headword.
        cremer = classic_books.SCANS['biblicotheologic00cremuoft']
        text = '\n\n'.join([
            'FRONT.', 'Its opening words.', 'LEXICON', 'Λόγος, ὁ, word, a made-up entry, and its text runs on.', 'Λόγος 12 Ζωή',
            '“Zwn, ἡ, life, an entry the OCR read in Latin letters.', 'Aristotle, Pol. v. 10, ζωή and the rest of the entry.',
            'And so, to ζωή again, the entry ends.', 'Δέκη, ἡ, right, an entry the OCR misread.',
            'λόγος, 12   ζωή, 14   δίκη, 20', 'INDEX OF TEXTS.', 'Matt. v. 3, δέκα, 30'])
        spec = {'start': r'^FRONT\.$', 'heads': [(r'^LEXICON$', 0)], 'entry': cremer['entry'], 'drop': cremer['drop'],
                'stop': r'^λόγος,\s?12', 'headwords': (r'^λόγος,\s?12', r'^INDEX OF TEXTS'),
                'ocr': {'marks': cremer['ocr']['marks'], 'footnote': cremer['ocr']['footnote']}}
        with tempfile.TemporaryDirectory() as temp:
            nodes = classic_books.read_scan([self.write(temp, text)], spec)
        self.assertEqual([t for _, t, _ in nodes], ['Front', 'Lexicon', 'λόγος', 'ζωή', 'δίκη'])
        self.assertIn('Aristotle, Pol. v. 10', nodes[3][2])
        self.assertIn('And so, to ζωή again', nodes[3][2])
        self.assertNotIn('Λόγος 12', ''.join(m for _, _, m in nodes))
        self.assertEqual(classic_books.greek_key('Ἐκδίκησις'), 'εκδικησισ')
        self.assertEqual(classic_books.lookalike('ζωή'), classic_books.lookalike('Zwn'))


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
