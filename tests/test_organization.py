import json
import sqlite3
import unittest
import test_store as fixture
from server.store import ARCHIVE_VERSION, SCHEMA_VERSION
from server.store import (connect, import_source, save_note, highlight, export_study, restore_study,
                          erase_highlights, undo_highlight, save_style, write_archive)
from server.organization import (save_container, remove_container, restore_container, purge_container, organize, save_bookmark,
                                 remove_bookmark, record_visit, study_payload, RECENT_LIMIT)


def item(payload, kind, ident):
    return next(i for i in payload['notes' if kind == 'note' else 'highlights'] if i['id'] == ident)


class OrganizationTests(unittest.TestCase):
    # The same synthetic, unlicensed fixture and temporary store as the store tests.
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def note(self, body='A thought', **extra):
        return save_note(self.db, {**self.anchor, 'end': 1, 'start_offset': 6, 'end_offset': 12, 'body': body, **extra})

    def mark(self, start=0, end=12, **extra):
        return highlight(self.db, {**self.anchor, 'end': 1, 'start_offset': start, 'end_offset': end, 'color': 'gold', **extra})

    def test_v3_upgrade_backs_up_and_preserves_study(self):
        mark = self.mark()
        note = self.note(highlight_id=None)
        save_note(self.db, {'id': note['id'], 'base_revision': note['revision'], 'body': 'Second revision'})
        save_style(self.db, dict(name='Promise', palette='Mine', color='blue', style='box'))
        before = export_study(self.db)
        with self.db:
            for table in ['item_notebooks', 'item_tags', 'notebooks', 'tags', 'bookmarks', 'recent_passages']:
                self.db.execute(f'DROP TABLE {table}')
            self.db.execute('PRAGMA user_version=3')
        self.db.close()
        self.db = connect(self.root / 'data')
        after = export_study(self.db)
        for key in ['notes', 'revisions', 'highlights', 'style_presets']:
            self.assertEqual(after[key], before[key])
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], SCHEMA_VERSION)
        with sqlite3.connect(self.root / 'data/before-organization-upgrade.sqlite3') as backup:
            self.assertEqual(backup.execute('PRAGMA user_version').fetchone()[0], 3)
            self.assertEqual(backup.execute('SELECT id FROM marks').fetchone()[0], mark['id'])
            self.assertEqual(backup.execute('SELECT COUNT(*) FROM revisions').fetchone()[0], 2)
        self.assertEqual(self.db.execute('SELECT original FROM chapters').fetchone()[0], fixture.SOURCE.encode())

    def test_notebook_rename_keeps_filing_and_names_are_unique(self):
        book = save_container(self.db, 'notebook', {'name': '  Romans   study '})
        self.assertEqual(book['name'], 'Romans study')
        note = self.note(notebook_id=book['id'])
        save_container(self.db, 'notebook', {'id': book['id'], 'name': 'ROMANS study'})
        save_container(self.db, 'notebook', {'id': book['id'], 'name': 'Romans 8 series'})
        payload = study_payload(self.db)
        self.assertEqual(item(payload, 'note', note['id'])['notebook_id'], book['id'])
        self.assertEqual(payload['notebooks'][0]['name'], 'Romans 8 series')
        with self.assertRaises(ValueError):
            save_container(self.db, 'notebook', {'name': 'romans 8 SERIES'})
        for bad in ['', '   ', 'x' * 81]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                save_container(self.db, 'notebook', {'name': bad})

    def test_an_empty_removed_notebook_or_tag_can_go_for_good(self):
        full = save_container(self.db, 'notebook', {'name': 'Full'})
        empty = save_container(self.db, 'notebook', {'name': 'Empty'})
        written = save_container(self.db, 'notebook', {'name': 'Introduced'})
        self.db.execute("UPDATE notebooks SET description='My own words' WHERE id=?", (written['id'],))
        self.db.commit()
        tag = save_container(self.db, 'tag', {'name': 'spare'})
        note = self.note(notebook_id=full['id'])
        with self.assertRaises(ValueError):  # not in Trash
            purge_container(self.db, 'notebook', {'id': empty['id']})
        for c, kind in [(full, 'notebook'), (empty, 'notebook'), (written, 'notebook'), (tag, 'tag')]:
            remove_container(self.db, kind, {'id': c['id']})
        payload = study_payload(self.db)
        self.assertEqual({n['name']: n['filed'] for n in payload['notebooks']}, {'Full': 1, 'Empty': 0, 'Introduced': 0})
        # Something filed (even a note in Trash) or an introduction keeps it.
        self.db.execute('UPDATE notes SET deleted_at=? WHERE id=?', ('2026-10-04T00:00:00Z', note['id']))
        self.db.commit()
        with self.assertRaisesRegex(ValueError, '1 note or highlight is still filed'):
            purge_container(self.db, 'notebook', {'id': full['id']})
        with self.assertRaisesRegex(ValueError, 'introduction'):
            purge_container(self.db, 'notebook', {'id': written['id']})
        self.assertEqual(purge_container(self.db, 'notebook', {'id': empty['id']}), {'deleted': True})
        self.assertEqual(purge_container(self.db, 'tag', {'id': tag['id']}), {'deleted': True})
        payload = study_payload(self.db)
        self.assertEqual(sorted(n['name'] for n in payload['notebooks']), ['Full', 'Introduced'])
        self.assertEqual(payload['tags'], [])

    def test_removing_notebook_keeps_contents_and_restore_refiles_them(self):
        book = save_container(self.db, 'notebook', {'name': 'Sermon prep'})
        note = self.note(notebook_id=book['id'], tags=['grace'])
        mark = self.mark(notebook_id=book['id'])
        result = remove_container(self.db, 'notebook', {'id': book['id']})
        self.assertEqual(result['items'], 2)
        payload = study_payload(self.db)
        self.assertEqual(item(payload, 'note', note['id'])['body'], 'A thought')
        self.assertIsNone(item(payload, 'note', note['id'])['notebook_id'])
        self.assertIsNone(item(payload, 'highlight', mark['id'])['notebook_id'])
        self.assertEqual(len(item(payload, 'note', note['id'])['tag_ids']), 1)
        self.assertIsNotNone(payload['notebooks'][0]['deleted_at'])
        with self.assertRaises(ValueError):
            organize(self.db, {'items': [{'type': 'note', 'id': note['id']}], 'notebook_id': book['id']})
        # A new notebook may reuse the name; restoring the old one then asks for a rename first.
        other = save_container(self.db, 'notebook', {'name': 'sermon PREP'})
        with self.assertRaises(ValueError):
            restore_container(self.db, 'notebook', {'id': book['id']})
        save_container(self.db, 'notebook', {'id': other['id'], 'name': 'Sermon prep 2'})
        restore_container(self.db, 'notebook', {'id': book['id']})
        payload = study_payload(self.db)
        self.assertEqual(item(payload, 'note', note['id'])['notebook_id'], book['id'])
        self.assertEqual(item(payload, 'highlight', mark['id'])['notebook_id'], book['id'])

    def test_tags_are_reused_case_insensitively_and_removal_hides_only_the_tag(self):
        note = self.note()
        mark = self.mark()
        both = [{'type': 'note', 'id': note['id']}, {'type': 'highlight', 'id': mark['id']}]
        organize(self.db, {'items': both, 'add_tags': ['#Adoption', 'hope']})
        organize(self.db, {'items': both[:1], 'add_tags': ['adoption', 'HOPE']})
        payload = study_payload(self.db)
        self.assertEqual([t['name'] for t in payload['tags']], ['Adoption', 'hope'])
        adoption = payload['tags'][0]['id']
        self.assertEqual(len(item(payload, 'note', note['id'])['tag_ids']), 2)
        organize(self.db, {'items': both[1:], 'remove_tags': [adoption]})
        payload = study_payload(self.db)
        self.assertEqual(len(item(payload, 'highlight', mark['id'])['tag_ids']), 1)
        remove_container(self.db, 'tag', {'id': adoption})
        payload = study_payload(self.db)
        self.assertEqual(len(item(payload, 'note', note['id'])['tag_ids']), 1)
        restore_container(self.db, 'tag', {'id': adoption})
        self.assertEqual(len(item(study_payload(self.db), 'note', note['id'])['tag_ids']), 2)
        with self.assertRaises(ValueError):
            organize(self.db, {'items': [{'type': 'note', 'id': 'missing'}], 'add_tags': ['x']})
        with self.assertRaises(ValueError):
            organize(self.db, {'items': [{'type': 'verse', 'id': note['id']}], 'add_tags': ['x']})

    def test_new_note_filing_is_atomic(self):
        book = save_container(self.db, 'notebook', {'name': 'Gone'})
        remove_container(self.db, 'notebook', {'id': book['id']})
        with self.assertRaises(ValueError):
            self.note(notebook_id=book['id'], tags=['kept?'])
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 0)
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM tags').fetchone()[0], 0)

    def test_restyling_never_refiles_and_new_marks_use_filing_notebook(self):
        book = save_container(self.db, 'notebook', {'name': 'Reading'})
        mark = self.mark(notebook_id=book['id'])
        organize(self.db, {'items': [{'type': 'highlight', 'id': mark['id']}], 'notebook_id': None})
        self.mark(id=mark['id'], style='box', notebook_id=book['id'])
        self.assertIsNone(item(study_payload(self.db), 'highlight', mark['id'])['notebook_id'])

    def test_partial_erase_keeps_filing_on_both_fragments_and_undo_cleans_up(self):
        book = save_container(self.db, 'notebook', {'name': 'Words'})
        mark = self.mark(notebook_id=book['id'])
        organize(self.db, {'items': [{'type': 'highlight', 'id': mark['id']}], 'add_tags': ['key word']})
        action = erase_highlights(self.db, {**self.anchor, 'end': 1, 'start_offset': 3, 'end_offset': 8})
        fragments = study_payload(self.db)['highlights']
        self.assertEqual(len(fragments), 2)
        for fragment in fragments:
            self.assertEqual(fragment['notebook_id'], book['id'])
            self.assertEqual(len(fragment['tag_ids']), 1)
        undo_highlight(self.db, {'id': action['action_id']})
        restored = study_payload(self.db)['highlights']
        self.assertEqual([(h['id'], h['notebook_id']) for h in restored], [(mark['id'], book['id'])])
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM item_notebooks').fetchone()[0], 1)
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM item_tags').fetchone()[0], 1)

    def test_removed_highlight_comes_back_filed_after_undo(self):
        book = save_container(self.db, 'notebook', {'name': 'Words'})
        mark = self.mark(notebook_id=book['id'])
        removed = highlight(self.db, {**self.anchor, 'end': 1, 'start_offset': 0, 'end_offset': 12, 'id': mark['id'], 'color': None})
        self.assertEqual(export_study(self.db)['notebook_items'], [])
        undo_highlight(self.db, {'id': removed['action_id']})
        self.assertEqual(item(study_payload(self.db), 'highlight', mark['id'])['notebook_id'], book['id'])

    def test_bookmarks_validate_deduplicate_rename_and_remove(self):
        chapter = save_bookmark(self.db, {'book': 'Example', 'chapter': 1})
        verses = save_bookmark(self.db, {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 2})
        self.assertEqual(save_bookmark(self.db, {'book': 'Example', 'chapter': 1})['id'], chapter['id'])
        self.assertNotEqual(chapter['id'], verses['id'])
        save_bookmark(self.db, {'id': verses['id'], 'label': '  Opening  words '})
        marks = {b['id']: b for b in study_payload(self.db)['bookmarks']}
        self.assertEqual(marks[verses['id']]['label'], 'Opening words')
        self.assertEqual((marks[chapter['id']]['start'], marks[chapter['id']]['end']), (None, None))
        for bad in [{'book': 'Example', 'chapter': 2}, {'book': 'Nope', 'chapter': 1},
                    {'book': 'Example', 'chapter': 1, 'start': 4, 'end': 2}, {'book': 'Example', 'chapter': 1, 'start': 9},
                    {'book': 'Example', 'chapter': '1'}, {'book': 'Example', 'chapter': 1, 'end': 2},
                    {'id': verses['id'], 'label': 'x' * 81}]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                save_bookmark(self.db, bad)
        remove_bookmark(self.db, {'id': chapter['id']})
        self.assertEqual([b['id'] for b in study_payload(self.db)['bookmarks']], [verses['id']])

    def test_recent_passages_move_to_top_and_are_capped(self):
        for n in range(2, RECENT_LIMIT + 4):
            (self.source / f'Example {n:02}.md').write_text(
                fixture.SOURCE.replace('chapter: 1', f'chapter: {n}').replace('Example 1:', f'Example {n}:'))
        import_source(self.db, self.source)
        for n in range(1, RECENT_LIMIT + 4):
            record_visit(self.db, {'book': 'Example', 'chapter': n})
        result = record_visit(self.db, {'book': 'Example', 'chapter': 5, 'verse': 2})
        recent = result['recent']
        self.assertEqual(len(recent), RECENT_LIMIT)
        self.assertEqual((recent[0]['chapter'], recent[0]['verse']), (5, 2))
        self.assertEqual(recent[1]['chapter'], RECENT_LIMIT + 3)
        self.assertNotIn(1, [r['chapter'] for r in recent])
        with self.assertRaises(ValueError):
            record_visit(self.db, {'book': 'Example', 'chapter': 1, 'verse': 99})

    def test_v4_archive_round_trip_keeps_removed_containers_and_bookmarks(self):
        kept = save_container(self.db, 'notebook', {'name': 'Kept'})
        gone = save_container(self.db, 'notebook', {'name': 'Removed'})
        note = self.note(notebook_id=kept['id'], tags=['joy', 'hope'])
        mark = self.mark(notebook_id=gone['id'])
        remove_container(self.db, 'notebook', {'id': gone['id']})
        doomed = self.mark(20, 25, notebook_id=kept['id'])
        highlight(self.db, {**self.anchor, 'end': 1, 'start_offset': 20, 'end_offset': 25, 'id': doomed['id'], 'color': None})
        save_bookmark(self.db, {'book': 'Example', 'chapter': 1, 'start': 2, 'label': 'Grace'})
        archive = export_study(self.db)
        self.assertEqual(archive['schema_version'], ARCHIVE_VERSION)
        self.assertNotIn(doomed['id'], [a['item_id'] for a in archive['notebook_items']])
        target = connect(self.root / 'restored')
        try:
            import_source(target, self.source)
            restore_study(target, json.loads(json.dumps(archive)))
            restored = export_study(target)
            for key in ['notes', 'revisions', 'highlights', 'notebooks', 'tags', 'notebook_items', 'tag_items', 'bookmarks']:
                self.assertEqual(restored[key], archive[key], key)
            payload = study_payload(target)
            self.assertEqual(item(payload, 'note', note['id'])['notebook_id'], kept['id'])
            self.assertIsNone(item(payload, 'highlight', mark['id'])['notebook_id'])
            restore_container(target, 'notebook', {'id': gone['id']})
            self.assertEqual(item(study_payload(target), 'highlight', mark['id'])['notebook_id'], gone['id'])
            with self.assertRaises(ValueError):
                restore_study(target, archive)
        finally:
            target.close()

    def test_bad_v4_archive_restores_nothing(self):
        book = save_container(self.db, 'notebook', {'name': 'Kept'})
        self.note(notebook_id=book['id'])
        for patch in [{'notebook_items': [{'item_type': 'note', 'item_id': 'missing', 'notebook_id': book['id'], 'assigned_at': ''}]},
                      {'notebooks': []},
                      {'bookmarks': [{'id': 'b', 'resource': 'NASB95', 'book': 'Example', 'chapter': 1, 'start': 7, 'end': 7,
                                      'label': '', 'created_at': '', 'updated_at': ''}]}]:
            archive = {**export_study(self.db), **patch}
            target = connect(self.root / f'bad-{len(patch)}-{list(patch)[0]}')
            try:
                import_source(target, self.source)
                with self.subTest(patch=list(patch)), self.assertRaises(ValueError):
                    restore_study(target, archive)
                self.assertEqual(target.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 0)
                self.assertEqual(target.execute('SELECT COUNT(*) FROM notebooks').fetchone()[0], 0)
            finally:
                target.close()

    def test_version_three_archive_still_restores(self):
        note = self.note()
        archive = export_study(self.db)
        archive['schema_version'] = 3
        for key in ['notebooks', 'tags', 'notebook_items', 'tag_items', 'bookmarks']:
            archive.pop(key)
        target = connect(self.root / 'v3-restored')
        try:
            import_source(target, self.source)
            restore_study(target, archive)
            self.assertEqual(export_study(target)['notes'][0]['id'], note['id'])
        finally:
            target.close()

    def test_markdown_archive_lists_notebook_and_tags(self):
        book = save_container(self.db, 'notebook', {'name': 'Romans: "the" study'})
        note = self.note(notebook_id=book['id'], tags=['zeal', 'Adoption'])
        write_archive(self.db, self.root / 'archive')
        text = (self.root / 'archive/Notes' / f"{note['id']}.md").read_text()
        self.assertIn('notebook: "Romans: \\"the\\" study"\n', text)
        self.assertIn('tags: ["Adoption", "zeal"]\n', text)
        plain = self.note('Unfiled', start_offset=0, end_offset=5)
        write_archive(self.db, self.root / 'archive')
        text = (self.root / 'archive/Notes' / f"{plain['id']}.md").read_text()
        self.assertIn('notebook: null\ntags: []\n', text)


if __name__ == '__main__':
    unittest.main()
