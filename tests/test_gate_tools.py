"""The release gate's own tools (native/tools/release-gate.sh, native/tools/tests-ran.sh).

The gate cleans up its simulator clones.

On 2026-11-01 sixteen clones from four stopped or killed gate runs were still booted, and with the
run in progress they swamped batch 18's gate (load average 544). A signal alone skips bash's EXIT
trap, and a kill -9 skips every trap, so the gate exits on a signal and sweeps stale clones first.
"""

import importlib.util
import os
import re
import sqlite3
import struct
import stat
import subprocess
import tempfile
import time
import unittest
from datetime import datetime, timedelta
from pathlib import Path

TOOLS = Path(__file__).resolve().parents[1] / "native" / "tools"
GATE = TOOLS / "release-gate.sh"
LAND = TOOLS / "land.sh"
RELEASE = TOOLS / "release.sh"
TESTS_RAN = TOOLS / "tests-ran.sh"


def tool(name: str):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), TOOLS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def function_source(text: str, name: str) -> str:
    match = re.search(rf"^{name}\(\) \{{.*?^\}}$", text, re.S | re.M)
    assert match, f"{name} not found in release-gate.sh"
    return match.group(0)


class GateSimulatorCleanupTests(unittest.TestCase):
    def setUp(self):
        self.text = GATE.read_text()

    def test_a_signal_exits_so_the_exit_trap_cleans_up(self):
        for signal, code in (("INT", 130), ("TERM", 143), ("HUP", 129)):
            self.assertIn(f"trap 'exit {code}' {signal}", self.text)
        self.assertIn("trap cleanup EXIT", self.text)
        self.assertIn("trap - EXIT INT TERM HUP", function_source(self.text, "cleanup"))

    def test_the_sweep_runs_before_the_simulators_boot(self):
        sweep = self.text.index("    sweep_stale_simulators\n")
        boot = self.text.index('boot_simulators "$N" & booting=$!')
        self.assertLess(sweep, boot)

    def test_the_sweep_deletes_only_other_runs_over_four_hours_old(self):
        now = time.time()
        old = time.strftime("%Y%m%d-%H%M%S", time.localtime(now - 5 * 3600))
        recent = time.strftime("%Y%m%d-%H%M%S", time.localtime(now - 3600))
        current = time.strftime("%Y%m%d-%H%M%S", time.localtime(now - 6 * 3600))
        listing = "\n".join([
            "== Devices ==",
            "-- iOS 26.5 --",
            f"    WOL gate A {old} (11111111-1111-1111-1111-111111111111) (Booted) ",
            f"    WOL gate B {old} (22222222-2222-2222-2222-222222222222) (Shutdown) ",
            f"    WOL gate A {recent} (33333333-3333-3333-3333-333333333333) (Booted) ",
            f"    WOL gate C {current} (44444444-4444-4444-4444-444444444444) (Booted) ",
            "    iPad Air 13-inch (M4) (55555555-5555-5555-5555-555555555555) (Booted) ",
        ])
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            calls = Path(tmp) / "calls"
            (Path(tmp) / "listing").write_text(listing + "\n")
            xcrun = bin_dir / "xcrun"
            xcrun.write_text(
                "#!/bin/bash\n"
                f'if [ "$2" = list ]; then cat "{tmp}/listing"; else echo "$2 $3" >> "{calls}"; fi\n'
            )
            xcrun.chmod(xcrun.stat().st_mode | stat.S_IEXEC)
            script = "\n".join([
                "set -u -o pipefail",
                f"STAMP={current}",
                "log() { echo \"$*\"; }",
                function_source(self.text, "sweep_stale_simulators"),
                "sweep_stale_simulators",
            ])
            env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"}
            subprocess.run(["bash", "-c", script], check=True, env=env, capture_output=True, text=True)
            done = calls.read_text().split("\n") if calls.exists() else []
        self.assertEqual(sorted(line for line in done if line), sorted([
            "shutdown 11111111-1111-1111-1111-111111111111",
            "delete 11111111-1111-1111-1111-111111111111",
            "shutdown 22222222-2222-2222-2222-222222222222",
            "delete 22222222-2222-2222-2222-222222222222",
        ]))

    def test_none_up_after_the_builds_boots_again_before_it_stops(self):
        # Six landings stopped on "couldn't create and boot a simulator" (2026-11-28 to 12-07), each
        # right after its builds: clones booting while every configuration compiled missed
        # bootstatus's 300 s. Once the builds are done the Mac is free, so it tries once more, waiting.
        # (Run for real, with simctl stood in for, in GateRunTests.)
        queue = function_source(self.text, "run_queue")
        between = queue[:queue.index("die \"couldn't create and boot a simulator\"")]
        retry = between.split("-eq 0 ]", 1)
        self.assertEqual(len(retry), 2, "it checks for none up before it stops")
        again = retry[1].split("-eq 0 ]", 1)
        self.assertEqual(len(again), 2, "and again after the second go, before it stops")
        self.assertIn('boot_simulators "$N" one & booting=$!\n        while_booting\n', again[0], "boots again, and waits for those boots")
        self.assertIn('"$OUT"/ready/*', function_source(self.text, "start_workers"), "and reads what came up")


class ZeroTestsFailTests(unittest.TestCase):
    """A run that executes no tests fails, never reads as a pass.

    A test class added after the last `xcodegen generate` isn't in the project, so -only-testing it
    runs "Executed 0 tests" and xcodebuild exits 0 (SystemExtensionsUITests, 2026-11-01).
    """

    def run_check(self, result: Path, name: str = "SomeUITests", path: str | None = None):
        env = {**os.environ, "PATH": path or os.environ["PATH"]}
        return subprocess.run(["bash", str(TESTS_RAN), str(result), name],
                              env=env, capture_output=True, text=True)

    def test_a_log_that_executed_no_tests_fails_naming_the_class_and_xcodegen(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "run.log"
            log.write_text(
                "Test Suite 'Selected tests' started at 2026-11-01 13:00:00.000.\n"
                "Test Suite 'Selected tests' passed at 2026-11-01 13:00:00.001.\n"
                "\t Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds\n"
                "** TEST EXECUTE SUCCEEDED **\n"
            )
            done = self.run_check(log, "SystemExtensionsUITests")
        self.assertEqual(done.returncode, 1)
        self.assertIn("SystemExtensionsUITests", done.stderr)
        self.assertIn("xcodegen generate", done.stderr)

    def test_a_log_that_ran_tests_passes_and_one_that_never_tested_is_unread(self):
        with tempfile.TemporaryDirectory() as tmp:
            ran = Path(tmp) / "ran.log"
            ran.write_text("\t Executed 1 test, with 0 failures (0 unexpected) in 2.0 (2.0) seconds\n"
                           "\t Executed 7 tests, with 1 failure (1 unexpected) in 240.9 (240.9) seconds\n")
            never = Path(tmp) / "never.log"
            never.write_text("Testing failed:\n\tEarly unexpected exit, operation never finished bootstrapping\n")
            self.assertEqual(self.run_check(ran).returncode, 0)
            self.assertEqual(self.run_check(never).returncode, 2)
            self.assertEqual(self.run_check(Path(tmp) / "missing.log").returncode, 2)

    def test_a_result_bundle_with_no_tests_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp) / "bin"
            bin_dir.mkdir()
            xcrun = bin_dir / "xcrun"
            xcrun.write_text('#!/bin/bash\ncat "$(dirname "$0")/summary.json"\n')
            xcrun.chmod(xcrun.stat().st_mode | stat.S_IEXEC)
            bundle = Path(tmp) / "run.xcresult"
            bundle.mkdir()
            path = f"{bin_dir}:{os.environ['PATH']}"
            (bin_dir / "summary.json").write_text(
                '{"passedTests": 0, "failedTests": 0, "skippedTests": 0, "expectedFailures": 0}')
            self.assertEqual(self.run_check(bundle, path=path).returncode, 1)
            (bin_dir / "summary.json").write_text(
                '{"passedTests": 3, "failedTests": 0, "skippedTests": 0, "expectedFailures": 0}')
            self.assertEqual(self.run_check(bundle, path=path).returncode, 0)

    def test_every_gate_test_run_checks_that_tests_ran(self):
        text = GATE.read_text()
        for function, log in (("mac_suite", "mac.log"), ("mac_baselines", "mac-baselines.log"),
                              ("handwriting_tests", "handwriting.log"), ("run_class", "$name.log")):
            self.assertIn(f'none_ran "$OUT/results/{log}"', function_source(text, function), function)
        run_class = function_source(text, "run_class")
        self.assertLess(run_class.index("none_ran"), run_class.index('if [ "$failed" = 0 ]'),
                        "a run with no tests must fail before the pass check, and without a rerun")
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "run.log"
            log.write_text("\t Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds\n")
            script = "\n".join([
                f'NATIVE="{TOOLS.parent}"',
                'log() { echo "$*"; }',
                function_source(text, "none_ran"),
                f'none_ran "{log}" NewUITests',
            ])
            done = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0)
        self.assertIn("NO TESTS RAN: NewUITests", done.stdout)


class TimingOutOfTheGateTests(unittest.TestCase):
    """Timing never holds a landing back; it is measured after the push and guards the release.

    Up to 2026-12-02, 119 of 262 gates failed. Timing classes were the only failure of 22 of them,
    with the Mac's load over 20 in 21 of the 22 whose report gave it (lane gate-repair).
    """

    def setUp(self):
        self.gate = GATE.read_text()
        self.verdict = tool("timing-verdict")

    def test_the_gate_that_lets_a_landing_through_runs_no_timing_class(self):
        self.assertIn("STEPS=(build mac release hooks)", self.gate, "timing is not a default step")
        release_items = self.gate.split("if want release; then", 1)[1].split("\nfi\n", 1)[0]
        self.assertNotIn("PerformanceBaselineUITests", release_items)
        self.assertRegex(self.gate, r"if want timing; then\n    add release populated PerformanceBaselineUITests\nfi")
        self.assertIn('if want timing && selected SpeedUITests; then speed_checks "${SIMS[0]}" || status=1', self.gate)
        self.assertIn('if want timing && [ -z "${WOL_GATE_ONLY:-}" ]; then mac_baselines || status=1; fi', self.gate)
        self.assertNotIn("mac_baselines", function_source(self.gate, "mac_suite"))

    def test_the_timing_step_measures_only_on_a_settled_mac(self):
        run = self.gate.split("# MARK: The run", 1)[1]
        settle = function_source(self.gate, "settle_for_timing")
        self.assertIn('-ge "$TIMING_MAX_LOAD"', settle)
        self.assertIn('timing_verdict "NOT MEASURED"', settle)
        self.assertIn("exit 0", settle, "measuring nothing isn't a failure")
        alone = run.index("if timing_alone; then\n    settle_for_timing\n")
        self.assertLess(run.index('log "built in $((SECONDS - began)) s"'), alone,
                        "it settles after its own builds: four configurations compiling are a load too")
        self.assertLess(alone, run.index('boot_simulators "$N" & booting=$!', alone),
                        "a busy Mac is found out before any simulator is made")
        self.assertIn("if simulators_wanted && ! timing_alone; then", run, "and none is booted while it builds")
        self.assertIn("timing_alone && N=1", run, "nothing runs beside what is being timed")

    def test_a_timing_class_that_couldnt_run_measured_nothing(self):
        # The step runs from its own checkout on another tree's builds: if that can't start a test,
        # the verdict must not hold a release as a slow app would.
        end = self.gate.split("if want timing; then\n    # The timing rows' verdict", 1)[1].split("\nfi\n", 1)[0]
        broken = re.search(r"timing_broken=\"\$\(awk -F'\\t' '(.*?)' \"\$REPORT\"", end).group(1)
        header = "class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n"
        cases = {
            "SpeedUITests\thooks\tFAIL\t7\t1\t0\t900\tload 12; attempt 1: 7 passed, 1 failed; ": 0,
            "SpeedUITests\thooks\tFAIL\t0\t1\t0\t20\tattempt 1: no tests ran: run xcodegen generate in native/; ": 1,
            "PerformanceBaselineUITests\trelease\tFAIL\t0\t0\t0\t9\tno tests ran: run xcodegen generate": 1,
            "PerformanceBaselineUITests\trelease\tFAIL\t0\t1\t0\t9\tattempt 2: the simulator copy couldn't be prepared; ": 1,
            "SpeedUITests\thooks\tFAIL\t0\t1\t0\t0\tno study at /x (set WOL_GATE_SPEED_STUDY)": 1,
            "Mac baselines\tDebug\tFAIL\t2\t1\t0\t14\t2 baseline tests passed": 0,
            # A retry that recovered, beside a miss a later run measured: the miss is judged.
            "PerformanceBaselineUITests\trelease\tFAIL\t1\t1\t0\t94\tthe study's copy took 2 tries; attempt 1: 1 passed, 1 failed, 0 skipped; attempt 2: 1 passed, 1 failed, 0 skipped; ": 0,
            "PerformanceBaselineUITests\trelease\tFAIL\t1\t1\t0\t94\tattempt 1: never started (the study's copy failed); attempt 2: 1 passed, 1 failed, 0 skipped; ": 0,
            "PerformanceBaselineUITests\trelease\tFAIL\t1\t1\t0\t94\txcodebuild was killed before any test began, and started once more; attempt 1: 1 passed, 1 failed, 0 skipped; ": 0,
            "SpeedUITests\thooks\tFAIL\t7\t1\t0\t900\tload 12; attempt 1: never started (its files weren't put in place); attempt 2: 7 passed, 1 failed, 0 skipped; ": 0,
            "SpeedUITests\thooks\tFAIL\t7\t1\t0\t900\tattempt 1: 7 passed, 1 failed, 0 skipped; attempt 2: never started (no simulator: it couldn't be erased, and for another in its place: simctl couldn't create it); ": 0,
            # And one that never ran a test, in the gate's words now.
            "PerformanceBaselineUITests\trelease\tFAIL\t0\t1\t0\t9\tattempt 1: never started (the study's copy failed); attempt 2: never started (the study's copy failed); the simulator copy couldn't be prepared; ": 1,
            "SpeedUITests\thooks\tFAIL\t0\t1\t0\t9\tload 12; attempt 1: never started (the study's copy failed); attempt 1: 0 passed, 1 failed, 0 skipped; the study couldn't be copied; ": 1,
            "SpeedUITests\thooks\tFAIL\t0\t0\t0\t0\tnot measured: no simulator was left to run it": 1,
            "PerformanceBaselineUITests\trelease\tFAIL\t0\t0\t0\t0\tnot measured: it never ran": 1,
            "TilesUITests\trelease\tFAIL\t0\t0\t0\t9\tno tests ran": 0,
        }
        with tempfile.TemporaryDirectory() as tmp:
            for row, expected in cases.items():
                report = Path(tmp) / "report.tsv"
                report.write_text(header + row + "\n")
                done = subprocess.run(["awk", "-F\t", broken, str(report)], capture_output=True, text=True)
                self.assertEqual(len(done.stdout.splitlines()), expected, row)
        self.assertLess(end.index('timing_verdict "NOT MEASURED"'), end.index("timing-verdict.py\" judge"))

    def test_the_inputs_hash_is_answered_before_the_run_makes_anything(self):
        asked = self.gate.index('if [ "${1:-}" = __inputs ]; then inputs_stamp; exit $?; fi')
        self.assertLess(self.gate.index("inputs_stamp() {"), asked)
        self.assertLess(asked, self.gate.index('mkdir -p "$OUT/results"'), "no folder, report or store check for a hash")

    def speed_step(self, tmp, alone: bool, loads: list[str]):
        """speed_checks itself, run in bash with the gate's other functions stood in for."""
        tmp = Path(tmp)
        (tmp / "study").mkdir(exist_ok=True)
        (tmp / "study" / "Study.store").write_text("x")
        (tmp / "loads").write_text("\n".join(loads) + "\n")
        report = tmp / "report.tsv"
        report.write_text("")
        script = "\n".join([
            f'REPORT="{report}"; SPEED_STUDY="{tmp / "study"}"; TIMING_MAX_LOAD=25; TIMING_WAIT=30; SECONDS=0',
            "resumed() { return 1; }; log() { :; }; sleep() { :; }; speed_wipe() { :; }; refresh_simulator() { :; }",
            f"timing_alone() {{ return {0 if alone else 1}; }}",
            # Each reading takes the next line of the file; the last one repeats.
            f'load_now() {{ local f="{tmp / "loads"}" n; n="$(wc -l < "$f" | tr -d " ")"; head -1 "$f"; [ "$n" -gt 1 ] && tail -n +2 "$f" > "$f.next" && mv "$f.next" "$f"; }}',
            'speed_attempt() { echo ran >> "$REPORT.ran"; passed=8; failed=0; skipped=0; }',
            function_source(self.gate, "speed_checks"),
            'speed_checks SIM; echo "rc $?"',
        ])
        done = subprocess.run(["bash", "-u", "-c", script], capture_output=True, text=True)
        return done.stdout.strip().splitlines()[-1], report.read_text(), (tmp / "report.tsv.ran").exists(), done.stderr

    def test_the_speed_step_measures_under_the_settled_load_inside_the_timing_step_or_not_at_all(self):
        # 2026-12-02 (a021123) and 2026-12-05 (8583e44): the step settled at load 24, its own simulator and the
        # baselines class took the load over 40, SpeedUITests waited only for "under 40" (39.36, 35.70), and the
        # misses were written FAILED and each release accepted by hand.
        with tempfile.TemporaryDirectory() as tmp:
            rc, report, ran, err = self.speed_step(tmp, alone=True, loads=["38.20"])
            self.assertEqual((rc, ran, err), ("rc 1", False, ""), "a Mac that never settles is never measured")
            row = report.rstrip("\n").split("\t")
            self.assertEqual(row[:6], ["SpeedUITests", "hooks", "FAIL", "0", "0", "0"])
            self.assertEqual(row[7], "not measured: the Mac's load was 38.20 after waiting 30 s (it measures under 25)")
            self.assertEqual(len(report.splitlines()), 1)
        with tempfile.TemporaryDirectory() as tmp:
            rc, report, ran, err = self.speed_step(tmp, alone=True, loads=["41.00", "33.10", "24.90"])
            self.assertEqual((rc, ran, err), ("rc 0", True, ""), "it waits, and measures once the Mac has settled")
            self.assertIn("\tPASS\t8\t0\t0\t", report)
            self.assertIn("load 24.90 after waiting 30 s; ", report, "the load it began at is the one it read last")
        with tempfile.TemporaryDirectory() as tmp:
            rc, report, ran, err = self.speed_step(tmp, alone=False, loads=["38.20"])
            self.assertEqual((rc, ran, err), ("rc 0", True, ""), "inside a gate it runs under 40, as it always has")
            self.assertIn("load 38.20 after waiting 0 s; ", report, "and doesn't wait for the timing step's 25")
        with tempfile.TemporaryDirectory() as tmp:
            rc, report, ran, err = self.speed_step(tmp, alone=False, loads=["45.00"])
            self.assertEqual((rc, ran, err), ("rc 0", True, ""), "inside a gate it waits its ten minutes, then runs anyway")
            self.assertIn("load 45.00 after waiting 600 s; ", report, "its own patience, not the timing step's")
            self.assertNotIn("not measured", report)
        with tempfile.TemporaryDirectory() as tmp:
            rc, report, ran, err = self.speed_step(tmp, alone=True, loads=["38,20"])
            self.assertEqual((rc, ran, err), ("rc 1", False, ""), "a load written with a comma is still read")

    def test_a_class_that_couldnt_run_doesnt_hide_a_miss_another_class_measured(self):
        end = self.gate.split("if want timing; then\n    # The timing rows' verdict", 1)[1].split("\nif timing_alone; then", 1)[0]
        failed = re.search(r"timing_failed=\"\$\(awk -F'\\t' '(.*?)' \"\$REPORT\"", end).group(1)
        broken = re.search(r"timing_broken=\"\$\(awk -F'\\t' '(.*?)' \"\$REPORT\"", end).group(1)
        header = "class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n"
        unsettled = "SpeedUITests\thooks\tFAIL\t0\t0\t0\t600\tnot measured: the Mac's load was 38.20 after waiting 600 s (it measures under 25)\n"
        missed = "PerformanceBaselineUITests\trelease\tFAIL\t1\t1\t0\t94\tattempt 1: 1 passed, 1 failed, 0 skipped; \n"

        def counts(rows):
            with tempfile.TemporaryDirectory() as tmp:
                report = Path(tmp) / "report.tsv"
                report.write_text(header + rows)
                return tuple(len(subprocess.run(["awk", "-F\t", program, str(report)], capture_output=True, text=True).stdout.splitlines())
                             for program in (failed, broken))

        self.assertEqual(counts(unsettled), (1, 1), "by its counts alone: nothing ran")
        self.assertEqual(counts(unsettled + missed), (2, 1))

        def verdict(rows, load):
            """The gate's own verdict lines, run on a report with the load at the end stood in for."""
            with tempfile.TemporaryDirectory() as tmp:
                report = Path(tmp) / "report.tsv"
                report.write_text(header + rows)
                script = "\n".join([
                    f'REPORT="{report}"; OUT="{tmp}"; NATIVE="{TOOLS.parent}"; TIMING_START_LOAD=24.00',
                    f"load_now() {{ echo {load}; }}",
                    'timing_verdict() { echo "$1"; }',
                    end.split("\n", 1)[1].rsplit("\nfi", 1)[0],  # without its comment line and the closing fi
                ])
                done = subprocess.run(["bash", "-u", "-c", script], capture_output=True, text=True)
                return done.stdout.strip() + done.stderr.strip()

        passed = "SpeedUITests\thooks\tPASS\t8\t0\t0\t1310\tload 22.90 after waiting 0 s; attempt 1: 8 passed\n"
        self.assertEqual(verdict(passed, "30.0"), "PASSED")
        self.assertEqual(verdict(unsettled, "30.0"), "NOT MEASURED", "nothing ran")
        self.assertEqual(verdict(unsettled + missed, "30.0"), "FAILED", "a class that couldn't run beside a measured miss")
        self.assertEqual(verdict(unsettled + missed, "45.0"), "NOT MEASURED", "that miss on a Mac swamped by the end")
        self.assertEqual(verdict(passed + missed, "30.0"), "FAILED")

    def test_a_miss_on_a_swamped_mac_is_not_a_measurement(self):
        self.assertEqual(self.verdict.judge(failed=0, end_load=55.0), "PASSED")
        self.assertEqual(self.verdict.judge(failed=1, end_load=12.0), "FAILED")
        self.assertEqual(self.verdict.judge(failed=2, end_load=39.9), "FAILED")
        self.assertEqual(self.verdict.judge(failed=1, end_load=40.0), "NOT MEASURED")

    def test_a_measured_miss_stops_the_next_release_until_fixed_or_accepted(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp) / "repo"
            repo.mkdir()

            def git(*args):
                return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, check=True).stdout.strip()

            git("init", "-q")
            commits = []
            for n in range(4):
                git("-c", "user.name=t", "-c", "user.email=t@example.invalid", "commit", "-q", "--allow-empty", "-m", str(n))
                commits.append(git("rev-parse", "HEAD"))
            a, b, c, d = commits
            ledger = Path(tmp) / "timing" / "verdicts.tsv"
            check = lambda commit: self.verdict.check(ledger, commit, repo)

            fine, said = check(b)
            self.assertTrue(fine)
            self.assertIn("never measured", said)

            self.verdict.record(ledger, a, "PASSED", load="8.1 to 9.0")
            self.verdict.record(ledger, b, "FAILED", load="11.2 to 14.0", note="SpeedUITests: sermon tap 3.1 s over 2.5 s")
            self.assertTrue(check(a)[0], "a build before the miss isn't held")
            fine, said = check(b)
            self.assertFalse(fine)
            self.assertIn("sermon tap 3.1 s", said)
            self.assertIn("--timing-accepted", said)
            self.assertFalse(check(d)[0], "every build after the miss is held too")

            self.verdict.record(ledger, c, "NOT MEASURED", load="61.0", note="the Mac's load was 61.0")
            self.assertFalse(check(d)[0], "a landing that measured nothing clears nothing")

            # Going back to the build before the miss clears nothing for the builds after it.
            self.assertFalse(self.verdict.accept(ledger, a, "roll back to it", repo), "nothing holds a")
            self.verdict.record(ledger, a, "ACCEPTED", note="written by hand, on the older build")
            self.assertFalse(check(b)[0], "an acceptance on an older commit doesn't clear a later miss")
            self.assertFalse(check(d)[0])

            self.assertTrue(self.verdict.accept(ledger, c, "The author: the new tab is worth the 0.3 s", repo))
            self.assertTrue(check(d)[0])
            self.assertFalse(self.verdict.accept(ledger, d, "again", repo), "an acceptance is written only while a miss holds")
            self.verdict.record(ledger, d, "FAILED", note="first frame 5.4 s over 5 s")
            self.assertFalse(check(d)[0], "an acceptance covers the miss it was given for, not the next")
            self.verdict.record(ledger, d, "PASSED")
            fine, said = check(d)
            self.assertTrue(fine)
            self.assertIn("passed", said)

    def test_five_landings_unmeasured_in_a_row_are_said(self):
        with tempfile.TemporaryDirectory() as tmp:
            ledger = Path(tmp) / "verdicts.tsv"
            self.verdict.record(ledger, "c" * 40, "PASSED")
            for _ in range(4):
                self.verdict.record(ledger, "c" * 40, "NOT MEASURED")
            self.assertNotIn("warning", self.verdict.check(ledger, "c" * 40)[1])
            self.verdict.record(ledger, "c" * 40, "NOT MEASURED")
            fine, said = self.verdict.check(ledger, "c" * 40)
            self.assertTrue(fine)
            self.assertIn("warning: timing wasn't measured for the last 5 landings", said)

    def test_land_measures_after_the_push_and_release_reads_the_verdict(self):
        land = LAND.read_text()
        pushed = land.index('log "LANDED ')
        left_running = land.index('--timing-of "$HEAD_SHA"')
        self.assertLess(land.index("git push -q origin HEAD:main"), pushed)
        self.assertLess(pushed, left_running, "timing starts once main has the work")
        checks = land.split("# MARK: The checks", 1)[1].split("# MARK: Main", 1)[0]
        self.assertIn("bash native/tools/release-gate.sh >", checks, "the landing's gate has no timing step")
        self.assertLess(checks.index("wait_for_timing"), checks.index("bash native/tools/release-gate.sh >"),
                        "a landing that builds waits for a timing step still measuring those builds")
        self.assertNotIn("wait_for_timing", land.split("# MARK: The merge", 1)[1].split("# MARK: The checks", 1)[0]
                         .replace('if [ $TIMINGONLY = 1 ]; then\n    wait_for_timing', "")
                         .replace('if [ $FULLONLY = 1 ]; then\n    app_paths\n    wait_for_timing', ""),
                         "a landing of docs or Python alone waits for nothing")
        for function in ("run_timing", "record_timing", "timing_tree", "wait_for_timing"):
            self.assertNotIn("die ", function_source(land, function), "timing never fails a landing")
        tail = land.split('log "LANDED ', 1)[1]
        self.assertNotIn("die ", tail)
        self.assertNotIn("exit 1", tail)
        self.assertIn('nohup /usr/bin/lockf -k "$TIMING_LOCK"', land)
        # A build carried over from a gate that never reached main has no verdict: it is timed too.
        self.assertIn('[ -n "$NATIVE_CHANGED" ] && { [ ! -s "$GREEN/$HEAD_SHA/timing.verdict" ] || [ ${#then_full[@]} -gt 0 ]; }; then', tail)
        self.assertIn("run_timing \"$BASE\" \"$LANDING\" \"\" build timing", land, "by hand it builds main's head first")
        release = RELEASE.read_text()
        self.assertLess(release.index('timing-verdict.py" check "$TIMING_LEDGER" "$COMMIT"'), release.index("\nmac() {"),
                        "the verdict is read before anything is installed")
        self.assertIn("--timing-accepted", release)

    def run_timing(self, stamp_given, stamp_before, stamp_after, gate_verdict="PASSED\t9.1 to 10.2\t"):
        """land.sh's run_timing with the gate stood in for: the (verdict, note) it writes down."""
        land = LAND.read_text()
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            tree = tmp / "tree/native/tools"
            tree.mkdir(parents=True)
            (tmp / "logs").mkdir()
            (tmp / "gate.inputs").write_text(stamp_before + "\n")
            (tree / "release-gate.sh").write_text(
                'mkdir -p "$WOL_GATE_OUT"\n'
                f'printf \'%s\\n\' "{gate_verdict}" > "$WOL_GATE_OUT/timing.verdict"\n'
                f'echo "{stamp_after}" > "$WOL_GATE_DERIVED.inputs"\necho "ran: $*" > "$WOL_GATE_OUT/steps"\n')
            script = "\n".join([
                f'LOGS="{tmp}/logs"; BUILDS="{tmp}/gate"',
                "log() { :; }",
                'record_timing() { printf "%s|%s\\n" "$2" "$4"; }',
                function_source(land, "run_timing"),
                f'run_timing abc1234 "{tmp}/tree" "{stamp_given}" timing',
            ])
            done = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
            ran = (tmp / "logs/timing/steps").exists()
        verdict, note = done.stdout.strip().split("|", 1)
        return verdict, note, ran

    def test_the_step_left_running_measures_only_the_builds_of_its_own_commit(self):
        self.assertEqual(self.run_timing("s1", "s1", "s1")[::2], ("PASSED", True))
        verdict, note, ran = self.run_timing("s1", "s2", "s2")
        self.assertEqual((verdict, ran), ("NOT MEASURED", False), "another commit's builds are never timed as this one's")
        verdict, note, ran = self.run_timing("s1", "s1", "s2", gate_verdict="FAILED\t9.0 to 30.0\tSpeedUITests: slow")
        self.assertEqual(verdict, "NOT MEASURED", "builds replaced under the measurement (an older land.sh doesn't wait)")
        self.assertIn("another landing built over", note)
        self.assertEqual(self.run_timing("", "s1", "s9", gate_verdict="FAILED\t9.0 to 12.0\tSpeedUITests: slow")[0], "FAILED",
                         "by hand (--timing) it builds first, so the stamp may change")


class FullStepVerdictTests(unittest.TestCase):
    """The rest of the gate, after the push (lane fast-lane; tests/test_land_flow.py runs land.sh itself).

    A change that is neither his data nor his writing lands after the gate's smoke or area tier. The
    items its tier left out run once main has it, and their verdict is kept like timing's: a
    failure that was measured holds the next release, a step that was stopped holds nothing.
    """

    def setUp(self):
        self.verdict = tool("timing-verdict")

    def test_a_failed_full_step_holds_the_release_in_its_own_words(self):
        with tempfile.TemporaryDirectory() as tmp:
            ledger = Path(tmp) / "gate" / "full.tsv"
            commit = "a" * 40
            self.assertTrue(self.verdict.check(ledger, commit, kind="full")[0], "a build from before the tiers isn't held")
            self.verdict.record(ledger, commit, "NOT MEASURED", note="stopped for the next landing")
            fine, said = self.verdict.check(ledger, commit, kind="full")
            self.assertTrue(fine, "a step that was stopped measured nothing: it holds nothing")
            self.verdict.record(ledger, commit, "FAILED", note="HistoryUITests SermonBoxUITests")
            fine, said = self.verdict.check(ledger, commit, kind="full")
            self.assertFalse(fine)
            self.assertIn("HistoryUITests", said)
            self.assertIn("land.sh --full", said)
            self.assertIn("--full-accepted", said)
            self.assertNotIn("timing", said, "it isn't a timing miss, and timing's remedies don't clear it")
            self.assertTrue(self.verdict.accept(ledger, commit, "The author: that screen is being retired", kind="full"))
            self.assertTrue(self.verdict.check(ledger, commit, kind="full")[0])

    def test_a_build_gated_in_full_says_so_even_with_no_line_in_the_ledger(self):
        # 2026-12-05: 0.173.0 (243) passed the whole gate at its landing, made by an older land.sh
        # that wrote no ledger line, and release.sh said the full gate had never run to the end.
        with tempfile.TemporaryDirectory() as tmp:
            ledger = Path(tmp) / "full.tsv"
            commit = "a" * 40
            fine, said = self.verdict.check(ledger, commit, kind="full", gated_full=True)
            self.assertTrue(fine)
            self.assertNotIn("never", said)
            self.assertIn("in full when it landed", said)
            self.verdict.record(ledger, commit, "FAILED", note="HistoryUITests")
            self.assertTrue(self.verdict.check(ledger, commit, kind="full", gated_full=True)[0],
                            "the whole gate passed on this very build")
            self.assertFalse(self.verdict.check(ledger, commit, kind="full")[0], "a lighter build stays held")
            done = subprocess.run(["python3", str(TOOLS / "timing-verdict.py"), "check", str(Path(tmp) / "none.tsv"), commit,
                                   "--kind", "full", "--gated-full"], capture_output=True, text=True)
            self.assertEqual(done.returncode, 0, done.stderr)
            self.assertIn("in full when it landed", done.stdout)
        release = RELEASE.read_text()
        self.assertIn('--kind full ${GATED_FULL:+--gated-full} || exit 2', release)
        self.assertIn('[ "$TIER" != full ] || GATED_FULL=1', release)

    def test_the_landings_since_a_full_run_are_counted(self):
        with tempfile.TemporaryDirectory() as tmp:
            ledger = Path(tmp) / "full.tsv"
            self.assertEqual(self.verdict.unmeasured(ledger), 0, "no ledger yet")
            self.verdict.record(ledger, "a" * 40, "NOT MEASURED")
            self.verdict.record(ledger, "b" * 40, "PASSED")
            for n in range(3):
                self.verdict.record(ledger, f"{n}" * 40, "NOT MEASURED", note="stopped for the next landing")
            self.assertEqual(self.verdict.unmeasured(ledger), 3, "only the ones since the last that ran to the end")
            done = subprocess.run(["python3", str(TOOLS / "timing-verdict.py"), "unmeasured", str(ledger)], capture_output=True, text=True)
            self.assertEqual(done.stdout.strip(), "3", "land.sh reads this number")
            self.verdict.record(ledger, "c" * 40, "FAILED", note="HistoryUITests")
            self.assertEqual(self.verdict.unmeasured(ledger), 0, "a failure is a measurement")

    def test_release_reads_the_full_verdict_before_it_installs(self):
        release = RELEASE.read_text()
        check = 'timing-verdict.py" check "$FULL_LEDGER" "$COMMIT" --repo "$MAIN" --kind full ${GATED_FULL:+--gated-full} || exit 2'
        self.assertIn(check, release)
        self.assertLess(release.index(check), release.index("\nmac() {"), "before anything is installed")
        self.assertIn('--full-accepted) FULL_OK="${2:-}"; [ -n "$FULL_OK" ] ||', release, "accepting a failure needs its reason")
        self.assertIn('.get("tier", "full")', release, "a green build from before the tiers was gated in full")

    def test_the_full_step_never_fails_or_holds_up_a_landing(self):
        land = LAND.read_text()
        for function in ("record_full", "full_verdict", "stop_full"):
            self.assertNotIn("die ", function_source(land, function), "the full step never fails a landing")
        step = land.split('if [ -n "$FULL_OF" ]; then\n    printf', 1)[1].split("\nfi\n", 1)[0]
        self.assertNotIn("die ", step)
        self.assertIn('lockf -k -t 60 "$LAND_LOCK" true', step, "it doesn't start while a landing is running or waiting")
        self.assertNotIn('lockf -k "$TIMING_LOCK"', step, "and holds no lock the next landing would wait on")
        checks = land.split("# MARK: The checks", 1)[1].split("# MARK: Main", 1)[0]
        self.assertLess(checks.index("stop_full"), checks.index("bash native/tools/release-gate.sh >"),
                        "a landing that builds stops it first: the step is testing the builds the landing replaces")
        self.assertIn('WOL_GATE_TIER="$TIER" WOL_GATE_AREA="$AREA" bash native/tools/release-gate.sh >', checks)
        # A landing that isn't on main writes no verdict.
        tail = land.split('log "LANDED ', 1)[1]
        self.assertIn('if [ "$BUILD_TIER" = full ]; then\n        record_full "$HEAD_SHA" PASSED', tail)
        self.assertIn('|| echo unread)"', tail, "a manifest that can't be read vouches for nothing")
        self.assertIn('elif [ "$BUILD_TIER" = unread ]; then\n        record_full "$HEAD_SHA" "NOT MEASURED"', tail)
        self.assertIn('[ ! -s "$GREEN/$HEAD_SHA/full.verdict" ]', tail, "by the build's own tier: a carried build still owes its full step")
        self.assertIn("--then-full", tail)


class MacSuiteSecondTryTests(unittest.TestCase):
    """The Mac suite's failed tests run once more, alone, as an iPad item gets a second try.

    It failed 50 gates up to 2026-12-02 on one to three tests of about 3,700, different ones each
    time, and the same branch passed on its next landing.
    """

    def setUp(self):
        self.gate = GATE.read_text()

    def test_the_failed_tests_are_read_from_the_log(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "mac.log"
            log.write_text(
                "Test Case '-[WordsOfLifeTests.LibraryTabTests testRelaunchKeepsTheLibraryTabAndItsPlace]' started.\n"
                "/x/Tests/LibraryTabTests.swift:278: error: -[WordsOfLifeTests.LibraryTabTests testRelaunchKeepsTheLibraryTabAndItsPlace] : XCTAssertTrue failed\n"
                "Test Case '-[WordsOfLifeTests.LibraryTabTests testRelaunchKeepsTheLibraryTabAndItsPlace]' failed (4.1 seconds).\n"
                "Test Case '-[WordsOfLifeTests.ScriptureInkTests testAStrokeIsKept]' passed (0.1 seconds).\n"
                "Test Case '-[WordsOfLifeTests.ScriptureInkTests testStandaloneLeaf]' failed (2.0 seconds).\n"
                "Test Case '-[WordsOfLifeTests.ScriptureInkTests testStandaloneLeaf]' failed (2.0 seconds).\n"
            )
            script = function_source(self.gate, "mac_failed_tests") + f'\nmac_failed_tests "{log}"'
            done = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
        self.assertEqual(done.stdout.split(),
                         ["LibraryTabTests/testRelaunchKeepsTheLibraryTabAndItsPlace", "ScriptureInkTests/testStandaloneLeaf"])

    def run_rerun(self, failed_names, first_failed, rerun_summary):
        """mac_rerun with xcodebuild and the result reader stood in for: (result, failed, note, tests asked for)."""
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out / "results").mkdir()
            (out / "results/mac.log").write_text("".join(
                f"Test Case '-[WordsOfLifeTests.{name.replace('/', ' ')}]' failed (1.0 seconds).\n" for name in failed_names))
            script = "\n".join([
                f'OUT="{out}"; NONE_RAN="no tests ran"',
                'log() { :; }',
                'none_ran() { return 1; }',
                'mac_test() { shift; printf "%s\\n" "$@" > "$OUT/asked"; }',
                f'summary() {{ case "$1" in *mac-rerun*) echo "{rerun_summary}" ;; esac; }}',
                "load_now() { echo 9.00; }; FAILURES=/dev/null",
                *(function_source(self.gate, name) for name in ("mac_failed_tests", "mac_named_failures", "mac_failure_note", "result_failures",
                                                                "error_lines", "keep_failure", "quoted")),
                "MAC_RERUN_MOST=" + re.search(r"^MAC_RERUN_MOST=(\d+)$", self.gate, re.M).group(1),
                function_source(self.gate, "mac_rerun"),
                f'result=FAIL passed=3700 failed={first_failed} note=""',
                "mac_rerun",
                'printf "%s|%s|%s\\n" "$result" "$failed" "$note"',
            ])
            done = subprocess.run(["bash", "-c", script], capture_output=True, text=True)
            asked = (out / "asked").read_text().split() if (out / "asked").exists() else []
        result, failed, note = done.stdout.strip().split("|", 2)
        return result, failed, note, asked

    def test_failures_that_pass_alone_pass_on_the_rerun_and_are_named(self):
        result, failed, note, asked = self.run_rerun(["A/testOne", "B/testTwo"], 2, "2 0 0")
        self.assertEqual((result, failed), ("PASS on rerun", "0"))
        self.assertEqual(asked, ["-only-testing:WordsOfLifeTests/A/testOne", "-only-testing:WordsOfLifeTests/B/testTwo"])
        self.assertIn("first run: 2 failed (A/testOne B/testTwo)", note)

    def test_a_test_that_fails_again_fails_the_gate(self):
        result, failed, note, _ = self.run_rerun(["A/testOne", "B/testTwo"], 2, "1 1 0")
        self.assertEqual((result, failed), ("FAIL", "2"))
        self.assertIn("rerun: 1 passed, 1 failed", note)

    def test_many_failures_or_a_crash_get_no_second_try(self):
        many = [f"A/test{n}" for n in range(11)]
        result, failed, note, asked = self.run_rerun(many, 11, "11 0 0")
        self.assertEqual((result, failed, asked), ("FAIL", "11", []), "eleven failures is a broken build, not a flake")
        self.assertIn("first run: 11 failed", note)
        self.assertIn("more than 10: not run again", note)
        self.assertEqual(self.run_rerun(["A/testOne"], 3, "1 0 0")[3], [], "the log names fewer tests than failed: a crash")

    def test_the_suite_passes_the_gate_on_a_rerun_pass_and_checks_the_rerun_ran(self):
        suite = function_source(self.gate, "mac_suite")
        self.assertIn('[ "$result" != FAIL ]', suite)
        self.assertLess(suite.index("mac_rerun"), suite.index("printf 'Mac logic suite"))
        self.assertIn('none_ran "$OUT/results/mac-rerun.log"', function_source(self.gate, "mac_rerun"))


class FlakyLedgerTests(unittest.TestCase):
    """Second-try passes are counted, so the items that keep at it are named (418 in 262 gates were not)."""

    HEADER = "class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n"

    def setUp(self):
        self.flaky = tool("gate-flaky")

    def report(self, tmp, rows):
        path = Path(tmp) / "report.tsv"
        path.write_text(self.HEADER + "".join("\t".join(row) + "\n" for row in rows))
        return path

    def test_a_report_gives_its_second_try_passes_and_failures_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            report = self.report(tmp, [
                ("TilesUITests", "release", "PASS", "3", "0", "0", "80", ""),
                ("PageWritingUITests/testTheEraserMenuTakesOnlyItsKind", "hooks", "PASS on rerun", "1", "0", "0", "140", "attempt 1: 0 passed, 1 failed, 0 skipped; "),
                ("SermonWayBackUITests", "hooks", "FAIL", "0", "1", "0", "90", "attempt 1: …; attempt 2: …; "),
                # As resumed() copies a row an earlier run passed: " passed in <run>" on the end of its note.
                ("EditingStressUITests/testTurningWhileTyping", "hooks", "PASS on rerun", "1", "0", "0", "64", " passed in gate"),
                ("LogosFeaturesUITests/testOneNoteOnSeveralPlaces", "hooks", "PASS on rerun", "1", "0", "0", "93",
                 "attempt 1: 0 passed, 1 failed, 0 skipped;  passed in gate"),
                ("Mac logic suite", "Debug", "PASS on rerun", "3702", "0", "27", "400", "first run: 2 failed (LibraryTabTests/testRelaunch ScriptureInkTests/testLeaf); "),
            ])
            self.assertEqual(self.flaky.items(report), [
                ("PageWritingUITests/testTheEraserMenuTakesOnlyItsKind (hooks)", "PASS on rerun"),
                ("SermonWayBackUITests (hooks)", "FAIL"),
                ("Mac: LibraryTabTests/testRelaunch", "PASS on rerun"),
                ("Mac: ScriptureInkTests/testLeaf", "PASS on rerun"),
            ])
            ledger = Path(tmp) / "gate" / "flaky.tsv"
            self.assertEqual(self.flaky.record(ledger, report, "abc123"), 4)
            self.assertEqual(len(ledger.read_text().splitlines()), 4)
            clean = self.report(tmp, [("TilesUITests", "release", "PASS", "3", "0", "0", "80", "")])
            self.assertEqual(self.flaky.record(ledger, clean), 0)
            busy = self.report(tmp, [("SpeedUITests", "hooks", "FAIL", "0", "0", "0", "600",
                                      "not measured: the Mac's load was 38.20 after waiting 600 s (it measures under 25)")])
            self.assertEqual(self.flaky.record(ledger, busy), 0, "a step that never ran isn't a failing test")

    def test_a_crash_is_recorded_by_its_tests_and_a_try_lost_to_the_studys_copy_isnt_the_items(self):
        # 2026-12-05 to 12-08: four crashes recorded only as "Mac logic suite"; and all five of
        # testResizingWhileTyping's second-try passes were the copy's "database is locked".
        with tempfile.TemporaryDirectory() as tmp:
            report = self.report(tmp, [
                ("Mac logic suite", "Debug", "FAIL", "4056", "2", "37", "1075",
                 "first run: 2 failed (HandwritingFindingTests/testOne HandwritingFindingTests/testTwo), the log names 0 of them as ordinary failures (a crash, or a run cut short): not run again; "),
                ("EditingStressUITests/testResizingWhileTyping", "hooks", "PASS on rerun", "1", "0", "0", "64", "attempt 1: never started (the study's copy failed); "),
                ("TilesUITests", "release", "PASS on rerun", "3", "0", "0", "80", "attempt 1: never started (the app didn't open the study); "),
                ("SubjectsUITests", "release", "FAIL", "0", "1", "0", "80", "attempt 1: never started (the study's copy failed); attempt 2: 0 passed, 1 failed, 0 skipped; "),
            ])
            self.assertEqual(self.flaky.items(report), [
                ("Mac: HandwritingFindingTests/testOne", "FAIL"), ("Mac: HandwritingFindingTests/testTwo", "FAIL"),
                ("TilesUITests (release)", "PASS on rerun"), ("SubjectsUITests (release)", "FAIL")])

    def test_three_second_try_passes_in_two_weeks_name_an_item(self):
        with tempfile.TemporaryDirectory() as tmp:
            ledger = Path(tmp) / "flaky.tsv"
            now = datetime(2026, 12, 2, 12, 0).astimezone()
            day = lambda n: (now - timedelta(days=n)).isoformat(timespec="seconds")
            rows = [
                (day(1), "a", "PageWritingUITests/testX (hooks)", "PASS on rerun"),
                (day(3), "b", "PageWritingUITests/testX (hooks)", "PASS on rerun"),
                (day(13), "c", "PageWritingUITests/testX (hooks)", "PASS on rerun"),
                (day(2), "d", "PageWritingUITests/testX (hooks)", "FAIL"),
                (day(1), "a", "TilesUITests (release)", "PASS on rerun"),
                (day(2), "b", "TilesUITests (release)", "PASS on rerun"),
                (day(20), "c", "TilesUITests (release)", "PASS on rerun"),
                (day(1), "a", "SermonWayBackUITests (hooks)", "FAIL"),
            ]
            ledger.write_text("".join("\t".join(row) + "\n" for row in rows))
            self.assertEqual(self.flaky.flaky(ledger, now=now), [("PageWritingUITests/testX (hooks)", 3, 1)])
            self.assertEqual([row[0] for row in self.flaky.flaky(ledger, days=30, now=now)],
                             ["PageWritingUITests/testX (hooks)", "TilesUITests (release)"])

    def test_every_gate_adds_to_the_ledger_and_says_who_keeps_at_it(self):
        gate = GATE.read_text()
        end = gate.split("# MARK: The run", 1)[1]
        self.assertIn('gate-flaky.py" record "$FLAKY" "$REPORT"', end)
        self.assertIn('gate-flaky.py" report "$FLAKY"', end)


def gate_functions(text: str) -> str:
    """Every function release-gate.sh defines, as written: a test runs the real ones and stands in for few."""
    out, taking = [], False
    for line in text.splitlines():
        if not taking and re.match(r"^\w+\(\) \{", line):
            out.append(line)
            taking = not line.rstrip().endswith("}")
        elif taking:
            out.append(line)
            taking = line != "}"
    return "\n".join(out)


# simctl and xcresulttool, stood in for. STATE holds what the simulators are doing; FAKE_* say what goes wrong.
FAKE_XCRUN = r"""#!/bin/bash
S="$STATE"; mkdir -p "$S/booted" "$S/env" "$S/data"
if [ "$1" = xcresulttool ]; then
    while [ $# -gt 0 ]; do [ "$1" = --path ] && { cat "$2/summary.json" 2>/dev/null || exit 1; exit 0; }; shift; done
    exit 1
fi
shift; what="$1"; shift
echo "$what $*" >> "$S/calls"
case "$what" in
    create)
        letter="${1#WOL gate }"; case " ${FAKE_SLOW_CREATE:-} " in *" ${letter%% *} "*) /bin/sleep 1.5 ;; esac
        (set -C; n=1; while ! : > "$S/made.$n"; do n=$((n + 1)); done; echo "SIM-$n" > "$S/last.$n"; mkdir -p "$S/there"; touch "$S/there/SIM-$n"; echo "SIM-$n") 2>/dev/null ;;
    delete) [ -z "${FAKE_SLOW_DELETE:-}" ] || /bin/sleep 0.8; rm -f "$S/there/$1" "$S/booted/$1" ;;
    boot) : ;;
    bootstatus)
        echo x >> "$S/boots.$1"; tries="$(wc -l < "$S/boots.$1" | tr -d ' ')"
        echo x >> "$S/boots"; all="$(wc -l < "$S/boots" | tr -d ' ')"
        case " ${FAKE_NEVER_BOOTS:-} " in *" $1 "*) echo "Unable to boot $1: RELEASE GATE FAILED" >&2; exit 1 ;; esac
        case " ${FAKE_BOOTS_SECOND_TIME:-} " in *" $1 "*) [ "$tries" -ge "${FAKE_BOOT_TRIES:-3}" ] || exit 1 ;; esac
        [ "$all" -gt "${FAKE_FIRST_BOOTS_FAIL:-0}" ] || exit 1
        if [ "${FAKE_LATE_BOOT:-}" = "$1" ]; then # up only once this many tests have been run (20 s at most)
            for n in $(seq 1 200); do [ "$(cat "$S/runs" 2>/dev/null | wc -l)" -lt "${FAKE_LATE_AFTER:-1}" ] || break; sleep 0.1; done
        fi
        touch "$S/booted/$1" ;;
    spawn)
        [ -e "$S/booted/$1" ] || exit 1
        case "$3" in
            setenv) case " ${FAKE_NO_SETENV:-} " in *" $1 "*) exit 1 ;; esac; echo "$5" > "$S/env/$1" ;;
            getenv) cat "$S/env/$1" 2>/dev/null ;;
        esac ;;
    io) for shot; do :; done # a screenshot: the start-up logo on the simulators FAKE_LOGO names
        case " ${FAKE_NO_SHOT:-} " in *" $1 "*) exit 1 ;; esac
        case " ${FAKE_LOGO:-} " in *" $1 "*) cp "$S/logo.bmp" "$shot"; exit 0 ;; esac
        if [ "${FAKE_LOGO_THEN_NONE:-}" = "$1" ]; then [ ! -e "$S/shot.$1" ] || exit 1; touch "$S/shot.$1"; cp "$S/logo.bmp" "$shot"; exit 0; fi
        if [ "${FAKE_LOGO_AT_FIRST:-}" = "$1" ]; then echo x >> "$S/shots.$1"; [ "$(wc -l < "$S/shots.$1")" -gt 3 ] || { cp "$S/logo.bmp" "$shot"; exit 0; }; fi
        cp "$S/home.bmp" "$shot" ;;
    erase) case " ${FAKE_NO_ERASE:-} " in *" $1 "*) echo "Unable to erase $1" >&2; exit 1 ;; esac; rm -f "$S/env/$1" "$S/booted/$1" ;;
    shutdown) rm -f "$S/booted/$1" ;;
    get_app_container) mkdir -p "$S/data/$1"; echo "$S/data/$1" ;;
    uninstall) rm -rf "$S/data/$1" ;;
    install) [ -z "${FAKE_NO_INSTALL:-}" ] || exit 1 ;;
    launch) n="$S/data/$1/Library/Application Support/Words of Life/Native"; [ -n "${FAKE_NEVER_OPENS:-}" ] || echo 1 > "$n/Study.schema" ;;
esac
exit 0
"""

# xcodebuild: each run does what the next line of PLAN says (pass, fail, crash, kill, kill-mid, …), and keeps
# what the gate gave it. One word a run; the last line repeats.
FAKE_XCODEBUILD = r"""#!/bin/bash
bundle="" only="" udid=""
while [ $# -gt 0 ]; do
    case "$1" in -resultBundlePath) bundle="$2"; shift ;; -only-testing:*) only="$only${1#*:} " ;; *id=*) udid="${1##*id=}" ;; esac; shift
done
plan="$PLAN"; [ ! -f "$PLAN.$udid" ] || plan="$PLAN.$udid"
word="$(head -1 "$plan")"
[ "$(wc -l < "$plan" | tr -d ' ')" -le 1 ] || { tail -n +2 "$plan" > "$plan.$$" && mv "$plan.$$" "$plan"; }
echo "$word $udid only:$only unbuffered:${NSUnbufferedIO:-no} local:$(cat "$STATE/env/$udid" 2>/dev/null)" >> "$STATE/runs"
if [ "${FAKE_HOLD:-}" = "$udid" ]; then # this simulator's tests wait for one to begin on the other (20 s at most)
    for n in $(seq 1 200); do ! grep -q " $FAKE_HOLD_FOR " "$STATE/runs" || break; sleep 0.1; done
fi
echo "Command line invocation: xcodebuild test-without-building"
started() { echo "Test Suite 'Selected tests' started at 2026-12-12."; echo "Test Case '-[WordsOfLifeUITests.SomeUITests testIt]' started."; }
said() { mkdir -p "$bundle"; touch "$bundle/Info.plist"; echo "$1" > "$bundle/summary.json"; echo "	 Executed $2 tests, with $3 failures (0 unexpected) in 1.0 (1.0) seconds"; }
case "$word" in
    pass) started; said '{"passedTests": 1, "failedTests": 0, "skippedTests": 0}' 1 0 ;;
    fail) started; echo "/x/SomeUITests.swift:9: error: -[WordsOfLifeUITests.SomeUITests testIt] : XCTAssertTrue failed - the RELEASE GATE FAILED line he wrote: results in /x (3 min)"
          said '{"passedTests": 0, "failedTests": 1, "skippedTests": 0}' 1 1; exit 65 ;;
    bootstrap) echo "Testing failed:"; echo "	Early unexpected exit, operation never finished bootstrapping"; exit 65 ;;
    kill) kill -9 $$ ;;
    kill-bundle) mkdir -p "$bundle"; touch "$bundle/Info.plist"; kill -9 $$ ;;
    kill-partial) mkdir -p "$bundle/Staging"; kill -9 $$ ;;
    kill-mid) started; kill -9 $$ ;;
    kill-late) /bin/sleep 2; kill -9 $$ ;;
    stall) started; exec /bin/sleep 30 ;;
    mac-crash) echo "Test Suite 'All tests' started"; echo "Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches."
          said '{"passedTests": 4056, "failedTests": 2, "skippedTests": 37, "testFailures": [{"failureText": "Crash: xctest", "testIdentifierString": "HandwritingFindingTests/testOne()"}, {"failureText": "Test crashed with signal trap.", "testIdentifierString": "HandwritingFindingTests/testTwo()"}]}' 4058 2; exit 65 ;;
esac
"""

FAKE_SQLITE = r"""#!/bin/bash
echo "$*" >> "$STATE/sqlite"
for last; do :; done
case "$last" in
    .backup*)
        to="${last#.backup \'}"; to="${to%\'}"
        [ ! -e "$to" ] || echo "left over: $to" >> "$STATE/leftovers"
        fails="$(cat "$STATE/copies-to-fail" 2>/dev/null || echo 0)"
        if [ "$fails" -gt 0 ] && [[ "$to" != *"/qa-study/"* ]]; then echo $((fails - 1)) > "$STATE/copies-to-fail"; echo half > "$to"; echo "Error: database is locked" >&2; exit 1; fi
        echo whole > "$to" ;;
    *quick_check*) cat "$STATE/quick_check" 2>/dev/null || echo ok ;;
esac
"""


def bitmap(shade, width=48, height=64):
    """A 32-bit BMP, top row first, as simctl writes one."""
    pixels = b"".join(bytes([shade(x, y)] * 3 + [255]) for y in range(height) for x in range(width))
    return struct.pack("<2sIHHIIiiHHIIiiII", b"BM", 54 + len(pixels), 0, 0, 54, 40, width, -height, 1, 32, 0, len(pixels), 0, 0, 0, 0) + pixels


class GateRunTests(unittest.TestCase):
    """The gate's own functions and its run section, in bash, with the system's tools stood in for.

    Lane gate-causes (2026-12-12): of the 21 full gates that didn't pass since 2026-12-02, 11 were test or
    harness faults or a swamped Mac and 4 found no simulator. What may be tried again here is only what
    ran no test; everything a test could have done stays a failure.
    """

    def setUp(self):
        self.text = GATE.read_text()
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name).resolve()
        self.out, self.state = self.dir / "land" / "run" / "gate", self.dir / "state"
        for path in (self.out / "results", self.out / "stores", self.state, self.dir / "bin", self.dir / "qa",
                     self.dir / "data", self.dir / "nasb", self.dir / "home/Library/Logs/DiagnosticReports", self.dir / "ledgers"):
            path.mkdir(parents=True)
        for name, body in (("xcrun", FAKE_XCRUN), ("xcodebuild", FAKE_XCODEBUILD), ("sqlite3", FAKE_SQLITE)):
            (self.dir / "bin" / name).write_text(body)
            (self.dir / "bin" / name).chmod(0o755)
        for name in ("Study.store", "Library.sqlite"):
            (self.dir / "qa" / name).write_text("x")
        (self.dir / "data/people.sqlite3").write_text("x")
        # A black screen with a white mark in it, and a light one.
        (self.state / "logo.bmp").write_bytes(bitmap(lambda x, y: 255 if 22 <= x < 26 and 30 <= y < 34 else 0))
        (self.state / "home.bmp").write_bytes(bitmap(lambda x, y: 180))
        (self.out / "report.tsv").write_text("class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n")
        self.plan("pass")

    def plan(self, *words, udid=None):
        (self.dir / ("plan" if udid is None else f"plan.{udid}")).write_text("\n".join(words) + "\n")

    def preamble(self, steps="release hooks"):
        return "\n".join([
            "set -u -o pipefail",
            f'NATIVE="{TOOLS.parent}"; OUT="{self.out}"; REPORT="$OUT/report.tsv"; QA_STORE="{self.dir}/qa"; DATA_HOME="{self.dir}/data"; NASB95="{self.dir}/nasb"',
            f'LEDGERS="{self.dir}/ledgers"; DURATIONS="$LEDGERS/durations.tsv"; FAILURES="$LEDGERS/failures.tsv"; FLAKY="$LEDGERS/flaky.tsv"',
            f'RELEASE_DD="{self.dir}/dd"; HOOKS_DD="{self.dir}/dd"; MAC_DD="{self.dir}/dd"; INK_DD="{self.dir}/dd"; STAMP=20261212-120000; BUNDLE=b; DEVICE_TYPE=t; RUNTIME=r',
            f'STEPS=({steps}); TIER=full; TIMING_MAX_LOAD=25; TIMING_WAIT=0; SPEED_STUDY="{self.dir}/speed"; SPEED_PRIVATE="{self.dir}/private"; SPEED_HOME=""; SPEED_RUN=""; SPEED_UDID=""; SPEED_TIMEOUT=60',
            "REFERENCE_FILES=(people); SPLIT=' '; SMOKE=''; ITEMS=(); ORDERED=(); SIMS=(); booting=''; status=0; began=0",
            gate_functions(self.text),
            # The settings written between the functions: whatever the script gives them now.
            *[line for line in self.text.splitlines() if re.match(
                r"^(NONE_RAN|MAC_RERUN_MOST|COPY_FAILED|QA_SNAPSHOT|KILLED_WITHIN|KILLED_NOTE|BOOT_LIMIT|SCREEN_LIMIT|SIM_FAILED|FRESH_UDID|SETUP_FAILED|workers|WORKING)=", line)],
            "sleep() { /bin/sleep 0.02; }; load_now() { echo 12.50; }; check_stack() { :; }",
        ])

    def bash(self, script, timeout=90, **env):
        env = {**{k: v for k, v in os.environ.items() if not k.startswith("WOL_")}, "PATH": f"{self.dir}/bin:{os.environ['PATH']}",
               "HOME": str(self.dir / "home"), "STATE": str(self.state), "PLAN": str(self.dir / "plan"), **env}
        path = self.dir / "run.sh"
        path.write_text(script)
        return subprocess.run(["bash", str(path)], capture_output=True, text=True, env=env, timeout=timeout)

    def rows(self):
        return [line.split("\t") for line in (self.out / "report.tsv").read_text().splitlines()[1:]]

    def lines(self, name):
        path = self.state / name
        return path.read_text().splitlines() if path.exists() else []

    def log(self):
        path = self.out / "gate.log"
        return path.read_text() if path.exists() else ""

    def item(self, kind="empty", build="hooks", extra="", **env):
        """run_class on one simulator that is up: (its exit, its one row)."""
        script = self.preamble() + "\n" + "\n".join([
            "mkdir -p \"$OUT/sims\" \"$OUT/ready\" \"$STATE/booted\" \"$STATE/env\" \"$OUT/qa-study\"; echo SIM-0 > \"$OUT/sims/A\"; echo SIM-0 > \"$OUT/ready/A\"",
            "touch \"$STATE/booted/SIM-0\"; echo 1 > \"$STATE/env/SIM-0\"; WORKER_UDID=SIM-0; touch \"$OUT/qa-study/Study.store\"",
            extra, f'run_class {build} {kind} SIM-0 SomeUITests; echo "rc $? now:$WORKER_UDID"'])
        done = self.bash(script, **env)
        rows = self.rows()
        self.assertEqual(len(rows), 1, done.stdout + done.stderr)
        self.assertEqual(len(rows[0]), 8, "the report keeps its eight columns")
        return done.stdout.strip().splitlines()[-1], rows[0]

    def section(self, items, simulators=2, steps="release hooks", extra="", **env):
        """The run itself, from the simulators' count to the workers' end, without the builds."""
        run = self.text.split("# MARK: The run", 1)[1]
        count = run[run.index('N="$(simulator_count)"'):run.index("if want build; then")]
        work = run[run.index("if simulators_wanted; then\n    # The shipping-configuration"):run.index("# This run's times become the next run's order")]
        script = "\n".join([self.preamble(steps), f"ITEMS=({' '.join(chr(39) + item + chr(39) for item in items)})",
                            f"simulator_count() {{ echo {simulators}; }}; sweep_private_studies() {{ :; }}; sweep_stale_simulators() {{ :; }}; settle_for_timing() {{ :; }}",
                            extra, count, work, 'echo "status $status"'])
        return self.bash(script, **env)

    # MARK: The QA study's copies (item 1)

    def wal_store(self, folder):
        """A real pair of stores as the QA study's are: write-ahead logging, an empty -wal and a -shm beside them."""
        folder.mkdir(parents=True, exist_ok=True)
        for name in ("Study.store", "Library.sqlite"):
            path = folder / name
            for old in folder.glob(name + "*"):
                old.unlink()
            db = sqlite3.connect(path)
            db.execute("pragma journal_mode=wal")
            db.execute("create table t(x)")
            db.executemany("insert into t values (?)", [("x" * 500,)] * 2000)
            db.commit()
            db.close()
            Path(f"{path}-wal").write_bytes(b"")
            Path(f"{path}-shm").write_bytes(b"\0" * 32768)

    def test_four_copies_of_the_study_at_once_never_meet_a_lock(self):
        # "Error: database is locked" spent the first try of 24 items from 2026-11-28 to 12-12.
        (self.dir / "bin" / "sqlite3").unlink()  # the real one
        self.wal_store(self.dir / "qa")
        snapshot = "snapshot_study || exit 9" if "snapshot_study() {" in self.text else ":"
        script = self.preamble() + f"""
{snapshot}
bad=0
for round in $(seq 1 40); do
    pids=()
    for w in 1 2 3 4; do (rm -rf "$OUT/stores/$w"; copy_study "$OUT/stores/$w") & pids+=($!); done
    for p in "${{pids[@]}}"; do wait "$p" || bad=$((bad + 1)); done
done
for w in 1 2 3 4; do for db in Study.store Library.sqlite; do /usr/bin/sqlite3 "file:$OUT/stores/$w/$db?immutable=1" 'select count(*) from t; pragma quick_check'; done; done
echo "bad $bad"
"""
        done = self.bash(script)
        self.assertEqual(done.stdout.split(), ["2000", "ok"] * 8 + ["bad", "0"], done.stderr)
        self.assertNotIn("locked", done.stderr)

    def test_a_study_copy_that_fails_is_tried_again_and_costs_the_item_nothing(self):
        (self.state / "copies-to-fail").write_text("2\n")
        rc, row = self.item()
        self.assertEqual(rc, "rc 0 now:SIM-0")
        self.assertEqual(row[2:6], ["PASS", "1", "0", "0"], "its first try ran, and passed")
        self.assertEqual(len(self.lines("runs")), 1)
        self.assertEqual(self.lines("leftovers"), [], "the half-made copy goes before each try")
        self.assertRegex(row[7], r"^the study's copy took 3 tries; $")

    def test_copies_that_keep_failing_end_as_a_failed_row_in_bounded_tries(self):
        (self.state / "copies-to-fail").write_text("1000\n")
        rc, row = self.item()
        self.assertEqual((rc, row[2]), ("rc 1 now:SIM-0", "FAIL"))
        self.assertEqual(self.lines("runs"), [], "no test ran")
        self.assertEqual(1000 - int((self.state / "copies-to-fail").read_text()), 6, "three copies for each of the two tries")
        self.assertIn("attempt 1: never started (the study's copy failed); attempt 2: never started (the study's copy failed); ", row[7])
        self.assertRegex(row[7], "couldn.t be prepared", "a timing row that never ran reads as not measured")

    def test_a_study_the_app_never_opens_and_an_app_that_wont_install_each_cost_a_try(self):
        for env, why in (({"FAKE_NEVER_OPENS": "1"}, "the app didn't open the study"), ({"FAKE_NO_INSTALL": "1"}, "the app wasn't installed")):
            with self.subTest(why):
                self.setUp()
                rc, row = self.item(kind="populated", build="release", **env)
                self.assertEqual(row[2], "FAIL")
                self.assertEqual(self.lines("runs"), [])
                self.assertIn(f"attempt 1: never started ({why}); attempt 2: never started ({why}); ", row[7])
                copies = [line for line in self.lines("sqlite") if ".backup" in line]
                self.assertLessEqual(len(copies), 4, "nothing but sqlite's copy is tried again for free")

    def test_the_populated_kind_gets_the_free_copies_too(self):
        (self.state / "copies-to-fail").write_text("1\n")
        rc, row = self.item(kind="populated", build="release")
        self.assertEqual((rc, row[2]), ("rc 0 now:SIM-0", "PASS"))
        self.assertIn("the study's copy took 2 tries", row[7])

    def test_a_scratch_copy_never_goes_where_his_own_data_is(self):
        real = self.dir / "home/Library/Application Support/Words of Life/Native"
        real.mkdir(parents=True)
        (real / "Study.store").write_text("his")
        done = self.bash(self.preamble() + f'\ncopy_qa_study "{real}"; echo "rc $?"; container() {{ :; }}; populate SIM-0; echo "rc $?"')
        self.assertEqual([line for line in done.stdout.splitlines() if line.startswith("rc")], ["rc 1", "rc 1"])
        self.assertEqual((real / "Study.store").read_text(), "his")
        self.assertEqual(self.lines("sqlite"), [])

    def test_his_real_study_keeps_its_own_path(self):
        # Never through the snapshot, never immutable while a -wal is there (the running app may be
        # writing it), never retried, and nothing of it in the results.
        study = self.dir / "speed"
        study.mkdir()
        for name in ("Study.store", "Library.sqlite"):
            (study / name).write_text("x")
            (study / f"{name}-wal").write_text("")
        done = self.bash(self.preamble() + f'\ncopy_study "{self.dir}/private/1/study" "$SPEED_STUDY"; echo "rc $?"')
        self.assertEqual(done.stdout.split()[-1], "0", done.stderr)
        self.assertEqual(self.lines("sqlite"), [f"file:{study}/{name}?mode=ro .backup '{self.dir}/private/1/study/{name}'"
                                               for name in ("Study.store", "Library.sqlite")])
        attempt = function_source(self.text, "speed_attempt")
        self.assertIn('if ! copy_study "$store" "$SPEED_STUDY"', attempt)
        self.assertIn('store="$SPEED_HOME/study"', attempt)
        for word in ("copy_qa_study", "QA_SNAPSHOT", "keep_failure", '-resultBundlePath "$OUT', "killed_before_a_test"):
            self.assertNotIn(word, attempt)
        self.assertNotIn("keep_failure", function_source(self.text, "speed_checks"))
        snapshot = function_source(self.text, "snapshot_study")
        self.assertNotIn("SPEED", snapshot + function_source(self.text, "copy_qa_study"))
        self.assertIn('"file:$QA_STORE/$db?$open"', snapshot)
        self.assertNotIn("immutable", self.text.split("speed_attempt() {", 1)[1].split("# MARK: The queue", 1)[0])
        self.assertEqual(self.text.count('QA_SNAPSHOT="'), 1)

    def test_the_snapshot_is_checked_and_a_bad_one_stops_the_gate_before_any_item(self):
        (self.state / "quick_check").write_text("*** in database main ***\n")
        done = self.section(["hooks|empty|SomeUITests|"])
        self.assertEqual(done.returncode, 2, done.stdout + done.stderr)
        self.assertIn("GATE STOPPED: the QA study", self.log())
        self.assertEqual(self.lines("runs"), [])
        self.assertEqual(len([line for line in self.lines("sqlite") if ".backup" in line]), 3, "three tries, no more")

    def test_the_snapshot_reads_a_wal_that_holds_something_and_only_then(self):
        (self.dir / "qa" / "Study.store-wal").write_text("")
        (self.dir / "qa" / "Library.sqlite-wal").write_text("pages")
        self.bash(self.preamble() + "\nsnapshot_study")
        opened = [line for line in self.lines("sqlite") if ".backup" in line]
        self.assertIn("Study.store?immutable=1", opened[0])
        self.assertIn("Library.sqlite?mode=ro", opened[1])

    # MARK: xcodebuild killed before a test (item 5)

    def test_an_xcodebuild_killed_before_any_test_is_started_once_more(self):
        self.plan("kill", "pass")
        rc, row = self.item()
        self.assertEqual((rc, row[2]), ("rc 0 now:SIM-0", "PASS"), "nothing had been tested: not a rerun")
        self.assertEqual([line.split()[0] for line in self.lines("runs")], ["kill", "pass"])
        self.assertIn("killed before any test began, and started once more", row[7])
        self.assertTrue((self.out / "results/hooks-SomeUITests-1-killed.log").exists(), "the killed run's log is kept")
        self.assertIn("unbuffered:YES", self.lines("runs")[0])
        self.setUp()
        self.plan("kill-partial", "pass")
        self.assertEqual(self.item()[1][2], "PASS", "a bundle it had only begun can't be read")

    def test_every_other_end_counts_as_a_failed_try(self):
        for words, said in ((("kill-mid", "kill-mid"), "xcodebuild was killed (status 137)"),
                            (("kill-bundle", "kill-bundle"), "xcodebuild was killed (status 137)"),
                            (("stall", "stall"), "stopped at its 1 s limit"),
                            (("bootstrap", "bootstrap"), "no test began (status 65)"),
                            (("fail", "fail"), "its tests ended (status 65)")):
            with self.subTest(words[0]):
                self.setUp()
                self.plan(*words)
                rc, row = self.item(extra="limit_for() { echo 1; }" if words[0] == "stall" else "")
                self.assertEqual((rc, row[2]), ("rc 1 now:SIM-0", "FAIL"))
                self.assertEqual(len(self.lines("runs")), 2, "two tries, and no third run")
                self.assertNotIn("started once more", row[7])
                self.assertIn(said, self.log())
                self.assertIn("load 12.50", self.log())

    def test_a_second_kill_fails_the_try_and_an_item_gets_one_restart_in_all(self):
        self.plan("kill", "kill", "kill", "pass")
        rc, row = self.item()
        self.assertEqual((rc, row[2]), ("rc 1 now:SIM-0", "FAIL"))
        self.assertEqual(len(self.lines("runs")), 3, "one restart for the item, none for its second try")
        self.assertEqual(row[7].count("started once more"), 1)

    def test_a_late_kill_is_no_restart(self):
        self.plan("kill-late", "pass")
        rc, row = self.item(extra="KILLED_WITHIN=1")
        self.assertEqual(row[2], "PASS on rerun", "it counted as the first try")
        check = self.preamble() + '\necho "Command line" > "$OUT/results/x.log"\n' + "\n".join(
            f'killed_before_a_test {status} {seconds} x && echo yes || echo no' for status, seconds in
            ((137, 3), (137, 60), (124, 3), (65, 3), (143, 3), (0, 3)))
        self.assertEqual(self.bash(check).stdout.split(), ["yes", "no", "no", "no", "no", "no"])
        for line in ("Test Suite 'Selected tests' started at", "Test Case '-[A b]' started.", "Testing started"):
            done = self.bash(self.preamble() + f'\necho "{line}" > "$OUT/results/x.log"; killed_before_a_test 137 3 x && echo yes || echo no')
            self.assertEqual(done.stdout.split(), ["no"], line)

    def test_the_handwriting_tests_are_started_once_more_too_and_once_only(self):
        for words, result, runs in ((("kill", "pass"), "PASS", 2), (("kill", "kill", "pass"), "FAIL", 2), (("kill-mid", "pass"), "FAIL", 1)):
            with self.subTest(words):
                self.setUp()
                self.plan(*words)
                self.bash(self.preamble() + "\nhandwriting_tests SIM-0")
                self.assertEqual([row[2] for row in self.rows()], [result])
                self.assertEqual(len(self.lines("runs")), runs)

    # MARK: The Mac suite

    def mac(self, *words):
        self.plan(*words)
        done = self.bash(self.preamble("mac") + '\nmac_suite; echo "rc $?"')
        self.assertEqual(len(self.rows()), 1, done.stdout + done.stderr)
        return done.stdout.split()[-1], self.rows()[0]

    def test_the_mac_suite_killed_before_a_test_is_started_once_more_and_once_only(self):
        rc, row = self.mac("kill", "pass")
        self.assertEqual((rc, row[2]), ("0", "PASS"))
        self.assertIn("killed before any test began, and started once more", row[7])
        self.setUp()
        rc, row = self.mac("kill", "kill", "pass")
        self.assertEqual((rc, row[2], len(self.lines("runs"))), ("1", "FAIL", 2))
        self.setUp()
        rc, row = self.mac("kill-mid", "pass")
        self.assertEqual((rc, row[2], len(self.lines("runs"))), ("1", "FAIL", 1), "a test had begun")

    def test_a_mac_crash_names_its_tests_and_is_still_never_run_again(self):
        # 2026-12-05, 12-07 twice and 12-08: the row read "4056 passed, 2 failed" and nothing more.
        reports = self.dir / "home/Library/Logs/DiagnosticReports"
        old = reports / "xctest-2026-12-08-010101.ips"
        old.write_text("{}")
        os.utime(old, (time.time() - 3600, time.time() - 3600))
        (self.dir / "bin/xcodebuild").write_text(FAKE_XCODEBUILD.replace("mac-crash) ", f'mac-crash) /bin/sleep 1.1; echo "{{}}" > "{reports}/xctest-new.ips"; '))
        rc, row = self.mac("mac-crash", "pass")
        self.assertEqual((rc, row[2], len(self.lines("runs"))), ("1", "FAIL", 1), "naming it triggers no rerun")
        self.assertIn("first run: 2 failed (HandwritingFindingTests/testOne HandwritingFindingTests/testTwo)", row[7])
        self.assertIn("not run again", row[7])
        self.assertNotIn("signal trap", row[7], "what a test said stays out of the committed notes")
        self.assertNotIn(".ips", row[7])
        self.assertIn("Test crashed with signal trap.", self.log())
        self.assertIn(f"{reports}/xctest-new.ips", self.log())
        self.assertNotIn("xctest-2026-12-08-010101.ips", self.log(), "another session's crash, before this suite")
        self.assertEqual(tool("gate-flaky").items(self.out / "report.tsv"),
                         [("Mac: HandwritingFindingTests/testOne", "FAIL"), ("Mac: HandwritingFindingTests/testTwo", "FAIL")])

    def test_a_crash_with_no_results_is_named_from_the_logs_last_list(self):
        (self.out / "results/mac.log").write_text("Failing tests:\n\tOwnBooksTests.testOpens()\n\tTilesTests.testTwo()\n\n** TEST EXECUTE FAILED **\n")
        done = self.bash(self.preamble() + "\nmac_named_failures")
        self.assertEqual(done.stdout.split(), ["OwnBooksTests/testOpens", "TilesTests/testTwo"], done.stderr)

    # MARK: Why a try failed (item 4)

    def test_a_failed_try_leaves_its_reason_where_the_gates_folder_doesnt_take_it(self):
        self.plan("fail", "pass")
        rc, row = self.item()
        self.assertEqual(row[2], "PASS on rerun")
        self.assertNotIn("XCTAssertTrue", row[7], "landing_record.py commits the notes to Git")
        kept = (self.dir / "ledgers/failures.tsv").read_text().splitlines()
        self.assertEqual(len(kept), 1)
        cells = kept[0].split("\t")
        self.assertEqual(cells[1], "run/gate")
        self.assertEqual(cells[3:6], ["hooks", "SomeUITests", "1"])
        self.assertEqual(cells[7], "12.50")
        self.assertIn("SomeUITests testIt: XCTAssertTrue failed", cells[8])
        self.assertIn("XCTAssertTrue failed", self.log())
        self.assertIn('FAILURES="${WOL_GATE_FAILURES:-$LEDGERS/failures.tsv}"', self.text, "beside the ledgers, not under $OUT")

    def test_no_line_a_test_wrote_reads_as_a_verdict(self):
        self.plan("fail", "fail")
        self.item()
        (self.out / "results/long.log").write_text("/x.swift:1: error: -[WordsOfLifeUITests.A b] : " + "GATE STOPPED FAIL GREEN PARTIAL RUN PASSED " * 40 + "\n")
        self.bash(self.preamble() + "\nkeep_failure A hooks 1 'it ended' long")
        quoted = [line for line in self.log().splitlines() if "why:" in line]
        self.assertGreaterEqual(len(quoted), 4)
        for line in quoted:
            self.assertNotRegex(line, r"RELEASE GATE|GATE STOPPED|GREEN|FAIL|min\)$", "land.sh's and team_metrics.py's patterns")
            self.assertLess(len(line), 330)

    def test_only_the_tests_own_time_sets_the_next_runs_stall_limit(self):
        # limit_for is three times the last time: a boot waited for twice must not raise it.
        rc, row = self.item(extra='prepare() { /bin/sleep 3; }')
        key, seconds = (self.out / "durations.tsv").read_text().split("\t")
        self.assertEqual(key, "hooks|SomeUITests|")
        self.assertGreaterEqual(int(row[6]) - int(seconds), 2, "the row says what the item took, the ledger what its test took")

    # MARK: The rerun's simulator (item 2)

    def test_a_rerun_starts_only_on_a_simulator_that_is_up_with_its_setting_made(self):
        for env, now, why in (({}, "SIM-0", "erased and booted afresh"),
                              ({"FAKE_BOOTS_SECOND_TIME": "SIM-0", "FAKE_BOOT_TRIES": "2"}, "SIM-0", "waiting once more"),
                              ({"FAKE_NEVER_BOOTS": "SIM-0"}, "SIM-1", "it didn't finish booting"),
                              ({"FAKE_NO_ERASE": "SIM-0"}, "SIM-1", "it couldn't be erased"),
                              ({"FAKE_NO_SETENV": "SIM-0"}, "SIM-1", "WOL_LOCAL_ONLY couldn't be set"),
                              ({"FAKE_LOGO": "SIM-0"}, "SIM-1", "its screen still showed the start-up logo")):
            with self.subTest(why):
                self.setUp()
                self.plan("fail", "pass")
                rc, row = self.item(extra="SCREEN_LIMIT=1", **env)
                self.assertEqual((rc, row[2]), (f"rc 0 now:{now}", "PASS on rerun"))
                first, second = self.lines("runs")
                self.assertIn(f" {now} ", second)
                self.assertIn("local:1", second, "a Release build without it would start CloudKit")
                self.assertIn(why, self.log())
                self.assertEqual((self.out / "sims/A").read_text().strip(), now, "cleanup deletes from here")
                if now != "SIM-0":
                    self.assertIn("delete SIM-0", self.lines("calls"))
                    self.assertIn("create WOL gate A 20261212-120000 t r", self.lines("calls"), "the name the sweep looks for")
                    self.assertEqual([path.name for path in (self.out / "sims").iterdir()], ["A"])

    def test_a_simulator_is_ready_once_its_screen_is_past_the_start_up_logo(self):
        ask = lambda limit=1, **env: self.bash(self.preamble() + f'\nSCREEN_LIMIT={limit}; mkdir -p "$STATE/booted"; ready_simulator SIM-9; echo "rc $? $SIM_FAILED"', **env).stdout.strip().splitlines()[-1]
        self.assertEqual(ask(), "rc 0")
        self.assertEqual(ask(limit=30, FAKE_LOGO_AT_FIRST="SIM-9"), "rc 0")
        self.assertEqual(len(self.lines("shots.SIM-9")), 4, "looked at until the logo had gone")
        self.assertEqual(ask(FAKE_LOGO="SIM-9"), "rc 1 its screen still showed the start-up logo after 1 s")
        self.assertEqual(ask(FAKE_LOGO_THEN_NONE="SIM-9"), "rc 1 its screen still showed the start-up logo after 1 s",
                         "a picture that fails at the end doesn't undo the logo seen before it")
        # No picture at all says nothing about the screen: the run goes on, and the log says so.
        self.assertEqual(ask(FAKE_NO_SHOT="SIM-9"), "rc 0")
        self.assertIn("couldn't be photographed", self.log())
        self.assertEqual(list(self.out.glob("screen-*")), [])

    def test_with_no_simulator_to_be_had_the_item_fails_and_says_so(self):
        self.plan("fail", "pass")
        rc, row = self.item(FAKE_NEVER_BOOTS="SIM-0 SIM-1")
        self.assertEqual((rc, row[2]), ("rc 1 now:", "FAIL"), "and its worker has none for its later items")
        self.assertEqual(len(self.lines("runs")), 1)
        self.assertIn("attempt 2: never started (no simulator: it didn't finish booting", row[7])
        self.assertNotRegex(row[7], "couldn.t be (prepared|copied)", "its first try ran, and its miss stands")
        self.assertEqual(list((self.out / "sims").iterdir()) + list((self.out / "ready").iterdir()), [])

    def test_the_speed_steps_rerun_needs_a_ready_simulator_too(self):
        (self.dir / "speed").mkdir()
        (self.dir / "speed/Study.store").write_text("x")
        script = lambda: self.preamble("timing") + """
mkdir -p "$OUT/sims" "$OUT/ready"; echo SIM-0 > "$OUT/sims/A"; echo SIM-0 > "$OUT/ready/A"
speed_attempt() { echo "$2" >> "$STATE/speed"; ran=1; passed=7 failed=1 skipped=0; }
speed_checks SIM-0; echo "rc $?" """
        self.bash(script(), FAKE_NEVER_BOOTS="SIM-0")
        self.assertEqual(self.lines("speed"), ["SIM-0", "SIM-1"], "the second try is on the replacement")
        self.setUp()
        (self.dir / "speed").mkdir()
        (self.dir / "speed/Study.store").write_text("x")
        self.bash(script(), FAKE_NEVER_BOOTS="SIM-0 SIM-1")
        self.assertEqual(self.lines("speed"), ["SIM-0"])
        row = self.rows()[0]
        self.assertEqual(row[2:6], ["FAIL", "7", "1", "0"], "the miss its first try measured")
        self.assertIn("attempt 2: never started (no simulator", row[7])

    # MARK: Simulators that don't boot, and the queue (item 3)

    # A Mac suite that is still going until a test has run on a simulator (12 s at most).
    MAC_GOING = """mac_suite() {
        for n in $(seq 1 120); do [ ! -e "$STATE/runs" ] || break; /bin/sleep 0.1; done
        [ -e "$STATE/runs" ] || touch "$STATE/after-mac"
        printf 'Mac logic suite\\tDebug\\tPASS\\t1\\t0\\t0\\t4\\t\\n' >> "$REPORT"
    }
    trap 'kill $(jobs -p) 2>/dev/null' EXIT"""

    def test_a_running_mac_suite_doesnt_hold_up_the_second_boot(self):
        # 2026-12-08, twice: "booting again", then 9 and 13 minutes, until the Mac suite ended.
        done = self.section(["hooks|empty|SomeUITests|"], simulators=1, steps="mac release hooks", extra=self.MAC_GOING, FAKE_FIRST_BOOTS_FAIL="1")
        self.assertFalse((self.state / "after-mac").exists(), "the item ran while the Mac suite was still going")
        self.assertIn("status 0", done.stdout, done.stderr)
        self.assertIn("booting again", self.log())
        self.assertEqual(len(self.lines("runs")), 1)

    def test_none_up_twice_stops_the_gate_at_once_with_what_simctl_said(self):
        done = self.section(["hooks|empty|SomeUITests|", "hooks|empty|OtherUITests|"], steps="mac release hooks", extra=self.MAC_GOING,
                            FAKE_NEVER_BOOTS=" ".join(f"SIM-{n}" for n in range(9)))
        self.assertEqual(done.returncode, 2)
        self.assertFalse((self.state / "after-mac").exists(), "it doesn't wait for the Mac suite to say so")
        self.assertIn("GATE STOPPED: couldn't create and boot a simulator", self.log())
        self.assertIn("Unable to boot SIM-", self.log(), "simctl's own words")
        self.assertNotIn("RELEASE GATE FAILED", self.log())
        self.assertEqual(len([c for c in self.lines("calls") if c.startswith("create")]), 4, "two together, then two one at a time")

    def test_the_second_go_boots_one_at_a_time_and_begins_with_the_first_up(self):
        done = self.section([f"hooks|empty|C{n}UITests|" for n in range(3)], simulators=3, FAKE_FIRST_BOOTS_FAIL="3", FAKE_LATE_BOOT="SIM-5", FAKE_LATE_AFTER="3")
        self.assertIn("status 0", done.stdout, done.stderr)
        calls = [c for c in self.lines("calls") if c.startswith(("create", "bootstatus"))]
        second = calls[6:]
        self.assertTrue(all(c.startswith("create" if n % 2 == 0 else "bootstatus") for n, c in enumerate(second)), second)
        self.assertEqual({line.split()[1] for line in self.lines("runs")}, {"SIM-4"}, "it didn't wait for the slow one")
        self.assertEqual(len(self.rows()), 3)

    def test_a_simulator_up_late_joins_and_its_failures_count(self):
        self.plan("pass", udid="SIM-1")
        self.plan("fail", udid="SIM-2")
        done = self.section([f"hooks|empty|C{n}UITests|" for n in range(4)], extra="refresh_simulator() { FRESH_UDID=$1; }",
                            FAKE_LATE_BOOT="SIM-2", FAKE_HOLD="SIM-1", FAKE_HOLD_FOR="SIM-2")
        ran_on = {line.split()[1] for line in self.lines("runs")}
        self.assertEqual(ran_on, {"SIM-1", "SIM-2"}, done.stderr)
        self.assertIn("status 1", done.stdout, "the late worker's failure fails the gate")
        self.assertEqual(len(self.rows()), 4)

    def test_no_more_simulators_than_items_left_and_none_for_a_run_already_passed(self):
        earlier = self.dir / "earlier"
        earlier.mkdir()
        header = "class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n"
        items = ["hooks|empty|AUITests|", "hooks|empty|BUITests|TEST_RUNNER_X=1", "hooks|-|WordsOfLifeHandwritingTests|"]
        passed = ["AUITests\thooks\tPASS\t1\t0\t0\t9\t", "BUITests (TEST_RUNNER_X=1)\thooks\tPASS on rerun\t1\t0\t0\t9\tx; ",
                  "WordsOfLifeHandwritingTests\tDebug\tPASS\t5\t0\t0\t4\tthe private benchmark left out by name"]
        (earlier / "report.tsv").write_text(header + "\n".join(passed) + "\n")
        done = self.section(items, simulators=4, WOL_GATE_RESUME=str(earlier))
        self.assertIn("status 0", done.stdout, done.stdout + done.stderr)
        self.assertEqual(self.lines("calls"), [], "nothing left to run: no simulator is asked for")
        self.assertEqual(len(self.rows()), 3, "and every row is carried over, once")
        self.assertTrue(all(row[7].endswith(" passed in earlier") for row in self.rows()))
        self.setUp()
        (earlier := self.dir / "earlier").mkdir()
        (earlier / "report.tsv").write_text(header + "\n".join(passed[:2]) + "\n")
        done = self.section(items, simulators=4, WOL_GATE_RESUME=str(earlier))
        self.assertIn("status 0", done.stdout, done.stdout + done.stderr)
        self.assertEqual(len([c for c in self.lines("calls") if c.startswith("create")]), 1, "one item left, one simulator")

    def test_the_count_is_capped_and_the_speed_step_alone_still_gets_one(self):
        def needed(items, steps, n, **env):
            return self.bash(self.preamble(steps) + f"\nITEMS=({items}); simulators_needed {n}", **env).stdout.strip()
        self.assertEqual(needed("'hooks|empty|A|' 'hooks|empty|B|'", "hooks", 4), "2")
        self.assertEqual(needed("'hooks|empty|A|' 'hooks|empty|B|'", "hooks", 1), "1")
        self.assertEqual(needed("", "timing", 1), "1", "SpeedUITests isn't in the queue")
        self.assertEqual(needed("", "hooks", 4), "0")

    def test_every_item_asked_for_has_one_row_or_the_gate_fails(self):
        # With a queue that begins early and simulators that are replaced, an item nobody ran must not pass unseen.
        self.assertIn("status 0", self.section(["hooks|empty|AUITests|", "hooks|empty|BUITests|"]).stdout)
        self.setUp()
        lost = 'next_index() { local n; n="$(cat "$OUT/queue.next")"; echo $((n + 1)) > "$OUT/queue.next"; [ "$n" != 0 ] || n=1; echo "$n"; }'
        done = self.section(["hooks|empty|AUITests|", "hooks|empty|BUITests|"], simulators=1, extra=lost)
        self.assertIn("status 1", done.stdout)
        self.assertIn("rows in the report, not one", self.log())
        self.setUp()
        done = self.section(["hooks|empty|AUITests|"], steps="mac release hooks", extra="mac_suite() { :; }")
        self.assertIn("status 1", done.stdout, "a Mac suite that was asked for and left no row")

    def test_a_worker_with_no_simulator_left_leaves_the_queue_to_the_others(self):
        self.plan("fail", udid="SIM-1")
        self.plan("pass", udid="SIM-2")
        done = self.section([f"hooks|empty|C{n}UITests|" for n in range(5)],
                            extra='refresh_simulator() { SIM_FAILED="it was gone"; rm -f "$OUT/ready/$(letter_of "$1")"; return 1; }',
                            FAKE_HOLD="SIM-2", FAKE_HOLD_FOR="SIM-1")
        self.assertIn("status 1", done.stdout)
        results = sorted(row[2] for row in self.rows())
        self.assertEqual(results, ["FAIL", "PASS", "PASS", "PASS", "PASS"], "one item lost its simulator; the rest ran")
        self.assertIn("has no simulator left", self.log())

    def left_behind(self, made):
        """The simulators still there once the processes a stopped run left have ended (5 s at most)."""
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline and (len(list(self.state.glob("made.*"))) < made or list((self.state / "there").glob("*"))):
            time.sleep(0.2)
        return sorted(path.name for path in (self.state / "there").glob("*"))

    def test_a_run_stopped_while_simulators_are_being_made_leaves_none(self):
        # A and B are up, C and D still being created, when a landing stops the run before it (or Ctrl-C).
        self.bash(self.preamble() + """
trap cleanup EXIT
boot_simulators 4 & booting=$!
/bin/sleep 0.7
exit 143""", FAKE_SLOW_CREATE="C D", FAKE_SLOW_DELETE="1")
        self.assertEqual(self.left_behind(4), [])
        self.assertEqual(len(list(self.state.glob("made.*"))), 4, "all four were made")
        self.assertFalse((self.out / "sims").exists() or (self.out / "ready").exists())

    def test_a_run_stopped_while_a_replacement_is_being_made_leaves_none(self):
        self.bash(self.preamble() + """
trap cleanup EXIT
mkdir -p "$OUT/sims" "$OUT/ready"; echo SIM-0 > "$OUT/sims/A"; echo SIM-0 > "$OUT/ready/A"
refresh_simulator SIM-0 &
/bin/sleep 0.7
exit 143""", FAKE_NO_ERASE="SIM-0", FAKE_SLOW_CREATE="A")
        self.assertEqual(self.left_behind(1), [])
        self.assertEqual(len(list(self.state.glob("made.*"))), 1, "the replacement was made")

    def test_a_second_run_into_the_same_folder_starts_its_own_report(self):
        row = "AUITests\thooks\tFAIL\t0\t1\t0\t9\tan earlier run's\n"
        with (self.out / "report.tsv").open("a") as report:
            report.write(row)
        done = self.bash(self.preamble() + "\nfresh_report; cat \"$REPORT\"")
        self.assertEqual(done.stdout, "class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n", done.stderr)
        kept = list(self.out.glob("report-before-*.tsv"))
        self.assertEqual([path.read_text().endswith(row) for path in kept], [True], "set aside, never thrown away")
        self.bash(self.preamble() + "\nfresh_report")
        self.assertEqual(len(list(self.out.glob("report-before-*.tsv"))), 1, "nothing to set aside in a new folder")
        run = self.text.split("# MARK: The run", 1)[1]
        self.assertLess(run.index("\nfresh_report\n"), run.index('N="$(simulator_count)"'))
        self.assertNotIn("\nfresh_report\n", self.text.split("# MARK: The run", 1)[0], "the nested build call passes through there")

    def test_a_reason_cut_inside_a_character_is_kept_in_any_shell(self):
        long = "e" * 299 + chr(0x201c) + "quoted" + chr(0x201d)
        (self.dir / "said.txt").write_text(f"first\n{long}\nlast\n", encoding="utf-8")
        for locale in ("en_US.UTF-8", "C"):
            with self.subTest(locale):
                self.bash(self.preamble() + f'\nquoted < "{self.dir}/said.txt" > "{self.dir}/out.txt"', LC_ALL=locale, LANG=locale)
                got = (self.dir / "out.txt").read_bytes().splitlines()
                self.assertEqual((len(got), got[0], got[-1]), (3, b'"first"', b'"last"'))

    def test_no_bare_wait_and_no_shared_simulator_output(self):
        for n, line in enumerate(self.text.splitlines(), 1):
            self.assertNotRegex(line.split("#", 1)[0], r"(^|[;&{]\s*|\bthen\s+|\bdo\s+)wait\s*($|[;&}|])", f"line {n}: a bare wait takes in the Mac suite")
        sim = function_source(self.text, "sim")
        self.assertIn('timeout "$limit" xcrun simctl "$@" 2>> "$OUT/simctl.log"', sim)
        for name in ("ready_simulator", "screen_up", "make_simulator", "refresh_simulator", "delete_simulator"):
            self.assertNotIn("xcrun", function_source(self.text, name), f"{name}: every simctl call is bounded")

    # MARK: What the timing verdict reads (condition 4)

    def test_a_retry_that_recovered_never_hides_a_later_miss_from_the_timing_verdict(self):
        end = self.text.split("if want timing; then\n    # The timing rows' verdict", 1)[1]
        broken = re.search(r"timing_broken=\"\$\(awk -F'\\t' '(.*?)' \"\$REPORT\"", end).group(1)

        def unmeasured():
            return len(subprocess.run(["awk", "-F\t", broken, str(self.out / "report.tsv")], capture_output=True, text=True).stdout.splitlines())
        go = lambda: self.preamble("timing").replace("load_now()", "prepare() { if [ -e \"$STATE/prepared\" ]; then return 0; fi; touch \"$STATE/prepared\"; SETUP_FAILED=\"the app didn't open the study\"; return 1; }; load_now()")
        self.plan("fail")
        self.bash(go() + '\nmkdir -p "$OUT/sims" "$OUT/ready"; echo SIM-0 > "$OUT/sims/A"; WORKER_UDID=SIM-0; run_class release populated SIM-0 PerformanceBaselineUITests')
        self.assertEqual((self.rows()[0][2], unmeasured()), ("FAIL", 0), "its second try ran and missed: " + self.rows()[0][7])
        self.setUp()
        (self.dir / "speed").mkdir()
        (self.dir / "speed/Study.store").write_text("x")
        self.plan("fail")
        self.bash(go() + '\nmkdir -p "$OUT/sims" "$OUT/ready"; echo SIM-0 > "$OUT/sims/A"; speed_checks SIM-0')
        self.assertEqual((self.rows()[0][2], unmeasured()), ("FAIL", 0), "the same for SpeedUITests: " + self.rows()[0][7])
        self.setUp()
        (self.dir / "speed").mkdir()
        (self.dir / "speed/Study.store").write_text("x")
        self.bash(self.preamble("timing") + "\nprepare() { return 1; }; mkdir -p \"$OUT/sims\" \"$OUT/ready\"; echo SIM-0 > \"$OUT/sims/A\"; speed_checks SIM-0")
        self.assertEqual((self.rows()[0][2], unmeasured()), ("FAIL", 1), "neither try ran: nothing was measured")


if __name__ == "__main__":
    unittest.main()
