import io
import json
import sqlite3
import tempfile
import threading
import unittest
from unittest import mock
import urllib.request
import zipfile
from contextlib import redirect_stdout
from http.server import HTTPServer
from pathlib import Path
from server import library
from server.app import Handler
from server.store import connect, import_source, save_note
from test_crossrefs import chapter_file

# Every fixture below is made up, in the real formats of each source; none of it is Scripture or
# any resource's text.


def translation(short_id, verses):
    """A HelloAO complete.json with Romans 8 and Matthew 3."""
    def chapter(number, items, footnotes=()):
        return {'chapter': {'number': number, 'content': items, 'footnotes': list(footnotes)}}
    return {'translation': {'id': short_id}, 'books': [
        {'id': 'ROM', 'chapters': [chapter(8, [
            {'type': 'heading', 'content': ['Made-up heading']},
            {'type': 'verse', 'number': 1, 'content': [verses[0], {'noteId': 1}]},
            {'type': 'verse', 'number': 2, 'content': [{'text': verses[1], 'poem': 1}, {'lineBreak': True}, 'tail']},
        ], [{'noteId': 1, 'text': 'A made-up footnote', 'reference': {'chapter': 8, 'verse': 1}}])]},
        {'id': 'MAT', 'chapters': [chapter(3, [{'type': 'verse', 'number': 3, 'content': ['Alpha three']}])]},
    ]}


def commentary(entries, intro=None):
    return {'commentary': {}, 'books': [{'id': 'ROM', 'introduction': intro, 'chapters': [
        {'number': 8, 'content': [{'type': 'verse', 'number': v, 'content': [t]} for v, t in entries]}]}]}


NAVE = '''<ThML><ThML.body>
<term id="a1">ADOPTION</term>
<def id="a2"><p class="index2" id="p1">–SPIRITUAL <scripRef osisRef="Bible:Rom.8.15">Ro 8:15</scripRef>,<scripRef osisRef="Bible:Rom.8.16-Rom.8.17">16</scripRef></p>
<p class="index3" id="p2">.Of Esther <scripRef osisRef="Bible:Matt.3.3">Mt 3:3</scripRef></p></def>
<term id="a3">ABBA</term><def id="a4"><p class="index2" id="p3">–Father <scripRef osisRef="Bible:Rom.8.15">Ro 8:15</scripRef></p></def>
<term id="a5">EMPTY</term><def id="a6"><p class="index2">See Nothing</p></def>
</ThML.body></ThML>'''
TORREY = '''<ThML><term>Adoption</term><def><p class="index2">Saints receive the Spirit of — <scripRef osisRef="Bible:Rom.8">Ro 8</scripRef></p></def></ThML>'''
MORNEVE = '''<ThML>
<div2 title="Morning, October 4" id="d1004am"><h2 id="x">Morning, October 4</h2>
<p class="passage" id="y"><i>“Made-up words.”</i></p><scripCom osisRef="Bible:Rom.8.15" />
<p class="normal" id="z">First made-up paragraph.</p><p class="normal">Second
made-up paragraph.</p></div2>
<div2 title="Evening, October 4" id="d1004pm"><h2>Evening, October 4</h2><p class="passage"><i>“Other.”</i></p>
<h3><scripRef osisRef="Bible:Matt.3.3">Matthew 3:3</scripRef></h3><p class="normal">Evening paragraph.</p></div2>
</ThML>'''
PARALLELS = '''﻿<?xml version="1.0" encoding="utf-8"?>
<Passages>
  <Passage><Verse GRK="0">MAT 3:3</Verse><Verse HEB="0">PSA 18:2-3</Verse></Passage>
  <Passage><Verse GRK="0">MAT 3:3</Verse></Passage>
</Passages>'''
TAHOT = 'Psa.18.1(18.2)#01=L\tx\tx\tx\t{H1}\tx\t\t\tH1\n' 'Psa.18.2(18.3)#01=L\tx\tx\tx\t{H1}\tx\t\t\tH1\n'
GREEK = [{'Lemma': 'λέξις', 'StrongCodes': ['G5206'], 'BaseForms': [{'LEXMeanings': [{
    'LEXEntryCode': '35.53',
    'LEXDomains': [{'DomainCode': '035', 'Domain': 'Help'}, {'DomainCode': '035', 'Domain': 'Help'}],
    'LEXSubDomains': [{'DomainCode': '035007', 'Domain': 'Made-up subdomain'}],
    'LEXSenses': [{'LanguageCode': 'en', 'DefinitionShort': 'a made-up sense, as in {S:04500801500004}',
                   'Glosses': ['made-up gloss'], 'Comments': 'compare {L:ἀγάπη<SDBG:ἀγάπη:000000>} ({D:25.43}){N:001}'}],
    'LEXReferences': ['04500801500004', '04500801500009', '04000300300002']}]}]}]
HEBREW = [{'Lemma': 'דבר', 'StrongCodes': ['H1'], 'BaseForms': [{'LEXMeanings': [{
    'LEXEntryCode': '', 'LEXDomains': [{'DomainCode': '001', 'Domain': 'Objects'}],
    'LEXSenses': [{'LanguageCode': 'en', 'DefinitionShort': 'made up', 'Glosses': ['thing'], 'AIGenerated': True}],
    'LEXReferences': ['01901800200001']}]}]}]
DOMAINS = [{'SemanticDomainLocalizations': [{'LanguageCode': 'en', 'Label': 'Help', 'Description': 'Made-up'}], 'Code': '035'},
           {'SemanticDomainLocalizations': [{'LanguageCode': 'en', 'Label': 'Made-up subdomain'}], 'Code': '035007'}]


def creeds_zip(path):
    catechism = {'Metadata': {'Title': 'Made-up Catechism', 'Year': '1600', 'CreedFormat': 'Catechism', 'Authors': ['Nobody']},
                 'Data': [{'Number': 1, 'Question': 'Made-up question?', 'Answer': 'Made-up answer.',
                           'Proofs': [{'Id': 1, 'References': ['Rom.8.15-Rom.8.16']}]},
                          {'Number': 2, 'Question': 'Another?', 'Answer': 'As Matt. 3:3 says, inline.'}]}
    left_out = {'Metadata': {'Title': 'Copyrighted', 'CreedFormat': 'Creed'}, 'Data': {'Content': 'Rom. 8:15'}}
    confession = {'Metadata': {'Title': 'Made-up Confession', 'Year': '1650', 'CreedFormat': 'Confession'},
                  'Data': [{'Chapter': '1', 'Title': 'Of Things', 'Sections': [{'Section': '1', 'Content': 'Made up.',
                                                                                'Proofs': [{'Id': 1, 'References': ['Rom.8.15']}]}]}]}
    with zipfile.ZipFile(path, 'w') as z:
        z.writestr('Creeds.json-master/creeds/made_up_catechism.json', json.dumps(catechism))
        z.writestr('Creeds.json-master/creeds/westminster_confession_of_faith.json', json.dumps(confession))
        z.writestr('Creeds.json-master/creeds/christian_shema.json', json.dumps(left_out))


def fathers_db(path):
    db = sqlite3.connect(path)
    db.executescript('''CREATE TABLE father_meta(name, default_year, wiki_url, father_category, condemned_by_council);
        CREATE TABLE commentary(id, father_name, file_name, append_to_author_name, ts, book, location_start, location_end,
          txt, source_url, source_title);''')
    db.executemany('INSERT INTO father_meta VALUES(?,?,?,?,?)', [('Early Writer', '200', '', 'Early Fathers (Pre-Nicaea)', 0),
                                                                 ('Modern Writer', '1963', '', 'Reformation & Modern', 0)])
    rows = [('1', 'Early Writer', 'f', '', 200, 'romans', 8000015, 8000015, 'Made-up public-domain excerpt.',
             'https://www.newadvent.org/fathers/x.htm', 'On Things'),
            ('2', 'Early Writer', 'f', ' (as quoted)', 210, 'romans', 8000001, 8000039, 'Made-up excerpt on the chapter.',
             'https://historicalchristian.faith/by_father.php?x', 'Catena'),
            ('3', 'Early Writer', 'f', '', 200, 'romans', 8000015, 8000015, 'An unlinked anthology excerpt.', '', 'SERMON 1'),
            ('4', 'Modern Writer', 'f', '', 1963, 'romans', 8000015, 8000015, 'A modern excerpt.', 'https://ccel.org/x', 'Book'),
            ('5', 'Early Writer', 'f', '', 200, 'tobit', 1000001, 1000001, 'Apocrypha.', 'https://ccel.org/x', 'Book')]
    db.executemany('INSERT INTO commentary VALUES(?,?,?,?,?,?,?,?,?,?,?)', rows)
    db.commit()
    db.close()


class LibraryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Rom 8', 'Romans', 8, 39, 'NT', 45), ('Mt 3', 'Matthew', 3, 17, 'NT', 40),
                                                               ('Ps 18', 'Psalms', 18, 50, 'OT', 19)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        f = root / 'open'
        (f / 'HelloAO' / 'translations').mkdir(parents=True)
        (f / 'HelloAO' / 'commentaries').mkdir(parents=True)
        for d in ['CCEL', 'ChurchFathers', 'Creeds', 'UBS', 'STEPBible']:
            (f / d).mkdir()
        (f / 'HelloAO/translations/BSB.json').write_text(json.dumps(translation('BSB', ['Beta one', 'Beta two'])))
        (f / 'HelloAO/translations/eng_kjv.json').write_text(json.dumps(translation('eng_kjv', ['Kappa one', 'Kappa two'])))
        (f / 'HelloAO/commentaries/tyndale.json').write_text(json.dumps(commentary([(1, 'Note on one.'), (15, 'Note on fifteen.')],
                                                                                    'Made-up introduction.')))
        (f / 'HelloAO/commentaries/matthew-henry.json').write_text(json.dumps(commentary([(1, 'Section one.'), (12, 'Section[[12] twelve.')])))
        (f / 'CCEL/nave.xml').write_text(NAVE)
        (f / 'CCEL/torrey.xml').write_text(TORREY)
        (f / 'CCEL/morneve.xml').write_text(MORNEVE)
        fathers_db(f / 'ChurchFathers/commentaries.sqlite')
        creeds_zip(f / 'Creeds/creeds.zip')
        (f / 'UBS/ParallelPassages.xml').write_text(PARALLELS, encoding='utf-8')
        (f / 'UBS/UBSGreekNTDic-v1.1-en.JSON').write_text(json.dumps(GREEK))
        (f / 'UBS/UBSGreekNTDicLexicalDomains-v1.1-en.JSON').write_text(json.dumps(DOMAINS))
        (f / 'UBS/UBSHebrewDic-v0.9.4-en.JSON').write_text(json.dumps(HEBREW))
        (f / 'STEPBible/TAHOT Psa - test.txt').write_text(TAHOT)
        # OpenBible.info's topics: people's own searches, a passage listed twice, one with too few passages.
        (f / 'OpenBible').mkdir()
        with zipfile.ZipFile(f / 'OpenBible/topic-scores.zip', 'w') as z:
            z.writestr('topic-scores.txt', 'Topic\tOSIS\tQuality Score\t# Generated, CC-BY\n'
                                           'being adopted by god \tGal.4.5\t3\nbeing adopted by god \tRom.8.15\t9\n'
                                           'being adopted by god \tEph.1.5\t3\nbeing adopted by god \tRom.8.15\t4\n'
                                           'Being Adopted By God\tRom.8.23\t2\nabba\tRom.8.15\t5\nabba\tGal.4.6\t2\n')
        self.folder = f
        with redirect_stdout(io.StringIO()):
            self.parts = library.load(self.home, f)
        self.q = {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '16'}

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_loads_every_part_and_reads_translations(self):
        # 2 translations, 2 commentaries, fathers, 3 topical, creeds, devotional, parallels, 2 dictionaries, and the New
        # Testament's uses of the Old from the parallels' OT/NT set (lane used-in-the-nt)
        self.assertEqual(self.parts, 14)
        r = library.compare(self.db, self.home, {'book': 'Romans', 'chapter': '8', 'start': '1', 'end': '2'})
        self.assertEqual([t['short'] for t in r['translations']], ['BSB', 'KJV'])
        bsb = r['translations'][0]['verses']
        self.assertEqual(bsb[0], {'verse': 1, 'text': 'Beta one', 'notes': ['A made-up footnote']})
        self.assertEqual(bsb[1]['text'], 'Beta two tail')
        self.assertEqual(r['nasb'][0]['text'], 'Synthetic romans 8:1 words.')
        chapter = library.chapter_text(self.home, {'book': 'Romans', 'chapter': '8', 'source': 'BSB'})
        self.assertEqual(chapter['verses'][0]['heading'], 'Made-up heading')
        with self.assertRaises(ValueError):
            library.chapter_text(self.home, {'book': 'Romans', 'chapter': '8', 'source': 'NIV'})

    def test_known_gaps_and_cut_introductions_are_kept_for_the_app_to_say(self):
        # Made up: Tyndale's feed "has nothing" for Philemon and an introduction exactly the feed's cut.
        (self.folder / 'HelloAO/commentaries/tyndale.json').write_text(json.dumps(commentary([(1, 'Note on one.')], 'x' * 32767)))
        with mock.patch.dict(library.KNOWN_GAPS, {'tyndale': ['Philemon', 'Romans']}), redirect_stdout(io.StringIO()):
            library.load(self.home, self.folder)
        db = sqlite3.connect(library.database(self.home))
        gaps = sorted(db.execute('SELECT source, book, kind FROM gaps').fetchall())
        db.close()
        # Romans has comments, so it's no gap; a whole introduction from another source (Darby's) wouldn't count.
        self.assertEqual(gaps, [('tyndale', 'Philemon', 'book'), ('tyndale', 'Romans', 'introduction')])

    def test_commentary_gives_the_section_a_verse_falls_in(self):
        r = {c['id']: c for c in library.commentary(self.home, self.q)['commentaries']}
        self.assertEqual([e['text'] for e in r['tyndale']['entries']], ['Note on fifteen.'])
        # Henry writes by sections: the one from verse 12 runs to the chapter's end and takes in 15.
        self.assertEqual(r['matthew-henry']['entries'], [{'verse': 12, 'last': 999, 'text': 'Section twelve.'}])
        # Tyndale comments verse by verse: with nothing on verse 16 it gives its nearest earlier note.
        sixteen = {c['id']: c for c in library.commentary(self.home, {**self.q, 'start': '16'})['commentaries']}
        self.assertEqual(sixteen['tyndale']['entries'], [{'verse': 15, 'last': 15, 'text': 'Note on fifteen.', 'earlier': True}])
        self.assertTrue(r['tyndale']['introduction'])
        intro = library.introduction(self.home, {'book': 'Romans'})
        self.assertEqual(intro['text'], 'Made-up introduction.')

    def test_only_public_domain_church_fathers_are_loaded(self):
        r = library.fathers(self.home, self.q)
        self.assertEqual(r['total'], 2)
        # Comments on these verses come before those on the whole chapter.
        self.assertEqual([e['text'] for e in r['entries']], ['Made-up public-domain excerpt.', 'Made-up excerpt on the chapter.'])
        self.assertEqual(r['entries'][1]['on'], 'Romans 8:1–39')
        self.assertEqual(r['entries'][1]['note'], '(as quoted)')
        self.assertEqual([w['name'] for w in r['writers']], ['Early Writer'])

    def test_topics_by_verse_and_by_name(self):
        found = library.topics_for(self.home, self.q)['topics']
        # Most specific first: Abba (one passage), Torrey's Adoption (one), Nave's Adoption (three).
        self.assertEqual([(t['name'], t['source']) for t in found], [('Abba', 'nave'), ('Adoption', 'torrey'), ('Adoption', 'nave')])
        self.assertEqual(found[2]['headings'], ['Spiritual'])
        adoption = found[2]
        page = library.topic(self.db, self.home, {'id': adoption['id']})
        self.assertEqual([(s['heading'], s['level']) for s in page['sections']], [('Spiritual', 0), ('Of Esther', 1)])
        self.assertEqual([p['label'] for p in page['sections'][0]['passages']], ['Romans 8:15', 'Romans 8:16–17'])
        self.assertEqual(page['also'][0]['source'], 'torrey')
        self.assertEqual([t['name'] for t in library.find_topics(self.home, 'adop')], ['Adoption', 'Adoption', 'Being adopted by God'])
        torrey = next(t for t in library.find_topics(self.home, 'adoption') if t['source'] == 'torrey')
        self.assertEqual(library.topic(self.db, self.home, {'id': torrey['id']})['sections'][0]['passages'][0]['label'], 'Romans 8')
        # OpenBible's topics are found by name, the most helpful passage first, but aren't listed by
        # passage (people search a few verses for almost anything); "abba" has too few passages.
        self.assertEqual([(t['name'], t['source'], t['refs']) for t in library.find_topics(self.home, 'adopted')],
                         [('Being adopted by God', 'openbible', 4)])
        searched = library.find_topics(self.home, 'adopted')[0]
        page = library.topic(self.db, self.home, {'id': searched['id']})
        self.assertEqual([p['label'] for p in page['sections'][0]['passages']], ['Romans 8:15', 'Galatians 4:5', 'Ephesians 1:5', 'Romans 8:23'])
        self.assertEqual(library.openbible_name("gods love and jesus' friends in the holy spirit"),
                         "Gods love and Jesus' friends in the Holy Spirit")

    def test_your_notes_show_on_a_topic(self):
        verse = self.db.execute("SELECT text FROM verses WHERE book='Romans' AND chapter=8 AND verse=15").fetchone()[0]
        hash_ = self.db.execute("SELECT hash FROM chapters WHERE book='Romans' AND chapter=8").fetchone()[0]
        save_note(self.db, {'resource': 'NASB95', 'book': 'Romans', 'chapter': 8, 'start': 15, 'end': 15, 'source_hash': hash_,
                            'start_offset': 0, 'end_offset': len(verse), 'body': 'My note on adoption'})
        topic = next(t for t in library.find_topics(self.home, 'adoption') if t['source'] == 'nave')
        self.assertEqual([n['body'] for n in library.topic(self.db, self.home, {'id': topic['id']})['notes']], ['My note on adoption'])

    def test_confessions_cite_verses_and_copyrighted_documents_are_left_out(self):
        items = library.confessions_for(self.home, self.q)['items']
        # The Westminster Confession comes first; the left-out document is absent.
        self.assertEqual([(i['document'], i['label']) for i in items], [('Made-up Confession', '1.1'), ('Made-up Catechism', 'Q. 1')])
        self.assertNotIn('christian_shema', [c['id'] for c in library.creeds_list(self.home)['creeds']])
        inline = library.confessions_for(self.home, {'book': 'Matthew', 'chapter': '3', 'start': '3', 'end': '3'})['items']
        self.assertEqual([i['label'] for i in inline], ['Q. 2'])
        doc = library.creed(self.db, self.home, {'id': 'made_up_catechism', 'item': '0'})
        self.assertEqual(doc['items'][0]['proofs'][0]['label'], 'Romans 8:15–16')
        self.assertEqual(len(doc['items'][0]['proofs'][0]['verses']), 2)
        self.assertEqual(doc['items'][1]['proofs'], [{'label': 'Matthew 3:3', 'book': 'Matthew', 'chapter': 3, 'start': 3, 'end': 3}])

    def test_devotional_for_a_day(self):
        r = library.devotional(self.db, self.home, {'day': '10-04'})
        self.assertEqual([x['time'] for x in r['readings']], ['morning', 'evening'])
        morning = r['readings'][0]
        self.assertEqual(morning['text'], 'First made-up paragraph.\n\nSecond made-up paragraph.')
        self.assertEqual(morning['passage']['label'], 'Romans 8:15')
        self.assertEqual(r['readings'][1]['passage']['label'], 'Matthew 3:3')
        with self.assertRaises(ValueError):
            library.devotional(self.db, self.home, {'day': 'October 4'})

    def test_parallels_are_renumbered_from_the_hebrew(self):
        sets = library.parallels_for(self.db, self.home, {'book': 'Matthew', 'chapter': '3', 'start': '3', 'end': '3'})['sets']
        # PSA 18:2-3 in the Hebrew numbering is Psalm 18:1–2 in English; a set with nothing else is dropped.
        self.assertEqual([[p['label'] for p in s['passages']] for s in sets], [['Psalm 18:1–2']])

    def test_word_meanings_and_domains(self):
        r = library.senses(self.home, {'strong': 'G5206A'})
        sense = r['senses'][0]
        # Two words of one verse count as one verse.
        self.assertEqual((sense['code'], sense['glosses'], sense['count']), ('35.53', ['made-up gloss'], 2))
        self.assertEqual(sense['domains'], [{'code': '035', 'label': 'Help'}, {'code': '035007', 'label': 'Made-up subdomain'}])
        self.assertEqual(sense['definition'], 'a made-up sense, as in Romans 8:15')
        self.assertEqual(sense['refs'][1], {'book': 'Matthew', 'chapter': 3, 'verse': 3})
        hebrew = library.senses(self.home, {'strong': 'H0001'})['senses'][0]
        self.assertEqual(hebrew['refs'], [{'book': 'Psalms', 'chapter': 18, 'verse': 1}])
        self.assertTrue(hebrew['machine'])
        d = library.domain(self.home, {'language': 'G', 'code': '035007'})
        self.assertEqual((d['label'], d['parents'], d['words'][0]['lemma']), ('Made-up subdomain', [{'code': '035', 'label': 'Help'}], 'λέξις'))

    def test_ubs_markup_reads_as_words(self):
        # Built since ubs_text: the dictionaries' markup comes out as words.
        self.assertEqual(library.senses(self.home, {'strong': 'G5206'})['senses'][0]['comments'], 'compare ἀγάπη (25.43)')
        # A library built before it still holds the markup, and reading cleans it.
        db = sqlite3.connect(library.database(self.home))
        db.execute("UPDATE senses SET comments=? WHERE strong='G5206'", ('see {S:04800402400038 04800402500006}',))
        db.commit()
        db.close()
        self.assertEqual(library.senses(self.home, {'strong': 'G5206'})['senses'][0]['comments'], 'see Galatians 4:24, 25')
        cases = {
            'between {L:ἀγαπάω<SDBG:ἀγαπάω:000000>}[a] and {L:Tyre<SDBH:צֹר>} ({A:ABD}), see {D:25.33}':
                'between ἀγαπάω[a] and Tyre (ABD), see 25.33',
            'the usage in {S:04302101500046 04302101600032 04302101700014 04302101700034} seems': 'the usage in John 21:15, 16, 17 seems',
            'see {S:00502500500000-00502501000000}': 'see Deuteronomy 25:5–10',
            '{S:05800501100000-05800601200000}; {S:04000500100000-04000700000000}': 'Hebrews 5:11–6:12; Matthew 5–7',
            '{S:00100100000000} and {S:04300300100000 04400100100000}': 'Genesis 1 and John 3:1; Acts 1:1',
            'an announcement{N:001}': 'an announcement',
            'σπυρίς ({D:6.149).': 'σπυρίς (6.149).',
            'Plain {braces} and John 3:16 stay': 'Plain {braces} and John 3:16 stay',
            '': '',
        }
        for raw, words in cases.items():
            self.assertEqual(library.ubs_text(raw), words, raw)

    def test_counts_and_nothing_loaded(self):
        c = library.counts(self.home, self.q)
        self.assertEqual({k: c[k] for k in ['translations', 'commentary', 'fathers', 'topics', 'confessions', 'parallels']},
                         {'translations': 2, 'commentary': 2, 'fathers': 2, 'topics': 3, 'confessions': 2, 'parallels': 0})
        empty = Path(self.temp.name) / 'empty'
        self.assertEqual(library.commentary(empty, self.q), {'installed': False, 'commentaries': []})
        self.assertFalse(library.counts(empty, self.q)['installed'])
        with self.assertRaises(ValueError):
            library.load(empty, empty)
        self.assertEqual(list(empty.iterdir()), [])  # no half-built database left behind
        with self.assertRaises(ValueError):
            library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '1', 'end': '80'})

    def test_http_endpoints(self):
        server = HTTPServer(('127.0.0.1', 0), Handler)
        server.data_home = self.home
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            base = f'http://127.0.0.1:{server.server_port}/api/'
            def get(path):
                with urllib.request.urlopen(base + path) as response:
                    return json.load(response)
            self.assertEqual(len(get('resources')['sources']), 13)
            self.assertEqual(get('resource-counts?book=Romans&chapter=8&start=15&end=16')['topics'], 3)
            self.assertEqual(get('topic-search?q=abba')['topics'][0]['name'], 'Abba')
            self.assertEqual(get('devotional?day=10-04')['readings'][0]['time'], 'morning')
            self.assertEqual(get('senses?strong=G5206')['senses'][0]['code'], '35.53')
            chapter = get('chapter-commentary?book=Romans&chapter=8&source=matthew-henry')
            self.assertEqual(chapter['commentary']['short'], 'Henry')
            self.assertTrue(any(s['id'] == 'matthew-henry' and s['count'] for s in chapter['sources']))
            for bad in ('creed?id=nothing', 'chapter-commentary?book=Nowhere&chapter=1'):
                with self.assertRaises(urllib.error.HTTPError) as caught:
                    urllib.request.urlopen(base + bad)
                self.assertEqual(caught.exception.code, 400)
                caught.exception.close()
            with self.assertRaises(urllib.error.HTTPError) as caught:
                urllib.request.urlopen(base + 'creed?id=nothing')
            self.assertEqual(caught.exception.code, 400)
            caught.exception.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == '__main__':
    unittest.main()
