"""server/syntax.py: MACULA's clauses, roles and referents and BHSA's clause atoms, joined to
STEPBible's words, from small hand-made files in the sources' real formats (made-up content)."""
import io
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from server import cli, syntax
from server.store import connect, import_source
from test_crossrefs import chapter_file

# TAGNT and TAHOT lines as STEPBible writes them (tab-separated).
TAGNT = '''Word & Type\tGreek\tEnglish translation\tdStrongs = Grammar\tDictionary form =  Gloss\teditions
Jhn.1.1#01=NKO\tἘν (En)\tIn\tG1722=PREP\tἐν=in\tNA28+TR
Jhn.1.1#02=NKO\tἀρχῇ (archē)\tbeginning\tG0746=N-DSF\tἀρχή=beginning\tNA28+TR
Jhn.1.1#03=NKO\tἦν (ēn)\twas\tG1510=V-IAI-3S\tεἰμί=to be\tNA28+TR
Jhn.1.1#04=NKO\tὁ (ho)\tthe\tG3588=T-NSM\tὁ=the\tNA28+TR
Jhn.1.1#05=NKO\tλόγος, (logos)\tWord,\tG3056=N-NSM\tλόγος=word\tNA28+TR
Jhn.1.1#06=NKO\tκαὶ (kai)\tand\tG2532=CONJ\tκαί=and\tNA28+TR
Jhn.1.1#07=NKO\tὁ (ho)\tthe\tG3588=T-NSM\tὁ=the\tNA28+TR
Jhn.1.1#08=NKO\tλόγος (logos)\tWord\tG3056=N-NSM\tλόγος=word\tNA28+TR
Jhn.1.1#09=NKO\tἦν (ēn)\twas\tG1510=V-IAI-3S\tεἰμί=to be\tNA28+TR
Jhn.1.1#10=NKO\tπρὸς (pros)\twith\tG4314=PREP\tπρός=to\tNA28+TR
Jhn.1.1#11=NKO\tτὸν (ton)\t<the>\tG3588=T-ASM\tὁ=the\tNA28+TR
Jhn.1.1#12=NKO\tθεόν. (theon)\tGod.\tG2316=N-ASM\tθεός=God\tNA28+TR
Jhn.1.2#01=NKO\tοὗτος (houtos)\tHe\tG3778=D-NSM\tοὗτος=this\tNA28+TR
Jhn.1.2#02=NKO\tδ᾽ (d)\tnow\tG1161=CONJ\tδέ=but\tNA28+TR
Jhn.1.2#03=NKO\tἦν (ēn)\twas\tG1510=V-IAI-3S\tεἰμί=to be\tNA28+TR
Jhn.1.2#04=NKO\tἐν (en)\tin\tG1722=PREP\tἐν=in\tNA28+TR
Jhn.1.2#05=NKO\tἀρχῇ. (archē)\tbeginning.\tG0746=N-DSF\tἀρχή=beginning\tNA28+TR
Jhn.1.3#01=NKO\tπάντα (panta)\tall things\tG3956=A-NPN\tπᾶς=all\tNA28+TR
Jhn.1.3#02=NKO\tὃ (ho)\twhich\tG3739=R-NSN\tὅς=which\tNA28+TR
Jhn.1.3#03=NKO\tγέγονεν (gegonen)\thas come\tG1096=V-RAI-3S\tγίνομαι=to become\tNA28+TR
Jhn.1.3#04=NKO\tοὖν (oun)\ttherefore\tG3767=CONJ\tοὖν=therefore\tNA28+TR
Jhn.1.3#05=NKO\tἐγένετο. (egeneto)\tcame to be.\tG1096=V-2ADI-3S\tγίνομαι=to become\tNA28+TR
'''
TAHOT = '''Eng (Heb) Ref & Type\tHebrew\tTransliteration\tTranslation\tdStrongs\tGrammar
Gen.1.1#01=L\tבְּ/רֵאשִׁ֖ית\tbe./re.Shit\tin/ beginning\tH9003/{H7225G}\tHR/Ncfsa\t\t\tH7225G\t\t\t
Gen.1.1#02=L\tבָּרָ֣א\tba.Ra'\the created\t{H1254A}\tHVqp3ms\t\t\tH1254A\t\t\t
Gen.1.1#03=L\tאֱלֹהִ֑ים\t'E.lo.Him\tGod\t{H0430G}\tHNcmpa\t\t\tH0430G\t\t\t
Gen.1.2#01=L\tוְ/הָ/אָ֗רֶץ\tve.ha.'A.retz\tand/ the/ earth\tH9002/H9009/{H0776G}\tHC/Td/Ncbsa\t\t\tH0776G\t\t\t
Gen.1.2#02=L\tהָיְתָ֥ה\\׃ ס\thay.Tah\twas\t{H1961}\\H9016\tHVqp3fs\t\t\tH1961\t\t\t
Psa.3.0(3.1)#01=L\tמִזְמ֥וֹר\tmiz.Mor\ta psalm\t{H4210}\tHNcmsa\t\t\tH4210\t\t\t
'''

# MACULA lowfat trees. The Louw–Nida and SDBH fields are there, as in MACULA's files, to show
# they are never read.
JOHN = '''<?xml version="1.0" encoding="UTF-8"?>
<book lang="el" id="JHN">
 <sentence>
  <p><milestone unit="verse" id="JHN 1:1">JHN 1:1</milestone> Ἐν ἀρχῇ…</p>
  <wg rule="Conj-CL" class="cl">
   <wg class="cl" rule="P-VC-S">
    <wg class="pp" role="p" rule="PrepNp">
     <w ref="JHN 1:1!1" after=" " class="prep" xml:id="n43001001001" lemma="ἐν" ln="67.33" domain="067002">Ἐν</w>
     <w ref="JHN 1:1!2" after=" " class="noun" xml:id="n43001001002" lemma="ἀρχή">ἀρχῇ</w>
    </wg>
    <w role="vc" ref="JHN 1:1!3" after=" " class="verb" xml:id="n43001001003" lemma="εἰμί">ἦν</w>
    <wg class="np" role="s" rule="DetNP">
     <w ref="JHN 1:1!4" after=" " class="det" xml:id="n43001001004" lemma="ὁ">ὁ</w>
     <w ref="JHN 1:1!5" after="," class="noun" xml:id="n43001001005" lemma="λόγος">λόγος</w>
    </wg>
   </wg>
   <wg type="group">
    <w ref="JHN 1:1!6" after=" " class="conj" xml:id="n43001001006" lemma="καί">καὶ</w>
    <wg class="cl" rule="S-VC-P">
     <wg class="np" role="s">
      <w ref="JHN 1:1!7" after=" " class="det" xml:id="n43001001007" lemma="ὁ">ὁ</w>
      <w ref="JHN 1:1!8" after=" " class="noun" xml:id="n43001001008" lemma="λόγος">λόγος</w>
     </wg>
     <w role="vc" ref="JHN 1:1!9" after=" " class="verb" xml:id="n43001001009" lemma="εἰμί" frame="A0:n43001001007 A2:n43001001012">ἦν</w>
     <wg class="pp" role="p">
      <w ref="JHN 1:1!10" after=" " class="prep" xml:id="n43001001010" lemma="πρός">πρὸς</w>
      <w ref="JHN 1:1!11" after=" " class="det" xml:id="n43001001011" lemma="ὁ">τὸν</w>
      <w ref="JHN 1:1!12" after="." class="noun" xml:id="n43001001012" lemma="θεός">θεόν</w>
     </wg>
    </wg>
   </wg>
  </wg>
 </sentence>
 <sentence>
  <wg rule="Conj-CL" class="cl">
   <w ref="JHN 1:2!2" after=" " class="conj" xml:id="n43001002002" lemma="δέ">δὲ</w>
   <wg class="cl" rule="S-VC-ADV">
    <w role="s" ref="JHN 1:2!1" after=" " class="pron" xml:id="n43001002001" lemma="οὗτος" referent="n43001001005">οὗτος</w>
    <w role="vc" ref="JHN 1:2!3" after=" " class="verb" xml:id="n43001002003" lemma="εἰμί">ἦν</w>
    <wg class="pp" role="adv">
     <w ref="JHN 1:2!4" after=" " class="prep" xml:id="n43001002004" lemma="ἐν">ἐν</w>
     <w ref="JHN 1:2!5" after="." class="noun" xml:id="n43001002005" lemma="ἀρχή">ἀρχῇ</w>
    </wg>
   </wg>
  </wg>
 </sentence>
 <sentence>
  <wg class="cl" rule="S-V">
   <wg class="np" role="s">
    <w ref="JHN 1:3!1" after=" " class="adj" xml:id="n43001003001" lemma="πᾶς">πάντα</w>
    <wg class="cl" rule="S-V">
     <w role="s" ref="JHN 1:3!2" after=" " class="pron" xml:id="n43001003002" lemma="ὅς" referent="n43001003001">ὃ</w>
     <w role="v" ref="JHN 1:3!3" after=" " class="verb" xml:id="n43001003003" lemma="γίνομαι" mood="indicative" frame="A0:n00000000000">γέγονεν</w>
    </wg>
   </wg>
   <w role="v" ref="JHN 1:3!4" after="." class="verb" xml:id="n43001003004" lemma="γίνομαι" subjref="n43001003001" frame="A0:n43001003001 A1:n43001003003">ἐγένετο</w>
  </wg>
 </sentence>
</book>
'''
GENESIS = '''<?xml version="1.0" encoding="UTF-8"?>
<chapter lang="he" id="GEN 1">
 <sentence id="GEN 1:1">
  <wg class="cl" rule="PP-V-S">
   <wg role="pp" class="pp" rule="PrepNp">
    <w xml:id="o010010010011" ref="GEN 1:1!1" class="prep" lemma="בְּ" sdbh="000001001001000" lexdomain="987654" greek="ἐν" greekstrong="1722">בְּ</w>
    <w xml:id="o010010010012" ref="GEN 1:1!1" after=" " class="noun" lemma="רֵאשִׁית" coredomain="135791" greek="ἀρξῇ" greekstrong="746">רֵאשִׁ֖ית</w>
   </wg>
   <w role="v" xml:id="o010010010021" ref="GEN 1:1!2" after=" " class="verb" lemma="בָּרָא" subjref="010010010031" type="qatal" frame="AA:010010010031; A0:010010020013;" greek="ἐποίησεν" greekstrong="4160">בָּרָ֣א</w>
   <w role="s" xml:id="o010010010031" ref="GEN 1:1!3" after="׃" class="noun" lemma="אֱלֹהִים" greek="ὁ θεὸς" greekstrong="2316">אֱלֹהִ֑ים</w>
  </wg>
 </sentence>
 <sentence id="GEN 1:2">
  <wg>
   <w xml:id="o010010020011" ref="GEN 1:2!1" class="cj" lemma="וְ">וְ</w>
   <wg class="cl" rule="S-V">
    <wg role="s" class="np" rule="DetNP">
     <w xml:id="o010010020011ה" ref="GEN 1:2!1" class="art" lemma="הַ" unicode=""/>
     <w xml:id="o010010020012" ref="GEN 1:2!1" class="art" lemma="הַ" greekstrong="3588">הָ</w>
     <w xml:id="o010010020013" ref="GEN 1:2!1" after=" " class="noun" lemma="אֶרֶץ">אָ֗רֶץ</w>
    </wg>
    <w role="v" xml:id="o010010020021" ref="GEN 1:2!2" after="׃" class="verb" lemma="הָיָה">הָיְתָ֥ה</w>
   </wg>
  </wg>
 </sentence>
</chapter>
'''
PSALM = '''<?xml version="1.0" encoding="UTF-8"?>
<chapter lang="he" id="PSA 3">
 <sentence id="PSA 3:1">
  <wg class="cl" rule="P">
   <w role="p" xml:id="o190030010011" ref="PSA 3:1!1" after=" " class="noun" lemma="מִזְמוֹר">מִזְמ֥וֹר</w>
  </wg>
 </sentence>
</chapter>
'''
# BHSA's Text-Fabric features for Genesis 1:1–2: eight words (prefixes apart), two clauses, two
# clause atoms, five phrases, two verses.
TF = {
    'otype': '1-8\tword\n9\tbook\n10\tchapter\n11-12\tclause\n13-14\tclause_atom\n15-19\tphrase\n20-21\tverse\n',
    'oslots': '9\t1-8\n1-8\n1-4\n5-8\n1-4\n5-8\n1-2\n3\n4\n5\n6-8\n1-4\n5-8\n',
    'book': '9\tGenesis\n',
    'chapter': '10\t1\n20\t1\n1\n',
    'verse': '20\t1\n2\n',
    'g_word_utf8': 'בְּ\nרֵאשִׁ֖ית\nבָּרָ֣א\nאֱלֹהִ֑ים\nוְ\nהָ\nאָ֗רֶץ\nהָיְתָ֥ה\n',
    'trailer_utf8': '2\t \n \n׃ \n7\t \n׃ \n',
    'function': '15\tTime\nPred\nSubj\nConj\nSubj\n',
    'typ': '11\txQtX\nWXQt\nxQtX\nWXQt\nPP\nVP\nNP\nCP\nNP\n',
    'kind': '11\tVC\nVC\n',
    'rela': '11\tNA\nCoor\n',
    'txt': '11\t?N\n?N\n',
    'domain': '11\tN\nN\n',
    'mother': '12\t11\n',
    'code': '13\t0\n200\n',
    'tab': '13\t0\n1\n',
}


# Clear Bible's conditionals (SBLGNT edition) and NASB95 speaker ranges, in their files' shapes, made up.
CONDITIONALS = [
    {'index': 1, 'reference': 'John 1:3', 'english': 'not read', 'probability': ['Neutral', 'Factual'],
     'illocutionary_force': ['Warn', 'Not applicable'], 'notes': 'not read',
     'greek_protasis_words': {'p1': ['n43001003001', 'n43001003002'], 'p2': ['n43001003004']},
     'greek_apodosis_words': {'q1': ['n43001003003']}},
    {'index': 2, 'reference': 'John 1:2', 'probability': ['Not applicable'], 'illocutionary_force': [],
     'greek_protasis_words': {'p1': ['n43001002002']}, 'greek_apodosis_words': {}},
]
SPEAKERS = ('KEY\tSTART VS\tEND VS\tSPEAKER (FCBH)\tALT SPEAKER (FCBH)\tSPEAKER REFERENT (CLEAR)\t'
            'SPEAKER REFERENT LABEL (CLEAR)\tQUOTE TYPE\tQUOTE DELIVERY\tPROJECTION START\tPROJECTION END\tCLEAR START\tCLEAR END\n'
            'k\tJHN 1:1\tJHN 1:1\tPeter (Simon)\t\tn1\tPeter\tDialogue\t\tJHN 1:1\tJHN 1:1\tn43001001001\tn43001001005\n'
            'k\tJHN 1:2\tJHN 1:2\tsomeone\t\t\t\tHypothetical\t\tJHN 1:2\tJHN 1:2\tn43001002001\tn43001002005\n'
            'k\tJHN 1:3\tJHN 1:3\tnarrator-JHN\t\t\t\tQuotation\t\tJHN 1:3\tJHN 1:3\tn43001003001\tn43001003002\n'
            'k\tJHN 1:3\tJHN 1:3\tGod\t\t\t\tImplicit\t\tJHN 1:3\tJHN 1:3\tn43001003003\tn43001003004\n'
            'k\tJHN 1:3\tJHN 1:3\tJesus\t\t\t\tNormal\t\tJHN 1:3\tJHN 1:3\tn\tn43001003004\n'
            'k\tGEN 1:1\tGEN 1:1\tGod\tMoses\t\t\tQuotation\t\tGEN 1:1\tGEN 1:1\to010010010011\to010010010031\n')


def bhsa_file(name, body):
    kind = '@edge' if name in ('oslots', 'mother') else '@node'
    return f'{kind}\n@valueType=str\n@version=2021\n\n{body}'


class SyntaxTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        folder = self.root / 'downloads'
        step = folder / 'STEPBible'
        step.mkdir(parents=True)
        (step / 'TAGNT Jhn - test.txt').write_text(TAGNT)
        (step / 'TAHOT Gen-Psa - test.txt').write_text(TAHOT)
        greek = folder / syntax.GREEK_DIR / 'SBLGNT' / 'lowfat'
        greek.mkdir(parents=True)
        (greek / '04-john.xml').write_text(JOHN)
        hebrew = folder / syntax.HEBREW_DIR / 'WLC' / 'lowfat'
        hebrew.mkdir(parents=True)
        (hebrew / '01-Gen-001-lowfat.xml').write_text(GENESIS)
        (hebrew / '19-Psa-003-lowfat.xml').write_text(PSALM)
        tf = folder / syntax.BHSA_DIR / 'tf' / syntax.BHSA_VERSION
        tf.mkdir(parents=True)
        for name, body in TF.items():
            (tf / f'{name}.tf').write_text(bhsa_file(name, body))
        conditionals = folder / syntax.CONDITIONALS_DIR / syntax.CONDITIONALS_FILE
        conditionals.parent.mkdir(parents=True)
        conditionals.write_text(json.dumps(CONDITIONALS, ensure_ascii=False))
        speakers = folder / syntax.SPEAKERS_DIR / syntax.SPEAKERS_FILE
        speakers.parent.mkdir(parents=True)
        speakers.write_text(SPEAKERS)
        self.folder = folder
        self.home = self.root / 'data'
        self.home.mkdir()
        self.lines = []
        syntax.build(self.home, folder, log=self.lines.append)

    def tearDown(self):
        self.temp.cleanup()

    def test_build_joins_and_leaves_out_permission_fields(self):
        db = sqlite3.connect(syntax.database(self.home))
        sources = {r[0]: r for r in db.execute('SELECT id, units, linked, words, words_linked FROM sources')}
        self.assertEqual(sources['macula-greek'][1:], (21, 21, 22, 21))  # TAGNT's οὖν isn't in this SBLGNT
        self.assertEqual(sources['macula-hebrew'][1:], (9, 9, 6, 6))  # the unwritten article isn't a unit
        self.assertEqual(sources['bhsa'][1:], (8, 8, 6, 5))
        dump = '\n'.join(db.iterdump())
        for value in ('67.33', '067002', '000001001001000', '987654', '135791'):
            self.assertNotIn(value, dump)
        # δ᾽ (TAGNT) and δὲ (MACULA) are joined by their dictionary form.
        self.assertEqual(db.execute("SELECT position, strong FROM units WHERE text='δὲ'").fetchone(), (2, 'G1161'))
        # The psalm's title: Hebrew 3:1 is the app's (English) 3:0.
        self.assertEqual(db.execute("SELECT chapter, verse, position FROM units WHERE id=190030010011").fetchone(), (3, 0, 1))
        db.close()
        self.assertIn('joined to STEPBible', self.lines[0])

    def test_outline_lines_joining_words_and_referents(self):
        found = syntax.outline(self.home, 'John', 1, 1, 3)
        lines = [(ln['depth'], ln['place'], ln['resumes'], ln['original']) for ln in found['lines']]
        self.assertEqual(lines, [
            (0, 'main clause', False, 'Ἐν ἀρχῇ ἦν ὁ λόγος,'),
            (0, 'main clause', False, 'καὶ ὁ λόγος ἦν πρὸς τὸν θεόν.'),
            (0, 'main clause', False, 'οὗτος δὲ ἦν ἐν ἀρχῇ.'),  # δέ comes second, with the word before it
            (0, 'main clause', False, 'πάντα'),
            (1, 'clause within the subject', False, 'ὃ γέγονεν'),
            (0, 'main clause', True, 'ἐγένετο.')])
        self.assertEqual(found['language'], 'G')
        self.assertIn('Biblica', found['attribution'])
        referents = {(r['text'], r['kind']): [(t['word'], t['reference']) for t in r['refers_to']] for r in found['referents']}
        self.assertEqual(referents, {('οὗτος', 'pronoun'): [('λόγος', 'John 1:1')], ('ὃ', 'pronoun'): [('πάντα', 'John 1:3')],
                                     ('ἐγένετο', 'implied subject'): [('πάντα', 'John 1:3')]})
        self.assertEqual(found['bhsa'], [])

    def test_hebrew_outline_and_bhsa(self):
        found = syntax.outline(self.home, 'Genesis', 1, 1, 2)
        self.assertEqual([ln['original'] for ln in found['lines']], ['בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים׃', 'וְהָאָ֗רֶץ הָיְתָ֥ה׃'])
        self.assertEqual(found['referents'][0]['refers_to'][0]['word'], 'אֱלֹהִ֑ים')
        bhsa = found['bhsa']
        self.assertEqual([(b['tab'], b['type'], b['kind'], b['relation'], b['text_type']) for b in bhsa],
                         [(0, 'x-qatal-X clause', 'verbal', '', 'narrative'),
                          (1, 'we-X-qatal clause', 'verbal', 'coordinated clause', 'narrative')])
        self.assertEqual([(p['function'], p['text']) for p in bhsa[0]['phrases']],
                         [('time reference', 'בְּרֵאשִׁ֖ית'), ('predicate', 'בָּרָ֣א'), ('subject', 'אֱלֹהִ֑ים׃')])
        self.assertIn('CC BY-NC 4.0', found['bhsa_attribution'])

    def test_word(self):
        found = syntax.word(self.home, 'John', 1, 1, 5)
        self.assertEqual(found['parts'], [dict(text='λόγος', kind='noun', role='subject', phrase='ὁ λόγος,',
                                               clause='Ἐν ἀρχῇ ἦν ὁ λόγος,', place='main clause')])
        hebrew = syntax.word(self.home, 'Genesis', 1, 2, 1)
        self.assertEqual([(p['text'], p['role']) for p in hebrew['parts']], [('וְ', None), ('הָ', 'subject'), ('אָ֗רֶץ', 'subject')])
        self.assertEqual([(b['text'], b['function']) for b in hebrew['bhsa']], [('וְ', 'conjunction'), ('הָ', 'subject'), ('אָ֗רֶץ', 'subject')])
        self.assertFalse(syntax.word(self.root / 'elsewhere', 'John', 1, 1, 1)['installed'])

    def test_english_in_the_bsb_order(self):
        found = syntax.outline(self.home, 'John', 1, 1, 2)
        db = sqlite3.connect(syntax.database(self.home))
        db.row_factory = sqlite3.Row
        units = db.execute("SELECT * FROM units WHERE book='John' AND verse<=2 ORDER BY id").fetchall()
        lines = []
        for u in units:
            if not lines or lines[-1]['clause'] != u['clause']:
                lines.append(dict(clause=u['clause'], units=[]))
            lines[-1]['units'].append(u)
        db.close()
        # The BSB's rows (verse, position, original, Strong's, English, punctuation) in the Greek's
        # order; θεός (a word the BSB reads and these don't) goes with the word before it.
        bsb = [(1, 1, 'Ἐν', 'G1722', 'In', ''), (1, 2, 'ἀρχῇ', 'G0746', '[the] beginning', ''), (1, 3, 'ἦν', 'G1510', 'was', ''),
               (1, 4, 'ὁ', 'G3588', 'the', ''), (1, 5, 'Λόγος', 'G3056', 'Word', ','), (1, 6, 'καὶ', 'G2532', 'and', ''),
               (1, 7, 'ὁ', 'G3588', 'the', ''), (1, 8, 'Λόγος', 'G3056', 'Word', ''), (1, 9, 'ἦν', 'G1510', 'was', ''),
               (1, 10, 'πρὸς', 'G4314', 'with', ''), (1, 11, 'τὸν', 'G3588', '-', ''), (1, 12, 'Θεόν', 'G2316', 'God', '.'),
               (2, 2, 'οὗτος', 'G3778', 'He', ''), (2, 1, 'δὲ', 'G1161', 'And', ''), (2, 3, 'ἦν', 'G1510', 'was', ''),
               (2, 6, 'θεός', 'G2316', 'God', ''), (2, 4, 'ἐν', 'G1722', 'in', ''), (2, 5, 'ἀρχῇ', 'G0746', '[the] beginning', '.')]
        english = syntax.assign_english(lines, bsb, hebrew=False)
        self.assertEqual(english, {0: 'In [the] beginning was the Word,', 1: 'and the Word was with God.',
                                   2: 'And He was in [the] beginning. God'})
        self.assertEqual(len(found['lines']), 3)

    def test_lcs_pairs(self):
        self.assertEqual(syntax.lcs_pairs('abxc', 'abc', lambda a, b: a == b), [(0, 0), (1, 1), (3, 2)])
        self.assertEqual(syntax.lcs_pairs('aa', 'a', lambda a, b: a == b), [(0, 0)])
        self.assertEqual(syntax.lcs_pairs('', 'a', lambda a, b: a == b), [])

    def test_text_fabric_reading(self):
        tf = self.folder / syntax.BHSA_DIR / 'tf' / syntax.BHSA_VERSION
        self.assertEqual(syntax.tf_feature(tf / 'trailer_utf8.tf'), {2: ' ', 3: ' ', 4: '׃ ', 7: ' ', 8: '׃ '})
        slots = syntax.tf_edges(tf / 'oslots.tf', first=9)
        self.assertEqual((slots[9], slots[11], slots[19]), (list(range(1, 9)), [1, 2, 3, 4], [6, 7, 8]))
        self.assertEqual(syntax._nodes('1-3,7'), [1, 2, 3, 7])

    def test_wol_syntax(self):
        source = self.root / 'source'
        source.mkdir()
        (source / 'Jn 1.md').write_text(chapter_file('John', 1, 5, 'NT', 43))
        db = connect(self.home)
        import_source(db, source)
        db.close()
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'syntax', 'Jn 1:1-3'], out, io.StringIO()), 0)
        text = out.getvalue()
        self.assertIn('John 1:1–3: clauses (MACULA Greek (SBLGNT))', text)
        self.assertIn('  3  ὃ γέγονεν   [clause within the subject]', text)
        self.assertIn('οὗτος (pronoun) → λόγος (John 1:1)', text)
        out = io.StringIO()
        cli.main(['--data-home', str(self.root / 'empty'), 'syntax', 'Jn 1:1'], io.StringIO(), out)


    # MARK: What the word card says (lane content-wordcard)

    def test_frames_septuagint_ifs_and_speakers_are_built(self):
        db = sqlite3.connect(syntax.database(self.home))
        # ἦν (1:1!9): its doer is the article's noun, λόγος; θεόν is to whom. ἐγένετο: πάντα does it,
        # and γέγονεν, a finite verb (a clause), is left out. γέγονεν's empty id gives nothing.
        frames = db.execute('SELECT unit, arg, role, target FROM frames ORDER BY unit, seq').fetchall()
        self.assertEqual(frames, [(10010010021, 'AA', 'doer', 10010010031), (10010010021, 'A0', 'what', 10010020013),
                                  (430010010090, 'A0', 'doer', 430010010080), (430010010090, 'A2', 'to', 430010010120),
                                  (430010030040, 'A0', 'doer', 430010030010)])
        # Only content words with a New Testament Strong's: not the prefix, the article, or ποιέω (not in this TAGNT).
        self.assertEqual(db.execute('SELECT s.verse, s.position, s.strong, g.lemma, g.gloss FROM septuagint s '
                                    'JOIN greek_words g USING(strong) ORDER BY 1, 2').fetchall(),
                         [(1, 1, 'G0746', 'ἀρχή', 'beginning'), (1, 3, 'G2316', 'θεός', 'God')])
        dump = '\n'.join(db.iterdump())
        self.assertNotIn('ἀρξῇ', dump)  # MACULA's swapped χ/ξ form is never kept
        # Two conditions, two readings: each "if" its own; "Not applicable" alone gives nothing.
        self.assertEqual(db.execute('SELECT unit, line FROM conditional_words ORDER BY unit').fetchall(),
                         [(430010030010, 'the speaker leaves it open · a warning'),
                          (430010030040, 'the speaker takes it as true · a warning')])
        # Hypothetical, narrated, implied and half-known ranges are left out.
        self.assertEqual(db.execute('SELECT start, end, speaker, alternate FROM speeches ORDER BY start').fetchall(),
                         [(10010010011, 10010010031, 'God', 'Moses'), (430010010010, 430010010050, 'Peter', None)])
        self.assertEqual(db.execute("SELECT label FROM labels WHERE field='frame' AND code='what'").fetchone(), ('Whom or what',))
        self.assertIn('CanIL', db.execute("SELECT attribution FROM sources WHERE id='nt-conditionals'").fetchone()[0])
        db.close()
        self.assertTrue(any('“if” words' in line for line in self.lines))

    def test_word_facts(self):
        facts = syntax.word_facts(self.home, 'John', 1, 1, 3)
        was = facts[(1, 9)]
        self.assertEqual([(r['label'], r['target']['word'], r['target']['verse'], r['target']['position']) for r in was['roles']],
                         [('Who does it', 'λόγος', 1, 8), ('To or for whom', 'θεόν', 1, 12)])
        self.assertEqual(facts[(1, 5)]['speaker'], 'Peter speaking')  # inside Peter's range (1:1, words 1–5)
        self.assertNotIn('speaker', was)
        self.assertEqual(facts[(3, 5)]['if'], 'the speaker takes it as true · a warning')
        hebrew = syntax.word_facts(self.home, 'Genesis', 1, 1, 2)
        self.assertEqual([(r['label'], r['target']['word']) for r in hebrew[(1, 2)]['roles']],
                         [('Who does it', 'אֱלֹהִ֑ים'), ('Whom or what', 'וְהָאָ֗רֶץ')])
        self.assertEqual(hebrew[(1, 1)]['septuagint'], dict(strong='G0746', lemma='ἀρχή', gloss='beginning'))
        self.assertEqual(hebrew[(1, 2)]['speaker'], 'God speaking (or Moses)')
        self.assertEqual(syntax.word_facts(self.root / 'elsewhere', 'John', 1, 1, 1), {})

    def test_frame_roles_in_a_learners_words(self):
        self.assertEqual(syntax.frame_roles('A0:n43003016005 A1:n43003016007'),
                         [('A0', 'doer', [430030160050]), ('A1', 'what', [430030160070])])
        # A Hiphil's causer does it; its A0 is then what it's done to, or to whom beside an A1.
        self.assertEqual([r[:2] for r in syntax.frame_roles('A0:010080130051; AA:010080130031;')], [('AA', 'doer'), ('A0', 'what')])
        self.assertEqual([r[:2] for r in syntax.frame_roles('AA:010010010010; A0:010010010011; A1:010010010012;')],
                         [('AA', 'doer'), ('A1', 'what'), ('A0', 'to')])
        self.assertEqual(syntax.frame_roles('A0:n00000000000'), [])
        self.assertEqual([r[1] for r in syntax.frame_roles('AA2:n44003010025 A0:n44003010020')], ['doer', 'to'])

    def test_if_lines_and_speaker_names(self):
        self.assertEqual(syntax.if_line(['Non-factual'], ['Rebuke']), 'the speaker takes it as not true · a rebuke')
        self.assertEqual(syntax.if_line(['Factual', 'Very Likely'], ['Warn', 'Exhort']),
                         'the speaker takes it as true or very likely · a warning and an appeal')
        self.assertEqual(syntax.if_line(['Factual', 'Neutral'], []), 'the speaker takes it as true or leaves it open')
        self.assertEqual(syntax.if_line([], ['Question', 'Instruct']), 'a question and an instruction')
        self.assertEqual(syntax.if_line(['Not applicable'], ['Not applicable']), '')
        names = {'Peter (Simon)': 'Peter', 'Jews, the': 'The Jews', 'angels at Sodom, two': 'The two angels at Sodom',
                 'Solomon, king': 'King Solomon', 'Abimelech 1, king of the Philistines (in Gerar)': 'Abimelech, king of the Philistines',
                 'disciples': 'The disciples', 'slave drivers, Egyptian': 'Egyptian slave drivers', 'Pharisees, some': 'Some Pharisees',
                 'Ahab, king of Israel': 'Ahab, king of Israel', 'scripture': 'Scripture', 'Psalmist': 'The psalmist',
                 'narrator-JHN': None, '': None}
        self.assertEqual({k: syntax.speaker_name(k) for k in names}, names)
        self.assertEqual(syntax.speaking('Scripture'), 'Quoting Scripture')
        self.assertEqual(syntax.english_name(['of', 'David']), 'David')
        self.assertEqual(syntax.english_name(['your', 'son', 'your']), 'your son')
        self.assertIsNone(syntax.english_name(['the']))

    def test_wol_words_says_what_the_card_says(self):
        source = self.root / 'source'
        source.mkdir()
        (source / 'Jn 1.md').write_text(chapter_file('John', 1, 5, 'NT', 43))
        db = connect(self.home)
        import_source(db, source)
        db.close()
        words = {'installed': True, 'attribution': 'STEPBible', 'verses': [{'verse': 1, 'words': [
            dict(position=p, original=o, translit='t', gloss=g, strong=s) for p, o, g, s in
            [(5, 'λόγος', 'word', 'G3056'), (8, 'λόγος', 'word', 'G3056'), (9, 'ἦν', 'was', 'G1510'), (12, 'θεόν', 'God', 'G2316')]]}]}
        links = {1: {8: [('the', 'here'), ('Word', 'here')], 9: [('was', 'here')]}}
        out = io.StringIO()
        with mock.patch('server.wordstudy.verse_words', return_value=words), \
                mock.patch('server.nasb_align.linked', return_value=links):
            self.assertEqual(cli.main(['--data-home', str(self.home), 'words', 'Jn 1:1'], out, io.StringIO()), 0)
        text = out.getvalue()
        # NASB95's words, small words off; STEPBible's gloss where nothing is linked.
        self.assertIn('ἦν: Who does it: “Word” · To or for whom: “God”', text)
        self.assertIn('Peter speaking', text)


if __name__ == '__main__':
    unittest.main()
