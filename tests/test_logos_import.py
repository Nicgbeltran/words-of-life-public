import json
import sqlite3
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'scripts'))
import logos_import as li  # noqa: E402

NOTES_SCHEMA = """
CREATE TABLE Notebooks (NotebookId integer primary key, ExternalId text, Title text, IsDeleted bool default 0, IsTrashed bool default 0);
CREATE TABLE Tags (TagId integer primary key, Text text, FoldedText text);
CREATE TABLE NoteTags (NoteId integer, TagId int);
CREATE TABLE NoteStyles (NoteStyleId integer primary key, Name text);
CREATE TABLE DataTypes (DataTypeId integer primary key, Name text);
CREATE TABLE Notes (NoteId integer primary key, Kind int, ContentRichText text, CreatedDate text,
  NotebookExternalId text default '', NoteStyleId int, IsDeleted bool default 0, IsTrashed bool default 0);
CREATE TABLE NoteAnchorFacetReferences (NoteId integer, AnchorIndex int, DataTypeId int, Reference text);
"""


def passage_list(items):
    data = json.dumps(items).encode()
    return bytes([2]) + len(data).to_bytes(4, 'little') + data


class LogosImportTests(unittest.TestCase):
    """Made-up Logos documents become the app's ops: notes and highlights on whole verses, passage
    lists as topic studies, nothing from Logos's books."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.logos = Path(self.tmp.name) / 'user.wrs'
        (self.logos / 'NotesToolManager').mkdir(parents=True)
        (self.logos / 'Documents' / 'PassageList').mkdir(parents=True)
        db = sqlite3.connect(self.logos / 'NotesToolManager' / 'notestool.db')
        db.executescript(NOTES_SCHEMA)
        db.executemany('INSERT INTO DataTypes VALUES (?,?)', [(1, 'bible'), (2, 'dayofyear'), (3, 'bible+esv')])
        db.executemany('INSERT INTO NoteStyles VALUES (?,?)', [(1, 'none'), (2, 'custom:BlueHighlighter'),
                                                              (3, 'custom:Sin'), (4, 'custom:RedForeground'),
                                                              (5, 'custom:GrayHighlighter')])
        db.execute("INSERT INTO Notebooks VALUES (1, 'nb-1', 'Made-up notebook', 0, 0)")
        db.execute("INSERT INTO Notebooks VALUES (2, 'nb-2', 'Thrown away', 1, 0)")
        db.execute("INSERT INTO Tags VALUES (1, 'Sample tag', 'sample tag')")
        rows = [
            # id, kind, rich text, created, notebook, style
            (1, 0, '<Paragraph><Run FontBold="True" Text="Bold words"/><Run Text=" and plain ones."/></Paragraph>'
                   '<Paragraph><Run Text="See "/><Reference Reference="bible+esv.66.8.28" IsLink="True"><Run Text="Rom 8:28"/></Reference></Paragraph>',
             '2025-05-13T14:00:00Z', 'nb-1', 1),
            (2, 1, None, '2025-05-14T10:00:00Z', '', 2),          # a blue highlight
            (3, 1, None, '2025-05-15T10:00:00Z', '', 3),          # a Sin symbol
            (4, 0, '', '2025-05-16T10:00:00Z', '', 1),            # an empty note
            (5, 0, '<Paragraph><Run Text="A daily note"/></Paragraph>', '2025-05-17T10:00:00Z', '', 1),
            (6, 1, None, '2025-05-18T10:00:00Z', '', 5),          # gray on the same verse as note 2, later
            (7, 1, None, '2025-05-19T10:00:00Z', '', 4),          # red text across two chapters
            (8, 0, '<Paragraph><Run Text="In the bin"/></Paragraph>', '2025-05-20T10:00:00Z', '', 1),
        ]
        db.executemany('INSERT INTO Notes (NoteId, Kind, ContentRichText, CreatedDate, NotebookExternalId, NoteStyleId) '
                       'VALUES (?,?,?,?,?,?)', rows)
        db.execute('UPDATE Notes SET IsTrashed = 1 WHERE NoteId = 8')
        db.execute('INSERT INTO NoteTags VALUES (1, 1)')
        db.executemany('INSERT INTO NoteAnchorFacetReferences VALUES (?,?,?,?)', [
            (1, 0, 3, 'bible+esv.66.8.28-66.8.30'),
            (2, 0, 3, 'bible+esv.20.18.14'),
            (3, 0, 1, 'bible.1.3.6'),
            (4, 0, 3, 'bible+esv.64.3.16'),
            (5, 0, 2, 'dayofyear.1.3'),
            (6, 0, 3, 'bible+esv.20.18.14'),
            (7, 0, 3, 'bible+esv.61.6.33-61.7.2'),
            (8, 0, 3, 'bible+esv.64.1.1'),
        ])
        db.commit()
        db.close()
        lists = sqlite3.connect(self.logos / 'Documents' / 'PassageList' / 'PassageList.db')
        lists.execute('CREATE TABLE PassageLists (Id integer primary key, Title text, CompressedItems blob, IsDeleted bool default 0)')
        lists.execute('INSERT INTO PassageLists (Title, CompressedItems) VALUES (?, ?)',
                      ('Made-up list', passage_list([{'ref': 'bible+esv.20.31.10-20.31.31'}, {'ref': 'bible+esv.81.3.3'}])))
        lists.commit()
        lists.close()

    def tearDown(self):
        self.tmp.cleanup()

    def test_references_use_the_apps_book_names_and_split_at_chapters(self):
        self.assertEqual(li.passage('bible+esv.66.8.28-66.8.30'), ['Romans 8:28-30'])
        self.assertEqual(li.passage('bible+nasb95.87.3.18'), ['Revelation 3:18'])
        self.assertEqual(li.passage('bible.19.23.1'), ['Psalms 23:1'] if li.BOOKS[18] == 'Psalms' else [f'{li.BOOKS[18]} 23:1'])
        self.assertEqual(li.passage('bible+esv.61.6.33-61.7.2'), ['Matthew 6:33-999', 'Matthew 7:1-2'])
        self.assertEqual(li.passage('bible+esv.50.1.1'), [])  # the Apocrypha
        self.assertEqual(li.passage('dayofyear.1.3'), [])

    def test_rich_text_becomes_markdown(self):
        text = li.markdown('<Paragraph><Run FontBold="True" Text="Bold "/><Run FontItalic="True" Text="slanted"/></Paragraph>'
                           '<Paragraph><UriLink Uri="https://example.com"><Run Text="a site"/></UriLink>'
                           '<UriLink Uri="logosres:esv"><Run Text=" (ESV)"/></UriLink></Paragraph>')
        self.assertEqual(text, '**Bold** *slanted*\n[a site](https://example.com) (ESV)')

    def test_styles_map_to_colours_and_study_symbols(self):
        self.assertEqual(li.look('custom:BlueHighlighter'), ('blue', 'fill'))
        self.assertEqual(li.look('custom:PinkHighlighter'), ('rose', 'fill'))
        self.assertEqual(li.look('custom:Sin'), ('gold', 'study-sin'))
        self.assertEqual(li.look('custom:RedForeground'), ('red', 'text'))
        self.assertEqual(li.look('custom:Whole Bible Paul Tripp/Basic Yellow'), ('gold', 'fill'))
        self.assertEqual(li.look('none'), (None, ''))

    def test_a_logos_study_becomes_ops(self):
        ops, summary = li.build(self.logos)
        self.assertEqual(ops[0], {'op': 'notebook', 'name': 'Made-up notebook'})
        note = next(o for o in ops if o['op'] == 'addNote')
        self.assertEqual(note['passage'], 'Romans 8:28-30')
        self.assertEqual(note['notebook'], 'Made-up notebook')
        self.assertEqual(note['tags'], ['Sample tag'])
        self.assertTrue(note['body'].startswith('**Bold words** and plain ones.\nSee Rom 8:28'))
        self.assertTrue(note['body'].endswith('*From Logos, written 13 May 2025.*'))
        self.assertNotIn('highlight', note)  # a note's own style isn't a highlight
        highlights = [o for o in ops if o['op'] == 'highlight']
        self.assertEqual([(o['passage'], o['color'], o['style']) for o in highlights], [
            ('Genesis 3:6', 'gold', 'study-sin'),
            ('Proverbs 18:14', 'gray', 'fill'),  # the later of two highlights on one verse
            ('Matthew 6:33-999', 'red', 'text'),
            ('Matthew 7:1-2', 'red', 'text'),
        ])
        self.assertEqual(ops[-1], {'op': 'study', 'title': 'Made-up list', 'items': ['Proverbs 31:10-31', '1 Peter 3:3'],
                                   'introduction': 'From a passage list in Logos.'})
        self.assertEqual(summary['notes'], 1)
        self.assertEqual(summary['skipped']['empty note'], 1)
        self.assertEqual(summary['skipped']['not on Bible verses (a daily reading, a word or the Apocrypha)'], 1)
        self.assertNotIn('In the bin', json.dumps(ops))

    def test_studies_already_in_the_app_are_left_alone(self):
        ops, summary = li.build(self.logos, frozenset({'made-up list'}))
        self.assertFalse([o for o in ops if o['op'] == 'study'])
        self.assertEqual(summary['skipped']['passage list already a topic study'], 1)

    def test_logos_files_are_read_from_a_copy(self):
        before = (self.logos / 'NotesToolManager' / 'notestool.db').read_bytes()
        li.build(self.logos)
        self.assertEqual((self.logos / 'NotesToolManager' / 'notestool.db').read_bytes(), before)

    def test_an_unknown_passage_list_format_is_refused(self):
        with self.assertRaises(ValueError):
            li.parse_list(b'\x01abc')


if __name__ == '__main__':
    unittest.main()
