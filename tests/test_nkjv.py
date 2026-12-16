import json
import sqlite3
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

from server import library, media, nkjv

try:
    from test_macarthur import BOOKS  # unittest discover -s tests
except ImportError:
    from tests.test_macarthur import BOOKS

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import nkjv_pdf as pdf  # noqa: E402

# Everything below is made up, in the shape the PDF's lines and nkjv.json have; none of it is the
# study Bible's text.
REGULAR, BOLD = 'MyriadPro-Regular', 'MyriadPro-Bold'


def span(text, font=REGULAR, size=7.0, color=pdf.INK, x=0.0, width=None):
    width = len(text) * size * 0.45 if width is None else width
    return pdf.Span({'text': text, 'font': font, 'size': size, 'color': color, 'bbox': (x, 100, x + width, 107)})


def line(*spans, page=40):
    x, out = 45.0, []
    for s in spans:
        s.x0, s.x1 = x, x + (s.x1 - s.x0)
        x = s.x1
        out.append(s)
    return pdf.Line(out, page)


class Extract(unittest.TestCase):
    """The PDF reader's rules that need no PDF: a note's verses and how its lines are read."""

    def test_verses(self):
        self.assertEqual(pdf.parse_label('19:29, 30', 'Luke'), [[19, 29, 19, 30]], 'two verses side by side: one passage')
        self.assertEqual(pdf.parse_label('1:5, 8', 'Genesis'), [[1, 5, 1, 5], [1, 8, 1, 8]])
        self.assertEqual(pdf.parse_label('19:31–34', 'Luke'), [[19, 31, 19, 34]])
        self.assertEqual(pdf.parse_label('10:1—11:32', 'Genesis'), [[10, 1, 11, 32]], 'over chapters, with an em dash')
        self.assertEqual(pdf.parse_label('Psalm 67', 'Psalms'), [[67, 1, 67, 999]], 'a whole psalm')
        self.assertEqual(pdf.parse_label('5, 6', 'Jude'), [[1, 5, 1, 6]], 'verses of a one-chapter book')
        self.assertEqual(pdf.parse_label('5', 'Genesis'), [], 'a verse with no chapter in a longer book')

    def test_the_notes_face(self):
        self.assertTrue(pdf.note_font(span('words')))
        self.assertTrue(pdf.note_font(span('1:1', BOLD, color=pdf.BLUE)))
        self.assertFalse(pdf.note_font(span('a chart’s cell', 'MyriadPro-SemiCn')))
        self.assertFalse(pdf.note_font(span('Bible text', 'EspritStd-Book', 9.0)))

    def test_a_note_over_two_lines(self):
        vocab = pdf.Vocabulary()
        notes = pdf.Notes('Genesis', vocab)
        notes.line(line(span('1:2', BOLD, color=pdf.BLUE), span(' '), span('made-up words:', BOLD),
                        span(' A made-up note that')), 45)
        notes.line(line(span('runs on, with the L'), span('ord', size=5.4), span('.')), 45)
        notes.line(line(span('1:3–5', BOLD, color=pdf.BLUE), span(' Another made-up note.')), 45)
        notes.close()
        self.assertEqual([(n['label'], n['places']) for n in notes.notes], [('1:2', [[1, 2, 1, 2]]), ('1:3–5', [[1, 3, 1, 5]])])
        self.assertEqual(notes.notes[0]['blocks'], [{'t': 'p', 's': [{'t': 'made-up words:', 'y': 'b'},
                                                                     ' A made-up note that runs on, with the LORD.']}])
        self.assertEqual(notes.orphans, [])

    def test_a_one_chapter_books_verse_runs_into_its_words(self):
        notes = pdf.Notes('Jude', pdf.Vocabulary())
        notes.line(line(span('1 Made-up', BOLD, color=pdf.BLUE), span(' words in a made-up note.')), 45)
        notes.close()
        self.assertEqual(notes.notes[0]['places'], [[1, 1, 1, 1]])
        self.assertEqual(notes.notes[0]['blocks'][0]['s'][0], {'t': 'Made-up', 'y': 'b'})

    def test_a_word_focus_heading(self):
        record, body = pdf.word_focus([line(span('Madeup', 'Gotham-Bold', 8.0, pdf.WHITE)),
                                       line(span('(Gk. '), span('madeupos', 'MyriadPro-It'), span(') (3:16; Rom. 5:8)')),
                                       line(span('Strong’s #25')),
                                       line(span('A made-up meaning.', size=7.2))], pdf.Vocabulary())
        self.assertEqual((record['title'], record['language'], record['strongs']), ('Madeup', 'Greek', ['G0025']))
        self.assertEqual(record['info'], '(Gk. madeupos) (3:16; Rom. 5:8) Strong’s #25')
        self.assertEqual(len(body), 1, 'the text after the Strong’s number is the body')

    def test_a_word_focus_on_two_words(self):
        white = lambda w: line(span(w, 'Gotham-Bold', 8.0, pdf.WHITE))
        record, body = pdf.word_focus([white('Made'), line(span('(Gk. madeos) (1:1) Strong’s #1473;')), line(span('1510')),
                                       white('Other'), line(span('(Gk. otheros) (2:2) Strong’s #9')),
                                       line(span('One made-up text on both.', size=7.2))], pdf.Vocabulary())
        self.assertEqual(record['title'], 'Made; Other')
        self.assertEqual(record['strongs'], ['G1473', 'G1510', 'G0009'], 'a number on the next line is the same word’s')
        self.assertEqual([w['word'] for w in record['words']], ['Made', 'Other'])
        self.assertEqual(record['blocks'][1]['s'][0], {'t': 'Other', 'y': 'b'}, 'each line under its own word')
        self.assertEqual(len(body), 1)
        self.assertEqual(nkjv.word_title(record), 'Made (madeos); Other (otheros)')

    def test_a_heading_on_two_greek_words_ending_mid_line(self):
        record, body = pdf.word_focus([line(span('Made', 'Gotham-Bold', 8.0, pdf.WHITE)),
                                       line(span('(Gk. madeos) (1:1) Strong’s #11; (Gk.')),
                                       line(span('otheros) (2:2) Strong’s')),
                                       line(span('#12 The made-up text starts here.')),
                                       line(span('It goes on.', size=7.2))], pdf.Vocabulary())
        self.assertEqual(record['strongs'], ['G0011', 'G0012'])
        self.assertEqual(record['info'], '(Gk. madeos) (1:1) Strong’s #11; (Gk. otheros) (2:2) Strong’s #12')
        self.assertEqual([pdf.clean(l.text).strip() for l in body], ['The made-up text starts here.', 'It goes on.'])

    def test_a_hebrew_and_a_greek_number_in_one_heading(self):
        record, _ = pdf.word_focus([line(span('Made', 'Gotham-Bold', 8.0, pdf.WHITE)),
                                    line(span('(Heb. madeh) (1:1) Strong’s #21; (Gk. madeos) (2:2) Strong’s #22'))],
                                   pdf.Vocabulary())
        self.assertEqual(record['strongs'], ['H0021', 'G0022'])

    def test_a_maps_shapes_are_no_boxes(self):
        class Rect(tuple):
            width = property(lambda r: r[2] - r[0])
            height = property(lambda r: r[3] - r[1])

        class Page:
            def get_drawings(self, extended=False):
                fill = lambda rect, parts, level=2, colour=(0.5, 0.5, 0.5): {
                    'type': 'f', 'level': level, 'fill': colour, 'rect': Rect(rect), 'items': [None] * parts}
                return [{'type': 'clip', 'level': 1, 'scissor': (30, 340, 410, 640)},
                        fill((40, 350, 400, 600), 21),           # a chart's box with rounded corners, in its clip
                        fill((20, 120, 350, 230), 30),           # a lake drawn wholly outside the map's clip
                        fill((0, 90, 450, 450), 1500),           # a coastline running over the notes
                        fill((30, 20, 250, 300), 1, 0, (1.0, 1.0, 1.0))]  # a white box

        self.assertEqual(pdf.boxes(Page()), [((40, 350, 400, 600), 'other'), ((30, 20, 250, 300), 'white')])

    def test_a_list_of_numbers_each_with_its_mark(self):
        record, body = pdf.word_focus([line(span('Made', 'Gotham-Bold', 8.0, pdf.WHITE)),
                                       line(span('(Heb. madeh) (1:1) Strong’s #31; #32')),
                                       line(span('A made-up text.', size=7.2))], pdf.Vocabulary())
        self.assertEqual(record['strongs'], ['H0031', 'H0032'])
        self.assertEqual(len(body), 1, 'the heading ends at its last number')


class Load(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        (self.folder / 'NKJV').mkdir()
        para = lambda *s: {'t': 'p', 's': list(s)}
        data = {'books': [{
            'book': 'Genesis', 'pages': [36, 99],
            'intro': [{'t': 'h', 's': ['Author and Background']}, para('A made-up introduction that'), para('runs on.'),
                      para('A. A made-up part of its outline'), para('1:1—2:3')],
            'notes': [{'label': '1:1', 'places': [[1, 1, 1, 1]], 'page': 40,
                       'blocks': [para({'t': 'made-up words:', 'y': 'b'}, ' A made-up note.')]},
                      {'label': '1:31—2:3', 'places': [[1, 31, 2, 3]], 'page': 41,
                       'blocks': [para('Over two chapters, a made-up'), para('sentence over a line break.')]},
                      # A section's overview on the same page: it doesn't widen where the page is.
                      {'label': '1:1—3:24', 'places': [[1, 1, 3, 24]], 'page': 41, 'blocks': [para('A made-up overview.')]}]}],
            'articles': [{'group': 'article', 'title': 'A Made-Up Article', 'book': 'Genesis', 'page': 40,
                          'blocks': [para('As 1:1 says, and Rom. 8:28; 9:1.')]},
                         {'group': 'culture', 'title': 'A Made-Up Place', 'book': 'Genesis', 'page': 41,
                          'blocks': [para('Nothing cited.')]},
                         {'group': 'essay', 'title': 'A Made-Up Preface', 'book': None, 'page': 12,
                          'blocks': [para('Of 1:1 in no book.')]}],
            'words': [{'title': 'Madeup', 'info': '(Heb. pl. ’madeup) (3:4, 6; Ruth 1:2) Strong’s #7777', 'language': 'Hebrew',
                       'strongs': ['H7777'], 'book': 'Genesis', 'page': 40,
                       'blocks': [para('(Heb. pl. ', {'t': '’madeup', 'y': 'i'}, ') (3:4, 6; Ruth 1:2) Strong’s #7777'),
                                  para('A made-up meaning; see John 1:1.')]}]}
        (self.folder / 'NKJV' / 'nkjv.json').write_text(json.dumps(data))
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.executescript(media.SCHEMA)

    def test_every_part(self):
        self.assertEqual(nkjv.load(self.db, self.folder, lambda _: None, BOOKS), 4)
        q = lambda sql, *a: self.db.execute(sql, a).fetchall()
        self.assertEqual(q("SELECT chapter,verse,last,text FROM comments WHERE source='nkjv-notes' ORDER BY rowid"), [
            (1, 1, 1, 'made-up words: A made-up note.'),
            (1, 31, 999, 'On 1:31–2:3.\nOver two chapters, a made-up sentence over a line break.'),
            (2, 1, 3, 'On 1:31–2:3.\nOver two chapters, a made-up sentence over a line break.'),
            (1, 1, 999, 'On 1:1–3:24.\nA made-up overview.'), (2, 1, 999, 'On 1:1–3:24.\nA made-up overview.'),
            (3, 1, 24, 'On 1:1–3:24.\nA made-up overview.')])
        body = lambda rowid: json.loads(zlib.decompress(q("SELECT body FROM styled WHERE kind='comment' AND key=?", str(rowid))[0][0]))
        self.assertEqual(body(1), [{'t': 'p', 's': [{'t': 'made-up words:', 'y': 'b'}, ' A made-up note.']}])
        self.assertEqual(body(3)[0], {'t': 'p', 's': [{'t': 'On 1:31–2:3. ', 'y': 'i'}, 'Over two chapters, a made-up', ' ',
                                                      'sentence over a line break.']})
        self.assertEqual(q("SELECT text FROM intros WHERE source='nkjv-notes'"), [
            ('Author and Background\n\nA made-up introduction that runs on.\n\nA. A made-up part of its outline 1:1—2:3',)])
        self.assertEqual(q("SELECT grp FROM source_groups WHERE source='nkjv-notes'"), [('Study notes',)])
        refs = lambda title: q("SELECT r.book, r.start, r.finish, r.main FROM article_refs r JOIN articles a ON a.id=r.article "
                               "WHERE a.title=? ORDER BY r.main DESC, r.book, r.start", title)
        # On the verses printed on its page (its own), on "1:1" as its own book's, and on Romans 8:28.
        # "9:1" after "Rom. 8:28;" is Romans', in its list.
        self.assertEqual(refs('A Made-Up Article'), [('Genesis', 1001, 1001, 1), ('Romans', 8028, 8028, 0), ('Romans', 9001, 9001, 0)])
        self.assertEqual(refs('A Made-Up Place'), [('Genesis', 1031, 2003, 1)])
        self.assertEqual(refs('A Made-Up Preface'), [], 'a reference with no book in a text with none is no reference')
        # A Word Focus: its word and the word it explains, its heading's passages its own, on its Strong's number.
        self.assertEqual(q("SELECT source, title FROM articles ORDER BY id"), [
            ('nkjv-articles', 'A Made-Up Article'), ('nkjv-articles', 'A Made-Up Preface'),
            ('nkjv-culture', 'A Made-Up Place'), ('nkjv-words', 'Madeup (’madeup)')])
        self.assertEqual(refs('Madeup (’madeup)'), [('Genesis', 3004, 3004, 1), ('Genesis', 3006, 3006, 1),
                                                    ('Ruth', 1002, 1002, 1), ('John', 1001, 1001, 0)])
        self.assertEqual(q("SELECT a.title, s.strong FROM article_strongs s JOIN articles a ON a.id=s.article"),
                         [('Madeup (’madeup)', 'H7777')])
        self.assertIn('Strong’s #7777', q("SELECT text FROM articles WHERE source='nkjv-words'")[0][0])
        self.assertEqual({r[0] for r in q("SELECT id FROM sources WHERE id LIKE 'nkjv%'")},
                         {'nkjv-notes', 'nkjv-articles', 'nkjv-culture', 'nkjv-words'})

    def test_nothing_without_the_extract(self):
        self.assertEqual(nkjv.load(self.db, Path(tempfile.mkdtemp()), print, BOOKS), 0)

    def test_never_in_the_public_edition(self):
        sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
        import public_library
        self.assertIn('nkjv', public_library.NEVER)
        for source in (nkjv.NOTES, nkjv.ARTICLES, nkjv.CULTURE, nkjv.WORDS):
            self.assertFalse(public_library.classify(source, nkjv.LICENCE)[0], source)


if __name__ == '__main__':
    unittest.main()
