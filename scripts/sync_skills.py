#!/usr/bin/env python3
"""Keep every project skill findable by every agent (AGENTS.md › "Skills, for every agent").

The one copy of each skill is `.claude/skills/<name>/SKILL.md` (Claude Code reads it there). Codex and
other agents that look in `.agents/skills/` get a link to the same folder, never a copy, so a skill can't
drift apart in two places. This script makes those links and takes away links to skills that are gone:

    python3 scripts/sync_skills.py           # make the links
    python3 scripts/sync_skills.py --check   # exit 1 naming what is out of step (tests/test_skills.py)

A real folder already sitting where a link belongs (an old copy made by hand) is moved to
`.local/skills-before-sync/<name>-<time>/`, not deleted.
"""
import argparse
import shutil
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKILLS = ROOT / '.claude' / 'skills'
MIRROR = ROOT / '.agents' / 'skills'
BACKUP = ROOT / '.local' / 'skills-before-sync'


def skills(root=ROOT):
    """The project's skill names: each folder under .claude/skills holding a SKILL.md."""
    folder = root / '.claude' / 'skills'
    return sorted(p.name for p in folder.iterdir() if (p / 'SKILL.md').is_file()) if folder.is_dir() else []


def target(name):
    """The link `.agents/skills/<name>` points at, relative so it works in every checkout."""
    return Path('..') / '..' / '.claude' / 'skills' / name


def problems(root=ROOT):
    """What is out of step: a skill with no link, a link pointing elsewhere, a copy, a link to nothing."""
    mirror = root / '.agents' / 'skills'
    found = []
    names = skills(root)
    for name in names:
        link = mirror / name
        if not link.is_symlink():
            found.append(f'.agents/skills/{name} is {"a copy, not a link" if link.exists() else "missing"}')
        elif Path(link.readlink()) != target(name):
            found.append(f'.agents/skills/{name} points at {link.readlink()}, not {target(name)}')
    if mirror.is_dir():
        for entry in sorted(mirror.iterdir()):
            if entry.name not in names and not entry.name.startswith('.'):
                found.append(f'.agents/skills/{entry.name} has no skill in .claude/skills')
    return found


def sync(root=ROOT, log=print):
    mirror = root / '.agents' / 'skills'
    mirror.mkdir(parents=True, exist_ok=True)
    names = skills(root)
    stamp = time.strftime('%Y%m%d-%H%M%S')
    for name in names:
        link = mirror / name
        if link.is_symlink() and Path(link.readlink()) == target(name):
            continue
        if link.is_symlink():
            link.unlink()
        elif link.exists():
            kept = root / '.local' / 'skills-before-sync' / f'{name}-{stamp}'
            kept.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(link), str(kept))
            log(f'moved the old copy of {name} to {kept.relative_to(root)}')
        link.symlink_to(target(name), target_is_directory=True)
        log(f'linked .agents/skills/{name} → {target(name)}')
    for entry in sorted(mirror.iterdir()):
        if entry.name in names or entry.name.startswith('.'):
            continue
        if entry.is_symlink():
            entry.unlink()
            log(f'removed .agents/skills/{entry.name} (no such skill now)')
        else:
            kept = root / '.local' / 'skills-before-sync' / f'{entry.name}-{stamp}'
            kept.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(entry), str(kept))
            log(f'moved .agents/skills/{entry.name} (no such skill now) to {kept.relative_to(root)}')


def main(argv=None):
    parser = argparse.ArgumentParser(description='Link every .claude/skills skill into .agents/skills for other agents.')
    parser.add_argument('--check', action='store_true', help='only say what is out of step (exit 1 if anything is)')
    args = parser.parse_args(argv)
    if args.check:
        found = problems()
        for line in found:
            print(line)
        if found:
            print('Run: python3 scripts/sync_skills.py')
        return 1 if found else 0
    sync()
    return 0


if __name__ == '__main__':
    sys.exit(main())
