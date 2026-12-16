"""The native app's decisions, one file each in docs/decisions/ (docs/decisions/README.md is the index).

    python3 scripts/decisions.py next                  # the next free number
    python3 scripts/decisions.py new "<title>" [--area "<index heading>"]
    python3 scripts/decisions.py check                 # numbers used once, index and files agree

Not every lane has a decision (lane paper, 2026-12): one is written only when a choice was made
between real alternatives, or a rule changes, about one lane in four. A lane that only builds what
was asked writes none; its pitch and its landing's record say what was built, and its feature's
trial row goes under its lane (docs/trials.md).

A lane takes its number when it lands, after merging origin/main, never when it starts: five
lanes once claimed the same number. `new` writes docs/decisions/NNNN-<slug>.md with the next
number and adds it to the index under its area (the last area if none is given); fill in the
text and its Trial line (docs/trials.md), then land. `check` runs in the Python suite (tests/test_decisions.py), so land.sh refuses a
number two lanes took. Decision 36 was used twice before this existed; both are kept.
"""
import argparse
import datetime
import re
import sys
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FOLDER = ROOT / 'docs/decisions'
INDEX = FOLDER / 'README.md'
NAME = re.compile(r'^(\d{4})-[a-z0-9-]+\.md$')
KNOWN_TWICE = {36}
# To be filled in before landing: tests/test_trials.py refuses it as written (docs/trials.md).
TRIAL_LINE = "Trial: review by YYYY-MM-DD (and a row in docs/trials.md), or none (why he can't use or not use it)"


def decisions(folder=FOLDER):
    """{number: [file name, …]} for every decision file."""
    found = {}
    for path in sorted(folder.glob('*.md')):
        m = NAME.match(path.name)
        if m:
            found.setdefault(int(m.group(1)), []).append(path.name)
    return found


def slug(title):
    plain = unicodedata.normalize('NFKD', title).encode('ascii', 'ignore').decode()
    plain = re.sub(r'\([^)]*\)', '', plain)
    return '-'.join(re.findall(r'[a-z0-9]+', plain.lower()))[:60].rstrip('-') or 'decision'


def problems(folder=FOLDER):
    found = decisions(folder)
    out = [f'decision {n} is used by {len(names)} files: {", ".join(names)}'
           for n, names in sorted(found.items()) if len(names) > 1 and not (n in KNOWN_TWICE and len(names) == 2)]
    index = (folder / 'README.md').read_text() if (folder / 'README.md').is_file() else ''
    linked = set(re.findall(r'\]\((\d{4}-[a-z0-9-]+\.md)\)', index))
    files = {name for names in found.values() for name in names}
    out += [f'{name} is not in docs/decisions/README.md' for name in sorted(files - linked)]
    out += [f'docs/decisions/README.md links {name}, which does not exist' for name in sorted(linked - files)]
    for name in sorted(files):
        first = (folder / name).read_text().split('\n', 1)[0]
        if not re.match(rf'^# {int(name[:4])}\. \S', first):
            out.append(f'{name} should start "# {int(name[:4])}. <title>"')
    return out


def next_number(folder=FOLDER):
    found = decisions(folder)
    return max(found, default=0) + 1


def new(title, area=None, folder=FOLDER, today=None):
    number = next_number(folder)
    name = f'{number:04d}-{slug(title)}.md'
    day = (today or datetime.date.today()).isoformat()
    index = (folder / 'README.md').read_text()
    headings = re.findall(r'^## (.+)$', index, re.M)
    if not headings:
        sys.exit('docs/decisions/README.md has no area headings')
    area = area or headings[-1]
    if area not in headings:
        sys.exit(f'no area "{area}" in the index; one of: {", ".join(headings)}')
    (folder / name).write_text(f'# {number}. {title} ({day})\n\nStatus: In force. Area: {area}.\n\n'
                               f'{TRIAL_LINE}\n\n'
                               'What was decided, why, and what would change it. Name the lane, the version it\n'
                               'shipped in, and the tests that prove it.\n')
    line = f'- [{number}. {title} ({day})]({name})'
    lines = index.split('\n')
    at = lines.index(f'## {area}') + 1
    while at < len(lines) and not lines[at].startswith('## '):
        at += 1
    while at > 0 and not lines[at - 1].strip():
        at -= 1
    lines.insert(at, line)
    (folder / 'README.md').write_text('\n'.join(lines))
    return folder / name


def main():
    parser = argparse.ArgumentParser(description='The native app\'s decisions (docs/decisions/).')
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('next')
    sub.add_parser('check')
    made = sub.add_parser('new')
    made.add_argument('title')
    made.add_argument('--area')
    args = parser.parse_args()
    if args.command == 'next':
        print(next_number())
    elif args.command == 'check':
        found = problems()
        print('\n'.join(found) or f'{sum(len(v) for v in decisions().values())} decisions, numbers used once, index complete')
        sys.exit(1 if found else 0)
    else:
        print(new(args.title, args.area).relative_to(ROOT))


if __name__ == '__main__':
    main()
