import contextlib
import io
import json
import sqlite3
from contextlib import closing
import unittest
import test_store as fixture
from server.store import ARCHIVE_VERSION, SCHEMA_VERSION
from server.store import Conflict, connect, export_study, import_source, restore_study, save_note, highlight, write_archive
from server.organization import save_container, remove_container
from server.drafts import (accept_draft, anchor_for_words, dismiss_draft, draft_rows, propose_edit, propose_note)
from server import cli

WHO = dict(model='claude-test', request='Please draft something', author='Claude')


class DraftTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def words(self, text, start=1, end=1, occurrence=None):
        return anchor_for_words(self.db, 'NASB95', 'Example', 1, start, end, text, occurrence)

    def draft(self, data_id):
        return next(d for d in draft_rows(self.db) if d['id'] == data_id)

    def test_v4_upgrade_backs_up_and_keeps_revisions(self):
        note = save_note(self.db, {**self.anchor, 'body': 'Before drafts'})
        before = export_study(self.db)
        with self.db:
            self.db.execute('DROP TABLE drafts')
            self.db.execute('ALTER TABLE revisions DROP COLUMN draft_id')
            self.db.execute('PRAGMA user_version=4')
        self.db.close()
        self.db = connect(self.root / 'data')
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], SCHEMA_VERSION)
        after = export_study(self.db)
        self.assertEqual(after['notes'], before['notes'])
        self.assertEqual([dict(r, draft_id=None) for r in before['revisions']], after['revisions'])
        with closing(sqlite3.connect(self.root / 'data/before-drafts-upgrade.sqlite3')) as backup:
            self.assertEqual(backup.execute('PRAGMA user_version').fetchone()[0], 4)
            self.assertEqual(backup.execute('SELECT id FROM notes').fetchone()[0], note['id'])

    def test_words_anchor_exactly_across_verses_spacing_and_quotes(self):
        a = self.words('phrase,   with "punctuation"')
        self.assertEqual((a['start'], a['start_offset'], a['quote']), (1, 6, 'phrase, with “punctuation”'))
        across = self.words('literal</script>. Another', 1, 2)
        self.assertEqual((across['start'], across['end'], across['quote']), (1, 2, 'literal</script>.\nAnother'))
        self.assertEqual(self.words('grace.', 2, 2)['end_offset'], 24)
        whole = self.words('Another phrase of grace.', 1, 2)
        self.assertEqual((whole['start'], whole['end'], whole['start_offset']), (2, 2, 0))
        self.assertEqual(self.words('phrase', 1, 2, occurrence=2)['start'], 2)
        for text, start, end, occurrence in [('phrase', 1, 2, None), ('phrase', 1, 2, 3), ('nowhere', 1, 1, None),
                                             ('Grace', 2, 4, None), ('', 1, 1, None)]:
            with self.subTest(text=text), self.assertRaises(ValueError):
                self.words(text, start, end, occurrence)

    def test_new_note_draft_waits_then_accepting_makes_a_filed_note_with_provenance(self):
        book = save_container(self.db, 'notebook', {'name': 'Study'})
        mark = highlight(self.db, {**self.words('phrase'), 'color': 'gold'})
        d = propose_note(self.db, {**self.words('phrase'), 'body': 'Draft text', 'highlight_id': mark['id'],
                                   'notebook_id': book['id'], 'tags': ['#Grace'], **WHO, 'sources': ['Example 1:2']})
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 0)
        again = propose_note(self.db, {**self.words('phrase'), 'body': 'Draft text', **WHO, 'request': 'other wording'})
        self.assertEqual(again, {'id': d['id'], 'existing': True})
        waiting = self.draft(d['id'])
        self.assertEqual((waiting['status'], waiting['tags'], waiting['sources']), ('pending', ['Grace'], ['Example 1:2']))
        note = accept_draft(self.db, {'id': d['id']})
        saved = self.db.execute('SELECT n.*,r.body,r.draft_id FROM notes n JOIN revisions r ON r.id=n.revision').fetchone()
        self.assertEqual((saved['id'], saved['body'], saved['draft_id'], saved['highlight_id'], saved['quote']),
                         (note['id'], 'Draft text', d['id'], mark['id'], 'phrase'))
        accepted = self.draft(d['id'])
        self.assertEqual((accepted['status'], accepted['edited'], accepted['result_note_id']), ('accepted', 0, note['id']))
        self.assertEqual(self.db.execute('SELECT notebook_id FROM item_notebooks').fetchone()[0], book['id'])
        self.assertEqual(self.db.execute('SELECT name FROM tags').fetchone()[0], 'Grace')
        with self.assertRaises(ValueError):
            accept_draft(self.db, {'id': d['id']})

    def test_editing_a_draft_before_saving_marks_it_edited(self):
        d = propose_note(self.db, {**self.words('Grace', 4, 4), 'body': 'Rough draft', **WHO})
        with self.assertRaises(ValueError):  # the editor must keep the draft's exact words
            save_note(self.db, {**self.words('words', 4, 4), 'body': 'Mine', 'draft_id': d['id']})
        note = save_note(self.db, {**self.words('Grace', 4, 4), 'body': 'My own version', 'draft_id': d['id']})
        self.assertEqual(self.draft(d['id'])['edited'], 1)
        self.assertEqual(self.db.execute('SELECT draft_id FROM revisions WHERE note_id=?', (note['id'],)).fetchone()[0], d['id'])

    def test_edit_drafts_respect_revisions_trash_and_reviewer_view(self):
        n1 = save_note(self.db, {**self.anchor, 'body': 'First'})
        with self.assertRaises(ValueError):
            propose_edit(self.db, {'note_id': n1['id'], 'body': 'First', **WHO})
        d = propose_edit(self.db, {'note_id': n1['id'], 'body': 'First, expanded', **WHO})
        n2 = save_note(self.db, {'id': n1['id'], 'base_revision': n1['revision'], 'body': 'First, changed by hand'})
        row = self.draft(d['id'])
        self.assertEqual((row['base_body'], row['current_body'], row['note_revision']), ('First', 'First, changed by hand', n2['revision']))
        with self.assertRaises(Conflict):  # the reviewer saw an older version
            accept_draft(self.db, {'id': d['id'], 'base_revision': n1['revision']})
        result = accept_draft(self.db, {'id': d['id'], 'base_revision': n2['revision']})
        history = [r[0] for r in self.db.execute('SELECT body FROM revisions WHERE note_id=? ORDER BY created_at', (n1['id'],))]
        self.assertEqual(history, ['First', 'First, changed by hand', 'First, expanded'])
        self.assertEqual(result['id'], n1['id'])
        copy = propose_edit(self.db, {'note_id': n1['id'], 'base_revision': n1['revision'], 'body': 'First, expanded', **WHO})
        with self.assertRaises(ValueError):  # the note already says this
            accept_draft(self.db, {'id': copy['id'], 'base_revision': result['revision']})
        with self.assertRaises(ValueError):  # a draft for one note cannot be saved onto another
            other = propose_edit(self.db, {'note_id': n1['id'], 'body': 'Another idea', **WHO})
            n3 = save_note(self.db, {**self.anchor, 'body': 'Other note'})
            save_note(self.db, {'id': n3['id'], 'base_revision': n3['revision'], 'body': 'x', 'draft_id': other['id']})
        self.db.execute('UPDATE notes SET deleted_at=? WHERE id=?', ('2026-10-03', n1['id']))
        self.db.commit()
        with self.assertRaises(ValueError):
            propose_edit(self.db, {'note_id': n1['id'], 'body': 'Too late', **WHO})

    def test_dismiss_restore_and_provenance_rules(self):
        d = propose_note(self.db, {**self.words('Grace', 4, 4), 'body': 'Maybe', **WHO})
        dismiss_draft(self.db, {'id': d['id']})
        self.assertEqual(self.draft(d['id'])['status'], 'dismissed')
        with self.assertRaises(ValueError):
            dismiss_draft(self.db, {'id': d['id']})
        dismiss_draft(self.db, {'id': d['id'], 'restore': True})
        self.assertEqual(self.draft(d['id'])['status'], 'pending')
        base = {**self.words('Grace', 4, 4), 'body': 'x'}
        for bad in [dict(model='', request='r'), dict(model='m', request=''), dict(model='m', request='r', sources='x'),
                    dict(model='m', request='r', author='x' * 61), dict(model='m', request='r', highlight_id='nope')]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                propose_note(self.db, {**base, **bad})
        book = save_container(self.db, 'notebook', {'name': 'Gone'})
        remove_container(self.db, 'notebook', {'id': book['id']})
        with self.assertRaises(ValueError):
            propose_note(self.db, {**base, **WHO, 'notebook_id': book['id']})

    def test_archive_v5_round_trip_and_markdown_provenance(self):
        d = propose_note(self.db, {**self.words('phrase'), 'body': 'From a draft', **WHO})
        note = accept_draft(self.db, {'id': d['id']})
        propose_edit(self.db, {'note_id': note['id'], 'body': 'Waiting edit', **WHO})
        write_archive(self.db, self.root / 'archive')
        self.assertIn('drafted_by: "Claude (claude-test)"', (self.root / 'archive/Notes' / f"{note['id']}.md").read_text())
        archive = export_study(self.db)
        self.assertEqual((archive['schema_version'], len(archive['drafts'])), (ARCHIVE_VERSION, 2))
        target = connect(self.root / 'restored')
        try:
            import_source(target, self.source)
            restore_study(target, json.loads(json.dumps(archive)))
            restored = export_study(target)
            for key in ['notes', 'revisions', 'drafts']:
                self.assertEqual(restored[key], archive[key], key)
        finally:
            target.close()
        bad = json.loads(json.dumps(archive))
        bad['drafts'][0]['quote'] = 'changed scripture'
        target = connect(self.root / 'bad')
        try:
            import_source(target, self.source)
            with self.assertRaises(ValueError):
                restore_study(target, bad)
            self.assertEqual(target.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 0)
        finally:
            target.close()


class CliTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def wol(self, *argv, expect=0):
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['--data-home', str(self.root / 'data'), *argv], out, err)
        self.assertEqual(code, expect, err.getvalue())
        return out.getvalue() if expect == 0 else err.getvalue()

    def test_reading_commands(self):
        self.assertIn('2 Another phrase of grace.\n3 [missing from the imported source; no text]\n4 Grace', self.wol('read', 'Example 1:2-4'))
        data = json.loads(self.wol('read', 'Example 1:3', '--json'))
        self.assertEqual(data['chapters'][0]['verses'], [{'verse': 3, 'text': None, 'missing': True}])
        self.assertIn('is not a Bible reference', self.wol('read', 'nonsense here', expect=2))
        self.assertIn('2 verses for grace', self.wol('bible', 'grace'))
        note = save_note(self.db, {**self.anchor, 'end': 1, 'start_offset': 6, 'end_offset': 12, 'body': 'About the “phrase” here'})
        found = json.loads(self.wol('search', 'about phrase', '--json'))
        self.assertEqual([r['id'] for r in found['results']], [note['id']])
        self.assertEqual(json.loads(self.wol('search', 'Example 1:2', '--json'))['total'], 0)
        self.assertEqual(json.loads(self.wol('search', 'Example 1', '--json'))['total'], 1)
        shown = self.wol('note', note['id'][:8])
        self.assertIn('[phrase]', shown)
        self.assertIn('About the “phrase” here', shown)
        self.assertIn('No single note', self.wol('note', 'zzzzzzzz', expect=2))
        self.assertIn('# Notes & highlights', self.wol('export'))

    def test_propose_import_and_review_round_trip(self):
        out = self.wol('propose-note', 'Example 1:2', '--words', 'phrase of grace', '--body', 'A draft',
                       '--model', 'claude-test', '--request', 'Draft a note', '--json')
        draft = json.loads(out)
        self.assertEqual(draft['quote'], 'phrase of grace')
        self.assertIn('appear 2 times', self.wol('propose-note', 'Example 1:1-2', '--words', 'phrase', '--body', 'x',
                                                 '--model', 'm', '--request', 'r', expect=2))
        usage = io.StringIO()
        with contextlib.redirect_stderr(usage), self.assertRaises(SystemExit):
            cli.main(['--data-home', str(self.root / 'data'), 'propose-note', 'Example 1:2', '--body', 'x'])
        self.assertIn('the following arguments are required: --model, --request', usage.getvalue())
        note = accept_draft(self.db, {'id': draft['id']})
        note_file = self.root / 'note.md'
        note_file.write_text(self.wol('note', note['id'], '--markdown').replace('A draft', 'A draft, revised'))
        edit = json.loads(self.wol('import-note', str(note_file), '--model', 'claude-test', '--request', 'Revise', '--json'))
        self.assertEqual((edit['kind'], edit['note_id'], edit['existing']), ('note-edit', note['id'], False))
        self.assertIn('Already waiting', self.wol('import-note', str(note_file), '--model', 'claude-test', '--request', 'Revise'))
        listed = json.loads(self.wol('drafts', '--json'))['drafts']
        self.assertEqual(sorted((d['kind'], d['status']) for d in listed), [('new-note', 'accepted'), ('note-edit', 'pending')])
        self.assertEqual(self.db.execute('SELECT body FROM revisions r JOIN notes n ON n.revision=r.id').fetchone()[0], 'A draft')
        broken = self.root / 'broken.md'
        broken.write_text('no frontmatter')
        self.assertIn('not a Words of Life note file', self.wol('import-note', str(broken), '--model', 'm', '--request', 'r', expect=2))


if __name__ == '__main__':
    unittest.main()
