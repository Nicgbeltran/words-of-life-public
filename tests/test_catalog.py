"""The Library's catalog (lane Lib, server/catalog.py): the traditions file the Mac app bundles is
well formed, and `wol library` lists every work in its nine kinds with Reading or Finished. The
reference files here are made up: titles and ids only, no book's text."""
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from server import booknotes, catalog, cli


def made_up_home(root):
    """Reference files with a few made-up rows of each kind (metadata only)."""
    db = sqlite3.connect(root / 'library.sqlite3')
    db.executescript("""
        CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
        CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
        CREATE TABLE creeds(id TEXT PRIMARY KEY, title TEXT, year TEXT, format TEXT, authors TEXT, items INTEGER);
        INSERT INTO sources VALUES
          ('darby', 'commentary', 'Darby''s Synopsis', 'Darby', '', 1, 0),
          ('geneva-notes', 'commentary', 'Geneva Bible notes (1599)', 'Geneva', '', 1, 1),
          ('family-notes', 'commentary', 'Family Bible Notes', 'Family Notes', '', 1, 2),
          ('KJV', 'translation', 'King James Version', 'KJV', '', 1, 0),
          ('YLT', 'translation', 'Young''s Literal Translation', 'YLT', '', 1, 1),
          ('vine', 'dictionary', 'Vine''s Expository Dictionary', 'Vine', '', 1, 0),
          ('creeds', 'creeds', 'Creeds, confessions and catechisms', 'Confessions', '', 1, 0),
          ('spurgeon', 'devotional', 'Spurgeon''s Morning and Evening', 'Spurgeon', '', 1, 0),
          ('dore', 'pictures', 'Doré''s Bible woodcuts', 'Doré', '', 1, 0),
          ('made-up-kind', 'not-a-kind', 'A made-up source', 'Made up', '', 1, 0);
        INSERT INTO source_groups VALUES ('darby', 'Brethren and dispensational', 0), ('geneva-notes', 'Study notes', 1);
        INSERT INTO creeds VALUES ('nicene_creed', 'Nicene Creed', '381', 'Creed', '', 1),
          ('waldensian_confession', 'Waldensian Confession', '1120', 'Canon', '', 14),
          ('made_up_1650', 'A Made-up Catechism', '1650', 'Catechism', 'A, B, C, D', 3);
    """)
    db.close()
    db = sqlite3.connect(root / 'books.sqlite3')
    db.executescript("""
        CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
          grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL, words INTEGER NOT NULL,
          refs INTEGER NOT NULL);
        INSERT INTO books VALUES
          ('institutes', 'Institutes of the Christian Religion', 'John Calvin', '1559 (a translation, 1845)', 'Theology', '', 0, 1, 1, 1),
          ('mortification-of-sin', 'The Mortification of Sin', 'John Owen', '1656', 'The Christian life', '', 1, 1, 1, 1),
          ('early-church-fathers', 'The Early Church Fathers', 'Ante-Nicene and Nicene and Post-Nicene Fathers',
           '1885–1900 (the American edition)', 'History and the fathers', '', 2, 1, 1, 1),
          ('philo', 'The Works of Philo Judaeus', 'Philo of Alexandria', 'c. 20 BC–AD 50', 'Background', '', 3, 1, 1, 1),
          ('mere-christianity', 'Mere Christianity', 'C. S. Lewis', '1952', 'Theology', '', 4, 1, 1, 1);
    """)
    db.close()
    db = sqlite3.connect(root / 'vault.sqlite3')
    db.executescript("""
        CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT, kind TEXT, grp TEXT, collection TEXT, title TEXT,
          author TEXT, date TEXT, words INTEGER, ord INTEGER DEFAULT 0);
        INSERT INTO documents(path, kind, grp, collection, title, author, date, words) VALUES
          ('a.md', 'book', '', 'Desiring God (Piper)', 'Chapter 1', 'John Piper', NULL, 10),
          ('b.md', 'book', '', 'Mere Christianity (Lewis)', 'Book 1', 'C. S. Lewis', NULL, 10),
          ('c.md', 'sermon', '', 'Gospel in Life', 'A made-up sermon – Tim Keller [Sermon]', NULL, '2015-08-10', 10),
          ('d.md', 'sermon', '', 'Gospel in Life', 'Another made-up sermon', NULL, '2026-07-25', 10),
          ('e.md', 'note', 'mine', 'Verse note', 'My verse note', NULL, '2026-07-01', 10);
    """)
    db.close()
    db = sqlite3.connect(root / 'sermons.sqlite3')
    db.executescript("CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT, title TEXT, preached TEXT, published TEXT);"
                     "INSERT INTO sermons(number, suffix, title, preached) VALUES (1, '', 'One', '1855-01-07'), (2, '', 'Two', '1855-01-14');")
    db.close()
    db = sqlite3.connect(root / 'facsimiles.sqlite3')
    db.executescript("""CREATE TABLE facsimiles(id TEXT PRIMARY KEY, ord INTEGER, title TEXT, author TEXT, edition TEXT, pages INTEGER);
        INSERT INTO facsimiles VALUES ('trench-synonyms', 0, 'Synonyms of the New Testament', 'Richard Chenevix Trench', '1857', 1);""")
    db.close()


class TraditionsFileTests(unittest.TestCase):
    """shared/library-traditions.json, which the Mac app bundles (native/project.yml)."""

    def setUp(self):
        self.data = json.loads(catalog.OUT.read_text())

    def test_the_file_is_well_formed(self):
        self.assertEqual(self.data['version'], 1)
        self.assertEqual([(t['id'], t['name']) for t in self.data['traditions']],
                         [('fathers', 'Church fathers'), ('reformation', 'Reformation'), ('puritans', 'Puritans'),
                          ('c18-19', '18th–19th century'), ('brethren', 'Brethren and dispensational'),
                          ('modern', '20th century and today')])
        ids = {t['id'] for t in self.data['traditions']}
        self.assertTrue(self.data['works'])
        for key, work in self.data['works'].items():
            self.assertTrue(key.startswith(catalog.PREFIXES) and key.split(':', 1)[1], key)
            self.assertIn(work['tradition'], ids, key)
            self.assertLessEqual(set(work), {'tradition', 'when'}, key)
            if 'when' in work:
                self.assertTrue(isinstance(work['when'], str) and work['when'].strip(), key)
        for author, tradition in self.data['authors'].items():
            self.assertIn(tradition, ids, author)

    def test_writers_found_inside_another_name_agree(self):
        """The app finds a writer by a name in the table that his contains ("Lewis" in "C. S. Lewis"),
        taking whichever it meets first: names inside one another must agree."""
        authors = self.data['authors']
        for a in authors:
            for b in authors:
                if a != b and len(a) > 3 and a.casefold() in b.casefold():
                    self.assertEqual(authors[a], authors[b], f'{a} / {b}')

    def test_the_file_was_written_from_the_hand_tables(self):
        """Every commentary and confession placed by hand is in the file (python3 -m server.catalog
        writes it again after a change to the tables)."""
        works = self.data['works']
        for cid, (_author, tradition, when) in catalog.COMMENTARIES.items():
            if tradition:
                self.assertEqual(works.get('commentary:' + cid, {}).get('tradition'), tradition, cid)
                self.assertEqual(works['commentary:' + cid].get('when', ''), when, cid)
            else:
                self.assertNotIn('commentary:' + cid, works)
        for creed, tradition in catalog.CREEDS.items():
            self.assertEqual(works.get('creed:' + creed, {}).get('tradition'), tradition, creed)
        self.assertEqual(works['commentary:darby'], {'tradition': 'brethren', 'when': '1857–1867'})
        self.assertEqual(works['commentary:geneva-notes'], {'tradition': 'reformation', 'when': '1599'})
        self.assertEqual(works['sermons:spurgeon']['tradition'], 'c18-19')


class CatalogTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        made_up_home(self.root)

    def tearDown(self):
        self.temp.cleanup()

    def test_build_places_by_hand_and_leaves_out_what_it_cannot(self):
        works = catalog.build(self.root)['works']
        self.assertEqual(works['commentary:darby'], {'tradition': 'brethren', 'when': '1857–1867'})
        self.assertEqual(works['commentary:geneva-notes'], {'tradition': 'reformation', 'when': '1599'})
        self.assertNotIn('commentary:family-notes', works)  # its writer isn't named
        self.assertEqual(works['book:institutes'], {'tradition': 'reformation', 'when': '1559'})  # the translation's date dropped
        self.assertEqual(works['book:mortification-of-sin'], {'tradition': 'puritans', 'when': '1656'})
        self.assertEqual(works['book:early-church-fathers'], {'tradition': 'fathers'})  # an edition's date isn't when written
        self.assertNotIn('book:philo', works)
        self.assertEqual(works['vault:Desiring God (Piper)'], {'tradition': 'modern'})
        self.assertEqual(works['vault:Gospel in Life'], {'tradition': 'modern', 'when': '2015–2026'})
        self.assertEqual(works['sermons:spurgeon'], {'tradition': 'c18-19', 'when': '1855–1917'})
        self.assertEqual(works['creed:nicene_creed'], {'tradition': 'fathers', 'when': '381'})
        self.assertNotIn('creed:waldensian_confession', works)
        self.assertEqual(works['source:vine'], {'tradition': 'brethren'})
        self.assertNotIn('source:KJV', works)
        self.assertEqual(works['facsimile:trench-synonyms'], {'tradition': 'c18-19', 'when': '1857'})
        found = catalog.check(self.root)
        self.assertIn('book:philo', {w['key'] for w in found['unplaced']})
        self.assertIn('Philo of Alexandria', found['unknown_authors'])
        out = self.root / 'traditions.json'
        catalog.write(self.root, out)
        self.assertEqual(json.loads(out.read_text())['works']['commentary:darby']['tradition'], 'brethren')

    def write_places(self, places):
        (self.root / booknotes.FILE).write_text(json.dumps({'version': 1, 'places': places}))

    def test_books_the_person_added_are_listed_and_a_copy_is_an_edition(self):
        # Lane own-books: server/native.py writes own_books.json (names and ids only).
        institutes = next(w for w in catalog.works(self.root) if w['id'] == 'book:institutes')
        (self.root / 'own_books.json').write_text(json.dumps([
            {'id': 'own-1111111111111111', 'title': 'My Notes on Grace', 'author': 'A. Writer', 'deleted_at': None},
            {'id': 'own-2222222222222222', 'title': institutes['title'], 'author': institutes['author'], 'deleted_at': None},
            {'id': 'own-3333333333333333', 'title': 'In Trash', 'author': 'Someone', 'deleted_at': '2026-11-29T10:00:00Z'},
        ]))
        found = {w['id']: w for w in catalog.works(self.root)}
        self.assertEqual((found['book:own-1111111111111111']['kind'], found['book:own-1111111111111111']['added_by_me']), ('Books', True))
        self.assertNotIn('book:own-2222222222222222', found, 'a copy of a listed work is one of its editions')
        self.assertIn('book:own-2222222222222222', found['book:institutes']['editions'])
        self.assertNotIn('book:own-3333333333333333', found, 'a book in Trash is not listed')

    def test_every_work_in_its_kind_with_reading_and_finished(self):
        self.write_places([
            # Finished, then a later scroll on another copy: still Finished (the archive's row
            # carries the latest Finished across the copies).
            {'book': 'commentary:darby', 'key': 'Romans', 'number': 8, 'paragraph': 1, 'title': 'Romans 8',
             'updated_at': '2026-10-17T10:00:00.000Z', 'finished_at': '2026-10-17T09:00:00.000Z', 'reopened_at': None},
            # Finished, then taken up again: Reading.
            {'book': 'book:institutes', 'key': 'institutes', 'number': 2, 'paragraph': 3, 'title': 'Book 1, Chapter 2',
             'updated_at': '2026-10-18T10:00:00.000Z', 'finished_at': '2026-10-16T09:00:00Z', 'reopened_at': '2026-10-18T10:00:00Z'},
            # An archive from before Finished: Reading.
            {'book': 'vault:Desiring God (Piper)', 'key': 'a.md', 'number': 1, 'paragraph': 1, 'title': 'Chapter 1',
             'updated_at': '2026-10-01T10:00:00.000Z'},
            # Where he is in a sermon source: that sermon is Reading (lane sermon-items).
            {'book': 'vault:Gospel in Life', 'key': 'd.md', 'number': 1, 'paragraph': 1, 'title': 'Another made-up sermon',
             'updated_at': '2026-10-02T10:00:00.000Z'},
            # One sermon Finished on its own row; another taken up again, which is neither Finished nor Reading.
            {'book': 'preached:sermons:spurgeon#1', 'key': 'spurgeon', 'number': 1, 'paragraph': 1, 'title': 'One',
             'updated_at': '2026-10-03T10:00:00.000Z', 'finished_at': '2026-10-03T10:00:00Z'},
            {'book': 'preached:sermons:spurgeon#2', 'key': 'spurgeon', 'number': 2, 'paragraph': 1, 'title': 'Two',
             'updated_at': '2026-10-04T10:00:00.000Z', 'finished_at': '2026-10-03T10:00:00Z', 'reopened_at': '2026-10-04T10:00:00Z'},
        ])
        found = {w['id']: w for w in catalog.works(self.root, booknotes.places(self.root))}
        kinds = {key: w['kind'] for key, w in found.items()}
        self.assertEqual(kinds, {
            'commentary:darby': 'Commentaries', 'commentary:geneva-notes': 'Study Bibles', 'commentary:family-notes': 'Commentaries',
            'source:KJV': 'Bibles', 'source:YLT': 'Bibles', 'source:vine': 'Reference',
            'source:spurgeon': 'Devotionals', 'source:dore': 'Reference',
            'book:institutes': 'Books', 'book:mortification-of-sin': 'Books', 'book:early-church-fathers': 'Books',
            'book:philo': 'Books', 'book:mere-christianity': 'Books', 'vault:Desiring God (Piper)': 'Books',
            # Each sermon its own work (lane sermon-items), not its collection.
            'preached:vault:Gospel in Life#c.md': 'Sermons', 'preached:vault:Gospel in Life#d.md': 'Sermons',
            'preached:sermons:spurgeon#1': 'Sermons', 'preached:sermons:spurgeon#2': 'Sermons', 'mine:5': 'Mine',
            'creed:nicene_creed': 'Confessions', 'creed:waldensian_confession': 'Confessions', 'creed:made_up_1650': 'Confessions',
            'facsimile:trench-synonyms': 'Books'})
        # His vault's books by the writer's full name (shared/library-kinds.json's names), not the folder's.
        self.assertEqual(found['vault:Desiring God (Piper)']['author'], 'John Piper')
        self.assertEqual((found['mine:5']['title'], found['mine:5']['tradition']), ('My verse note', None))
        # Mere Christianity is a classic book and in his vault: listed once.
        self.assertEqual(found['book:mere-christianity']['also_in_vault'], 'vault:Mere Christianity (Lewis)')
        self.assertEqual((found['commentary:darby']['status'], found['commentary:darby']['tradition_name']),
                         ('Finished', 'Brethren and dispensational'))
        self.assertEqual((found['book:institutes']['status'], found['book:institutes']['page']), ('Reading', 'Book 1, Chapter 2'))
        self.assertEqual(found['vault:Desiring God (Piper)']['status'], 'Reading')
        self.assertIsNone(found['book:mortification-of-sin']['status'])
        self.assertNotIn('status', found['source:KJV'])  # not read in the reader
        self.assertIsNone(found['book:philo']['tradition'])
        self.assertEqual(found['creed:made_up_1650']['tradition'], 'puritans')  # by its year, as the app places it
        self.assertEqual(found['creed:made_up_1650']['author'], 'A, B and others')
        self.assertIsNone(found['creed:waldensian_confession']['tradition'])
        # A sermon: its own title (the feed's tail left out), its preacher spelled once and given to its
        # source's unnamed sermons, Reading where the source's place is, Finished on its own row only.
        keller = found['preached:vault:Gospel in Life#c.md']
        self.assertEqual((keller['title'], keller['author'], keller['from']), ('A made-up sermon', 'Timothy Keller', 'Gospel in Life'))
        self.assertEqual(found['preached:vault:Gospel in Life#d.md']['author'], 'Timothy Keller')
        self.assertEqual(found['preached:vault:Gospel in Life#d.md']['status'], 'Reading')
        self.assertIsNone(keller['status'])
        self.assertEqual(found['preached:sermons:spurgeon#1']['status'], 'Finished')
        self.assertIsNone(found['preached:sermons:spurgeon#2']['status'], 'taken up again: not Reading either')
        self.assertEqual(found['preached:sermons:spurgeon#1']['title'], 'One (No. 1)')
        # The reading list never shows a sermon's own row as a place he's reading.
        self.assertEqual([p['resource'] for p in booknotes.places(self.root) if p['resource'].startswith('preached:')],
                         ['preached:sermons:spurgeon#1'])

        run, show = cli.COMMANDS['library']
        result = run(None, SimpleNamespace(kind=None, tradition=None, status='finished', search=None), self.root)
        self.assertEqual([w['id'] for g in result['kinds'] for w in g['works']], ['commentary:darby', 'preached:sermons:spurgeon#1'])
        self.assertIn('Finished', show(result, None))
        result = run(None, SimpleNamespace(kind='commentaries', tradition='brethren', status=None, search=None), self.root)
        self.assertEqual([(g['kind'], [w['id'] for w in g['works']]) for g in result['kinds']], [('Commentaries', ['commentary:darby'])])
        result = run(None, SimpleNamespace(kind='study', tradition=None, status=None, search=None), self.root)
        self.assertEqual([w['id'] for g in result['kinds'] for w in g['works']], ['commentary:geneva-notes'])
        result = run(None, SimpleNamespace(kind=None, tradition=None, status='not-started', search='owen'), self.root)
        self.assertEqual([w['id'] for g in result['kinds'] for w in g['works']], ['book:mortification-of-sin'])
        with self.assertRaises(cli.Problem):
            run(None, SimpleNamespace(kind='scrolls', tradition=None, status=None, search=None), self.root)
        # Sermons counted by source; --from lists one source's.
        result = run(None, SimpleNamespace(kind='sermons', tradition=None, status=None, search=None), self.root)
        self.assertEqual([(w['id'], w['sermons']) for g in result['kinds'] for w in g['works']],
                         [('from:Gospel in Life', 2), ('from:Spurgeon’s sermons', 2)])
        self.assertIn('2 sermons (--from "Gospel in Life" lists them)', show(result, None))
        result = run(None, SimpleNamespace(kind=None, tradition=None, status=None, search=None, source='gospel'), self.root)
        self.assertEqual([w['id'] for g in result['kinds'] for w in g['works']],
                         ['preached:vault:Gospel in Life#d.md', 'preached:vault:Gospel in Life#c.md'])
        # And for Claude, as the MCP tool list_library.
        from server import mcp
        answer = mcp.call_tool(self.root, 'list_library', {'status': 'reading'})
        self.assertFalse(answer['isError'], answer)
        self.assertEqual({w['id'] for g in answer['structuredContent']['kinds'] for w in g['works']},
                         {'book:institutes', 'vault:Desiring God (Piper)', 'preached:vault:Gospel in Life#d.md'})
        self.assertTrue(mcp.TOOLS['list_library'][3]['readOnlyHint'])

    def test_kinds_names_and_editions_from_the_kinds_file(self):
        """shared/library-kinds.json (lane reshelving): a work moved to its own kind, a short name made
        full, and a work that exists twice listed once with its other copy as an edition."""
        path = self.root / 'kinds.json'
        path.write_text(json.dumps({'kinds': {'book:institutes': 'lives', 'book:nowhere': 'hymns', 'book:philo': 'nonsense'},
                                    'authors': {'book:mortification-of-sin': 'John Owen (abridged)'},
                                    'names': {'Piper': 'Johnny Piper'},
                                    'editions': [['source:spurgeon', 'book:mortification-of-sin'], ['source:missing', 'book:philo']]}))
        found = {w['id']: w for w in catalog.works(self.root, [], kinds_path=path)}
        self.assertEqual(found['book:institutes']['kind'], 'Lives and letters')
        self.assertEqual(found['book:philo']['kind'], 'Books', 'an unknown kind name changes nothing')
        self.assertEqual(found['vault:Desiring God (Piper)']['author'], 'Johnny Piper')
        self.assertNotIn('book:mortification-of-sin', found, 'folded into the work it is a copy of')
        self.assertEqual(found['source:spurgeon']['editions'], ['book:mortification-of-sin'])
        self.assertIn('book:philo', found, 'a group whose work is missing folds nothing')
        self.assertEqual(catalog.KINDS, ['Bibles', 'Study Bibles', 'Commentaries', 'Reference', 'Books', 'Lives and letters',
                                         'Sermons', 'Devotionals', 'Confessions', 'Hymns', 'Mine'])

    def test_the_shared_kinds_file_names_real_kinds(self):
        """Every kind in shared/library-kinds.json is one the app knows, and every edition group is two keys or more."""
        data = json.loads(catalog.KINDS_FILE.read_text())
        self.assertFalse(set(data['kinds'].values()) - set(catalog.KIND_KEYS))
        self.assertTrue(all(len(g) > 1 for g in data['editions']))
        self.assertTrue(all(' ' in full for full in data['names'].values()), 'a full name, not another surname')

    def test_finished_is_the_latest_of_finished_and_reopened(self):
        """The Mac app's rule (StudyActions.isFinished), on an archive's row."""
        self.assertFalse(booknotes.is_finished({}))
        self.assertTrue(booknotes.is_finished({'finished_at': '2026-10-17T09:00:00.000Z', 'reopened_at': None}))
        self.assertFalse(booknotes.is_finished({'finished_at': '2026-10-17T09:00:00.000Z', 'reopened_at': '2026-10-17T09:00:00Z'}))
        self.assertTrue(booknotes.is_finished({'finished_at': '2026-10-18T09:00:00Z', 'reopened_at': '2026-10-17T09:00:00.500Z'}))
        # A stale Finished from another copy, older than the reopening, doesn't count.
        self.assertFalse(booknotes.is_finished({'finished_at': '2026-10-17T09:00:00Z', 'reopened_at': '2026-10-18T09:00:00Z'}))


if __name__ == '__main__':
    unittest.main()
