#!/usr/bin/env python3
"""Sorts a change by the files it touches: its track, the gate it needs and the lines it reaches.

Every ask used to pay the same price: the full release gate, about 100 minutes on a busy Mac,
whether it fixed a word or changed how ink is saved (lane fast-lane, docs/lanes/fast-lane.md).
The track is read from the changed files, so it is a check and not a judgment call, and land.sh
refuses to gate a branch more lightly than its files allow.

    light     nothing the apps are built from: docs, Python, the tools, skills
              → no gate; the Python suite when Python or the tools changed
    quick     app code that is neither a screen nor his data; a UI test; the gate's own script
              → the gate's smoke tier (every build, the Mac logic suite, 17 iPad items), plus the
                UI classes docs/code-map.md lists for the changed files and any the change touched
    standard  something he sees: Views/, iOS/, Mac/, App/
              → the area tier: the smoke tier plus the UI classes docs/code-map.md lists for
                the changed files (a screen file with no row, or no row with a test the gate
                runs, gets the full gate)
    deep      what he wrote, drew or marked, or how it is kept: a file with an @Model class or
              whose code opens or writes the store, StudyActions, AppModel, page writing, ink,
              the Pen, drawing, sermon handwriting, notes, highlights, prayer, the archive, sync,
              storage and startup, the widgets and share extensions, the project and its
              entitlements, the public edition's schema and Bible lists; a screen file deleted;
              the gate's script changed beside app code
              → the full gate

    ask_track.py sort [--repo PATH] [--base REF] [--head REF]      what a landing of head on base is
    ask_track.py sort --files a b c [--deleted x y]                the same, for named files
    ask_track.py tier [--repo PATH] [--base REF] [--head REF]      one line for land.sh:
                                                                   track<TAB>tier<TAB>area classes
    ask_track.py history [--repo PATH] [-n 60]                     what past landings would have been

A track can be raised by hand (land.sh --track quick|standard|deep), never lowered. What the files
can't show (something he uses taken away or moved inside a file that stays) is the session's to
raise: --track deep.
"""

from __future__ import annotations

import argparse
import fnmatch
import json
import re
import subprocess
import sys
from pathlib import Path

LIGHT, QUICK, STANDARD, DEEP = "light", "quick", "standard", "deep"
ORDER = [LIGHT, QUICK, STANDARD, DEEP]
TIER = {LIGHT: "none", QUICK: "smoke", STANDARD: "area", DEEP: "full"}

APP = "native/WordsOfLife/"

# What he wrote or drew, and how it is kept. Globs on the path under the repository's root.
DEEP_PATHS = [
    # The one door every change to the study goes through, the models, and the store.
    APP + "Model/*Actions*",
    APP + "Model/Models.swift",
    APP + "Model/*Store*",
    APP + "Model/*Migration*",
    APP + "Model/*Schema*",
    APP + "Model/NoteRows*",
    APP + "Model/Organizing*",
    APP + "App/AppModel*",  # save(), savePage(ink:), the sync events
    APP + "Model/History*",
    APP + "Model/Readiness*",
    APP + "Model/LaunchHold*",
    # In and out: the archive, exports, imports, restore, sync, Claude's ops, the public edition.
    APP + "Model/*Archive*",
    APP + "Model/*Export*",
    APP + "Model/*Import*",
    APP + "Model/*Restore*",
    APP + "Model/*Sync*",
    APP + "Model/ClaudeOps*",
    APP + "Model/PublicEdition*",
    APP + "App/CloudKitSchema*",
    # His handwriting, wherever its code sits (the Model, a view, the iPad's or the Mac's canvas).
    APP + "*Writing*",
    APP + "*Ink*",
    APP + "*Drawing*",
    APP + "*Stroke*",
    APP + "*Pen*",  # Pencil, the Pen, pen gestures (scribble to erase)
    APP + "*Canvas*",
    APP + "*Handwriting*",
    APP + "*Leaf*",
    APP + "*Leaves*",
    APP + "*SermonScroll*",  # the Model's pieces and the board that erases, hides and takes strokes
    APP + "Model/SermonBox*",
    APP + "App/SermonModel*",
    APP + "Model/SermonAudioReplay*",  # saves a drawing and edits a note
    APP + "Model/SelectionTools*",  # replaces strokes (Claude's convertHandwriting)
    APP + "Model/StudyBoard*",
    APP + "Model/ElementValues*",
    APP + "Model/TextBoxes*",
    APP + "Model/PagePassage*",
    APP + "Model/PhotoCrop*",
    # His typed words and marks: notes, drafts, highlights, prayer, clippings, topic studies.
    APP + "Model/*Note*",
    APP + "Model/*Draft*",
    APP + "Model/*Highlight*",
    APP + "Model/*Mark*",
    APP + "Model/Prayer*",
    APP + "Model/Clipping*",
    APP + "Model/TopicStudies*",
    "server/prayer_import.py",
    # The widgets and share extensions: the share intake writes the study, and they hold app groups.
    "native/SystemExtensions/*",
    # What an app may do, how it starts, and what is built.
    "native/*.entitlements",
    APP + "WordsOfLifeApp.swift",
    "native/project.yml",
    "shared/public-cloudkit-models.txt",
    "shared/public-bible-manifest.txt",
]
# Beside the names: a file whose text opens or writes the store (checked at the head and at the base).
WRITES_STUDY = re.compile(r"\b(ModelContext|modelContext|ModelContainer)\b|\bcontext\.(save|insert|delete)\("
                          r"|\bactions\.(saveDrawing|erasing)\(|\.strokes\s*(=[^=]|\.(remove|append))")
# Classes the gate's script names that no landing tier queues: the timing step's own, and a scheme.
NOT_IN_A_TIER = {"SpeedUITests", "PerformanceBaselineUITests", "WordsOfLifeUITests"}
# The gate's own scripts: a change to them is gated once, at the smoke tier, before main has it
# (a gate broken on main stops every landing after it).
GATE_TOOLS = ["native/tools/release-gate.sh", "native/tools/tests-ran.sh"]
# Something he sees.
SCREEN_PATHS = [APP + "Views/*", APP + "iOS/*", APP + "Mac/*", APP + "App/*"]
GATE_SCRIPT = "native/tools/release-gate.sh"
CODE_MAP_FOLDERS = {"M/": "Model/", "V/": "Views/", "A/": "App/", "iOS/": "iOS/", "Mac/": "Mac/"}


def git(repo: Path, *args: str) -> str:
    done = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    if done.returncode != 0:
        raise SystemExit(f"git {' '.join(args)}: {done.stderr.strip()}")
    return done.stdout


def app_paths(project_yml: str) -> list[str]:
    """native/, shared/ and every file outside native/ its project names (as land.sh's APP_PATHS)."""
    outside = sorted(set(re.findall(r"path: \.\./([^ \n]+)", project_yml)))
    return ["native/", "shared/", *outside]


def is_app_input(path: str, paths: list[str]) -> bool:
    """Built into the apps: under an app path, and not native/'s tools or a note."""
    if path.endswith(".md") or path.startswith("native/tools/"):
        return False
    return any(path == p or path.startswith(p if p.endswith("/") else p + "/") or path == p.rstrip("/") for p in paths)


def matches(path: str, globs: list[str]) -> bool:
    return any(fnmatch.fnmatchcase(path, g) for g in globs)


def swift_text(repo: Path | None, ref: str | None, path: str) -> str:
    """An app Swift file's text at a ref (or in the working tree); empty when it isn't there."""
    if repo is None or not path.endswith(".swift") or not path.startswith(APP):
        return ""
    if ref:
        done = subprocess.run(["git", "-C", str(repo), "show", f"{ref}:{path}"], capture_output=True, text=True)
        return done.stdout if done.returncode == 0 else ""
    file = repo / path
    return file.read_text(errors="replace") if file.exists() else ""


def has_model(repo: Path | None, ref: str | None, path: str) -> bool:
    """True when the Swift file declares a SwiftData model (what CloudKit syncs)."""
    return bool(re.search(r"^\s*@Model\b", swift_text(repo, ref, path), re.M))


def writes_study(repo: Path | None, ref: str | None, path: str) -> bool:
    """True when the Swift file's text opens or writes the store."""
    return bool(WRITES_STUDY.search(swift_text(repo, ref, path)))


def queued_classes(gate_script: str) -> set[str]:
    """The UI test classes the gate's script queues (comments left out): the only ones a tier can run."""
    code = "\n".join(re.sub(r"(^|\s)#.*$", "", line) for line in gate_script.splitlines())
    return set(re.findall(r"\b([A-Z][A-Za-z0-9]*UITests)\b", code)) - NOT_IN_A_TIER


def code_map_classes(code_map: str, changed: list[str]) -> tuple[set[str], list[str]]:
    """(UI test classes the code map lists for the changed app files, app files it names nowhere).

    A row's Files cell names files as `M/Name.swift`, `V/…`, `A/…`, `iOS/…`, `Mac/…`; its Tests
    cell names XCUITest classes by their `…UITests` names.
    """
    rows: list[tuple[set[str], set[str]]] = []
    for line in code_map.splitlines():
        if not line.startswith("|") or line.startswith("|---"):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) < 3:
            continue
        files = set()
        for short, folder in CODE_MAP_FOLDERS.items():
            for name in re.findall(rf"`{re.escape(short)}([A-Za-z0-9_+./-]+\.swift)", cells[1]):
                files.add(APP + folder + name)
        tests = set(re.findall(r"\b([A-Z][A-Za-z0-9]*UITests)\b", " ".join(cells[2:3])))
        if files:
            rows.append((files, tests))
    named = set().union(*(f for f, _ in rows)) if rows else set()
    classes: set[str] = set()
    unmapped: list[str] = []
    for path in changed:
        if not (path.startswith(APP) and path.endswith(".swift")):
            continue
        if path not in named:
            unmapped.append(path)
            continue
        for files, tests in rows:
            if path in files:
                classes |= tests
    return classes, unmapped


def sort_change(changed: list[str], deleted: list[str], *, project_yml: str = "", code_map: str = "",
                gate_script: str = "", repo: Path | None = None, ref: str | None = None, base: str | None = None) -> dict:
    paths = app_paths(project_yml)
    everything = sorted(set(changed) | set(deleted))
    app = [p for p in everything if is_app_input(p, paths)]
    python = [p for p in everything if re.match(r"(server|scripts|tests)/|package(-lock)?\.json$", p) or p.startswith("native/tools/")]
    reasons: list[str] = []
    track = LIGHT

    def raise_to(level: str, why: str) -> None:
        nonlocal track
        if ORDER.index(level) > ORDER.index(track):
            track = level
        if why not in reasons:
            reasons.append(why)

    for path in everything:
        if path in GATE_TOOLS and path not in deleted:
            raise_to(QUICK, f"{path}: the gate's own script, run once before main has it")
    for path in app:
        if matches(path, DEEP_PATHS):
            raise_to(DEEP, f"{path}: what he wrote or drew, or how it is kept")
        elif has_model(repo, ref, path) or has_model(repo, base, path):
            raise_to(DEEP, f"{path}: a file with an @Model class")
        elif writes_study(repo, ref, path) or writes_study(repo, base, path):
            raise_to(DEEP, f"{path}: its code opens or writes the store")
        elif path in deleted and matches(path, SCREEN_PATHS) and path.endswith(".swift"):
            raise_to(DEEP, f"{path}: a screen file deleted")
        elif matches(path, SCREEN_PATHS):
            raise_to(STANDARD, f"{path}: something he sees")
        else:
            raise_to(QUICK, f"{path}: app code that is neither a screen nor his data")

    shipped = [p for p in app if not p.startswith(("native/UITests/", "native/Tests/"))]
    # The gate's script changed beside app code: the gate that would check the code is the one
    # being changed, so every item runs.
    if shipped and any(p in GATE_TOOLS for p in everything):
        raise_to(DEEP, "the gate's own script changed beside app code")

    area: list[str] = []
    not_queued: list[str] = []
    tier = TIER[track]
    queued = queued_classes(gate_script) if gate_script else None
    # A changed or new UI test is run, whatever the code map says of the code beside it.
    tests_changed = set()
    for path in app:
        m = re.fullmatch(r"native/UITests/([A-Za-z0-9]+UITests)\.swift", path)
        if m and path not in deleted:
            tests_changed.add(m.group(1))
    if track in (QUICK, STANDARD):
        present = [p for p in app if p not in deleted]
        classes, unmapped = code_map_classes(code_map, present)
        # A screen file needs a row whose tests the gate can run: no row, or a row with none, is the full gate.
        screens = [p for p in present if matches(p, SCREEN_PATHS) and p.endswith(".swift")]
        bare = []
        for path in screens:
            own, missing = code_map_classes(code_map, [path])
            if missing or not (own if queued is None else own & queued):
                bare.append(path)
        classes |= tests_changed
        if queued is not None:
            not_queued = sorted(classes - queued)
            classes &= queued
        if bare:
            tier = "full"
            reasons.append(f"the code map has no row with a test the gate runs for {', '.join(bare[:4])}"
                           f"{' …' if len(bare) > 4 else ''}: the full gate (add its row to docs/code-map.md)")
        elif classes:
            tier, area = "area", sorted(classes)
            if track == QUICK:
                reasons.append("the UI classes the code map lists for it, and any it changed, are run with the smoke tier")

    lines = ["mine, at the next release"] if shipped else ["no app build: the repository, the data and Claude's tools"]
    if shipped:
        lines.append("TestFlight, with the next build sent"
                     + (" (after the public schema is deployed: the model list changed)"
                        if any(has_model(repo, ref, p) or p.endswith("Model/Models.swift") for p in app) else ""))
    lines.append("open source, with the next copy pushed")
    return {
        "track": track, "tier": tier, "area": area, "not_queued": not_queued, "reasons": reasons[:12], "more_reasons": max(0, len(reasons) - 12),
        "app_files": len(app), "python": bool(python), "files": len(everything), "lines": lines,
    }


def changed_between(repo: Path, base: str, head: str) -> tuple[list[str], list[str]]:
    changed, deleted = [], []
    for line in git(repo, "diff", "--name-status", "--no-renames", base, head).splitlines():
        status, _, path = line.partition("\t")
        (deleted if status.startswith("D") else changed).append(path)
    return changed, deleted


def sort_refs(repo: Path, base: str, head: str) -> dict:
    """What landing `head` on `base` is: the files head changed since the two parted."""
    merge_base = git(repo, "merge-base", base, head).strip()
    changed, deleted = changed_between(repo, merge_base, head)

    def show(path: str) -> str:
        done = subprocess.run(["git", "-C", str(repo), "show", f"{head}:{path}"], capture_output=True, text=True)
        return done.stdout if done.returncode == 0 else ""

    # The gate's script as main has it: the list of what can run isn't the branch's to shorten.
    done = subprocess.run(["git", "-C", str(repo), "show", f"{merge_base}:{GATE_SCRIPT}"], capture_output=True, text=True)
    return sort_change(changed, deleted, project_yml=show("native/project.yml"), code_map=show("docs/code-map.md"),
                       gate_script=(done.stdout if done.returncode == 0 else "") or show(GATE_SCRIPT),
                       repo=repo, ref=head, base=merge_base)


def explain(result: dict) -> str:
    out = [f"track: {result['track']}   gate: {result['tier']}"
           + (f" ({len(result['area'])} area classes)" if result["tier"] == "area" else "")
           + f"   files: {result['files']} ({result['app_files']} built into the apps)"]
    out += [f"  why: {r}" for r in result["reasons"]]
    if result["more_reasons"]:
        out.append(f"  …and {result['more_reasons']} more")
    if result["area"]:
        out.append("  area: " + " ".join(result["area"]))
    if result.get("not_queued"):
        out.append("  in the code map but in no tier of the gate (not run): " + " ".join(result["not_queued"]))
    out.append("reaches: " + "; ".join(result["lines"]))
    return "\n".join(out)


def history(repo: Path, count: int) -> str:
    """Past landings (the first-parent merges land.sh made), each sorted as it would be today."""
    rows = []
    tally: dict[str, int] = {}
    log = git(repo, "log", "--first-parent", "--merges", f"-n{count}", "--format=%H %s", "origin/main")
    for line in log.splitlines():
        sha, _, subject = line.partition(" ")
        parents = git(repo, "rev-list", "--parents", "-n1", sha).split()
        if len(parents) < 3:
            continue
        result = sort_refs(repo, parents[1], parents[2])
        key = result["tier"]
        tally[key] = tally.get(key, 0) + 1
        rows.append(f"{sha[:7]} {result['track']:<8} {result['tier']:<5} "
                    f"{len(result['area']):>2} area  {result['app_files']:>3} app files  {subject[:60]}")
    total = sum(tally.values()) or 1
    summary = ", ".join(f"{k} {v} ({100 * v // total}%)" for k, v in sorted(tally.items()))
    return "\n".join(rows + [f"{total} landings: {summary}"])


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("sort", "tier"):
        c = commands.add_parser(name)
        c.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
        c.add_argument("--base", default="origin/main")
        c.add_argument("--head", default="HEAD")
        c.add_argument("--files", nargs="*")
        c.add_argument("--deleted", nargs="*", default=[])
        c.add_argument("--json", action="store_true")
    h = commands.add_parser("history")
    h.add_argument("--repo", type=Path, default=Path(__file__).resolve().parents[1])
    h.add_argument("-n", type=int, default=60)
    args = parser.parse_args(argv)
    if args.command == "history":
        print(history(args.repo, args.n))
        return 0
    if args.files is not None:
        repo = args.repo
        project = (repo / "native/project.yml").read_text() if (repo / "native/project.yml").exists() else ""
        code_map = (repo / "docs/code-map.md").read_text() if (repo / "docs/code-map.md").exists() else ""
        gate = (repo / GATE_SCRIPT).read_text() if (repo / GATE_SCRIPT).exists() else ""
        result = sort_change(args.files, args.deleted, project_yml=project, code_map=code_map, gate_script=gate, repo=repo)
    else:
        result = sort_refs(args.repo, args.base, args.head)
    if args.command == "tier":
        print("\t".join((result["track"], result["tier"], " ".join(result["area"]))))
    elif args.json:
        print(json.dumps(result, indent=1))
    else:
        print(explain(result))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
