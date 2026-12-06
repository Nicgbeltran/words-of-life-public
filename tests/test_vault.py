import json
import os
import sqlite3
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.parse
import urllib.request
from http.server import HTTPServer
from pathlib import Path

from server import vault
from server.app import Handler
from server.store import connect, import_source
from test_crossrefs import chapter_file

# A made-up vault laid out like the real one; none of the text is anyone's sermon, book or note.
SERMON = '''---
title: "Made-up Sermon on Romans 8 \\u2013 Nobody [Sermon]"
channel: "Made-up Channel"
date: 2020-01-02
duration: 10:00
url: https://www.youtube.com/watch?v=abc
topics: ["Hope", "Suffering"]
type: video-transcript
---
# Made-up Sermon on Romans 8 – Nobody [Sermon]

## Scripture referenced (auto-detected)

- [[Romans 08#^v28|Romans 8:28]] (at [1:05](https://www.youtube.com/watch?v=abc&t=65))
- [[Psalms 023|Psalm 23]] (at [0:00](https://www.youtube.com/watch?v=abc&t=0))

## Transcript

[**0:00**](https://www.youtube.com/watch?v=abc&t=0) made up opening words about the shepherd

[**1:00**](https://www.youtube.com/watch?v=abc&t=60) made up words about all things working together

[**2:00**](https://www.youtube.com/watch?v=abc&t=120) made up closing words, Romans 9:1 said aloud
'''
RESEARCH = '''---
type: research
title: "Made-up research on hope"
topics: ["Hope"]
---
# Made-up research on hope

> ![[Romans 08#^v28]]

Made-up claim. See Galatians 3:26 and Ps. 23:1–2, and [[Romans 08#^v1|Romans 8:1–4]] for more.
It is 5:30 in the afternoon, which is no reference.

- [[Hope]] made-up link to the topic hub
- ![[07 Notebooks/Studies/scans/canvas.png]]
'''
TOPIC = '''---
type: topic
title: "Hope"
---
# Hope

## Anchor verses

- [[Romans 08]]

## Proposed links

## Proposed links

<!-- recombine:start -->
> [!tip]- Proposed links — review
> - [[Galatians 03#^v1|Galatians 3:1]]
<!-- recombine:end -->
'''
BOOK = '''---
title: "Made-up Chapter"
book: "A Made-up Book"
author: "Nobody"
type: book
---
# Made-up Chapter
<!-- p.3 -->

Made-up prose that quotes [[Psalms 023#^v1|Psalm 23:1]] in a book, and a link the conversion broke: [[Psalms 023#^v2|Psalm

23:2]] made up.
'''


def write(root, rel, text):
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding='utf-8')
    return path


class VaultTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        source = self.root / 'source'
        source.mkdir()
        for name, book, chapter, verses, testament, order in [('Rom 8', 'Romans', 8, 39, 'NT', 45), ('Ps 23', 'Psalms', 23, 6, 'OT', 19),
                                                               ('Gal 3', 'Galatians', 3, 29, 'NT', 48), ('Prov 13', 'Proverbs', 13, 25, 'OT', 20),
                                                               ('Rom 9', 'Romans', 9, 33, 'NT', 45)]:
            (source / f'{name}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = self.root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        v = self.vault = self.root / 'vault'
        write(v, '06 Media/Made-up Channel/2020-01-02 — Made-up Sermon.md', SERMON)
        write(v, '04 Research/Made-up research on hope.md', RESEARCH)
        write(v, '00 Index/Topics/Hope.md', TOPIC)
        write(v, '03 Books/A Made-up Book (Nobody)/03 - Made-up Chapter.md', BOOK)
        write(v, '90 Inbox/migrated-bible-on-topics/Diligent hands, made up. Proverbs 13 4.md', '')
        (v / '07 Notebooks/Studies/scans').mkdir(parents=True)
        (v / '07 Notebooks/Studies/scans/canvas.png').write_bytes(b'\x89PNG\r\n\x1a\nmade-up')
        # What the import must never read: the personal layer, the vault's own top-level files, and keys.
        write(v, '200 Notes/Personal.md', 'Made-up personal note citing Romans 8:28.')
        write(v, 'Journals/2026/2026-01-01.md', 'Made-up journal, Romans 8:28.')
        write(v, 'An API key.md', 'sk-' + 'x' * 30)
        write(v, '04 Research/Leaked.md', 'Made-up research on Romans 8:28 with a token sk-' + 'a1' * 15)
        self.counts = vault.build(self.home, v, log=lambda *_: None)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def doc(self, title):
        db = vault.connect(self.home)
        try:
            return db.execute('SELECT * FROM documents WHERE title=?', (title,)).fetchone()
        finally:
            db.close()

    def test_video_id_without_url_becomes_a_recording_suggestion_address(self):
        note = write(self.vault, '06 Media/Made-up Channel/2026-10-30.md',
                     '---\nvideo_id: synthetic\ndate: 2026-10-30\n---\nSynthetic transcript only.')
        doc, _ = vault.read_document(note, self.vault, 'sermon', 'sermon', vault.Refs([('Example', 1)], self.home))
        self.assertEqual(doc['url'], 'https://www.youtube.com/watch?v=synthetic')

    def test_format_5_index_rebuilds_video_id_urls_without_a_vault_change(self):
        note = write(self.vault, '06 Media/Made-up Channel/2026-10-30.md',
                     '---\nvideo_id: synthetic\ndate: 2026-10-30\n---\nSynthetic transcript only.')
        vault.build(self.home, self.vault, log=lambda *_: None)
        signature = vault.signature(self.vault)
        path = note.relative_to(self.vault).as_posix()
        db = sqlite3.connect(vault.database(self.home))
        try:
            db.execute("UPDATE meta SET value='5' WHERE key='format'")
            db.execute('UPDATE documents SET url=NULL WHERE path=?', (path,))
            db.commit()
        finally:
            db.close()
        self.assertEqual(vault.signature(self.vault), signature)
        self.assertTrue(vault.stale(self.home, self.vault))
        self.assertTrue(vault.refresh(self.home, self.vault, log=lambda *_: None)['rebuilt'])
        db = vault.connect(self.home)
        try:
            self.assertEqual(db.execute('SELECT url FROM documents WHERE path=?', (path,)).fetchone()[0],
                             'https://www.youtube.com/watch?v=synthetic')
        finally:
            db.close()
        self.assertFalse(vault.stale(self.home, self.vault))

    def test_reads_only_the_study_folders_and_leaves_secrets_out(self):
        self.assertEqual(self.counts, {'research': 1, 'note': 1, 'topic': 1, 'sermon': 1, 'book': 1})
        db = vault.connect(self.home)
        try:
            paths = [r[0] for r in db.execute('SELECT path FROM documents')]
        finally:
            db.close()
        self.assertFalse([p for p in paths if p.startswith(('200 Notes', 'Journals')) or '/' not in p or 'Leaked' in p])
        self.assertEqual(vault.status(self.home)['counts']['sermon'], 1)

    def test_scripture_with_ranges_times_and_excerpts(self):
        cited = lambda title: [(r['label'], r['at']) for r in vault.document(self.db, self.home, {'id': self.doc(title)['id']})['refs']]
        sermon = 'Made-up Sermon on Romans 8 – Nobody [Sermon]'
        # The sermon's own list, with the time each comes up, and what its captions say aloud besides, in the
        # order they come up.
        self.assertEqual(cited(sermon), [('Psalm 23', 0), ('Romans 8:28', 65), ('Romans 9:1', 120)])
        self.assertEqual(cited('Made-up research on hope'),
                         [('Romans 8:28', None), ('Romans 8:1–4', None), ('Galatians 3:26', None), ('Psalm 23:1–2', None)])
        # The proposal block is gone: Galatians 3:1 was only proposed, never cited.
        self.assertEqual(cited('Hope'), [('Romans 8', None)])
        hub = self.doc('Hope')
        self.assertNotIn('recombine', hub['body'])
        self.assertEqual(hub['body'].count('## Proposed links'), 1)
        self.assertNotIn('<!--', self.doc('Made-up Chapter')['body'])
        self.assertNotIn('[[', vault.plain(self.doc('Made-up Chapter')['body']))
        # A verse note that is only its title keeps the title and its verse.
        note = self.doc('Diligent hands, made up. Proverbs 13 4')
        self.assertIn('Diligent hands', note['body'])
        self.assertEqual(cited(note['title']), [('Proverbs 13:4', None)])

        found = vault.for_passage(self.home, {'book': 'Romans', 'chapter': '8', 'start': '28', 'end': '28'})
        groups = {g['id']: g for g in found['groups']}
        self.assertEqual([d['title'] for d in groups['mine']['items']], ['Made-up research on hope', 'Hope'])
        self.assertEqual(groups['mine']['items'][1]['excerpt'], 'Romans 8 — listed under “Anchor verses”')
        s = groups['sermon']['items'][0]
        self.assertEqual((s['label'], s['at'], s['watch']), ('Romans 8:28', 65, 'https://www.youtube.com/watch?v=abc&t=65'))
        self.assertEqual(s['excerpt'], 'made up words about all things working together')
        self.assertEqual(vault.count_for(self.home, {'book': 'Romans', 'chapter': '8', 'start': '28', 'end': '28'}), 3)
        self.assertEqual(vault.count_for(self.home, {'book': 'Romans', 'chapter': '9', 'start': '1', 'end': '1'}), 1)

    def test_scripture_heard_in_the_captions(self):
        url = 'https://www.youtube.com/watch?v=xyz'
        stamp = lambda t: f'[**{t // 60}:{t % 60:02d}**]({url}&t={t})'
        write(self.vault, '06 Media/Made-up Channel/2021-03-04 — Made-up Captions.md', f'''---
title: "Made-up Captions on Psalm 23"
channel: "Made-up Channel"
date: 2021-03-04
url: {url}
captions: auto
passage: "Psalms 23:1\\u20136"
type: video-transcript
---
# Made-up Captions on Psalm 23

## Scripture referenced (auto-detected)

- [[Psalms 023#^v1|Psalms 23:1–6]] — from title/description
- [[Romans 08#^v28|Romans 8:28]] — from title/description

## Transcript

{stamp(0)} good morning and romans eight twenty eight said without a colon

{stamp(70)} look at verse four synthetic psalms words read aloud

{stamp(140)} a long and wandering story about a garden and a gate and a bicycle and then verse 5 with nothing of it read here at all

{stamp(210)} galatians three twenty six then proverbs 13 4 13 5 running on and on
''')
        # A Example Chapel note's list came from the same detector with the church's passage: its captions aren't heard again.
        write(self.vault, '06 Media/Example Bible Chapel/2026-01-04 — Made-up Message.md', f'''---
title: "Made-up Message"
channel: "Example Bible Chapel"
url: "https://example.org/made-up.mp3"
captions: "whisper"
---
# Made-up Message

## Transcript

[**0:00**](https://example.org/made-up.mp3#t=0) and Romans 8, 28 said here, but not listed
''')
        vault.build(self.home, self.vault, log=lambda *_: None)
        doc = self.doc('Made-up Captions on Psalm 23')
        refs = vault.document(self.db, self.home, {'id': doc['id']})['refs']
        # Read where spoken: a listed passage without its moment gets it; "verse four" counts where its verse is
        # read (here, NASB95's made-up test words), "verse 5" read nowhere doesn't; numbers running on are a guess.
        self.assertEqual([(r['label'], r['at']) for r in refs], [('Psalm 23:1–6', None), ('Romans 8:28', 0), ('Psalm 23:4', 70),
                                                                 ('Galatians 3:26', 210)])
        found = vault.for_passage(self.home, {'book': 'Galatians', 'chapter': '3', 'start': '26', 'end': '26'})
        sermon = next(g for g in found['groups'] if g['id'] == 'sermon')['items']
        self.assertEqual([(d['title'], d['at'], d['watch']) for d in sermon], [('Made-up Captions on Psalm 23', 210, url + '&t=210')])
        self.assertIn('galatians three twenty six', sermon[0]['excerpt'])
        _, column = vault.chapter_column(self.home, 'Psalms', 23, 'vault-sermon')
        self.assertIn((4, 4, 'Made-up Captions on Psalm 23'), [(e['verse'], e['last'], e['doc']['title']) for e in column['entries']])
        homeChurch = vault.document(self.db, self.home, {'id': self.doc('Made-up Message')['id']})
        self.assertEqual(homeChurch['refs'], [])
        # How each transcript was made goes with it, for the app to say (the Made-up Sermon's note doesn't say).
        self.assertEqual((homeChurch['captions'], self.doc('Made-up Captions on Psalm 23')['captions']), ('whisper', 'auto'))
        self.assertIsNone(self.doc('Made-up Sermon on Romans 8 – Nobody [Sermon]')['captions'])
        self.assertEqual(vault.status(self.home)['heard'], 3)  # Romans 9:1 in the first sermon, Psalm 23:4, Galatians 3:26
        # A passage's meaning vector is keyed by its words, so hearing more or less Scripture keeps every vector.
        def hashes():
            db = vault.connect(self.home)
            try:
                return sorted(r[0] for r in db.execute('SELECT hash FROM chunks'))
            finally:
                db.close()
        before = hashes()
        from unittest import mock
        with mock.patch.object(vault.spoken, 'QUOTED', 99):
            vault.build(self.home, self.vault, log=lambda *_: None)
        self.assertEqual(vault.status(self.home)['heard'], 2)
        self.assertEqual(hashes(), before)

    def test_the_commentary_column_and_the_reader(self):
        sources, column = vault.chapter_column(self.home, 'Psalms', 23, 'vault-sermon')
        self.assertEqual({s['id']: s['count'] for s in sources}, {'vault-mine': 1, 'vault-sermon': 1, 'vault-book': 2})  # the broken link still cites 23:2
        self.assertEqual([(e['verse'], e['last'], e['doc']['title']) for e in column['entries']],
                         [(1, 999, 'Made-up Sermon on Romans 8 – Nobody [Sermon]')])
        self.assertEqual(column['entries'][0]['text'], 'made up opening words about the shepherd')
        doc = vault.document(self.db, self.home, {'path': '04 Research/Made-up research on hope.md'})
        embed = doc['embeds']['![[Romans 08#^v28]]']
        self.assertEqual(embed['verses'], [{'verse': 28, 'text': 'Synthetic romans 8:28 words.'}])
        links = doc['links']
        self.assertEqual(links['[[Romans 08#^v1|Romans 8:1–4]]'], {'passage': {'book': 'Romans', 'chapter': 8, 'start': 1, 'end': 4}})
        self.assertEqual(links['[[Hope]]'], {'doc': self.doc('Hope')['id']})
        self.assertEqual(links['![[07 Notebooks/Studies/scans/canvas.png]]'], {'image': '07 Notebooks/Studies/scans/canvas.png'})
        hub = vault.document(self.db, self.home, {'id': self.doc('Hope')['id']})
        self.assertEqual(sorted(d['title'] for d in hub['tagged']), ['Made-up Sermon on Romans 8 – Nobody [Sermon]', 'Made-up research on hope'])
        data, kind = vault.image(self.vault, '07 Notebooks/Studies/scans/canvas.png')
        self.assertEqual(kind, 'image/png')
        for bad in ('An API key.md', '../outside.png', '200 Notes/x.png'):
            with self.assertRaises(PermissionError):
                vault.image(self.vault, bad)
        # The build copies embedded pictures in, for iPhone and iPad, which have no vault.
        db = vault.connect(self.home)
        try:
            stored = db.execute('SELECT path, type, data FROM images').fetchall()
            self.assertEqual([tuple(r) for r in stored], [('07 Notebooks/Studies/scans/canvas.png', 'image/png', data)])
            self.assertEqual(db.execute("SELECT value FROM meta WHERE key='images'").fetchone()[0], '1')
        finally:
            db.close()
        self.assertEqual(vault.embedded_images('![[a.png]] [[b.png]] ![[x/c.JPG|300]] ![[Romans 08#^v1]]', '04 Research/n.md'),
                         {'04 Research/a.png', 'x/c.JPG'})
        # The converted books' Markdown images sit beside the note; links out aren't the vault's.
        self.assertEqual(vault.embedded_images('![](images/p001-1.jpeg)\n![Fig](../shared/My%20map.png "map")\n![x](https://e.com/a.png)',
                                               '03 Books/A Book/01.md'),
                         {'03 Books/A Book/images/p001-1.jpeg', '03 Books/shared/My map.png'})

    def test_search_theme_and_reading_again(self):
        found = vault.search(self.home, {'q': 'shepherd'})
        self.assertEqual([r['title'] for r in found['results']], ['Made-up Sermon on Romans 8 – Nobody [Sermon]'])
        self.assertEqual(vault.search(self.home, {'q': 'made up', 'kind': 'book'})['total'], 1)
        self.assertEqual(vault.search(self.home, {'group': 'mine'})['total'], 3)
        theme = vault.for_theme(self.home, 'hope')
        self.assertEqual(theme['hub']['title'], 'Hope')
        self.assertIn('Made-up research on hope', [d['title'] for d in theme['documents']])
        self.assertFalse(vault.stale(self.home, self.vault))
        self.assertFalse(vault.refresh(self.home, self.vault, log=lambda *_: None)['rebuilt'])
        time.sleep(0.01)
        write(self.vault, '05 Lessons/Made-up lesson.md', '# Made-up lesson\n\nOn Galatians 3:26, made up.')
        self.assertTrue(vault.stale(self.home, self.vault))
        self.assertTrue(vault.refresh(self.home, self.vault, log=lambda *_: None)['rebuilt'])
        self.assertEqual(vault.status(self.home)['counts']['lesson'], 1)
        with self.assertRaises(ValueError):
            vault.build(self.home, self.root / 'nowhere', log=lambda *_: None)

    def test_search_by_meaning(self):
        from unittest import mock
        from server import meaning
        from test_meaning import fake_embed
        meaning._queries.clear()
        quiet = lambda *_: None
        with mock.patch.object(meaning, 'embed', side_effect=fake_embed):
            first = meaning.index_vault(self.home, log=quiet)
            self.assertGreater(first, 0)
            done, total = meaning.vault_progress(self.home)
            self.assertEqual((done, total), (first, first))
            found = vault.meaning_search(self.home, 'made up opening words about the shepherd')
            top = found['results'][0]
            self.assertEqual((top['title'], top['at'], top['watch']),
                             ('Made-up Sermon on Romans 8 – Nobody [Sermon]', 0, 'https://www.youtube.com/watch?v=abc&t=0'))
            self.assertIn('opening words about the shepherd', top['excerpt'])
            self.assertEqual(vault.meaning_search(self.home, 'made up opening words about the shepherd', group='book')['results'], [])
            # The Topic Guide and the vault search take it too.
            self.assertEqual(vault.search(self.home, {'q': 'made up opening words about the shepherd', 'meaning': '1'})['results'][0]['id'], top['id'])
            self.assertIn('why', vault.for_theme(self.home, 'made up opening words about the shepherd')['documents'][0])
            # Nothing is embedded twice; a new document only its own passages; a removed one's vectors go.
            self.assertEqual(meaning.index_vault(self.home, log=quiet), 0)
            write(self.vault, '05 Lessons/Made-up lesson.md', '# Made-up lesson\n\nOn Galatians 3:26, made up words about sonship and the inheritance.')
            vault.build(self.home, self.vault, log=quiet)
            self.assertEqual(meaning.index_vault(self.home, log=quiet), 1)
            (self.vault / '05 Lessons/Made-up lesson.md').unlink()
            vault.build(self.home, self.vault, log=quiet)
            meaning.index_vault(self.home, log=quiet)
            self.assertEqual(meaning.vault_progress(self.home), (first, first))
        with mock.patch.object(meaning, 'embed', side_effect=meaning.Unavailable('Ollama isn’t running on this Mac')):
            meaning._queries.clear()
            words = vault.search(self.home, {'q': 'shepherd', 'meaning': '1'})
            self.assertEqual((words['total'], words['reason']), (1, 'Ollama isn’t running on this Mac'))
            self.assertTrue(vault.for_theme(self.home, 'shepherd')['documents'])  # by words without Ollama

    def test_a_topic_study_keeps_vault_documents(self):
        from server import studies
        hope = vault.for_theme(self.home, 'hope')
        research = next(d for d in hope['documents'] if d['kind'] == 'research')
        made = studies.create(self.db, {'title': 'Hope', 'query': 'hope', 'items': [
            {'kind': 'vault', 'locator': {'path': research['path']},
             'snapshot': {'title': research['title'], 'collection': research['collection'], 'excerpt': 'Made-up claim.'}}]})
        study = studies.resolve(self.db, self.home, {'id': made['id']})
        self.assertEqual(study['items'][0]['id'], research['id'])
        self.assertIn('*From your Obsidian vault: 04 Research/Made-up research on hope.md*', studies.markdown(study))
        with self.assertRaises(ValueError):
            studies.create(self.db, {'title': 'x', 'items': [{'kind': 'vault', 'locator': {}, 'snapshot': {}}]})
        # Gone from the vault: the study keeps its snapshot and no longer links.
        (self.vault / research['path']).unlink()
        vault.build(self.home, self.vault, log=lambda *_: None)
        self.assertIsNone(studies.resolve(self.db, self.home, {'id': made['id']})['items'][0]['id'])

    def test_http(self):
        server = HTTPServer(('127.0.0.1', 0), Handler)
        server.data_home = self.home
        server.vault = self.vault
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f'http://127.0.0.1:{server.server_port}/api/'
        try:
            def get(path):
                with urllib.request.urlopen(base + path) as response:
                    return json.load(response)
            self.assertEqual(get('vault-for?book=Romans&chapter=8&start=28&end=28')['total'], 3)
            self.assertEqual(get('resource-counts?book=Romans&chapter=8&start=28&end=28')['vault'], 3)
            column = get('chapter-commentary?book=Romans&chapter=8&source=vault-mine')
            self.assertEqual(column['commentary']['short'], 'Notes')
            self.assertIn('vault-sermon', [s['id'] for s in column['sources']])
            self.assertEqual(get('vault-search?q=shepherd')['total'], 1)
            self.assertTrue(get('vault-status')['installed'])
            with urllib.request.urlopen(base + 'vault-file?path=' + urllib.parse.quote('07 Notebooks/Studies/scans/canvas.png')) as r:
                self.assertEqual(r.headers['Content-Type'], 'image/png')
            with self.assertRaises(urllib.error.HTTPError) as caught:
                urllib.request.urlopen(base + 'vault-file?path=' + urllib.parse.quote('An API key.md'))
            self.assertEqual(caught.exception.code, 403)
            caught.exception.close()
            request = urllib.request.Request(base + 'vault-refresh', data=b'{"force": true}', method='POST',
                                             headers={'Content-Type': 'application/json', 'X-Words-Of-Life': '1'})
            with urllib.request.urlopen(request) as response:
                self.assertTrue(json.load(response)['rebuilt'])
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == '__main__':
    unittest.main()
