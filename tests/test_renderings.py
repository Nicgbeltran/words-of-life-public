"""Made-up translation-table occurrences only; no Scripture or real library data.

RenderingsTests mirrors all four tests in native/Tests/RenderingsTests.swift, using the same
phrases, counts and expected order so either implementation's changes can be compared.
"""
import io
import json
import sqlite3
import unittest
from contextlib import closing
from unittest import mock

import test_store as fixture
from server import bsb, cli, library, mcp, renderings, wordstudy


def rows(items, book='John'):
    result = []
    for english, count in items:
        for _ in range(count):
            result.append({'english': english, 'book': book, 'chapter': 1, 'verse': len(result) + 1})
    return result


def labels(items):
    return [r['english'] for r in items]


class RenderingsTests(unittest.TestCase):
    def test_what_a_rendering_comes_down_to(self):
        cases = [
            ('of Jesus', 'Jesus'), ('[when] Jesus', 'Jesus'), ('Jesus’', 'Jesus'),
            ('of [the] Lord', 'Lord'), ('your God', 'God'), ('Lord’s', 'Lord'), ('[Him]', 'Him'),
            ('in the', 'in the'), ('in', 'in'), ('and he said', 'he said'), ('about Jesus', 'Jesus'),
            ('Jesus {to life}', 'Jesus'), ('{do} not', 'not'), ('about', 'about'), ('May God', 'God'),
            ('will be', 'will be'), ('-', None), ('vvv', None), ('. . .', None),
        ]
        for english, expected in cases:
            with self.subTest(english=english):
                self.assertEqual(renderings.core(english), expected)

    def test_renderings_gathered_most_used_first(self):
        grouped = renderings.breakdown(rows([('Jesus', 5), ('of Jesus', 3), ('He', 2), ('-', 1),
                                             ('JESUS', 1), ('[when] Jesus', 1)]), {'John': 43})
        self.assertEqual(grouped['total'], 13)
        self.assertEqual(labels(grouped['renderings']), ['Jesus', 'He', ''])
        jesus = grouped['renderings'][0]
        self.assertEqual(jesus['count'], 10)
        self.assertEqual(labels(jesus['spellings']), ['Jesus', 'of Jesus', 'JESUS', '[when] Jesus'])
        self.assertEqual([s['count'] for s in jesus['spellings']], [5, 3, 1, 1])
        self.assertEqual(len(jesus['places']), 10)
        self.assertTrue(grouped['renderings'][2]['unrendered'])
        self.assertEqual(renderings.rendering_of(grouped, 'of Jesus')['english'], 'Jesus')
        self.assertEqual(renderings.rendering_of(grouped, 'to Jesus')['english'], 'Jesus')
        self.assertEqual(renderings.rendering_of(grouped, '-')['english'], '')
        self.assertAlmostEqual(jesus['share'], 10 / 13)
        self.assertAlmostEqual(sum(r['share'] for r in grouped['renderings']), 1)

    def test_capitals_keep_what_they_mean(self):
        lord = renderings.breakdown(rows([('Lord', 6), ('[the] Lord', 2), ('lord', 3),
                                          ('Master', 1), ('master', 2)]), {})
        self.assertEqual(labels(lord['renderings']), ['Lord', 'lord', 'master'])
        self.assertEqual([r['count'] for r in lord['renderings']], [8, 3, 3])
        yahweh = renderings.breakdown(rows([('LORD', 9), ('the LORD', 3), ('Lord', 1), ('GOD', 2)]), {})
        self.assertEqual(labels(yahweh['renderings']), ['LORD', 'GOD', 'Lord'])
        gar = renderings.breakdown(rows([('for', 5), ('For', 3), ('because', 1)]), {})
        self.assertEqual(labels(gar['renderings']), ['for', 'because'])

    def test_the_charts_slices(self):
        grouped = renderings.breakdown(rows([('a', 9), ('b', 8), ('c', 7), ('d', 6), ('e', 5),
                                             ('f', 4), ('g', 3), ('h', 2), ('-', 1)]), {})
        shown, other = renderings.slices(grouped)
        self.assertEqual(labels(shown), ['a', 'b', 'c', 'd', 'e', 'f', ''])
        self.assertEqual(labels(other), ['g', 'h'])
        shown, other = renderings.slices(grouped, here='h')
        self.assertEqual(labels(shown), ['a', 'b', 'c', 'd', 'e', 'h', ''])
        self.assertEqual(labels(other), ['f', 'g'])
        seven = renderings.breakdown(rows([('a', 9), ('b', 8), ('c', 7), ('d', 6), ('e', 5),
                                           ('f', 4), ('g', 3)]), {})
        shown, other = renderings.slices(seven)
        self.assertEqual(len(other), 0)
        self.assertEqual(len(shown), 7)

    def test_edges_supplied_words_possessives_and_unrendered_marks(self):
        cases = [('', None), ('  -\n', None), ('...', None), ('…', None), ('!?', None),
                 (' ([when] of Jesus’), ', 'Jesus'), ("Jesus's", 'Jesus'), ("Jesus'", 'Jesus'),
                 ('[your] {God}', 'God'), ('[the] {Lord}', 'Lord'), ('{Him}', 'Him'),
                 ("I's", "I's"), ('the in', 'the in'), ('God of the city', 'God of the city'),
                 ('my your God', 'God'), ('[when]\n', 'when'), ('[when]\n[time]', None), (chr(8203) + 'God', 'God'),
                 (chr(28) + 'God', chr(28) + 'God')]
        for english, expected in cases:
            with self.subTest(english=english):
                self.assertEqual(renderings.core(english), expected)
        grouped = renderings.breakdown(rows([(mark, 1) for mark in ('', '-', 'vvv', '. . .', '...', '…')]), {})
        self.assertEqual(labels(grouped['renderings']), [''])
        self.assertEqual(grouped['renderings'][0]['count'], 6)
        self.assertEqual(grouped['renderings'][0]['share'], 1)
        self.assertIsNone(renderings.breakdown([], {}))

    def test_case_merges_use_core_counts_before_merging_and_keep_ties(self):
        # Both lower/title cores exist: an inscription must join the unmerged usual spelling.
        grouped = renderings.breakdown(rows([('For', 2), ('for', 2), ('FOR', 2)]), {})
        self.assertEqual(labels(grouped['renderings']), ['for'])
        self.assertEqual(grouped['renderings'][0]['count'], 6)
        # The inscription is compared with original core counts, not the new group's count.
        grouped = renderings.breakdown(rows([('For', 2), ('for', 2), ('FOR', 3)]), {})
        self.assertEqual(labels(grouped['renderings']), ['for', 'FOR'])
        grouped = renderings.breakdown(rows([('God', 1), ('your God', 2), ('gods', 2)]), {})
        self.assertEqual(labels(grouped['renderings']), ['God', 'gods'])
        self.assertEqual(labels(grouped['renderings'][0]['spellings']), ['your God', 'God'])
        # This is lowercased, not casefolded: separate words never join through casefold's ß → ss.
        grouped = renderings.breakdown(rows([('STRASSE', 1), ('straße', 2)]), {})
        self.assertEqual(labels(grouped['renderings']), ['straße', 'STRASSE'])

    def test_places_once_per_verse_in_bible_order_unrendered_last(self):
        occurrences = [dict(english='God', book='John', chapter=2, verse=2),
                       dict(english='your God', book='John', chapter=2, verse=2),
                       dict(english='God', book='Mark', chapter=1, verse=3),
                       dict(english='God', book='John', chapter=1, verse=1)]
        occurrences += [dict(english='-', book='John', chapter=1, verse=1)] * 5
        grouped = renderings.breakdown(occurrences, {'Mark': 41, 'John': 43})
        self.assertEqual(labels(grouped['renderings']), ['God', ''])
        god = grouped['renderings'][0]
        self.assertEqual((god['count'], grouped['total']), (4, 9))
        self.assertEqual(god['places'], [dict(book='Mark', chapter=1, verse=3),
                                         dict(book='John', chapter=1, verse=1),
                                         dict(book='John', chapter=2, verse=2)])


class WordStudyRenderingsTests(unittest.TestCase):
    def setUp(self):
        fixture.StoreTests.setUp(self)
        self.home = self.root / 'data'
        # Small made-up databases in the real schemas, never a copy of the real library.
        with closing(sqlite3.connect(wordstudy.database(self.home))) as db, db:
            db.executescript('''
                CREATE TABLE lexicon(strong TEXT, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
                CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, gloss TEXT, strong TEXT);
                INSERT INTO lexicon VALUES('G2424', 'Ἰησοῦς', 'Iēsous', 'G:N', 'Jesus', 'Made-up lexicon entry.');
                INSERT INTO words VALUES('Example', 1, 1, 'made-up gloss', 'G2424');
                INSERT INTO words VALUES('Example', 1, 2, 'other gloss', 'G2424');
            ''')
        with closing(sqlite3.connect(library.database(self.home))) as db, db:
            db.executescript(bsb.SCHEMA)
            occurrences = rows([('Jesus', 5), ('of Jesus', 3), ('He', 2), ('-', 1), ('JESUS', 1),
                                ('[when] Jesus', 1), ('Him', 2), ('Joshua', 1), ('Jesus’', 1)], book='Example')
            db.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',
                           [(r['book'], r['chapter'], r['verse'], 1, 1, 'Greek', 'made-up', '', '', 'G2424',
                             r['english'], '') for r in reversed(occurrences)])

    tearDown = fixture.StoreTests.tearDown

    def test_g2424_groups_all_bsb_occurrences_and_keeps_legacy_fields(self):
        result = wordstudy.word_study(self.db, self.home, {'strong': 'g2424', 'offset': 1, 'limit': 1})
        self.assertEqual(result['entry']['lemma'], 'Ἰησοῦς')
        self.assertEqual((result['occurrences'], result['verses'], result['offset']), (2, 2, 1))
        self.assertCountEqual(result['glosses'], [{'gloss': 'made-up gloss', 'n': 1}, {'gloss': 'other gloss', 'n': 1}])
        self.assertEqual(len(result['page']), 1)
        self.assertEqual(result['page'][0]['verse'], 2)
        self.assertEqual(result['notes'], [])
        self.assertEqual(result['attribution'], wordstudy.ATTRIBUTION)
        grouped = result['bsb_renderings']
        self.assertTrue(grouped['installed'])
        self.assertEqual(grouped['total'], 17)  # independent of STEPBible and verse pagination
        self.assertEqual(grouped['attribution'], bsb.ATTRIBUTION)
        self.assertEqual(labels(grouped['renderings']), ['Jesus', 'He', 'Him', 'Joshua', ''])
        self.assertEqual([r['count'] for r in grouped['renderings']], [11, 2, 2, 1, 1])
        jesus = grouped['renderings'][0]
        self.assertEqual(jesus['spellings'], [{'english': 'Jesus', 'count': 5}, {'english': 'of Jesus', 'count': 3},
                                             {'english': 'JESUS', 'count': 1}, {'english': '[when] Jesus', 'count': 1},
                                             {'english': 'Jesus’', 'count': 1}])
        self.assertAlmostEqual(jesus['share'], 11 / 17)
        suffixed = wordstudy.word_study(self.db, self.home, {'strong': 'G2424A'})
        self.assertEqual(suffixed['bsb_renderings'], grouped)  # BSB has only bare numbers, as in Swift
        # The frozen web app keeps its old rendering shape and grouping.
        legacy = library.renderings(self.home, {'strong': 'G2424'})
        self.assertEqual(legacy['total'], 16)  # its historical total excludes '-'
        self.assertTrue(all(set(r) == {'english', 'n'} for r in legacy['renderings']))
        self.assertIn({'english': 'of Jesus', 'n': 3}, legacy['renderings'])

    def test_original_order_decides_first_seen_ties_not_english_position(self):
        with closing(sqlite3.connect(library.database(self.home))) as db, db:
            db.execute("DELETE FROM bsb_words WHERE strong='G2424'")
            db.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', [
                ('Example', 1, 1, 1, 2, 'Greek', 'made-up', '', '', 'G2424', '[when] Jesus', ''),
                ('Example', 1, 1, 2, 1, 'Greek', 'made-up', '', '', 'G2424', 'of Jesus', ''),
                ('Example', 1, 1, 3, 3, 'Greek', 'made-up', '', '', 'G2424', 'He', ''),
                ('Example', 1, 1, 4, 4, 'Greek', 'made-up', '', '', 'G2424', 'He', ''),
            ])
        grouped = wordstudy.word_study(self.db, self.home, {'strong': 'G2424'})['bsb_renderings']
        self.assertEqual(labels(grouped['renderings']), ['Jesus', 'He'])
        self.assertEqual(labels(grouped['renderings'][0]['spellings']), ['of Jesus', '[when] Jesus'])
        self.assertEqual(grouped['renderings'][0]['places'], [dict(book='Example', chapter=1, verse=1)])
        self.assertEqual(grouped['renderings'][0]['verses'], 1)

    def test_a_common_word_gives_its_verse_count_and_only_the_first_places(self):
        with closing(sqlite3.connect(library.database(self.home))) as db, db:
            db.execute("DELETE FROM bsb_words WHERE strong='G2424'")
            db.executemany('INSERT INTO bsb_words VALUES(?,?,?,?,?,?,?,?,?,?,?,?)', [
                ('Example', 1, v, 1, 1, 'Greek', 'made-up', '', '', 'G2424', 'Jesus', '') for v in range(1, 31)])
        grouped = wordstudy.word_study(self.db, self.home, {'strong': 'G2424'})['bsb_renderings']
        jesus = grouped['renderings'][0]
        self.assertEqual((jesus['count'], jesus['verses'], len(jesus['places'])), (30, 30, wordstudy.PLACES))
        self.assertEqual(jesus['places'][0], dict(book='Example', chapter=1, verse=1))

    def test_cli_and_mcp_share_the_grouped_payload_and_cli_prints_the_legend(self):
        def wol(*args):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--data-home', str(self.home), 'word', 'G2424', *args], out, err), 0,
                             err.getvalue())
            return out.getvalue()

        payload = json.loads(wol('--json'))
        with mock.patch.object(mcp, 'NATIVE', False):
            result = mcp.call_tool(self.home, 'word_study', {'strong': 'G2424'})
        self.assertFalse(result['isError'])
        self.assertEqual(result['structuredContent'], payload)
        self.assertEqual(json.loads(result['content'][0]['text']), payload)
        output = wol()
        self.assertIn("Counts are the BSB's; NASB95's, the ESV's and the NIV's follow when renderings.sqlite3 is built.", output)
        self.assertIn('BSB renderings — 17 occurrences', output)
        self.assertIn('“Jesus”: 11 (64.7%); spellings: “Jesus” 5, “of Jesus” 3', output)
        self.assertIn('“[when] Jesus” 1', output)
        self.assertIn('“He”: 2 (11.8%)', output)
        self.assertIn('“Him”: 2 (11.8%)', output)
        self.assertIn('“Joshua”: 1 (5.9%)', output)
        self.assertIn('Not a word of its own: 1 (5.9%); spellings: “-” 1', output)
        self.assertLess(output.index('“Jesus”: 11'), output.index('“He”: 2'))

    def test_missing_library_missing_bsb_and_number_without_bsb_occurrences(self):
        grouped = wordstudy.word_study(self.db, self.home, {'strong': 'G9999'})['bsb_renderings']
        self.assertTrue(grouped['installed'])
        self.assertEqual((grouped['total'], grouped['renderings']), (0, []))
        for state in ('empty-table', 'missing-table', 'missing-library'):
            with self.subTest(state=state):
                if state == 'missing-library':
                    library.database(self.home).unlink()
                else:
                    with closing(sqlite3.connect(library.database(self.home))) as db, db:
                        db.execute('DELETE FROM bsb_words' if state == 'empty-table' else 'DROP TABLE bsb_words')
                result = wordstudy.word_study(self.db, self.home, {'strong': 'G2424'})
                self.assertEqual(result['occurrences'], 2)
                self.assertEqual(result['bsb_renderings'], {'installed': False, 'total': 0, 'renderings': [],
                                                           'attribution': bsb.ATTRIBUTION})
        self.assertFalse(library.database(self.home).exists())  # no empty database created by a read
        self.assertFalse(wordstudy.word_study(self.db, self.root / 'missing', {'strong': 'G2424'})['installed'])


if __name__ == '__main__':
    unittest.main()
