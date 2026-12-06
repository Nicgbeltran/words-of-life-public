"""N7 product contracts checked without launching an app or reading a study."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NATIVE = ROOT / 'native/WordsOfLife'


class N7SourceTests(unittest.TestCase):
    def test_versions_and_compare_done_clear_their_own_presentation_state(self):
        source = (NATIVE / 'Views/VersionsViews.swift').read_text()
        versions = source.split('struct VersionsView: View', 1)[1].split('struct VersionCompareView: View', 1)[0]
        compare = source.split('struct VersionCompareView: View', 1)[1].split('struct HistoryInkCompare: View', 1)[0]
        self.assertIn('compare = nil; model.historyTarget = nil', versions)
        self.assertIn('VersionCompareView(target: target, version: item.id, close: { compare = nil })', versions)
        self.assertIn('Button("Done", action: close)', compare)
        self.assertNotIn('@Environment(\\.dismiss)', versions + compare)

    def test_retired_note_and_place_history_controls_are_replaced(self):
        notes = (NATIVE / 'Views/NotesPane.swift').read_text()
        writing = (NATIVE / 'Views/PageWritingLayer.swift').read_text()
        highlight = (NATIVE / 'Views/HighlightViews.swift').read_text()
        self.assertNotIn('DisclosureGroup("Revision history")', notes)
        self.assertNotIn('struct BranchNotice:', notes)
        self.assertNotIn('Bring Back Earlier Writing', writing)
        self.assertNotIn('struct NotesOnVerseSheet:', highlight)
        self.assertIn('EarlierVersionsButton', notes)
        self.assertIn('HistoryCornerButton', writing)

    def test_reader_history_modes_have_bars_and_no_defaults_storage(self):
        file = NATIVE / 'Model/HistorySession.swift'
        self.assertTrue(file.exists(), 'Reader history must have per-window state and a checked transition')
        source = file.read_text()
        self.assertIn('drainPageWritingChecked()', source)
        self.assertNotIn('defaults.set', source)
        self.assertNotIn('@AppStorage', source)
        app = (NATIVE / 'App/AppModel.swift').read_text()
        self.assertIn('var historyMode: BibleHistoryMode = .now', app)
        views = (NATIVE / 'Views/VerseStoryViews.swift').read_text()
        for name in ('Reading fresh', 'Show My Marks', 'Your Bible as in ', 'Back to Now', "This verse's history"):
            self.assertIn(name, views)
        self.assertIn('NoteAttachmentHereButton(target: anchor)', views)
        self.assertNotIn('anchor(in: model.chapter', views)

    def test_pending_native_typing_and_pencil_callbacks_are_independent(self):
        writing = (NATIVE / 'Views/PageWritingLayer.swift').read_text()
        ink = (NATIVE / 'Views/ScriptureInkView.swift').read_text()
        self.assertIn('func finishPendingTyping() -> Bool', writing)
        self.assertIn('guard keepTyped(event) else { return false }', writing)
        self.assertIn('if view is HistoryCornerButton { return true }', writing)
        self.assertIn('historyIdle.append(run)', ink)
        self.assertNotIn('self.whenIdle = completion', ink)

    def test_restore_aliases_normalize_before_the_op_switch(self):
        ops = (NATIVE / 'Model/ClaudeOps.swift').read_text()
        self.assertIn('if name == "bringBack"', ops)
        self.assertIn('checkHistoryOp(index, "bringBack"', ops)
        self.assertNotIn('case "restoreHighlight":', ops)
        file = NATIVE / 'Model/ClaudeOps+History.swift'
        self.assertTrue(file.exists())
        history = file.read_text()
        self.assertLess(history.index('actions.log("history-op", receipt, signature)'), history.index('try actions.saveHistory()'))
        self.assertNotIn('model.performBringBack', history)


if __name__ == '__main__':
    unittest.main()
