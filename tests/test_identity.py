"""Whose build this is, written once (lane identity-file, docs/identity.md).

The Apple team, the bundle id prefix, the iCloud containers, the app groups and the devices are the
owner's, and each is written in one place: native/Identity.xcconfig for the build and the tools,
native/WordsOfLife/Model/AppIdentity.swift for the code. These tests keep it so: the two files and
their readers agree, the example has the same keys, and none of those values is written anywhere
else in the tracked code. What Xcode resolves them to is native/tools/identity-check.py's job.
"""
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from server import identity

ROOT = Path(__file__).resolve().parent.parent
NATIVE = ROOT / 'native'
SWIFT = NATIVE / 'WordsOfLife' / 'Model' / 'AppIdentity.swift'
SHELL = NATIVE / 'tools' / 'identity.sh'
PROJECT = NATIVE / 'project.yml'
# Where the guard looks: the code, not the docs (history) and not Markdown.
SCANNED = ('native', 'scripts', 'server', 'shared', 'tests')
# The two files that may write the values.
IDENTITY_FILES = ('native/Identity.xcconfig', 'native/WordsOfLife/Model/AppIdentity.swift')
# Everything else that still does, with its reason, by path and how many lines. FROZEN: this list
# may only shrink. A new identifier goes in Identity.xcconfig or AppIdentity.swift, never here.
ALLOWED = {
    # The nightly speed tour's launchd job: launchd reads the label and the paths as written (a
    # property list can't name a variable), and the author has it installed under this label, so a
    # new name would leave the old job loaded. Its file is named after the label.
    'native/tools/{prefix}.wol-speed-nightly.plist': ('its name', 'its Label'),
}
ALLOWED_AT_MOST = 2  # the lines above, counted; lower it when one goes


def needles():
    """The owner's own strings, read from the identity file so this test holds none of them."""
    values = identity.VALUES
    prefix = values['WOL_BUNDLE_PREFIX']
    return {
        'the Apple team id': values['WOL_TEAM_ID'],
        'the bundle id prefix': prefix,
        'the bundle id prefix, as iCloud Drive spells it': prefix.replace('.', '~'),
        "the iPad's device id": values['WOL_DEVICE_IPAD'],
        "the iPhone's device id": values['WOL_DEVICE_IPHONE'],
    }


def placeholders_only():
    """A tree nobody has made their own yet: the identity file still holds the example's team id
    (the public tree is exported this way). There is no owner's string in it to guard."""
    return re.fullmatch(r'X{10}', identity.VALUES['WOL_TEAM_ID']) is not None


def git(*arguments, ok=(0,)):
    answer = subprocess.run(['git', *arguments], cwd=ROOT, capture_output=True, text=True)
    if answer.returncode not in ok:
        raise RuntimeError(f'git {" ".join(arguments)}: {answer.stderr.strip()}')
    return answer.stdout


def findings(revision=None):
    """(path, line number or 0 for the path itself, what was found) for each of the owner's strings
    in tracked code outside the identity files: the working tree's, or a commit's (`revision`)."""
    found = []
    wanted = needles()
    scope = [f':(glob){folder}/**' for folder in SCANNED] + [':(exclude,glob)**/*.md']
    names = (git('ls-tree', '-r', '--name-only', revision, '--', *SCANNED) if revision
             else git('ls-files', '--', *SCANNED)).splitlines()
    for path in names:
        if path.endswith('.md') or path in IDENTITY_FILES:
            continue
        for what, needle in wanted.items():
            if needle in path:
                found.append((path, 0, what))
    patterns = [part for needle in wanted.values() for part in ('-e', needle)]
    grep = git('grep', '-n', '-I', '-F', '--no-color', *patterns, *([revision] if revision else []), '--', *scope, ok=(0, 1))
    for line in grep.splitlines():
        if revision:
            line = line.split(':', 1)[1]
        path, number, text = line.split(':', 2)
        if path in IDENTITY_FILES:
            continue
        for what, needle in wanted.items():
            if needle in text:
                found.append((path, int(number), what))
    return sorted(set(found))


def swift_constants():
    """AppIdentity's constants, each string literal with its \\(name) parts filled from the lines above."""
    text = SWIFT.read_text()
    body = text.split('enum AppIdentity {', 1)[1].rsplit('}', 1)[0]
    constants = {}
    for line in body.splitlines():
        line = line.strip()
        if not line or line.startswith('//'):
            continue
        found = re.fullmatch(r'static let (\w+) = "((?:[^"\\]|\\\(\w+\))*)"', line)
        if not found:
            raise AssertionError(f'AppIdentity.swift holds only `static let name = "…"` lines: {line}')
        constants[found[1]] = re.sub(r'\\\((\w+)\)', lambda part: constants[part[1]], found[2])
    return constants


class OneFile(unittest.TestCase):
    def test_the_example_has_exactly_the_same_keys_and_none_of_the_values(self):
        real, example = identity.read(identity.FILE), identity.read(identity.EXAMPLE)
        self.assertEqual(list(example), list(real), 'Identity.example.xcconfig: the same keys, in the same order')
        if placeholders_only():
            self.skipTest('the identity file holds the placeholders itself: nothing of an owner to keep out of the example')
        for what, needle in needles().items():
            self.assertNotIn(needle, identity.EXAMPLE.read_text(), f'the example holds {what}: placeholders only')
        self.assertNotIn(real['WOL_SLOTS_APP_GROUP'], identity.EXAMPLE.read_text())
        self.assertRegex(example['WOL_TEAM_ID'], r'^X{10}$')
        self.assertEqual(example['WOL_BUNDLE_PREFIX'], 'com.example')

    def test_each_value_is_a_plain_identifier(self):
        self.assertRegex(identity.TEAM_ID, r'^[A-Z0-9]{10}$')
        self.assertRegex(identity.BUNDLE_PREFIX, r'^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$')
        for name in ('WOL_BUNDLE_ID', 'WOL_BUNDLE_ID_PUBLIC'):
            self.assertTrue(identity.VALUES[name].startswith(identity.BUNDLE_PREFIX + '.'), name)
        self.assertNotEqual(identity.BUNDLE_ID, identity.BUNDLE_ID_PUBLIC, 'the public edition is its own app')
        self.assertTrue(identity.ICLOUD_CONTAINER.startswith('iCloud.'))
        self.assertTrue(identity.ICLOUD_CONTAINER_PUBLIC.startswith('iCloud.'))
        self.assertNotEqual(identity.ICLOUD_CONTAINER, identity.ICLOUD_CONTAINER_PUBLIC,
                            "the public edition never syncs through the owner's container")
        self.assertTrue(identity.APP_GROUP.startswith('group.'))
        self.assertTrue(identity.SLOTS_APP_GROUP.startswith('group.'))
        self.assertNotEqual(identity.APP_GROUP, identity.SLOTS_APP_GROUP)
        self.assertEqual(identity.ICLOUD_DRIVE_FOLDER, identity.ICLOUD_CONTAINER.replace('.', '~'))

    def test_the_reader_refuses_a_line_it_cannot_take_whole(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / 'Identity.xcconfig'
            for bad in ('WOL_A = two words\n', 'WOL_A = $(WOL_LATER)\nWOL_LATER = x\n', 'WOL_A = x\nWOL_A = y\n',
                        'WOL_A = $(PRODUCT_NAME)\n', 'WOL_A =\n'):
                path.write_text(bad)
                with self.assertRaises(ValueError, msg=bad):
                    identity.read(path)
            path.write_text('// a comment\nWOL_A = one // why\nWOL_B = $(WOL_A).two\nOTHER = ignored\n')
            self.assertEqual(identity.read(path), {'WOL_A': 'one', 'WOL_B': 'one.two'})


class TheShellReader(unittest.TestCase):
    def source(self, script=SHELL, environment=None):
        names = ' '.join(identity.VALUES)
        program = f'. "$1" || exit 1; for name in {names}; do printf "%s=%s\\n" "$name" "${{!name}}"; done'
        return subprocess.run(['/bin/bash', '-uc', program, 'bash', str(script)], capture_output=True, text=True,
                              env={'PATH': '/usr/bin:/bin', **(environment or {})})

    def test_it_reads_what_python_reads_in_the_systems_own_bash(self):
        answer = self.source()
        self.assertEqual(answer.returncode, 0, answer.stderr)
        self.assertEqual(answer.stdout.splitlines(), [f'{name}={value}' for name, value in identity.VALUES.items()])

    def test_a_variable_in_the_callers_environment_never_fills_a_reference(self):
        answer = self.source(environment={'WOL_BUNDLE_PREFIX': 'com.elsewhere', 'WOL_BUNDLE_ID': 'com.elsewhere.App'})
        self.assertEqual(answer.returncode, 0, answer.stderr)
        self.assertIn(f'WOL_ICLOUD_CONTAINER={identity.ICLOUD_CONTAINER}', answer.stdout.splitlines())
        self.assertIn(f'WOL_BUNDLE_ID={identity.BUNDLE_ID}', answer.stdout.splitlines())

    def test_it_fails_rather_than_leave_a_name_empty(self):
        whole = identity.FILE.read_text()
        broken = {
            'no file': None,
            'a key missing': whole.replace('WOL_TEAM_ID =', '// WOL_TEAM_ID ='),
            'a reference to nothing above': whole.replace('$(WOL_BUNDLE_PREFIX).WordsOfLife', '$(WOL_NOWHERE).WordsOfLife'),
            'a value with a space': whole.replace('WOL_BUNDLE_PREFIX = ', 'WOL_BUNDLE_PREFIX = my '),
            'another setting': whole.replace('$(WOL_BUNDLE_PREFIX).WordsOfLife', '$(PRODUCT_NAME).WordsOfLife'),
        }
        for what, text in broken.items():
            with tempfile.TemporaryDirectory() as folder:
                tools = Path(folder) / 'native' / 'tools'
                tools.mkdir(parents=True)
                shutil.copy(SHELL, tools / 'identity.sh')
                if text is not None:
                    self.assertNotEqual(text, whole, what)
                    (tools.parent / 'Identity.xcconfig').write_text(text)
                answer = self.source(tools / 'identity.sh', {'WOL_NOWHERE': 'from-the-environment'})
                self.assertEqual(answer.returncode, 1, what)
                self.assertIn('identity.sh:', answer.stderr, what)
                self.assertEqual(answer.stdout, '', what)

    def test_every_shell_tool_that_uses_a_value_sources_it_first(self):
        for path in sorted((NATIVE / 'tools').glob('*.sh')):
            if path == SHELL:
                continue
            lines = path.read_text().splitlines()
            uses = [n for n, line in enumerate(lines) if re.search(r'\$\{?WOL_(TEAM_ID|BUNDLE_|ICLOUD_|APP_GROUP|SLOTS_|DEVICE_)', line)]
            if not uses:
                continue
            sourced = [n for n, line in enumerate(lines) if re.match(r'\s*\. "\$\w+(/native)?(/tools)?/identity\.sh" \|\| exit 1$', line)]
            self.assertTrue(sourced and sourced[0] < uses[0], f'{path.name}: source identity.sh (`|| exit 1`) before line {uses[0] + 1}')


class TheSwiftFile(unittest.TestCase):
    def test_it_says_what_the_build_file_says(self):
        constants = swift_constants()
        same = {
            'bundlePrefix': identity.BUNDLE_PREFIX,
            'bundleID': identity.BUNDLE_ID,
            'publicBundleID': identity.BUNDLE_ID_PUBLIC,
            'iCloudContainer': identity.ICLOUD_CONTAINER,
            'publicICloudContainer': identity.ICLOUD_CONTAINER_PUBLIC,
            'appGroup': identity.APP_GROUP,
            'slotsAppGroup': identity.SLOTS_APP_GROUP,
        }
        for name, value in same.items():
            self.assertEqual(constants.get(name), value, f'AppIdentity.{name} and native/Identity.xcconfig disagree')
        for name, value in constants.items():
            if name not in same:
                self.assertTrue(value.startswith(identity.BUNDLE_PREFIX + '.'), f'AppIdentity.{name} is built from the prefix')

    def test_every_target_that_names_it_compiles_it(self):
        spec = PROJECT.read_text().split('\ntargets:\n', 1)[1]
        targets = dict(re.findall(r'^  (\w+):\n(.*?)(?=^  \w+:\n|\Z)', spec, re.S | re.M))
        whole_model = ('- path: WordsOfLife\n', '- path: WordsOfLife/Model\n')
        for name, body in targets.items():
            sources = re.findall(r'- path: (\S+\.swift|\S+)\n', body)
            uses = False
            for source in sources:
                path = NATIVE / source
                files = [path] if path.suffix == '.swift' else sorted(path.rglob('*.swift')) if path.is_dir() else []
                uses = uses or any('AppIdentity.' in file.read_text() for file in files if file != SWIFT)
            if uses:
                self.assertTrue(any(part in body for part in whole_model) or '- path: WordsOfLife/Model/AppIdentity.swift\n' in body,
                                f'{name} uses AppIdentity and must list Model/AppIdentity.swift in its sources')


class TheProject(unittest.TestCase):
    def test_every_configuration_reads_the_identity_file(self):
        spec = PROJECT.read_text()
        self.assertIn('\nconfigFiles:\n  Debug: Identity.xcconfig\n  Release: Identity.xcconfig\n', spec)
        self.assertNotRegex(spec.split('\ntargets:\n', 1)[1], r'\bconfigFiles:',
                            "a target's own config file would hide the project's identity settings")
        self.assertIn('    DEVELOPMENT_TEAM: $(WOL_TEAM_ID)\n', spec)
        self.assertEqual(spec.count('DEVELOPMENT_TEAM:'), 1, 'one team, set once for every target')
        ids = re.findall(r'^\s+PRODUCT_BUNDLE_IDENTIFIER: (.*)$', spec, re.M)
        self.assertGreaterEqual(len(ids), 10)
        for value in ids:
            self.assertRegex(value, r'^\$\((WOL_BUNDLE_ID|WOL_BUNDLE_ID_PUBLIC|WOL_BUNDLE_PREFIX)\)(\.[A-Za-z]+)?$')

    def test_every_name_the_project_and_the_entitlements_use_is_a_line_of_the_file(self):
        files = [PROJECT] + sorted(NATIVE.glob('**/*.entitlements'))
        files = [path for path in files if 'build' not in path.relative_to(NATIVE).parts]
        self.assertGreaterEqual(len(files), 9)
        for path in files:
            for name in re.findall(r'\$\((WOL_\w+)\)', path.read_text()):
                self.assertIn(name, identity.VALUES, f'{path.relative_to(ROOT)} names $({name}), which Identity.xcconfig never sets')

    def test_no_entitlement_writes_a_container_or_a_group_out(self):
        for path in sorted(NATIVE.glob('**/*.entitlements')):
            if 'build' in path.relative_to(NATIVE).parts:
                continue
            for key, value in plistlib.loads(path.read_bytes()).items():
                for item in value if isinstance(value, list) else [value]:
                    if isinstance(item, str) and item.startswith(('iCloud.', 'group.')):
                        self.fail(f'{path.relative_to(ROOT)}: {key} writes {item.split(".")[0]}.… out; use $(WOL_…) from Identity.xcconfig')


class NowhereElse(unittest.TestCase):
    def test_the_owners_identifiers_are_written_only_in_the_identity_files(self):
        if placeholders_only():
            self.skipTest('the identity file holds placeholders: no owner yet whose strings could be written elsewhere')
        allowed = {path.format(prefix=identity.BUNDLE_PREFIX): reasons for path, reasons in ALLOWED.items()}
        self.assertLessEqual(sum(len(reasons) for reasons in allowed.values()), ALLOWED_AT_MOST,
                             'the allow-list is frozen: it may only shrink')
        counted = {}
        elsewhere = []
        for path, number, what in findings():
            if path in allowed:
                counted.setdefault(path, set()).add(number)
            else:
                elsewhere.append(f'{path}:{number or "(its name)"}: {what}')
        self.assertEqual(elsewhere, [], 'written outside native/Identity.xcconfig and Model/AppIdentity.swift '
                         '(docs/identity.md): read it through $(WOL_…), tools/identity.sh, server/identity.py or AppIdentity')
        for path, lines in counted.items():
            self.assertLessEqual(len(lines), len(allowed[path]), f'{path}: more of them than its allowance')

    def test_the_guard_sees_one_when_it_is_there(self):
        # The allow-listed file is the proof the search works: it must be found, by name and by line.
        path = next(iter(ALLOWED)).format(prefix=identity.BUNDLE_PREFIX)
        if not (ROOT / path).is_file():
            self.skipTest('the allow-listed file is gone: take it off ALLOWED')
        found = [number for where, number, _ in findings() if where == path]
        self.assertIn(0, found)
        self.assertTrue(any(number > 0 for number in found))


if __name__ == '__main__':
    unittest.main()
