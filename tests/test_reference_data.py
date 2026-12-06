import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from server import cli, people, wordstudy
from server.store import connect, import_source, save_note
from test_crossrefs import chapter_file

# A few lines in the real formats of STEPBible's files (tab-separated), with made-up content.
TAHOT = '''TAHOT header lines
Eng (Heb) Ref & Type\tHebrew\tTransliteration\tTranslation\tdStrongs\tGrammar\tMeaning Variants\tSpelling Variants\tRoot dStrong+Instance\tAlternative Strongs+Instance\tConjoin word\tExpanded Strong tags
Psa.23.0(23.1)#01=L\tמִזְמ֥וֹר\tmiz.Mor\ta psalm\t{H4210}\tHNcmsa\t\t\tH4210\t\t\t{H4210=מִזְמוֹר=melody}
Psa.23.1(23.1)#01=L\tיְהוָ֥ה\tYah.weh\tYahweh\t{H3068G}\tHNpt\t\t\tH3068G\t\t\t{H3068G=יְהוָה=LORD}
Psa.23.1(23.1)#02=L\tרֹ֝עִ֗/י\tro.'I\t[is] shepherd/ my\t{H7462B}/H9031\tHVqrmsc/Sp1bs\t\t\tH7462B\t\t\t{H7462B=רָעָה=to pasture}
Psa.23.2(23.2)#01=L\tבִּ/נְא֣וֹת\tbi./ne.'Ot\tin/ pastures\tH9003/{H4999}\tHR/Ncfpc\t\t\tH4999\t\t\t
Isa.40.11#01=L\tכְּ/רֹעֶה֙\tke./ro.'Eh\tlike/ a shepherd\tH9004/{H7462B}\tHR/Vqrmsa\t\t\tH7462B\t\t\t
'''
TAGNT = '''Word & Type\tGreek\tEnglish translation\tdStrongs = Grammar\tDictionary form =  Gloss\teditions
Jhn.10.11#01=NKO\tἘγώ (Egō)\tI\tG1473=P-1NS\tἐγώ=I\tNA28+TR
Jhn.10.11#02=NKO\tποιμὴν (poimēn)\tshepherd,\tG4166=N-NSM\tποιμήν=shepherd\tNA28+TR
Jhn.10.11#03=K\tμου (mou)\tmy\tG1473=P-1GS\tἐγώ=I\tTR
Jhn.8.3#01=KO\tἄγουσιν (agousin)\tBring\tG0071=V-PAI-3P\tἄγω=to bring\tTR+Byz
2Co.13.13[13.14]#01=NKO\tἩ (Hē)\t[14] The\tG3588=T-NSF\tὁ=the\tNA28+TR
'''
TBESH = '''eStrong#\tdStrong\tuStrong\tHebrew\tTransliteration\tMorph\tGloss\tMeaning
H4210\tH4210 =\tH4210\tמִזְמוֹר\tmiz.mor\tH:N-M\tmelody\t1) melody, <b>psalm</b><br>2) song
H7462\tH7462B =\tH7462B\tרָעָה\tra.ah\tH:V\tto pasture\t1) to pasture, tend<BR>2) <i>to shepherd</i>
H3068\tH3068G =\tH3068G\tיְהוָה\tYah.weh\tN:N--L\tLORD\tthe name of God
'''
TBESG = '''eStrong\tdStrong\tuStrong\tGreek\tTransliteration\tMorph\tGloss\tAbbott-Smith
G4166\tG4166 =\tG4166\tποιμήν\tpoimēn\tG:N-M\tshepherd\t<b>ποιμήν</b>, -ένος, <BR /> a shepherd: <ref='Jhn.10.11'>Jhn.10:11</ref>.
G1473\tG1473 =\tG1473\tἐγώ\tegō\tG:P\tI\tI, me
''' + ''.join(f'G{n:04d}\tG{n:04d} =\tG{n:04d}\tx\tx\tG:X\tfiller\tfiller\n' for n in range(5000, 6100))


class WordStudyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        source = self.root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Ps 23', 'Psalms', 23, 6, 'OT', 19),
                                                               ('Isa 40', 'Isaiah', 40, 31, 'OT', 23),
                                                               ('Jn 10', 'John', 10, 42, 'NT', 43),
                                                               ('Jn 8', 'John', 8, 59, 'NT', 43)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = self.root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        files = self.root / 'STEPBible'
        files.mkdir()
        (files / 'TAHOT Psa - test.txt').write_text(TAHOT + 'filler\n' * 3)
        (files / 'TAGNT Jhn - test.txt').write_text(TAGNT)
        (files / 'TBESH - test.txt').write_text(TBESH + ''.join(f'H{n:04d}\tH{n:04d} =\tH{n:04d}\tx\tx\tH:X\tfiller\tfiller\n' for n in range(5000, 6100)))
        (files / 'TBESG - test.txt').write_text(TBESG)
        self.files = files
        # The loader expects whole files; enough filler words make these pass its size check.
        with open(files / 'TAHOT Psa - test.txt', 'a') as f:
            for n in range(1, 1200):
                f.write(f'Psa.119.{n % 176 + 1}#{n:02d}=L\tא\t'+"'a\tx\t{H5000}\tHX\t\t\tH5000\t\t\t\n")

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_parsing(self):
        hebrew = wordstudy.parse_hebrew(TAHOT.splitlines()[4])
        self.assertEqual((hebrew['book'], hebrew['chapter'], hebrew['verse'], hebrew['strong'], hebrew['original'], hebrew['gloss']),
                         ('Psalms', 23, 1, 'H7462B', 'רֹ֝עִ֗י', '[is] shepherd my'))
        greek = wordstudy.parse_greek(TAGNT.splitlines()[5])
        self.assertEqual((greek['chapter'], greek['verse'], greek['gloss']), (13, 14, 'The'))  # the English verse
        self.assertFalse(wordstudy.parse_greek(TAGNT.splitlines()[3])['in_na'])
        self.assertEqual(wordstudy.clean_definition('1) to <b>pasture</b><BR>2) <i>to shepherd</i> <ref=\'x\'>Jhn.10:11</ref>'),
                         '1) to **pasture**\n2) *to shepherd* Jhn.10:11')

    def test_load_verses_and_study(self):
        with redirect_stdout(io.StringIO()) as out:
            wordstudy.main(['--data-home', str(self.home), str(self.files)])
        self.assertIn('Hebrew and Greek words', out.getvalue())
        psalm = wordstudy.verse_words(self.home, {'book': 'Psalms', 'chapter': 23, 'start': 1})
        self.assertEqual([v['verse'] for v in psalm['verses']], [0, 1])  # the title comes with verse 1
        self.assertEqual(psalm['verses'][1]['words'][1]['lexical_gloss'], 'to pasture')
        john = wordstudy.verse_words(self.home, {'book': 'John', 'chapter': 10, 'start': 11})
        self.assertEqual([w['original'] for w in john['verses'][0]['words']], ['Ἐγώ', 'ποιμὴν'])  # not the TR-only word
        # A verse with no Nestle-Aland words keeps the others' (John 7:53–8:11).
        self.assertEqual(len(wordstudy.verse_words(self.home, {'book': 'John', 'chapter': 8, 'start': 3})['verses']), 1)
        # The whole chapter for reading under the English: the psalm's title is verse 0.
        chapter = wordstudy.chapter_words(self.home, {'book': 'Psalms', 'chapter': 23})
        self.assertEqual((chapter['language'], [v['verse'] for v in chapter['verses']]), ('H', [0, 1, 2]))
        self.assertEqual({k: chapter['verses'][1]['words'][1][k] for k in ['original', 'translit', 'gloss', 'strong', 'grammar', 'lemma']},
                         {'original': 'רֹ֝עִ֗י', 'translit': "ro.'I", 'gloss': '[is] shepherd my', 'strong': 'H7462B',
                          'grammar': 'HVqrmsc/Sp1bs', 'lemma': 'רָעָה'})
        greek = wordstudy.chapter_words(self.home, {'book': 'John', 'chapter': 10})
        self.assertEqual((greek['language'], [w['original'] for w in greek['verses'][0]['words']]), ('G', ['Ἐγώ', 'ποιμὴν']))
        self.assertEqual(wordstudy.chapter_words(self.home, {'book': 'Ruth', 'chapter': 1})['verses'], [])
        self.assertFalse(wordstudy.chapter_words(self.root / 'elsewhere', {'book': 'John', 'chapter': 10})['installed'])
        # The Greek lexicon's dictionary forms, for Greek a commentary cites from outside its verses.
        lexicon = wordstudy.greek_lexicon(self.home)
        self.assertEqual(lexicon['entries'][:2], [['G1473', 'ἐγώ'], ['G4166', 'ποιμήν']])
        self.assertFalse(any(strong.startswith('H') for strong, _ in lexicon['entries']))
        self.assertIn(['ποιμὴν', 'G4166'], lexicon['forms'])  # each form the Greek text has
        self.assertNotIn('μου', [f for f, _ in lexicon['forms']])  # a TR-only word isn't loaded
        self.assertFalse(wordstudy.greek_lexicon(self.root / 'elsewhere')['installed'])
        save_note(self.db, dict(resource='NASB95', book='Isaiah', chapter=40, start=11, end=11,
                                source_hash=self.db.execute("SELECT hash FROM chapters WHERE book='Isaiah'").fetchone()[0],
                                body='He carries the lambs'))
        study = wordstudy.word_study(self.db, self.home, {'strong': 'h7462'})
        self.assertEqual((study['strong'], study['occurrences'], study['verses']), ('H7462', 2, 2))
        self.assertEqual(study['entry']['definition'], '1) to pasture, tend\n2) *to shepherd*')
        self.assertEqual([p['book'] for p in study['page']], ['Psalms', 'Isaiah'])  # Bible order
        self.assertEqual([n['body'] for n in study['notes']], ['He carries the lambs'])
        self.assertEqual(wordstudy.word_study(self.db, self.home, {'strong': 'G4166'})['entry']['lemma'], 'ποιμήν')
        with self.assertRaises(ValueError):
            wordstudy.word_study(self.db, self.home, {'strong': 'shepherd'})
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'words', 'Ps 23:1'], out, io.StringIO()), 0)
        self.assertIn('רֹ֝עִ֗י (ro.\'I, [is] shepherd my, H7462B)', out.getvalue())


def record(ident, **fields):
    return {'id': ident, 'createdTime': '2020-01-01T00:00:00.000Z', 'fields': fields}


class PeopleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        source = self.root / 'source'
        source.mkdir()
        (source / 'Ruth 4.md').write_text(chapter_file('Ruth', 4, 22, 'OT', 8))
        self.home = self.root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        files = self.root / 'Theographic'
        files.mkdir()
        verses = [record(f'v{n}', osisRef=f'Ruth.4.{n}') for n in range(1, 23)] + \
                 [record(f'x{n}', osisRef=f'Gen.1.{n}') for n in range(1, 31000)]
        (files / 'verses.json').write_text(json.dumps(verses))
        (files / 'people.json').write_text(json.dumps([
            record('boaz', name='Boaz', displayTitle='Boaz', gender='Male', birthYear='-1150', verses=['v1', 'v13'],
                   partners=['ruth'], children=['obed'], memberOf=['g1'],
                   dictText=['A wealthy man of [Bethlehem](/place/bethlehem) ([Ruth 2:1](/ruth#Ruth.2.1)).']),
            record('ruth', name='Ruth', displayTitle='Ruth', gender='Female', birthYear='-1115', verses=['v13'], partners=['boaz']),
            record('obed', name='Obed', displayTitle='Obed', verses=['v17', 'v21'], father=['boaz'], mother=['ruth'])]))
        (files / 'places.json').write_text(json.dumps([
            record('bethlehem', kjvName='Bethlehem', displayTitle='Bethlehem', featureType='City', latitude='31.70536',
                   longitude='35.21026', verses=['v11'], eventsHere=['e1'])]))
        (files / 'events.json').write_text(json.dumps([
            record('e1', title='Boaz marries Ruth', startDate='-1110', rangeFlag=True, participants=['boaz', 'ruth'],
                   locations=['bethlehem'], verses=['v13'])]))
        (files / 'peopleGroups.json').write_text(json.dumps([record('g1', groupName='Genealogy of Jesus')]))
        self.files = files

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_load_chapter_and_entities(self):
        with redirect_stdout(io.StringIO()) as out:
            people.main(['--data-home', str(self.home), str(self.files)])
        self.assertIn('Loaded 3 people, 1 places and 1 events', out.getvalue())
        here = people.in_chapter(self.home, {'book': 'Ruth', 'chapter': 4})
        self.assertEqual([(p['name'], p['verses']) for p in here['people']], [('Boaz', [1, 13]), ('Obed', [17, 21]), ('Ruth', [13])])
        self.assertEqual(here['places'][0]['name'], 'Bethlehem')
        self.assertEqual(here['events'][0]['start'], -1110)
        save_note(self.db, dict(resource='NASB95', book='Ruth', chapter=4, start=13, end=13,
                                source_hash=self.db.execute('SELECT hash FROM chapters').fetchone()[0], body='Redemption'))
        boaz = people.entity(self.db, self.home, {'kind': 'person', 'id': 'boaz'})
        item = boaz['item']
        self.assertEqual(item['description'], 'A wealthy man of Bethlehem (Ruth 2:1).')
        self.assertEqual(({k: [x['name'] for x in v] for k, v in item['family'].items()}, item['groups']),
                         ({'partners': ['Ruth'], 'children': ['Obed']}, ['Genealogy of Jesus']))
        self.assertEqual((boaz['verses'], [p['verse'] for p in boaz['page']], [n['body'] for n in boaz['notes']]),
                         (2, [1, 13], ['Redemption']))
        place = people.entity(self.db, self.home, {'kind': 'place', 'id': 'bethlehem'})
        self.assertEqual((place['item']['lat'], place['item']['events'][0]['name']), (31.70536, 'Boaz marries Ruth'))
        event = people.entity(self.db, self.home, {'kind': 'event', 'id': 'e1'})
        self.assertEqual([p['name'] for p in event['item']['participants']], ['Boaz', 'Ruth'])
        self.assertEqual(people.find(self.home, 'person', 'boaz')[0]['id'], 'boaz')
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'person', 'Boaz'], out, io.StringIO()), 0)
        self.assertIn('Male · born c. 1151 BC', out.getvalue())
        self.assertIn('married to: Ruth', out.getvalue())


if __name__ == '__main__':
    unittest.main()
