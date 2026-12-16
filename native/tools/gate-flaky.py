#!/usr/bin/env python3
"""The gate's flaky items, counted (lane gate-repair, docs/verification.md › "Flaky items").

A gate item that fails is run once more before it counts, and one that then passes used to leave
no trace: 418 second-try passes in 262 gates up to 2026-12-02 (PageWritingUITests 61,
EditingStressUITests 49, SermonWayBackUITests 42), each costing a rerun on an erased simulator and
none of them anyone's to fix. Every gate now adds its second-try passes and failures to a ledger,
and names the items that keep doing it.

  gate-flaky.py record LEDGER REPORT.tsv [--commit SHA]
      One row for each item of the gate's report that passed only on its rerun or failed. Rows
      copied from an earlier run (a resumed gate) aren't counted twice, nor is a second-try pass
      whose first try never began because the study's copy failed: that is the gate's fault, not
      the item's. The Mac suite's row is split into the tests it names, a crash's too.
  gate-flaky.py report LEDGER [--days 14] [--threshold 3]
      The items with at least THRESHOLD second-try passes in the last DAYS days, most first, one
      a line: "<count> second-try passes in <days> days (<failures> failures): <item>".

The ledger is a tab-separated file outside git (.local/release-gate/flaky.tsv): when, commit,
item, result. Test names only.
"""

import argparse
import re
import sys
from collections import Counter
from datetime import datetime, timedelta
from pathlib import Path

RERUN, FAIL = "PASS on rerun", "FAIL"
MAC = "Mac logic suite"
# release-gate.sh's words for a first try spent on sqlite's copy of the study. Any other set-up that
# failed (the app not installed, the study not opened) can be the app's, and counts.
COPY_LOST = "attempt 1: never started (the study's copy failed)"


def mac_tests(note: str) -> list[str]:
    """The tests a Mac row's note names: "first run: 2 failed (A/testB C/testD); ", run again or not."""
    found = re.search(r"first run: \d+ failed \(([^)]*)\)", note)
    return found.group(1).split() if found else []


def items(report: Path) -> list[tuple[str, str]]:
    """(item, result) for each row of a gate's report.tsv that passed on its rerun or failed."""
    out = []
    for line in report.read_text().splitlines()[1:]:
        parts = line.split("\t")
        if len(parts) < 8 or parts[2] not in (RERUN, FAIL):
            continue
        if re.search(r" passed in \S+$", parts[7]):  # a resumed run's copy: counted when it first ran
            continue
        if parts[7].startswith("not measured:"):  # the timing step on a busy Mac: no test ran
            continue
        name, build, result, note = parts[0], parts[1], parts[2], parts[7]
        if result == RERUN and COPY_LOST in note:
            continue
        if name == MAC:
            tests = mac_tests(note)
            out += [(f"Mac: {test}", result) for test in tests] or [(MAC, result)]
        else:
            out.append((f"{name} ({build})", result))
    return out


def record(ledger: Path, report: Path, commit: str = "", when: str | None = None) -> int:
    found = items(report)
    if not found:
        return 0
    ledger.parent.mkdir(parents=True, exist_ok=True)
    when = when or datetime.now().astimezone().isoformat(timespec="seconds")
    with ledger.open("a") as out:
        for item, result in found:
            out.write("\t".join((when, commit, item, result)) + "\n")
    return len(found)


def flaky(ledger: Path, days: int = 14, threshold: int = 3, now: datetime | None = None) -> list[tuple[str, int, int]]:
    """(item, second-try passes, failures) for the items at or over the threshold, most first."""
    if not ledger.exists():
        return []
    since = (now or datetime.now().astimezone()) - timedelta(days=days)
    reruns, fails = Counter(), Counter()
    for line in ledger.read_text().splitlines():
        parts = line.split("\t")
        if len(parts) < 4:
            continue
        try:
            when = datetime.fromisoformat(parts[0])
        except ValueError:
            continue
        if when.tzinfo is None:
            when = when.astimezone()
        if when < since:
            continue
        (reruns if parts[3] == RERUN else fails)[parts[2]] += 1
    return sorted(((item, count, fails[item]) for item, count in reruns.items() if count >= threshold),
                  key=lambda row: (-row[1], row[0]))


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    commands = parser.add_subparsers(dest="command", required=True)
    r = commands.add_parser("record")
    r.add_argument("ledger", type=Path)
    r.add_argument("report", type=Path)
    r.add_argument("--commit", default="")
    p = commands.add_parser("report")
    p.add_argument("ledger", type=Path)
    p.add_argument("--days", type=int, default=14)
    p.add_argument("--threshold", type=int, default=3)
    args = parser.parse_args(argv)
    if args.command == "record":
        record(args.ledger, args.report, args.commit)
    else:
        for item, count, failures in flaky(args.ledger, args.days, args.threshold):
            print(f"{count} second-try passes in {args.days} days ({failures} failures): {item}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
