"""scripts/faster_scale.py: the journal's FASTER dropdowns read a file made from his daily note template.

The template here is made up: the real lists are a published work's and stay out of Git.
"""
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location('faster_scale', ROOT / 'scripts' / 'faster_scale.py')
faster_scale = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(faster_scale)

TEMPLATE = """## Morning
### Not a stage
option(ignored outside the section)

## ⚡ FASTER Scale Check-In
> Click **+** next to each category.
### 1️⃣ Restoration
*A line about the stage.*
```meta-bind
INPUT[inlineListSuggester(
  option(first thing),
  option('second, with a comma'),
  option(third thing)
):restoration]
```
### 2️⃣ Forgetting Priorities (F)
```meta-bind
INPUT[inlineListSuggester(
  option('can\\'t think of one'),
  option(another)
):forgetting]
```
> [!example]- Reflection — Forgetting Priorities
> **Focus:** `INPUT[text:focus_forgetting]`
### 📍 Today's Summary
**Double Bind I'm facing:**

## Evening
### 3️⃣ Anxiety (A)
option(after the section)
"""


class FasterScaleTests(unittest.TestCase):
    def test_the_sections_stages_and_their_behaviours_in_order(self):
        stages = faster_scale.parse(TEMPLATE)
        self.assertEqual([s['name'] for s in stages], ['Restoration', 'Forgetting Priorities (F)'])
        self.assertEqual(stages[0]['behaviours'], ['first thing', 'second, with a comma', 'third thing'])
        self.assertEqual(stages[1]['behaviours'], ['can’t think of one', 'another'])

    def test_a_heading_with_no_list_and_anything_outside_the_section_is_left_out(self):
        names = [s['name'] for s in faster_scale.parse(TEMPLATE)]
        self.assertNotIn('Today’s Summary', names)
        self.assertNotIn('Today\'s Summary', names)
        self.assertNotIn('Not a stage', names)
        self.assertNotIn('Anxiety (A)', names)

    def test_the_file_is_written_into_the_data_home_and_a_dry_run_writes_nothing(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder) / 'home'
            home.mkdir()
            template = Path(folder) / 'template.md'
            template.write_text(TEMPLATE, encoding='utf-8')
            self.assertEqual(faster_scale.main([str(template), '--data-home', str(home), '--dry-run']), 0)
            self.assertEqual(list(home.iterdir()), [])
            self.assertEqual(faster_scale.main([str(template), '--data-home', str(home)]), 0)
            self.assertEqual([p.name for p in home.iterdir()], [faster_scale.FILE_NAME])
            kept = json.loads((home / faster_scale.FILE_NAME).read_text(encoding='utf-8'))
            self.assertEqual([s['name'] for s in kept['stages']], ['Restoration', 'Forgetting Priorities (F)'])
            self.assertEqual(template.read_text(encoding='utf-8'), TEMPLATE, 'the template is never written')

    def test_no_section_or_no_data_home_writes_nothing(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder) / 'home'
            template = Path(folder) / 'template.md'
            template.write_text('## Morning\n### A\noption(x)\n', encoding='utf-8')
            self.assertEqual(faster_scale.main([str(template), '--data-home', str(folder)]), 1)
            template.write_text(TEMPLATE, encoding='utf-8')
            self.assertEqual(faster_scale.main([str(template), '--data-home', str(home)]), 1)
            self.assertFalse(home.exists())

    def test_the_file_name_is_the_apps(self):
        swift = (ROOT / 'native/WordsOfLife/Model/FasterScale.swift').read_text(encoding='utf-8')
        self.assertIn(f'static let fileName = "{faster_scale.FILE_NAME}"', swift)


if __name__ == '__main__':
    unittest.main()
