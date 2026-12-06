"""The open datasets added on 2026-11-21 (lane content-datasets): the Bible Aquifer's Biblica Study
Notes and SIL's Open Translator's Notes as commentaries, and Manser's Dictionary of Bible Themes as
flat topics. Every fixture is made up, in each source's own format; none of it is a source's text or
Scripture."""
import json
import sqlite3
import tempfile
import unittest
import zipfile
from pathlib import Path

from server import aquifer, library, manser
from server.wordstudy import BOOKS

COUNTS = [(b, 150) for b in BOOKS]


def item(index, content, start=None, end=None):
    """One Aquifer content item, its passage given both ways as the files give it."""
    first, last = (index.split('-') + [index])[:2]
    return {'content_id': '1', 'title': 'Made up', 'index_reference': index, 'content': content,
            'associations': {'passage': [{'start_ref': start or first, 'end_ref': end or last}], 'resource': []}}


def write_aquifer(folder):
    base = folder / aquifer.folder_of(aquifer.BIBLICA) / 'eng' / 'json'
    base.mkdir(parents=True)
    (base / '43.content.json').write_text(json.dumps([
        item('43003001-43003021', '<p>A made-up note on <data class="resource-ref" data-content-id="9">Nicodemus</data>.</p>'
                                  '<p>Its second paragraph.</p>'),
        item('43004043-43005018', '<p>A made-up note over two chapters.</p>'),
    ]))
    base = folder / aquifer.folder_of(aquifer.SIL) / 'eng' / 'json'
    base.mkdir(parents=True)
    section = ('<div data-bnType="OpenTranslatorsNotesSection" data-startVerseId="1044003001" data-endVerseId="1044003021">'
               '<h3>Section 3:1–21: A made-up section</h3><p>Made-up section notes.</p></div>')
    paragraph = ('<div data-bnType="OpenTranslatorsNotesParagraph" data-startVerseId="1044003016" data-endVerseId="1044003018">'
                 '<h3>Paragraph 3:16–18</h3><p>Made-up paragraph notes.</p></div>')
    options = ('<h4>16a</h4><div data-bnType="OpenTranslatorsNotesTranslationOptions" data-verse="16a">'
               '<p><strong>Made-up words,</strong></p><ul><li><p>¶ <span data-bnType="implied">This is</span> one way '
               'for you <sup>(plur)</sup>.</p></li></ul></div><p>A made-up note on the verse.</p>')
    (base / '43.content.json').write_text(json.dumps([
        item('43003016', section + paragraph + options),
        item('43003017', section + paragraph + '<h4>17</h4><p>Another made-up note.</p>'),
    ]))


def theme_zip(folder):
    path = folder / manser.PATH
    path.parent.mkdir(parents=True)
    ref = lambda *codes, comment='': {'type': 'Reference', 'refclass': 'A', 'comment': comment, 'continuation': False,
                                     'bcvreferences': list(codes), 'parallels': []}
    group = lambda primary, *also: {'type': 'ReferenceGroup', 'primaryrefs': [primary], 'secondaryrefs': [],
                                    'seealsos': list(also)}
    themes = {
        '1000': {'type': 'Mainheading', 'number': 1000, 'title': 'Made-up heading', 'children': []},
        '1015': {'type': 'PrimaryTheme', 'number': 1015, 'title': 'made-up primary', 'comment': "A ``made-up'' theme.",
                 'refgroup': group(ref('43003016')), 'cschildren': [],
                 'children': [{'type': 'SecondaryTheme', 'number': 1020, 'title': 'Nested copy, left out'}]},
        '1020': {'type': 'SecondaryTheme', 'number': 1020, 'title': 'Made-up, secondary', 'comment': 'Its definition.',
                 'primaryref': None, 'see': [], 'children': [
                     {'type': 'CommentSubheading', 'title': 'A made-up heading', 'refgroups': [
                         group(ref('45008028'), ref('19023001-19023006'))], 'children': [
                         {'type': 'CommentSubheadingTitle', 'title': 'A made-up subheading', 'refgroups': [
                             group({**ref('40010030'), 'parallels': ['42012007']}, ref('99001001'))], 'children': []}]}]},
        '1025': {'type': 'SecondaryTheme', 'number': 1025, 'title': 'No passages', 'comment': '', 'primaryref': None,
                 'children': []},
    }
    with zipfile.ZipFile(path, 'w') as z:
        for number, theme in themes.items():
            z.writestr(f'BibleThemes-x/data/json/{number}.json', json.dumps(theme))
            z.writestr(f'BibleThemes-x/data/md/{number}.md', '# Made up\n')


class AquiferTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.folder = Path(self.temp.name)
        write_aquifer(self.folder)

    def tearDown(self):
        self.temp.cleanup()

    def test_biblica_notes_by_passage(self):
        rows = aquifer.read(self.folder, aquifer.BIBLICA, BOOKS, dict(COUNTS))
        self.assertEqual(rows[0][:5], ('biblica', 'John', 3, 1, 21))
        self.assertEqual(rows[0][5], 'A made-up note on Nicodemus.\n\nIts second paragraph.')
        # A note over two chapters is on each, saying its passage.
        self.assertEqual([r[2:5] for r in rows[1:]], [(4, 43, 999), (5, 1, 18)])
        self.assertTrue(rows[1][5].startswith('On 4:43–5:18.'))

    def test_sil_section_notes_once_and_verse_notes_each(self):
        rows = aquifer.read(self.folder, aquifer.SIL, BOOKS, dict(COUNTS))
        places = [r[1:5] for r in rows]
        self.assertEqual(places, [('John', 3, 1, 21), ('John', 3, 16, 18), ('John', 3, 16, 16), ('John', 3, 17, 17)])
        self.assertTrue(rows[0][5].startswith('Section 3:1–21: A made-up section'))
        verse = rows[2][5]
        self.assertIn('• ¶ [This is] one way for you (plur).', verse)
        self.assertNotIn('Made-up section notes', verse)
        self.assertTrue(verse.endswith('A made-up note on the verse.'))

    def test_load_places_them_among_the_study_notes_last(self):
        db = sqlite3.connect(':memory:')
        db.executescript(library.SCHEMA)
        self.assertEqual(aquifer.load(db, self.folder, lambda *_: None, COUNTS), 2)
        sources = db.execute("SELECT id, kind, ord FROM sources ORDER BY ord").fetchall()
        self.assertEqual(sources, [('biblica', 'commentary', 500), ('sil-translators-notes', 'commentary', 900)])
        self.assertEqual(db.execute('SELECT DISTINCT grp FROM source_groups').fetchall(), [('Study notes',)])
        self.assertIn('CC BY-SA 4.0', db.execute("SELECT licence FROM sources WHERE id='biblica'").fetchone()[0])


class ManserTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.folder = Path(self.temp.name)
        theme_zip(self.folder)

    def tearDown(self):
        self.temp.cleanup()

    def test_themes_as_flat_topics_with_headings(self):
        themes = manser.read(self.folder, COUNTS)
        self.assertEqual([(n, name) for n, name, _, _ in themes], [(1015, 'Made-up primary'), (1020, 'Made-up, secondary')])
        self.assertEqual(themes[0][2], 'A “made-up” theme.')
        self.assertEqual(themes[0][3], [(0, '', 0, 'John', 3016, 3016)])
        rows = themes[1][3]
        self.assertEqual([r[1:] for r in rows], [
            ('A made-up heading', 0, 'Romans', 8028, 8028),
            ('A made-up heading', 0, 'Psalms', 23001, 23006),
            ('A made-up subheading', 1, 'Matthew', 10030, 10030),
            ('A made-up subheading', 1, 'Luke', 12007, 12007)])  # its parallel; the code past Revelation dropped

    def test_load_beside_the_other_indexes(self):
        db = sqlite3.connect(':memory:')
        db.executescript(library.SCHEMA)
        self.assertEqual(manser.load(db, self.folder, lambda *_: None, COUNTS), 1)
        self.assertEqual(db.execute("SELECT source, name, refs, about FROM topics ORDER BY id").fetchall(),
                         [('manser', 'Made-up primary', 1, 'A “made-up” theme.'), ('manser', 'Made-up, secondary', 4, 'Its definition.')])
        self.assertEqual(db.execute("SELECT kind, short, ord FROM sources").fetchall(), [('topics', 'Manser', 4)])


if __name__ == '__main__':
    unittest.main()
