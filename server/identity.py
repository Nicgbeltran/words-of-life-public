"""Whose build this is, for the Python tools: native/Identity.xcconfig, read once (docs/identity.md).

The Apple team, the bundle ids, the iCloud containers, the app groups and the devices are written in
that one file; the shell tools read it through native/tools/identity.sh, the Swift code through
Model/AppIdentity.swift. Names only, no secret: nothing here signs or reaches anything.

    from server import identity          # identity.BUNDLE_ID, identity.TEAM_ID, …
    python3 server/identity.py           # every NAME=value
    python3 server/identity.py WOL_BUNDLE_ID
"""
import re
import sys
from pathlib import Path

FILE = Path(__file__).resolve().parent.parent / 'native' / 'Identity.xcconfig'
EXAMPLE = FILE.with_name('Identity.example.xcconfig')
_LINE = re.compile(r'(WOL_[A-Z0-9_]+)\s*=(.*)')
_VALUE = re.compile(r'[A-Za-z0-9._$()-]+')
_REFERENCE = re.compile(r'\$\((WOL_[A-Z0-9_]+)\)')


def read(path=FILE):
    """The file's WOL_… lines in order, each $(WOL_…) replaced by the line above that set it."""
    values = {}
    for number, line in enumerate(Path(path).read_text().splitlines(), 1):
        found = _LINE.fullmatch(line.split('//', 1)[0].strip())
        if not found:
            continue
        name, value = found.group(1), found.group(2).strip()
        unknown = [ref for ref in _REFERENCE.findall(value) if ref not in values]
        if not _VALUE.fullmatch(value) or unknown or name in values:
            raise ValueError(f'{path}:{number}: {name} must be set once, to letters, digits, dots and '
                             f'hyphens or $(WOL_…) of a line above it')
        values[name] = _REFERENCE.sub(lambda ref: values[ref.group(1)], value)
        if '$' in values[name] or '(' in values[name] or ')' in values[name]:
            raise ValueError(f'{path}:{number}: {name} names a setting that is not a WOL_… line above it')
    return values


VALUES = read()
TEAM_ID = VALUES['WOL_TEAM_ID']
BUNDLE_PREFIX = VALUES['WOL_BUNDLE_PREFIX']
BUNDLE_ID = VALUES['WOL_BUNDLE_ID']
BUNDLE_ID_PUBLIC = VALUES['WOL_BUNDLE_ID_PUBLIC']
ICLOUD_CONTAINER = VALUES['WOL_ICLOUD_CONTAINER']
ICLOUD_CONTAINER_PUBLIC = VALUES['WOL_ICLOUD_CONTAINER_PUBLIC']
APP_GROUP = VALUES['WOL_APP_GROUP']
SLOTS_APP_GROUP = VALUES['WOL_SLOTS_APP_GROUP']
DEVICE_IPAD = VALUES['WOL_DEVICE_IPAD']
DEVICE_IPHONE = VALUES['WOL_DEVICE_IPHONE']
# The container's folder in iCloud Drive on the Mac (~/Library/Mobile Documents/<this>): dots as tildes.
ICLOUD_DRIVE_FOLDER = ICLOUD_CONTAINER.replace('.', '~')


if __name__ == '__main__':
    if len(sys.argv) > 2 or (len(sys.argv) == 2 and sys.argv[1] not in VALUES):
        sys.exit(f'usage: python3 server/identity.py [{" | ".join(VALUES)}]')
    print(VALUES[sys.argv[1]] if len(sys.argv) == 2 else '\n'.join(f'{name}={value}' for name, value in VALUES.items()))
