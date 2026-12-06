"""The Bibles lane: the USFM reader, TVTMS versification, SWORD Bible modules, the new
translations at NASB95's numbers and the books outside the 66 (server/usfm.py,
server/versification.py, server/sword.py, server/bibles.py, server/septuagint.py). Every
fixture is made up here; none of it is Scripture."""
import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path

from server import bibles, cli, library, septuagint, sword, usfm, versification
from server.store import connect, import_source
from sword_fixtures import commentary as write_ztext
from test_crossrefs import chapter_file

WORDS = ['alder', 'basil', 'cedar', 'dahlia', 'elm', 'fennel', 'ginger', 'hazel', 'iris', 'juniper', 'kale', 'laurel',
         'mallow', 'nutmeg', 'olive', 'pepper', 'quince', 'rowan', 'sage', 'thyme', 'umber', 'violet', 'willow', 'yarrow']


def phrase(n):
    """Made-up words, distinct enough per n for the aligner."""
    return f'{WORDS[n % 24]} {WORDS[(n * 7 + 3) % 24]} {WORDS[(n * 11 + 5) % 24]} token{n}'


# A tiny TVTMS file: its expanded section only, columns as STEPBible writes them.
def tvtms_row(kind, source, standard, action, tests):
    return '\t'.join([kind, source, standard, action, 'Nec.', '', '', '', tests, '', '', ''])


TVTMS = '\n'.join([
    'TVTMS fixture', '#DataStart(Expanded)',
    'SourceType\tSourceRef\tStandardRef\tAction\tNoteMarker\tReversification Note\tVersification Note\tAncient Versions\tTests',
    "'=====",
    # The Latin numbers Psalm 23 as 22 (its Psalm 9 has a verse 30).
    tvtms_row('Latin+Greek', 'Psa.22:1', 'Psa.23:1', 'Renumber verse', 'Psa.22:1=Exist & Psa.9:30=Exist & Psa.22:2=Last'),
    tvtms_row('Latin+Greek', 'Psa.22:2', 'Psa.23:2', 'Renumber verse', 'Psa.22:2=Exist & Psa.9:30=Exist & Psa.22:2=Last'),
    tvtms_row('Latin+Greek', 'Psa.9:30', 'Psa.10:1', 'Renumber verse', 'Psa.9:30=Exist'),
    # A Greek rule whose tests would also hold for an English text: it mustn't move one.
    tvtms_row('Greek', 'Php.1:16', 'Php.1:17', 'Renumber verse*', 'Php.1:16=Exist'),
    tvtms_row('Greek', 'Php.1:17', 'Php.1:16', 'Renumber verse*', 'Php.1:17=Exist'),
    # A verse's own text (!0) wins over the rule for it with its lettered additions.
    tvtms_row('Greek', 'Est.1:1', 'Esg.11:2-12:6', 'Concatenation', 'Est.1:1.1=Exist'),
    tvtms_row('Greek', 'Est.1:1!0', 'Est.1:1', 'Keep verse', 'Est.1:1.1=Exist'),
    tvtms_row('Greek', 'Est.1:1!a', 'Esg.11:2', 'Renumber verse', 'Est.1:1.1=Exist'),
    # Joel 3:1 (Hebrew and Greek) is the English 2:28; Malachi's last verses in a word-count test.
    tvtms_row('Hebrew+Greek', 'Jol.3:1', 'Jol.2:28', 'Renumber verse', 'Jol.3:1=Exist & Jol.4:1=Exist'),
    tvtms_row('Greek2', 'Mal.3:22', 'Mal.4:6', 'Renumber verse', 'Mal.3:22=Exist & Mal.3:24=Last & Mal.3:23*2>Mal.3:22+Mal.3:24'),
    # Daniel 13 in the Latin is Susanna.
    tvtms_row('Latin', 'Dan.13:1', 'Sus.1:1', 'Renumber verse*', 'Dan.13:1=Exist'),
    tvtms_row('Latin', 'Dan.13:2', 'Sus.1:2', 'Renumber verse*', 'Dan.13:1=Exist'),
    # A verse copied from elsewhere has no place of its own.
    tvtms_row('Greek', '1Ki.2:35!a', '1Ki.4:29', 'CopiedFrom verse', '1Ki.2:35.1=Exist'),
    '#DataEnd(Expanded)', ''])

CANON_HEADER = '''
// a made-up versification, as SWORD's canon_*.h write theirs
struct sbook otbooks_tiny[] = {
  {"Psalms", "Ps", "Ps", 2},
  {"Tobit", "Tob", "Tob", 1},
  {"", "", "", 0}
};
struct sbook ntbooks_tiny[] = {
  {"Romans", "Rom", "Rom", 1},
  {"", "", "", 0}
};
int vm_tiny[] = {
  // Psalms
  2, 3,
  // Tobit
  2,
  // Romans
  2
};
'''


def usfm_book(code, chapters):
    """chapters: {chapter: [(label, text)]} as a USFM file with a heading and a footnote."""
    lines = [f'\\id {code} made-up text', f'\\h {code.title()}', f'\\toc1 The Book of {code.title()}', f'\\mt1 {code}']
    for chapter, verses in chapters.items():
        lines += [f'\\c {chapter}', '\\p']
        for label, text in verses:
            lines.append(f'\\v {label} {text}')
    return '\n'.join(lines) + '\n'


def write_zip(path, files):
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, 'w') as z:
        for name, text in files.items():
            z.writestr(name, text)


class UsfmTests(unittest.TestCase):
    def test_markers_notes_headings_and_alignment(self):
        book = usfm.parse('\ufeff\\id ROM test\n\\toc1 Made-up Letter\n\\toc2 Made-up\n\\mt1 Made-up\n\\ip An introduction skipped.\n'
                          '\\c 1\n\\s1 A heading\n\\p\n\\v 1 \\zaln-s |x-strong="G1" x-content="α"\\*\\w First|x-occurrence="1"\\w*'
                          '\\zaln-e\\* \\nd words\\nd* here\\f + \\fr 1:1 \\ft A note \\fqa kept\\fqa*.\\f* \\x - \\xo 1:1 \\xt Gen 1:1\\x*end.\n'
                          '\\q1 \\v 2-3 Two \\add verses\\add* \\qs Selah\\qs*\n\\ts\\*\n\\c 2\n\\p\n\\v 1 Again.\n')
        self.assertEqual((book.code, book.title, book.short), ('ROM', 'Made-up Letter', 'Made-up'))
        first = book.verses[(1, 1, '')]
        self.assertEqual(first.text, 'First words here end.')
        self.assertEqual(first.heading, 'A heading')
        self.assertEqual(first.notes, ['A note kept.'])
        self.assertEqual((book.verses[(1, 2, '')].text, book.verses[(1, 2, '')].last), ('Two verses Selah', 3))
        self.assertEqual(book.verses[(2, 1, '')].text, 'Again.')

    def test_psalm_titles_in_their_three_places(self):
        # Before verse 1 (the KJV): a heading. Holding verse 1 (Brenton): verse text. Just after
        # the verse number (unfoldingWord): the verse's heading. After a verse's words: its words.
        book = usfm.parse('\\id PSA\n\\c 3\n\\d A title\n\\q1\n\\v 1 Words one.\n'
                          '\\c 4\n\\d\n\\v 1 Greek title. \\p Words two.\n'
                          '\\c 5\n\\q1 \\v 1 \\d An aligned title \\q1 Words three.\n\\v 2 Last words. \\d A subscription.\n')
        self.assertEqual((book.verses[(3, 1, '')].heading, book.verses[(3, 1, '')].text), ('A title', 'Words one.'))
        self.assertEqual((book.verses[(4, 1, '')].heading, book.verses[(4, 1, '')].text), ('', 'Greek title. Words two.'))
        self.assertEqual((book.verses[(5, 1, '')].heading, book.verses[(5, 1, '')].text), ('An aligned title', 'Words three.'))
        self.assertEqual(book.verses[(5, 2, '')].text, 'Last words. A subscription.')

    def test_prologue_additions_and_a_stray_verse_zero(self):
        book = usfm.parse('\\id SIR\n\\c 1\n\\s1 A prologue\n\\p Its first paragraph.\n\\s1 Its second heading\n\\p Its second.\n'
                          '\\p\n\\v 1 Verse one.\n\\v 1a An addition.\n\\v 2 Said to them,\n\\v 0 that the words go on.\n')
        prologue = book.verses[(1, 0, '')]
        self.assertEqual(prologue.heading, 'A prologue')
        self.assertEqual(prologue.text.split('\n'), ['Its first paragraph.', 'Its second heading', 'Its second.'])
        self.assertEqual(book.verses[(1, 1, 'a')].text, 'An addition.')
        self.assertEqual(book.verses[(1, 2, '')].text, 'Said to them, that the words go on.')
        self.assertEqual(usfm.merged(book)[(1, 1)].text, 'Verse one. (1a) An addition.')
        self.assertTrue(usfm.is_greek('Ἐν ἀρχῇ ἦν ὁ λόγος'))
        self.assertFalse(usfm.is_greek('In principio erat Verbum'))


class VersificationTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.path = Path(self.temp.name) / 'tvtms.txt'
        self.path.write_text(TVTMS)
        self.rules = versification.read(self.path)

    def tearDown(self):
        self.temp.cleanup()

    def test_references(self):
        ref = versification.parse_ref
        self.assertEqual(ref('Psa.22:Title'), versification.Ref('PSA', 22, 0))
        self.assertEqual(ref('Exo.28:29!b'), versification.Ref('EXO', 28, 29, 'b'))
        self.assertEqual(ref('1Ki.2:35.1'), versification.Ref('1KI', 2, 35, 'a'))
        self.assertTrue(ref('Est.1:1!0').base)
        self.assertEqual(ref('Est.C:30').chapter, 'C')
        self.assertEqual(ref('4Es.7:36').book, '2ES')
        self.assertIsNone(ref('Absent'))
        refs = versification.parse_refs('Gen.5:32; 6:1-3')
        self.assertEqual([(r.chapter, r.verse) for r in refs], [(5, 32), (6, 1), (6, 2), (6, 3)])
        self.assertEqual(versification.parse_refs('Absent [=Gen.3:1]'), [])
        self.assertEqual((versification.sub_letter(27), versification.sub_index('aa')), ('aa', 27))
        test = versification.parse_test('Mal.3:23*2>Mal.3:22+Mal.3:24')
        self.assertEqual((test.op, test.left[0][1], len(test.right)), ('>', 2, 2))
        self.assertEqual(versification.canonical(('EST', 11, 1)), ('ESG', 11, 1))
        self.assertEqual(versification.canonical(('ESG', 10, 3)), ('EST', 10, 3))

    def test_rules_run_on_the_text_itself(self):
        latin = versification.Bible({('PSA', 9, 30, ''): 'x', ('PSA', 22, 1, ''): 'a b', ('PSA', 22, 2, ''): 'c'})
        placed = versification.place(latin, self.rules, tradition='latin')
        self.assertEqual(placed[('PSA', 22, 1, '')], (('PSA', 23, 1), 'Renumber verse'))
        self.assertEqual(placed[('PSA', 9, 30, '')], (('PSA', 10, 1), 'Renumber verse'))
        # Without Psalm 9:30 the tests fail, so the psalm keeps its number.
        english = versification.Bible({('PSA', 22, 1, ''): 'a', ('PSA', 22, 2, ''): 'b'})
        self.assertEqual(versification.place(english, self.rules, tradition='english')[('PSA', 22, 1, '')][0], ('PSA', 22, 1))
        # A Greek rule doesn't move an English text, though its tests hold.
        philippians = versification.Bible({('PHP', 1, 16, ''): 'a', ('PHP', 1, 17, ''): 'b'})
        self.assertEqual(versification.place(philippians, self.rules, tradition='english')[('PHP', 1, 16, '')][0], ('PHP', 1, 16))
        self.assertEqual(versification.place(philippians, self.rules, tradition='greek')[('PHP', 1, 16, '')][0], ('PHP', 1, 17))

    def test_own_text_rule_word_counts_and_copies(self):
        greek = versification.Bible({('EST', 1, 1, ''): 'own words', ('EST', 1, 1, 'a'): 'added words',
                                     ('MAL', 3, 22, ''): 'one', ('MAL', 3, 23, ''): 'two three four', ('MAL', 3, 24, ''): 'five',
                                     ('1KI', 2, 35, ''): 'x', ('1KI', 2, 35, 'a'): 'copied'})
        found = versification.standardize(greek, self.rules, tradition='greek')
        self.assertEqual(found[('EST', 1, 1, '')].standard, [('EST', 1, 1)])
        self.assertEqual(found[('EST', 1, 1, 'a')].standard, [('ESG', 11, 2)])
        self.assertEqual(found[('MAL', 3, 22, '')].standard, [('MAL', 4, 6)])  # 3 words × 2 > 1 + 1
        placed = versification.place(greek, self.rules, tradition='greek')
        self.assertEqual(placed[('1KI', 2, 35, 'a')], (None, 'CopiedFrom verse'))
        self.assertEqual(placed[('1KI', 2, 35, '')], (('1KI', 2, 35), 'Keep verse'))


class SwordBibleTests(unittest.TestCase):
    def test_versification_header_and_ztext_bible(self):
        ot, nt = sword.canon(CANON_HEADER)
        self.assertEqual(ot, [('Ps', [2, 3]), ('Tob', [2])])
        self.assertEqual(nt, [('Rom', [2])])
        layout = sword.verse_layout(ot)
        index = {where: i for i, where in enumerate(layout) if where}
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            texts = {index[('Ps', 1, 1)]: '<title type="psalm">A made-up title.</title> First <hi type="bold">[</hi>words<hi type="bold">]</hi>'
                                           ' here<note type="study">A made-up note.</note>, kept.',
                     index[('Ps', 2, 0)]: '<chapter osisID="Ps.2"/>',
                     index[('Ps', 2, 1)]: 'Shared words.', index[('Ps', 2, 2)]: 'Shared words.',
                     index[('Tob', 1, 2)]: '<l level="1"/>Line one<l level="1"/>line two.'}
            write_ztext(folder, 'ot', layout, texts)
            found = sword.read_bible(folder, 'ot', layout)
            with self.assertRaises(ValueError):
                sword.read_bible(folder, 'ot', layout[:-1])  # another versification's positions
        self.assertEqual(sword.bible_verse(found[('Ps', 1, 1)]),
                         ('First [words] here, kept.', 'A made-up title.', ['A made-up note.']))
        self.assertIn(('Ps', 2, 1), found)
        self.assertNotIn(('Ps', 2, 2), found)  # the same text again: SWORD's linked verse
        self.assertEqual(sword.bible_verse(found[('Tob', 1, 2)])[0], 'Line one line two.')


class BiblesLoadTests(unittest.TestCase):
    """A made-up data folder: a Latin-numbered "Douay" (its Psalm 22 is NASB95's 23, its Daniel 13
    is Susanna), an English text with a partial Bible, a KJV Apocrypha and Brenton's three files,
    and TVTMS; built into a library and read through library, bibles and `wol`."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        folder = self.folder = root / 'open'
        (folder / versification.PATH).parent.mkdir(parents=True)
        (folder / versification.PATH).write_text(TVTMS)
        douay = {'PSA': {9: [(str(v), phrase(v)) for v in range(1, 31)], 22: [('1', 'Latin one'), ('2', 'Latin two')]},
                 'DAN': {13: [('1', 'Made-up Susanna one'), ('2', 'Made-up Susanna two')]},
                 'TOB': {1: [('1', 'Douay Tobit one')]}}
        write_zip(folder / 'Bibles/eBible/engDRA_usfm.zip', {f'{c}.usfm': usfm_book(c, ch) for c, ch in douay.items()})
        oeb = {'ROM': {8: [('28', 'An open rendering of eight twenty-eight')]}}
        write_zip(folder / 'Bibles/OEB/OEB-2025.6-Cth.usfm.zip', {f'usfm/{c}.usfm': usfm_book(c, ch) for c, ch in oeb.items()})
        kjv = {'GEN': {1: [('1', 'Made-up first')]},
               'TOB': {1: [(str(v), phrase(v)) for v in range(1, 6)]},
               'SUS': {1: [('1', 'Kjv Susanna one'), ('2', 'Kjv Susanna two')]}}
        write_zip(folder / 'Bibles/eBible/eng-kjv_usfm.zip', {f'{c}.usfm': usfm_book(c, ch) for c, ch in kjv.items()})
        # Brenton: Tobit 1 with a verse more (2a) than the KJV, and Psalm 151.
        tobit = [('1', phrase(1)), ('2', phrase(2)), ('2a', 'an addition of its own'), ('3', phrase(3)), ('4', phrase(4)),
                 ('5', phrase(5))]
        brenton = {'TOB': {1: tobit}, 'PSA': {151: [('1', 'A made-up psalm outside the number')]}}
        greek = {'TOB': {1: [(v, f'Ἑλληνικά {v}') for v, _ in tobit]}, 'PSA': {151: [('1', 'Ἑλληνικά ψαλμός')]}}
        write_zip(folder / septuagint.EBIBLE['english'], {f'{c}.usfm': usfm_book(c, ch) for c, ch in brenton.items()})
        write_zip(folder / septuagint.EBIBLE['greek'], {f'{c}.usfm': usfm_book(c, ch) for c, ch in greek.items()})
        source = root / 'source'
        source.mkdir()
        (source / 'Psalms 23.md').write_text(chapter_file('Psalms', 23, 2, 'OT', 19))
        (source / 'Romans 08.md').write_text(chapter_file('Romans', 8, 30))
        self.home = root / 'data'
        self.study = connect(self.home)
        import_source(self.study, source)
        self.db = sqlite3.connect(':memory:')
        self.db.executescript(library.SCHEMA)
        self.db.execute("INSERT INTO sources VALUES('LXX','septuagint','Brenton','LXX','PD',0,0)")
        self.db.execute("INSERT INTO sources VALUES('LXXG','septuagint','Brenton Greek','LXX Greek','PD',0,1)")
        with redirect_stdout(io.StringIO()):
            self.parts = bibles.load(self.db, folder, print)

    def tearDown(self):
        self.study.close()
        self.db.close()
        self.temp.cleanup()

    def test_texts_at_nasb_numbers_with_their_own(self):
        self.assertEqual(self.parts, 4)  # the Douay, the OEB, the KJV's Apocrypha, the Septuagint's books
        row = self.db.execute("SELECT text FROM bible WHERE source='DRA' AND book='Psalms' AND chapter=23 AND verse=1").fetchone()
        self.assertEqual(row[0], 'Latin one')
        self.assertEqual(bibles.numbers(self.db, 'DRA', 'Psalms', 23), {1: 'Psalm 22:1', 2: 'Psalm 22:2'})
        self.assertEqual(self.db.execute("SELECT kind FROM sources WHERE id='KJVA'").fetchone()[0], 'apocrypha')
        self.assertIsNone(self.db.execute("SELECT 1 FROM bible WHERE source='KJVA'").fetchone())  # not a second KJV
        self.assertEqual(self.db.execute("SELECT COUNT(DISTINCT book) FROM bible WHERE source='OEB'").fetchone()[0], 1)

    def test_books_outside_the_66(self):
        books = {b['id']: b for b in bibles.extra_books(self.db)}
        self.assertEqual(set(books), {'TOB', 'SUS', 'PS2'})
        self.assertEqual(books['SUS']['group'], 'Apocrypha')
        self.assertEqual(books['PS2']['group'], 'Septuagint')
        self.assertIn('Deuterocanonical', books['TOB']['status'])
        susanna = bibles.extra_chapter(self.db, 'SUS', 1)
        self.assertEqual(susanna['verses'][0]['texts']['DRA'], {'text': 'Made-up Susanna one', 'native': 'Daniel 13:1', 'heading': None})
        tobit = bibles.extra_chapter(self.db, 'TOB', 1)
        two = tobit['verses'][1]['texts']
        # Brenton's 2a, with no verse of the KJV's, stays with his verse 2.
        self.assertEqual(two['LXX']['text'], f"{phrase(2)} (2a) an addition of its own")
        self.assertEqual(two['LXXG']['native'], 'Tobit 1:2–2a')
        self.assertEqual(bibles.extra_chapter(self.db, 'PS2', 1)['verses'][0]['texts']['LXXG']['native'], 'Psalm 151:1')
        self.assertEqual(bibles.find_extra_book(self.db, 'Susanna')['id'], 'SUS')
        self.assertEqual(bibles.find_extra_book(self.db, 'psalm151')['id'], 'PS2')

    def test_reads_through_the_library_and_wol(self):
        self.db.commit()
        target = library.database(self.home)
        disk = sqlite3.connect(target)
        self.db.backup(disk)
        disk.close()
        found = library.compare(self.study, self.home, {'book': 'Psalms', 'chapter': '23', 'start': '1', 'end': '2'})
        douay = next(t for t in found['translations'] if t['id'] == 'DRA')
        self.assertEqual(douay['verses'][0]['native'], 'Psalm 22:1')
        reading = library.chapter_text(self.home, {'book': 'Psalms', 'chapter': '23', 'source': 'DRA'})
        self.assertEqual(reading['verses'][1]['native'], 'Psalm 22:2')

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            code = cli.main(['--data-home', str(self.home), *argv], out, err)
            return code, out.getvalue(), err.getvalue()

        code, out, _ = wol('translation', 'Douay', 'Ps 23:1-2', '--json')
        self.assertEqual(code, 0)
        result = json.loads(out)
        self.assertEqual([(v['verse'], v.get('native')) for v in result['verses']], [(1, 'Psalm 22:1'), (2, 'Psalm 22:2')])
        code, out, _ = wol('translation', 'KJV', 'Susanna 2')
        self.assertEqual(code, 0)
        self.assertIn('Kjv Susanna two', out)
        code, out, _ = wol('other-books')
        self.assertIn('Psalm 151 (PS2, 1 chapter)', out)
        code, out, _ = wol('other-books', 'Tobit', '1', '--sources', 'KJVA,DRA')
        self.assertIn('Douay: Douay Tobit one', out)
        self.assertNotIn('LXX', out.split('\n\n')[1])
        code, _, err = wol('translation', 'OEB', 'Ps 23')
        self.assertNotEqual(code, 0)
        self.assertIn("doesn't have", err)


class SeptuagintChoiceTests(unittest.TestCase):
    def test_tvtms_and_the_alignment_each_win_where_right(self):
        english = {'JOL': {(3, 1): 'pour out spirit upon flesh', (2, 11): 'utter voice before host'},
                   'MAL': {(3, 22): 'send elijah prophet', (3, 24): 'remember law moses'}}
        score = septuagint.scorer([t for b in english.values() for t in b.values()])
        # Only TVTMS has Joel 2:28 (the alignment kept Joel 2 within Joel 2).
        self.assertEqual(septuagint.choose('pour out spirit upon all flesh', None, [('JOL', 3, 1)], english, score)[3], 'tvtms')
        # Malachi 4:5: TVTMS proposes 3:24, the alignment 3:22, whose words are the KJV's.
        pick = septuagint.choose('send elijah prophet before day', ('MAL', (3, 22), 0.4), [('MAL', 3, 24)], english, score)
        self.assertEqual((pick[0], pick[1], pick[3]), ('MAL', (3, 22), 'content'))
        same = septuagint.choose('x', ('MAL', (3, 22), 0.4), [('MAL', 3, 22)], english, score)
        self.assertEqual(same[3], 'both')
        self.assertIsNone(septuagint.choose('x', None, [], english, score))


if __name__ == '__main__':
    unittest.main()
