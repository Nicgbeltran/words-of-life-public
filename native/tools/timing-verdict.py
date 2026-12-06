#!/usr/bin/env python3
"""The timing verdicts: what the gate's timing step found for each build of main, and whether a
release may go out (lane gate-repair, docs/verification.md › "Timing, after the push").

Timing no longer holds a landing back: of 119 failed gates up to 2026-12-02, timing classes were
the only failure in 22, and the Mac's load was over 20 in 21 of the 22 where the report gave it.
A timing step run on a swamped Mac is not a measurement. So land.sh measures after it has pushed,
on a settled Mac, and writes one line here; release.sh reads it before it installs.

  timing-verdict.py judge --failed N --end-load X [--swamped 40]
      PASSED, FAILED or NOT MEASURED, for a step that ran: a miss on a Mac that was swamped by
      the end says nothing about the app.
  timing-verdict.py record LEDGER COMMIT VERDICT [--load X] [--note TEXT]
  timing-verdict.py accept LEDGER COMMIT WHY [--repo PATH]
      the author's reason for releasing past a miss. Written only while a miss holds COMMIT, and it
      clears that miss for COMMIT and the builds after it; the next miss blocks again.
  timing-verdict.py check LEDGER COMMIT [--repo PATH]
      Exit 1, saying why, when a FAILED on COMMIT or a commit before it has no later PASSED or
      ACCEPTED on that commit or one after it. Exit 0 otherwise, with a warning once five landings in a row went
      unmeasured.

The ledger is a tab-separated file outside git (.local/timing/verdicts.tsv): when, commit,
verdict, load, note. Numbers and the tests' own messages only; nothing of the study.

The full step's verdicts are kept the same way (lane fast-lane): a landing gated at the smoke or
area tier has the rest of the iPad queue run after the push, and its ledger
(.local/gate/full.tsv) is read with `--kind full`. NOT MEASURED there means the step was stopped
for the next landing or never started; `unmeasured` counts the landings since the last one that
ran to the end, which is when land.sh gates the next landing in full itself.

  timing-verdict.py unmeasured LEDGER
      How many lines at the ledger's end are NOT MEASURED.
"""

import argparse
import subprocess
import sys
from datetime import datetime
from pathlib import Path

PASSED, FAILED, NOT_MEASURED, ACCEPTED = "PASSED", "FAILED", "NOT MEASURED", "ACCEPTED"
VERDICTS = (PASSED, FAILED, NOT_MEASURED, ACCEPTED)
SWAMPED = 40.0  # the load the speed step has always waited to get under before it starts
UNMEASURED_WARNING = 5
LOOK_BACK = 60  # rows; a release only cares about the recent ones

# What each ledger's lines are called, and what clears a miss.
KINDS = {
    "timing": {
        "name": "timing",
        "failed": ("A build after a timing miss isn't released until the miss is fixed and landed, measured again "
                   "on a quiet Mac (bash native/tools/land.sh --timing), or accepted with its reason "
                   '(release.sh --timing-accepted "<why>"). The author owns the limits: never raise one to pass.'),
        "never": "timing: never measured for this build or any before it",
        "warning": ("timing wasn't measured for the last {n} landings (the Mac was busy each time): "
                    "run bash native/tools/land.sh --timing when it's quiet"),
        "since": "the Mac was busy",
        "see": "see its timing log",
    },
    "full": {
        "name": "the full gate",
        "failed": ("This build landed at a lighter tier, and the rest of the gate failed after the push. It isn't "
                   "released until the failure is fixed and landed, the full gate passes on main "
                   "(bash native/tools/land.sh --full), or the failure is accepted with its reason "
                   '(release.sh --full-accepted "<why>").'),
        "never": "the full gate: never run to the end for this build or any before it",
        "warning": ("the full gate hasn't run to the end for the last {n} landings: "
                    "run bash native/tools/land.sh --full when no landing is waiting"),
        "since": "stopped for the next landing, or not started",
        "see": "see its full-step log",
    },
}


def judge(failed: int, end_load: float, swamped: float = SWAMPED) -> str:
    if failed == 0:
        return PASSED
    return NOT_MEASURED if end_load >= swamped else FAILED


def clean(text: str) -> str:
    return " ".join(str(text).split())


def record(ledger: Path, commit: str, verdict: str, load: str = "", note: str = "", when: str | None = None) -> None:
    if verdict not in VERDICTS:
        raise SystemExit(f"unknown verdict {verdict!r}: one of {', '.join(VERDICTS)}")
    ledger.parent.mkdir(parents=True, exist_ok=True)
    when = when or datetime.now().astimezone().isoformat(timespec="seconds")
    with ledger.open("a") as out:
        out.write("\t".join((when, commit, verdict, clean(load), clean(note))) + "\n")


def rows(ledger: Path) -> list[dict]:
    if not ledger.exists():
        return []
    found = []
    for line in ledger.read_text().splitlines():
        parts = line.split("\t")
        if len(parts) >= 3 and parts[2] in VERDICTS:
            parts += [""] * (5 - len(parts))
            found.append(dict(zip(("when", "commit", "verdict", "load", "note"), parts)))
    return found


def is_before(repo: Path | None, older: str, newer: str) -> bool:
    """True when `older` is `newer` or one of its ancestors. Without a repository only the same commit counts."""
    if older == newer:
        return True
    if repo is None:
        return False
    done = subprocess.run(["git", "-C", str(repo), "merge-base", "--is-ancestor", older, newer],
                          capture_output=True)
    return done.returncode == 0


def unmeasured(ledger: Path) -> int:
    """How many lines at the ledger's end are NOT MEASURED: the landings since something was measured."""
    count = 0
    for row in reversed(rows(ledger)):
        if row["verdict"] != NOT_MEASURED:
            break
        count += 1
    return count


def check(ledger: Path, commit: str, repo: Path | None = None, kind: str = "timing",
          gated_full: bool = False) -> tuple[bool, str]:
    """(may release, what to say).

    A miss on a commit is cleared only by a later line, PASSED or ACCEPTED, on that commit or one
    after it: accepting an older build (to roll back to it) clears nothing for the builds after.
    `gated_full`: the build's own manifest says the whole gate passed when it landed, which counts
    as a pass on this commit even where an older land.sh wrote no line for it.
    """
    words = KINDS[kind]
    mine = [row for row in rows(ledger)[-LOOK_BACK:] if is_before(repo, row["commit"], commit)]
    # the PASSED and ACCEPTED lines written after the row being looked at
    later: list[dict] = [{"commit": commit}] if gated_full else []
    unmeasured, counting = 0, True
    text = f"{words['name']}: run in full when it landed ({commit[:7]})" if gated_full else ""
    for row in reversed(mine):
        if row["verdict"] == NOT_MEASURED:
            unmeasured += counting
            continue
        counting = False
        short, day = row["commit"][:7], row["when"][:10]
        if row["verdict"] == FAILED:
            if any(is_before(repo, row["commit"], clear["commit"]) for clear in later):
                continue
            return False, f"{words['name']} FAILED on {short} ({day}): {row['note'] or words['see']}\n{words['failed']}"
        later.append(row)
        if not text:
            text = f"{words['name']}: {'accepted' if row['verdict'] == ACCEPTED else 'passed'} on {short} ({day})"
    text = text or words["never"]
    if unmeasured >= UNMEASURED_WARNING:
        text += "\nwarning: " + words["warning"].format(n=unmeasured)
    elif unmeasured:
        text += f" ({unmeasured} landing{'s' if unmeasured > 1 else ''} since not measured: {words['since']})"
    return True, text


def accept(ledger: Path, commit: str, why: str, repo: Path | None = None, kind: str = "timing") -> bool:
    """Writes the acceptance only when a miss is holding this commit; says whether it did."""
    if not clean(why):
        raise SystemExit(f"accepting a miss of {KINDS[kind]['name']} needs the reason")
    if check(ledger, commit, repo, kind)[0]:
        return False
    record(ledger, commit, ACCEPTED, note=why)
    return True


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    commands = parser.add_subparsers(dest="command", required=True)
    j = commands.add_parser("judge")
    j.add_argument("--failed", type=int, required=True)
    j.add_argument("--end-load", type=float, required=True)
    j.add_argument("--swamped", type=float, default=SWAMPED)
    r = commands.add_parser("record")
    r.add_argument("ledger", type=Path)
    r.add_argument("commit")
    r.add_argument("verdict")
    r.add_argument("--load", default="")
    r.add_argument("--note", default="")
    a = commands.add_parser("accept")
    a.add_argument("ledger", type=Path)
    a.add_argument("commit")
    a.add_argument("why")
    a.add_argument("--repo", type=Path)
    a.add_argument("--kind", choices=sorted(KINDS), default="timing")
    c = commands.add_parser("check")
    c.add_argument("ledger", type=Path)
    c.add_argument("commit")
    c.add_argument("--repo", type=Path)
    c.add_argument("--kind", choices=sorted(KINDS), default="timing")
    c.add_argument("--gated-full", action="store_true", help="the build's manifest says it passed the whole gate")
    u = commands.add_parser("unmeasured")
    u.add_argument("ledger", type=Path)
    args = parser.parse_args(argv)
    if args.command == "judge":
        print(judge(args.failed, args.end_load, args.swamped))
    elif args.command == "record":
        record(args.ledger, args.commit, args.verdict, args.load, args.note)
    elif args.command == "accept":
        name = KINDS[args.kind]["name"]
        if accept(args.ledger, args.commit, args.why, args.repo, args.kind):
            print(f"a miss of {name} was accepted for {args.commit[:7]}: {clean(args.why)}" if args.kind != "timing"
                  else f"a timing miss was accepted for {args.commit[:7]}: {clean(args.why)}")
        else:
            print(f"no miss of {name} is holding {args.commit[:7]}: nothing accepted" if args.kind != "timing"
                  else f"no timing miss is holding {args.commit[:7]}: nothing accepted")
    elif args.command == "unmeasured":
        print(unmeasured(args.ledger))
    else:
        fine, text = check(args.ledger, args.commit, args.repo, args.kind, args.gated_full)
        print(text)
        return 0 if fine else 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
