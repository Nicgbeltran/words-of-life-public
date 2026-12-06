import importlib.util
import json
import os
import plistlib
import sqlite3
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
TOUR = ROOT / "native/tools/speed-tour-mac.sh"

spec = importlib.util.spec_from_file_location("speed_nightly", ROOT / "native/tools/speed-nightly.py")
nightly = importlib.util.module_from_spec(spec)
spec.loader.exec_module(nightly)


def script(path, body):
    path.write_text("#!/bin/bash\n" + body + "\n")
    path.chmod(path.stat().st_mode | stat.S_IEXEC)


class SettledTourTests(unittest.TestCase):
    """speed-tour-mac.sh never measures on a Mac that isn't settled (false comparisons after a gate)."""

    def run_tour(self, load, xcodebuild_running):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            bin_dir = tmp / "bin"
            bin_dir.mkdir()
            script(bin_dir / "sysctl", f'echo "{{ 1.00 1.00 {load} }}"')
            script(bin_dir / "pgrep", "exit 0" if xcodebuild_running else "exit 1")
            app = tmp / "Fake.app/Contents/MacOS"
            app.mkdir(parents=True)
            launched = tmp / "launched"
            script(app / "Words of Life", f'touch "{launched}"; echo "mark end 1.0" >> "$WOL_SPEED_DUMP"')
            store = tmp / "copy"
            store.mkdir()
            (store / "Study.store").write_text("x")
            done = subprocess.run(["bash", str(TOUR), str(tmp / "Fake.app"), str(store), "4", "mark=end"],
                                  capture_output=True, text=True, timeout=60,
                                  env={**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}", "WOL_TOUR_SETTLE_MINUTES": "0"})
            return done, launched.exists()

    def test_a_loaded_mac_stops_the_tour_before_the_app_runs(self):
        done, launched = self.run_tour("15.00", False)
        self.assertEqual(done.returncode, 3, done.stderr)
        self.assertFalse(launched)
        self.assertIn("nothing measured", done.stderr)

    def test_a_running_build_stops_the_tour_before_the_app_runs(self):
        done, launched = self.run_tour("2.00", True)
        self.assertEqual(done.returncode, 3, done.stderr)
        self.assertFalse(launched)

    def test_a_settled_mac_runs_the_tour(self):
        done, launched = self.run_tour("14.99", False)
        self.assertTrue(launched, done.stderr)
        self.assertNotEqual(done.returncode, 3)


def runs(step, values):
    return [{nightly.LAUNCH: 1.6, step: v} for v in values]


class ComparisonTests(unittest.TestCase):
    def test_a_bimodal_step_is_not_a_slowdown_when_its_median_jumps(self):
        # Today's freeze: both builds land on either side; main's median happens to fall high tonight.
        base = runs("today", [0.3, 0.3, 0.3, 0.3, 1.2, 1.2, 1.2])
        main = runs("today", [0.3, 0.3, 0.3, 1.2, 1.2, 1.2, 1.2])
        row = next(r for r in nightly.compare(base, main) if r["step"] == "today")
        self.assertGreater(row["main"], row["base"] * 2)
        self.assertFalse(row["slower"])

    def test_a_real_shift_is_a_slowdown(self):
        base = runs("library", [0.30, 0.31, 0.32, 0.30, 0.33, 0.29, 0.31])
        main = runs("library", [0.60, 0.62, 0.58, 0.61, 0.65, 0.59, 0.60])
        row = next(r for r in nightly.compare(base, main) if r["step"] == "library")
        self.assertTrue(row["slower"])

    def test_a_change_nobody_feels_is_not_a_slowdown(self):
        base = runs("search", [0.05] * 7)
        main = runs("search", [0.15] * 7)  # three times longer, still under the floor
        row = next(r for r in nightly.compare(base, main) if r["step"] == "search")
        self.assertFalse(row["slower"])

    def test_launch_has_a_tighter_bar_than_a_freeze(self):
        base = [{nightly.LAUNCH: v, "x": 0.1} for v in [1.59, 1.60, 1.60, 1.61]]
        main = [{nightly.LAUNCH: v, "x": 0.1} for v in [1.80, 1.82, 1.79, 1.81]]
        row = next(r for r in nightly.compare(base, main) if r["step"] == nightly.LAUNCH)
        self.assertTrue(row["slower"])  # +13%, under the 25% a freeze needs

    def test_too_few_finished_runs_is_no_comparison(self):
        self.assertIsNone(nightly.compare(runs("x", [0.1, 0.2, 0.3]), runs("x", [0.1] * 7)))

    def test_a_tour_that_stopped_early_is_not_a_run(self):
        self.assertIsNone(nightly.parse_run("SPEED-MAC first content 1.6 s\nSPEED-MAC x   freeze 0.1 s\nSPEED-MAC the tour stopped at x\n"))

    def test_the_tours_lines_are_read(self):
        text = ("SPEED-MAC first frame 2.2 s\nSPEED-MAC first content 1.598 s\n"
                "SPEED-MAC launch and settle freeze  0.100 s  stalls over 0.1 s: 1 (0.100 s)\n"
                "SPEED-MAC today              freeze  1.250 s  stalls over 0.1 s: 2 (1.900 s)\n"
                "SPEED-MAC end                freeze  0.000 s  stalls over 0.1 s: 0 (0.000 s)\n")
        self.assertEqual(nightly.parse_run(text), {nightly.LAUNCH: 1.598, "launch and settle": 0.1, "today": 1.25})


class BaselineTests(unittest.TestCase):
    """Main against the release that was newest at the last finished tour, never against itself."""

    PATHS = ["native/", ":(exclude)native/tools/", ":(exclude)*.md"]

    def repo(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        repo = Path(tmp.name)
        def git(*args):
            return subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, check=True).stdout.strip()
        git("init", "-q")
        git("config", "user.email", "t@example.com")
        git("config", "user.name", "t")
        (repo / "native").mkdir()
        return repo, git

    def land(self, repo, git, version):
        (repo / "native/app.swift").write_text(version)
        git("add", "-A")
        git("commit", "-q", "-m", version)
        git("tag", "-a", f"v{version}", "-m", version)
        return git("rev-parse", "HEAD")

    def test_four_releases_since_the_last_tour_are_all_checked(self):
        repo, git = self.repo()
        first = self.land(repo, git, "1")
        toured = self.land(repo, git, "2")
        for v in ("3", "4", "5"):
            head = self.land(repo, git, v)
        self.assertEqual(nightly.baseline(repo, head, toured, self.PATHS), toured)
        self.assertNotEqual(toured, first)

    def test_with_no_finished_tour_the_newest_release_that_differs(self):
        repo, git = self.repo()
        older = self.land(repo, git, "1")
        self.land(repo, git, "2")
        (repo / "notes.md").write_text("docs")
        git("add", "-A")
        git("commit", "-q", "-m", "docs only")
        head = git("rev-parse", "HEAD")
        self.assertEqual(nightly.baseline(repo, head, "", self.PATHS), older)

    def test_a_tag_on_the_last_toured_commit_is_the_baseline(self):
        repo, git = self.repo()
        self.land(repo, git, "1")
        toured = self.land(repo, git, "2")
        head = self.land(repo, git, "3")
        self.assertEqual(nightly.baseline(repo, head, toured, self.PATHS), toured)

    def test_no_release_means_no_baseline(self):
        repo, git = self.repo()
        head = self.land(repo, git, "1")
        self.assertIsNone(nightly.baseline(repo, head, "", self.PATHS))


class StudyCopyTests(unittest.TestCase):
    """Each database decides for itself how it's opened (the app open or quit), as the gate's does."""

    def test_one_database_with_a_wal_and_one_without(self):
        text = (ROOT / "native/tools/speed-nightly.sh").read_text()
        body = text[text.index("copy_study() {"):text.index('copy_study "$STUDY/seed"')]
        with tempfile.TemporaryDirectory() as tmp:
            real = Path(tmp) / "real"
            real.mkdir()
            with sqlite3.connect(real / "Library.sqlite") as db:
                db.execute("pragma journal_mode=wal")
                db.execute("create table t(x)")
                db.execute("insert into t values (2)")
            db.close()
            live = sqlite3.connect(real / "Study.store")
            live.execute("pragma journal_mode=wal")
            live.execute("create table t(x)")
            live.execute("insert into t values (1)")
            live.commit()
            self.assertTrue((real / "Study.store-wal").exists())
            self.assertFalse((real / "Library.sqlite-wal").exists())
            helper = Path(tmp) / "copy.sh"
            helper.write_text(f'REAL="{real}"\n{body}\ncopy_study "{tmp}/copy"\n')
            done = subprocess.run(["bash", str(helper)], capture_output=True, text=True)
            live.close()
            self.assertEqual(done.returncode, 0, done.stderr)
            for name, value in (("Study.store", 1), ("Library.sqlite", 2)):
                copied = sqlite3.connect(Path(tmp) / "copy" / name)
                self.assertEqual(copied.execute("select x from t").fetchall(), [(value,)])
                copied.close()


def function(name):
    """One of speed-nightly.sh's functions, as text to run alone."""
    lines = (ROOT / "native/tools/speed-nightly.sh").read_text().splitlines()
    start = next(i for i, l in enumerate(lines) if l.startswith(name + "() {"))
    end = next(i for i, l in enumerate(lines) if i > start and l == "}")
    return "\n".join(lines[start:end + 1])


class StudyOpenedTests(unittest.TestCase):
    """A build that couldn't open the study tours a blank one: it mustn't count as a comparison."""

    def check(self, notes, unopened=False):
        with tempfile.TemporaryDirectory() as tmp:
            db = sqlite3.connect(Path(tmp) / "Study.store")
            db.execute("create table ZNOTE(x)")
            db.executemany("insert into ZNOTE values (?)", [(i,) for i in range(notes)])
            db.commit()
            db.close()
            if unopened:
                (Path(tmp) / "Study-unopened-x.store").write_text("")
            return subprocess.run(["bash", "-c", function("study_opened") + f'\nstudy_opened "{tmp}"'], capture_output=True).returncode

    def test_a_study_with_notes_opened(self):
        self.assertEqual(self.check(3), 0)

    def test_a_blank_study_did_not(self):
        self.assertNotEqual(self.check(0), 0)

    def test_a_study_set_aside_did_not(self):
        self.assertNotEqual(self.check(3, unopened=True), 0)

    def cant_open(self, role, notes):
        with tempfile.TemporaryDirectory() as tmp:
            db = sqlite3.connect(Path(tmp) / "Study.store")
            db.execute("create table ZNOTE(x)")
            db.executemany("insert into ZNOTE values (?)", [(i,) for i in range(notes)])
            db.commit()
            db.close()
            body = function("study_opened") + "\n" + function("release_cant_open") + f'\nrelease_cant_open {role} "{tmp}"'
            return subprocess.run(["bash", "-c", body], capture_output=True).returncode == 0

    def test_only_a_release_that_couldnt_open_the_study_moves_the_baseline(self):
        self.assertTrue(self.cant_open("BASE", 0))
        self.assertFalse(self.cant_open("BASE", 3))  # a crash or a slow launch on an opened study is a broken night
        self.assertFalse(self.cant_open("MAIN", 0))


class PreferencesTests(unittest.TestCase):
    """The tour's app shares the installed app's preferences."""

    def run_restore(self, before, after, now="0", export_fails=False):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            calls = tmp / "calls"
            bin_dir = tmp / "bin"
            bin_dir.mkdir()
            current = tmp / "current.plist"
            current.write_bytes(plistlib.dumps(after))
            script(bin_dir / "defaults", f'''echo "$@" >> "{calls}"
if [ "$1" = export ]; then {"exit 1" if export_fails else ":"}; cp "{current}" "$3"; fi''')
            saved = tmp / "before.plist"
            saved.write_bytes(plistlib.dumps(before))
            helper = tmp / "run.sh"
            helper.write_text(f'''log() {{ :; }}
W="{tmp}"; PREFS="{saved}"; NOW={now}; BUNDLE=b; STAMP=s
{function("restore_prefs")}
restore_prefs''')
            done = subprocess.run(["bash", str(helper)], capture_output=True, text=True, env={**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"})
            self.kept = (tmp / "prefs-before-s.plist").exists()
            return done.returncode, calls.read_text().splitlines() if calls.exists() else []

    def test_unchanged_preferences_are_left_alone(self):
        status, calls = self.run_restore({"a": 1}, {"a": 1})
        self.assertEqual(status, 0)
        self.assertFalse([c for c in calls if c.startswith(("import", "delete"))])

    def test_changed_and_added_keys_go_back(self):
        status, calls = self.run_restore({"a": 1}, {"a": 2, "new": 3})
        self.assertEqual(status, 0)
        self.assertTrue(any(c.startswith("import b") for c in calls))
        self.assertIn("delete b new", calls)

    def test_a_run_by_hand_leaves_them_as_they_are(self):
        status, calls = self.run_restore({"a": 1}, {"a": 2}, now="1")
        self.assertEqual(status, 0)
        self.assertFalse([c for c in calls if c.startswith(("import", "delete"))])
        self.assertTrue(self.kept)  # his values before the run, the only copy of them

    def test_a_failed_read_is_a_failure_so_the_saved_copy_stays(self):
        status, _ = self.run_restore({"a": 1}, {"a": 2}, export_fails=True)
        self.assertNotEqual(status, 0)


class NightTests(unittest.TestCase):
    def test_only_a_real_verdict_finishes_a_night(self):
        text = (ROOT / "native/tools/speed-nightly.sh").read_text()
        end = text[text.index('python3 "$PY" compare "$NIGHT" --final'):]
        self.assertIn("0|10) ;;", end)
        self.assertIn('*) broken "the comparison failed', end)
        self.assertLess(end.index("esac"), end.index('> "$W/last-toured"'))

    def test_the_mac_is_checked_for_him_again_once_it_settles(self):
        text = (ROOT / "native/tools/speed-nightly.sh").read_text()
        settled = text.index('bash "$TOUR" --settled || skip')
        self.assertIn('[ "$(idle_seconds)" -ge 900 ] || skip', text[settled:text.index("# MARK: What's compared")])
        after_builds = text.index('bash "$TOUR" --settled || skip "the Mac didn\'t settle after the builds"')
        self.assertIn('[ "$(idle_seconds)" -ge 900 ] || skip', text[after_builds:text.index("# MARK: The tours")])

    def test_a_finished_night_starts_the_skips_again(self):
        text = (ROOT / "native/tools/speed-nightly.sh").read_text()
        end = text[text.index('python3 "$PY" compare "$NIGHT" --final'):]
        self.assertIn('echo 0 > "$W/skipped"', end)


class SkippedNightsTests(unittest.TestCase):
    """A job that never gets to tour (a Mac that never settles, or asleep at 01:30) mustn't go quiet for good."""

    def nights(self, *kinds, now="0"):
        """Runs skip or nothing_new once per kind, each in its own shell as the script does; returns the tasks filed."""
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            calls = tmp / "calls"
            fake = tmp / "fake.py"
            fake.write_text(f"import sys\nopen({str(calls)!r}, 'a').write(' '.join(sys.argv[1:2]) + '\\n')\n")
            helper = tmp / "run.sh"
            helper.write_text(f'''log() {{ :; }}; write_report() {{ :; }}
W="{tmp}"; NOW={now}; STAMP=s; PY="{fake}"
{function("skip")}
{function("nothing_new")}
"$1" "why"''')
            for kind in kinds:
                subprocess.run(["bash", str(helper), kind], capture_output=True, check=True)
            return calls.read_text().split() if calls.exists() else []

    def test_a_week_of_skipped_nights_files_one_task(self):
        self.assertEqual(self.nights(*["skip"] * 6), [])
        self.assertEqual(self.nights(*["skip"] * 7), ["skipped"])
        self.assertEqual(self.nights(*["skip"] * 10), ["skipped"])

    def test_nothing_new_on_main_isnt_a_missed_night(self):
        self.assertEqual(self.nights(*["skip"] * 4, "nothing_new", *["skip"] * 6), [])

    def test_runs_by_hand_dont_count(self):
        self.assertEqual(self.nights(*["skip"] * 8, now="1"), [])


class MacStateTests(unittest.TestCase):
    def test_the_lock_screen_is_read(self):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = Path(tmp)
            plist = bin_dir / "root.plist"
            plist.write_bytes(plistlib.dumps({"IOConsoleLocked": True, "IOConsoleUsers": [{}]}))
            script(bin_dir / "ioreg", f'cat "{plist}"')
            done = subprocess.run(["bash", "-c", function("mac_state") + "\nmac_state"], capture_output=True, text=True,
                                  env={**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"})
        self.assertIn("screen locked", done.stdout)


class TaskTests(unittest.TestCase):
    def test_an_open_task_of_that_title_adds_nothing(self):
        calls = []

        def fake(*args):
            calls.append(args)
            if args[1] == "find":
                return {"results": {"items": [{"title": "Speed: today got slower on main (nightly tour)", "status": "to do", "uid": "x"}]}}
            return {"state": "saved"}

        with mock.patch.object(nightly, "cli", fake):
            nightly.add_task("Speed: today got slower on main (nightly tour)", "n", "u")
        self.assertFalse(any(a[0] == "ops" for a in calls))

    def test_a_closed_task_of_that_title_doesnt_stop_a_new_one(self):
        sent = []

        def fake(*args):
            if args[1] == "find":
                return {"results": {"items": [{"title": "Speed: today got slower on main (nightly tour)", "status": "done", "uid": "x"}]}}
            sent.append(json.loads(Path(args[1]).read_text()))
            return {"state": "saved"}

        with mock.patch.object(nightly, "cli", fake):
            self.assertEqual(nightly.add_task("Speed: today got slower on main (nightly tour)", "n", "u"), "saved")
        self.assertEqual(sent[0]["ops"][0]["to"], "words-of-life")

    def test_quiet_rows_add_no_task(self):
        with mock.patch.object(nightly, "add_task") as add:
            nightly.file_slowdowns([{"step": "x", "base": 0.1, "main": 0.1, "share": 0.5, "slower": False}], Path("/tmp"))
        add.assert_not_called()

    def test_a_week_of_skips_has_its_own_title(self):
        with mock.patch.object(nightly, "add_task", return_value="saved") as add:
            nightly.main(["skipped", "why"])
        self.assertEqual(add.call_args.args[0], "Speed: the nightly tour hasn't run for a week")

    def test_a_slowdown_not_filed_is_said_so(self):
        rows = [{"step": "x", "base": 0.3, "main": 0.9, "share": 1.0, "slower": True}]
        with mock.patch.object(nightly, "add_task", return_value="not added (the task tracker didn't answer)"):
            self.assertFalse(nightly.file_slowdowns(rows, Path("/tmp")))
        with mock.patch.object(nightly, "add_task", return_value="already open"):
            self.assertTrue(nightly.file_slowdowns(rows, Path("/tmp")))


if __name__ == "__main__":
    unittest.main()
