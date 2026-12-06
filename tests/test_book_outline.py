"""Lane w1-bookpage: `wol book-outline` and the MCP tool `book_outline` read the archive's `book_outline`
section as the native app resolves it. Made-up book, titles and headings only."""
import json
import sqlite3
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from server import book_outline, cli, mcp


def row(uid, entry, kind, chapter, verse, text='', removed=False, created='2026-11-28T10:00:00.000Z', end=None, layout=None, by_claude=False):
    return {'id': uid, 'entry_id': entry, 'book': 'Example', 'kind': kind, 'chapter': chapter, 'verse': verse, 'text': text,
            'removed': removed, 'created_at': created, 'end_chapter': end[0] if end else None, 'end_verse': end[1] if end else None,
            'layout_id': layout, 'based_on': None, 'device_id': 'mac', 'by_claude': by_claude}


HEADS = [((1, 1), 'Opening words'), ((1, 6), 'A second part'), ((2, 1), 'Chapter two begins'), ((3, 4), 'Near the end')]


class BookOutlineTests(unittest.TestCase):
    def test_newest_version_wins_ties_by_id(self):
        a = row('a', 'Example|paragraph|2|1', 'paragraph', 2, 1, 'Mac')
        b = row('b', 'Example|paragraph|2|1', 'paragraph', 2, 1, 'iPad')
        self.assertEqual(book_outline.resolve([a, b])['Example|paragraph|2|1']['text'], 'iPad')
        self.assertEqual(book_outline.resolve([b, a])['Example|paragraph|2|1']['text'], 'iPad')
        c = row('0', 'Example|paragraph|2|1', 'paragraph', 2, 1, 'Later', created='2026-11-28T11:00:00.000Z')
        self.assertEqual(book_outline.resolve([a, b, c])['Example|paragraph|2|1']['text'], 'Later')

    def test_outline_matches_the_apps(self):
        rows = [
            row('1', 'Example|paragraph|1|6', 'paragraph', 1, 6, 'Mine'),
            row('2', 'Example|paragraph|3|4', 'paragraph', 3, 4, '', removed=True),
            row('3', 'Example|paragraph|2|5', 'paragraph', 2, 5, 'Split here', by_claude=True),
            row('4', 'Example|division|x', 'division', 1, 1, 'First part', end=(1, 10)),
            row('5', 'Example|purpose', 'purpose', 1, 1, 'A made-up purpose'),
            row('6', 'Example|key|2|3|2|5', 'key', 2, 3, end=(2, 5)),
            row('7', 'Example|layout', 'layout', 1, 1, layout='L1'),
        ]
        o = book_outline.outline(rows, 'Example', HEADS)
        self.assertEqual([p['start'] for p in o['paragraphs']], [(1, 1), (1, 6), (2, 1), (2, 5)])
        self.assertEqual(o['paragraphs'][1]['title'], 'Mine')
        self.assertEqual(o['paragraphs'][0]['heading'], 'Opening words')
        self.assertEqual([(d['title'], d['first'], d['last']) for d in o['divisions']], [('First part', 0, 1)])
        self.assertEqual(o['purpose'], 'A made-up purpose')
        self.assertEqual(o['key_verses'], [((2, 3), (2, 5))])
        self.assertEqual(o['layout_id'], 'L1')
        self.assertEqual(o['removed'], ['Example|paragraph|3|4'])
        text = book_outline.markdown(o, 'Example study')
        self.assertIn('## First part (1:1–1:10', text)
        self.assertIn("[NASB95's heading] Opening words", text)
        self.assertIn('2:5 Split here (version 3) [Claude]', text)
        self.assertIn('Key verses: Example 2:3–5', text)
        self.assertIn('Layout: Example study', text)

    def test_overlapping_divisions_keep_the_newest(self):
        rows = [row('a', 'Example|division|1', 'division', 1, 1, 'Old', end=(2, 9), created='2026-11-28T10:00:00.000Z'),
                row('b', 'Example|division|2', 'division', 2, 1, 'New', end=(3, 8), created='2026-11-28T11:00:00.000Z')]
        o = book_outline.outline(rows, 'Example', HEADS)
        self.assertEqual([d['title'] for d in o['divisions']], ['New'])

    def test_a_division_under_a_newer_one_is_listed_as_removed(self):
        rows = [row('a', 'Example|division|1', 'division', 1, 1, 'Old', end=(2, 9), created='2026-11-28T10:00:00.000Z'),
                row('b', 'Example|division|2', 'division', 2, 1, 'New', end=(3, 8), created='2026-11-28T11:00:00.000Z')]
        o = book_outline.outline(rows, 'Example', HEADS)
        self.assertEqual(o['removed'], ['Example|division|1'], 'restore can reach the hidden one, as in the app')

    def test_the_first_verse_keeps_its_last_title_when_its_newest_is_removed(self):
        rows = [row('a', 'Example|paragraph|1|1', 'paragraph', 1, 1, 'Opening mine', created='2026-11-28T10:00:00.000Z'),
                row('b', 'Example|paragraph|1|1', 'paragraph', 1, 1, '', removed=True, created='2026-11-28T11:00:00.000Z')]
        o = book_outline.outline(rows, 'Example', HEADS)
        self.assertEqual(o['paragraphs'][0]['title'], 'Opening mine')
        self.assertNotIn('Example|paragraph|1|1', o['removed'])

    def test_cli_reads_the_file_and_headings(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            (home / book_outline.FILE).write_text(json.dumps([row('1', 'Example|paragraph|1|6', 'paragraph', 1, 6, 'Mine')]))
            (home / 'study_setups.json').write_text(json.dumps({'arrangements': [{'id': 'L1', 'name': 'Example study'}]}))
            notes = sqlite3.connect(home / 'nasb95-notes.sqlite3')
            notes.executescript("CREATE TABLE chapters(book TEXT, chapter INT, hash TEXT);"
                                "CREATE TABLE headings(book TEXT, chapter INT, verse INT, kind TEXT, text TEXT, position INT);")
            notes.executemany('INSERT INTO chapters VALUES (?,?,?)', [('Example', 1, 'h1'), ('Example', 2, 'h2')])
            notes.executemany('INSERT INTO headings VALUES (?,?,?,?,?,?)',
                              [('Example', 1, 1, 'section', 'Opening words', 0), ('Example', 2, 1, 'section', 'Stale heading', 0)])
            notes.commit()
            notes.close()
            study = sqlite3.connect(':memory:')
            study.execute('CREATE TABLE chapters(resource TEXT, book TEXT, chapter INT, hash TEXT)')
            study.executemany('INSERT INTO chapters VALUES (?,?,?,?)', [('NASB95', 'Example', 1, 'h1'), ('NASB95', 'Example', 2, 'changed')])
            listed = cli.cmd_book_outline(study, SimpleNamespace(book=None), home)
            self.assertEqual(listed['books'], [{'book': 'Example', 'versions': 1}])
            self.assertIn('Example (1 versions)', cli.show_book_outline(listed, None))
            shown = cli.cmd_book_outline(study, SimpleNamespace(book='example'), home)
            self.assertEqual([p['start'] for p in shown['outline']['paragraphs']], [(1, 1), (1, 6)],
                             'a heading in a chapter whose text changed is left out')
            self.assertIn('# Example: outline', cli.show_book_outline(shown, None))

    def test_no_file_is_no_outline(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(cli.cmd_book_outline(None, SimpleNamespace(book=None), Path(tmp)), {'books': []})
            o = cli.cmd_book_outline(None, SimpleNamespace(book='Example'), Path(tmp))['outline']
            self.assertEqual([p['start'] for p in o['paragraphs']], [(1, 1)])

    def test_mcp_offers_the_read_and_the_op(self):
        self.assertIn('book_outline', mcp.TOOLS)
        self.assertEqual(mcp.TOOLS['book_outline'][3], mcp.READ)
        self.assertIn('bookOutline {action:', mcp.OPS_HELP)
        self.assertIn('nothing deletes', mcp.OPS_HELP)


if __name__ == '__main__':
    unittest.main()
