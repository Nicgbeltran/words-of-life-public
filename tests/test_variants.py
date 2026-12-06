"""Textual variants (server/variants.py): each source's parser against small files in its real format
with made-up content (none of it Scripture), the built database, and `wol variants`."""
import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from server import cli, library, variants
from server.store import connect, import_source
from test_crossrefs import chapter_file

# Hebrew numbering: the made-up Psalm 18's Hebrew 18:2–3 is English 18:1–2, as STEPBible's TAHOT says.
TAHOT = 'Psa.18.1(18.2)#01=L\tx\tx\tx\t{H1}\tx\t\t\tH1\n' 'Psa.18.2(18.3)#01=L\tx\tx\tx\t{H1}\tx\t\t\tH1\n'
HOTTP = '''<?xml version="1.0"?>
<HOTTP_Entries xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <HOTTP_Entry Id="00001">
    <References><Reference>01901800200002</Reference><Reference>01901800300004</Reference></References>
    <Remark>A made-up remark about \\heb אבג\\heb* here.</Remark>
    <Suggestion>a made-up suggestion</Suggestion>
    <Alternatives>
      <Alternative>
        <Source>אבג דהו</Source><Rating>B</Rating>
        <Versions><Version><Text>RSV</Text><Content>first rendering</Content></Version>
          <Version><Text>LUT</Text><Content>erste</Content></Version></Versions>
        <Factors /><Literal>the first literal</Literal>
      </Alternative>
      <Alternative>
        <Source>[זחט]</Source><Rating /><Versions><Version><Text>NEB</Text><Content>second rendering</Content></Version></Versions>
        <Factors><Factor>4</Factor><Factor>12(?)</Factor></Factors><Literal>the second literal</Literal>
      </Alternative>
    </Alternatives>
  </HOTTP_Entry>
  <HOTTP_Entry Id="01028">
    <References><Reference>00901300100002</Reference></References>
    <Remark />
    <Suggestion>See Remark</Suggestion>
    <Alternatives>
      <Alternative><Source>יכל</Source><Rating>A</Rating><Versions /><Factors /><Literal>third literal</Literal></Alternative>
      <Alternative><Source>[מנס]</Source><Rating /><Versions /><Factors><Factor>14</Factor></Factors><Literal>fourth</Literal></Alternative>
    </Alternatives>
  </HOTTP_Entry>
</HOTTP_Entries>
'''
FACTORS = '''<html><head><style>p {}</style></head><body><h1>FACTORS</h1>
<p>A. Factors of evaluation</p><p>Three factors of evaluation have been employed:</p>
<p>1. Narrow basis for a variant = Factor 1.</p><p>Made-up explanation one.</p>
<p>B. Factors of modification</p>
<p>1. Simplification of the text (easier reading) = Factor 4.</p><p>Made-up explanation four.</p><p>A second paragraph.</p>
<p>The unconscious alterations may be summed up:</p>
<p>3. Other scribal errors = Factor 12.</p><p>Made-up twelve.</p>
<p>C. Additional factors</p><p>1. Conjectural form of the text = Factor 14.</p><p>Made-up fourteen.</p>
</body></html>'''
RATINGS = '<html><body><p>Intro</p><p>A - very probable</p><p>B - probable, with some doubt</p></body></html>'

TEI = '''<?xml version='1.0' encoding='UTF-8'?>
<TEI xmlns="http://www.tei-c.org/ns/1.0"><teiHeader/><text xml:lang="grc"><body>
<div type="book" xml:id="B02"><ab type="incipit"><w>ΤΙΤΛΟΣ</w></ab>
 <p><milestone unit="chapter" xml:id="B02K16"/><milestone unit="verse" xml:id="B02K16V8"/><w>αλφα</w>
  <app loc="16:8"><lem><w>βητα</w></lem><rdg n="1" wit="#WH #NA">βητα</rdg><rdg n="2" wit="#Treg #RP">+ 9–20</rdg>
   <rdg n="3" wit="#NIV">+ Intermediate ending and 9–20.</rdg></app><pc>.</pc></p>
 <note xml:lang="eng">Other Endings</note><note xml:lang="eng">Intermediate Ending</note>
 <p><pc>⟦</pc><w>γαμμα</w><w>δελτα</w><pc>.</pc><pc>⟧</pc></p>
 <note xml:lang="eng">Long Ending</note>
 <p><milestone unit="verse" xml:id="B02K16V9"/><pc>⟦</pc><w>εψιλον</w>
  <app loc="16:9"><lem><w>ζητα</w></lem><rdg n="1" wit="#WHspur #Treg">ζητα</rdg><rdg n="2" wit="#RP"/></app><pc>,</pc><w>ητα</w></p>
</div>
<div type="book" xml:id="B04">
 <p><milestone unit="chapter" xml:id="B04K7"/><milestone unit="verse" xml:id="B04K7V52"/><w>θητα</w>
  <app loc="7:52"><lem><w>ιωτα</w></lem><rdg n="1" wit="#WH #Treg #NIV">ιωτα</rdg>
   <rdg n="2" wit="#RP">κάππα + 7:53–8:11: 53 λαμβδα 8:1 μυ 2 νυ 11 ξι</rdg></app><pc>.</pc></p>
 <p><milestone unit="chapter" xml:id="B04K8"/><milestone unit="verse" xml:id="B04K8V12"/><w>ομικρον</w>
  <app loc="8:12-13"><lem><w>πι</w><milestone unit="verse" xml:id="B04K8V13"/><w>ρω</w></lem>
   <rdg n="1" wit="#WH">πι ρω</rdg><rdg n="2" wit="#NA" type="emendation">σιγμα</rdg></app><w>ταυ</w></p>
</div></body></text></TEI>
'''

FULL = 'NA28+NA27+Tyn+SBL+WH+Treg+TR+Byz'


def tagnt(ref, kind, greek, english, editions, meaning='', note=''):
    """One TAGNT word line (17 tab-separated fields, as the real files have)."""
    fields = [f'{ref}={kind}', f'{greek} (x)', english, 'G0001=X', 'x=x', editions, meaning, '', '', '', '#01', 'G0001', '', note]
    return '\t'.join(fields + [''] * (17 - len(fields))) + '\n'


TAGNT = ('Word & Type\tGreek\tEnglish translation\tdStrongs = Grammar\n'
         + tagnt('Rom.8.1#01', 'NKO', 'αλφα', 'a', FULL)
         + tagnt('Rom.8.1#02', 'K', 'βητα', 'b', 'TR+Byz')
         + tagnt('Rom.8.1#03', 'K', 'γαμμα', 'c', 'TR+Byz', note="^ βητα γαμμα (<i>beta gamma</i>) 'b c' is only in TR+Byz")
         + tagnt('Rom.8.1#04', 'N(k)O', 'δελτα', 'd', 'NA28+NA27+Tyn+SBL+WH+Treg+Byz+KJV',
                 meaning='εψιλον (t=epsilon) e - G0002=X in: TR')
         + tagnt('Rom.8.1#05', 'NKO', 'ζητα', 'z', 'NA28+NA27+Tyn+SBL+WH+Treg+TR»1+Byz»1')
         + tagnt('Rom.8.1#06', 'n', 'ητα', 'h', 'NA28+NA27+Tyn+SBL+WH+Treg')
         + tagnt('Jhn.7.53{8.1}#01', 'KO', '[[θητα', 'th', 'NA28+NA27+Tyn+WH+TR+Byz', note="^ [[θητα 'th' is only in …")
         + tagnt('2Co.13.13[13.14]#01', 'NKO', 'ιωτα', 'i', FULL))

# MES lines (CNTR): a gap, damaged and lost letters, a supplied word, a nomen sacrum, a correction by
# two hands, a stroke for ν, a number, a verse absent, a verse absent by vid, and a verse written twice.
P99 = '''43007052 \\*αβγ%δ^ε ~ζηθ =θσ /x{ικλ} {ικ} a{μν} ξο¯ $ιβ&/11
43007053 -
43008001 -~
43008012 αβ x{} {} a{~γδ} εζ*
43008012 x{αβ /γδ} {}
'''


class VariantsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.folder = folder = root / 'open'
        (folder / 'Variants' / 'HOTTP').mkdir(parents=True)
        (folder / 'Variants' / 'SBLGNT').mkdir(parents=True)
        (folder / 'STEPBible').mkdir()
        (folder / 'Variants/HOTTP/HOTTP.XML').write_text(HOTTP)
        (folder / 'Variants/HOTTP/HOTTP-FACTORS-EN.HTML').write_text(FACTORS)
        (folder / 'Variants/HOTTP/HOTTP-RATINGS-EN.HTML').write_text(RATINGS)
        (folder / 'Variants/SBLGNT/sblgnt_tei.xml').write_text(TEI)
        (folder / 'STEPBible/TAHOT Psa - test.txt').write_text(TAHOT)
        (folder / 'STEPBible/TAGNT Mat-Jhn - test.txt').write_text(TAGNT)
        zip_path = folder / variants.CNTR_ZIP
        zip_path.parent.mkdir(parents=True)
        with zipfile.ZipFile(zip_path, 'w') as z:
            z.writestr('transcriptions-x/README.md', 'readme')
            z.writestr('transcriptions-x/class 1/P99.txt', P99)
            z.writestr('transcriptions-x/class 1/03.txt', '43007053 -\n43007052 αβγ\n')
            z.writestr('transcriptions-x/class 2/README.txt', 'readme')
            z.writestr('transcriptions-x/class 3/Abcd.txt', '43007052 ~αβ γδ\n')
            z.writestr('transcriptions-x/critical texts/WH.txt', '43007052 Αβγ\n')
        self.home = root / 'data'
        self.home.mkdir()
        with redirect_stdout(io.StringIO()):
            self.parts = variants.load(self.home, folder)

    def tearDown(self):
        self.temp.cleanup()

    # ---- parsers

    def test_mes_reading_keeps_the_transcription_as_meaning(self):
        state, shown = variants.mes_reading('\\*αβγ%δ^ε ~ζηθ =θσ /x{ικλ} {ικ} a{μν} ξο¯ $ιβ&/11')
        self.assertEqual(state, 'text')
        dot, bar = chr(0x323), chr(0x305)
        self.assertEqual(shown, f'⋯ αβγ{dot}[δ]ε [ζηθ] θ{bar}σ{bar} ικ ⟨first written: ικλ⟩ ⟨a second hand: μν⟩ ξο(ν) ι{bar}β{bar} ⋯')
        self.assertEqual(variants.mes_reading('-'), ('absent', ''))
        self.assertEqual(variants.mes_reading('-~'), ('absent?', ''))
        self.assertEqual(variants.mes_reading('+~'), ('present?', ''))
        # Nothing first, a later hand adds; text first written and struck out; lost words share brackets.
        self.assertEqual(variants.mes_reading('αβ x{} {} a{~γδ} εζ*')[1], 'αβ ⟨added by a second hand: [γδ]⟩ εζ ⋯')
        self.assertEqual(variants.mes_reading('x{αβ /γδ} {}')[1], '⟨first written: αβ γδ, then struck out by the scribe⟩')
        self.assertEqual(variants.mes_reading('x{} {ο} ~αβ ~γδ ε^ζ')[1], 'ο ⟨added by the scribe⟩ [αβ γδ ε]ζ')
        # A word with some letters lost keeps the rest; a ligature is spelled out.
        self.assertEqual(variants.mes_reading('~επ^ι^ ' + chr(0xE001) + ' ϗ')[1], 'ε[πι] (μου) ϗ')

    def test_hottp_factors_ratings_and_hebrew_numbering(self):
        factors = variants.hottp_factors(FACTORS)
        self.assertEqual(factors['4'], ('Simplification of the text (easier reading)', 'Made-up explanation four.\nA second paragraph.'))
        self.assertEqual(factors['12'], ('Other scribal errors', 'Made-up twelve.'))
        self.assertEqual(set(factors), {'1', '4', '12', '14'})
        self.assertEqual(variants.hottp_ratings(RATINGS), {'A': 'very probable', 'B': 'probable, with some doubt'})
        entries = variants.hottp_entries(HOTTP, {('Psalms', 18, 2): ('Psalms', 18, 1), ('Psalms', 18, 3): ('Psalms', 18, 2)})
        unit, readings = entries[0]
        self.assertEqual((unit['book'], unit['chapter'], unit['verse'], unit['end_verse'], unit['hebrew_ref']), ('Psalms', 18, 1, 2, '18:2'))
        self.assertEqual(unit['remark'], 'A made-up remark about אבג here.')
        self.assertEqual([(r['rating'], r['text']) for r in readings], [('B', 'אבג דהו'), ('', '[זחט]')])
        self.assertEqual(json.loads(readings[1]['factors']), ['4', '12(?)'])
        self.assertEqual(json.loads(readings[0]['versions']), [['RSV', 'first rendering'], ['LUT', 'erste']])
        self.assertEqual(entries[1][0]['id'], 'hottp:01028')

    def test_sblgnt_text_apparatus_and_added_verses(self):
        verses, units = variants.sblgnt_parse(TEI)
        rows = {(b, c, v): (t, h, n) for b, c, v, t, h, n in variants.sblgnt_verses(verses)}
        self.assertEqual(rows[('Mark', 16, 8)], ('αλφα βητα.', None, ['Other Endings — Intermediate Ending: ⟦γαμμα δελτα.⟧']))
        self.assertEqual(rows[('Mark', 16, 9)], ('⟦εψιλον ζητα, ητα', 'Long Ending', []))
        self.assertEqual(rows[('John', 8, 12)][0], 'ομικρον πι')
        self.assertEqual(rows[('John', 8, 13)][0], 'ρω ταυ')  # a verse beginning inside an apparatus entry
        self.assertNotIn(('John', 7, 53), rows)  # not in the 2010 text: the apparatus gives it
        by_id = {u['id']: (u, r) for u, r in units}
        mark, readings = by_id['sblgnt:Mark.16.8.1']
        self.assertEqual((mark['end_chapter'], mark['end_verse']), (16, 20))
        self.assertEqual([(r['editions'], r['kind'], r['text']) for r in readings],
                         [('SBLGNT WH NA', 'reading', 'βητα'), ('Treg RP', 'add', '9–20'), ('NIV', 'add', 'Intermediate ending and 9–20.')])
        john, readings = by_id['sblgnt:John.7.52.1']
        self.assertEqual((john['end_chapter'], john['end_verse']), (8, 11))
        self.assertEqual(by_id['sblgnt:Mark.16.9.1'][1][1]['kind'], 'omit')
        span, readings = by_id['sblgnt:John.8.12.1']
        self.assertEqual((span['end_chapter'], span['end_verse'], span['base']), (8, 13, 'πι ρω'))
        self.assertEqual(readings[1]['kind'], 'reading conjecture')
        self.assertEqual(variants.added_through('+ 21 λαμβδα', 17, 20), (17, 21))
        self.assertIsNone(variants.added_through('1λαμβδα μυ', 7, 12))

    def test_tagnt_edition_readings(self):
        units = {u['id']: (u, r) for u, r in variants.tagnt_units(variants.tagnt_words(TAGNT.splitlines(True)))}
        # 2 Corinthians 13:14's word is in every edition: no place there.
        self.assertEqual(sorted(units), ['tagnt:John.7.53#01', 'tagnt:Romans.8.1#02-03', 'tagnt:Romans.8.1#04', 'tagnt:Romans.8.1#06'])
        added, readings = units['tagnt:Romans.8.1#02-03']
        self.assertEqual([(r['editions'], r['kind'], r['text'], r['english']) for r in readings],
                         [('NA28 NA27 Tyn SBL WH Treg', 'omit', '', ''), ('TR Byz', 'reading', 'βητα γαμμα', 'b c')])
        self.assertEqual(added['note'], "βητα γαμμα (beta gamma) 'b c' is only in TR+Byz")
        self.assertFalse(added['minor'])
        swapped, readings = units['tagnt:Romans.8.1#04']
        self.assertEqual([(r['editions'], r['text'], r['english']) for r in readings],
                         [('NA28 NA27 Tyn SBL WH Treg Byz KJV', 'δελτα', 'd'), ('TR', 'εψιλον', 'e')])
        self.assertTrue(swapped['minor'])  # TAGNT's lower-case "(k)" and "t=": too small to change a translation
        self.assertTrue(units['tagnt:Romans.8.1#06'][0]['minor'])
        john, readings = units['tagnt:John.7.53#01']  # numbered as the word study numbers it
        self.assertEqual([r['editions'] for r in readings], ['NA28 NA27 Tyn WH TR Byz', 'SBL Treg'])

    # ---- the built file

    def test_database_keeps_the_three_kinds_apart(self):
        self.assertEqual(self.parts, 4)
        db = sqlite3.connect(variants.database(self.home))
        kinds = dict(db.execute('SELECT id, kind FROM sources').fetchall())
        self.assertEqual(kinds, {'hottp': 'ratings', 'sblgnt': 'editions', 'tagnt': 'editions', 'cntr': 'manuscripts'})
        witnesses = db.execute("SELECT siglum, class, name, verses FROM witnesses ORDER BY ord").fetchall()
        self.assertEqual(witnesses, [('P99', 1, 'Papyrus 99 (𝔓99)', 5), ('03', 1, '03 · Codex Vaticanus (B)', 2),
                                     ('Abcd', 3, 'Abcd (a church writer’s quotations)', 1)])
        twice = db.execute("SELECT id FROM witness_verses WHERE witness='P99' AND verse=12 ORDER BY id").fetchall()
        self.assertEqual(twice, [('cntr:P99:43008012',), ('cntr:P99:43008012.2',)])
        db.close()

    def test_passage_gathers_each_kind_with_its_source(self):
        found = variants.passage(self.home, {'book': 'John', 'chapter': 7, 'start': 53, 'end': 53})
        self.assertEqual([u['id'] for u in found['editions']], ['sblgnt:John.7.52.1', 'tagnt:John.7.53#01'])
        self.assertEqual([(m['witness'], m['state']) for m in found['manuscripts']], [('P99', 'absent'), ('03', 'absent')])
        eight = variants.passage(self.home, {'book': 'John', 'chapter': 8, 'start': 1, 'end': 11})
        self.assertEqual([u['id'] for u in eight['editions']], ['sblgnt:John.7.52.1'])  # RP's addition reaches 8:11
        self.assertEqual([m['state'] for m in eight['manuscripts']], ['absent?'])
        romans = variants.passage(self.home, {'book': 'Romans', 'chapter': 8, 'start': 1, 'end': 1})
        self.assertEqual([u['id'] for u in romans['editions']], ['tagnt:Romans.8.1#02-03'])
        self.assertEqual(romans['minor_hidden'], 2)
        self.assertEqual(len(variants.passage(self.home, {'book': 'Romans', 'chapter': 8, 'start': 1}, minor=True)['editions']), 3)
        psalm = variants.passage(self.home, {'book': 'Psalms', 'chapter': 18, 'start': 2, 'end': 2})
        reading = psalm['rated'][0]['readings'][1]
        self.assertEqual([f['title'] for f in reading['factors']], ['Simplification of the text (easier reading)', 'Other scribal errors'])
        self.assertEqual(psalm['rated'][0]['readings'][0]['rating_meaning'], 'probable, with some doubt')
        self.assertFalse(variants.installed(Path(self.temp.name) / 'nowhere'))

    def test_nasb_notes_about_manuscripts(self):
        notes = [{'text': 'Later mss add the story'}, {'text': 'Or *work*'}, {'text': 'So with ancient versions; M.T. omits *and*'},
                 {'text': 'Most authorities associate this with Ex 3:14'}, {'text': 'As in some mss of the LXX; Heb omits *thirty*'}]
        self.assertEqual([n['text'][:5] for n in variants.textual_notes(notes)], ['Later', 'So wi', 'As in'])

    def test_sblgnt_in_the_library_to_compare(self):
        with redirect_stdout(io.StringIO()):
            library.load(self.home, self.folder)
        db = sqlite3.connect(library.database(self.home))
        self.assertEqual(db.execute("SELECT kind, name FROM sources WHERE id='SBLGNT'").fetchone(),
                         ('translation', 'SBL Greek New Testament (2010)'))
        self.assertEqual(db.execute("SELECT text, heading FROM bible WHERE source='SBLGNT' AND book='Mark' AND verse=9").fetchone(),
                         ('⟦εψιλον ζητα, ητα', 'Long Ending'))
        self.assertEqual(json.loads(db.execute("SELECT notes FROM bible WHERE source='SBLGNT' AND book='Mark' AND verse=8").fetchone()[0]),
                         ['Other Endings — Intermediate Ending: ⟦γαμμα δελτα.⟧'])
        db.close()

    def test_wol_variants(self):
        source = Path(self.temp.name) / 'source'
        source.mkdir()
        (source / 'John 07.md').write_text(chapter_file('John', 7, 53, order=43))
        study = connect(self.home)
        try:
            import_source(study, source)
            run, show = cli.COMMANDS['variants']
            found = run(study, type('Args', (), {'passage': 'John 7:52-53', 'minor': False})(), self.home)
        finally:
            study.close()
        self.assertEqual(found['reference'], 'John 7:52–53')
        text = show(found, None)
        self.assertIn('Printed editions compared (SBLGNT apparatus; editions, not manuscripts)', text)
        self.assertIn('7:52–8:11 ιωτα', text)
        self.assertIn('κάππα + 7:53–8:11', text)
        self.assertIn('Robinson–Pierpont (2005)', text)
        self.assertIn('53 03 · Codex Vaticanus (B): the verse is not in this manuscript', text)
        self.assertIn('52 Abcd (a church writer’s quotations): [αβ] γδ', text)
        self.assertIn('CC BY-SA 4.0. Electronic transcriptions', text)


if __name__ == '__main__':
    unittest.main()
