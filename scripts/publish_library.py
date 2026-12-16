#!/usr/bin/env python3
"""Put the public library's packs on Cloudflare R2, then read them back over HTTPS (lane library-packs,
decision 252; the author chose R2 on 2026-12-06).

    python3 scripts/publish_library.py init                    # write the keys file to fill in, if missing
    python3 scripts/publish_library.py upload <packs-dir>      # check, upload each pack, then the manifest
    python3 scripts/publish_library.py verify <packs-dir>      # the public copy against the folder
    python3 scripts/publish_library.py verify <packs-dir> --full   # and download every pack to check it

The packs folder is what `public_library.py --packs <dir>` writes. `upload` runs `--packs-check` on it
first and refuses a folder that fails. It sends every pack before the manifest, so the manifest at the
public address never names a pack that isn't there yet; a pack's name carries its hash, so one already
up is left alone. Packs are kept for a year in caches (they never change under a name), the manifest
never (a new library is seen at once). Nothing is deleted from the bucket.

The keys live in ~/.config/words-of-life/r2.env (WOL_R2_ENV names another file), never in Git:

    R2_ACCOUNT_ID=…           the Cloudflare account (its S3 address is <id>.r2.cloudflarestorage.com)
    R2_ACCESS_KEY_ID=…        an R2 API token's two halves, Object Read & Write on the bucket only
    R2_SECRET_ACCESS_KEY=…
    R2_BUCKET=…               the bucket's name
    R2_PUBLIC_URL=https://…   where the bucket is read from (its r2.dev address or a custom domain)

rclone does the upload (S3 multipart: the library's pack is larger than wrangler's 300 MiB limit). It is
given the keys through its environment only, with no config file read or written, and nothing this
prints holds a key: rclone's own messages have any key value cut out before they are shown.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import public_library  # noqa: E402

KEYS_FILE = Path('~/.config/words-of-life/r2.env')
FIELDS = ('R2_ACCOUNT_ID', 'R2_ACCESS_KEY_ID', 'R2_SECRET_ACCESS_KEY', 'R2_BUCKET', 'R2_PUBLIC_URL')
SECRETS = ('R2_ACCESS_KEY_ID', 'R2_SECRET_ACCESS_KEY')
PLACEHOLDER = 'fill-in'
REMOTE = 'wolr2'
PACK_HEADERS = ('Cache-Control: public, max-age=31536000, immutable', 'Content-Type: application/x-xz')
MANIFEST_HEADERS = ('Cache-Control: no-cache', 'Content-Type: application/json')
USER_AGENT = 'words-of-life-publish/1'
TIMEOUT = 60


class Refused(Exception):
    """A step that stops the run, said in plain words (never with a key in it)."""


def keys_path() -> Path:
    return Path(os.environ.get('WOL_R2_ENV') or KEYS_FILE).expanduser()


def init(path: Path, account_id: str = '', bucket: str = '', public_url: str = '') -> str:
    """Writes the keys file with each field to fill, readable by its owner only. An existing file is
    only completed: a field already filled is never replaced."""
    path.parent.mkdir(parents=True, exist_ok=True)
    have = read_keys(path, require=False) if path.exists() else {}
    given = {'R2_ACCOUNT_ID': account_id, 'R2_BUCKET': bucket, 'R2_PUBLIC_URL': public_url}
    lines = ['# Words of Life: where the public library packs go (scripts/publish_library.py). Never in Git.']
    for field in FIELDS:
        value = have.get(field) or given.get(field) or PLACEHOLDER
        lines.append(f'{field}={value}')
    path.write_text('\n'.join(lines) + '\n')
    path.chmod(0o600)
    left = [f for f in FIELDS if (have.get(f) or given.get(f) or PLACEHOLDER) == PLACEHOLDER]
    return 'all filled in' if not left else 'still to fill in: ' + ', '.join(left)


def read_keys(path: Path, require: bool = True) -> dict[str, str]:
    if not path.exists():
        raise Refused(f'no keys file at {path}: run `init` first')
    keys = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if not line or line.startswith('#') or '=' not in line:
            continue
        name, value = line.split('=', 1)
        keys[name.strip()] = value.strip().strip('"').strip("'")
    if require:
        missing = [f for f in FIELDS if keys.get(f, PLACEHOLDER) in ('', PLACEHOLDER)]
        if missing:
            raise Refused(f'{path} still needs: ' + ', '.join(missing))
        public_address(keys)
    return keys


def public_address(keys: dict[str, str]) -> str:
    """The public base address, as the app will be given it: HTTPS, or plain http to this Mac only
    (the local check of this script)."""
    url = keys['R2_PUBLIC_URL'].rstrip('/')
    parts = urllib.parse.urlsplit(url)
    local = parts.scheme == 'http' and parts.hostname in ('127.0.0.1', 'localhost')
    if not (parts.scheme == 'https' or local) or not parts.hostname or parts.query or parts.fragment:
        raise Refused('R2_PUBLIC_URL must be an https:// address with no query')
    return url


def rclone_env(keys: dict[str, str]) -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if not k.startswith('RCLONE_')}
    prefix = f'RCLONE_CONFIG_{REMOTE.upper()}_'
    env.update({
        prefix + 'TYPE': 's3',
        prefix + 'PROVIDER': keys.get('R2_PROVIDER', 'Cloudflare'),
        prefix + 'ACCESS_KEY_ID': keys['R2_ACCESS_KEY_ID'],
        prefix + 'SECRET_ACCESS_KEY': keys['R2_SECRET_ACCESS_KEY'],
        prefix + 'ENDPOINT': keys.get('R2_ENDPOINT') or f'https://{keys["R2_ACCOUNT_ID"]}.r2.cloudflarestorage.com',
        prefix + 'REGION': 'auto',
        prefix + 'NO_CHECK_BUCKET': 'true',
    })
    return env


def scrub(text: str, keys: dict[str, str]) -> str:
    for field in SECRETS:
        value = keys.get(field, '')
        if len(value) >= 4:
            text = text.replace(value, '<hidden>')
    return text


def rclone(args: list[str], keys: dict[str, str]) -> str:
    try:
        done = subprocess.run(['rclone', '--config', '', *args], env=rclone_env(keys),
                              capture_output=True, text=True)
    except FileNotFoundError:
        raise Refused('rclone is not installed (brew install rclone)') from None
    if done.returncode != 0:
        raise Refused('rclone stopped: ' + scrub((done.stderr or done.stdout).strip()[-1500:], keys))
    return scrub(done.stdout, keys)


def load_manifest(folder: Path) -> dict:
    return json.loads((folder / public_library.PACKS_MANIFEST).read_text())


def upload(folder: Path, keys: dict[str, str], say=print) -> list[str]:
    """Checks the folder, then sends each pack and the manifest last. Returns what it sent, in order."""
    folder = folder.expanduser().resolve()
    problems = public_library.check_packs(folder)
    if problems:
        raise Refused('the packs folder fails its check, nothing sent:\n  ' + '\n  '.join(problems))
    manifest = load_manifest(folder)
    bucket = keys['R2_BUCKET']
    sent = []
    for entry in manifest['files']:
        name = entry['url']
        say(f'pack {name} ({entry["pack_bytes"] / 1e6:.1f} MB)')
        rclone(['copyto', str(folder / name), f'{REMOTE}:{bucket}/{name}', '--size-only',
                *[a for h in PACK_HEADERS for a in ('--header-upload', h)]], keys)
        sent.append(name)
    say(f'{public_library.PACKS_MANIFEST} (version {manifest["version"]}), last')
    rclone(['copyto', str(folder / public_library.PACKS_MANIFEST), f'{REMOTE}:{bucket}/{public_library.PACKS_MANIFEST}',
            *[a for h in MANIFEST_HEADERS for a in ('--header-upload', h)]], keys)
    sent.append(public_library.PACKS_MANIFEST)
    return sent


def fetch(url: str, method: str = 'GET'):
    request = urllib.request.Request(url, method=method, headers={'User-Agent': USER_AGENT, 'Cache-Control': 'no-cache'})
    return urllib.request.urlopen(request, timeout=TIMEOUT)


def verify(folder: Path, base: str, full: bool = False, say=print) -> list[str]:
    """The public copy against the folder: the manifest byte for byte, each pack's size (and with
    `full`, its SHA-256 after downloading it). Returns the problems, naming files only."""
    folder = folder.expanduser().resolve()
    local = (folder / public_library.PACKS_MANIFEST).read_bytes()
    problems = []
    try:
        with fetch(f'{base}/{public_library.PACKS_MANIFEST}') as response:
            remote = response.read(2 << 20)
    except OSError as error:
        return [f'{public_library.PACKS_MANIFEST} could not be read from {base}: {error}']
    if remote != local:
        problems.append(f'{public_library.PACKS_MANIFEST} at {base} is not the folder\'s')
    for entry in json.loads(local)['files']:
        url = f'{base}/{entry["url"]}'
        try:
            if full:
                digest, size = hashlib.sha256(), 0
                with fetch(url) as response:
                    while chunk := response.read(public_library.CHUNK):
                        digest.update(chunk)
                        size += len(chunk)
                ok = size == entry['pack_bytes'] and digest.hexdigest() == entry['pack_sha256']
            else:
                with fetch(url, 'HEAD') as response:
                    size = int(response.headers.get('Content-Length', -1))
                ok = size == entry['pack_bytes']
        except OSError as error:
            problems.append(f'{entry["url"]} could not be read: {error}')
            continue
        if ok:
            say(f'ok {entry["url"]}')
        else:
            problems.append(f'{entry["url"]} is not the pack the manifest describes (size{" or SHA-256" if full else ""})')
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('init', help='write the keys file to fill in')
    p.add_argument('--account-id', default='')
    p.add_argument('--bucket', default='')
    p.add_argument('--public-url', default='')
    p = sub.add_parser('upload', help='check a packs folder, upload its packs, then its manifest')
    p.add_argument('folder', type=Path)
    p = sub.add_parser('verify', help='read the public copy back and compare it with the folder')
    p.add_argument('folder', type=Path)
    p.add_argument('--full', action='store_true', help='download every pack and check its SHA-256')
    args = parser.parse_args(argv)
    try:
        if args.command == 'init':
            path = keys_path()
            print(f'{path}: {init(path, args.account_id, args.bucket, args.public_url)}')
            return 0
        keys = read_keys(keys_path())
        if args.command == 'upload':
            sent = upload(args.folder, keys)
            print(f'sent {len(sent)} files to {keys["R2_BUCKET"]}; next: verify')
            return 0
        problems = verify(args.folder, public_address(keys), full=args.full)
        for problem in problems:
            print(f'PROBLEM {problem}')
        print('the public copy matches the folder' if not problems else f'{len(problems)} problems')
        return 1 if problems else 0
    except Refused as refusal:
        print(f'refused: {refusal}', file=sys.stderr)
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
