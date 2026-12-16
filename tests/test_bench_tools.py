"""The bench tools (native/tools/bench-study.sh, bench-probe.sh, bench-probe.py) and the gate's ledgers.

Until 2026-12-07 no speed claim could be checked: the timing step judged wall time on a Mac at load 19-39
(1 PASSED of 21 verdicts since 12-02), every bench copied his live study, which changes daily, and a
gate run picked by hand from a worktree wrote the main checkout's durations and flake ledgers.
"""

import importlib.util
import os
import sqlite3
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1] / "native" / "tools"


def bench_probe():
    spec = importlib.util.spec_from_file_location("bench_probe", TOOLS / "bench-probe.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class ProbeLineTests(unittest.TestCase):
    def setUp(self):
        self.bp = bench_probe()

    def test_reads_a_plain_a_median_and_a_cpu_line(self):
        self.assertEqual(self.bp.parse_line("PROBE opening: the leaf's pages (3 pages) = 41.5 ms"),
                         ("opening: the leaf's pages (3 pages)", 41.5, None))
        self.assertEqual(self.bp.parse_line("PROBE a save: 5 questionLeases = median 80.2 ms of 79 80 83"),
                         ("a save: 5 questionLeases", 80.2, None))
        self.assertEqual(self.bp.parse_line("PROBE leases = median 80.2 ms of 79 80 83 (cpu median 61.0 ms)"),
                         ("leases", 80.2, 61.0))
        name, wall, cpu = self.bp.parse_line("PROBE leases = 80.2 ms (cpu 61.0 ms)")
        self.assertEqual((name, wall, cpu), ("leases", 80.2, 61.0))

    def test_other_lines_are_not_rows(self):
        self.assertIsNone(self.bp.parse_line("PROBE the page: 450 strokes, 0 texts"))
        self.assertIsNone(self.bp.parse_line("Test Case '-[X y]' passed (1.2 seconds)."))
        rows = self.bp.lines(2, "head", "12.5", "noise\nPROBE x = 3.0 ms\nPROBE y = 4.0 ms (cpu 2.0 ms)\n")
        self.assertEqual(rows, ["2\thead\t12.5\tx\t3.000\t", "2\thead\t12.5\ty\t4.000\t2.000"])


class VerdictTests(unittest.TestCase):
    def setUp(self):
        self.bp = bench_probe()

    def test_faster_needs_the_median_moved_and_most_pairs_won(self):
        self.assertEqual(self.bp.judge([100, 102, 98, 101, 99], [20, 22, 19, 21, 20])["verdict"], "FASTER")
        self.assertEqual(self.bp.judge([20, 22, 19, 21, 20], [100, 102, 98, 101, 99])["verdict"], "SLOWER")
        # The median moved, but the head lost two of five pairs: a bimodal step, not a win.
        self.assertEqual(self.bp.judge([100, 100, 100, 30, 30], [50, 50, 50, 90, 90])["verdict"], "same")
        self.assertEqual(self.bp.judge([0.3, 0.4], [0.1, 0.1])["verdict"], "same (under 1 ms)")

    def test_cpu_time_decides_when_both_sides_have_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            runs = Path(tmp) / "runs.tsv"
            rows = ["round\tside\tload\tmetric\twall_ms\tcpu_ms"]
            for r in range(1, 6):
                # Wall time swamped by load on the head's runs; the thread's CPU time halved.
                rows += [f"{r}\tbase\t20\tleases\t100\t80", f"{r}\thead\t60\tleases\t130\t40"]
            runs.write_text("\n".join(rows) + "\n")
            summary = self.bp.summarize(self.bp.read_runs(runs))
            self.assertEqual(summary["leases"]["judged_by"], "cpu")
            self.assertEqual(summary["leases"]["verdict"], "FASTER")
            self.assertEqual(summary["leases"]["wall"]["verdict"], "SLOWER")
            self.assertIn("FASTER", self.bp.report(summary))


class BenchStudyTests(unittest.TestCase):
    """bench-study.sh on a scratch study: a stamped, read-only copy, checked and cloned."""

    def run_tool(self, *args, env=None):
        return subprocess.run(["bash", str(TOOLS / "bench-study.sh"), *args], capture_output=True, text=True,
                              env={**os.environ, **(env or {})})

    def test_freeze_check_and_clone(self):
        with tempfile.TemporaryDirectory() as tmp:
            study, homes = Path(tmp) / "study", Path(tmp) / "frozen"
            study.mkdir()
            for name in ("Study.store", "Library.sqlite"):
                with sqlite3.connect(study / name) as db:
                    db.execute("create table ZQUESTIONFLAG (Z_PK integer)")
                    db.execute("insert into ZQUESTIONFLAG values (1), (2)")
            (study / "Study.schema").write_text("schema 1")
            made = self.run_tool("--from", str(study), env={"WOL_BENCH_STUDIES": str(homes)})
            self.assertEqual(made.returncode, 0, made.stderr)
            frozen = Path(made.stdout.strip())
            stamp = (frozen / "STAMP").read_text()
            self.assertIn("rows_ZQUESTIONFLAG\t2", stamp)
            self.assertFalse(os.stat(frozen / "Study.store").st_mode & stat.S_IWUSR, "the frozen store is read-only")
            self.assertEqual(self.run_tool("--check", str(frozen)).returncode, 0)

            clone = Path(tmp) / "clone"
            self.assertEqual(self.run_tool("--clone", str(frozen), str(clone)).returncode, 0)
            with sqlite3.connect(clone / "Study.store") as db:  # a run writes its clone…
                db.execute("insert into ZQUESTIONFLAG values (3)")
            self.assertEqual(self.run_tool("--check", str(frozen)).returncode, 0)  # …never the frozen copy
            self.assertNotEqual(self.run_tool("--clone", str(frozen), str(clone)).returncode, 0, "a clone's folder must be new")

            os.chmod(frozen / "Study.store", 0o600)
            with open(frozen / "Study.store", "ab") as handle:  # someone wrote the frozen copy after all
                handle.write(b"\0")
            changed = self.run_tool("--check", str(frozen))
            self.assertEqual(changed.returncode, 1)
            self.assertIn("CHANGED", changed.stderr)
            for path in frozen.rglob("*"):
                os.chmod(path, 0o700)
            os.chmod(frozen, 0o700)

    def test_it_copies_by_reading_only(self):
        text = (TOOLS / "bench-study.sh").read_text()
        self.assertIn('open="mode=ro"; [ -e "$FROM/$db-wal" ] || open="immutable=1"', text)
        self.assertIn(".backup '$OUT.part/$db'", text)
        self.assertIn('chmod -R a-w "$OUT"', text)


class BenchProbeTests(unittest.TestCase):
    def setUp(self):
        self.text = (TOOLS / "bench-probe.sh").read_text()

    def test_never_the_real_study_and_only_a_frozen_one(self):
        self.assertIn('"$NATIVE/tools/bench-study.sh" --check "$STUDY"', self.text)
        self.assertIn('*"/application support/words of life"*) die "never his real study', self.text)

    def test_pairs_alternate_on_fresh_clones(self):
        self.assertIn('if [ $((round % 2)) = 1 ]; then run_side "$round" base "$BASE_TREE"; run_side "$round" head "$HEAD_TREE"', self.text)
        self.assertIn('else run_side "$round" head "$HEAD_TREE"; run_side "$round" base "$BASE_TREE"; fi', self.text)
        self.assertIn('bench-study.sh" --clone "$STUDY" "$clone"', self.text)
        self.assertIn('rm -rf "$clone"', self.text)

    def test_a_run_gets_an_absolute_study_and_a_run_without_timings_stops_the_bench(self):
        # 2026-12-07: --out .local/bench/x handed the probe a relative study path; the test runner opened a new,
        # empty study there, every run failed at its first lookup, and the bench summed nothing as if fine.
        self.assertLess(self.text.index('OUT="$(cd "$OUT" && pwd)"'), self.text.index("run_side() {"))
        self.assertIn("printed no PROBE timing", self.text)

    def test_a_busy_mac_is_refused_or_waited_out_and_recorded(self):
        self.assertIn('die "the Mac is too busy to bench', self.text)
        self.assertIn('while over "$(load1)" "$MAX_LOAD" && [ $waited -lt "$WAIT" ]', self.text)

    def test_builds_share_the_lock_and_no_gate_ledger_is_touched(self):
        self.assertIn('/usr/bin/lockf -k -t 3600 "$LOCK" xcodebuild build-for-testing', self.text)
        self.assertIn('tests-ran.sh" "$OUT/run-$round-$side.log"', self.text)
        self.assertNotIn("release-gate/", self.text)
        self.assertNotIn("durations.tsv", self.text)


class OneToolchainTests(unittest.TestCase):
    def test_every_build_entry_point_pins_the_gates_xcode(self):
        pin = 'export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"'
        for name in ("release-gate.sh", "bench-probe.sh", "run-mac.sh", "sim-try.sh"):
            self.assertIn(pin, (TOOLS / name).read_text(), name)


class GateLedgerTests(unittest.TestCase):
    """Where release-gate.sh keeps durations.tsv and flaky.tsv, by who runs it."""

    def ledgers(self, native, main, only="", ledgers=""):
        text = (TOOLS / "release-gate.sh").read_text()
        start = text.index('HERE="$(cd "$NATIVE/.." && pwd)"')
        end = text.index("\n", text.index('FLAKY="${WOL_GATE_FLAKY:-$LEDGERS/flaky.tsv}"'))
        script = f'NATIVE="{native}"; MAIN="{main}"\n' + text[start:end] + '\necho "$DURATIONS|$FLAKY"'
        env = {k: v for k, v in os.environ.items() if not k.startswith("WOL_GATE_")}
        if only:
            env["WOL_GATE_ONLY"] = only
        if ledgers:
            env["WOL_GATE_LEDGERS"] = ledgers
        return subprocess.run(["bash", "-c", script], capture_output=True, text=True, env=env, check=True).stdout.strip()

    def test_a_hand_picked_run_from_another_checkout_keeps_its_own_ledgers(self):
        with tempfile.TemporaryDirectory() as tmp:
            main, tree = Path(tmp) / "main", Path(tmp) / "tree"
            for path in (main / "native", tree / "native"):
                path.mkdir(parents=True)
            self.assertEqual(self.ledgers(tree / "native", main, only="PageWritingUITests"),
                             f"{tree}/.local/release-gate/durations.tsv|{tree}/.local/release-gate/flaky.tsv")

    def test_landings_and_the_main_checkout_keep_the_teams_ledgers(self):
        with tempfile.TemporaryDirectory() as tmp:
            main, tree = Path(tmp) / "main", Path(tmp) / "tree"
            for path in (main / "native", tree / "native"):
                path.mkdir(parents=True)
            team = f"{main}/.local/release-gate/durations.tsv|{main}/.local/release-gate/flaky.tsv"
            self.assertEqual(self.ledgers(tree / "native", main), team)  # land.sh's landing checkout, every item
            self.assertEqual(self.ledgers(main / "native", main, only="TilesUITests"), team)  # a rerun in the main checkout
            self.assertEqual(self.ledgers(tree / "native", main, only="X", ledgers=f"{tmp}/mine"),
                             f"{tmp}/mine/durations.tsv|{tmp}/mine/flaky.tsv")


if __name__ == "__main__":
    unittest.main()
