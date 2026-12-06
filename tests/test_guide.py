import io
import json
import sqlite3
import tempfile
import threading
import unittest
import urllib.request
import zipfile
from contextlib import redirect_stdout
from http.server import HTTPServer
from pathlib import Path
from unittest import mock
from server import guide, library, meaning, studies
from server.app import Handler
from server.store import connect, export_study, import_source, restore_study, save_note, write_archive
from test_crossrefs import CHAPTER, chapter_file
from test_library import NAVE, creeds_zip
from test_meaning import fake_embed

# Made-up chapters and notes; the topics and confessions are the made-up fixtures of test_library.
# Romans 8:15–17 here speak of adoption (in made-up words), so the stand-in model finds them.
WORDS = {15: 'Made up: adoption as sons, crying Abba.', 16: 'Made up: children by adoption.', 17: 'Made up: heirs by adoption.'}


def romans():
    lines = [f'Romans 8:{n} — {WORDS.get(n, f"Synthetic romans 8:{n} words.")} ^v{n}' for n in range(1, 40)]
    return CHAPTER.format(book='Romans', chapter=8, testament='NT', order=45, verses=39) + '\n'.join(lines) + '\n'


class GuideTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        (source / 'Rom 8.md').write_text(romans())
        (source / 'Mt 3.md').write_text(chapter_file('Matthew', 3, 17, 'NT', 40))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        folder = root / 'open'
        (folder / 'CCEL').mkdir(parents=True)
        (folder / 'Creeds').mkdir()
        (folder / 'CCEL/nave.xml').write_text(NAVE)
        creeds_zip(folder / 'Creeds/creeds.zip')
        self.folder = folder
        with redirect_stdout(io.StringIO()):
            library.load(self.home, folder)
        text = self.db.execute("SELECT text FROM verses WHERE book='Romans' AND chapter=8 AND verse=15").fetchone()[0]
        hash_ = self.db.execute("SELECT hash FROM chapters WHERE book='Romans' AND chapter=8").fetchone()[0]
        self.note = save_note(self.db, {'resource': 'NASB95', 'book': 'Romans', 'chapter': 8, 'start': 15, 'end': 15, 'source_hash': hash_,
                                        'start_offset': 0, 'end_offset': len(text), 'body': 'Adoption, adoption.'})
        self.patch = mock.patch.object(meaning, 'embed', side_effect=fake_embed)
        self.patch.start()
        meaning.index_verses(self.db, self.home, log=lambda line: None)
        meaning.index_library(self.home, log=lambda line: None)

    def tearDown(self):
        self.patch.stop()
        self.db.close()
        self.temp.cleanup()

    def test_guide_gathers_notes_passages_and_reasons(self):
        r = guide.guide(self.db, self.home, {'q': 'adoption'})
        self.assertTrue(r['meaning'] and r['verses_indexed'] and r['library_indexed'])
        self.assertEqual([n['id'] for n in r['notes']], [self.note['id']])
        self.assertEqual(r['notes'][0]['why'], 'meaning')
        first = r['passages'][0]
        # Romans 8:15–17 is close in meaning and listed by Nave's Adoption (8:15 and 8:16–17): one passage.
        self.assertEqual((first['book'], first['chapter'], first['start'], first['end']), ('Romans', 8, 15, 17))
        self.assertIsNotNone(first['closeness'])
        self.assertIn("Nave's: Adoption", [x['label'] for x in first['reasons']])
        self.assertEqual(r['topics'][0], {**r['topics'][0], 'name': 'Adoption', 'why': 'name', 'key': 'nave|Adoption'})
        self.assertIn('Spiritual', r['topics'][0]['headings'])

    def test_without_ollama_names_and_words_still_answer(self):
        with mock.patch.object(meaning, 'embed', side_effect=meaning.Unavailable('Ollama isn’t running on this Mac')):
            r = guide.guide(self.db, self.home, {'q': 'adoption'})
        self.assertFalse(r['meaning'])
        self.assertEqual(r['reason'], 'Ollama isn’t running on this Mac')
        self.assertEqual([t['name'] for t in r['topics']], ['Adoption'])
        # The topic's own passages stand in for meaning; no confession says “adoption” in so many words.
        self.assertEqual([p['label'] for p in r['passages']], ['Romans 8:15–17', 'Matthew 3:3'])
        self.assertEqual(r['confessions'], [])
        self.assertEqual(r['notes'][0]['why'], 'words')  # the note says “adoption”, so it is about the theme
        with mock.patch.object(meaning, 'embed', side_effect=meaning.Unavailable('off')):
            other = guide.guide(self.db, self.home, {'q': 'Abba father'})
        self.assertNotIn('words', [n['why'] for n in other['notes']])
        with self.assertRaises(ValueError):
            guide.guide(self.db, self.home, {'q': 'x'})
        self.assertIn('## Key passages', guide.markdown(r))

    def test_words_must_be_said_not_only_stemmed(self):
        db = sqlite3.connect(library.database(self.home))
        db.executemany('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,0)',
                       [('smith', 'Assur', 'Assur', 'Made up: a city.'), ('isbe', 'Hope', 'Hope', 'Made up: assurance of hope.')])
        db.execute("INSERT INTO articles_fts(articles_fts) VALUES('rebuild')")
        db.commit()
        db.close()
        lib = library.connect(self.home)
        try:
            titles = [a['title'] for a in guide.pick_articles(lib, self.home, 'assurance', [])]
        finally:
            lib.close()
        self.assertIn('Hope', titles)
        self.assertNotIn('Assur', titles)  # the stemmer makes "assurance" and Assur one word

    def study_items(self, r):
        p, t, c = r['passages'][0], r['topics'][0], r['confessions'][0] if r['confessions'] else None
        items = [{'kind': 'passage', 'locator': {k: p[k] for k in ['book', 'chapter', 'start', 'end']}, 'snapshot': {'label': p['label']}},
                 {'kind': 'note', 'locator': {'note_id': self.note['id']}, 'snapshot': {'label': 'Romans 8:15', 'body': 'Adoption: sons who cry Abba.'}},
                 {'kind': 'topic', 'locator': {'key': t['key']}, 'snapshot': {'name': t['name'], 'headings': t['headings']}}]
        return items

    def test_studies_save_edit_resolve_and_survive_a_library_rebuild(self):
        r = guide.guide(self.db, self.home, {'q': 'adoption'})
        made = studies.create(self.db, {'title': 'Adoption', 'query': 'adoption', 'introduction': 'Mine.', 'items': self.study_items(r)})
        self.assertEqual(made['items'], 3)
        s = studies.resolve(self.db, self.home, {'id': made['id']})
        self.assertEqual([i['kind'] for i in s['items']], ['passage', 'note', 'topic'])
        self.assertEqual(s['items'][0]['passage']['verses'][0]['text'], WORDS[15])
        self.assertFalse(s['items'][1]['note']['changed'])
        old_topic = s['items'][2]['id']
        # Reorder and take one out; a revised note is shown as it reads now, marked changed.
        items = [{'kind': i['kind'], 'locator': i['locator'], 'snapshot': i['snapshot']} for i in s['items']]
        studies.update(self.db, {'id': made['id'], 'title': 'Adoption as sons', 'items': [items[2], items[1]]})
        current = self.db.execute('SELECT revision FROM notes WHERE id=?', (self.note['id'],)).fetchone()[0]
        save_note(self.db, {'id': self.note['id'], 'base_revision': current, 'body': 'Revised.'})
        s = studies.resolve(self.db, self.home, {'id': made['id']})
        self.assertEqual((s['title'], [i['kind'] for i in s['items']]), ('Adoption as sons', ['topic', 'note']))
        self.assertTrue(s['items'][1]['note']['changed'])
        self.assertEqual(s['items'][1]['note']['body'], 'Revised.')
        # Rebuilding the library gives topics new row ids; the durable key still finds the topic.
        with redirect_stdout(io.StringIO()):
            library.load(self.home, self.folder)
        again = studies.resolve(self.db, self.home, {'id': made['id']})['items'][0]
        lib = library.connect(self.home)
        self.assertEqual(lib.execute('SELECT name FROM topics WHERE id=?', (again['id'],)).fetchone()[0], 'Adoption')
        lib.close()
        self.assertIsNotNone(old_topic)
        markdown = studies.markdown(studies.resolve(self.db, self.home, {'id': made['id']}))
        self.assertTrue(markdown.startswith('# Adoption as sons'))
        self.assertIn('Revised.', markdown)

    def test_studies_validate_remove_restore_and_round_trip(self):
        with self.assertRaises(ValueError):
            studies.create(self.db, {'title': 'x' * 121, 'items': []})
        with self.assertRaises(ValueError):
            studies.create(self.db, {'title': 'Bad', 'items': [{'kind': 'sermon', 'locator': {}, 'snapshot': {}}]})
        with self.assertRaises(ValueError):
            studies.create(self.db, {'title': 'Bad', 'items': [{'kind': 'passage', 'locator': {'book': 'Romans', 'chapter': 99, 'start': 1, 'end': 1},
                                                              'snapshot': {}}]})
        made = studies.create(self.db, {'title': 'Keep', 'query': 'adoption', 'items': self.study_items(guide.guide(self.db, self.home, {'q': 'adoption'}))})
        write_archive(self.db, self.home / 'Archive')
        self.assertTrue((self.home / 'Archive' / 'Topic studies' / 'Keep.md').exists())
        studies.remove(self.db, {'id': made['id']})
        self.assertEqual(studies.listing(self.db)['removed'][0]['id'], made['id'])
        write_archive(self.db, self.home / 'Archive')
        self.assertFalse((self.home / 'Archive' / 'Topic studies' / 'Keep.md').exists())
        studies.restore(self.db, {'id': made['id']})
        archive = export_study(self.db)
        self.assertEqual((archive['schema_version'], archive['topic_studies_version'], len(archive['topic_study_items'])), (8, 1, 3))
        # Restored into an empty store, the study comes back whole.
        other = Path(self.temp.name) / 'other'
        fresh = connect(other)
        source = Path(self.temp.name) / 'source'
        import_source(fresh, source)
        restore_study(fresh, json.loads(json.dumps(archive)))
        self.assertEqual([(s['title'], s['items']) for s in studies.listing(fresh)['studies']], [('Keep', 3)])
        self.assertEqual(fresh.execute('PRAGMA user_version').fetchone()[0], 9)
        fresh.close()

    def test_http(self):
        server = HTTPServer(('127.0.0.1', 0), Handler)
        server.data_home = self.home
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            base = f'http://127.0.0.1:{server.server_port}/api/'

            def call(path, data=None):
                request = urllib.request.Request(base + path, data=json.dumps(data).encode() if data is not None else None,
                                                 headers={'Content-Type': 'application/json', 'X-Words-Of-Life': '1'})
                with urllib.request.urlopen(request) as response:
                    return response.headers.get('Content-Type'), response.read()
            r = json.loads(call('topic-guide?q=adoption')[1])
            made = json.loads(call('topic-studies', {'title': 'Via HTTP', 'query': 'adoption', 'items': self.study_items(r)})[1])
            kind, body = call(f"topic-study.md?id={made['id']}")
            self.assertEqual(kind, 'text/markdown; charset=utf-8')
            self.assertTrue(body.decode().startswith('# Via HTTP'))
            self.assertEqual(json.loads(call('topic-studies')[1])['studies'][0]['title'], 'Via HTTP')
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


class StudyOutlineTests(unittest.TestCase):
    """A topic study's headings and Bible order in Markdown (lane w1-doctrine; the native app's
    TopicStudies+Outline.swift), on made-up items."""

    @staticmethod
    def passage(book, chapter, verse):
        return {'kind': 'passage', 'locator': {'book': book, 'chapter': chapter, 'start': verse, 'end': verse}, 'snapshot': {},
                'passage': {'label': f'{book} {chapter}:{verse}', 'verses': [{'verse': verse, 'text': 'Made-up words.'}]}}

    def test_bands_follow_the_canon(self):
        self.assertEqual([studies.band(b, c)[0] for b, c in [('Genesis', 3), ('Genesis', 9), ('Genesis', 15), ('Exodus', 20),
                                                              ('Psalms', 23), ('Jeremiah', 31), ('Matthew', 5)]],
                         ['creation', 'noah', 'abraham', 'moses', 'david', 'david', 'new'])
        self.assertIsNone(studies.band('Example', 1))

    def test_bible_order_and_headings_in_markdown(self):
        items = [self.passage('Romans', 3, 23), self.passage('Genesis', 15, 6),
                 {'kind': 'topic', 'locator': {'key': 'nave|GRACE'}, 'snapshot': {'name': 'Grace', 'source_name': "Nave's"}},
                 self.passage('Psalms', 32, 1)]
        study = {'title': 'Faith', 'query': 'faith', 'introduction': '', 'items': items, 'summary': 'Counted as righteousness.',
                 'headings': [{'id': 'h1', 'title': 'Before Christ', 'position': 1, 'items': [studies.item_key(items[1]), studies.item_key(items[3])],
                               'created_at': '2026-11-28T00:00:00Z', 'updated_at': '2026-11-28T00:00:00Z', 'removed_at': None}]}
        mine = studies.markdown(study)
        self.assertLess(mine.index('**Summary.**'), mine.index('### Romans 3:23'))
        self.assertLess(mine.index('### Romans 3:23'), mine.index('## Before Christ'), 'items under no heading first')
        self.assertLess(mine.index('### Genesis 15:6'), mine.index('### Psalms 32:1'))
        bible = studies.markdown(study, 'bible')
        order = [bible.index(t) for t in ['## The covenant with Abraham', '### Genesis 15:6', '## The covenant with David', '### Psalms 32:1',
                                          '## The new covenant', '### Romans 3:23', '## Not on one passage', '### Topic: Grace']]
        self.assertEqual(order, sorted(order))
        self.assertNotIn('Before Christ', bible, 'Bible order is a view without his headings')


if __name__ == '__main__':
    unittest.main()
