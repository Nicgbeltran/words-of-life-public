"""The commentaries and dictionaries added on 2026-10-07 (docs/content-plan.md 1, 4, 10, 11, 12, 19):
Darby's Synopsis whole, Morrish's dictionary, JFB's Song of Solomon, the UBS Flora, Fauna and Realia
handbooks, Utley's commentary and Special Topics, and unfoldingWord's translationWords,
translationQuestions and translationAcademy. Every fixture is made up, in each source's own format;
none of it is a source's text or Scripture."""
import gzip
import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path

from server import jfb, library, stem, ubsffr, unfoldingword, utley


def page(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')


# ---------------------------------------------------------------- STEM: Darby and Morrish

def darby_page(book, label, body, contents=''):
    """One of STEM's Synopsis pages: location bar, contents in a sidebar, the text, links at the foot."""
    return f'''<html><head><title>{book} - Synopsis</title><script>var x = 1;</script></head><body>
  <!-- location -->
  <table><tr><td>stempublishing.com : J. N. Darby : Synopsis : {book} : {label}</td><td><a href="x.html">Next chapter</a></td></tr></table>
  <center><h1>{book}</h1><h2>{label}</h2></center>
  <table><tr>
  <!-- sidebar -->
      <td><strong>{label}</strong><br>{contents}</td>
  <!-- body -->
      <td valign="top">
     <center><h4>A made-up heading</h4></center>
    <p>
    {body}
    </p>
      </td>
    </tr></table>
  <!-- link to top -->
  <table><tr><td><a href="../index.html">Index</a></td></tr></table></body></html>'''


def general_page(title, body):
    return f'''<html><body>
    <!-- location -->
  <table><tr><td>stempublishing.com : J. N. Darby : Synopsis : {title}</td></tr></table>
<h2>Introduction</h2>
<p>{body}</p>
  <!-- link to top -->
<table><tr><td><a href="index.html">Index</a></td></tr></table></body></html>'''


LONG = ' made up words to fill a line of the introduction so that it reads as one long paragraph' * 2


def write_darby(folder):
    root = folder / stem.DARBY_FOLDER
    page(root / 'index.html', '<a href="genesis/genesis0.html">Genesis</a>')
    page(root / 'preface0.html', general_page('Preface', 'A made-up preface.'))
    page(root / 'OT_Intro.html', general_page('Introduction to the Old Testament', 'A made-up introduction to the Old Testament.'))
    page(root / 'Ep_Intro.html', general_page('Introduction to the Epistles', 'A made-up introduction to the epistles.'))
    page(root / 'genesis/genesis0.html', darby_page('Genesis', 'Introduction', 'Genesis introduced, made up.'))
    page(root / 'genesis/genesis1.html', darby_page('Genesis', 'Chapter 1', 'On the first chapter, made up.'))
    page(root / 'genesis/genesis2.html', darby_page('Genesis', 'Chapters 2 to 3', 'On two chapters,\nmade up.{* A made-up footnote.}'))
    page(root / 'genesis/genesis4.html', darby_page('Genesis', 'Chapters 4 to 5:10', 'Into the fifth, made up.'))
    page(root / 'ruth/ruth.html', darby_page('Ruth', 'Summary', 'The whole book, made up.'))
    page(root / 'psalms/psalmsa.html', darby_page('Psalms', 'Book 1', 'The first book, made up.'))
    page(root / 'psalms/psalms1.html', darby_page('Psalms', 'Psalm 1', 'The first psalm, made up.'))
    page(root / 'psalms/psalms42.html', darby_page('Psalms', 'Psalms 42, 43', 'Two psalms, made up.'))
    page(root / 'matthew/matthew0.html', darby_page('Matthew', 'Introduction', 'Matthew introduced,' + LONG))
    page(root / 'romans/romans0.html', darby_page('Romans', 'Introduction', 'Romans introduced,' + LONG))
    page(root / 'romans/romans1.html', darby_page('Romans', 'Chapter 1', 'STEM on Romans 1, made up.'))


MORRISH = '''<html><head><script>x</script></head><body>
<div class="navbar"><a href="../index.html">STEM Publishing</a>: Bible Dictionary A 1</div>
<div><h2>Bible Dictionary A 1</h2>
   <p id=a1><b>Aaron </b>[Aa'ron]</p>
   <p>A made-up son of a made-up house. Ex. 17:12. And Num. 20:10-29.*</p>
   <p>* A made-up footnote, <i>with</i> Heb. 5:1-2.</p>
   <p id=a2><b>Ab</b>.</p>
   <p>See MONTHS.</p>
   <p id=a3><b>Apostles </b></p>
   <p>Lists that follow.</p>
   <table border><tr><td><b>Matt. 10:2-4.</b><br /> 1 Peter and <br /> 2 Andrew.</td>
     <td><b>Mark 3:16-19.</b><br /> 1 Peter.<br /> 3 James.</td></tr></table>
   <p><img src="166.png" alt="A Made-up Chart"></p>
   <p>The Hebrew &#x05d6; <!-- <span style="font-family: 'Hebraica'">z</span> --> z.</p>
</div></body></html>'''
SYNONYMS = '''<html><body><div class="navbar">N.T. Synonyms</div><div><h2>New Testament Synonyms.</h2>
<table><tr><td><a href="858_877.html#a1">&nbsp;1</a> To Touch, Handle.<br />
<a href="858_877.html#a2">&nbsp;2</a> Old. Ancient.<br /></td></tr></table>
<p>A short made-up introduction. 1 Cor. 2:10.</p>
<p id="a1"><b>1. TO TOUCH, HANDLE.</b></p>
<p>&#7941;&#960;&#964;&#959;&#956;&#945;&#953; is made up, Luke 5:13.</p>
<p id="a2"><b>2. OLD. ANCIENT.</b></p>
<p>Also made up.</p></div></body></html>'''


def write_morrish(folder):
    root = folder / stem.MORRISH_FOLDER
    page(root / '001_028.html', MORRISH)
    page(root / '858_877.html', SYNONYMS)


# ---------------------------------------------------------------- CCEL's JFB

JFB = '''<ThML><ThML.body>
<div2 title="Ecclesiastes" id="x.xxi">
<scripCom type="Commentary" passage="Ec 1:1" parsed="|Eccl|1|1|0|0" osisRef="Bible:Eccl.1.1" />
<div class="Commentary"><p><b>1.</b> Not wanted, made up.</p></div>
</div2>
<div2 title="Song of Solomon" id="x.xxii">
<div3 title="Introduction"><p>A made-up introduction.</p></div3>
<div3 title="Chapter 1">
<scripCom type="Commentary" passage="So 1" parsed="|Song|1|0|0|0" osisRef="Bible:Song.1" />
<p class="Center">CHAPTER 1</p>
<scripCom type="Commentary" passage="So 1:1" parsed="|Song|1|1|0|0" osisRef="Bible:Song.1.1" />
<div class="Commentary"><p><scripRef passage="So 1:1-17">So 1:1-17</scripRef>. A made-up canticle.</p>
<p><b>1. The song</b>—made up (<scripRef passage="Ex 29:37">Ex 29:37</scripRef>).</p></div>
<scripCom type="Commentary" passage="So 1:2" parsed="|Song|1|2|0|0" osisRef="Bible:Song.1.2" />
</div><div class="Commentary">
<scripCom type="Commentary" passage="So 1:3" parsed="|Song|1|3|0|0" osisRef="Bible:Song.1.3" />
</div><div class="Commentary"><p><b>3. savour</b>—made up too.</p>
</div></div3></div2>
<div2 title="Isaiah" id="x.xxiii">
<scripCom type="Commentary" passage="Isa 1:1" parsed="|Isa|1|1|0|0" osisRef="Bible:Isa.1.1" />
<p>Not wanted either.</p></div2>
</ThML.body></ThML>'''


# ---------------------------------------------------------------- UBS Flora, Fauna and Realia

FAUNA = '''<?xml version="1.0"?>
<Thematic_Lexicon>
  <ThemLex_Entry Key="0"><Title>Contents and Introduction</Title><Intro /><Index /><Sections /></ThemLex_Entry>
  <ThemLex_Entry Key="2.2">
    <Title>Antelope</Title><Intro /><Index />
    <Sections>
        <Section Type="entry" Content="reference">
          <Heading>Reference:"</Heading><SubHeading />
          <LanguageSets>
            <LanguageSet Language="Hebrew"><Lemma>דִּישׁוֹן</Lemma><Transliteration>dishon</Transliteration>
            <References><Reference>00501400500018</Reference><Reference>03900301900010</Reference></References></LanguageSet>
          </LanguageSets>
          <Paragraphs />
        </Section>
        <Section Type="entry" Content="discussion">
          <Heading>Discussion:</Heading><SubHeading /><LanguageSets />
          <Paragraphs>
            <Paragraph><Image Id="x"/>Made up: either the <i>addax</i> or the kobus [<a>KJV</a> ] (see also <l target="FAUNA:2.7">2.7 Bubal</l>), in <s>00501400401000-00501400601000</s>.</Paragraph>
            <Paragraph>—————</Paragraph>
          </Paragraphs>
        </Section>
    </Sections>
  </ThemLex_Entry>
</Thematic_Lexicon>'''
REALIA = '''<?xml version="1.0"?>
<Thematic_Lexicon>
  <ThemLex_Entry Key="1.6">
    <Title>Commerce</Title><Intro />
    <Index><IndexItem Number="1.6.1" Description="Balance scales" Target="REALIA:1.6.1" /></Index>
    <Sections />
  </ThemLex_Entry>
  <ThemLex_Entry Key="1.6.1">
    <Title>Balance scales</Title><Intro /><Index />
    <Sections>
      <Section Type="entry" Content="references">
        <Heading>References:</Heading>
        <LanguageSets>
          <LanguageSet Language="Greek"><Lemma>ζυγός</Lemma><Transliteration>zugos</Transliteration>
            <References><Reference>G06600600500052</Reference><Reference>L07102102500020</Reference></References></LanguageSet>
          <LanguageSet Language="Latin"><Lemma>statera</Lemma><References><Reference>V08200303400010</Reference></References></LanguageSet>
        </LanguageSets>
      </Section>
      <Section Type="entry" Content="usage">
        <Heading>Usage:</Heading><SubHeading /><LanguageSets />
        <Paragraphs><Paragraph>Made up (see 1.1.6 Sickle&lt;REALIA:1.1.6&gt;), as in <s>L07100102200016</s>.</Paragraph></Paragraphs>
      </Section>
    </Sections>
  </ThemLex_Entry>
</Thematic_Lexicon>'''
UBS_HEBREW = [{'Lemma': 'דִּישׁוֹן', 'StrongCodes': ['H1788'], 'BaseForms': []}]
# The Greek dictionary writes the lemma with the oxia, the handbook with the tonos: the same letter.
UBS_GREEK = [{'Lemma': 'ζυγός', 'StrongCodes': ['G2218'], 'BaseForms': []}]


def write_ubs(folder):
    page(folder / 'UBS/FAUNA_1.1_en.xml', FAUNA)
    page(folder / 'UBS/REALIA_1.1_en.xml', REALIA)
    page(folder / 'UBS/UBSHebrewDic-v0.9.4-en.JSON', json.dumps(UBS_HEBREW))
    page(folder / 'UBS/UBSGreekNTDic-v1.1-en.JSON', json.dumps(UBS_GREEK))


# ---------------------------------------------------------------- Utley

def utley_chapter(head, boxes, before='', after=''):
    notes = ''.join(f'''<p class="BibleTextBox">NASB (UPDATED) TEXT: {label}<br />
<span class="verseIndentsmall">&nbsp;</span><sup>1</sup>Made-up NASB words that are left out.</p>
{body}''' for label, body in boxes)
    return f'''<html><head><title>x</title></head><body>
<p class="CenterContents">| <a href="/">Home</a> | <a href="VOL01.html">Contents</a> |</p>
<h1 class="SectionHeader">{head}</h1>
<p class="ParaDivHead">PARAGRAPH DIVISIONS OF MODERN TRANSLATIONS</p>
<table class="ParDivTabBorder">
<tr class="VersionHeader"><td>UBS<sup>4</sup></td><td>NKJV</td></tr>
<tr><td class="ParDivData5">A made-up heading</td><td class="ParDivData5">Another</td></tr>
<tr><td class="ParDivData5">5:1-2</td><td class="ParDivData5"></td></tr>
</table>
<p><b>READING CYCLE THREE&ensp;(see <a href="/x.htm">"Seminar"</a>)</b></p>
<p class="Up1"><b><i>FOLLOWING THE ORIGINAL AUTHOR'S INTENT AT PARAGRAPH LEVEL</i></b></p>
<p class="TI2">This is a study <span class="mu">guide</span> commentary, made up.</p>
<p><b>CONTEXTUAL INSIGHTS</b></p>
<ol class="ua"><li>A made-up insight
  <ol><li>its first point</li><li>its second</li></ol></li><li>Another insight</li></ol>
{before}
<p><span class="BoldText">WORD AND PHRASE STUDY</span></p>
{notes}
<p><b>DISCUSSION QUESTIONS</b></p>
<p class="TI2">These discussion questions are provided to help you, made up.</p>
<ol class="In1 Up1"><li>A made-up question?</li></ol>
<p class="CenterContents">| <a href="/">Home</a> |</p>
<p><span class="style2">Copyright &copy; 2014 <a href="/bli">Bible Lessons International</a></span></p>
</body></html>'''


def write_utley(folder):
    nt = folder / 'Utley/new_testament_studies'
    page(nt / 'VOL01/VOL01_05.html', utley_chapter('MATTHEW 5', [
        ('MATTHEW 5:1-2', '<p><b>5:1 "the crowds"</b> Made up (cf. Matt. 4:23-25).</p>\n'
                          '<p><a href="/special_topics/gospel.html">Special Topic: The Gospel</a></p>'),
        ('MATTHEW 5:48-6:2', '<p><b>5:48 "perfect"</b> Made up across chapters.</p>'
                             '<table><tr class="Par2"><td>NASB</td><td>&emsp;"made up"</td></tr></table>'),
        # Most Old Testament volumes leave the book out, and some boxes mark half verses.
        ('6:3-4a', '<p>The page\'s own book, made up.</p><p>Copyright &copy; 2014 Bible Lessons International</p>'),
        ('CC:VV-VV', '<p>An unreadable box, made up.</p>')]))
    page(nt / 'VOL01/VOL01_introduction.html', '''<body><p class="CenterContents">| Home |</p>
<p class="SectionHeader">INTRODUCTION TO MATTHEW</p><p><b>OPENING STATEMENT</b></p>
<ol class="ua"><li>A made-up opening.</li></ol></body>''')
    page(nt / 'VOL06/VOL06B_introduction.html', '<body><p class="SectionHeader">INTRODUCTION</p><p>Philippians, made up.</p></body>')
    page(nt / 'VOL06/VOL06B_01.html', utley_chapter('PHILIPPIANS 1', [('PHILIPPIANS 1:1-2', '<p>Made up on Philippians.</p>')]))
    page(nt / 'VOL07/VOL07C_01.html', utley_chapter('PHILEMON', [('VERSES 1-3', '<p>Made up on Philemon.</p>')]))
    page(nt / 'VOL07/VOL07C_02.html', '<body><p class="SectionHeader">INTRODUCTION TO PHILEMON AND JUDE</p><p>Made up.</p></body>')
    page(nt / 'VOL12/VOL12_02-03.html', utley_chapter('REVELATION 2 - 3 (Futurist/Idealist)', [
        ('REVELATION 2:1-7', '<p>The 1996 edition, made up.</p>')]))
    page(nt / 'VOL12P/VOL12P_02-03.html', utley_chapter('REVELATION 2 - 3 (Partial Preterist/Idealist)', [
        ('REVELATION 2:1-7', '<p>The 2024 edition, made up.</p>')]))
    topics = folder / 'Utley/special_topics'
    page(topics / 'special_topics.html', '<a href="gospel.html">The Gospel</a><br><a href="kingdom_of_god.html">Kingdom of God</a>')
    page(topics / 'gospel.html', '''<body><p class="CenterContents">| Home |</p><h1 class="SectionHeader">SPECIAL TOPIC: THE GOSPEL</h1>
<p>Made up on the gospel, Rom. 1:16-17; 10:9.</p><ol><li>first</li><li>second</li></ol></body>''')


# ---------------------------------------------------------------- unfoldingWord

TW_GRACE = '''# grace, gracious

## Definition:

The word “grace” is made up here.

* A **made-up** point.

(Translation suggestions: [How to Translate Names](rc://en/ta/man/translate/translate-names))

(See also: [Abraham](../names/abraham.md))

## Bible References:

* [Acts 4:33](rc://en/tn/help/act/04/33)
* [Genesis 43:28-29](rc://en/tn/help/gen/43/28)

## Examples from the Bible stories:

* __[4:6](rc://en/tn/help/obs/04/06)__ A made-up story frame.

## Word Data:

* Strong’s: H2580, G54850
'''
TA_METAPHOR = '''### Description

A made-up description, like a simile (see [[rc://*/ta/man/translate/figs-simile]] and [Simile](../figs-simile/01.md)).

> He is a **lion** (Matthew 5:13 ULT)
'''


def write_unfoldingword(folder):
    root = folder / 'unfoldingWord'
    root.mkdir(parents=True, exist_ok=True)
    commits = unfoldingword.COMMITS
    with zipfile.ZipFile(root / f'en_tw-{commits["en_tw"][:12]}.zip', 'w') as z:
        z.writestr('en_tw/bible/kt/grace.md', TW_GRACE)
        z.writestr('en_tw/bible/names/abraham.md', '# Abraham, Abram\n\n## Definition:\n\nMade up.\n')
    with zipfile.ZipFile(root / f'en_tq-{commits["en_tq"][:12]}.zip', 'w') as z:
        z.writestr('en_tq/tq_ROM.tsv', 'Reference\tID\tTags\tQuote\tOccurrence\tQuestion\tResponse\n'
                                       '8:15\tab12\t\t\t0\tA made-up question?\tA made-up answer.\n'
                                       '8:15\tcd34\t\t\t0\tA second?\tYes, made up.\n'
                                       '8:38-9:1\tef56\t\t\t0\tAcross chapters?\tMade up.\n')
    with zipfile.ZipFile(root / f'en_ta-{commits["en_ta"][:12]}.zip', 'w') as z:
        z.writestr('en_ta/translate/toc.yaml', 'sections:\n  - title: "Figures"\n    link: figs-metaphor\n')
        z.writestr('en_ta/translate/figs-metaphor/title.md', 'Metaphor\n')
        z.writestr('en_ta/translate/figs-metaphor/sub-title.md', 'What is a metaphor?\n')
        z.writestr('en_ta/translate/figs-metaphor/01.md', TA_METAPHOR)
        z.writestr('en_ta/translate/figs-simile/title.md', 'Simile\n')
        z.writestr('en_ta/translate/figs-simile/01.md', 'Made up.\n')
        z.writestr('en_ta/checking/acceptable/title.md', 'Acceptable Style\n')
        z.writestr('en_ta/checking/acceptable/01.md', 'Not read: the manual for checking.\n')
    (root / 'tn_ROM.tsv').write_text('Reference\tID\tTags\tSupportReference\tQuote\tOccurrence\tNote\n'
                                     '8:15\tab12\t\t\tπνεῦμα\t1\tMade up. (See: [[rc://*/ta/man/translate/figs-metaphor]])\n',
                                     encoding='utf-8')


def helloao_jfb():
    """The Free Use Bible API's JFB as it is: Song of Songs with its introduction and empty chapters."""
    return {'commentary': {}, 'books': [
        {'id': 'ECC', 'introduction': 'Made up.', 'chapters': [{'number': 1, 'content': [{'type': 'verse', 'number': 2, 'content': ['Made up.']}]}]},
        {'id': 'SNG', 'introduction': 'A made-up introduction.', 'chapters': [{'number': 1, 'content': []}]}]}


class ContentCommentaryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.folder = Path(self.temp.name) / 'open'
        self.folder.mkdir()

    def tearDown(self):
        self.temp.cleanup()

    # -------------------------------------------------- Darby

    def test_darby_sections_introductions_and_psalm_books(self):
        write_darby(self.folder)
        opened = {'Matthew': 'Matthew Chapter 1\n\nMatthew introduced,' + LONG + ' and more.'}
        rows, intros, overviews = stem.darby(self.folder, {'Genesis': 50, 'Ruth': 4, 'Psalms': 150, 'Matthew': 28, 'Romans': 16},
                                             opened)
        genesis = [r for r in rows if r[1] == 'Genesis']
        self.assertEqual([r[2:5] for r in genesis], [(1, 1, 999), (2, 1, 999), (3, 1, 999), (4, 1, 999), (5, 1, 10)])
        self.assertEqual(genesis[1][5], 'Chapters 2 to 3\n\nA made-up heading\n\nOn two chapters, made up.{* A made-up footnote.}')
        self.assertEqual(genesis[2][5], genesis[1][5])  # the section is on each chapter it covers
        self.assertNotIn('stempublishing', ''.join(r[5] for r in rows))  # the site's location bar and contents aren't text
        self.assertEqual([r[2:5] for r in rows if r[1] == 'Ruth'], [(c, 1, 999) for c in range(1, 5)])  # a summary of the whole book
        self.assertEqual([r[2] for r in rows if r[1] == 'Psalms'], [1, 42, 43])
        self.assertEqual(overviews, {('Psalms', 1): 'Book 1\n\nA made-up heading\n\nThe first book, made up.'})
        self.assertEqual(intros['Genesis'], 'Preface\n\nA made-up preface.\n\nIntroduction to the Old Testament\n\n'
                                            'A made-up introduction to the Old Testament.\n\nGenesis\n\nA made-up heading\n\n'
                                            'Genesis introduced, made up.')
        self.assertNotIn('Matthew', intros)  # its first chapter already opens with it
        self.assertTrue(intros['Romans'].startswith('Introduction to the Epistles\n\nA made-up introduction to the epistles.\n\nRomans\n\n'))

    def test_darby_joins_the_module_new_testament(self):
        write_darby(self.folder)
        module = [('darby', 'Romans', 1, 1, 999, 'Romans Chapter 1 from the module, made up.')]
        rows, intros, chapters = library.darby_whole(self.folder, module, {}, {}, {'Genesis': 50, 'Romans': 16})
        self.assertEqual([r[5] for r in rows if r[1] == 'Romans'], ['Romans Chapter 1 from the module, made up.'])
        self.assertTrue(any(r[1] == 'Genesis' for r in rows))
        self.assertIn('Romans', intros)

    # -------------------------------------------------- Morrish

    def test_morrish_entries_tables_pictures_and_synonyms(self):
        write_morrish(self.folder)
        found = {key: (title, text) for key, title, text in stem.morrish_entries(self.folder)}
        self.assertEqual(found['001_028#a1'], ('Aaron', "[Aa'ron]\n\nA made-up son of a made-up house. Ex. 17:12. And "
                                                        'Num. 20:10-29.*\n\n* A made-up footnote, with Heb. 5:1-2.'))
        self.assertEqual(found['001_028#a2'], ('Ab', 'See MONTHS.'))
        apostles = found['001_028#a3'][1]
        self.assertIn('Matt. 10:2-4. | Mark 3:16-19.\n1 Peter and | 1 Peter.\n2 Andrew. | 3 James.', apostles)
        self.assertIn('[Picture: A Made-up Chart]', apostles)
        self.assertIn('The Hebrew ז z.', apostles)  # STEM's old Hebrew-font letter, in a comment, isn't text
        self.assertEqual(found['synonyms'][0], 'New Testament Synonyms')
        self.assertTrue(found['synonyms'][1].endswith('1. To Touch, Handle.\n2. Old. Ancient.'))
        self.assertEqual(found['synonyms#a1'], ('To Touch, Handle (New Testament synonyms)', 'ἅπτομαι is made up, Luke 5:13.'))
        db = sqlite3.connect(':memory:')
        db.executescript(library.SCHEMA)
        self.assertEqual(stem.load_morrish(db, self.folder, lambda _: None), 1)
        aaron = db.execute("SELECT id FROM articles WHERE key='001_028#a1'").fetchone()[0]
        self.assertEqual(db.execute('SELECT book,start,finish FROM article_refs WHERE article=? ORDER BY rowid', (aaron,)).fetchall(),
                         [('Exodus', 17012, 17012), ('Numbers', 20010, 20029), ('Hebrews', 5001, 5002)])
        apostles_id = db.execute("SELECT id FROM articles WHERE key='001_028#a3'").fetchone()[0]
        refs = db.execute('SELECT book FROM article_refs WHERE article=?', (apostles_id,)).fetchall()
        self.assertNotIn(('1 Peter',), refs)  # "1 Peter." over "2 Andrew." in a table isn't 1 Peter 2

    # -------------------------------------------------- JFB

    def test_jfb_song_of_solomon_fills_only_the_gap(self):
        path = self.folder / jfb.PATH
        path.parent.mkdir(parents=True)
        path.write_bytes(gzip.compress(JFB.encode()))
        rows, added = jfb.fill([('jamieson-fausset-brown', 'Ecclesiastes', 1, 2, 2, 'From the feed.')], self.folder)
        self.assertEqual(added, ['Song of Solomon'])
        song = [r for r in rows if r[1] == 'Song of Solomon']
        self.assertEqual([r[2:5] for r in song], [(1, 1, 1), (1, 3, 3)])  # a marker with nothing after it gives nothing
        self.assertEqual(song[0][5], 'So 1:1-17. A made-up canticle.\n\n1. The song—made up (Ex 29:37).')
        self.assertEqual(song[1][5], 'savour—made up too.')  # the verse number CCEL bolds is dropped, as the feed drops it
        self.assertEqual(len(rows), 3)  # nothing from the other books
        rows, added = jfb.fill(rows, self.folder)
        self.assertEqual((len(rows), added), (3, []))  # a book the source has is left alone

    # -------------------------------------------------- UBS Flora, Fauna and Realia

    def test_ubs_handbooks(self):
        write_ubs(self.folder)
        db = sqlite3.connect(':memory:')
        db.executescript(library.SCHEMA)
        hebrew = {('Malachi', 3, 19): ('Malachi', 4, 1)}
        self.assertEqual(ubsffr.load(db, self.folder, lambda _: None, hebrew), 2)
        rows = {r[0]: r[1:] for r in db.execute('SELECT key,id,title,text,refs FROM articles')}
        self.assertNotIn('FAUNA:0', rows)  # the handbook's own contents
        ident, title, text, count = rows['FAUNA:2.2']
        self.assertEqual(title, 'Antelope')
        self.assertEqual(text, 'Hebrew: דִּישׁוֹן (dishon) — Deuteronomy 14:5; Malachi 4:1\n\nDiscussion\n\n'
                               'Made up: either the addax or the kobus [KJV ] (see also 2.7 Bubal), in Deuteronomy 14:4–6.')
        self.assertEqual(db.execute('SELECT book,start,finish FROM article_refs WHERE article=? ORDER BY rowid', (ident,)).fetchall(),
                         [('Deuteronomy', 14005, 14005), ('Malachi', 4001, 4001), ('Deuteronomy', 14004, 14006)])
        self.assertEqual(db.execute('SELECT strong FROM article_strongs WHERE article=?', (ident,)).fetchall(), [('H1788',)])
        self.assertEqual(rows['REALIA:1.6'][1:3], ('Commerce', '1.6.1 Balance scales'))
        ident, _, text, _ = rows['REALIA:1.6.1']
        self.assertEqual(text, 'Greek: ζυγός (zugos) — Revelation 6:5; Sirach 21:25\n\nLatin: statera — 2 Esdras 3:34\n\n'
                               'Usage\n\nMade up (see 1.1.6 Sickle), as in Sirach 1:22.')
        self.assertEqual(db.execute('SELECT book,start FROM article_refs WHERE article=?', (ident,)).fetchall(), [('Revelation', 6005)])
        self.assertEqual(db.execute('SELECT strong FROM article_strongs WHERE article=?', (ident,)).fetchall(), [('G2218',)])
        self.assertEqual(dict(db.execute('SELECT id,kind FROM sources')), {'ubs-fauna': 'dictionary', 'ubs-realia': 'dictionary'})

    # -------------------------------------------------- Utley

    def test_utley_commentary_overviews_and_revelation_editions(self):
        write_utley(self.folder)
        books = [(b, 1 if b == 'Philemon' else 150) for b in library.BOOKS]
        rows, intros, overviews = utley.commentary(self.folder, books)
        by = {(r[1], r[2], r[3]): r for r in rows}
        self.assertEqual(by[('Matthew', 5, 1)][4], 2)
        self.assertEqual(by[('Matthew', 5, 1)][5], '5:1 "the crowds" Made up (cf. Matt. 4:23-25).\n\nSpecial Topic: The Gospel')
        self.assertNotIn('NASB words', ''.join(r[5] for r in rows))  # the NASB text boxes aren't copied
        self.assertEqual((by[('Matthew', 5, 48)][4], by[('Matthew', 6, 1)][4]), (999, 2))  # across chapters: on both
        self.assertIn('NASB | "made up"', by[('Matthew', 5, 48)][5])
        self.assertEqual(by[('Matthew', 6, 3)][4:], (4, "The page's own book, made up.\n\nAn unreadable box, made up."))
        self.assertEqual(by[('Philemon', 1, 1)][4], 3)  # a book of one chapter: "VERSES 1-3"
        self.assertEqual(intros['Philemon'], 'INTRODUCTION TO PHILEMON AND JUDE\n\nMade up.')  # on several books: its volume's
        self.assertEqual(by[('Revelation', 2, 1)][5], 'The 2024 edition, made up.')
        overview = overviews[('Matthew', 5)]
        self.assertEqual(overview, 'MATTHEW 5\n\nPARAGRAPH DIVISIONS OF MODERN TRANSLATIONS\n\nUBS 4: A made-up heading · 5:1-2\n'
                                   'NKJV: Another\n\nCONTEXTUAL INSIGHTS\n\nA. A made-up insight\n1. its first point\n2. its second\n'
                                   'B. Another insight\n\nDISCUSSION QUESTIONS\n\n1. A made-up question?')
        self.assertEqual(overviews[('Matthew', 6)], overview)  # the page covers both chapters
        self.assertEqual(intros['Matthew'], 'INTRODUCTION TO MATTHEW\n\nOPENING STATEMENT\n\nA. A made-up opening.')
        self.assertEqual(intros['Philippians'], 'INTRODUCTION\n\nPhilippians, made up.')  # named by the pages beside it
        rows_1996, intros_1996, _ = utley.commentary(self.folder, books, revelation_1996=True)
        self.assertEqual([(r[0], r[1], r[5]) for r in rows_1996],
                         [('utley-revelation-1996', 'Revelation', 'The 1996 edition, made up.')])
        self.assertEqual(intros_1996, {})

    def test_utley_special_topics(self):
        write_utley(self.folder)
        found = list(utley.topics(self.folder))
        self.assertEqual(found, [('special_topics/gospel.html', 'The Gospel', 'Made up on the gospel, Rom. 1:16-17; 10:9.\n\n1. first\n2. second')])
        db = sqlite3.connect(':memory:')
        db.executescript(library.SCHEMA)
        self.assertEqual(utley.load_topics(db, self.folder, lambda _: None), 1)
        self.assertEqual(db.execute('SELECT book,start,finish FROM article_refs ORDER BY rowid').fetchall(),
                         [('Romans', 1016, 1017), ('Romans', 10009, 10009)])
        licence = db.execute("SELECT licence FROM sources WHERE id='utley-topics'").fetchone()[0]
        self.assertIn('Dr. Bob Utley', licence)
        self.assertIn('freebiblecommentary.org', licence)

    # -------------------------------------------------- unfoldingWord

    def test_translation_words_academy_and_questions(self):
        write_unfoldingword(self.folder)
        books = [(b, 150) for b in library.BOOKS]
        titles = unfoldingword.titles(self.folder)
        self.assertEqual(titles[('ta', 'translate/figs-metaphor')], 'Metaphor')
        words = {key: rest for key, *rest in unfoldingword.words_articles(self.folder, books, titles)}
        title, text, refs, strongs = words['kt/grace']
        self.assertEqual(title, 'Grace, gracious')
        self.assertIn('(Translation suggestions: How to Translate Names)\n\n(See also: Abraham)', text)
        self.assertNotIn('rc://', text)
        self.assertNotIn('story frame', text)  # Open Bible Stories examples are left out
        self.assertIn('• A made-up point.', text)
        self.assertEqual(refs, [('Acts', 4033, 4033), ('Genesis', 43028, 43029)])
        self.assertEqual(strongs, ['H2580', 'G5485'])  # unfoldingWord's G54850 is Strong's G5485
        academy = list(unfoldingword.academy_articles(self.folder, titles))
        self.assertEqual([a[:2] for a in academy], [('translate/figs-metaphor', 'Metaphor'), ('translate/figs-simile', 'Simile')])
        self.assertTrue(academy[0][2].startswith('What is a metaphor?\n\nDescription\n\nA made-up description, like a simile '
                                                 '(see Simile and Simile).'))
        questions = unfoldingword.questions(self.folder, books)
        self.assertEqual(questions, [('translation-questions', 'Romans', 8, 15, 15,
                                      'Q. A made-up question?\nA. A made-up answer.\n\nQ. A second?\nA. Yes, made up.'),
                                     ('translation-questions', 'Romans', 8, 38, 999, 'Q. Across chapters?\nA. Made up.'),
                                     ('translation-questions', 'Romans', 9, 1, 1, 'Q. Across chapters?\nA. Made up.')])
        notes = library.translation_notes(self.folder)[0]
        self.assertEqual(notes[0][5], 'πνεῦμα: Made up. (See: Metaphor)')  # a bare link is the title it points to

    # -------------------------------------------------- the library built with all of them

    def test_library_loads_them_with_their_licences(self):
        f = self.folder
        write_darby(f)
        write_morrish(f)
        write_ubs(f)
        write_utley(f)
        write_unfoldingword(f)
        (f / 'HelloAO/commentaries').mkdir(parents=True)
        (f / 'HelloAO/commentaries/jamieson-fausset-brown.json').write_text(json.dumps(helloao_jfb()))
        (f / jfb.PATH).parent.mkdir(parents=True, exist_ok=True)
        (f / jfb.PATH).write_bytes(gzip.compress(JFB.encode()))
        home = Path(self.temp.name) / 'home'
        with redirect_stdout(io.StringIO()):
            library.load(home, f)
        db = sqlite3.connect(library.database(home))
        sources = {r[0]: r[1:] for r in db.execute('SELECT id,kind,name,licence FROM sources')}
        for sid in ['darby', 'jamieson-fausset-brown', 'utley', 'utley-revelation-1996', 'translation-questions']:
            self.assertEqual(sources[sid][0], 'commentary', sid)
        for sid in ['morrish', 'ubs-fauna', 'ubs-realia', 'utley-topics', 'translation-words', 'translation-academy']:
            self.assertEqual(sources[sid][0], 'dictionary', sid)
        self.assertEqual(sources['darby'][1], "Darby's Synopsis of the Books of the Bible")  # one Darby, not two
        self.assertIn('STEM Publishing', sources['darby'][2])
        self.assertIn('CCEL', sources['jamieson-fausset-brown'][2])
        self.assertIn('Dr. Bob Utley', sources['utley'][2])
        self.assertIn('unfoldingword.org/utq', sources['translation-questions'][2])
        self.assertIn('Morrish died', sources['morrish'][2])
        groups = dict(db.execute('SELECT source,grp FROM source_groups'))
        self.assertEqual((groups['translation-questions'], groups['utley'], groups['utley-revelation-1996'], groups['darby']),
                         ('Study notes', 'Whole Bible', 'On single books', 'Brethren and dispensational'))
        db.close()
        # What the apps and wol read: commentary on verses, a chapter beside the text, introductions, articles.
        on = lambda book, chapter, verse, source: library.commentary(home, {'book': book, 'chapter': chapter, 'start': verse,
                                                                             'source': source})['commentaries'][0]
        self.assertEqual(on('Genesis', 3, 1, 'darby')['entries'][0]['text'].split('\n\n')[0], 'Chapters 2 to 3')
        self.assertEqual(on('Song of Solomon', 1, 3, 'jamieson-fausset-brown')['entries'][0]['text'], 'savour—made up too.')
        self.assertTrue(on('Revelation', 2, 1, 'utley-revelation-1996')['entries'][0]['text'].startswith('The 1996 edition'))
        self.assertTrue(on('Romans', 8, 15, 'translation-questions')['entries'][0]['text'].startswith('Q. A made-up question?'))
        column = library.chapter_commentary(home, {'book': 'Matthew', 'chapter': '5', 'source': 'utley'})['commentary']
        self.assertTrue(column['overview'].startswith('MATTHEW 5'))
        self.assertTrue(library.introduction(home, {'book': 'Genesis', 'source': 'darby'})['text'].startswith('Preface'))
        grace = library.find_articles(home, 'Grace', exact=False)
        self.assertEqual([(a['source'], a['title']) for a in grace], [('translation-words', 'Grace, gracious')])
