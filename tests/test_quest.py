import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

from server import library, media, quest

try:
    from test_macarthur import BOOKS  # unittest discover -s tests
except ImportError:
    from tests.test_macarthur import BOOKS

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import quest_pdf as pdf  # noqa: E402

# Everything below is made up, in the shape quest.json has; none of it is the study Bible's text.


class Extract(unittest.TestCase):
    """The PDF reader's rules that need no PDF: a note's passage, and which spans are notes."""

    def test_places(self):
        self.assertEqual(pdf.parse_places('38:27 – 30', 'Genesis', None)[0], [[38, 27, 38, 30]])
        self.assertEqual(pdf.parse_places('1:5,8,13', 'Genesis', None)[0], [[1, 5, 1, 5], [1, 8, 1, 8], [1, 13, 1, 13]])
        self.assertEqual(pdf.parse_places('7 TITLE', 'Psalms', None)[0], [[7, 1, 7, 1]], "a psalm's title is its first verse")
        self.assertEqual(pdf.parse_places('VV. 10 – 11', 'Obadiah', None)[0], [[1, 10, 1, 11]])
        self.assertEqual(pdf.parse_places('33:18—34:7', 'Exodus', None)[0], [[33, 18, 34, 7]])
        self.assertEqual(pdf.parse_places('17:14; SEE 12:10 – 12', 'Genesis', None)[0], [[17, 14, 17, 14]],
                         'a passage to compare is not the note’s own')
        self.assertEqual(pdf.parse_places('8:28; CF. MK 5:2', 'Matthew', None)[0], [[8, 28, 8, 28]])

    def test_notes_are_told_from_the_bible_by_their_fonts(self):
        span = lambda font, size, color: pdf.Span({'text': 'x', 'font': font, 'size': size, 'color': color, 'flags': 0,
                                                   'bbox': (0, 0, 1, 1)})
        self.assertEqual(pdf.span_kind(span('FuturaStd-Bold', 7.0, pdf.TEAL)), 'qt')
        self.assertEqual(pdf.span_kind(span('ZNIVSansClosed11-Regular', 7.0, 0)), 'qb')
        self.assertIsNone(pdf.span_kind(span('ZNIVSerif', 8.2, 0)), 'the NIV text itself is never a note')
        self.assertIsNone(pdf.span_kind(span('ZNIVSans-Semibold', 9.0, pdf.TEAL)), "nor the NIV's headings")


class Load(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        (self.folder / 'Quest').mkdir()
        data = {'title': 'NIV Quest Study Bible', 'books': [
            {'book': 'Genesis', 'intro': 'Who wrote it?\nA made-up answer.', 'notes': [
                {'kind': 'question', 'places': [[38, 27, 38, 30]], 'title': 'WHICH MADE-UP TWIN CAME FIRST AT ZORAH?', 'ref': '38:27–30',
                 'text': 'Zorah was the made-up place. The first came out.\n\nA second made-up paragraph.'},
                {'kind': 'link', 'places': [[39, 1, 39, 1]], 'title': 'MADE-UP TWINS', 'ref': '39:1', 'text': 'A made-up link (25:26).'},
                {'kind': 'question', 'places': [[51, 1, 51, 1]], 'title': 'A CHAPTER GENESIS HASN’T?', 'text': 'Left out.'},
                {'kind': 'other', 'places': [[40, 1, 41, 2]], 'title': 'WHY A MADE-UP *WORD*?', 'text': 'A made-up *answer* over chapters.'},
            ]},
        ], 'articles': [{'title': 'A Made-Up Article', 'text': 'See Romans 8:28.', 'book': None}],
            'pictures': [{'title': 'A MADE-UP MAP OF ISAAC', 'ref': '25:19', 'book': 'Genesis', 'places': [[25, 19, 25, 19]],
                          'file': 'pictures/map.png'},
                         {'title': 'A MADE-UP CHART (continued)', 'ref': None, 'book': 'Genesis', 'places': [],
                          'file': 'pictures/chart.png'}]}
        (self.folder / 'Quest' / 'pictures').mkdir()
        for name in ('map.png', 'chart.png'):
            (self.folder / 'Quest' / 'pictures' / name).write_bytes(b'made up')
        (self.folder / 'Quest' / 'quest.json').write_text(json.dumps(data))
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.executescript(media.SCHEMA)

    def test_every_part(self):
        self.assertEqual(quest.load(self.db, self.folder, lambda _: None, BOOKS), 3)
        q = lambda sql, *a: self.db.execute(sql, a).fetchall()
        self.assertEqual(q("SELECT chapter,verse,last,text FROM comments WHERE source='quest' ORDER BY chapter"), [
            (38, 27, 30, 'Which made-up twin came first at Zorah?\nZorah was the made-up place. The first came out.\n\n'
                         'A second made-up paragraph.'),
            (39, 1, 1, 'Link: Made-up twins\nA made-up link (25:26).'),
            (40, 1, 999, 'On 40:1–41:2. Why a made-up word?\nA made-up answer over chapters.'),
            (41, 1, 2, 'On 40:1–41:2. Why a made-up word?\nA made-up answer over chapters.')])
        # The book's look: the question bold, run into its answer, italics kept (server/ivp.py's styled blocks).
        import zlib
        body = json.loads(zlib.decompress(q("SELECT s.body FROM styled s JOIN comments c ON s.key=CAST(c.rowid AS TEXT) "
                                            "WHERE c.chapter=41")[0][0]))
        self.assertEqual(body, [{'t': 'p', 's': [{'t': 'On 40:1–41:2. ', 'y': 'i'}, {'t': 'Why a made-up ', 'y': 'b'},
                                                 {'t': 'word', 'y': 'bi'}, {'t': '?', 'y': 'b'}, ' ', 'A made-up ',
                                                 {'t': 'answer', 'y': 'i'}, ' over chapters.']}])
        # Maps on the chapters they draw; a chart with no passage on its whole book.
        self.assertEqual(q("SELECT p.title, r.book, r.start, r.finish FROM picture_refs r JOIN pictures p ON p.id=r.picture "
                           "WHERE p.source='quest-maps' ORDER BY p.ord"),
                         [('A Made-Up Map of Isaac', 'Genesis', 25001, 25999), ('A Made-Up Chart (continued)', 'Genesis', 1001, 50999)])
        self.assertEqual(q("SELECT text FROM intros WHERE source='quest'"), [('Who wrote it?\nA made-up answer.',)])
        self.assertEqual(q("SELECT grp FROM source_groups WHERE source='quest'"), [('Study notes',)])
        self.assertEqual(q("SELECT r.book, r.start FROM article_refs r JOIN articles a ON a.id=r.article WHERE a.source='quest-articles'"),
                         [('Romans', 8028)])

    def test_sentence_case_keeps_names(self):
        named = quest.names(['Potiphar served Pharaoh; the guard was his.', 'Then the guard left.'])
        self.assertEqual(quest.sentence_case('HOW IMPORTANT WAS POTIPHAR TO PHARAOH?', named), 'How important was Potiphar to Pharaoh?')
        self.assertEqual(quest.sentence_case('WHY DID GOD SPEAK?', named), 'Why did God speak?')
        self.assertEqual(quest.sentence_case('Already set', named), 'Already set')

    def test_nothing_without_the_extract(self):
        self.assertEqual(quest.load(self.db, Path(tempfile.mkdtemp()), print, BOOKS), 0)


if __name__ == '__main__':
    unittest.main()
