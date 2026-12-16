"""server/sermonindex_commentaries.py and server/tcp_commentaries.py (lane content-free-classics), on made-up pages
and a made-up TEI file only: none of the commentaries' own words are in Git."""
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from server import books, catalog, library, sermonindex_commentaries as si, tcp_commentaries as tcp  # noqa: E402


def page(body):
    return ('<html><body><nav>Menu</nav><div class="bch-content comm-content">' + body
            + '</div><aside class="bch-sidebar"><p>Other commentaries</p></aside></body></html>')


class SermonIndexTests(unittest.TestCase):
    def test_headings_place_each_part(self):
        pages = {
            1: page('<p>An introduction to the made-up epistle, long enough to keep.</p>'
                    '<h3>1 Timothy 1:1-2</h3><p>On the greeting.</p><p>xviii</p><p>TEXT.</p>'
                    '<h3>1 Timothy 1:3</h3><p>On the charge.</p>'
                    '<h3>1 Timothy 1:6</h3><p>On the turning aside.</p>'),
            2: page('<p>TEXT.</p><p>A chapter opening, said before its first verse.</p>'
                    '<h3>1 Timothy 2:1</h3><p>On prayers.</p><p>TEXT.</p>'),
            3: page('<h3>1 Timothy 3:1</h3><p>On the office.</p><p>TEXT.</p>'),
        }
        with tempfile.TemporaryDirectory() as temp:
            paths = []
            for n, text in pages.items():
                path = Path(temp) / f'1TI-{n}.html'
                path.write_text(text, encoding='utf-8')
                paths.append((n, path))
            rows, intro, chapters = si.read_work(paths, '1 Timothy', {'1 Timothy': [8, 4, 5]})
        self.assertEqual([(r[1], r[2], r[3], r[4]) for r in rows],
                         [(1, 1, 2, 'On the greeting.'), (1, 3, 5, 'On the charge.'), (1, 6, 8, 'On the turning aside.'),
                          (2, 1, 4, 'On prayers.'), (3, 1, 5, 'On the office.')])
        self.assertIn('An introduction', intro)
        self.assertEqual(chapters, {('1 Timothy', 2): 'A chapter opening, said before its first verse.'})

    def test_one_heading_a_chapter_places_by_numbers(self):
        body = ('<h3>1 John 1:1-99</h3><p>NOTES ON 1 JOHN</p>'
                '<p>1-3. A paraphrase of the opening section.</p>'
                '<ol><li>The note on the first verse.</li></ol><p>1. A numbered point, not a verse.</p>'
                '<ol start="2"><li>The note on the second verse.</li><li>The note on the third.</li></ol>'
                '<ol start="9"><li>A point far ahead, kept in the note before.</li></ol>'
                '<p>4-5. The next section.</p>')
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / '1JN-1.html'
            path.write_text(page(body), encoding='utf-8')
            rows, _, _ = si.read_work([(1, path)], '1 John', {'1 John': [6]}, inline=True)
        # The note on a section's first verse stays with the section's paraphrase; each later one is its own.
        self.assertEqual([(r[2], r[3]) for r in rows], [(1, 3), (2, 2), (3, 3), (4, 6)])
        self.assertIn('1. The note on the first verse.', rows[0][4])
        self.assertIn('A numbered point, not a verse.', rows[0][4])
        self.assertTrue(rows[1][4].startswith('2. The note on the second verse.'))
        self.assertIn('A point far ahead', rows[2][4])
        self.assertNotIn('NOTES ON 1 JOHN', ' '.join(r[4] for r in rows))

    def test_list_of_abbreviations_left_out(self):
        listing = ['<p>Abc Abcdef’s made-up edition, 1890.</p>', '<p>Xyz Xyzzy’s made-up lexicon.</p>',
                   '<p>B δ 1. Codex Madeup, of the fourth century.</p>']
        pages = {1: page('<h3>1 John 1:1-99</h3><ol><li>The note on the first verse.</li></ol>'
                         '<ol start="2"><li>The note on the second.</li></ol><p>1 Cf. a made-up footnote on the page.</p>'
                         + ''.join(listing)),
                 2: page('<h3>1 John 2:1-99</h3><ol><li>The note on the first verse of the next chapter.</li></ol>'
                         + listing[0] + listing[1] + '<p>2 A made-up footnote printed inside the list.</p>' + listing[2]
                         + '<p>Mno A short entry.</p>')}
        rows = self.read_pages(pages, '1JN', '1 John', {'1 John': [4, 4]}, inline=True, glossary=True)
        text = '\n\n'.join(r[4] for r in rows)
        for gone in ('Abcdef', 'Xyzzy', 'Codex Madeup', 'A short entry'):
            self.assertNotIn(gone, text)
        self.assertIn('1 Cf. a made-up footnote on the page.', text)  # footnotes stay, even inside the list
        self.assertIn('2 A made-up footnote printed inside the list.', text)
        self.assertEqual([(r[1], r[2]) for r in rows], [(1, 1), (1, 2), (2, 1)])

    def test_outlines_titles_sections_and_first_verses(self):
        pages = {
            # A title item keeps the note after it; a section's own parts ("3-5.", "6-8." under "3-8.") aren't verses.
            1: page('<h3>1 John 1:1-99</h3>'
                    '<ol><li>A made-up title of the first verse.</li><li>The note on the first verse, after its title: ποιῶν, a made-up word, and enough words to read as a note.</li></ol>'
                    '<ol start="2"><li>The note on the second verse.</li></ol>'
                    '<p>3-8. A made-up section in two parts.</p><p>3-5. Its first part.</p><p>6-8. Its second part.</p>'
                    '<ol start="4"><li>The note on the fourth verse.</li></ol>'),
            # An outline whose lines open with chapter and verse, then "1 ff.", a note on verse 1 and those after.
            2: page('<h3>1 John 2:1-99</h3>'
                    '<ol><li>2:1a. A made-up outline line.</li><li>2:1b-4. Another.</li><li>2:5-8. A third.</li></ol>'
                    '<p>1 ff. The note on the first verse and those after it.</p>'
                    '<ol start="2"><li>The note on the second verse.</li></ol>'),
            # The note on verse 1 starts inside the chapter's opening paragraph.
            3: page('<h3>1 John 3:1-99</h3><p>The made-up opening words of the chapter, said first.1. This verse is'
                    ' closely joined to the one before.</p><ol start="2"><li>The note on the second verse.</li></ol>'),
            # Notes on the first verse's words, before any number.
            4: page('<h3>1 John 4:1-99</h3><p>The made-up opening of a chapter, long enough to keep.</p>'
                    '<p>ἀγαπητοί ] A made-up note on the first verse’s words.</p>'
                    '<ol start="2"><li>The note on the second.</li></ol>'),
        }
        rows, intro, chapters = self.read_pages(pages, '1JN', '1 John', {'1 John': [8, 8, 8, 8]}, inline=True, whole=True)
        self.assertEqual([(r[1], r[2], r[3]) for r in rows],
                         [(1, 1, 1), (1, 2, 2), (1, 3, 8), (1, 4, 8), (2, 1, 1), (2, 2, 8), (3, 1, 1), (3, 2, 8),
                          (4, 1, 1), (4, 2, 8)])
        self.assertEqual(rows[0][4], '1. A made-up title of the first verse.\n\nThe note on the first verse, after its title: ποιῶν, a made-up word, and enough words to read as a note.')
        self.assertIn('6-8. Its second part.', rows[2][4])
        self.assertTrue(rows[3][4].startswith('4. The note on the fourth verse.'))
        self.assertTrue(rows[4][4].startswith('1 ff. The note'))
        self.assertEqual(rows[6][4], '1. This verse is closely joined to the one before.')
        self.assertTrue(rows[8][4].startswith('ἀγαπητοί ]'))
        self.assertEqual(intro, '')
        self.assertEqual(chapters, {('1 John', 2): '2:1a. A made-up outline line.\n\n2:1b-4. Another.\n\n2:5-8. A third.',
                                    ('1 John', 3): 'The made-up opening words of the chapter, said first.',
                                    ('1 John', 4): 'The made-up opening of a chapter, long enough to keep.'})

    def test_next_section_heading_goes_to_the_next_note(self):
        body = ('<h3>1 Thessalonians 4:1-99</h3><ol><li>The note on the first verse, made up.</li></ol>'
                '<p>(2) The Next Part (4:2-3)</p><p>2Now a made-up rendering of the next verses.</p>'
                '<ol start="2"><li>The note on the second verse, made up.</li></ol>')
        rows = self.read_pages({4: page(body)}, '1TH', '1 Thessalonians', {'1 Thessalonians': [5, 5, 5, 6]}, inline=True)
        self.assertEqual([(r[2], r[4]) for r in rows],
                         [(1, '1. The note on the first verse, made up.'),
                          (2, '(2) The Next Part (4:2-3)\n\n2Now a made-up rendering of the next verses.\n\n'
                              '2. The note on the second verse, made up.')])

    def test_loose_text_debris_paragraphs_and_trailing_verse_words(self):
        body = ('<h3>1 John 1:3</h3><p>On the third verse.</p>Loose words between two blocks, made up.<!-- a note -->'
                '<p>IO—2</p><p>[9, 10]</p>'
                '<p>The third verse’s notes go on.\nA new paragraph starts here.\nand this line runs on.</p>'
                '<h3>1 John 1:4</h3><p>On the fourth verse.</p><p>⁵ Καὶ λόγος, the made-up words of the next verse</p>'
                '<h3>1 John 1:5</h3><p>On the fifth verse.</p><p>⁶ Καὶ λόγος, a run heading a page</p>'
                '<p>The fifth verse’s notes go on.</p><p>⁷ A made-up footnote, Patr. Lat. p. 351.</p>'
                '<h3>1 John 1:6</h3><p>On the sixth verse.</p>')
        rows = self.read_pages({1: page(body)}, '1JN', '1 John', {'1 John': [10]})
        self.assertEqual([(r[2], r[3]) for r in rows], [(3, 3), (4, 4), (5, 5), (6, 10)])
        self.assertEqual(rows[0][4], 'On the third verse.\n\nLoose words between two blocks, made up.\n\n'
                                     'The third verse’s notes go on.\n\nA new paragraph starts here. and this line runs on.')
        self.assertEqual(rows[1][4], 'On the fourth verse.')  # the next verse's words at its end move on
        self.assertEqual(rows[2][4].split('\n\n'), ['⁵ Καὶ λόγος, the made-up words of the next verse', 'On the fifth verse.',
                                                    '⁶ Καὶ λόγος, a run heading a page', 'The fifth verse’s notes go on.',
                                                    '⁷ A made-up footnote, Patr. Lat. p. 351.'])

    def test_labels_moves_and_repeated_appendix(self):
        appendix = ''.join(f'<p>An appended note, part {n}. ' + 'Made-up words of the appendix. ' * 25 + '</p>' for n in (1, 2, 3))
        pages = {
            ('1TI', 1): '<h3>1 Timothy 1:1</h3><p>Chapter I\nVer. 1. A made-up comment on the greeting.</p>'
                        '<h3>1 Timothy 1:7</h3><p>Ver. 7. A made-up comment on the seventh verse.</p>'
                        '<h3>1 Timothy 1:8</h3><p>Ver. 8. A made-up comment on the eighth verse of the next chapter.</p>'
                        '<h3>1 Timothy 1:9</h3><p>Ver. 9. On the ninth.</p>',
            ('1TI', 2): '<h3>1 Timothy 2:1</h3><p>Ver. 1. On prayers, made up.</p><h3>1 Timothy 2:9</h3><p>Ver. 9. On the ninth.</p>',
            ('1TI', 3): '<h3>1 Timothy 3:1</h3><p>Ver. 1. On the office.</p>' + appendix,
            ('1TI', 4): '<h3>1 Timothy 4:1</h3><p>Ver. 1. On the latter times.</p>' + appendix,
            ('2TI', 4): '<h3>2 Timothy 4:2</h3><p>Ver. 2. On the charge.</p>'
                        '<h3>2 Timothy 4:3</h3><p>Ver. 4. And so it is also, made up.</p>'
                        '<h3>2 Timothy 4:5</h3><p>Ver. 5. Watch thou.</p>',
        }
        slug, chapters_of = si.WORKS['fairbairn-pastorals'][:2]
        counts = {'1 Timothy': [20, 15, 16, 16, 25, 21], '2 Timothy': [18, 26, 17, 22], 'Titus': [16, 15, 15]}
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp) / si.FOLDER / slug
            folder.mkdir(parents=True)
            for usfm, n in chapters_of.items():
                for c in range(1, n + 1):
                    body = pages.get((usfm, c), f'<h3>{si.USFM_NAMES[usfm]} {c}:1</h3><p>Ver. 1. A made-up comment.</p>')
                    (folder / f'{usfm}-{c}.html').write_text(page(body), encoding='utf-8')
            rows, _, _ = si.read(temp, 'fairbairn-pastorals', counts)
        by = {(r[1], r[2], r[3]): (r[4], r[5]) for r in rows}
        self.assertEqual(sorted(k[2:] + (v[0],) for k, v in by.items() if k[:2] == ('1 Timothy', 1)), [(1, 6), (7, 7), (9, 20)])
        # SermonIndex's 1 Timothy 1:8 heading stands over the comment on 2:8, as its "Ver. 8." and words show.
        self.assertEqual(sorted(k[2:] + (v[0],) for k, v in by.items() if k[:2] == ('1 Timothy', 2)), [(1, 7), (8, 8), (9, 15)])
        self.assertTrue(by[('1 Timothy', 2, 8)][1].startswith('Ver. 8. A made-up comment on the eighth verse'))
        # A heading over the comment labelled for the next verse: filed by its label.
        self.assertEqual(sorted(k[2:] + (v[0],) for k, v in by.items() if k[:2] == ('2 Timothy', 4)), [(2, 2), (4, 4), (5, 22)])
        self.assertEqual(by[('1 Timothy', 1, 1)][1], 'Chapter I\n\nVer. 1. A made-up comment on the greeting.')
        # The appendix printed after each verse it bears on is kept at its first place only.
        self.assertIn('part 3.', by[('1 Timothy', 3, 1)][1])
        self.assertEqual(by[('1 Timothy', 4, 1)][1], 'Ver. 1. On the latter times.')

    def read_pages(self, pages, usfm, book, counts, whole=False, **options):
        with tempfile.TemporaryDirectory() as temp:
            paths = []
            for n, text in pages.items():
                path = Path(temp) / f'{usfm}-{n}.html'
                path.write_text(text, encoding='utf-8')
                paths.append((n, path))
            rows, intro, chapters = si.read_work(paths, book, counts, **options)
        return (rows, intro, chapters) if whole else rows

    def test_registered(self):
        for cid in si.WORKS:
            self.assertIn(cid, library.COMMENTARIES)
            self.assertIn(cid, catalog.COMMENTARIES)
            self.assertIn('SermonIndex', library.COMMENTARIES[cid][2])
            self.assertIn('non-commercial use only', library.COMMENTARIES[cid][2])  # the pages' own footer
        self.assertIn('Frame died in 1956', library.COMMENTARIES['icc-frame-thessalonians'][2])
        self.assertTrue(set(si.DOWNLOADS) <= set(books.DOWNLOADS))
        self.assertTrue(all(url.startswith('https://sermonindex.net/commentary/') for url in si.DOWNLOADS.values()))


TEI = '''<?xml version="1.0" encoding="UTF-8"?>
<TEI xmlns="http://www.tei-c.org/ns/1.0"><text><body>
<div type="exposition" n="Joel"><head>JOEL.</head>
 <div type="argument"><p>The argument of the made-up exposition, with a long ſ.</p></div>
 <div type="chapter" n="1"><p>A chapter's opening words.</p>
  <q><bibl>Verſ. 1.</bibl><p>The first verse, quoted.</p></q>
  <q><bibl>2.</bibl><p>The second, in the same run.</p></q>
  <p>The comment on both, which runs on a bro<g ref="char:EOLhyphen"/>ken word.</p>
  <q><bibl>Ver. 4.</bibl><p>The fourth verse.</p></q><p>Its comment.</p>
  <q><bibl>Ver. 1.</bibl><p>A misprinted fifth.</p></q><p>Comment on it.</p>
 </div>
 <div type="chapter" n="2"><q><bibl>Ver. 1.</bibl><p>Chapter two.</p></q><p>Comment.</p></div>
</div></body></text></TEI>'''


TEI_MARKS = '''<?xml version="1.0" encoding="UTF-8"?>
<TEI xmlns="http://www.tei-c.org/ns/1.0"><text><body>
<div type="exposition" n="Hosea"><head>HOSEA.</head>
 <div type="chapter" n="2">
  <q><bibl>Ver. 6, 7, 8, 9.</bibl><p>Four verses quoted in one run.</p></q>
  <p>A comment on th<gap reason="illegible" extent="1 letter">
<desc>•</desc>
</gap> first two, and on fai<gap reason="illegible" extent="1 letter">
<desc>•</desc>
</gap>hfulness.</p>
  <q><bibl>Ver. 8.</bibl><p>The eighth again.</p></q><p>Its own comment.</p>
 </div>
</div></body></text></TEI>'''


class TCPTests(unittest.TestCase):
    def test_runs_of_verses_and_comments(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp) / tcp.FOLDER
            folder.mkdir()
            for i, tid in enumerate(tcp.WORKS['hutcheson-minor-prophets'][0]):
                (folder / f'{tid}.xml').write_text(TEI if i == 0 else TEI.replace('n="Joel"', 'n="Preface"'), encoding='utf-8')
            rows, intros, chapters = tcp.read(temp, 'hutcheson-minor-prophets', {'Joel': [6, 3]})
        self.assertEqual([r[1:5] for r in rows], [('Joel', 1, 1, 3), ('Joel', 1, 4, 4), ('Joel', 1, 5, 6), ('Joel', 2, 1, 3)])
        self.assertIn('broken word', rows[0][5])
        self.assertIn('The second, in the same run.', rows[0][5])
        self.assertEqual(intros['Joel'], 'The argument of the made-up exposition, with a long s.')
        self.assertEqual(chapters[('Joel', 1)], "A chapter's opening words.")

    def test_illegible_letters_and_quoted_runs(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp) / tcp.FOLDER
            folder.mkdir()
            for i, tid in enumerate(tcp.WORKS['hutcheson-minor-prophets'][0]):
                (folder / f'{tid}.xml').write_text(TEI_MARKS if i == 0 else TEI_MARKS.replace('n="Hosea"', 'n="Preface"'),
                                                   encoding='utf-8')
            rows, _, _ = tcp.read(temp, 'hutcheson-minor-prophets', {'Hosea': [11, 23]})
        # Verses quoted on past where the next comment starts end before it.
        self.assertEqual([r[1:5] for r in rows], [('Hosea', 2, 6, 7), ('Hosea', 2, 8, 23)])
        self.assertIn('A comment on th• first two, and on fai•hfulness.', rows[0][5])

    def test_registered(self):
        for cid in tcp.WORKS:
            self.assertIn(cid, library.COMMENTARIES)
            self.assertIn(cid, catalog.COMMENTARIES)
            self.assertIn('CC0', library.COMMENTARIES[cid][2])
        self.assertTrue(set(tcp.DOWNLOADS) <= set(books.DOWNLOADS))


if __name__ == '__main__':
    unittest.main()
