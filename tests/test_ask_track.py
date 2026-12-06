"""The sorter: how big a change is, read from its files (scripts/ask_track.py, lane fast-lane).

Until 2026-12-05 every change to the apps ran the whole gate (about 100 minutes on the busy Mac)
and every landing, a docs line included, waited behind it in one queue. The sorter gives a change
its track, and the gate takes the tier that track names. These tests hold the rules, and hold the
gate's tiers to them: the smoke set names real tests, and a tier runs what it says.
"""

import importlib.util
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GATE = ROOT / "native/tools/release-gate.sh"

spec = importlib.util.spec_from_file_location("ask_track", ROOT / "scripts/ask_track.py")
ask_track = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ask_track)

PROJECT = "sources:\n  - path: ../server/prayer_import.py\n  - path: ../tests/fixtures/native-export.json\n"
CODE_MAP = """| Feature | Files | Tests | Decision |
|---|---|---|---|
| Today | `V/TodayView.swift`, `M/TodayPlan.swift` | `TodayPlanTests`, TodayNavigationUITests, FirstUseUITests | 12 |
| History | `V/HistoryView.swift` `iOS/HistoryBar.swift` | HistoryUITests | 40 |
"""
APP = "native/WordsOfLife/"


def sort(*changed, deleted=(), code_map=CODE_MAP, gate=""):
    return ask_track.sort_change(list(changed), list(deleted), project_yml=PROJECT, code_map=code_map, gate_script=gate)


class TrackTests(unittest.TestCase):
    def test_nothing_the_apps_are_built_from_is_light(self):
        result = sort("docs/team.md", "server/books.py", "scripts/add_book.py", "tests/test_books.py",
                      "native/tools/land.sh", "native/AGENTS.md", ".claude/skills/wol-lane/SKILL.md")
        self.assertEqual((result["track"], result["tier"]), ("light", "none"))
        self.assertTrue(result["python"], "the Python suite still runs for Python and the tools")
        self.assertEqual(result["lines"], ["no app build: the repository, the data and Claude's tools",
                                           "open source, with the next copy pushed"])

    def test_the_gates_own_script_is_gated_once_before_main_has_it(self):
        """A gate broken on main stops every landing after it, and no green build is rebuilt for a tools change."""
        result = sort("native/tools/release-gate.sh", "docs/verification.md")
        self.assertEqual((result["track"], result["tier"], result["app_files"]), ("quick", "smoke", 0))
        self.assertEqual(sort("native/tools/land.sh")["track"], "light", "land.sh is run whole by tests/test_land_flow.py")

    def test_a_file_outside_native_that_the_project_names_is_built_into_the_apps(self):
        self.assertEqual(sort("tests/fixtures/native-export.json")["track"], "quick")
        self.assertEqual(sort("shared/subjects.json")["track"], "quick")
        self.assertEqual(sort("server/prayer_import.py")["track"], "deep", "it reads his prayer requests in")

    def test_the_gates_script_changed_beside_app_code_gets_every_item(self):
        """The gate that would check the code is the one being changed (it runs from the merged tree)."""
        result = sort("native/tools/release-gate.sh", APP + "Model/BookCatalog.swift")
        self.assertEqual((result["track"], result["tier"]), ("deep", "full"))
        self.assertEqual(sort("native/tools/release-gate.sh", "native/UITests/HistoryUITests.swift")["track"], "quick",
                         "a test beside it isn't app code")

    def test_quick_code_takes_the_classes_the_code_map_lists_for_it(self):
        result = sort(APP + "Model/TodayPlan.swift")
        self.assertEqual((result["track"], result["tier"]), ("quick", "area"))
        self.assertEqual(result["area"], ["FirstUseUITests", "TodayNavigationUITests"])

    def test_a_class_the_gate_never_queues_is_said_not_counted(self):
        gate = "add hooks empty TodayNavigationUITests\nadd hooks empty HistoryUITests\n"
        result = sort(APP + "Views/TodayView.swift", gate=gate)
        self.assertEqual((result["tier"], result["area"]), ("area", ["TodayNavigationUITests"]))
        self.assertEqual(result["not_queued"], ["FirstUseUITests"])
        self.assertIn("in no tier of the gate (not run): FirstUseUITests", ask_track.explain(result))

    def test_a_screen_whose_row_has_no_test_the_gate_runs_gets_the_full_gate(self):
        """A row with no tests would turn an unmapped screen from the full gate into the smoke tier."""
        code_map = CODE_MAP + "| Panel | `V/BrandNewPanel.swift` | | 99 |\n"
        result = sort(APP + "Views/BrandNewPanel.swift", code_map=code_map)
        self.assertEqual((result["track"], result["tier"]), ("standard", "full"))
        gate = "add hooks empty HistoryUITests\n"
        unrun = sort(APP + "Views/TodayView.swift", gate=gate)
        self.assertEqual(unrun["tier"], "full", "its row names tests, but none the gate queues")

    def test_app_code_that_is_neither_a_screen_nor_his_data_is_quick(self):
        result = sort(APP + "Model/BookCatalog.swift", "docs/code-map.md")
        self.assertEqual((result["track"], result["tier"], result["area"]), ("quick", "smoke", []))
        self.assertIn("TestFlight, with the next build sent", result["lines"])

    def test_something_he_sees_is_standard_and_takes_the_classes_the_code_map_lists(self):
        result = sort(APP + "Views/TodayView.swift")
        self.assertEqual((result["track"], result["tier"]), ("standard", "area"))
        self.assertEqual(result["area"], ["FirstUseUITests", "TodayNavigationUITests"], "UI classes only: the Mac suite runs every unit test")
        both = sort(APP + "Views/TodayView.swift", APP + "iOS/HistoryBar.swift")
        self.assertEqual(both["area"], ["FirstUseUITests", "HistoryUITests", "TodayNavigationUITests"])

    def test_a_screen_the_code_map_names_nowhere_gets_the_full_gate(self):
        result = sort(APP + "Views/TodayView.swift", APP + "Views/BrandNewPanel.swift")
        self.assertEqual((result["track"], result["tier"], result["area"]), ("standard", "full", []))
        self.assertTrue(any("docs/code-map.md" in why for why in result["reasons"]), "and says how to get the area tier")

    def test_a_changed_ui_test_is_run(self):
        alone = sort("native/UITests/HistoryUITests.swift")
        self.assertEqual((alone["track"], alone["tier"], alone["area"]), ("quick", "area", ["HistoryUITests"]))
        self.assertNotIn("TestFlight, with the next build sent", alone["lines"], "a test isn't in the app")
        beside = sort(APP + "Views/TodayView.swift", "native/UITests/PlanReadingDaysUITests.swift")
        self.assertIn("PlanReadingDaysUITests", beside["area"])

    def test_what_he_wrote_or_drew_or_how_it_is_kept_is_deep(self):
        for path in ("Model/StudyActions.swift", "Model/StudyActions+Notes.swift", "Model/Models.swift",
                     "Model/ClaudeOps.swift", "Model/ReferenceSync.swift", "Views/PageWritingLayer.swift",
                     "iOS/DrawingBoxView.swift", "Views/ScriptureInkView.swift", "WordsOfLifeApp.swift",
                     "Model/StudyExport.swift", "Model/PublicEdition.swift", "iOS/PencilCanvas.swift", "Mac/StrokeTools.swift",
                     "Model/SyncLedger.swift", "Model/PrayerRestoreValidation.swift", "Views/LeafViews.swift",
                     "Model/WritingMigration.swift", "Model/HistoryStore.swift", "Views/HandwritingReader.swift",
                     # The data-safety review's list (2026-12-05): what sorted quick or standard and writes the study.
                     "App/AppModel.swift", "Model/SermonScrollPieces.swift", "Model/SermonBox.swift", "App/SermonModel.swift",
                     "Model/Highlights.swift", "Model/NoteLayer.swift", "Model/UnanchoredMarks.swift", "Model/PenGestures.swift",
                     "App/BookPen.swift", "Mac/MousePenGestures.swift", "Model/Prayers.swift", "Model/PrayerDraftAutosave.swift",
                     "Model/StudyBoardZones.swift", "Model/ElementValues.swift", "Model/TextBoxes.swift", "Model/PagePassage.swift",
                     "Model/PhotoCrop.swift", "Model/Drafts.swift", "Model/TopicStudies.swift", "Model/SermonNotes.swift",
                     "Model/Readiness.swift", "Model/LaunchHold.swift", "Model/Clippings.swift",
                     # The second round's three: they decide which strokes go.
                     "Views/SermonScrollBoard.swift", "Model/SelectionTools.swift", "Model/SermonAudioReplay.swift"):
            with self.subTest(path=path):
                result = sort(APP + path)
                self.assertEqual((result["track"], result["tier"]), ("deep", "full"))
        for path in ("native/project.yml", "native/WordsOfLife/iOS/WordsOfLife.entitlements",
                     "native/SystemExtensions/PrayerWidgets.entitlements", "native/SystemExtensions/SharedPrayerIntake.swift",
                     "native/SystemExtensions/TodayWidget.swift",
                     "shared/public-cloudkit-models.txt", "shared/public-bible-manifest.txt"):
            with self.subTest(path=path):
                self.assertEqual(sort(path)["track"], "deep")

    def test_a_deleted_screen_is_deep(self):
        self.assertEqual(sort(deleted=[APP + "Views/HistoryView.swift"])["track"], "deep",
                         "moving or dropping a screen he uses is never a small change")

    def test_the_biggest_file_decides(self):
        result = sort("docs/a.md", APP + "Model/BookCatalog.swift", APP + "Views/TodayView.swift", APP + "Model/Models.swift")
        self.assertEqual(result["track"], "deep")
        self.assertEqual(result["app_files"], 3)


class RepositoryTests(unittest.TestCase):
    """The rules that need a repository: a file with an @Model class, and a branch against main."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.repo = Path(self.tmp.name)
        self.git("init", "-q", "-b", "main")
        self.write("native/project.yml", "name: X\n")
        self.write("docs/code-map.md", CODE_MAP)
        self.write(APP + "Views/TodayView.swift", "struct TodayView {}\n")
        self.write(APP + "Model/Journal.swift", "import SwiftData\n\n@Model\nfinal class JournalEntry {}\n")
        self.commit("first")

    def tearDown(self):
        self.tmp.cleanup()

    def git(self, *args):
        env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com", GIT_COMMITTER_NAME="t",
                   GIT_COMMITTER_EMAIL="t@example.com")
        return subprocess.run(["git", "-C", str(self.repo), *args], check=True, capture_output=True, text=True, env=env).stdout

    def write(self, path, text):
        full = self.repo / path
        full.parent.mkdir(parents=True, exist_ok=True)
        full.write_text(text)

    def commit(self, message):
        self.git("add", ".")
        self.git("commit", "-q", "-m", message)

    def test_a_file_with_a_model_class_is_deep_wherever_it_is(self):
        self.git("checkout", "-q", "-b", "lane")
        self.write(APP + "Model/Journal.swift", "import SwiftData\n\n@Model\nfinal class JournalEntry { var day: Date? }\n")
        self.commit("a field")
        result = ask_track.sort_refs(self.repo, "main", "lane")
        self.assertEqual((result["track"], result["tier"]), ("deep", "full"))
        self.assertTrue(any("@Model" in why for why in result["reasons"]))
        self.assertTrue(any("public schema" in line for line in result["lines"]), "TestFlight needs its schema deployed first")

    def test_a_file_whose_code_writes_the_store_is_deep_whatever_its_name(self):
        """The names miss a new file; its text doesn't (the app's idiom is context.save/insert/delete)."""
        self.git("checkout", "-q", "-b", "lane")
        self.write(APP + "Model/Gleanings.swift", "func keep(_ context: ModelContext) { context.insert(Gleaning()) }\n")
        self.write(APP + "Views/GleaningsRow.swift", "struct GleaningsRow {}\n")
        self.commit("a writer")
        result = ask_track.sort_refs(self.repo, "main", "lane")
        self.assertEqual((result["track"], result["tier"]), ("deep", "full"))
        self.assertTrue(any("Gleanings.swift: its code opens or writes the store" in why for why in result["reasons"]))
        # And at the base: a change that takes the write out of a file is a change to how his data is kept.
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "--ff-only", "lane")
        self.git("checkout", "-q", "-b", "lane2")
        self.write(APP + "Model/Gleanings.swift", "func keep() {}\n")
        self.commit("the write removed")
        self.assertEqual(ask_track.sort_refs(self.repo, "main", "lane2")["track"], "deep")
        self.git("checkout", "-q", "-b", "lane4", "main")
        self.write(APP + "Model/Tidy.swift", "func tidy(_ d: inout Sketch) { d.strokes.remove(at: 0); actions.saveDrawing(d) }\n")
        self.commit("strokes dropped")
        self.assertEqual(ask_track.sort_refs(self.repo, "main", "lane4")["track"], "deep", "code that drops strokes or saves a drawing")
        self.git("checkout", "-q", "-b", "lane3", "main")
        self.write(APP + "Model/Reader.swift", "func read(_ rows: [Row]) -> Int { rows.count }\n")
        self.commit("a reader")
        self.assertEqual(ask_track.sort_refs(self.repo, "main", "lane3")["track"], "quick")

    def test_a_branch_is_sorted_by_what_it_changed_not_by_what_main_gained(self):
        self.git("checkout", "-q", "-b", "lane")
        self.write("docs/note.md", "a note\n")
        self.commit("docs")
        self.git("checkout", "-q", "main")
        self.write(APP + "Model/Journal.swift", "import SwiftData\n\n@Model\nfinal class JournalEntry { var n: Int? }\n")
        self.commit("main moved, in the models")
        result = ask_track.sort_refs(self.repo, "main", "lane")
        self.assertEqual(result["track"], "light")
        done = subprocess.run(["python3", str(ROOT / "scripts/ask_track.py"), "tier", "--repo", str(self.repo),
                               "--base", "main", "--head", "lane"], capture_output=True, text=True)
        self.assertEqual(done.stdout, "light\tnone\t\n", "land.sh reads this line")

    def test_the_tier_line_names_the_area_classes(self):
        self.git("checkout", "-q", "-b", "lane")
        self.write(APP + "Views/TodayView.swift", "struct TodayView { let x = 1 }\n")
        self.commit("a screen")
        done = subprocess.run(["python3", str(ROOT / "scripts/ask_track.py"), "tier", "--repo", str(self.repo),
                               "--base", "main", "--head", "lane"], capture_output=True, text=True)
        self.assertEqual(done.stdout, "standard\tarea\tFirstUseUITests TodayNavigationUITests\n")


class TheRealTreeTests(unittest.TestCase):
    def test_the_code_map_still_reads_as_the_sorter_expects(self):
        """A change of the code map's layout would send every screen change to the full gate without a word."""
        code_map = (ROOT / "docs/code-map.md").read_text()
        views = sorted(str(p.relative_to(ROOT)) for p in (ROOT / APP / "Views").glob("*.swift"))
        classes, unmapped = ask_track.code_map_classes(code_map, views)
        self.assertGreater(len(views) - len(unmapped), 60, "most Views files are on a row of docs/code-map.md")
        self.assertGreater(len(classes), 30, "and the rows name their UI test classes")
        existing = {p.stem for p in (ROOT / "native/UITests").glob("*.swift")}
        gone = sorted(c for c in classes if c not in existing)
        self.assertLess(len(gone), 6, f"UI test classes the code map names that have no file: {gone}")

    def test_the_deep_paths_still_name_files(self):
        """A pattern that matches nothing guards nothing: his data's files would land as quick."""
        tracked = subprocess.run(["git", "-C", str(ROOT), "ls-files", "native", "shared", "server"], capture_output=True, text=True).stdout.split("\n")
        idle = [g for g in ask_track.DEEP_PATHS if not any(ask_track.matches(path, [g]) for path in tracked)]
        self.assertEqual(idle, [], "DEEP_PATHS patterns that match no tracked file")


    def test_every_entitlements_file_and_extension_is_deep(self):
        tracked = subprocess.run(["git", "-C", str(ROOT), "ls-files", "native"], capture_output=True, text=True).stdout.split("\n")
        wanted = [p for p in tracked if p.endswith(".entitlements") or p.startswith("native/SystemExtensions/")]
        self.assertGreater(len(wanted), 8)
        loose = [p for p in wanted if not ask_track.matches(p, ask_track.DEEP_PATHS)]
        self.assertEqual(loose, [], "they hold the app groups and the share intake")

    def test_the_sorter_reads_the_gates_queue(self):
        """A class the code map names but the gate never queues is run by no tier: the sorter says so."""
        queued = ask_track.queued_classes(GATE.read_text())
        self.assertIn("HistoryUITests", queued)
        self.assertEqual(queued & {"SpeedUITests", "PerformanceBaselineUITests", "WordsOfLifeUITests"}, set(),
                         "the timing step's classes and a scheme's name are in no landing tier")
        self.assertEqual(ask_track.queued_classes("# SystemExtensionsUITests is not run\nadd hooks empty HistoryUITests # not GoneUITests\n"),
                         {"HistoryUITests"}, "a class named only in a comment isn't queued")
        self.assertGreater(len(queued), 40)
        existing = {p.stem for p in (ROOT / "native/UITests").glob("*.swift")}
        self.assertLess(len(queued - existing), 4, f"classes the gate names that have no file: {sorted(queued - existing)}")


class GateTierTests(unittest.TestCase):
    def setUp(self):
        self.text = GATE.read_text()

    def queue(self, tier, area=""):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, WOL_GATE_QUEUE="1", WOL_GATE_TIER=tier, WOL_GATE_AREA=area, WOL_GATE_OUT=tmp)
            done = subprocess.run(["bash", str(GATE)], capture_output=True, text=True, env=env)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        rows = [line.split("\t") for line in done.stdout.splitlines() if "\t" in line]
        left = int(next(row[1] for row in rows if row[0] == "left"))
        return [row for row in rows if row[0] != "left"], left

    def smoke(self):
        return re.search(r'^SMOKE="(.*?)"$', self.text, re.S | re.M).group(1).replace("\\\n", " ").split()

    def test_the_smoke_set_names_tests_that_exist(self):
        sources = {p.stem: p.read_text() for folder in ("UITests", "Tests") for p in (ROOT / "native" / folder).rglob("*.swift")}
        for item in self.smoke():
            name, _, method = item.partition("/")
            with self.subTest(item=item):
                if name in sources:
                    self.assertRegex(sources[name], rf"class {name}\b")
                    if method:
                        self.assertIn(f"func {method}(", sources[name])
                else: # a whole scheme the gate runs by name
                    self.assertIn(f"-scheme {name} ", self.text, f"{name} is neither a test file nor a scheme the gate runs")

    def test_each_tier_runs_what_it_says(self):
        full, left = self.queue("full")
        self.assertEqual(left, 0)
        self.assertGreater(len(full), 80)
        smoke, left_by_smoke = self.queue("smoke")
        self.assertEqual(len(smoke) + left_by_smoke, len(full), "what a tier leaves out is counted, for the full step")
        self.assertLess(len(smoke), 20)
        names = self.smoke()
        for build, item, _ in smoke:
            self.assertTrue(item in names or item.split("/")[0] in names, f"{item} isn't in the smoke set")
        ran = {item for _, item, _ in smoke}
        for name in names:
            self.assertTrue(any(item == name or item.split("/")[0] == name or item == name.split("/")[0] for item in ran),
                            f"{name} is in the smoke set but no build queues it")
        area, _ = self.queue("area", "HistoryUITests PlanReadingDaysUITests")
        added = {item.split("/")[0] for _, item, _ in area} - {item.split("/")[0] for _, item, _ in smoke}
        self.assertEqual(added, {"HistoryUITests", "PlanReadingDaysUITests"})

    def test_a_tier_that_is_misspelt_stops_the_gate(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, WOL_GATE_QUEUE="1", WOL_GATE_TIER="quick", WOL_GATE_OUT=tmp)
            done = subprocess.run(["bash", str(GATE)], capture_output=True, text=True, env=env)
        self.assertEqual(done.returncode, 2)
        self.assertIn("smoke, area or full", done.stdout)

    def test_a_tier_pass_says_its_tier_and_the_green_build_keeps_it(self):
        self.assertIn('log "RELEASE GATE PASSED at the $TIER tier', self.text)
        self.assertIn('"gated", "gate", "tier"', self.text, "release.sh reads the tier from the manifest")
        self.assertIn("timing_alone && TIER=full", self.text, "the timing step's own items aren't a tier's")

    def test_the_gate_compiles_the_public_app(self):
        """Until lane fast-lane only testflight.sh built it, so it could sit broken on main for weeks."""
        builds = self.text.split("build_all() {", 1)[1].split("\n}\n", 1)[0]
        for scheme in ("WordsOfLifePublic ", "WordsOfLifePublicMac "):
            self.assertIn(f"-scheme {scheme}", builds)
        self.assertEqual(builds.count("build_one public-"), 2)
        self.assertNotIn("public_library.py", self.text, "the gate reads nothing of the library: testflight.sh makes what is sent")
        self.assertIn('PUBLIC="${WOL_GATE_PUBLIC:-$(gate_run && echo 1 || echo 0)}"', self.text, "every gate run, whatever its tier")
        built = self.text.split("built_already() {", 1)[1].split("\n}\n", 1)[0]
        self.assertIn('"$DERIVED.public"', built, "builds made without the public app aren't taken as built")


if __name__ == "__main__":
    unittest.main()
