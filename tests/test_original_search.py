import io
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path

from server import original_search as o
from server.nasb_align import verse_hash

ROOT = Path(__file__).resolve().parents[1]
CASES = json.loads((ROOT / 'tests' / 'original-search-cases.json').read_text())['cases']

# Made-up words, glosses and verses (none of them Scripture): a heron that wades in Greek, a pond
# that splashes in Hebrew, and an Aramaic splash in Daniel.
LEXICON = [
    ('G9001', 'ἐρωδιός', 'erōdios', 'G:N-M', 'heron'),
    ('G9002', 'βαδίζω', 'badizō', 'G:V', 'to wade'),
    ('G9002A', 'βαδίζω', 'badizō', 'G:V', 'to wade across'),
    ('H9003A', 'אֲגַם', 'a.gam', 'H:N-M', 'pond'),
    ('H9004', 'שָׁכַשׁ', 'sha.khash', 'H:V', 'to splash'),
]
WORDS = [
    ('Genesis', 1, 2, 1, 'H', 'אֲגַם', 'a.gam', 'pond', 'H9003A', 'HNcmsa'),
    ('Genesis', 1, 2, 2, 'H', 'שָׁכַשׁ', 'sha.khash', 'he splashed', 'H9004', 'HVqp3ms'),
    ('Genesis', 1, 3, 1, 'H', 'וַיִּשְׁכֹּשׁ', 'vai.yish.kosh', 'and he splashed', 'H9004', 'Hc/Vqw3ms'),
    ('Genesis', 1, 3, 2, 'H', 'בַּאֲגַם', 'ba.a.gam', 'in the pond', 'H9003A', 'HRd/Ncmsa'),
    ('Psalms', 3, 0, 1, 'H', 'אֲגַם', 'a.gam', 'pond', 'H9003A', 'HNcmsa'),
    ('Daniel', 2, 4, 1, 'H', 'שְׁכַשׁ', 'she.khash', 'he splashed', 'H9004', 'AVqp3ms'),
    ('John', 1, 1, 1, 'G', 'ὁ', 'ho', 'the', 'G3588', 'T-NSM'),
    ('John', 1, 1, 2, 'G', 'ἐρωδιὸς', 'erōdios', 'heron', 'G9001', 'N-NSM'),
    ('John', 1, 1, 3, 'G', 'ἐβάδισεν', 'ebadisen', 'waded', 'G9002', 'V-AAI-3S'),
    ('John', 1, 2, 1, 'G', 'βαδίσατε', 'badisate', 'wade', 'G9002', 'V-AAM-2P'),
    ('John', 1, 2, 2, 'G', 'βάδιζε', 'badize', 'keep wading', 'G9002A', 'V-PAM-2S'),
    ('Romans', 2, 5, 1, 'G', 'βαδίσας', 'badisas', 'having waded', 'G9002', 'V-AAP-NSM'),
    ('Romans', 2, 5, 2, 'G', 'ἐρωδιοῦ', 'erōdiou', 'of a heron', 'G9001', 'N-GSM'),
    ('Romans', 2, 6, 1, 'G', 'βαδίσατε', 'badisate', 'wade', 'G9002', 'V-AAM-2P'),
    ('Romans', 2, 6, 2, 'G', 'οὐ', 'ou', 'not', 'G3756', 'PRT-N'),
]
NASB = {('John', 1, 1): 'The heron waded.', ('John', 1, 2): 'Wade, and keep wading.', ('Romans', 2, 5): 'Having waded, a heron rested.',
        ('Romans', 2, 6): 'Wade not.', ('Genesis', 1, 2): 'The pond, he splashed it.'}
LINKS = {('John', 1, 1): [(1, 2), (2, 3)], ('John', 1, 2): [(0, 1), (2, 2), (3, 2)], ('Romans', 2, 5): [(0, 1), (1, 1), (3, 2)],
         ('Romans', 2, 6): [(0, 1)]}


def make_home(folder, changed=()):
    home = Path(folder)
    w = sqlite3.connect(home / 'wordstudy.sqlite3')
    w.executescript('''CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT,
        original TEXT, translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
        CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);''')
    w.executemany('INSERT INTO words VALUES(?,?,?,?,?,?,?,?,?,?)', WORDS)
    w.executemany("INSERT INTO lexicon VALUES(?,?,?,?,?,'')", LEXICON)
    w.commit()
    w.close()
    a = sqlite3.connect(home / 'nasb_align.sqlite3')
    a.executescript('''CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
        CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER, PRIMARY KEY(verse, word)) WITHOUT ROWID;''')
    for n, (place, links) in enumerate(LINKS.items(), 1):
        a.execute('INSERT INTO verses VALUES(?,?,?,?,?,?)', (n, *place, len(NASB[place].split()), verse_hash(NASB[place])))
        a.executemany('INSERT INTO links VALUES(?,?,?,?,0)', [(n, word, position, '') for word, position in links])
    a.commit()
    a.close()
    study = sqlite3.connect(':memory:')
    study.execute('CREATE TABLE verses(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, missing INTEGER)')
    study.executemany("INSERT INTO verses VALUES('NASB95',?,?,?,?,0)",
                      [(*place, text + (' Changed.' if place in changed else '')) for place, text in NASB.items()])
    return home, study


class QueryTests(unittest.TestCase):
    def test_the_shared_cases_read_as_the_apps_read_them(self):
        # native/Tests/OriginalSearchTests.swift reads the same file.
        self.assertGreater(len(CASES), 100)
        for case in CASES:
            with self.subTest(query=case['query']):
                if 'error' in case:
                    with self.assertRaises(o.QueryError) as caught:
                        o.parse(case['query'])
                    self.assertEqual(str(caught.exception), case['error'])
                elif 'parsed' in case:
                    self.assertEqual(o.canonical(o.parse(case['query'])), case['parsed'])
                if 'looks' in case:
                    self.assertEqual(o.looks_original(case['query']), case['looks'])

    def test_words_fold_accents_points_and_final_letters(self):
        self.assertEqual(o.fold('ἀγαπάω'), 'αγαπαω')
        self.assertEqual(o.fold('λόγος'), 'λογοσ')
        self.assertEqual(o.fold('חֶ֫סֶד'), 'חסד')
        self.assertEqual(o.fold('חַסְדְּךָ֗'), 'חסדכ')
        self.assertEqual(o.fold('che.sed'), 'chesed')
        self.assertEqual(o.fold('agapaō'), 'agapao')
        self.assertEqual(o.loose('hesed'), o.loose('che.sed'))
        self.assertEqual(o.loose('khesed'), o.loose('chesed'))

    def test_codes_match_their_parsings(self):
        aorist_imperative = o.parse('aorist imperative')
        for code, yes in [('V-AAM-2P', True), ('V-2AAM-2S', True), ('V-ADM-2P', True), ('V-PAM-2S', False), ('V-AAI-3S', False),
                          ('N-NSM', False)]:
            self.assertEqual(o.code_matches(aorist_imperative, 'G', code), yes, code)
        second = o.parse('second aorist')
        self.assertTrue(o.code_matches(second, 'G', 'V-2AAI-3S'))
        self.assertFalse(o.code_matches(second, 'G', 'V-AAI-3S'))
        passive = o.parse('perfect passive participle')
        self.assertTrue(o.code_matches(passive, 'G', 'V-RPP-ASF'))
        self.assertTrue(o.code_matches(passive, 'G', 'V-REP-NPM'), 'middle or passive counts as passive')
        self.assertFalse(o.code_matches(passive, 'G', 'V-RAP-NSM'))
        self.assertTrue(o.code_matches(o.parse('negative'), 'G', 'PRT-N'))
        self.assertFalse(o.code_matches(o.parse('nominative'), 'G', 'PRT-N'), 'PRT-N is a negative particle, not a case')
        self.assertTrue(o.code_matches(o.parse('demonstrative'), 'G', 'CONJ + G1565=D-NSM'), 'a crasis is both its words')
        self.assertTrue(o.code_matches(o.parse('proper noun'), 'G', 'N-NSM-P'))
        self.assertTrue(o.code_matches(o.parse('proper noun'), 'G', 'N-PRI'))
        self.assertTrue(o.code_matches(o.parse('proper noun'), 'H', 'HNpm'))
        qal_perfect = o.parse('qal perfect 3ms')
        self.assertTrue(o.code_matches(qal_perfect, 'H', 'HVqp3ms'))
        self.assertTrue(o.code_matches(qal_perfect, 'H', 'Hc/Vqq3ms'), 'the consecutive perfect is a perfect')
        self.assertFalse(o.code_matches(qal_perfect, 'H', 'AVqp3ms'), 'Aramaic q is peal, not qal')
        self.assertFalse(o.code_matches(qal_perfect, 'H', 'HVqp3fs'))
        self.assertTrue(o.code_matches(o.parse('peal perfect'), 'H', 'AVqp3ms'))
        self.assertTrue(o.code_matches(o.parse('Vqp3ms'), 'H', 'AVqp3ms'), 'a bare code is Hebrew or Aramaic')
        self.assertTrue(o.code_matches(o.parse('wayyiqtol'), 'H', 'Hc/Vqw3ms'))
        self.assertTrue(o.code_matches(o.parse('construct'), 'H', 'HR/Ncmsc'))
        self.assertTrue(o.code_matches(o.parse('HR/Ncmsc'), 'H', 'HR/Ncmsc'))
        self.assertFalse(o.code_matches(o.parse('HR/Ncmsc'), 'H', 'HNcmsc'))
        self.assertTrue(o.code_matches(o.parse('suffix 2ms'), 'H', 'HNcmsc/Sp2ms'))
        self.assertTrue(o.code_matches(o.parse('common'), 'H', 'HVqp3cp'), 'c and b are both common')
        self.assertFalse(o.code_matches(o.parse('aorist imperative'), 'H', 'HVqv2ms'), 'aorist is never Hebrew')


class SearchTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.home, self.study = make_home(self.temp.name)

    def tearDown(self):
        self.study.close()
        self.temp.cleanup()

    def search(self, text, **kw):
        return o.search(self.home, text, study=self.study, **kw)

    def test_every_use_with_books_forms_words_and_linked_english(self):
        r = self.search('G9002')
        self.assertEqual((r['total'], r['verses']), (5, 4))
        self.assertEqual([(b['book'], b['count']) for b in r['by_book']], [('John', 3), ('Romans', 2)])
        self.assertEqual([(w['strong'], w['lemma'], w['count']) for w in r['lemmas']], [('G9002', 'βαδίζω', 4), ('G9002A', 'βαδίζω', 1)])
        self.assertEqual([(f['spelling'], f['grammar'], f['count']) for f in r['forms']][0], ('βαδίσατε', 'V-AAM-2P', 2))
        first = r['page'][0]
        self.assertEqual((first['book'], first['chapter'], first['verse']), ('John', 1, 1))
        self.assertEqual(first['hits'][0]['nasb'], ['waded'])
        self.assertEqual(first['hits'][0]['nasb_words'], [2])
        self.assertEqual(r['page'][1]['hits'][1]['nasb'], ['keep', 'wading'], 'two NASB95 words for one Greek word')

    def test_parsing_books_and_languages_together(self):
        r = self.search('aorist imperative in NT')
        self.assertEqual([(v['book'], v['verse']) for v in r['page']], [('John', 2), ('Romans', 6)])
        r = self.search('G9002 aorist in Rom-Gal')
        self.assertEqual(r['total'], 2)
        self.assertEqual(self.search('qal perfect')['total'], 1, 'the Aramaic peal in Daniel is not a qal')
        self.assertEqual(self.search('Vqp3ms')['total'], 2, 'a bare code takes in the Aramaic')
        self.assertEqual(self.search('imperative')['total'], 3)
        self.assertEqual(self.search('noun')['total'], 5)

    def test_filters_narrow_the_list_and_keep_the_other_counts(self):
        r = self.search('G9002', book='Romans')
        self.assertEqual((r['total'], [v['book'] for v in r['page']]), (2, ['Romans', 'Romans']))
        self.assertEqual(len(r['by_book']), 2, 'the books chart stays whole while one is chosen')
        r = self.search('G9002', form='G9002 V-AAM-2P')
        self.assertEqual(r['total'], 2)
        self.assertEqual(len(r['forms']), 4, 'the forms stay whole while one is chosen')
        r = self.search('G9002', strong_='G9002A')
        self.assertEqual(r['total'], 1)
        self.assertEqual(len(r['lemmas']), 2)
        r = self.search('noun', limit=2, offset=2)
        self.assertEqual([(v['book'], v['verse']) for v in r['page']], [('Psalms', 0), ('John', 1)])

    def test_words_found_by_their_letters_or_spelling(self):
        self.assertEqual(self.search('ἐρωδιός')['total'], 2)
        self.assertEqual(self.search('ἐρωδιοῦ')['total'], 2, 'a form in the text finds its word')
        self.assertEqual(self.search('אגם')['total'], 3)
        self.assertEqual(self.search('badizo')['total'], 5)
        self.assertEqual(self.search('agam')['total'], 3)
        self.assertEqual(self.search('shakhash')['total'], 3)
        self.assertEqual(self.search('shachash')['total'], 3, 'a looser spelling of the same letters')
        self.assertEqual(self.search('badizo or agam')['total'], 8)
        with self.assertRaisesRegex(o.QueryError, 'No Greek or Hebrew word is spelled “heronic”'):
            self.search('heronic')
        with self.assertRaisesRegex(o.QueryError, 'numbered “G9999”'):
            self.search('G9999')

    def test_a_psalm_title_and_a_changed_verse_get_no_english(self):
        r = self.search('H9003A')
        title = [v for v in r['page'] if v['book'] == 'Psalms'][0]
        self.assertEqual(title['verse'], 0)
        self.assertNotIn('nasb', title['hits'][0])
        self.study.close()
        self.home, self.study = make_home(tempfile.mkdtemp(dir=self.temp.name), changed={('John', 1, 1)})
        r = self.search('G9002')
        self.assertNotIn('nasb', r['page'][0]['hits'][0], 'a verse repaired since the links were made')
        self.assertEqual(r['page'][1]['hits'][0]['nasb'], ['Wade'])

    def test_wol_and_mcp_read_the_same_search(self):
        from server import cli, mcp
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['--data-home', str(self.home), 'original-search', 'G9002 aorist in John'], out=out, err=err)
        self.assertEqual(code, 0, err.getvalue())
        self.assertIn('G9002 aorist in John: 2 uses in 2 verses', out.getvalue())
        self.assertIn('John 1:1  ἐβάδισεν V-AAI-3S “waded”', out.getvalue())
        code = cli.main(['--data-home', str(self.home), 'original-search', 'G9002 aoristt'], out=out, err=err)
        self.assertEqual(code, 2)
        self.assertIn('Did you mean “aorist”?', err.getvalue())
        reply = mcp.call_tool(self.home, 'original_search', {'query': 'aorist imperative', 'book': 'Romans'})
        self.assertFalse(reply['isError'])
        self.assertEqual(reply['structuredContent']['total'], 1)
        self.assertEqual(json.loads(reply['content'][0]['text'])['total'], 1)
        bad = mcp.call_tool(self.home, 'original_search', {'query': 'qal in John'})
        self.assertTrue(bad['isError'])
        self.assertIn('there’s no Hebrew in “John”', bad['content'][0]['text'])


if __name__ == '__main__':
    unittest.main()
