"""The release gate's own tools (native/tools/release-gate.sh, native/tools/tests-ran.sh).

The gate cleans up its simulator clones.

On 2026-11-01 sixteen clones from four stopped or killed gate runs were still booted, and with the
run in progress they swamped batch 18's gate (load average 544). A signal alone skips bash's EXIT
trap, and a kill -9 skips every trap, so the gate exits on a signal and sweeps stale clones first.
"""

import importlib.util
import os
import re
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
                function_source(self.gate, "mac_failed_tests"),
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
        self.assertEqual(self.run_rerun(many, 11, "11 0 0")[3], [], "eleven failures is a broken build, not a flake")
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


if __name__ == "__main__":
    unittest.main()
