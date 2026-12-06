import json
import sqlite3
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

from server import ivp, library, media

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import ivp_ebook as ebook  # noqa: E402

# Everything below is made up, in the shapes the two books and ivp.json have; none of it is the
# commentary's text or Scripture.
BOOKS = [(b, n) for b, n in zip(library.BOOKS, [50, 40, 27, 36, 34, 24, 21, 4, 31, 24, 22, 25, 29, 36, 10, 13, 10, 42,
                                                   150, 31, 12, 8, 66, 52, 5, 48, 12, 14, 3, 9, 1, 4, 7, 3, 3, 3, 2, 14, 4,
                                                   28, 16, 24, 21, 28, 16, 16, 13, 6, 6, 4, 4, 5, 3, 6, 4, 3, 1, 13, 5, 5,
                                                   3, 5, 1, 1, 1, 22])]
PNG = bytes.fromhex('89504e470d0a1a0a0000000d4948445200000001000000010806000000'
                    '1f15c4890000000d49444154789c6360000002000154a24f5d0000000049454e44ae426082')


class Reading(unittest.TestCase):
    def test_transliteration_accents_join_their_letters(self):
        # SPAtlantis sets an accent as a character after its letter.
        self.assertEqual(ebook.atlantis('h@erem'), 'ḥerem')
        self.assertEqual(ebook.atlantis('h[erem'), 'ḥerem')
        self.assertEqual(ebook.atlantis('yerah[@'), 'yeraḥ')  # two marks for one dot
        self.assertEqual(ebook.atlantis('sat@an'), 'saṭan')
        self.assertEqual(ebook.atlantis('suh6arum'), 'suḫarum')
        self.assertEqual(ebook.atlantis('s\\h[r'), 'šḥr')
        self.assertEqual(ebook.atlantis(')eleph'), 'ʾeleph')
        self.assertEqual(ebook.atlantis('le(annoth'), 'leʿannoth')

    def test_verse_labels(self):
        self.assertEqual(ebook.label_places('1:28-29. Made up', 'Luke', 1)[0], [(1, 28, 1, 29)])
        self.assertEqual(ebook.label_places('14:1, 6, 17. made up.', '1 Samuel', 14)[0],
                         [(14, 1, 14, 1), (14, 6, 14, 6), (14, 17, 14, 17)])
        self.assertEqual(ebook.label_places('13:23—14:2. made up', '1 Samuel', 13)[0], [(13, 23, 14, 2)])
        # A colon misprinted as a stop is still a chapter and verse; a verse alone stays one.
        self.assertEqual(ebook.label_places('27.1. made up.', 'Isaiah', 27)[0], [(27, 1, 27, 1)])
        self.assertEqual(ebook.label_places('4. made up', 'Isaiah', 27)[0], [(27, 4, 27, 4)])
        # A one-chapter book's labels have no chapter.
        self.assertEqual(ebook.label_places('5-6. Made up', 'Philemon', None)[0], [(1, 5, 1, 6)])
        # Not a label: a run-in heading, a range that runs backwards.
        self.assertIsNone(ebook.label_places('Authorship. Made up', 'Matthew', 1)[0])
        self.assertIsNone(ebook.label_places('3:9-2. made up', 'Matthew', 3)[0])

    def test_section_ranges(self):
        self.assertEqual(ebook.section_range('18:1-11', 'John'), [18, 1, 18, 11])
        self.assertEqual(ebook.section_range('13:23—14:48', '1 Samuel'), [13, 23, 14, 48])
        self.assertEqual(ebook.section_range('1-25', 'Jude'), [1, 1, 1, 25])
        self.assertIsNone(ebook.section_range('Made Up Title', 'John'))

    def test_broken_words_join_as_the_book_spells_them(self):
        v = ebook.Vocabulary()
        v.add('made-up words and madeup words, self-control, self-control')
        self.assertEqual(v.join('ge', 'nealogies'), 'genealogies')
        self.assertEqual(v.join('self', 'control'), 'self-control')
        runs = [('A made-up ge-', '')]
        ebook.join_runs(runs, [('nealogy line', '')], v)
        self.assertEqual(runs, [('A made-up genealogy line', '')])
        runs = [('words—', '')]
        ebook.join_runs(runs, [('and more', '')], v)
        self.assertEqual(runs, [('words—and more', '')])
        # A line ending in its closing space alone, after an italic word, breaks with a space.
        runs = [('the made-up ', ''), ('word', 'i'), (' ', '')]
        ebook.join_runs(runs, [('next line', '')], v)
        self.assertEqual(runs, [('the made-up ', ''), ('word ', 'i'), ('next line', '')])

    def test_small_capitals(self):
        # The New Testament sets them in lower case; their stops belong to them.
        self.assertEqual(ebook.small_caps([('in a.d. 70 the lxx said', '')]),
                         [('in ', ''), ('A.D.', 'sc'), (' 70 the ', ''), ('LXX', 'sc'), (' said', '')])
        self.assertEqual(ebook.tidy([('century ', ''), ('B', 'sc'), ('.', ''), ('C', 'sc'), ('. Then', '')]),
                         [('century ', ''), ('B.C.', 'sc'), (' Then', '')])

    def test_starred_words_link_their_glossary_entries(self):
        terms = sorted([('nt:Made-up priests', 'Made-up priests'), ('nt:Rhetoric', 'Rhetoric'), ('nt:Law', 'Law'),
                        ('nt:Atone, atonement', 'Atone, atonement')], key=lambda t: -len(t[1]))
        blocks = [{'t': 'p', 's': ['a *made-up priest and *rhetorical ', {'t': 'flourish', 'y': 'i'},
                                   ' with *law and *atoned words, *unknown too']}]
        ebook.glossary_links(blocks, terms)
        linked = [(s['t'], s['gl']) for s in blocks[0]['s'] if isinstance(s, dict) and 'gl' in s]
        self.assertEqual(linked, [('made-up priest', 'nt:Made-up priests'), ('rhetorical', 'nt:Rhetoric'), ('law', 'nt:Law'),
                                  ('atoned', 'nt:Atone, atonement')])
        # The star goes where it links; an unknown word keeps it; styles stay.
        words = ''.join(s if isinstance(s, str) else s['t'] for s in blocks[0]['s'])
        self.assertEqual(words, 'a made-up priest and rhetorical flourish with law and atoned words, *unknown too')
        self.assertIn({'t': 'flourish', 'y': 'i'}, blocks[0]['s'])


class Loading(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.folder = Path(self.tmp.name)
        (self.folder / 'IVP' / 'pictures').mkdir(parents=True)
        (self.folder / 'IVP' / 'pictures' / 'nt-001.png').write_bytes(PNG)
        note = lambda places, words, lemma=None: {'places': places, 'label': 'x', 'lemma': lemma,
                                                  'blocks': [{'t': 'p', 's': [words, {'gl': 'nt:Made-up', 't': 'term'}]}]}
        data = {
            'volumes': {},
            'books': [
                {'book': 'John', 'volume': 'nt', 'intro': [{'t': 'p', 's': [{'t': 'Made up.', 'y': 'b'}, ' An introduction.']}],
                 'sections': [
                     {'range': [18, 1, 18, 11], 'title': 'Made-Up Section', 'intro': [{'t': 'p', 's': ['Opening words.']}],
                      'notes': [note([[18, 1, 18, 2]], 'First note '), note([[18, 3, 18, 3]], 'Second note ')]},
                     {'range': [18, 12, 19, 3], 'title': 'Over Two Chapters', 'intro': [],
                      'notes': [note([[18, 12, 18, 12], [18, 15, 18, 15]], 'Listed verses ')]},
                 ]},
                {'book': 'Genesis', 'volume': 'ot', 'intro': [],
                 'sections': [{'range': [1, 1, 2, 3], 'title': 'Made Up', 'intro': [],
                               'notes': [note([[1, 1, 1, 1]], 'A note ', lemma=['made-up lemma.'])]}]},
            ],
            'essays': [{'title': 'Made-Up Essay', 'volume': 'nt', 'books': ['John'], 'blocks': [{'t': 'p', 's': ['See Jn 3:16.']}]}],
            'sidebars': [{'title': 'THE MADE-UP SIDEBAR OF KING III', 'volume': 'ot', 'book': 'Genesis', 'at': [1, 1, 2, 3],
                          'blocks': [{'t': 'p', 's': ['Boxed words.']}]}],
            'glossary': [{'term': 'Made-up', 'key': 'nt:Made-up', 'volume': 'nt', 'blocks': [{'t': 'p', 's': ['Its meaning.']}]}],
            'pictures': [{'title': 'Made-Up Map', 'file': 'pictures/nt-001.png', 'volume': 'nt', 'page': 1,
                          'places': [['Acts', 13, 14]]}],
        }
        (self.folder / 'IVP' / 'ivp.json').write_text(json.dumps(data))
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.executescript(media.SCHEMA)

    def tearDown(self):
        self.tmp.cleanup()

    def styled(self, kind, key):
        row = self.db.execute('SELECT body FROM styled WHERE kind=? AND key=?', (kind, key)).fetchone()
        return json.loads(zlib.decompress(row[0])) if row else None

    def test_every_part(self):
        logged = []
        self.assertEqual(ivp.load(self.db, self.folder, logged.append, BOOKS), 4)
        q = lambda sql, *a: self.db.execute(sql, a).fetchall()
        rows = q("SELECT rowid,book,chapter,verse,last,text FROM comments WHERE source='ivp' ORDER BY book,chapter,verse,last DESC")
        self.assertEqual([r[1:5] for r in rows],
                         [('Genesis', 1, 1, 1), ('John', 18, 1, 11), ('John', 18, 1, 2), ('John', 18, 3, 3),
                          ('John', 18, 12, 12), ('John', 18, 15, 15)])
        by = {r[1:5]: r for r in rows}
        # A section with opening paragraphs is a row on its whole passage, its heading first.
        section = by[('John', 18, 1, 11)]
        self.assertEqual(section[5], '18:1-11 Made-Up Section\n\nOpening words.')
        self.assertEqual(self.styled('comment', str(section[0]))[0], {'t': 'h', 'm': '18:1-11', 's': ['Made-Up Section']})
        # A section without them heads its first note (styled only; the note's words stay its own).
        first = by[('John', 18, 12, 12)]
        self.assertEqual(first[5], 'Listed verses term')
        blocks = self.styled('comment', str(first[0]))
        self.assertEqual(blocks[0], {'t': 'h', 'm': '18:12—19:3', 's': ['Over Two Chapters']})
        self.assertEqual(blocks[1]['s'][-1], {'gl': 'nt:Made-up', 't': 'term'})
        # The second listed verse has the note too, without the heading.
        self.assertEqual(self.styled('comment', str(by[('John', 18, 15, 15)][0]))[0]['t'], 'p')
        # The Old Testament's lemma runs into the note, bold.
        genesis = by[('Genesis', 1, 1, 1)]
        self.assertEqual(genesis[5], 'made-up lemma. A note term')
        self.assertEqual(self.styled('comment', str(genesis[0]))[1]['s'][:2], [{'t': 'made-up lemma.', 'y': 'b'}, ' '])
        # The book's introduction, styled and plain.
        self.assertEqual(q("SELECT text FROM intros WHERE source='ivp' AND book='John'"), [('Made up. An introduction.',)])
        self.assertEqual(self.styled('intro', 'ivp|John')[0]['s'][0], {'t': 'Made up.', 'y': 'b'})
        # Essays and sidebars: the sidebar's title in title case, on the passage it's printed beside.
        arts = q("SELECT a.title,r.book,r.start,r.finish,r.main FROM articles a LEFT JOIN article_refs r ON r.article=a.id "
                 "WHERE a.source='ivp-articles' ORDER BY a.id")
        self.assertEqual(arts, [('Made-Up Essay', 'John', 3016, 3016, 0), ('The Made-Up Sidebar of King III', 'Genesis', 1001, 2003, 1)])
        # The glossary, by its key.
        self.assertEqual(q("SELECT title,key,text FROM articles WHERE source='ivp-glossary'"), [('Made-up', 'nt:Made-up', 'Its meaning.')])
        # The map, on the chapters it draws.
        self.assertEqual(q("SELECT r.book,r.start,r.finish FROM pictures p JOIN picture_refs r ON r.picture=p.id WHERE p.source='ivp-maps'"),
                         [('Acts', 13001, 14999)])
        self.assertEqual({r[0] for r in q("SELECT id FROM sources WHERE id LIKE 'ivp%'")}, {'ivp', 'ivp-articles', 'ivp-glossary', 'ivp-maps'})
        self.assertEqual(q("SELECT grp FROM source_groups WHERE source='ivp'"), [('Study notes',)])

    def test_nothing_without_the_extraction(self):
        (self.folder / 'IVP' / 'ivp.json').unlink()
        self.assertEqual(ivp.load(self.db, self.folder, lambda _: None, BOOKS), 0)

    def test_title_case(self):
        self.assertEqual(ivp.title_case('THE WESTERN CAMPAIGNS OF TIGLATH-PILESER III, 734-732'),
                         'The Western Campaigns of Tiglath-Pileser III, 734-732')
        self.assertEqual(ivp.title_case('SENNACHERIB’S INSCRIPTIONS'), 'Sennacherib’s Inscriptions')


if __name__ == '__main__':
    unittest.main()
