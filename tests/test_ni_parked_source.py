"""Safety boundaries for the workflow layout and pure read classifier."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ParkedSourceTests(unittest.TestCase):
    def test_unanchored_sheet_presenter_is_only_in_the_phone_root(self):
        views = ROOT / 'native/WordsOfLife/Views'
        root = (views / 'RootView.swift').read_text()
        phone = (views / 'PhoneRoot.swift').read_text()
        presenter = '.sheet(item: $model.unanchoredSheet)'
        self.assertFalse(presenter in root, 'the iPad uses a tile; do not wrap its Notes/editor tree in the phone sheet presenter')
        self.assertTrue(presenter in phone, 'the iPhone keeps its half-height sheet')
        # `if` since the facing page went (N3, N4); `else if` after it before.
        self.assertRegex(root, r'(else )?if Device\.isPhone \{ AnyView\(PhoneRoot\(\)\) \}')
        self.assertIn('.presentationBackgroundInteraction(.enabled(upThrough: .medium))', phone)

    def test_workflow_targets_can_grow_without_forcing_an_ideal_vertical_size(self):
        views = ROOT / 'native/WordsOfLife/Views'
        # The label's target must allow wrapped words to grow. This is a sizing guard;
        # the narrow-portrait missing-editor regression still needs its real UI query.
        code = '\n'.join(path.read_text() for path in views.glob('StudyWorkflow*.swift'))
        label = code[code.index('func workflowTouchLabel'):]
        label = label[:label.index('\n}')]
        self.assertIn('minHeight: 44', label)
        self.assertNotIn('.frame(height:', label, 'a minimum target must allow a taller wrapped label')
        self.assertNotIn('.fixedSize(', label, 'do not force ideal height inside the measured workflow row')

    def test_classifier_has_no_write_or_search_path(self):
        code = (ROOT / 'native/WordsOfLife/Model/UnanchoredMarks.swift').read_text().split('extension StudyActions')[0]
        for mutation in ('context.save', 'changeMark(', 'context.insert', 'context.delete', 'Reading.locate'):
            self.assertNotIn(mutation, code)
