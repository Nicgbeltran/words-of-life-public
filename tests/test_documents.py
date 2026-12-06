import unittest
import test_store as fixture
from server.store import import_source, save_note, highlight, write_archive, utf16_length
from server.organization import save_container, remove_container, organize
from server.documents import study_document, emphasize, escape, safe_filename

# A second synthetic book, ordered after the fixture's "Example".
LATER = fixture.SOURCE.replace('book: "Example"', 'book: "Later"').replace('book_order: 1', 'book_order: 2') \
    .replace('Example 1:', 'Later 1:').replace('# Example 1', '# Later 1')


class DocumentTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def words(self, start, end, verse=1, **extra):
        return {**self.anchor, 'start': verse, 'end': verse, 'start_offset': start, 'end_offset': end, **extra}

    def test_notebook_document_orders_merges_and_skips_trash(self):
        book = save_container(self.db, 'notebook', {'name': 'Grace study'})
        mark = highlight(self.db, {**self.words(6, 12), 'color': 'gold', 'notebook_id': book['id']})
        organize(self.db, {'items': [{'type': 'highlight', 'id': mark['id']}], 'add_tags': ['Key', 'words']})
        save_note(self.db, {**self.words(6, 12), 'highlight_id': mark['id'], 'body': 'About **this** phrase.',
                            'notebook_id': book['id'], 'tags': ['words', 'Grace']})
        highlight(self.db, {**self.words(0, 5, verse=4), 'color': 'blue', 'style': 'box', 'notebook_id': book['id']})
        gone = save_note(self.db, {**self.words(0, 5), 'body': 'Trashed', 'notebook_id': book['id']})
        self.db.execute('UPDATE notes SET deleted_at=? WHERE id=?', ('2026-10-03', gone['id']))
        self.db.commit()
        save_note(self.db, {**self.words(8, 13, verse=2), 'body': 'Not in this notebook'})
        doc = study_document(self.db, {'notebook_id': book['id']})
        self.assertEqual(doc['title'], 'Grace study')
        self.assertEqual(doc['counts'], {'notes': 1, 'highlights': 2})
        entries = [e for s in doc['sections'] for e in s['entries']]
        self.assertEqual([(e['type'], e['reference'], e['quote']) for e in entries],
                         [('note', 'Example 1:1', 'phrase'), ('highlight', 'Example 1:4', 'Grace')])
        self.assertEqual(entries[0]['highlight']['color_name'], 'Yellow')
        self.assertEqual(entries[0]['tags'], ['Grace', 'Key', 'words'])
        md = doc['markdown']
        self.assertTrue(md.startswith('# Grace study\n\nNASB95 · 1 note · 2 highlights · Exported '))
        self.assertIn('## Example 1\n\n### Example 1:1\n\n> phrase\n\n_Yellow highlighter · Tags: Grace, Key, words_\n\nAbout **this** phrase.\n', md)
        self.assertIn('### Example 1:4\n\n> Grace\n\n_Blue box_\n', md)
        self.assertNotIn('Notebook:', md)
        self.assertNotIn('Trashed', md)
        self.assertNotIn('Not in this notebook', md)
        self.assertTrue(md.rstrip().endswith('Personal study, exported from Words of Life.'))

    def test_a_topic_introduction_opens_its_document(self):
        from server.daily import save_description
        book = save_container(self.db, 'notebook', {'name': 'Adoption'})
        save_note(self.db, {**self.words(6, 12), 'body': 'Sons, not slaves.', 'notebook_id': book['id']})
        save_description(self.db, {'kind': 'notebook', 'id': book['id'], 'description': 'What it means to be **adopted**.'})
        doc = study_document(self.db, {'notebook_id': book['id']})
        self.assertEqual(doc['introduction'], 'What it means to be **adopted**.')
        self.assertIn('Exported ', doc['markdown'].split('What it means to be **adopted**.')[0])
        # The workspace passes the introduction with its item list; an explicit one wins.
        items = study_document(self.db, {'items': [], 'introduction': 'Chosen words'})
        self.assertIn('Chosen words', items['markdown'])
        self.assertEqual(study_document(self.db, {'items': []})['introduction'], '')
        write_archive(self.db, self.root / 'Archive')
        self.assertIn('What it means to be **adopted**.', (self.root / 'Archive/Notebooks/Adoption.md').read_text())

    def test_explicit_items_follow_bible_order_and_label_mixed_notebooks(self):
        (self.source / 'Later 01.md').write_text(LATER)
        import_source(self.db, self.source)
        later_hash = self.db.execute("SELECT hash FROM chapters WHERE book='Later'").fetchone()[0]
        book = save_container(self.db, 'notebook', {'name': 'One'})
        late = save_note(self.db, {**self.words(0, 5), 'book': 'Later', 'source_hash': later_hash, 'body': 'Later note',
                                   'notebook_id': book['id']})
        early = save_note(self.db, {**self.words(0, 7, verse=2), 'body': 'Early note'})
        mark = highlight(self.db, {**self.words(0, 5), 'color': 'red'})
        doc = study_document(self.db, {'title': '  My  pick ', 'items': [
            {'type': 'note', 'id': late['id']}, {'type': 'note', 'id': early['id']}, {'type': 'highlight', 'id': mark['id']}]})
        self.assertEqual(doc['title'], 'My pick')
        self.assertEqual(doc['filename'], 'My pick.md')
        self.assertEqual([s['title'] for s in doc['sections']], ['Example 1', 'Later 1'])
        self.assertEqual([e['reference'] for s in doc['sections'] for e in s['entries']],
                         ['Example 1:1', 'Example 1:2', 'Later 1:1'])
        self.assertIn('_Notebook: One_', doc['markdown'])
        for bad in [{'items': [{'type': 'note', 'id': 'missing'}]}, {'items': [{'type': 'verse', 'id': late['id']}]},
                    {'items': 'all'}, {'items': [{'type': 'note', 'id': 'x'}] * 2001}]:
            with self.subTest(bad=str(bad)[:40]), self.assertRaises(ValueError):
                study_document(self.db, bad)

    def test_full_verses_bold_the_exact_words_and_escape_scripture(self):
        cross = save_note(self.db, {**self.anchor, 'start_offset': 6, 'end_offset': 7, 'body': 'Across verses'})
        doc = study_document(self.db, {'items': [{'type': 'note', 'id': cross['id']}], 'full_verses': True})
        self.assertIn('> **1** First **phrase, with “punctuation” and \\<script\\>literal\\</script\\>.**\n>\n'
                      '> **2** **Another** phrase of grace.\n', doc['markdown'])
        verses = doc['sections'][0]['entries'][0]['verses']
        self.assertEqual([(v['verse'], v['from'], v['to']) for v in verses], [(1, 6, utf16_length(verses[0]['text'])), (2, 0, 7)])

    def test_tag_scope_highlight_filter_and_removed_scopes(self):
        mark = highlight(self.db, {**self.words(0, 5), 'color': 'green'})
        note = save_note(self.db, {**self.words(6, 12), 'body': 'Tagged note'})
        organize(self.db, {'items': [{'type': 'note', 'id': note['id']}, {'type': 'highlight', 'id': mark['id']}],
                           'add_tags': ['study']})
        tag = self.db.execute("SELECT id FROM tags").fetchone()[0]
        doc = study_document(self.db, {'tag_id': tag})
        self.assertEqual(doc['title'], '#study')
        self.assertEqual(doc['counts'], {'notes': 1, 'highlights': 1})
        self.assertEqual(study_document(self.db, {'tag_id': tag, 'include_marks': False})['counts'],
                         {'notes': 1, 'highlights': 0})
        remove_container(self.db, 'tag', {'id': tag})
        with self.assertRaises(ValueError):
            study_document(self.db, {'tag_id': tag})
        empty = study_document(self.db, {'items': []})
        self.assertIn('_Nothing to show yet._', empty['markdown'])

    def test_markdown_helpers(self):
        self.assertEqual(emphasize('no '), '**no** ')
        self.assertEqual(emphasize('  '), '  ')
        self.assertEqual(escape('*a* _b_ [c] <d> ==e== #f'), '\\*a\\* \\_b\\_ \\[c\\] \\<d\\> \\=\\=e\\=\\= \\#f')
        self.assertEqual(escape('30. men'), '30\\. men')
        self.assertEqual(escape('- list'), '\\- list')
        self.assertEqual(safe_filename('Romans: 8/9 "study"?'), 'Romans- 8-9 -study')
        self.assertEqual(safe_filename('...'), 'Study')

    def test_archive_mirrors_notebooks_and_follows_renames_and_removal(self):
        a = save_container(self.db, 'notebook', {'name': 'Romans/8'})
        save_container(self.db, 'notebook', {'name': 'Romans:8'})
        save_note(self.db, {**self.words(6, 12), 'body': 'Filed', 'notebook_id': a['id']})
        archive = self.root / 'archive'
        write_archive(self.db, archive)
        files = sorted(p.name for p in (archive / 'Notebooks').iterdir())
        self.assertEqual(files, ['Romans-8 (' + self.db.execute("SELECT id FROM notebooks WHERE name='Romans:8'").fetchone()[0][:8] + ').md',
                                 'Romans-8.md'])
        self.assertIn('Filed', (archive / 'Notebooks/Romans-8.md').read_text())
        save_container(self.db, 'notebook', {'id': a['id'], 'name': 'Romans eight'})
        remove_container(self.db, 'notebook', {'id': self.db.execute("SELECT id FROM notebooks WHERE name='Romans:8'").fetchone()[0]})
        write_archive(self.db, archive)
        self.assertEqual(sorted(p.name for p in (archive / 'Notebooks').iterdir()), ['Romans eight.md'])


if __name__ == '__main__':
    unittest.main()
