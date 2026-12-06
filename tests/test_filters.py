import io
import json
import sqlite3
from contextlib import closing
import unittest
from datetime import datetime
import test_store as fixture
from server.store import ARCHIVE_VERSION, SCHEMA_VERSION, connect, export_study, highlight, import_source, restore_study, save_note
from server.organization import remove_container, remove_filter, save_container, save_filter, study_payload
from server.filters import BOOK_GROUPS, check_definition, date_matches, date_range, select
from server import cli
from server.mcp import call_tool


class NoPassageFilterTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def test_no_passage_other_books_and_meaning_filters_share_resource_rules(self):
        stamp = '2026-10-29T10:00:00+00:00'
        def note(ident, resource, attachments=()):
            return dict(id=ident, resource=resource, book='Example', chapter=1, start=1, end=1,
                        quote='Invented words', body='Mercy', created_at=stamp, modified_at=stamp,
                        deleted_at=None, notebook_id=None, tag_ids=[], note_attachments=list(attachments))
        bible = dict(resource='NASB95', book='Example', deleted_at=None)
        outside = dict(resource='other:DRA/TOB', book='TOB', deleted_at=None)
        payload = dict(notes=[note('capture', 'thought:capture'),
                              note('bible-attached', 'thought:bible-attached', [bible]),
                              note('other-attached', 'thought:other-attached', [outside]),
                              note('removed', 'thought:removed', [dict(outside, deleted_at=stamp)]),
                              note('other', 'other:DRA/TOB')], highlights=[], notebooks=[], tags=[])
        def selected(book, query=''):
            definition = check_definition(self.db, dict(view='All', book=book, query=query))
            return {item['id'] for item in select(self.db, payload, definition)}
        self.assertEqual(selected('unplaced'), {'capture', 'removed'})
        self.assertEqual(selected('other'), {'other-attached', 'other'})
        self.assertEqual(selected('Example'), {'bible-attached'})
        mark = dict(note('mark', 'other:DRA/TOB'), color='blue', style='fill',
                    updated_at=stamp, meaning='meaning/mercy', meaning_names=['Mercy'])
        payload['highlights'] = [mark]
        self.assertEqual(selected('other', 'highlight: Mercy'), {'mark'})
        self.assertEqual(selected('unplaced', 'highlight: Mercy'), set())

    def test_no_passage_filter_is_saved_and_reloads_with_same_definition(self):
        definition = check_definition(self.db, {'book': 'unplaced', 'view': 'Notes'})
        save_filter(self.db, {'name': 'No passage yet', 'definition': definition})
        payload = study_payload(self.db)
        self.assertEqual(payload['saved_filters'][0]['definition']['book'], 'unplaced')
        archive = export_study(self.db)
        other = connect(self.root / 'fresh-filter')
        try:
            import_source(other, self.source); restore_study(other, archive)
            self.assertEqual(study_payload(other)['saved_filters'][0]['definition'], definition)
        finally:
            other.close()

LATER = fixture.SOURCE.replace('book: "Example"', 'book: "Later"').replace('book_order: 1', 'book_order: 2') \
    .replace('testament: OT', 'testament: NT').replace('Example 1:', 'Later 1:')


class FilterTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def stamp(self, table, ident, created, changed=None):
        """Backdate an item so date filters have something to tell apart."""
        if table == 'notes':
            self.db.execute('UPDATE notes SET created_at=? WHERE id=?', (created, ident))
            self.db.execute('UPDATE revisions SET created_at=? WHERE note_id=?', (changed or created, ident))
        else:
            self.db.execute('UPDATE marks SET created_at=?, updated_at=? WHERE id=?', (created, changed or created, ident))
        self.db.commit()

    def add_later_book(self):
        (self.source / 'Later 01.md').write_text(LATER)
        import_source(self.db, self.source)
        return self.db.execute("SELECT hash FROM chapters WHERE book='Later'").fetchone()[0]

    def test_definitions_are_validated_and_canonical(self):
        clean = check_definition(self.db, {'view': 'Notes', 'query': 'grace', 'book': 'group:Gospels',
                                           'dates': {'field': 'edited', 'preset': '30d', 'from': None, 'to': ''}})
        self.assertEqual(clean, {'view': 'Notes', 'sort': 'recent', 'query': 'grace', 'book': 'group:Gospels',
                                 'dates': {'field': 'edited', 'preset': '30d'}})
        self.assertEqual(check_definition(self.db, {'dates': {'field': 'created'}}), {'view': 'All', 'sort': 'recent'})
        for bad in [[], {'view': 'Trash'}, {'sort': 'random'}, {'book': 'Nowhere'}, {'book': 'group:Nope'}, {'colour': 'x'},
                    {'dates': {'field': 'when'}}, {'dates': {'field': 'edited', 'preset': '2w'}},
                    {'dates': {'field': 'edited', 'from': '3 Oct'}}, {'query': 5}]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check_definition(self.db, bad)
        self.assertEqual(sum(map(len, BOOK_GROUPS.values())), 66)

    def test_relative_presets_and_inclusive_days_in_local_time(self):
        now = datetime(2026, 10, 3, 15, 0).astimezone()
        day = lambda y, m, d, h=12: datetime(y, m, d, h).astimezone().isoformat()
        self.assertEqual(date_range({'field': 'edited', 'preset': 'today'}, now)[0].date().isoformat(), '2026-10-03')
        self.assertTrue(date_matches(day(2026, 9, 27), day(2026, 9, 27), {'field': 'edited', 'preset': '7d'}, now))
        self.assertFalse(date_matches(day(2026, 9, 26), day(2026, 9, 26), {'field': 'edited', 'preset': '7d'}, now))
        self.assertFalse(date_matches(day(2025, 12, 31, 23), day(2025, 12, 31, 23), {'field': 'created', 'preset': 'year'}, now))
        september = {'field': 'created', 'from': '2026-09-01', 'to': '2026-09-30'}
        self.assertTrue(date_matches(day(2026, 9, 30, 23), day(2026, 10, 2), september, now))
        self.assertFalse(date_matches(day(2026, 10, 1, 0), day(2026, 9, 15), september, now))
        self.assertTrue(date_matches(day(2020, 1, 1), day(2020, 1, 1), None, now))
        # Calendar presets: this month, the whole of last month, this quarter (October–December).
        self.assertTrue(date_matches(day(2026, 10, 1, 0), day(2026, 10, 1, 0), {'field': 'created', 'preset': 'month'}, now))
        self.assertFalse(date_matches(day(2026, 9, 30, 23), day(2026, 9, 30, 23), {'field': 'created', 'preset': 'month'}, now))
        last = {'field': 'edited', 'preset': 'last-month'}
        self.assertTrue(date_matches(day(2026, 9, 1, 0), day(2026, 9, 1, 0), last, now))
        self.assertTrue(date_matches(day(2026, 9, 30, 23), day(2026, 9, 30, 23), last, now))
        self.assertFalse(date_matches(day(2026, 10, 1, 0), day(2026, 10, 1, 0), last, now))
        self.assertFalse(date_matches(day(2026, 8, 31, 23), day(2026, 8, 31, 23), last, now))
        self.assertEqual(date_range({'field': 'edited', 'preset': 'quarter'}, now)[0].date().isoformat(), '2026-10-01')
        self.assertEqual(date_range(last, datetime(2026, 1, 15).astimezone())[0].date().isoformat(), '2025-12-01')
        # Across the November change back to standard time: the 7-day window still starts at local midnight.
        november = datetime(2026, 11, 3, 9, 0).astimezone()
        start = date_range({'field': 'edited', 'preset': '7d'}, november)[0]
        self.assertEqual((start.hour, start.date().isoformat()), (0, '2026-10-28'))

    def test_select_combines_book_dates_notebook_tags_and_words(self):
        later = self.add_later_book()
        book = save_container(self.db, 'notebook', {'name': 'Study'})
        old = save_note(self.db, {**self.anchor, 'body': 'An old grace note', 'notebook_id': book['id'], 'tags': ['Hope']})
        new = save_note(self.db, {**self.anchor, 'source_hash': later, 'book': 'Later', 'body': 'A new grace note'})
        mark = highlight(self.db, {**self.anchor, 'end': 1, 'start_offset': 0, 'end_offset': 5, 'color': 'blue', 'style': 'box'})
        self.stamp('notes', old['id'], '2026-01-05T12:00:00+00:00', '2026-09-20T12:00:00+00:00')
        self.stamp('notes', new['id'], '2026-09-30T12:00:00+00:00')
        self.stamp('marks', mark['id'], '2026-06-01T12:00:00+00:00')
        payload = study_payload(self.db)
        ids = lambda **d: [f['id'] for f in select(self.db, payload, check_definition(self.db, {'sort': 'canon', **d}))]
        self.assertEqual(ids(), [old['id'], mark['id'], new['id']])  # Bible order, notes before highlights
        self.assertEqual(ids(book='nt'), [new['id']])
        self.assertEqual(ids(book='Example', view='Notes'), [old['id']])
        self.assertEqual(ids(dates={'field': 'created', 'from': '2026-09-01'}), [new['id']])
        self.assertEqual(ids(dates={'field': 'edited', 'from': '2026-09-01'}), [old['id'], new['id']])
        self.assertEqual(ids(notebook='unfiled'), [mark['id'], new['id']])
        self.assertEqual(ids(notebook=book['id'], query='grace #hop'), [old['id']])
        self.assertEqual(ids(view='Highlights', color='blue', query='box'), [mark['id']])
        self.assertEqual(ids(view='Highlights', color='gold'), [])
        self.assertEqual(ids(query='Later 1'), [new['id']])
        recent = [f['id'] for f in select(self.db, payload, check_definition(self.db, {'sort': 'recent'}))]
        self.assertEqual(recent, [new['id'], old['id'], mark['id']])
        remove_container(self.db, 'notebook', {'id': book['id']})
        payload = study_payload(self.db)
        self.assertEqual(ids(notebook='unfiled'), [old['id'], mark['id'], new['id']])  # a removed notebook files nothing

    def test_saved_filters_are_named_views_that_round_trip(self):
        saved = save_filter(self.db, {'name': '  Grace  this month ', 'definition': {'query': 'grace', 'dates': {'field': 'edited', 'preset': '30d'}}})
        self.assertEqual(saved['name'], 'Grace this month')
        with self.assertRaises(ValueError):
            save_filter(self.db, {'name': 'grace THIS month', 'definition': {}})
        with self.assertRaises(ValueError):
            save_filter(self.db, {'name': 'Bad', 'definition': {'book': 'Nowhere'}})
        save_filter(self.db, {'id': saved['id'], 'name': 'Grace lately', 'definition': {'query': 'grace', 'view': 'Notes'}})
        listed = study_payload(self.db)['saved_filters']
        self.assertEqual([(f['name'], f['definition']) for f in listed], [('Grace lately', {'query': 'grace', 'view': 'Notes', 'sort': 'recent'})])
        archive = export_study(self.db)
        self.assertEqual(archive['schema_version'], ARCHIVE_VERSION)
        target = connect(self.root / 'restored')
        try:
            import_source(target, self.source)
            restore_study(target, json.loads(json.dumps(archive)))
            self.assertEqual(export_study(target)['saved_filters'], archive['saved_filters'])
        finally:
            target.close()
        remove_filter(self.db, {'id': saved['id']})
        self.assertEqual(study_payload(self.db)['saved_filters'], [])
        with self.assertRaises(ValueError):
            remove_filter(self.db, {'id': saved['id']})

    def test_v5_upgrade_adds_saved_filters_with_a_backup(self):
        save_note(self.db, {**self.anchor, 'body': 'Keep me'})
        with self.db:
            self.db.execute('DROP TABLE saved_filters')
            self.db.execute('PRAGMA user_version=5')
        self.db.close()
        self.db = connect(self.root / 'data')
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], SCHEMA_VERSION)
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM saved_filters').fetchone()[0], 0)
        with closing(sqlite3.connect(self.root / 'data/before-filters-upgrade.sqlite3')) as backup:
            self.assertEqual(backup.execute('PRAGMA user_version').fetchone()[0], 5)

    def test_several_notes_on_the_same_words_stay_separate(self):
        words = {**self.anchor, 'end': 1, 'start_offset': 6, 'end_offset': 12}
        mark = highlight(self.db, {**words, 'color': 'gold'})
        first = save_note(self.db, {**words, 'highlight_id': mark['id'], 'body': 'First reading'})
        second = save_note(self.db, {**words, 'highlight_id': mark['id'], 'body': 'Years later'})
        verse = save_note(self.db, {**self.anchor, 'end': 1, 'body': 'On the whole verse'})
        self.assertEqual(len({first['id'], second['id'], verse['id']}), 3)
        notes = {n['id']: n for n in study_payload(self.db)['notes']}
        self.assertEqual([notes[i]['highlight_id'] for i in (first['id'], second['id'])], [mark['id'], mark['id']])
        self.assertEqual(len(export_study(self.db)['notes']), 3)
        payload = study_payload(self.db)
        found = select(self.db, payload, check_definition(self.db, {'view': 'Notes', 'query': 'Example 1:1', 'sort': 'canon'}))
        self.assertEqual({f['id'] for f in found}, {first['id'], second['id'], verse['id']})
        highlight(self.db, {**words, 'id': mark['id'], 'color': None})  # erasing the highlight keeps both notes
        notes = {n['id']: n for n in study_payload(self.db)['notes']}
        self.assertEqual([(notes[i]['body'], notes[i]['highlight_id']) for i in (first['id'], second['id'])],
                         [('First reading', None), ('Years later', None)])

    def test_notes_by_what_they_hold(self):
        """The Mac app's kind of note (idea 58): typed, handwritten or both, from its words."""
        from server.drawings import save_drawing
        from server.filters import note_content
        from test_drawings import ref as reference, sketch
        drawing = save_drawing(self.db, {'drawing': sketch()})['id']
        typed = save_note(self.db, {**self.anchor, 'body': 'Grace typed'})
        written = save_note(self.db, {**self.anchor, 'body': reference(drawing)})
        both = save_note(self.db, {**self.anchor, 'body': 'Grace beside it\n\n' + reference(drawing)})
        self.assertEqual([note_content('Words'), note_content(reference(drawing) + '\n'), note_content('A\n' + reference(drawing)), note_content('')],
                         ['typed', 'handwritten', 'mixed', ''])
        payload = study_payload(self.db)
        for content, expected in [('typed', typed), ('handwritten', written), ('mixed', both)]:
            definition = check_definition(self.db, {'view': 'Notes', 'content': content})
            self.assertEqual(definition['content'], content)
            self.assertEqual([f['id'] for f in select(self.db, payload, definition)], [expected['id']])
        # The drawing's link isn't words he wrote: "handwritten" found every note with a drawing (2026-10-06).
        for words in ('handwritten', 'drawing', drawing[:8]):
            self.assertEqual(select(self.db, payload, check_definition(self.db, {'view': 'Notes', 'query': words})), [], words)
        self.assertEqual([f['id'] for f in select(self.db, payload, check_definition(self.db, {'view': 'Notes', 'query': 'beside'}))],
                         [both['id']])
        # A passage means the Bible: a note on a commentary's page with the same numbers isn't on it.
        page = dict(payload['notes'][0], id='commentary-note', resource='commentary:mhc')
        found = select(self.db, {**payload, 'notes': payload['notes'] + [page]}, check_definition(self.db, {'view': 'Notes', 'query': 'Example 1'}))
        self.assertEqual({f['id'] for f in found}, {typed['id'], written['id'], both['id']})
        # Highlights aren't notes: a kind leaves them in the list.
        mark = highlight(self.db, {**self.anchor, 'color': 'gold'})
        self.assertIn(mark['id'], [f['id'] for f in select(self.db, study_payload(self.db), check_definition(self.db, {'content': 'typed'}))])
        with self.assertRaises(ValueError):
            check_definition(self.db, {'content': 'drawn'})
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.root / 'data'), 'search', '--content', 'handwritten', '--kind', 'note', '--json'],
                                  out, io.StringIO()), 0)
        self.assertEqual([r['id'] for r in json.loads(out.getvalue())['results']], [written['id']])
        result = call_tool(self.root / 'data', 'search_notes', {'content': 'mixed', 'kind': 'note'})
        self.assertEqual([r['id'] for r in result['structuredContent']['results']], [both['id']])

    def test_cli_and_mcp_take_the_same_filters(self):
        later = self.add_later_book()
        note = save_note(self.db, {**self.anchor, 'source_hash': later, 'book': 'Later', 'body': 'Grace in the later book'})
        save_note(self.db, {**self.anchor, 'body': 'Grace in Example'})
        save_filter(self.db, {'name': 'New Testament grace', 'definition': {'query': 'grace', 'book': 'nt'}})
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.root / 'data'), 'search', '--saved', 'new testament grace', '--json'], out, io.StringIO()), 0)
        self.assertEqual([r['id'] for r in json.loads(out.getvalue())['results']], [note['id']])
        out = io.StringIO()
        cli.main(['--data-home', str(self.root / 'data'), 'search', 'grace', '--book', 'OT', '--within', 'today', '--json'], out, io.StringIO())
        self.assertEqual(len(json.loads(out.getvalue())['results']), 1)
        err = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.root / 'data'), 'search', '--saved', 'nope'], io.StringIO(), err), 2)
        self.assertIn('No saved filter named', err.getvalue())
        result = call_tool(self.root / 'data', 'search_notes', {'saved_filter': 'New Testament grace'})
        self.assertEqual([r['id'] for r in result['structuredContent']['results']], [note['id']])
        result = call_tool(self.root / 'data', 'search_notes', {'book': 'Example', 'since': '2026-01-01', 'date_field': 'created'})
        self.assertEqual(result['structuredContent']['total'], 1)
        filters = call_tool(self.root / 'data', 'list_saved_filters', {})['structuredContent']['filters']
        self.assertEqual([(f['name'], f['count']) for f in filters], [('New Testament grace', 1)])
        self.assertTrue(call_tool(self.root / 'data', 'search_notes', {'within': 'week'})['isError'])


if __name__ == '__main__':
    unittest.main()
