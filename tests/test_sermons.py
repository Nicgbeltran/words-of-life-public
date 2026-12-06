import gzip
import io
import json
import sqlite3
import tempfile
import threading
import unittest
import urllib.request
from contextlib import redirect_stdout
from http.server import HTTPServer
from pathlib import Path

from server import cli, sermons
from server.app import Handler
from server.store import connect, import_source
from test_crossrefs import chapter_file

# A made-up volume in CCEL's ThML shapes: two sermons (an early heading and a late one), each
# with its text, a page break inside a paragraph, a hymn, an exposition, and the closing lines.
# None of it is Spurgeon's text or Scripture.
VOLUME = '''<?xml version="1.0" encoding="UTF-8"?>
<ThML><ThML.head><DC><DC.Title>Made-up volume</DC.Title></DC></ThML.head><ThML.body>
<div1 title="Sermon 101. The First Made-Up Sermon" id="i">
<scripCom type="Sermon" passage="Psalm 23:1" id="i-p0.1" parsed="|Ps|23|1|0|0" osisRef="Bible:Ps.23.1" />
<h1 id="i-p0.2">The First Made-Up Sermon</h1>
<p class="Body" id="i-p1">A Sermon</p>
<p class="Body" id="i-p2">(No. 101)</p>
<p class="Body" id="i-p3">Delivered on Sabbath Morning, March 3rd, 1861, by the</p>
<p class="Body" id="i-p4">REV. C.H. SPURGEON</p>
<p class="Body" id="i-p5">At Exeter Hall, Strand.</p>
<p class="Body" id="i-p6">“Made-up text words.”—<scripRef passage="Psalm 23:1" osisRef="Bible:Ps.23.1">Psalm 23:1</scripRef></p>
<p class="Body" id="i-p7">The opening paragraph says <i>plainly</i> what the
  sermon is about, and quotes <scripRef passage="Romans 8:28" osisRef="Bible:Rom.8.28">Romans 8:28</scripRef> once, and the page breaks after the</p>
<p class="Body" id="i-p8">word before this one.</p>
<p class="Centered" id="i-p9">“A made-up hymn line,<br /> And its second line.”</p>
<p class="Body" id="i-p10">EXPOSITION BY C. H. SPURGEON: PSALM23.</p>
<p class="Body" id="i-p11">A word on the whole psalm before the verses.</p>
<p class="Body" id="i-p12">Verse 1. Made-up verse one. A note on verse one.</p>
<p class="Body" id="i-p13">2, 3. Made-up verses two and three. A note on them.</p>
<p class="Body" id="i-p14">More about verses two and three.</p>
<p class="Body" id="i-p15">4. Made-up verse four. A note on four.</p>
<p class="Body" id="i-p16">HYMNS FROM “OUR OWN HYMN BOOK”—23, 100.</p>
</div1>
<div1 title="Sermon 2603A. A Later Made-Up Sermon" id="ii">
<scripCom type="Sermon" passage="John 17:3" id="ii-p0.1" parsed="|John|17|3|0|0" osisRef="Bible:John.17.3" />
<h2 id="ii-p0.2">A Later Made-Up Sermon</h2>
<p id="ii-p1">(No. 2603A)</p>
<p id="ii-p2">A SERMON INTENDED FOR READING ON LORD'S-DAY, JANUARY 1, 1899.</p>
<p id="ii-p3">DELIVERED BY C. H. SPURGEON, AT THE METROPOLITAN TABERNACLE, NEWINGTON, ON THURSDAY EVENING, SEPTEMBER 27, 1883.</p>
<p id="ii-p4">"Made-up words of the text." <scripRef passage="John 17:3" osisRef="Bible:John.17.3">John 17:3</scripRef>.</p>
<p id="ii-p5">A later paragraph about a precious made-up promise, long enough to be the body.</p>
<p id="ii-p6">EXPOSITION BY C. H. SPURGEON: JOHN 17; 18:1-9.</p>
<p id="ii-p7">Verse 1. Made-up words. A note on seventeen one.</p>
<p id="ii-p8">26. Made-up words. A note on seventeen twenty-six.</p>
<p id="ii-p9">1-3. Made-up words. A note on eighteen one to three.</p>
<p id="ii-p10">PRAY THE HOLY SPIRIT WILL USE THIS MADE-UP SERMON.</p>
</div1>
<div1 title="Indexes" id="iii"><p>Index of Scripture References</p></div1>
</ThML.body></ThML>'''


def write_volume(folder, number=1, text=VOLUME):
    path = Path(folder) / 'CCEL' / 'spurgeon' / f'sermons{number:02}.xml.gz'
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(gzip.compress(text.encode()))
    return path


def divs(text=VOLUME):
    import re
    return [m for m in re.finditer(r'<div1\b([^>]*)>(.*?)</div1>', text, re.S)]


class ParsingTests(unittest.TestCase):
    def test_an_early_sermon_heading_text_and_body(self):
        m = divs()[0]
        s = sermons.parse_sermon(1, m[1], m[2])
        self.assertEqual((s['number'], s['suffix'], s['title']), (101, '', 'The First Made-Up Sermon'))
        self.assertEqual((s['preached'], s['published'], s['place']), ('1861-03-03', None, 'Exeter Hall, Strand'))
        self.assertEqual(s['texts'], [('Psalms', 23001, 23001)])
        self.assertEqual(s['quote'], '“Made-up text words.”—Psalm 23:1')
        first = s['blocks'][0]
        # The page break inside the paragraph is joined; italics and the reference keep their kind.
        self.assertEqual(sermons.plain(first['s']), 'The opening paragraph says plainly what the sermon is about, and quotes '
                         'Romans 8:28 once, and the page breaks after the word before this one.')
        self.assertIn({'i': 'plainly'}, first['s'])
        self.assertIn({'r': 'Romans 8:28', 'b': 'Romans', 's': 8028, 'f': 8028}, first['s'])
        self.assertEqual(s['blocks'][1], {'t': 'q', 's': ['“A made-up hymn line,\nAnd its second line.”']})
        self.assertEqual(s['refs'], [('Romans', 8028, 8028, 0)])
        self.assertEqual(s['blocks'][-1]['t'], 'n')  # the hymns sung, printed small

    def test_an_exposition_verse_by_verse(self):
        m = divs()[0]
        e = sermons.parse_sermon(1, m[1], m[2])['expositions'][0]
        self.assertEqual(e['label'], 'Psalm 23')
        notes = [(n[0], n[1], n[2], n[3], n[5]) for n in e['notes']]
        self.assertEqual(notes, [
            ('Psalms', 23, 1, 999, 'A word on the whole psalm before the verses.'),
            ('Psalms', 23, 1, 1, 'Made-up verse one. A note on verse one.'),
            ('Psalms', 23, 2, 3, 'Made-up verses two and three. A note on them.\n\nMore about verses two and three.'),
            ('Psalms', 23, 4, 4, 'Made-up verse four. A note on four.')])

    def test_a_late_heading_and_an_exposition_of_two_chapters(self):
        m = divs()[1]
        s = sermons.parse_sermon(45, m[1], m[2])
        self.assertEqual((s['number'], s['suffix']), (2603, 'A'))
        # Preached in 1883 and printed in 1899: the date after "Delivered" is when it was preached.
        self.assertEqual((s['preached'], s['published']), ('1883-09-27', '1899-01-01'))
        self.assertEqual(s['place'], 'the Metropolitan Tabernacle, Newington')
        notes = [(n[1], n[2], n[3]) for n in s['expositions'][0]['notes']]
        # Back to verse 1 after verse 26: the heading's next passage (John 18:1–9) has begun.
        self.assertEqual(notes, [(17, 1, 1), (17, 26, 26), (18, 1, 3)])
        self.assertEqual(s['expositions'][0]['label'], 'John 17; John 18:1–9')

    def test_dates_and_places_as_the_headings_print_them(self):
        self.assertEqual(sermons.dates_in('Published on Thursday, January 6th, 1916. Delivered by C. H. SPURGEON, '
                                          'At the Metropolitan Tabernacle, Newington On Thursday Evening, 21st September , 1871.'),
                         ('1871-09-21', '1916-01-06'))
        self.assertEqual(sermons.dates_in('DELIVERED ON SUNDAY MORNING, JANUARY 7, 1866, BY C. H. SPURGEON'), ('1866-01-07', None))
        self.assertEqual(sermons.dates_in('FOR THE NEW YEAR - 1879.'), (None, None))
        self.assertEqual(sermons.place_in('Delivered by C. H. SPURGEON, At the Metropolitan Tabernacle, Newington On Thursday Evening'),
                         'the Metropolitan Tabernacle, Newington')
        self.assertEqual(sermons.place_in('BY THE REV. C. H. SPURGEON, AT EXETER HALL, STRAND.'), 'Exeter Hall, Strand')

    def test_damaged_exposition_headings(self):
        counts = {'Luke': [80, 52, 38, 44, 39, 49, 50, 56, 62], 'Isaiah': [31, 22, 26, 6] + [30] * 62,
                  'John': [51, 25, 36, 54], 'Romans': [32, 29, 31, 25, 21], 'Titus': [16, 15, 15], 'Jude': [25]}
        h = lambda text: sermons.heading_passages(text, [], counts)
        self.assertEqual(h('LUKE937-62'), [('Luke', 9, 37, 62)])  # the colon lost: only 9:37 fits Luke
        self.assertEqual(h('ISAIAH 411-20'), [('Isaiah', 41, 1, 20)])  # 4:11 can't be: Isaiah 4 has six verses
        self.assertEqual(h('JOHN4:l-34'), [('John', 4, 1, 34)])
        self.assertEqual(h('ROMAANS5'), [('Romans', 5, 1, 999)])
        self.assertEqual(h('TJTUS3'), [('Titus', 3, 1, 999)])
        self.assertEqual(h('THE GENERAL EPISTLE OF JUDE'), [('Jude', 1, 1, 999)])
        self.assertEqual(h('IJOHN5'), [('1 John', 5, 1, 999)])
        self.assertEqual(h('ISAIAH 53'), [('Isaiah', 53, 1, 999)])  # an I that begins a name is a letter
        self.assertEqual(h('EZEKIEL 16:1-3, 6-16; 60-63'), [('Ezekiel', 16, 1, 3), ('Ezekiel', 16, 6, 16), ('Ezekiel', 16, 60, 63)])
        self.assertEqual(h('PSALM 142; 143'), [('Psalms', 142, 1, 999), ('Psalms', 143, 1, 999)])
        self.assertEqual(sermons.passage_named('Let us read, this evening, the 94th Psalm.', counts), 'Psalm 94')

    def test_passages_for_meaning(self):
        blocks = [{'t': 'p', 's': ['word ' * 200]}, {'t': 'p', 's': ['more ' * 200]}, {'t': 'h', 's': ['Heading']},
                  {'t': 'n', 's': ['Edition line']}, {'t': 'p', 's': ['last']}]
        cut = sermons.passages_of('Title', blocks)
        self.assertEqual([(a, b) for a, b, _, _ in cut], [(0, 0), (1, 1), (2, 4)])
        self.assertTrue(cut[2][3].startswith('Title\nHeading'))
        self.assertNotIn('Edition line', cut[2][3])


class DatabaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Ps 23', 'Psalms', 23, 6, 'OT', 19),
                                                               ('Jn 17', 'John', 17, 26, 'NT', 43),
                                                               ('Rom 8', 'Romans', 8, 39, 'NT', 45)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        self.folder = root / 'open'
        write_volume(self.folder)
        with redirect_stdout(io.StringIO()):
            self.assertTrue(sermons.refresh(self.home, self.folder, print))

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_built_once_and_again_when_the_downloads_change(self):
        self.assertFalse(sermons.stale(self.home, self.folder))
        self.assertFalse(sermons.refresh(self.home, self.folder, print))
        write_volume(self.folder, 2, VOLUME.replace('Sermon 101.', 'Sermon 102.').replace('(No. 101)', '(No. 102)')
                     .replace('Sermon 2603A.', 'Sermon 2604.').replace('(No. 2603A)', '(No. 2604)'))
        self.assertTrue(sermons.stale(self.home, self.folder))
        self.assertEqual(sermons.status(self.home)['counts']['sermons'], 2)

    def test_a_rebuild_never_moves_a_sermon_id(self):
        """Notes, ink, Finished and Up next on Spurgeon's sermons are kept by their ids (lane
        sermon-items): a later volume added keeps every id; a volume gone from under the others would
        shift them, and the old file is kept."""
        before = sermons.status(self.home)['counts']['sermons']
        write_volume(self.folder, 2, VOLUME.replace('Sermon 101.', 'Sermon 102.').replace('(No. 101)', '(No. 102)')
                     .replace('Sermon 2603A.', 'Sermon 2604.').replace('(No. 2603A)', '(No. 2604)'))
        with redirect_stdout(io.StringIO()):
            self.assertTrue(sermons.refresh(self.home, self.folder, print))
        self.assertGreater(sermons.status(self.home)['counts']['sermons'], before)
        (self.folder / 'CCEL' / 'spurgeon' / 'sermons01.xml.gz').unlink()
        with redirect_stdout(io.StringIO()), self.assertRaises(sermons.IdsMoved):
            sermons.build(self.home, self.folder, print)
        self.assertGreater(sermons.status(self.home)['counts']['sermons'], before, 'the old file kept')
        self.assertFalse((sermons.database(self.home).with_name('sermons.sqlite3.tmp')).exists())

    def test_sermons_on_a_passage(self):
        r = sermons.for_passage(self.db, self.home, {'book': 'Psalms', 'chapter': 23, 'start': 1, 'end': 1})
        self.assertEqual([(c['label'], c['title'], c['on'], c['year']) for c in r['texts']],
                         [('No. 101', 'The First Made-Up Sermon', 'Psalm 23:1', '1861')])
        self.assertEqual([(e['label'], e['on']) for e in r['expositions']], [('No. 101', 'Psalm 23')])
        romans = sermons.for_passage(self.db, self.home, {'book': 'Romans', 'chapter': 8, 'start': 28, 'end': 28})
        self.assertEqual((romans['texts'], romans['quoting_total']), ([], 1))
        self.assertEqual(romans['quoting'][0]['at'], 0)  # opens at the paragraph citing it
        counts = sermons.add_counts({'installed': True, 'commentary': 2}, self.home, {'book': 'Psalms', 'chapter': 23, 'start': 1, 'end': 1})
        self.assertEqual((counts['sermons'], counts['commentary']), (1, 3))

    def test_one_sermon_to_read(self):
        s = sermons.sermon(self.db, self.home, {'number': '2603a'})
        self.assertEqual((s['label'], s['title'], s['preached']), ('No. 2603A', 'A Later Made-Up Sermon', '1883-09-27'))
        self.assertEqual(s['passages'][0]['label'], 'John 17:3')
        self.assertEqual(s['passages'][0]['verses'][0]['text'], 'Synthetic john 17:3 words.')  # your NASB95
        self.assertEqual([e['label'] for e in s['expositions']], ['John 17; John 18:1–9'])
        self.assertEqual(s['neighbours']['previous']['label'], 'No. 101')
        self.assertIsNone(s['neighbours']['next'])
        with self.assertRaises(ValueError):
            sermons.sermon(self.db, self.home, {'number': '9999'})

    def test_search_by_words_phrase_and_number(self):
        found = sermons.search(self.home, {'q': '"precious made-up promise"'})
        self.assertEqual([r['label'] for r in found['results']], ['No. 2603A'])
        self.assertIn('precious made-up promise', found['results'][0]['snippet'])
        self.assertEqual(sermons.search(self.home, {'q': 'No. 101'})['results'][0]['title'], 'The First Made-Up Sermon')
        self.assertEqual(sermons.search(self.home, {'q': ''})['total'], 2)
        self.assertEqual(sermons.search(self.home, {'q': 'nothingatall'})['total'], 0)

    def test_expositions_as_a_commentary_and_the_column(self):
        q = {'book': 'Psalms', 'chapter': '23', 'start': '2', 'end': '2'}
        merged = sermons.add_to_commentary({'installed': True, 'commentaries': []}, self.home, q)
        c = merged['commentaries'][0]
        self.assertEqual(c['id'], 'spurgeon-expositions')
        self.assertEqual([(e['verse'], e['last']) for e in c['entries']], [(2, 3), (1, 999)])
        self.assertEqual(c['entries'][0]['sermon']['label'], 'No. 101')
        # Asking for another commentary leaves the answer as it was.
        self.assertEqual(sermons.add_to_commentary({'installed': True, 'commentaries': []}, self.home, {**q, 'source': 'tyndale'}),
                         {'installed': True, 'commentaries': []})
        column = sermons.add_to_column({'sources': []}, self.home, 'John', 17, 'spurgeon-sermons')
        self.assertEqual([s['id'] for s in column['sources']], ['spurgeon-expositions', 'spurgeon-sermons'])
        self.assertEqual([(e['verse'], e['sermon']['title']) for e in column['commentary']['entries']],
                         [(3, 'A Later Made-Up Sermon')])

    def test_command_line_and_http(self):
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'sermons', 'Ps 23:1'], out=out), 0)
        self.assertIn('No. 101 The First Made-Up Sermon — on Psalm 23:1', out.getvalue())
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'sermons', '--number', '101', '--json'], out=out), 0)
        sermon = json.loads(out.getvalue())
        self.assertTrue(sermon['text'].startswith('The opening paragraph says *plainly*'))
        self.assertIn('## EXPOSITION BY C. H. SPURGEON: PSALM23.', sermon['text'])
        server = HTTPServer(('127.0.0.1', 0), Handler)
        server.data_home = self.home
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            base = f'http://127.0.0.1:{server.server_port}/api/'

            def get(path):
                with urllib.request.urlopen(base + path) as response:
                    return json.load(response)
            self.assertEqual(get('sermons?book=John&chapter=17&start=3&end=3')['texts'][0]['label'], 'No. 2603A')
            self.assertEqual(get('sermon?id=1')['title'], 'The First Made-Up Sermon')
            self.assertEqual(get('sermon-search?q=exposition')['total'], 2)
            self.assertTrue(get('sermons-status')['installed'])
            with self.assertRaises(urllib.error.HTTPError) as caught:
                urllib.request.urlopen(base + 'sermon?id=99')
            self.assertEqual(caught.exception.code, 400)
            caught.exception.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join()

    def test_nothing_loaded(self):
        empty = Path(self.temp.name) / 'empty'
        self.assertEqual(sermons.for_passage(None, empty, {'book': 'Psalms', 'chapter': 23, 'start': 1, 'end': 1})['installed'], False)
        self.assertEqual(sermons.add_counts({'installed': True}, empty, {'book': 'Psalms', 'chapter': 23, 'start': 1}),
                         {'installed': True})
        self.assertFalse(sermons.stale(empty, empty))
        with self.assertRaises(ValueError):
            sermons.build(empty, empty)


if __name__ == '__main__':
    unittest.main()
