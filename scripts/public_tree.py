#!/usr/bin/env python3
"""Build, scan, check and publish the public tree of Words of Life (lane public-tree).

The private repository stays the place work lands. This script makes the public tree, the copy other people may
see: the tracked files of one commit, without what is private (docs/open-source.md).

    python3 scripts/public_tree.py build <out-dir> [--ref HEAD]
    python3 scripts/public_tree.py scan <dir> [--allow-unchecked] [--no-library]
    python3 scripts/public_tree.py check <dir> [--build]
    python3 scripts/public_tree.py publish --remote <git url or path> [--ref origin/main] [--push]

`build` reads git's tracked files at the ref (never the working folder, never `.local/`), leaves
out what `leave_out` names, applies the `rewrite` rules, refuses a binary file the `binary_allow`
list doesn't name, and adds LICENSE, NOTICE, CONTRIBUTING.md and a public head on README.md. `scan` fails when the tree holds a forbidden pattern, an 8-word run of a
restricted Bible, or a sampled 12-word run of restricted library text; it names the file, the line and the
rule, never the words. `check` is the scan, then that the tree stands alone (Python compiles, a few
tests pass, XcodeGen makes the project; `--build` compiles the public apps unsigned). `publish`
always builds, scans and checks, refuses on any finding, then adds the tree as one commit to a
clone of the public repository; it pushes only with `--push`. Pushing reaches other people, so
`--push` is given only on the author's yes for that publish.

The rules are in scripts/public_tree_rules.json; the rules that would themselves give something away
(names, identifiers, the forbidden list) are in the file its `private_rules` names, which is never
part of the public tree. Standard library only.
"""
from __future__ import annotations

import argparse
import array
import contextlib
import fnmatch
import hashlib
import importlib.util
import io
import json
import os
import re
import shutil
import signal
import sqlite3
import stat
import subprocess
import sys
import tarfile
import tempfile
import time
import zlib
from bisect import bisect_left
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RULES_PATH = 'scripts/public_tree_rules.json'
MARKER = 'PUBLIC_TREE.json'      # written at the top of every tree this script builds
ADDED = ('LICENSE', 'NOTICE', 'CONTRIBUTING.md', MARKER)
RUN = 8                          # words in a run of a restricted Bible
LONG_RUN = 12                    # words in a sampled run of a restricted work: shorter ones are common phrases
BUILD_LOCK = '/tmp/wol-xcodebuild.lock'


# ---------------------------------------------------------------- rules

@dataclass
class LeaveOut:
    rule: str
    why: str
    paths: list[str]


@dataclass
class Rewrite:
    rule: str
    regex: re.Pattern
    replace: str
    only: list[str]
    skip: list[str]
    sentence_case: bool


@dataclass
class Forbidden:
    rule: str
    regex: re.Pattern


@dataclass
class Rules:
    public: dict
    private_path: str
    has_private: bool
    leave_out: list[LeaveOut] = field(default_factory=list)
    rewrite: list[Rewrite] = field(default_factory=list)
    forbidden: list[Forbidden] = field(default_factory=list)

    def left_out_by(self, path: str) -> LeaveOut | None:
        for entry in self.leave_out:
            if any(matches(path, p) for p in entry.paths):
                return entry
        return None


def matches(path: str, pattern: str) -> bool:
    """`dir/` is everything under it; anything else is a glob over the whole path (`*` crosses `/`)."""
    if pattern.endswith('/'):
        return path.startswith(pattern)
    return fnmatch.fnmatchcase(path, pattern)


def flags_of(text: str | None) -> int:
    value = 0
    for letter in text or '':
        value |= {'i': re.IGNORECASE, 'm': re.MULTILINE, 's': re.DOTALL}[letter]
    return value


def read_rules(public: dict, private: dict | None) -> Rules:
    rules = Rules(public=public, private_path=public.get('private_rules', ''), has_private=private is not None)
    # The private rules go first: they turn the identifiers into placeholders the public ones may name.
    for source in ([private] if private else []) + [public]:
        for entry in source.get('leave_out', []):
            rules.leave_out.append(LeaveOut(entry['rule'], entry.get('why', ''), list(entry['paths'])))
        for entry in source.get('rewrite', []):
            rules.rewrite.append(Rewrite(entry['rule'], re.compile(entry['pattern'], flags_of(entry.get('flags'))),
                                         entry['replace'], list(entry.get('only', [])), list(entry.get('skip', [])),
                                         bool(entry.get('sentence_case'))))
        for entry in source.get('forbidden', []):
            rules.forbidden.append(Forbidden(entry['rule'], re.compile(entry['pattern'], flags_of(entry.get('flags')))))
    if rules.private_path:
        rules.leave_out.insert(0, LeaveOut('private-rules', 'the private list itself', [rules.private_path]))
    return rules


IDENTITY_PATH = 'native/Identity.xcconfig'
IDENTITY_NAME = re.compile(r'%(WOL_[A-Z0-9_]+)%')


def identity_values(root: Path) -> dict:
    """The owner's identifiers, from the repository's one identity file (docs/identity.md)."""
    spec = importlib.util.spec_from_file_location('wol_identity_reader', Path(__file__).resolve().parent.parent / 'server' / 'identity.py')
    reader = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(reader)
    return reader.read(root / IDENTITY_PATH)


def with_identity(private: dict, root: Path) -> dict:
    """The private rules with each %WOL_NAME% in a pattern filled from the identity file: the team id and
    the device ids are written once, there, and the rules only name them."""
    values = None

    def filled(pattern: str) -> str:
        nonlocal values
        if not IDENTITY_NAME.search(pattern):
            return pattern
        if values is None:
            try:
                values = identity_values(root)
            except (OSError, ValueError) as problem:
                raise SystemExit(f"the private rules name the owner's identifiers and {IDENTITY_PATH} can't be read: {problem}")
        missing = [name for name in IDENTITY_NAME.findall(pattern) if name not in values]
        if missing:
            raise SystemExit(f"the private rules name {', '.join(missing)}, which {IDENTITY_PATH} doesn't set")
        return IDENTITY_NAME.sub(lambda name: re.escape(values[name.group(1)]), pattern)

    return {key: ([dict(entry, pattern=filled(entry['pattern'])) if isinstance(entry, dict) and 'pattern' in entry else entry
                   for entry in value] if isinstance(value, list) else value)
            for key, value in private.items()}


def load_rules(root: Path) -> Rules:
    """The rules of the repository at `root`, from its working folder: they are tools, not content."""
    public = json.loads((root / RULES_PATH).read_text(encoding='utf-8'))
    private_file = root / public.get('private_rules', '')
    private = json.loads(private_file.read_text(encoding='utf-8')) if public.get('private_rules') and private_file.is_file() else None
    return read_rules(public, with_identity(private, root) if private else private)


# ---------------------------------------------------------------- git

def git(root: Path, *args: str, env: dict | None = None) -> str:
    done = subprocess.run(['git', '-C', str(root), *args], capture_output=True, text=True, env=env)
    if done.returncode:
        raise SystemExit(f'git {args[0]} failed: {done.stderr.strip()[:400]}')
    return done.stdout


def tracked_files(root: Path, sha: str):
    """Every tracked file at the commit, as (path, mode, bytes or None, link target or None)."""
    proc = subprocess.Popen(['git', '-C', str(root), 'archive', '--format=tar', sha], stdout=subprocess.PIPE)
    try:
        with tarfile.open(fileobj=proc.stdout, mode='r|') as tar:
            for member in tar:
                if member.isfile():
                    yield member.name, member.mode, tar.extractfile(member).read(), None
                elif member.issym():
                    yield member.name, member.mode, None, member.linkname
    finally:
        proc.stdout.close()
        code = proc.wait()
    if code:
        raise SystemExit('git archive failed')


# ---------------------------------------------------------------- rewriting

OPENERS = '("“‘\'*_[`'
LINE_MARKERS = re.compile(r'[ \t]*(?:(?:///?|#+|[-*>|]|\d+[.)])[ \t]*)*$')


def sentence_start(text: str, pos: int) -> bool:
    """Whether the word at `pos` opens a sentence, a list item, a heading or a table cell."""
    if pos and text[pos - 1] in '"“' and (pos == 1 or text[pos - 2] in ' \t\n(=,:[{'):
        return True                     # the first word of a quoted string or a quotation
    i = pos
    while i > 0 and text[i - 1] in OPENERS:
        i -= 1
    j = i
    while j > 0 and text[j - 1] in ' \t':
        j -= 1
    if j == 0:
        return True
    before = text[j - 1]
    if before in '.!?|':
        return True
    line_from = text.rfind('\n', 0, i) + 1
    if not LINE_MARKERS.fullmatch(text, line_from, i):
        return False
    if text[line_from:i].strip():      # a list item, a heading or a comment marker of its own
        marker = text[line_from:i].strip()
        if marker not in ('//', '///', '#') or line_from == 0:
            return True
    if line_from == 0:
        return True
    previous = text[text.rfind('\n', 0, line_from - 1) + 1:line_from - 1].strip()
    previous = previous.rstrip('*_"”’\')')
    return not previous or previous[-1] in '.!?:' or previous in ('//', '///', '#', '/*', '"""', "'''")


def apply_rewrites(rules: Rules, path: str, text: str, counts: dict[str, list[int]] | None = None) -> str:
    seen: set[str] = set()                # a rule may be several patterns: a file counts once for it
    for rule in rules.rewrite:
        if rule.only and not any(matches(path, p) for p in rule.only):
            continue
        if any(matches(path, p) for p in rule.skip):
            continue
        if rule.sentence_case:
            source = text

            def swap(match: re.Match, source=source, rule=rule) -> str:
                new = match.expand(rule.replace)
                return new[:1].upper() + new[1:] if new and sentence_start(source, match.start()) else new
            text, n = rule.regex.subn(swap, text)
        else:
            text, n = rule.regex.subn(rule.replace, text)
        if n and counts is not None:
            tally = counts.setdefault(rule.rule, [0, 0])
            tally[0] += rule.rule not in seen
            tally[1] += n
            seen.add(rule.rule)
    return text


# ---------------------------------------------------------------- what the tree gains

MIT = '''MIT License

{copyright}

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
'''

README_HEAD = '''# Words of Life

A Bible study app for the Mac, iPad and iPhone, written in SwiftUI and SwiftData: read, mark,
take typed and handwritten notes on the page, follow cross references, look up a Greek or Hebrew
word, pray through a list, and read a library of commentaries, dictionaries and books beside the
text. It began as one person's own study tool and is published so others can use it, read it and
change it.

This repository is the public tree of the author's working repository: a copy made from one of
its commits, added here as one new commit each time the author publishes (`{marker}` names the
commit it came from). What is personal to the author's own build is left out of the public tree,
so some files point at folders that are not here (`docs/lanes/`, `docs/verification/`,
`.claude/`). docs/open-source.md says how the public tree is made.

## What you can build

The **public edition**: the targets `WordsOfLifePublic` (iPad and iPhone) and `WordsOfLifePublicMac`
in `native/project.yml`. Its study text is the Berean Standard Bible, which is in the public
domain, and its library holds only works that are free to share. The other targets are the
author's own build, whose study text and several of whose books are licensed to him alone; they
are here because the two editions are one code base, and they will not run usefully without his
data.

1. Install Xcode and XcodeGen (`brew install xcodegen`).
2. Fetch the three things git does not hold, each checked by SHA-256, before the next step:
   - `bash native/tools/fetch-llama.sh`: llama.cpp's framework (search by meaning, about 290 MB);
   - `bash native/tools/fetch-phonon.sh`: the voice that reads aloud (about 150 MB);
   - `python3 scripts/fetch_library.py`: the library and the Bible's text (below).
3. `cd native && xcodegen generate`, then open `WordsOfLife.xcodeproj` and run `WordsOfLifePublic`
   in a simulator, or `WordsOfLifePublicMac`.

The library is in step 2: without it the app still builds and opens, but with nothing to read.

## The library

`scripts/fetch_library.py` downloads every Bible, commentary, dictionary, sermon and book the
public edition carries: about 950 MB to download and 2.5 GB on disk, each file checked by SHA-256.
They are SQLite files, so other programs can read them too. docs/library.md lists every work with
its author, where its text came from and its terms.

- Everything in it may be shared for free. Much of it is in the public domain in the United
  States; other countries' terms can be longer, so check your own.
- **Some of it may not be sold**: works under a non-commercial Creative Commons licence, and old
  books whose typed or scanned text came from a site that asks this. Each work's line says so.
- Think something is in there that should not be? Open an issue and it will be looked at.

`scripts/public_library.py` holds the rule for what goes in, and made these files from the
author's own copy of the sources (README sections below and docs/architecture.md name each).

## Your own team and bundle prefix

The public tree carries placeholders where the author's identifiers were: the bundle prefix is
`com.example`, the development team is empty, and the iCloud containers are
`iCloud.com.example.…`.

- To run on a device, set `DEVELOPMENT_TEAM` and `bundleIdPrefix` (and each
  `PRODUCT_BUNDLE_IDENTIFIER`) in `native/project.yml` to your own, then `xcodegen generate` again.
- **iCloud sync is off until you set your own container.** Create a container in your developer
  account, put its name where `iCloud.com.example.WordsOfLife.Public` stands in
  `native/project.yml`, and deploy the schema (`shared/public-cloudkit-models.txt` lists the
  models). Without that the app keeps its study on the device only.
- A simulator build needs none of this: `CODE_SIGNING_ALLOWED=NO` builds it unsigned.

## Licence

The code is under the MIT licence (LICENSE). The books, commentaries and translations are not:
each keeps its own terms, listed in docs/library.md; `native/Packages/Phonon` carries its
own licence files. Scripture in the public edition is from the Berean Standard Bible. NOTICE names
the third-party pieces the public edition uses and their terms.

CONTRIBUTING.md says how to send a change.

---

# The handbook

What follows is the working handbook, written for the author's own build. It describes more than
the public edition carries.

'''

CONTRIBUTING = '''# Contributing to Words of Life

Thank you for looking. This is a small project with one owner, who decides what the app does and
what it leaves out; a short note before a large change saves both of us time.

## Where changes go

This repository is the public tree of the author's working repository, made by `scripts/public_tree.py`
(docs/open-source.md). A change that is accepted is applied there and comes back here in the next
sync, so your commit will not appear in this history under its own hash; the sync's message names
what landed.

## Before you send a change

- Build the public edition (README.md, "What you can build") and try the change on the Mac and in
  an iPad simulator. Both matter: the app is used on both.
- Run `python3 scripts/public_tree.py check .`: that every Python file compiles, a short list of
  tests, and that XcodeGen makes the project (the scan it would run first needs a list this public tree
  does not carry, and it says so). The whole suite is
  `python3 -m unittest discover -s tests -p 'test_*.py'`; a few of its tests look for reference
  files you may not have.
- Read AGENTS.md and ARCHITECTURE.md for the rules the code keeps. The ones that matter most:
  everything a person writes, draws or marks is kept in the synced study and never deleted for
  good; new models and fields must be safe for CloudKit; a fix comes with a test that failed
  before it.

## What not to send

- Text of a Bible translation, a commentary or a book that is not free to share. Tests use
  made-up words or the Berean Standard Bible.
- Personal data of any kind: names, notes, device identifiers, account identifiers.
- Your own bundle identifiers or team ID in `native/project.yml`. Keep the placeholders.

## Licence of contributions

By sending a change you agree that it is offered under the MIT licence in LICENSE.
'''

# The third-party pieces the public edition uses, in the words the repository already gives them
# (native/Packages/*/Package.swift, native/tools/fetch-*.sh, decision 235, scripts/bsb_chapters.py,
# server/tske.py). docs/lanes/public-tree.md lists what is still to confirm before publishing.
NOTICE = '''Words of Life: third-party notices

The code in this repository is under the MIT licence (LICENSE). The public edition also uses these,
each under its own terms:

- llama.cpp (github.com/ggml-org/llama.cpp), for search by meaning. Its prebuilt framework is
  fetched by native/tools/fetch-llama.sh and is not held in this repository. MIT, Copyright (c)
  2023-2026 The ggml authors.
- Source Serif 4, a typeface the app can set the text in (native/WordsOfLife/Fonts), Copyright
  2014 - 2023 Adobe, with Reserved Font Name 'Source': SIL Open Font License 1.1
  (native/WordsOfLife/Fonts/SourceSerif4-LICENSE.md).
- PhononTTS, the Swift wrapper in native/Packages/Phonon/Sources (Gradium's, from xn-ptts v0.8.0,
  copied unchanged): MIT or Apache-2.0, at your choice (native/Packages/Phonon/LICENSE-MIT and
  LICENSE-APACHE). Its compiled core and the Core ML model of Phonon 31m, the voice that reads
  aloud (voice Easton, Apache-2.0), are fetched by native/tools/fetch-phonon.sh from that release
  and are not held in this repository.
- The Berean Standard Bible (berean.bible), the public edition's study text: in the public domain
  since 2023. Its text is not held in this repository; scripts/fetch_library.py brings it.
- The Treasury of Scripture Knowledge, Enhanced, for cross references. Its data is not held in
  this repository; server/tske.py reads it. Its notice:

  The Treasury of Scripture Knowledge, Enhanced, v1.5. Copyright 2010–2014, Timothy S. Morton
  (www.BibleAnalyzer.com). All Rights Reserved. The original Treasury of Scripture Knowledge is in
  the public domain. This greatly enhanced and expanded edition is protected by a derivative
  copyright to ensure its free and open distribution: it may be used in any way so long as it is
  freely provided, with any additions or improvements, in an open and easily accessible format,
  with this notice. From the MySword module (theWord edition by Jon Graef)

The library's other works are attached to this repository's releases, not held in it, and keep
their own terms: docs/library.md lists each with its credit. Some may not be sold.
'''


# ---------------------------------------------------------------- build

def safe_out(out: Path, root: Path) -> Path:
    """The folder a tree may be written into: outside the repository's tracked files and outside the
    places private data lives, and either empty or one this script made."""
    out = out.expanduser().resolve()
    root = root.resolve()
    home = Path.home().resolve()
    if out in (root, home, Path('/')) or out in root.parents or out in home.parents:
        raise SystemExit(f'refusing to write the tree into {out}')
    if root in out.parents and (root / '.local') not in (out, *out.parents):
        raise SystemExit(f'refusing to write the tree inside the repository ({out}); use a folder outside it or under .local/')
    for place in (home / 'Library' / 'Application Support' / 'Words of Life', home / '40 Notes 3.0 (obsidian)',
                  home / 'Downloads' / 'Words of Life data'):
        place = place.resolve()
        if out == place or place in out.parents or out in place.parents:
            raise SystemExit(f'refusing to write the tree into {out}: it overlaps private data')
    if out.exists() and any(out.iterdir()) and not (out / MARKER).exists():
        raise SystemExit(f'refusing to clear {out}: it holds files this script did not write (no {MARKER})')
    return out


class Report(dict):
    """What a build did. Nothing in it may be private text: `sealed` checks every string."""

    def sealed(self, rules: Rules) -> 'Report':
        text = json.dumps(self, ensure_ascii=False)
        for rule in rules.forbidden:
            if rule.regex.search(text):
                raise SystemExit(f'the report itself holds private text (rule {rule.rule}); nothing was written')
        return self


def shown(path: str, rules: Rules) -> str:
    """A path as a report or a finding may print it: a name that holds private text is withheld."""
    if any(rule.regex.search(path) for rule in rules.forbidden):
        parts = path.split('/')
        kept = []
        for part in parts[:-1]:
            if any(rule.regex.search(part) for rule in rules.forbidden):
                break
            kept.append(part)
        return '/'.join(kept + ['<name withheld>'])
    return path


def build(root: Path, out: Path, ref: str = 'HEAD', rules: Rules | None = None) -> Report:
    rules = rules or load_rules(root)
    out = safe_out(out, root)
    sha, subject = git(root, 'log', '-1', '--format=%H%n%s', ref).split('\n')[:2]
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    left: dict[str, list[str]] = {}
    rewritten: dict[str, list[int]] = {}
    files_in = kept = changed_files = 0
    binary_allow = set((rules.public.get('binary_allow') or {}).get('paths', []))
    unlisted: list[str] = []
    for path, mode, data, link in tracked_files(root, sha):
        files_in += 1
        entry = rules.left_out_by(path)
        if entry:
            left.setdefault(entry.rule, []).append(path)
            continue
        target = out / path
        target.parent.mkdir(parents=True, exist_ok=True)
        if link is not None:
            if link.startswith('/') or '..' in Path(link).parts and not (target.parent / link).resolve().is_relative_to(out):
                left.setdefault('link-outside-the-tree', []).append(path)
                continue
            os.symlink(link, target)
            kept += 1
            continue
        try:
            text = data.decode('utf-8')
        except UnicodeDecodeError:
            text = None
            if path not in binary_allow:      # the scan can't read every string a binary holds
                unlisted.append(shown(path, rules))
        if text is not None:
            before = text
            text = apply_rewrites(rules, path, text, rewritten)
            if path == 'README.md':
                text = README_HEAD.format(marker=MARKER) + text
            if text != before:
                changed_files += 1
            data = text.encode('utf-8')
        target.write_bytes(data)
        if mode & stat.S_IXUSR:
            target.chmod(0o755)
        kept += 1
    if unlisted:
        shutil.rmtree(out)
        raise SystemExit('refusing to make the public tree: binary files not on the binary_allow list '
                         f'({RULES_PATH}): ' + ', '.join(sorted(unlisted)) +
                         '. Look at each one (the scan cannot read every string a binary holds), then add it '
                         'by its exact path, or leave it out by a rule.')
    licence = rules.public.get('licence', {})
    copyright_line = licence.get('copyright', 'Copyright (c) 2026 the Words of Life authors')
    (out / 'LICENSE').write_text(MIT.format(copyright=copyright_line), encoding='utf-8')
    (out / 'NOTICE').write_text(NOTICE, encoding='utf-8')
    (out / 'CONTRIBUTING.md').write_text(CONTRIBUTING, encoding='utf-8')
    if not (out / 'README.md').exists():
        (out / 'README.md').write_text(README_HEAD.format(marker=MARKER).split('\n---\n')[0], encoding='utf-8')
    whys = {entry.rule: entry.why for entry in rules.leave_out}
    report = Report({
        'source': {'ref': ref, 'commit': sha},
        'files_in': files_in,
        'files_kept': kept,
        'files_left_out': sum(len(v) for v in left.values()),
        'files_rewritten': changed_files,
        'files_added': list(ADDED),
        'left_out': {rule: {'why': whys.get(rule, ''), 'files': len(paths),
                            'paths': sorted({shown(p, rules) for p in paths})}
                     for rule, paths in sorted(left.items())},
        'rewritten': {rule: {'files': n[0], 'changes': n[1]} for rule, n in sorted(rewritten.items())},
        'private_rules': 'applied' if rules.has_private else 'MISSING: only the public rules were applied',
    }).sealed(rules)
    (out / MARKER).write_text(json.dumps({
        'about': 'This tree was made by scripts/public_tree.py from the commit below (docs/open-source.md).',
        'source_commit': sha, 'files': kept + len(ADDED)}, indent=1) + '\n', encoding='utf-8')
    report['subject'] = public_subject(rules, subject)
    return report


def public_subject(rules: Rules, subject: str) -> str:
    """A commit's subject as the public history may carry it, or nothing when it can't be made clean."""
    text = apply_rewrites(rules, '', subject).strip()
    if any(rule.regex.search(text) for rule in rules.forbidden):
        return ''
    return text


def print_report(report: Report) -> None:
    print(f"from {report['source']['commit'][:12]} ({report['source']['ref']}): {report['files_in']} files in, "
          f"{report['files_left_out']} left out, {report['files_kept']} kept ({report['files_rewritten']} rewritten), "
          f"{len(report['files_added'])} added")
    for rule, entry in report['left_out'].items():
        print(f"  left out: {rule}: {entry['files']} files ({entry['why']})")
    for rule, entry in report['rewritten'].items():
        print(f"  rewritten: {rule}: {entry['changes']} changes in {entry['files']} files")
    if report['private_rules'] != 'applied':
        print('  ' + report['private_rules'])


# ---------------------------------------------------------------- restricted text, as hashes

WORDS = re.compile(r'[a-z]+')
EVERY_RUN = re.compile(r'(?=\b((?:[a-z]+ ){%d}[a-z]+)\b)' % (RUN - 1))
# A sample: only runs that open on a word beginning with one of these letters (about one word in
# nine). Both sides take the same sample, so a copied passage is found wherever it holds such a word.
SAMPLED_RUN = re.compile(r'(?=\b([wj][a-z]* (?:[a-z]+ ){%d}[a-z]+)\b)' % (LONG_RUN - 2))


def plain_words(text: str) -> str:
    """Lower-case words with one space between: what a run is counted in."""
    text = text.lower().replace('’', '').replace("'", '').replace('\\n', ' ').replace('\\t', ' ')
    return ' '.join(WORDS.findall(text))


def run_hash(run: str) -> int:
    return int.from_bytes(hashlib.blake2b(run.encode('ascii'), digest_size=8).digest(), 'big')


def hashes_of(texts, pattern: re.Pattern) -> array.array:
    found = set()
    for text in texts:
        for match in pattern.finditer(plain_words(text)):
            found.add(run_hash(match.group(1)))
    return array.array('Q', sorted(found))


def cache_dir() -> Path:
    return Path(os.environ.get('WOL_PUBLIC_TREE_CACHE') or Path.home() / 'Library' / 'Caches' / 'words-of-life-public-tree')


def cached(name: str, files: list[Path], make, fresh_only: bool = False, extra: str = '') -> array.array | None:
    """The hashes of one source: a file of 8-byte hashes in the caches folder, named for the size
    and time of the files it was made from. Never text."""
    stamp = '|'.join(f'{f}|{f.stat().st_size}|{f.stat().st_mtime_ns}' for f in files)
    key = hashlib.blake2b(f'{stamp}|run{RUN}-{LONG_RUN}|{extra}|v5'.encode(), digest_size=8).hexdigest()
    folder = cache_dir()
    path = folder / f'{re.sub(r"[^A-Za-z0-9]+", "-", name)}-{key}.u64'
    values = array.array('Q')
    if path.exists():
        values.frombytes(path.read_bytes())
        return values
    if fresh_only:
        return None
    values = make()
    try:
        folder.mkdir(parents=True, exist_ok=True)
        stale = re.compile(re.escape(path.name.rsplit('-', 1)[0]) + r'-[0-9a-f]{16}\.u64')
        for old in folder.iterdir():
            if stale.fullmatch(old.name):
                old.unlink()
        temporary = path.with_suffix('.tmp')
        temporary.write_bytes(values.tobytes())
        temporary.replace(path)
    except OSError:
        pass
    return values


@contextlib.contextmanager
def read_only(path: Path):
    """The database, opened so that nothing can be written to it, and closed after."""
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        yield db
    finally:
        db.close()


def strings_in(value) -> str:
    if isinstance(value, str):
        return value
    if isinstance(value, dict):
        return ' '.join(strings_in(v) for v in value.values())
    if isinstance(value, list):
        return ' '.join(strings_in(v) for v in value)
    return ''


def bible_texts(source: dict):
    """One Bible's text, a chapter at a time, so a run may cross from verse to verse."""
    path = Path(source['path']).expanduser()
    if source['kind'] == 'verses-json':        # {"Genesis 1:1": "…", …}, in order
        verses = json.loads(path.read_text(encoding='utf-8'))
        chapter, parts = None, []
        for ref, text in verses.items():
            here = ref.rsplit(':', 1)[0]
            if here != chapter and parts:
                yield ' '.join(parts)
                parts = []
            chapter = here
            parts.append(text)
        if parts:
            yield ' '.join(parts)
    elif source['kind'] == 'library-bible':    # library.sqlite3's bible table, one translation
        with read_only(path) as db:
            chapter, parts = None, []
            for book, number, text in db.execute('SELECT book, chapter, text FROM bible WHERE source=? ORDER BY book, chapter, verse',
                                                 (source['source'],)):
                if (book, number) != chapter and parts:
                    yield ' '.join(parts)
                    parts = []
                chapter = (book, number)
                parts.append(text or '')
            if parts:
                yield ' '.join(parts)
    else:
        raise SystemExit(f"unknown kind of source: {source['kind']}")


def library_classifier(root: Path):
    """scripts/public_library.py's own decisions, so one place says which works are free. Loaded
    by its path (the repository's own, else the one beside this script), never by name."""
    for base in (root, ROOT):
        path = Path(base) / 'scripts' / 'public_library.py'
        if path.is_file():
            if str(path) not in CLASSIFIERS:
                spec = importlib.util.spec_from_file_location('wol_public_library', path)
                module = importlib.util.module_from_spec(spec)
                sys.modules[spec.name] = module          # its dataclasses look their module up
                spec.loader.exec_module(module)
                CLASSIFIERS[str(path)] = module
            return CLASSIFIERS[str(path)]
    raise SystemExit('scripts/public_library.py is missing: it says which library works are free')


CLASSIFIERS: dict[str, object] = {}


def work_texts(source: dict, root: Path, free: bool = False):
    """The text of every work a free app may not carry (or, with `free`, of every work it may),
    from the library file or the books file. Titles are left out: a title is not the work."""
    path = Path(source['path']).expanduser()
    decide = library_classifier(root)
    with read_only(path) as db:
        tables = [r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE '%_fts%' "
                                           "AND name NOT LIKE 'sqlite_%'")]
        if source['kind'] == 'library-restricted':
            chosen = [sid for sid, licence in db.execute('SELECT id, licence FROM sources')
                      if decide.classify(sid, licence)[0] == free]
            for table in tables:
                columns = [r[1] for r in db.execute(f"PRAGMA table_info('{table}')")]
                texts = [c for c in columns if c in ('text', 'body', 'about', 'quote')]
                if table in ('sources', 'bible') or 'source' not in columns or not texts:
                    continue
                for sid in chosen:
                    for row in db.execute(f'SELECT {", ".join(texts)} FROM "{table}" WHERE source=?', (sid,)):
                        yield ' '.join(v for v in row if isinstance(v, str))
            if free and 'bible' in tables:
                for sid in chosen:
                    yield from bible_texts({'kind': 'library-bible', 'path': str(path), 'source': sid})
        elif source['kind'] == 'books-restricted':
            chosen = [bid for bid, licence in db.execute('SELECT id, licence FROM books')
                      if decide.book_classify(bid, licence or '')[0] == free]
            for bid in chosen:
                for (body,) in db.execute('SELECT body FROM sections WHERE book=?', (bid,)):
                    if body:
                        try:
                            yield strings_in(json.loads(zlib.decompress(body)))
                        except (zlib.error, ValueError, TypeError):
                            pass
        else:
            raise SystemExit(f"unknown kind of source: {source['kind']}")


def in_sorted(values: array.array, value: int) -> bool:
    i = bisect_left(values, value)
    return i < len(values) and values[i] == value


@dataclass
class Restricted:
    name: str
    sampled: bool
    hashes: array.array

    def holds(self, value: int) -> bool:
        return in_sorted(self.hashes, value)


def shared_runs(texts, pattern: re.Pattern, wanted: list[array.array]) -> set[int]:
    """The runs among `wanted` that free text also holds, word for word. Such a run is not the
    restricted work's own: the NASB and the ESV descend from the ASV, a commentary quotes the King
    James, and every Bible handbook lists the books of the Bible."""
    shared: set[int] = set()
    for text in texts:
        for match in pattern.finditer(plain_words(text)):
            value = run_hash(match.group(1))
            if any(in_sorted(values, value) for values in wanted):
                shared.add(value)
    return shared


def restricted_sources(rules: Rules, root: Path, library: str = 'yes') -> tuple[list[Restricted], list[str]]:
    """The hashed sources the scan checks against, and the names of those it could not read.
    `library`: 'yes' reads the library's works (minutes, the first time after the library changes),
    'cached' uses them only when their hashes are already kept, 'no' leaves them out."""
    found, unchecked = [], []
    open_config = rules.public.get('open_bibles') or {}
    open_path = Path(open_config['path']).expanduser() if open_config.get('path') else None
    groups: dict[bool, list[dict]] = {False: [], True: []}
    for source in rules.public.get('restricted_text', []):
        name, sampled = source['name'], source['kind'].endswith('-restricted')
        path = Path(source['path']).expanduser()
        if sampled and library == 'no':
            unchecked.append(f'{name} (left out by --no-library)')
        elif not path.is_file() or not path.stat().st_size:
            unchecked.append(f'{name} (its source is not on this machine)')
        else:
            groups[sampled].append(source)
    for sampled, sources in groups.items():
        if not sources:
            continue
        pattern = SAMPLED_RUN if sampled else EVERY_RUN
        # One key for the group: what is free is taken away from each, so each depends on all.
        files = sorted({Path(s['path']).expanduser() for s in sources} | ({open_path} if open_path and open_path.is_file() and not sampled else set()))
        extra = hashlib.blake2b(json.dumps(rules.public.get('common_text', [])).encode(), digest_size=4).hexdigest()
        ready = {s['name']: cached(s['name'], files, None, fresh_only=True, extra=extra) for s in sources}
        if any(v is None for v in ready.values()) and not (sampled and library == 'cached'):
            raw: dict[str, array.array] = {}
            for source in sources:
                try:
                    texts = work_texts(source, root) if sampled else bible_texts(source)
                    raw[source['name']] = hashes_of(texts, pattern)
                except (sqlite3.Error, ValueError, KeyError) as error:
                    unchecked.append(f"{source['name']} (could not be read: {type(error).__name__})")

            def free_texts():
                if sampled:
                    for source in sources:
                        yield from work_texts(source, root, free=True)
                elif open_path and open_path.is_file():
                    for name in open_config.get('sources', []):
                        yield from bible_texts({'kind': 'library-bible', 'path': str(open_path), 'source': name})
            shared = shared_runs(free_texts(), pattern, list(raw.values())) if raw else set()
            shared |= shared_runs(rules.public.get('common_text', []), pattern, list(raw.values())) if raw else set()
            for name, values in raw.items():
                ready[name] = cached(name, files, lambda values=values: array.array('Q', [v for v in values if v not in shared]), extra=extra)
        for source in sources:
            name, hashes = source['name'], ready.get(source['name'])
            if hashes is None:
                if sampled and library == 'cached':
                    unchecked.append(f'{name} (its hashes are not made yet: run `scan` once with --library yes)')
            elif not len(hashes):
                unchecked.append(f'{name} (its source holds no text)')
            else:
                found.append(Restricted(name, sampled, hashes))
    return found, unchecked


# ---------------------------------------------------------------- scan

@dataclass
class Finding:
    path: str
    line: int
    rule: str

    def __str__(self) -> str:
        return f'{self.path}:{self.line}: {self.rule}' if self.line else f'{self.path}: {self.rule}'


def line_of_word(text: str, index: int) -> int:
    """The line the word numbered `index` (as plain_words counts) stands on."""
    seen = 0
    for number, line in enumerate(text.split('\n'), 1):
        seen += len(WORDS.findall(plain_words(line)))
        if seen > index:
            return number
    return text.count('\n') + 1


def text_findings(text: str, sources: list[Restricted]) -> list[tuple[int, str, str]]:
    """(line, rule, source) for each restricted source the text holds a run of; one per run of hits."""
    if not sources:
        return []
    plain = plain_words(text)
    hits: list[tuple[int, str, str]] = []
    full = [s for s in sources if not s.sampled]
    sampled = [s for s in sources if s.sampled]
    for group, pattern in ((full, EVERY_RUN), (sampled, SAMPLED_RUN)):
        if not group:
            continue
        last: dict[str, int] = {}
        for match in pattern.finditer(plain):
            value = run_hash(match.group(1))
            for source in group:
                if source.holds(value):
                    index = plain.count(' ', 0, match.start())
                    if source.name in last and index - last[source.name] <= LONG_RUN:
                        last[source.name] = index
                        continue
                    last[source.name] = index
                    kind = f'a sampled run of {LONG_RUN} words' if source.sampled else f'a run of {RUN} words'
                    hits.append((line_of_word(text, index), f'{kind} from {source.name}', source.name))
    return hits


def tree_files(folder: Path):
    for directory, names, files in os.walk(folder):
        names[:] = sorted(n for n in names if not (directory == str(folder) and n == '.git'))
        for name in sorted(files):
            full = Path(directory) / name
            yield full.relative_to(folder).as_posix(), full


@dataclass
class Scan:
    findings: list[Finding]
    unchecked: list[str]
    allowed: list[str]


def scan(folder: Path, rules: Rules, root: Path, library: str = 'yes') -> Scan:
    """Every place the tree holds something it must not, and what could not be checked. A run of
    restricted text is let through only where `allow` names the file, the source and why (words
    older than the translation that happens to share them), for as many places as it says."""
    if not rules.has_private or not rules.forbidden:
        raise SystemExit(f'the scan needs the private list ({rules.private_path or "private_rules"}), and it is missing: '
                         'nothing can be called clean without it')
    sources, unchecked = restricted_sources(rules, root, library)
    findings: list[Finding] = []
    allowed: list[str] = []
    room = {(a['path'], a['source']): [int(a.get('places', 1)), a.get('why', '')] for a in rules.public.get('allow', [])}
    binary_allow = set((rules.public.get('binary_allow') or {}).get('paths', []))
    for path, full in tree_files(folder):
        name = shown(path, rules)
        entry = rules.left_out_by(path)
        if entry and path not in ADDED:
            findings.append(Finding(name, 0, f'left out by rule {entry.rule}, yet present'))
        for rule in rules.forbidden:
            if rule.regex.search(path):
                findings.append(Finding(name, 0, f'{rule.rule} (in the file name)'))
        if full.is_symlink():
            target = os.readlink(full)
            for rule in rules.forbidden:
                if rule.regex.search(target):
                    findings.append(Finding(name, 0, f'{rule.rule} (in the link)'))
            continue
        data = full.read_bytes()
        try:
            texts = [data.decode('utf-8')]
            binary = False
        except UnicodeDecodeError:
            # A binary is read as single bytes and, for the strings a store or an image keeps in
            # UTF-16, as UTF-16 both ways round from both byte offsets. Compressed streams stay
            # unread, which is why each binary is looked at and listed by path (binary_allow).
            texts = [data.decode('latin-1')] + [data[offset:].decode(codec, errors='ignore')
                                                for codec in ('utf-16-le', 'utf-16-be') for offset in (0, 1)]
            binary = True
            if path not in binary_allow and path not in ADDED:
                findings.append(Finding(name, 0, f'a binary file not on the binary_allow list ({RULES_PATH})'))
        seen: set[tuple[str, int]] = set()
        for text in texts:
            for rule in rules.forbidden:
                for match in rule.regex.finditer(text):
                    line = 0 if binary else text.count('\n', 0, match.start()) + 1
                    if (rule.rule, line) not in seen:
                        seen.add((rule.rule, line))
                        findings.append(Finding(name, line, rule.rule))
        # A binary file too: a store or a drawing can hold plain words.
        hit: set[tuple[int, str]] = set()
        for text in texts:
            for line, rule, source in text_findings(text, sources):
                line = 0 if binary else line
                if binary and (line, rule) in hit:
                    continue
                hit.add((line, rule))
                left = room.get((path, source))
                if left and left[0] > 0:
                    left[0] -= 1
                    allowed.append(f'{name}:{line}: {rule} ({left[1]})')
                else:
                    findings.append(Finding(name, line, rule))
    return Scan(findings, unchecked, allowed)


def print_scan(result: Scan, allow_unchecked: bool) -> int:
    findings, unchecked = result.findings, result.unchecked
    for finding in findings:
        print(f'FOUND {finding}')
    for line in result.allowed:
        print(f'allowed: {line}')
    for name in unchecked:
        print(f'not checked: {name}')
    if findings:
        rules = sorted({f.rule for f in findings})
        print(f'scan: FAILED, {len(findings)} findings in {len({f.path for f in findings})} files ({", ".join(rules)})')
        print('  fix: add the file to a leave_out rule or add a rewrite rule (scripts/public_tree_rules.json, or the '
              'private list when the rule would name something private); a test that quotes a restricted Bible '
              'goes under the leave_out rule for it. Never a weaker scan.')
        return 1
    if unchecked and not allow_unchecked:
        print('scan: INCOMPLETE (pass --allow-unchecked to accept what could not be checked)')
        return 2
    print('scan: clean' + (' (with the unchecked sources above)' if unchecked else ''))
    return 0


# ---------------------------------------------------------------- check

def run(command: list[str], cwd: Path, env: dict | None = None, log: Path | None = None, timeout: int | None = None) -> int:
    if log:
        with open(log, 'ab') as out:
            return subprocess.run(command, cwd=cwd, env=env, stdout=out, stderr=subprocess.STDOUT, timeout=timeout).returncode
    return subprocess.run(command, cwd=cwd, env=env, timeout=timeout).returncode


FETCHED = ('Packages/Llama/llama.xcframework', 'Packages/Phonon/PhononCore.xcframework', 'Packages/Phonon/PhononModels')
FETCHERS = ('tools/fetch-llama.sh', 'tools/fetch-phonon.sh')


def checkouts(root: Path) -> list[Path]:
    """This checkout and, when it is a worktree, the main one: where what the fetch scripts
    download may already be."""
    found = [root]
    try:
        common = Path(git(root, 'rev-parse', '--path-format=absolute', '--git-common-dir').strip())
        if common.name == '.git' and common.parent not in found:
            found.append(common.parent)
    except (subprocess.CalledProcessError, SystemExit, OSError):
        pass
    return found


def bring_fetched(native: Path, root: Path, real: bool) -> list[Path]:
    """What a build needs and git doesn't hold (native/tools/fetch-llama.sh and fetch-phonon.sh
    put it there). To make the project, an empty folder stands in for the voice's model, which
    XcodeGen only needs to find. To build, each piece is copied from a checkout that has it (a
    clone, no bytes), else the tree's own fetch scripts download it. Returns what it added."""
    added = []
    for piece in FETCHED:
        target = native / piece
        if target.exists() or not target.parent.is_dir():
            continue
        if not real:
            if piece.endswith('PhononModels'):
                target.mkdir()
                added.append(target)
            continue
        source = next((c / 'native' / piece for c in checkouts(root) if (c / 'native' / piece).is_dir()), None)
        if source and source.resolve() != target.resolve():
            subprocess.run(['cp', '-cR', str(source), str(target)], check=True)
            added.append(target)
    if real and any(not (native / piece).exists() for piece in FETCHED):
        for script in FETCHERS:
            if (native / script).is_file():
                print(f'fetching with native/{script} (a download)')
                run(['bash', script], native)
        added += [native / piece for piece in FETCHED if (native / piece).exists() and native / piece not in added]
    return added


def remove(paths: list[Path]) -> None:
    for path in paths:
        if path.is_dir() and not path.is_symlink():
            shutil.rmtree(path, ignore_errors=True)
        elif path.exists() or path.is_symlink():
            path.unlink()


def check(folder: Path, rules: Rules, root: Path, with_build: bool = False, library: str = 'yes',
          allow_unchecked: bool = False, with_scan: bool = True, build_minutes: int = 45) -> int:
    """That the tree is clean and stands alone. Leaves the tree as it found it, except, when asked
    to build, the generated project and native/build (the logs and the built apps)."""
    folder = folder.resolve()
    failed = []
    if with_scan:
        code = print_scan(scan(folder, rules, root, library), allow_unchecked)
        if code:
            return code
    with tempfile.TemporaryDirectory(prefix='wol-public-check-') as scratch:
        env = dict(os.environ, PYTHONPYCACHEPREFIX=str(Path(scratch) / 'pyc'), PYTHONDONTWRITEBYTECODE='1')
        code = run([sys.executable, '-m', 'compileall', '-q', '.'], folder, env)
        print('python compiles: ' + ('yes' if not code else 'NO'))
        if code:
            failed.append('compileall')
        tests = [t for t in rules.public.get('check_tests', []) if (folder / t).is_file()]
        missing = [t for t in rules.public.get('check_tests', []) if not (folder / t).is_file()]
        if missing:
            print('tests named but not in the tree: ' + ', '.join(missing))
            failed.append('tests missing')
        if tests:
            modules = [t[:-3].replace('/', '.') for t in tests]
            code = run([sys.executable, '-m', 'unittest', '-q', *modules], folder, env)
            print(f'tests ({", ".join(tests)}): ' + ('pass' if not code else 'FAIL'))
            if code:
                failed.append('tests')
    native = folder / 'native'
    project = native / 'WordsOfLife.xcodeproj'
    if (native / 'project.yml').is_file():
        if not shutil.which('xcodegen'):
            print('xcodegen: not installed, not checked')
            failed.append('xcodegen missing')
        else:
            before = {p for p in (native / 'build').glob('*')} if (native / 'build').exists() else None
            had_project = project.exists()
            brought = bring_fetched(native, root, real=with_build)
            try:
                done = subprocess.run(['xcodegen', 'generate', '--quiet'], cwd=native, capture_output=True, text=True)
                print('xcodegen generate: ' + ('works' if not done.returncode else 'FAILS'))
                if done.returncode:
                    print('\n'.join('  ' + line for line in (done.stdout + done.stderr).strip().split('\n')[-6:]))
                    failed.append('xcodegen')
                elif with_build:
                    failed += build_public_apps(native, build_minutes)
            finally:
                remove(brought)
                if not with_build:
                    made = [native / 'build'] if before is None else [p for p in (native / 'build').glob('*') if p not in before]
                    remove(made + ([] if had_project else [project]))
    if failed:
        print('check: FAILED (' + ', '.join(failed) + ')')
        return 1
    print('check: passed')
    return 0


def build_public_apps(native: Path, minutes: int = 45) -> list[str]:
    """Unsigned Debug builds of the two public apps, as the gate makes them, each under the build
    lock every checkout on this Mac shares. A build that hasn't finished in `minutes` (waiting
    for the lock counts) is stopped, with everything it started, and reported as not seen."""
    failed = []
    derived = native / 'build' / 'check'
    for folder in ('public-library', 'public-bible'):       # optional in project.yml; empty is fine
        (native / 'build' / folder).mkdir(parents=True, exist_ok=True)
    deadline = time.time() + minutes * 60
    for scheme, destination, more in (
            ('WordsOfLifePublic', 'generic/platform=iOS Simulator', ['ONLY_ACTIVE_ARCH=YES', 'ARCHS=arm64']),
            ('WordsOfLifePublicMac', 'platform=macOS,arch=arm64', [])):
        log = native / 'build' / f'check-{scheme}.log'
        command = ['/usr/bin/lockf', BUILD_LOCK, 'xcodebuild', '-project', 'WordsOfLife.xcodeproj', '-scheme', scheme,
                   '-configuration', 'Debug', '-destination', destination, '-derivedDataPath', str(derived),
                   'COMPILER_INDEX_STORE_ENABLE=NO', 'CODE_SIGNING_ALLOWED=NO', *more, 'build']
        started = time.time()
        with open(log, 'ab') as out:
            proc = subprocess.Popen(command, cwd=native, stdout=out, stderr=subprocess.STDOUT, start_new_session=True)
            try:
                code = proc.wait(timeout=max(1, deadline - time.time()))
            except subprocess.TimeoutExpired:
                os.killpg(proc.pid, signal.SIGTERM)          # its own group: lockf and the build it started
                proc.wait()
                print(f'xcodebuild {scheme}: NOT SEEN (stopped after {minutes} minutes; log: {log})')
                failed.append(f'build {scheme} not seen')
                continue
        print(f'xcodebuild {scheme}: ' + ('built' if not code else f'FAILED (log: {log})') + f' in {time.time() - started:.0f} s')
        if code:
            failed.append(f'build {scheme}')
    return failed


# ---------------------------------------------------------------- publish

def same_place(a: str, b: str) -> bool:
    def tidy(value: str) -> str:
        value = value.strip().rstrip('/')
        if value.endswith('.git'):
            value = value[:-4]
        if '://' not in value and not value.startswith('git@') and Path(value).expanduser().exists():
            value = str(Path(value).expanduser().resolve())
        return value.lower()
    return tidy(a) == tidy(b)


def publish(root: Path, remote: str, ref: str = 'origin/main', push: bool = False, rules: Rules | None = None,
            library: str = 'yes', allow_unchecked: bool = False, keep: Path | None = None) -> int:
    """One new commit holding the public tree of `ref`, made in a clone of the public repository, or
    nothing. It always builds, scans and checks first and refuses on any finding. It pushes the
    commit only when `push` is set (`--push`): pushing reaches other people, so only on the author's
    yes for that publish. Without it the clone is kept and its folder printed."""
    rules = rules or load_rules(root)
    origins = [line.split()[1] for line in git(root, 'remote', '-v').splitlines() if len(line.split()) > 1]
    if any(same_place(remote, place) for place in origins + [str(root), str(root / '.git')]):
        raise SystemExit('refusing to publish into the private repository itself')
    work = Path(keep) if keep else Path(tempfile.mkdtemp(prefix='wol-public-'))
    work.mkdir(parents=True, exist_ok=True)
    tree, trial, clone = work / 'tree', work / 'trial', work / 'clone'
    for folder in (trial, clone):
        if folder.exists():
            shutil.rmtree(folder)
    try:
        report = build(root, tree, ref, rules)
        print_report(report)
        code = print_scan(scan(tree, rules, root, library), allow_unchecked)
        if code:
            print('publish: refused, the scan did not pass; nothing was committed')
            return code
        shutil.copytree(tree, trial, symlinks=True)     # the check may leave files; the commit is made from `tree`
        if check(trial, rules, root, with_scan=False):
            print('publish: refused, the check did not pass; nothing was committed')
            return 1
        branch = rules.public.get('branch', 'main')
        identity = rules.public.get('commit', {})
        name = identity.get('name', 'Words of Life')
        email = identity.get('email', 'words-of-life@users.noreply.github.com')
        cloned = subprocess.run(['git', 'clone', '--quiet', remote, str(clone)], capture_output=True, text=True)
        if cloned.returncode:
            raise SystemExit(f'could not clone the public repository: {cloned.stderr.strip()[:300]}')
        has_history = subprocess.run(['git', '-C', str(clone), 'rev-parse', '--verify', '--quiet', f'origin/{branch}'],
                                     capture_output=True).returncode == 0
        git(clone, 'checkout', '--quiet', '-B', branch, *([f'origin/{branch}'] if has_history else []))
        for child in clone.iterdir():
            if child.name == '.git':
                continue
            if child.is_dir() and not child.is_symlink():
                shutil.rmtree(child)
            else:
                child.unlink()
        shutil.copytree(tree, clone, symlinks=True, dirs_exist_ok=True)
        git(clone, 'add', '-A')
        if subprocess.run(['git', '-C', str(clone), 'diff', '--cached', '--quiet']).returncode == 0:
            print('publish: nothing changed since the last sync; no commit made')
            return 0
        sha = report['source']['commit']
        subject = report.get('subject') or ''
        message = f'Sync from main {sha[:9]}' + (f': {subject}' if subject else '')
        env = dict(os.environ, GIT_AUTHOR_NAME=name, GIT_AUTHOR_EMAIL=email, GIT_COMMITTER_NAME=name, GIT_COMMITTER_EMAIL=email)
        git(clone, '-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', 'commit', '--quiet', '-m', message, env=env)
        made = git(clone, 'rev-parse', '--short', 'HEAD').strip()
        if not push:
            print(f'publish: commit {made} made in {clone} and not pushed (pass --push, only on the author\'s yes): "{message}"')
            keep = work
            return 0
        git(clone, 'push', '--quiet', 'origin', f'HEAD:{branch}')
        print(f'publish: pushed {made} to {branch}: "{message}"')
        return 0
    finally:
        if not keep:
            shutil.rmtree(work, ignore_errors=True)


# ---------------------------------------------------------------- command line

def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    commands = parser.add_subparsers(dest='command', required=True)

    def library_options(sub):
        sub.add_argument('--allow-unchecked', action='store_true', help='pass even when a source of restricted text is not on this machine')
        sub.add_argument('--library', choices=('yes', 'cached', 'no'), default='yes',
                         help="the sampled check against restricted library text: 'cached' only when its hashes are already made")
        sub.add_argument('--no-library', dest='library', action='store_const', const='no')

    sub = commands.add_parser('build', help='write the public tree of one commit into a folder')
    sub.add_argument('out', type=Path)
    sub.add_argument('--ref', default='HEAD')
    sub.add_argument('--report', type=Path, help='where the report goes (default: <out>.report.json, beside the tree)')
    sub = commands.add_parser('scan', help='fail when a tree holds anything private or restricted')
    sub.add_argument('dir', type=Path)
    library_options(sub)
    sub = commands.add_parser('check', help='the scan, then that the tree stands alone')
    sub.add_argument('dir', type=Path)
    sub.add_argument('--build', action='store_true', help='also build the two public apps, unsigned')
    sub.add_argument('--build-minutes', type=int, default=45, help='stop the builds after this long (the wait for the build lock counts)')
    library_options(sub)
    sub = commands.add_parser('publish', help='build, scan and check the public tree of a commit, then commit it to a '
                              'clone of the public repository as one commit (pushed only with --push)')
    sub.add_argument('--remote', required=True)
    sub.add_argument('--ref', default='origin/main')
    sub.add_argument('--push', action='store_true',
                     help="push the commit to the public repository. Pushing reaches other people: give it only on "
                          "The author's yes for this publish. Without it nothing leaves this Mac")
    sub.add_argument('--work', type=Path, help='keep the built tree and the clone in this folder')
    library_options(sub)
    args = parser.parse_args(argv)
    rules = load_rules(ROOT)
    if args.command == 'build':
        report = build(ROOT, args.out, args.ref, rules)
        where = args.report or args.out.expanduser().resolve().with_name(args.out.expanduser().resolve().name + '.report.json')
        where.write_text(json.dumps(report, ensure_ascii=False, indent=1) + '\n', encoding='utf-8')
        print_report(report)
        print(f'tree: {args.out}   report: {where}')
        return 0
    if args.command == 'scan':
        return print_scan(scan(args.dir.resolve(), rules, ROOT, args.library), args.allow_unchecked)
    if args.command == 'check':
        # Run from inside a public tree, there is no list to scan by; the rest of the check stands.
        a_copy = (ROOT / MARKER).is_file() and not rules.has_private
        if a_copy:
            print('scan: not run (this is the public tree; the list of what the scan refuses is kept out of it)')
        return check(args.dir, rules, ROOT, args.build, args.library, args.allow_unchecked, with_scan=not a_copy,
                     build_minutes=args.build_minutes)
    return publish(ROOT, args.remote, args.ref, args.push, rules, args.library, args.allow_unchecked, args.work)


if __name__ == '__main__':
    raise SystemExit(main())
