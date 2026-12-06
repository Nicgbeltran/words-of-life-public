"""The second batch of Brethren writers from STEM Publishing (2026-11-21): Rossier's and Dennett's
expositions as commentaries (server.stem) and their books, and Knight's church history, given whole on
a page (server.htmlbooks.read_stem_page). Every fixture is made up, in STEM's own markup; none of it
is a source's text or Scripture."""
import io
import sqlite3
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from server import books, htmlbooks, library, stem

NAV = '<div class="navbar"><a href="../../index.html" class="uplink">STEM Publishing</a><strong>:</strong> A Writer</div>'
LONG = ' made up' * 40


def page(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')


# A Rossier-style exposition: a title, the byline, the contents, an introduction, anchored headings of
# every shape, a part's title over its chapters, a heading under "* * *", and the note about the author.
EXPOSITION = f'''<html><head><title>Made up</title></head><body>{NAV}<div>
<h2>Meditations on a Made-up Book</h2>
<p>A. Writer.</p>
<p><b>Contents</b><br /><a href="X.html#a0">Introduction</a><br /><a href="X.html#a1">2 Kings 1</a> One<br />
<a href="X.html#a2">2 Kings 2 - 4</a> A part<br /><a href="X.html#a6">* * *</a></p>
<p id="a0"><b>Introduction</b></p>
<p>The introduction,{LONG}.</p>
<p id="a1">2 Kings 1<br /><b>A Made-up Title</b></p>
<p>Chapter one,{LONG} (2 Kings 1:3).</p>
<p><b>A heading in the text</b></p>
<p>More on chapter one,{LONG}.</p>
<p id="a2"><b>2 Kings 2 - 2 Kings 4</b> A part</p>
<p>A few words.</p>
<p id="a3">2 Kings 2:1-12 The first half</p>
<p>Verses one to twelve,{LONG}.</p>
<p><a href="#contents">Back</a></p>
<p>2 Kings 2:13 - 2 Kings 3:5<br /><b>Over two chapters</b></p>
<p>Across a chapter,{LONG}.</p>
<p id="a5"><b>Made-up King (2 Kings 4:8-37)</b></p>
<p>The king,{LONG}.</p>
<p id="a6">* * *</p>
<p>2 Kings 5<br /><i>After the stars</i></p>
<p>Chapter five,{LONG}.</p>
<p id="a7"><b>2 Kings 6 - 9</b> A part with words of its own</p>
<p>The part's own words,{LONG}.</p>
<p id="a8">2 Kings 8</p>
<p>Chapter eight,{LONG}.</p>
<p><b>About the author</b> &#8230; </p>
<p>Not the book's,{LONG}.</p>
</div></body></html>'''


class ExpositionTests(unittest.TestCase):
    CHAPTERS = {'2 Kings': 25, 'Jude': 1, 'Revelation': 22, 'Psalms': 150}

    def test_heading_passages(self):
        on = lambda text, book='2 Kings': stem.heading_passage(text, book, self.CHAPTERS)
        self.assertEqual(on('2 Kings 1'), (1, 1, 1, 999))
        self.assertEqual(on('2 Kings 2:1-12 The Ascension'), (2, 1, 2, 12))
        self.assertEqual(on('2 Kings 6:24 - 2 Kings 7:20 The Siege'), (6, 24, 7, 20))
        self.assertEqual(on('2 Kings 19:41 - 2 Kings 20 Brothers'), (19, 41, 20, 999))  # a chapter, named
        self.assertEqual(on('2 Kings 24:18-25:21 Zedekiah'), (24, 18, 25, 21))
        self.assertEqual(on('2 Kings 3, 2 Kings 4:1-7.'), (3, 1, 4, 7))
        self.assertEqual(on('2 Kings 9 and 10'), (9, 1, 10, 999))
        self.assertEqual(on('Moriah (2 Chron. 3:1)'), None)  # another book
        self.assertEqual(on('Second Vision — Chapter 1:18-21'), (1, 18, 1, 21))
        self.assertEqual(on('REVELATION 10 - 11.', 'Revelation'), (10, 1, 11, 999))
        self.assertEqual(on('Reminders (Rev. 1:1-6)', 'Revelation'), (1, 1, 1, 6))
        self.assertEqual(on('4 — Psalms 123, 124.', 'Psalms'), (123, 1, 124, 999))
        self.assertEqual(on('The Epistle of Jude 7-16.', 'Jude'), (1, 7, 1, 16))  # one chapter: verses
        self.assertEqual(on('2 Kings 30'), None)  # past the book's end

    def test_exposition_page_and_its_sections(self):
        intro, sections = stem.exposition_page(EXPOSITION, 'X', '2 Kings', self.CHAPTERS)
        self.assertEqual(len(intro), 1)  # its words; not the title, byline, contents or the heading "Introduction"
        self.assertTrue(intro[0].startswith('The introduction'))
        kept = stem.joined(sections)
        self.assertEqual([tuple(s[:4]) for s in kept],
                         [(1, 1, 1, 999), (2, 1, 2, 12), (2, 13, 3, 5), (4, 8, 4, 37), (5, 1, 5, 999), (6, 1, 7, 999), (8, 1, 8, 999)])
        first = kept[0]
        self.assertEqual(first[4], '2 Kings 1 A Made-up Title')
        self.assertIn('A heading in the text', first[5])
        # The part's title over chapters 2-4 says little: it opens 2:1-12.
        self.assertEqual(kept[1][5][:2], ['2 Kings 2 - 2 Kings 4 A part', 'A few words.'])
        self.assertNotIn('Back', kept[1][5])
        self.assertEqual(kept[4][4], '2 Kings 5 After the stars')  # the heading under "* * *"
        # A part with words of its own keeps them on the chapters before the next section.
        self.assertTrue(kept[5][5][0].startswith("The part's own words"))
        self.assertFalse(any('Not the book' in p for s in kept for p in s[5]))

    def test_exposition_rows_and_the_library(self):
        folder = Path(self.temp.name) / 'open'
        page(folder / stem.ROSSIER_FOLDER / '2KINGS.html', EXPOSITION)
        rows, intros = stem.exposition(folder, 'rossier', self.CHAPTERS)
        self.assertTrue(intros['2 Kings'].startswith('The introduction'))
        self.assertIn(('rossier', '2 Kings', 2, 13, 999), [r[:5] for r in rows])
        self.assertIn(('rossier', '2 Kings', 3, 1, 5), [r[:5] for r in rows])
        self.assertTrue(all(r[5].split('\n\n')[0] for r in rows))
        home = Path(self.temp.name) / 'home'
        with redirect_stdout(io.StringIO()):
            library.load(home, folder)
        db = sqlite3.connect(library.database(home))
        source = db.execute("SELECT kind, licence FROM sources WHERE id='rossier'").fetchone()
        group = db.execute("SELECT grp FROM source_groups WHERE source='rossier'").fetchone()
        db.close()
        self.assertEqual(source[0], 'commentary')
        self.assertIn('Believers Bookshelf', source[1])
        self.assertEqual(group[0], 'Brethren and dispensational')

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.temp.cleanup()


class WholePageBookTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_a_book_on_one_page(self):
        path = self.root / 'STEM/dennett/Made.html'
        page(path, f'''<html><body>{NAV}<h2>A Made-up Book.</h2><p>E. Writer.</p>
<p><a href="Made.html#a1">Chapter &nbsp;1 </a> Made-up Peace<br /><a href="Made.html#a2">Chapter &nbsp;2 </a> More Made-up Things</p>
<p><b>PREFACE.</b></p><p>The preface,{LONG}.</p>
<p id="a1">1.</p><p><b>Made-up Peace.</b></p><p>Peace, made up (Rom. 5:1).*</p><p>{{*A made-up note.}}</p>
<p><b>A heading in the text</b></p><p>More.</p>
<p id="a2"><b>CHAPTER 2. MORE MADE-UP THINGS.</b></p><p>Things.</p></body></html>''')
        nodes = htmlbooks.read_stem_page([path])
        self.assertEqual([t for _, t, _ in nodes], ['Preface', 'Chapter 1. Made-up Peace', 'Chapter 2. More Made-Up Things'])
        chapter = nodes[1][2]
        self.assertTrue(chapter.startswith('<p>Peace, made up (Rom. 5:1).<note>A made-up note.</note></p><h4>A heading in the text</h4>'))
        self.assertNotIn('Made-up Peace', chapter)  # the title under the bare heading isn't repeated

    def test_short_papers_and_a_book_in_two_pages(self):
        one, two = self.root / 'STEM/rossier/One.html', self.root / 'STEM/rossier/Two.html'
        page(one, f'<html><body>{NAV}<h2>The Made-up Paper.</h2><p>H. Writer.</p><p>A paper,{LONG}.</p></body></html>')
        page(two, f'<html><body>{NAV}<h2>Another Paper?</h2><p>Another,{LONG}.</p></body></html>')
        self.assertEqual([t for _, t, _ in htmlbooks.read_stem_page([one, two])], ['The Made-up Paper', 'Another Paper?'])

    def test_the_manifest(self):
        new = {b[0]: b for b in books.BOOKS if b[0] in {w[0] for w in books.STEM_WHOLE_PAGES}}
        self.assertEqual(len(new), 19)
        self.assertTrue(new.keys() <= books.NOTED and new.keys() <= books.WRITTEN_REFS)
        self.assertTrue(all(b[5] == books.BRETHREN and 'free for personal study' in b[6] for b in new.values()))
        self.assertIn('Believer’s Bookshelf', new['rossier-jobs-three-questions'][6])
        self.assertIn('STEM/dennett/EXODUS2.html', books.DOWNLOADS)
        self.assertEqual(books.DOWNLOADS['STEM/knight-church-history/AEK.html'], f'{books.STEM}history/Young/AEK.html')
        exodus = new['dennett-typical-teachings-of-exodus']
        self.assertEqual(books.sources(self.root, exodus), [self.root / 'STEM/dennett/EXODUS1.html', self.root / 'STEM/dennett/EXODUS2.html'])
        page(self.root / 'STEM/dennett/EXODUS1.html', f'<html><body>{NAV}<h2>Exodus</h2><p id="a1"><b>CHAPTER 1. ONE.</b></p><p>The first, made up.</p></body></html>')
        page(self.root / 'STEM/dennett/EXODUS2.html', f'<html><body>{NAV}<h2>Exodus 25 - 40.</h2><p id="a2"><b>CHAPTER 2. TWO.</b></p><p>The second, made up.</p></body></html>')
        self.assertEqual([t for _, t, _ in books.read_module(books.sources(self.root, exodus))], ['Chapter 1. One', 'Chapter 2. Two'])
        # The expositions' pages are fetched with the rest (server.opendata takes stem.DOWNLOADS).
        self.assertEqual(stem.DOWNLOADS['STEM/dennett/APOCA3.html'], f'{stem.BASE}authors/dennett/APOCA3.html')


class DarbyLettersTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name) / 'STEM/darby-letters'

    def tearDown(self):
        self.temp.cleanup()

    def letter(self, name, paragraphs):
        page(self.root / name, f'<html><body>{NAV}<table class="next-prev"><tr><td><a href="x.html">previous</a></td></tr></table>'
             '<div class="lettertext">' + ''.join(f'<p>{p}</p>' for p in paragraphs) + f'<p class="letterid">[{name[:-5]}]</p></div></body></html>')

    def test_letters_in_their_volumes(self):
        page(self.root / 'volume-1.html', f'<html><body>{NAV}<h2>Letters of J. N. Darby - Volume 1</h2>'
             '<p><a href="../../../authors/darby/letters/51001E.html">1E</a> 1 A made-up person, Dublin, 1832</p>'
             '<p><a href="../../../authors/darby/letters/51002F.html">2F</a> 4 Another, 1833</p>'
             '<p><a href="../../../authors/darby/letters/51002F.html">2F</a> 4 Another, 1833</p></body></html>')  # listed twice
        self.letter('51001E.html', ['p1 MY DEAR BROTHER [A B Made], - A made-up letter (Rom. 8:28).*', '{*A made-up note.}',
                                    'Yours in the Lord.', '<i>Madeup, May 1st, 1832.</i>'])
        self.letter('51002F.html', ['p4 [From the French.] * * * A made-up fragment.'])
        nodes = htmlbooks.read_darby_letters(sorted(self.root.glob('*.html')))
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Volume 1'), (1, '1. My Dear Brother [A B Made] (Madeup, May 1st, 1832)'), (1, 'Letter 2')])
        self.assertTrue(nodes[1][2].startswith('<p>MY DEAR BROTHER [A B Made], - A made-up letter (Rom. 8:28).<note>A made-up note.</note></p>'))
        self.assertNotIn('51001E', nodes[1][2])
        self.assertEqual(nodes[2][2], '<p>[From the French.] * * * A made-up fragment.</p>')

    def test_the_manifest(self):
        letters = next(b for b in books.BOOKS if b[0] == 'darby-letters')
        self.assertEqual(len(books.DARBY_LETTER_PAGES), 1030)
        self.assertEqual(books.DARBY_LETTER_PAGES[:2], ['51001E', '51002E'])
        self.assertNotIn('53244E', books.DARBY_LETTER_PAGES)  # the list skips it
        self.assertEqual(books.DOWNLOADS['STEM/darby-letters/53356E.html'], f'{books.STEM}authors/darby/letters/53356E.html')
        self.assertEqual(len(letters[1]), 1033)
        self.assertIn('darby-letters', books.NOTED & books.WRITTEN_REFS)


if __name__ == '__main__':
    unittest.main()
