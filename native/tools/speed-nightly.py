#!/usr/bin/env python3
"""Compares one night's Mac tours of main and the last release (native/tools/speed-nightly.sh).

    speed-nightly.py compare <night folder> [--final]     writes report.md; exit 0 quiet, 10 slower, 11 slower and a task
                                                          couldn't be filed, 2 no comparison
    speed-nightly.py broken "<why>"                       one task for a tour that keeps failing
    speed-nightly.py skipped "<why>"                      one task for a week of skipped nights
    speed-nightly.py baseline <repo> <main> <last|-> <app paths…>   the release main is compared with

Reads the tours' `SPEED-MAC` lines (`base-N.out`, `main-N.out`); nothing of the study is in them.
Base, main and the Mac's state for the report come from the environment (NIGHTLY_*). With --final,
each real slowdown becomes a task in the task tracker › Words of Life unless an open one has its title.
"""
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

LAUNCH = "Launch (first content)"
FELT = 0.10         # a change smaller than this isn't felt, whatever the ratio
RATIO = 1.25        # a freeze has to be this much longer
LAUNCH_RATIO = 1.10 # launch is steady (1.59 to 1.61 s, lane speed-audit-17), so a smaller change counts
FLOOR = 0.20        # a freeze still under this isn't a slowdown anyone feels
PAIRS = 0.75        # the share of (release run, main run) pairs main has to lose: medians alone jump on a bimodal step
MIN_RUNS = 4        # fewer good runs a side and there's no comparison

PROJECT = "words-of-life"
CLI = os.environ.get("WOL_NIGHTLY_CLI") or str(Path.home() / "Library/Application Support/TaskTracker/Agent/tools/cli.py")


def parse_run(text):
    """A tour's output as {step: seconds}, in order, or None for a tour that didn't finish."""
    if "the tour stopped at" in text or "no marks" in text:
        return None
    steps = {}
    content = re.search(r"^SPEED-MAC first content ([\d.]+) s", text, re.M)
    if content:
        steps[LAUNCH] = float(content.group(1))
    for name, seconds in re.findall(r"^SPEED-MAC (.+?)\s+freeze\s+([\d.]+) s", text, re.M):
        if name != "end":
            steps[name] = float(seconds)
    return steps if len(steps) > 1 else None


def load_runs(folder, role):
    return [run for run in (parse_run(p.read_text()) for p in sorted(folder.glob(f"{role}-*.out"), key=lambda p: int(p.stem.split("-")[1]))) if run]


def baseline(repo, main, last, paths):
    """The release main is compared with: the newest one that was already out at the last finished tour and
    differs from main in what's built into the apps. Every landing here is released in minutes, so the newest
    tag is usually main itself, and four releases in a day would hide all but the last. With no finished
    tour (`last` empty), the newest release that differs."""
    def git(*args):
        return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True)
    for tag in git("tag", "--merged", main, "--sort=-v:refname", "v*").stdout.split():
        sha = git("rev-parse", f"{tag}^{{commit}}").stdout.strip()
        if git("diff", "--quiet", sha, main, "--", *paths).returncode == 0:
            continue
        if last and git("merge-base", "--is-ancestor", sha, last).returncode != 0:
            continue  # released since the last tour: it's part of what's being checked
        return sha
    return None


def share_slower(base, main):
    """The share of (release run, main run) pairs main was slower in, a tie counting half."""
    wins = sum(1.0 if m > b else 0.5 if m == b else 0.0 for b in base for m in main)
    return wins / (len(base) * len(main))


def slower(step, base, main):
    b, m = statistics.median(base), statistics.median(main)
    ratio = LAUNCH_RATIO if step == LAUNCH else RATIO
    return m - b >= FELT and m >= b * ratio and m >= FLOOR and share_slower(base, main) >= PAIRS


def compare(base_runs, main_runs):
    """[{step, base, main, n, slower}, …] in the tour's order, for steps both builds reached."""
    if len(base_runs) < MIN_RUNS or len(main_runs) < MIN_RUNS:
        return None
    order = []
    for run in base_runs + main_runs:
        order += [s for s in run if s not in order]
    rows = []
    for step in order:
        b = [r[step] for r in base_runs if step in r]
        m = [r[step] for r in main_runs if step in r]
        if len(b) < MIN_RUNS or len(m) < MIN_RUNS:
            continue
        rows.append({"step": step, "base": statistics.median(b), "main": statistics.median(m), "share": share_slower(b, m), "slower": slower(step, b, m)})
    return rows or None


def report(rows, base_count, main_count):
    env = os.environ.get
    lines = [f"# Nightly speed tour, {env('NIGHTLY_WHEN', time.strftime('%Y-%m-%d %H:%M'))}", "",
             f"- Main: {env('NIGHTLY_MAIN', '?')}",
             f"- Compared with: {env('NIGHTLY_BASE', '?')}, {env('NIGHTLY_BASE_WHY', '?')}. What landed since is what's being checked.",
             f"- Runs, alternating and warmed: {base_count} of that, {main_count} of main",
             f"- Mac: {env('NIGHTLY_MAC', '?')}", ""]
    if rows is None:
        return "\n".join(lines + ["**No comparison:** too few tours finished. The `.out` files beside this report say where each stopped.", ""])
    found = [r for r in rows if r["slower"]]
    lines += ["**Slower: " + ", ".join(r["step"] for r in found) + ".**" if found else "**No real slowdown.**", "",
              "Longest freeze of each step, median seconds (launch: to the Bible's text on screen).", "",
              "| Step | Before | Main | Change | Main slower |", "|---|---|---|---|---|"]
    for r in rows:
        change = f"{r['main'] - r['base']:+.2f}"
        lines.append(f"| {r['step']} | {r['base']:.2f} | {r['main']:.2f} | {change} | {r['share'] * 100:.0f}% of pairs{' **slower**' if r['slower'] else ''} |")
    lines += ["", f"Slower means at least {FELT} s and {(RATIO - 1) * 100:.0f}% more at the median ({(LAUNCH_RATIO - 1) * 100:.0f}% for launch), main's median at least {FLOOR} s, and main slower in at least {PAIRS * 100:.0f}% of pairs of runs.", ""]
    return "\n".join(lines)


def cli(*args):
    done = subprocess.run([sys.executable, "-I", CLI, *args], capture_output=True, text=True)
    return json.loads(done.stdout) if done.stdout.strip().startswith("{") else {"error": done.stderr.strip()}


def open_task_titled(title):
    found = cli("--read-only", "find", "--kind", "task", title)
    if "results" not in found:
        return None  # can't tell, so nothing is added
    for item in found["results"].get("items", []):
        status = (item.get("status") or "").lower()
        if item.get("title") == title and not any(word in status for word in ("done", "complete", "closed", "not needed")):
            return True
    return False


def add_task(title, notes, uid):
    """Adds the task; says what happened in a word for the log."""
    state = open_task_titled(title)
    if state is None:
        return "not added (the task tracker didn't answer)"
    if state:
        return "already open"
    request = f"{uid}-{time.strftime('%Y%m%d%H%M%S')}"
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as file:
        json.dump({"request_id": request, "ops": [{"op": "add", "uid": uid, "title": title, "to": PROJECT, "notes": notes}]}, file)
    try:
        receipt = cli("ops", file.name, "--request-id", request)
    finally:
        os.unlink(file.name)
    return receipt.get("state") or receipt.get("receipt", {}).get("state") or json.dumps(receipt)[:120]


def slug(step):
    return re.sub(r"[^a-z0-9]+", "-", step.lower()).strip("-")


def file_slowdowns(rows, folder):
    """True when every slowdown is in the task tracker: otherwise the tour must not move past it."""
    env = os.environ.get
    filed = True
    for r in rows:
        if not r["slower"]:
            continue
        title = f"Speed: {r['step']} got slower on main (nightly tour)"
        notes = (f"The nightly Mac tour, {env('NIGHTLY_WHEN', '')}, on a private copy of the study.\n"
                 f"Main: {env('NIGHTLY_MAIN', '?')}\nCompared with: {env('NIGHTLY_BASE', '?')}, {env('NIGHTLY_BASE_WHY', '?')}.\n"
                 f"Median {r['base']:.2f} s before, {r['main']:.2f} s on main; main was slower in {r['share'] * 100:.0f}% of pairs of runs.\n"
                 f"It costs the author that much extra freeze each time he does this on the Mac. The report: {folder / 'report.md'}\n"
                 f"To find the landing: `git log` between the two, `native/tools/speed-tour-mac.sh` on each commit.")
        outcome = add_task(title, notes, 'wol-nightly-' + slug(r['step']) + time.strftime('-%y%m%d'))
        print(f"{r['step']}: {outcome}")
        filed = filed and outcome in ("saved", "queued", "already open")
    return filed


def main(argv):
    if argv[:1] == ["baseline"]:
        sha = baseline(argv[1], argv[2], "" if argv[3] == "-" else argv[3], argv[4:])
        print(sha or "")
        return 0 if sha else 1
    if argv[:1] in (["broken"], ["skipped"]):
        title = {"broken": "Speed: the nightly tour hasn't worked for three nights",
                 "skipped": "Speed: the nightly tour hasn't run for a week"}[argv[0]]
        print(add_task(title, argv[1], f"wol-nightly-{argv[0]}" + time.strftime("-%y%m%d")))
        return 0
    folder = Path(argv[1])
    base, main_runs = load_runs(folder, "base"), load_runs(folder, "main")
    rows = compare(base, main_runs)
    (folder / "report.md").write_text(report(rows, len(base), len(main_runs)))
    if rows is None:
        return 2
    if "--final" in argv and not file_slowdowns(rows, folder):
        return 11
    return 10 if any(r["slower"] for r in rows) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
