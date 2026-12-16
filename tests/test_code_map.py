"""docs/code-map.md is held to the code (lane paper).

The code map is kept by hand, and since lane fast-lane it picks a landing's UI tests: a screen file
on no row is gated in full. So a file's row can't be left to memory. Every Swift file under
native/WordsOfLife's Views, Model, App, iOS and Mac folders is on a row of the code map, or is one
of the files that were on no row when this check began (tests/code_map_unmapped.txt). That list
only shrinks: a new file goes on its feature's row in the landing that adds it, a listed file that
gets its row comes off the list, and nothing is ever added to it.

The rows are read by scripts/ask_track.py's own reader (code_map_classes), the one land.sh's
sorter uses, so the check and the gate can't read the map two ways.
"""

import importlib.util
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CODE_MAP = ROOT / 'docs' / 'code-map.md'
LIST = Path(__file__).with_name('code_map_unmapped.txt')
FOLDERS = ('Views', 'Model', 'App', 'iOS', 'Mac')
# How many files the list held when the check began. Lower it as the list shrinks; never raise it.
LISTED_AT_MOST = 122

spec = importlib.util.spec_from_file_location('ask_track', ROOT / 'scripts' / 'ask_track.py')
ask_track = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ask_track)
APP = ask_track.APP  # native/WordsOfLife/


def listed(text):
    """The list's files, as paths under native/WordsOfLife/."""
    return [line.strip() for line in text.splitlines() if line.strip() and not line.lstrip().startswith('#')]


def swift_files(app):
    return sorted(path.relative_to(app).as_posix() for folder in FOLDERS for path in (Path(app) / folder).rglob('*.swift'))


def short(path):
    """Views/Name.swift as a row of the code map writes it: `V/Name.swift`."""
    for letter, folder in ask_track.CODE_MAP_FOLDERS.items():
        if path.startswith(folder):
            return letter + path[len(folder):]
    return path


def problems(files, code_map, frozen):
    """What is wrong: a file on no row and not on the list, and a list line that should be gone."""
    _, unmapped = ask_track.code_map_classes(code_map, [APP + path for path in files])
    unmapped = {path[len(APP):] for path in unmapped}
    out = [f"add {APP}{path} to its feature's row in docs/code-map.md (as `{short(path)}`)" for path in sorted(unmapped - set(frozen))]
    for path in sorted(set(frozen)):
        if path not in files:
            out.append(f'take {path} out of tests/{LIST.name}: it is not a file any more (a renamed file goes on its row)')
        elif path not in unmapped:
            out.append(f'take {path} out of tests/{LIST.name}: it is on a row of the code map now')
    out += [f'{path} is in tests/{LIST.name} twice' for path in sorted({p for p in frozen if frozen.count(p) > 1})]
    return out


ROWS = """| Feature | Files | Tests | Decision |
|---|---|---|---|
| Today | `V/TodayView.swift`, `M/Today.swift` (the readings), `iOS/TodayBar.swift` | TodayNavigationUITests | 12 |
| Journal | `V/Journal/JournalPage.swift`, `A/JournalCommands.swift`, `Mac/JournalMenu.swift` | JournalUITests | — |
"""
ON_A_ROW = ['Views/TodayView.swift', 'Model/Today.swift', 'iOS/TodayBar.swift', 'Views/Journal/JournalPage.swift', 'App/JournalCommands.swift',
            'Mac/JournalMenu.swift']


class RuleTests(unittest.TestCase):
    def test_a_file_on_a_row_or_on_the_list_is_fine(self):
        self.assertEqual(problems(ON_A_ROW + ['Model/Old.swift'], ROWS, ['Model/Old.swift']), [])

    def test_a_new_file_on_no_row_fails_and_says_what_to_do(self):
        found = problems(ON_A_ROW + ['Views/NewSheet.swift', 'Model/NewStore.swift'], ROWS, [])
        self.assertEqual(found, ["add native/WordsOfLife/Model/NewStore.swift to its feature's row in docs/code-map.md (as `M/NewStore.swift`)",
                                 "add native/WordsOfLife/Views/NewSheet.swift to its feature's row in docs/code-map.md (as `V/NewSheet.swift`)"])

    def test_a_file_named_only_in_prose_or_in_another_folder_is_not_on_a_row(self):
        prose = ROWS + '\nSee `V/Loose.swift` for more.\n| Other | `M/TodayView.swift` | | |\n'
        self.assertEqual(len(problems(ON_A_ROW + ['Views/Loose.swift'], prose, [])), 1, 'a row is a line of the table')
        self.assertEqual(len(problems(['Model/TodayView.swift', 'Views/TodayView.swift'], '| Other | `M/TodayView.swift` | | |', [])), 1,
                         'the folder is part of the name')

    def test_the_list_only_shrinks(self):
        self.assertEqual(problems(ON_A_ROW, ROWS, ['Views/TodayView.swift']),
                         ['take Views/TodayView.swift out of tests/code_map_unmapped.txt: it is on a row of the code map now'])
        self.assertEqual(problems(ON_A_ROW, ROWS, ['Views/Gone.swift']),
                         ['take Views/Gone.swift out of tests/code_map_unmapped.txt: it is not a file any more (a renamed file goes on its row)'])
        self.assertEqual(problems(ON_A_ROW + ['Model/Old.swift'], ROWS, ['Model/Old.swift', 'Model/Old.swift']),
                         ['Model/Old.swift is in tests/code_map_unmapped.txt twice'])

    def test_the_list_is_read_without_its_comments(self):
        self.assertEqual(listed('# why this is here\n\nViews/A.swift\n  Model/B.swift  \n'), ['Views/A.swift', 'Model/B.swift'])


class RealCodeMapTests(unittest.TestCase):
    def test_every_swift_file_is_on_a_row_or_was_off_the_map_when_the_check_began(self):
        files = swift_files(ROOT / APP)
        self.assertGreater(len(files), 500, 'the app was found')
        self.assertEqual(problems(files, CODE_MAP.read_text(encoding='utf-8'), listed(LIST.read_text(encoding='utf-8'))), [])

    def test_the_list_never_grows(self):
        mine = listed(LIST.read_text(encoding='utf-8'))
        self.assertLessEqual(len(mine), LISTED_AT_MOST, "a new file goes on its feature's row in docs/code-map.md, never on this list")
        # And none it didn't have on main (when this is a checkout with main to compare: land.sh's is).
        main = subprocess.run(['git', '-C', str(ROOT), 'show', f'origin/main:tests/{LIST.name}'], capture_output=True, text=True)
        if main.returncode == 0:
            self.assertEqual(sorted(set(mine) - set(listed(main.stdout))), [],
                             "added to the list since main: put each on its feature's row in docs/code-map.md instead")


if __name__ == '__main__':
    unittest.main()
