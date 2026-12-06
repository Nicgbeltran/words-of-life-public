import io
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from server import library
from server.store import connect, import_source
from test_crossrefs import chapter_file

# Made-up notes and articles in the shape of Tyndale's own XML files; none of it is Tyndale's text.
NOTES = '''<items release="1">
<item name="Rom.8.14-9.2" typename="StudyNote" product="TyndaleOpenStudyNotes"><refs>Rom.8.14-9.2</refs>
<body><p class="sn-text"><span class="sn-ref">8:14–9:2</span> A made-up note on a long passage.</p></body></item>
<item name="Rom.8.15" typename="StudyNote" product="TyndaleOpenStudyNotes"><refs>Rom.8.15</refs>
<body><p class="sn-text"><span class="sn-ref">8:15</span> A made-up note (see <a href="?bref=Gal.4.6">Gal 4:6</a>).</p></body></item>
<item name="ISam.3.1" typename="StudyNote" product="TyndaleOpenStudyNotes"><refs>ISam.3.1</refs>
<body><p class="sn-text">On Samuel.</p></body></item>
</items>'''
INTROS = '''<items><item name="Rom" typename="BookIntro"><refs>Rom.1.1-16.27</refs><body><p class="intro-title">Romans</p>
<p class="intro-body">A made-up introduction.</p></body></item></items>'''
PROFILES = '''<items><item name="Paul" typename="Profile"><title>Paul</title><refs>Rom.8.1-39</refs><body>
<p class="profile-title">Paul</p><p class="profile-body">A made-up profile (<a href="?bref=Acts.9.1-19">Acts 9</a>).</p></body></item></items>'''
THEMES = '''<items><item name="Adoption" typename="ThemeNote"><title>Adoption</title><refs>Gal.4.1-7</refs><body>
<p class="theme-title">Adoption</p><p class="theme-body">A made-up theme (<a href="?bref=Rom.8.15">Rom 8:15</a>).</p></body></item></items>'''
DICTIONARY = '''<items><item typename="DictionaryLetter" name="A"><body><p class="toc">Abba</p></body></item>
<item typename="Article" product="TyndaleOpenBibleDictionary" name="Abba"><title>Abba*</title><body><p class="h1">ABBA</p>
<p class="fl">A made-up article (<a href="?bref=Rom.8.15">Rom 8:15</a>; <a href="?bref=Pr.8.22-31">Prv 8:22-31</a>).</p></body></item></items>'''


class TyndaleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Rom 8', 'Romans', 8, 39, 'NT', 45), ('Rom 9', 'Romans', 9, 33, 'NT', 45),
                                                               ('Gal 4', 'Galatians', 4, 31, 'NT', 47)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        folder = root / 'open' / 'Tyndale'
        folder.mkdir(parents=True)
        with zipfile.ZipFile(folder / 'tyndale_open-studynotes.zip', 'w') as z:
            for name, text in [('StudyNotes', NOTES), ('BookIntros', INTROS), ('Profiles', PROFILES), ('ThemeNotes', THEMES)]:
                z.writestr(f'Tyndale Open Study Notes/{name}.xml', text)
        with zipfile.ZipFile(folder / 'TyndaleOpenBibleDictionary.zip', 'w') as z:
            z.writestr('Articles/A.xml', DICTIONARY)
        with redirect_stdout(io.StringIO()):
            self.parts = library.load(self.home, folder.parent)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_references_in_tyndales_form(self):
        self.assertEqual(library.tyndale_range('Gen.1.1-2.3'), ('Genesis', 1001, 2003))
        self.assertEqual(library.tyndale_range('Rom.8.28-30'), ('Romans', 8028, 8030))
        self.assertEqual(library.tyndale_range('ISam.3.1'), ('1 Samuel', 3001, 3001))
        self.assertEqual(library.tyndale_range('IIIJn.1.4'), ('3 John', 1004, 1004))
        self.assertEqual(library.tyndale_range('Isa.40.3'), ('Isaiah', 40003, 40003))
        self.assertEqual(library.tyndale_range('Pr.8'), ('Proverbs', 8001, 8999))
        self.assertIsNone(library.tyndale_range('Nowhere.1.1'))

    def test_official_notes_span_chapters_and_carry_profiles_and_themes(self):
        self.assertEqual(self.parts, 4)  # study notes, profiles, themes, dictionary
        c = library.commentary(self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['commentaries'][0]
        self.assertEqual(c['id'], 'tyndale')
        self.assertIn('tyndaleopenresources.com', c['licence'])
        self.assertEqual([(e['verse'], e['last']) for e in c['entries']], [(15, 15), (14, 999)])
        self.assertEqual([(a['source'], a['title']) for a in c['articles']], [('tyndale-profiles', 'Paul')])
        nine = library.commentary(self.home, {'book': 'Romans', 'chapter': '9', 'start': '2', 'end': '2'})['commentaries'][0]
        self.assertEqual([(e['verse'], e['last']) for e in nine['entries']], [(1, 2)])
        self.assertEqual(library.introduction(self.home, {'book': 'Romans'})['text'], 'A made-up introduction.')

    def test_dictionary_articles_and_their_passages(self):
        found = library.articles_for(self.db, self.home, {'book': 'Romans', 'chapter': '8', 'start': '15', 'end': '15'})['articles']
        self.assertEqual([(a['source'], a['title']) for a in found],
                         [('tyndale-themes', 'Adoption'), ('tyndale-profiles', 'Paul'), ('tyndale-dictionary', 'Abba')])
        abba = library.article(self.db, self.home, {'id': found[2]['id']})
        self.assertEqual([p['label'] for p in abba['passages']], ['Romans 8:15', 'Proverbs 8:22–31'])
        self.assertEqual(abba['text'], 'A made-up article (Rom 8:15; Prv 8:22-31).')
        # No study note on Galatians 4:5, but the theme article on Galatians 4:1-7 shows with Tyndale's notes there.
        gal = library.commentary(self.home, {'book': 'Galatians', 'chapter': '4', 'start': '5', 'end': '5'})['commentaries'][0]
        self.assertEqual((gal['entries'], [a['title'] for a in gal['articles']]), ([], ['Adoption']))


if __name__ == '__main__':
    unittest.main()
