import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock
from server import laparola, library, sword
from server.store import connect, import_source
from test_crossrefs import chapter_file
import sword_fixtures

# Made-up text in SWORD's real formats; none of it is Scripture or any module's text.
OT = sword.verse_layout([('Psalms', [6] * 23)])
NT = sword.verse_layout([('Romans', [39] * 8)])


def index(layout, book, chapter, verse):
    return layout.index((book, chapter, verse))


TREASURY = ('<title type="x-s">Psalm 23 OVERVIEW</title> <hi type="italic">A made-up overview.</hi> '
            '<title type="x-s">EXPOSITION</title> <hi type="bold">Verse 1.</hi> Exposition of one. '
            '<hi type="bold">Ver. 4.</hi> Exposition of four. '
            '<title type="x-s">EXPLANATORY NOTES AND QUAINT SAYINGS</title> <hi type="italic">Whole Psalm.</hi> A note on all. '
            '<hi type="bold">Verse 4.</hi> First note on four. <hi type="bold">Verses 4-6.</hi> A note on four to six. '
            '<hi type="bold">Verse 4.</hi> Second note on four. '
            '<title type="x-s">HINTS TO THE VILLAGE PREACHER</title> <hi type="bold">Verse 1.</hi> A hint.')


class SwordFormatTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self):
        self.temp.cleanup()

    def test_layout_counts_headings_like_sword(self):
        layout = sword.verse_layout([('Jude', [25]), ('Revelation', [20, 29])])
        # module, testament, Jude, Jude 1, its 25 verses, Revelation, Revelation 1, 20 verses, Revelation 2, 29
        self.assertEqual(len(layout), 2 + 1 + 1 + 25 + 1 + 1 + 20 + 1 + 29)
        self.assertEqual(layout[4], ('Jude', 1, 1))
        self.assertEqual((layout[30], layout[31]), (('Revelation', 1, 0), ('Revelation', 1, 1)))

    def test_commentary_entries_ranges_and_introductions(self):
        for wide in (False, True):
            folder = self.root / f'module{wide}'
            texts = {index(NT, 'Romans', 8, 0): '<div>Chapter introduction.</div>',
                     index(NT, 'Romans', 8, 1): 'On verse one.',
                     index(NT, 'Romans', 8, 2): '<p>On verses two</p><p>to four.</p>',
                     index(NT, 'Romans', 8, 3): '<p>On verses two</p><p>to four.</p>',
                     index(NT, 'Romans', 8, 4): '<p>On verses two</p><p>to four.</p>'}
            sword_fixtures.commentary(folder, 'nt', NT, texts, wide)
            got = sword.read_commentary(folder, 'nt', NT, wide)
            self.assertEqual([g[:4] for g in got], [('Romans', 8, 0, 0), ('Romans', 8, 1, 1), ('Romans', 8, 2, 4)])
            self.assertEqual(sword.plain(got[2][4]), 'On verses two\n\nto four.')
            self.assertEqual(sword.read_commentary(folder, 'ot', OT, wide), [])
        with self.assertRaises(ValueError):
            sword.read_commentary(self.root / 'moduleFalse', 'nt', NT[:-1])
        # Some modules escape twice: Henry's "Fran&amp;#231;ois" is François, and "&amp;c." stays "&c.".
        self.assertEqual(sword.plain('Fran&amp;#231;ois &amp;c. <hi>A&amp;B</hi>'), 'François &c. A&B')

    def test_calvins_greek_quotations_become_greek(self):
        # The printed edition's Symbol-font transliteration: marks after their letter, v a final sigma
        # (inside a word the στ ligature), a lone j an elided vowel.
        self.assertEqual(library.symbol_greek('%Os tiv de< pro<v tu>rannon ejmporeu>etai,'), 'Ὅς τις δὲ πρὸς τύραννον ἐμπορεύεται,')
        self.assertEqual(library.symbol_greek('Fu>nta d j o[pwv w]kiva pu>lav aji`>daw'), 'Φύντα δ’ ὅπως ὤκιστα πύλας ἀΐδαω')
        self.assertEqual(library.symbol_greek('kei+sqai uJmin ka}n e]cwn'), 'κεῖσθαι ὑμιν κἂν ἔχων')

    def test_robertsons_greek_marks_are_read(self):
        # The electronic text's H before a vowel is a capital with a rough breathing; "Â" is debris.
        markup = ('Herod (<foreign xml:lang="grc">τοτε Hηρωιδης</foreign>). Hυπαγε stays outside Greek. '
                  '<foreign xml:lang="grc">πρÂωτον ΤHΕΟ Hεβραιος</foreign>')
        self.assertEqual(sword.plain(library.robertson_greek(markup)),
                         'Herod (τοτε Ἡρωιδης). Hυπαγε stays outside Greek. πρωτον ΤHΕΟ Ἑβραιος')

    def test_laparola_pages_give_each_verses_notes(self):
        folder = self.root / 'vincentsws'
        folder.mkdir()
        (folder / 'info.json').write_text(json.dumps({'divisions': ['RM', 'C1'], 'sections': ['RM8', 'C110', 'C19']}))
        (folder / 'RM8.html').write_text(
            '<html><div class="section commentary RM RM8" data-id="RM8"><div class="mt">Romans 8</div>\n'
            '<span class="v-num v-1">1&nbsp;</span><span class="v RM8_1" data-id="RM8_1"><b>Made up (λόγος)</b><br>'
            'A note, see <span class="bibleref" data-id="RM007_025">Rom 7:25</span>; <i>lit.</i> word.<br>'
            'Its second line.<br><b>Another (</b>ἔργα<b>)</b><br>N.T.<sup>o</sup>. Rare &amp; made up.<br><br></span>\n\n'
            '<span class="v-num v-2">2&nbsp;</span><span class="v RM8_2" data-id="RM8_2">A note with no heading.<br><br></span>\n'
            '</div><div class="footnotes"></div></html>', encoding='utf-8')
        (folder / 'C110.html').write_text('<div class="section"><span class="v-num v-3">3&nbsp;</span>'
                                          '<span class="v C110_3" data-id="C110_3"><b>Ten</b><br>Made up.</span>\n</div>',
                                          encoding='utf-8')
        rows = laparola.read_commentary(folder, ['Romans', '1 Corinthians'])
        self.assertEqual([r[:4] for r in rows], [('Romans', 8, 1, 1), ('Romans', 8, 2, 2), ('1 Corinthians', 10, 3, 3)])
        self.assertEqual(rows[0][4], 'Made up (λόγος)\nA note, see Rom 7:25; lit. word.\nIts second line.\n\n'
                                     'Another (ἔργα)\nN.T.°. Rare & made up.')
        self.assertEqual(rows[1][4], 'A note with no heading.')
        with self.assertRaises(ValueError):
            laparola.read_commentary(folder, ['Romans'])

    def test_dictionaries_and_links(self):
        entries = {'ADOPTION': '<p>Made-up <ref osisRef="Bible:Rom.8.15">Ro 8:15</ref>.</p>', 'ABBA': '@LINK ADOPTION'}
        sword_fixtures.rawld(self.root / 'raw' / 'dict', entries)
        sword_fixtures.zld(self.root / 'z' / 'dict', entries)
        for read in (sword.read_rawld(self.root / 'raw' / 'dict'), sword.read_zld(self.root / 'z' / 'dict')):
            self.assertEqual(read['ABBA'], entries['ADOPTION'])
            self.assertEqual(sword.references(read['ADOPTION']), ['Rom.8.15'])

    def test_modules_are_read_in_their_own_encoding(self):
        # A Latin module (no Encoding= in its .conf; Smith's, the ATS's): cp1252's ’ and no-break space.
        sword_fixtures.rawld(self.root / 'latin' / 'dict', {b'LORD\x92S SUPPER': b'<p>Made-up\xa0text: David\x92s house.</p>'})
        latin = sword.read_rawld(self.root / 'latin' / 'dict', encoding='cp1252')
        self.assertEqual(list(latin), ['LORD\u2019S SUPPER'])
        self.assertEqual(sword.plain(latin['LORD\u2019S SUPPER']), 'Made-up text: David\u2019s house.')
        # Read as UTF-8, as every module was, the same bytes are U+FFFD: the bug.
        self.assertIn('\ufffd', ''.join(sword.read_rawld(self.root / 'latin' / 'dict')))
        # A module with no Encoding= that is UTF-8 all the same (Wesley's) keeps the default.
        sword_fixtures.commentary(self.root / 'utf8', 'nt', NT, {index(NT, 'Romans', 8, 1): b'Made\xc2\xa0up.'})
        self.assertEqual(sword.read_commentary(self.root / 'utf8', 'nt', NT)[0][4], 'Made\u00a0up.')
        # Declared UTF-8 with stray cp1252 bytes (Barnes's): each stray byte read as cp1252.
        sword_fixtures.commentary(self.root / 'mixed', 'nt', NT, {index(NT, 'Romans', 8, 1): 'Caf\u00e9 '.encode() + b'\x94made up\x94'})
        self.assertEqual(sword.read_commentary(self.root / 'mixed', 'nt', NT, encoding='utf-8+cp1252')[0][4], 'Caf\u00e9 \u201dmade up\u201d')

    def test_a_redecoded_entry_keeps_its_length_or_its_old_reading(self):
        texts = {index(NT, 'Romans', 8, 1): b'One \x94made up\x94.', index(NT, 'Romans', 8, 2): b'Two \xe9\x92A.'}
        sword_fixtures.commentary(self.root / 'barnes', 'nt', NT, texts)
        got = library.redecoded(self.root / 'barnes', 'nt', NT, False, 'barnes', lambda where, m: sword.plain(m))
        self.assertEqual(got[0][4], 'One \u201dmade up\u201d.')  # same length: the right characters
        self.assertEqual(got[1][4], 'Two \ufffdA.')  # two bytes were one U+FFFD; as two characters every later offset would move
        self.assertEqual(library.redecoded(self.root / 'barnes', 'nt', NT, False, 'wesley'), sword.read_commentary(self.root / 'barnes', 'nt', NT))
        # Changes that keep the length but move letters (the data-safety review's cases): kept old.
        tricky = {index(NT, 'Romans', 8, 1): b'Caf\xe9\x92s and a\xa0 b', index(NT, 'Romans', 8, 2): b'world\x92 s house'}
        sword_fixtures.commentary(self.root / 'tricky', 'nt', NT, tricky)
        closed = lambda where, m: sword.plain(m).replace('\u2019 s', '\u2019s')  # as sermonindex_text closes up "’ s"
        kept = library.redecoded(self.root / 'tricky', 'nt', NT, False, 'barnes', closed)
        self.assertEqual([e[4] for e in kept], [e[4] for e in sword.read_commentary(self.root / 'tricky', 'nt', NT)])

    def test_a_key_saved_with_a_replacement_character_finds_its_corrected_article(self):
        from server import studies
        lib = sqlite3.connect(':memory:')
        lib.execute('CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT)')
        lib.executemany('INSERT INTO articles(source, key) VALUES(?,?)',
                        [('ats', 'LORD\u2019S SUPPER'), ('ats', 'LORDS SUPPER'), ('ats', 'JACOB\u2019S WELL'), ('ats', 'JACOB-S WELL')])
        self.assertEqual(studies.replaced_key(lib, 'ats', 'LORD\ufffdS SUPPER'), 1)
        self.assertIsNone(studies.replaced_key(lib, 'ats', 'JACOB\ufffdS WELL'))  # two agree: no telling
        self.assertIsNone(studies.replaced_key(lib, 'ats', 'LORD\ufffd\ufffdS SUPPER'))  # a length that changed
        self.assertIsNone(studies.replaced_key(lib, 'ats', 'LORDS SUPPER'))  # only a saved U+FFFD is let match

    def test_treasury_of_david_splits_by_verse(self):
        overview, verses = library.split_treasury(TREASURY)
        self.assertTrue(overview.startswith('A made-up overview.'))
        self.assertIn('Explanatory notes and quaint sayings (whole psalm)\n\nWhole Psalm. A note on all.', overview)
        self.assertEqual(sorted(verses), [(1, 1), (4, 4), (4, 6)])
        self.assertEqual(verses[(1, 1)], 'Exposition\n\nExposition of one.\n\nHints to the village preacher\n\nA hint.')
        self.assertEqual(verses[(4, 4)], 'Exposition\n\nExposition of four.\n\nExplanatory notes and quaint sayings\n\n'
                                         'First note on four.\n\nSecond note on four.')

    def test_reference_lists_as_older_books_write_them(self):
        books = [('Romans', 16), ('Galatians', 6), ('Matthew', 28), ('Exodus', 40), ('1 Corinthians', 16)]
        self.assertEqual(library.passage_list('ro 8:15,23; ga 4:4,5', books),
                         [('Romans', 8015, 8015), ('Romans', 8023, 8023), ('Galatians', 4004, 4004), ('Galatians', 4005, 4005)])
        self.assertEqual(library.passage_list(' Ex 34:29 Mt 5:14-16 1Co 12:6; 13:4', books),
                         [('Exodus', 34029, 34029), ('Matthew', 5014, 5016), ('1 Corinthians', 12006, 12006),
                          ('1 Corinthians', 13004, 13004)])


class SwordLibraryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Ps 23', 'Psalms', 23, 6, 'OT', 19), ('Rom 8', 'Romans', 8, 39, 'NT', 45),
                                                               ('Ex 34', 'Exodus', 34, 35, 'OT', 2)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        folder = root / 'open'
        modules = root / 'modules'

        def pack(name, inner_dir):
            with zipfile.ZipFile(folder / 'SWORD' / f'{name}.zip', 'w') as z:
                for f in (modules / name).rglob('*'):
                    if f.is_file():
                        z.write(f, f.relative_to(modules / name))
        (folder / 'SWORD').mkdir(parents=True)
        sword_fixtures.commentary(modules / 'TDavid' / 'modules/comments/zcom/tdavid', 'ot', OT,
                                  {index(OT, 'Psalms', 23, 1): TREASURY}, wide=True)
        sword_fixtures.commentary(modules / 'MHC' / 'modules/comments/zcom4/mhc', 'nt', NT,
                                  {index(NT, 'Romans', 8, 0): 'Henry on the chapter.',
                                   **{index(NT, 'Romans', 8, v): 'Henry on ten to sixteen.' for v in range(10, 17)}}, wide=True)
        sword_fixtures.commentary(modules / 'Barnes' / 'modules/comments/zcom/barnes', 'nt', NT,
                                  {index(NT, 'Romans', 8, 15): 'Verse 15. Barnes, made up.'})
        # Wesley's index points the next chapter's heading and first verse back at 7:39's note.
        spill = 'Wesley on seven thirty-nine, made up.'
        sword_fixtures.commentary(modules / 'Wesley' / 'modules/comments/zcom/wesley', 'nt', NT,
                                  {index(NT, 'Romans', 7, 39): spill, index(NT, 'Romans', 8, 0): spill,
                                   index(NT, 'Romans', 8, 1): spill, index(NT, 'Romans', 8, 15): 'Wesley on fifteen, made up.'})
        # Luther's module repeats a book's preface and a placeholder on every chapter, and notes how it split a sermon.
        preface, placeholder = 'Preface to Romans, made up.', '<p>No Commentary on these verses is yet included.</p>'
        sword_fixtures.commentary(modules / 'Luther' / 'modules/comments/zcom/luther', 'nt', NT,
                                  {index(NT, 'Romans', 0, 0): preface, index(NT, 'Romans', 1, 0): preface,
                                   **{index(NT, 'Romans', 2, v): placeholder for v in range(1, 40)},
                                   index(NT, 'Romans', 8, 0): 'Luther on the chapter, made up.',
                                   index(NT, 'Romans', 8, 15): '[[The electronic version of this sermon is divided between '
                                                               'the verses of Rom 8:12-17.]] Luther on fifteen, made up.'})
        # The Catena's index marks where each section starts.
        sword_fixtures.commentary(modules / 'Catena' / 'modules/comments/zcom/catena', 'nt', NT,
                                  {index(NT, 'Romans', 8, 1): 'Ver. 1-4. Catena, made up.',
                                   index(NT, 'Romans', 8, 5): 'Ver. 5. Catena, made up.',
                                   index(NT, 'Romans', 8, 14): 'Ver. 14-17. Catena, made up.'})
        # Robertson introduces each book on its heading; his Greek carries the electronic text's marks.
        sword_fixtures.commentary(modules / 'RWP' / 'modules/comments/zcom/rwp', 'nt', NT,
                                  {index(NT, 'Romans', 0, 0): '<title>ROMANS</title> <div type="paragraph"/>Robertson '
                                                              'introduces, made up.<div type="paragraph"/>',
                                   index(NT, 'Romans', 8, 0): '<chapter osisID="Rom.8"/>',
                                   index(NT, 'Romans', 8, 15): '<catchWord>Made up</catchWord> (<foreign xml:lang="grc">'
                                                               'Hυιοθεσιας</foreign>). Robertson, made up.'})
        # Vincent from LaParola's pages: a heading above each note.
        vincent = folder / 'LaParola' / 'vincentsws'
        vincent.mkdir(parents=True)
        codes = 'MT MK LK JN AC RM C1 C2 GL EP PP CL H1 H2 T1 T2 TT PM HB JM P1 P2 J1 J2 J3 JD RV'.split()
        (vincent / 'info.json').write_text(json.dumps({'divisions': codes, 'sections': ['RM8']}))
        (vincent / 'RM8.html').write_text('<div class="section"><span class="v-num v-15">15&nbsp;</span>'
                                          '<span class="v RM8_15" data-id="RM8_15"><b>Made up (υἱοθεσίας)</b><br>'
                                          'Vincent, made up.<br><br></span>\n</div>', encoding='utf-8')
        sword_fixtures.zld(modules / 'ISBE' / 'modules/lexdict/zld/isbe/isbe',
                           {'ADOPTION': '<entryFree><p>Made up (<ref osisRef="Bible:Rom.8.15">Ro 8:15</ref>; '
                                        '<ref osisRef="Bible:Rom.8.15">15</ref>).</p></entryFree>',
                            'SPIRIT': '<p>Made up <ref osisRef="Bible:Rom.8.1-Rom.8.39">Ro 8</ref> '
                                      '<ref osisRef="Bible:Exod.34.29">Ex 34:29</ref></p>'})
        # Easton's repeats its title; Vine's links its Greek word; the Tract Society's references are only written.
        sword_fixtures.zld(modules / 'Easton' / 'modules/lexdict/zld/easton/easton',
                           {'ADOPTION': '<entryFree><title>Adoption</title>\n<p>Made up (<ref osisRef="Bible:Rom.8.15">Rom. 8:15</ref>).</p></entryFree>'})
        sword_fixtures.rawld(modules / 'AmTract' / 'modules/lexdict/rawld/amtract/amtract',
                             {'ADOPTION': '<p>Made up, Ro 8:15,23.</p>'})
        sword_fixtures.rawld(modules / 'TCR' / 'modules/lexdict/rawld/tcr/tcr',
                             {'ADOPTION': '<scripRef>Ro 8:15; Ex 34:29</scripRef><br /><b>--SEE</b> <term>SONSHIP</term>'})
        (modules / 'Xiphos/Vines' / 'modules/lexdict/rawld4/vines').mkdir(parents=True)
        self._vines(modules / 'Xiphos/Vines' / 'modules/lexdict/rawld4/vines/vines',
                    {'ADOPTION': 'Strongs <a href="sword://StrongsRealGreek/05206">5206</a>: made up, '
                                 '<scripRef passage="Rom. 8:15">Rom. 8:15</scripRef>.'})
        sword_fixtures.rawld(modules / 'Smith' / 'modules/lexdict/rawld/smith/smith',
                             {'ADOPTION': 'Made up. (<scripRef passage="ro 8:15,23">Romans 8:15,23</scripRef>)'})
        sword_fixtures.rawld(modules / 'Daily' / 'modules/lexdict/rawld/devotionals/daily/daily',
                             {'': 'module heading', '10.04': '<i>Morning</i>:<br />Made up.<br /><scripRef passage=" Ex 34:29 Ro 8:15,16"> x</scripRef>'
                                                             '<br /><i>Evening</i>:<br /><scripRef passage="Ps 23:1">x</scripRef>'})
        # SermonIndex's modules: Barnes's Old Testament, Trapp (opening with the KJV verse, an apostrophe
        # its conversion spaced, <br/> between paragraphs), the Pulpit Commentary written in sections.
        (folder / 'SWORD' / 'SermonIndex').mkdir()
        (folder / 'SWORD' / 'Xiphos').mkdir()
        (folder / 'HelloAO' / 'translations').mkdir(parents=True)
        kjv = {'books': [{'id': 'PSA', 'chapters': [{'chapter': {'number': 23, 'content': [
            {'type': 'verse', 'number': 1, 'content': ['The made-up first verse of the psalm.']}]}}]}]}
        (folder / 'HelloAO' / 'translations' / 'eng_kjv.json').write_text(json.dumps(kjv))
        sword_fixtures.commentary(modules / 'SermonIndex/sibarnes' / 'modules/comments/zcom/sibarnes', 'ot', OT,
                                  {index(OT, 'Psalms', 23, 1): 'Barnes on the psalm, made up.'})
        sword_fixtures.commentary(modules / 'SermonIndex/sibarnes' / 'modules/comments/zcom/sibarnes', 'nt', NT,
                                  {index(NT, 'Romans', 8, 15): 'A modernized Barnes, made up.'})
        sword_fixtures.commentary(modules / 'SermonIndex/sitrapp' / 'modules/comments/zcom/sitrapp', 'ot', OT,
                                  {index(OT, 'Psalms', 23, 1): '<div sID="1" type="x-p"/>Psalms 23:1 The made-up first verse of the psalm.'
                                                               '<br/>Ver. 1. The world’ s made-up note.<br/>A second paragraph.'})
        sword_fixtures.commentary(modules / 'SermonIndex/sipulpit' / 'modules/comments/zcom/sipulpit', 'ot', OT,
                                  {index(OT, 'Psalms', 23, 1): 'Pulpit on one to three, made up.',
                                   index(OT, 'Psalms', 23, 4): 'Pulpit on four onwards, made up.'})
        # The Fourfold Gospel (RawCom, GBF markup), and Xiphos's Augustine (RawCom4) with its placeholders.
        sword_fixtures.rawcom(modules / 'TFG' / 'modules/comments/rawcom/tfg', 'nt', NT,
                              {index(NT, 'Romans', 8, 15): '#Rom 8:15| McGarvey, made up.<CM>A second, made up.<RF>A footnote.<Rf>'})
        sword_fixtures.rawcom(modules / 'Xiphos/Augustin' / 'modules/comments/rawcom/augustin', 'nt', NT,
                              {**{index(NT, 'Romans', 7, v): 'This module only contains content from New Testament material and the Psalms.'
                                  for v in range(1, 40)},
                               **{index(NT, 'Romans', 8, v): 'Augustine on fourteen to sixteen, made up.' for v in (14, 15, 16)}}, wide=True)
        # unfoldingWord's Translation Notes (a TSV a book) and two Greek lexicons keyed to Strong's.
        (folder / 'unfoldingWord').mkdir()
        (folder / 'unfoldingWord' / 'tn_ROM.tsv').write_text(
            'Reference\tID\tTags\tSupportReference\tQuote\tOccurrence\tNote\n'
            'front:intro\tab12\t\t\t\t0\t# Introduction to Romans\\n\\nMade up.\n'
            '8:intro\tcd34\t\t\t\t0\t# Romans 8 Chapter Introduction\\n\\nMade up ([8:1](../08/01.md)).\n'
            '8:15\tef56\t\trc://*/ta/man/translate/figs-metaphor\tπνεῦμα υἱοθεσίας\t1\tThe **Spirit** here, made up.\n'
            '8:15\tgh78\t\t\tἈββά\t1\tA second note, made up. Alternate translation: [made up]\n', encoding='utf-8')
        sword_fixtures.zld(modules / 'MLStrong' / 'modules/lexdict/zld/mlstrong/dict',
                           {'05206': '<entryFree n="5206"><form><orth>υἱοθεσία</orth></form> <sense>adoption, made up</sense></entryFree>'})
        sword_fixtures.zld(modules / 'Dodson' / 'modules/lexdict/zld/dodson/dodson',
                           {'G5206': '<entryFree n="G5206"><foreign xml:lang="grc">υἱοθεσία</foreign><lb/>n.f.<lb/><def>adoption, made up</def></entryFree>'})
        for name, inner in [('MLStrong', ''), ('Dodson', '')]:
            pack(name, inner)
        # M'Cheyne's calendar: a month's title, a day with a mistyped osisRef and a one-chapter book.
        sword_fixtures.rawld(modules / 'Xiphos/mcheyne' / 'modules/lexdict/rawld/devotionals/mcheyne/mcheyne',
                             {'10.00': '<title>OCTOBER</title>',
                              '10.31': '<lb/>Family Reading: <reference osisRef="Exod.11">Exodus 11</reference>, '
                                       '<reference osisRef="Exod.12.1-Exod..12.21">12:1-21</reference>\r'
                                       '<lb/>Secret Reading: <reference osisRef="Hos.">Hosea 5</reference>\r'
                                       '<lb/>Secret Reading: <reference osisRef="Phlm">Philemon</reference>\r',
                              '02.29': '<lb/>NB. <hi type="italic">No readings for Leap Year Day.</hi>\r'})
        pack('Xiphos/mcheyne', '')
        # Pictures and hymns (server/media.py): Doré's woodcuts as a RawCom whose index ends an entry
        # short, as the real one does; a map; a hymn among the hymnal's index pages.
        dore = modules / 'Xiphos/dorewoodcutscom' / 'modules/comments/rawcom/dorewoodcutscom'
        shepherd = 'The Good Shepherd<br /><img src="/images/dore_psalm23.jpg"/>'
        sword_fixtures.rawcom(dore, 'ot', OT, {2: 'We credit the scans, made up.',
                                               **{index(OT, 'Psalms', 23, v): shepherd for v in (1, 2, 3)}})
        (dore / 'ot.vss').write_bytes((dore / 'ot.vss').read_bytes()[:-6])
        sword_fixtures.rawcom(dore, 'nt', NT, {index(NT, 'Romans', 8, 15): 'Adoption<br /><img src="/images/dore_romans8.jpg"/>'})
        (dore / 'images').mkdir()
        (dore / 'images/dore_psalm23.jpg').write_bytes(b'made-up jpeg one')
        (dore / 'images/dore_romans8.jpg').write_bytes(b'made-up jpeg two')
        maps = modules / 'Xiphos/absmaps' / 'modules/genbook/rawgenbook/absmaps'
        sword_fixtures.genbook(maps / 'maps', [(0, 'Introduction', 'Scanned, made up.'),
                                               (0, 'Voyages Of Paul', 'Voyages Of Paul<br /><img src="/images/voyages_of_paul.jpg"/>')])
        (maps / 'images').mkdir()
        (maps / 'images/voyages_of_paul.jpg').write_bytes(b'made-up map')
        hymnal = modules / 'Xiphos/openhymnal' / 'modules/genbook/rawgenbook/openhymnal'
        sword_fixtures.genbook(hymnal / 'openhymnal', [
            (0, 'Title_Page', '<h1>The Made-up Hymnal</h1><h3>Edition 2024</h3>'),
            (0, 'Hymns', '<h1>All Hymns</h1>'), (1, 'Alphabetical_M', '<h2>M</h2>'),
            (2, 'Made_Up_Grace', '<h3>Made-up Grace</h3>\n<p>\n1. Made up with sweet ac cord, the knee. \n</p><p>\n2. A second stanza. \n</p>'
                                 '<p><i>Words: Made Up, 1779. <br/>Music: \'Made\', 1831.<br/>copyright: public domain.  This score is a part '
                                 'of the Open Hymnal Project, 2005 Revision.</i></p><p><img src="/images/Made_Up.gif"/></p>'
                                 '<p><scripRef passage="Ps.23.1">Ps 23:1</scripRef>, <scripRef passage="Rom.8.15-Rom.8.16">Rom 8:15-16</scripRef></p>'),
            (1, 'Topical_Index', '<h3>An index, not a hymn</h3>')])
        (hymnal / 'images').mkdir()
        (hymnal / 'images/Made_Up.gif').write_bytes(b'GIF89a made up')
        for name in ('Xiphos/dorewoodcutscom', 'Xiphos/absmaps', 'Xiphos/openhymnal'):
            pack(name, '')
        for name, inner in [('TDavid', ''), ('MHC', ''), ('Barnes', ''), ('Wesley', ''), ('Luther', ''), ('Catena', ''),
                            ('RWP', ''), ('ISBE', ''), ('Smith', ''), ('Daily', ''), ('SermonIndex/sibarnes', ''),
                            ('SermonIndex/sitrapp', ''), ('SermonIndex/sipulpit', ''), ('TFG', ''), ('Xiphos/Augustin', ''),
                            ('Easton', ''), ('AmTract', ''), ('TCR', ''), ('Xiphos/Vines', '')]:
            pack(name, inner)
        with mock.patch.object(library, 'kjv_layouts', return_value=(OT, NT)), redirect_stdout(io.StringIO()):
            self.parts = library.load(self.home, folder)

    @staticmethod
    def _vines(path, entries):
        """A RawLD4 dictionary: 4-byte offsets and sizes."""
        import struct
        data, index = b'', b''
        for key, text in entries.items():
            chunk = f'{key}\n{text}'.encode()
            index += struct.pack('<II', len(data), len(chunk))
            data += chunk
        path.with_suffix('.idx').write_bytes(index)
        path.with_suffix('.dat').write_bytes(data)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_translation_notes_and_greek_lexicons(self):
        romans = {c['id']: c for c in library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['commentaries']}
        notes = romans['translation-notes']
        self.assertEqual(notes['entries'][0]['text'], 'πνεῦμα υἱοθεσίας: The Spirit here, made up.\n\n'
                                                      'Ἀββά: A second note, made up. Alternate translation: [made up]')
        self.assertIn('unfoldingword.org/utn', notes['licence'])
        self.assertNotIn('®', notes['name'])  # adapted, so named without the trademark
        column = library.chapter_commentary(self.home, {'book': 'Romans', 'chapter': '8', 'source': 'translation-notes'})['commentary']
        self.assertEqual(column['overview'], 'Romans 8 Chapter Introduction\n\nMade up (8:1).')
        self.assertEqual(library.introduction(self.home, {'book': 'Romans', 'source': 'translation-notes'})['text'],
                         'Introduction to Romans\n\nMade up.')
        db = sqlite3.connect(library.database(self.home))
        self.assertEqual(db.execute("SELECT source,headword,text FROM lexicon WHERE strong='G5206' ORDER BY source").fetchall(),
                         [('dodson', 'υἱοθεσία', 'n.f. adoption, made up'), ('middle-liddell', 'υἱοθεσία', 'adoption, made up')])
        db.close()

    def test_pictures_maps_and_hymns(self):
        db = sqlite3.connect(library.database(self.home))
        pictures = db.execute('SELECT p.source,p.title,p.image,r.book,r.start,r.finish FROM pictures p JOIN picture_refs r ON r.picture=p.id '
                              'ORDER BY p.id').fetchall()
        self.assertEqual(pictures, [('dore', 'The Good Shepherd', b'made-up jpeg one', 'Psalms', 23001, 23003),
                                    ('dore', 'Adoption', b'made-up jpeg two', 'Romans', 8015, 8015),
                                    ('abs-maps', 'Voyages Of Paul', b'made-up map', 'Acts', 1000, 999999)])  # a map goes with its book
        hymn = db.execute('SELECT id,title,text,credits,copyright,score FROM hymns').fetchall()
        self.assertEqual(len(hymn), 1)  # the title page and index aren't hymns
        self.assertEqual(hymn[0][1:], ('Made-up Grace', '1. Made up with sweet accord, the knee.\n\n2. A second stanza.',
                                       "Words: Made Up, 1779.\nMusic: 'Made', 1831.", 'public domain.', b'GIF89a made up'))
        self.assertEqual(db.execute('SELECT book,start,finish FROM hymn_refs').fetchall(), [('Psalms', 23001, 23001), ('Romans', 8015, 8016)])
        self.assertEqual(dict(db.execute("SELECT id,kind FROM sources WHERE kind IN ('pictures','maps','hymns')")),
                         {'dore': 'pictures', 'abs-maps': 'maps', 'open-hymnal': 'hymns'})
        db.close()

    def test_mcheynes_calendar(self):
        db = sqlite3.connect(library.database(self.home))
        days = {d: json.loads(r) for d, r in db.execute("SELECT day,readings FROM reading_calendar WHERE plan='mcheyne'")}
        self.assertEqual(days, {'10-31': ['Exodus 11', 'Exodus 12:1-21', 'Hosea 5', 'Philemon 1'], '02-29': []})
        self.assertEqual(db.execute("SELECT kind,rows FROM sources WHERE id='mcheyne'").fetchone(), ('calendar', 2))
        db.close()

    def test_more_dictionaries_and_thompsons_topics(self):
        db = sqlite3.connect(library.database(self.home))
        db.row_factory = sqlite3.Row
        rows = {r['source']: r for r in db.execute("SELECT * FROM articles WHERE title='Adoption'")}
        self.assertEqual(rows['easton']['text'], 'Made up (Rom. 8:15).')  # without the repeated title
        refs = lambda source: [tuple(r) for r in db.execute('SELECT book,start,finish FROM article_refs WHERE article=?', (rows[source]['id'],))]
        self.assertEqual(refs('easton'), [('Romans', 8015, 8015)])
        self.assertEqual(refs('ats'), [('Romans', 8015, 8015), ('Romans', 8023, 8023)])  # written references read
        self.assertEqual(refs('vine'), [('Romans', 8015, 8015)])
        self.assertEqual([tuple(r) for r in db.execute('SELECT strong FROM article_strongs WHERE article=?', (rows['vine']['id'],))], [('G5206',)])
        shorts = dict(db.execute("SELECT id,short FROM sources WHERE kind='dictionary'"))
        self.assertEqual([shorts[s] for s in ('easton', 'ats', 'vine')], ['Easton', 'ATS', 'Vine'])
        topic = db.execute("SELECT * FROM topics WHERE source='thompson'").fetchone()
        self.assertEqual((topic['name'], topic['refs']), ('Adoption', 2))
        self.assertEqual([tuple(r) for r in db.execute('SELECT heading,book,start FROM topic_refs WHERE topic=? ORDER BY ord', (topic['id'],))],
                         [('', 'Romans', 8015), ('', 'Exodus', 34029)])  # its "--SEE" pointer isn't a heading
        db.close()

    def test_sword_commentaries_load_with_ranges_and_overviews(self):
        self.assertEqual(self.parts, 27)  # thirteen commentaries, the KJV, Thompson's topics, Daily Light, M'Cheyne, five dictionaries, two lexicons, Doré, a map, the hymnal
        psalm = {c['id']: c for c in library.commentary(self.home, {'book': 'Psalms', 'chapter': '23', 'start': '4', 'end': '4'})['commentaries']}
        td = psalm['treasury-of-david']
        self.assertEqual([(e['verse'], e['last']) for e in td['entries']], [(4, 4), (4, 6)])
        self.assertTrue(td['overview'].startswith('A made-up overview.'))
        romans = {c['id']: c for c in library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['commentaries']}
        self.assertEqual([(e['verse'], e['last'], e['text']) for e in romans['matthew-henry']['entries']], [(10, 16, 'Henry on ten to sixteen.')])
        self.assertEqual(romans['matthew-henry']['overview'], 'Henry on the chapter.')
        self.assertEqual(romans['barnes']['entries'][0]['text'], 'Verse 15. Barnes, made up.')
        self.assertIn('CrossWire', romans['barnes']['licence'])

    def test_more_commentaries_from_sermonindex_and_xiphos(self):
        verse = lambda book, chapter, v: {c['id']: c for c in library.commentary(
            self.home, {'book': book, 'chapter': str(chapter), 'start': str(v), 'end': str(v)})['commentaries']}
        psalm = verse('Psalms', 23, 1)
        # Barnes: CrossWire's New Testament, SermonIndex's Old (not its modernized New).
        self.assertEqual(psalm['barnes']['entries'][0]['text'], 'Barnes on the psalm, made up.')
        self.assertEqual(verse('Romans', 8, 15)['barnes']['entries'][0]['text'], 'Verse 15. Barnes, made up.')
        # Trapp without the KJV verse it opens with, its apostrophe closed up, its <br/> a new paragraph.
        self.assertEqual(psalm['trapp']['entries'][0]['text'], 'Ver. 1. The world’s made-up note.\n\nA second paragraph.')
        self.assertIn('SermonIndex', psalm['trapp']['licence'])
        self.assertNotIn('CrossWire', psalm['trapp']['licence'])
        # A work in sections: each runs to the next.
        pulpit = library.chapter_commentary(self.home, {'book': 'Psalms', 'chapter': '23', 'source': 'pulpit'})['commentary']
        self.assertEqual([(e['verse'], e['last']) for e in pulpit['entries']], [(1, 3), (4, 999)])
        # GBF: <CM> a paragraph, the footnote and the link marker left out.
        romans = verse('Romans', 8, 15)
        self.assertEqual(romans['fourfold-gospel']['entries'][0]['text'], 'McGarvey, made up.\n\nA second, made up.')
        # Augustine's own range, and nothing from its placeholders.
        self.assertEqual([(e['verse'], e['last']) for e in romans['augustine']['entries']], [(14, 16)])
        self.assertEqual(library.chapter_commentary(self.home, {'book': 'Romans', 'chapter': '7', 'source': 'augustine'})['commentary']['entries'], [])
        # The menus' groups.
        db = sqlite3.connect(library.database(self.home))
        groups = dict(db.execute('SELECT source,grp FROM source_groups'))
        db.close()
        self.assertEqual([groups[c] for c in ('barnes', 'trapp', 'pulpit', 'fourfold-gospel', 'augustine')],
                         ['Whole Bible', 'Whole Bible', 'Preaching and exposition', 'On single books', 'Fathers and Reformers'])

    def test_wesley_luther_and_the_catena_keep_their_own_text(self):
        on = lambda source, chapter=8: library.chapter_commentary(self.home, {'book': 'Romans', 'chapter': str(chapter), 'source': source})
        wesley = on('wesley')['commentary']
        self.assertEqual([(e['verse'], e['last']) for e in wesley['entries']], [(15, 15)])  # 7:39's note stays on 7:39
        self.assertIsNone(wesley['overview'])
        self.assertEqual([(e['verse'], e['last']) for e in on('wesley', 7)['commentary']['entries']], [(39, 39)])
        luther = on('luther')['commentary']
        self.assertEqual([e['text'] for e in luther['entries']], ['Luther on fifteen, made up.'])
        self.assertEqual(luther['overview'], 'Luther on the chapter, made up.')
        self.assertTrue(luther['introduction'])
        self.assertEqual(library.introduction(self.home, {'book': 'Romans', 'source': 'luther'})['text'], 'Preface to Romans, made up.')
        for chapter in (1, 2):  # the repeated preface and the placeholder are gone
            self.assertEqual(on('luther', chapter)['commentary']['entries'], [])
            self.assertIsNone(on('luther', chapter)['commentary']['overview'])
        catena = on('catena-aurea')['commentary']
        self.assertEqual([(e['verse'], e['last']) for e in catena['entries']], [(1, 4), (5, 13), (14, 999)])
        self.assertTrue(catena['sections'])
        # The verse panel finds the Catena's section that takes in verse 16.
        verse = {c['id']: c for c in library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '16', 'end': '16'})['commentaries']}
        self.assertEqual(verse['catena-aurea']['entries'][0]['text'], 'Ver. 14-17. Catena, made up.')

    def test_word_studies_load_with_their_greek_and_introductions(self):
        verse = {c['id']: c for c in library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['commentaries']}
        robertson, vincent = verse['robertson'], verse['vincent']
        self.assertEqual([(e['verse'], e['last'], e['text']) for e in robertson['entries']], [(15, 15, 'Made up (Ὑιοθεσιας). Robertson, made up.')])
        self.assertIsNone(robertson['overview'])  # the chapter heading holds no text
        self.assertTrue(robertson['introduction'])
        self.assertEqual(library.introduction(self.home, {'book': 'Romans', 'source': 'robertson'})['text'],
                         'ROMANS\n\nRobertson introduces, made up.')
        self.assertIn('Broadman', robertson['licence'])
        self.assertEqual([(e['verse'], e['text']) for e in vincent['entries']], [(15, 'Made up (υἱοθεσίας)\nVincent, made up.')])
        self.assertFalse(vincent['introduction'])
        self.assertIn('LaParola', vincent['licence'])
        # Verse by verse: a verse with no note of its own shows the nearest earlier one, marked.
        later = {c['id']: c for c in library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '16', 'end': '16'})['commentaries']}
        self.assertTrue(later['vincent']['entries'][0]['earlier'])

    def test_a_chapter_lists_what_each_commentary_has(self):
        r = library.chapter_commentary(self.home, {'book': 'Romans', 'chapter': '8'})
        self.assertIsNone(r['commentary'])
        counts = {s['id']: (s['count'], s['overview']) for s in r['sources']}
        self.assertEqual(counts['matthew-henry'], (1, True))
        self.assertEqual(counts['catena-aurea'], (3, False))
        self.assertEqual(counts['luther'], (1, True))
        self.assertEqual(counts['treasury-of-david'], (0, False))
        self.assertEqual([s['id'] for s in r['sources']], ['treasury-of-david', 'matthew-henry', 'barnes', 'robertson', 'vincent',
                                                       'wesley', 'luther', 'catena-aurea', 'pulpit', 'trapp',
                                                       'fourfold-gospel', 'augustine', 'translation-notes'])
        henry = library.chapter_commentary(self.home, {'book': 'Romans', 'chapter': '8', 'source': 'matthew-henry'})['commentary']
        self.assertEqual([(e['verse'], e['last'], e['text']) for e in henry['entries']], [(10, 16, 'Henry on ten to sixteen.')])
        self.assertEqual(henry['overview'], 'Henry on the chapter.')
        with self.assertRaises(ValueError):
            library.chapter_commentary(self.home, {'book': 'Nowhere', 'chapter': '1'})

    def test_dictionaries_cite_verses(self):
        found = library.articles_for(self.db, self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['articles']
        # Each article once although ISBE's cites the verse twice; the ISBE before Smith's, then the most specific.
        self.assertEqual([(a['source'], a['title']) for a in found], [('isbe', 'Adoption'), ('isbe', 'Spirit'), ('smith', 'Adoption'),
                                                                     ('easton', 'Adoption'), ('vine', 'Adoption'), ('ats', 'Adoption')])
        a = library.article(self.db, self.home, {'id': found[2]['id']})
        self.assertEqual([p['label'] for p in a['passages']], ['Romans 8:15', 'Romans 8:23'])
        self.assertEqual(a['also'][0]['source'], 'isbe')
        self.assertEqual([x['title'] for x in library.find_articles(self.home, 'adoption', exact=True)], ['Adoption'] * 5)  # five dictionaries
        self.assertEqual(library.counts(self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['dictionary'], 6)

    def test_daily_light_reads_in_your_bible(self):
        light = library.devotional(self.db, self.home, {'day': '10-04'})['daily_light']
        self.assertEqual([(x['time'], [p['label'] for p in x['passages']]) for x in light],
                         [('morning', ['Exodus 34:29', 'Romans 8:15', 'Romans 8:16']), ('evening', ['Psalm 23:1'])])
        self.assertEqual(light[1]['passages'][0]['verses'][0]['text'], 'Synthetic psalms 23:1 words.')


if __name__ == '__main__':
    unittest.main()
