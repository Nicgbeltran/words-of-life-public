"""land.sh from start to finish, in a throwaway repository with a stand-in gate (lane fast-lane).

What it holds: a landing's size decides its gate (scripts/ask_track.py), a landing that changes
nothing the apps are built from doesn't wait behind one that is gating, and the part of the gate a
lighter tier leaves out runs after the push, is stopped by the next landing that builds, and holds
the next release only when it ran and failed.

Lane paper added two things a landing does by itself: a quick, standard or deep landing writes its
own record and lands it with the lane, and every landing ends with the triggers that are true.
Neither can stop a landing.

The real land.sh, timing-verdict.py, ask_track.py, changed_tests.py, landing_record.py and
team_metrics.py are copied in; release-gate.sh is a stand-in
that writes down how it was called and keeps a green build as the real one does. Its own locks,
ledgers and folders, so a landing really in progress on this Mac is never waited on or touched.
"""

import json
import os
import shutil
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = "native/WordsOfLife/"

STUB_GATE = r'''#!/bin/bash
# A stand-in for the release gate: it writes down how it was called, and keeps a green build.
# Its queue, as the real gate's script names its classes in code (the sorter leaves comments out):
QUEUE="TodayNavigationUITests HistoryUITests"
NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
inputs() { git -C "$NATIVE" ls-tree -r HEAD -- native shared | grep -v -E $'\tnative/tools/|\\.md$' | shasum | cut -c1-40; }
if [ "${1:-}" = __inputs ]; then inputs; exit; fi
OUT="${WOL_GATE_OUT:?}"; mkdir -p "$OUT"
DERIVED="${WOL_GATE_DERIVED:-$NATIVE/build/gate}"
sha="$(git -C "$NATIVE" rev-parse HEAD)"
echo "$sha" > "$OUT/commit"
printf 'steps=%s|tier=%s|area=%s|resume=%s|sha=%s\n' "$*" "${WOL_GATE_TIER:-}" "${WOL_GATE_AREA:-}" "${WOL_GATE_RESUME:+yes}" "$sha" >> "$STUB_DIR/gate.log"
printf 'class\tbuild\tresult\n' > "$OUT/report.tsv"
hold() { # while the file is there
    local i=0
    while [ -e "$STUB_DIR/$1" ] && [ $i -lt 900 ]; do sleep 0.2; i=$((i + 1)); done
}
if [ "$*" = timing ]; then printf 'PASSED\t1.0 to 1.0\t\n' > "$OUT/timing.verdict"; exit 0; fi
if [ "$*" = "release hooks" ]; then # the full step
    trap 'echo stopped >> "$STUB_DIR/gate.log"; exit 143' TERM
    [ ! -e "$STUB_DIR/fail-early" ] || printf 'HistoryUITests\thooks\tFAIL\n' >> "$OUT/report.tsv"
    touch "$STUB_DIR/full-running"
    hold slow-full
    if [ -e "$STUB_DIR/fail-full" ]; then
        printf 'HistoryUITests\thooks\tFAIL\n' >> "$OUT/report.tsv"; echo "RELEASE GATE FAILED" >> "$OUT/gate.log"; exit 1
    fi
    echo "PARTIAL RUN PASSED" >> "$OUT/gate.log"; exit 0
fi
touch "$STUB_DIR/gate-running"
hold slow-gate
mkdir -p "$(dirname "$DERIVED")"; inputs > "$DERIVED.inputs"
if [ -e "$STUB_DIR/fail-gate" ]; then
    printf 'HistoryUITests\thooks\tFAIL\n' >> "$OUT/report.tsv"; echo "RELEASE GATE FAILED" >> "$OUT/gate.log"; exit 1
fi
echo "RELEASE GATE PASSED" >> "$OUT/gate.log"
if [ "${WOL_GATE_SHIP:-1}" = 1 ]; then
    dest="$WOL_GREEN/$sha"; mkdir -p "$dest"
    python3 -c 'import json, sys; json.dump({"commit": sys.argv[1], "version": "0.1.0", "build": "1", "tier": sys.argv[2]}, open(sys.argv[3], "w"))' \
        "$sha" "${WOL_GATE_TIER:-full}" "$dest/manifest.json"
    printf '%s\n' "$sha" > "$WOL_GREEN/latest"
fi
exit 0
'''

CODE_MAP = """| Feature | Files | Tests | Decision |
|---|---|---|---|
| Today | `V/TodayView.swift` | TodayNavigationUITests | 12 |
"""


class LandFlowTests(unittest.TestCase):
    maxDiff = None

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="wol-land-flow-")).resolve()
        self.stub = self.tmp / "stub"
        self.stub.mkdir()
        (self.tmp / "bin").mkdir()
        xcodegen = self.tmp / "bin/xcodegen"
        xcodegen.write_text("#!/bin/bash\nexit 0\n")
        xcodegen.chmod(0o755)
        self.full_ledger = self.tmp / "full.tsv"
        self.timing_ledger = self.tmp / "timing.tsv"
        # Nothing of a real landing's settings (this suite runs inside one) reaches the copy.
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("WOL_", "GIT_"))}
        self.env.update(
            PATH=f"{self.tmp / 'bin'}:{self.env['PATH']}", STUB_DIR=str(self.stub), WOL_GREEN=str(self.tmp / "green"),
            WOL_LAND_LOCK=str(self.tmp / "land.lock"), WOL_TIMING_LOCK=str(self.tmp / "timing.lock"),
            WOL_LAND_LIGHT_LOCK=str(self.tmp / "light.lock"), WOL_FULL_PID=str(self.tmp / "full.pid"),
            WOL_FULL_LEDGER=str(self.full_ledger), WOL_TIMING_LEDGER=str(self.timing_ledger),
            GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.com")
        self.origin = self.tmp / "origin.git"
        self.main = self.tmp / "main"
        self.work = self.tmp / "work"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(self.origin)], check=True, env=self.env)
        subprocess.run(["git", "clone", "-q", str(self.origin), str(self.work)], check=True, env=self.env, capture_output=True)
        files = {
            ".gitignore": ".local/\nnative/build/\n__pycache__/\n",
            "native/project.yml": 'settings:\n  MARKETING_VERSION: "0.1.0"\n  CURRENT_PROJECT_VERSION: "1"\n',
            "native/tools/release-gate.sh": STUB_GATE,
            "docs/code-map.md": CODE_MAP,
            APP + "Views/TodayView.swift": "struct TodayView {}\n",
            APP + "Model/Models.swift": "final class Note {}\n",
            APP + "Model/BookCatalog.swift": "struct BookCatalog {}\n",
            "tests/test_ok.py": "import unittest\n\n\nclass T(unittest.TestCase):\n    def test_ok(self):\n        pass\n",
        }
        for path, text in files.items():
            self.write(path, text)
        for path in ("native/tools/land.sh", "native/tools/timing-verdict.py", "scripts/ask_track.py", "scripts/changed_tests.py",
                     "scripts/landing_record.py", "scripts/team_metrics.py"):
            (self.work / path).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / path, self.work / path)
        self.git(self.work, "checkout", "-q", "-b", "main")
        self.git(self.work, "add", ".")
        self.git(self.work, "commit", "-q", "-m", "first")
        self.git(self.work, "push", "-q", "origin", "main")
        subprocess.run(["git", "clone", "-q", str(self.origin), str(self.main)], check=True, env=self.env, capture_output=True)

    def tearDown(self):
        # The steps a landing leaves running (timing, the full step) are this test's own: by PID.
        (self.stub / "slow-full").unlink(missing_ok=True)
        (self.stub / "slow-gate").unlink(missing_ok=True)
        listing = subprocess.run(["ps", "-Ao", "pid=,command="], capture_output=True, text=True).stdout
        for line in listing.splitlines():
            pid, _, command = line.strip().partition(" ")
            if str(self.tmp) in command and pid.isdigit() and int(pid) != os.getpid():
                subprocess.run(["kill", pid], capture_output=True)
        shutil.rmtree(self.tmp, ignore_errors=True)

    # MARK: Helpers

    def git(self, repo, *args):
        return subprocess.run(["git", "-C", str(repo), *args], check=True, capture_output=True, text=True, env=self.env).stdout.strip()

    def write(self, path, text):
        full = self.work / path
        full.parent.mkdir(parents=True, exist_ok=True)
        full.write_text(text)

    def branch(self, name, files):
        self.git(self.work, "fetch", "-q", "origin")
        self.git(self.work, "checkout", "-q", "-B", name, "origin/main")
        for path, text in files.items():
            self.write(path, text)
        self.git(self.work, "add", ".")
        self.git(self.work, "commit", "-q", "-m", name)
        self.git(self.work, "push", "-q", "-f", "origin", name)
        return name

    def land(self, *args, wait=True):
        command = ["bash", str(self.main / "native/tools/land.sh"), *args]
        if not wait:
            return subprocess.Popen(command, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        done = subprocess.run(command, env=self.env, capture_output=True, text=True, timeout=600)
        done.text = done.stdout + done.stderr
        return done

    def with_a_green_build(self):
        done = self.land("--main")
        self.assertEqual(done.returncode, 0, done.text)

    def head(self):
        return self.git(self.origin, "rev-parse", "main")

    def subjects(self):
        return self.git(self.origin, "log", "--format=%s", "main")

    def gate_calls(self):
        log = self.stub / "gate.log"
        return [dict(part.split("=", 1) for part in line.split("|")) for line in (log.read_text().splitlines() if log.exists() else [])
                if "=" in line]

    def gate_runs(self):
        """The gates that landings waited for (not timing, not the full step)."""
        return [call for call in self.gate_calls() if call["steps"] == ""]

    def rows(self, ledger):
        if not ledger.exists():
            return []
        return [dict(zip(("when", "commit", "verdict", "load", "note"), line.split("\t"))) for line in ledger.read_text().splitlines()]

    def wait_for(self, what, test, seconds=180):
        deadline = time.time() + seconds
        while time.time() < deadline:
            found = test()
            if found:
                return found
            time.sleep(0.2)
        self.fail(f"waited {seconds} s for {what}\ngate calls: {self.gate_calls()}\nfull ledger: {self.rows(self.full_ledger)}")

    def full_row(self, commit):
        return self.wait_for(f"the full step's verdict for {commit[:7]}",
                             lambda: next((row for row in self.rows(self.full_ledger) if row["commit"] == commit), None))

    def check(self, commit):
        return subprocess.run(["python3", str(self.main / "native/tools/timing-verdict.py"), "check", str(self.full_ledger), commit,
                               "--repo", str(self.main), "--kind", "full"], capture_output=True, text=True)

    # MARK: Light landings

    def test_a_docs_landing_runs_no_gate_and_doesnt_wait_behind_one(self):
        self.with_a_green_build()
        (self.stub / "slow-gate").touch()
        (self.stub / "gate-running").unlink(missing_ok=True)
        gating = self.land(self.branch("screen", {APP + "Views/TodayView.swift": "struct TodayView { let x = 1 }\n"}), wait=False)
        self.wait_for("the first landing's gate", (self.stub / "gate-running").exists)
        runs = len(self.gate_runs())

        docs = self.land(self.branch("docs", {"docs/note.md": "a note\n"}))
        self.assertEqual(docs.returncode, 0, docs.text)
        self.assertIn("a light landing", docs.text)
        self.assertIn("LANDED docs", docs.text)
        self.assertIn("track: light", docs.text, "the landing says what size it was")
        self.assertIn("Land docs on main", self.subjects(), "it landed while the other was still in its gate")
        self.assertEqual(len(self.gate_runs()), runs, "and ran no gate")
        self.assertIn("green build carried over", docs.text, "main's head still has a green build to release")
        self.assertIsNone(gating.poll(), "the gating landing is still going")

        (self.stub / "slow-gate").unlink()
        out, _ = gating.communicate(timeout=600)
        self.assertEqual(gating.returncode, 0, out)
        self.assertIn("main moved while landing", out)
        land = (ROOT / "native/tools/land.sh").read_text()
        self.assertIn('WOL_LAND_HOLDS_LIGHT=1 exec /usr/bin/lockf -k "$LIGHT_LOCK" bash "$SELF" "${ARGS[@]}"', land,
                      "it lands again with light landings held back, so one can't move main under it a second time")
        self.assertIn("no gate, its apps carry over", out, "its gated build is what the new main builds: no second gate")
        self.assertEqual(len(self.gate_runs()), runs, "one gate for the one change to the apps")
        self.assertIn("Land screen on main", self.subjects())
        landed = self.head()
        self.assertTrue((self.tmp / "green" / landed / "manifest.json").exists())
        # The build was gated at the area tier on a commit that never reached main. The commit that
        # did land still owes the rest of the gate (the data-safety review's first finding).
        self.assertIn("the rest of the gate (this landed at the area tier) runs after it", out)
        self.assertEqual(self.full_row(landed)["verdict"], "PASSED")
        after = [call for call in self.gate_calls() if call["steps"] == "release hooks"]
        self.assertEqual([(call["tier"], call["resume"], call["sha"]) for call in after], [("full", "yes", landed)],
                         "every item on the commit that landed, with what its gate passed standing")

    def test_a_tools_change_with_no_green_build_to_carry_goes_to_the_gate(self):
        done = self.land(self.branch("tools", {"native/tools/extra.sh": "echo hi\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("on to its queue", done.text)
        self.assertEqual([run["tier"] for run in self.gate_runs()], ["full"], "a light change that does need the gate gets all of it")
        self.assertIn("Land tools on main", self.subjects())

    # MARK: Tiers

    def test_a_screen_change_lands_at_the_area_tier_and_the_rest_runs_after_the_push(self):
        self.with_a_green_build()
        done = self.land(self.branch("screen", {APP + "Views/TodayView.swift": "struct TodayView { let x = 1 }\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        run = self.gate_runs()[-1]
        self.assertEqual((run["tier"], run["area"]), ("area", "TodayNavigationUITests"))
        self.assertIn("track: standard", done.text)
        self.assertIn("the rest of the gate (this landed at the area tier) runs after it", done.text)
        landed = self.head()
        row = self.full_row(landed)
        self.assertEqual(row["verdict"], "PASSED")
        after = [call for call in self.gate_calls() if call["steps"] == "release hooks"]
        self.assertEqual([(call["tier"], call["resume"], call["sha"]) for call in after], [("full", "yes", landed)],
                         "every item, with what the landing's gate passed standing")
        self.assertEqual(self.check(landed).returncode, 0)
        timing = [row for row in self.rows(self.timing_ledger) if row["commit"] == landed]
        self.assertEqual([row["verdict"] for row in timing], ["PASSED"], "timing is measured first, as before")

    def test_his_data_gets_the_full_gate_and_no_step_after(self):
        self.with_a_green_build()
        done = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 1 }\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "full")
        self.assertIn("track: deep", done.text)
        row = self.full_row(self.head())
        self.assertEqual((row["verdict"], row["note"]), ("PASSED", "gated in full when it landed"))
        self.wait_for("timing", lambda: any(row["commit"] == self.head() for row in self.rows(self.timing_ledger)))
        self.assertEqual([call for call in self.gate_calls() if call["steps"] == "release hooks"], [])

    def test_track_can_be_raised_but_never_lowered(self):
        self.with_a_green_build()
        runs = len(self.gate_runs())
        raised = self.land(self.branch("docs", {"docs/note.md": "a note\n"}), "--track", "deep")
        self.assertEqual(raised.returncode, 0, raised.text)
        self.assertIn("track raised from light to deep", raised.text)
        self.assertEqual([run["tier"] for run in self.gate_runs()[runs:]], ["full"], "a change to the tools can be gated by asking")
        lowered = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 2 }\n"}), "--track", "quick")
        self.assertEqual(lowered.returncode, 0, lowered.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "full")
        wrong = self.land("docs", "--track", "light")
        self.assertEqual(wrong.returncode, 2)

    def test_a_change_to_the_gates_own_script_is_gated_though_no_app_file_changed(self):
        self.with_a_green_build()
        runs = len(self.gate_runs())
        gate = (self.work / "native/tools/release-gate.sh").read_text()
        done = self.land(self.branch("gate-tools", {"native/tools/release-gate.sh": gate + "# a change\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertEqual([run["tier"] for run in self.gate_runs()[runs:]], ["smoke"], "the new script ran once before main had it")
        self.assertNotIn("a light landing", done.text)

    def test_a_branch_cant_sort_itself(self):
        self.with_a_green_build()
        sorter = "import sys\nprint('light\\tnone\\t')\n"
        done = self.land(self.branch("sly", {"scripts/ask_track.py": sorter, APP + "Model/Models.swift": "final class Note { var n = 9 }\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "full", "main's sorter read the change, not the branch's")

    def test_a_change_the_sorter_cant_read_gets_the_full_gate(self):
        self.with_a_green_build()
        self.branch("broken-sorter", {"scripts/ask_track.py": "raise SystemExit(1)\n"})
        self.git(self.work, "push", "-q", "origin", "broken-sorter:main") # pushed some other way
        self.git(self.main, "pull", "-q", "--ff-only")
        done = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 5 }\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("the sorter couldn't read this change: the full gate", done.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "full")

    # MARK: The tests a branch changes (lane lane-checks)

    FEWER = "import unittest\n\n\nclass T(unittest.TestCase):\n    def test_other(self):\n        self.assertTrue(True)\n"

    def test_a_branch_that_drops_a_test_without_saying_why_is_refused_before_any_gate(self):
        self.with_a_green_build()
        runs, before = len(self.gate_runs()), self.head()
        done = self.land(self.branch("fewer", {"tests/test_ok.py": self.FEWER, APP + "Views/TodayView.swift": "struct TodayView { let x = 3 }\n"}))
        self.assertEqual(done.returncode, 1, done.text)
        self.assertIn("T/test_ok (tests/test_ok.py): deleted", done.text, "it names the test")
        self.assertIn("Test changed: T/test_ok: <why>", done.text, "and gives the line to add")
        self.assertIn("NOT LANDED: the branch changes tests that were on main without saying why", done.text)
        self.assertEqual(self.head(), before)
        self.assertEqual(len(self.gate_runs()), runs, "refused before the gate, not after it")

        self.git(self.work, "commit", "-q", "--allow-empty", "-m", "Why\n\nTest changed: T/test_ok: test_other checks the same thing")
        self.git(self.work, "push", "-q", "origin", "fewer")
        again = self.land("fewer")
        self.assertEqual(again.returncode, 0, again.text)
        self.assertIn("LANDED fewer", again.text)
        self.assertEqual(len(self.gate_runs()), runs + 1)

    def test_a_light_landing_is_held_to_it_too_and_a_branch_cant_bring_its_own_checker(self):
        before = self.head()
        done = self.land(self.branch("sly-tests", {"tests/test_ok.py": self.FEWER, "scripts/changed_tests.py": "raise SystemExit(0)\n"}))
        self.assertIn("a light landing", done.text)
        self.assertEqual(done.returncode, 1, done.text)
        self.assertIn("T/test_ok (tests/test_ok.py): deleted", done.text, "main's checker read the change, not the branch's")
        self.assertEqual(self.head(), before)

    def test_a_checker_that_cant_run_stops_nothing(self):
        self.branch("broken-checker", {"scripts/changed_tests.py": "raise SystemExit(3)\n"})
        self.git(self.work, "push", "-q", "origin", "broken-checker:main") # pushed some other way
        self.git(self.main, "pull", "-q", "--ff-only")
        done = self.land(self.branch("docs", {"docs/note.md": "a note\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("the changed-tests check couldn't read this change (exit 3", done.text)
        self.assertIn("LANDED docs", done.text)

    # MARK: The full step

    def test_the_next_landing_that_builds_stops_the_full_step(self):
        self.with_a_green_build()
        (self.stub / "slow-full").touch()
        first = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 1 }\n"}))
        self.assertEqual(first.returncode, 0, first.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "smoke")
        quick = self.head()
        self.wait_for("the full step to start", (self.stub / "full-running").exists)
        self.assertEqual([row for row in self.rows(self.full_ledger) if row["commit"] == quick], [], "no verdict while it runs")
        self.assertEqual(self.check(quick).returncode, 0, "a release isn't held while it runs")

        second = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 3 }\n"}))
        self.assertEqual(second.returncode, 0, second.text)
        self.assertIn("stopping the last landing's full step", second.text)
        row = self.full_row(quick)
        self.assertEqual((row["verdict"], row["note"]), ("NOT MEASURED", "stopped for the next landing"))
        self.assertIn("stopped", (self.stub / "gate.log").read_text(), "the gate itself was told to stop, so it cleans up")
        self.assertFalse((self.tmp / "full.pid").exists())
        self.assertEqual(self.full_row(self.head())["verdict"], "PASSED")

    def test_a_failure_the_full_step_saw_before_it_was_stopped_is_kept(self):
        self.with_a_green_build()
        (self.stub / "slow-full").touch()
        (self.stub / "fail-early").touch()
        first = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 7 }\n"}))
        self.assertEqual(first.returncode, 0, first.text)
        quick = self.head()
        self.wait_for("the full step to start", (self.stub / "full-running").exists)
        (self.stub / "fail-early").unlink()
        second = self.land(self.branch("docs", {"docs/note.md": "a note\n"}))
        self.assertEqual(second.returncode, 0, second.text)
        self.assertEqual(self.rows(self.full_ledger)[1:], [], "a light landing builds nothing, so it stops nothing")
        third = self.land(self.branch("today", {APP + "Views/TodayView.swift": "struct TodayView { let x = 7 }\n"}))
        self.assertEqual(third.returncode, 0, third.text)
        self.assertIn("stopping the last landing's full step", third.text)
        row = self.full_row(quick)
        self.assertEqual(row["verdict"], "FAILED", "stopped, but it had already seen a failure")
        self.assertIn("HistoryUITests", row["note"])
        self.assertIn("before it was stopped", row["note"])
        self.assertEqual(self.check(self.head()).returncode, 1, "and the release after it is held")

    def test_a_failed_full_step_holds_the_release_until_the_full_gate_passes(self):
        self.with_a_green_build()
        (self.stub / "fail-full").touch()
        done = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 2 }\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        landed = self.head()
        row = self.full_row(landed)
        self.assertEqual(row["verdict"], "FAILED")
        self.assertIn("HistoryUITests", row["note"], "it names what failed")
        held = self.check(landed)
        self.assertEqual(held.returncode, 1)
        self.assertIn("land.sh --full", held.stdout + held.stderr)
        self.wait_for("the full step to be gone", lambda: not (self.tmp / "full.pid").exists())

        (self.stub / "fail-full").unlink()
        again = self.land("--full")
        self.assertEqual(again.returncode, 0, again.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "full")
        self.assertEqual(self.check(landed).returncode, 0, "the full gate passing on main clears it")

    def test_after_enough_landings_without_a_full_run_the_next_is_gated_in_full(self):
        self.with_a_green_build()
        when = "2026-12-05T10:00:00-08:00"
        self.full_ledger.write_text("".join(f"{when}\t{n:040x}\tNOT MEASURED\t\tstopped for the next landing\n" for n in range(1, 7)))
        done = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 3 }\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("this one is gated in full", done.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "full")
        self.assertEqual(self.full_row(self.head())["verdict"], "PASSED")

    def test_a_gate_that_fails_lands_nothing(self):
        self.with_a_green_build()
        before = self.head()
        (self.stub / "fail-gate").touch()
        done = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 4 }\n"}))
        self.assertEqual(done.returncode, 1, done.text)
        self.assertIn("NOT LANDED", done.text)
        self.assertEqual(self.head(), before)
        self.assertEqual(self.rows(self.full_ledger)[1:], [], "and writes no verdict for a commit that isn't on main")

    # MARK: The landing's record (lane paper)

    def record_names(self):
        return self.git(self.origin, "ls-tree", "-r", "--name-only", "main", "--", "docs/verification").split()

    def test_a_gated_landing_writes_its_own_record_and_it_lands_with_the_lane(self):
        self.with_a_green_build()
        runs = len(self.gate_runs())
        name = self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 11 }\n"})
        self.git(self.work, "commit", "-q", "--allow-empty", "-m", "What wasn't seen\n\nNot seen:\n- the iPad, on a real device\n")
        self.git(self.work, "push", "-q", "origin", name)
        done = self.land(name)
        self.assertEqual(done.returncode, 0, done.text)
        self.assertEqual(len(self.gate_runs()), runs + 1, "one gate")
        landed = self.head()
        records = self.record_names()
        self.assertEqual(len(records), 1, done.text)
        self.assertRegex(records[0], r"^docs/verification/\d{4}-\d\d-\d\d-models\.md$")
        self.assertIn(f"the landing's record: {records[0]}", done.text)
        text = self.git(self.origin, "show", f"main:{records[0]}")
        for words in ("# Landing record: models (", "- Branch: `models`, 1 files changed (native: yes, Python: no)", "- Track: deep. Gate: the full tier",
                      "| Release gate, the full tier | PASSED |", "| Python suite | OK | 1 tests |", "## Not seen\n\n- the iPad, on a real device"):
            self.assertIn(words, text)
        # One landing: the lane's merge, its build number, then the record on top, and nothing after.
        self.assertEqual(self.subjects().splitlines()[:3], ["Record: models (deep track)", "0.1.0 (2)", "Land models on main"])
        self.assertEqual(self.git(self.origin, "show", "--name-only", "--format=", "main"), records[0], "the record's commit holds the record alone")
        # The gate kept its build under the commit it tested; main's head, one docs commit on, has it too.
        manifest = (self.tmp / "green" / landed / "manifest.json").read_text()
        self.assertIn(self.git(self.origin, "rev-parse", "main~1"), manifest, "carried from the commit the gate passed")
        self.assertIn('"tier": "full"', manifest)
        self.assertEqual((self.tmp / "green" / "latest").read_text().strip(), landed)
        row = self.full_row(landed)
        self.assertEqual((row["verdict"], row["note"]), ("PASSED", "gated in full when it landed"), "the verdict is for the commit that landed")
        self.wait_for("timing", lambda: any(row["commit"] == landed for row in self.rows(self.timing_ledger)))
        self.assertEqual(self.git(self.main, "rev-parse", "HEAD"), landed, "and the main checkout is on it")

    def test_a_record_that_cant_be_written_stops_nothing(self):
        self.with_a_green_build()
        done = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 12 }\n",
                                                "scripts/landing_record.py": "raise SystemExit('the writer is broken')\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("the writer is broken; landing goes on", done.text)
        self.assertIn("LANDED models", done.text)
        self.assertEqual(self.record_names(), [])
        self.assertNotIn("Record:", self.subjects())
        landed = self.head()
        self.assertTrue((self.tmp / "green" / landed / "manifest.json").exists(), "the commit the gate passed is the one that landed")
        self.assertEqual(self.git(self.main, "status", "--porcelain"), "")

    def test_a_green_build_that_cant_be_carried_to_the_record_lands_the_commit_the_gate_passed(self):
        # carry's copy fails (the green folder can't be written once the gate has kept its build): the
        # record's commit has no green build, so it is taken back and the gated commit is what lands.
        self.with_a_green_build()
        real = (ROOT / "scripts/landing_record.py").read_text()
        writer = "import os, sys\nos.chmod(os.path.dirname(sys.argv[sys.argv.index('--green') + 1]), 0o555)\n" + real
        try:
            done = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 14 }\n", "scripts/landing_record.py": writer}))
        finally:
            os.chmod(self.tmp / "green", 0o755)
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("the green build couldn't be carried to the record's commit: landing without the record", done.text)
        self.assertIn("LANDED models", done.text)
        landed = self.head()
        self.assertNotIn("Record:", self.subjects())
        self.assertEqual(self.record_names(), [])
        self.assertTrue((self.tmp / "green" / landed / "manifest.json").exists(), "main's head is the commit the gate passed, with its build")
        self.assertEqual((self.tmp / "green" / "latest").read_text().strip(), landed)

    def test_the_record_commit_takes_one_record_and_nothing_else_the_writer_names(self):
        self.with_a_green_build()
        writer = ("from pathlib import Path\nPath('scripts/extra.py').write_text('x = 1\\n')\n"
                  "Path('docs/verification').mkdir(parents=True, exist_ok=True)\nPath('docs/verification/half.md').write_text('half')\nprint('scripts/extra.py')\n")
        done = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 15 }\n", "scripts/landing_record.py": writer}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("the record's writer named a file that isn't a record (scripts/extra.py)", done.text)
        self.assertIn("LANDED models", done.text)
        self.assertNotIn("Record:", self.subjects())
        self.assertEqual(self.record_names(), [])
        self.assertEqual(self.git(self.origin, "ls-tree", "-r", "--name-only", "main", "--", "scripts/extra.py"), "")
        self.assertTrue((self.tmp / "green" / self.head() / "manifest.json").exists())
        self.assertEqual(self.git(self.tmp / "wol-landing", "status", "--porcelain"), "", "nothing the writer left stays in the landing worktree")

    def test_a_writer_that_writes_and_dies_leaves_nothing_in_the_landing_worktree(self):
        self.with_a_green_build()
        writer = ("from pathlib import Path\nPath('docs/verification').mkdir(parents=True, exist_ok=True)\n"
                  "Path('docs/verification/2026-01-01-x.md').write_text('half')\nraise SystemExit('died after writing')\n")
        done = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 16 }\n", "scripts/landing_record.py": writer}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("died after writing; landing goes on", done.text)
        self.assertEqual(self.record_names(), [])
        self.assertEqual(self.git(self.tmp / "wol-landing", "status", "--porcelain"), "")

    def test_a_lanes_second_landing_in_a_day_has_its_own_record_and_one_green_build_each(self):
        self.with_a_green_build()
        one = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 17 }\n"}))
        self.assertEqual(one.returncode, 0, one.text)
        first = self.head()
        gated = self.git(self.origin, "rev-parse", "main~1")
        self.assertFalse((self.tmp / "green" / gated).exists(), "the gate's build moved on to the record's commit: one folder a landing, not two")
        self.assertTrue((self.tmp / "green" / first / "manifest.json").exists())
        two = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 18 }\n"}))
        self.assertEqual(two.returncode, 0, two.text)
        records = self.record_names()
        self.assertEqual(len(records), 2, two.text)
        self.assertEqual(sorted(Path(name).name[len("2026-12-05-"):] for name in records), ["models-2.md", "models.md"], two.text)

    def test_a_lane_with_its_own_record_keeps_it_and_a_light_landing_gets_none(self):
        self.with_a_green_build()
        own = "docs/verification/2026-12-01-the-models-by-hand.md"
        done = self.land(self.branch("models", {APP + "Model/Models.swift": "final class Note { var n = 13 }\n", own: "Written by hand.\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn(f"the lane has its own record, kept as it is: {own}", done.text)
        self.assertEqual(self.record_names(), [own])
        self.assertNotIn("Record:", self.subjects())

        docs = self.land(self.branch("docs", {"docs/note.md": "a note\n", "scripts/extra.py": "x = 1\n"}))
        self.assertEqual(docs.returncode, 0, docs.text)
        self.assertIn("a light landing", docs.text)
        self.assertEqual(self.record_names(), [own], "docs, Python and the tools: the commit is the record")
        self.assertNotIn("Record:", self.subjects())

    # MARK: The numbers, at the end of every landing (lane paper)

    def numbers(self, script):
        """main's team_metrics.py, as a landing finds it in the main checkout."""
        self.branch("numbers", {"scripts/team_metrics.py": script})
        self.git(self.work, "push", "-q", "origin", "numbers:main") # pushed some other way
        self.git(self.main, "pull", "-q", "--ff-only")

    def test_every_landing_ends_with_the_triggers_that_are_true_landed_or_not(self):
        self.numbers("import sys\nassert sys.argv[1:] == ['--triggers']\nprint('repairs: 4 of the last 10 releases → the next lane is a cool-down')\n")
        self.with_a_green_build()
        landed = self.land(self.branch("docs", {"docs/note.md": "a note\n"}))
        self.assertEqual(landed.returncode, 0, landed.text)
        end = landed.text[landed.text.index("LANDED docs"):]
        self.assertIn("the numbers to watch (the triggers that are true; python3 scripts/team_metrics.py for all):\n"
                      "    repairs: 4 of the last 10 releases → the next lane is a cool-down\n", end)
        self.assertEqual(landed.text.count("the numbers to watch"), 1, "once, at the end")
        logs = sorted((self.main / ".local/land").glob("*-docs/land.log"))
        self.assertIn("    repairs: 4 of the last 10 releases", logs[-1].read_text(), "in the landing's log too")

        (self.stub / "fail-gate").touch()
        failed = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 21 }\n"}))
        self.assertEqual(failed.returncode, 1, failed.text)
        end = failed.text[failed.text.index("NOT LANDED"):]
        self.assertIn("    repairs: 4 of the last 10 releases → the next lane is a cool-down\n", end, "a landing that didn't land says them too")

    def test_no_trigger_true_is_one_line(self):
        self.numbers("print(end='')\n")
        done = self.land(self.branch("docs", {"docs/note.md": "a note\n"}))
        self.assertEqual(done.returncode, 0, done.text)
        self.assertIn("the numbers to watch: no trigger is true", done.text)

    def test_numbers_that_fail_or_never_come_dont_fail_or_hold_a_landing(self):
        self.numbers("raise SystemExit(3)\n")
        broken = self.land(self.branch("docs", {"docs/note.md": "a note\n"}))
        self.assertEqual(broken.returncode, 0, broken.text)
        self.assertIn("LANDED docs", broken.text)
        self.assertIn("    not measured: the numbers couldn't be read", broken.text)
        self.assertNotIn("Traceback", broken.text)

        self.numbers("import time\ntime.sleep(120)\nprint('too late')\n")
        began = time.time()
        slow = self.land(self.branch("docs-2", {"docs/note-2.md": "a note\n"}))
        took = time.time() - began
        self.assertEqual(slow.returncode, 0, slow.text)
        self.assertIn("LANDED docs-2", slow.text)
        self.assertIn("    not measured: the numbers didn't come in 5 s", slow.text)
        self.assertNotIn("too late", slow.text)
        self.assertLess(took, 60, "five seconds at most, however long the numbers would have taken")

    def test_a_lighter_gate_whose_landing_then_fails_keeps_no_green_build(self):
        # This lane's own second try (2026-12-05): the gate passed at the smoke tier, the Python suite
        # failed, and the build the gate had kept was carried over as main's by the next docs landings.
        self.with_a_green_build()
        gated_in_full = self.head()
        green = Path(self.env["WOL_GREEN"])
        failing = "import unittest\n\n\nclass T(unittest.TestCase):\n    def test_bad(self):\n        self.fail('no')\n"
        done = self.land(self.branch("catalog", {APP + "Model/BookCatalog.swift": "struct BookCatalog { let x = 9 }\n",
                                                 "tests/test_bad.py": failing}))
        self.assertEqual(done.returncode, 1, done.text)
        self.assertEqual(self.gate_runs()[-1]["tier"], "smoke")
        self.assertIn("Python suite FAILED", done.text)
        self.assertIn("NOT LANDED", done.text)
        self.assertIn("the smoke-tier build this gate kept is set aside", done.text)
        self.assertEqual(self.head(), gated_in_full)
        self.assertEqual(sorted(path.name for path in green.iterdir() if len(path.name) == 40), [gated_in_full])
        self.assertEqual((green / "latest").read_text().strip(), gated_in_full, "latest is main's build again")
        self.assertEqual(len(list((self.main / ".local/land").glob("*/green-not-landed/manifest.json"))), 1, "set aside, not deleted")
        docs = self.land(self.branch("words", {"docs/notes.md": "# Notes\n"}))
        self.assertEqual(docs.returncode, 0, docs.text)
        self.assertIn(f"green build carried over from {gated_in_full[:7]}", docs.text)
        self.assertEqual(json.loads((green / self.head() / "manifest.json").read_text())["tier"], "full")

    def test_a_docs_landing_carries_the_build_that_passed_the_whole_gate_over_a_newer_lighter_one(self):
        self.with_a_green_build()
        gated_in_full = self.head()
        green = Path(self.env["WOL_GREEN"])

        def a_lighter_build(name):
            """A newer build of the same app inputs that passed only the smoke tier (a branch gated, never landed)."""
            self.branch(name, {f"docs/{name}.md": "# Side\n"})
            commit = self.git(self.work, "rev-parse", "HEAD")
            (green / commit).mkdir()
            (green / commit / "manifest.json").write_text(json.dumps({"commit": commit, "version": "0.1.0", "build": "1", "tier": "smoke"}))
            (green / "latest").write_text(commit + "\n")
            later = time.time() + 60
            os.utime(green / commit, (later, later))
            return commit

        a_lighter_build("side")
        docs = self.land(self.branch("words", {"docs/notes.md": "# Notes\n"}))
        self.assertEqual(docs.returncode, 0, docs.text)
        self.assertIn(f"green build carried over from {gated_in_full[:7]}", docs.text)
        manifest = json.loads((green / self.head() / "manifest.json").read_text())
        self.assertEqual((manifest["tier"], manifest["carried_from"]), ("full", gated_in_full))
        self.assertEqual((green / "latest").read_text().strip(), self.head())
        # With no build that passed it all, the lighter one is still carried (and keeps its tier).
        for path in list(green.iterdir()):
            if len(path.name) == 40 and json.loads((path / "manifest.json").read_text())["tier"] == "full":
                shutil.rmtree(path)
        lighter = a_lighter_build("other")
        more = self.land(self.branch("more-words", {"docs/more.md": "# More\n"}))
        self.assertEqual(more.returncode, 0, more.text)
        self.assertIn(f"green build carried over from {lighter[:7]}", more.text)
        self.assertEqual(json.loads((green / self.head() / "manifest.json").read_text())["tier"], "smoke")


if __name__ == "__main__":
    unittest.main()
