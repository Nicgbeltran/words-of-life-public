#!/usr/bin/env python3
"""Download the free library and the study Bible for the public edition.

The library (Bibles, commentaries, dictionaries, classic books, sermons) is too big for git, so it is
attached to a release of the public repository. This downloads it, checks every file against the
SHA-256 written in scripts/public_library_release.json, and puts it where the public apps bundle it:

    python3 scripts/fetch_library.py            # about 2.5 GB on disk when it is done
    python3 scripts/fetch_library.py --from <folder>   # from packs already downloaded

native/build/public-library/ gets the library and native/build/public-bible/ the Berean Standard
Bible's chapters, made from it (scripts/bsb_chapters.py). docs/library.md lists every work and its
terms: the MIT licence is for the code only. Standard library only; the download uses curl.

For whoever publishes a library: `--pin <packs folder> --repository <GitHub id>` writes
scripts/public_library_release.json from the packs `public_library.py --packs` made.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import lzma
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PIN = ROOT / 'scripts' / 'public_library_release.json'
OUT = ROOT / 'native' / 'build' / 'public-library'
NAME = re.compile(r'[a-z0-9-]+\.sqlite3')
PACK = re.compile(r'[a-z0-9-]+\.sqlite3\.[0-9a-f]{16}\.xz')
CHUNK = 1 << 20


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(CHUNK), b''):
            digest.update(chunk)
    return digest.hexdigest()


def checked(pin: dict) -> dict:
    """The pin, refused when a name in it could write anywhere but the library's own folder."""
    for entry in pin['files']:
        if not NAME.fullmatch(entry['name']) or not PACK.fullmatch(entry['url']):
            raise SystemExit(f'{PIN.name} names a file this script does not write: {entry["name"]}')
    return pin


def curl(url: str, to: Path, quiet: bool = False) -> None:
    command = ['curl', '-fL', '--proto', '=https', '--proto-redir', '=https', '--retry', '3', '-o', str(to)]
    command.append('-sS' if quiet else '--progress-bar')
    if subprocess.run(command + [url]).returncode:
        raise SystemExit(f'could not download {url}')


def release_assets(pin: dict, work: Path) -> dict[str, str]:
    """Each asset's address, asked of GitHub by the repository's number, so a fork or a zip of the
    source finds the same library."""
    listing = work / 'release.json'
    curl(f"https://api.github.com/repositories/{int(pin['repository'])}/releases/tags/{pin['tag']}", listing, quiet=True)
    return {a['name']: a['browser_download_url'] for a in json.loads(listing.read_text(encoding='utf-8'))['assets']}


def unpack(pack: Path, to: Path, entry: dict) -> None:
    """Expands a checked pack, stopping past the size the pin gives, and checks what came out."""
    digest, size = hashlib.sha256(), 0
    with lzma.open(pack, 'rb') as source, open(to, 'wb') as out:
        for chunk in iter(lambda: source.read(CHUNK), b''):
            size += len(chunk)
            if size > entry['bytes']:
                break
            digest.update(chunk)
            out.write(chunk)
    if size != entry['bytes'] or digest.hexdigest() != entry['sha256']:
        to.unlink()
        raise SystemExit(f'{entry["name"]} is not the file it should be (size or SHA-256); nothing was kept')


def fetch(pin: dict, out: Path, packs: Path | None = None) -> None:
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        work = Path(tmp)
        addresses = None
        for entry in checked(pin)['files']:
            target = out / entry['name']
            if target.exists() and target.stat().st_size == entry['bytes'] and sha256(target) == entry['sha256']:
                print(f"{entry['name']}: already here")
                continue
            if packs:
                pack = packs / entry['url']
            else:
                addresses = addresses or release_assets(pin, work)
                if entry['url'] not in addresses:
                    raise SystemExit(f"the release {pin['tag']} has no {entry['url']}")
                pack = work / entry['url']
                print(f"{entry['name']}: downloading {entry['pack_bytes'] / 1e6:,.0f} MB")
                curl(addresses[entry['url']], pack)
            if pack.stat().st_size != entry['pack_bytes'] or sha256(pack) != entry['pack_sha256']:
                raise SystemExit(f"{entry['url']} is not the file it should be (size or SHA-256); nothing was kept")
            unpack(pack, work / entry['name'], entry)
            shutil.move(str(work / entry['name']), str(target))
            if not packs:
                pack.unlink()
            print(f"{entry['name']}: ready")
    listed = {e['name'] for e in pin['files']}
    for old in out.glob('*.sqlite3'):
        if old.name not in listed:
            old.unlink()
    # What the app reads to know how new its library is (public_library.write_library_manifest).
    (out / 'library.json').write_text(json.dumps({
        'format': 1, 'version': pin['version'],
        'files': [{k: e[k] for k in ('name', 'bytes', 'sha256')} for e in pin['files']]}, indent=1) + '\n', encoding='utf-8')


def write_pin(packs: Path, repository: int, to: Path = PIN) -> dict:
    manifest = json.loads((packs / 'manifest.json').read_text(encoding='utf-8'))
    pin = {'repository': repository, 'tag': 'library-' + manifest['version'], 'version': manifest['version'],
           'files': manifest['files']}
    to.write_text(json.dumps(checked(pin), indent=1) + '\n', encoding='utf-8')
    return pin


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--out', type=Path, default=OUT)
    parser.add_argument('--from', dest='packs', type=Path, metavar='DIR', help='use packs already in this folder')
    parser.add_argument('--pin', type=Path, metavar='DIR', help=f'write {PIN.name} from a folder of packs')
    parser.add_argument('--repository', type=int, help="with --pin: the public repository's GitHub id")
    args = parser.parse_args(argv)
    if args.pin:
        if not args.repository:
            parser.error('--pin needs --repository')
        print('pinned ' + write_pin(args.pin, args.repository)['tag'])
        return 0
    fetch(json.loads(PIN.read_text(encoding='utf-8')), args.out, args.packs)
    if args.out == OUT:
        subprocess.run([sys.executable, str(ROOT / 'scripts' / 'bsb_chapters.py')], check=True)
    print('The library is in ' + str(args.out))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
