"""The hymn books (server/hymnals.py), Robertson's Harmony (server/harmony.py) and the daily
readings (server/devotionals.py): loaded into a library from made-up files in each source's real
format, then read as wol and the apps read them. None of it is any work's text or Scripture."""
import contextlib
import gzip
import io
import json
import sqlite3
import tempfile
import unittest
import zipfile
from datetime import date, timedelta
from pathlib import Path

from server import books, cli, daily, devotionals, harmony, hymnals, library, media
from server.store import connect, import_source
from test_crossrefs import chapter_file

PAGE = '''<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8"><title>Little Flock 1881 Edition</title></head>
<body><div><p><b><span>Little Flock 1881 Edition &#0151;
Section {n}.</span></b><h3></h3></p>
<p> </p>
{hymns}
</div></body></html>'''
HYMN = '''<a name="{number}">{number}</a> &nbsp;&nbsp; {metre}<br/>
<p> </p>
{stanzas}
<p> </p>
<p> </p>
'''


def hymn(number, metre, *stanzas):
    return HYMN.format(number=number, metre=metre, stanzas='\n<p> </p>\n'.join('<br/>\n'.join(s) + '<br/>' for s in stanzas))


LITTLE_FLOCK = {
    1: [hymn('1', 'C.M.', ['Made-up first line of praise,', 'A second made-up line;'], ['Another verse it says,', 'Caf\xe8 rhymes with mine.']),
        hymn('2', '8.7.8.7.8.7.', ['Second made-up hymn begins', 'And ends.'])],
    2: [hymn('51', 'L.M.', ['A hymn in section two'])],
    3: [hymn('101', 'S.M.', ['A hymn in section three'])],
    4: [hymn('151', 'C.M.', ['A hymn in section four'])],
    5: [hymn('201', 'C.M.', ['A hymn in section five'])],
    6: ['''<a name="298">298</a> &nbsp;&nbsp; 8.6.8.6.<br/>
<p> &nbsp;&nbsp;<span style="mso-spacerun:
yes"> </span>Refrain 10.6.6.6.6.7.8.</p>
<p> </p>
Made-up verse of the hymn,<br/>
Its second line.<br/>
<p> </p>
Made-up refrain, joyful,<br/>
Sung after each.<br/>
<p> </p>
<p> </p>
'''],
    7: [hymn('310', '8.7.8.7.', ['THE CHURCH', 'Made-up words, how vast the blessing,', 'Wrapped across\ntwo lines.'],
             ['Rev. 7.', 'Then, made-up myriads, wearing', 'Robes &#0151; a dash.'])],
    8: [hymn('1A', 'L.M.', ['An appendix hymn, made up'])],
    9: [hymn('85A', 'C.M.', ['The last made-up hymn'])],
}
LF_INDEX = '''<html><body><table><tr><td><p class="info">
<a href="../data/Dv1881_1.htm#1">Made-up first line of praise</a><br/>
<a href="../data/Dv1881_7.htm#310">Made-up words, how vast the blessing</a><br/>
<a href="../data/Dv1881_6.htm#299">A line in no hymn here</a><br/>
</p></td></tr></table></body></html>'''

PSALTER = '''<?xml version="1.0" encoding="UTF-8"?>
<ThML><ThML.head><title>Scottish Psalter and Paraphrases</title></ThML.head><ThML.body>
<div1 type="TitlePage" title="Psalms of David in Metre" id="psalter">
<div2 class="hymn" title="Psalm 6, L.M.: Made-up first version" prev="psalter" next="P2" id="P1">
<hymn title="Psalm 6, L.M.: Made-up first version" n="P1" firstline="Made-up first version" id="P1-p0.1">
<scripCom type="Hymn" passage="Psalm 6" osisRef="Bible:Ps.6" />
<argument>A made-up superscription.</argument>
<h4 class="Centered"><i>First Version (L.M.)</i></h4>
<meter standard="8.8.8.8">8,8,8,8</meter>
<verse n="1"><l><small><sup>1</sup></small>Made-up first version,</l><l class="t1">its line.</l></verse>
</hymn></div2>
<div2 class="hymn" title="Psalm 6, C.M.: Made-up second version" id="P2">
<hymn title="Psalm 6, C.M.: Made-up second version" n="P2" firstline="Made-up second version" id="P2-p0.1">
<scripCom type="Hymn" passage="Psalm 6" osisRef="Bible:Ps.6" />
<h4 class="Centered"><i>Second Version (C.M.)</i></h4>
<meter standard="8.6.8.6">8,6,8,6</meter>
<verse n="1"><l>Made-up second version.</l></verse>
</hymn></div2>
<div2 class="hymn" title="Psalm 23: The made-up shepherd" id="P3">
<hymn title="Psalm 23: The made-up shepherd" n="P3" firstline="The made-up shepherd" id="P3-p0.1">
<scripCom type="Hymn" passage="Psalm 23" osisRef="Bible:Ps.23" />
<meter standard="8.6.8.6">8,6,8,6</meter>
<verse n="1"><l><small id="x"><sup>1</sup></small>The made-up shepherd,</l><l>its second line.</l></verse>
<verse n="2"><l><small><sup>2</sup></small>A second stanza.</l></verse>
</hymn></div2>
<div2 class="hymn" title="Psalm 119, Part 1: Made-up part" id="P4">
<hymn title="Psalm 119, Part 1: Made-up part" n="P4" firstline="Made-up part" id="P4-p0.1">
<scripCom type="Hymn" passage="Psalm 119:1-8" osisRef="Bible:Ps.119.1-Ps.119.8" />
<meter standard="8.6.8.6">8,6,8,6</meter>
<verse n="1"><l>Made-up part.</l></verse>
</hymn></div2>
</div1>
<div1 type="TitlePage" title="Doxologies or Conclusions" id="Doxology">
<div2 class="hymn" title="1: 6 6 6 6 D.: Made-up glory" id="D1">
<hymn title="1: 6 6 6 6 D.: Made-up glory" n="D1" firstline="Made-up glory" id="D1-p0.1">
<meter standard="6.6.6.6">6,6,6,6</meter>
<verse n="1"><l>Made-up glory.</l></verse>
</hymn></div2>
</div1>
<div1 type="TitlePage" title="Translations and Paraphrases" id="Paraphr">
<div2 class="hymn" title="2: Revelation 7:13-17: Made-up paraphrase" id="R2">
<hymn title="2: Revelation 7:13-17: Made-up paraphrase" n="R2" firstline="Made-up paraphrase" id="R2-p0.1">
<scripCom type="Hymn" passage="Rev. 7:13-17" osisRef="Bible:Rev.7.13-Rev.7.17" />
<meter standard="8.6.8.6">8,6,8,6</meter>
<verse n="1"><l>Made-up paraphrase.</l></verse>
</hymn></div2>
</div1>
<div1 type="TitlePage" title="Hymns" id="Hymns">
<div2 class="hymn" title="1: Made-up hymn" id="H1">
<hymn n="151" title="1: Made-up hymn" firstline="Made-up hymn" id="H1-p0.1">
<author>A. Made-up</author>
<meter standard="8.6.8.6">8,6,8,6</meter>
<verse n="1"><l>Made-up hymn.</l></verse>
</hymn></div2>
</div1>
</ThML.body></ThML>'''

HARMONY = '''<html><body><pre>
The Project Gutenberg EBook of a made-up harmony
*** START OF THIS PROJECT GUTENBERG EBOOK A HARMONY ***
</pre>
<h3>PREFACE</h3>
<p>A made-up preface.</p>
<h3>CHIEF DIVISIONS OF THE HARMONY</h3>
<table summary="contents">
<tr><td><a href="#part7"><b>PART VII:</b></a></td><td><b>THE MADE-UP GALILEAN MINISTRY</b></td></tr>
<tr><td></td><td>\xa7\xa7 64-71. (Probably <small>A.D.</small> 27)</td></tr>
<tr><td><a href="#part8"><b>PART VIII:</b></a></td><td><b>THE MADE-UP TRAINING</b></td></tr>
<tr><td></td><td>\xa7\xa7 72-95. (Probably <small>A.D.</small> 29)</td></tr>
</table>
<h3>ANALYTICAL OUTLINE OF THE HARMONY</h3>
<table summary="contents">
<tr><td><a href="#part7"><b>PART VII:</b></a></td><td><b>THE MADE-UP GALILEAN MINISTRY</b></td></tr>
<tr><td></td><td>SECTIONS 64-71</td></tr>
<tr><td>(1)</td><td>A made-up group</td></tr>
<tr><td></td><td>Sections 64-69.</td></tr>
<tr><td><a href="#section64"><small>\xa7 64:</small></a></td><td><small>THE FIRST MADE-UP GROUP OF PARABLES</small></td></tr>
<tr><td></td><td>Mark 4:1-34; Matt. 13:1-53.</td></tr>
<tr><td></td><td>Introduction to the Group</td></tr>
<tr><td></td><td>Mark 4:1-2; Matt. 13:1-3.</td></tr>
<tr><td><a href="#section641">x</a></td><td>1: To the Made-up Crowds</td></tr>
<tr><td><a href="#section641a">x</a></td><td>(a) Parable of the Made-up Sower</td></tr>
<tr><td></td><td>Mark 4:3-25; Matt. 13:3-23.</td></tr>
<tr><td><a href="#part8"><b>PART VIII:</b></a></td><td><b>THE MADE-UP TRAINING</b></td></tr>
<tr><td><a href="#section72"><small>\xa7 72:</small></a></td><td><small>FEEDING OF THE MADE-UP FIVE THOUSAND</small></td></tr>
<tr><td></td><td>Mark 6:30-44; Matt. 14:13-21; Luke 9:10-17; John 6:1-13.</td></tr>
<tr><td><a href="#section73"><small>\xa7 73:</small></a></td><td><small>ACROSS TWO CHAPTERS</small></td></tr>
<tr><td></td><td>John 2:23-3:2; Luke 9:18, 20-21.</td></tr>
</table>
<h3>TABLE FOR FINDING ANY PASSAGE IN THE HARMONY</h3>
<br><a name="part7"></a>
<h3>PART VII<br>THE MADE-UP GALILEAN MINISTRY</h3>
<p>Probably <small>A.D.</small> 27<small><small><sup>a</sup></small></small> to 29.</p>
<p><small><small><sup>a</sup></small> A made-up note on the part.</small></p>
<br><a name="section64"></a>
<h4>\xa7 64. THE FIRST MADE-UP GROUP OF PARABLES</h4>
<table summary="section 64"><tr><td>Mark 4:1-2</td><td>Matt. 13:1-3</td></tr>
<tr><td><small>1</small> Made-up RV words<br>in Mark.</td><td><small>1</small> Made-up RV words in Matthew.</td></tr></table>
<br><a name="section641"></a><a name="section641a"></a>
<center><i>1. To the Made-up Crowds</i><br><br>(a) Parable of the Made-up Sower</center>
<table summary="section 64a"><tr><td>Mark 4:3-25</td><td>Matt. 13:3-23</td></tr>
<tr><td><small>3</small> Sower words.</td><td><small>3</small> Other sower words.</td></tr></table>
<p><small><small><sup>a</sup></small> A made-up note on the sower.</small></p>
<br><a name="part8"></a>
<h3>PART VIII<br>THE MADE-UP TRAINING</h3>
<p>A made-up part introduction.</p>
<br><a name="section72"></a>
<h4>\xa7 72. FEEDING OF THE MADE-UP FIVE THOUSAND</h4>
<table summary="section 72">
<tr><td>Mark 6:30-44</td><td>Matt. 14:13-21</td><td>Luke 9:10-17</td><td>John 6:1-13</td></tr>
<tr><td><small>30</small>&nbsp;&nbsp;And the made-up<br>apostles <i>gather</i><small><small><sup>1</sup></small></small>.</td>
<td><small>13</small> Matthew's made-up words.</td><td><small>10</small> Luke's.<small><small><sup>a</sup></small></small></td>
<td><small>1</small> John's.</td></tr></table>
<blockquote><small><small><sup>1</sup></small> Or, <i>made up</i>.</small></blockquote>
<p><small><small><sup>a</sup></small> The made-up Bethsaida of <a href="#section72">Luke 9:10</a>.</small></p>
<br><a name="section73"></a>
<h4>\xa7 73. ACROSS TWO CHAPTERS</h4>
<table summary="section 73"><tr><td>John 2:23-3:2</td><td>Luke 9:18, 20-21</td></tr>
<tr><td><small>23</small> Words.</td><td><small>18</small> Words.</td></tr></table>
<h3>EXPLANATORY NOTES ON POINTS OF SPECIAL DIFFICULTY IN THE HARMONY</h3>
<p><i>1. About Made-up Harmonies</i></p>
<p>Made-up note citing Luke (<a href="#section1">1:1-4</a>).</p>
<p><i>2. The Second Made-up Note</i></p>
<p>More made-up words.</p>
<h3>LIST OF OLD TESTAMENT QUOTATIONS IN THE GOSPELS</h3>
<table summary="mark old testament">
<tr><td>Mark</td><td>Quoted From</td></tr>
<tr><td><a href="#section21">1:2</a></td><td>Mal. 3:1; Isa. 40:3</td></tr>
</table>
<br><br><h4>BY PROFESSOR A. T. ROBERTSON</h4>
<p>A made-up list of his other books.</p>
<pre>*** END OF THIS PROJECT GUTENBERG EBOOK ***
A made-up licence.</pre></body></html>'''

CHECKBOOK = '''<?xml version="1.0" encoding="UTF-8"?><ThML><ThML.body>
<div1 id="ii" title="Index of Bible Verses Used"><p>Not read.</p></div1>
<div1 id="iii" title="The Month of January"><h1>THE MONTH OF JANUARY</h1>
<p class="Date" id="iii-p1">Jan. 1</p>
<h3 id="x">THE MADE-UP FIRST PROMISE</h3>
<p class="VerseQuote" id="y">"Made-up words of a verse." <scripRef osisRef="Bible:Rev.7.9" passage="Rev. 7:9">Rev. 7:9</scripRef></p>
<p id="z">First made-up paragraph.</p>
<p id="w">Second made-up paragraph.</p>
<p class="Date" id="iii-p4">Feb. 29</p>
<h3>THE LEAP DAY</h3>
<p class="VerseQuote">"Other words." <scripRef osisRef="Bible:Ps.23.6" passage="Ps. 23:6">Ps. 23:6</scripRef></p>
<p>Leap-day paragraph.</p>
</div1>
<div1 id="xv" title="Indexes"><p>Not read either.</p></div1>
</ThML.body></ThML>'''

EPUB_DAY = '''<div class="date"><span id="D{y}{m}{d}" class="calibre10">Month</span><span> {d}</span></div>
<div id="R{y}{m}{d}" class="scriptureRef">{ref}</div>
<div id="S{y}{m}{d}" class="scripture"><span class="v">1</span>Made-up KJV words, not kept.</div>
<div id="C{y}{m}{d}" class="commentary"><p class="calibre8">Made-up comment for {y}-{m}-{d}, <i>one</i>.</p><p>Second.</p></div>
'''
SPECIAL = {'3-01-02': 'Isaiah 56:1-57:2; Isaiah 57:15-21', '5-12-31': 'Obadiah 1-11', '2-01-01': 'Psalms 92, Psalms 93',
           '1-01-01': 'Genesis 1:1-19', '1-01-02': 'Job 31:1-12, 29-40'}


def epub(path, year):
    """A Day by Day year as STEM's EPUBs have it: calibre's split files, each day a date, a reference,
    the KJV and a comment."""
    days = []
    for i in range(365):
        when = date(2025, 1, 1) + timedelta(days=i)
        key = f'{year}-{when.month:02}-{when.day:02}'
        days.append(EPUB_DAY.format(y=year, m=f'{when.month:02}', d=f'{when.day:02}', ref=SPECIAL.get(key, 'Mark 6:30-31')))
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr('mimetype', 'application/epub+zip')
        z.writestr('dbdebook_en_1_split_000.html', '<html><body><h3>Contents</h3>' + ''.join(days[:200]) + '</body></html>')
        z.writestr('dbdebook_en_1_split_001.html', '<html><body>' + ''.join(days[200:]) + '</body></html>')


class DailyContentTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        chapters = [('Mark', 6, 56, 41), ('Matthew', 14, 36, 40), ('Luke', 9, 62, 42), ('John', 6, 71, 43), ('John', 2, 25, 43),
                    ('John', 3, 36, 43), ('Revelation', 7, 17, 66), ('Genesis', 1, 31, 1)]
        for book, chapter, verses, order in chapters:
            (source / f'{book} {chapter:02}.md').write_text(chapter_file(book, chapter, verses, 'OT' if order < 40 else 'NT', order))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        f = root / 'open'
        lf = f / 'STEM' / 'little-flock-1881'
        lf.mkdir(parents=True)
        for n, hymns in LITTLE_FLOCK.items():
            page = PAGE.format(n=n, hymns='\n'.join(hymns))
            (lf / f'Dv1881_{n}.htm').write_bytes(page.encode('cp1252' if n == 1 else 'utf-8'))
        (lf / 'index.html').write_text(LF_INDEX)
        (f / 'CCEL' / 'books').mkdir(parents=True)
        (f / 'CCEL' / 'scotpsalter.xml').write_text(PSALTER, encoding='utf-8')
        (f / 'CCEL' / 'books' / 'spurgeon-checkbook.xml.gz').write_bytes(gzip.compress(CHECKBOOK.encode()))
        (f / 'Gutenberg').mkdir()
        (f / 'Gutenberg' / '36264-h.htm').write_bytes(HARMONY.encode('latin-1'))
        (f / 'STEM' / 'koechlin').mkdir()
        for year in range(1, 6):
            epub(f / 'STEM' / 'koechlin' / f'DaybyDayYear{year}.epub', year)
        self.folder = f
        self.log = io.StringIO()
        with contextlib.redirect_stdout(self.log):
            self.parts = library.load(self.home, f)
        self.lib = sqlite3.connect(library.database(self.home))
        self.lib.row_factory = sqlite3.Row

    def tearDown(self):
        self.lib.close()
        self.db.close()
        self.temp.cleanup()

    def wol(self, *args):
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['--data-home', str(self.home), *args], out=out, err=err)
        self.assertEqual(code, 0, err.getvalue())
        return out.getvalue()

    def test_hymn_books_load_by_collection_number_and_metre(self):
        self.assertEqual(self.parts, 6)  # three hymn collections, Day by Day, Faith's Checkbook, the harmony
        counts = dict(self.lib.execute('SELECT collection, COUNT(*) FROM hymns GROUP BY collection').fetchall())
        self.assertEqual(counts, {'little-flock-1881': 10, 'scottish-psalter': 5, 'scottish-paraphrases': 2})
        lf = {r['number']: r for r in self.lib.execute("SELECT * FROM hymns WHERE collection='little-flock-1881' ORDER BY ord")}
        self.assertEqual(list(lf), ['1', '2', '51', '101', '151', '201', '298', '310', '1A', '85A'])
        self.assertEqual(lf['1']['metre'], 'C.M.')
        self.assertEqual(lf['1']['text'], 'Made-up first line of praise,\nA second made-up line;\n\nAnother verse it says,\nCafè rhymes with mine.')
        self.assertEqual(lf['1']['title'], 'Made-up first line of praise')
        # The refrain's own metre goes with the hymn's; headings and printed references stay in the words.
        self.assertEqual(lf['298']['metre'], '8.6.8.6.; refrain 10.6.6.6.6.7.8.')
        self.assertEqual(lf['310']['first_line'], 'Made-up words, how vast the blessing')
        self.assertIn('THE CHURCH\nMade-up words, how vast the blessing,\nWrapped across two lines.', lf['310']['text'])
        self.assertIn('Rev. 7.\nThen, made-up myriads, wearing\nRobes — a dash.', lf['310']['text'])
        refs = self.lib.execute('SELECT book,start,finish FROM hymn_refs WHERE hymn=?', (lf['310']['id'],)).fetchall()
        self.assertEqual([tuple(r) for r in refs], [('Revelation', 7001, 7999)])
        self.assertIn("299 (A line in no hymn here): not in the pages", self.log.getvalue())
        psalter = self.lib.execute("SELECT number,title,metre,first_line,text,credits FROM hymns WHERE collection='scottish-psalter' "
                                   'ORDER BY ord').fetchall()
        self.assertEqual([(r['number'], r['title'], r['metre']) for r in psalter], [
            ('6', 'Psalm 6, first version (L.M.)', '8.8.8.8'), ('6', 'Psalm 6, second version (C.M.)', '8.6.8.6'),
            ('23', 'Psalm 23', '8.6.8.6'), ('119', 'Psalm 119, part 1, verses 1–8', '8.6.8.6'), ('D1', 'Doxology 1', '6.6.6.6.D.')])
        self.assertEqual(psalter[2]['text'], 'The made-up shepherd,\nits second line.\n\nA second stanza.')  # verse numbers gone
        self.assertEqual(psalter[0]['credits'], 'A made-up superscription.')
        para = self.lib.execute("SELECT number,title,credits FROM hymns WHERE collection='scottish-paraphrases' ORDER BY ord").fetchall()
        self.assertEqual([tuple(r) for r in para], [('2', 'Paraphrase 2 (Rev. 7:13-17)', ''), ('H1', 'Hymn 1', 'Words: A. Made-up')])
        sources = {r['id']: r for r in self.lib.execute("SELECT * FROM sources WHERE kind='hymns'")}
        self.assertEqual(set(sources), {'little-flock-1881', 'scottish-psalter', 'scottish-paraphrases'})
        self.assertIn('Wallace', sources['little-flock-1881']['licence'])

    def test_hymns_by_number_by_words_and_by_passage(self):
        self.assertEqual(hymnals.lookup('Little Flock 27a'), ('little-flock-1881', '27A'))
        self.assertEqual(hymnals.lookup('LF 310'), ('little-flock-1881', '310'))
        self.assertEqual(hymnals.lookup('Psalter D1'), ('scottish-psalter', 'D1'))
        self.assertEqual(hymnals.lookup('Paraphrase 2'), ('scottish-paraphrases', '2'))
        self.assertIsNone(hymnals.lookup('grace 2'))
        two = hymnals.listing(self.home, 'Psalter 6')['hymns']
        self.assertEqual([h['title'] for h in two], ['Psalm 6, first version (L.M.)', 'Psalm 6, second version (C.M.)'])
        found = hymnals.listing(self.home, collection='Little Flock', number='1a')['hymns']
        self.assertEqual([h['first_line'] for h in found], ['An appendix hymn, made up'])
        self.assertEqual([h['number'] for h in hymnals.listing(self.home, 'made-up', collection='little-flock-1881')['hymns']][:2],
                         ['1', '2'])
        with self.assertRaises(ValueError):
            hymnals.listing(self.home, collection='Hymns Ancient and Modern')
        # Every collection's hymns on Revelation 7:13, each collection's in its own order.
        here = hymnals.for_passage(self.home, 'Revelation', 7013, 7013)
        self.assertEqual([(h['collection'], h['number']) for h in here], [('little-flock-1881', '310'), ('scottish-paraphrases', '2')])
        full = hymnals.hymn(self.db, self.home, here[0]['id'])
        self.assertEqual(full['passages'][0]['label'], 'Revelation 7')
        self.assertEqual(full['passages'][0]['verses'][0]['text'], 'Synthetic revelation 7:1 words.')
        text = self.wol('hymns', 'Little Flock 310')
        self.assertIn('Hymns for the Little Flock (1881) 310: Made-up words, how vast the blessing (8.7.8.7.)', text)
        self.assertIn('not to be republished', text)
        self.assertIn('Little Flock 310', self.wol('hymns', '--passage', 'Rev 7:13'))
        self.assertIn('Scottish Psalter: The Scottish Metrical Psalter (1650), 5', self.wol('hymns'))

    def test_a_library_from_before_collections_still_reads(self):
        old = Path(self.temp.name) / 'old'
        old.mkdir()
        db = sqlite3.connect(old / 'library.sqlite3')
        db.executescript(library.SCHEMA + '''
            CREATE TABLE hymns(id INTEGER PRIMARY KEY, title TEXT, text TEXT, credits TEXT, copyright TEXT, score BLOB);
            CREATE TABLE hymn_refs(hymn INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO hymns VALUES(1,'A Made-up Hymn','1. Words','','public domain.',NULL);
            INSERT INTO hymn_refs VALUES(1,'John',6001,6005);
            INSERT INTO sources VALUES('open-hymnal','hymns','Made-up Hymnal','Open Hymnal','Free',1,0);''')
        db.commit()
        db.close()
        self.assertEqual([h['collection'] for h in hymnals.for_passage(old, 'John', 6003, 6003)], ['open-hymnal'])
        self.assertEqual(hymnals.listing(old, 'Made-up')['hymns'][0]['title'], 'A Made-up Hymn')
        self.assertEqual(hymnals.hymn(self.db, old, 1)['collection'], 'open-hymnal')
        self.assertIsNone(harmony.connect(old))
        self.assertEqual(harmony.sections_for(old, 'John', 6001, 6001), [])

    def test_harmony_sections_in_order_with_the_gospels_in_nasb95(self):
        parts = self.lib.execute('SELECT part,label,title,period,intro FROM harmony_parts ORDER BY part').fetchall()
        self.assertEqual([(r['part'], r['label'], r['title']) for r in parts],
                         [(7, 'Part VII', 'The Made-up Galilean Ministry'), (8, 'Part VIII', 'The Made-up Training')])
        self.assertEqual(parts[0]['period'], '§§ 64-71. (Probably A.D. 27)')
        self.assertEqual(parts[0]['intro'], 'Probably A.D. 27 to 29.\n\na. A made-up note on the part.')
        sections = [(r['id'], r['parent'], r['label'], r['title']) for r in
                    self.lib.execute('SELECT * FROM harmony_sections ORDER BY ord')]
        self.assertEqual(sections, [('64', None, '64', 'The First Made-up Group of Parables'),
                                    ('64.0', '64', '64.0', 'Introduction to the Group'),
                                    ('64.1', '64', '64.1', '1: To the Made-up Crowds'),
                                    ('64.1a', '64', '64.1a', '(a) Parable of the Made-up Sower'),
                                    ('72', None, '72', 'Feeding of the Made-up Five Thousand'),
                                    ('73', None, '73', 'Across Two Chapters')])
        s = harmony.section(self.db, self.home, '§ 72')
        self.assertEqual([p['reference'] for p in s['passages']], ['Mark 6:30-44', 'Matthew 14:13-21', 'Luke 9:10-17', 'John 6:1-13'])
        self.assertEqual(s['passages'][0]['verses'][0], {'chapter': 6, 'verse': 30, 'text': 'Synthetic mark 6:30 words.'})
        self.assertEqual(len(s['passages'][3]['verses']), 13)
        self.assertEqual(s['notes'], ['a. The made-up Bethsaida of Luke 9:10.'])
        self.assertEqual(s['part']['period'], '§§ 72-95. (Probably A.D. 29)')
        self.assertIn('reconstruction', s['licence'])
        # A passage across chapters, and verses after a comma in the same chapter.
        across = harmony.section(self.db, self.home, '73')['passages']
        self.assertEqual([(p['reference'], len(p['verses'])) for p in across], [('John 2:23-3:2', 5), ('Luke 9:18', 1), ('Luke 9:20-21', 2)])
        self.assertEqual(harmony.section(self.db, self.home, '64')['parts'][2]['label'], '64.1a')
        with self.assertRaises(ValueError):
            harmony.section(self.db, self.home, '999')
        self.assertEqual([x['id'] for x in harmony.sections_for(self.home, 'John', 6005, 6005)], ['72'])
        self.assertEqual([x['id'] for x in harmony.sections_for(self.home, 'Mark', 4003, 4003)], ['64.1a', '64'])
        text = self.wol('harmony', '72')
        self.assertIn('§ 72. Feeding of the Made-up Five Thousand', text)
        self.assertIn('[30] Synthetic mark 6:30 words.', text)
        self.assertIn('§ 72. Feeding of the Made-up Five Thousand', self.wol('harmony', '--passage', 'John 6:5'))
        outline = self.wol('harmony')
        self.assertIn('    § 64.1a. (a) Parable of the Made-up Sower (Mark 4:3-25; Matthew 13:3-23)', outline)

    def test_harmony_book_keeps_the_rv_text_and_robertsons_notes(self):
        nodes = harmony.read_book(self.folder / harmony.FILE)
        titles = [(d, t) for d, t, _ in nodes]
        self.assertEqual(titles[:4], [(0, 'Preface'), (0, 'Chief divisions of the harmony'), (0, 'Part VII. The Made-up Galilean Ministry'),
                                      (1, '§ 64. The First Made-up Group of Parables')])
        self.assertIn((2, '§ 64.1a (a) Parable of the Made-up Sower'), titles)
        self.assertIn((1, '1. About Made-up Harmonies'), titles)
        self.assertNotIn('BY PROFESSOR', ''.join(m for _, _, m in nodes))
        self.assertNotIn('licence', ''.join(m for _, _, m in nodes))
        markup = dict((t, m) for _, t, m in nodes)['§ 72. Feeding of the Made-up Five Thousand']
        blocks, refs = books.blocks_of(markup, harmony.counts(), written=True)
        text = books.plain(blocks)
        self.assertIn('The Gospels’ passages: Mark 6:30-44; Matthew 14:13-21; Luke 9:10-17; John 6:1-13.', text)
        self.assertIn('The Revised Version, Mark 6:30-44.', text)
        self.assertIn('³⁰ And the made-up apostles gather.', text)
        self.assertIn('The Revised Version’s margin: Or, made up.', text)
        self.assertIn('a. The made-up Bethsaida of Luke 9:10.', text)
        self.assertIn(('John', 6001, 6013, 0, 0), refs)
        quotes = dict((t, m) for _, t, m in nodes)['List of Old Testament Quotations in the Gospels']
        self.assertIn('Mark 1:2 — Mal. 3:1; Isa. 40:3', books.plain(books.blocks_of(quotes, harmony.counts())[0]))
        self.assertEqual(books.sources(self.folder, harmony.BOOK), [self.folder / harmony.FILE])

    def test_day_by_day_is_a_five_year_calendar_with_a_comment_each_day(self):
        self.assertEqual(self.lib.execute("SELECT COUNT(*) FROM reading_calendar WHERE plan='koechlin'").fetchone()[0], 1825)
        day = lambda key: json.loads(self.lib.execute("SELECT readings FROM reading_calendar WHERE plan='koechlin' AND day=?",
                                                      (key,)).fetchone()[0])
        self.assertEqual(day('3-01-02'), ['Isaiah 56', 'Isaiah 57:1-2', 'Isaiah 57:15-21'])
        self.assertEqual(day('5-12-31'), ['Obadiah 1:1-11'])
        self.assertEqual(day('2-01-01'), ['Psalms 92', 'Psalms 93'])
        self.assertEqual(day('1-01-02'), ['Job 31:1-12', 'Job 31:29-40'])
        comment = self.lib.execute("SELECT * FROM devotional WHERE source='koechlin' AND day='1-01-01'").fetchone()
        self.assertEqual((comment['title'], comment['book'], comment['start'], comment['finish']), ('Genesis 1:1-19', 'Genesis', 1001, 1019))
        self.assertEqual(comment['text'], 'Made-up comment for 1-01-01, one.\n\nSecond.')
        self.assertEqual(self.lib.execute("SELECT kind FROM sources WHERE id='koechlin'").fetchone()[0], 'calendar')
        self.assertEqual([devotionals.koechlin_day(i) for i in (0, 58, 364, 365, 1824)],
                         ['1-01-01', '1-02-28', '1-12-31', '2-01-01', '5-12-31'])
        self.assertEqual(devotionals.koechlin_index('2-03-01'), 424)
        self.assertIsNone(devotionals.koechlin_index('1-02-29'))
        # Without a plan, Year 1's reading for the date; with one, the plan's day.
        r = devotionals.koechlin_reading(self.db, self.home, today=date(2026, 1, 1))
        self.assertEqual((r['key'], r['plan'], r['passages'][0]['verses'][0]['text']), ('1-01-01', None, 'Synthetic genesis 1:1 words.'))
        with self.db:
            self.db.execute("INSERT INTO reading_plans VALUES('p','koechlin','Day by Day (Koechlin)','[]','2026-10-01','2031-09-29',"
                            "'2026-10-01T00:00:00Z',NULL,NULL)")
        r = devotionals.koechlin_reading(self.db, self.home, today=date(2026, 10, 7))
        self.assertEqual((r['key'], r['plan']['day'], r['printed']), ('1-01-07', 7, 'Mark 6:30-31'))
        self.assertEqual([v['verse'] for v in r['passages'][0]['verses']], [30, 31])
        text = self.wol('koechlin', '--key', '2-01-01')
        self.assertIn('Day by Day, Year 2, 1 January: Psalms 92, Psalms 93', text)
        self.assertIn('not public domain', text)
        self.assertIn('day 7 of “Day by Day (Koechlin)”', self.wol('koechlin', '--date', '2026-10-07'))

    def test_a_day_by_day_plan_is_a_calendar_plan_on_the_command_line(self):
        self.assertIn('koechlin', daily.CALENDARS)
        tracks = [['Mark 6:30-31'], ['Mark 6:32-44', 'John 6:1-13']]
        plan = {'id': 'p', 'kind': 'koechlin', 'name': 'Day by Day', 'tracks': json.dumps(tracks), 'start_on': '2026-10-01',
                'end_on': '2031-09-29', 'created_at': '', 'finished_at': None, 'removed_at': None}
        status = daily.calendar_status(plan, date(2026, 10, 2), {('Mark', 6): {'2026-10-01'}})
        self.assertEqual([r['reading'] for r in status['tracks'][0]['portion']], ['Mark 6:32-44', 'John 6:1-13'])
        # Mark 6 read on the first day counts for that day's part; the next part is read on its own day.
        self.assertEqual((status['done'], status['total']), (1, 3))
        status = daily.calendar_status(plan, date(2026, 10, 2), {('Mark', 6): {'2026-10-01', '2026-10-02'}})
        self.assertEqual(status['done'], 2)

    def test_mcp_tools_read_hymns_the_harmony_and_day_by_day(self):
        from server import mcp
        hymn = mcp.call_tool(self.home, 'hymns', {'query': 'Little Flock 310'})
        self.assertFalse(hymn['isError'], hymn)
        self.assertEqual(hymn['structuredContent']['full'][0]['number'], '310')
        section = mcp.call_tool(self.home, 'gospel_harmony', {'reference': 'Mark 6:35'})
        self.assertEqual([s['id'] for s in section['structuredContent']['sections']], ['72'])
        day = mcp.call_tool(self.home, 'day_by_day', {'day': 366})
        self.assertEqual(day['structuredContent']['key'], '2-01-01')
        self.assertTrue(mcp.call_tool(self.home, 'day_by_day', {'key': '1-02-29'})['isError'])

    def test_faiths_checkbook_is_a_reading_for_each_day(self):
        rows = {r['day']: r for r in self.lib.execute("SELECT * FROM devotional WHERE source='faiths-checkbook'")}
        self.assertEqual(set(rows), {'01-01', '02-29'})
        self.assertEqual((rows['01-01']['title'], rows['01-01']['quote'], rows['01-01']['book'], rows['01-01']['start']),
                         ('The Made-up First Promise', '"Made-up words of a verse."', 'Revelation', 7009))
        self.assertEqual(rows['01-01']['text'], 'First made-up paragraph.\n\nSecond made-up paragraph.')
        source = self.lib.execute("SELECT kind,ord FROM sources WHERE id='faiths-checkbook'").fetchone()
        self.assertEqual(tuple(source), ('devotional', 2))
        r = library.devotional(self.db, self.home, {'day': '01-01'})
        self.assertEqual(r['readings'], [])  # Spurgeon's Morning and Evening isn't in this library
        self.assertEqual(r['checkbook']['passage']['verses'][0]['text'], 'Synthetic revelation 7:9 words.')
        self.assertIn('The Made-up First Promise', self.wol('devotional', '01-01'))


if __name__ == '__main__':
    unittest.main()
