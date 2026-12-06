import unittest
from unittest import mock

from server import citations

Q = {'book': 'Romans', 'chapter': 8, 'start': 28, 'end': 28}


class GatheringTests(unittest.TestCase):
    """Everything on a passage (server/citations.py), from made-up answers of each source."""

    def gather(self):
        vault = {'groups': [{'id': 'mine', 'name': 'Your study notes', 'items': [
                     {'id': 7, 'kind': 'topic', 'collection': 'Topics', 'title': 'A Made-up Hub', 'date': None, 'label': 'Romans 8'}]},
                 {'id': 'book', 'name': 'Books', 'items': [
                     {'id': 8, 'kind': 'book', 'collection': 'A Made-up Devotional', 'title': 'Day 12', 'date': None, 'label': 'Romans 8:28'},
                     {'id': 9, 'kind': 'book', 'collection': 'A Made-up Devotional', 'title': 'Day 40', 'date': None, 'label': 'Romans 8:28'}]}]}
        listed = [{'book': 'made-up', 'title': 'A Made-up Institutes', 'author': 'A Reformer', 'total': 2,
                   'sections': [{'id': 3, 'title': 'Chapter 24', 'path': ['Book III'], 'para': 1, 'writer': None}]},
                  {'book': 'early-church-fathers', 'title': 'The Early Church Fathers', 'author': 'Many', 'total': 9, 'sections': []}]
        writers = [{'writer': 'A Made-up Bishop', 'total': 2, 'sections': [{'id': 11, 'title': 'Homily I', 'path': ['On Made-up Things'], 'para': 0}]},
                   {'writer': 'A Writer of Works', 'total': 1, 'sections': [{'id': 12, 'title': 'Letter 3', 'path': [], 'para': 0}]}]
        fathers = {'writers': [{'name': 'An Early Writer', 'n': 1, 'year': 180}, {'name': 'A Made-up Bishop', 'n': 3, 'year': 350}]}
        commentary = {'installed': True, 'commentaries': [
            {'id': 'henry', 'name': 'Made-up Henry', 'entries': [{'verse': 28, 'last': 28, 'text': 'x'}]},
            {'id': 'gill', 'name': 'Made-up Gill', 'entries': [{'verse': 20, 'last': 20, 'text': 'x', 'earlier': True}]}]}
        sermons = {'texts': [], 'texts_total': 0, 'expositions': [],
                   'quoting': [{'id': 5, 'title': 'A Made-up Sermon', 'label': 'No. 1', 'preached': '1860-01-01'}], 'quoting_total': 4}
        with mock.patch.object(citations.vault, 'installed', return_value=True), \
                mock.patch.object(citations.vault, 'for_passage', return_value=vault), \
                mock.patch.object(citations.books, 'installed', return_value=True), \
                mock.patch.object(citations.books, 'for_passage', return_value=listed), \
                mock.patch.object(citations.books, 'fathers', return_value=writers), \
                mock.patch.object(citations.library, 'installed', return_value=True), \
                mock.patch.object(citations.library, 'fathers', return_value=fathers), \
                mock.patch.object(citations.library, 'commentary', return_value=commentary), \
                mock.patch.object(citations.library, 'confessions_for', return_value={'items': [
                    {'creed': 'made-up', 'document': 'A Made-up Catechism', 'year': '1600', 'label': 'Q. 3', 'question': 'What?', 'title': '', 'ord': 3}]}), \
                mock.patch.object(citations.library, 'articles_for', return_value={'articles': []}), \
                mock.patch.object(citations.library, 'topics_for', return_value={'topics': [{'id': 4, 'source': 'nave', 'name': 'Made-up Love'}]}), \
                mock.patch.object(citations.sermons, 'installed', return_value=True), \
                mock.patch.object(citations.sermons, 'for_passage', return_value=sermons), \
                mock.patch.object(citations.sermons, 'add_to_commentary', side_effect=lambda r, *a: r), \
                mock.patch.object(citations, 'writer_years', return_value={'A Writer of Works': 400}), \
                mock.patch.object(citations, 'source_names', return_value={}):
            return citations.gather(None, '/nowhere', Q, 'Romans 8:28')

    def test_kinds_works_and_writers(self):
        groups = self.gather()
        # Lane reshelving: his own writing first (Mine); his vault's books join the books.
        self.assertEqual([g['id'] for g in groups], ['mine', 'books', 'fathers', 'commentaries', 'sermons', 'confessions', 'topics'])
        mine, books, fathers, commentaries, sermons = groups[:5]
        self.assertEqual([(e['name'], e['count'], e['byline']) for e in mine['entries']], [('Topic hub', 1, 'Mine')])
        # The Fathers are listed by writer, not as a classic book.
        self.assertEqual([e['name'] for e in books['entries']], ['A Made-up Devotional', 'A Made-up Institutes'])
        self.assertEqual(books['entries'][0]['items'][0]['open'], 'wol vault --doc 8')
        self.assertEqual(books['entries'][1]['items'][0], {'title': 'Chapter 24', 'detail': 'Book III', 'open': 'wol books --section 3'})
        # Oldest first; a writer's comments and his works together.
        self.assertEqual([(e['name'], e['count']) for e in fathers['entries']],
                         [('An Early Writer', 1), ('A Made-up Bishop', 5), ('A Writer of Works', 1)])
        self.assertEqual(fathers['entries'][1]['byline'], 'AD 350 · 3 comments on the verses · cited in 2 places in his works')
        self.assertEqual(fathers['entries'][1]['open'], 'wol fathers "Romans 8:28" --father "A Made-up Bishop"')
        self.assertEqual(fathers['entries'][2]['byline'], 'AD 400 · cited in 1 place in his works')
        self.assertIsNone(fathers['entries'][2]['open'])
        # A commentary with only its nearest note before the verse isn't on it.
        self.assertEqual([e['name'] for e in commentaries['entries']], ['Made-up Henry'])
        self.assertEqual(sermons['entries'][0]['count'], 4)
        self.assertEqual(groups[5]['entries'][0]['items'][0]['open'], 'wol creed made-up --item 3')
        self.assertEqual(groups[6]['entries'][0]['name'], 'Nave’s Topical Bible')

    def test_as_text(self):
        text = citations.as_text('Romans 8:28', self.gather())
        self.assertIn('A Made-up Bishop — AD 350 · 3 comments on the verses · cited in 2 places in his works [5]', text)
        self.assertIn('  Homily I — On Made-up Things  (wol books --section 11)', text)
        self.assertIn('Made-up Henry', text)
        self.assertEqual(citations.as_text('Genesis 50:1', []), 'Nothing in the library cites Genesis 50:1.')


if __name__ == '__main__':
    unittest.main()


class SpreadTests(unittest.TestCase):
    """Where the library cites a chapter or a book (citations.spread, `wol cited-in`), on a made-up
    books.sqlite3: a reference overlapping the chapter counts, clipped to it (Codex, round 1)."""

    def test_overlapping_references(self):
        import sqlite3 as sq
        import tempfile
        from pathlib import Path
        from server import citations as c
        with tempfile.TemporaryDirectory() as home:
            db = sq.connect(Path(home) / 'books.sqlite3')
            db.executescript('''CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT, author TEXT);
                CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT);
                CREATE TABLE section_refs(section INTEGER, book TEXT, start INTEGER, finish INTEGER, para INTEGER, note INTEGER);
                INSERT INTO books VALUES('made-up','A Made-up Book','Someone');
                INSERT INTO sections VALUES(1,'made-up'),(2,'made-up'),(3,'made-up'),(4,'made-up');
                INSERT INTO section_refs VALUES(1,'Isaiah',7001,9021,0,0),(2,'Isaiah',7020,8003,0,0),(3,'Isaiah',8001,8999,0,0),
                  (4,'Isaiah',8014,8014,0,0);''')
            db.commit()
            db.close()
            r = c.spread(home, 'Isaiah', 8)
            self.assertEqual(r['places'], 4)  # 7:1–9:21 and 7:20–8:3 are on chapter 8 too
            self.assertEqual(r['whole'], 2)   # 7:1–9:21 runs through it; 8 entire
            self.assertEqual(r['bars'], {1: 1, 2: 1, 3: 1, 14: 1})
            book = c.spread(home, 'Isaiah')
            self.assertEqual(book['bars'], {7: 2, 8: 4, 9: 1})  # every chapter a reference touches
            self.assertIn('A Made-up Book: 4 places', c.spread_text(r))
