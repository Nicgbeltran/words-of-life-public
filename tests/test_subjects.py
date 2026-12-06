"""The library's subjects (server/subjects.py, shared/subjects.json): the map is whole, its seeds
name topics, and the placing keeps a subject on an item only where its signals agree. Everything
here is made up; no model is called (the subjects' vectors are given)."""
import array
import json
import math
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from server import subjects


def unit(values):
    norm = math.sqrt(sum(v * v for v in values)) or 1.0
    return array.array('f', [v / norm for v in values])


class MapTests(unittest.TestCase):
    def test_the_map_is_whole(self):
        areas, subs = subjects.load_map()
        self.assertGreaterEqual(len(areas), 15)
        self.assertGreaterEqual(len(subs), 150)
        ids = {s['id'] for s in subs}
        self.assertEqual(len(ids), len(subs))
        self.assertTrue(all(s['about'] and s['words'] and s['words'][0] == s['name'].lower() for s in subs))
        self.assertTrue(all(r in ids for s in subs for r in s['related']))
        # Each area has subjects, and the words don't name the area's own (a subject named twice).
        self.assertTrue(all(any(s['area'] == a['id'] for s in subs) for a in areas))
        # "topic" stays a Nave's or Torrey's entry: no subject or area calls itself one.
        self.assertFalse(any('topic' in s['name'].lower() for s in subs))

    def test_names_compare_loosely(self):
        self.assertEqual(subjects.norm('Atonement, The'), subjects.norm('The atonement'))
        self.assertEqual(subjects.norm('Hell (Hades)'), 'hell')
        self.assertEqual(subjects.norm('Prayer, Answers To'), 'prayer answers to')

    def test_seeds_resolve_to_topics_and_their_verses(self):
        db = sqlite3.connect(':memory:')
        db.executescript('''CREATE TABLE topics(id INTEGER PRIMARY KEY, source TEXT, name TEXT, refs INTEGER);
            CREATE TABLE topic_refs(topic INTEGER, ord INTEGER, heading TEXT, level INTEGER, book TEXT, start INTEGER, finish INTEGER);''')
        db.executemany('INSERT INTO topics VALUES(?,?,?,?)', [(1, 'torrey', 'Atonement, The', 2), (2, 'nave', 'Atonement', 1),
                                                              (3, 'openbible', 'Atonement', 9)])
        db.executemany('INSERT INTO topic_refs VALUES(?,?,?,?,?,?,?)', [(1, 0, '', 0, 'Romans', 3025, 3026), (2, 0, '', 0, 'Romans', 3025, 3025),
                                                                         (2, 1, '', 0, 'Leviticus', 16001, 16999)])
        subs = [{'id': 'atonement', 'seeds': ['The atonement', 'Nothing of the kind'], 'books': ['Hebrews']}]
        found, unmatched = subjects.seed_topics(db, subs)
        self.assertEqual([t[0] for t in found['atonement']], [1, 2])  # Torrey's first; OpenBible never seeds
        self.assertEqual(unmatched, [('atonement', 'Nothing of the kind')])
        anchored = subjects.anchors(db, found, subjects=subs)['atonement']
        self.assertEqual(anchored[('Romans', 3025)], 2)  # in both topics
        self.assertEqual(anchored[('Romans', 3026)], 1)
        self.assertNotIn(('Leviticus', 16002), anchored)  # a whole chapter counts where it starts
        self.assertIn(('Leviticus', 16001), anchored)
        self.assertEqual(anchored[('Hebrews', None)], 1)
        db.close()

    def test_a_reference_isnt_a_word(self):
        self.assertNotIn('peter', subjects.tokens('As 1 Peter 2:9 says, and Rom. viii. 28', references=True))
        self.assertIn('peter', subjects.tokens('Simon Peter went out', references=True))

    def test_front_matter_is_left_out(self):
        for title in ('Title page', 'Preface', 'To the reader', 'Attestation by a made-up man', 'Prefatory note'):
            self.assertTrue(subjects.FRONT.match(title), title)
        self.assertFalse(subjects.FRONT.match('Of prayer'))


class PlacingTests(unittest.TestCase):
    """Three made-up subjects and items whose meaning, words and verses agree or don't."""

    SUBJECTS = [
        {'id': 'prayer', 'name': 'Prayer', 'about': 'Praying.', 'words': ['prayer', 'praying', 'supplication'], 'seeds': [],
         'related': [], 'area': 'devotion', 'ord': 0},
        {'id': 'giving', 'name': 'Giving', 'about': 'Giving.', 'words': ['giving', 'liberality'], 'seeds': [], 'related': ['prayer'],
         'area': 'daily', 'ord': 1},
        {'id': 'angels', 'name': 'Angels', 'about': 'Angels.', 'words': ['angels', 'cherubim'], 'seeds': [], 'related': [],
         'area': 'man', 'ord': 2},
    ]
    AREAS = [{'id': 'devotion', 'name': 'Devotion', 'about': '', 'ord': 0}, {'id': 'daily', 'name': 'Daily', 'about': '', 'ord': 1},
             {'id': 'man', 'name': 'Man', 'about': '', 'ord': 2}]
    VECTORS = [unit([1, 0, 0, 0]), unit([0, 1, 0, 0]), unit([0, 0, 1, 0])]

    def items(self):
        out = []
        import random
        rng = random.Random(3)
        filler = ' '.join(['made up words of no subject'] * 60)
        # Forty items about nothing in particular, each a little like everything, so each
        # subject's usual is low and spread as a library's is.
        for n in range(40):
            out.append(subjects.Item('section', f'filler|{n}', 'book:filler', f'Part {n}', filler, [],
                                     unit([rng.uniform(0, 0.4), rng.uniform(0, 0.4), rng.uniform(0, 0.4), 1])))
        # About prayer in meaning and words: kept.
        out.append(subjects.Item('section', 'prayer-book|1', 'book:prayer-book', 'Of prayer', 'prayer praying prayer ' + filler,
                                 [('Matthew', 6009)], unit([1, 0.05, 0, 0.1])))
        # Close to giving in meaning only, weakly: left out.
        out.append(subjects.Item('section', 'prayer-book|2', 'book:prayer-book', 'A chapter', filler, [], unit([0.1, 0.35, 0, 1])))
        # Angels by words and verses, and meaning: kept.
        out.append(subjects.Item('sermon', '7', 'sermons:spurgeon', 'The angels', 'angels cherubim angels ' + filler,
                                 [('Hebrews', 1014)], unit([0, 0, 1, 0.2])))
        return out

    def test_signals_must_agree(self):
        items = self.items()
        anchored = {'prayer': {('Matthew', 6009): 1}, 'giving': {}, 'angels': {('Hebrews', 1014): 1}}
        sig = subjects.signals(items, self.SUBJECTS, anchored, self.VECTORS, log=lambda *_: None)
        placed = subjects.place(items, sig)
        on = {(items[k].key, self.SUBJECTS[j]['id']) for k, j, _, _ in placed}
        self.assertIn(('prayer-book|1', 'prayer'), on)
        self.assertIn(('7', 'angels'), on)
        self.assertNotIn(('prayer-book|2', 'giving'), on)
        self.assertFalse(any(key.startswith('filler') for key, _ in on))

    def test_the_file_written(self):
        items = self.items()
        anchored = {'prayer': {('Matthew', 6009): 1}, 'giving': {}, 'angels': {('Hebrews', 1014): 1}}
        sig = subjects.signals(items, self.SUBJECTS, anchored, self.VECTORS, log=lambda *_: None)
        placed = subjects.place(items, sig)
        with tempfile.TemporaryDirectory() as home:
            counts = subjects.write(home, self.AREAS, [dict(s, words=[s['name'].lower()] + s['words']) for s in self.SUBJECTS],
                                    anchored, items, placed, log=lambda *_: None)
            self.assertEqual(counts['subjects'], 3)
            db = subjects.connect(home)
            works = {r['work']: r['subject'] for r in db.execute('SELECT work,subject FROM work_subjects WHERE rank=0')}
            self.assertEqual(works.get('book:prayer-book'), 'prayer')
            self.assertEqual(works.get('sermons:spurgeon'), 'angels')
            self.assertEqual(db.execute("SELECT kind FROM placed WHERE subject='angels'").fetchone()[0], 'sermon')
            links = [r[0] for r in db.execute("SELECT other FROM subject_links WHERE subject='giving' ORDER BY ord")]
            self.assertEqual(links[0], 'prayer')  # the map's own neighbour first
            self.assertEqual(db.execute("SELECT refs FROM subject_bible WHERE subject='angels' AND book='Hebrews'").fetchone()[0], 1)
            db.close()
            # wol subjects: the list, one subject (by a word it goes by), a work's.
            self.assertIn('Prayer', subjects.as_text({'mode': 'list', 'areas': subjects.listing(home)}))
            found = subjects.report(home, 'supplication')
            self.assertEqual(found['id'], 'prayer')
            text = subjects.as_text({'mode': 'subject', 'subject': found})
            self.assertIn('Sections on it', text)
            self.assertIn('book:prayer-book', text)
            self.assertIsNone(subjects.report(home, 'nothing of the kind'))
            self.assertIn('Angels', subjects.as_text({'mode': 'work', 'work': 'sermons:spurgeon',
                                                      'subjects': subjects.of_work(home, 'sermons:spurgeon')}))

    def test_build_reads_and_writes_with_given_vectors(self):
        """build() end to end on a made-up library, books, meaning and subjects map."""
        with tempfile.TemporaryDirectory() as home:
            lib = sqlite3.connect(Path(home) / 'library.sqlite3')
            lib.executescript('''CREATE TABLE topics(id INTEGER PRIMARY KEY, source TEXT, name TEXT, refs INTEGER);
                CREATE TABLE topic_refs(topic INTEGER, ord INTEGER, heading TEXT, level INTEGER, book TEXT, start INTEGER, finish INTEGER);''')
            lib.close()
            mapfile = Path(home) / 'subjects.json'
            mapfile.write_text(json.dumps({'version': 1, 'note': '', 'areas': [
                {'id': a['id'], 'name': a['name'], 'about': a['about'], 'subjects': [
                    {k: v for k, v in s.items() if k not in ('area', 'ord')} for s in self.SUBJECTS if s['area'] == a['id']]}
                for a in self.AREAS]}))
            with mock.patch.object(subjects, 'MAP', mapfile), \
                    mock.patch.object(subjects, 'gather', lambda home, log=print: self.items()), \
                    mock.patch.object(subjects, 'subject_vectors', lambda subs: self.VECTORS):
                counts = subjects.build(home, log=lambda *_: None)
            self.assertGreaterEqual(counts['placed'], 2)
            self.assertTrue(subjects.installed(home))


if __name__ == '__main__':
    unittest.main()
