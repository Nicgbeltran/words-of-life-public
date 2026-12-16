#!/usr/bin/env python3
"""The tests a branch deleted, turned off or weakened, and the reason it gives for each.

    python3 scripts/changed_tests.py <base> <head> [--repo <dir>] [--list]

On 2026-11-03 a test was changed to check that a sermon tool was gone, so the gate defended the
loss and nobody was asked (docs/reliability/why-tools-went-and-slowness-shipped-2026-11-04.md,
item 3). So `land.sh` runs this before any gate and refuses a branch that leaves one unexplained.

It reads the test files the branch changes (native/Tests and native/UITests' Swift, tests/test_*.py)
at both ends, and native/tools/release-gate.sh. A test that was there at <base> is listed when it is

- deleted (a test renamed or moved with its body unchanged is not);
- turned off: XCTSkip or a `@unittest.skip` added (on the test, its class or its setUp), renamed
  so its name no longer starts with `test`, given arguments, named in a new `-skip-testing`, or
  its class taken out of the gate's queue;
- weakened: an assertion in its body removed or changed (XCTAssert…, XCTFail, #expect, #require,
  `self.assert…`, `self.fail`, `assert`). Added assertions, reordering and reformatting are not.

Each listed test needs a reason: a line in a commit message of <base>..<head>, or in a pitch the
branch touches under docs/lanes/:

    Test changed: NoteTests/testTheNoteIsKept: the note moved to the page, where PageTests checks it
    Tests changed: test_a, test_b, SermonToolsUITests: one reason for all three

A name is the test's (`testX`, `Class/testX`, `Class.testX`) or its class's (every test in it).
A test that now asserts something is gone (a new XCTAssertFalse, XCTAssertNil, assertNotIn… in a
test whose name or message says gone, removed, no longer or retired) must name the decision that
removed it: "decision 184" in its reason.

Prints the tests with no reason and exits 1; prints nothing and exits 0 when each has one.
`--list` prints every listed test with its reason. Git and text only: nothing is built or run.
Exit 2 or 3 means it could not read the change at all (a bad commit name, a fault of its own),
which is not a verdict: `land.sh` says so and goes on.

What it can't see:
- a check weakened outside the test's own body: a helper it calls, its fixtures, a constant it
  compares with, a limit in a shared file;
- an assertion made by a helper under another name (`expectInk(…)`), added or removed;
- a test turned off some other way: `#if`, an early `return`, the project file, a scheme, an
  environment switch the gate stops setting, a Python file that stops being imported;
- a test moved to another class and changed in the same commit: it reads as deleted (listed);
- whether a new test is any good, or whether a reason is true. A changed message inside an
  assertion counts as a changed assertion; so does a renamed variable inside one.
"""
import argparse
import ast
import re
import subprocess
import sys
from collections import Counter

TEST_FILE = re.compile(r'^(native/(Tests|UITests)/.*\.swift|tests/(.*/)?test_[^/]*\.py)$')
GATE = 'native/tools/release-gate.sh'
PITCH = re.compile(r'^docs/lanes/[^/]+\.md$')
REASON = re.compile(r'^[\s>*+-]*Tests? changed:\s*(.+?):\s+(\S.*)$', re.I | re.M)
DECISION = re.compile(r'\bdecision\s+#?\d+', re.I)
GONE = re.compile(r'gone|removed|no ?longer|retired', re.I)
NEGATIVE = re.compile(r'XCTAssertFalse|XCTAssertNil|assertFalse|assertNotIn|assertIsNone|assertNotRegex|waitForNonExistence'
                      r'|doesn.?t exist|does not exist|\bnot in\b|\.exists\s*==\s*false|!\s*\w[\w.\[\]"() ]*\.exists')


def git(repo, *args):
    run = subprocess.run(['git', '-C', repo, *args], capture_output=True, text=True, errors='replace')
    return run.stdout if run.returncode == 0 else None


class Fn:
    """One function of a test file: a test, or anything else a test might have been renamed to."""

    def __init__(self, cls, name, path, test, body, asserts, skips):
        self.cls, self.name, self.path, self.test = cls, name, path, test
        self.body = body  # its body with the layout taken out, to tell a rename from a rewrite
        self.shown = dict(asserts)  # each assertion: its text with the layout taken out, and as it reads
        self.asserts = [key for key, _ in asserts]
        self.skips = [key for key, _ in skips]

    @property
    def key(self):
        return (self.cls, self.name)


class Finding:
    def __init__(self, cls, name, path, what, decision=False):
        self.cls, self.name, self.path, self.what, self.decision = cls, name, path, what, decision
        self.reason = None

    @property
    def shown(self):
        return f'{self.cls}/{self.name}' if self.cls and self.name else (self.cls or self.name)

    def named_by(self, names):
        mine = {self.shown, self.cls, self.name, f'{self.cls}.{self.name}'} - {None, ''}
        return bool(mine & names)

    def problem(self):
        if not self.reason:
            return 'no reason given'
        if self.decision and not DECISION.search(self.reason):
            return 'its reason must name the decision that removed the thing ("decision N")'
        return None


# MARK: Swift

STRING = '\x01'  # what a string literal's characters are in the code mask


def string_end(s, i, hashes=0):
    """The index after the string literal whose opening quote is at i."""
    n = len(s)
    quote = '"""' if s.startswith('"""', i) else '"'
    close, escape = quote + '#' * hashes, '\\' + '#' * hashes
    j = i + len(quote)
    while j < n:
        if s.startswith(escape, j):
            k = j + len(escape)
            if k < n and s[k] == '(':  # \( … ), which may hold strings of its own
                depth, k = 1, k + 1
                while k < n and depth:
                    if s[k] == '"':
                        k = string_end(s, k)
                        continue
                    depth += {'(': 1, ')': -1}.get(s[k], 0)
                    k += 1
                j = k
            else:
                j = k + 1
        elif s.startswith(close, j):
            return j + len(close)
        elif quote == '"' and s[j] == '\n':
            return j  # never closed: stop at the line's end
        else:
            j += 1
    return n


def swift_masks(s):
    """(code, plain): the text with comments blanked, and in `code` the string literals filled with
    STRING, so braces and keywords can be counted. Both are as long as the text."""
    code, plain = list(s), list(s)
    i, n = 0, len(s)

    def blank(a, b, comment):
        for k in range(a, min(b, n)):
            if comment and s[k] != '\n':
                code[k] = plain[k] = ' '
            elif not comment:
                code[k] = STRING
    while i < n:
        c = s[i]
        if c == '/' and s.startswith('//', i):
            j = s.find('\n', i)
            j = n if j < 0 else j
            blank(i, j, True)
        elif c == '/' and s.startswith('/*', i):
            depth, j = 1, i + 2
            while j < n and depth:
                if s.startswith('/*', j):
                    depth, j = depth + 1, j + 2
                elif s.startswith('*/', j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            blank(i, j, True)
        elif c == '"' or (c == '#' and re.match(r'#+"', s[i:i + 8])):
            hashes = len(re.match(r'#*', s[i:i + 8])[0])
            j = string_end(s, i + hashes, hashes)
            blank(i, j, False)
        else:
            j = i + 1
        i = j
    return ''.join(code), ''.join(plain)


def closing(code, start, pair='{}'):
    """The index of the bracket that closes the one at start, or None."""
    depth = 0
    for k in range(start, len(code)):
        if code[k] == pair[0]:
            depth += 1
        elif code[k] == pair[1]:
            depth -= 1
            if depth == 0:
                return k
    return None


SWIFT_TYPE = re.compile(r'\b(?:class|extension|struct|actor|enum)\s+([A-Za-z_]\w*)[^{};()]*\{')
SWIFT_FUNC = re.compile(r'\bfunc\s+([A-Za-z_]\w*)\s*(?:<[^>{}]*>)?\s*\(')
SWIFT_ASSERT = re.compile(r'(?:\b(?:XCTAssert\w*|XCTFail)|#(?:expect|require))\s*\(')
SWIFT_SKIP = re.compile(r'\bXCTSkip(?:If|Unless)?\s*\(')


def tight(code, plain, start, end):
    """plain[start:end] without its layout: the spaces and line breaks outside string literals."""
    return ''.join(plain[k] for k in range(start, end) if not code[k].isspace())


def calls(pattern, code, plain, start, end):
    """Each call the pattern finds in code[start:end], whole: (without its layout, as it reads)."""
    found = []
    for m in pattern.finditer(code, start, end):
        close = closing(code, m.end() - 1, '()')
        if close is None or close > end:  # brackets that don't pair: its first line
            close = code.find('\n', m.end())
            close = end if close < 0 else close
        found.append((tight(code, plain, m.start(), close + 1), ' '.join(plain[m.start():close + 1].split())))
    return found


def swift_functions(path, text):
    """(functions, {class: the skips its setUp makes})."""
    code, plain = swift_masks(text)
    types = []
    for m in SWIFT_TYPE.finditer(code):
        close = closing(code, m.end() - 1)
        types.append((m.end() - 1, close if close is not None else len(code), m[1]))
    functions, class_skips, inside = [], {}, []
    for m in SWIFT_FUNC.finditer(code):
        if any(a < m.start() < b for a, b in inside):
            continue  # a function inside a function
        params_end = closing(code, m.end() - 1, '()')
        if params_end is None:
            continue
        opening = re.compile(r'[{}]').search(code, params_end)
        if not opening or opening[0] != '{':
            continue  # a declaration with no body
        end = closing(code, opening.start())
        if end is None:  # brackets that don't pair: up to the next function
            following = SWIFT_FUNC.search(code, opening.start())
            end = following.start() if following else len(code)
        inside.append((opening.start(), end))
        holders = [t for t in types if t[0] < m.start() < t[1]]
        cls = max(holders)[2] if holders else None
        no_arguments = not code[m.end():params_end].strip()
        skips = calls(SWIFT_SKIP, code, plain, opening.start(), end)
        functions.append(Fn(cls, m[1], path, bool(cls) and m[1].startswith('test') and no_arguments,
                            tight(code, plain, opening.start(), end + 1), calls(SWIFT_ASSERT, code, plain, opening.start(), end), skips))
        if cls and m[1] in ('setUp', 'setUpWithError') and skips:
            class_skips.setdefault(cls, []).extend(key for key, _ in skips)
    return functions, class_skips


# MARK: Python

PY_SKIP = re.compile(r'\bskip|expectedFailure')


def python_functions(path, text):
    tree = ast.parse(text)
    functions, class_skips = [], {}
    for node in ast.walk(tree):
        if not isinstance(node, ast.ClassDef):
            continue
        marks = [ast.unparse(d) for d in node.decorator_list if PY_SKIP.search(ast.unparse(d))]
        for item in node.body:
            if not isinstance(item, (ast.FunctionDef, ast.AsyncFunctionDef)):
                continue
            skips = [(ast.unparse(d),) * 2 for d in item.decorator_list if PY_SKIP.search(ast.unparse(d))]
            asserts = []
            for sub in ast.walk(item):
                if isinstance(sub, ast.Assert):
                    asserts.append((ast.unparse(sub),) * 2)
                elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
                    if sub.func.attr.startswith('assert') or sub.func.attr == 'fail':
                        asserts.append((ast.unparse(sub),) * 2)
                    elif sub.func.attr == 'skipTest':
                        skips.append((ast.unparse(sub),) * 2)
                elif isinstance(sub, ast.Raise) and sub.exc is not None and 'SkipTest' in ast.unparse(sub.exc):
                    skips.append((ast.unparse(sub),) * 2)
            body = ast.dump(ast.Module(body=item.body, type_ignores=[]))
            functions.append(Fn(node.name, item.name, path, item.name.startswith('test'), body, asserts, skips))
            if item.name in ('setUp', 'setUpClass') and skips:
                marks.extend(key for key, _ in skips)
        if marks:
            class_skips[node.name] = marks
    return functions, class_skips


# MARK: The comparison

def read_side(repo, rev, paths, findings):
    """({key: Fn}, {class: skips}) for the test files at one end."""
    functions, class_skips = {}, {}
    for path in sorted(paths):
        text = git(repo, 'show', f'{rev}:{path}')
        if text is None:
            continue
        try:
            found, skips = (python_functions if path.endswith('.py') else swift_functions)(path, text)
        except (SyntaxError, ValueError, RecursionError) as error:
            findings.append(Finding(None, path, path, f'could not be read ({type(error).__name__}), so its tests were not compared'))
            continue
        for fn in found:
            functions.setdefault(fn.key, fn)
        for cls, marks in skips.items():
            class_skips.setdefault(cls, []).extend(marks)
    return functions, class_skips


def short(text, limit=110):
    return text if len(text) <= limit else text[:limit - 1] + '…'


def compare(base, head, base_skips, head_skips):
    findings = []
    fresh = [fn for key, fn in head.items() if key not in base]
    renamed_to = {}  # a new test's body, for a test that only changed its name or its class
    for fn in fresh:
        if fn.test:
            renamed_to.setdefault(fn.body, []).append(fn)
    deleted = {}
    for key, old in base.items():
        if not old.test:
            continue
        new = head.get(key)
        if new is None:
            if renamed_to.get(old.body):
                renamed_to[old.body].pop()
                continue
            off = next((fn for fn in fresh if not fn.test and (fn.body == old.body or (fn.cls == old.cls and old.name.lower() in fn.name.lower()))), None)
            if off:
                findings.append(Finding(old.cls, old.name, old.path, f'turned off: it is now `{off.name}`, which the runner does not take for a test'))
            else:
                deleted.setdefault(old.cls, []).append(old)
            continue
        if not new.test:
            findings.append(Finding(old.cls, old.name, new.path, 'turned off: it takes arguments now, so the runner does not take it for a test'))
            continue
        what, decision = [], False
        skipped = Counter(new.skips) - Counter(old.skips)
        if skipped:
            what.append(f'newly skipped: {short(next(iter(skipped)))}')
        lost = Counter(old.asserts) - Counter(new.asserts)
        added = Counter(new.asserts) - Counter(old.asserts)
        if lost:
            count = sum(lost.values())
            what.append(f'{count} assertion{"s" if count > 1 else ""} removed or changed: {short(old.shown[next(iter(lost))])}')
        gone = [a for a in map(new.shown.get, added) if NEGATIVE.search(a) and (GONE.search(old.name) or GONE.search(a))]
        if gone:
            what.append(f'now asserts something is gone: {short(gone[0])}')
            decision = True
        if what:
            findings.append(Finding(old.cls, old.name, new.path, '; '.join(what), decision))
    for cls, tests in deleted.items():
        left = [fn for fn in head.values() if fn.test and fn.cls == cls]
        if len(tests) > 1 and not left:
            findings.append(Finding(cls, None, tests[0].path, f'deleted, with its {len(tests)} tests'))
        else:
            findings.extend(Finding(cls, fn.name, fn.path, 'deleted') for fn in tests)
    for cls, marks in head_skips.items():
        new = Counter(marks) - Counter(base_skips.get(cls, []))
        if new and any(fn.test and fn.cls == cls for fn in base.values()):
            findings.append(Finding(cls, None, next((fn.path for fn in head.values() if fn.cls == cls), ''),
                                    f'every test in it is newly skipped: {short(next(iter(new)))}'))
    return findings


GATE_ITEM = re.compile(r'\b([A-Z]\w*Tests)(?:/(test\w+))?\b')
GATE_SKIP = re.compile(r'-skip-testing:\s*"?(?:\w+/)?([A-Z]\w*)(?:/(\w+))?')


def gate_findings(repo, base, head):
    """Tests the gate's own script stops running: a new -skip-testing, a class out of its queue."""
    old, new = git(repo, 'show', f'{base}:{GATE}'), git(repo, 'show', f'{head}:{GATE}')
    if old is None or new is None or old == new:
        return []

    def lines(text):
        return '\n'.join(line for line in text.splitlines() if not line.lstrip().startswith('#'))
    old, new = lines(old), lines(new)
    findings = []
    was_skipped = set(GATE_SKIP.findall(old))
    for cls, name in sorted(set(GATE_SKIP.findall(new)) - was_skipped):
        findings.append(Finding(cls, name or None, GATE, 'turned off: the gate now leaves it out by name (-skip-testing)'))
    queued = set(GATE_ITEM.findall(new))
    classes = {cls for cls, _ in queued}
    for cls, name in sorted(set(GATE_ITEM.findall(old)) - queued):
        if name and (cls, '') in queued:
            continue  # the whole class is still queued
        if not name and cls not in classes and not git(repo, 'grep', '-l', '-E', f'class[[:space:]]+{cls}([^[:alnum:]_]|$)', head, '--', 'native/'):
            continue  # the class itself is gone: its file's own findings say so
        if not name and cls in classes:
            what = 'the gate now queues only some of its tests'
        else:
            what = 'turned off: the gate no longer names it, so no gate run takes it'
        findings.append(Finding(cls, name or None, GATE, what))
    return findings


def reasons(repo, base, head, pitches):
    """[(names, reason)] from the branch's commit messages and the pitches it touches."""
    texts = [git(repo, 'log', '--format=%B', f'{base}..{head}') or '']
    texts += [git(repo, 'show', f'{head}:{path}') or '' for path in pitches]
    found = []
    for text in texts:
        for names, reason in REASON.findall(text):
            names = {n.strip('`*"\'()') for n in re.split(r'[,;\s]+', names) if n and n != 'and'}
            found.append((names, reason.strip()))
    return found


def check(repo, base, head):
    """Every test of <base> the branch deleted, turned off or weakened, each with its reason or None."""
    base = (git(repo, 'merge-base', base, head) or base).strip()
    listing = git(repo, 'diff', '--name-status', '-M', '-z', base, head)
    if listing is None:
        raise SystemExit(f'git could not compare {base} and {head} in {repo}')
    parts = listing.split('\0')
    before, after, pitches, i = set(), set(), [], 0
    while i < len(parts) and parts[i]:
        status = parts[i][0]
        old = parts[i + 1]
        new = parts[i + 2] if status in 'RC' else old
        i += 3 if status in 'RC' else 2
        if status not in 'AC' and TEST_FILE.match(old):
            before.add(old)
        if status != 'D' and TEST_FILE.match(new):
            after.add(new)
        if status != 'D' and PITCH.match(new):
            pitches.append(new)
    findings = []
    was, was_skipped = read_side(repo, base, before, findings)
    now, now_skipped = read_side(repo, head, after, findings)
    findings += compare(was, now, was_skipped, now_skipped)
    findings += gate_findings(repo, base, head)
    given = reasons(repo, base, head, pitches)
    for finding in findings:
        mine = [reason for names, reason in given if finding.named_by(names)]
        # One that names the decision first, when this test needs one.
        finding.reason = next((r for r in mine if DECISION.search(r)), mine[0] if mine else None)
    return findings


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('base')
    parser.add_argument('head')
    parser.add_argument('--repo', default='.')
    parser.add_argument('--list', action='store_true', help='every listed test, with its reason')
    args = parser.parse_args()
    findings = check(args.repo, args.base, args.head)
    open_ones = [f for f in findings if f.problem()]
    if args.list:
        for f in findings:
            print(f'{f.shown} ({f.path}): {f.what}\n    {"reason: " + f.reason if f.reason else "NO REASON"}'
                  + (f'\n    {f.problem()}' if f.reason and f.problem() else ''))
    elif open_ones:
        print('Tests this branch deleted, turned off or weakened, without a reason:')
        for f in open_ones:
            print(f'  {f.shown} ({f.path}): {f.what}' + (f'\n      {f.problem()}' if f.reason else ''))
    if open_ones:
        print('Give each its reason on a line of the lane\'s pitch (docs/lanes/<lane>.md) or of a commit message on the\n'
              'branch (git commit --allow-empty -m … will do), then land again:')
        print(f'  Test changed: {open_ones[0].shown}: <why>'
              + (' (decision <N>)' if open_ones[0].decision else ''))
        if any(f.decision for f in open_ones):
            print('A test that now asserts something is gone names the decision that removed it.')
    return 1 if open_ones else 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except SystemExit as stop:
        if isinstance(stop.code, str):  # it could not read the change: not the "no reason" exit
            print(stop.code, file=sys.stderr)
            sys.exit(2)
        raise
    except Exception:  # a fault here must not read as "tests changed with no reason"
        import traceback
        traceback.print_exc()
        sys.exit(3)
