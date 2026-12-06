import io
import json
import unittest
from unittest import mock
import test_store as fixture
from server import cli, mcp
from server.native import native_home
from test_native_export import NATIVE
from schema_wave_fixture import cached, cross_chapter, no_passage


class SchemaWaveNativeCliTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def search(self, home, *arguments):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(home), 'search', *arguments, '--json'], out, err), 0, err.getvalue())
        return json.loads(out.getvalue())

    def test_cross_chapter_note_is_found_once_from_each_chapter_in_cli_and_mcp(self):
        study = cross_chapter(self); home = cached(self, study); uid = study['notes'][0]['id']
        for query in ('Example 1:4', 'Example 2:1-2'):
            self.assertEqual(sum(n['id'] == uid for n in self.search(home, query)['results']), 1)
            with mock.patch('server.native.native_home', return_value=home):
                mcp.NATIVE = True
                try:
                    reply = mcp.call_tool(self.root, 'search_notes', {'query': query})
                finally:
                    mcp.NATIVE = False
            self.assertFalse(reply.get('isError'), reply)
            self.assertEqual(sum(n['id'] == uid for n in reply['structuredContent']['results']), 1)

    def test_tail_source_correction_is_reported_with_its_chapter(self):
        study = cross_chapter(self); cached(self, study)
        path = self.source / 'Example 02.md'
        path.write_text(path.read_text().replace('Another phrase of grace.', 'Invented repaired line.'))
        with mock.patch('server.native.native_home', side_effect=lambda: cached(self, study)):
            out, err = io.StringIO(), io.StringIO()
            code = cli.main(['--native', 'search', 'Example 2', '--json'], out, err)
        self.assertNotEqual(code, 0, 'A stale tail must be disclosed, rather than silently hidden or accepted')
        self.assertIn('Example 2', out.getvalue() + err.getvalue())

    def test_search_unplaced_and_mcp_exclude_a_capture_after_attachment(self):
        study = no_passage(self); home = cached(self, study)
        result = self.search(home, '--unplaced')
        self.assertEqual([n['id'] for n in result['results']], ['capture'])
        self.assertEqual(result['results'][0]['reference'], 'No passage yet')
        self.assertEqual(self.search(home, 'patience')['results'][0]['id'], 'capture')
        self.assertEqual(self.search(home, 'Example 1')['total'], 0)
        with mock.patch('server.native.native_home', return_value=home):
            mcp.NATIVE = True
            try:
                reply = mcp.call_tool(self.root, 'search_notes', {'unplaced': True})
            finally:
                mcp.NATIVE = False
        self.assertFalse(reply.get('isError'), reply)
        self.assertEqual([n['id'] for n in reply['structuredContent']['results']], ['capture'])
        place = dict(json.loads(NATIVE.read_text())['note_attachments'][0], note_id='capture')
        study['note_attachments'] = [place]; home = cached(self, study)
        self.assertEqual(self.search(home, '--unplaced')['total'], 0)
        self.assertEqual([n['id'] for n in self.search(home, 'Example 1:4')['results']], ['capture'])


class NativeCliTests(unittest.TestCase):
    """wol --native reads the native app's archive through a cached web store, read only."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_cached_archive_repairs_meaning_usage_and_anchor_sidecars_together(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        data = json.loads(NATIVE.read_text())
        data['feature_use'] = [dict(id='note.save|merge-device|2026-W44', feature_id='note.save', device_id='merge-device',
                                    device_kind='mac', bucket='2026-W44', count=3, updated_at='2026-10-29T10:00:00Z')]
        data['feature_use_started'] = [dict(device_id='merge-device', device_kind='mac', started_at='2026-10-29T10:00:00Z')]
        data['meaning_versions'] = [dict(id='meaning/merge@1', meaning_id='meaning/merge', base=None, merges=[],
                                         name='Mercy', color='blue', style='fill', order=0, removed=False,
                                         created_at='2026-10-29T10:00:00Z', device='merge-device')]
        archive.write_text(json.dumps(data))
        cache = self.root / 'cache'
        home = native_home(archive, cache, self.source)
        for missing in ['feature_use.json', 'native_anchors.json', 'highlight_meanings.json']:
            with self.subTest(missing=missing):
                (home / missing).unlink()
                self.assertEqual(native_home(archive, cache, self.source), home)
                self.assertEqual(json.loads((home / 'feature_use.json').read_text()),
                                 dict(counts=data['feature_use'], started=data['feature_use_started']))
                self.assertEqual(json.loads((home / 'highlight_meanings.json').read_text())['meaning_versions'], data['meaning_versions'])
                self.assertEqual(set(json.loads((home / 'native_anchors.json').read_text())), {n['id'] for n in data['notes']})

    def test_native_archive_is_read_through_a_cached_store(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        cache = self.root / 'cache'
        home = native_home(archive, cache, self.source)
        stamp = (cache / 'built-from').read_text()
        self.assertEqual(native_home(archive, cache, self.source), home)  # unchanged archive: the same cache
        data = json.loads(archive.read_text())
        current = next(n['revision'] for n in data['notes'])
        for r in data['revisions']:
            if r['id'] == current:
                r['body'] = r['body'].replace('then edited', 'edited on the iPad')
        archive.write_text(json.dumps(data))
        native_home(archive, cache, self.source)
        self.assertNotEqual((cache / 'built-from').read_text(), stamp)  # changed archive: rebuilt
        with mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache), \
                mock.patch('server.native.DEFAULT_SOURCE', self.source):
            out = io.StringIO()
            self.assertEqual(cli.main(['--native', 'search', 'ipad', '--json'], out, io.StringIO()), 0)
            self.assertEqual(len(json.loads(out.getvalue())['results']), 1)
            mcp.NATIVE = True
            try:
                found = mcp.call_tool(self.root / 'unused', 'search_notes', {'query': 'natively'})
                self.assertEqual(found['structuredContent']['total'], 1)
            finally:
                mcp.NATIVE = False
        # When the vault's Scripture changes (a repair, a chapter added) it is imported again.
        (self.source / 'Example 02.md').write_text(fixture.SOURCE.replace('chapter: 1', 'chapter: 2')
                                                   .replace('Example 1:', 'Example 2:').replace('Example 1\n', 'Example 2\n'))
        home = native_home(archive, cache, self.source)
        import sqlite3
        with sqlite3.connect(home / 'study.sqlite3') as db:
            self.assertEqual(db.execute("SELECT COUNT(*) FROM verses WHERE chapter=2").fetchone()[0], 4)
        with self.assertRaisesRegex(ValueError, 'has not written'):
            native_home(self.root / 'missing.json', cache, self.source)

    def test_history_and_asof_cli_and_mcp_read_the_same_native_snapshot(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        before = archive.read_bytes()
        with mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', self.root / 'cache'), \
                mock.patch('server.native.DEFAULT_SOURCE', self.source), mock.patch('server.native.INBOX', self.root / 'Native/Inbox'), \
                mock.patch('server.native.REFERENCE', self.root / 'data'):
            def wol(*argv):
                out, err = io.StringIO(), io.StringIO()
                self.assertEqual(cli.main(['--native', *argv, '--json'], out, err), 0, err.getvalue())
                return json.loads(out.getvalue())
            story = wol('history', 'Example 1:1')
            self.assertIn('story', story)
            page = wol('asof', '2099-01-01', '--passage', 'Example 1')
            self.assertIn('notes', page)
            self.assertTrue(page['notes'])
            mcp.NATIVE = True
            try:
                found = mcp.call_tool(self.root / 'unused', 'verse_history', {'reference': 'Example 1:1'})
                self.assertFalse(found.get('isError'), found)
                self.assertEqual(found['structuredContent'], story)
                dated = mcp.call_tool(self.root / 'unused', 'bible_asof', {'date': '2099-01-01', 'reference': 'Example 1'})
                self.assertEqual(dated['structuredContent'], page)
            finally:
                mcp.NATIVE = False
            derived = self.root / 'cache/data/history.json'
            self.assertTrue(derived.exists())
            derived.unlink()
            self.assertEqual(wol('history', 'Example 1:1'), story)
        self.assertEqual(archive.read_bytes(), before, 'these reads cannot mutate the archive')

    def test_drafts_go_to_the_mac_apps_inbox(self):
        """Proposals are checked against the Mac app's study and written to Native/Inbox for it to take in."""
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        note = json.loads(archive.read_text())['notes'][0]['id']
        patches = [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                   mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                   mock.patch('server.native.REFERENCE', self.root / 'data')]
        # A reference database in the web app's data folder is read from the copy too.
        (self.root / 'data' / 'library.sqlite3').write_bytes(b'')
        for patch in patches:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            code = cli.main(list(argv), out, err)
            self.assertEqual(code, 0, err.getvalue())
            return out.getvalue()

        # With no flag and no data folder, wol reads the Mac app's study.
        self.assertIn("Mac app's study", wol('status'))
        from server.native import native_home as copy
        linked = copy() / 'library.sqlite3'
        self.assertTrue(linked.is_symlink())
        self.assertEqual(linked.resolve(), (self.root / 'data' / 'library.sqlite3').resolve())
        self.assertFalse((copy() / 'study.sqlite3').is_symlink())  # the copy's own study, never the web app's
        shown = wol('propose-note', 'Example 1:2', '--words', 'grace', '--tag', 'gift', '--body', 'Grace, unearned.',
                    '--model', 'claude-opus-5-5', '--request', 'Note on grace', '--cite', 'Eph 2:8')
        self.assertIn('Mac app under Drafts from Claude', shown)
        files = list(inbox.glob('*.json'))
        self.assertEqual(len(files), 1)
        row = json.loads(files[0].read_text())
        from server.store import DRAFT_KEYS
        self.assertEqual(list(row), DRAFT_KEYS)  # the web app's drafts row, which the Mac app reads
        self.assertEqual((row['kind'], row['status'], row['quote'], json.loads(row['tags_json'])), ('new-note', 'pending', 'grace', ['gift']))
        self.assertEqual(list(inbox.glob('.*')), [])  # no half-written file left behind
        # Proposing it again finds the draft waiting in the inbox; nothing new is written.
        again = json.loads(wol('propose-note', 'Example 1:2', '--words', 'grace', '--tag', 'gift', '--body', 'Grace, unearned.',
                               '--model', 'claude-opus-5-5', '--request', 'Note on grace', '--json'))
        self.assertTrue(again['existing'])
        self.assertEqual(len(list(inbox.glob('*.json'))), 1)
        # An edit of a note in the Mac app's study, through MCP too.
        mcp.NATIVE = True
        try:
            edit = mcp.call_tool(self.root / 'unused', 'propose_edit', {'note_id': note, 'body': 'Revised natively.',
                                                                        'model': 'claude-opus-5-5', 'request': 'Tighten it'})
        finally:
            mcp.NATIVE = False
        self.assertFalse(edit['isError'], edit)
        self.assertEqual(len(list(inbox.glob('*.json'))), 2)
        def waiting():  # besides the one the fixture's Mac study already has waiting
            return sorted(d['kind'] for d in json.loads(wol('drafts', '--status', 'pending', '--json'))['drafts']
                          if d['id'] != 'draft-waiting')
        self.assertEqual(waiting(), ['new-note', 'note-edit'])
        # The app refuses one (moved out of the inbox, never in its archive): it stops being listed.
        files[0].rename(self.root / 'refused.json')
        self.assertEqual(waiting(), ['note-edit'])
        # A data folder (or --web) reads the browser app's study, which has none of this.
        self.assertIn('0 drafts waiting', wol('--data-home', str(self.root / 'data'), 'status'))


if __name__ == '__main__':
    unittest.main()


class NativeSermonRecordTests(unittest.TestCase):
    """Sermons the author heard (decision 51) reach wol and the MCP tools from the archive's sermon_study:
    the list, one sermon with its passages and notes, and its pages in search and get_note."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_sermons_are_listed_read_and_searched(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        data = json.loads(NATIVE.read_text())
        sermon = data['sermon_study']['sermons'][0]
        page = data['sermon_study']['notes'][0]
        verse_note = data['notes'][0]['id']
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        listed = json.loads(wol('my-sermons', '--json'))['sermons']
        self.assertEqual([(s['title'], s['speaker'], s['held_on'], s['passage'], s['speaker_reads'], s['cited'], s['entries'])
                          for s in listed], [('Grace heard', 'Pastor Ann', '2026-10-04', 'Example 1:1–2', 'ESV', ['Example 1:4'], 2)])
        self.assertEqual(json.loads(wol('my-sermons', '--search', 'ann 1:4', '--json'))['sermons'][0]['id'], sermon['id'])
        self.assertEqual(json.loads(wol('my-sermons', '--search', 'law', '--json'))['sermons'], [])
        one = json.loads(wol('my-sermons', 'grace heard', '--json'))['sermon']
        self.assertEqual([(p['part'], [(n['id'], n['page']) for n in p['notes']]) for p in one['parts']],
                         [('capture', [(page['id'], True)]), ('study', [(verse_note, False)]), ('discussion', [])])
        self.assertEqual(one['parts'][0]['notes'][0]['body'], 'Heard on Sunday: the Shepherd seeks')
        self.assertEqual(one['parts'][1]['notes'][0]['reference'], 'Example 1:1')
        text = wol('my-sermons', sermon['id'][:8])
        self.assertIn('2026-10-04  Grace heard — Pastor Ann', text)
        self.assertIn('Main passage: Example 1:1–2 · Speaker reads: ESV', text)
        self.assertIn('My study', text)
        # Its page is found by its words and by the sermon's title, and read as a note.
        found = json.loads(wol('search', 'shepherd', '--json'))['results']
        self.assertEqual([(r['id'], r['reference']) for r in found], [(page['id'], 'Sermon · Grace heard · Pastor Ann · 2026-10-04')])
        self.assertEqual(json.loads(wol('search', 'grace heard', '--json'))['total'], 1)
        self.assertNotIn(page['id'], wol('search', '--book', 'Example', '--json'))
        note = json.loads(wol('note', page['id'][:8], '--json'))
        self.assertEqual([note['sermon'], note['on_a_book'], note['body']], [sermon['id'], False, 'Heard on Sunday: the Shepherd seeks'])
        self.assertIn('Sermons heard: 1 (1 pages written in them)', wol('status'))
        self.assertIn('On books: 1 notes', wol('status'))
        # The church's outlines kept with it (lane H): a pasted one's words in full, a file by name only.
        self.assertEqual(listed[0]['outlines'], 2)
        self.assertEqual([(o['name'], o['kind'], o['text']) for o in one['outline_files']],
                         [('Bulletin outline', 'text', 'I. The Shepherd seeks\nII. The sheep is found'), ('Made-up handout', 'file', '')])
        self.assertNotIn('data', one['outline_files'][1])
        self.assertIn('Outline: Bulletin outline (pasted words', text)
        self.assertIn('Outline: Made-up handout (a PDF', text)
        # The page templates: the built-ins, Outline as he changed it.
        templates = json.loads(wol('my-sermons', '--templates', '--json'))['templates']
        self.assertEqual([(t['name'], t['headings'], t['edited']) for t in templates],
                         [('Blank', [], False), ('Outline', ['Text', 'Points'], True),
                          ('Points / Questions / Application', ['Points', 'Questions', 'Application'], False)])
        self.assertIn('Outline  (lined; built in, changed', wol('my-sermons', '--templates'))
        self.assertEqual(json.loads(wol('my-sermons', '--templates', '--trash', '--json'))['templates'], [])
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'my_sermons', {'search': 'grace'})
            self.assertFalse(got['isError'], got)
            self.assertEqual([s['title'] for s in got['structuredContent']['sermons']], ['Grace heard'])
            got = mcp.call_tool(self.root / 'unused', 'my_sermons', {'sermon': sermon['id']})
            self.assertEqual(got['structuredContent']['sermon']['cited'], ['Example 1:4'])
            got = mcp.call_tool(self.root / 'unused', 'my_sermons', {'templates': True})
            self.assertEqual(len(got['structuredContent']['templates']), 3)
            missing = mcp.call_tool(self.root / 'unused', 'my_sermons', {'sermon': 'nothing like it'})
            self.assertTrue(missing['isError'])
        finally:
            mcp.NATIVE = False


class NativeSetupsTests(unittest.TestCase):
    """Pen sets and study arrangements (lane E) reach wol and the MCP tools from the archive's study_setups."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_pen_sets_and_arrangements_are_listed(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        listed = json.loads(wol('setups', '--json'))
        self.assertEqual([(p['name'], p['pens']['pen']['colors']) for p in listed['pen_sets']], [('Sermon pens', ['ink', '#1e40af'])])
        self.assertEqual([(a['name'], a['setup']['beside']) for a in listed['arrangements']], [('Henry beside', ['matthew-henry'])])
        text = wol('setups')
        self.assertIn('Sermon pens  (Fountain pen: ink, #1e40af (2.5/4/7)', text)
        self.assertIn('Henry beside  (matthew-henry beside the text', text)
        self.assertIn('No removed pen sets.', wol('setups', '--removed'))
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'study_setups', {})
            self.assertFalse(got['isError'], got)
            self.assertEqual([a['name'] for a in got['structuredContent']['arrangements']], ['Henry beside'])
        finally:
            mcp.NATIVE = False

    def test_a_layouts_summary_leads_with_its_tiles_and_tabs(self):
        """Lane tabs-fixes: as the app's summary (StudyArrangement.Setup.summary), a layout's tiles and
        tabs come first; two tiles of nine tabs never read "The text alone" (walk TILES-13). Empty
        tiles and a tab repeated count as the app keeps them (Tiles.normalize)."""
        from server import setups
        tiles = {'active': 't1', 'root': {'axis': 'columns', 'shares': [0.7, 0.3], 'children': [
            {'tile': {'id': 't1', 'tabs': ['bible', 'bible:NIV', 'book:institutes', 'page:search'], 'front': 'bible'}},
            {'axis': 'rows', 'children': [{'tile': {'id': 't2', 'tabs': ['study', 'bible'], 'front': 'study'}},
                                          {'tile': {'id': 't3', 'tabs': []}}]}]}}
        self.assertEqual(setups.describe_setup({'tiles': tiles}), '2 tiles, 5 tabs')
        self.assertEqual(setups.describe_setup({'tiles': tiles, 'parallel': 'ESV'}), '2 tiles, 5 tabs · ESV under each verse')
        one = {'root': {'tile': {'id': 't1', 'tabs': ['bible']}}}
        self.assertEqual(setups.describe_setup({'tiles': one}), 'The text alone', 'one tile of one tab adds nothing')

    def test_layouts_with_tabs_and_the_ones_each_device_closed_on(self):
        """The tabs beside the text (docs/lanes/beside-tabs.md): a setup's tabs, links and placement in
        words, and the layouts kept as a device closed listed apart from the named ones."""
        from server import setups
        tabbed = {'beside': ['john-calvin'], 'besideOpen': True, 'tabs': ['matthew-henry', 'john-calvin', 'every-work'],
                  'unlinked': ['john-calvin'], 'below': True, 'share': 0.4}
        self.assertEqual(setups.describe_setup(tabbed), 'john-calvin below the text · 2 more tabs · john-calvin unlinked')
        closed = dict(tabbed, closed={'device': 'iPad', 'deviceID': 'd1', 'at': 800000000})
        self.assertTrue(setups.describe_setup(closed).startswith('as iPad last closed · '))
        section = {'arrangements': [
            {'id': 'a1', 'name': 'Romans desk', 'setup': json.dumps(tabbed), 'updated_at': '2026-10-16T09:00:00Z'},
            {'id': 'closed-d1-0', 'name': 'iPad, 16 Oct 2026', 'setup': json.dumps(closed), 'updated_at': '2026-10-16T10:00:00Z'},
            {'id': 'closed-d1-1', 'name': 'iPad, 15 Oct 2026', 'setup': json.dumps(closed), 'updated_at': '2026-10-15T10:00:00Z'},
        ]}
        with mock.patch('server.setups.section', return_value=section):
            listed = setups.listing(self.root)
        self.assertEqual([a['name'] for a in listed['arrangements']], ['Romans desk'])
        self.assertEqual([a['id'] for a in listed['closed_layouts']], ['closed-d1-0', 'closed-d1-1'], 'newest first')
        text = cli.show_setups(dict(removed=False, **listed))
        self.assertIn('As each device last closed:', text)
        self.assertIn('Romans desk  (john-calvin below the text', text)


class NativeQuestionsTests(unittest.TestCase):
    """Questions (decision 59) reach wol and the MCP tools from the archive's question_study: the typed "?"
    lines still open, places flagged on handwriting, and answered ones only when asked for."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_typed_and_ink_questions_are_listed(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(NATIVE.read_text())
        data = json.loads(NATIVE.read_text())
        note = data['notes'][0]['id']
        ink = next(q for q in data['question_study']['questions'] if q['kind'] == 'ink')
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        open_ones = json.loads(wol('questions', '--json'))['questions']
        # "Why grace?" was answered in the app: only "Who seeks" and the flag on the handwriting are open.
        self.assertEqual([(q['kind'], q['question'], q['note_id']) for q in open_ones],
                         [('typed', 'Who seeks', note), ('ink', 'Called how?', note)])
        self.assertEqual((open_ones[1]['id'], open_ones[1]['drawing'], open_ones[1]['region']), (ink['id'], 1, [20, 5, 64, 64]))
        everything = json.loads(wol('questions', '--answered', '--json'))['questions']
        answered = [q for q in everything if q['is_answered']]
        self.assertEqual([(q['question'], q['answer']) for q in answered], [('Why grace?', 'Because God is kind.')])
        text = wol('questions', '--answered')
        self.assertIn('✓ Why grace?', text)
        self.assertIn('Answer: Because God is kind.', text)
        self.assertIn('drawing 1)', text)
        # Ink drawn on the words (decision 59), on a passage or all of it; erased ink only when asked.
        ink = json.loads(wol('ink', '--json'))['inks']
        self.assertEqual([(i['reference'], i['word'], i['strokes'], i['colors']) for i in ink], [('Example 1:1', 'phrase', 1, ['red'])])
        self.assertEqual(json.loads(wol('ink', 'Example 1:2', '--json'))['inks'], [])
        self.assertEqual(json.loads(wol('ink', '--removed', '--json'))['inks'], [])
        self.assertIn('✎ Example 1:1 “phrase” · 1 stroke, red', wol('ink'))
        # Writing on the page (lane 4): room kept open under Example 1:1 with a line written in it, and
        # a margin section beside 1:2 with typed lines (the Mac's, lane B).
        writing = json.loads(wol('writing', '--json'))['writing']
        self.assertEqual([(w['place'], w['reference'], w['strokes'], w['kept_open'], w['text']) for w in writing],
                         [('room', 'Example 1:1', 1, True, ''), ('margin', 'Example 1:2', 0, False, 'Grace upon grace')])
        self.assertEqual(json.loads(wol('writing', 'Example 1:3', '--json'))['writing'], [])
        self.assertIn('✎ Example 1:1 room under · 1 stroke', wol('writing'))
        self.assertIn('✎ Example 1:2 margin · 0 strokes · typed “Grace upon grace”', wol('writing'))
        self.assertTrue(json.loads(wol('writing', '--svg', writing[0]['id'][:8], '--json'))['svg'].startswith('<svg'))
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'page_writing', {'reference': 'Example 1'})
            self.assertFalse(got['isError'], got)
            self.assertEqual(len(got['structuredContent']['writing']), 2)
            got = mcp.call_tool(self.root / 'unused', 'scripture_ink', {'reference': 'Example 1'})
            self.assertFalse(got['isError'], got)
            self.assertEqual(len(got['structuredContent']['inks']), 1)
            got = mcp.call_tool(self.root / 'unused', 'open_questions', {})
            self.assertFalse(got['isError'], got)
            self.assertEqual(len(got['structuredContent']['questions']), 2)
            got = mcp.call_tool(self.root / 'unused', 'open_questions', {'answered': True})
            self.assertEqual(len(got['structuredContent']['questions']), 3)
        finally:
            mcp.NATIVE = False

    def native(self, data):
        """`wol --native` on this archive, as JSON or text."""
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True, exist_ok=True)
        archive.write_text(json.dumps(data))
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', self.root / 'cache'),
                      mock.patch('server.native.INBOX', self.root / 'Native/Inbox'), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()
        return wol

    def test_prayers_typed_and_marked_by_hand_are_listed(self):
        """Prayers on any note (docs/redesign.md): "Prayer:" lines and handwriting marked with Prayer,
        open ones unless asked; an "Answered:" line and a prayer answered in the app with --answered.
        A prayer marked by hand is never one of the questions."""
        data = json.loads(NATIVE.read_text())
        note = data['notes'][0]['id']
        ink = next(q for q in data['question_study']['questions'] if q['kind'] == 'ink' and q['purpose'] == 'prayer')
        wol = self.native(data)
        open_ones = json.loads(wol('prayers', '--json'))['prayers']
        self.assertEqual([(p['kind'], p['prayer'], p['note_id'], p['purpose']) for p in open_ones],
                         [('typed', 'That Sam would trust Him', note, 'prayer'), ('ink', 'For the church', note, 'prayer')])
        self.assertEqual((open_ones[1]['id'], open_ones[1]['drawing'], open_ones[1]['region']), (ink['id'], 1, [200, 40, 300, 60]))
        self.assertTrue(open_ones[0]['id'].startswith('typed/'))
        self.assertIn('/prayer-', open_ones[0]['id'], 'the adapter gives an unflagged line its canonical UID without making a record')
        everything = json.loads(wol('prayers', '--answered', '--json'))['prayers']
        answered = [(p['prayer'], p['answer'], bool(p.get('answered_line'))) for p in everything if p['is_answered']]
        self.assertEqual(answered, [('For the elders', 'They met.', False), ('The visa came', '', True)])
        text = wol('prayers', '--answered')
        self.assertIn('♡ That Sam would trust Him', text)
        self.assertIn('✓ The visa came', text)
        self.assertIn('Answer: They met.', text)
        self.assertIn('drawing 1)', text)
        # The questions are as they were: the prayer on the handwriting isn't one of them.
        self.assertEqual([q['question'] for q in json.loads(wol('questions', '--json'))['questions']], ['Who seeks', 'Called how?'])
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'prayers', {})
            self.assertFalse(got['isError'], got)
            self.assertEqual([p['prayer'] for p in got['structuredContent']['prayers']], ['That Sam would trust Him', 'For the church'])
            got = mcp.call_tool(self.root / 'unused', 'prayers', {'answered': True})
            self.assertEqual(len(got['structuredContent']['prayers']), 4)
        finally:
            mcp.NATIVE = False

    def test_actions_typed_and_marked_by_hand_are_listed(self):
        """Actions (decision 81): "Action:" lines and handwriting marked with Action (a loop drawn round
        it), open ones unless --done; never among the questions or prayers."""
        data = json.loads(NATIVE.read_text())
        note = data['notes'][0]['id']
        revision = next(r for r in data['revisions'] if r['id'] == data['notes'][0]['revision'])
        revision['body'] = 'Action: Call Sam\n- **Action:** Read Romans 8\n' + revision['body']
        drawing = next(q['drawing_id'] for q in data['question_study']['questions'] if q['kind'] == 'ink')
        data['question_study']['questions'] += [
            {'id': 'act-ink', 'kind': 'ink', 'purpose': 'action', 'note_id': note, 'drawing_id': drawing, 'x': 80, 'y': 300,
             'width': 250, 'height': 65, 'outline': '80,300 320,300 330,360 90,365', 'label': 'Visit Ann',
             'created_at': '2026-10-10T10:00:00Z', 'updated_at': '2026-10-10T10:00:00Z', 'answered_at': None, 'answer': '',
             'answer_note_id': None, 'removed_at': None},
            {'id': 'typed/%s/action-x' % note, 'kind': 'typed', 'purpose': 'action', 'note_id': note, 'drawing_id': '',
             'x': 0, 'y': 0, 'width': 0, 'height': 0, 'outline': '', 'label': 'Call Sam', 'created_at': '2026-10-10T10:00:00Z',
             'updated_at': '2026-10-10T10:00:00Z', 'answered_at': '2026-10-10T11:00:00Z', 'answer': 'Called him.',
             'answer_note_id': None, 'removed_at': None},
        ]
        wol = self.native(data)
        open_ones = json.loads(wol('actions', '--json'))['actions']
        self.assertEqual([(a['kind'], a['action'], a['purpose']) for a in open_ones],
                         [('typed', 'Read Romans 8', 'action'), ('ink', 'Visit Ann', 'action')])
        self.assertEqual((open_ones[1]['region'], open_ones[1]['outline']),
                         ([80, 300, 250, 65], [[80, 300], [320, 300], [330, 360], [90, 365]]))
        done = [(a['action'], a['answer']) for a in json.loads(wol('actions', '--done', '--json'))['actions'] if a['is_answered']]
        self.assertEqual(done, [('Call Sam', 'Called him.')])
        text = wol('actions', '--done')
        self.assertIn('→ Read Romans 8', text)
        self.assertIn('✓ Call Sam', text)
        self.assertIn('Did: Called him.', text)
        # Not among the questions or prayers.
        self.assertEqual([q['question'] for q in json.loads(wol('questions', '--json'))['questions']], ['Who seeks', 'Called how?'])
        self.assertNotIn('Visit Ann', [p['prayer'] for p in json.loads(wol('prayers', '--json'))['prayers']])
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'actions', {})
            self.assertFalse(got['isError'], got)
            self.assertEqual([a['action'] for a in got['structuredContent']['actions']], ['Read Romans 8', 'Visit Ann'])
            got = mcp.call_tool(self.root / 'unused', 'actions', {'done': True})
            self.assertEqual(len(got['structuredContent']['actions']), 3)
        finally:
            mcp.NATIVE = False

    def test_date_only_and_undated_answers_reach_cli_and_mcp_for_both_purposes(self):
        """Changing an answered ink prayer's kind keeps its state even without an answer instant.
        Typed flags use those same fields. All words and archive data here are fictional."""
        data = json.loads(NATIVE.read_text())
        note = data['notes'][0]['id']
        revision = next(r for r in data['revisions'] if r['id'] == data['notes'][0]['revision'])
        drawing = next(q['drawing_id'] for q in data['question_study']['questions'] if q['kind'] == 'ink')
        flags, lines = [], [f'![Handwritten note](drawing:{drawing})']
        for purpose in ('question', 'action'):
            for kind in ('ink', 'typed'):
                for state, on, suffix in [('answered', '2026-10-12', 'exact'), ('answered', None, 'undated'),
                                          ('active', None, 'open')]:
                    uid = f'{purpose}-{kind}-{suffix}'
                    label = f'Fictional {uid}'
                    if kind == 'typed':
                        lines.append(('? ' if purpose == 'question' else 'Action: ') + label)
                    flags.append(dict(id=uid, kind=kind, purpose=purpose, note_id=note, drawing_id=drawing,
                                      label=label, prayer_state=state, prayer_answered_on=on, answered_at=None,
                                      answer='A fictional answer.', answer_note_id=note))
        revision['body'] = '\n'.join(lines)
        data['question_study'] = dict(version=1, questions=flags)
        wol = self.native(data)
        mcp.NATIVE = True
        try:
            for purpose, command, option, tool, argument, open_mark in [
                    ('question', 'questions', '--answered', 'open_questions', 'answered', '?'),
                    ('action', 'actions', '--done', 'actions', 'done', '→')]:
                with self.subTest(purpose=purpose):
                    expected = {f['id']: f for f in flags if f['purpose'] == purpose}
                    open_ids = {uid for uid, f in expected.items() if f['prayer_state'] == 'active'}
                    opened = json.loads(wol(command, '--json'))[command]
                    self.assertEqual({r['id'] for r in opened}, open_ids)
                    self.assertTrue(all(r['is_answered'] is False for r in opened))
                    all_rows = json.loads(wol(command, option, '--json'))[command]
                    self.assertEqual({r['id'] for r in all_rows}, set(expected))
                    text = wol(command, option)
                    for row in all_rows:
                        flag = expected[row['id']]
                        answered = flag['prayer_state'] == 'answered'
                        self.assertIs(row['is_answered'], answered)
                        self.assertEqual(row['prayer_state'], flag['prayer_state'])
                        self.assertEqual(row['prayer_answered_on'], flag['prayer_answered_on'])
                        if answered:
                            self.assertIsNone(row['answered_at'], 'reading must preserve date-only and undated precision')
                            self.assertEqual(row['answer_note_id'], note)
                            self.assertEqual(row['answer'], flag['answer'])
                        self.assertIn(f'{"✓" if answered else open_mark} {flag["label"]}', text)
                    for arguments, expected_rows in [({}, opened), ({argument: True}, all_rows)]:
                        response = mcp.call_tool(self.root / 'unused', tool, arguments)
                        self.assertFalse(response['isError'], response)
                        self.assertEqual(response['structuredContent'][command], expected_rows)
                        self.assertEqual(json.loads(response['content'][0]['text'])[command], expected_rows)
        finally:
            mcp.NATIVE = False

    def test_an_archive_from_before_prayers_reads_as_questions(self):
        """Rows written before prayers have no purpose: every one is a question, as it was."""
        data = json.loads(NATIVE.read_text())
        for q in data['question_study']['questions']:
            q.pop('purpose', None)
        data['question_study']['questions'] = [q for q in data['question_study']['questions'] if q['label'] != 'For the elders']
        wol = self.native(data)
        found = json.loads(wol('questions', '--json'))['questions']
        self.assertEqual([q['question'] for q in found], ['Who seeks', 'Called how?', 'For the church'])
        # Its prayer lines are still prayers, with no flag among them.
        self.assertEqual([(p['kind'], p['prayer']) for p in json.loads(wol('prayers', '--json'))['prayers']],
                         [('typed', 'That Sam would trust Him'), ('typed', 'For the elders')])


class NativeBookNotesTests(unittest.TestCase):
    """Notes on books (the Mac app's reader) reach wol and the MCP tools from the archive's book_study."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_notes_on_books_are_searched_and_read(self):
        import sqlite3
        data = json.loads(NATIVE.read_text())
        data['book_study'] = {
            'version': 1,
            'notes': [{'id': 'booknote-1234', 'resource': 'book:made-up', 'book': 'made-up', 'chapter': 6, 'start': 3, 'end': 3,
                       'source_hash': 'x', 'quote': 'mortification of sin', 'start_offset': 0, 'end_offset': 20,
                       'context_before': '', 'context_after': '', 'revision': 'bookrev-1', 'created_at': '2026-10-06T10:00:00.000Z',
                       'deleted_at': None, 'highlight_id': None}],
            'revisions': [{'id': 'bookrev-1', 'note_id': 'booknote-1234', 'parent': None, 'body': 'Owen on killing sin daily',
                           'created_at': '2026-10-06T10:00:00.000Z', 'draft_id': None}],
            'highlights': [{'id': 'bookmark-1', 'resource': 'vault:Desiring God (Piper)', 'book': '03 Books/Desiring God (Piper)/01 - Preface.md',
                            'chapter': 1, 'start': 2, 'end': 4, 'source_hash': 'y', 'quote': 'delight', 'start_offset': 0,
                            'end_offset': 7, 'context_before': '', 'context_after': '', 'color': 'gold', 'style': 'fill',
                            'created_at': '2026-10-06T10:00:00.000Z', 'updated_at': '2026-10-06T10:00:00.000Z',
                            'preset_id': None, 'preset_name': '', 'preset_palette': ''}],
            'notebook_items': [], 'tag_items': [], 'review_items': [],
            # Ink on the book's words (lane Pen on books), and a commentary's on its John 3 (never John 3's).
            'ink': [{'id': 'bookink-1', 'resource': 'book:made-up', 'book': 'made-up', 'chapter': 6, 'start': 3, 'end': 3,
                     'source_hash': 'x', 'quote': 'mortification', 'start_offset': 0, 'end_offset': 13, 'context_before': '',
                     'context_after': ' of sin', 'strokes': '[{"color": "red", "width": 0.09, "points": [[0, 0, 0.5], [1, 0.2, 0.5]]}]',
                     'created_at': '2026-10-22T10:00:00.000Z', 'updated_at': '2026-10-22T10:00:00.000Z', 'removed_at': None,
                     'kind': 'free', 'note_uid': None},
                    {'id': 'commink-1', 'resource': 'commentary:jfb', 'book': 'John', 'chapter': 3, 'start': 1, 'end': 1,
                     'source_hash': 'z', 'quote': 'born', 'start_offset': 0, 'end_offset': 4, 'context_before': '',
                     'context_after': ' again', 'strokes': '[{"color": "blue", "width": 0.09, "points": [[0, 0, 0.5]]}]',
                     'created_at': '2026-10-22T10:01:00.000Z', 'updated_at': '2026-10-22T10:01:00.000Z', 'removed_at': None,
                     'kind': 'free', 'note_uid': None}],
            # A room under a paragraph of the book (lane Pen on books, step 2).
            'writing': [{'id': 'bookroom-1', 'note_id': None, 'resource': 'book:made-up', 'book': 'made-up', 'chapter': 6, 'start': 3,
                         'end': 3, 'place': 'room', 'title': '', 'order': 0, 'folded': False, 'height': 6.08, 'keep': True, 'text': None,
                         'drawing': '{"version":1,"width":1000,"height":200,"paper":"plain","strokes":[{"tool":"pen","color":"ink","size":2,"points":[[10,20,0.5],[70,20,0.5]]}],"texts":[],"shapes":[],"tapes":[]}',
                         'created_at': '2026-10-22T10:02:00.000Z', 'updated_at': '2026-10-22T10:02:00.000Z', 'removed_at': None,
                         'source_hash': 'x', 'quote': 'mortification of sin', 'context_before': '', 'context_after': ''}],
            'earlier_writing': [],
            'places': [{'book': 'book:made-up', 'key': 'made-up', 'number': 6, 'paragraph': 4, 'title': 'Chapter 6. - The Duty of Mortification',
                        'opened_at': '2026-10-06T10:00:00.000Z', 'updated_at': '2026-10-06T10:05:00.000Z'}]}
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(json.dumps(data))
        reference = self.root / 'data'
        reference.mkdir(exist_ok=True)
        with sqlite3.connect(reference / 'books.sqlite3') as db:
            db.executescript("""CREATE TABLE books(id TEXT, title TEXT); CREATE TABLE sections(book TEXT, ord INTEGER, title TEXT);
                INSERT INTO books VALUES('made-up','Of the Mortification of Sin in Believers');
                INSERT INTO sections VALUES('made-up',5,'Chapter 6. - The Duty of Mortification');""")
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', reference)]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        found = json.loads(wol('search', 'killing sin', '--json'))
        self.assertEqual([(r['reference'], r['kind']) for r in found['results']],
                         [('Of the Mortification of Sin i… · Chapter 6 ¶3', 'note')])
        # Found by the book's name too; a Bible book leaves them out; the highlight on Desiring God is there.
        self.assertEqual(json.loads(wol('search', 'mortification', '--json'))['total'], 1)
        self.assertEqual(json.loads(wol('search', 'delight', '--kind', 'highlight', '--json'))['results'][0]['reference'],
                         'Desiring God · Preface ¶2–4')
        self.assertNotIn('booknote-1234', wol('search', '--book', 'Example', '--json'))
        # Ink on the book's words by its book; the Bible's ink (and John 3's) never holds a book's.
        inks = json.loads(wol('ink', '--book', 'made-up', '--json'))['inks']
        self.assertEqual([(i['id'], i['reference'], i['word'], i['colors']) for i in inks],
                         [('bookink-1', 'Of the Mortification of Sin i… · Chapter 6 ¶3', 'mortification', ['red'])])
        self.assertEqual([i['id'] for i in json.loads(wol('ink', '--book', 'commentary:jfb', '--json'))['inks']], ['commink-1'])
        self.assertEqual([i['reference'] for i in json.loads(wol('ink', '--json'))['inks']], ['Example 1:1'], "the Bible's only")
        self.assertIn('“mortification”', wol('ink', '--book', 'book:made-up'))
        rooms = json.loads(wol('writing', '--book', 'made-up', '--json'))['writing']
        self.assertEqual([(w['id'], w['place'], w['reference'], w['strokes'], w['unanchored']) for w in rooms],
                         [('bookroom-1', 'room', 'Of the Mortification of Sin i… · Chapter 6 ¶3', 1, False)])
        self.assertNotIn('bookroom-1', wol('writing', '--json'), "the Bible's writing never holds a book's")
        self.assertIn('<svg', wol('writing', '--svg', 'bookroom'))
        note = json.loads(wol('note', 'booknote', '--history', '--json'))
        self.assertEqual([note['id'], note['on_a_book'], note['body'], len(note['history'])],
                         ['booknote-1234', True, 'Owen on killing sin daily', 1])
        self.assertIn('# Of the Mortification of Sin i… · Chapter 6 ¶3', wol('note', 'booknote-1234', '--markdown'))
        self.assertIn('On books: 1 notes, 1 highlights', wol('status'))
        self.assertIn('Reading: Of the Mortification of Sin in Believers (Chapter 6. - The Duty of Mortification, ¶4)', wol('status'))
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'get_note', {'id': 'booknote-1234'})
            self.assertEqual(got['structuredContent']['reference'], 'Of the Mortification of Sin i… · Chapter 6 ¶3')
            got = mcp.call_tool(self.root / 'unused', 'scripture_ink', {'book': 'book:made-up'})
            self.assertEqual([i['id'] for i in got['structuredContent']['inks']], ['bookink-1'])
        finally:
            mcp.NATIVE = False


class NativeNoteTitleTests(unittest.TestCase):
    """A note's title (the Mac app's, idea 6 of docs/newcomer-walkthrough.md) reaches wol and the MCP
    tools from the archive, though the web store it's read through has no column for it."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_titles_are_shown_and_searched(self):
        data = json.loads(NATIVE.read_text())
        note = data['notes'][0]['id']
        self.assertEqual(data['notes'][0]['title'], 'Named natively')
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(json.dumps(data))
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        found = json.loads(wol('search', 'named natively', '--json'))['results']
        self.assertEqual([(r['id'], r['title']) for r in found], [(note, 'Named natively')])
        self.assertIn('  Named natively', wol('search', 'named'))
        self.assertEqual(json.loads(wol('note', note[:8], '--json'))['title'], 'Named natively')
        self.assertTrue(wol('note', note[:8]).startswith('“Named natively”\n'))
        # A copy made before titles were read gets them from the archive at the next read.
        (cache / 'data' / 'note_titles.json').unlink()
        self.assertEqual(json.loads(wol('note', note[:8], '--json'))['title'], 'Named natively')
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'get_note', {'id': note})
            self.assertEqual(got['structuredContent']['title'], 'Named natively')
        finally:
            mcp.NATIVE = False


class NativeHandwritingTests(unittest.TestCase):
    """The words in a note's handwriting (idea 56): what the Mac read and the author's corrections, from
    the archive's `handwriting`, searched and shown by wol and the MCP tools."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_handwriting_is_searched_and_shown(self):
        data = json.loads(NATIVE.read_text())
        note = data['notes'][0]['id']
        drawing = data['drawings'][0]['id']
        drawing_corrections = [c for c in data['handwriting']['corrections'] if not c.get('piece_id') and c.get('drawing_id') == drawing]
        self.assertEqual([c['text'] for c in drawing_corrections], ['Grace written by hand'])
        data['handwriting']['read'] = {drawing: 'Grcce wrtten\nHeld by God'}
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        archive.write_text(json.dumps(data))
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        # His correction is what's searched and shown, not what was read.
        self.assertEqual([r['id'] for r in json.loads(wol('search', 'written by hand', '--json'))['results']], [note])
        self.assertEqual(json.loads(wol('search', 'held by god', '--json'))['total'], 0)
        shown = json.loads(wol('note', note[:8], '--json'))['drawings'][0]
        self.assertEqual((shown['handwriting'], shown['handwriting_from']), ('Grace written by hand', 'his words'))
        self.assertIn('Handwriting (his words): Grace written by hand', wol('note', note[:8]))
        # A correction back to the recognized words: what the Mac read is searched again.
        data['handwriting']['corrections'].append(dict(drawing_corrections[0], id='later', text='',
                                                       created_at='2099-01-01T00:00:00.000Z'))
        archive.write_text(json.dumps(data))
        self.assertEqual([r['id'] for r in json.loads(wol('search', 'held by god', '--json'))['results']], [note])
        self.assertEqual(json.loads(wol('note', note[:8], '--json'))['drawings'][0]['handwriting_from'], 'recognized')
