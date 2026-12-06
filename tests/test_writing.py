"""Lane w1-writing: manuscripts and sermon preparations read from the native archive (`wol manuscripts`,
`wol preps`, MCP), the web restore passing over their sections, and the lane's source guards."""
import argparse
import copy
import json
import re
import unittest
from pathlib import Path
if __package__:
    from . import test_store as fixture
else:
    import test_store as fixture
from server.store import export_study, restore_study

ROOT = Path(__file__).resolve().parents[1]
NATIVE = Path(__file__).parent / 'fixtures/native-export.json'
SOURCE = {"kind": "article", "resource": "library:invented", "title": "Made-up Dictionary", "author": "A. Writer", "place": "An Entry", "key": "ENTRY", "number": 0, "paragraph": 0}

# The two archive sections, shared with the Swift suite: ManuscriptTests'
# testTheArchiveSectionsMatchTheSharedFixture imports this file and checks that what Swift exports
# has the same keys, so the two readers can't drift apart. Change the file and both tests together.
SECTIONS = json.loads((Path(__file__).parent / 'fixtures/writing-sections.json').read_text())


class WritingReadTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def archive(self):
        study = json.loads(NATIVE.read_text())
        study.update(copy.deepcopy(SECTIONS))
        return study

    def test_web_restore_passes_over_the_sections(self):
        study = self.archive()
        restore_study(self.db, study)
        exported = export_study(self.db)
        self.assertNotIn('manuscripts', exported)
        self.assertNotIn('sermon_prep', exported)

    def test_wol_reads_manuscripts_with_numbered_footnotes_and_both_heads(self):
        from server.native import write_book_study
        from server import writing
        home = self.root / 'data'
        write_book_study(home, self.archive())
        listing = writing.manuscripts(home)
        self.assertEqual([m['id'] for m in listing['manuscripts']], ['prep-p1', 'm1'], 'newest written first; Trash left out')
        self.assertEqual(listing['manuscripts'][1]['heads'], 2)
        self.assertIn('gone', [m['id'] for m in writing.manuscripts(home, include_removed=True)['manuscripts']])
        one = writing.manuscripts(home, 'Essay')
        self.assertEqual(one['head_id'], 'r3')
        self.assertEqual({h['head_id'] for h in one['heads']}, {'r2', 'r3'})
        mac = next(h for h in one['heads'] if h['head_id'] == 'r2')
        # A stray [^z] keeps its text; the real footnote is 1.
        self.assertEqual(mac['markdown'], 'Mac words [^1] then [^z].\n\n[^1]: A. Writer, *Made-up Dictionary*, An Entry')
        self.assertIn('Edited on two devices', writing.show_manuscripts(one))

    def test_wol_reads_a_preparation_with_its_steps_heads_and_manuscript(self):
        from server.native import write_book_study
        from server import writing
        home = self.root / 'data'
        write_book_study(home, self.archive())
        self.assertEqual(writing.preps(home)['preps'][0]['passage'], 'Example 1:1–2')
        prep = writing.preps(home, 'p1')
        self.assertEqual(prep['steps']['subject']['text'], 'Grace given')
        self.assertEqual(prep['steps']['subject']['head_id'], 's2')
        self.assertEqual(prep['manuscript']['markdown'], 'The sermon.')
        self.assertEqual(prep['links'], [{'note_id': 'n1', 'step': 'exegesis'}])
        text = writing.show_preps(prep)
        self.assertIn('## Subject (head s2)', text)
        self.assertIn('## Manuscript (id prep-p1, head r4)', text)

    def test_footnotes_as_swift_encodes_them_read_with_their_sources(self):
        """The shared fixture's footnotes carry Swift JSONEncoder's own keys (noteUID, noteTitle, notePlace)."""
        from server import writing
        r1 = SECTIONS['manuscripts']['revisions'][0]
        md = writing.as_markdown(r1['body'], r1['footnotes'])
        self.assertIn('[^1]: A. Writer, *Made-up Dictionary*, An Entry', md)
        self.assertIn('[^2]: Your note “A made-up note”, Example 1:1', md)

    def test_cli_and_mcp_know_the_reads(self):
        from server import cli, mcp
        self.assertIn('manuscripts', cli.COMMANDS)
        self.assertIn('preps', cli.COMMANDS)
        self.assertIn('manuscripts', mcp.TOOLS)
        self.assertIn('sermon_preps', mcp.TOOLS)
        self.assertIn('manuscript {uid, action: add|edit|title|tray|trash|restore', mcp.OPS_HELP)
        self.assertIn('sermonPrep {uid, action:', mcp.OPS_HELP)
        from server import writing
        home = self.root / 'empty'
        home.mkdir()
        self.assertEqual(writing.manuscripts(home), {'manuscripts': []})
        self.assertEqual(writing.show_preps(writing.preps(home)), 'No sermon preparations yet.')


class WritingSourceGuards(unittest.TestCase):
    """Rules of lane w1-writing held as checks (kept here so eleven lanes don't all append to
    tests/test_native_source.py; the merger may move them)."""
    native = ROOT / 'native/WordsOfLife'
    files = [*sorted((ROOT / 'native/WordsOfLife/Model').glob('Manuscript*.swift')), *sorted((ROOT / 'native/WordsOfLife/Model').glob('SermonPrep*.swift')),
             ROOT / 'native/WordsOfLife/Model/ClaudeOps+Writing.swift', ROOT / 'native/WordsOfLife/Model/WritingRoutes.swift',
             ROOT / 'native/WordsOfLife/Model/WritingSessions.swift',
             *sorted((ROOT / 'native/WordsOfLife/Views').glob('Manuscript*.swift')), *sorted((ROOT / 'native/WordsOfLife/Views').glob('SermonPrep*.swift')),
             ROOT / 'native/WordsOfLife/Views/PreachMode.swift', ROOT / 'native/WordsOfLife/Views/WritingTrash.swift',
             ROOT / 'native/WordsOfLife/Views/AddToManuscript.swift']

    def test_debug_steps_write_made_up_records_only_into_a_scratch_store(self):
        text = (ROOT / 'native/WordsOfLife/App/DebugScene+Writing.swift').read_text()
        self.assertIn('!Store.isScratch', text)
        self.assertLess(text.index('!Store.isScratch'), text.index('case "prep":'), 'checked before any step writes')

    def test_the_lane_never_deletes_a_record(self):
        for f in self.files:
            self.assertTrue(f.exists(), f)
            self.assertNotRegex(f.read_text(), r'context\.delete\(|\.delete\(\w+\)', f.name)

    def test_keeping_the_screen_awake_is_paired(self):
        text = (self.native / 'Views/PreachMode.swift').read_text()
        self.assertEqual(text.count('isIdleTimerDisabled = true'), 1)
        self.assertEqual(text.count('isIdleTimerDisabled = false'), 1)
        self.assertEqual(text.count('beginActivity('), 1)
        self.assertEqual(text.count('endActivity('), 1)
        self.assertIn('.onDisappear { PreachAwake.shared.off() }', text)
        self.assertIn('PreachAwake.shared.off() }', text.split('scenePhase')[-1])
        for f in self.native.rglob('*.swift'):
            if f.name != 'PreachMode.swift':
                self.assertNotIn('isIdleTimerDisabled = true', f.read_text(), f.name)

    def test_big_pages_join_their_sections_through_anyview(self):
        page = (self.native / 'Views/SermonPrepPage.swift').read_text()
        self.assertGreaterEqual(page.count('AnyView('), 5)
        self.assertNotIn('onGeometryChange', page, 'wide or narrow from the space offered, never measured')

    def test_no_banned_names_in_the_lanes_ui(self):
        for f in self.files:
            ui = re.findall(r'(?:Button|Text|Label|Menu|Section)\("([^"]*)"', f.read_text())
            for words in ui:
                self.assertNotIn('Insert', words, f'{f.name}: “Insert” is in glossary › Words not to use')
                self.assertNotRegex(words, r'\b[Dd]raft\b', f'{f.name}: a manuscript is never a “draft”')
                self.assertNotEqual(words, 'Notes', f'{f.name}: footnotes are “Footnotes”')

    def test_footnote_markers_have_one_owner(self):
        owner = 'ManuscriptFootnotes.swift'
        for f in self.native.rglob('*.swift'):
            if f.name != owner:
                self.assertNotIn(r'\[\^(', f.read_text(), f'{f.name} parses footnote markers; ManuscriptFootnotes owns them')


if __name__ == '__main__':
    unittest.main()
