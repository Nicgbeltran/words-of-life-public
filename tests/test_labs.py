"""Every Labs setting has a review date in docs/labs.md, and none is past it."""
import datetime
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
ROW = re.compile(r'^\|\s*`(?P<key>labs\.[\w.]+)`\s*\|.*\|\s*(?P<date>\d{4}-\d{2}-\d{2})\s*\|\s*$')


def listed(text):
    return {m.group('key'): datetime.date.fromisoformat(m.group('date'))
            for m in map(ROW.match, text.splitlines()) if m}


def keys_in_the_app():
    found = set()
    for path in (ROOT / 'native/WordsOfLife').rglob('*.swift'):
        found.update(re.findall(r'static let \w+Key = "(labs\.[\w.]+)"', path.read_text(errors='replace')))
    return found


class LabsTests(unittest.TestCase):
    def test_every_labs_setting_is_listed_with_a_review_date(self):
        missing = sorted(keys_in_the_app() - set(listed((ROOT / 'docs/labs.md').read_text())))
        self.assertEqual(missing, [], 'Add each new Labs setting to docs/labs.md with the date it is reviewed by')

    def test_no_labs_feature_is_past_its_review_date(self):
        today = datetime.date.today()
        late = sorted(f'{key} (review by {date})' for key, date in listed((ROOT / 'docs/labs.md').read_text()).items()
                      if date < today)
        self.assertEqual(late, [], 'A Labs trial is over: ask the author to make it ordinary, extend it '
                                   '(a new date in docs/labs.md and why) or remove it')

    def test_the_table_is_read(self):
        rows = listed('| `labs.x` | X | 2026-10-15 | 91 | 2026-01-01 |\n| other | row |')
        self.assertEqual(rows, {'labs.x': datetime.date(2026, 1, 1)})
        self.assertIn('labs.askMyNotes', keys_in_the_app())


if __name__ == '__main__':
    unittest.main()
