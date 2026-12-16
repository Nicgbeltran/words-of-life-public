"""docs/trials.md: every new feature has a counter and a review date, and no trial is left past its date.

A row is under a decision's number or, for a feature built with no decision (most are: a decision
is written only when a choice was made, docs/decisions/README.md), under its lane: `lane journal`.
The same rules hold either way.
"""
import datetime
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
STARTS = datetime.date(2026, 12, 8)  # the rule begins; what landed before it is listed without a counter
DATE = r'(\d{4}-\d{2}-\d{2})'
ROW = re.compile(rf'^\|\s*(\d+|lane [a-z0-9][a-z0-9._-]*)\s*\|\s*(.+?)\s*\|\s*{DATE}\s*\|\s*(.+?)\s*\|\s*{DATE}\s*\|\s*(.*?)\s*\|\s*$')
TITLE = re.compile(rf'^# (\d+)\. .*\({DATE}\)\s*$')
LINE = re.compile(rf'^Trial: (?:review by {DATE}|none \((.{{8,}})\))\s*$', re.M)


def trials(text):
    """{decision number, or 'lane <name>': (feature, landed, [counter IDs], review by, outcome)} from the table."""
    found = {}
    for m in filter(None, map(ROW.match, text.splitlines())):
        number, feature, landed, counter, review, outcome = m.groups()
        found[int(number) if number.isdigit() else number] = (
            feature, datetime.date.fromisoformat(landed), re.findall(r'`([\w.]+)`', counter), datetime.date.fromisoformat(review), outcome)
    return found


def in_order(rows):
    """Decisions by number, then lanes by name."""
    return sorted(rows.items(), key=lambda pair: (isinstance(pair[0], str), pair[0]))


def lanes_named(rows):
    """The lanes that rows are under: 'lane journal' → journal."""
    return sorted(key.split(' ', 1)[1] for key in rows if isinstance(key, str))


def counters_in_the_app():
    catalog = (ROOT / 'native/WordsOfLife/Model/FeatureUse.swift').read_text().split('enum FeatureCatalog', 1)[1]
    return set(re.findall(r'^\s*case \w+ = "([\w.]+)"', catalog, re.M))


def decision_problems(files, rows, starts=STARTS):
    """What is wrong with the Trial line of each decision ({file name: text}) dated since the rule began."""
    out = []
    for name, text in sorted(files.items()):
        title = TITLE.match(text.split('\n', 1)[0])
        if not title or datetime.date.fromisoformat(title.group(2)) < starts:
            continue
        number, line = int(title.group(1)), LINE.search(text)
        if not line:
            out.append(f'{name}: no line "Trial: review by YYYY-MM-DD" or "Trial: none (why)"')
        elif line.group(1) and number not in rows:
            out.append(f'{name}: on trial, with no row for {number} in docs/trials.md')
        elif line.group(1) and rows[number][3].isoformat() != line.group(1):
            out.append(f'{name}: says review by {line.group(1)}, docs/trials.md says {rows[number][3]}')
        elif line.group(2) and number in rows:
            out.append(f'{name}: says "Trial: none" and has a row in docs/trials.md')
    return out


def row_problems(rows, counters, starts=STARTS):
    out = []
    for number, (feature, landed, named, review, outcome) in in_order(rows):
        out += [f'{number}: no counter `{each}` in FeatureCatalog' for each in named if each not in counters]
        if landed >= starts and not named:
            out.append(f'{number} ({feature}): landed since {starts} with no counter')
        if review <= landed:
            out.append(f'{number}: its review date is not after the day it landed')
    return out


class TrialsTests(unittest.TestCase):
    def setUp(self):
        self.rows = trials((ROOT / 'docs/trials.md').read_text())

    def test_no_trial_is_past_its_review_date_without_an_outcome(self):
        today = datetime.date.today()
        late = [f'{number} {row[0]} (review by {row[3]})' for number, row in in_order(self.rows) if row[3] < today and not row[4]]
        self.assertEqual(late, [], 'A trial is over: read its counts (scripts/wol usage --since 30d) and ask the author '
                                   'to keep, change or remove it; his answer goes in Outcome (or a new date and why)')

    def test_each_trial_names_a_decision_and_a_counter_the_app_has(self):
        self.assertEqual(row_problems(self.rows, counters_in_the_app()), [])
        numbers = {int(path.name[:4]) for path in (ROOT / 'docs/decisions').glob('0*.md')}
        self.assertEqual(sorted(key for key in self.rows if isinstance(key, int) and key not in numbers), [],
                         'a row names a decision that does not exist')
        self.assertEqual([lane for lane in lanes_named(self.rows) if not (ROOT / 'docs/lanes' / f'{lane}.md').is_file()], [],
                         'a row under a lane names its pitch: docs/lanes/<lane>.md')

    def test_each_new_decision_says_whether_it_is_on_trial(self):
        files = {path.name: path.read_text() for path in (ROOT / 'docs/decisions').glob('0*.md')}
        self.assertEqual(decision_problems(files, self.rows), [],
                         'docs/trials.md says what the line is and when a decision needs a row')

    def test_the_table_and_the_rules_are_read(self):
        day = datetime.date
        rows = trials('| 7 | A thing | 2026-12-09 | `page.today`, `x.y` | 2027-01-09 | kept |\n'
                      '| 8 | Another | 2026-12-01 | none yet | 2027-01-05 | |\n| Decision | Feature |\n|---|---|')
        self.assertEqual(rows, {7: ('A thing', day(2026, 12, 9), ['page.today', 'x.y'], day(2027, 1, 9), 'kept'),
                                8: ('Another', day(2026, 12, 1), [], day(2027, 1, 5), '')})
        self.assertEqual(row_problems(rows, {'page.today'}), ['7: no counter `x.y` in FeatureCatalog'])
        self.assertEqual(row_problems({9: ('New', day(2026, 12, 9), [], day(2027, 1, 9), '')}, set()),
                         [f'9 (New): landed since {STARTS} with no counter'])
        self.assertIn('page.today', counters_in_the_app())
        self.assertNotIn('addNote', counters_in_the_app(), 'only the catalog\'s own IDs')
        new, old = '# 7. A thing (2026-12-09)\n\nStatus: In force.\n', '# 6. Before the rule (2026-12-05)\n\nStatus: In force.\n'
        self.assertEqual(decision_problems({'0006-x.md': old, '0007-a.md': new}, rows),
                         ['0007-a.md: no line "Trial: review by YYYY-MM-DD" or "Trial: none (why)"'])
        self.assertEqual(decision_problems({'0007-a.md': new + 'Trial: review by 2027-01-09\n'}, rows), [])
        self.assertEqual(decision_problems({'0007-a.md': new + 'Trial: review by 2027-02-01\n'}, rows),
                         ['0007-a.md: says review by 2027-02-01, docs/trials.md says 2027-01-09'])
        self.assertEqual(decision_problems({'0009-b.md': '# 9. B (2026-12-09)\n\nTrial: review by 2027-01-09\n'}, rows),
                         ['0009-b.md: on trial, with no row for 9 in docs/trials.md'])
        self.assertEqual(decision_problems({'0009-b.md': '# 9. B (2026-12-09)\n\nTrial: none (a speed fix)\n'}, rows), [])
        self.assertEqual(decision_problems({'0007-a.md': new + 'Trial: none (a speed fix)\n'}, rows),
                         ['0007-a.md: says "Trial: none" and has a row in docs/trials.md'])
        # A feature built with no decision has its row under its lane, held to the same rules.
        rows = trials('| lane journal | The journal | 2026-12-09 | `page.journal` | 2027-01-09 | |\n'
                      '| lane read-aloud.2 | Voices | 2026-12-09 | none yet | 2026-12-09 | kept |\n'
                      '| 7 | A thing | 2026-12-09 | `page.today` | 2027-01-09 | |\n'
                      '| Lane Shouting | No | 2026-12-09 | none | 2027-01-09 | |\n| lane | Nameless | 2026-12-09 | none | 2027-01-09 | |')
        self.assertEqual(list(rows), ['lane journal', 'lane read-aloud.2', 7], 'a lane is named as its pitch file is')
        self.assertEqual(rows['lane journal'], ('The journal', day(2026, 12, 9), ['page.journal'], day(2027, 1, 9), ''))
        self.assertEqual(lanes_named(rows), ['journal', 'read-aloud.2'])
        self.assertEqual(row_problems(rows, {'page.today'}),
                         ['lane journal: no counter `page.journal` in FeatureCatalog',
                          f'lane read-aloud.2 (Voices): landed since {STARTS} with no counter',
                          'lane read-aloud.2: its review date is not after the day it landed'], 'decisions first, then lanes')
        self.assertEqual(decision_problems({'0007-a.md': '# 7. A thing (2026-12-09)\n\nTrial: review by 2027-01-09\n'}, rows), [],
                         "a lane's row never stands in for a decision's")
        self.assertEqual(decision_problems({'0009-b.md': '# 9. B (2026-12-09)\n\nTrial: review by 2027-01-09\n'}, rows),
                         ['0009-b.md: on trial, with no row for 9 in docs/trials.md'])
        # The line `decisions.py new` writes is a prompt, not an answer.
        stub = 'Trial: review by YYYY-MM-DD (and a row in docs/trials.md), or none (why he can\'t use or not use it)\n'
        self.assertEqual(len(decision_problems({'0009-b.md': '# 9. B (2026-12-09)\n\n' + stub}, rows)), 1)


if __name__ == '__main__':
    unittest.main()
