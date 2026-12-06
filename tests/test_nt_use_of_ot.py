"""Beale and Carson's commentary read from its PDF (server/nt_use_of_ot.py): the shape by fonts, every
kind of reference, other works left unlinked, the Index of Scripture deciding a bare reference, and
the commentary's text where the app would misread one. Made-up text only."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from server import nt_use_of_ot as n  # noqa: E402


def text(top, left, font, words, width=600):
    return f'<text top="{top}" left="{left}" width="{width}" height="20" font="{font}">{words}</text>'


# A made-up book in the PDF's own shape: title in small capitals, writers, a passage, a quotation with
# its lettered parts, a quotation set in, a bibliography and the index.
XML = '\n'.join([
    '<pdf2xml>', '<page number="1" position="absolute" top="0" left="0" height="1188" width="918">',
    '<fontspec id="0" size="16" family="A"/>', '<fontspec id="1" size="22" family="A"/>',
    '<fontspec id="2" size="25" family="A"/>', '<fontspec id="3" size="30" family="A"/>',
    text(178, 415, 2, 'M', 22), text(184, 437, 0, 'ATTHEW', 67),
    text(250, 371, 1, 'C', 14), text(253, 385, 0, 'RAIG', 40), text(250, 425, 1, ' L. B', 44), text(253, 468, 0, 'LOMBERG', 79),
    text(362, 108, 2, '<b>Introduction</b>'),
    text(412, 130, 1, 'A made-up opening that cites Isa. 7:14 and then speaks of the quotation in 1:23 as'),
    text(436, 108, 1, 'well as Jub. 1:23, which is another work.'),
    text(470, 108, 2, '<b>Matthew 1:18–25</b>'),
    text(500, 130, 1, 'Made-up words on the birth (1:20) and on Gen. 16:11; 17:19.'),
    text(540, 108, 1, '<b>1:23</b>', 29),
    text(580, 108, 1, '<i><b>A. NT Context</b></i>', 129), text(580, 237, 1, '<b>.</b>', 5),
    text(580, 242, 1, ' A made-up reading of the verse (v. 23) with Isaiah in view.', 500),
    text(605, 130, 1, '<i><b>B. OT Context</b></i>', 129), text(605, 259, 1, '<b>.</b>', 5),
    text(605, 264, 1, ' The prophet speaks to the king (Isa. 7:10–11; see 7:1).', 500),
    text(640, 151, 1, 'A made-up quotation set in from the prophet,'),
    text(665, 151, 1, 'over two lines.'),
    text(700, 108, 2, '<b>Bibliography</b>'),
    text(730, 151, 1, 'Writer, A. 1999. A Made-Up Study of Isa. 7:14. Somewhere:'),
    text(755, 173, 1, 'A Press.'),
    '</page>', '<page number="2" position="absolute" top="0" left="0" height="1188" width="918">',
    text(178, 300, 3, 'I', 22), text(184, 322, 0, 'NDEX OF SCRIPTURE AND OTHER ANCIENT WRITINGS', 400),
    text(220, 108, 1, 'Old Testament'), text(245, 108, 1, 'Isaiah'), text(270, 108, 1, '7:1 3'), text(295, 108, 1, '7:14 2, 3'),
    text(320, 108, 1, 'New Testament'), text(345, 108, 1, 'Matthew'), text(370, 108, 1, '1:23 3'),
    text(395, 108, 1, 'Dead Sea Scrolls and Related Texts'), text(420, 108, 1, 'Jonah'), text(445, 108, 1, '1:2 3'),
    '</page>', '</pdf2xml>'])


class ShapeTests(unittest.TestCase):
    def setUp(self):
        self.rows = n.lines_of(XML)

    def test_a_title_in_small_capitals_is_one_line(self):
        self.assertIn('MATTHEW', [r['text'] for r in self.rows])
        self.assertIn('CRAIG L. BLOMBERG', [r['text'] for r in self.rows])

    def test_the_chapter_its_sections_and_its_quotations(self):
        nodes = n.shape(self.rows)
        self.assertEqual([(d, t) for d, t, _ in nodes],
                         [(0, 'Matthew (Craig L. Blomberg)'), (1, 'Introduction'), (1, 'Matthew 1:18–25'), (2, '1:23'), (1, 'Bibliography')])
        quotation = nodes[3][2]
        self.assertEqual([(k, part) for k, _, part in quotation], [('p', 'A. NT Context.'), ('p', 'B. OT Context.'), ('q', '')])
        self.assertTrue(quotation[2][1].startswith('A made-up quotation set in') and 'over two lines' in quotation[2][1])
        self.assertEqual(nodes[4][2], [('b', 'Writer, A. 1999. A Made-Up Study of Isa. 7:14. Somewhere: A Press.', '')])

    def test_a_paragraph_runs_on_over_its_lines(self):
        intro = n.shape(self.rows)[1][2]
        self.assertEqual(len(intro), 1)
        self.assertIn('in 1:23 as well as Jub. 1:23', intro[0][1])

    def test_the_index_of_scripture_stops_at_the_other_writings(self):
        index = n.index_entries(self.rows)
        self.assertEqual(index[('Isaiah', 7, 14, 7, 14)], [2, 3])
        self.assertEqual(index[('Matthew', 1, 23, 1, 23)], [3])
        self.assertNotIn(('Jonah', 1, 2, 1, 2), index)  # the Lives of the Prophets' "Jonah", not the book


class FindTests(unittest.TestCase):
    def pieces(self, words):
        return [(f['kind'], f.get('book'), f['label']) for f in n.find(words)]

    def test_written_references_and_their_lists(self):
        self.assertEqual(self.pieces('(Isa. 7:14; cf. Gen. 16:11; 17:19)'),
                         [('written', 'Isaiah', 'Isa. 7:14'), ('written', 'Genesis', 'Gen. 16:11'), ('list', 'Genesis', '17:19')])
        self.assertEqual(self.pieces('Isa. 8:8, 10 and Gen. 37; 40'),
                         [('written', 'Isaiah', 'Isa. 8:8'), ('list', 'Isaiah', '10'), ('written', 'Genesis', 'Gen. 37'),
                          ('list', 'Genesis', '40')])
        jude = n.find('Jude 14')[0]
        self.assertEqual((jude['book'], jude['c1'], jude['v1']), ('Jude', 1, 14))

    def test_plain_john_is_the_gospel(self):
        self.assertEqual(self.pieces('(John 2:17; 15:25)')[0][1], 'John')

    def test_other_works_keep_their_numbers(self):
        for words in ['Pss. Sol. 17:21', 'Jub. 1:23', 'Gen. Rab. 1:1', 'Tg. Isa. 53:5', '4 Ezra 7:28', 'm. Soṭah 9:15',
                      'Davies and Allison 1988–1997: 1:213', 'cf. 1 En. 40; 54:6', 'CD 7:18', 'Ign. Eph. 7:2']:
            self.assertEqual([p for p in self.pieces(words) if p[0] != 'relative'], [], words)

    def test_a_number_before_a_work_is_not_a_list_item(self):
        self.assertEqual(self.pieces('Gen. 1:3; 4 Ezra 7:30'), [('written', 'Genesis', 'Gen. 1:3')])

    def test_bare_and_relative_references_wait_to_be_resolved(self):
        self.assertEqual(self.pieces('the quotation in 1:23 (v. 5; vv. 2–4)'),
                         [('bare', None, '1:23'), ('relative', None, 'v. 5'), ('relative', None, 'vv. 2–4')])
        self.assertEqual(self.pieces('Son of God (15:39)'), [('bare', None, '15:39')])

    def test_the_english_number_after_the_greek_one(self):
        found = n.find('Ps. 13:1 LXX [14:1 ET]')
        self.assertEqual(found[0].get('numbering'), 'lxx')
        self.assertEqual(found[1]['et_of'], 0)

    def test_a_chapter_on_several_books_is_named_for_them(self):
        self.assertEqual(n.books_title(['1 Thessalonians', '2 Thessalonians']), '1–2 Thessalonians')
        self.assertEqual(n.books_title(['1 Timothy', '2 Timothy', 'Titus']), '1 Timothy, 2 Timothy and Titus')
        self.assertEqual(n.heading_passage('Titus', ('1 Timothy', 6), ['1 Timothy', '2 Timothy', 'Titus']), ('Titus', 1))

    def test_osis(self):
        self.assertEqual(n.osis(dict(book='Isaiah', c1=7, v1=10, c2=7, v2=11)), 'Isa.7.10-Isa.7.11')
        self.assertEqual(n.osis(dict(book='Genesis', c1=12, v1=None, c2=50, v2=None)), 'Gen.12-Gen.50')


class ResolveTests(unittest.TestCase):
    def setUp(self):
        rows = n.lines_of(XML)
        self.nodes, self.totals, _ = n.resolve(n.shape(rows), None, n.index_entries(rows))

    def refs(self, node, block):
        return [(r['label'], r['book'], r['c1'], r['v1'], r['how']) for r in self.nodes[node][2][block][3]]

    def test_a_bare_reference_in_the_chapters_own_book(self):
        self.assertIn(('1:23', 'Matthew', 1, 23), [r[:4] for r in self.refs(1, 0)])
        self.assertNotIn('Jub. 1:23', [r[0] for r in self.refs(1, 0)])

    def test_a_relative_reference_in_its_own_quotation(self):
        self.assertIn(('v. 23', 'Matthew', 1, 23), [r[:4] for r in self.refs(3, 0)])

    def test_see_carries_a_list_on(self):
        self.assertIn(('7:1', 'Isaiah', 7, 1, 'written'), self.refs(3, 1))

    def test_the_book_markup_links_each_reference(self):
        markup = n.markup_of('A note on Isa. 7:14 here.', [dict(start=10, end=19, book='Isaiah', c1=7, v1=14, c2=7, v2=14)])
        self.assertEqual(markup, 'A note on <reference osisRef="Isa.7.14">Isa. 7:14</reference> here.')


class UsesTests(unittest.TestCase):
    """Lane used-in-the-nt: where the New Testament uses the Old, from the quotation sections and UBS."""

    def test_a_quotation_section_gives_its_most_cited_text(self):
        rows = n.lines_of(XML)
        nodes, _, _ = n.resolve(n.shape(rows), None, n.index_entries(rows))
        found = n.pairs(nodes)
        # The made-up 1:23 cites Isa. 7:10–11 once and 7:1 once; neither twice, so the first stands alone.
        self.assertEqual(len(found), 1)
        nt_book, nt_start, nt_finish, ot_book, ot_start, ot_finish, section = found[0]
        self.assertEqual((nt_book, nt_start, nt_finish, ot_book), ('Matthew', 1023, 1023, 'Isaiah'))
        # The book's sections as the books build keeps them: a lone chapter's title goes, so the
        # introduction is 0, the passage 1, the quotation 2.
        self.assertEqual(section, 2)

    def test_context_verses_named_once_are_left_out(self):
        blocks = [('chapter', ['Matthew'], '', [])]
        ref = lambda b, c, v: dict(book=b, c1=c, v1=v, c2=c, v2=v, start=0, end=0, kind='written', how='written')
        quote = [('p', 'x', 'A. NT Context.', [ref('Isaiah', 7, 14), ref('Isaiah', 7, 14), ref('Isaiah', 7, 1)]),
                 ('p', 'y', 'D. Textual Background.', [ref('Isaiah', 7, 14), ref('Isaiah', 8, 8), ref('Isaiah', 8, 8)])]
        nodes = [(0, 'Matthew (A. Writer)', blocks), (1, 'Matthew 1:18–25', []), (2, '1:23', quote)]
        found = [(r[3], r[4]) for r in n.pairs(nodes)]
        self.assertEqual(found, [('Isaiah', 7014), ('Isaiah', 8008)])  # 7:1, named once, isn't a use

    def test_a_passage_section_pairs_each_text_with_the_verse_beside_it(self):
        # Made up: a section on a whole passage that discusses each use as it comes (the review,
        # 2026-11-27: the whole passage as the pair put Zech 8:16 on Eph 4:17, not 4:25).
        ref = lambda b, c, v, at: dict(book=b, c1=c, v1=v, c2=c, v2=v, start=at, end=at + 8, kind='written', how='written')
        para = ('p', 'x', '', [ref('Zechariah', 8, 16, 10), ref('Ephesians', 4, 25, 30), ref('Zechariah', 8, 16, 50),
                               ref('Psalms', 4, 4, 1000), ref('Ephesians', 4, 26, 1020), ref('Psalms', 4, 4, 1040),
                               ref('Isaiah', 1, 1, 2000), ref('Isaiah', 1, 1, 2100)])  # beside no verse of the passage
        nodes = [(0, 'Ephesians (A. Writer)', [('chapter', ['Ephesians'], '', [])]), (1, 'Introduction', []),
                 (2, 'Ephesians 4:17–5:20', [para])]
        found = sorted(r[:6] for r in n.pairs(nodes))
        self.assertEqual(found, [('Ephesians', 4025, 4025, 'Zechariah', 8016, 8016), ('Ephesians', 4026, 4026, 'Psalms', 4004, 4004)])

    def test_ubs_narrows_beale_and_carson_and_never_gives_verse_0(self):
        import sqlite3
        import tempfile
        from unittest import mock
        db = sqlite3.connect(':memory:')
        db.executescript('CREATE TABLE parallels(grp INTEGER, book TEXT, start INTEGER, finish INTEGER);'
                         'CREATE TABLE nt_uses(nt_book TEXT, nt_start INTEGER, nt_finish INTEGER, ot_book TEXT, ot_start INTEGER, '
                         'ot_finish INTEGER, source TEXT, section INTEGER);')
        db.executemany('INSERT INTO parallels VALUES(?,?,?,?)', [(1, 'Habakkuk', 2004, 2004), (1, 'Romans', 1017, 1017),
                                                                 (1, 'Galatians', 3011, 3011),
                                                                 (2, 'Psalms', 110000, 110000), (2, 'Matthew', 22044, 22044)])
        made_up = [('Romans', 1016, 1017, 'Habakkuk', 2004, 2004, 3)]  # a made-up section number
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(n, 'uses', return_value=made_up):
            (Path(folder) / 'Personal').mkdir()
            (Path(folder) / 'Personal' / n.FILE).write_bytes(b'')
            n.load_uses(db, folder, lambda *_: None)
        self.assertEqual(sorted(db.execute('SELECT * FROM nt_uses').fetchall()), [
            ('Galatians', 3011, 3011, 'Habakkuk', 2004, 2004, 'ubs', -1),
            ('Matthew', 22044, 22044, 'Psalms', 110001, 110001, 'ubs', -1),  # Psalm 110:1, not 110:0
            ('Romans', 1017, 1017, 'Habakkuk', 2004, 2004, 'beale-carson', 3)])  # UBS's verse, Beale and Carson's section

    def test_a_psalms_title_verse_opens_its_first_verse_in_parallels(self):
        # STEPBible gives Hebrew Psalm 110:1 as English 110:0 (`Psa.110.0(110.1)`): NASB95 has no
        # verse 0, so Context › Parallels lost Psalm 110:1's sets.
        import sqlite3
        import tempfile
        from server import library
        db = sqlite3.connect(':memory:')
        db.executescript('CREATE TABLE parallels(grp INTEGER, book TEXT, start INTEGER, finish INTEGER);'
                         'CREATE TABLE sources(id TEXT, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);')
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / 'UBS').mkdir()
            (Path(folder) / 'UBS' / 'ParallelPassages.xml').write_text(
                '<Passages><Passage><Verse GRK="0">MAT 22:44</Verse><Verse HEB="0">PSA 110:1</Verse></Passage></Passages>', encoding='utf-8')
            library.load_parallels(db, Path(folder), lambda *_: None, {('Psalms', 110, 1): ('Psalms', 110, 0)})
        self.assertIn(('Psalms', 110001, 110001), db.execute('SELECT book, start, finish FROM parallels').fetchall())

    def test_ubs_sets_join_without_repeating_a_pair(self):
        import sqlite3
        import tempfile
        db = sqlite3.connect(':memory:')
        db.executescript('CREATE TABLE parallels(grp INTEGER, book TEXT, start INTEGER, finish INTEGER);'
                         'CREATE TABLE nt_uses(nt_book TEXT, nt_start INTEGER, nt_finish INTEGER, ot_book TEXT, ot_start INTEGER, '
                         'ot_finish INTEGER, source TEXT, section INTEGER);')
        db.executemany('INSERT INTO parallels VALUES(?,?,?,?)', [(1, 'Hosea', 11001, 11001), (1, 'Matthew', 2015, 2015),
                                                                 (2, 'Mark', 1001, 1008), (2, 'Luke', 3001, 3018)])
        with tempfile.TemporaryDirectory() as folder:  # no book there: UBS's pairs only
            n.load_uses(db, folder, lambda *_: None)
        self.assertEqual(db.execute('SELECT nt_book, nt_start, ot_book, ot_start, source, section FROM nt_uses').fetchall(),
                         [('Matthew', 2015, 'Hosea', 11001, 'ubs', -1)])  # the Gospels' set pairs no Old Testament text


    def test_the_read_goes_both_ways(self):
        import sqlite3
        import tempfile
        from server import library
        with tempfile.TemporaryDirectory() as home:
            db = sqlite3.connect(Path(home) / 'library.sqlite3')
            db.executescript('CREATE TABLE nt_uses(nt_book TEXT, nt_start INTEGER, nt_finish INTEGER, ot_book TEXT, ot_start INTEGER, '
                             'ot_finish INTEGER, source TEXT, section INTEGER);')
            db.executemany('INSERT INTO nt_uses VALUES(?,?,?,?,?,?,?,?)', [('Matthew', 1023, 1023, 'Isaiah', 7014, 7014, 'beale-carson', 7),
                                                                         ('Luke', 1027, 1027, 'Isaiah', 7014, 7014, 'ubs', -1)])
            db.commit()
            db.close()
            old = library.nt_uses(home, 'Isaiah', 7014, 7014)
            self.assertEqual(old['heading'], 'Used in the New Testament')
            self.assertEqual([(p['reference'], p['section']) for p in old['passages']], [('Matthew 1:23', 7), ('Luke 1:27', None)])
            new = library.nt_uses(home, 'Matthew', 1023, 1023)
            self.assertEqual((new['heading'], new['passages'][0]['reference']), ('From the Old Testament', 'Isaiah 7:14'))
            self.assertIsNone(library.nt_uses(home, 'Genesis', 1001, 1001))

    def test_a_passage_inside_another_is_listed_once(self):
        import sqlite3
        import tempfile
        from server import library
        with tempfile.TemporaryDirectory() as home:
            db = sqlite3.connect(Path(home) / 'library.sqlite3')
            db.executescript('CREATE TABLE nt_uses(nt_book TEXT, nt_start INTEGER, nt_finish INTEGER, ot_book TEXT, ot_start INTEGER, '
                             'ot_finish INTEGER, source TEXT, section INTEGER);')
            db.executemany('INSERT INTO nt_uses VALUES(?,?,?,?,?,?,?,?)', [('1 Peter', 2022, 2022, 'Isaiah', 53004, 53004, 'beale-carson', 5),
                                                                         ('1 Peter', 2022, 2025, 'Isaiah', 53004, 53004, 'ubs', -1),
                                                                         ('Matthew', 8017, 8017, 'Isaiah', 53004, 53004, 'beale-carson', 9),
                                                                         ('Matthew', 8017, 8017, 'Isaiah', 52013, 53012, 'beale-carson', 8)])
            db.commit()
            db.close()
            found = library.nt_uses(home, 'Isaiah', 53004, 53004)['passages']
            self.assertEqual([(p['reference'], p['section']) for p in found], [('Matthew 8:17', 8), ('1 Peter 2:22–25', 5)])
        self.assertEqual(library.label('Psalms', 110001, 110000), 'Psalm 110:1')  # never "110:1–0"


class CommentaryTextTests(unittest.TestCase):
    def test_a_bare_reference_the_app_would_misread_gets_its_book(self):
        words = 'the Isa. 7:14 quotation in 1:23'
        refs = [dict(start=4, end=13, kind='written', book='Isaiah', c1=7, v1=14, c2=7, v2=14),
                dict(start=27, end=31, kind='bare', book='Matthew', c1=1, v1=23, c2=1, v2=23)]
        self.assertEqual(n.commentary_text(words, refs, ('Matthew', 1)), 'the Isa. 7:14 quotation in Matt. 1:23')

    def test_one_the_app_reads_rightly_is_left_as_written(self):
        words = 'Isa. 7:10–11; see 7:1'
        refs = [dict(start=0, end=12, kind='written', book='Isaiah', c1=7, v1=10, c2=7, v2=11),
                dict(start=18, end=21, kind='bare', book='Isaiah', c1=7, v1=1, c2=7, v2=1)]
        self.assertEqual(n.commentary_text(words, refs, ('Matthew', 1)), words)

    def test_a_relative_one_read_against_another_chapter(self):
        words = 'Micah 5 begins here (v. 1)'
        refs = [dict(start=21, end=25, kind='relative', book='Micah', c1=5, v1=1, c2=5, v2=1)]
        self.assertEqual(n.commentary_text(words, refs, ('Matthew', 2)), 'Micah 5 begins here (Mic. 5:1)')


if __name__ == '__main__':
    unittest.main()
