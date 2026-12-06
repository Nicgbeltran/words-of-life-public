#!/usr/bin/env python3
"""Unregisters build copies of Words of Life from LaunchServices, keeping the installed app.

On macOS 27 Spotlight refuses a development-signed app's index writes when it can't check every
app registered under the same bundle id: corespotlightd logs "Rejecting bundle ID … from
development client … cannot rule out a higher-provenance claimant (claimant list may be
truncated)", and CSSearchableIndex calls fail with CSIndexErrorDomain -1003. Every Mac build
registers its copy (Xcode's RegisterWithLaunchServices step, `lsregister -f -R -trusted`; no build
setting turns it off), and iOS builds were registered too. On 2026-10-20 the task tracker, with 111 copies,
had every Spotlight write refused from 12:06; Words of Life had 194 copies of
its bundle id (it writes to Spotlight for prayer requests and windows).

release.sh and run-mac.sh run this after installing. Only copies under a --root folder are
touched (the main checkout, the landing worktree, Xcode's DerivedData), and with --gone any copy
whose app no longer exists anywhere (worktrees made beside the main checkout and deleted since,
erased simulators: 48 of the 194), so the installed app and the system's own entries (iPhone
Mirroring's placeholders) stay. Nothing is deleted. A build or a test copy opened by its path is
registered again; the next install prunes it.

    python3 -I native/tools/prune-launch-services.py --keep ~/Applications/"Words of Life.app" \
        --root "<main checkout>" --root ~/Library/Developer/Xcode/DerivedData [--gone] [--dry-run]
"""
import argparse
import os
import re
import subprocess
import sys

# Whose build this is (native/Identity.xcconfig, docs/identity.md); by path, since -I leaves the checkout off sys.path.
sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
from server import identity  # noqa: E402

LSREGISTER = ("/System/Library/Frameworks/CoreServices.framework/Frameworks/"
              "LaunchServices.framework/Support/lsregister")
SEPARATOR = "-" * 80


def registered(dump, bundle_id):
    """The paths `lsregister -dump` lists for exactly this bundle id (not its extensions')."""
    paths = []
    for record in dump.split(SEPARATOR):
        ident = re.search(r"^identifier:\s+(\S+)\s*$", record, re.M)
        path = re.search(r"^path:\s+(.+?)(?: \(0x[0-9a-f]+\))?\s*$", record, re.M)
        if ident and path and ident.group(1) == bundle_id:
            paths.append(path.group(1))
    return paths


def stale(paths, keep, roots, gone=False, exists=os.path.exists):
    """The copies to unregister: inside one of the roots (or, with `gone`, no longer on disk), and
    never the kept one."""
    keep = os.path.realpath(keep)
    roots = [os.path.realpath(r).rstrip("/") + "/" for r in roots]
    picked = []
    for path in paths:
        real = os.path.realpath(path)
        if real == keep or path in picked:
            continue
        if any(real.startswith(root) for root in roots) or (gone and not exists(path)):
            picked.append(path)
    return picked


def prune(dump, bundle_id, keep, roots, run, dry_run=False, gone=False, exists=os.path.exists):
    """Unregisters the stale copies through `run`; returns (pruned, failed)."""
    pruned, failed = [], []
    for path in stale(registered(dump, bundle_id), keep, roots, gone, exists):
        if dry_run or run(["-u", path]):
            pruned.append(path)
        else:
            failed.append(path)
    return pruned, failed


def lsregister(args):
    return subprocess.run([LSREGISTER, *args], capture_output=True).returncode == 0


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--bundle-id", default=identity.BUNDLE_ID)
    parser.add_argument("--keep", required=True, help="the installed app, which stays registered")
    parser.add_argument("--root", action="append", required=True,
                        help="a folder whose copies are unregistered (repeatable)")
    parser.add_argument("--gone", action="store_true",
                        help="also copies whose app no longer exists, wherever they were")
    parser.add_argument("--dry-run", action="store_true", help="list them, change nothing")
    args = parser.parse_args(argv)
    dump = subprocess.run([LSREGISTER, "-dump"], capture_output=True, text=True, errors="replace").stdout
    if not dump:
        print("lsregister -dump gave nothing; LaunchServices left as it was", file=sys.stderr)
        return 1
    pruned, failed = prune(dump, args.bundle_id, args.keep, args.root, lsregister, args.dry_run, args.gone)
    verb = "Would unregister" if args.dry_run else "Unregistered"
    print(f"{verb} {len(pruned)} build copies of {args.bundle_id} from LaunchServices"
          f"{f'; {len(failed)} failed' if failed else ''}.")
    for path in pruned if args.dry_run else failed:
        print(f"  {path}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
