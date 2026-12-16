#!/usr/bin/env python3
"""bench-probe.sh's arithmetic: a probe's PROBE lines into rows, and base against head by pairs.

    bench-probe.py lines ROUND SIDE LOAD < run.log          rows for runs.tsv, one a PROBE value
    bench-probe.py summary runs.tsv [--json summary.json]  the medians, the change and who won each pair

A probe line is `PROBE <name> = <n> ms`, `PROBE <name> = median <n> ms of <a> <b> …` (the median is
taken) or either with `(cpu <n> ms)` after it: the thread's CPU time, which a busy Mac moves far less
than wall time, and which the verdict prefers when both sides have it.

A metric counts as faster (or slower) only when the head's median moved at least MOVE and the head
won (or lost) at least PAIRS of the rounds' pairs, as speed-nightly.py judges a tour: a median alone
jumps on one bimodal step.
"""

import json
import re
import statistics
import sys

PAIRS = 0.75   # the share of rounds' pairs the head must win (or lose)
MOVE = 0.10    # and the change of median it must make, as a share of the base's
FLOOR_MS = 1.0  # medians both under this are noise, whatever the share

LINE = re.compile(
    r"^PROBE (?P<name>.+?) = (?:median )?(?P<wall>-?[0-9]+(?:\.[0-9]+)?) ms"
    r"(?: of [0-9 .]+)?(?:.*?\(cpu (?:median )?(?P<cpu>-?[0-9]+(?:\.[0-9]+)?) ms\))?\s*$"
)


def parse_line(text):
    """(name, wall_ms, cpu_ms or None) for a PROBE line, or None for any other line."""
    match = LINE.match(text.strip())
    if not match:
        return None
    cpu = match.group("cpu")
    return match.group("name").strip(), float(match.group("wall")), (float(cpu) if cpu is not None else None)


def lines(round_, side, load, text):
    rows = []
    for raw in text.splitlines():
        parsed = parse_line(raw)
        if parsed:
            name, wall, cpu = parsed
            name = name.replace("\t", " ")
            rows.append(f"{round_}\t{side}\t{load}\t{name}\t{wall:.3f}\t{'' if cpu is None else f'{cpu:.3f}'}")
    return rows


def read_runs(path):
    """{metric: {round: {side: (wall, cpu, load)}}} from runs.tsv (a metric seen twice in one run keeps the last)."""
    runs = {}
    with open(path) as handle:
        header = handle.readline().rstrip("\n").split("\t")
        for raw in handle:
            row = dict(zip(header, raw.rstrip("\n").split("\t")))
            if not row.get("metric"):
                continue
            cpu = float(row["cpu_ms"]) if row.get("cpu_ms") else None
            runs.setdefault(row["metric"], {}).setdefault(int(row["round"]), {})[row["side"]] = (
                float(row["wall_ms"]), cpu, float(row["load"] or 0))
    return runs


def mad(values):
    if not values:
        return 0.0
    middle = statistics.median(values)
    return statistics.median(abs(v - middle) for v in values)


def judge(base, head):
    """The verdict on paired values (base[i] and head[i] from the same round)."""
    pairs = [(b, h) for b, h in zip(base, head)]
    if not pairs:
        return {"verdict": "no pairs"}
    b_med, h_med = statistics.median(base), statistics.median(head)
    wins = sum(1 for b, h in pairs if h < b) / len(pairs)
    losses = sum(1 for b, h in pairs if h > b) / len(pairs)
    change = (h_med - b_med) / b_med if b_med else 0.0
    if b_med < FLOOR_MS and h_med < FLOOR_MS:
        verdict = "same (under 1 ms)"
    elif change <= -MOVE and wins >= PAIRS:
        verdict = "FASTER"
    elif change >= MOVE and losses >= PAIRS:
        verdict = "SLOWER"
    else:
        verdict = "same"
    return {"base_median": round(b_med, 3), "head_median": round(h_med, 3), "change": round(change, 4),
            "head_won": round(wins, 3), "base_mad": round(mad(base), 3), "head_mad": round(mad(head), 3),
            "pairs": len(pairs), "verdict": verdict}


def summarize(runs):
    out = {}
    for metric, rounds in runs.items():
        complete = [r for r in sorted(rounds) if "base" in rounds[r] and "head" in rounds[r]]
        base = [rounds[r]["base"] for r in complete]
        head = [rounds[r]["head"] for r in complete]
        result = {"wall": judge([b[0] for b in base], [h[0] for h in head])}
        if base and all(b[1] is not None for b in base) and all(h[1] is not None for h in head):
            result["cpu"] = judge([b[1] for b in base], [h[1] for h in head])
        loads = [x[2] for x in base + head]
        result["load"] = {"min": min(loads), "max": max(loads)} if loads else {}
        result["verdict"] = result.get("cpu", result["wall"])["verdict"]
        result["judged_by"] = "cpu" if "cpu" in result else "wall"
        out[metric] = result
    return out


def report(summary):
    width = max([len(m) for m in summary] + [6])
    lines_ = [f"{'metric':<{width}}  {'base ms':>9}  {'head ms':>9}  {'change':>7}  {'head won':>8}  by    verdict"]
    for metric in sorted(summary):
        s = summary[metric]
        j = s.get("cpu", s["wall"])
        if "base_median" not in j:
            lines_.append(f"{metric:<{width}}  {j['verdict']}")
            continue
        lines_.append(f"{metric:<{width}}  {j['base_median']:>9.1f}  {j['head_median']:>9.1f}  {j['change'] * 100:>+6.0f}%"
                      f"  {j['head_won'] * 100:>7.0f}%  {s['judged_by']:<4}  {s['verdict']}")
    loads = [v for s in summary.values() for v in s.get("load", {}).values()]
    if loads:
        lines_ += ["", f"load during the runs: {min(loads):.1f} to {max(loads):.1f}"]
    lines_ += [f"FASTER/SLOWER: the median moved at least {MOVE * 100:.0f}% and the head won/lost at least "
               f"{PAIRS * 100:.0f}% of the pairs; judged by thread CPU time when the probe gives it."]
    return "\n".join(lines_)


def main(argv):
    if len(argv) >= 4 and argv[0] == "lines":
        rows = lines(argv[1], argv[2], argv[3], sys.stdin.read())
        if rows:
            print("\n".join(rows))
        return 0
    if len(argv) >= 2 and argv[0] == "summary":
        summary = summarize(read_runs(argv[1]))
        print(report(summary))
        if "--json" in argv:
            with open(argv[argv.index("--json") + 1], "w") as handle:
                json.dump(summary, handle, indent=1, sort_keys=True)
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
