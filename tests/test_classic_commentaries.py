"""server/classic_commentaries.py: commentaries read from OCR, on made-up text only."""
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


if __name__ == '__main__':
    unittest.main()
