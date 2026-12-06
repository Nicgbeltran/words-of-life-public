"""The public tree's rules, as checks (lane public-tree, docs/open-source.md).

- On made-up repositories: what is left out, what is rewritten (and what a word boundary spares),
  what the scan refuses and that it never prints what it found, and that publishing adds one
  commit a run and nothing of the private history.
- On this repository (only with WOL_PUBLIC_TREE=1, about 30 seconds): the tree built from HEAD
  scans clean. `publish` always runs the same scan and refuses on any finding; until the public
  repository is the trunk, the whole-tree scan runs there and on demand, not at every landing:
  `WOL_PUBLIC_TREE=1 python3 -m unittest tests.test_public_tree`.

Every private string below is made up.
"""
from __future__ import annotations

import contextlib
import io
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))

import public_tree as pt  # noqa: E402

BIBLE = {  # a made-up "restricted Bible"
    'Zed 1:1': 'The quick amber fox carried nine lanterns over the frozen river',
    'Zed 1:2': 'before dawn, and the keepers of the orchard counted them twice.',
    'Zed 2:1': 'Blessed are the gentle walkers of the long northern road today.',
}
OPEN_VERSE = 'Blessed are the gentle walkers of the long northern road today.'   # a free Bible says it too
WORK = ('We gathered walnuts and juniper while the winter wind went wandering westward over '
        'the hills, and nobody in the village asked where the baskets had gone.')

PUBLIC = {
    'private_rules': 'tools/private.json',
    'leave_out': [{'rule': 'plans', 'why': 'private plans', 'paths': ['secret/', 'notes-*.md']}],
    'rewrite': [{'rule': 'generic', 'pattern': r'\bTODO-PRIVATE\b', 'replace': 'TODO'}],
    'commit': {'name': 'Public Bot', 'email': 'bot@example.invalid'},
    'licence': {'copyright': 'Copyright (c) 2026 the made-up authors'},
    'check_tests': [],
}
PRIVATE = {
    'leave_out': [{'rule': 'own-script', 'why': 'named for a private place', 'paths': ['tools/quuxville.py']}],
    'rewrite': [
        {'rule': 'bundle', 'pattern': r'com\.zedq', 'replace': 'com.example'},
        {'rule': 'name', 'pattern': r"\bZed(['’])s\b", 'replace': r'the author\1s', 'sentence_case': True},
        {'rule': 'name', 'pattern': r'\bZed\b', 'replace': 'the author', 'sentence_case': True},
    ],
    'forbidden': [
        {'rule': 'owner-username', 'pattern': 'zedq', 'flags': 'i'},
        {'rule': 'owner-name', 'pattern': r'\bZed\b'},
        {'rule': 'home-town', 'pattern': 'quuxville', 'flags': 'i'},
        {'rule': 'device-id', 'pattern': r'\bZD-[0-9]{6}\b'},
    ],
}
SECRETS = ('zedq', 'Zed ', "Zed's", 'Quuxville', 'quuxville', 'ZD-481516')


def git(repo: Path, *args: str) -> str:
    done = subprocess.run(['git', '-C', str(repo), '-c', 'user.name=Zed Quux', '-c', 'user.email=zedq@example.invalid',
                           '-c', 'commit.gpgsign=false', *args], capture_output=True, text=True, check=True)
    return done.stdout.strip()


class Made(unittest.TestCase):
    """A made-up private repository, its data, and an empty public one."""

    def setUp(self):
        holder = tempfile.TemporaryDirectory(prefix='wol-public-tree-test-')
        self.addCleanup(holder.cleanup)
        self.tmp = Path(holder.name).resolve()
        self.repo = self.tmp / 'private'
        self.data = self.tmp / 'data'
        self.data.mkdir()
        previous = os.environ.get('WOL_PUBLIC_TREE_CACHE')
        os.environ['WOL_PUBLIC_TREE_CACHE'] = str(self.tmp / 'cache')
        self.addCleanup(lambda: os.environ.pop('WOL_PUBLIC_TREE_CACHE', None) if previous is None
                        else os.environ.__setitem__('WOL_PUBLIC_TREE_CACHE', previous))
        (self.data / 'verses.json').write_text(json.dumps(BIBLE))
        with contextlib.closing(sqlite3.connect(self.data / 'library.sqlite3')) as db, db:
            db.execute('CREATE TABLE sources(id TEXT, licence TEXT)')
            db.execute('CREATE TABLE bible(source TEXT, book TEXT, chapter INT, verse INT, text TEXT)')
            db.execute('CREATE TABLE comments(source TEXT, text TEXT)')
            db.executemany('INSERT INTO sources VALUES(?,?)', [('FREE', 'Public domain'), ('held', 'All rights reserved')])
            db.execute("INSERT INTO bible VALUES('FREE','Zed',2,1,?)", (OPEN_VERSE,))
            db.execute("INSERT INTO comments VALUES('held',?)", (WORK,))
            db.execute("INSERT INTO comments VALUES('FREE','A free note that says little of its own.')")
        self.public = dict(PUBLIC, restricted_text=[
            {'name': 'ZedBible', 'kind': 'verses-json', 'path': str(self.data / 'verses.json')},
            {'name': 'held works', 'kind': 'library-restricted', 'path': str(self.data / 'library.sqlite3')},
        ], open_bibles={'path': str(self.data / 'library.sqlite3'), 'sources': ['FREE']})
        self.repo.mkdir()
        git(self.repo, 'init', '-q', '-b', 'main')
        self.write('scripts/public_tree_rules.json', json.dumps(self.public))
        self.write('tools/private.json', json.dumps(PRIVATE))
        self.write('README.md', '# Demo\n\nZed made this.\n')
        self.write('src/app.txt', "Zed wrote this, and Zedekiah seized it. It was Zed's idea,\nsaid a friend of Zed.\n"
                                  'bundle com.zedq.App\nTODO-PRIVATE\n')
        self.write('src/tool.sh', '#!/bin/sh\necho hello\n', executable=True)
        self.write('secret/plan.md', "Zed's plan for Quuxville\n")
        self.write('notes-zedq.md', 'a private note\n')
        self.write('tools/quuxville.py', 'print("hi")\n')
        self.commit('First landing by Zed')

    def write(self, path: str, text: str, executable: bool = False, at: Path | None = None) -> Path:
        file = (at or self.repo) / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding='utf-8')
        if executable:
            file.chmod(0o755)
        return file

    def commit(self, subject: str) -> str:
        git(self.repo, 'add', '-A')
        git(self.repo, 'commit', '-q', '-m', subject)
        return git(self.repo, 'rev-parse', 'HEAD')

    def rules(self) -> pt.Rules:
        return pt.load_rules(self.repo)

    def build(self, name: str = 'tree', ref: str = 'HEAD') -> tuple[Path, pt.Report]:
        out = self.tmp / name
        return out, pt.build(self.repo, out, ref, self.rules())

    def scan(self, tree: Path, library: str = 'yes') -> pt.Scan:
        return pt.scan(tree, self.rules(), self.repo, library)

    def printed(self, result: pt.Scan, allow_unchecked: bool = False) -> tuple[int, str]:
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = pt.print_scan(result, allow_unchecked)
        return code, out.getvalue()


class BuildTests(Made):
    def test_only_tracked_files_at_the_ref_go_in(self):
        first = git(self.repo, 'rev-parse', 'HEAD')
        self.write('src/later.txt', 'landed later\n')
        self.commit('Second landing')
        self.write('src/untracked.txt', 'never committed\n')
        self.write('.local/scratch.txt', 'scratch\n')
        tree, _ = self.build(ref=first)
        self.assertTrue((tree / 'src/app.txt').is_file())
        for absent in ('src/later.txt', 'src/untracked.txt', '.local/scratch.txt'):
            self.assertFalse((tree / absent).exists(), absent)
        tree, _ = self.build('tree2')
        self.assertTrue((tree / 'src/later.txt').is_file())
        self.assertFalse((tree / 'src/untracked.txt').exists())

    def test_leave_out_drops_files_and_the_report_says_by_which_rule(self):
        tree, report = self.build()
        for absent in ('secret/plan.md', 'notes-zedq.md', 'tools/quuxville.py', 'tools/private.json'):
            self.assertFalse((tree / absent).exists(), absent)
        self.assertEqual(report['left_out']['plans']['files'], 2)
        self.assertEqual(report['left_out']['own-script']['files'], 1)
        self.assertEqual(report['left_out']['private-rules']['files'], 1)
        self.assertEqual(report['files_in'], report['files_kept'] + report['files_left_out'])
        self.assertEqual(report['files_left_out'], 4)

    def test_the_report_holds_no_private_text(self):
        _, report = self.build()
        text = json.dumps(report)
        for secret in SECRETS:
            self.assertNotIn(secret, text)
        self.assertIn('<name withheld>', text, 'a left-out file whose name is private is counted, not named')
        self.assertEqual(report['subject'], 'First landing by the author')

    def test_rewrite_keeps_to_word_boundaries_and_sentence_case(self):
        tree, report = self.build()
        text = (tree / 'src/app.txt').read_text()
        self.assertIn('Zedekiah seized it', text, 'a word that only holds the name is left alone')
        self.assertTrue(text.startswith('The author wrote this'), text)
        self.assertIn("It was the author's idea", text)
        self.assertIn('said a friend of the author.', text)
        self.assertIn('bundle com.example.App', text)
        self.assertIn('\nTODO\n', text, "the public file's own rewrites apply too")
        self.assertEqual(report['rewritten']['name']['files'], 2)
        self.assertEqual(report['rewritten']['bundle'], {'files': 1, 'changes': 1})

    def test_it_adds_the_licence_and_a_public_readme_and_keeps_modes(self):
        tree, _ = self.build()
        self.assertIn('Copyright (c) 2026 the made-up authors', (tree / 'LICENSE').read_text())
        self.assertIn('MIT License', (tree / 'LICENSE').read_text())
        readme = (tree / 'README.md').read_text()
        self.assertTrue(readme.startswith('# Words of Life'))
        self.assertIn('The author made this.', readme, 'the old README follows the public head, rewritten')
        self.assertTrue((tree / 'CONTRIBUTING.md').is_file())
        self.assertEqual(json.loads((tree / pt.MARKER).read_text())['source_commit'], git(self.repo, 'rev-parse', 'HEAD'))
        self.assertTrue(os.access(tree / 'src/tool.sh', os.X_OK))

    def test_it_adds_the_notice(self):
        tree, report = self.build()
        notice = (tree / 'NOTICE').read_text()
        for piece in ('llama.cpp', 'Phonon', 'Berean Standard Bible', 'Treasury of Scripture Knowledge, Enhanced'):
            self.assertIn(piece, notice)
        self.assertIn('NOTICE', report['files_added'])

    def test_a_binary_not_on_the_list_is_refused_until_it_is_named(self):
        (self.repo / 'art').mkdir()
        (self.repo / 'art/new.png').write_bytes(b'\x89PNG\r\n\x1a\n\x00\xff\xfe')
        self.commit('A new picture')
        with self.assertRaises(SystemExit) as refused:
            self.build()
        self.assertIn('art/new.png', str(refused.exception))
        self.assertIn('binary_allow', str(refused.exception))
        self.assertFalse((self.tmp / 'tree').exists(), 'no half-made tree is left behind')
        self.write('scripts/public_tree_rules.json', json.dumps(dict(self.public, binary_allow={'paths': ['art/new.png']})))
        self.commit('Looked at it')
        tree, _ = self.build()
        self.assertTrue((tree / 'art/new.png').is_file())

    def test_the_identity_file_keeps_placeholders_not_empty_values(self):
        private = dict(PRIVATE, rewrite=[
            {'rule': 'identity-placeholders', 'pattern': 'ZQ12345678', 'replace': 'XXXXXXXXXX', 'only': ['native/Identity.xcconfig']},
            {'rule': 'identity-placeholders', 'pattern': r'ZD-[0-9]{6}', 'replace': '00000000-0000-0000-0000-000000000000',
             'only': ['native/Identity.xcconfig']},
            {'rule': 'team-id', 'pattern': 'ZQ12345678', 'replace': ''},
            {'rule': 'device-id', 'pattern': r'ZD-[0-9]{6}', 'replace': ''},
        ] + PRIVATE['rewrite'])
        self.write('tools/private.json', json.dumps(private))
        self.write('native/Identity.xcconfig', 'WOL_TEAM_ID = ZQ12345678\nWOL_BUNDLE_PREFIX = com.zedq\n'
                                               'WOL_DEVICE_IPAD = ZD-481516\nWOL_DEVICE_IPHONE = ZD-234200\n')
        self.write('native/Other.swift', 'let team = "ZQ12345678"; let device = "ZD-481516"\n')
        self.commit('Identity in one file')
        tree, _ = self.build()
        values = dict(line.split(' = ') for line in (tree / 'native/Identity.xcconfig').read_text().splitlines())
        self.assertEqual(values, {'WOL_TEAM_ID': 'XXXXXXXXXX', 'WOL_BUNDLE_PREFIX': 'com.example',
                                  'WOL_DEVICE_IPAD': '00000000-0000-0000-0000-000000000000',
                                  'WOL_DEVICE_IPHONE': '00000000-0000-0000-0000-000000000000'})
        self.assertTrue(all(values.values()), 'every key keeps a value, so the tools that read it run')
        self.assertEqual((tree / 'native/Other.swift').read_text(), 'let team = ""; let device = ""\n',
                         'elsewhere the catch-all rules still empty them')
        self.assertEqual(self.scan(tree).findings, [])

    def test_it_refuses_to_write_over_a_folder_it_did_not_make(self):
        other = self.tmp / 'other'
        other.mkdir()
        (other / 'mine.txt').write_text('keep me')
        with self.assertRaises(SystemExit):
            pt.build(self.repo, other, 'HEAD', self.rules())
        self.assertEqual((other / 'mine.txt').read_text(), 'keep me')
        with self.assertRaises(SystemExit):
            pt.build(self.repo, self.repo / 'out', 'HEAD', self.rules())


class ScanTests(Made):
    def test_a_built_tree_is_clean(self):
        tree, _ = self.build()
        result = self.scan(tree)
        self.assertEqual(result.findings, [])
        self.assertEqual(result.unchecked, [])
        self.assertEqual(self.printed(result)[0], 0)

    def test_it_catches_each_rule_and_never_prints_what_it_found(self):
        tree, _ = self.build()
        self.write('a/user.txt', 'fine\nhome of ZEDQ here\n', at=tree)
        self.write('a/name.txt', 'one\ntwo\nthanks, Zed\n', at=tree)
        self.write('a/town.txt', 'born in Quuxville\n', at=tree)
        self.write('a/phone.txt', 'PHONE=ZD-481516\n', at=tree)
        self.write('a/zedq-notes.txt', 'nothing inside\n', at=tree)
        (tree / 'a/blob.bin').write_bytes(b'\xff\xfe\x00 quuxville \x00\xff')
        result = self.scan(tree)
        self.assertIn(('a/blob.bin', 0, f'a binary file not on the binary_allow list ({pt.RULES_PATH})'),
                      {(f.path, f.line, f.rule) for f in result.findings})
        found = {(f.path, f.line, f.rule) for f in result.findings}
        self.assertIn(('a/user.txt', 2, 'owner-username'), found)
        self.assertIn(('a/name.txt', 3, 'owner-name'), found)
        self.assertIn(('a/town.txt', 1, 'home-town'), found)
        self.assertIn(('a/phone.txt', 1, 'device-id'), found)
        self.assertIn(('a/<name withheld>', 0, 'owner-username (in the file name)'), found)
        self.assertIn(('a/blob.bin', 0, 'home-town'), found)
        code, text = self.printed(result)
        self.assertEqual(code, 1)
        for secret in SECRETS:
            self.assertNotIn(secret.lower(), text.lower())
        self.assertIn('a/name.txt:3: owner-name', text)

    def test_it_reads_a_binary_as_utf16_both_ways(self):
        tree, _ = self.build()
        (tree / 'a').mkdir()
        (tree / 'a/le.bin').write_bytes(b'\x00\xff' + 'home: Quuxville'.encode('utf-16-le'))
        (tree / 'a/be.bin').write_bytes(b'\xff' + 'home: Quuxville'.encode('utf-16-be'))
        rules = pt.read_rules(dict(self.public, binary_allow={'paths': ['a/le.bin', 'a/be.bin', 'a/new.bin']}), PRIVATE)
        found = {(f.path, f.rule) for f in pt.scan(tree, rules, self.repo).findings}
        self.assertEqual(found, {('a/le.bin', 'home-town'), ('a/be.bin', 'home-town')})
        (tree / 'a/new.bin').write_bytes(b'\x00\xff harmless')
        (tree / 'a/odd.bin').write_bytes(b'\x00\xff harmless')
        found = {(f.path, f.rule) for f in pt.scan(tree, rules, self.repo).findings}
        self.assertIn(('a/odd.bin', f'a binary file not on the binary_allow list ({pt.RULES_PATH})'), found)
        self.assertNotIn('a/new.bin', {path for path, _ in found})

    def test_it_catches_a_run_of_a_restricted_bible_and_spares_shorter_and_shared_ones(self):
        tree, _ = self.build()
        self.write('t/quote.swift', 'let a = 1\nlet verse = "amber fox carried nine lanterns over the frozen river\\nbefore dawn"\n', at=tree)
        self.write('t/short.swift', 'let verse = "fox carried nine lanterns over the frozen"\n', at=tree)   # seven words
        self.write('t/shared.swift', f'let verse = "{OPEN_VERSE}"\n', at=tree)
        result = self.scan(tree)
        self.assertEqual([(f.path, f.line, f.rule) for f in result.findings],
                         [('t/quote.swift', 2, f'a run of {pt.RUN} words from ZedBible')])
        code, text = self.printed(result)
        self.assertEqual(code, 1)
        self.assertNotIn('lanterns', text)

    def test_it_catches_a_sampled_run_of_a_restricted_work(self):
        tree, _ = self.build()
        self.write('t/copied.md', 'Our own words first.\n\n' + WORK + '\n', at=tree)
        self.write('t/free.md', 'A free note that says little of its own.\n', at=tree)
        result = self.scan(tree)
        self.assertEqual({(f.path, f.rule) for f in result.findings},
                         {('t/copied.md', f'a sampled run of {pt.LONG_RUN} words from held works')})
        without = self.scan(tree, library='no')
        self.assertEqual(without.findings, [])
        self.assertEqual(len(without.unchecked), 1)

    def test_an_allowed_run_is_shown_and_counted(self):
        tree, _ = self.build()
        self.write('t/old.py', '# "amber fox carried nine lanterns over the frozen river" is an older title\n', at=tree)
        rules = pt.read_rules(dict(self.public, allow=[{'path': 't/old.py', 'source': 'ZedBible', 'places': 1, 'why': 'an older title'}]), PRIVATE)
        result = pt.scan(tree, rules, self.repo)
        self.assertEqual(result.findings, [])
        self.assertEqual(len(result.allowed), 1)
        self.write('t/old.py', '# "amber fox carried nine lanterns over the frozen river" is an older title\n\n'
                               '# and here again: "the keepers of the orchard counted them twice"\n', at=tree)
        self.assertEqual(len(pt.scan(tree, rules, self.repo).findings), 1, 'only as many places as the rule allows')

    def test_a_source_that_is_not_here_is_said_and_fails_unless_accepted(self):
        (self.data / 'verses.json').unlink()
        tree, _ = self.build()
        result = self.scan(tree)
        self.assertEqual(result.findings, [])
        self.assertEqual(len(result.unchecked), 1)
        self.assertTrue(result.unchecked[0].startswith('ZedBible'))
        code, text = self.printed(result)
        self.assertEqual(code, 2)
        self.assertIn('not checked: ZedBible', text)
        self.assertEqual(self.printed(result, allow_unchecked=True)[0], 0)

    def test_it_refuses_to_call_anything_clean_without_the_private_list(self):
        tree, _ = self.build()
        (self.repo / 'tools/private.json').unlink()
        with self.assertRaises(SystemExit) as refused:
            pt.scan(tree, pt.load_rules(self.repo), self.repo)
        self.assertIn('private list', str(refused.exception))

    def test_the_private_list_and_every_left_out_path_must_be_absent(self):
        tree, _ = self.build()
        self.write('tools/private.json', '{}', at=tree)
        self.write('secret/again.md', 'harmless words\n', at=tree)
        rules = {f.rule for f in self.scan(tree).findings}
        self.assertIn('left out by rule private-rules, yet present', rules)
        self.assertIn('left out by rule plans, yet present', rules)


class PublishTests(Made):
    def setUp(self):
        super().setUp()
        self.remote = self.tmp / 'public.git'
        subprocess.run(['git', 'init', '-q', '--bare', '-b', 'main', str(self.remote)], check=True)
        # Run as a hardened shell does (the desktop app's Terminal panel sets safe.bareRepository=explicit), where
        # `git -C <bare repository>` reads nothing: on 2026-12-06 that emptied self.log() and failed three tests in a
        # landing started there, and left the checks that nothing private reached the public copy reading nothing.
        previous = os.environ.get('GIT_CONFIG_PARAMETERS')
        os.environ['GIT_CONFIG_PARAMETERS'] = ' '.join(x for x in (previous, "'safe.bareRepository=explicit'") if x)
        self.addCleanup(lambda: os.environ.pop('GIT_CONFIG_PARAMETERS', None) if previous is None
                        else os.environ.__setitem__('GIT_CONFIG_PARAMETERS', previous))

    def publish(self, **options) -> tuple[int, str]:
        options.setdefault('push', True)       # most tests here are about what a pushed publish holds
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = pt.publish(self.repo, str(self.remote), 'HEAD', rules=self.rules(), **options)
        return code, out.getvalue()

    def log(self) -> list[str]:
        done = subprocess.run(['git', f'--git-dir={self.remote}', 'log', '--format=%an <%ae>|%cn|%s', 'main'], capture_output=True, text=True)
        return done.stdout.strip().splitlines() if done.returncode == 0 else []

    def test_one_commit_a_run_and_nothing_of_the_private_history(self):
        first = git(self.repo, 'rev-parse', 'HEAD')
        code, text = self.publish()
        self.assertEqual(code, 0, text)
        self.assertEqual(self.log(), [f'Public Bot <bot@example.invalid>|Public Bot|Sync from main {first[:9]}: First landing by the author'])
        self.write('src/more.txt', 'more\n')
        self.commit('Work in progress')
        second = self.commit_more('Second landing, for Zed')
        code, text = self.publish()
        self.assertEqual(code, 0, text)
        log = self.log()
        self.assertEqual(len(log), 2, 'two private commits since the last sync still make one public commit')
        self.assertTrue(log[0].endswith(f'Sync from main {second[:9]}: Second landing, for the author'), log[0])
        code, text = self.publish()
        self.assertEqual(code, 0)
        self.assertIn('nothing changed', text)
        self.assertEqual(len(self.log()), 2)
        everything = subprocess.run(['git', f'--git-dir={self.remote}', 'log', '-p', '--all', '--format=%an %ae %cn %ce %s %b'],
                                    capture_output=True, text=True).stdout
        for secret in SECRETS + ('Work in progress', 'Zed Quux'):
            self.assertNotIn(secret, everything)
        files = subprocess.run(['git', f'--git-dir={self.remote}', 'ls-tree', '-r', '--name-only', 'main'], capture_output=True, text=True).stdout.split('\n')
        self.assertIn('src/more.txt', files)
        self.assertIn('LICENSE', files)
        self.assertNotIn('tools/private.json', files)
        self.assertNotIn('secret/plan.md', files)

    def commit_more(self, subject: str) -> str:
        self.write('src/more.txt', 'more still\n')
        return self.commit(subject)

    def test_a_file_that_leaves_main_leaves_the_public_tree(self):
        self.publish()
        git(self.repo, 'rm', '-q', 'src/tool.sh')
        self.commit('Drop the tool')
        self.assertEqual(self.publish()[0], 0)
        files = subprocess.run(['git', f'--git-dir={self.remote}', 'ls-tree', '-r', '--name-only', 'main'], capture_output=True, text=True).stdout.split('\n')
        self.assertNotIn('src/tool.sh', files)

    def test_it_refuses_when_the_scan_fails(self):
        self.publish()
        self.write('src/leak.txt', 'the house in Quuxville\n')
        self.commit('A leak')
        code, text = self.publish()
        self.assertEqual(code, 1)
        self.assertIn('src/leak.txt:1: home-town', text)
        self.assertIn('refused', text)
        self.assertNotIn('Quuxville', text)
        self.assertEqual(len(self.log()), 1, 'nothing was committed or pushed')

    def test_no_push_leaves_the_public_repository_alone(self):
        work = self.tmp / 'work'
        code, text = self.publish(push=False, keep=work)
        self.assertEqual(code, 0, text)
        self.assertEqual(self.log(), [])
        made = subprocess.run(['git', '-C', str(work / 'clone'), 'log', '--format=%s'], capture_output=True, text=True).stdout.strip().splitlines()
        self.assertEqual(len(made), 1)

    def test_it_pushes_only_when_asked(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = pt.publish(self.repo, str(self.remote), 'HEAD', rules=self.rules(), keep=self.tmp / 'work')
        self.assertEqual(code, 0, out.getvalue())
        self.assertEqual(self.log(), [], 'publish without push leaves the public repository as it was')
        self.assertIn('not pushed', out.getvalue())
        code, text = self.publish(push=True)
        self.assertEqual(code, 0, text)
        self.assertEqual(len(self.log()), 1, 'with push the commit reaches the public repository')

    def test_the_command_line_pushes_only_with_push(self):
        parsed = []
        real = pt.publish
        try:
            pt.publish = lambda root, remote, ref, push, *rest: parsed.append(push) or 0
            pt.main(['publish', '--remote', str(self.remote)])
            pt.main(['publish', '--remote', str(self.remote), '--push'])
        finally:
            pt.publish = real
        self.assertEqual(parsed, [False, True])

    def test_a_scan_failure_in_a_binary_refuses_too(self):
        public = dict(self.public, binary_allow={'paths': ['art/blob.bin']})
        self.write('scripts/public_tree_rules.json', json.dumps(public))
        (self.repo / 'art').mkdir()
        (self.repo / 'art/blob.bin').write_bytes(b'\xff\xfe' + 'from Quuxville'.encode('utf-16-le'))
        self.commit('A picture')
        code, text = self.publish(push=True)
        self.assertEqual(code, 1, text)
        self.assertIn('art/blob.bin: home-town', text)
        self.assertNotIn('Quuxville', text)
        self.assertEqual(self.log(), [], 'nothing was committed or pushed')

    def test_it_never_publishes_into_the_private_repository(self):
        with self.assertRaises(SystemExit):
            pt.publish(self.repo, str(self.repo), 'HEAD', rules=self.rules())


class SentenceCase(unittest.TestCase):
    def rewritten(self, text: str) -> str:
        return pt.apply_rewrites(pt.read_rules({}, {'rewrite': PRIVATE['rewrite']}), 'x.md', text)

    def test_where_a_sentence_starts(self):
        self.assertEqual(self.rewritten('Zed chose it. Zed said so (Zed, 2026).'), 'The author chose it. The author said so (the author, 2026).')
        self.assertEqual(self.rewritten('- Zed owns the app\n- as Zed asked'), '- The author owns the app\n- as the author asked')
        self.assertEqual(self.rewritten('It was decided by\nZed on a Monday.'), 'It was decided by\nthe author on a Monday.')
        self.assertEqual(self.rewritten('| Owner | Zed |'), '| Owner | The author |')
        self.assertEqual(self.rewritten('// decided by\n// Zed, who asked'), '// decided by\n// the author, who asked')
        self.assertEqual(self.rewritten('return "Zed’s Mac"'), 'return "The author’s Mac"')


@unittest.skipIf((ROOT / pt.MARKER).exists(), 'this is a public tree: the private list it is checked against is not part of it')
class IdentityInTheRules(unittest.TestCase):
    """The private rules name the owner's team and devices (%WOL_TEAM_ID%); the identity file holds them."""

    def root(self, text: str | None) -> Path:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        if text is not None:
            (root / 'native').mkdir()
            (root / pt.IDENTITY_PATH).write_text(text)
        return root

    def test_a_named_identifier_is_filled_from_the_identity_file_as_plain_text(self):
        root = self.root('WOL_TEAM_ID = AB.DE12345\nWOL_DEVICE_IPAD = 0000-AAAA\n')
        private = pt.with_identity({'about': 'x', 'rewrite': [{'rule': 'team-id', 'pattern': 'TEAM: %WOL_TEAM_ID%', 'replace': ''}],
                                    'forbidden': [{'rule': 'device-id', 'pattern': '%WOL_DEVICE_IPAD%|%WOL_TEAM_ID%', 'flags': 'i'}]}, root)
        self.assertEqual(private['rewrite'][0]['pattern'], 'TEAM: AB\\.DE12345')  # the dot is a dot, not "any character"
        rules = pt.read_rules({}, private)
        self.assertEqual(pt.apply_rewrites(rules, 'x.yml', 'TEAM: AB.DE12345\nTEAM: ABxDE12345'), '\nTEAM: ABxDE12345')
        self.assertEqual(private['forbidden'][0]['pattern'].count('|'), 1)
        self.assertEqual(private['about'], 'x')

    def test_rules_that_name_none_need_no_identity_file(self):
        private = {'rewrite': [{'rule': 'a', 'pattern': 'Zed{2}', 'replace': ''}], 'leave_out': [{'rule': 'b', 'paths': ['x/']}]}
        self.assertEqual(pt.with_identity(private, self.root(None)), private)

    def test_a_name_the_file_does_not_set_or_a_missing_file_stops_it(self):
        named = {'forbidden': [{'rule': 'team-id', 'pattern': '%WOL_TEAM_ID%'}]}
        for root in (self.root(None), self.root('WOL_BUNDLE_PREFIX = com.example\n')):
            with self.assertRaises(SystemExit):
                pt.with_identity(named, root)

    def test_the_real_private_rules_write_none_of_them(self):
        public = json.loads((ROOT / pt.RULES_PATH).read_text())
        private_file = ROOT / public['private_rules']
        if not private_file.is_file() or not (ROOT / pt.IDENTITY_PATH).is_file():
            self.skipTest('no private rules or no identity file here (the public tree has neither of the owner)')
        text = private_file.read_text().lower()
        values = pt.identity_values(ROOT)
        for name in ('WOL_TEAM_ID', 'WOL_DEVICE_IPAD', 'WOL_DEVICE_IPHONE'):
            self.assertNotIn(values[name].lower(), text, f'{name} is written in the private rules: name it as %{name}%')
            self.assertIn(f'%{name}%', private_file.read_text())


@unittest.skipUnless(os.environ.get('WOL_PUBLIC_TREE') == '1',
                     'the whole public tree from HEAD (about 30 s) runs at publish and on demand: '
                     'WOL_PUBLIC_TREE=1 python3 -m unittest tests.test_public_tree')
class RealTree(unittest.TestCase):
    """This repository's own public tree, built from HEAD and scanned: what `publish` runs first."""

    @classmethod
    def setUpClass(cls):
        cls.rules = pt.load_rules(ROOT)
        if not cls.rules.has_private or not cls.rules.forbidden:
            raise AssertionError(f'{cls.rules.private_path} is missing or empty: without the private list nothing '
                                 'can be called safe to publish. Restore it; never delete it to get past this test.')
        cls.holder = tempfile.TemporaryDirectory(prefix='wol-public-tree-real-')
        cls.tree = Path(cls.holder.name).resolve() / 'tree'
        cls.report = pt.build(ROOT, cls.tree, 'HEAD', cls.rules)
        cls.result = pt.scan(cls.tree, cls.rules, ROOT, library='cached')

    @classmethod
    def tearDownClass(cls):
        cls.holder.cleanup()

    def test_the_tree_built_from_head_scans_clean(self):
        findings = [str(f) for f in self.result.findings]
        self.assertEqual(findings, [], 'the public tree would hold something private or restricted. Add the file to a '
                         'leave_out rule or add a rewrite rule (scripts/public_tree_rules.json; the private list when the rule '
                         'itself would name something private). A test that quotes NASB95 goes under quotes-nasb95. '
                         'Never a weaker scan.')
        bibles = [name for name in self.result.unchecked if 'hashes are not made yet' not in name]
        if bibles:
            self.skipTest('clean against the private list; not checked on this machine: ' + '; '.join(bibles))

    def test_the_private_list_and_what_is_left_out_are_not_in_the_tree(self):
        self.assertFalse((self.tree / self.rules.private_path).exists())
        for folder in ('.claude', '.agents', 'docs/lanes', 'docs/verification', 'src'):
            self.assertFalse((self.tree / folder).exists(), folder)
        for file in ('LICENSE', 'CONTRIBUTING.md', 'README.md', 'AGENTS.md', 'docs/open-source.md', 'native/project.yml',
                     'scripts/public_tree.py', 'scripts/public_tree_rules.json', 'NOTICE'):
            self.assertTrue((self.tree / file).is_file(), file)

    def test_identity_is_a_placeholder_in_the_project(self):
        # The project only names the identity file's lines; the tree's identity file holds the example's
        # placeholders, so its readers still find a value for every name (docs/identity.md).
        spec = (self.tree / 'native/project.yml').read_text()
        self.assertIn('bundleIdPrefix: $(WOL_BUNDLE_PREFIX)', spec)
        self.assertIn('DEVELOPMENT_TEAM: $(WOL_TEAM_ID)', spec)
        values = pt.identity_values(self.tree)
        self.assertEqual(values['WOL_TEAM_ID'], 'XXXXXXXXXX')
        self.assertEqual(values['WOL_BUNDLE_PREFIX'], 'com.example')
        self.assertEqual(values['WOL_ICLOUD_CONTAINER_PUBLIC'], 'iCloud.com.example.WordsOfLife.Public')
        self.assertEqual(values['WOL_DEVICE_IPAD'], '00000000-0000-0000-0000-000000000000')
        self.assertEqual((self.tree / 'native/Identity.xcconfig').read_text().count('XXXXXXXXXX'), 1)
        self.assertIn('CFBundleURLSchemes: [wordsoflife-public]', spec, 'the link schemes hold nothing private and stay')

    def test_people_from_the_real_prayer_notes_become_made_up_ones(self):
        # A first name from the real vault's prayer import was used in a prayer test and its decision
        # (found reading the copy by hand, 2026-12-05). The private list rewrites it to a made-up name.
        for file in ('native/Tests/PrayerDealerTests.swift',
                     'docs/decisions/0187-pray-for-ten-for-others-four-for-you-and-show-all-requests.md'):
            text = (self.tree / file).read_text()
            self.assertEqual([rule.rule for rule in self.rules.forbidden if rule.regex.search(text)], [], file)
            self.assertIn('Corin', text, file)
        self.assertIn('person/corin', (self.tree / 'native/Tests/PrayerDealerTests.swift').read_text())

    def test_ordinary_words_pass_the_real_rules_untouched(self):
        text = 'The Nicene Creed is a technical communication. Nicodemus and Nicanor came; nice tonic, said Nicolaus.'
        self.assertEqual(pt.apply_rewrites(self.rules, 'docs/x.md', text), text)
        self.assertEqual([rule.rule for rule in self.rules.forbidden if rule.regex.search(text)], [])

    def test_the_report_and_the_subject_hold_nothing_private(self):
        text = json.dumps(self.report)
        self.assertEqual([rule.rule for rule in self.rules.forbidden if rule.regex.search(text)], [])
        self.assertGreater(self.report['files_kept'], 1000)
        self.assertIn('quotes-nasb95', self.report['left_out'])


if __name__ == '__main__':
    unittest.main()
