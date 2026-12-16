"""A TestFlight send as one command, and "how far behind is TestFlight" as a number (lane testflight-send,
docs/testflight.md).

scripts/testflight_notes.py is tried on throwaway git repositories: what it counts, the tag that records a
send, the testers' text, and the checks before a build. native/tools/testflight.sh is read for the steps
that need a real build around them, and its refusals and its steps after an upload are run in a throwaway
repository with no build tools in it, so nothing is built, signed or uploaded here and no tag is made in
this repository.
"""
import datetime
import importlib.util
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'scripts' / 'testflight_notes.py'
TESTFLIGHT = ROOT / 'native' / 'tools' / 'testflight.sh'
IDENTITY_SH = ROOT / 'native' / 'tools' / 'identity.sh'
IDENTITY_EXAMPLE = ROOT / 'native' / 'Identity.example.xcconfig'
SEED = ROOT / 'docs' / 'testflight-sent.tsv'

PROJECT = '''settings:
  MARKETING_VERSION: "{version}"
  CURRENT_PROJECT_VERSION: "{build}"
sources:
  - path: ../server/extra.py
'''
MODELS = '''enum StudySchema {{
    static let models: [any PersistentModel.Type] = [
        {models}
    ]
}}
'''
SEED_HEAD = 'version\tbuild\tcommit\tsent\tplatforms\thow\n'
# A kind of record with its fields: stored ones, and the computed, @Transient and static ones that aren't.
NOTE_MODEL = '''import SwiftData

@Model
final class Note {{
    var uid: String = ""
    @Attribute(.allowsCloudEncryption) var body: String = ""
{extra}    var preview: String {{ String(body.prefix(40)) }}
    @Transient var drawn = false
    static let kind = "note"

    init() {{}}
}}
'''


def load():
    spec = importlib.util.spec_from_file_location('testflight_notes', SCRIPT)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def models_file(*names):
    return MODELS.format(models=', '.join(f'{n}.self' for n in names))


class Repo:
    """A small repository shaped like this one, with a bare origin beside it."""

    def __init__(self, tmp, version='0.1.0', build='5'):
        self.tmp = Path(tmp)
        self.origin = self.tmp / 'origin.git'
        self.root = self.tmp / 'work'
        subprocess.run(['git', 'init', '-q', '--bare', '-b', 'main', str(self.origin)], check=True)
        subprocess.run(['git', 'init', '-q', '-b', 'main', str(self.root)], check=True)
        for key, value in (('user.name', 'A Tester'), ('user.email', 'tester@example.com'),
                           ('commit.gpgsign', 'false'), ('tag.gpgsign', 'false')):
            self.git('config', key, value)
        self.git('remote', 'add', 'origin', str(self.origin))
        self.base = self.commit('start', {
            'native/project.yml': PROJECT.format(version=version, build=build),
            'native/WordsOfLife/Model/Models.swift': models_file('Note', 'Mark'),
            'native/WordsOfLife/App.swift': '// the app\n',
            'shared/public-cloudkit-models.txt': 'Mark\nNote\n',
            'server/extra.py': '# named by the project\n',
            'docs/decisions/README.md': '# Decisions\n',
            '.gitignore': 'native/build/\n',
            # Whose build it is: the example's placeholders, never the owner's own values.
            'native/Identity.xcconfig': IDENTITY_EXAMPLE.read_text(),
        })
        self.push()

    def git(self, *args):
        done = subprocess.run(['git', '-C', str(self.root), *args], capture_output=True, text=True)
        if done.returncode:
            raise AssertionError(f'git {args}: {done.stderr}')
        return done.stdout.strip()

    def write(self, files):
        for path, text in files.items():
            target = self.root / path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text)

    def commit(self, message, files):
        self.write(files)
        self.git('add', '--', *files)
        self.git('commit', '-q', '-m', message)
        return self.git('rev-parse', 'HEAD')

    def land(self, name, files):
        """A branch merged the way land.sh merges one."""
        self.git('checkout', '-q', '-b', name)
        self.commit(f'{name}: the work', files)
        self.git('checkout', '-q', 'main')
        self.git('merge', '-q', '--no-ff', '-m', f'Land {name} on main', name)
        self.git('branch', '-q', '-D', name)
        return self.git('rev-parse', 'HEAD')

    def push(self):
        self.git('push', '-q', 'origin', 'main')
        self.git('fetch', '-q', 'origin')

    def seed(self, version, build, commit, sent, platforms='ios mac'):
        self.write({'docs/testflight-sent.tsv': SEED_HEAD + '\t'.join([version, build, commit, sent, platforms, 'for the test']) + '\n'})

    def green(self, sha):
        folder = self.tmp / 'green' / sha
        folder.mkdir(parents=True, exist_ok=True)
        return self.tmp / 'green'


def decision(number, title, status='Status: In force. Area: Reader. Shipped in 0.2.0.', more=''):
    return {f'docs/decisions/{number:04d}-d{number}.md': f'# {number}. {title} (2026-12-01)\n\n{status}\n\n{more}\nThe text.\n'}


class Case(unittest.TestCase):
    def setUp(self):
        self.tf = load()
        self.tmp = tempfile.mkdtemp(prefix='wol-testflight-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.repo = Repo(self.tmp)


class StatusTests(Case):
    def test_it_counts_the_landings_since_the_send_and_those_that_changed_the_app(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        repo.land('docs-one', {'docs/a.md': 'a\n'})
        repo.land('the-app', {'native/WordsOfLife/App.swift': '// changed\n'})
        repo.land('tools', {'native/tools/x.sh': 'true\n', 'native/README.md': 'notes\n'})
        repo.land('named-by-the-project', {'server/extra.py': '# changed\n'})
        repo.commit('0.1.0 (6)', {'native/project.yml': PROJECT.format(version='0.1.0', build='6')})  # not a landing
        repo.push()
        found = self.tf.status(repo.root, today=datetime.date(2026, 12, 5))
        self.assertEqual(found['behind'], 4, 'four merges named "Land … on main"; the build-number commit is not one')
        self.assertEqual(found['app'], 2, 'the app landing and the file the project names; tools and notes are not the app')
        self.assertEqual(self.tf.short_line(found),
                         'TestFlight: 0.1.0 (5), 4 landings behind (2 changed the app), expires in 84 days (commit inferred)',
                         "the last send is the tsv's row, whose commit was worked out afterwards")

    def test_a_tag_is_the_record_and_the_newest_send_wins(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        first = repo.land('one', {'docs/a.md': 'a\n'})
        repo.land('two', {'docs/b.md': 'b\n'})
        repo.push()
        self.tf.record_sent(repo.root, '0.1.0', '5.2612010900', commit=first)
        found = self.tf.status(repo.root, today=datetime.date(2026, 12, 5))
        self.assertEqual((found['last'].source, found['last'].commit), ('tag', first))
        self.assertEqual(found['last'].sent, datetime.date(2026, 12, 1), "the day is the build number's own")
        self.assertEqual(found['behind'], 1)
        self.assertIn('expires in 86 days', self.tf.short_line(found))
        self.assertNotIn('inferred', self.tf.short_line(found), 'a tag names its commit')

    def test_new_fields_on_a_kind_of_record_already_deployed_are_named_too(self):
        # 2026-12-06: five fields reached main after the 12-01 deploy, and 0.170.0 carried them unseen.
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        repo.commit('deployed', {'native/WordsOfLife/Model/Note.swift': NOTE_MODEL.format(extra=''),
                                 'native/tools/public-cloudkit-fields.txt': 'Note.body\nNote.uid\n'})
        repo.land('side', {'native/WordsOfLife/Model/Note.swift': NOTE_MODEL.format(extra='    var side: String = ""\n')})
        repo.push()
        found = self.tf.status(repo.root, today=datetime.date(2026, 12, 5))
        self.assertEqual(found['fields'], ['Note.side'])
        self.assertIn('1 new field needs the public iCloud schema deployed first (Note.side)', self.tf.short_line(found))
        long = self.tf.long_text(found)
        self.assertIn('Note.side', long)
        self.assertIn('A send is refused until that is done', long)
        self.assertNotIn('Names are all this compares', long)

    def test_new_models_are_named_because_they_block_a_send(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        repo.land('models', {'native/WordsOfLife/Model/Models.swift': models_file('Note', 'Mark', 'OwnBook', 'Zone')})
        repo.push()
        found = self.tf.status(repo.root, today=datetime.date(2026, 12, 5))
        self.assertEqual(found['models'], (['OwnBook', 'Zone'], []))
        self.assertIn('2 new kinds of record need the public iCloud schema deployed first (OwnBook, Zone)',
                      self.tf.short_line(found))
        long = self.tf.long_text(found)
        self.assertIn('A send is refused until that is done', long)
        self.assertNotIn("Names are all this compares", long, 'fields are compared too since 2026-12-06')
        for word in ('HEAD', 'origin/main', 'new model', 'deployed schema'):
            self.assertNotIn(word, long)

    def test_the_long_text_says_what_it_compared_and_no_same_as_the_deployed_schema(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        long = self.tf.long_text(self.tf.status(repo.root, today=datetime.date(2026, 12, 5)))
        self.assertNotIn('the same as', long)
        self.assertIn('match the list written when the public iCloud schema was last deployed', long)
        self.assertIn("Fields: couldn't be read here", long, 'this repository has no deployed field list')
        self.assertIn('Main on GitHub is at', long)
        self.assertIn('expires in 84 days, on 2027-02-27', long)
        repo.commit('fields listed', {'native/WordsOfLife/Model/Note.swift': NOTE_MODEL.format(extra=''),
                                      'native/tools/public-cloudkit-fields.txt': 'Note.body\nNote.uid\n'})
        repo.push()
        long = self.tf.long_text(self.tf.status(repo.root, today=datetime.date(2026, 12, 5)))
        self.assertIn('Fields: every stored field of a kind of record already deployed is on the list', long)
        self.assertNotIn('the same as', long)

    def test_days_until_the_sent_build_stops_opening(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        on = lambda day: self.tf.short_line(self.tf.status(repo.root, today=day))
        self.assertIn('expires in 84 days', on(datetime.date(2026, 12, 5)))
        self.assertIn('expires in 1 day', on(datetime.date(2027, 2, 26)))
        self.assertIn('expires today', on(datetime.date(2027, 2, 27)))
        self.assertIn('expired 2 days ago', on(datetime.date(2027, 3, 1)))
        self.assertEqual(self.tf.status(repo.root, today=datetime.date(2026, 12, 5))['expires'], datetime.date(2027, 2, 27))

    def test_a_send_nobody_recorded_the_commit_of_is_said_not_guessed(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', 'unknown', '2026-11-29')
        repo.land('one', {'docs/a.md': 'a\n'})
        found = self.tf.status(repo.root, ref='main', today=datetime.date(2026, 12, 5))
        self.assertIsNone(found['behind'])
        self.assertIn('landings not counted (its commit was never recorded)', self.tf.short_line(found))

    def test_status_never_fails_and_short_is_one_line(self):
        empty = Path(self.tmp) / 'not-a-repo'
        empty.mkdir()
        for folder in (empty, self.repo.root):
            done = subprocess.run(['python3', str(SCRIPT), '--repo', str(folder), 'status', '--short'],
                                  capture_output=True, text=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertEqual(len(done.stdout.strip().splitlines()), 1)
            self.assertTrue(done.stdout.startswith('TestFlight: '), done.stdout)
        self.assertIn('no send is recorded', done.stdout)

    def test_the_first_send_is_in_the_seed_with_how_its_commit_was_found(self):
        rows = self.tf.seed_sends(ROOT)
        self.assertEqual([(s.version, s.build) for s in rows], [('0.165.0', '229.2611291558')])
        only = rows[0]
        self.assertEqual(only.sent, datetime.date(2026, 11, 29))
        self.assertIn('Inferred', only.how, 'the row says its commit was worked out afterwards')
        cell = SEED.read_text().splitlines()[-1].split('\t')[2]
        self.assertRegex(cell, r'^([0-9a-f]{40}|unknown)$')
        if only.commit and self.tf.commit_of(ROOT, only.commit):  # (a clone with the history)
            self.assertTrue(self.tf.git_ok(ROOT, 'merge-base', '--is-ancestor', only.commit, 'HEAD'))
            self.assertEqual(self.tf.project_version(ROOT, only.commit), ('0.165.0', '229'))


class SentTests(Case):
    def test_sent_tags_the_commit_and_prints_the_push_line(self):
        repo = self.repo
        landed = repo.land('one', {'docs/a.md': 'a\n'})
        done = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), 'sent', '0.2.0', '7.2612051830',
                               '--commit', landed, '--platforms', 'ios', '--note', 'sent with --anyway: a test'],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(done.stdout.splitlines()[-1], 'git push origin testflight-0.2.0-b7.2612051830')
        self.assertEqual(repo.git('cat-file', '-t', 'testflight-0.2.0-b7.2612051830'), 'tag', 'an annotated tag')
        self.assertEqual(repo.git('rev-list', '-n', '1', 'testflight-0.2.0-b7.2612051830'), landed)
        last = self.tf.last_send(repo.root)
        self.assertEqual((last.version, last.build, last.platforms, last.sent),
                         ('0.2.0', '7.2612051830', ('ios',), datetime.date(2026, 12, 5)))
        self.assertEqual(last.how, 'sent with --anyway: a test')
        self.assertEqual(self.repo.git('ls-remote', '--tags', 'origin'), '', 'the script itself pushes nothing')

    def test_a_send_is_recorded_once(self):
        repo = self.repo
        self.tf.record_sent(repo.root, '0.2.0', '7.2612051830')
        with self.assertRaisesRegex(self.tf.Problem, 'already exists'):
            self.tf.record_sent(repo.root, '0.2.0', '7.2612051830')
        done = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), 'sent', '0.2.0', '7.2612051830'],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 1)
        with self.assertRaises(self.tf.Problem):
            self.tf.record_sent(repo.root, 'v0.2', 'seven')


class NotesTests(Case):
    def sent_then(self, *landings):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        for number, files in enumerate(landings, 1):
            repo.land(f'lane-{number}', files)
        repo.commit('0.2.0 (6)', {'native/project.yml': PROJECT.format(version='0.2.0', build='6')})
        repo.push()
        return repo

    def test_one_plain_line_per_decision_newest_first(self):
        repo = self.sent_then(decision(11, 'A margin on each side, one drag away (lane side-margins)'),
                              decision(12, 'Read aloud: any page read by the voice on the device'))
        text, left_out = self.tf.notes(repo.root)
        self.assertEqual(text.splitlines(), ['New in Words of Life 0.2.0, since 0.1.0:', '',
                                             '- Read aloud: any page read by the voice on the device',
                                             '- A margin on each side, one drag away'])
        self.assertEqual(left_out, [])

    def test_private_names_and_file_names_never_reach_testers(self):
        # Made-up names: the real list is beside the script (scripts/testflight_private_names.txt).
        self.tf.PRIVATE_NAMES = ('Oak Street Chapel', 'Oak Street', 'Jonas', 'Rivera', 'Jon', 'Mara')
        self.tf.CHURCHES = ('Oak Street Chapel', 'Oak Street')
        repo = self.sent_then(
            decision(11, "Jonas's sermons from Oak Street Chapel open in `Views/SermonPage.swift`, beside Mara's"),
            decision(12, 'Space on the page only when he adds it, read from docs/space.md'),
            decision(13, "A front door asks what he's here to do"),
            decision(14, 'A book from a PDF/EPUB on the Mac/iPad, an A/B loop, and Questions he has answered, kept in Model/Books'),
            decision(15, 'Room on the page only when he makes it (docs/room.md)'))
        text, left_out = self.tf.notes(repo.root)
        for word in ('Jonas', 'Jon', 'Oak Street', 'Mara', 'Rivera', '.swift', '.md', 'docs/', 'Views/', '`'):
            self.assertNotIn(word, text)
        self.assertEqual([line for line in text.splitlines() if line.startswith('- ')],
                         ['- Room on the page only when you make it', "- A front door asks what you're here to do"])
        # Taking the file or the name out left these broken ("open in, beside", "read from", "kept in"):
        # they are left out and named, not sent half a sentence.
        why = dict(left_out)
        self.assertEqual(sorted(why), [11, 12, 14])
        for number in (11, 12, 14):
            self.assertIn('give the decision a Testers: line', why[number])


    def test_the_names_are_read_from_the_list_beside_the_script_never_written_in_it(self):
        names, churches = self.tf._listed_names(self.tf.NAMES_FILE)
        self.assertEqual((self.tf.PRIVATE_NAMES, self.tf.CHURCHES), (names, churches))
        self.assertEqual(self.tf._listed_names(Path('/nonexistent/names.txt')), ((), ()))
        with tempfile.TemporaryDirectory() as folder:
            listed = Path(folder) / 'names.txt'
            listed.write_text('# a note\n\nchurch: Oak Street Chapel\nJonas\n')
            self.assertEqual(self.tf._listed_names(listed), (('Oak Street Chapel', 'Jonas'), ('Oak Street Chapel',)))
        if not self.tf.NAMES_FILE.is_file():
            self.skipTest('no list of private names here (the public tree leaves it out)')
        self.assertTrue(names and churches)
        script = SCRIPT.read_text()
        for name in names:  # the script names none of them
            self.assertIsNone(re.search(rf'\b{re.escape(name)}\b', script), 'a private name is written in the script: say "the owner"; the names live in the list')

    def test_tools_only_and_his_build_only_decisions_are_left_out(self):
        app_map = {'docs/app-map.json': '{"sections": ['
                   '{"id": "vault-browser", "purpose": "His vault (decision 13).", "builds": ["his"]},'
                   '{"id": "reader", "purpose": "The page (decisions 12 and 14).", "notes": ""}]}'}
        repo = self.sent_then(
            decision(11, 'Timing is measured after the push', 'Status: In force. Area: Tools. Tools only, no app version.'),
            decision(12, 'Larger type on the page'),
            {**decision(13, 'A list of every file'), **app_map},
            decision(14, 'The MacArthur notes open beside the page'),
            decision(15, 'Something the map says nothing about'),
            decision(16, 'How a lane is reviewed', more='Testers: none\n'),
            decision(17, 'Handwriting is never read inside a layout pass', more='Testers: Writing on a full page no longer stalls.\n'))
        text, left_out = self.tf.notes(repo.root)
        self.assertEqual([line for line in text.splitlines() if line.startswith('- ')],
                         ['- Writing on a full page no longer stalls', '- Something the map says nothing about',
                          '- Larger type on the page'])
        self.assertEqual([number for number, _ in left_out], [16, 14, 13, 11])

    def test_testers_none_with_a_reason_leaves_a_decision_out_and_says_why(self):
        repo = self.sent_then(decision(11, 'Read aloud: any page read by the voice on the device',
                                       more='Testers: none (the public edition has no Read aloud).\n'),
                              decision(12, 'Larger type on the page'))
        text, left_out = self.tf.notes(repo.root)
        self.assertNotIn('Read aloud', text)
        self.assertEqual(left_out, [(11, 'its Testers line says none: the public edition has no Read aloud')])
        self.assertIn('- Larger type on the page', text)

    def test_this_repository_s_read_aloud_and_ipad_freezes_decisions_have_testers_lines(self):
        def own(pattern):
            text = next((ROOT / 'docs' / 'decisions').glob(pattern)).read_text()
            return re.search(r'^Testers:[ \t]*(.+)$', text, re.M).group(1)
        self.assertRegex(own('0235-*.md'), r'^none\b', 'the public edition has no Read aloud')
        line = self.tf.tester_line(own('0244-*.md'))
        self.assertIn('iPad no longer freezes', line)
        self.assertNotIn('layout pass', line)
        self.assertIn('`Testers: none`', (ROOT / 'docs' / 'decisions' / 'README.md').read_text())

    def test_the_text_is_cut_at_4000_characters_with_and_n_more(self):
        files = {}
        for number in range(1, 81):
            files.update(decision(number, f'Thing {number:02d} ' + 'works on the page as it is written ' * 3))
        repo = self.sent_then(files)
        text, _ = self.tf.notes(repo.root)
        self.assertLessEqual(len(text), 4000)
        last = text.splitlines()[-1]
        shown = [line for line in text.splitlines() if line.startswith('- ')]
        self.assertEqual(last, f'…and {80 - len(shown)} more')
        self.assertGreater(len(shown), 20)
        self.assertTrue(shown[0].startswith('- Thing 80'), 'the newest are the ones kept')

    def test_notes_are_written_to_the_build_folder_and_printed(self):
        repo = self.sent_then(decision(11, 'Larger type on the page'))
        done = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), 'notes'], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        written = (repo.root / 'native/build/testflight/what-to-test.txt').read_text()
        self.assertEqual(written, done.stdout)
        self.assertIn('- Larger type on the page', written)

    def test_since_starts_the_notes_somewhere_else(self):
        repo = self.sent_then(decision(11, 'Larger type on the page'), decision(12, 'A quieter head'))
        after_first = repo.git('rev-parse', 'HEAD~2')  # the first landing's merge
        text, _ = self.tf.notes(repo.root, since=after_first)
        self.assertIn('A quieter head', text)
        self.assertNotIn('Larger type', text)


class PreflightTests(Case):
    def test_main_s_head_with_a_green_build_may_be_sent(self):
        repo = self.repo
        green = repo.green(repo.base)
        repo.land('docs', {'docs/a.md': 'a\n', 'native/tools/x.sh': 'true\n'})  # same app inputs as the green build
        repo.push()
        problems, found = self.tf.preflight(repo.root, green)
        self.assertEqual(problems, [])
        self.assertTrue(any(repo.base[:8] in line for line in found), found)

    def test_work_that_has_not_landed_is_refused(self):
        repo = self.repo
        green = repo.green(repo.base)
        repo.commit('not pushed', {'docs/a.md': 'a\n'})
        problems, _ = self.tf.preflight(repo.root, green)
        self.assertEqual(len(problems), 1)
        self.assertEqual(problems[0][0], 'main')
        self.assertIn("holds work that isn't on main on GitHub", problems[0][1])

    def test_uncommitted_app_inputs_are_refused_but_notes_are_not(self):
        repo = self.repo
        green = repo.green(repo.base)
        repo.write({'docs/a.md': 'a\n', 'native/tools/x.sh': 'true\n'})
        self.assertEqual(self.tf.preflight(repo.root, green)[0], [])
        repo.write({'native/WordsOfLife/App.swift': '// half an edit\n', 'shared/new.json': '{}\n'})
        problems, _ = self.tf.preflight(repo.root, green)
        self.assertEqual(len(problems), 1, problems)
        self.assertEqual(problems[0][0], 'uncommitted')
        self.assertIn('2 files with uncommitted changes', problems[0][1])
        self.assertIn('(native/WordsOfLife/App.swift, shared/new.json)', problems[0][1], 'whole names, the first too')

    def test_uncommitted_changes_to_the_scripts_that_decide_the_shipped_text_are_refused(self):
        repo = self.repo
        green = repo.green(repo.base)
        repo.commit('the text scripts', {'scripts/public_library.py': '# v1\n', 'scripts/bsb_chapters.py': '# v1\n'})
        repo.push()
        green = repo.green(repo.git('rev-parse', 'HEAD'))
        self.assertEqual(self.tf.preflight(repo.root, green)[0], [])
        for name in ('scripts/public_library.py', 'scripts/bsb_chapters.py'):
            repo.write({name: '# half an edit\n'})
            problems, _ = self.tf.preflight(repo.root, green)
            self.assertEqual([check for check, _ in problems], ['uncommitted'], name)
            self.assertIn(name, problems[0][1])
            repo.git('checkout', '--', name)
        done = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), 'preflight', '--green', str(green)],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout)
        repo.write({'scripts/bsb_chapters.py': '# half an edit\n'})
        failed = Path(self.tmp) / 'failed.txt'
        done = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), 'preflight', '--green', str(green),
                               '--failed-to', str(failed)], capture_output=True, text=True)
        self.assertEqual(done.returncode, 3, 'uncommitted changes have their own exit, which --anyway never passes')
        self.assertEqual(failed.read_text(), 'uncommitted changes\n')

    def test_app_inputs_the_gate_never_passed_on_are_refused(self):
        repo = self.repo
        green = repo.green(repo.base)
        repo.land('the-app', {'native/WordsOfLife/App.swift': '// changed\n'})
        repo.push()
        problems, _ = self.tf.preflight(repo.root, green)
        self.assertEqual(len(problems), 1)
        self.assertEqual(problems[0][0], 'gate')
        done = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), 'preflight', '--green', str(green)],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 1)
        self.assertIn('NO: no build that passed the gate', done.stdout)
        for word in ('HEAD', 'origin/main', 'green build', 'app inputs'):
            self.assertNotIn(word, done.stdout)


class LeftForAPersonTests(Case):
    def test_the_steps_are_numbered_and_say_where_to_click(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        text = self.tf.left_for_a_person(repo.root, '0.2.0', '7.2612051830')
        lines = text.splitlines()
        self.assertEqual([line[:2] for line in lines], [f'{n}.' for n in range(1, len(lines) + 1)])
        for words in ('TestFlight', 'External Testing › Friends', 'automatic distribution', 'What to Test',
                      'on the clipboard', '0.2.0 (7.2612051830)', 'Sign-in required'):
            self.assertIn(words, text)
        self.assertIn("0.2.0's first build for iPad, iPhone and Mac", text)
        self.assertIn('Beta App Review by itself', text)

    def test_a_second_build_of_a_version_expects_no_new_review(self):
        repo = self.repo
        repo.seed('0.2.0', '6.2611291558', repo.base, '2026-11-29', 'ios')
        text = self.tf.left_for_a_person(repo.root, '0.2.0', '7.2612051830', ('ios',))
        self.assertIn('has been through Beta App Review already', text)
        both = self.tf.left_for_a_person(repo.root, '0.2.0', '7.2612051830', ('ios', 'mac'))
        self.assertIn("0.2.0's first build for Mac", both)


def run_testflight(repo, *args, green=None):
    """This checkout's testflight.sh and its script, run inside the throwaway repository. It has no
    library, Bible or Xcode project, so a run that got past the checks would stop at the first build step."""
    for source in (TESTFLIGHT, SCRIPT, IDENTITY_SH):
        target = repo.root / source.relative_to(ROOT)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(source, target)
    # Stand-ins: nothing here may build, sign or upload, whatever a change to the script does.
    bin_dir = repo.tmp / 'stand-ins'
    bin_dir.mkdir(exist_ok=True)
    for tool in ('xcodebuild', 'xcodegen', 'codesign', 'pbcopy'):
        (bin_dir / tool).write_text(f'#!/bin/sh\necho {tool} "$@" >> "{repo.tmp}/stand-ins.log"\nexit 1\n')
        (bin_dir / tool).chmod(0o755)
    env = dict(os.environ, WOL_GREEN=str(green or repo.tmp / 'no-green'), PATH=f"{bin_dir}:{os.environ['PATH']}")
    return subprocess.run(['bash', str(repo.root / 'native/tools/testflight.sh'), *args],
                          capture_output=True, text=True, env=env, cwd=repo.root)


def testflight_tags(repo):
    return [t for t in repo.git('tag', '-l', 'testflight-*').splitlines() if t]


class TestflightScriptTests(Case):
    def test_it_refuses_before_any_build_when_the_checkout_is_not_a_green_main(self):
        repo = self.repo
        repo.commit('not pushed', {'native/WordsOfLife/App.swift': '// not landed\n'})
        done = run_testflight(repo)
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn("holds work that isn't on main on GitHub", done.stdout)
        self.assertIn('Not sent: the checks before a send said no', done.stderr)
        self.assertNotIn('--anyway', done.stderr, 'the refusal never offers the way past it')
        self.assertNotIn('Building the free library', done.stdout)
        for word in ('HEAD', 'origin/main', 'green build', 'app inputs'):
            self.assertNotIn(word, done.stdout + done.stderr)

    def test_anyway_never_passes_uncommitted_changes_on_an_upload(self):
        repo = self.repo
        repo.write({'native/WordsOfLife/App.swift': '// half an edit\n'})
        done = run_testflight(repo, '--anyway', 'it is only a comment', green=repo.green(repo.base))
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn('uncommitted changes are never sent, even with --anyway', done.stderr)
        self.assertNotIn('going on anyway', done.stdout)
        self.assertNotIn('Building the free library', done.stdout)
        self.assertEqual(testflight_tags(repo), [])

    def test_anyway_goes_on_with_its_reason_kept_but_never_past_new_models(self):
        repo = self.repo
        repo.commit('not pushed', {'native/WordsOfLife/Model/Models.swift': models_file('Note', 'Mark', 'OwnBook', 'Zone')})
        done = run_testflight(repo, '--anyway', 'trying the script')
        self.assertIn('going on anyway, past: not on main; no build that passed the gate. Why: trying the script', done.stdout)
        log = (repo.root / 'native/build/testflight/send.log').read_text()
        self.assertIn('past: not on main; no build that passed the gate (trying the script)', log, 'which checks, and why')
        self.assertEqual(done.returncode, 1)
        self.assertIn('differ by name from shared/public-cloudkit-models.txt', done.stderr)
        self.assertIn('A new kind of record needs the public iCloud schema deployed first', done.stderr)
        self.assertNotIn("this check can't see it", done.stderr, 'fields are checked next, since 2026-12-06')
        self.assertNotIn('the same as the deployed schema', done.stderr)
        self.assertRegex(done.stderr, r'(?m)^\s+OwnBook$')
        self.assertRegex(done.stderr, r'(?m)^\s+Zone$')
        for step in ('WOL_INIT_CLOUDKIT_SCHEMA=1', 'Deploy Schema Changes', '--models > shared/public-cloudkit-models.txt'):
            self.assertIn(step, done.stderr)
        self.assertNotIn('Building the free library', done.stdout)
        # A dry run is as it was: no checks before the build, and new models are only noted.
        dry = run_testflight(repo, '--unsigned')
        self.assertNotIn('May this checkout be sent', dry.stdout)
        self.assertIn("note: the study's kinds of record differ by name", dry.stdout)
        self.assertIn('Building the free library', dry.stdout, 'it went on to the build (which this repository lacks)')

    def test_a_field_not_on_the_deployed_list_is_refused_even_with_anyway(self):
        repo = self.repo
        head = repo.commit('a new field', {'native/WordsOfLife/Model/Note.swift': NOTE_MODEL.format(extra='    var side: String = ""\n'),
                                           'native/tools/public-cloudkit-fields.txt': 'Note.body\nNote.uid\n'})
        repo.push()
        done = run_testflight(repo, green=repo.green(head))
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn('fields not in native/tools/public-cloudkit-fields.txt', done.stderr)
        self.assertRegex(done.stderr, r'(?m)^\s+Note\.side$')
        self.assertNotRegex(done.stderr, r'(?m)^\s+Note\.(body|uid|preview|drawn|kind)$')
        for step in ('WOL_INIT_CLOUDKIT_SCHEMA=1', 'Deploy Schema Changes', '--fields > native/tools/public-cloudkit-fields.txt'):
            self.assertIn(step, done.stderr)
        self.assertNotIn('Building the free library', done.stdout)
        anyway = run_testflight(repo, '--anyway', 'only the Internal group gets it', green=repo.green(head))
        self.assertEqual(anyway.returncode, 1, anyway.stdout + anyway.stderr)
        self.assertIn('Note.side', anyway.stderr)
        self.assertNotIn('Building the free library', anyway.stdout)
        dry = run_testflight(repo, '--unsigned')
        self.assertIn('note: the study has fields not in native/tools/public-cloudkit-fields.txt (Note.side)', dry.stdout)
        self.assertIn('Building the free library', dry.stdout, 'a dry run only notes it')
        # Deployed and listed: the same build goes on.
        listed = repo.commit('deployed again', {'native/tools/public-cloudkit-fields.txt': 'Note.body\nNote.side\nNote.uid\n'})
        repo.push()
        ok = run_testflight(repo, green=repo.green(listed))
        self.assertNotIn('Not sent', ok.stderr)
        self.assertIn('Building the free library', ok.stdout)

    def test_a_green_main_passes_the_checks_and_reaches_the_build(self):
        repo = self.repo
        done = run_testflight(repo, green=repo.green(repo.base))
        self.assertIn('ok: a build that passed the gate', done.stdout)
        self.assertIn('Building the free library', done.stdout)
        self.assertNotIn('Not sent', done.stderr)

    def test_status_and_help(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        done = run_testflight(repo, '--status')
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn('TestFlight has 0.1.0 (5.2611291558)', done.stdout)
        self.assertFalse((repo.root / 'native/build').exists(), '--status builds and writes nothing')
        helped = run_testflight(repo, '--help').stdout
        for option in ('--status', '--anyway "<why>"', '--export', '--ios', '--keep-library', '--new-bible', '--models', '--unsigned'):
            self.assertIn(option, helped)
        self.assertIn("only on the author's yes for that send", helped)
        self.assertIn('the checks before a send', helped)
        self.assertNotIn('checks before the build', helped)
        self.assertNotIn('stops opening', helped)
        self.assertNotIn('set -euo pipefail', helped)
        self.assertEqual(run_testflight(repo, '--anyway').returncode, 2, '--anyway needs its reason')

    def test_after_an_upload_it_writes_the_notes_copies_them_tags_and_pushes_and_says_what_is_left(self):
        # The steps after the upload, run as they stand in the script, around a stand-in for the upload.
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        repo.land('type', decision(11, 'Larger type on the page'))
        built = repo.commit('0.2.0 (7)', {'native/project.yml': PROJECT.format(version='0.2.0', build='7')})
        repo.push()
        repo.land('during-the-build', decision(12, 'A landing made while the apps were building'))  # the checkout moves
        repo.push()
        script = TESTFLIGHT.read_text()
        marker = 'elif [ "$DESTINATION" = upload ]; then'
        self.assertEqual(script.count(marker), 1)
        steps = script[script.index(marker):]
        (repo.root / 'scripts').mkdir()
        shutil.copy(SCRIPT, repo.root / 'scripts')
        (repo.root / 'run.sh').write_text('\n'.join([
            'set -euo pipefail',
            f'ROOT="{repo.root}"; NATIVE="$ROOT/native"; OUT="$NATIVE/build/testflight"; NOTES="$ROOT/scripts/testflight_notes.py"',
            'VERSION=0.2.0; BUILD=7.2612051830; DESTINATION=upload; PLATFORMS=(ios mac); ANYWAY="a test"; UNSIGNED=0',
            f'SENT_COMMIT={built}; ANYWAY_NOTE="sent with --anyway past the checks before a send (not on main): a test"',
            'mkdir -p "$OUT"',
            r'''say() { printf '\n== %s\n' "$*"; }''',
            r'''send_note() { printf '%s\n' "$*" >> "$OUT/send.log"; }''',
            'pbcopy() { cat > "$OUT/clipboard.txt"; }  # never the real clipboard',
            'if false; then :',
            steps]))
        done = subprocess.run(['bash', str(repo.root / 'run.sh')], capture_output=True, text=True, cwd=repo.root)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        out = repo.root / 'native/build/testflight'
        notes = (out / 'what-to-test.txt').read_text()
        self.assertIn('- Larger type on the page', notes)
        self.assertNotIn('while the apps were building', notes, 'What to Test is about the commit built')
        self.assertEqual((out / 'clipboard.txt').read_text(), notes)
        self.assertIn('copied to the clipboard', done.stdout)
        tag = 'testflight-0.2.0-b7.2612051830'
        self.assertEqual(repo.git('rev-list', '-n', '1', tag), built, 'the tag names the commit built, not where HEAD moved')
        self.assertNotEqual(built, repo.git('rev-parse', 'HEAD'))
        self.assertIn(f'refs/tags/{tag}', repo.git('ls-remote', '--tags', 'origin'), 'the tag is pushed')
        self.assertIn('sent with --anyway past the checks before a send (not on main): a test',
                      repo.git('tag', '-l', '--format=%(contents)', tag))
        self.assertIn(built[:8], (out / 'send.log').read_text())
        self.assertRegex(done.stdout, r'(?m)^1\. Open appstoreconnect\.apple\.com')
        self.assertIn('External Testing › Friends', done.stdout)
        self.assertIn('TestFlight: 0.2.0 (7), 1 landing behind', self.tf.short_line(self.tf.status(repo.root)))

    def test_the_checks_come_before_any_build_and_the_commit_is_read_once(self):
        script = TESTFLIGHT.read_text()
        self.assertEqual(subprocess.run(['bash', '-n', str(TESTFLIGHT)]).returncode, 0)
        preflight = script.index('python3 "$NOTES" preflight')
        sent_commit = script.index('SENT_COMMIT=$(git -C "$ROOT" rev-parse HEAD')
        self.assertLess(preflight, sent_commit)
        self.assertLess(sent_commit, script.index('Building the free library'))
        self.assertLess(sent_commit, script.index('xcodebuild archive'))
        guard = script.rindex('if [ "$UNSIGNED" = 0 ]; then', 0, preflight)
        self.assertNotIn('\nfi\n', script[guard:preflight], 'the checks run only when the build is signed')
        self.assertNotIn('HEAD', script[sent_commit + 40:], 'after the checks the commit is never read again')
        self.assertNotRegex(script, r'(?i)api[_ -]?key\s*=|altool|notarytool|--apiKey|AuthKey', 'uploads stay with Xcode\'s account')

    def test_no_testflight_tag_after_a_refusal_a_stopped_anyway_a_dry_run_or_status(self):
        repo = self.repo
        repo.seed('0.1.0', '5.2611291558', repo.base, '2026-11-29')
        repo.commit('not pushed', {'native/WordsOfLife/Model/Models.swift': models_file('Note', 'Mark', 'Zone')})
        for args in ((), ('--anyway', 'stops at the kinds of record'), ('--unsigned',), ('--status',)):
            done = run_testflight(repo, *args)
            self.assertEqual(testflight_tags(repo), [], f'{args}: {done.stdout}{done.stderr}')
            self.assertEqual(repo.git('ls-remote', '--tags', 'origin'), '', args)
        log = repo.tmp / 'stand-ins.log'
        self.assertFalse(log.exists() and 'xcodebuild' in log.read_text(), 'no run reached a build')

    def test_a_half_send_says_what_went_up_and_how_to_record_it(self):
        repo = self.repo
        script = TESTFLIGHT.read_text()
        loop = script[script.index('for platform in "${PLATFORMS[@]}"; do'):script.index('say "Done: $VERSION ($BUILD)"')]
        self.assertNotIn('exit 1', loop, 'every stop in the build and upload loop goes through stop()')
        self.assertIn('UPLOADED+=("$platform")', loop)
        stop = script[script.index('stop() {'):]
        stop = stop[:stop.index('\n}\n') + 3]
        landed = repo.git('rev-parse', 'HEAD')
        (repo.root / 'half.sh').write_text('\n'.join([
            'set -euo pipefail', 'OUT=$(mktemp -d)', r'''send_note() { printf '%s\n' "$*" >> "$OUT/send.log"; }''',
            f'VERSION=0.2.0; BUILD=7.2612051830; DESTINATION=upload; SENT_COMMIT={landed}', stop,
            'UPLOADED=(ios)', 'stop "export failed: WordsOfLifePublicMac-export.log"']))
        done = subprocess.run(['bash', str(repo.root / 'half.sh')], capture_output=True, text=True)
        self.assertEqual(done.returncode, 1)
        self.assertIn('export failed', done.stderr)
        self.assertIn(f'Half sent: ios of 0.2.0 (7.2612051830) was uploaded from {landed[:8]}', done.stderr)
        line = next(l.strip() for l in done.stderr.splitlines() if 'testflight_notes.py sent' in l)
        self.assertEqual(line, f'python3 scripts/testflight_notes.py sent 0.2.0 7.2612051830 --commit {landed} --platforms ios')
        recorded = subprocess.run(['python3', str(SCRIPT), '--repo', str(repo.root), *line.split()[2:]],
                                  capture_output=True, text=True)
        self.assertEqual(recorded.returncode, 0, recorded.stderr)
        self.assertEqual(self.tf.last_send(repo.root).platforms, ('ios',))
        # Nothing up yet: a plain stop, no half-send lines.
        (repo.root / 'none.sh').write_text((repo.root / 'half.sh').read_text().replace('UPLOADED=(ios)', 'UPLOADED=()'))
        plain = subprocess.run(['bash', str(repo.root / 'none.sh')], capture_output=True, text=True)
        self.assertEqual(plain.returncode, 1)
        self.assertNotIn('Half sent', plain.stderr)

if __name__ == '__main__':
    unittest.main()
