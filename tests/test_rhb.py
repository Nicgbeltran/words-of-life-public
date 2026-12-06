import json
import sqlite3
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

from server import library, media, rhb

try:
    from test_macarthur import BOOKS  # unittest discover -s tests
except ImportError:
    from tests.test_macarthur import BOOKS

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import rhb_pdf as pdf  # noqa: E402

# Everything below is made up, in the shape the e-book's lines and rhb.json have; none of it is the
# study Bible's text.
BOLD, ITAL, PLAIN, BOLDITAL = 'LiberationSerif-Bold', 'LiberationSerif-Italic', 'LiberationSerif', 'LiberationSerif-BoldItal'


def line(*spans, x=5):
    return pdf.Line(1, x, [[f, 14.4, c, t] for f, c, t in spans])


class Extract(unittest.TestCase):
    """The PDF reader's rules that need no PDF: a note's passage, and how the notes' lines are read."""

    def test_passages(self):
        self.assertEqual(pdf.parse_ref('1:6–8', 'Genesis', None), [1, 6, 1, 8])
        self.assertEqual(pdf.parse_ref('1:31–2:3', 'Genesis', None), [1, 31, 2, 3])
        self.assertEqual(pdf.parse_ref('4', 'Genesis', None), [4, 1, 4, 999], 'a chapter of a longer book')
        self.assertEqual(pdf.parse_ref('4', 'Jude', None), [1, 4, 1, 4], 'a verse of a one-chapter book')
        self.assertEqual(pdf.parse_ref('3–4', 'Jude', None), [1, 3, 1, 4])
        self.assertEqual(pdf.parse_ref('119:137–38', 'Psalms', None), [119, 137, 119, 138], 'a range written short')

    def test_titles_in_small_capitals(self):
        title = pdf.title_of([pdf.Line(1, 100, [['LiberationSerif', 28.8, 0, 'H'], ['LiberationSerif', 20.2, 0, 'OW'],
                                                ['LiberationSerif', 28.8, 0, ' '], ['LiberationSerif', 20.2, 0, 'TO'],
                                                ['LiberationSerif', 28.8, 0, ' '], ['LiberationSerif', 20.2, 0, 'SING'],
                                                ['LiberationSerif', 28.8, 0, ' A'], ['LiberationSerif', 20.2, 0, 'S'],
                                                ['LiberationSerif', 28.8, 0, ' A'], ['LiberationSerif', 20.2, 0, ' MADE-UP']])])
        self.assertEqual(title, 'How to Sing as a Made-up')
        self.assertTrue(pdf.Line(1, 5, [['LiberationSerif', 10.8, 0, 'NOTES ON THE BOOK OF']]).is_lead())
        self.assertFalse(pdf.Line(1, 5, [['LiberationSerif', 10.8, 0, '—adapted from a made-up writer']]).is_lead(),
                         "an article's closing source is not the line over a title")

    def test_notes(self):
        r = pdf.Notes('Genesis')
        r.line(line((BOLD, 0, 'A MADE-UP SECTION (1:1—')))
        r.line(line((BOLD, pdf.BLUE, '2:3'), (BOLD, 0, ')')))
        r.line(line((PLAIN, 0, 'A made-up paragraph opening the section.')))
        r.line(line((BOLD, 0, 'Chapter 1: '), (BOLDITAL, 0, 'A made-up summary that')))
        r.line(line((BOLDITAL, 0, 'runs on.')))
        r.line(line((BOLD, pdf.BLUE, '1:2–3'), (BOLD, 0, ' '), (ITAL, 0, 'made up'), (PLAIN, 0, '. Words that')))
        r.line(line((PLAIN, 0, 'run on.')))
        r.line(line((BOLD, 0, 'Thoughts for Personal/Family Worship: Chapter 1')))
        r.line(line((PLAIN, 0, '1. A made-up thought that'), x=15))
        r.line(line((PLAIN, 0, 'runs on.'), x=34))
        r.line(line((BOLD, 0, 'Chapters 2–3: '), (BOLDITAL, 0, 'Another made-up summary.')))
        r.done()
        self.assertEqual(r.overviews, {1: 'A made-up summary that runs on.', 2: 'Another made-up summary.',
                                       3: 'Another made-up summary.'})
        [note] = r.notes
        self.assertEqual(note['places'], [[1, 2, 1, 3]])
        self.assertEqual(note['heads'], [{'t': 'h', 's': [{'t': 'A MADE-UP SECTION (1:1—2:3)', 'y': 'b'}], 'l': 1},
                                         {'t': 'p', 's': ['A made-up paragraph opening the section.']}])
        self.assertEqual(note['blocks'], [{'t': 'p', 's': [{'t': 'made up', 'y': 'i'}, '. Words that run on.']}])
        self.assertEqual(r.thoughts, {1: [{'t': 'li', 's': ['A made-up thought that runs on.'], 'l': 1, 'm': '1.'}]})

    def test_a_psalms_title(self):
        r = pdf.Notes('Psalms')
        r.line(line((BOLD, 0, 'Psalm 3: '), (BOLDITAL, 0, 'A made-up summary.')))
        r.line(line((BOLD, 0, 'Title'), (BOLD, 0, ' '), (ITAL, 0, 'made-up words'), (PLAIN, 0, '. A made-up note.')))
        r.done()
        self.assertEqual(r.notes[0]['places'], [[3, 1, 3, 1]], "a psalm's title is on its first verse")
        self.assertEqual(r.notes[0]['blocks'][0]['s'][:2], [{'t': 'Title ', 'y': 'b'}, {'t': 'made-up words', 'y': 'i'}])


class Load(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        (self.folder / 'RHB').mkdir()
        para = lambda *s: {'t': 'p', 's': list(s)}
        data = {'books': [{
            'book': 'Genesis',
            'intro': [{'t': 'h', 's': [{'t': 'Theme', 'y': 'bi'}]}, para('A made-up theme.')],
            'notes': [{'places': [[1, 1, 1, 1]], 'heads': [{'t': 'h', 's': [{'t': 'A MADE-UP SECTION (VV. 1–2)', 'y': 'b'}], 'l': 1}],
                       'blocks': [para({'t': 'made up', 'y': 'i'}, '. A made-up note.')]},
                      {'places': [[1, 31, 2, 3]], 'heads': [], 'blocks': [para('Over two chapters.')]}],
            'overviews': {'1': 'A made-up summary.'},
            'thoughts': {'1': [{'t': 'li', 's': ['A made-up thought.'], 'l': 1, 'm': '1.'}]}}],
            'articles': [{'title': 'A Made-Up Doctrine', 'group': 'doctrine', 'book': 'Genesis', 'chapters': [['Genesis', 3]],
                          'blocks': [para('See Romans 8:28.')]},
                         {'title': 'A Made-Up Century', 'group': 'Twenty Centuries of Church History', 'book': None,
                          'chapters': [], 'blocks': [para('Nothing cited.')]}]}
        (self.folder / 'RHB' / 'rhb.json').write_text(json.dumps(data))
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.executescript(media.SCHEMA)

    def test_every_part(self):
        self.assertEqual(rhb.load(self.db, self.folder, lambda _: None, BOOKS), 3)
        q = lambda sql, *a: self.db.execute(sql, a).fetchall()
        self.assertEqual(q("SELECT chapter,verse,last,text FROM comments WHERE source='rhb' ORDER BY rowid"), [
            (1, 1, 1, 'A Made-Up Section (vv. 1–2)\n\nmade up. A made-up note.'),
            (1, 31, 999, 'On 1:31–2:3.\nOver two chapters.'),
            (2, 1, 3, 'On 1:31–2:3.\nOver two chapters.'),
            (1, 1, 999, 'Thoughts for Personal/Family Worship\n\n1. A made-up thought.')])
        body = lambda rowid: json.loads(zlib.decompress(q("SELECT body FROM styled WHERE kind='comment' AND key=?", str(rowid))[0][0]))
        self.assertEqual(body(1), [{'t': 'h', 's': ['A Made-Up Section (vv. 1–2)']},
                                   {'t': 'p', 's': [{'t': 'made up', 'y': 'i'}, '. A made-up note.']}])
        self.assertEqual(body(3)[0], {'t': 'p', 's': [{'t': 'On 1:31–2:3. ', 'y': 'i'}, 'Over two chapters.']})
        self.assertEqual(q("SELECT chapter,text FROM chapter_intros WHERE source='rhb'"), [(1, 'A made-up summary.')])
        self.assertEqual(q("SELECT text FROM intros WHERE source='rhb'"), [('Theme\n\nA made-up theme.',)])
        self.assertEqual(q("SELECT grp FROM source_groups WHERE source='rhb'"), [('Study notes',)])
        # A doctrinal article on the chapter that points to it (main, so a chip) and on what it cites.
        self.assertEqual(q("SELECT a.source, r.book, r.start, r.finish, r.main FROM article_refs r JOIN articles a ON a.id=r.article "
                           "ORDER BY r.main DESC"),
                         [('rhb-articles', 'Genesis', 3001, 3999, 1), ('rhb-articles', 'Romans', 8028, 8028, 0)])
        self.assertEqual(q("SELECT source, title FROM articles ORDER BY id"),
                         [('rhb-articles', 'A Made-Up Doctrine'), ('rhb-helps', 'A Made-Up Century')])

    def test_nothing_without_the_extract(self):
        self.assertEqual(rhb.load(self.db, Path(tempfile.mkdtemp()), print, BOOKS), 0)


if __name__ == '__main__':
    unittest.main()
