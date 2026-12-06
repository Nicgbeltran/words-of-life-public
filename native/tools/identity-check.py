#!/usr/bin/env python3
"""Prove that the built apps' identity didn't move (lane identity-file, docs/identity.md).

The author's devices run these apps on his real study, synced through one iCloud container and signed
by one team. A change to how the identifiers are *written* (native/Identity.xcconfig,
Model/AppIdentity.swift) must leave what Xcode *resolves* exactly as it was. Four steps:

  capture <dir>            After `xcodegen generate`: every resolved build setting of every target
                           in every configuration (xcodebuild -showBuildSettings -json), each
                           target's entitlements file and each generated Info.plist, as XcodeGen
                           wrote them. Paths under the checkout are written as <ROOT>, so a capture
                           made in another checkout (the commit before a change) compares.
  compare <before> <after> Every setting of every target and configuration must be equal. The only
                           differences allowed: settings named WOL_* (the identity file's own), and,
                           inside entitlements and Info.plist files, a literal that became a
                           $(WOL_…) or $(PRODUCT_BUNDLE_IDENTIFIER) reference: each side's file is
                           expanded with its own capture's resolved settings for each target that
                           uses it, and the two results must be equal.
  products <before> <derived data>...
                           What Xcode really wrote into builds of the changed tree: each bundle's
                           processed Info.plist (CFBundleIdentifier, CFBundleURLTypes) and its
                           processed entitlements (the .xcent files beside the build's
                           intermediates, and `codesign -d --entitlements` for a signed bundle)
                           against the before capture's literal values. No $( may be left in them,
                           and what signing adds must name the before capture's team and bundle id.
  signed <app> <app>       Two signed copies of one app, the installed one and a build of the changed
                           tree: each bundle's id and its entitlements as `codesign -d` reads them,
                           the app's and each extension's inside it (get-task-allow apart: it says
                           Debug or Release).

It builds nothing and runs no app. Exit status 0 only when everything matched.
"""
from __future__ import annotations

import argparse
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path

NATIVE = Path(__file__).resolve().parent.parent
ROOT = NATIVE.parent
PROJECT = NATIVE / "WordsOfLife.xcodeproj"
REFERENCE = re.compile(r"\$\(([A-Za-z_][A-Za-z0-9_]*)\)")
# What signing adds by itself to a bundle's entitlements (never written in a .entitlements file).
SIGNING_ADDS = {
    "application-identifier", "com.apple.application-identifier", "com.apple.developer.team-identifier",
    "get-task-allow", "com.apple.security.get-task-allow", "keychain-access-groups",
}


def run(*command: str) -> str:
    return subprocess.run(command, cwd=NATIVE, check=True, capture_output=True, text=True).stdout


def rooted(value):
    """The checkout's own path out of a value, so two checkouts' captures compare."""
    if isinstance(value, str):
        # Xcode may name a checkout under /private/tmp or /private/var by its /tmp or /var alias.
        # The full path first, so its alias never matches inside it.
        for spelling in dict.fromkeys((str(ROOT), str(ROOT).removeprefix("/private"))):
            value = value.replace(spelling, "<ROOT>")
        return value
    if isinstance(value, list):
        return [rooted(item) for item in value]
    if isinstance(value, dict):
        return {key: rooted(item) for key, item in value.items()}
    return value


def capture(out: Path) -> int:
    out.mkdir(parents=True, exist_ok=True)
    listing = json.loads(run("xcodebuild", "-list", "-json", "-project", str(PROJECT)))["project"]
    settings: dict[str, dict] = {}
    for target in listing["targets"]:
        for configuration in listing["configurations"]:
            answer = json.loads(run("xcodebuild", "-project", str(PROJECT), "-target", target,
                                    "-configuration", configuration, "-showBuildSettings", "-json"))
            mine = [entry for entry in answer if entry.get("target") == target]
            if len(mine) != 1:
                print(f"identity-check: {target} {configuration}: {len(mine)} answers, expected 1", file=sys.stderr)
                return 2
            settings[f"{target}/{configuration}"] = rooted(mine[0]["buildSettings"])
            print(f"captured {target} {configuration}: {len(mine[0]['buildSettings'])} settings")
    files: dict[str, dict] = {}
    for key, resolved in settings.items():
        for setting in ("CODE_SIGN_ENTITLEMENTS", "INFOPLIST_FILE"):
            relative = resolved.get(setting)
            if not relative:
                continue
            path = NATIVE / relative
            if not path.is_file():
                print(f"identity-check: {key}: {setting} names {relative}, which isn't there", file=sys.stderr)
                return 2
            files[f"native/{relative}"] = {"text": path.read_text(), "plist": plistlib.loads(path.read_bytes())}
    (out / "settings.json").write_text(json.dumps(settings, indent=1, sort_keys=True))
    (out / "files.json").write_text(json.dumps(files, indent=1, sort_keys=True))
    print(f"captured {len(settings)} target/configuration pairs and {len(files)} entitlements and Info.plist files into {out}")
    return 0


def load(folder: Path) -> tuple[dict, dict]:
    return json.loads((folder / "settings.json").read_text()), json.loads((folder / "files.json").read_text())


def expand(value, resolved: dict):
    """`value` with each $(NAME) replaced from a target's resolved settings; None if one is unknown."""
    if isinstance(value, str):
        missing = [name for name in REFERENCE.findall(value) if name not in resolved]
        if missing:
            return None
        return REFERENCE.sub(lambda found: str(resolved[found.group(1)]), value)
    if isinstance(value, list):
        items = [expand(item, resolved) for item in value]
        return None if any(item is None for item in items) else items
    if isinstance(value, dict):
        items = {key: expand(item, resolved) for key, item in value.items()}
        return None if any(item is None for item in items.values()) else items
    return value


def users_of(relative: str, settings: dict) -> list[str]:
    """The target/configuration pairs whose entitlements or Info.plist is this file."""
    name = relative.removeprefix("native/")
    return [key for key, resolved in settings.items()
            if name in (resolved.get("CODE_SIGN_ENTITLEMENTS"), resolved.get("INFOPLIST_FILE"))]


def compare(before: Path, after: Path) -> int:
    old_settings, old_files = load(before)
    new_settings, new_files = load(after)
    problems: list[str] = []
    added: set[str] = set()
    if set(old_settings) != set(new_settings):
        problems.append(f"targets or configurations differ: {sorted(set(old_settings) ^ set(new_settings))}")
    compared = 0
    for key in sorted(set(old_settings) & set(new_settings)):
        old, new = old_settings[key], new_settings[key]
        for name in sorted(set(old) | set(new)):
            if name.startswith("WOL_"):
                if name not in old:
                    added.add(name)
                elif old.get(name) != new.get(name):
                    problems.append(f"{key}: {name}: {old.get(name)!r} became {new.get(name)!r}")
                continue
            compared += 1
            if old.get(name) != new.get(name):
                problems.append(f"{key}: {name}: {old.get(name)!r} became {new.get(name)!r}")
    if set(old_files) != set(new_files):
        problems.append(f"entitlements or Info.plist files differ: {sorted(set(old_files) ^ set(new_files))}")
    literal = referenced = 0
    for relative in sorted(set(old_files) & set(new_files)):
        old_plist, new_plist = old_files[relative]["plist"], new_files[relative]["plist"]
        if old_plist == new_plist:
            literal += 1
            continue
        users = users_of(relative, new_settings)
        if not users:
            problems.append(f"{relative}: changed, and no target uses it")
            continue
        same = True
        for key in users:
            # Both sides expanded, each with its own capture's settings: the files already held
            # $(PRODUCT_NAME) and the like before, and those must resolve as they did too.
            was = expand(old_plist, old_settings.get(key, {}))
            now = expand(new_plist, new_settings[key])
            if was is None or now is None or was != now:
                same = False
                problems.append(f"{relative} as {key} resolves it: {json.dumps(now, sort_keys=True)} "
                                f"is not what it was: {json.dumps(was, sort_keys=True)}")
        referenced += same
    for problem in problems:
        print(f"DIFFERENT  {problem}")
    print(f"compared {compared} resolved settings over {len(old_settings)} target/configuration pairs; "
          f"{literal} entitlements and Info.plist files identical as written, {referenced} identical once their "
          f"$(…) references are expanded with the target's resolved settings; "
          f"new settings: {', '.join(sorted(added)) or 'none'}")
    print("IDENTICAL" if not problems else f"NOT IDENTICAL: {len(problems)} differences")
    return 1 if problems else 0


def plist_bytes(value) -> bytes:
    return plistlib.dumps(value, fmt=plistlib.FMT_XML, sort_keys=True)


def read_plist(path: Path):
    return plistlib.loads(path.read_bytes())


def signed_entitlements(bundle: Path):
    """A signed bundle's entitlements as codesign reads them back, or None when it has none."""
    answer = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)],
                            capture_output=True)
    if answer.returncode != 0 or not answer.stdout.strip():
        return None
    return plistlib.loads(answer.stdout)


def signing_wrong(found: dict, resolved: dict) -> list[str]:
    """What signing added must name the team and bundle id the target resolved to before."""
    team, bundle = resolved["DEVELOPMENT_TEAM"], resolved["PRODUCT_BUNDLE_IDENTIFIER"]
    wrong = []
    for key in ("application-identifier", "com.apple.application-identifier"):
        if key in found and found[key] != f"{team}.{bundle}":
            wrong.append(f"{key} is {found[key]!r}, not {team}.{bundle}")
    if found.get("com.apple.developer.team-identifier", team) != team:
        wrong.append(f"team identifier is {found['com.apple.developer.team-identifier']!r}, not {team}")
    for group in found.get("keychain-access-groups", []):
        if not group.startswith(team + "."):
            wrong.append(f"keychain group {group!r} isn't the team's")
    return wrong


def bundles_in(app: Path) -> dict[str, Path]:
    """A signed app and the extensions inside it, by their place in the app."""
    found = {".": app}
    for inner in sorted(app.rglob("*.appex")):
        found[str(inner.relative_to(app))] = inner
    return found


def signed(before: Path, after: Path) -> int:
    """Two signed copies of one app (the installed one, a build of the changed tree), as codesign reads them."""
    problems: list[str] = []
    old, new = bundles_in(before), bundles_in(after)
    if set(old) != set(new):
        problems.append(f"the bundles inside differ: {sorted(set(old) ^ set(new))}")
    for place in sorted(set(old) & set(new)):
        was, now = signed_entitlements(old[place]), signed_entitlements(new[place])
        if was is None or now is None:
            problems.append(f"{place}: {'the first' if was is None else 'the second'} copy has no signed entitlements to read")
            continue
        # get-task-allow says Debug or Release, not whose app it is.
        configuration = {"get-task-allow", "com.apple.security.get-task-allow"}
        left = {k: v for k, v in was.items() if k not in configuration}
        right = {k: v for k, v in now.items() if k not in configuration}
        same = plist_bytes(left) == plist_bytes(right)
        if not same:
            problems.append(f"{place}: {json.dumps(right, sort_keys=True)} is not {json.dumps(left, sort_keys=True)}")
        ids = [read_plist(next(p for p in (b / "Info.plist", b / "Contents" / "Info.plist") if p.is_file())).get("CFBundleIdentifier")
               for b in (old[place], new[place])]
        if ids[0] != ids[1]:
            problems.append(f"{place}: bundle id {ids[1]!r} is not {ids[0]!r}")
        skipped = sorted((set(was) | set(now)) & configuration)
        print(f"checked  {place}: bundle id {ids[1]}; {len(right)} signed entitlements "
              f"{'identical' if same else 'DIFFERENT'}" + (f" (not compared: {skipped})" if skipped else ""))
    for problem in problems:
        print(f"DIFFERENT  {problem}")
    print("IDENTICAL" if not problems else f"NOT IDENTICAL: {len(problems)} differences")
    return 1 if problems else 0


def products(before: Path, derived: list[Path]) -> int:
    old_settings, old_files = load(before)
    problems: list[str] = []
    checked: list[str] = []
    for data in derived:
        intermediates = data / "Build" / "Intermediates.noindex" / "WordsOfLife.build"
        built = data / "Build" / "Products"
        if not built.is_dir():
            problems.append(f"{data}: no Build/Products")
            continue
        for key, resolved in sorted(old_settings.items()):
            target, configuration = key.split("/")
            for flavour in sorted(built.glob(f"{configuration}*")):
                bundle = flavour / resolved["FULL_PRODUCT_NAME"]
                suffix = flavour.name.removeprefix(configuration)          # "", "-iphonesimulator", "-iphoneos"
                platform = resolved.get("EFFECTIVE_PLATFORM_NAME", "")
                # A Mac target's folder has no suffix; an iOS target's is the device's or the simulator's.
                if (suffix == "") != (platform == ""):
                    continue
                if not bundle.is_dir():
                    # A UI test bundle is built inside its runner app.
                    bundle = next(iter(sorted(flavour.glob(f"*-Runner.app/PlugIns/{bundle.name}"))), bundle)
                if not bundle.is_dir():
                    continue
                # Two targets can share a product's name (the app and its public edition on the Mac):
                # the bundle is this target's only if this target's intermediates are there too.
                work = intermediates / flavour.name / f"{target}.build"
                if not work.is_dir():
                    continue
                label = f"{data.name}/{flavour.name}/{bundle.name} ({target})"
                info_path = next((p for p in (bundle / "Info.plist", bundle / "Contents" / "Info.plist") if p.is_file()), None)
                if info_path is None:
                    problems.append(f"{label}: no processed Info.plist")
                    continue
                info = read_plist(info_path)
                if b"$(" in plist_bytes(info):
                    problems.append(f"{label}: an unexpanded $( is left in its Info.plist")
                if info.get("CFBundleIdentifier") != resolved["PRODUCT_BUNDLE_IDENTIFIER"]:
                    problems.append(f"{label}: CFBundleIdentifier {info.get('CFBundleIdentifier')!r}, "
                                    f"was {resolved['PRODUCT_BUNDLE_IDENTIFIER']!r}")
                wrote = [f"CFBundleIdentifier {info.get('CFBundleIdentifier')}"]
                source = old_files.get(f"native/{resolved.get('INFOPLIST_FILE')}", {}).get("plist", {})
                for name in ("CFBundleURLTypes", "NSExtension", "NSServices"):
                    if name in source or name in info:
                        if plist_bytes(info.get(name)) != plist_bytes(expand(source.get(name), resolved)):
                            problems.append(f"{label}: {name} {info.get(name)!r}, was {source.get(name)!r}")
                        wrote.append(name)
                expected = old_files.get(f"native/{resolved.get('CODE_SIGN_ENTITLEMENTS')}", {}).get("plist")
                sources: dict[str, dict] = {}
                for xcent in sorted(work.glob("*.xcent")):
                    sources[xcent.name] = read_plist(xcent)
                from_signature = signed_entitlements(bundle)
                if from_signature is not None:
                    sources["codesign -d"] = from_signature
                if expected is not None:
                    if not sources:
                        wrote.append("entitlements NOT SEEN (unsigned build: no .xcent, no signature)")
                    carried = False
                    for name, found in sources.items():
                        if b"$(" in plist_bytes(found):
                            problems.append(f"{label}: an unexpanded $( is left in {name}")
                        # The simulator splits them: the plain .xcent holds only what signing adds, the
                        # -Simulated.xcent the file's own. A source holding none of the file's keys isn't the carrier.
                        if not set(expected) & set(found):
                            continue
                        carried = True
                        ours = {k: v for k, v in found.items() if k in expected}
                        extra = sorted(set(found) - set(expected))
                        if plist_bytes(ours) != plist_bytes(expected):
                            problems.append(f"{label}: {name} has {json.dumps(ours, sort_keys=True)}, "
                                            f"the file had {json.dumps(expected, sort_keys=True)}")
                        unknown = [k for k in extra if k not in SIGNING_ADDS]
                        if unknown:
                            problems.append(f"{label}: {name} has keys the file never had: {unknown}")
                        problems += [f"{label}: {name}: {wrong}" for wrong in signing_wrong(found, resolved)]
                        wrote.append(f"entitlements in {name}: {len(expected)} keys identical"
                                     + (f", signing added {extra}" if extra else ""))
                    if sources and not carried and expected:
                        problems.append(f"{label}: none of {sorted(sources)} carries the file's entitlements")
                checked.append(f"{label}: " + "; ".join(wrote))
    for line in checked:
        print(f"checked  {line}")
    for problem in problems:
        print(f"DIFFERENT  {problem}")
    if not checked:
        print("NOT IDENTICAL: no built bundle found")
        return 1
    print(f"{len(checked)} built bundles checked against {before}")
    print("IDENTICAL" if not problems else f"NOT IDENTICAL: {len(problems)} differences")
    return 1 if problems else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    steps = parser.add_subparsers(dest="step", required=True)
    steps.add_parser("capture").add_argument("out", type=Path)
    both = steps.add_parser("compare")
    both.add_argument("before", type=Path)
    both.add_argument("after", type=Path)
    built = steps.add_parser("products")
    built.add_argument("before", type=Path)
    built.add_argument("derived", type=Path, nargs="+")
    two = steps.add_parser("signed")
    two.add_argument("before", type=Path)
    two.add_argument("after", type=Path)
    args = parser.parse_args()
    if args.step == "signed":
        return signed(args.before.resolve(), args.after.resolve())
    if args.step == "capture":
        return capture(args.out.resolve())
    if args.step == "compare":
        return compare(args.before.resolve(), args.after.resolve())
    return products(args.before.resolve(), [path.resolve() for path in args.derived])


if __name__ == "__main__":
    raise SystemExit(main())
