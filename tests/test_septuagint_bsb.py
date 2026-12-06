import io
import json
import sqlite3
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from server import bsb, library, septuagint
from server.store import connect, import_source
from test_crossrefs import chapter_file

# Made-up verses: distinctive words per verse so an aligner can tell them apart. None is Scripture.
WORDS = ['alder', 'basil', 'cedar', 'dahlia', 'elm', 'fennel', 'ginger', 'hazel', 'iris', 'juniper', 'kale', 'laurel',
         'mallow', 'nutmeg', 'olive', 'pepper', 'quince', 'rowan', 'sage', 'thyme', 'umber', 'violet', 'willow', 'yarrow']


def verse(n):
    return f'{WORDS[n % 8]} {WORDS[n % 8 + 8]} {WORDS[n % 8 + 16]} marker{n}'


def helloao(books):
    """books: {USFM id: {chapter: {verse: text}}} as a HelloAO complete.json."""
    return {'translation': {}, 'books': [{'id': b, 'chapters': [{'chapter': {'number': c, 'content': [
        {'type': 'verse', 'number': v, 'content': [t]} for v, t in sorted(vs.items())]}} for c, vs in sorted(chs.items())]}
        for b, chs in books.items()]}


# English numbering: Psalm 1 has 4 verses, Psalm 2 has 3. The made-up "Septuagint" adds a title
# verse to Psalm 1 (so 1:1 is its 1:2), joins Psalm 2 to its Psalm 1, and lacks English 2:2.
ENGLISH = {'PSA': {1: {1: verse(1), 2: verse(2), 3: verse(3), 4: verse(4)}, 2: {1: verse(5), 2: verse(6), 3: verse(7)}}}
LXX_ENGLISH = {'PSA': {1: {1: 'A song title', 2: verse(1), 3: verse(2), 4: verse(3), 5: verse(4), 6: verse(5), 7: verse(7)}}}
LXX_GREEK = {'PSA': {1: {v: f'Ἑλληνικά {v}' for v in range(1, 8)}}}

TSV_HEADER = ['Heb Sort', 'Greek Sort', 'BSB Sort', 'Verse', 'Language', 'WLC / Nestle Base', 'WLC / Nestle Base {TR}', 'Translit',
              'Parsing', 'Parsing', 'Str Heb', 'Str Grk', 'VerseId', 'Hdg', 'Crossref', 'Par', 'Space', 'begQ', ' BSB version ',
              'pnc', 'endQ', 'footnotes', 'End text']


def tsv_row(order, language, original, translit, parsing, strong, ref, english, punct=''):
    row = [''] * 23
    row[0 if language == 'Hebrew' else 1] = str(order)
    row[4], row[5], row[7], row[8] = language, original, translit, parsing
    row[10 if language == 'Hebrew' else 11] = strong
    row[12], row[18], row[19] = ref, f' {english} ', punct
    return '\t'.join(row)


class SeptuagintAndBsbTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Ps 1', 'Psalms', 1, 4, 'OT', 19), ('Ps 2', 'Psalms', 2, 3, 'OT', 19),
                                                               ('Jn 1', 'John', 1, 3, 'NT', 43)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        folder = root / 'open'
        (folder / 'HelloAO' / 'septuagint').mkdir(parents=True)
        (folder / 'HelloAO' / 'translations').mkdir(parents=True)
        (folder / 'HelloAO/translations/eng_kjv.json').write_text(json.dumps(helloao(ENGLISH)))
        (folder / 'HelloAO/septuagint/eng_bre.json').write_text(json.dumps(helloao(LXX_ENGLISH)))
        (folder / 'HelloAO/septuagint/grc_bre.json').write_text(json.dumps(helloao(LXX_GREEK)))
        (folder / 'BSB').mkdir()
        rows = ['\t'.join(TSV_HEADER),
                tsv_row(2, 'Greek', 'γὰρ', 'gar', 'Conj', '1063', 'John 1:1', 'For'),
                tsv_row(1, 'Greek', 'Οὐ', 'Ou', 'Adv', '3756', '', 'vvv'),
                tsv_row(3, 'Greek', 'ἐλάβετε', 'elabete', 'V-AIA-2P', '2983', '', 'you did not receive'),
                tsv_row(4, 'Greek', 'ὁ', 'ho', 'Art', '3588', '', '-', '.'),
                tsv_row(5, 'Greek', '', '', '', '', '', ''),  # the tables' empty filler rows
                tsv_row(1, 'Greek', 'ἐλάβετε', 'elabete', 'V-AIA-2P', '2983', 'John 1:2', 'Received'),
                tsv_row(1, 'Hebrew', 'מִזְמ֥וֹר', 'miz·mō·wr', 'N-ms', '4210', 'Psalm 1:1', 'A Psalm'),
                tsv_row(2, 'Hebrew', 'x', 'x', 'X', '1', 'Unknownbook 1:1', 'ignored')]
        (folder / 'BSB' / 'bsb_tables.tsv').write_text('\n'.join(rows) + '\n')
        with redirect_stdout(io.StringIO()):
            self.parts = library.load(self.home, folder)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_septuagint_numbers_are_mapped_to_nasb(self):
        self.assertEqual(self.parts, 3)  # the KJV (as a translation too), the Septuagint, the BSB tables
        found = library.compare(self.db, self.home, {'book': 'Psalms', 'chapter': '1', 'start': '1', 'end': '4'})['septuagint']
        self.assertEqual([(v['verse'], v['lxx']) for v in found],
                         [(1, 'Psalm 1:2'), (2, 'Psalm 1:3'), (3, 'Psalm 1:4'), (4, 'Psalm 1:5')])
        self.assertTrue(all(v['renumbered'] for v in found))
        self.assertEqual(found[0]['greek'], 'Ἑλληνικά 2')
        two = library.compare(self.db, self.home, {'book': 'Psalms', 'chapter': '2', 'start': '1', 'end': '3'})['septuagint']
        # English 2:2 has no Septuagint verse, so it gets none rather than a wrong one.
        self.assertEqual([(v['verse'], v['lxx']) for v in two], [(1, 'Psalm 1:6'), (3, 'Psalm 1:7')])
        reading = library.chapter_text(self.home, {'book': 'Psalms', 'chapter': '2', 'source': 'LXX'})
        self.assertEqual([(v['verse'], v['lxx']) for v in reading['verses']], [(1, 'Psalm 1:6'), (3, 'Psalm 1:7')])
        self.assertEqual(library.compare(self.db, self.home, {'book': 'John', 'chapter': '1', 'start': '1', 'end': '1'})['septuagint'], [])

    def test_alignment_prefers_runs_and_skips_weak_matches(self):
        english = {(1, v): verse(v) for v in range(1, 6)}
        candidates = [('X', (9, v + 10), verse(v)) for v in (1, 2, 3, 5)] + [('X', (9, 30), 'nothing alike here at all')]
        found = septuagint.align(english, candidates)
        self.assertEqual({k: v[1] for k, v in found.items()}, {(1, 1): (9, 11), (1, 2): (9, 12), (1, 3): (9, 13), (1, 5): (9, 15)})

    def test_bsb_words_in_english_order_and_renderings(self):
        verses = library.interlinear(self.home, {'book': 'John', 'chapter': '1', 'start': '1', 'end': '2'})['verses']
        one = verses[0]['words']
        self.assertEqual([(w['english'], w['original'], w['strong']) for w in one],
                         [('For', 'γὰρ', 'G1063'), ('', 'Οὐ', 'G3756'), ('you did not receive', 'ἐλάβετε', 'G2983'), ('', 'ὁ', 'G3588')])
        self.assertTrue(one[1]['with_next'])
        self.assertTrue(one[3]['unrendered'])
        self.assertEqual(one[3]['punct'], '.')
        psalm = library.interlinear(self.home, {'book': 'Psalms', 'chapter': '1', 'start': '1', 'end': '1'})['verses'][0]['words']
        self.assertEqual((psalm[0]['strong'], psalm[0]['language']), ('H4210', 'Hebrew'))
        r = library.renderings(self.home, {'strong': 'G2983'})
        # One rendering per phrase; a phrase seen only capitalised keeps its capital.
        self.assertCountEqual(r['renderings'], [{'english': 'Received', 'n': 1}, {'english': 'you did not receive', 'n': 1}])
        db = sqlite3.connect(self.home / 'library.sqlite3')
        self.assertEqual(db.execute('SELECT COUNT(*) FROM bsb_words').fetchone()[0], 6)  # filler and unknown books left out
        db.close()


if __name__ == '__main__':
    unittest.main()
