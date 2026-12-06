import argparse
from contextlib import closing
import unittest
from server import cli


class UnanchoredMarksTests(unittest.TestCase):
    def test_hash_context_legacy_ink_and_utf16(self):
        from server.unanchored_marks import is_unanchored
        chapter = dict(hash='new', verses=[dict(verse=1, text='😀 the the ending', missing=False)])
        mark = dict(resource='NASB95', book='Example', chapter=1, source_hash='old', start=1, end=1,
                    start_offset=3, end_offset=6, quote='the', context_before='😀 ', context_after=' the ending')
        self.assertFalse(is_unanchored(mark, chapter))
        changed = dict(chapter, verses=[dict(verse=1, text='😀 the ending', missing=False)])
        self.assertTrue(is_unanchored(mark, changed))
        self.assertFalse(is_unanchored(dict(mark, source_hash='new'), changed))
        self.assertFalse(is_unanchored(dict(mark, resource='book:example'), changed))
        legacy = dict(mark, context_before='', context_after='')
        self.assertTrue(is_unanchored(legacy, chapter, ink=True))
        self.assertTrue(is_unanchored(dict(mark, start_offset=200), chapter))

    def test_multi_verse_requires_both_contexts(self):
        from server.unanchored_marks import is_unanchored
        chapter = dict(hash='new', verses=[dict(verse=1, text='first words', missing=False),
                                          dict(verse=2, text='next words', missing=False)])
        mark = dict(resource='NASB95', source_hash='old', start=1, end=2, start_offset=6, end_offset=4,
                    quote='words\nnext', context_before='first ', context_after=' words')
        self.assertFalse(is_unanchored(mark, chapter))
        self.assertTrue(is_unanchored(dict(mark, context_before='other '), chapter))
        self.assertTrue(is_unanchored(dict(mark, context_after=' other'), chapter))

    def test_cli_and_mcp_offer_the_read_only_flag(self):
        from server import mcp
        args = cli.parser().parse_args(['marks', '--unanchored'])
        self.assertTrue(args.unanchored)
        self.assertIn('unanchored', mcp.TOOLS['highlights'][2]['properties'])


class UnanchoredReadTests(unittest.TestCase):
    def test_cli_lists_hidden_highlights_and_ink_without_writing(self):
        import json
        import test_store as fixture
        from server.store import highlight
        fixture.StoreTests.setUp(self)
        try:
            mark = highlight(self.db, dict(self.anchor, start=2, end=2, start_offset=0, end_offset=7, color='blue'))
            # Only this synthetic store: the chapter differs from these saved mark contexts.
            self.db.execute("UPDATE marks SET source_hash='old', context_after='different' WHERE id=?", (mark['id'],))
            saved = dict(self.db.execute('SELECT * FROM marks WHERE id=?', (mark['id'],)).fetchone())
            ink = dict(saved, id='synthetic-ink', removed_at=None, strokes='[]', context_before='', context_after='')
            (self.root / 'data' / 'scripture_ink.json').write_text(json.dumps(dict(inks=[ink])))
            count = self.db.total_changes
            before = (self.root / 'data' / 'scripture_ink.json').read_bytes()
            result = cli.cmd_marks(self.db, argparse.Namespace(unanchored=True, passage=None, kind=None), self.root / 'data')
            self.assertEqual({m['id'] for m in result['marks']}, {mark['id'], 'synthetic-ink'})
            self.assertTrue(all(m['unanchored'] for m in result['marks']))
            highlights = cli.cmd_marks(self.db, argparse.Namespace(unanchored=True, passage=None, kind='highlight'), self.root / 'data')
            self.assertEqual([m['id'] for m in highlights['marks']], [mark['id']])
            self.assertEqual(self.db.total_changes, count)
            self.assertEqual((self.root / 'data' / 'scripture_ink.json').read_bytes(), before)
            self.assertEqual(dict(self.db.execute('SELECT * FROM marks WHERE id=?', (mark['id'],)).fetchone()), saved)
        finally:
            fixture.StoreTests.tearDown(self)


class NativeUnanchoredEntryTests(unittest.TestCase):
    """Actual entry points: native archive A; vault and the device library have only text B."""
    def setUp(self):
        import copy
        import json
        import sqlite3
        from unittest import mock
        import test_store as fixture
        from server.store import highlight, export_study, parse_chapter
        fixture.StoreTests.setUp(self)
        self.native = self.root / 'Native'
        self.archive = self.native / 'Archive/study.json'
        self.archive.parent.mkdir(parents=True)
        self.mark = highlight(self.db, dict(self.anchor, start=2, end=2, start_offset=0, end_offset=7, color='blue'))
        self.study = export_study(self.db)
        self.study['highlights'][0]['note_uid'] = None
        self.study['highlights'][0]['extension_kept'] = {'unknown': ['keep', 1]}
        self.original = copy.deepcopy(self.study['highlights'][0])
        self.archive.write_text(json.dumps(self.study))
        self.file.write_text(fixture.SOURCE.replace('Another phrase of grace.', 'Changed words now.'))
        current = parse_chapter(self.file)
        self.library = self.native / 'Library.sqlite'
        with closing(sqlite3.connect(self.library)) as lib, lib:
            lib.executescript('''CREATE TABLE chapters(resource TEXT, book TEXT, chapter INTEGER, book_order INTEGER,
                                 testament TEXT, hash TEXT, PRIMARY KEY(resource,book,chapter));
                                 CREATE TABLE verses(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT,
                                 missing INTEGER, PRIMARY KEY(resource,book,chapter,verse));''')
            lib.execute('INSERT INTO chapters VALUES(?,?,?,?,?,?)', ('NASB95', current['book'], current['chapter'], current['book_order'], current['testament'], current['hash']))
            lib.executemany('INSERT INTO verses VALUES(?,?,?,?,?,?)', [('NASB95', current['book'], current['chapter'], v, t, m) for v, t, m in current['verses']])
        self.cache = self.root / 'cache'
        self.ops = self.native / 'Ops'
        for target, value in [('ARCHIVE', self.archive), ('CACHE', self.cache), ('DEFAULT_SOURCE', self.source),
                              ('INBOX', self.native / 'Inbox'), ('REFERENCE', self.root / 'reference')]:
            patch = mock.patch('server.native.' + target, value); patch.start(); self.addCleanup(patch.stop)
        patch = mock.patch('server.ops.OPS', self.ops); patch.start(); self.addCleanup(patch.stop)
        patch = mock.patch.dict('os.environ', {'WORDS_OF_LIFE_NATIVE_LIBRARY': str(self.library)})
        patch.start(); self.addCleanup(patch.stop)

    def tearDown(self):
        import test_store as fixture
        fixture.StoreTests.tearDown(self)

    def command(self, *args):
        import io
        import json
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['--native', *args, '--json'], out, err)
        self.assertEqual(code, 0, err.getvalue())
        return json.loads(out.getvalue())

    def make_split_surrogate_mark(self):
        import json
        import sqlite3
        import test_store as fixture
        from server.store import connect, import_source, highlight, export_study, parse_chapter
        self.file.write_text(fixture.SOURCE.replace('Another phrase of grace.', 'abc'))
        with closing(connect(self.root / 'unicode')) as db:
            import_source(db, self.source)
            mark = highlight(db, dict(self.anchor, source_hash=parse_chapter(self.file)['hash'],
                                      start=2, end=2, start_offset=1, end_offset=2, color='blue'))
            self.archive.write_text(json.dumps(export_study(db)))
        self.file.write_text(fixture.SOURCE.replace('Another phrase of grace.', '😀c'))
        current = parse_chapter(self.file)
        with closing(sqlite3.connect(self.library)) as db, db:
            db.execute('UPDATE chapters SET hash=?', (current['hash'],))
            db.executemany('UPDATE verses SET text=?,missing=? WHERE verse=?', [(t, m, v) for v, t, m in current['verses']])
        return mark

    def test_wol_marks_lists_split_surrogate_as_unanchored_without_relaxing_writes(self):
        from server.store import connect, highlight
        mark = self.make_split_surrogate_mark()
        archive_before, library_before = self.archive.read_bytes(), self.library.read_bytes()
        result = self.command('marks', '--unanchored')
        self.assertEqual([m['id'] for m in result['marks']], [mark['id']])
        self.assertTrue(result['marks'][0]['unanchored'])
        self.assertEqual(self.archive.read_bytes(), archive_before)
        self.assertEqual(self.library.read_bytes(), library_before)
        # A write with the current hash still rejects an offset inside a surrogate pair.
        with closing(connect(self.cache / 'data')) as db:
            current_hash = db.execute('SELECT hash FROM chapters').fetchone()[0]
            with self.assertRaisesRegex(ValueError, 'Selection splits a Unicode character'):
                highlight(db, dict(self.anchor, source_hash=current_hash, start=2, end=2,
                                   start_offset=1, end_offset=2, color='blue'))

    def test_mcp_highlights_lists_split_surrogate_as_unanchored(self):
        from server import mcp
        from unittest import mock
        mark = self.make_split_surrogate_mark()
        archive_before, library_before = self.archive.read_bytes(), self.library.read_bytes()
        with mock.patch.object(mcp, 'NATIVE', True):
            result = mcp.call_tool(self.root / 'unused', 'highlights', {'unanchored': True})
        self.assertFalse(result.get('isError'), result)
        self.assertEqual([m['id'] for m in result['structuredContent']['marks']], [mark['id']])
        self.assertTrue(result['structuredContent']['marks'][0]['unanchored'])
        self.assertEqual(self.archive.read_bytes(), archive_before)
        self.assertEqual(self.library.read_bytes(), library_before)

    def test_wol_marks_reads_the_raw_foreign_highlight_without_losing_it(self):
        import json
        import sqlite3
        from server import unanchored_marks
        archive_before, library_before = self.archive.read_bytes(), self.library.read_bytes()
        result = self.command('marks', '--unanchored')
        self.assertEqual([m['id'] for m in result['marks']], [self.mark['id']])
        self.assertTrue(result['marks'][0]['unanchored'])
        self.assertEqual(result['marks'][0]['quote'], self.original['quote'])
        with closing(sqlite3.connect(self.cache / 'data/study.sqlite3')) as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM marks').fetchone()[0], 0)
        separate = json.loads((self.cache / 'data' / unanchored_marks.FILE).read_text())
        self.assertEqual(separate['highlights'], [self.original], 'all anchor and unknown fields survive')
        self.assertEqual(separate['outside_copy'], [self.mark['id']])
        self.assertEqual(self.archive.read_bytes(), archive_before)
        self.assertEqual(self.library.read_bytes(), library_before)

    def test_mcp_highlights_builds_the_real_native_copy_with_one_stale_highlight(self):
        from server import mcp
        from unittest import mock
        with mock.patch.object(mcp, 'NATIVE', True):
            result = mcp.call_tool(self.root / 'unused', 'highlights', {'unanchored': True})
        self.assertFalse(result.get('isError'), result)
        self.assertEqual([m['id'] for m in result['structuredContent']['marks']], [self.mark['id']])

    def test_wol_place_mark_submits_without_restoring_a_cache(self):
        import json
        from unittest import mock
        op = dict(op='placeMark', highlight=self.mark['id'], passage='Example 1:2', words='Changed')
        with mock.patch('server.native.native_home', side_effect=AssertionError('Ops must not need a restored read copy')):
            result = self.command('ops', '--ops', json.dumps([op]), '--model', 'test-model', '--request', 'place the mark',
                                  '--timeout', '0', '--no-open')
        self.assertEqual(result['status'], 'sent')
        self.assertEqual(json.loads(next(self.ops.glob('*.json')).read_text())['ops'], [op])
        self.assertFalse(self.cache.exists())

    def test_mcp_place_mark_also_submits_without_a_read_copy(self):
        import json
        from unittest import mock
        from server import mcp
        op = dict(op='placeMark', highlight=self.mark['id'], passage='Example 1:2', words='Changed')
        with mock.patch.object(mcp, 'NATIVE', True), mock.patch('server.native.native_home', side_effect=AssertionError('No copy for ops')):
            result = mcp.call_tool(self.root / 'unused', 'change_study', dict(ops=[op], model='test-model', request='place the mark', wait_seconds=0))
        self.assertFalse(result.get('isError'), result)
        self.assertEqual(result['structuredContent']['status'], 'sent')
        self.assertEqual(json.loads(next(self.ops.glob('*.json')).read_text())['ops'], [op])
        self.assertFalse(self.cache.exists())

    def test_agreeing_old_hash_is_listed_anchored_but_not_restored_with_a_false_hash(self):
        import sqlite3
        import test_store as fixture
        from server.store import parse_chapter
        # The chapter hash changes elsewhere; this highlight's quote and both contexts agree.
        self.file.write_text(fixture.SOURCE.replace('Grace and gracious words.', 'Other synthetic final words.'))
        current = parse_chapter(self.file)
        with closing(sqlite3.connect(self.library)) as db, db:
            db.execute('UPDATE chapters SET hash=?', (current['hash'],))
            db.executemany('UPDATE verses SET text=?,missing=? WHERE verse=?', [(t, m, v) for v, t, m in current['verses']])
        self.assertEqual(self.command('marks', '--unanchored')['marks'], [])
        result = self.command('marks')
        self.assertEqual([m['id'] for m in result['marks']], [self.mark['id']])
        self.assertFalse(result['marks'][0]['unanchored'])
        with closing(sqlite3.connect(self.cache / 'data/study.sqlite3')) as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM marks').fetchone()[0], 0)

    def test_device_library_change_invalidates_the_classification_without_an_archive_edit(self):
        import sqlite3
        import test_store as fixture
        from server.store import parse_chapter
        self.assertEqual(len(self.command('marks', '--unanchored')['marks']), 1)
        archive_before = self.archive.read_bytes()
        # Only the device text goes back to A. The vault and archive are unchanged.
        old_path = self.root / 'old.md'; old_path.write_text(fixture.SOURCE)
        old = parse_chapter(old_path)
        with closing(sqlite3.connect(self.library)) as db, db:
            db.execute('UPDATE chapters SET hash=?', (old['hash'],))
            db.executemany('UPDATE verses SET text=?,missing=? WHERE verse=?', [(t, m, v) for v, t, m in old['verses']])
        self.assertEqual(self.command('marks', '--unanchored')['marks'], [])
        self.assertEqual(self.archive.read_bytes(), archive_before)
        with closing(sqlite3.connect(self.cache / 'data/study.sqlite3')) as db:
            self.assertEqual(db.execute('SELECT id FROM marks').fetchone()[0], self.mark['id'])

    def test_foreign_mark_links_and_filing_survive_beside_current_marks(self):
        import json
        import sqlite3
        from server.store import connect, import_source, highlight, save_note, export_study
        from server import unanchored_marks
        current = connect(self.root / 'current')
        try:
            import_source(current, self.source)
            anchor = dict(resource='NASB95', book='Example', chapter=1, start=2, end=2, start_offset=0, end_offset=7,
                          source_hash=current.execute('SELECT hash FROM chapters').fetchone()[0])
            visible = highlight(current, dict(anchor, color='green'))
            save_note(current, dict(anchor, body='A synthetic note on the current device words'))
            study = export_study(current)
        finally:
            current.close()
        study['highlights'].append(self.original)
        # A native association with a mark now on another text must not block its note's read.
        study['notes'][0]['highlight_id'] = self.mark['id']
        stamp = self.original['created_at']
        study['notebooks'] = [dict(id='nb', name='Synthetic notebook', created_at=stamp, updated_at=stamp, deleted_at=None)]
        study['tags'] = [dict(id='tag', name='Synthetic tag', created_at=stamp, updated_at=stamp, deleted_at=None)]
        study['notebook_items'] = [dict(item_type='highlight', item_id=m['id'], notebook_id='nb', assigned_at=stamp) for m in study['highlights']]
        study['tag_items'] = [dict(item_type='highlight', item_id=m['id'], tag_id='tag', assigned_at=stamp) for m in study['highlights']]
        study['review_items'] = [dict(item_type='highlight', item_id=self.mark['id'], extension_kept='review metadata')]
        self.archive.write_text(json.dumps(study))
        archive_before = self.archive.read_bytes()
        result = self.command('marks')
        self.assertEqual({m['id']: m['unanchored'] for m in result['marks']}, {self.mark['id']: True, visible['id']: False})
        self.assertEqual([m['id'] for m in self.command('marks', '--unanchored')['marks']], [self.mark['id']])
        separate = json.loads((self.cache / 'data' / unanchored_marks.FILE).read_text())
        self.assertEqual(separate['highlights'], study['highlights'])
        self.assertEqual(separate['note_links'], [dict(note_id=study['notes'][0]['id'], highlight_id=self.mark['id'])])
        for section in ('notebook_items', 'tag_items', 'review_items'):
            self.assertEqual(separate['filing'][section], [r for r in study[section] if r['item_id'] == self.mark['id']])
        with closing(sqlite3.connect(self.cache / 'data/study.sqlite3')) as db:
            self.assertEqual(db.execute('SELECT id FROM marks').fetchall(), [(visible['id'],)])
            self.assertEqual(db.execute('SELECT highlight_id FROM notes').fetchall(), [(None,)])
            self.assertEqual(db.execute('SELECT item_id FROM item_notebooks').fetchall(), [(visible['id'],)])
            self.assertEqual(db.execute('SELECT item_id FROM item_tags').fetchall(), [(visible['id'],)])
        self.assertEqual(self.archive.read_bytes(), archive_before)

    def test_missing_sidecar_is_rebuilt_and_missing_device_text_stays_unknown(self):
        from server import unanchored_marks
        self.assertEqual(len(self.command('marks', '--unanchored')['marks']), 1)
        sidecar = self.cache / 'data' / unanchored_marks.FILE
        sidecar.unlink()
        self.assertEqual(len(self.command('marks', '--unanchored')['marks']), 1)
        self.assertTrue(sidecar.exists())
        self.library.unlink()
        self.assertEqual(self.command('marks', '--unanchored')['marks'], [])
        result = self.command('marks')
        self.assertEqual([m['id'] for m in result['marks']], [self.mark['id']])
        self.assertIsNone(result['marks'][0]['unanchored'], 'the vault cannot stand in for missing device words')

    def test_a_stale_note_still_refuses_the_copy_and_plain_restore_stays_strict(self):
        import json
        from server.native import native_home
        from server.store import save_note, export_study, connect, import_source, restore_study
        save_note(self.db, dict(self.anchor, body='Synthetic note on the older text'))
        self.archive.write_text(json.dumps(export_study(self.db)))
        with self.assertRaisesRegex(ValueError, 'vault no longer has.*Example 1'):
            native_home()
        target = connect(self.root / 'strict-restore')
        try:
            import_source(target, self.source)
            with self.assertRaises(ValueError):
                restore_study(target, self.study)
        finally:
            target.close()
