import json
import sqlite3
import tempfile
import threading
import unittest
import urllib.request
from datetime import date, timedelta
from http.server import HTTPServer
from pathlib import Path

from server import vault, vault_import
from server.app import Handler
from server.daily import log_reading
from server.store import connect, import_source
from test_crossrefs import chapter_file
from test_vault import write

# Two made-up daily devotionals laid out like the converted Keller books in the vault (none of the
# text is anyone's book), and made-up study notes of one's own.
PSALTER = '''# {title}

— [[Psalms 023#^v1|Psalms 23:1–3]]

![[Psalms 023#^v1]]

READ [[Psalms 023#^v1|Psalm 23:1–3]]. 1 Made-up words of another translation.

MADE-UP HEADING FOR {upper}. A made-up reflection on the shepherd (verse 2).

Prayer: made up. Amen.

## Also cited

- [[Romans 08#^v28|Romans 8:28]]
'''
PROVERBS = '''# {title}

*KNOWING MADE-UP THINGS: Diligence193*

## Passage

> Made-up words of another translation.

— [[Proverbs 13#^v4|Proverbs 13:4]]

![[Proverbs 13#^v4]]

## Devotional

DILIGENCE. A made-up reflection.210 More made-up words.
'''
# The conversion split this one inside the reflection, at a list of verses in the quote.
SPLIT = '''# October 5

*KNOWING MADE-UP THINGS: Children*

## Passage

> Made-up words of another translation. (4:3–4, 20:7) DO AS I DO. How can made-up wisdom pass on? The first is words

— [[Proverbs 04#^v3|Proverbs 4:3]]

![[Proverbs 04#^v3]]

## Devotional

. We must open our mouths, made up.
'''
# A stray series line from another entry, and a line naming a passage the entry only mentions.
STRAY = '''# May 20

*KJV).: A stray made-up sentence from elsewhere? Are you*

## Passage

> Made-up words of another translation. (13:4, 20:3)

— [[Romans 08#^v28|Romans 8:28]]

![[Romans 08#^v28]]

## Devotional

SELF-RENUNCIATION. Made-up words.
'''
RESEARCH = '''---
type: research
---
# Made-up research on adoption

**Topics:** Made-up

> [!warning] status: raw
> A machine's made-up status note.

>

## Canvas

![[07 Notebooks/Studies/scans/canvas.png]]

## The claim *(made up)*

- Made-up claim citing [[Galatians 03#^v26|Galatians 3:26]] and [[Romans 08#^v28|Romans 8:28]], with <u>underlined</u> words.
- More on [[Galatians 03#^v26|Galatians 3:26]] and [a link](https://example.com).
'''


def day_titles(year=2026):
    d = date(year, 1, 1)
    while d.year == year:
        yield d, f'{vault.MONTHS[d.month - 1]} {d.day}'
        d += timedelta(days=1)


class DailyBooksTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        source = self.root / 'source'
        source.mkdir()
        for book, chapter, verses, testament, order in [('Psalms', 23, 6, 'OT', 19), ('Proverbs', 4, 27, 'OT', 20),
                                                        ('Proverbs', 13, 25, 'OT', 20), ('Proverbs', 20, 30, 'OT', 20),
                                                        ('Romans', 8, 39, 'NT', 45), ('Galatians', 3, 29, 'NT', 48),
                                                        ('Micah', 6, 16, 'OT', 33)]:
            (source / f'{book} {chapter}.md').write_text(chapter_file(book, chapter, verses, testament, order))
        self.home = self.root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        v = self.vault = self.root / 'vault'
        for d, title in day_titles():
            stem = f'{d.month:02d}-{d.day:02d} — {title}.md'
            write(v, f'03 Books/A Made-up Psalter (Nobody)/{stem}', PSALTER.format(title=title, upper=title.upper()))
            body = SPLIT if title == 'October 5' else STRAY if title == 'May 20' else PROVERBS.format(title=title)
            write(v, f'03 Books/Made-up Proverbs (Nobody)/{stem}', body)
        write(v, '03 Books/Made-up Proverbs (Nobody)/_About.md', '# About made-up proverbs\n\nMade up.')
        write(v, '04 Research/Made-up research on adoption.md', RESEARCH)
        write(v, '90 Inbox/migrated-bible-on-topics/Made-up walking humbly. Micah 6 8.md', '')
        write(v, '07 Notebooks/Studies/Studies.md', '# Studies\n\nA made-up index with no Scripture.')
        vault.build(self.home, v, log=lambda *_: None)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def today(self, day):
        return {b['book']: b for b in vault.daily_books(self.db, self.home, {'today': day})['books']}

    def test_the_build_reads_each_day_once(self):
        db = vault.connect(self.home)
        try:
            self.assertEqual(dict(db.execute('SELECT collection, COUNT(*) FROM daily GROUP BY collection').fetchall()),
                             {'A Made-up Psalter (Nobody)': 365, 'Made-up Proverbs (Nobody)': 365})
            self.assertEqual(db.execute("SELECT value FROM meta WHERE key='format'").fetchone()[0], vault.FORMAT)
        finally:
            db.close()
        self.assertFalse(vault.stale(self.home, self.vault))

    def test_todays_readings(self):
        books = self.today('2026-01-02')
        self.assertEqual(list(books), ['A Made-up Psalter', 'Made-up Proverbs'])  # in the vault's order
        psalter, proverbs = books['A Made-up Psalter'], books['Made-up Proverbs']
        self.assertEqual(psalter['author'], 'Nobody')
        self.assertEqual(psalter['heading'], 'MADE-UP HEADING FOR JANUARY 2.')
        # The book's own translation (READ …) and its "Also cited" list are left out.
        self.assertEqual(psalter['reflection'], 'A made-up reflection on the shepherd (verse 2).\n\nPrayer: made up. Amen.')
        self.assertEqual([(p['label'], p['start'], p['end']) for p in psalter['passages']], [('Psalm 23:1–3', 1, 3)])
        self.assertEqual(psalter['passages'][0]['verses'][0]['text'], 'Synthetic psalms 23:1 words.')  # NASB95, from the study
        self.assertEqual(proverbs['series'], 'Knowing Made-Up Things: Diligence')  # its footnote number gone
        self.assertEqual(proverbs['heading'], 'DILIGENCE.')
        self.assertEqual(proverbs['reflection'], 'A made-up reflection. More made-up words.')
        self.assertEqual([p['label'] for p in proverbs['passages']], ['Proverbs 13:4'])

    def test_entries_the_conversion_split_or_misplaced(self):
        split = self.today('2026-10-05')['Made-up Proverbs']
        self.assertEqual(split['heading'], 'DO AS I DO.')
        self.assertEqual(split['reflection'], 'How can made-up wisdom pass on? The first is words. We must open our mouths, made up.')
        self.assertEqual([p['label'] for p in split['passages']], ['Proverbs 4:3–4', 'Proverbs 20:7'])
        self.assertEqual([c['chapter'] for c in split['chapters']], [4, 20])
        stray = self.today('2026-05-20')['Made-up Proverbs']
        self.assertIsNone(stray['series'])
        self.assertEqual(stray['heading'], 'SELF-RENUNCIATION.')
        # The line named Romans 8:28; the list after the quote is in the book's usual book, Proverbs.
        self.assertEqual([p['label'] for p in stray['passages']], ['Proverbs 13:4', 'Proverbs 20:3'])

    def test_february_29_and_marking_read(self):
        leap = self.today('2028-02-29')
        self.assertEqual({b['title'] for b in leap.values()}, {'February 28'})
        self.assertFalse(self.today('2026-10-05')['A Made-up Psalter']['chapters'][0]['read_today'])
        log_reading(self.db, {'book': 'Psalms', 'chapter': 23, 'today': '2026-10-05'})
        self.assertTrue(self.today('2026-10-05')['A Made-up Psalter']['chapters'][0]['read_today'])
        self.assertFalse(self.today('2026-10-06')['A Made-up Psalter']['chapters'][0]['read_today'])

    def test_a_database_built_before_the_daily_table(self):
        db = sqlite3.connect(vault.database(self.home))
        with db:
            db.execute('DROP TABLE daily')
            db.execute("DELETE FROM meta WHERE key='format'")
        db.close()
        self.assertTrue(vault.stale(self.home, self.vault))  # rebuilt at the next start
        # Until then the same readings, worked out from the documents.
        self.assertEqual(self.today('2026-10-05')['Made-up Proverbs']['heading'], 'DO AS I DO.')

    def test_bringing_your_own_writing_in(self):
        found = {d['title']: d for d in vault_import.candidates(self.db, self.home)['items']}
        self.assertEqual(set(found), {'Made-up research on adoption', 'Made-up walking humbly. Micah 6 8', 'Studies'})
        research = found['Made-up research on adoption']
        self.assertEqual([p['label'] for p in research['passages']], ['Galatians 3:26', 'Romans 8:28'])
        self.assertEqual(research['passage'], 'Galatians|3|26|26')  # its title's word, then cited most
        self.assertEqual(research['notebook'], 'Research')
        self.assertEqual(found['Made-up walking humbly. Micah 6 8']['passage'], 'Micah|6|8|8')
        self.assertEqual(found['Studies']['reason'], 'Names no passage to put it on')
        # The same, worked out once at build time for the Mac app (vault.sqlite3's imports table).
        db = vault.connect(self.home)
        try:
            table = {r['doc']: r for r in db.execute('SELECT * FROM imports')}
        finally:
            db.close()
        self.assertEqual(set(table), {d['id'] for d in found.values()})
        for d in found.values():
            row = table[d['id']]
            self.assertEqual((row['notebook'], row['passage'], row['reason']), (d['notebook'], d['passage'], d['reason']))
            self.assertEqual([p['key'] for p in json.loads(row['passages'])], [p['key'] for p in d['passages']])
        self.assertEqual(table[research['id']]['body'], vault_import.note_body(
            next(r for r in vault_import.documents(self.db, self.home) if r['id'] == research['id'])['row']))

        items = [{'id': research['id'], 'passage': 'Romans|8|28|28'}, {'id': found['Made-up walking humbly. Micah 6 8']['id']},
                 {'id': found['Studies']['id']}]
        result = vault_import.bring_in(self.db, self.home, {'items': items})
        self.assertEqual(result['added'], 2)
        self.assertEqual(result['results'][2]['error'], 'Names no passage to put it on')
        notes = {r['book']: r for r in self.db.execute('''SELECT n.*, r.body FROM notes n JOIN revisions r ON r.id=n.revision''')}
        self.assertEqual(set(notes), {'Romans', 'Micah'})
        romans = notes['Romans']
        self.assertEqual((romans['chapter'], romans['start'], romans['end'], romans['start_offset']), (8, 28, 28, 0))
        self.assertEqual(romans['quote'], 'Synthetic romans 8:28 words.')  # the whole verse
        body = romans['body']
        self.assertTrue(body.startswith('**Made-up research on adoption**\n\n**Topics:** Made-up'))
        self.assertIn('**The claim (made up)**', body)
        self.assertIn('Made-up claim citing Galatians 3:26 and Romans 8:28, with underlined words.', body)
        self.assertIn('and a link.', body)
        for gone in ('status: raw', 'Canvas', 'canvas.png', '[[', '<u>', '\n>'):
            self.assertNotIn(gone, body)
        self.assertTrue(body.endswith('*From Obsidian: 04 Research/Made-up research on adoption.md*'))
        filed = dict(self.db.execute('''SELECT n.book, b.name FROM item_notebooks i JOIN notebooks b ON b.id=i.notebook_id
            JOIN notes n ON n.id=i.item_id''').fetchall())
        self.assertEqual(filed, {'Romans': 'Research', 'Micah': 'Verse notes'})
        tags = self.db.execute('SELECT DISTINCT t.name FROM item_tags i JOIN tags t ON t.id=i.tag_id').fetchall()
        self.assertEqual([t[0] for t in tags], ['Obsidian'])

        # Again: those already in are left alone, and the list says where they are.
        again = vault_import.bring_in(self.db, self.home, {'items': items[:2]})
        self.assertEqual(again['added'], 0)
        self.assertTrue(all(r['already'] for r in again['results']))
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 2)
        self.assertEqual(vault_import.candidates(self.db, self.home)['items'][0]['note_id'], romans['id'])
        with self.assertRaises(ValueError):
            vault_import.bring_in(self.db, self.home, {'items': []})

    def test_http(self):
        server = HTTPServer(('127.0.0.1', 0), Handler)
        server.data_home = self.home
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = f'http://127.0.0.1:{server.server_port}/api/'
        try:
            with urllib.request.urlopen(base + 'vault-daily?today=2026-10-05') as response:
                books = json.load(response)['books']
            self.assertEqual([b['heading'] for b in books], ['MADE-UP HEADING FOR OCTOBER 5.', 'DO AS I DO.'])
            with urllib.request.urlopen(base + 'vault-import') as response:
                items = json.load(response)['items']
            micah = next(i for i in items if i['title'].endswith('Micah 6 8'))
            request = urllib.request.Request(base + 'vault-import', data=json.dumps({'items': [{'id': micah['id']}]}).encode(),
                                             method='POST', headers={'Content-Type': 'application/json', 'X-Words-Of-Life': '1'})
            with urllib.request.urlopen(request) as response:
                self.assertEqual(json.load(response)['added'], 1)
            # The readable archive has the note, as after any save.
            self.assertTrue(any('From Obsidian' in p.read_text() for p in (self.home / 'Archive').rglob('*.md')))
        finally:
            server.shutdown()
            server.server_close()
            thread.join()


if __name__ == '__main__':
    unittest.main()
