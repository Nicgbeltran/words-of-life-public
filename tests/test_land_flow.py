"""land.sh from start to finish, in a throwaway repository with a stand-in gate (lane fast-lane).

What it holds: a landing's size decides its gate (scripts/ask_track.py), a landing that changes
nothing the apps are built from doesn't wait behind one that is gating, and the part of the gate a
lighter tier leaves out runs after the push, is stopped by the next landing that builds, and holds
the next release only when it ran and failed.

The real land.sh, timing-verdict.py and ask_track.py are copied in; release-gate.sh is a stand-in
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
        for path in ("native/tools/land.sh", "native/tools/timing-verdict.py", "scripts/ask_track.py"):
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
