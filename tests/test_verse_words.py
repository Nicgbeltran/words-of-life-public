import io
import json
import math
import sqlite3
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

from server import bsb, library, verse_words
from test_septuagint_bsb import TSV_HEADER, tsv_row

# A made-up library: none of it is Scripture or any commentary's text. 500 filler verses (one word
# each, in all of them, so far too common) give the Bible-wide counts something to be rare against.
FILLER = [('Leviticus', c, v, 1, 'Hebrew', 'מִלָּה', 'N-ms', 'H8888', 'filler') for c in range(1, 21) for v in range(1, 26)]
# A word in 20 verses (8 filler, all 12 of Psalms 1): repeated around every verse there, but in more
# than 2% of the 519 verses.
COMMON = [('Leviticus', 1, v, 2, 'Hebrew', 'דָּבָר', 'N-ms', 'H9002', 'thing') for v in range(1, 9)]
# A Greek word in 13 of the 519 verses (12 filler, John 1:1): too common for the commentators' rule
# too, though every word study names it.
COMMON_GREEK = [('Leviticus', 2, v, 2, 'Greek', 'θεὸς', 'N-NMS', 'G2316', 'God') for v in range(1, 13)]


def psalm_one():
    rows = []
    for v in range(1, 13):
        rows.append(('Psalms', 1, v, 9, 'Hebrew', 'דָּבָר', 'N-ms', 'H9002', 'thing'))
    for v in range(2, 6):
        # Each of these ties with the key word (same verses, same count) and comes first, so any
        # filter that let one through would show.
        rows += [('Psalms', 1, v, 1, 'Hebrew', 'בַּל', 'Adv-NegPrt', 'H9010', 'not'),
                 ('Psalms', 1, v, 2, 'Hebrew', 'אַל', 'Adv', 'H0408', 'do not'),
                 ('Psalms', 1, v, 3, 'Hebrew', 'הָיָה', 'Conj-w | V-Qal-Perf-3ms', 'H1961', 'and it was'),
                 ('Psalms', 1, v, 4, 'Hebrew', 'שָׁמִיר', 'Prep-l | N-proper-ms', 'H9003', 'to Shamir'),
                 ('Psalms', 1, v, 5, 'Hebrew', 'נֵרוֹ', 'Prep-b | N-msc | 3ms', 'H9001', '[by] his lamp')]
    # Once more in the next verse only: one nearby verse isn't enough.
    rows += [('Psalms', 1, 7, 1, 'Hebrew', 'סַהַר', 'N-ms', 'H9004', 'moon'),
             ('Psalms', 1, 8, 1, 'Hebrew', 'סַהַר', 'N-ms', 'H9004', 'moon')]
    # Repeated, but in the next chapter.
    rows += [('Psalms', 1, 12, 1, 'Hebrew', 'הַר', 'N-ms', 'H9006', 'mountain'),
             ('Psalms', 2, 1, 1, 'Hebrew', 'הַר', 'N-ms', 'H9006', 'mountain'),
             ('Psalms', 2, 2, 1, 'Hebrew', 'הַר', 'N-ms', 'H9006', 'mountain')]
    return rows


JOHN = [
    ('John', 1, 1, 1, 'Greek', 'Ἐν', 'Prep', 'G1722', 'In'),
    ('John', 1, 1, 2, 'Greek', 'ἀρχῇ', 'N-DFS', 'G0746', '[the] beginning'),
    ('John', 1, 1, 3, 'Greek', 'ἐστίν', 'V-PIA-3S', 'G1510', 'is'),
    ('John', 1, 1, 4, 'Greek', 'οὐχί', 'Adv', 'G3780', 'not'),
    ('John', 1, 1, 5, 'Greek', 'Σαμίρ', 'N-NMS', 'G9100', 'Samir'),
    ('John', 1, 1, 6, 'Greek', 'φῶς', 'N-NNS', 'G5457', 'light'),
    ('John', 1, 1, 7, 'Greek', 'λόγος', 'N-NMS', 'G3056', 'the Word'),
    ('John', 1, 1, 8, 'Greek', 'Θεοῦ', 'N-GMS', 'G2316', 'of God'),
    ('John', 1, 2, 1, 'Greek', 'ζωὴν', 'N-AFS', 'G2222', 'life'),
    ('John', 1, 2, 2, 'Greek', 'σκοτίαν', 'N-AFS', 'G4653', '[the] darkness'),
    ('John', 1, 3, 1, 'Greek', 'ζωὴ', 'N-NFS', 'G2222', 'life'),
    ('John', 1, 3, 2, 'Greek', 'κόσμος', 'N-NMS', 'G2889', 'world'),
    ('John', 1, 4, 1, 'Greek', 'ζωὴ', 'N-NFS', 'G2222', 'life'),
    ('John', 1, 4, 2, 'Greek', 'κόσμον', 'N-AMS', 'G2889', 'world'),
    ('John', 1, 5, 1, 'Greek', 'ζωῆς', 'N-GFS', 'G2222', 'of life'),
    ('John', 1, 5, 2, 'Greek', 'λόγου', 'N-GMS', 'G3056', 'word'),
]
# Made-up notes. John 1:1: every source names the stop words, the name and the three-letter φῶς;
# three name λόγος (Robertson's without accents, capitalised); two name ἀρχῇ, and a commentary that
# isn't a word study (Henry) names both. John 1:2: three name both words. John 1:4: two only.
COMMENTS = [
    ('vincent', 'John', 1, 1, 1, 'On ἐστίν, οὐχί, Σαμίρ, φῶς, θεοῦ: the λόγος ἐν ἀρχῇ.'),
    ('robertson', 'John', 1, 1, 1, 'Was (εστιν). Not (ουχι). Samir (Σαμιρ). Light (φως). Of God (θεου). The Word (Λογος).'),
    ('alford', 'John', 1, 1, 1, 'ἐστίν … οὐχί … Σαμίρ … φῶς … τοῦ θεοῦ … ὁ λόγος'),
    ('meyer', 'John', 1, 1, 1, 'ἐστίν] οὐχί] Σαμίρ] φῶς] θεοῦ] ἀρχῇ]'),
    ('henry', 'John', 1, 1, 1, 'λόγος, ἀρχῇ'),
    ('vincent', 'John', 1, 2, 2, 'ζωὴν and σκοτίαν'),
    ('robertson', 'John', 1, 2, 2, 'ζωην, σκοτιαν'),
    ('bengel', 'John', 1, 2, 2, 'ζωὴνσκοτίαν'),
    ('vincent', 'John', 1, 4, 4, 'κόσμον'),
    ('meyer', 'John', 1, 4, 4, 'τὸν κόσμον'),
]
TOTAL = 519  # 500 filler verses, Psalms 1 (12) and 2 (2), John 1 (5)


def make_library(home):
    db = sqlite3.connect(Path(home) / 'library.sqlite3')
    db.executescript(library.SCHEMA)
    db.executescript(bsb.SCHEMA)
    rows = FILLER + COMMON + COMMON_GREEK + psalm_one() + JOHN
    db.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,0,?,?,\'\',?,?,?,\'\')',
                   [(b, c, v, p, lang, orig, parsing, strong, english) for b, c, v, p, lang, orig, parsing, strong, english in rows])
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', COMMENTS)
    db.executemany('INSERT INTO lexicon VALUES(?,?,?,?)', [
        ('dodson', 'G9100', 'Σαμίρ', 'Prop.n. Samir'),
        ('dodson', 'G4653', 'σκοτία, ας, ἡ', 'n.f. darkness, gloom'),
        ('dodson', 'G3056', 'λόγος, ου, ὁ', 'n.m. a word, speech')])
    db.executemany('INSERT INTO senses VALUES(?,?,?,?,\'\',\'[]\',\'\',?,\'\',?,0)', [
        ('G3056', 'G', 'λόγος', 0, json.dumps(['statement', 'saying']), json.dumps([['Acts', 1, 1]])),
        ('G3056', 'G', 'λόγος', 1, json.dumps(['to speak of', 'Word']), json.dumps([['John', 1, 1]])),
        ('H9001', 'H', 'נֵר', 0, json.dumps(['light', 'lamp']), json.dumps([]))])
    db.execute("INSERT INTO sources VALUES('vincent','commentary','Made-up word studies','V','none',1,0)")
    db.commit()
    db.close()


class VerseWordsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.home = Path(self.temp.name)
        make_library(self.home)
        with redirect_stdout(io.StringIO()) as out:
            self.made = verse_words.main(['--data-home', str(self.home)])
        self.out = out.getvalue()
        self.db = sqlite3.connect(self.home / 'library.sqlite3')
        self.db.row_factory = sqlite3.Row

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def row(self, book, chapter, verse):
        r = self.db.execute('SELECT * FROM verse_words WHERE book=? AND chapter=? AND verse=?', (book, chapter, verse)).fetchone()
        return dict(r) if r else None

    def test_the_commentators_word(self):
        # λόγος: three word studies; ἀρχῇ two (Henry isn't one); the stop words, the name and φῶς
        # (three letters) don't count however many name them.
        self.assertEqual(self.row('John', 1, 1), {
            'book': 'John', 'chapter': 1, 'verse': 1, 'strong': 'G3056', 'original': 'λόγος', 'position': 7,
            'english': 'the Word', 'gloss': 'Word', 'why': 'commentators', 'agree': 3,
            'score': round(3 * math.log(TOTAL / 2), 2)})

    def test_a_tie_goes_to_the_rarer_word(self):
        found = self.row('John', 1, 2)
        self.assertEqual((found['strong'], found['english'], found['gloss'], found['agree']),
                         ('G4653', 'the darkness', 'darkness', 3))  # Dodson's gloss: no UBS meaning here

    def test_fewer_than_three_commentaries_fall_to_the_key_word(self):
        found = self.row('John', 1, 4)
        self.assertEqual((found['strong'], found['why'], found['agree'], found['score']),
                         ('G2222', 'keyword', 0, round(3 * math.log(TOTAL / 4), 2)))

    def test_the_passages_key_word(self):
        # In verses 2-5 of Psalms 1, so three nearby verses for each; the common word is around
        # every verse but in 20 of 519.
        for verse in range(2, 6):
            self.assertEqual(self.row('Psalms', 1, verse), {
                'book': 'Psalms', 'chapter': 1, 'verse': verse, 'strong': 'H9001', 'original': 'נֵרוֹ', 'position': 5,
                'english': 'by his lamp', 'gloss': 'lamp', 'why': 'keyword', 'agree': 0,
                'score': round(3 * math.log(TOTAL / 4), 2)})

    def test_a_word_too_common_for_the_key_word_is_too_common_for_the_commentators(self):
        # θεοῦ: four word studies name it in John 1:1 (λόγος has three), but it's in 13 of 519 verses.
        self.assertEqual(self.row('John', 1, 1)['strong'], 'G3056')
        entries = [(s, verse_words.fold(t)) for s, _b, _c, _v, _l, t in COMMENTS[:4]]
        words = [verse_words.Word(*r) for r in JOHN if r[2] == 1 and r[7] in ('G2316', 'G3056')]
        freq = {'G2316': 13, 'G3056': 2}
        self.assertEqual(verse_words.commentators(words, entries, freq, TOTAL)[0].strong, 'G3056')
        self.assertEqual(verse_words.commentators(words, entries, freq, 10_000)[0].strong, 'G2316')  # 0.13%: not common

    def test_negatives_names_and_common_verbs_are_never_picked(self):
        picked = {r[0] for r in self.db.execute('SELECT strong FROM verse_words')}
        self.assertFalse(picked & {'H9010', 'H0408', 'H1961', 'H9003', 'H9002', 'G1510', 'G3780', 'G9100', 'G5457', 'G2316'})
        word = lambda *r: verse_words.Word('Psalms', 1, 2, 1, *r, 'x')
        names = {'G9100'}
        self.assertFalse(verse_words.content(word('Hebrew', 'בַּל', 'Conj-w | Adv-NegPrt', 'H9010'), names))
        self.assertFalse(verse_words.content(word('Hebrew', 'שָׁמִיר', 'Prep-l | N-proper-ms', 'H9003'), names))
        self.assertFalse(verse_words.content(word('Greek', 'Σαμίρ', 'N-NMS', 'G9100'), names))
        self.assertFalse(verse_words.content(word('Greek', 'ἐστίν', 'V-PIA-3S', 'G1510'), names))
        self.assertFalse(verse_words.content(word('Greek', 'ὁ', 'Art-NMS', 'G3588'), names))
        self.assertTrue(verse_words.content(word('Hebrew', 'נֵרוֹ', 'Prep-b | N-msc | 3ms', 'H9001'), names))
        self.assertTrue(verse_words.content(word('Greek', 'ταχέως', 'Adv', 'G5030'), names))

    def test_otherwise_nothing(self):
        # Psalms 1:1 has only the common word, 1:7 and 1:8 repeat a word in one verse only, 1:12's
        # word repeats in the next chapter; the filler is everywhere.
        for ref in [('Psalms', 1, 1), ('Psalms', 1, 7), ('Psalms', 1, 8), ('Psalms', 1, 12), ('Psalms', 2, 1), ('Leviticus', 1, 1)]:
            self.assertIsNone(self.row(*ref), ref)
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM verse_words').fetchone()[0], 9)  # John 1:1-5, Psalms 1:2-5

    def test_greek_names_from_the_lexicon(self):
        words = [verse_words.Word('John', 1, v, 1, 'Greek', f, 'N-NMS', s, 'x')
                 for v, f, s in [(1, 'Κηφᾶς', 'G9200'), (2, 'Κηφᾶ', 'G9200'), (3, 'Ἄλφα', 'G9201'), (4, 'ἄλφα', 'G9201')]]
        names = verse_words.greek_names(self.db, words)
        self.assertIn('G9100', names)       # Dodson's headword has a capital
        self.assertNotIn('G4653', names)    # Dodson's doesn't
        self.assertIn('G9200', names)       # in no lexicon, and always written with a capital
        self.assertNotIn('G9201', names)    # in no lexicon, once without
        self.assertIn('G5547', names)       # Christ

    def test_refresh_replaces_only_its_table(self):
        self.assertIn('9 verses (2 by the commentators, 7 by the passage’s key word)', self.out)
        before = self.db.execute('SELECT * FROM verse_words ORDER BY book, chapter, verse').fetchall()
        with redirect_stdout(io.StringIO()):
            self.assertEqual(verse_words.refresh(self.home, print), 9)
        self.assertEqual(self.db.execute('SELECT * FROM verse_words ORDER BY book, chapter, verse').fetchall(), before)
        self.assertEqual([r[0] for r in self.db.execute('SELECT id FROM sources')], ['vincent'])  # not a source
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM bsb_words').fetchone()[0],
                         500 + 8 + 12 + len(psalm_one()) + len(JOHN))
        with self.assertRaises(FileNotFoundError):
            verse_words.refresh(self.home / 'missing')

    def test_the_text_helpers(self):
        self.assertEqual(verse_words.fold('Οἴδαμεν δὲ, (πάντα)'), 'οιδαμεν δε παντα')
        self.assertEqual(verse_words.head('Conj-w | V-Qal-ConsecImperf-3ms'), ('V-Qal-ConsecImperf-3ms', 'V'))
        self.assertEqual(verse_words.head('Prep-b, Art | N-ms'), ('N-ms', 'N'))
        self.assertEqual(verse_words.head('Prep | 1cs, Pn'), ('Prep', 'Prep'))
        self.assertEqual(verse_words.clean('[His] {own} purpose'), 'His own purpose')
        self.assertIsNone(verse_words.clean('vvv'))
        self.assertEqual(verse_words.dodson_gloss('n.f. & n.m. God, a god'), 'God')
        self.assertEqual(verse_words.dodson_gloss('Adj first, before'), 'first')
        self.assertEqual(verse_words.bdb_gloss('שַׁ֫עַר₃₇₃ noun masculine 2Sam 18:24 (feminine Isa 14:31) gate; — absolute'), 'gate')
        self.assertEqual(verse_words.bdb_gloss('יָלַד₄₉₇ verb bear, bring forth (Late Hebrew id.)'), 'bear')
        self.assertIsNone(verse_words.bdb_gloss('II. רמם (√ of following; compare Arabic).'))


class LibraryBuildTests(unittest.TestCase):
    def test_a_library_build_makes_the_table(self):
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp) / 'open' / 'BSB'
            folder.mkdir(parents=True)
            rows = ['\t'.join(TSV_HEADER),
                    tsv_row(1, 'Greek', 'λόγος', 'logos', 'N-NMS', '3056', 'John 1:1', 'Word'),
                    tsv_row(1, 'Greek', 'λόγου', 'logou', 'N-GMS', '3056', 'John 1:2', 'word')]
            (folder / 'bsb_tables.tsv').write_text('\n'.join(rows) + '\n')
            home = Path(temp) / 'data'
            with redirect_stdout(io.StringIO()) as out:
                library.load(home, folder.parent, print)
            self.assertIn('The word each verse turns on: 0 verses', out.getvalue())
            db = sqlite3.connect(home / 'library.sqlite3')
            self.assertEqual(db.execute('SELECT COUNT(*) FROM verse_words').fetchone()[0], 0)
            self.assertFalse(db.execute("SELECT 1 FROM sources WHERE kind NOT IN ('alignment')").fetchone())
            db.close()


if __name__ == '__main__':
    unittest.main()
