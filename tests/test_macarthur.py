import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

from server import library, macarthur, media

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import macarthur_ebook as ebook  # noqa: E402

# Everything below is made up, in the shapes the e-book and macarthur.json have; none of it is
# Scripture or the study Bible's text.
BOOKS = [(b, n) for b, n in zip(library.BOOKS, [50, 40, 27, 36, 34, 24, 21, 4, 31, 24, 22, 25, 29, 36, 10, 13, 10, 42,
                                                   150, 31, 12, 8, 66, 52, 5, 48, 12, 14, 3, 9, 1, 4, 7, 3, 3, 3, 2, 14, 4,
                                                   28, 16, 24, 21, 28, 16, 16, 13, 6, 6, 4, 4, 5, 3, 6, 4, 3, 1, 13, 5, 5,
                                                   3, 5, 1, 1, 1, 22])]


def span(text, size=14.4, bold=False, italic=False, x=72.0, y=100.0):
    font = 'LiberationSerif' + ('-Bold' if bold else '') + ('Italic' if italic and not bold else '')
    return {'text': text, 'size': size, 'font': font, 'bbox': (x, y, x + 10 * len(text), y + size)}


def line(spans, gap=16.6, x=72.0, page=1):
    return ebook.Line(page, {'bbox': (x, 100, 500, 116), 'spans': spans}, gap)


class References(unittest.TestCase):
    def test_lists_ranges_and_books(self):
        found = lambda text: [(b, s, f) for _, b, s, f in macarthur.references(text, BOOKS)]
        self.assertEqual(found('cf. Isa. 40:28; 45:8, 12; Jer. 10:16'),
                         [('Isaiah', 40028, 40028), ('Isaiah', 45008, 45008), ('Isaiah', 45012, 45012), ('Jeremiah', 10016, 10016)])
        self.assertEqual(found('Gen. 1:2–2:3'), [('Genesis', 1002, 2003)])
        self.assertEqual(found('Matt. 7:15ff.; Rev. 2–3'), [('Matthew', 7015, 7015), ('Revelation', 2001, 3999)])
        self.assertEqual(found('Jude 4; 2 John 6–11'), [('Jude', 1004, 1004), ('2 John', 1006, 1011)])
        self.assertEqual(found('2 Chron. 24:17–18a'), [('2 Chronicles', 24017, 24018)])
        # A word that isn't a book before a number doesn't hide the reference after it.
        self.assertEqual(found('Made up by God. 2 Tim. 3:16.'), [('2 Timothy', 3016, 3016)])
        self.assertEqual(found('in A.D. 70, the apostle John 25 years later'), [])


class Extraction(unittest.TestCase):
    def test_note_headings(self):
        self.assertEqual(ebook.note_places('1:1–2:3', 'Genesis'), ([(1, 1, 2, 3)], ''))
        self.assertEqual(ebook.note_places('3:Title', 'Psalms')[0], [(3, 0, 3, 0)])
        self.assertEqual(ebook.note_places('5–7', 'Jude')[0], [(1, 5, 1, 7)])
        self.assertEqual(ebook.note_places('18:10, 14Cf.', 'Genesis'), ([(18, 10, 18, 10), (18, 14, 18, 14)], 'Cf.'))
        self.assertEqual(ebook.note_places('2:11–12, 16–21', 'Exodus')[0], [(2, 11, 2, 12), (2, 16, 2, 21)])
        self.assertEqual(ebook.note_places('24:17–18a', '2 Chronicles')[0], [(24, 17, 24, 18)])
        # A section running on into the next book is kept where it starts.
        self.assertEqual(ebook.note_places('12:1–2 Kings 17:41', '1 Kings'), ([(12, 1, 12, 999)], ''))

    def test_notes_keep_their_headwords(self):
        items = [('line', line([span('MADE UP—NOTE ON', 10.8, bold=True), span(' '), span('1:2', bold=True), span(' '),
                                span('first words.', bold=True), span(' What they mean (cf. '), span('Rom. 8:1'), span(').')])),
                 ('line', line([span('more of it, and a '), span('word', bold=True), span(' bold mid-sentence. '),
                                span('second words', bold=True)])),
                 ('line', line([span('. Said of them.')])),
                 ('line', line([span('MADE UP—NOTE ON', 10.8, bold=True), span(' '), span('3:Title', bold=True),
                                span(' A note on the title.')], gap=31))]
        notes, _ = ebook.read_notes(items, 'Psalms')
        self.assertEqual(notes[0], ([(1, 2, 1, 2)], 'first words.\nWhat they mean (cf. Rom. 8:1). more of it, and a word '
                                                    'bold mid-sentence.\n\nsecond words.\nSaid of them.'))
        self.assertEqual(notes[1], ([(3, 0, 3, 0)], 'Title.\nA note on the title.'))

    def test_verses_headings_and_titles(self):
        lines = [line([span('Made Up Heading', 16.6, bold=True)]),
                 line([span('A made-up title of the ', italic=True), span('L', italic=True), span('ORD', 10.8, italic=True),
                       span(' [1]')], gap=20),
                 line([span('PSALM', 10.8), span(' 4', 16.6, bold=True), span(' '), span('†'), span('First verse of the L'),
                       span('ORD'.lower().upper(), 10.8), span(' here; ')]),
                 line([span('2', 8.6, bold=True), span('‡'), span('second verse')], x=101),
                 line([span('She', bold=True)]),
                 line([span('3', 8.6, bold=True), span('third [2] verse.')], x=101)]
        verses, _ = ebook.read_text(lines, 'Psalms')
        self.assertEqual(verses[(4, 1)], ['First verse of the LORD here;', 'Made Up Heading\nA made-up title of the LORD'])
        self.assertEqual(verses[(4, 2)], ['second verse', None])
        self.assertEqual(verses[(4, 3)], ['third verse.', 'She'])

    def test_footnotes_sharing_a_line(self):
        lines = [line([span('Footnotes for Made Up, Chapter 4', 16.6, bold=True)]),
                 line([span('[1] 4:1 Or made up [2] 4:3 Hebrew'), span(' made up')])]
        self.assertEqual(ebook.read_footnotes(lines, 'Psalms'), {(4, 1): ['Or made up'], (4, 3): ['Hebrew made up']})

    def test_tables(self):
        rows = [['Made Up Chart', None, None], ['Unit', 'Value', 'Name'], ['Alpha', 'one—\n$2', 'first'], ['Beta', '', 'second']]
        self.assertEqual(ebook.table_text(rows, 'made up chart'),
                         'Alpha\nValue: one—$2\nName: first\n\nBeta\nName: second')
        self.assertEqual(ebook.table_text([['Left', 'Right'], ['a', 'b']]), 'Left — Right\n\na — b')
        lists = [['First', 'Second'], ['1. Alpha', 'A. Group'], ['2. Beta', '3. Gamma'], ['', '4. Delta']]
        self.assertEqual(ebook.table_text(lists), 'First\n1. Alpha\n2. Beta\n\nSecond\nA. Group\n3. Gamma\n4. Delta')


class Loading(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        (self.folder / 'MacArthur' / 'pictures').mkdir(parents=True)
        (self.folder / 'MacArthur' / 'pictures' / 'map.jpg').write_bytes(b'\xff\xd8made up')
        data = {
            'books': [
                {'book': 'Genesis', 'intro': 'Title\n\nMade-up introduction.',
                 'verses': [[1, 1, 'Made-up verse one.', 'Made Up Heading', ['Or made up']], [1, 2, 'Made-up verse two.', None, []]],
                 'notes': [[[[1, 1, 2, 3]], 'A made-up section note.'], [[[1, 2, 1, 2], [1, 4, 1, 4]], 'made up.\nOn two verses.']]},
                {'book': 'Psalms', 'intro': '', 'verses': [], 'notes': [[[[3, 0, 3, 0]], 'Title.\nOn a title.']]},
                {'book': '1 Kings', 'intro': 'Made-up introduction to both.', 'verses': [], 'notes': []},
                {'book': '2 Kings', 'intro': '', 'verses': [], 'notes': []},
            ],
            'articles': [{'title': 'Made-Up Article', 'group': 'articles', 'book': None, 'text': 'See Gen. 1:1; Rom. 8:28.'},
                         {'title': 'Made-Up Chart', 'group': 'charts', 'book': 'Genesis', 'text': 'Alpha (Gen. 1:2) — Beta (Ex. 3:4)'}],
            'doctrines': [{'name': 'Made-Up Doctrine', 'group': 'Made-Up Doctrine',
                           'lines': [[0, 'Is made up. Gen. 1:1.'], [0, 'Is called'], [1, 'Alpha. Ex. 3:4; John 1:1.']]}],
            'pictures': [{'title': 'Made-Up Map', 'caption': 'c. 1000 B.C.\n\nSee Gen. 2:1.', 'map': True,
                          'file': 'pictures/map.jpg', 'book': 'Genesis', 'chapter': 10, 'group': 'Genesis'}],
        }
        (self.folder / 'MacArthur' / 'macarthur.json').write_text(json.dumps(data))
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.executescript(media.SCHEMA)

    def test_every_part(self):
        logged = []
        self.assertEqual(macarthur.load(self.db, self.folder, logged.append, BOOKS), 6)
        q = lambda sql, *a: self.db.execute(sql, a).fetchall()
        self.assertEqual(q("SELECT chapter,verse,text,heading,notes FROM bible WHERE source='ESV' ORDER BY verse"),
                         [(1, 1, 'Made-up verse one.', 'Made Up Heading', '["Or made up"]'), (1, 2, 'Made-up verse two.', None, None)])
        # A section over two chapters is on each; a note on two verses on both; a psalm's title on its first verse.
        self.assertEqual(q("SELECT book,chapter,verse,last FROM comments WHERE source='macarthur' ORDER BY book,chapter,verse"),
                         [('Genesis', 1, 1, 999), ('Genesis', 1, 2, 2), ('Genesis', 1, 4, 4), ('Genesis', 2, 1, 3), ('Psalms', 3, 1, 1)])
        # A section over chapters says which it is ("From verse 1" alone wouldn't).
        self.assertEqual(q("SELECT text FROM comments WHERE book='Genesis' AND chapter=2"), [('On 1:1–2:3.\nA made-up section note.',)])
        self.assertEqual(q("SELECT text FROM comments WHERE book='Genesis' AND verse=4"), [('made up.\nOn two verses.',)])
        self.assertEqual(q("SELECT book FROM intros WHERE source='macarthur' ORDER BY book"), [('1 Kings',), ('2 Kings',), ('Genesis',)])
        self.assertTrue(q("SELECT text FROM intros WHERE book='2 Kings'")[0][0].endswith('Made-up introduction to both.'))
        self.assertEqual(q("SELECT grp, grp_ord FROM source_groups WHERE source='macarthur'"), [('Study notes', 0)])
        self.assertEqual(q("SELECT a.source,r.book,r.start,r.main FROM article_refs r JOIN articles a ON a.id=r.article ORDER BY a.id,r.rowid"),
                         [('macarthur-articles', 'Genesis', 1001, 0), ('macarthur-articles', 'Romans', 8028, 0),
                          ('macarthur-charts', 'Genesis', 1002, 1), ('macarthur-charts', 'Exodus', 3004, 0)])
        self.assertEqual(q("SELECT heading,level,book,start FROM topic_refs ORDER BY ord"),
                         [('Is made up', 0, 'Genesis', 1001), ('Is called: Alpha', 1, 'Exodus', 3004), ('Is called: Alpha', 1, 'John', 1001)])
        self.assertEqual(q("SELECT title FROM pictures"), [('Made-Up Map (c. 1000 B.C.)',)])
        self.assertEqual(q("SELECT book,start,finish FROM picture_refs"), [('Genesis', 10001, 10999), ('Genesis', 2001, 2001)])
        self.assertEqual(q("SELECT id,kind FROM sources ORDER BY id"),
                         [('ESV', 'translation'), ('macarthur', 'commentary'), ('macarthur-articles', 'dictionary'),
                          ('macarthur-charts', 'dictionary'), ('macarthur-doctrines', 'topics'), ('macarthur-maps', 'maps')])

    def test_nothing_without_the_extract(self):
        self.assertEqual(macarthur.load(self.db, Path(tempfile.mkdtemp()), print, BOOKS), 0)


if __name__ == '__main__':
    unittest.main()
