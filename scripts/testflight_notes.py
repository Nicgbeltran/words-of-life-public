"""How far TestFlight is behind main, the "What to Test" text, and the record of each send
(lane testflight-send, docs/testflight.md).

This is what native/tools/testflight.sh calls. A person asks through that script
(`bash native/tools/testflight.sh --status`); land.sh prints `status --short` at every landing.

    python3 scripts/testflight_notes.py status [--short]        # the last build sent, and how far main is ahead
    python3 scripts/testflight_notes.py notes [--since <ref>]   # "What to Test", from what landed since
    python3 scripts/testflight_notes.py sent <version> <build> [--commit <sha>] [--platforms ios mac]
                                                                # tag the sent commit (testflight.sh does this)
    python3 scripts/testflight_notes.py preflight               # the checks before a send (testflight.sh asks)
    python3 scripts/testflight_notes.py left <version> <build>  # what is left for a person in App Store Connect
    python3 scripts/testflight_notes.py fields [--ref <ref>] [--new]
                                                                # each kind of record's stored fields (testflight.sh
                                                                #   --fields), or only those not yet deployed

A send is recorded as an annotated git tag, `testflight-<version>-b<build>`, on the commit that was
built: the tag is the record. The build is the whole number App Store Connect shows
(`240.2612051830`: the project's build, then the upload time in UTC), so a tag names one upload.
docs/testflight-sent.tsv holds the one send from before the tags, and no row is ever added to it.
`status` reads both and always exits 0, so a failure here never stops a landing.

What it counts, and what it doesn't:
- A landing is a merge on main's first-parent line named "Land … on main", which is what
  native/tools/land.sh makes. Build-number commits and anything pushed another way aren't counted.
- A landing changed the app when its merge touched what the apps are built from: native/ (not
  native/tools, not *.md), shared/, and the files outside native/ that native/project.yml names.
  The same paths land.sh compares for "same apps".
- The study's models are read from main and compared, by name, with shared/public-cloudkit-models.txt,
  and their stored fields (each @Model class's stored properties, `Model.field`) with
  native/tools/public-cloudkit-fields.txt. New ones block a send until the public container's schema is
  deployed (docs/testflight.md). Fields were added on 2026-12-06, after five reached main unseen.
  The fields are read from the Swift text, not a build: a stored property is a `var` or `let` in the
  class's own body that isn't computed, static or @Transient.
- Whether the BSB's chapters still match shared/public-bible-manifest.txt is NOT checked: that
  needs the chapters built, which testflight.sh does.
- A TestFlight build expires 90 days after its upload.

Stdlib only. Nothing here signs, uploads or needs an account.
"""
import argparse
import datetime
import json
import os
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SEED = 'docs/testflight-sent.tsv'
NOTES_OUT = 'native/build/testflight/what-to-test.txt'
TAG = re.compile(r'^testflight-(\d+(?:\.\d+)*)-b(\d+(?:\.\d+)?)$')
VERSION = re.compile(r'^\d+(?:\.\d+)*$')
BUILD = re.compile(r'^\d+(?:\.\d+)?$')
LANDING = re.compile(r'^Land .+ on main$')
EXPIRES_AFTER = 90        # days a TestFlight build opens for
NOTES_CAP = 4000          # App Store Connect's limit on "What to Test"
PLATFORM_NAMES = {'ios': 'iPad and iPhone', 'mac': 'Mac'}
ALL_PLATFORMS = 'iPad, iPhone and Mac'
APP_NAME = 'Words of Life: Bible Study'   # the app's name in App Store Connect (docs/testflight.md)
GROUP = 'Friends'                          # the external testers' group

# Names that never go to testers are not written here: they are read from the list beside this script
# (scripts/testflight_private_names.txt, one a line, "church: " before a church's name), which the
# public tree leaves out. More can be listed, one a line, in the main checkout's
# .local/testflight-private-names.txt (not in Git).
NAMES_FILE = Path(__file__).resolve().parent / 'testflight_private_names.txt'


def _listed_names(path):
    """(names, churches) from a list of private names; nothing when the file isn't there."""
    names, churches = [], []
    try:
        lines = path.read_text().splitlines()
    except OSError:
        return (), ()
    for line in lines:
        line = line.strip()
        if not line or line.startswith('#'):
            continue
        if line.lower().startswith('church:'):
            line = line.split(':', 1)[1].strip()
            churches.append(line)
        names.append(line)
    return tuple(names), tuple(churches)


PRIVATE_NAMES, CHURCHES = _listed_names(NAMES_FILE)
# A decision whose title names one of these is about something only his build has
# (docs/testflight.md › "What testers have, and don't").
HIS_ONLY_WORDS = ('NASB95', 'NASB', 'MacArthur', 'IVP', 'Reformation Heritage', 'NIV', 'ESV', 'Life Application',
                  'Quest', 'Obsidian', 'vault', 'Spurgeon', 'BibleProject', 'Claude', 'search by meaning', 'widget',
                  'Piper', 'Tripp', 'Keller', 'Beale', 'Carson', 'Poythress', 'Sproul', 'NKJV', 'Believer’s Bible',
                  "Believer's Bible")
# Folders whose paths are taken out of a testers' line ("Mac/iPad", "PDF/EPUB" and "A/B" are words and stay).
CODE_FOLDERS = ('docs', 'native', 'scripts', 'server', 'shared', 'tests', 'Views', 'Model', 'App')


class Problem(Exception):
    pass


# MARK: Git

def git(root, *args, check=True):
    done = subprocess.run(['git', '-C', str(root), *args], capture_output=True, text=True)
    if check and done.returncode:
        raise Problem(f"git {' '.join(args[:2])} failed: {done.stderr.strip().splitlines()[-1] if done.stderr.strip() else done.returncode}")
    return done.stdout.strip()


def git_ok(root, *args):
    return subprocess.run(['git', '-C', str(root), *args], capture_output=True, text=True).returncode == 0


def commit_of(root, ref):
    """The full hash a ref names, or None."""
    out = subprocess.run(['git', '-C', str(root), 'rev-parse', '-q', '--verify', f'{ref}^{{commit}}'],
                         capture_output=True, text=True)
    return out.stdout.strip() if out.returncode == 0 and out.stdout.strip() else None


def main_ref(root, ref=None):
    """The ref that stands for main: the one asked for, else origin/main, else main, else HEAD."""
    for name in ([ref] if ref else ['origin/main', 'main', 'HEAD']):
        if commit_of(root, name):
            return name
    raise Problem(f'no commit named {ref}' if ref else 'this folder has no commits')


def show(root, ref, path):
    """A file's text at a ref, or None when it isn't there."""
    done = subprocess.run(['git', '-C', str(root), 'show', f'{ref}:{path}'], capture_output=True, text=True)
    return done.stdout if done.returncode == 0 else None


def main_checkout(root):
    """The repository's main checkout (where .local/ lives), from any of its worktrees."""
    common = git(root, 'rev-parse', '--path-format=absolute', '--git-common-dir')
    return Path(common).parent


def app_paths(root, ref='HEAD'):
    """What the apps are built from, as git pathspecs: land.sh's SAME_APPS."""
    project = show(root, ref, 'native/project.yml') or ''
    named = sorted(set(re.findall(r'path: \.\./(\S+)', project)))
    return ['native/', 'shared/', *named, ':(exclude)native/tools/', ':(exclude)*.md']


def project_version(root, ref):
    """(version, build) from native/project.yml at a ref; '' for what isn't there."""
    project = show(root, ref, 'native/project.yml') or ''
    version = re.search(r'^\s*MARKETING_VERSION:\s*"?([0-9.]+)"?', project, re.M)
    build = re.search(r'^\s*CURRENT_PROJECT_VERSION:\s*"?([0-9]+)"?', project, re.M)
    return (version.group(1) if version else '', build.group(1) if build else '')


# MARK: Sends

@dataclass
class Send:
    version: str
    build: str                 # as App Store Connect shows it: 229.2611291558
    commit: str | None         # None when nobody recorded it
    sent: datetime.date | None
    platforms: tuple
    source: str                # 'tag' or 'seed'
    how: str = ''              # the seed's account of how its commit was found; a tag's note

    @property
    def project_build(self):
        return self.build.split('.')[0]

    @property
    def name(self):
        return f'{self.version} ({self.project_build})'

    @property
    def tag(self):
        return f'testflight-{self.version}-b{self.build}'

    @property
    def order(self):
        return (self.sent or datetime.date.min, tuple(int(n) for n in self.build.split('.')))


def stamp_date(build):
    """The upload day inside a build number like 229.2611291558 (UTC), or None."""
    m = re.match(r'^\d+\.(\d{10})$', build)
    if not m:
        return None
    try:
        return datetime.datetime.strptime(m.group(1), '%y%m%d%H%M').date()
    except ValueError:
        return None


def _date(text):
    try:
        return datetime.date.fromisoformat(text.strip()[:10])
    except ValueError:
        return None


def _platforms(text):
    found = tuple(p for p in ('ios', 'mac') if p in text.lower().split())
    return found or ('ios', 'mac')


def tagged_sends(root):
    out = []
    listing = git(root, 'for-each-ref', 'refs/tags/testflight-*',
                  '--format=%(refname:short)%1f%(objectname)%1f%(*objectname)%1f%(creatordate:short)%1f%(contents)%1e')
    for record in listing.split('\x1e'):
        fields = record.strip('\n').split('\x1f')
        if len(fields) != 5:
            continue
        name, obj, peeled, made, message = fields
        m = TAG.match(name)
        if not m:
            continue
        said = dict(re.findall(r'^(sent|platforms|note):[ \t]*(.*)$', message, re.M))
        out.append(Send(m.group(1), m.group(2), peeled or obj,
                        _date(said.get('sent', '')) or stamp_date(m.group(2)) or _date(made),
                        _platforms(said.get('platforms', '')), 'tag', said.get('note', '')))
    return out


def seed_sends(root):
    path = Path(root) / SEED
    out = []
    if not path.is_file():
        return out
    for line in path.read_text().splitlines():
        if not line.strip() or line.startswith('#'):
            continue
        cells = [c.strip() for c in line.split('\t')] + [''] * 6
        version, build, commit, sent, platforms, how = cells[:6]
        if not VERSION.match(version) or not BUILD.match(build):
            continue  # the heading row
        out.append(Send(version, build, commit if re.fullmatch(r'[0-9a-f]{40}', commit) else None,
                        _date(sent) or stamp_date(build), _platforms(platforms), 'seed', how))
    return out


def sends(root):
    """Every recorded send, oldest first. A tag stands in for a seed row of the same build."""
    tagged = tagged_sends(root)
    have = {(s.version, s.build) for s in tagged}
    return sorted(tagged + [s for s in seed_sends(root) if (s.version, s.build) not in have], key=lambda s: s.order)


def last_send(root):
    found = sends(root)
    return found[-1] if found else None


# MARK: Models

def models_in(swift):
    """StudySchema.models' names from Models.swift's text, as testflight.sh --models lists them."""
    if not swift or 'static let models' not in swift:
        return None
    block = swift[swift.index('static let models'):]
    end = re.search(r'^\s*\]', block, re.M)
    return sorted(set(re.findall(r'([A-Za-z0-9_]+)\.self', block[:end.end()] if end else block)))


def model_changes(root, ref):
    """(new, gone) against the deployed list, or None when either side can't be read."""
    study = models_in(show(root, ref, 'native/WordsOfLife/Model/Models.swift'))
    deployed = show(root, ref, 'shared/public-cloudkit-models.txt')
    if study is None or deployed is None:
        return None
    deployed = set(deployed.split())
    return sorted(set(study) - deployed), sorted(deployed - set(study))


# The fields a kind of record carries: each @Model class's stored properties (attributes and
# relationships), which Core Data mirrors into CloudKit as CD_<name>. Production's schema gets new
# fields only from a deploy, so a build whose models have a field it lacks can't save those records
# there. native/tools/public-cloudkit-fields.txt is the list written when the schema was last deployed.
FIELDS_FILE = 'native/tools/public-cloudkit-fields.txt'
MODEL_SOURCES = 'native/WordsOfLife'
_STRING = re.compile(r'"(?:\\.|[^"\\])*"')
_MODIFIERS = re.compile(r'^(?:(?:private|fileprivate|internal|public|open|package)(?:\(set\))?\s+|final\s+|nonisolated\s+|lazy\s+)*')
_DECLARATION = re.compile(r'^(var|let)\s+([A-Za-z_][A-Za-z0-9_]*)\b(.*)$')


def _strip_attributes(text):
    """A line without its leading @attributes (arguments in balanced parentheses): (rest, any @Transient, complete)."""
    transient = False
    while text.startswith('@'):
        found = re.match(r'@([A-Za-z_][A-Za-z0-9_.]*)', text)
        if not found:
            break
        transient = transient or found.group(1) == 'Transient'
        end = found.end()
        if text[end:end + 1] == '(':
            depth = 0
            for i in range(end, len(text)):
                depth += {'(': 1, ')': -1}.get(text[i], 0)
                if depth == 0:
                    end = i + 1
                    break
            else:
                return '', transient, False  # its arguments go on past this line
        text = text[end:].lstrip()
    return text, transient, True


def stored_fields(swift):
    """{model: {field, ...}} for each @Model class in this Swift text: its stored properties."""
    found, model, depth, opened, waiting, transient_next = {}, None, 0, False, False, False
    for raw in swift.splitlines():
        line = _STRING.sub('""', raw).split('//', 1)[0].strip()
        if model is None:
            if line.startswith('@Model'):
                waiting = True
            named = re.search(r'\bclass\s+([A-Za-z_][A-Za-z0-9_]*)', line) if waiting else None
            if not named:
                continue
            model, waiting, depth, opened, transient_next = named.group(1), False, 0, False, False
            found.setdefault(model, set())
        elif depth == 1 and line:
            rest, transient, complete = _strip_attributes(line)
            if not rest:
                transient_next = transient_next or transient or not complete
            else:
                rest = _MODIFIERS.sub('', rest)
                declared = _DECLARATION.match(rest)
                if declared and not (transient or transient_next):
                    after = declared.group(3)
                    equals, brace = after.find('='), after.find('{')
                    if brace == -1 or (equals != -1 and equals < brace):  # not a computed property
                        found[model].add(declared.group(2))
                transient_next = False
        depth += line.count('{') - line.count('}')
        opened = opened or depth > 0
        if opened and depth <= 0:
            model = None
    return found


def _model_texts(root, ref):
    """The Swift files under native/WordsOfLife that declare an @Model, from the checkout (ref None) or a commit."""
    if ref is None:
        folder = Path(root) / MODEL_SOURCES
        texts = (path.read_text(errors='replace') for path in sorted(folder.rglob('*.swift'))) if folder.is_dir() else ()
        return [text for text in texts if '@Model' in text]
    listed = git(root, 'grep', '-l', '-e', '@Model', ref, '--', MODEL_SOURCES, check=False)
    paths = [line.split(':', 1)[1] for line in listed.splitlines() if ':' in line and line.endswith('.swift')]
    return [text for text in (show(root, ref, path) for path in paths) if text]


def fields_at(root, ref=None):
    """Sorted `Model.field` lines for StudySchema.models, or None when Models.swift can't be read."""
    if ref is None:
        path = Path(root) / 'native/WordsOfLife/Model/Models.swift'
        models = models_in(path.read_text() if path.exists() else None)
    else:
        models = models_in(show(root, ref, 'native/WordsOfLife/Model/Models.swift'))
    if models is None:
        return None
    fields = {}
    for text in _model_texts(root, ref):
        for model, names in stored_fields(text).items():
            fields.setdefault(model, set()).update(names)
    return sorted(f'{model}.{name}' for model in models for name in fields.get(model, ()))


def deployed_fields(root, ref=None):
    """The lines of native/tools/public-cloudkit-fields.txt, or None when it isn't there."""
    if ref is None:
        path = Path(root) / FIELDS_FILE
        text = path.read_text() if path.exists() else None
    else:
        text = show(root, ref, FIELDS_FILE)
    return None if text is None else set(text.split())


def field_changes(root, ref):
    """Fields on kinds of record already deployed that the deployed list hasn't got, or None when unreadable.
    A new kind of record's fields aren't repeated here: the kind itself is named."""
    study, deployed = fields_at(root, ref), deployed_fields(root, ref)
    known = show(root, ref, 'shared/public-cloudkit-models.txt')
    if study is None or deployed is None:
        return None
    kinds = set(known.split()) if known is not None else None
    return [f for f in study if f not in deployed and (kinds is None or f.split('.', 1)[0] in kinds)]


# MARK: Status

def landings(root, since, ref):
    """The landings on main after `since`, newest first: [(hash, subject)]."""
    log = git(root, 'log', '--first-parent', '--format=%H%x09%s', f'{since}..{ref}')
    rows = [line.split('\t', 1) for line in log.splitlines() if '\t' in line]
    return [(sha, subject) for sha, subject in rows if LANDING.match(subject)]


def changed_the_app(root, sha, paths):
    """Whether a landing's merge touched what the apps are built from."""
    if not commit_of(root, f'{sha}^1'):
        return True
    return not git_ok(root, 'diff', '--quiet', f'{sha}^1', sha, '--', *paths)


def status(root=ROOT, ref=None, today=None):
    """Everything `status` prints, as a dict."""
    today = today or datetime.date.today()
    ref = main_ref(root, ref)
    head = commit_of(root, ref)
    version, build = project_version(root, ref)
    out = {'ref': ref, 'head': head, 'main': f'{version} ({build})' if version else '', 'last': last_send(root),
           'sends': sends(root), 'behind': None, 'app': None, 'why_not_counted': '', 'models': model_changes(root, ref),
           'fields': field_changes(root, ref),
           'expires': None, 'days': None}
    last = out['last']
    if last is None:
        return out
    if last.commit is None:
        out['why_not_counted'] = 'its commit was never recorded'
    elif not commit_of(root, last.commit):
        out['why_not_counted'] = f"its commit {last.commit[:8]} isn't in this clone (git fetch --tags)"
    else:
        paths = app_paths(root, ref)
        found = landings(root, last.commit, ref)
        out['behind'] = len(found)
        out['app'] = sum(1 for sha, _ in found if changed_the_app(root, sha, paths))
    if last.sent:
        out['expires'] = last.sent + datetime.timedelta(days=EXPIRES_AFTER)
        out['days'] = (out['expires'] - today).days
    return out


def _count(n, word):
    return f'{n} {word}' if n == 1 else f'{n} {word}s'


def _some(names, most=4):
    return ', '.join(names) if len(names) <= most else f"{', '.join(names[:most])} and {len(names) - most} more"


def _expiry_words(days):
    if days is None:
        return 'send date not recorded'
    if days < 0:
        return f'expired {_count(-days, "day")} ago'
    return 'expires today' if days == 0 else f'expires in {_count(days, "day")}'


def _new_kinds(new, most=4):
    """New models, in words a person reads: kinds of record the public iCloud schema hasn't got."""
    return (f"{len(new)} new kind{'' if len(new) == 1 else 's'} of record need{'s' if len(new) == 1 else ''} "
            f'the public iCloud schema deployed first ({_some(new, most)})')


def _new_fields(new, most=4):
    """New fields, in words a person reads: fields the public iCloud schema hasn't got."""
    return (f"{len(new)} new field{'' if len(new) == 1 else 's'} need{'s' if len(new) == 1 else ''} "
            f'the public iCloud schema deployed first ({_some(new, most)})')


def short_line(s):
    last = s['last']
    if last is None:
        return 'TestFlight: no send is recorded'
    parts = [f'TestFlight: {last.name}']
    if s['behind'] is None:
        parts.append(f"landings not counted ({s['why_not_counted']})")
    elif s['behind'] == 0:
        parts.append('level with main')
    else:
        parts.append(f"{_count(s['behind'], 'landing')} behind ({s['app']} changed the app)")
    if s['models'] and s['models'][0]:
        parts.append(_new_kinds(s['models'][0]))
    if s.get('fields'):
        parts.append(_new_fields(s['fields']))
    parts.append(_expiry_words(s['days']))
    line = ', '.join(parts)
    # The send from before the tags: its commit was worked out afterwards, so the count rests on that.
    return f'{line} (commit inferred)' if last.source == 'seed' and last.commit else line


def _platform_words(platforms):
    if set(platforms) == set(PLATFORM_NAMES):
        return ALL_PLATFORMS
    return ' and '.join(PLATFORM_NAMES[p] for p in platforms)


def long_text(s):
    last = s['last']
    if last is None:
        return (f'TestFlight: no send is recorded (no testflight-* tag, and no row in {SEED}).\n'
                f"Main is at {s['main'] or 'an unknown version'}, {s['head'][:8]}.")
    lines = [f"TestFlight has {last.version} ({last.build}), sent {last.sent or 'on a day nobody recorded'} "
             f'({_platform_words(last.platforms)}).']
    if last.source == 'tag':
        lines.append(f'  Built from {last.commit[:8]}: the send is recorded by the tag {last.tag}.')
        if last.how:
            lines.append(f'  Note on the tag: {last.how}')
    else:
        lines.append(f'  Built from {last.commit[:8]}. That commit was worked out afterwards, not recorded ({SEED}):'
                     if last.commit else f'  Its commit was never recorded ({SEED}):')
        if last.how:
            lines.append(f'    {last.how}')
    for p in ('ios', 'mac'):
        if p not in last.platforms:
            earlier = [x for x in s['sends'] if p in x.platforms]
            lines.append(f"  That send had no {PLATFORM_NAMES[p]} build. "
                         + (f"The {PLATFORM_NAMES[p]}'s last one: {earlier[-1].version} ({earlier[-1].build})."
                            if earlier else f'No {PLATFORM_NAMES[p]} send is recorded.'))
    main = 'Main on GitHub' if s['ref'] == 'origin/main' else f"Main as this folder has it ({s['ref']})"
    lines.append(f"{main} is at {s['main'] or 'an unknown version'}, {s['head'][:8]}.")
    if s['behind'] is None:
        lines.append(f"  Landings since the send can't be counted: {s['why_not_counted']}.")
    elif s['behind'] == 0:
        lines.append('  No landing since the send: TestFlight is level with main.')
    else:
        lines.append(f"  {_count(s['behind'], 'landing')} since the send (merges named \"Land … on main\" on main's own line); "
                     f"{s['app']} of them changed what the apps are built from.")
    if s['models'] is None:
        lines.append("  Kinds of record: couldn't be read here (Models.swift or shared/public-cloudkit-models.txt is missing).")
    else:
        new, gone = s['models']
        if new:
            lines.append(f'  {_new_kinds(new, len(new)).replace(" (", ": ").rstrip(")")}.')
            lines.append('  A send is refused until that is done (docs/testflight.md › "A model change after the first upload").')
        if gone:
            lines.append(f"  On the deployed list but no longer in the study: {', '.join(gone)}. The public iCloud schema only "
                         'grows, so the study must keep them.')
        if not new and not gone:
            lines.append("  Kinds of record: the study's names match the list written when the public iCloud schema was last deployed.")
    fields = s.get('fields')
    if fields is None:
        lines.append(f"  Fields: couldn't be read here (Models.swift or {FIELDS_FILE} is missing).")
    elif fields:
        lines.append(f'  {_new_fields(fields, len(fields)).replace(" (", ": ").rstrip(")")}.')
        lines.append('  A send is refused until that is done (docs/testflight.md › "A model change after the first upload").')
    else:
        lines.append("  Fields: every stored field of a kind of record already deployed is on the list written at that deploy.")
    if s['expires']:
        lines.append(f"  The sent build {_expiry_words(s['days'])}, on {s['expires']}.")
    else:
        lines.append("  When the sent build expires isn't known: its send date was never recorded.")
    lines.append("  Not checked here: whether the BSB's chapters still match shared/public-bible-manifest.txt (that needs a build).")
    return '\n'.join(lines)


# MARK: What to Test

def private_names(root):
    names = list(PRIVATE_NAMES)
    try:
        extra = main_checkout(root) / '.local' / 'testflight-private-names.txt'
        if extra.is_file():
            names += _listed_names(extra)[0]
    except (Problem, OSError):
        pass
    return sorted(set(names), key=len, reverse=True)


_BE = {'is': 'are', 'has': 'have', 'does': 'do', 'goes': 'go', 'was': 'were', "isn't": "aren't", "doesn't": "don't",
       "hasn't": "haven't", "wasn't": "weren't"}
_ADVERBS = {'always', 'never', 'already', 'still', 'just', 'only', 'also', 'often', 'first'}


def _plain_verb(word):
    """A verb said of "he", as it is said of "you": adds → add, carries → carry, is → are."""
    low = word.lower()
    if low in _BE:
        return _BE[low]
    if low.endswith('ies') and len(low) > 4:
        return word[:-3] + 'y'
    if low.endswith(('sses', 'shes', 'ches', 'xes', 'zes')):
        return word[:-2]
    if low.endswith('s') and not low.endswith(('ss', 'us', 'is')) and len(low) > 3:
        return word[:-1]
    return word


def _to_you(text):
    """Titles speak of the app's owner as "he"; testers read "you"."""
    def said(m):
        you = 'You' if m.group(1) == 'H' else 'you'
        words = m.group(2).split(' ')
        at = 1 if len(words) > 1 and words[0].lower() in _ADVERBS else 0
        if at < len(words):
            words[at] = _plain_verb(words[at])
        return f"{you} {' '.join(words)}"
    text = re.sub(r"\b([Hh])e['’]s\b", lambda m: "You're" if m.group(1) == 'H' else "you're", text)
    text = re.sub(r"\b([Hh])e ((?:[A-Za-z]+ )?[A-Za-z]+(?:n['’]t)?)", said, text)
    for old, new in (('himself', 'yourself'), ('his', 'your'), ('him', 'you'), ('he', 'you')):
        text = re.sub(rf'\b{old}\b', new, text)
        text = re.sub(rf'\b{old.capitalize()}\b', new.capitalize(), text)
    return text


_DANGLING = re.compile(r"\b(?:in|from|at|of|to|beside|with|by|on|into|under|over|and|or|the|a|an|as|for|your)\s*(?:[,;:]|$)", re.I)


def tester_line(title, names=None):
    """A decision's title as a line a tester can read: no number, date, lane, file name or private name.
    Empty when taking a file name or a name out left a broken sentence ("opens in, beside your")."""
    names = PRIVATE_NAMES if names is None else names
    text = re.sub(r'^#\s*\d+\.\s*', '', title.strip())
    while True:  # (2026-11-30), (lane bible-space), (added …), (decision 12), (slice 1)
        cut = re.sub(r'\s*\((?:\d{4}-\d\d-\d\d|lanes?\b|added\b|slice\b|decisions?\b|amends\b)[^()]*\)', '', text, flags=re.I)
        if cut == text:
            break
        text = cut
    whole = text
    # Code in backticks: a plain word stays, a file or a name from the code goes.
    text = re.sub(r'`([^`]*)`', lambda m: m.group(1) if re.fullmatch(r"[A-Za-z][a-z]*(?: [A-Za-z][a-z]*)*", m.group(1)) else '', text)
    text = re.sub(r'[^\s()]+\.(?:swift|py|sh|md|json|tsv|txt|yml|plist|sqlite3)\b', '', text)
    text = re.sub(rf"(?<![\w./])(?:{'|'.join(CODE_FOLDERS)})/[\w./-]*", '', text)  # docs/lanes/x, Views/Page
    for church in CHURCHES:
        text = re.sub(rf'\b{re.escape(church)}\b', 'a church', text)
    for name in sorted(names, key=len, reverse=True):
        text = re.sub(rf"\b{re.escape(name)}['’]s\b", 'his', text)
        text = re.sub(rf'^{re.escape(name)}\b', 'He', text)
        text = re.sub(rf'(?<=[.:;] ){re.escape(name)}\b', 'He', text)
        text = re.sub(rf'\b{re.escape(name)}\b', 'he', text)
    taken_out = text != whole
    text = _to_you(text)
    text = re.sub(r'\s+([,.;:])', r'\1', text)
    text = re.sub(r'\(\s*\)', '', text)
    text = re.sub(r'\s{2,}', ' ', text).strip(' .,;:')
    if taken_out and _DANGLING.search(text):
        return ''
    return text[:1].upper() + text[1:]


def names_left(text, names):
    return [n for n in names if re.search(rf'\b{re.escape(n)}\b', text)]


def _map_decisions(section):
    """The decision numbers a place's own words name (as scripts/app_map.py reads them)."""
    words = f"{section.get('purpose', '')} {section.get('notes', '')}"
    found = set()
    for run in re.findall(r'[Dd]ecisions?\s+((?:\d+(?:\s*(?:,|and|or|–|-)\s*)?)+)', words):
        found.update(int(n) for n in re.findall(r'\d+', run))
    return found


def his_only_decisions(root, ref):
    """Decisions every place that names them is in his build only (docs/app-map.json's `builds`)."""
    try:
        sections = json.loads(show(root, ref, 'docs/app-map.json') or '{}').get('sections', [])
    except (ValueError, AttributeError):
        return set()
    every, public = set(), set()
    for section in sections:
        named = _map_decisions(section)
        every |= named
        if 'public' in (section.get('builds') or ['his', 'public']):
            public |= named
    return every - public


def decisions_since(root, since, ref):
    """The decision files added between two commits: [(number, text)], newest first."""
    added = git(root, 'diff', '--name-only', '--diff-filter=A', since, ref, '--', 'docs/decisions/')
    out = []
    for path in added.splitlines():
        m = re.match(r'^(\d{4})-[a-z0-9-]+\.md$', Path(path).name)
        text = show(root, ref, path) if m else None
        if text:
            out.append((int(m.group(1)), text))
    return sorted(out, reverse=True)


def notes(root=ROOT, since=None, ref=None, version=None):
    """The "What to Test" text and what was left out of it: (text, [(number, why)])."""
    ref = main_ref(root, ref)
    head = commit_of(root, ref)
    earlier = [s for s in sends(root) if s.commit and s.commit != head and commit_of(root, s.commit)]
    before = earlier[-1] if earlier else None
    if since is None:
        if before is None:
            raise Problem('no earlier send with a known commit: say where to start with --since <ref>')
        since = before.commit
    elif not commit_of(root, since):
        raise Problem(f'no commit named {since}')
    version = version or project_version(root, ref)[0]
    names = private_names(root)
    his_only = his_only_decisions(root, ref)
    lines, left_out = [], []
    for number, text in decisions_since(root, since, ref):
        title = text.split('\n', 1)[0]
        status_block = re.search(r'^Status:.*?(?:\n\s*\n|\Z)', text, re.M | re.S)
        # A decision's own line for testers (docs/decisions/README.md): "Testers: <a plain sentence>", or
        # "Testers: none", with a reason after it if wanted, for one that testers shouldn't be told of.
        own = re.search(r'^Testers:[ \t]*(.+)$', text, re.M)
        none = re.match(r'(?:none|skip)\b[\s.:;,(-]*(.*?)\)?\.?$', own.group(1).strip(), re.I) if own else None
        if none:
            left_out.append((number, f'its Testers line says none: {none.group(1)}' if none.group(1) else 'its Testers line says none'))
        elif status_block and re.search(r'\b(?:tools?|docs?|process|tests?) only\b|\bno app version\b', status_block.group(0), re.I):
            left_out.append((number, 'tools or process only'))
        elif number in his_only:
            left_out.append((number, 'every place that names it is in his build only'))
        elif not own and any(re.search(rf'\b{re.escape(w)}s?\b', title, re.I if w.islower() else 0) for w in HIS_ONLY_WORDS):
            left_out.append((number, 'its title names something only his build has'))
        else:
            line = tester_line(own.group(1) if own else title, names)
            if not line:
                left_out.append((number, 'with its file names and private names taken out its title is not a sentence: '
                                         'give the decision a Testers: line'))
            elif names_left(line, names):
                left_out.append((number, 'a private name could not be taken out'))
            else:
                lines.append(f'- {line}')
    if before and before.version != version:
        head_line = f'New in Words of Life {version}, since {before.version}:'
    else:
        head_line = f'New in Words of Life {version} since the last build:' if version else 'New since the last build:'
    if not lines:
        text = f'Words of Life {version}: small fixes and upkeep since the last build. Nothing new to try.'.replace('  ', ' ')
    else:
        text = '\n'.join([head_line, '', *lines])
        kept = len(lines)
        while len(text) > NOTES_CAP and kept > 0:
            kept -= 1
            text = '\n'.join([head_line, '', *lines[:kept], f'…and {len(lines) - kept} more'])
    if names_left(text, names):
        raise Problem('a private name is still in the text; nothing written')
    return text, left_out


# MARK: Recording a send

def record_sent(root, version, build, commit='HEAD', platforms=('ios', 'mac'), day=None, note=''):
    """Tag the sent commit. Returns the tag's name; refuses one that exists."""
    if not VERSION.match(version) or not BUILD.match(build):
        raise Problem(f'not a version and build: {version} {build} (like 0.169.0 240.2612051830)')
    sha = commit_of(root, commit)
    if not sha:
        raise Problem(f'no commit named {commit}')
    tag = f'testflight-{version}-b{build}'
    if git_ok(root, 'rev-parse', '-q', '--verify', f'refs/tags/{tag}'):
        raise Problem(f'the tag {tag} already exists (on {git(root, "rev-list", "-n", "1", tag)[:8]}): a send is recorded once')
    day = day or stamp_date(build) or datetime.date.today()
    message = [f'TestFlight {version} ({build})', '', f'sent: {day}', f"platforms: {' '.join(platforms)}"]
    if note:
        message.append(f"note: {' '.join(note.split())}")
    git(root, 'tag', '-a', tag, '-m', '\n'.join(message), sha)
    return tag


# MARK: May this checkout be sent?

def green_build_for(root, green, paths):
    """The newest green build whose app inputs are HEAD's (as land.sh finds one to reuse), or None."""
    green = Path(green)
    if not green.is_dir():
        return None
    folders = [p for p in green.iterdir() if p.is_dir() and re.fullmatch(r'[0-9a-f]{40}', p.name)]
    for folder in sorted(folders, key=lambda p: p.stat().st_mtime, reverse=True):
        if commit_of(root, folder.name) and git_ok(root, 'diff', '--quiet', folder.name, 'HEAD', '--', *paths):
            return folder.name
    return None


# The two scripts that decide what text ships inside the public apps (the free library and the BSB's
# chapters). They aren't built into the apps, so no gate covers them, but a send with either changed
# and uncommitted would ship text no commit holds.
SHIPPED_TEXT = ('scripts/public_library.py', 'scripts/public_book_edits.py', 'scripts/bsb_chapters.py')
# Each check's short name, as the send's tag keeps it when --anyway went past it.
CHECKS = {'github': "GitHub couldn't be reached", 'main': 'not on main', 'uncommitted': 'uncommitted changes',
          'gate': 'no build that passed the gate'}


def preflight(root=ROOT, green=None, fetch=True):
    """The checks before a send. Returns (problems, found): problems are (check, sentence) pairs, the
    check one of CHECKS' keys; found is what was right. No problems means this checkout may be sent.
    The sentences are for a person, so they say "this checkout" and "main on GitHub", not HEAD and
    origin/main."""
    problems, found = [], []
    if fetch and not git_ok(root, 'fetch', '-q', 'origin'):
        problems.append(('github', "GitHub couldn't be reached, so where main is now isn't known"))
    head = commit_of(root, 'HEAD')
    main = commit_of(root, 'origin/main')
    if not head:
        return [('main', 'this checkout has no commits')], found
    if not main:
        problems.append(('main', "this folder doesn't know main on GitHub, so there is nothing to compare with"))
    elif not git_ok(root, 'merge-base', '--is-ancestor', head, main):
        problems.append(('main', f"this checkout ({head[:8]}) holds work that isn't on main on GitHub: land it first"))
    else:
        found.append(f'this checkout ({head[:8]}) is main on GitHub' if head == main
                     else f'this checkout ({head[:8]}) is on main, behind main on GitHub ({main[:8]})')
    paths = app_paths(root, 'HEAD')
    dirty = git(root, 'status', '--porcelain', '--', *paths, *SHIPPED_TEXT).splitlines()
    if dirty:
        dirty_names = [re.sub(r'^\s*\S+\s+', '', line) for line in dirty]  # " M a", "?? b": the name
        problems.append(('uncommitted', f"{_count(len(dirty), 'file')} with uncommitted changes in what the apps and their "
                                        f"text are built from ({_some(dirty_names, 3)}): "
                                        "what is built wouldn't be any commit"))
    else:
        found.append('nothing the apps or their text are built from has uncommitted changes')
    green = Path(green or os.environ.get('WOL_GREEN') or main_checkout(root) / '.local' / 'green')
    build = green_build_for(root, green, paths)
    if build:
        found.append(f'a build that passed the gate ({build[:8]}) was made from the same files the apps are built from')
    else:
        problems.append(('gate', 'no build that passed the gate was made from what the apps are built from here '
                                 f'(looked in {green}): bash native/tools/land.sh --main'))
    return problems, found


# MARK: What a person still does

def left_for_a_person(root, version, build, platforms=('ios', 'mac'), notes_path=NOTES_OUT):
    """The numbered steps left in App Store Connect after an upload."""
    others = [s for s in sends(root) if (s.version, s.build) != (version, build)]
    first = [p for p in platforms if not any(s.version == version and p in s.platforms for s in others)]
    names = _platform_words(platforms)
    steps = [
        f'Open appstoreconnect.apple.com › Apps › {APP_NAME} › TestFlight. Build {version} ({build}) shows under '
        f"{' and '.join('iOS' if p == 'ios' else 'macOS' for p in platforms)} once Apple has processed it (a few minutes; "
        'the page says Processing until then). The Internal group gets it by itself.',
        f'In the left column, External Testing › {GROUP}. If the build is already listed there, the group is on '
        f'automatic distribution: skip to step 3. If not: Builds › + › tick {version} ({build}) › Next. '
        f'Do it for each platform sent ({names}). Leave "Sign-in required" unticked: the app has no account.',
        'Paste What to Test into the box that step shows (it is on the clipboard, and in '
        f'{notes_path}). For a build already in the group: the build\'s row › Test Details › What to Test. '
        'Read it once first: it is made from decision titles and goes to testers as it is.',
    ]
    if first:
        steps.append(f"This is {version}'s first build for {_platform_words(first)}, so adding it to {GROUP} sends it to "
                     'Beta App Review by itself: about a day, and testers get it when Apple approves. Only one build of '
                     'a version and platform can wait in review at a time.')
    else:
        steps.append(f'{version} has been through Beta App Review already, so this build should reach {GROUP} without '
                     'another review. If the group shows Waiting for Review, Apple chose to look again: nothing to do.')
    steps.append('Nothing else. Testers on automatic updates get it without doing anything; the public link stays as it is.')
    return '\n'.join(f'{n}. {step}' for n, step in enumerate(steps, 1))


# MARK: The command line

def main(argv=None):
    parser = argparse.ArgumentParser(description='TestFlight: how far behind, What to Test, and the record of each send.')
    parser.add_argument('--repo', default=str(ROOT), help=argparse.SUPPRESS)
    sub = parser.add_subparsers(dest='command', required=True)
    s = sub.add_parser('status', help='the last build sent and how far main is ahead')
    s.add_argument('--short', action='store_true', help='one line, for land.sh')
    s.add_argument('--ref', help="the commit that stands for main (default origin/main)")
    s.add_argument('--today', help=argparse.SUPPRESS)
    n = sub.add_parser('notes', help='the "What to Test" text')
    n.add_argument('--since', help='start from this commit, not the last send')
    n.add_argument('--ref', help='the commit being sent (default origin/main)')
    n.add_argument('--version', help="the version being sent (default: the project's)")
    n.add_argument('--out', help=f'where to write it (default {NOTES_OUT})')
    t = sub.add_parser('sent', help='tag the commit that was sent')
    t.add_argument('version')
    t.add_argument('build')
    t.add_argument('--commit', default='HEAD')
    t.add_argument('--platforms', nargs='+', choices=['ios', 'mac'], default=['ios', 'mac'])
    t.add_argument('--date', help='the day it was uploaded, YYYY-MM-DD (default: from the build number, else today)')
    t.add_argument('--note', default='', help='a line kept in the tag')
    p = sub.add_parser('preflight', help='the checks before a send: may this checkout be sent?')
    p.add_argument('--green', help='the folder of green builds (default: the main checkout\'s .local/green)')
    p.add_argument('--no-fetch', action='store_true')
    p.add_argument('--failed-to', help='write the name of each failed check to this file, one a line')
    f = sub.add_parser('fields', help="each kind of record's stored fields, as Model.field lines")
    f.add_argument('--ref', help='read them at this commit (default: the checkout as it is)')
    f.add_argument('--new', action='store_true', help=f'only those not in {FIELDS_FILE}; exit 1 when there are any')
    w = sub.add_parser('left', help='what is left for a person in App Store Connect')
    w.add_argument('version')
    w.add_argument('build')
    w.add_argument('--platforms', nargs='+', choices=['ios', 'mac'], default=['ios', 'mac'])
    args = parser.parse_args(argv)
    root = Path(args.repo)

    if args.command == 'status':
        try:  # never a failure: land.sh prints this at every landing
            found = status(root, args.ref, _date(args.today) if args.today else None)
            print(short_line(found) if args.short else long_text(found))
        except Exception as error:  # noqa: BLE001
            print(f'TestFlight: status not known ({error})')
        return 0
    try:
        if args.command == 'notes':
            text, left_out = notes(root, args.since, args.ref, args.version)
            out = Path(args.out) if args.out else root / NOTES_OUT
            out.parent.mkdir(parents=True, exist_ok=True)
            out.write_text(text + '\n')
            print(text)
            for number, why in left_out:
                print(f'left out: decision {number} ({why})', file=sys.stderr)
            print(f'{len(text)} of {NOTES_CAP} characters, written to {out}', file=sys.stderr)
        elif args.command == 'sent':
            day = _date(args.date) if args.date else None
            if args.date and not day:
                raise Problem(f'not a date: {args.date} (YYYY-MM-DD)')
            tag = record_sent(root, args.version, args.build, args.commit, tuple(args.platforms), day, args.note)
            print(f'tagged {git(root, "rev-list", "-n", "1", tag)[:8]} as {tag}')
            print(f'git push origin {tag}')
        elif args.command == 'preflight':
            problems, found = preflight(root, args.green, not args.no_fetch)
            for line in found:
                print(f'  ok: {line}')
            for _, line in problems:
                print(f'  NO: {line}')
            if args.failed_to:  # each failed check's short name, for the send's log and tag
                Path(args.failed_to).write_text(''.join(f'{CHECKS[check]}\n' for check, _ in problems))
            # 3: uncommitted changes are among them, which nothing passes on an upload.
            return 0 if not problems else 3 if any(check == 'uncommitted' for check, _ in problems) else 1
        elif args.command == 'fields':
            study = fields_at(root, args.ref)
            if study is None:
                raise Problem("the study's kinds of record couldn't be read (native/WordsOfLife/Model/Models.swift)")
            if args.new:
                deployed = deployed_fields(root, args.ref) or set()
                study = [line for line in study if line not in deployed]
            for line in study:
                print(line)
            return 1 if args.new and study else 0
        elif args.command == 'left':
            print(left_for_a_person(root, args.version, args.build, tuple(args.platforms)))
    except Problem as error:
        print(str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
