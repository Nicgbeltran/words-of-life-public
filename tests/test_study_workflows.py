import copy
import json
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
from server import cli, mcp, native, study_workflows
from server.store import restore_study
from tests import test_store as fixture


class StudyWorkflowReadTests(unittest.TestCase):
    def setUp(self):
        fixture.native_setUp(self)
        self.home = self.root / "data"
    tearDown = fixture.StoreTests.tearDown

    def populate(self):
        archive = json.loads((Path(__file__).parent / 'fixtures/native-export.json').read_text())
        restore_study(self.db, archive)
        native.write_book_study(self.home, archive)
        return archive

    def test_read_returns_frozen_steps_progress_and_ordinary_note_words(self):
        archive = self.populate()
        result = study_workflows.listing(self.db, self.home)
        run = result['runs'][0]
        self.assertEqual((run['title'], run['step_number']), ('Reading natively', 3))
        self.assertEqual(len(run['steps']), 6)
        answer = run['steps'][0]['answer']
        self.assertEqual(answer['note_id'], archive['notes'][0]['id'])
        self.assertTrue(answer['body'].startswith('Written natively, then edited'))
        self.assertFalse(answer['note_missing'])
        self.assertTrue(run['steps'][1]['answer']['skipped'])
        self.assertEqual(run['steps'][3]['opens'], 'crossrefs')

    def test_removed_runs_and_missing_notes_are_explicit(self):
        archive = self.populate()
        section = archive['study_workflows']
        section['runs'][0]['deleted_at'] = '2026-10-13T12:00:00Z'
        section['answers'][0]['note_id'] = 'not-arrived'
        native.write_book_study(self.home, archive)
        self.assertEqual(study_workflows.listing(self.db, self.home)['runs'], [])
        result = study_workflows.listing(self.db, self.home, removed=True)
        self.assertTrue(result['runs'][0]['steps'][0]['answer']['note_missing'])
        self.assertIsNone(result['runs'][0]['steps'][0]['answer']['body'])
        self.assertIn('not here yet', study_workflows.as_text(result))
        with self.assertRaises(ValueError):
            study_workflows.listing(self.db, self.home, run='fixture-workflow')

    def test_sermon_answer_read_keeps_it_out_of_bible_notes(self):
        archive = self.populate()
        sermon = archive['sermon_study']['sermons'][0]
        page = archive['sermon_study']['notes'][0]
        run = archive['study_workflows']['runs'][0]
        run['sermon_id'] = sermon['id']
        archive['study_workflows']['answers'][0]['note_id'] = page['id']
        native.write_book_study(self.home, archive)
        result = study_workflows.listing(self.db, self.home)
        self.assertEqual(result['runs'][0]['sermon_id'], sermon['id'])
        self.assertIn('Heard on Sunday', result['runs'][0]['steps'][0]['answer']['body'])
        self.assertFalse(result['runs'][0]['steps'][0]['answer']['note_missing'])

    def test_trashed_note_is_distinct_from_missing_note(self):
        archive = self.populate()
        self.db.execute('UPDATE notes SET deleted_at=? WHERE id=?', ('2026-10-13T12:00:00Z', archive['notes'][0]['id']))
        result = study_workflows.listing(self.db, self.home)
        answer = result['runs'][0]['steps'][0]['answer']
        self.assertFalse(answer['note_missing'])
        self.assertIsNotNone(answer['note_deleted_at'])
        self.assertIn('note in Trash', study_workflows.as_text(result))

    def test_cli_and_mcp_use_the_same_read(self):
        self.populate()
        result = cli.cmd_study_runs(self.db, SimpleNamespace(run=None, removed=False), self.home)
        self.assertIn('step 3 of 6', cli.show_study_runs(result))
        self.assertEqual(cli.parser().parse_args(['study_runs', '--json']).command, 'study_runs')
        with patch.object(mcp, 'NATIVE', False):
            response = mcp.call_tool(self.home, 'study_runs', {'run': 'fixture-workflow'})
        self.assertFalse(response.get('isError', False), response)
        decoded = json.loads(response['content'][0]['text'])
        self.assertEqual(decoded['runs'][0]['id'], 'fixture-workflow')
        self.assertTrue(mcp.TOOLS['study_runs'][3]['readOnlyHint'])
        self.assertIn('studyRun', mcp.OPS_HELP)

    def test_empty_older_archive_has_no_workflows(self):
        native.write_book_study(self.home, {})
        self.assertEqual(study_workflows.listing(self.db, self.home), {'methods': [], 'runs': []})
        self.assertEqual(study_workflows.as_text({'runs': []}), 'No saved studies yet.')

    def test_methods_and_latest_answer_links_are_retained(self):
        archive = self.populate()
        section = archive['study_workflows']
        section['methods'] = [{'id': 'mine', 'title': 'My method', 'deleted_at': None}]
        older = copy.deepcopy(section['answers'][0])
        older['note_id'] = 'older'; older['updated_at'] = '2020-01-01T00:00:00Z'
        section['answers'].append(older)
        native.write_book_study(self.home, archive)
        result = study_workflows.listing(self.db, self.home)
        self.assertEqual(result['methods'][0]['title'], 'My method')
        self.assertFalse(result['runs'][0]['steps'][0]['answer']['note_missing'])
        with self.assertRaises(ValueError):
            study_workflows.listing(self.db, self.home, run='fixture')

    def test_newer_offline_skip_preserves_saved_answer_link(self):
        archive = self.populate()
        answered = archive['study_workflows']['answers'][0]
        newer_skip = dict(answered, note_id=None, skipped=True, updated_at='2099-01-01T00:00:00Z')
        archive['study_workflows']['answers'].append(newer_skip)
        native.write_book_study(self.home, archive)
        answer = study_workflows.listing(self.db, self.home)['runs'][0]['steps'][0]['answer']
        self.assertTrue(answer['skipped'])
        self.assertEqual(answer['note_id'], answered['note_id'])
        self.assertTrue(answer['body'].startswith('Written natively, then edited'))
        self.assertFalse(answer['note_missing'])



NATIVE = Path(__file__).resolve().parents[1] / 'native' / 'WordsOfLife'


class StudyToolsSourceGuards(unittest.TestCase):
    """Lane w1-studies: Study tools in the head, twelve step tools, a real date for Sunday."""

    def swift_tools(self):
        import re
        source = (NATIVE / 'Model' / 'StudyWorkflowsTools.swift').read_text()
        block = re.search(r'static let toolOrder = \[(.*?)\]', source, re.S).group(1)
        return re.findall(r'"([A-Za-z]+)"', block)

    def test_tool_list_matches_the_docs_and_the_mcp_description(self):
        tools = self.swift_tools()
        self.assertEqual(len(tools), 12)
        ops = (Path(__file__).resolve().parents[1] / 'docs' / 'claude-ops.md').read_text()
        section = ops[ops.index('## Saved study workflows'):]
        section = section[:section.index('`studyRun` uses')]
        for tool in tools:
            self.assertIn('`%s`' % tool, section, tool)
        self.assertIn(', '.join(tools), mcp.OPS_HELP)

    def test_built_in_ids_are_documented(self):
        import re
        source = (NATIVE / 'Model' / 'StudyWorkflowsMethods.swift').read_text()
        ids = re.findall(r'\.init\(id: "(builtin:[a-z-]+)"', source)
        self.assertEqual(len(ids), 8)
        ops = (Path(__file__).resolve().parents[1] / 'docs' / 'claude-ops.md').read_text()
        for built_in in ids + ['builtin:read-closely', 'builtin:after-sermon', 'builtin:one-word']:
            self.assertIn(built_in, ops)
            self.assertIn(built_in, mcp.OPS_HELP)
        self.assertNotIn('builtin:daily-reading', source)

    def test_planned_sunday_is_a_date_picker(self):
        source = (NATIVE / 'Views' / 'SundayPreparationViews.swift').read_text()
        self.assertIn('DatePicker("Planned Sunday"', source)
        self.assertNotIn('yyyy-MM-dd)"', source)

    def test_study_tools_are_in_the_head_and_the_column_only_where_it_stands_alone(self):
        reader = (NATIVE / 'Views' / 'ReaderView.swift').read_text()
        self.assertGreaterEqual(reader.count('StudyToolsMenu(style: .head)'), 3)
        self.assertIn('StudyToolsMenu(style: .row)', reader)
        self.assertNotIn('asMenu: true', reader)
        notes = (NATIVE / 'Views' / 'NotesPane.swift').read_text()
        # The column keeps it where the column stands alone, and wherever no Bible tab (so no reader
        # head) is in front beside it: a book, the Library, a step's tool in the Bible's tile.
        self.assertEqual(notes.count('StudyToolsMenu()'), 2)
        self.assertEqual(notes.count('StudyToolsMenu()'), notes.count('if collapsed || !model.bibleOnScreen { StudyToolsMenu() }'))
        for path in NATIVE.rglob('*.swift'):
            self.assertNotIn('hands.and.sparkles', path.read_text(), path.name)

    def test_a_steps_tool_shows_above_its_instruction(self):
        # The instruction box is a fixed 130 points, so a button below it sat under the study panel's
        # fold (seen on an iPad simulator, 2026-11-28).
        source = (NATIVE / 'Views' / 'StudyWorkflowViews.swift').read_text()
        self.assertEqual(source.count('accessibilityIdentifier("workflow.tool." + tool)'), 1)
        button = source[source.index('private func toolButton('):]
        self.assertIn('accessibilityIdentifier("workflow.tool." + tool)', button[:button.index('private func instruction(')])
        # The Mac: the tool first in the column beside the step list.
        body = source[source.index('private func instruction('):]
        body = body[:body.index('private func go(')]
        self.assertLess(body.index('toolButton(step, run: run)'), body.index('accessibilityIdentifier("workflow.instruction")'))
        # The iPad and iPhone: beside the step's name, then the instruction without it.
        compact = source[source.index('#else', source.index('#if os(macOS)', source.index('private func runPanel('))):]
        self.assertLess(compact.index('toolButton(current, run: run)'), compact.index('withTool: false'))

    def test_review_names_and_no_guessed_delay(self):
        # One action, one name: the Saved studies row says what the panel says.
        views = (NATIVE / 'Views' / 'StudyWorkflowViews.swift').read_text()
        self.assertNotIn('Button("Document…")', views)
        self.assertEqual(views.count('Button("Make a study document…")'), 3)
        # The iPhone's clause tool waits for the Bible tab's bar, not a fixed delay.
        tools = (NATIVE / 'Model' / 'StudyWorkflowsTools.swift').read_text()
        self.assertNotIn('asyncAfter', tools)
        self.assertIn('pendingClauseOutline = selection', tools)
        self.assertIn('model.pendingClauseOutline = nil', (NATIVE / 'Views' / 'ReaderView.swift').read_text())
        # Back to the study: the same words in the menu and the Mac's row.
        response = (NATIVE / 'Views' / 'StudyResponseViews.swift').read_text()
        self.assertEqual(response.count('Button(StudyWorkflows.backLabel(running))'), 2)
        self.assertNotIn('Back to the study · step', response)
