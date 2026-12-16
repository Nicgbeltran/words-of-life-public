import gzip
import io
import json
import re
import sqlite3
import tempfile
import unittest
import zipfile
import zlib
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

from server import books, sword
import sword_fixtures

COUNTS = [(b, 150) for b in books.BIBLE]
# Made-up text in SWORD's general-book format; none of it is any book's.
NODES = [
    (0, 'MadeUp', '<p>A made-up title page.</p>'),
    (0, 'TOC', '<p>Contents, made up.</p>'),
    (0, 'Part I', '<title>PART I</title>'),
    (1, 'Chapter 1', '<title>Chapter 1</title><p>On <reference osisRef="Rom.8.13">Romans 8:13</reference>, '
                     'the made-up <hi type="italic">mortification</hi> of sin.</p>'
                     '<p>A second paragraph.<note>See <reference osisRef="Gal.5.24">Gal 5:24</reference>.</note></p>'),
    (1, 'Chapter 2', '<p>It has<note n="hath">Auto-modernized</note> been said in that<note n="therein">Auto-modernized</note>, '
                     'made up.</p><p>Lines<br/>of a<br/>made-up hymn</p>'),
    (0, 'C1', '<h3>SECTION 1: THE NATURE OF THIS MADE-UP OVERSIGHT</h3><p>As Rom. viii. 28 says, made up.</p>'),
    (0, 'Index', '<p><reference osisRef="Rom.8.13">Rom 8:13</reference>, made up.</p>'),
]


class GenbookTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_reading_order_and_depth(self):
        sword_fixtures.genbook(self.root / 'made/made', NODES)
        got = sword.read_genbook(self.root / 'made/made')
        self.assertEqual([(d, n) for d, n, _ in got], [(d, n) for d, n, _ in NODES])
        self.assertEqual(got[3][2], NODES[3][2])

    def test_shaping_the_contents(self):
        shaped = books.shape(NODES, 'MadeUp')
        # The module's own name is its title page; the contents it carries are left out.
        self.assertEqual([(d, t) for d, t, _ in shaped], [(0, 'Title page'), (0, 'Part I'), (1, 'Chapter 1'), (1, 'Chapter 2'), (0, 'C1'),
                                                          (0, 'Index')])
        # One top-level section holding the rest is folded away, its text kept as a title page.
        wrapped = books.shape([(0, 'Shaw', '<p>Made up.</p>'), (1, 'The Reformed Faith', ''), (2, 'Chapter I', '<p>x</p>')])
        self.assertEqual([(d, t) for d, t, _ in wrapped], [(0, 'Title page'), (0, 'Chapter I')])
        self.assertEqual(books.section_title('NPNF201'), 'Nicene and Post-Nicene Fathers, second series, volume 1')
        self.assertEqual(books.section_title('Clement_of_Rome'), 'Clement of Rome')
        self.assertEqual(books.section_title('THE PRINTERS TO THE READERS.'), 'The Printers to the Readers')
        self.assertEqual(books.title_case('BOOK SECOND. - OF THE KNOWLEDGE OF GOD'), 'Book Second. - Of the Knowledge of God')

    def test_owens_words_put_back(self):
        markup = NODES[4][2]
        restored = books.restore_wording(markup)
        self.assertIn('It hath been said therein, made up.', restored)
        self.assertNotIn('Auto-modernized', restored)
        self.assertEqual(books.restore_wording('Of which<note n="whereof">Auto-modernized</note> we speak'), 'Whereof we speak')

    def test_paragraphs_references_and_notes(self):
        blocks, refs = books.blocks_of(NODES[3][2], COUNTS)
        self.assertEqual([b['t'] for b in blocks], ['h', 'p', 'p'])
        self.assertEqual(blocks[1]['s'], ['On ', {'r': 'Romans 8:13', 'b': 'Romans', 's': 8013, 'f': 8013}, ', the made-up ',
                                          {'i': 'mortification'}, ' of sin.'])
        self.assertEqual(books.plain(blocks[2:]), 'A second paragraph.')  # the footnote isn't in the text
        # Its reference is, marked as a footnote's, on the paragraph it belongs to.
        self.assertEqual(refs, [('Romans', 8013, 8013, 1, 0), ('Galatians', 5024, 5024, 2, 1)])
        hymn, _ = books.blocks_of(NODES[4][2], COUNTS)
        self.assertEqual(hymn[1], {'t': 'q', 's': ['Lines\nof a\nmade-up hymn']})
        # References written in the text, a chapter in Roman numerals.
        _, written = books.blocks_of(NODES[5][2], COUNTS, written=True)
        self.assertEqual(written, [('Romans', 8028, 8028, 1, 0)])
        self.assertEqual(books.roman('xiv'), 14)

    def test_references_written_out(self):
        verses = {'Isaiah': [20] * 66, 'Romans': [30] * 16, 'Daniel': [21, 49, 30], 'Malachi': [14, 17, 18, 6], '1 John': [10] * 5,
                  'Psalms': [6] * 21 + [31], 'Jude': [25], '2 Corinthians': [24, 17, 18, 18]}
        refs = lambda text, **kw: books.written_refs(text, COUNTS, verses, **kw)
        self.assertEqual(books.verse_runs('2, 3'), [(2, 3)])
        self.assertEqual(books.verse_runs('3, 5-7, 8'), [(3, 3), (5, 8)])
        self.assertEqual(books.verse_runs('19 -25'), [(19, 25)])
        self.assertEqual(refs('Isa. liii. 5.'), [('Isaiah', 53005, 53005)])  # "Isa." isn't "1 sa."
        self.assertEqual(refs('II Cor. iv. 6'), [('2 Corinthians', 4006, 4006)])
        self.assertEqual(refs('Mal. iv. 2, 3 ; Rom. viii. 28, 1 John iv. 9.'),
                         [('Malachi', 4002, 4003), ('Romans', 8028, 8028), ('1 John', 4009, 4009)])
        # A chapter in capitals (Chrysostom's headings); unchecked without `verses`.
        self.assertEqual(books.written_refs('Matt. V. 1, 2.', COUNTS), [('Matthew', 5001, 5002)])
        self.assertEqual(refs('Jude 4'), [('Jude', 1004, 1004)])
        # A verse the chapter hasn't, and a chapter the book hasn't, are dropped; a range stops at the chapter's end.
        self.assertEqual(refs('Dan. iii. 51 ; Dan. xiii. 1 ; Dan. iii. 28 -40'), [('Daniel', 3028, 3030)])
        # Not books of the Bible: the Apocrypha, a letter, a book of a work.
        self.assertEqual(refs('Ecclus. ii. 1 ; Wisd. i. 1 ; Ep. ii. 4 ; Book iv. 3 ; Haer. iii. 4'), [])
        # "(ver. 5)": the chapter cited just before, or the psalm a section expounds.
        self.assertEqual(refs('Rom. vi. 9 ; ver. 11'), [('Romans', 6009, 6009), ('Romans', 6011, 6011)])
        self.assertEqual(refs('"why hast Thou forsaken me?" (ver. 1)'), [])
        self.assertEqual(refs('(ver. 1). Rom. vi. 9 (ver. 2)', expounds=('Psalms', 22)),
                         [('Psalms', 22001, 22001), ('Romans', 6009, 6009), ('Psalms', 22002, 22002)])
        self.assertEqual(books.expounded(['NPNF108', 'Psalm XXII', 'Section 2']), ('Psalms', 22))
        self.assertIsNone(books.expounded(['The Psalms of Degrees']))

    def test_references_in_footnotes(self):
        markup = ('<h3>Homily I. Rom. vi. 1, 2.</h3><p>Made-up words,<note n="1">Eph. v. 21 ; 1 Pet. v. 5.</note> and more '
                  'made-up words (ver. 3).<note n="2">Made up: see <scripRef passage="Gal 5:24">Gal 5:24</scripRef>.</note></p>')
        blocks, refs = books.blocks_of(markup, COUNTS, written=True)
        self.assertEqual(books.plain(blocks[1:]), 'Made-up words, and more made-up words (ver. 3).')
        self.assertEqual(sorted(refs), [('1 Peter', 5005, 5005, 1, 1), ('Ephesians', 5021, 5021, 1, 1),
                                        ('Galatians', 5024, 5024, 1, 1), ('Romans', 6001, 6002, 0, 0),
                                        # "(ver. 3)" in the chapter the heading cites.
                                        ('Romans', 6003, 6003, 1, 0)])
        # Without `written`, only what's marked up.
        self.assertEqual(books.blocks_of(markup, COUNTS)[1], [('Galatians', 5024, 5024, 1, 1)])

    def test_the_fathers_writers(self):
        self.assertEqual(books.father_of(['Ante-Nicene Fathers, volume 1', 'Irenæus', 'Against Heresies', 'Chapter I']), 'Irenaeus')
        self.assertEqual(books.father_of(['Ante-Nicene Fathers, volume 6', 'Dionysius', 'Epistles']), 'Dionysius of Alexandria')
        self.assertEqual(books.father_of(['Nicene and Post-Nicene Fathers, first series, volume 8', 'Psalm XXII']), 'Augustine of Hippo')
        self.assertEqual(books.father_of(['Nicene and Post-Nicene Fathers, first series, volume 10', 'Homilies On Matthew']),
                         'John Chrysostom')
        self.assertEqual(books.father_of(['Nicene and Post-Nicene Fathers, second series, volume 8', 'Basil The Great', 'Letters']),
                         'Basil of Caesarea')
        self.assertEqual(books.father_of(['Ante-Nicene Fathers, more', 'Rules of Faith', 'Irenæus AD 180']), 'Irenaeus')
        self.assertEqual(books.father_of(['Ante-Nicene Fathers, more', 'More Fathers', 'Aristides the Philosopher']),
                         'Aristides the Philosopher')
        # The editors' own sections are no father's.
        for top in ('Preface', 'Introductory Notice', 'Subject Index', 'Prolegomena', 'Contents'):
            self.assertIsNone(books.father_of(['Nicene and Post-Nicene Fathers, first series, volume 1', top]))
        self.assertIsNone(books.father_of(['Institutes', 'Book I']))

    def test_building_and_reading_the_database(self):
        folder, home = self.root / 'open', self.root / 'home'
        modules = self.root / 'modules'
        sword_fixtures.genbook(modules / 'modules/genbook/rawgenbook/madeup/madeup', NODES)
        (folder / 'SWORD' / 'Books').mkdir(parents=True)
        with zipfile.ZipFile(folder / 'SWORD' / 'Books' / 'MadeUp.zip', 'w') as z:
            for f in modules.rglob('*'):
                if f.is_file():
                    z.write(f, f.relative_to(modules))
        entry = ('made-up', 'Books/MadeUp', 'A Made-up Treatise', 'An Author', '1650', 'Theology', 'Public domain')
        with mock.patch.object(books, 'BOOKS', [entry]), mock.patch.object(books, 'counts_for', return_value=COUNTS), \
                redirect_stdout(io.StringIO()):
            total = books.build(home, folder)
            self.assertFalse(books.stale(home, folder))
            self.assertFalse(books.refresh(home, folder))
        self.assertEqual((total['books'], total['sections']), (1, 6))
        db = sqlite3.connect(books.database(home))
        rows = db.execute('SELECT title, depth, parent IS NULL, children FROM sections ORDER BY ord').fetchall()
        self.assertEqual(rows, [('Title page', 0, 1, 0), ('Part I', 0, 1, 2), ('Chapter 1', 1, 0, 0), ('Chapter 2', 1, 0, 0),
                                ('Section 1: The Nature of This Made-up Oversight', 0, 1, 0), ('Index', 0, 1, 0)])
        body = json.loads(zlib.decompress(db.execute("SELECT body FROM sections WHERE title='Chapter 2'").fetchone()[0]))
        self.assertIn('It hath been said therein', books.plain(body))
        self.assertEqual(db.execute("SELECT COUNT(*) FROM sections_fts WHERE sections_fts MATCH 'mortification'").fetchone()[0], 1)
        db.close()
        found = books.for_passage(home, 'Romans', 8, 13, 13)
        self.assertEqual([(g['book'], [s['title'] for s in g['sections']]) for g in found], [('made-up', ['Chapter 1'])])  # not the index
        self.assertEqual(found[0]['sections'][0]['path'], ['Part I'])
        text = books.section_text(home, found[0]['sections'][0]['id'])
        self.assertEqual((text['book_title'], text['title']), ('A Made-up Treatise', 'Chapter 1'))

    def test_building_the_fathers(self):
        """Made-up sections in the Fathers' layout: volume, writer, work, chapter."""
        nodes = [(0, 'ANF01', '<p>Made up.</p>'), (1, 'PREFACE', '<p>An editor, made up.<note n="1">Rom. viii. 28.</note></p>'),
                 (1, 'Irenæus', ''), (2, 'Against_Heresies', ''),
                 (3, 'Chapter_I', '<p>Made-up words.<note n="1">Rom. viii. 28 ; Isa. liii. 5.</note></p>'),
                 (0, 'NPNF108', ''), (1, 'Psalm_XXII', '<h3>Psalm XXII.</h3><p>"Made up" (ver. 1). Made up.<note n="2">Rom. viii. 28.</note></p>')]
        folder, home, modules = self.root / 'open', self.root / 'home', self.root / 'modules'
        sword_fixtures.genbook(modules / 'modules/genbook/rawgenbook/fathers/fathers', nodes)
        (folder / 'SWORD' / 'Books').mkdir(parents=True)
        with zipfile.ZipFile(folder / 'SWORD' / 'Books' / 'Fathers.zip', 'w') as z:
            for f in modules.rglob('*'):
                if f.is_file():
                    z.write(f, f.relative_to(modules))
        entry = ('early-church-fathers', 'Books/Fathers', 'The Early Church Fathers', 'Many', '1885', 'History and the fathers', 'PD')
        with mock.patch.object(books, 'BOOKS', [entry]), mock.patch.object(books, 'counts_for', return_value=COUNTS), \
                redirect_stdout(io.StringIO()):
            books.build(home, folder)
        found = books.fathers(home, 'Romans', 8, 28, 28)
        self.assertEqual([(w['writer'], w['total']) for w in found], [('Augustine of Hippo', 1), ('Irenaeus', 1)])
        self.assertEqual(found[1]['sections'][0]['path'], ['Irenæus', 'Against Heresies'])
        # The editor's preface cites it too, as a book's section, but under no writer.
        listed = books.for_passage(home, 'Romans', 8, 28, 28)
        self.assertEqual([(s['title'], s['writer']) for s in listed[0]['sections']],
                         [('Preface', None), ('Chapter I', 'Irenaeus'), ('Psalm XXII', 'Augustine of Hippo')])
        self.assertEqual([w['writer'] for w in books.fathers(home, 'Psalms', 22, 1, 1)], ['Augustine of Hippo'])
        self.assertEqual([w['writer'] for w in books.fathers(home, 'Isaiah', 53, 5, 5)], ['Irenaeus'])

    def test_ccel_books(self):
        """CCEL's own ThML: div1–div6 as sections, its Scripture marked up (some with the version named)."""
        volume = lambda n: (f'<ThML><ThML.head><DC.Title sub="Main">A Made-up History, Volume {n}</DC.Title></ThML.head><ThML.body>'
                            '<div1 title="Title Page" id="i"><h1>Made up</h1></div1>'
                            '<div1 title="Part One" id="ii"><p>Before.</p><div2 title="" id="ii.i"><h3>A Heading Only</h3>'
                            '<p>On <scripRef passage="John v. 39" parsed="kjv|John|5|39|0|0" osisRef="Bible.kjv:John.5.39">John v. 39</scripRef>.'
                            '<note n="1">Also <scripRef passage="Rom. iii. 20">Rom. iii. 20</scripRef>.</note></p></div2>'
                            '<p>After, still Part One.</p></div1>'
                            "<div1 title=\"Publisher\u2019s Foreword\" id=\"iii\"><p>A modern foreword, made up.</p></div1>"
                            '<div1 title="Indexes" id="iv"><div2 title="Index of Scripture References" id="iv.i"><p>John 5:39</p></div2></div1>'
                            '</ThML.body></ThML>')
        folder, home = self.root / 'open', self.root / 'home'
        (folder / 'CCEL' / 'books').mkdir(parents=True)
        for n in (1, 2):
            (folder / 'CCEL' / 'books' / f'made-history{n}.xml.gz').write_bytes(gzip.compress(volume(n).encode()))
        nodes = books.read_thml(folder / 'CCEL' / 'books' / 'made-history1.xml.gz')
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Title Page'), (0, 'Part One'), (1, 'A Heading Only'),
                                                         (0, 'Publisher’s Foreword'), (0, 'Indexes'), (1, 'Index of Scripture References')])
        self.assertIn('After, still Part One.', nodes[1][2])  # text after a subsection is its parent's
        self.assertNotIn('John v. 39', nodes[1][2])
        _, refs = books.blocks_of(nodes[2][2], COUNTS)
        self.assertEqual(refs, [('John', 5039, 5039, 1, 0), ('Romans', 3020, 3020, 1, 1)])  # the version named, the passage written
        entry = ('made-history', ('CCEL/books/made-history1', 'CCEL/books/made-history2'), 'A Made-up History', 'An Author', '1880',
                 'History and the fathers', 'PD')
        with mock.patch.object(books, 'BOOKS', [entry]), mock.patch.object(books, 'counts_for', return_value=COUNTS), \
                redirect_stdout(io.StringIO()):
            self.assertEqual(len(books.modules(folder)), 1)
            books.build(home, folder)
        db = sqlite3.connect(books.database(home))
        titles = [r[0] for r in db.execute("SELECT title FROM sections WHERE depth<=1 ORDER BY ord")]
        db.close()
        # Each volume a top-level section; the foreword and CCEL's generated indexes left out.
        self.assertEqual(titles, ['A Made-up History, Volume 1', 'Title Page', 'Part One', 'A Made-up History, Volume 2', 'Title Page',
                                  'Part One'])
        self.assertEqual(books.for_passage(home, 'John', 5, 39, 39)[0]['total'], 2)

    def test_ccel_classics_titled_as_their_books(self):
        """CCEL_CLASSICS: a bare "Chapter I" takes its heading's own title, after the reference and
        a note; a title in capitals is put in title case; a printed contents page is left out."""
        nodes = [(0, 'Original Table of Contents', '<p>I. Made up</p>'),
                 (0, 'Chapter I', '<h3>CHAPTER I <note n="1">Made-up note.</note> <br /><scripRef passage="John 3:16">John 3:16</scripRef>'
                                  '<br />"A MADE-UP TEXT."</h3><p>Words.</p>'),
                 (0, 'Chapter II', '<h1>II</h1><p>A chapter with no title of its own.</p>'),
                 (0, 'VI. MADE-UP TROUBLES (Continued)', '<p>Words.</p>'),
                 (0, 'VII. Made-up Peace', '<p>Words.</p>')]
        self.assertEqual([(d, t) for d, t, _ in books.tidy_classic(nodes)],
                         [(0, 'Contents'), (0, 'I. "A Made-up Text"'), (0, 'Chapter II'), (0, 'VI. Made-up Troubles (Continued)'),
                          (0, 'VII. Made-up Peace')])
        self.assertTrue(books.LEFT_OUT.match('Contents'))
        # A half-title and a "Prefatory Material" holding only the contents go; a chapter expounded
        # verse by verse is parted at each "Ver. N."
        volume = [(0, 'THE', '<h4>THE</h4><p>Made-up council.</p>'), (0, 'Title Page.', '<p>Made up.</p>'),
                  (0, 'Prefatory Material.', ''), (1, 'Contents.', '<p>I. Made up</p>'),
                  (0, 'Chapter I.', '<h2>CHAPTER I.</h2><p>On the first verse.</p><p>Ver. 2. Made-up words.</p><p>More.</p>'
                                    '<p><i>Ver. 3, 4.</i> Made up.</p><p>VER. 5-7. Made up.</p>'),
                  (0, 'Chapter II.', '<p>Ver. 1. Only one verse marked.</p>')]
        tidied = books.tidy_classic(volume)
        self.assertEqual([(d, t) for d, t, _ in tidied],
                         [(0, 'Title Page.'), (0, 'Contents'), (1, 'Contents.'), (0, 'Chapter I.'), (1, 'Verse 2'), (1, 'Verses 3, 4'),
                          (1, 'Verses 5–7'), (0, 'Chapter II.')])
        self.assertEqual(tidied[3][2], '<h2>CHAPTER I.</h2><p>On the first verse.</p>')
        self.assertEqual(tidied[4][2], '<p>Ver. 2. Made-up words.</p><p>More.</p>')
        # Under James (or Jude), each "Ver. N" is linked to the verse it opens, and still parts the chapter.
        james = [(0, 'An Exposition with Notes on the Epistle of James.', ''),
                 (1, 'Chapter I.', '<h2>CHAPTER I.</h2><p>On the first verse.</p><p>Ver. 2. Made up.</p><p class="continue">'
                                   '<scripCom osisRef="Bible:Jas.1.3" />Ver. 3, 4. Made up.</p><p>VER. 5-7. Made up.</p>')]
        tidied = books.tidy_classic(james)
        self.assertEqual([t for _, t, _ in tidied], ['An Exposition with Notes on the Epistle of James.', 'Chapter I.', 'Verse 2',
                                                       'Verses 3, 4', 'Verses 5–7'])
        refs = [books.blocks_of(m, COUNTS)[1] for _, _, m in tidied[2:]]
        self.assertEqual([r[0][:3] for r in refs], [('James', 1002, 1002), ('James', 1003, 1004), ('James', 1005, 1007)])
        # CCEL marks these books' Scripture up, so their written references aren't read again.
        self.assertFalse({b[0] for b in books.CCEL_CLASSICS} & books.WRITTEN_REFS)
        self.assertIn('ryle-upper_room.xml.gz', books.CLASSIC_FILES)

    def test_references_as_the_brethren_write_them(self):
        """Chapters in figures before the verses ("John 1. 32-34", "Rom. 8: 9"), and whole chapters
        ("(Matt. 2)", "Luke 9 - 11"), which also place a "Verses 1-5" after them; "Lecture 3" isn't one."""
        found = books.written_refs('The next chapter (Matt. 2). Verses 1-5 show it; John 1. 32-34; Rom. 8: 9; Luke 9 - 11; Lecture 3.',
                                   COUNTS)
        self.assertEqual(found, [('Matthew', 2001, 2999), ('Matthew', 2001, 2005), ('John', 1032, 1034), ('Romans', 8009, 8009),
                                 ('Luke', 9001, 11999)])

    def test_lists_going_on_in_the_same_book(self):
        """A list's later pairs are chapters of the same book ("Gen. 30. 27, 31. 49" is 31:49, not verse 31), in
        figures or Roman numerals; a number before a book's name stays a verse, and "v. 18" is a verse."""
        refs = lambda text: books.written_refs(text, COUNTS)
        self.assertEqual(refs('Made up, Gen. 30. 27, 31. 49; Heb. 1. 6, 2. 5.'),
                         [('Genesis', 30027, 30027), ('Genesis', 31049, 31049), ('Hebrews', 1006, 1006), ('Hebrews', 2005, 2005)])
        self.assertEqual(refs('Rev. 3. 10, 12. 9, and 16. 14, made up.'),
                         [('Revelation', 3010, 3010), ('Revelation', 12009, 12009), ('Revelation', 16014, 16014)])
        self.assertEqual(list(dict.fromkeys(refs('Acts 1:15; 2:41; 4:4.'))), [('Acts', 1015, 1015), ('Acts', 2041, 2041), ('Acts', 4004, 4004)])
        self.assertEqual(refs('Rom. 8. 28, 29. 1 Cor. 2. 9'), [('Romans', 8028, 8029), ('1 Corinthians', 2009, 2009)])
        self.assertEqual(refs('(Rev. vii. 4-17, xii. 14, xv. 3)'), [('Revelation', 7004, 7017), ('Revelation', 12014, 12014),
                                                                    ('Revelation', 15003, 15003)])
        self.assertEqual(refs('John iii. 16, v. 18, made up.'), [('John', 3016, 3016)])
        self.assertEqual(refs('1 2 Pet. iii. 3, 4. 22 made up.'), [('2 Peter', 3003, 3004)])  # a note's mark after it
        self.assertEqual(refs('Made up, Obad. ver. 17.'), [('Obadiah', 1017, 1017)])
        # "vers." only where the section's passage is known: the psalm it expounds, or an expository book's passage.
        self.assertEqual(books.written_refs('Made up (Rom. v. 1). Words (vers. 9, 10).', COUNTS, default=('John', 1)),
                         [('Romans', 5001, 5001)])
        self.assertEqual(books.written_refs('Words made up (vers. 9, 10). Then (ver. 3).', COUNTS, expounds=('Psalms', 22)),
                         [('Psalms', 22009, 22010), ('Psalms', 22003, 22003)])

    def test_the_ocrs_numerals_and_commas(self):
        """The OCR's capital I for an l in a numeral ("Ps. Ixxxiv. 10" is Psalm 84, and must be a well-formed numeral),
        and its comma for a book's full stop ("Ps, xxxvi. 7"), which needs the chapter's full stop."""
        refs = lambda text: books.written_refs(text, COUNTS)
        self.assertEqual(refs('Ps. Ixxxiv. 10, and cxxxii. 10, 17; Is. Iv. 3.'),
                         [('Psalms', 84010, 84010), ('Psalms', 132010, 132010), ('Psalms', 132017, 132017), ('Isaiah', 55003, 55003)])
        self.assertEqual(refs('Ps, xxxvi. 7, xlii. 8; Matt, ii. 2.'), [('Psalms', 36007, 36007), ('Psalms', 42008, 42008),
                                                                     ('Matthew', 2002, 2002)])
        self.assertEqual(refs('Ps. Ixiv made up; Ps, xxxvi 7 made up.'), [])
        self.assertEqual(books.chapter_number('Ixxxiv'), 84)
        self.assertIsNone(books.chapter_number('Ivxl'))

    def test_a_books_own_way_of_writing_references(self):
        """REF_STYLES' aliases (a book's own abbreviations, the OCR's misread names), only for that book; whole chapters
        in Roman numerals where a book asks for them; verses numbered as the Hebrew Bible numbers them."""
        text = 'Made up, Ez. 20. 40, 41; Eom. 12. 19; Mai. 3. 1.'
        self.assertEqual(books.written_refs(text, COUNTS), [])
        self.assertEqual(books.written_refs(text, COUNTS, context=books.RefContext(aliases={'ez': 'Ezek', 'eom': 'Rom', 'mai': 'Mal'})),
                         [('Ezekiel', 20040, 20041), ('Romans', 12019, 12019), ('Malachi', 3001, 3001)])
        whole = 'Made up in Ps. xxii., xlv. and cx.; am I. made up?'
        self.assertEqual(books.written_refs(whole, COUNTS), [])
        self.assertEqual(books.written_refs(whole, COUNTS, context=books.RefContext(whole=True)),
                         [('Psalms', 22001, 22999), ('Psalms', 45001, 45999), ('Psalms', 110001, 110999)])
        # A "ver." after a whole chapter stays in the chapter cited before it.
        self.assertEqual(books.written_refs('John v. 37 made up, as Is. vi. made up; ver. 36.', COUNTS,
                                            context=books.RefContext(whole=True)),
                         [('John', 5037, 5037), ('Isaiah', 6001, 6999), ('John', 5036, 5036)])
        # A made-up map in the Hebrew Bible's numbering: Joel's chapters iii. and iv. are English 2:28-32 and 3; a
        # psalm's title is verse 1 (Ps. iii.), or part of it (Ps. lxxiv.).
        verses = {'Joel': [20, 32, 21], 'Psalms': [6] * 2 + [8] + [10] * 70 + [23] + [10] * 76}
        mapping = {**{('Joel', 3, v): ('Joel', 2, 27 + v) for v in range(1, 6)}, **{('Joel', 4, v): ('Joel', 3, v) for v in range(1, 22)},
                   **{('Psalms', 3, v): ('Psalms', 3, v - 1) for v in range(1, 10)}, ('Psalms', 74, 1): ('Psalms', 74, 0)}
        hebrew = books.HebrewNumbering(mapping, verses)
        self.assertEqual(books.written_refs('Joel iv. 18; iii. 5; iii. 14; Ps. iii. 2-4; lxxiv. 1; iii. 1.', COUNTS, verses,
                                            context=books.RefContext(hebrew=hebrew)),
                         [('Joel', 3018, 3018), ('Joel', 2032, 2032), ('Joel', 3014, 3014),  # iii. 14 only the English has
                          ('Psalms', 3001, 3003), ('Psalms', 74001, 74001)])

    def test_an_exposition_places_its_verses(self):
        """A section expounding a passage: a "ver. 5" close after a citation is in its chapter, else in the passage
        (the chapter a lemma opening a sentence reached, or the one with that verse); "chap. xi. 6" is the book's."""
        verses = {'Isaiah': [31, 22, 26, 6, 30, 13, 25, 22, 21, 34, 16, 6, 22, 32, 9, 14, 14, 7, 25, 6, 17, 25, 18, 23, 12, 21,
                             13, 29, 24, 33, 9, 20, 24, 17, 10, 22, 38, 22, 8, 31, 29, 25, 28, 28, 25, 13, 15, 22, 26, 11, 23, 15,
                             12, 17, 13, 12, 21, 14, 21, 22, 11, 12, 19, 12, 25, 24],
                  'Luke': [80] * 24, 'Job': [22] * 42, 'Romans': [30] * 16, 'Zechariah': [21] * 14, 'Proverbs': [33] * 31,
                  'Lamentations': [22, 22, 66, 22, 22], 'John': [51] * 21}
        context = lambda: books.RefContext(expository=True, passage=('Isaiah', 52, 13, 53, 12))
        refs = lambda text: books.written_refs(text, COUNTS, verses, context=context())
        # (A verse before the passage's first, 13, is in its second chapter.)
        self.assertEqual(refs('Made up, Luke i. 68.--Ver. 9: made-up words. Job viii. 16. The made-up words here, in ver. 3.'),
                         [('Luke', 1068, 1068), ('Isaiah', 53009, 53009), ('Job', 8016, 8016), ('Isaiah', 53003, 53003)])
        self.assertEqual(refs('Made up, Rom. vi. 9; ver. 11.'), [('Romans', 6009, 6009), ('Romans', 6011, 6011)])
        self.assertEqual(refs('Made up, chap. xi. 6-9, and Zechariah, chap. xii. 10; chap. i. and ii.; this chapter I made up.'),
                         [('Isaiah', 11006, 11009), ('Zechariah', 12010, 12010), ('Isaiah', 1001, 2022)])
        # A lemma opening a sentence moves the chapter; "comp. chap. liii. 1" doesn't.
        self.assertEqual(refs('Made up. Chap. lii. 1-6: made up, comp. chap. liii. 1. Vers. 7-10: made up.'),
                         [('Isaiah', 52001, 52006), ('Isaiah', 53001, 53001), ('Isaiah', 52007, 52010)])
        # The book named again, "ibid.", and a verse the passage's chapter hasn't: the chapter cited before.
        self.assertEqual(refs('Prov. xxx. 19. Made up words on the passage in Proverbs. Ver. 18. Made up.'),
                         [('Proverbs', 30019, 30019), ('Proverbs', 30018, 30018)])
        self.assertEqual(refs('Lam. iii. 7, a long made-up quotation running on and on past sixty letters; compare also ibid. ver. 9.'),
                         [('Lamentations', 3007, 3007), ('Lamentations', 3009, 3009)])
        self.assertEqual(refs('John v. 39. Made up, Ps. xxii. and more. Made up. Ver. 40 made up.'),
                         [('John', 5039, 5039), ('John', 5040, 5040)])
        # A book alone (no chapters known): as elsewhere, the chapter cited just before.
        alone = books.RefContext(expository=True, passage=('Hosea', None, None, None, None))
        self.assertEqual(books.written_refs('Made up, Job viii. 16. Made up. Made up in ver. 3.', COUNTS, verses, context=alone),
                         [('Job', 8016, 8016), ('Job', 8003, 8003)])

    def test_a_sections_passage_from_its_titles(self):
        """The passage a section of an exposition expounds, from its titles (REF_STYLES' `passages` where a title
        doesn't say), whether it's the section's own, and the paragraphs that move its chapter."""
        self.assertEqual(books.title_passage('The Made-up Blessing (Gen. ix. 18-27.)', COUNTS), ('Genesis', (9, 18, 9, 27)))
        self.assertEqual(books.title_passage('Chapters LII. 13-LIII. 12', COUNTS), (None, (52, 13, 53, 12)))
        self.assertEqual(books.title_passage('Chap. I.-II. 3 (II. 1)', COUNTS), (None, (1, 1, 2, 3)))
        self.assertEqual(books.title_passage('Chap. VI. VII', COUNTS), (None, (6, 1, 7, 999)))
        self.assertEqual(books.title_passage('Chapters XIII. l.-XIV. 27', COUNTS), (None, (13, 1, 14, 27)))
        self.assertEqual(books.title_passage('The Section, Chap. III, 14-l7', COUNTS), (None, (3, 14, 3, 17)))
        self.assertEqual(books.title_passage('The Promise in 2 Samuel, Chap. VII', COUNTS), ('2 Samuel', (7, 1, 7, 999)))
        self.assertEqual(books.title_passage('General Preliminary Remarks', COUNTS), (None, None))
        style = {'expository': True, 'passages': {'The Made-up History': ('Mic. v. 1', False), 'The Made-up Angel': ''},
                 'cues': {'Chap. III.-V': [(r'The made-up turn', 4)]}}
        passage = lambda *titles: books.section_passage(list(titles), COUNTS, style)
        self.assertEqual(passage('The Prophet Micah', 'General Preliminary Remarks'), (('Micah', None, None, None, None), (), False))
        self.assertEqual(passage('The Prophet Micah', 'Chap. III.-V'), (('Micah', 3, 1, 5, 999), [(r'The made-up turn', 4)], True))
        self.assertEqual(passage('The Prophet Micah', 'The Made-up History', 'Among the Made-up'), (('Micah', 5, 1, 5, 1), (), False))
        self.assertEqual(passage('The Prophet Joel', 'The Made-up Angel'), (None, (), False))
        # In a section: a cue and a paragraph opening with its chapter move it, and a note is read in its paragraph's chapter;
        # the section lists its own passage.
        context, own = books.section_context(style, ['The Prophet Micah', 'Chap. III.-V'], COUNTS, None)
        markup = ('<p>Ver. 2. Made up.</p><p>The made-up turn comes. Ver. 3.<note>Made up, ver. 5.</note></p>'
                  '<p>Chap. v. 1. Made up, ver. 2.</p>')
        blocks, refs = books.blocks_of(markup, COUNTS, written=True, notes=True, context=context)
        self.assertEqual(sorted(refs), [('Micah', 3002, 3002, 0, 0), ('Micah', 4003, 4003, 1, 0), ('Micah', 4005, 4005, 1, 1),
                                        ('Micah', 5001, 5001, 3, 0), ('Micah', 5002, 5002, 3, 0)])
        self.assertTrue(own)
        self.assertEqual(context.own(None), ('Micah', 3001, 5999))

    def test_ebooks_and_web_pages(self):
        """STEM's EPUBs, CCEL's Gurnall and Foxe pages and STEM's Miller pages (server/htmlbooks.py), all made up."""
        from server import htmlbooks
        epub = self.root / 'made-up.epub'
        page = lambda body: f'<html><head><title>x</title></head><body class="calibre">{body}</body></html>'
        with zipfile.ZipFile(epub, 'w') as z:
            z.writestr('META-INF/container.xml', '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
            z.writestr('content.opf', '<package><manifest><item href="jacket.xhtml" id="j"/><item href="p1.html" id="a"/>'
                                      '<item href="p2.html" id="b"/></manifest><spine><itemref idref="j"/><itemref idref="a"/>'
                                      '<itemref idref="b"/></spine></package>')
            z.writestr('jacket.xhtml', page('<p>The cover, made up.</p>'))
            z.writestr('p1.html', page('<h1>Made-up Conversations</h1><h2>First Conversation</h2><h2>Faith, Made Up</h2>'
                                       '<p class="c">On <i>faith</i>, Rom. 10. 17, made up.</p><h2>W. T. P. W.</h2>'
                                       '<p class="c">A second paragraph.</p>'))
            z.writestr('p2.html', page('<h1>Made-up Conversations</h1><h2>First Conversation</h2><h2>Faith, Made Up</h2>'
                                       '<p>Continued after calibre split the page.</p><h1>301 ON THE MADE-UP SUCCESSION</h1>'
                                       '<h2>Genesis 1. 2; John 1. 32-34.</h2><p>Made up.</p>'))
        nodes = htmlbooks.read_epub(epub)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Made-up Conversations'), (1, 'First Conversation: Faith, Made Up'),
                                                         (0, 'ON THE MADE-UP SUCCESSION')])
        self.assertEqual(nodes[1][2], '<p>On <i>faith</i>, Rom. 10. 17, made up.</p><h4>W. T. P. W.</h4><p>A second paragraph.</p>'
                                      '<p>Continued after calibre split the page.</p>')
        self.assertIn('<h4>Genesis 1. 2; John 1. 32-34.</h4>', nodes[2][2])  # a heading that's a passage stays in the text
        blocks, refs = books.blocks_of(nodes[1][2], COUNTS, written=True)
        self.assertEqual([r[:4] for r in refs], [('Romans', 10017, 10017, 0)])
        # Gurnall: Word's pages, headings only centred lines (a drop capital splitting a word).
        gurnall = self.root / 'gurnall-armour'
        gurnall.mkdir()
        centre = lambda text: f"<p class=MsoNormal align=center style='text-align:center'><span>{text}</span></p>"
        body = lambda text: f"<p class=MsoNormal style='text-align:justify'>{text}</p>"
        (gurnall / 'gurnal01a.htm').write_text(centre('A treatise of') + centre('The Introduction') + body('Made up, Eph. 6:10.')
                                               + centre('Part First') + body('A made-up part.'), encoding='cp1252')
        (gurnall / 'gurnal02a.htm').write_bytes((centre('D irection F irst.') + centre('The Christian must be armed, made up.')
                                                 + centre('&#8216;Put on the whole armour&#8217;') + centre('DIRECTION I.&#8212;FIRST GENERAL PART.')
                                                 + centre("[A made-up heading broken") + centre('over two lines.]') + body('Made-up text.')
                                                 + "<p class=MsoNormal style='tab-stops:center 264.6pt'>Division First.&#8212;Made up.</p>"
                                                 + body('More, made up.')).encode('cp1252'))
        nodes = htmlbooks.read_gurnall(gurnall)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'The Introduction'), (0, 'Part First'),
                                                         (1, 'Direction First: The Christian must be armed, made up'),
                                                         (2, 'First General Part'), (3, 'Division First: Made up')])
        self.assertEqual(nodes[3][2], '<h4>[A made-up heading broken over two lines.]</h4><p>Made-up text.</p>')
        # Foxe: CCEL's contents name each page's chapter; its h2s are sections.
        foxe = self.root / 'foxe-martyrs'
        foxe.mkdir()
        (foxe / 'index.html').write_text('<a href="fox101.htm">Chapter I</a> -- Made-up Martyrs\nUnder Nero')
        (foxe / 'fox101.htm').write_text('<H1>FOX\'S BOOK</H1><H1>CHAPTER I</H1><H2>Made-up Martyrs</H2><P>Made up.<H2>I. St. Stephen</H2><P>Acts 7, made up.')
        self.assertEqual([(d, t) for d, t, _ in htmlbooks.read_foxe(foxe)], [(0, 'Chapter I: Made-up Martyrs Under Nero'), (1, 'I. St. Stephen')])
        # Miller: a page a chapter, its short bold lines headings, the site's links left out.
        miller = self.root / 'miller-church-history'
        miller.mkdir()
        (miller / 'index.html').write_text('<a href="MILLER00.html">Introduction</a><a href="MILLER01.html">The Made-up Foundation</a>')
        (miller / 'MILLER00.html').write_text('<div class="navbar"><a href="../index.html">STEM Publishing</a></div><h2>Short Papers</h2><p>Made up.</p>')
        (miller / 'MILLER01.html').write_text('<h2>Chapter 1</h2><p><b>Before His Conversion.</b></p><p>Made up (Gal. 1:16).</p>')
        nodes = htmlbooks.read_miller(miller)
        self.assertEqual([(t, m) for _, t, m in nodes], [('Introduction', '<p>Made up.</p>'),
                                                         ('Chapter 1: The Made-up Foundation', '<h4>Before His Conversion</h4><p>Made up (Gal. 1:16).</p>')])

    def test_the_summas_titles(self):
        heading = lambda h: [{'t': 'h', 's': [h]}]
        self.assertEqual(books.coded_title('Fp Q22 A2', heading('Whether everything is subject to providence?')),
                         'Article 2. Whether everything is subject to providence?')
        self.assertEqual(books.coded_title('Fp Q22', heading('THE PROVIDENCE OF GOD (FOUR ARTICLES)')),
                         'Question 22. The Providence of God (Four Articles)')
        self.assertEqual(books.coded_title('FP', heading('FIRST PART (FP: QQ 1-119)')), 'First Part')
        self.assertEqual(books.coded_title('Fp Q1', []), 'Fp Q1')


class NotedBooksTests(unittest.TestCase):
    """The books added 2026-10-07 (decision 63): their footnotes kept, and the readers of STEM's
    pages, On the Wing's EPUBs, Gutenberg's and Faded Page's HTML, Machen's pages and Philo. All
    the text here is made up."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_footnotes_kept_after_their_paragraph(self):
        markup = ('<p>On faith,<note n="1">See <scripRef passage="Rom 10:17">Rom 10:17</scripRef> and <i>a made-up book</i>.</note> '
                  'made <i>up</i> words.</p><p><note n="2">A note alone.</note></p><table><tr><td>One</td><td>Two</td></tr></table>')
        blocks, refs = books.blocks_of(markup, COUNTS, notes=True)
        self.assertEqual(blocks, [
            {'t': 'p', 's': ['On faith,[1] made ', {'i': 'up'}, ' words.']},
            {'t': 'n', 's': ['[1] See ', {'r': 'Rom 10:17', 'b': 'Romans', 's': 10017, 'f': 10017}, ' and ', {'i': 'a made-up book'}, '.']},
            {'t': 'n', 's': ['[2] A note alone.']},  # a paragraph that's only a note: the note follows the one before
            {'t': 'p', 's': ['One | Two']}])
        # The note's reference is counted once, on the paragraph citing it, as a note's.
        self.assertEqual(refs, [('Romans', 10017, 10017, 0, 1)])
        # The older books stay as they were: no notes, no table rows, the trimmed spaces.
        self.assertEqual(books.blocks_of(markup, COUNTS)[0][0]['s'], ['On faith,', ' made ', {'i': 'up'}, ' words.'])

    def test_titles(self):
        from server import htmlbooks
        for raw, title in [('CHAPTER IV NEW STEPS AND STAGES', 'Chapter IV. New Steps and Stages'),
                           ('APPENDIX A MADE-UP TEXTS', 'Appendix A. Made-Up Texts'), ('1 THE LAW OF MADE-UP THINGS', '1. The Law of Made-Up Things'),
                           ('ON PROVIDENCE (Fragment I)', 'On Providence (Fragment I)'), ('Chapter 1 . — Made up : is it?', 'Chapter 1. Made up: is it?'),
                           ('The Seven Made-up Tablets.--Translation.', 'The Seven Made-up Tablets.—Translation'), ('A Made-up Heading', 'A Made-up Heading'),
                           # Numerals in a range stay capitals, "and" between two is lower case, a book's number takes no stop.
                           ('CHAP. III.-V.', 'Chap. III.-V'), ('CHAP. I. AND II.', 'Chap. I. and II'), ('2 SAMUEL XXIII. 1-7.', '2 Samuel XXIII. 1-7'),
                           ('CHAPTERS LII. 13-LIII. 12.', 'Chapters LII. 13-LIII. 12'), ('SERMON LI. AND I WILL WALK', 'Sermon LI. And I Will Walk')]:
            self.assertEqual(htmlbooks.nice_title(raw), title)
        self.assertEqual(htmlbooks.join_titles('I', 'Self-Made'), 'I. Self-Made')
        self.assertEqual(htmlbooks.join_titles('Chapter II', 'From Made Up'), 'Chapter II. From Made Up')
        self.assertEqual(htmlbooks.superscripts('<sup>d</sup>Giš and Uruk<sup>ki</sup>, <sup>†</sup>'), 'ᵈGiš and Urukᵏⁱ, †')
        # Greek typed in a Greek font over Latin letters (On the Wing's), in Greek letters.
        self.assertEqual(htmlbooks.in_greek('<span class="k">anqros, ta&lt;v fa&gt;seiv</span> <span class="o">anqros</span>', {'k'}),
                         '<span class="k">ανθρος, τὰς φάσεις</span> <span class="o">anqros</span>')

    def test_stem_pages(self):
        from server import htmlbooks
        folder = self.root / 'made-stem'
        folder.mkdir()
        nav = '<div class="navbar"><a href="../index.html">STEM Publishing</a> : A Made-up Book</div>'
        (folder / 'Contents.html').write_text(
            f'<html><body>{nav}<h2>A Made-up Book</h2><p>A. Writer.</p><p><i>All Rights Reserved</i></p><p><b>Contents</b><br/>'
            '<a href="Ch0.html">Made-up Remarks</a><br/><i>Part 1.</i> Made-up Methods<br/>1. <a href="Ch1.html">Daily Reading</a><br/>'
            '(1) a line of the chapter\'s, not a part<br/><a href="Ch2.html">Lecture 2</a>.<br/>The Made-up Subject — and more</p>'
            '<p><b>Foreword</b></p><p>A made-up foreword.</p></body></html>')
        (folder / 'Ch0.html').write_text(f'<html><body>{nav}<h2>Made-up Remarks</h2><p>A. Writer.</p><p>Remarks, made up.</p></body></html>')
        (folder / 'Ch1.html').write_text(
            f'<html><body>{nav}<h2>Part 1</h2><h3>Made-up Methods</h3><p>A Writer</p><p>We read, made up (John 3:16).*</p>'
            '<p>{*A made-up note.}</p><p><b>A Made-up Question?</b></p><p>First, a made-up line long enough to be prose and not a verse '
            'of a hymn, going on and on and on, and further still.<br/> Secondly, another made-up line long enough to be prose and not '
            'verse, again going on and on.</p>'
            '<p>A hymn, made up,<br/>in two lines<br/>and three.</p></body></html>')
        (folder / 'Ch2.html').write_text(f'<html><body>{nav}<h2>Lecture 2.</h2><p>More, made up.</p></body></html>')
        nodes = htmlbooks.read_stem_pages([folder / n for n in ('Contents.html', 'Ch0.html', 'Ch1.html', 'Ch2.html')])
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Foreword'), (0, 'Made-up Remarks'), (0, 'Part 1. Made-up Methods'),
                                                         (1, '1. Daily Reading'), (1, 'Lecture 2. The Made-up Subject')])
        self.assertEqual(nodes[1][2], '<p>Remarks, made up.</p>')  # the author's name left out
        chapter = nodes[3][2]
        self.assertTrue(chapter.startswith('<p>We read, made up (John 3:16).<note>A made-up note.</note></p><h4>A Made-up Question?</h4>'))
        self.assertIn('<p>First, a made-up line', chapter)
        self.assertIn('</p><p>Secondly,', chapter)  # long lines are paragraphs
        self.assertIn('<p>A hymn, made up,<br/>in two lines<br/>and three.</p>', chapter)  # short ones a hymn's
        blocks, _ = books.blocks_of(chapter, COUNTS, written=True, notes=True)
        self.assertEqual([b['t'] for b in blocks[:3]], ['p', 'n', 'h'])

    def epub(self, name, pages, ncx=''):
        path = self.root / name
        with zipfile.ZipFile(path, 'w') as z:
            z.writestr('META-INF/container.xml', '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>')
            z.writestr('content.opf', '<package><manifest><item href="titlepage.xhtml" id="t"/>'
                       + ''.join(f'<item href="p{i}.html" id="i{i}"/>' for i in range(len(pages)))
                       + '</manifest><spine><itemref idref="t"/>' + ''.join(f'<itemref idref="i{i}"/>' for i in range(len(pages)))
                       + '</spine></package>')
            z.writestr('titlepage.xhtml', '<html><body><p>The cover</p></body></html>')
            for i, body in enumerate(pages):
                z.writestr(f'p{i}.html', f'<html><head><title>x</title></head><body class="calibre">{body}</body></html>')
        return path

    def test_on_the_wing_epubs(self):
        from server import htmlbooks
        path = self.epub('made-up.epub', [
            '<p class="t">The Made-up Jewel</p><p class="t">by A. Writer</p><p class="g">Modernized by A. Modernizer, made up.</p>'
            '<p class="c">Contents</p><p class="c"><a href="p1.html#id_Toc1">Publishers’ Foreword</a></p>'
            '<p class="c"><a href="p2.html#id_Toc2">Sermon 1</a></p>',
            '<h1 id="id_Toc1">Publishers’ Foreword</h1><p class="b">A modern foreword, made up.</p>',
            '<p class="b">Made-up Tabernacle Pulpit.</p><p class="h">No. 1. A Sermon</p><h1 id="id_Toc2">Sermon 1: Made Up.</h1>'
            '<p class="b">Made-up words,<sup class="x"><a id="back_note_1" href="p3.html#note_1">1</a></sup> and more, a body paragraph '
            'as long as a sermon\'s are, made up and going on for a while longer than a line of verse.</p>'
            '<p class="v">A line of a hymn,</p><p class="v">and its second line.</p><p class="b">12</p><h2>A Made-up Heading</h2>'
            '<p class="b">After the heading, another body paragraph as long as a sermon\'s, made up and going on and on.</p>',
            '<h1>Notes</h1><dl class="notes"><dt id="note_1">[<a href="p2.html#back_note_1">←1</a>]</dt>'
            '<dd><p><sup class="noteref"></sup> A made-up note.</p></dd></dl>'])
        with mock.patch.object(htmlbooks, 'OTW_DROPPED', re.compile(r'^(?:\d{1,4}|made-up tabernacle pulpit\.?|contents)$', re.I)):
            nodes = htmlbooks.read_onthewing(path)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Title page'), (0, 'Sermon 1: Made Up')])  # the foreword left out
        self.assertIn('Modernized by A. Modernizer', nodes[0][2])  # the modernizer's notice kept
        self.assertNotIn('Contents', nodes[0][2])
        sermon = nodes[1][2]
        self.assertTrue(sermon.startswith('<p>No. 1. A Sermon</p>'))  # the lines above the heading on its page
        self.assertIn('Made-up words,<note>', sermon)
        self.assertIn('A made-up note.</note> and more,', sermon)
        self.assertIn('<p>A line of a hymn,<br/>and its second line.</p>', sermon)
        self.assertNotIn('12', sermon)  # a page number
        self.assertNotIn('Tabernacle Pulpit', sermon)  # a running head
        self.assertIn('<h4>A Made-up Heading</h4>', sermon)

    def test_gutenberg_and_faded_page_html(self):
        from server import htmlbooks
        page = ('<html><body><header class="pg-boilerplate" id="pg-header"><p>Credits: made up</p>'
                '<span>*** START OF THE PROJECT GUTENBERG EBOOK MADE UP ***</span></header>'
                '<h1>A MADE-UP BOOK</h1><h2>CONTENTS</h2><p><a href="#I">PREFACE</a></p>'
                '<h2>PREFACE</h2><p>A made-up preface.<span class="pagenum"><a id="Page_2">[Pg 2]</a></span></p>'
                '<h2>I</h2><h2>MADE-UP INQUIRY</h2><p>Made up,<a href="#ft_1" class="pginternal">[1]</a> and so on.</p>'
                '<div class="poem"><div class="stanza"><p class="line"><span class="linenum">1</span><span class="poetryline">'
                '<sup>d</sup>Made up</span></p><p class="line"><span class="linenum">2</span><span class="poetryline">a second line'
                '</span></p></div></div><h3>A Made-up Subheading</h3><p>More.</p>'
                '<h2>FOOTNOTES</h2><p class="tbox"><a id="ft_1"></a>1: A made-up footnote.</p>'
                '<footer class="pg-boilerplate" id="pg-footer"><h2>THE FULL PROJECT GUTENBERG LICENSE</h2><p>Licence.</p></footer>'
                '</body></html>')
        path = self.root / 'pg1.html'
        path.write_text(page)
        nodes = htmlbooks.read_html_book(path, {'start': r'^preface$', 'stop': r'^footnotes$', 'levels': {2: 0}, 'notes': r'ft_\d+'})
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Preface'), (0, 'I. Made-Up Inquiry')])
        self.assertEqual(nodes[0][2], '<p>A made-up preface.</p>')  # the page number left out
        chapter = nodes[1][2]
        self.assertIn('Made up,<note>A made-up footnote.</note> and so on.', chapter)
        self.assertIn('<p>1 ᵈMade up<br/>2 a second line</p>', chapter)  # a stanza, its lines numbered
        self.assertIn('<h4>A Made-up Subheading</h4>', chapter)
        self.assertNotIn('LICENSE', ''.join(m for _, _, m in nodes))
        # Faded Page's: chapters under the books, by a function of the title.
        path.write_text('<html><body><p>A Distributed Proofreaders Canada eBook, made up.</p><h2>PREFACE</h2><p>Made up.</p>'
                        '<h2>BOOK I MADE-UP THINGS</h2><h2>1 THE FIRST MADE-UP THING</h2><p>One.<a id="fr_1" href="#fn_1">[1]</a></p>'
                        '<h2>Footnotes</h2><div class="fnblock"><div class="fndef"><a class="fn" id="fn_1" href="#fr_1">[1]</a>A note.</div></div>'
                        '<h3>BY THE SAME AUTHOR</h3><p>Others.</p></body></html>')
        nodes = htmlbooks.read_html_book(path, {'start': r'^preface$', 'stop': r'^footnotes$', 'notes': r'fn_\d+',
                                                'depth': lambda title: 1 if re.match(r'\d+\.', title) else 0})
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Preface'), (0, 'Book I. Made-Up Things'), (1, '1. The First Made-Up Thing')])
        self.assertEqual(nodes[2][2], '<p>One.<note>A note.</note></p>')

    def test_machen_pages(self):
        from server import htmlbooks
        path = self.root / 'chr_and_lib_1.html'
        path.write_text('<html><body><blockquote><font size="5"><b>A Made-up Book</b></font><br>by A. Writer (1923)'
                        '<p><font size="6"><i>Chapter 1:</i></font><font size="6"><i> Made Up</i></font></p>'
                        '<p><font size="3">A paragraph, made up,</font><font face="Times">1</font><font size="3"> going on to the foot of the</font></p>'
                        '<p><font size="1">1. A made-up note at the foot of the page.</font></p>'
                        '<center><p><font>\n<hr>\n<br>\n</font><font color="gray">CHRISTIANITY &amp; LIBERALISM, page 2</font></p></center>'
                        '<p><font size="3">page, where it ends.</font></p>'
                        '<p><font size="1">2. A note with no mark before it, kept where it is.</font></p>'
                        '<center><p><a href="home.html">Index</a> | <a href="chr_and_lib_2.html">Next</a></p></center></blockquote></body></html>',
                        encoding='latin-1')
        nodes = htmlbooks.read_machen([path])
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Chapter 1: Made Up')])
        # The paragraph broken by the printed page joined again, its note where its mark is; a note
        # with no mark before it stays where it is.
        self.assertIn('<p>A paragraph, made up,<note>A made-up note at the foot of the page.</note> going on to the foot of the page, where it ends.</p>',
                      nodes[0][2])
        self.assertIn('A note with no mark before it', nodes[0][2])
        self.assertNotIn('page 2', nodes[0][2])

    def test_philo(self):
        thml = ('<ThML><ThML.head><DC.Title>Made-up Works</DC.Title></ThML.head><ThML.body>'
                '<div1 title="Subjects" id="iii"><h2>Subjects</h2>'
                '<div2 title="Creation" id="iii.i"><h2>ON THE MADE-UP CREATION<note n="1">Yonge\'s title, A Made-up Treatise.</note></h2>'
                '<h2>Creation.I</h2><p>I. (1) Made-up words.<note n="2">A translator\'s made-up note.</note></p></div2>'
                '<div2 title="Dreams2" id="iii.ii"><h2>BOOK 2</h2><p>More.</p></div2></div1>'
                '<div1 title="Indexes" id="iv"><p>Index.</p></div1></ThML.body></ThML>')
        path = self.root / 'philo-works.xml.gz'
        path.write_bytes(gzip.compress(thml.encode()))
        nodes = books.shape(books.read_module([path]))
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Treatises'), (1, 'On the Made-Up Creation'), (1, 'On the Made-Up Creation, Book 2')])
        self.assertNotIn('Yonge', nodes[1][2])  # the modern reprint's note left out
        self.assertNotIn('Creation.I', nodes[1][2])  # and its chapter codes
        self.assertIn('A translator\'s made-up note.', nodes[1][2])

    def test_the_new_books_listed(self):
        ids = [b[0] for b in books.BOOKS]
        self.assertEqual(len(ids), len(set(ids)))
        new = [b for b in books.BOOKS if b[0] in books.NOTED and b[0] not in books.LOCAL_IDS]  # local-books.json's vary
        self.assertEqual(len(new), 193)
        self.assertTrue(all(b[5] in books.GROUPS for b in books.BOOKS))
        self.assertEqual({b[0] for b in books.BOOKS if b[5] == books.BACKGROUND},
                         {'philo', 'code-of-hammurabi', 'babylonian-legends-of-the-creation', 'old-babylonian-gilgamesh',
                          'hurlbut-bible-atlas', 'bullinger-figures-of-speech', 'girdlestone-synonyms'})
        lewis = next(b for b in books.BOOKS if b[0] == 'mere-christianity')
        self.assertIn('Public domain in Canada (Lewis died in 1963)', lewis[6])
        self.assertTrue(all('William Gross' in b[6] for b in books.BOOKS if str(b[1]).startswith('OnTheWing/')))
        self.assertNotIn('strong', ' '.join(ids))  # Strong's volumes are pictures of pages at CCEL (README)
        # Each page of a STEM book is downloaded; Faded Page's book only through `fetch`.
        self.assertIn('STEM/grant-the-crowned-christ/FWG_Crowned_Christ14.html', books.DOWNLOADS)
        self.assertNotIn('FadedPage/20150620.html', books.DOWNLOADS)
        self.assertEqual(books.sources(self.root, lewis), [self.root / 'FadedPage/20150620.html'])
        # Robertson's Harmony is a Gutenberg page too, read by server.harmony rather than as a plain HTML book.
        self.assertTrue(all(Path(b[1]).stem in books.HTML_BOOKS for b in books.BOOKS
                            if str(b[1]).startswith(('Gutenberg/', 'FadedPage/')) and b[0] != 'robertson-harmony'))

    def test_fetch_is_polite_and_checks_faded_page(self):
        calls = []

        def get(url):
            calls.append(url)
            return b'made up'

        class Opener:
            addheaders = []

            def open(self, request, timeout=0):
                return io.BytesIO(b'<html>The page about the book, made up.</html>')

        (self.root / 'kept.html').write_text('already here')
        with mock.patch.object(books, 'DOWNLOADS', {'kept.html': 'https://example.test/kept', 'new/one.html': 'https://example.test/one',
                                                     'new/two.xml.gz': 'https://example.test/two.xml'}), \
                mock.patch.object(books, 'FADED_PAGE_FILES', {'FadedPage/1.html': ('https://example.test/page', 'https://example.test/link')}), \
                mock.patch('server.opendata.get', get), mock.patch('urllib.request.build_opener', lambda *a: Opener()), \
                mock.patch.object(books.time, 'sleep') as sleep:
            failed = books.fetch(self.root, log=lambda line: None)
        self.assertEqual(calls, ['https://example.test/one', 'https://example.test/two.xml'])  # what's there is kept
        self.assertEqual(sleep.call_count, 3)  # a pause after each request
        self.assertEqual(gzip.decompress((self.root / 'new/two.xml.gz').read_bytes()), b'made up')
        self.assertEqual(failed, ['FadedPage/1.html'])  # its page about the book isn't saved as the book
        self.assertFalse((self.root / 'FadedPage/1.html').exists())

    def test_building_a_noted_book(self):
        page = ('<html><body><header id="pg-header"><span>*** START OF THE PROJECT GUTENBERG EBOOK X ***</span></header>'
                '<h2>MADE-UP CHAPTER</h2><p>On Rom. 8:28, made up.<a href="#fn1">1</a></p><div><a id="fn1"></a></div>'
                '<p>1. See John 3:16.</p><footer id="pg-footer"></footer></body></html>')
        folder, home = self.root / 'open', self.root / 'home'
        (folder / 'Gutenberg').mkdir(parents=True)
        (folder / 'Gutenberg' / 'pg1.html').write_text(page)
        entry = ('made-up-noted', 'Gutenberg/pg1.html', 'A Made-up Book', 'An Author', '1900', books.BACKGROUND, 'PD')
        with mock.patch.object(books, 'BOOKS', [entry]), mock.patch.object(books, 'NOTED', {'made-up-noted'}), \
                mock.patch.object(books, 'WRITTEN_REFS', {'made-up-noted'}), \
                mock.patch.dict(books.HTML_BOOKS, {'pg1': {'start': r'^made-up chapter$', 'levels': {2: 0}, 'notes': r'fn\d+'}}), \
                mock.patch.object(books, 'counts_for', return_value=COUNTS), redirect_stdout(io.StringIO()):
            books.build(home, folder)
        db = sqlite3.connect(books.database(home))
        body = json.loads(zlib.decompress(db.execute("SELECT body FROM sections WHERE title='Made-Up Chapter'").fetchone()[0]))
        self.assertEqual([b['t'] for b in body], ['p', 'n'])
        self.assertEqual(books.plain(body), 'On Rom. 8:28, made up.[1]\n[1] See John 3:16.')
        refs = db.execute('SELECT book, start, para, note FROM section_refs ORDER BY start').fetchall()
        db.close()
        self.assertEqual(refs, [('John', 3016, 0, 1), ('Romans', 8028, 0, 0)])


if __name__ == '__main__':
    unittest.main()


class LibraryTopicsBooksTests(unittest.TestCase):
    """The books added with the library's subjects (docs/lanes/library-topics.md): a journal in
    parts, William MacDonald's pages at plymouthbrethren.org, a book whose parts are Bible books.
    Every text here is made up."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def page(self, name, body):
        path = self.root / name
        path.write_text(f'<html><body><section id="pg-header">made-up header</section></header>{body}'
                        '<section id="pg-footer">made-up licence</section></body></html>', encoding='utf-8')
        return path

    def test_a_journal_is_cut_where_its_entries_are_dated(self):
        from server import htmlbooks
        entry = 'We prayed and the Lord sent what was needed, as before. ' * 40  # 400 words, made up
        one = self.page('one.html', '<p>Made by made-up hands.</p><h1>A MADE-UP NARRATIVE</h1><h3>PREFACE</h3><p>A made-up preface of a made-up narrative, written for these tests alone.</p>'
                        '<h1>NARRATIVE,</h1>' + ''.join(f'<p>{m} 3. In 1832 {entry}</p>' for m in ('Jan.', 'Feb.', 'March') * 4)
                        + '<h3>GEORGE MÜLLER</h3><h3>REVIEW OF THE YEAR 1838.</h3><p>A made-up review of the year 1838, as long as a short paragraph needs.</p>')
        nodes = htmlbooks.read_journal([one], ['Part 1'])
        titles = [t for _, t, _ in nodes]
        self.assertEqual(titles[0], 'Part 1')
        self.assertIn('Preface', titles)
        self.assertIn('Review of the Year 1838', titles)
        dated = [t for t in titles if t.startswith('1832')]
        self.assertGreaterEqual(len(dated), 2)  # 4,800 words cut at a dated entry past 2,500
        self.assertTrue(dated[0].startswith('1832, from Jan'))
        self.assertNotIn('George Müller', titles)  # a signature isn't a section
        self.assertNotIn('Made by made-up hands', ' '.join(m for _, _, m in nodes))  # the e-text's makers, before the title

    def test_macdonald_pages_by_mode(self):
        from server import htmlbooks
        body = ('<title>Made Up | Plymouth Brethren</title><div class="field--name-body"><h1>Foreword</h1><p class="bodytext">A made-up '
                'foreword.</p><h1>The First Made-Up Chapter</h1><p class="quote">“A made-up quotation” (John 3:16).</p>'
                '<p class="bodytext">Made-up text.</p><p>This work is licensed under a Creative Commons licence</p>'
                '<h2>Book navigation</h2><p>Next page</p></div>')
        (self.root / 'article-1.html').write_text(body, encoding='utf-8')
        book = htmlbooks.read_pb_pages([self.root / 'article-1.html'], 'book')
        self.assertEqual([t for _, t, _ in book], ['Foreword', 'The First Made-Up Chapter'])
        self.assertIn('<i>', book[1][2])
        self.assertNotIn('Creative Commons', ''.join(m for _, _, m in book))
        self.assertNotIn('Next page', ''.join(m for _, _, m in book))
        articles = htmlbooks.read_pb_pages([self.root / 'article-1.html'], 'articles')
        self.assertEqual([(d, t) for d, t, _ in articles], [(0, 'Made Up')])
        self.assertIn('<h4>Foreword</h4>', articles[0][2])

    def test_a_pdf_with_numbered_chapters_and_endnotes(self):
        """A PDF's chapters numbered on a line of their own, a paragraph carried over a page, endnotes
        put where they're cited (one whose mark the e-book lost going with the next) and a range
        whose dash was lost (Generous Justice's shape); pdftotext's output made up."""
        from server import htmlbooks
        text = '\n'.join([
            'Contents', 'Introduction', 'ONE - A MADE-UP CHAPTER', '',
            '\fINTRODUCTION', '', 'WHY MADE UP?',
            'A made-up opening line that runs on and on, right out to the margin of its page, and',
            '', '\fover the page break.1', '', 'Micah 6:82', '', 'A Made-Up Heading', '',
            '\fONE', '', 'A MADE-UP CHAPTER', 'A made-up line citing Matthew 6:1924 and a', 'short end.4', '',
            '\fNOTES', 'INTRODUCTION - Why Made Up?', '1 A made-up note', 'running on.', '2 Another.',
            'ONE - A Made-Up Chapter', '3 Its mark lost.', '4 The last.', '',
            'ACKNOWLEDGMENTS', 'Made-up thanks.', 'ABOUT THE AUTHOR', 'A made-up blurb.'])
        spec = {'start': r'INTRODUCTION', 'number': r'INTRODUCTION|ONE|CHAPTER \d+', 'notes': r'NOTES',
                'headings': r'ACKNOWLEDGMENTS', 'stop': r'ABOUT THE AUTHOR', 'pages': True, 'caps': books.title_case}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=text)):
            nodes = htmlbooks.read_pdf_book(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Introduction: Why Made Up?'), (0, 'Chapter 1. A Made-up Chapter'), (0, 'Acknowledgments')])
        self.assertEqual(re.findall(r'<p>(.*?)</p>', nodes[0][2]), [
            'A made-up opening line that runs on and on, right out to the margin of its page, and over the page break.'
            '<note>A made-up note running on.</note>', 'Micah 6:8<note>Another.</note>', 'A Made-Up Heading'])
        self.assertEqual(nodes[1][2], '<p>A made-up line citing Matthew 6:19–24 and a short end.'
                                      '<note>Its mark lost.</note><note>The last.</note></p>')
        self.assertNotIn('blurb', nodes[2][2])

    def test_a_pdf_whose_notes_are_numbered_again_in_each_chapter(self):
        """An e-book whose endnotes start again at 1 in each chapter under a label naming it (Keller's
        Preaching's shape, pdftotext's output made up): each chapter's notes put at its own marks, a mark
        in a chapter's title taken off the title and given to the next mark, a note holding its own
        numbered list kept whole, and a part's page joined to its first chapter."""
        from server import htmlbooks
        text = '\n'.join([
            'CONTENTS', 'ONE', 'A Made-Up Chapter', '',
            '\fINTRODUCTION: A MADE-UP', 'START', '', 'Its opening line.1 Its close.2', '',
            '\fPART ONE', '', 'Made Up', '', 'ONE', '', 'A MADE-UP CHAPTER1', 'Its epigraph.', '', 'Its line.2', '',
            '\fNOTES', 'INTRODUCTION: A MADE-UP START', '1. First.', '2. Second, with a list:', '1. not a note', '',
            'CHAPTER 1: A MADE-UP CHAPTER', '1. Third.', '2. Fourth.', '', 'ABOUT THE IMPRINT', 'A made-up blurb.'])
        spec = {'start': r'INTRODUCTION: A MADE-UP', 'start_title': 'Introduction: A Made-Up Start', 'number': r'ONE',
                'notes': r'NOTES', 'notes_end': r'ABOUT THE IMPRINT', 'chapter_notes': r'INTRODUCTION: .+|CHAPTER \d+: .+',
                'stop': r'ABOUT THE IMPRINT', 'headings': r'PART ONE', 'drop': r'START|Made Up', 'caps': books.title_case}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=text)):
            nodes = htmlbooks.read_pdf_book(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Introduction: A Made-Up Start'), (0, 'Part One: Chapter 1. A Made-up Chapter')])
        self.assertEqual(nodes[0][2], '<p>Its opening line.<note>First.</note> Its close.'
                                      '<note>Second, with a list: 1. not a note</note></p>')
        self.assertEqual(nodes[1][2], '<p>Its epigraph.</p><p>Its line.<note>Third.</note><note>Fourth.</note></p>')
        self.assertNotIn('blurb', ''.join(m for _, _, m in nodes))

    def test_a_notes_label_naming_the_end_of_a_chapters_title(self):
        """The Prodigal Prophet's shape (pdftotext's output made up): the introduction's notes are
        labelled with the second half of its title only ("A Made-Up Prophet" for "Introduction: A
        Made-Up Prophet"), and still go to it."""
        from server import htmlbooks
        text = '\n'.join([
            'CONTENTS', '', '\fINTRODUCTION', '', 'Its opening line.1', '', '\fNOTES', 'INTRODUCTION:', 'A Made-Up Prophet',
            '1. Its only note.', '', 'ABOUT THE AUTHOR', 'A made-up blurb.'])
        spec = {'start': r'INTRODUCTION', 'start_title': 'Introduction: A Made-Up Prophet', 'notes': r'NOTES',
                'notes_end': r'ABOUT THE AUTHOR', 'chapter_notes': r'A Made-Up Prophet', 'stop': r'ABOUT THE AUTHOR'}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=text)):
            nodes = htmlbooks.read_pdf_book(Path('made-up.pdf'), spec)
        self.assertEqual(nodes[0][1], 'Introduction: A Made-Up Prophet')
        self.assertIn('<note>Its only note.</note>', nodes[0][2])

    def test_a_pdf_whose_opening_heading_runs_over_two_lines(self):
        """A web library's PDF (Expectation Corner's shape, pdftotext's output made up): the opening
        heading on two lines given its own title, the page's number at its foot left out with the
        paragraph carried over the page, and a poem's stanza mark ending a paragraph."""
        from server import htmlbooks
        text = '\n'.join([
            'A Made-Up Story; or,', 'Its Hero', '', 'A. B. Writer', '',
            '\fA Made-Up Story; or, Its', 'Hero: "Is It Made Up?"', '', '(Ps. 1:1)', '',
            'A made-up opening line that runs on and on, right out to the margin of its page, and', '', '2',
            '\fover the page break.', '', 'A Made-Up Chapter', '', 'A first stanza line', '>', 'A second stanza.', '', '3'])
        spec = {'start': r'Hero: "Is It Made Up\?"', 'start_title': 'Is It Made Up?', 'headings': r'A Made-Up Chapter',
                'pages': True, 'folio': r'\d{1,3}', 'breaks': r'>'}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=text)):
            nodes = htmlbooks.read_pdf_book(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Is It Made Up?'), (0, 'A Made-Up Chapter')])
        self.assertEqual(re.findall(r'<p>(.*?)</p>', nodes[0][2]), [
            '(Ps. 1:1)', 'A made-up opening line that runs on and on, right out to the margin of its page, and over the page break.'])
        self.assertEqual(re.findall(r'<p>(.*?)</p>', nodes[1][2]), ['A first stanza line', 'A second stanza.'])
        entry = next(b for b in books.BOOKS if b[0] == 'elliott-expectation-corner')
        self.assertEqual(books.sources(self.root, entry), [self.root / 'KEE/expectation-corner.pdf'])
        self.assertEqual(books.DOWNLOADS['KEE/expectation-corner.pdf'],
                         'https://kee-ministry-library.netlify.app/files/expectation-corner.pdf')
        self.assertIn('Public domain', entry[6])

    def test_a_pdf_with_parts_spaced_titles_and_subheads(self):
        """An e-book made a PDF (Everyone's a Theologian's shape, pdftotext's output made up): a part's
        title spaced into letters left out and the part joined to its first chapter, headings inside a
        chapter kept as headings (not run into the paragraph after), and the index left out."""
        from server import htmlbooks
        text = '\n'.join([
            'CONTENTS', 'PART ONE: MADE UP', 'Chapter 1', 'A Made-Up Chapter', '',
            '\fPart One', '', 'MA DE U P', '', 'Chapter 1', '', 'A MADE-UP CHAPTER', '',
            'A made-up opening (John 1:1).', '', 'A MADE-UP HEADING', 'Its made-up paragraph.', '',
            '\fChapter 2', '', 'A SECOND ONE', '', 'Short.', '', '\fAppendix', '', 'THE MADE-UP CREED', 'I believe.', '',
            'SUBJECT INDEX', 'made-up, 1'])
        spec = {'start': r'Part One', 'number': r'Chapter \d+', 'headings': r'Part [A-Z][a-z]+|Appendix', 'stop': r'SUBJECT INDEX',
                'drop': r'(?=.*\b[B-HJ-Z]\b)(?:[A-Z]{1,7} )+[A-Z]{1,7}', 'subheads': r"[A-Z][A-Z’'‘,:;.\-—?! ]+",
                'caps': books.title_case}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=text)):
            nodes = htmlbooks.read_pdf_book(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Part One: Chapter 1. A Made-up Chapter'), (0, 'Chapter 2. A Second One'), (0, 'Appendix')])
        self.assertEqual(nodes[0][2], '<p>A made-up opening (John 1:1).</p><h4>A Made-up Heading</h4><p>Its made-up paragraph.</p>')
        self.assertEqual(nodes[2][2], '<h4>The Made-up Creed</h4><p>I believe.</p>')
        self.assertNotIn('index', ''.join(m for _, _, m in nodes).lower())

    def test_a_pdf_with_notes_numbered_in_each_chapter(self):
        """An e-book made a PDF (Hidden Christmas's shape, pdftotext's output made up): the contents
        listing the start alone (nth), a chapter's drop capital joined to its word, a subhead run over
        two lines kept as one, a range broken after its dash joined, and the endnotes numbered from 1
        in each chapter under its heading, each put where its chapter cites it."""
        from server import htmlbooks
        text = '\n'.join([
            'CONTENTS', 'INTRODUCTION', 'CHAPTER 1—A MADE-UP ONE', 'ACKNOWLEDGMENTS', 'NOTES', '',
            '\fINTRODUCTION', '', 'M', '', 'ade-up opening words.1', '',
            '\fCHAPTER 1', '', 'A MADE-UP ONE', 'O', '', 'ne made-up line (Psalm 96:11–', '13).1 Another.2', '',
            'A MADE-UP HEADING RUN OVER', 'TWO LINES', 'Under it.', '',
            '\fACKNOWLEDGMENTS', '', 'Made-up thanks.', '',
            '\fNOTES', 'INTRODUCTION', '1. Introduction note.', 'CHAPTER 1—A MADE-UP ONE',
            '1. Chapter note one.', '2. Chapter note', 'two.'])
        spec = {'start': r'INTRODUCTION', 'start_nth': 2, 'start_title': 'Introduction', 'number': r'CHAPTER \d+',
                'headings': r'ACKNOWLEDGMENTS', 'notes': r'NOTES', 'chapter_notes': r'INTRODUCTION|CHAPTER \d+—.+',
                'subheads': r"[A-Z][A-Z’'‘,:;.\-—?! ]+", 'subhead_lines': True, 'dropcaps': True, 'caps': books.title_case}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=text)):
            nodes = htmlbooks.read_pdf_book(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Introduction'), (0, 'Chapter 1. A Made-up One'), (0, 'Acknowledgments')])
        self.assertEqual(nodes[0][2], '<p>Made-up opening words.<note>Introduction note.</note></p>')
        self.assertEqual(nodes[1][2], '<p>One made-up line (Psalm 96:11–13).<note>Chapter note one.</note> Another.'
                                      '<note>Chapter note two.</note></p><h4>A Made-up Heading Run Over Two Lines</h4><p>Under it.</p>')
        self.assertEqual(nodes[2][2], '<p>Made-up thanks.</p>')
    def test_a_typeset_booklet_with_pull_quotes_and_a_byline(self):
        """A booklet typeset for print (How to Reach the West Again's shape, pdftohtml's XML made up): its
        text starting after the byline under a title of its own, pull quotes and rules left out, a
        section's title in capitals put in title case, and a footnote whose number is in its own run."""
        from server import htmlbooks
        fonts = {'1': (16, 'ACaslonPro'), '2': (7, 'ACaslonPro'), '3': (11, 'ACaslonPro'), '4': (18, 'ACaslonPro'),
                 '5': (18, 'Gotham'), '6': (15, 'GothamBold'), '7': (8, 'ACaslonPro'), '8': (45, 'Gotham')}

        def page(*runs):
            return '<page number="1">' + ''.join(
                f'<text top="{t}" left="{l}" width="9" height="9" font="{f}">{x}</text>' for t, l, f, x in runs) + '</page>'
        xml = ''.join(f'<fontspec id="{i}" size="{s}" family="ABCDEF+{fam}" color="#000"/>' for i, (s, fam) in fonts.items()) + ''.join([
            page((100, 50, '8', 'A MADE-UP'), (160, 50, '5', 'BY A. WRITER'),
                 (200, 50, '1', 'A made-up opening line.'), (202, 230, '2', '1'),
                 (250, 50, '4', 'A pulled-out sentence.'), (280, 50, '7', '__________'),
                 (600, 50, '3', '1  A made-up note.')),
            page((90, 50, '6', 'A MADE-UP SECTION'), (140, 50, '1', 'Its only line.')),
        ])
        spec = {'typeset': True, 'top': 60, 'bottom': 715, 'start': r'BY A\. WRITER', 'start_title': 'Introduction',
                'stop': r'(?!x)x', 'heads': r'^Gotham', 'part': 21, 'title': 15, 'number': 999, 'epigraph': 0, 'notes': 12,
                'leading': 24, 'omit_sizes': {18}, 'omit': r'_{6,}', 'caps': books.title_case}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=xml)):
            nodes = htmlbooks.read_typeset_pdf(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Introduction'), (0, 'A Made-up Section')])
        self.assertEqual(nodes[0][2], '<p>A made-up opening line.<note>A made-up note.</note></p>')
        self.assertEqual(nodes[1][2], '<p>Its only line.</p>')

    def test_a_typeset_pdf_read_from_its_fonts(self):
        """A printer's PDF (Think's shape, pdftohtml's XML made up): running heads and slugs left out,
        a part with its epigraph, a chapter's epigraph on the page before its number and title, a
        subhead, a paragraph carried over a page, a word broken over a line joined (one the book
        hyphenates kept), a footnote where it's cited, and the index left out."""
        from server import htmlbooks
        fonts = {'1': (15, 'MiloSerifOT-Text'), '2': (10, 'MiloSerifOT-Text'), '3': (7, 'MiloSerifOT-Text'),
                 '4': (29, 'Gotham-Medium'), '5': (36, 'Gotham-Medium'), '6': (43, 'Gotham-Book'),
                 '7': (12, 'Gotham-Book'), '8': (16, 'Gotham-Medium'), '9': (9, 'Helvetica'), '10': (15, 'MiloSerifOT-TextIta')}

        def page(*runs):
            return '<page number="1">' + ''.join(
                f'<text top="{t}" left="{l}" width="9" height="9" font="{f}">{x}</text>' for t, l, f, x in runs) + '</page>'
        xml = ''.join(f'<fontspec id="{i}" size="{s}" family="ABCDEF+{fam}" color="#000"/>' for i, (s, fam) in fonts.items()) + ''.join([
            page((92, 264, '4', 'Contents'), (927, 56, '9', 'Made.indd 1')),
            page((124, 259, '4', 'Foreword'), (200, 117, '1', 'A made-up foreword.')),
            page((263, 167, '5', 'A Made-Up'), (314, 224, '5', 'Part')),
            page((368, 214, '7', 'A made-up epigraph line,'), (389, 200, '7', 'and its second line.')),
            page((153, 480, '6', '1'), (280, 227, '4', 'A Made-Up Chapter'),
                 (389, 117, '1', 'A made-up paragraph that is long enough and ex-'), (411, 117, '1', 'plains the well-'),
                 (432, 117, '1', 'known point.'), (431, 220, '2', '1'), (454, 117, '1', 'Its last line runs on and'),
                 (514, 117, '8', 'A Made-Up Subhead'), (540, 117, '1', 'Under the subhead, some more lines'),
                 (562, 117, '1', 'that run to the margin and on over the'),
                 (756, 117, '3', '1'), (756, 121, '2', 'A made-up note.'), (927, 56, '9', 'Made.indd 2')),
            page((91, 413, '1', 'A Made-Up Chapter 3'), (125, 117, '1', 'page, where it ends. The well-known point.'),
                 (147, 144, '1', 'A new paragraph, indented.'),
                 (368, 214, '7', 'The next chapter’s epigraph.')),
            page((153, 480, '6', '2'), (280, 227, '4', 'The Second'), (313, 227, '4', 'Chapter'),
                 (389, 117, '1', 'Its opening words.')),
            page((124, 220, '4', 'General Index'), (200, 117, '1', 'An index line.')),
        ])
        spec = {'typeset': True, 'top': 105, 'bottom': 900, 'start': r'Foreword', 'stop': r'General Index', 'heads': r'^Gotham',
                'part': 33, 'title': 24, 'number': 40, 'epigraph': 12, 'notes': 10, 'leading': 21}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=xml)):
            nodes = htmlbooks.read_typeset_pdf(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Foreword'), (0, 'A Made-Up Part'), (1, 'Chapter 1. A Made-Up Chapter'), (1, 'Chapter 2. The Second Chapter')])
        self.assertEqual(nodes[1][2], '<p>A made-up epigraph line,<br/>and its second line.</p>')
        self.assertEqual(re.findall(r'<(?:p|h4)>(.*?)</(?:p|h4)>', nodes[2][2]), [
            'A made-up paragraph that is long enough and explains the well-known point.<note>A made-up note.</note>'
            ' Its last line runs on and', 'A Made-Up Subhead',
            'Under the subhead, some more lines that run to the margin and on over the page, where it ends. The well-known point.',
            'A new paragraph, indented.'])
        self.assertIn('<h4>A Made-Up Subhead</h4>', nodes[2][2])
        self.assertEqual(nodes[3][2], '<p>The next chapter’s epigraph.</p><p>Its opening words.</p>')
        self.assertNotIn('indd', ''.join(m for _, _, m in nodes))
        self.assertNotIn('index line', ''.join(m for _, _, m in nodes))

    def test_a_typeset_pdf_with_letterspaced_titles_and_drop_capitals(self):
        """A print PDF (Spectacular Sins' shape, pdftohtml's XML made up): titles and an epigraph's
        reference set letter by letter closed up (`letterspaced`), the chapter's number in the body's
        face (`number_face`), a drop capital put on its word and "I" kept a word of its own beside a
        blank run of its size (`dropcap`), and small capitals sitting four points low kept on their line
        (`line_tolerance`). Without the keys the same XML reads as before."""
        from server import htmlbooks
        fonts = {'1': (15, 'Sabon'), '2': (27, 'PerpetuaTitlingMT-Light'), '3': (21, 'Sabon'), '4': (15, 'Perpetua-SC'),
                 '5': (51, 'Perpetua'), '6': (12, 'Sabon'), '7': (51, 'Sabon')}

        def page(*runs):
            return '<page number="1">' + ''.join(
                f'<text top="{t}" left="{l}" width="9" height="9" font="{f}">{x}</text>' for t, l, f, x in runs) + '</page>'
        xml = ''.join(f'<fontspec id="{i}" size="{s}" family="ABCDEF+{fam}" color="#000"/>' for i, (s, fam) in fonts.items()) + ''.join([
            page((125, 223, '2', 'I n t r o d u c t i o n'), (200, 117, '1', 'Its made-up words.')),
            page((122, 323, '3', '1'), (164, 129, '2', 'A   M a d e - u p   '), (197, 226, '2', 'C h a p t e r'),
                 (300, 246, '4', '1   M a d e   1 : 2'),
                 (408, 117, '5', 'J'), (415, 133, '1', 'ust made-up words open it, and the '),
                 (435, 540, '1', ' '), (436, 117, '1', 'L'), (439, 127, '6', 'ORD'), (437, 160, '1', ' made it.')),
            page((125, 166, '2', 'T h e   E n d'), (262, 130, '7', ' '), (268, 117, '5', 'I'), (275, 130, '1', 'have the last word.')),
        ])
        spec = {'typeset': True, 'top': 96, 'bottom': 890, 'start': r'Introduction', 'stop': r'(?!x)x', 'heads': r'^PerpetuaTitling',
                'part': 99, 'title': 20, 'number': 21, 'number_face': r'^Sabon$', 'epigraph': 0, 'notes': 11, 'leading': 20,
                'letterspaced': True, 'dropcap': 40, 'line_tolerance': 5}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=xml)):
            nodes = htmlbooks.read_typeset_pdf(Path('made-up.pdf'), spec)
            plain = htmlbooks.read_typeset_pdf(Path('made-up.pdf'), {**spec, 'start': r'I n t r o d u c t i o n', 'number_face': None,
                                                                     'letterspaced': False, 'dropcap': None, 'line_tolerance': 3})
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Introduction'), (0, 'Chapter 1. A Made-up Chapter'), (0, 'The End')])
        self.assertEqual(nodes[1][2], '<p>1 Made 1:2</p><p>Just made-up words open it, and the LORD made it.</p>')
        self.assertEqual(nodes[2][2], '<p>I have the last word.</p>')
        self.assertEqual(plain[1][1], 'A M a d e - u p C h a p t e r')
        self.assertIn('<p>J</p>', plain[1][2])
        self.assertEqual(htmlbooks.closed_up('equal  and  as  his  agent.'), 'equal  and  as  his  agent.')

    def test_a_typeset_pdf_with_small_capital_subheads_and_footnotes_numbered_with_a_stop(self):
        """A print PDF (The Pleasures of God's shape, pdftohtml's XML and pdftotext's boxes made up): a
        label above the title its chapter's number and a running head left out, both set letter by letter
        and read from where the letters stand (`spaced_words`, `label`, `omit`); a title put right
        (`retitle`); an epigraph by its size with its reference under it (`epigraph_size`); a subhead in
        small capitals in the case it was typed; a space the PDF left out between two runs (`run_gaps`);
        footnotes "1. …" numbered again in each section (`note_numbers`); verse kept line by line
        (`verse_blocks`); a numbered item's set-in lines kept with it (`hanging`); an advertisement's face
        left out (`omit_faces`); a capitalized word broken over a line closed up when the book writes it
        so, and a paragraph's markup corrected (`subs`)."""
        from server import htmlbooks
        fonts = {'1': (17, 'Garamond'), '2': (17, 'Garamond-Italic'), '3': (18, 'Garamond-Italic'), '4': (12, 'Garamond'),
                 '5': (12, 'Garamond-Italic'), '6': (11, 'Garamond'), '7': (45, 'Titling'), '8': (11, 'Titling'), '9': (9, 'Titling'),
                 '10': (15, 'Caps'), '11': (11, 'Caps'), '12': (14, 'Gothic')}

        def page(*runs):
            return '<page number="1">' + ''.join(
                f'<text top="{t}" left="{l}" width="{w}" height="9" font="{f}">{x}</text>' for t, l, w, f, x in runs) + '</page>'

        def letters(top, font, *placed):
            return [(top, left, width, font, letter) for left, width, letter in placed]
        head = letters(110, '9', (300, 8, 'M'), (312, 8, 'A'), (324, 8, 'D'), (336, 8, 'E'))
        label = letters(177, '8', (342, 8, 'C'), (359, 7, 'H'), (376, 8, 'A'), (393, 5, 'P'), (407, 7, 'T'), (423, 4, 'E'), (436, 7, 'R'), (464, 3, '1'))
        xml = ''.join(f'<fontspec id="{i}" size="{s}" family="ABCDEF+{fam}" color="#000"/>' for i, (s, fam) in fonts.items()) + ''.join([
            page((276, 250, 200, '7', 'Preface'), (400, 177, 200, '1', 'Its made-up words.')),
            page(*head, *label, (276, 250, 300, '7', 'the made-up'), (318, 300, 180, '7', 'Chapter'),
                 (441, 290, 220, '3', 'Made-up words stand here,'), (468, 330, 90, '3', 'and here.'),
                 (496, 324, 44, '6', 'M A D E'), (496, 400, 24, '6', '1 : 2'),
                 (602, 315, 8, '10', 'B'), (604, 325, 60, '11', 'E H O L D I N G'), (602, 395, 8, '10', 'A'), (604, 405, 17, '11', 'S A'),
                 (602, 430, 12, '10', 'W'), (604, 444, 14, '11', 'A Y'),
                 (650, 177, 55, '1', 'He read'), (650, 236, 120, '2', 'The Made-up Book'), (650, 360, 80, '1', 'by a writer.'), (649, 440, 6, '4', '1'),
                 (672, 177, 456, '1', 'A second line that fills the measure.'),
                 (720, 268, 150, '1', 'The soul is measured,'), (742, 293, 120, '1', 'Some low and high.'),
                 (790, 204, 429, '1', 'An indented paragraph follows the verse to the edge'), (812, 177, 70, '1', 'and ends.'),
                 (860, 177, 456, '1', '1. A numbered item whose words run to the right edge'), (882, 204, 160, '1', 'and are set in below it.'),
                 (904, 177, 110, '1', '2. Another item.'),
                 (940, 189, 100, '4', '1. A made-up note,'), (940, 293, 40, '5', 'A Title,'), (940, 337, 40, '4', 'page 3.'),
                 (952, 204, 60, '4', 'It goes on.')),
            page((500, 220, 300, '12', 'Buy more made-up books.')),
            page((276, 250, 200, '7', 'The End'), (400, 177, 456, '1', 'So Abraham went, and then Abra-'),
                 (422, 177, 456, '1', 'ham came back to a Spirit-'), (444, 177, 300, '1', 'filled place, and it was filled again.'), (443, 477, 6, '4', '1'),
                 (900, 189, 90, '4', '1. Another note.')),
        ])
        tall, small = 14, 10.5
        boxes = [[], [(110, 300, 308, 9, 'M'), (110, 312, 320, 9, 'A'), (110, 324, 332, 9, 'D'), (110, 336, 344, 9, 'E'),
                      *[(177, left, left + width, 12, letter) for _, left, width, _, letter in label],
                      (496, 324, 332, 8, 'M'), (496, 336, 344, 8, 'A'), (496, 348, 356, 8, 'D'), (496, 360, 368, 8, 'E'),
                      (496, 400, 406, 8, '1'), (496, 410, 414, 8, ':'), (496, 418, 424, 8, '2'),
                      (602, 315, 323, tall, 'B'), (604, 325, 385, small, 'EHOLDING'), (602, 395, 403, tall, 'A'), (604, 405, 410, small, 'S'),
                      (604, 417, 422, small, 'A'), (602, 430, 442, tall, 'W'), (604, 444, 458, small, 'AY')], [], []]
        spec = {'typeset': True, 'top': 95, 'bottom': 960, 'start': r'Preface', 'stop': r'(?!x)x', 'heads': r'^(Titling|Caps)',
                'part': 999, 'number': 999, 'title': 16, 'label': 11, 'epigraph': 0, 'epigraph_size': 18, 'notes': 12,
                'note_numbers': 'dotted', 'leading': 22, 'line_tolerance': 5, 'spaced_words': True, 'run_gaps': 2, 'verse_blocks': True,
                'hanging': True, 'omit': r'MADE', 'omit_faces': r'^Gothic', 'retitle': {'the made-up Chapter': 'The Made-up Chapter'},
                'subs': [[r'<p>So Abraham', '<p>Then Abraham']]}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=xml)), mock.patch.object(htmlbooks, 'word_boxes', return_value=boxes):
            nodes = htmlbooks.read_typeset_pdf(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Preface'), (0, 'Chapter 1. The Made-up Chapter'), (0, 'The End')])
        self.assertEqual(nodes[0][2], '<p>Its made-up words.</p>')
        self.assertEqual(nodes[1][2], (
            '<p><i>Made-up words stand here,</i><br/><i>and here.</i></p><p>Made 1:2</p><h4>Beholding As a Way</h4>'
            '<p>He read <i>The Made-up Book </i>by a writer.<note>A made-up note, <i>A Title, </i>page 3. It goes on.</note>'
            ' A second line that fills the measure.</p>'
            '<p>The soul is measured,<br/>Some low and high.</p><p>An indented paragraph follows the verse to the edge and ends.</p>'
            '<p>1. A numbered item whose words run to the right edge and are set in below it.</p><p>2. Another item.</p>'))
        self.assertEqual(nodes[2][2], '<p>Then Abraham went, and then Abraham came back to a Spirit-filled place, and it was filled again.'
                                      '<note>Another note.</note></p>')
        # Boxes that are whole words already stand a space apart; letters the boxes don't match stay as they were.
        line = [(496, [(324, 11, 'Garamond', 'M A D E '), (400, 11, 'Garamond', '1 : 2')])]
        self.assertEqual(htmlbooks.respaced(line, [(496, 324, 368, 8, 'MADE'), (496, 400, 424, 8, '1:2')]), [(496, [(324, 11, 'Garamond', 'MADE 1:2')])])
        self.assertEqual(htmlbooks.respaced(line, [(496, 324, 368, 8, 'MODE')]), line)

    def test_an_ebook_pdf_read_from_its_xml(self):
        """An e-book PDF read through pdftohtml -xml (The Reason for God's shape, XML made up):
        contents skipped via nth=2, parts nest chapters, two-line small-caps title joined, centered
        and bold subheads kept as h4, inline italics preserved, per-chapter blue superscript endnotes
        resolved where cited, publisher promo lines dropped, and index left out."""
        from server import htmlbooks
        fonts = {
            '0': (22, 'LiberationSerif', '#000000'),
            '1': (17, 'LiberationSerif', '#000000'),
            '7': (22, 'LiberationSerif', '#000000'),
            '9': (37, 'LiberationSerif', '#000000'),
            '10': (25, 'LiberationSerif', '#000000'),
            '16': (32, 'LiberationSerif', '#000000'),
            '18': (17, 'LiberationSerif', '#0000ed'),
        }

        def page(n, *runs):
            return f'<page number="{n}" width="918">' + ''.join(
                f'<text top="{t}" left="{l}" width="{w}" height="{h}" font="{f}">{x}</text>'
                for t, l, w, h, f, x in runs) + '</page>'

        xml = ''.join(f'<fontspec id="{i}" size="{s}" family="{fam}" color="{col}"/>'
                      for i, (s, fam, col) in fonts.items()) + ''.join([
            page(1, (100, 115, 80, 22, '0', '<b>PREFACE</b>')),
            page(2, (212, 404, 19, 34, '16', '<b>P</b>'), (221, 423, 91, 25, '0', '<b>REFACE</b>'),
                 (317, 115, 650, 22, '7', 'A made-up <i>preface</i> line.'),
                 (314, 766, 8, 17, '18', '<a href="m.html#5">1</a>')),
            page(3, (200, 421, 76, 25, '0', '<b>PART 1</b>'),
                 (299, 333, 251, 25, '10', 'THE MADE-UP PART')),
            page(4, (143, 435, 49, 25, '0', '<b>ONE</b>'),
                 (224, 340, 238, 25, '10', '<b>A</b>'), (231, 355, 220, 18, '1', '<b> MADE-UP</b>'),
                 (254, 410, 98, 25, '10', '<b>C</b>'), (262, 425, 83, 18, '1', '<b>HAPTER</b>'),
                 (350, 115, 25, 37, '9', '<b>T</b>'), (362, 140, 620, 25, '0', '<b>HIS</b> is a well-'),
                 (388, 115, 600, 25, '7', 'known opening line (John 1:1).'),
                 (385, 716, 8, 17, '18', '<a href="m.html#5">1</a>'),
                 (456, 359, 200, 25, '7', 'A Centered Subhead'),
                 (504, 115, 600, 25, '7', 'Body after subhead, well-known.'),
                 (565, 115, 200, 25, '0', '<b>1. Bold subhead</b>'),
                 (613, 115, 500, 25, '7', 'Under bold subhead.'),
                 (664, 436, 46, 25, '7', '• • •'),
                 (712, 305, 307, 25, '7', 'www.example.com/list')),
            page(5, (233, 417, 84, 32, '16', '<b>NOTES</b>'),
                 (358, 115, 72, 25, '0', '<b>Preface</b>'),
                 (398, 115, 400, 25, '7', '1. Preface <i>note</i>.'),
                 (460, 115, 300, 25, '0', '<b>ONE—A Made-Up Chapter</b>'),
                 (500, 115, 400, 25, '7', '1. Chapter one note (Mark 9:24).')),
            page(6, (200, 417, 84, 32, '16', '<b>INDEX</b>'),
                 (300, 115, 200, 25, '7', 'An index entry.')),
        ])
        spec = {'ebook_xml': True, 'start': r'PREFACE', 'nth': 2, 'number': r'PART [12]|ONE',
                'headings': r'PREFACE', 'notes': r'NOTES', 'notes_groups': r'Preface|[A-Z]+—.+',
                'stop': r'INDEX', 'drop': r'•\s*•\s*•|www\.example\.com/\S+', 'caps': books.title_case}
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=xml)):
            nodes = htmlbooks.read_ebook_pdf(Path('made-up.pdf'), spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Preface'), (0, 'Part 1: The Made-up Part'), (1, 'Chapter 1. A made-up Chapter')])
        self.assertEqual(nodes[0][2], '<p>A made-up <i>preface</i> line.<note>Preface <i>note</i>.</note></p>')
        self.assertEqual(re.findall(r'<(?:p|h4)>(.*?)</(?:p|h4)>', nodes[2][2]), [
            'THIS is a well-known opening line (John 1:1).<note>Chapter one note (Mark 9:24).</note>',
            'A Centered Subhead', 'Body after subhead, well-known.',
            '1. Bold subhead', 'Under bold subhead.'])
        self.assertIn('<h4>A Centered Subhead</h4>', nodes[2][2])
        self.assertIn('<h4>1. Bold subhead</h4>', nodes[2][2])
        self.assertNotIn('example.com', ''.join(m for _, _, m in nodes))
        self.assertNotIn('index entry', ''.join(m for _, _, m in nodes))

    def test_the_new_books_and_their_licences(self):
        by = {b[0]: b for b in books.BOOKS}
        self.assertTrue(all('CC BY-NC-SA 4.0' in by[bid][6] and by[bid][3] == 'William MacDonald' for bid, *_ in books.MACDONALD))
        # Christ Loved the Church is in his vault already.
        self.assertNotIn(526, {n for _, numbers, *_ in books.MACDONALD for n in numbers})
        condensed = by['muller-autobiography-condensed']
        self.assertIn('never shared', condensed[6])
        keller = by['keller-generous-justice']
        self.assertIn('never shared', keller[6])
        self.assertEqual(books.sources(self.root, keller), [self.root / 'Personal/keller-generous-justice.pdf'])
        think = by['piper-think']
        self.assertIn('never shared', think[6])
        self.assertEqual(books.sources(self.root, think), [self.root / 'Personal/piper-think.pdf'])
        self.assertTrue(books.PDF_BOOKS['piper-think']['typeset'])
        west = by['keller-reach-the-west']
        self.assertIn('never shared', west[6])
        self.assertTrue(books.PDF_BOOKS['keller-reach-the-west']['typeset'])
        preaching = by['keller-preaching']
        self.assertIn('never shared', preaching[6])
        self.assertEqual(books.sources(self.root, preaching), [self.root / 'Personal/keller-preaching.pdf'])
        sproul = by['sproul-everyones-a-theologian']
        self.assertIn('never shared', sproul[6])
        self.assertEqual(books.sources(self.root, sproul), [self.root / 'Personal/sproul-everyones-a-theologian.pdf'])
        reason = by['keller-reason-for-god']
        self.assertIn('never shared', reason[6])
        self.assertEqual(books.sources(self.root, reason), [self.root / 'Personal/keller-reason-for-god.pdf'])
        self.assertTrue(books.PDF_BOOKS['keller-reason-for-god']['ebook_xml'])
        christmas = by['keller-hidden-christmas']
        self.assertIn('never shared', christmas[6])
        self.assertEqual(books.sources(self.root, christmas), [self.root / 'Personal/keller-hidden-christmas.pdf'])
        self.assertFalse(any(name.startswith('Personal/') for name in books.DOWNLOADS))  # his own copy, never fetched
        self.assertEqual(books.sources(self.root, condensed), [self.root / 'Personal/muller-autobiography-condensed.pdf'])
        self.assertEqual(books.sources(self.root, by['muller-narrative']),
                         [self.root / f'Gutenberg/pg{n}.html' for n in (20379, 22034, 22148, 20245)])
        self.assertTrue(all(f'Gutenberg/pg{n}.html' in books.DOWNLOADS for _, numbers, *_ in books.GUTENBERG_PARTS for n in numbers))
        # Mackintosh's Notes on the Pentateuch is a commentary in library.sqlite3: not a second time.
        self.assertNotIn('mackintosh-pentateuch', by)
        # Pink's books at CCEL: their Scripture is marked up, not read from the words.
        self.assertTrue(all(f'CCEL/books/{w.replace("/", "-")}.xml.gz' in books.DOWNLOADS for _, works, *_ in books.PINK for w in works))
        self.assertFalse(any(bid in books.WRITTEN_REFS for bid, *_ in books.PINK))
        self.assertTrue(all('Public domain in Canada' in by[bid][6] for bid, *_ in books.PINK))



class LivesBooksTests(unittest.TestCase):
    """The lives, Brethren pioneers and prayer books (lane content-lives, 2026-11-21): archive.org's
    OCR text, a Gutenberg book in volumes, and the HTML reader's substitutions and left-out runs.
    Every text here is made up."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_reading_ocr_text(self):
        from server import htmlbooks
        page = '\n'.join([
            'Digitized by a made-up library', '', 'TO  THE  READER.', '', 'A  made-up  preface,  read  by  the  re-', 'verend  reader.', '',
            'CONTENTS.', '', 'Chap.  I.  Of  nothing  ...  1', '', 'METHOD  FOR  PRAYING,', '', 'CHAP.  I.', '',
            'OF  THE  FIRST  MADE-UP  PART.', '', 'Let  us  lift  up  our  hearts  a,  as  the  Psalm  hath  it,  and  so',
            '', 'a  Lam.  iii.  41.  b  Psalm  Ixv.  2.', '', '12  A  METHOD  CHAP.  I.', 'Made-up topic,', '',
            'go  on  speaking  b.', '', '%  ^', '', 'CHAP.  II.', '', 'OF  THE  SECOND  PART.', '',
            'A  second  made-up  paragraph,  Psalm  I.  3.', '', 'FINIS.'])
        path = self.root / 'made-up_djvu.txt'
        path.write_text(page)
        spec = {'start': r'^TO THE READER\.$', 'start_title': 'To the Reader', 'stop': r'^FINIS\.$', 'numerals': True,
                'omit': [(r'^CONTENTS\.$', r'^METHOD FOR PRAYING,$')], 'heads': r'^\d+\s+A\s+METHOD', 'after_heads': r'^Made-up topic,$',
                'parts': [(r'^METHOD FOR PRAYING,$', 'A Method')], 'chapter': r'^CHAP\.\s+\S+$', 'titled': 10,
                'notes': r'^[a-z]\s+(?:[1-3]\s?)?[A-Z][a-z]+\.'}
        nodes = htmlbooks.read_ocr_text(path, spec)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'To the Reader'), (0, 'A Method'), (1, 'Chapter I. Of the First Made-Up Part'), (1, 'Chapter II. Of the Second Part')])
        self.assertIn('read by the reverend reader.', nodes[0][2])  # the word broken at the line's end made whole
        self.assertNotIn('Of nothing', ''.join(m for _, _, m in nodes))  # the contents left out
        first = nodes[2][2]
        # The paragraph the page broke is one again, the running head and its topic gone, the note at its end,
        # and the Roman chapter whose "l" the OCR read as I put back ("lxv"); "Psalm I. 3" stays as it is.
        self.assertEqual(first, '<p>Let us lift up our hearts a, as the Psalm hath it, and so go on speaking b.'
                                '<note>a Lam. iii. 41. b Psalm lxv. 2.</note></p>')
        self.assertIn('Psalm I. 3.', nodes[3][2])
        body, refs = books.blocks_of(first, COUNTS, written=True, notes=True)
        self.assertEqual(sorted((b, s) for b, s, *_ in refs), [('Lamentations', 3041), ('Psalms', 65002)])

    def test_ocr_contents_titles_and_captions(self):
        from server import htmlbooks
        page = '\n'.join(['PREFACE', '', 'Made up.', '', 'I', '', 'The Made-up Beginning— of', '', 'Things', '',
                          'Text  of  the  first  chapter,  made  up  here.', '', 'A Second Made-up Chapter', '',
                          'More  made-up  text  in  the  second  chapter.', '', 'JOHN SMITH.', '', 'John Smith.', '',
                          'JANE DOE.', '', 'ANE DOE was born in a made-up town of no name.'])
        path = self.root / 'two_djvu.txt'
        path.write_text(page)
        nodes = htmlbooks.read_ocr_text(path, {'start': r'^PREFACE$', 'start_title': 'Preface', 'drop': r'^[IVX]+$',
                                               'contents': [r'^The Made-up Beginning', r'^A Second Made-up'],
                                               'headings': r'^(?:[A-Z]+\s){1,3}[A-Z]+\.$', 'heading_next': 4})
        self.assertEqual([t for _, t, _ in nodes], ['Preface', 'I. The Made-up Beginning— of Things', 'II. A Second Made-up Chapter',
                                                     'Jane Doe'])
        self.assertIn('John Smith.', nodes[2][2])  # a caption (no paragraph after it) isn't a section

    def test_ocr_outline(self):
        """Every section typed from the book's contents and found in turn (Bullinger's Figures of
        Speech, 2026-11-28): a heading over two lines, a ligature the OCR misread, a group the page
        doesn't print, and a heading's line never taken for a running head."""
        from server import htmlbooks
        page = '\n'.join([
            'Made-up errata', '', 'INTRODUCTION.', '', 'A  made-up  opening,  read  by  the  re-', 'verend  reader.', '',
            '12  A  MADE-UP  BOOK.', '', 'FIRST  PART.', '', 'Its  made-up  parts  are  these  :', '',
            'GLOBBO.  The  second  made-up  part,  listed  before  it  comes.', '', 'GLOBBO.', '',
            'ZIBBLE;  or,  A  MADE-UP', '', 'THING.', '', 'The  made-up  thing  explained.', '', 'GLOBBO.', '',
            'Glob\'-bo.  More  made-up  text  about  it.', '', 'HOMCEOWIDGET  ;  or,  LIKE', 'ENDS.', '',
            'Text  of  the  made-up  widget.', '', 'INDEX.', '', 'Globbo  ...  3'])
        path = self.root / 'outline_djvu.txt'
        path.write_text(page)
        outline = [(0, 'Introduction', r'^INTRODUCTION\.$'), (0, 'First Part', r'^FIRST\s+PART\.$'),
                   (1, 'Zibble; or, A Made-up Thing'), (1, 'Globbo'), (1, 'Two Endings', None), (2, 'Homœowidget; or, Like Ends')]
        spec = {'start': r'^INTRODUCTION\.$', 'stop': r'^INDEX\.$', 'heads': r'^\d+\s+A\s+MADE-UP\s+BOOK\.$|^[A-Z]+\.$',
                'outline': outline, 'outline_look': 1}
        nodes = htmlbooks.read_ocr_text(path, spec)
        self.assertEqual([(d, t) for d, t, _ in nodes], [(d, t) for d, t, *_ in outline])
        self.assertEqual(nodes[0][2], '<p>A made-up opening, read by the reverend reader.</p>')  # the running head gone
        self.assertIn('listed before it comes', nodes[1][2])  # a list's "GLOBBO. …" isn't the heading
        self.assertEqual(nodes[2][2], '<p>The made-up thing explained.</p>')  # "THING." went with its heading
        self.assertEqual(nodes[3][2], '<p>Glob\'-bo. More made-up text about it.</p>')
        self.assertEqual((nodes[4][2], nodes[5][2]), ('', '<p>Text of the made-up widget.</p>'))
        # Looking ahead (the default), Globbo's word in a list is taken before Zibble's heading is reached.
        loose = htmlbooks.read_ocr_text(path, {**spec, 'outline_look': 3})
        self.assertNotIn('Zibble; or, A Made-up Thing', [t for _, t, _ in loose])

    def test_html_book_substitutions_and_omitted_runs(self):
        from server import htmlbooks
        page = ('<html><body><header id="pg-header"><span>*** START OF THE PROJECT GUTENBERG EBOOK X ***</span></header>'
                '<h2>PREFACE</h2><p>A made-up preface.</p><h2>CONTENTS</h2><h3>CHAPTER I</h3><h3>CHAPTER II</h3>'
                '<h2>THE BOOK</h2><h2>CHAPTER I</h2><h4><img alt="The Made-up Start" src="x.png"></h4><p>Made-up text.</p>'
                '<h2>CHAPTER II</h2><h4><img alt="The Made-up End" src="y.png"></h4><p>More made-up text.</p>'
                '<footer id="pg-footer"></footer></body></html>')
        path = self.root / 'pg2.html'
        path.write_text(page)
        nodes = htmlbooks.read_html_book(path, {'start': r'^preface$', 'levels': {2: 0, 3: 0}, 'drop': r'^the book$',
                                                'omit': [(r'^contents$', r'^the book$')],
                                                'subs': [(r'<h4>\s*<img\b[^>]*\balt="([^"]+)"[^>]*>\s*</h4>', r'<h2>\1</h2>')]})
        self.assertEqual([t for _, t, _ in nodes], ['Preface', 'Chapter I. The Made-up Start', 'Chapter II. The Made-up End'])
        # A division of the contents that begins inside a paragraph (Hengstenberg's) gets its heading before that paragraph.
        pattern, put = books.hengstenberg_division('div1_9', 1, 'MADE-UP PSALMS.')
        self.assertEqual(re.sub(pattern, put, '<p class="x">Made up <a id="div1_9">x</a> words.</p>'),
                         '<h1> <a href="#div1Ref_9">MADE-UP PSALMS.</a></h1><p class="x">Made up <a id="div1_9">x</a> words.</p>')

    def test_a_gutenberg_book_in_volumes(self):
        folder = self.root / 'open'
        (folder / 'Gutenberg').mkdir(parents=True)
        for n, chapter in ((1, 'EARLY MADE-UP DAYS'), (2, 'LATER MADE-UP DAYS')):
            (folder / 'Gutenberg' / f'pg{n}.html').write_text(
                '<html><body><header id="pg-header"><span>*** START ***</span></header><h2>PREFACE.</h2><p>Volume made up.</p>'
                f'<h2>CHAPTER I. {chapter}.</h2><p>See Rom. viii. 28, made up.</p><footer id="pg-footer"></footer></body></html>')
        entry = ('made-up-volumes', ('Gutenberg/pg1.html', 'Gutenberg/pg2.html'), 'Made Up', 'An Author', '1900', books.BACKGROUND, 'PD')
        spec = {'start': r'^preface\.$', 'levels': {2: 0}}
        with mock.patch.dict(books.VOLUME_PARTS, {'pg1': ((1, 2), ('Volume I', 'Volume II'))}), \
                mock.patch.dict(books.HTML_BOOKS, {'pg1': spec, 'pg2': spec}):
            nodes = books.read_module(books.sources(folder, entry))
        self.assertEqual([(d, t) for d, t, _ in nodes], [(0, 'Volume I'), (1, 'Preface'), (1, 'Chapter I. Early Made-Up Days'),
                                                         (0, 'Volume II'), (1, 'Preface'), (1, 'Chapter I. Later Made-Up Days')])

    def test_the_lives_listed(self):
        by = {b[0]: b for b in books.BOOKS}
        self.assertTrue(all(f'Archive/{scan}_djvu.txt' in books.DOWNLOADS for _, scan, *_ in books.OCR_BOOKS))
        self.assertTrue(all('OCR' in by[bid][6] for bid, *_ in books.OCR_BOOKS))
        self.assertTrue(all(f'Gutenberg/pg{n}.html' in books.DOWNLOADS for _, numbers, *_ in books.GUTENBERG_VOLUMES for n in numbers))
        self.assertIn('not in the USA until 2027', by['pilgrim-church'][6])
        self.assertEqual(books.sources(self.root, by['henry-method-for-prayer']), [self.root / 'Archive/a587258300henruoft_djvu.txt'])
        self.assertTrue(all(bid in books.WRITTEN_REFS for bid, *_ in books.OCR_BOOKS + books.LIVES_GUTENBERG))
        self.assertNotIn(28025, {n for _, n, *_ in books.LIVES_GUTENBERG})  # Paton's abridgment: the full autobiography instead
