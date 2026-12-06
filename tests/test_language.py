"""BDB, the full LSJ and the grammars (server/language.py, lexicons.py, grammars.py), from made-up
fixtures in each source's real format; none of it is any lexicon's or grammar's text."""
import io
import json
import sqlite3
import tarfile
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path

from server import cli, grammars, language, library, lexicons, mcp

ROOT = 'Brown-Driver-Briggs-Enhanced-5a7a632d6923641c4a71dbf23df719711e3d2041'
# A made-up entry shaped like BDB-Enhanced's HTML: pretty-printed, a numeral, a picture of another
# script, a stem with its references (Hebrew verse numbers), senses, a cross-link and the editors' marks.
ENTRY = '''<html><head><link rel="stylesheet" href="style.css"></head>
<h1>
    <entry onclick="bdbid('BDB1300')">BDB1300</entry> [<entry onclick="sn('H1254')">H1254</entry>]
</h1>
<language>Biblical Hebrew</language>
<p> I. <bdbheb>בָּרָא</bdbheb><sub>53</sub>
    <pos>verb</pos>
    <primary>make up, invent</primary> (compare Arabic
    <placeholder7 /> a made-up cognate) see <bdbheb><reflink>ברה</reflink></bdbheb>; seldom except in (<lookup onclick="bdbabb('P')">
        <reflink>P</reflink>
    </lookup>) —
<div class="stem">
    <stem>Qal</stem>
    <conj>Perfect</conj>
    <ref ref="Gen 1:1" b="1" cBegin="1" vBegin="1" cEnd="1" vEnd="1" onclick="bcv(1,1,1)">Gen 1:1</ref> + 3 t.; <checkingNeeded />
    <div class="sense">
        <sense>1.</sense> of a made-up thing <ref ref="Ps 51:12" b="19" cBegin="51" vBegin="12" cEnd="51" vEnd="12">Ps
            51:12
        </ref>; <highlight>invent anew</highlight> <wrongReferenceRemoved /><ref ref="Ps 51:12" b="19" cBegin="51" vBegin="12" cEnd="51"
            vEnd="14">Ps 51:12-14</ref>.
    </div>
</div>
</p>
<hr>
<p>
    <bdbheb>בָּרָה</bdbheb> see <bdbheb><reflink>ברא</reflink></bdbheb>.
</p>
<hr>
</html>'''
ARAMAIC = '''<html><h1><entry>BDB9001</entry></h1><language>Biblical Aramaic</language>
<p><bdbarc>מְלַךְ</bdbarc> <pos>noun</pos> <primary>made-up counsel</primary> <ref ref="Dan 4:24" b="27" cBegin="4" vBegin="24">Dan 4:24</ref>.</p></html>'''
GIF = b'GIF89a\x01\x00\x01\x00\x80\x00\x00\x00\x00\x00\xff\xff\xff!\xf9\x04\x01\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;'
# Hebrew verse numbers -> NASB95's, as library.hebrew_numbering reads them from TAHOT.
HEBREW = {('Psalms', 51, 12): ('Psalms', 51, 10), ('Psalms', 51, 14): ('Psalms', 51, 12), ('Daniel', 4, 24): ('Daniel', 4, 27),
          ('Psalms', 3, 2): ('Psalms', 3, 1)}

LSJ_HEADER = ('﻿TFLSJ - Translators Formatted full LSJ Bible lexicon 0-5624 - STEPBible.org CC BY\n'
              'eStrong\tdStrong\tuStrong\tGreek\tTransliteration\tMorph\tGloss\tLSJ Meaning\n'
              '=========\n\n')
LSJ_ROWS = [
    ['G0025', 'G0025 =', 'G0025', 'ἀγαπάω', 'agapaō', 'G:V', 'to love',
     '<b> ἀγαπάω</b>, <br /> (made-up forms[<a href="javascript:void(0)" title=" 4th c.BC: A made-up author “Work” 1.2">Refs 4th c.BC+</a>]'
     '<br /><Level2><b>__I</b></Level2> <b>made-up sense,</b> see at {ἀγαπάζω}, [<a href="javascript:void(0)" '
     'title=" NT.John.3.16, LXX.Gen.22.2">NT+LXX</a>]<br /><Level3><b>__2</b></Level3> <i>passive</i> made up'],
    ['G0007', 'G0007G = the Greek of', 'H0029I', 'Ἀβιά', 'Abia', 'N:N-M-P', 'Abijah',
     ' <b>Ἀβιά</b>, indecl., <BR /> <b>Abia</b> (<ref=\'3Ki.14.1\'>3Ki.14:1</ref>): <ref=\'Mat.1.7\'>Mat.1:7</ref>, '
     '<ref=\'Luk.1.5; 3.23\'>Luk.1:5, 3:23</ref>.'],
    ['G0007', 'G0007H = the Greek of', 'H0029L', 'Ἀβιά', 'Abia', 'N:N-M-P', 'Abijah',
     ' <b>Ἀβιά</b>, indecl., <BR /> <b>Abia</b> (<ref=\'3Ki.14.1\'>3Ki.14:1</ref>): <ref=\'Mat.1.7\'>Mat.1:7</ref>, '
     '<ref=\'Luk.1.5; 3.23\'>Luk.1:5, 3:23</ref>.'],
]

INDEX = '''.. toctree::
   :maxdepth: 2

   front
   stem
   stem_qal
   verb_perfect
   empty_page
   stem_copy
'''
UGG_INDEX = '''.. toctree::
   :maxdepth: 2

   tense
      aorist <tense_aorist>
   mood
      optative <mood_optative>
   particle_error
'''
UHG = {
    'content/index.rst': INDEX,
    'content/front.rst': ':github_url: x\n\n.. _front:\n\nunfoldingWord® Hebrew Grammar\n=============================\n\n'
                         'Introduction\n------------\n\nThe unfoldingWord® Hebrew Grammar is a made-up test.\n',
    'content/stem.rst': '.. _stem:\n\nStem Formation\n==============\n\nSummary\n-------\n\nMade-up words on stems.\n',
    'content/stem_qal.rst': '.. _stem_qal:\n\nStem Qal\n========\n\nSummary\n-------\n\n.. include:: includes/qal-summary.rst\n\n'
                            'Article\n-------\n\nThe Qal is a :ref:`stem formation<stem>`; see :ref:`perfect copulative<verb_perfect-copulative>`.\n\n'
                            '* one made-up point\n\n  * a point under it\n\n.. note:: A made-up note\n          over two lines.\n',
    'content/includes/qal-summary.rst': 'A made-up summary of the Qal.\n',
    'content/verb_perfect.rst': '.. _verb_perfect:\n\nVerb Perfect\n============\n\nForm\n----\n\n'
                                '.. csv-table:: Made-up Paradigm\n  :header-rows: 1\n\n  Parsing,Hebrew,Gloss\n  third person,קָטַל,he made\n\n'
                                'Function\n--------\n\n.. csv-table:: Example: PSA 3:2 — made up\n\n  רַ֝בִּ֗ים קָמִ֥ים\n  **rabbim** qamim\n'
                                '  **many** rising, unquoted\n  many are made up\n\n.. _verb_perfect-copulative:\n\nPerfect copulative\n'
                                '~~~~~~~~~~~~~~~~~~\n\nMade-up words on the copulative.\n\nEmpty heading\n~~~~~~~~~~~~~\n',
    'content/empty_page.rst': '.. _empty_page:\n\nEmpty page\n==========\n\nGlossary\n--------\n\nArticle\n-------\n',
    # An older copy of another page under that page's title (as the Aramaic grammar's state_determined).
    'content/stem_copy.rst': '.. _stem_copy:\n\nStem Qal\n========\n\nSummary\n-------\n\nAn older made-up copy.\n',
}
UGG = {
    'content/index.rst': UGG_INDEX,
    'content/tense.rst': '.. _tense:\n\nTense\n=====\n\nGlossary\n--------\n\nMade-up words on tense.\n',
    'content/tense_aorist.rst': '.. _tense_aorist:\n\nTense aorist\n============\n\nGlossary\n--------\n\n**Aorist** is made up. '
                                'See `the paradigms <https://ugg.readthedocs.io/en/latest/tense.html#x>`_ and John 3:16.\n',
    'content/mood.rst': '.. _mood:\n\nMood\n====\n\nGlossary\n--------\n\n.. include:: en_uhg/content/includes/qal-summary.rst\n',
    'content/mood_optative.rst': '.. _mood_optative:\n\nMood optative\n=============\n\nGlossary     [UNDER CONSTRUCTION]\n--------\n\n'
                                 'Made-up words, unfinished.\n',
    'content/particle_error.rst': '.. _particle_error:\n\nParticle error\n==============\n\nGlossary\n--------\n\nArticle\n-------\n',
}


def zip_of(path, repo, files):
    with zipfile.ZipFile(path, 'w') as z:
        for name, text in files.items():
            z.writestr(f'{repo}/{name}', text)


class LanguageFixture(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        f = root / 'open'
        (f / 'unfoldingWord' / 'BDB').mkdir(parents=True)
        (f / 'unfoldingWord' / 'grammars').mkdir(parents=True)
        (f / 'STEPBible' / 'Lexicons').mkdir(parents=True)
        with tarfile.open(f / lexicons.BDB_FILE, 'w:gz') as tar:
            for name, data in [('Entries/BDB1300.html', ENTRY.encode()), ('Entries/BDB9001.html', ARAMAIC.encode()),
                               ('bdbToStrongsMapping.csv', 'bdb,strongs,LemmaGuess\nBDB1300,H1254,ברא\nBDB1300,H0430,ברא\n'
                                                           'BDB9001,H4430,מלך\n'.encode()),
                               ('placeholders.csv', ',LanguageGuess,bdb,concordance,placeholder\n0,Arabic,BDB1300,"x",7\n'.encode()),
                               ('Placeholders/7.gif', GIF)]:
                info = tarfile.TarInfo(f'{ROOT}/{name}')
                info.size = len(data)
                tar.addfile(info, io.BytesIO(data))
        (f / 'STEPBible' / 'Lexicons' / lexicons.LSJ_FILES[0]).write_text(
            LSJ_HEADER + '\n'.join('\t'.join(r) for r in LSJ_ROWS) + '\n', encoding='utf-8')
        zip_of(f / 'unfoldingWord/grammars/en_uhg-ddad74f.zip', 'en_uhg', UHG)
        zip_of(f / 'unfoldingWord/grammars/en_ugg-e358acb.zip', 'en_ugg', UGG)
        self.folder = f
        self.home = root / 'home'
        self.home.mkdir()
        db = sqlite3.connect(library.database(self.home))
        db.executescript(library.SCHEMA)
        with redirect_stdout(io.StringIO()):
            self.loaded = language.load(db, f, print, HEBREW)
        db.commit()
        db.close()
        self.db = library.connect(self.home)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def entry(self, source, key):
        row = self.db.execute('SELECT * FROM language_entries WHERE source=? AND key=?', (source, key)).fetchone()
        return row, language.decompress(row['body']) if row else None


class LexiconTests(LanguageFixture):
    def test_bdb_keeps_its_structure_references_and_pictures(self):
        self.assertEqual(self.loaded, 4)  # BDB, LSJ, two grammars
        row, blocks = self.entry('bdb', 'BDB1300')
        self.assertEqual((row['title'], row['lemma'], row['language']), ('I. בָּרָא', 'בָּרָא', 'hbo'))
        # The headword's paragraph, the stem a level in, its sense two levels in, a rule, the next headword.
        self.assertEqual([(b['t'], b.get('l', 0)) for b in blocks], [('p', 0), ('p', 1), ('p', 2), ('hr', 0), ('p', 0)])
        first = blocks[0]['s']
        self.assertIn({'t': '53', 'y': 'sub'}, first)
        self.assertIn({'t': 'make up, invent', 'y': 'b'}, first)
        self.assertIn({'g': '7', 'a': 'Arabic'}, first)
        self.assertIn({'k': 'ברה', 'q': 'ברה'}, first)
        words = language.plain_spans(first)
        self.assertIn('בָּרָא₅₃ verb make up, invent (compare Arabic ⟨Arabic⟩ a made-up cognate)', words)
        self.assertIn('seldom except in (P) —', words)  # the pretty-printer's spaces closed up
        # Hebrew verse numbers given as NASB95's, the label with them; the editors' marks gone.
        sense = blocks[2]['s']
        refs = [s for s in sense if isinstance(s, dict) and 'r' in s]
        self.assertEqual(refs[0], {'r': 'Ps 51:10', 'b': 'Psalms', 's': 51010, 'f': 51010})
        self.assertEqual(refs[1], {'r': 'Ps 51:10–12', 'b': 'Psalms', 's': 51010, 'f': 51012})
        self.assertNotIn('checking', row['text'].lower())
        self.assertEqual(blocks[1]['s'][-2]['r'], 'Gen 1:1')
        self.assertEqual(row['refs'], 3)
        self.assertEqual([r[0] for r in self.db.execute('SELECT strong FROM language_strongs WHERE entry=? ORDER BY rank', (row['id'],))],
                         ['H1254', 'H0430'])
        image = self.db.execute("SELECT alt,data FROM language_images WHERE source='bdb' AND name='7'").fetchone()
        self.assertEqual((image['alt'], image['data'][:6]), ('Arabic', b'GIF89a'))
        aramaic, blocks = self.entry('bdb', 'BDB9001')
        self.assertEqual(aramaic['language'], 'arc')
        self.assertEqual([s for s in blocks[0]['s'] if isinstance(s, dict) and 'r' in s][0]['r'], 'Dan 4:27')

    def test_lsj_keeps_senses_citations_and_shared_entries(self):
        row, blocks = self.entry('lsj', 'G0025')
        self.assertEqual(row['title'], 'ἀγαπάω')
        self.assertEqual([b.get('l', 0) for b in blocks], [0, 0, 1, 2])
        citation = next(s for s in blocks[1]['s'] if isinstance(s, dict) and 'c' in s)
        self.assertEqual(citation['c'], 'Refs 4th c.BC+')
        self.assertEqual(language.plain_spans(citation['n']), '4th c.BC: A made-up author “Work” 1.2')
        nt = next(s for s in blocks[2]['s'] if isinstance(s, dict) and 'c' in s)
        self.assertIn({'r': 'John 3:16', 'b': 'John', 's': 3016, 'f': 3016}, nt['n'])
        self.assertIn('LXX.Gen.22.2', language.plain_spans(nt['n']))  # the Septuagint's numbering stays as written
        self.assertIn({'k': 'ἀγαπάζω', 'q': 'ἀγαπάζω'}, blocks[2]['s'])
        self.assertTrue(language.plain_spans(blocks[2]['s']).startswith('I made-up sense'))
        # Two extended numbers sharing one entry: one entry, both numbers (and the plain one).
        rows = self.db.execute("SELECT * FROM language_entries WHERE source='lsj'").fetchall()
        self.assertEqual(len(rows), 2)
        shared = next(r for r in rows if r['key'] == 'G0007G')
        self.assertEqual([r[0] for r in self.db.execute('SELECT strong FROM language_strongs WHERE entry=? ORDER BY rank', (shared['id'],))],
                         ['G0007G', 'G0007', 'G0007H'])
        blocks = language.decompress(shared['body'])
        refs = [s for b in blocks for s in b['s'] if isinstance(s, dict) and 'r' in s]
        self.assertEqual([r['r'] for r in refs], ['Mat 1:7', 'Luk 1:5', '3:23'])
        self.assertIn('3Ki.14:1', shared['text'])  # Kingdoms, as the source cites it, not a link

    def test_lookup_by_number_extended_number_or_headword(self):
        self.assertEqual([r['key'] for r in language.lexicon_entries(self.db, 'H1254A')], ['BDB1300'])
        self.assertEqual([r['key'] for r in language.lexicon_entries(self.db, 'h430')], ['BDB1300'])
        self.assertEqual([r['key'] for r in language.lexicon_entries(self.db, 'G0007H')], ['G0007G'])
        self.assertEqual([r['key'] for r in language.lexicon_entries(self.db, 'ברא')], ['BDB1300'])
        self.assertEqual([r['key'] for r in language.lexicon_entries(self.db, 'αγαπαω')], ['G0025'])
        self.assertEqual(language.lexicon_entries(self.db, 'G9999'), [])


class GrammarTests(LanguageFixture):
    def test_articles_with_includes_tables_examples_and_links(self):
        row, blocks = self.entry('uhg', 'stem_qal')
        self.assertEqual((row['title'], row['parent']), ('Stem Qal', 'stem'))
        kinds = [(b['t'], b.get('l', 0)) for b in blocks]
        self.assertEqual(kinds, [('h', 1), ('p', 0), ('h', 1), ('p', 0), ('li', 0), ('li', 1), ('note', 0)])
        self.assertEqual(blocks[1]['s'], ['A made-up summary of the Qal.'])  # put in from includes/
        self.assertIn({'k': 'stem formation', 'e': 'stem'}, blocks[3]['s'])
        self.assertIn({'k': 'perfect copulative', 'e': 'verb_perfect', 'a': 'verb_perfect-copulative'}, blocks[3]['s'])
        self.assertEqual(blocks[6], {'t': 'note', 'k': 'Note', 's': ['A made-up note over two lines.']})
        row, blocks = self.entry('uhg', 'verb_perfect')
        table = next(b for b in blocks if b['t'] == 'tb' and not b.get('ex'))
        self.assertEqual((table['h'], len(table['rows']), table['rows'][1][1]['s']), (1, 2, ['קָטַל']))
        example = next(b for b in blocks if b.get('ex'))
        self.assertEqual(example['c'][1], {'r': 'Psalms 3:1', 'b': 'Psalms', 's': 3001, 'f': 3001})  # Hebrew 3:2
        self.assertEqual(language.plain_spans(example['rows'][2][0]['s']), 'many rising, unquoted')  # rejoined
        self.assertEqual(example['rows'][1][0]['s'][0], {'t': 'rabbim', 'y': 'b'})
        anchored = next(b for b in blocks if b.get('a'))
        self.assertEqual((anchored['a'], language.plain_spans(anchored['s'])), ('verb_perfect-copulative', 'Perfect copulative'))
        self.assertNotIn('Empty heading', row['text'])  # a heading with nothing under it
        self.assertEqual(row['refs'], 1)

    def test_empty_pages_left_out_unfinished_marked_trademark_dropped(self):
        keys = [r[0] for r in self.db.execute("SELECT key FROM language_entries WHERE source='uhg' ORDER BY sort")]
        self.assertEqual(keys, ['front', 'stem', 'stem_qal', 'verb_perfect'])
        front, _ = self.entry('uhg', 'front')
        self.assertEqual(front['title'], 'Hebrew Grammar')
        self.assertNotIn('unfoldingWord', front['text'])
        self.assertIsNone(self.entry('ugg', 'particle_error')[0])
        optative, blocks = self.entry('ugg', 'mood_optative')
        self.assertEqual((optative['unfinished'], optative['parent']), (1, 'mood'))
        self.assertIn('UNDER CONSTRUCTION', language.plain_blocks(blocks))
        self.assertEqual(self.entry('ugg', 'tense_aorist')[0]['unfinished'], 0)
        # Another grammar's include, a link out to its own pages as a link within, a reference in the words.
        self.assertEqual(self.entry('ugg', 'mood')[1][1]['s'], ['A made-up summary of the Qal.'])
        aorist = self.entry('ugg', 'tense_aorist')[1][1]['s']
        self.assertIn({'k': 'the paradigms', 'e': 'tense'}, aorist)
        self.assertIn({'r': 'John 3:16', 'b': 'John', 's': 3016, 'f': 3016}, aorist)
        sources = language.source_rows(self.db, 'grammar')
        self.assertNotIn('unfoldingWord®', sources['uhg']['name'])
        self.assertIn('original work by unfoldingWord', sources['uhg']['licence'])

    def test_a_parsing_names_its_articles(self):
        self.assertEqual(language.grammar_terms('HVqp3ms'), [
            ('uhg', 'stem_qal', 'Qal'), ('uhg', 'verb_perfect', 'perfect'), ('uhg', 'person_third', 'third person'),
            ('uhg', 'gender_masculine', 'masculine'), ('uhg', 'number_singular', 'singular')])
        self.assertEqual([k for _, k, _ in language.grammar_terms('HC/Vqw3ms')],
                         ['conjunction', 'stem_qal', 'verb_sequential_imperfect', 'person_third', 'gender_masculine', 'number_singular'])
        self.assertEqual([k for _, k, _ in language.grammar_terms('HR/Ncfsa')],
                         ['preposition', 'noun_common', 'gender_feminine', 'number_singular', 'state_absolute'])
        self.assertEqual(language.grammar_terms('AVqp3ms')[0], ('uag', 'stem_peal', 'Peal'))
        self.assertEqual([k for _, k, _ in language.grammar_terms('V-AAP-NPM')],
                         ['tense_aorist', 'voice_active', 'mood_participle', 'case_nominative', 'number_plural', 'gender_masculine'])
        self.assertEqual([k for _, k, _ in language.grammar_terms('V-PAI-3P')],
                         ['tense_present', 'voice_active', 'mood_indicative', 'person_third', 'number_plural'])
        self.assertEqual([k for _, k, _ in language.grammar_terms('A-NSM')], ['adjective', 'case_nominative', 'number_singular',
                                                                           'gender_masculine'])
        self.assertEqual([k for _, k, _ in language.grammar_terms('N-PRI')], ['proper_noun_indeclinable'])
        self.assertEqual(language.grammar_terms('CONJ'), [('ugg', 'conjunction', 'conjunction')])
        self.assertEqual(language.grammar_terms(''), [])
        found = [r['key'] for r in language.grammar_entries(self.db, 'HVqp3ms')]
        self.assertEqual(found, ['stem_qal', 'verb_perfect'])  # the articles there are
        self.assertEqual([r['key'] for r in language.grammar_entries(self.db, 'Qal perfect')], ['stem_qal', 'verb_perfect'])
        self.assertEqual([r['key'] for r in language.grammar_entries(self.db, 'verb_perfect')], ['verb_perfect'])

    def test_wol_and_mcp_read_them(self):
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), '--web', 'lexicon', 'H1254', '--json'], out=out), 0)
        found = json.loads(out.getvalue())
        self.assertEqual([e['key'] for e in found['entries']], ['BDB1300'])
        self.assertIn('Ps 51:10', found['entries'][0]['text'])
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), '--web', 'lexicon', 'G25', '--citations'], out=out), 0)
        self.assertIn('4th c.BC: A made-up author', out.getvalue())
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), '--web', 'grammar', 'HVqp3ms'], out=out), 0)
        self.assertIn('Parsing: Qal (uhg stem_qal), perfect (uhg verb_perfect)', out.getvalue())
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), '--web', 'grammar', '--contents', '--grammar', 'ugg'], out=out), 0)
        self.assertIn('  Mood optative (mood_optative) [under construction]', out.getvalue())
        result = mcp.call_tool(self.home, 'grammar_article', {'term': 'aorist'})
        self.assertFalse(result['isError'])
        self.assertEqual(result['structuredContent']['articles'][0]['key'], 'tense_aorist')
        result = mcp.call_tool(self.home, 'lexicon_entry', {'word': 'ἀγαπάω'})
        self.assertEqual(result['structuredContent']['entries'][0]['key'], 'G0025')

    def test_refreshing_a_built_library(self):
        db = sqlite3.connect(library.database(self.home))
        db.execute("UPDATE language_entries SET title='stale'")
        db.commit()
        db.close()
        with redirect_stdout(io.StringIO()):
            language.refresh(self.home, self.folder, print)
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM language_entries WHERE title='stale'").fetchone()[0], 0)
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM sources WHERE id='bdb'").fetchone()[0], 1)


class NoDownloadsTests(unittest.TestCase):
    def test_nothing_loads_without_the_files(self):
        with tempfile.TemporaryDirectory() as temp:
            db = sqlite3.connect(':memory:')
            db.executescript(library.SCHEMA)
            self.assertEqual(language.load(db, Path(temp), print, {}), 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM language_entries').fetchone()[0], 0)

    def test_downloads_are_pinned(self):
        for name, url in {**lexicons.DOWNLOADS, **grammars.DOWNLOADS}.items():
            self.assertRegex(url, r'[0-9a-f]{40}', name)


if __name__ == '__main__':
    unittest.main()
