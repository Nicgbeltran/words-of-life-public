#!/usr/bin/env python3
"""Write the FASTER stages' behaviours for the journal's dropdowns (lane journal; the author, 2026-12-05: "do B
redesign with a dropdown to see the symptoms, so it can open up to see it").

    python3 scripts/faster_scale.py "<his Obsidian daily note template>.md"
    python3 scripts/faster_scale.py template.md --dry-run            # only say what it found

A journal day's page prints the seven FASTER stages; the Mac, iPad and iPhone app shows a dropdown beside each
stage that has behaviours in `faster-scale.json` (native/WordsOfLife/Model/FasterScale.swift). This writes that
file into the data home from the FASTER Scale Check-In of his own daily note template: each `### ` heading of
the section is a stage, and each `option(...)` of the list under it one behaviour, in his order.

The behaviours are a published work's lists, kept for his own use: the file lives in the data home with the
other reference files (never in Git, exports or tests), and nothing here or in the app holds their words. The
template is read and never written. The Mac app reads the new file when it is next opened, and sends it to the
iPad and iPhone with the other reference files.
"""
import argparse
import json
import os
import re
import sys
from pathlib import Path

DATA_HOME = Path(os.environ.get('WORDS_OF_LIFE_HOME', Path.home() / 'Library/Application Support/Words of Life'))
FILE_NAME = 'faster-scale.json'

_OPTION = re.compile(r'^\s*option\((.*)\)\s*,?\s*$')


def stage_name(heading):
    """A stage's name from its heading: the words, without the number or emoji before them."""
    return re.sub(r'^[^A-Za-z]+', '', heading).strip()


def behaviour(raw):
    """One `option(...)`'s words: its quotes off, an escaped apostrophe a typographic one."""
    text = raw.strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in '\'"':
        text = text[1:-1]
    return text.replace("\\'", '’').replace("'", '’').strip()


def parse(markdown):
    """The stages of the template's FASTER section, each with its behaviours in order.

    The section runs from the `## ` heading that names FASTER to the next `## ` heading. A `### ` heading with
    no options under it (Today's Summary) is not a stage.
    """
    stages, current, inside = [], None, False
    for line in markdown.splitlines():
        if line.startswith('## '):
            inside = 'faster' in line.lower()
            current = None
            continue
        if not inside:
            continue
        if line.startswith('### '):
            current = {'name': stage_name(line[4:]), 'behaviours': []}
            stages.append(current)
            continue
        found = _OPTION.match(line)
        if found and current is not None:
            words = behaviour(found.group(1))
            if words:
                current['behaviours'].append(words)
    return [stage for stage in stages if stage['behaviours']]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('template', type=Path, help='the daily note template (Markdown)')
    parser.add_argument('--data-home', type=Path, default=DATA_HOME)
    parser.add_argument('--dry-run', action='store_true', help='say what was found and write nothing')
    args = parser.parse_args(argv)
    stages = parse(args.template.read_text(encoding='utf-8'))
    if not stages:
        print('No FASTER section with stages and option(...) lists was found: nothing written.', file=sys.stderr)
        return 1
    for stage in stages:
        print(f"{stage['name']}: {len(stage['behaviours'])}")
    print(f"{len(stages)} stages, {sum(len(s['behaviours']) for s in stages)} behaviours")
    if args.dry_run:
        return 0
    if not args.data_home.is_dir():
        print(f'No data home at {args.data_home}: nothing written.', file=sys.stderr)
        return 1
    target = args.data_home / FILE_NAME
    waiting = target.with_suffix('.json.new')
    waiting.write_text(json.dumps({'stages': stages}, ensure_ascii=False, indent=1) + '\n', encoding='utf-8')
    waiting.replace(target)
    print(f'Wrote {target}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
