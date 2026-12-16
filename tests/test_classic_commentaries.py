"""server/classic_commentaries.py: commentaries read from OCR, on made-up text only."""
import re
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from server import books, catalog, classic_commentaries as cc, library  # noqa: E402

OCR = '\n\n'.join([
    'PREFACE.', 'A preface to the made-up exposition.',
    'CHAPTER I.', 'The chapter opened in general terms.',
    '1. The first verse of the made-up book.', 'Its comment, which goes on.',
    '1. A numbered point inside the comment, not a verse.',
    '3. The third verse.', 'Its comment.',
    'CHAPTER IH.',  # the OCR's III: a chapter whose heading came out wrong, after one it lost
    '2. The second verse of chapter three.', 'Comment.',
    '9. A point far ahead, which is not a verse.',
    '4. The fourth verse.', 'Comment on it.',
    '1. Verse one again, where the OCR lost chapter four\'s heading.', 'Comment.',
])


class CommentaryTests(unittest.TestCase):
    def test_numbers(self):
        self.assertEqual([cc.number(x) for x in ['XIV', 'IH', 'Yin', 'XVIL', 'xl', 'lii', 'hi', '12']],
                         [14, 3, 8, 17, 40, 52, 3, 12])

    def test_verses_and_chapters(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'madeup00test_djvu.txt'
            path.write_text(OCR, encoding='utf-8')
            spec = {'id': 'made-up', 'book': 'Made', 'start': r'^PREFACE\.$', 'chapter': cc.CHAPTER_HEAD, 'verse': cc.VERSE_NUMBER}
            rows, intros, chapters = cc.read_commentary([path], spec, {'Made': [5, 5, 6, 4]})
        self.assertEqual([(r[2], r[3], r[4]) for r in rows], [(1, 1, 2), (1, 3, 5), (3, 2, 3), (3, 4, 6), (4, 1, 4)])
        self.assertIn('A numbered point inside the comment', rows[0][5])
        self.assertIn('A point far ahead', rows[2][5])
        self.assertIn('A preface', intros['Made'])
        self.assertEqual(chapters[('Made', 1)], 'The chapter opened in general terms.')

    def test_whole_chapters(self):
        text = '\n\n'.join(['PSALM I.', 'On the first psalm.', 'PSALM II.', 'On the second.', 'PSALM IV.', 'On the fourth.'])
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'madeup00test_djvu.txt'
            path.write_text(text, encoding='utf-8')
            spec = {'id': 'made-up', 'book': 'Psalms', 'start': r'^PSALM I\.$', 'chapter': r'^PSALM ([IVX]+)\.$', 'whole_chapters': True}
            rows, _, _ = cc.read_commentary([path], spec, {'Psalms': [6, 12, 8, 8]})
        self.assertEqual([(r[2], r[3], r[4], r[5]) for r in rows],
                         [(1, 1, 6, 'On the first psalm.'), (2, 1, 12, 'On the second.'), (4, 1, 8, 'On the fourth.')])

    def test_registered(self):
        for cid in cc.SOURCES:
            self.assertIn(cid, library.COMMENTARIES)
            self.assertIn(cid, catalog.COMMENTARIES)
            self.assertIn('OCR', library.COMMENTARIES[cid][2])
            self.assertTrue(all(f'Archive/{i}_djvu.txt' in books.DOWNLOADS for i in cc.SOURCES[cid]['ids']))

    def read_text(self, text, spec, counts):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'madeup00test_djvu.txt'
            path.write_text(text, encoding='utf-8')
            return cc.read_commentary([path], {'id': 'made-up', 'book': 'Made', **spec}, counts)

    def test_parts(self):
        text = '\n\n'.join(['CONTENTS', 'FIRST BOOK.', 'On the first book in general.', 'CHAPTER I.', '1. Its first verse.',
                            '2. Its second.', 'SECOND BOOK.', 'CHAPTER I.', '1. The second book begins.', 'CHAPTER II.',
                            '3. A part on only some verses.', 'INDEX', 'Not read.'])
        spec = {'parts': [{'book': 'One', 'start': r'^FIRST BOOK\.$'}, {'book': 'Two', 'start': r'^SECOND BOOK\.$', 'verses': [4, 3]}],
                'chapter': cc.CHAPTER_HEAD, 'verse': cc.VERSE_NUMBER, 'stop': r'^INDEX$', 'drop': r'BOOK\.$'}
        rows, intros, _ = self.read_text(text, spec, {'One': [3], 'Two': [9, 9]})
        self.assertEqual([r[1:5] for r in rows], [('One', 1, 1, 1), ('One', 1, 2, 3), ('Two', 1, 1, 4), ('Two', 2, 3, 3)])
        self.assertEqual(intros, {'One': 'On the first book in general.'})
        self.assertNotIn('Not read', ' '.join(r[5] for r in rows))

    def test_misread_numbers(self):
        self.assertEqual(cc.verse_number('8', 1, 3, 20), 3)      # an 8 that can only be the 3 after verse 1
        self.assertEqual(cc.verse_number('20', 25, 3, 28), 26)   # 0 for 6
        self.assertEqual(cc.verse_number('o', 4, 3, 20), 5)
        self.assertEqual(cc.verse_number('^-0', 9, 3, 20), None)
        self.assertEqual(cc.verse_number('^-0', 9, 3, 20, sequence=True), 10)
        text = '\n\n'.join(['START', 'CHAPTER T.', '(Ver. 1.) First.', '(Ter. 2.) Second.', '(ver. o.) Fifth, its 3 and 4 lost.',
                            '(Ver. 6.) Sixth.', 'V. 1, 8. Seventh and eighth, not a new chapter.'])
        spec = {'start': '^START$', 'chapter': r'^CHAPTER ([IVXLT]{1,4})\.?$',
                'verse': r'^(?:\(\s?[VTv]\s?[eo]r\.? |V\. )([\dIlo]{1,2})(?:\.\)|, (\d+)\.)', 'misread': True, 'most': 3}
        rows, _, _ = self.read_text(text, spec, {'Made': [9, 9]})
        self.assertEqual([(r[2], r[3], r[4]) for r in rows], [(1, 1, 1), (1, 2, 4), (1, 5, 5), (1, 6, 6), (1, 7, 9)])

    def test_lost_chapters_and_headings_mid_chapter(self):
        text = '\n\n'.join(['START', 'CHAPTER I.', 'Verse 1. — One.', 'Verse 14. — Fourteen.', 'Verse 3. — The next chapter\'s third.',
                            'CHAPTER III. 20-22.', 'Verse 20. — Twenty, where the heading began.'])
        spec = {'start': '^START$', 'chapter': r'^CHAPTER ([IVX]+)\.(?:\s*(\d+)-\d+\.)?$', 'verse': r'^Verse (\d+)\. —',
                'most': 20, 'lost_chapters': True}
        rows, _, _ = self.read_text(text, spec, {'Made': [14, 10, 22]})
        self.assertEqual([(r[2], r[3]) for r in rows], [(1, 1), (1, 14), (2, 3), (3, 20)])

    def test_strip_running_heads(self):
        text = '\n\n'.join(['START', 'CHAP. I.', 'Verfe 1. The first verse.', 'Comment.',
                            'Verfe 1. of the Song of Solomon. 37 and the comment goes on.'])
        spec = {'start': '^START$', 'chapter': cc.CHAPTER_HEAD, 'verse': r'^Verf[ec] (\d)\. ', 'strip': cc.SOURCES['durham-song']['strip']}
        rows, _, _ = self.read_text(text, spec, {'Made': [3]})
        self.assertEqual(rows[0][5], 'Verfe 1. The first verse.\n\nComment.\n\nand the comment goes on.')

    def test_running_heads(self):
        text = '\n\n'.join(['PREFACE', 'On the made-up epistle.', 'LECTURE I.', 'The first lecture opens.',
                            'Lecture I—Chapter 1 : 1-2. its page goes on.', 'LECTURE II.', 'The second.',
                            'Lecture II—Chapter 1 : 3. more of it.', 'Lecture II—Chapter 9 : 3. a misread head.',
                            'LECTURE III.', 'Lecture III—Chapter 2 : 1-4. chapter two.', 'INDEX', 'Not read.'])
        spec = {'running': r'Lecture [IVX]+—Chapter (\d) : (\d{1,2})(?:-(\d{1,2}))?', 'lecture': r'^LECTURE\b',
                'strip': r'^Lecture [IVX]+—Chapter \d : [\d-]+\.\s*', 'stop': r'^INDEX$'}
        rows, intros, _ = self.read_text(text, spec, {'Made': [5, 6]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 2), (1, 3, 5), (2, 1, 4)])
        self.assertEqual(rows[0][5], 'LECTURE I.\n\nThe first lecture opens.\n\nits page goes on.')
        self.assertIn('a misread head.', rows[1][5])
        self.assertEqual(intros, {'Made': 'PREFACE\n\nOn the made-up epistle.'})

    def test_overlapping_sections(self):
        text = '\n\n'.join(['START', 'GREETING (v. 1).', 'Its paraphrase.', 'EXAMPLES (vv. 2-5).', 'A phrase (v. 3).',
                            'MORE (vv. 5-8).', 'Its paraphrase.'])
        spec = {'start': '^START$', 'first_chapter': 1, 'chapter': r'(?!x)x', 'verse': r'^.{3,40}\(vv?\. (\d+)(?:-(\d+))?\)\.$',
                'most': 6}
        rows, _, _ = self.read_text(text, spec, {'Made': [8]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 1), (1, 2, 8)])
        rows, _, _ = self.read_text(text, {**spec, 'overlap': True}, {'Made': [8]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 1), (1, 2, 5), (1, 5, 8)])
        self.assertIn('A phrase (v. 3).', rows[1][5])

    def read_blocks(self, blocks, spec, counts, texts=None):
        """Read made-up paragraphs given as [text, its notes] (no scan), from a START paragraph."""
        blocks = [['START', '']] + [[b, ''] if isinstance(b, str) else list(b) for b in blocks]
        return cc.read_commentary(None, {'id': 'made-up', 'book': 'Made', 'start': '^START$', **spec}, counts, blocks=blocks,
                                  texts=texts)

    def test_rejoin_and_kept_notes(self):
        blocks = ['CHAPTER I.', '1. The first verse, whose comment a page', ['RUNNING HEAD', ' [Note: * Its foot note.]'],
                  'broke in two.', '2. The second.']
        spec = {'chapter': cc.CHAPTER_HEAD, 'verse': cc.VERSE_NUMBER, 'drop': '^RUNNING HEAD$'}
        rows, _, _ = self.read_blocks(blocks, spec, {'Made': [3]})
        self.assertEqual(rows[0][5], '1. The first verse, whose comment a page\n\nbroke in two.')
        rows, _, _ = self.read_blocks(blocks, {**spec, 'rejoin': True, 'keep_notes': True}, {'Made': [3]})
        self.assertEqual(rows[0][5], '1. The first verse, whose comment a page broke in two. [Note: * Its foot note.]')

    def test_repeats_and_marks_naming_a_chapter(self):
        blocks = ['CHAPTER I.', 'V. 1. The first verse.', 'V. 3. The third.', 'Its comment, which sends you to (See Zech.', '9:1.)',
                  'V. 3. A second paragraph on it, its mark printed again.', 'Chap. 2 : 1. The next chapter, its heading lost.']
        spec = {'chapter': cc.CHAPTER_HEAD, 'misread': True, 'most': 5,
                'verse': r'^(?:V\.|Ch(?:ap)?\. ?\d{1,2} ?:|\d{1,2} ?:) ?([\dIlS]{1,2})(?:\s*[,—–-]\s*(\d{1,2}))? ?\.'}
        rows, _, _ = self.read_blocks(blocks, spec, {'Made': [9, 4]})
        self.assertNotEqual([r[2:4] for r in rows], [(1, 1), (1, 3), (2, 1)])  # "9:1" read as 1:4, the second "V. 3." as 8
        rows, _, _ = self.read_blocks(blocks, {**spec, 'repeats': True, 'verse_chapter': r'^(?:Ch(?:ap)?\. ?)?(\d{1,2}) ?:'},
                                      {'Made': [9, 4]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 2), (1, 3, 9), (2, 1, 4)])
        self.assertIn('9:1.)', rows[1][5])
        self.assertIn('its mark printed again', rows[1][5])

    def test_verses_printed_together_widen(self):
        blocks = ['CHAPTER I.', '1. The first verse.', '2. The second, printed with it.', 'Their one comment, on both verses.',
                  '3. The third.', 'Its comment.']
        spec = {'chapter': cc.CHAPTER_HEAD, 'verse': cc.VERSE_NUMBER}
        rows, _, _ = self.read_blocks(blocks, spec, {'Made': [3]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 1), (1, 2, 2), (1, 3, 3)])
        rows, _, _ = self.read_blocks(blocks, {**spec, 'widen': True}, {'Made': [3]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 2), (1, 3, 3)])

    def test_headings_found_by_their_words(self):
        texts = {('Made', 1): ['In the beginning was a made-up word of grace and truth',
                               'And the made-up word went forth into all the lands of the earth',
                               'Behold the lilies of the valley and the roses of the field']}
        blocks = ['CHAPTER I.', 'Verfe i. In the beginning was a made-up word of grace and truth.',
                  'A comment on the first verse, long enough to count as one.', 'BRIDE.',
                  'Verfe 1. And the made-up word went forth into all the lands of the earth.', 'Its comment.',
                  'Verfe 2. And the made-up word went forth into all the lands, its second half.', 'More on it.',
                  "BRIDE's Words. Verfe 8. Behold the lilies of the valley and the roses of the field.", 'Its comment.']
        spec = {'chapter': cc.CHAPTER_HEAD, 'verse': r'(?:^|(?<=\s))Verf[ec]', 'match_text': True, 'most': 3,
                'label': r"BRIDE(?:'s Words)?\.", 'opens': r'^BRIDE\.$'}
        rows, _, _ = self.read_blocks(blocks, spec, {'Made': [3]}, texts)
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 1), (1, 2, 2), (1, 3, 3)])  # by the words, not "i.", "1." or "8."
        self.assertTrue(rows[1][5].startswith('BRIDE.\n\nVerfe 1.'))
        self.assertIn('its second half', rows[1][5])
        self.assertTrue(rows[2][5].startswith("BRIDE's Words. Verfe 8."))

    def test_front_matter_and_split_marks(self):
        blocks = ['CHAPTER I.', '(Ver. 1.) The first verse.— (Ver. 2.) The second, in the same paragraph.', 'Its comment.',
                  'A COMMENTARY,', 'By the writer who finished it.', 'CHAPTER I.', '(Ver. 3.) The third, his first.',
                  'CHAPTER II.', '(Ver. 1.) Chapter two.']
        spec = {'chapter': cc.CHAPTER_HEAD, 'verse': r'^\(Ver\. (\d)\.\)', 'front': r'^A COMMENTARY,$',
                'split': r'(?<=—)\s+(?=\(Ver\.)'}
        rows, _, chapters = self.read_blocks(blocks, spec, {'Made': [3, 3]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 1), (1, 2, 2), (1, 3, 3), (2, 1, 3)])
        self.assertEqual(chapters[('Made', 1)], 'A COMMENTARY,\n\nBy the writer who finished it.')

    def test_titles_open_their_comment(self):
        blocks = ['CHAPTER I.', 'V. 1. The first verse.', 'Its comment.', 'Vision II.',
                  'Chapter 1 : 2 — 3. — The second vision. ANALYSIS.', 'I. A point of the analysis.', 'V. 2, 3. The next two.',
                  'Their comment.', 'Vision III.', 'Chapter 2. — The third vision.', 'ANALYSIS.', 'V. 1. Chapter two begins.']
        spec = {'chapter': r'^(?:CHAPTER (?=I\.$)|Chapter )(\d{1,2}|[IVXL]{1,5})\b(?:\s?:\s?(\d{1,2})\b)?',
                'verse': r'^V\. (\d{1,2})(?:, (\d{1,2}))?\.', 'titles_open': True, 'chapter_titles': True, 'opens': r'^Vision [IVX]+\.$'}
        rows, _, chapters = self.read_blocks(blocks, spec, {'Made': [3, 4]})
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 1), (1, 2, 3), (2, 1, 4)])
        self.assertEqual(rows[0][5], 'V. 1. The first verse.\n\nIts comment.')
        self.assertTrue(rows[1][5].startswith('Vision II.\n\nChapter 1 : 2 — 3. — The second vision. ANALYSIS.\n\n'
                                              'I. A point of the analysis.\n\nV. 2, 3.'))
        self.assertEqual(chapters[('Made', 2)], 'Vision III.\n\nChapter 2. — The third vision.\n\nANALYSIS.')

    def test_first_verse_on_the_chapter_heading(self):
        blocks = ['CHAP. I Verfe 1. The first verse, on the heading\'s line.', 'Its comment.', 'Verfe 2. The second.']
        spec = {'chapter': r'^CHAP\. ([IVX]+)\b', 'verse': r'^Verfe (\d)\. '}
        rows, _, chapters = self.read_blocks(blocks, spec, {'Made': [2]})
        self.assertEqual([r[2:4] for r in rows], [(1, 2)])
        rows, _, _ = self.read_blocks(blocks, {**spec, 'chapter_rest': True}, {'Made': [2]})
        self.assertEqual([r[2:4] for r in rows], [(1, 1), (1, 2)])
        self.assertTrue(rows[0][5].startswith('Verfe 1. The first verse'))

    def test_lightfoot_marks(self):
        spec = cc.SOURCES['lightfoot-notes']
        verse, drop, head = re.compile(spec['verse']), re.compile(spec['drop']), re.compile(spec['bracket_head'])
        marks = {'I, 2. A made-up note.': ('I', '2'),  # verses 1-2, not verse 2
                 'II. verbum] its note.': ('II', None),  # verse 11
                 'I. 6 verbum] a note on verse 1.': ('I', None),
                 '7,8. Two verses.': ('7', '8'), '11—13. Three.': ('11', '13'), '12. One.': ('12', None)}
        for text, want in marks.items():
            m = verse.match(text)
            self.assertEqual((m[1], m.group(2)) if m else None, want, text)
        self.assertIsNone(verse.match('II. Eleven, or a numbered point, with no lemma on its line.'))
        for signature in ('1, EP, 17', 'L. EP. 14', 'LEP, 13'):  # a sheet's signature, never a verse
            self.assertTrue(drop.search(signature), signature)
        self.assertTrue(head.search('12 THE MADE-UP EPISTLE [I. 3'))
        self.assertTrue(head.search('I. 3] THE MADE-UP EPISTLE. 12'))
        self.assertIsNone(head.search('verbum] The word, as in v. 3.'))  # a lemma's note keeps its opening

    def test_scan_options(self):
        text = '\n\n'.join(['START', 'CHAPTER I.', '1. The first verse.', 'verbum] The word, as in v. 3.',
                            '‘The first,’ a quoted phrase that opens a paragraph.'])
        spec = {'start': '^START$', 'chapter': cc.CHAPTER_HEAD, 'verse': cc.VERSE_NUMBER}
        rows, _, _ = self.read_text(text, spec, {'Made': [3]})
        self.assertNotIn('verbum]', rows[0][5])  # taken for a page's running head
        self.assertNotIn('\n\n‘The first,’', rows[0][5])  # taken for a foot note
        rows, _, _ = self.read_text(text, {**spec, 'bracket_head': r'^[^\[\]]{2,30}\]\s*[A-Z][A-Z ]{2,60}\s+\d{1,4}$',
                                           'footnote': r'^[*•]\s*(?=\S)'}, {'Made': [3]})
        self.assertEqual(rows[0][5], '1. The first verse.\n\nverbum] The word, as in v. 3.\n\n'
                                     '‘The first,’ a quoted phrase that opens a paragraph.')

    def test_running_heads_lost_headings_and_unread_lecture(self):
        blocks = ['PREFACE', 'On the made-up epistle.', 'TECTURE I.',
                  ['Garbled', ' [Note: GRACE be unto you and peace, the passage printed in its box.]'], 'The first lecture.',
                  'Lecture I—Chapter 1 : 1-2. its page.', ['LECTURE II.', ' [Note: * a note on the heading.]'],
                  'The second lecture, its heads garbled.', 'Lecture II—Chapter 1 : το. its page.',
                  '‘ AND the third lecture opens with its passage quoted.', 'Lecture III—Chapter τ : 5-6. its page.']
        spec = {'running': r'Lecture [IVX]+—Chapter ([1-5τ]) : (\d{1,2})(?:-(\d{1,2}))?', 'lecture': r'^.{0,3}?ECTURE\b',
                'opening': r'^\s*\[Note: [A-Z]{3,}\b.{40}|^‘\s?[A-Z]{2,}\b', 'drop': r'^.{0,3}?ECTURE\b',
                'strip': r'^Lecture [IVX]+—Chapter \S+ : \S+\.\s*'}
        rows, intros, _ = cc.read_commentary(None, {'id': 'made-up', 'book': 'Made', **spec}, {'Made': [6]},
                                             blocks=[[b, ''] if isinstance(b, str) else b for b in blocks])
        self.assertEqual([r[2:5] for r in rows], [(1, 1, 2), (1, 3, 4), (1, 5, 6)])
        self.assertTrue(rows[0][5].startswith('Garbled [Note: GRACE'))
        self.assertEqual(rows[1][5], '[Note: * a note on the heading.]\n\nThe second lecture, its heads garbled.\n\nits page.')
        self.assertTrue(rows[2][5].startswith('‘ AND the third lecture'))
        self.assertEqual(intros, {'Made': 'PREFACE\n\nOn the made-up epistle.'})


if __name__ == '__main__':
    unittest.main()
