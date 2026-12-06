import io
import json
import sqlite3
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

from server import lasb, library, media

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import lasb_epub as epub  # noqa: E402

try:
    from test_macarthur import BOOKS  # noqa: E402  (unittest discover -s tests)
except ImportError:
    from tests.test_macarthur import BOOKS  # noqa: E402

# Everything below is made up, in the shapes the e-book's markup and lasb.json have; none of it is
# Scripture or the study Bible's text.
CHAPTER = '''<html><body><section><div class="NIV"><div class="chapter">
<a class="verse" id="vs-Ps.3.1"/>
<p class="chapter-number"><a>Psalm</a> <a>3</a></p>
<p class="outline-1">A. A MADE-UP PART OF THE BOOK (3:1–4:2)</p>
<p class="outline-blurb">Made-up words under the part.</p>
<p class="psa-book"><span class="subhead-sc">B<span class="cs-fake-sc">OOK</span></span> T<span>WO</span> (PSALMS 3:1–9:9)</p>
<p class="psa-theme"><span class="b">Theme:</span> A made-up theme.</p>
<p class="outline-2">1. A made-up subpart</p>
<p class="psa-title-ch">A made-up title.</p>
<div class="right"><p class="Chart-ref"><a>A Chart</a></p></div>
<p class="poetry-1-vn-ch"><a class="vn" href="x" id="vn-Ps.3.1"> 1</a>Made-up line one,<a class="cr" href="c">a</a></p>
<p class="poetry-2">made-up line two.<a class="tr" href="../NIV-Textnotes/x.xhtml#tn-Ps.3.1-a_NIV-Textnote_LASB">a</a> </p>
<a class="verse" id="vs-Ps.3.2"/>
<p class="outline-3">A Made-Up Heading</p>
<p class="body"><span class="vn-ital" id="vn-Ps.3.2">2</span><span class="ital">Made-up verse two.</span></p>
<a class="verse" id="vs-Ps.3.3"/><p class="body"><span class="vn">3</span></p>
<a class="verse" id="vs-Ps.3.4"/>
<p class="outline-1">B. ANOTHER MADE-UP PART (3:4)</p><p class="outline-blurb">Made-up words under it.</p>
<p class="body"><span class="vn">4</span>Made-up verse four <span class="print">on page 0000</span>.</p>
</div></div></section></body></html>'''
NOTES = '''<html><body>
<section class="LASB" epub:type="rearnote"><div class="StudyNote" id="a">
<p class="note"><a class="note-ref" href="../NIV/x.xhtml#vs-Ps.3.1">3:1–4:2</a> A made-up note over two chapters.</p>
<p class="note-para">Its second paragraph, <span class="note-ital">made up</span>.</p>
</div></section>
<section class="LASB" epub:type="rearnote"><div class="StudyNote" id="b">
<p class="note"><a class="note-ref" href="../NIV/x.xhtml#vs-Ps.3.2">3:2, 4</a> A made-up note on two verses.</p>
</div></section>
</body></html>'''
FOOTNOTES = '''<div class="NIV-Textnote" id="tn-Ps.3.1-a_NIV-Textnote_LASB">
<p class="tn"><span class="tn-marker">a</span><a class="tn-ref" href="x">Psalm 3:1</a>  Or <span class="tn-ital">made up</span></p></div>'''
PROFILE = '''<html><head><title>X</title></head><body><div class="Profile">
<p class="pro-ref">4:1</p><p class="pro-name">MADE-UP PERSON</p>
<p class="pro-first"><span class="pro-lead-in">A MADE-UP OPENING</span> runs on into its sentence.</p>
<p class="pro-subtitle">Vital statistics:</p><p class="pro-list">Where: Made-up town</p>
</div></body></html>'''


def made_up_epub(path):
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr('NIV/19-Ps-003.001-003.004_NIV.xhtml', CHAPTER)
        z.writestr('NIV-Textnotes/19-Ps-003.001-003.004_NIV-Textnotes.xhtml', FOOTNOTES)
        z.writestr('StudyNotes/19-Ps-003_StudyNotes.xhtml', NOTES)
        z.writestr('BookIntros/19-Ps_BookIntro.xhtml',
                   '<html><body><p>Vital Statistics</p><p>Psalms</p><p class="intro">Made-up essay.</p>'
                   '<p class="vital-subhead">PURPOSE:</p><p class="vital-text">Made up.</p></body></html>')
        z.writestr('Profiles/MadeUp_Profile.xhtml', PROFILE)
        z.writestr('Profiles/19-Ps-Profiles_Index.xhtml', '<a href="MadeUp_Profile.xhtml#x">Made Up</a>')


class Extract(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        made_up_epub(self.root / 'made-up.epub')
        self.out, epub.OUT = epub.OUT, self.root / 'LASB'
        sys.stderr, self.err = io.StringIO(), sys.stderr

    def tearDown(self):
        epub.OUT, sys.stderr = self.out, self.err
        self.temp.cleanup()

    def test_places(self):
        self.assertEqual(epub.place('1:3–2:7', 50), [[1, 3, 2, 7]])
        self.assertEqual(epub.place('2:9, 16-17', 50), [[2, 9, 2, 9], [2, 16, 2, 17]])
        self.assertEqual(epub.place('5', 1), [[1, 5, 1, 5]], "a one-chapter book's verse")
        self.assertEqual(epub.place('Made-up words (', 50), [])
        self.assertEqual(epub.headline('A. THE STORY OF A MADE-UP THING'), 'A. The Story of a Made-Up Thing')

    def test_the_book(self):
        epub.extract(self.root / 'made-up.epub')
        data = json.loads((self.root / 'LASB' / 'lasb.json').read_text())
        psalms = next(b for b in data['books'] if b['book'] == 'Psalms')
        verses = {v[1]: v for v in psalms['verses']}
        # Verse numbers, cross-reference letters and print-only words gone; lines joined.
        self.assertEqual(verses[1][2], 'Made-up line one, made-up line two.')
        self.assertEqual(verses[1][3], 'Book Two\nA made-up title.', "the Psalter's book as the other Bibles name it")
        self.assertEqual(verses[1][4], ['Or made up'])
        self.assertEqual(verses[2][2:4], ['Made-up verse two.', 'A Made-Up Heading'])
        self.assertNotIn(3, verses, 'a verse the NIV leaves out has no row')
        self.assertEqual(verses[4][2], 'Made-up verse four.')
        notes = [(n['kind'], n['places'], n['text']) for n in psalms['notes']]
        self.assertIn(('outline', [[3, 1, 3, 1]], 'A. A Made-Up Part of the Book (3:1–4:2)\nMade-up words under the part.'), notes)
        self.assertIn(('outline', [[3, 1, 3, 1]], 'Theme.\nA made-up theme.'), notes)
        # A part at a later verse stays at its verse, never joined to one left without a blurb.
        self.assertIn(('outline', [[3, 4, 3, 4]], 'B. Another Made-Up Part (3:4)\nMade-up words under it.'), notes)
        self.assertIn(('note', [[3, 1, 4, 2]], 'A made-up note over two chapters.\n\nIts second paragraph, made up.'), notes)
        self.assertIn(('note', [[3, 2, 3, 2], [3, 4, 3, 4]], 'A made-up note on two verses.'), notes)
        self.assertEqual(psalms['intro'], 'Made-up essay.\n\nPurpose:\nMade up.')
        profile = data['articles'][0]
        self.assertEqual((profile['title'], profile['ref'], profile['book']), ('Made-Up Person', '4:1', 'Psalms'))
        self.assertTrue(profile['text'].startswith('A MADE-UP OPENING runs on into its sentence.'), profile['text'])


class Load(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        (self.folder / 'LASB' / 'pictures').mkdir(parents=True)
        (self.folder / 'LASB' / 'pictures' / '01-Gen12_10.jpg').write_bytes(b'\xff\xd8made up')
        data = {
            'books': [{'book': 'Genesis', 'intro': 'Made-up introduction.',
                       'verses': [[1, 1, 'Made-up verse one.', 'Made Up Heading', ['Or made up']], [1, 2, 'Made-up verse two.', None, None]],
                       'notes': [{'kind': 'note', 'places': [[1, 1, 2, 3]], 'text': 'A made-up section note.'},
                                 {'kind': 'outline', 'places': [[1, 2, 1, 2]], 'text': 'A. Made Up\nA made-up blurb.'}]}],
            'articles': [{'group': 'profiles', 'title': 'Made-Up Person', 'ref': '4:1', 'book': 'Genesis', 'text': 'See Exodus 3:4.'},
                         {'group': 'charts', 'title': 'Made-Up Chart', 'ref': '', 'book': None, 'text': 'Romans 8:28'}],
            'pictures': [{'title': 'Made-Up Map', 'caption': 'No reference here.', 'file': 'pictures/01-Gen12_10.jpg', 'book': 'Genesis'}],
        }
        (self.folder / 'LASB' / 'lasb.json').write_text(json.dumps(data))
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.executescript(media.SCHEMA)

    def test_every_part(self):
        self.assertEqual(lasb.load(self.db, self.folder, lambda _: None, BOOKS), 6)
        q = lambda sql, *a: self.db.execute(sql, a).fetchall()
        self.assertEqual(q("SELECT chapter,verse,heading,notes FROM bible WHERE source='NIV' ORDER BY verse"),
                         [(1, 1, 'Made Up Heading', '["Or made up"]'), (1, 2, None, None)])
        self.assertEqual(q("SELECT chapter,verse,last FROM comments WHERE source='lasb' ORDER BY chapter,verse"),
                         [(1, 1, 999), (1, 2, 2), (2, 1, 3)])
        self.assertEqual(q("SELECT text FROM comments WHERE chapter=2"), [('On 1:1–2:3.\nA made-up section note.',)])
        self.assertEqual(q("SELECT grp FROM source_groups WHERE source='lasb'"), [('Study notes',)])
        self.assertEqual(q("SELECT a.source,r.book,r.start,r.main FROM article_refs r JOIN articles a ON a.id=r.article ORDER BY a.id,r.rowid"),
                         [('lasb-profiles', 'Genesis', 4001, 1), ('lasb-profiles', 'Exodus', 3004, 0), ('lasb-charts', 'Romans', 8028, 0)])
        self.assertEqual(q("SELECT text FROM articles WHERE source='lasb-profiles'"), [('4:1\n\nSee Exodus 3:4.',)])
        self.assertEqual(q("SELECT book,start,finish FROM picture_refs"), [('Genesis', 12001, 12999)], "the chapter its file names")
        self.assertEqual([r[0] for r in q("SELECT id FROM sources ORDER BY id")],
                         ['NIV', 'lasb', 'lasb-articles', 'lasb-charts', 'lasb-maps', 'lasb-profiles'])

    def test_nothing_without_the_extract(self):
        self.assertEqual(lasb.load(self.db, Path(tempfile.mkdtemp()), print, BOOKS), 0)


if __name__ == '__main__':
    unittest.main()
