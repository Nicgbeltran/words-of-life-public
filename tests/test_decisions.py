"""docs/decisions/: each number used once, the index and the files agree, and new decisions get the next number."""
import datetime
import importlib.util
import shutil
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
spec = importlib.util.spec_from_file_location('decisions', ROOT / 'scripts/decisions.py')
decisions = importlib.util.module_from_spec(spec)
spec.loader.exec_module(decisions)


class DecisionsTests(unittest.TestCase):
    def test_the_decisions_on_this_branch_are_in_order(self):
        self.assertEqual(decisions.problems(), [])

    def test_a_number_two_lanes_took_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / 'README.md').write_text('# Decisions\n\n## Reader\n\n- [7. A](0007-a.md)\n- [7. B](0007-b.md)\n')
            (folder / '0007-a.md').write_text('# 7. A\n')
            (folder / '0007-b.md').write_text('# 7. B\n')
            self.assertEqual(len(decisions.problems(folder)), 1)
            (folder / '0007-b.md').unlink()
            self.assertEqual(len(decisions.problems(folder)), 1)  # the index still links it

    def test_new_takes_the_next_number_and_joins_the_index(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            shutil.copy(ROOT / 'docs/decisions/README.md', folder / 'README.md')
            for path in (ROOT / 'docs/decisions').glob('0*.md'):
                shutil.copy(path, folder / path.name)
            expected = decisions.next_number(folder)
            made = decisions.new('The Pencil’s new pen (lane X)', 'Reader and the text', folder, datetime.date(2026, 10, 18))
            self.assertEqual(made.name, f'{expected:04d}-the-pencils-new-pen.md')
            self.assertEqual(decisions.problems(folder), [])
            self.assertIn('\nTrial: review by YYYY-MM-DD', made.read_text(), 'the line tests/test_trials.py asks for')
            self.assertIn(f'- [{expected}. The Pencil’s new pen (lane X) (2026-10-18)]({made.name})',
                          (folder / 'README.md').read_text())


if __name__ == '__main__':
    unittest.main()
