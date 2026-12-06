import SwiftData
import XCTest

/// The tabs beside the text (Model/BesideTabs.swift, docs/lanes/beside-tabs.md): the tab group's
/// operations, the column's sizes as shares of the room offered (ReaderLayout), layouts kept with
/// their tabs (StudyArrangement.Setup, old JSON still read), the layout each device closed on (its
/// newest five, written over in turn), the old `besideColumns` API, and Claude's `beside` op.
@MainActor
final class BesideTabsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    /// The preferences these tests write through the app model (the first window's), put back after.
    static let keys = ["besideColumns", "besideTabs", "besideUnlinked", "besideActive", "besideOpen", "besideBelow",
                       "besideShare", "besideSplit", "besideHeightShare",
                       // The commentary's tile's size while it's put away (lane old-findings).
                       "readingTabs.columnRoom", "readingTabs#1.columnRoom"]
        // The window's saved tabs too: the column's things are tabs in its tiles (lane Every tab, E3),
        // and a window restores what the test before it saved.
        + LibraryTabTests.keys
    var saved: [String: Any] = [:]

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "wol-beside-\(UUID().uuidString)")
        for key in Self.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            if let v = AppModel.viewDefaults.object(forKey: key) { saved["view." + key] = v }
        }
        // Each test from a fresh window: no tabs an earlier test saved.
        for key in LibraryTabTests.keys { UserDefaults.standard.removeObject(forKey: key) }
    }

    override func tearDown() async throws {
        for key in Self.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            if let v = saved["view." + key] { AppModel.viewDefaults.set(v, forKey: key) } else { AppModel.viewDefaults.removeObject(forKey: key) }
        }
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.besideTabs = BesideTabs(tabs: [.init(id: "matthew-henry")], shown: ["matthew-henry"])
        model.besideOpen = false
        model.besideBelow = false
        return model
    }

    func tabs(_ ids: [String], shown: [String], active: Int = 0) -> BesideTabs {
        BesideTabs(tabs: ids.map { .init(id: $0) }, shown: shown, active: active)
    }

    // MARK: The tab group

    func testOpeningAddsATabAfterTheFocusAndShowsItThere() {
        var t = tabs(["henry", "calvin"], shown: ["henry"])
        t.open("barnes", linked: true)
        XCTAssertEqual(t.ids, ["henry", "barnes", "calvin"], "after the tab with the focus")
        XCTAssertEqual(t.shown, ["barnes"])
        t.open("calvin", linked: true)
        XCTAssertEqual(t.ids, ["henry", "barnes", "calvin"], "open already: not again")
        XCTAssertEqual(t.shown, ["calvin"])
        t.open("henry", linked: false, split: true)
        XCTAssertEqual(t.shown, ["calvin", "henry"], "beside the one showing")
        XCTAssertEqual(t.activeID, "henry")
        XCTAssertTrue(t.isLinked("henry"), "opening again keeps its link")
        t.open("", linked: true)
        XCTAssertEqual(t.ids.count, 3, "no empty tab")
    }

    func testChoosingATabShowsItWhereTheFocusIs() {
        var t = tabs(["a", "b", "c", "d"], shown: ["a", "b"], active: 1)
        t.select("c")
        XCTAssertEqual(t.shown, ["a", "c"], "in the side with the focus")
        t.select("a")
        XCTAssertEqual(t.activeID, "a", "showing already: it takes the focus")
        XCTAssertEqual(t.shown, ["a", "c"])
        t.select("d")
        XCTAssertEqual(t.shown, ["d", "c"])
        t.select("nope")
        XCTAssertEqual(t.shown, ["d", "c"])
    }

    func testShowingColumnsRetilesAndKeepsEveryOtherTab() {
        var t = tabs(["a", "b", "c"], shown: ["a"])
        t.show(["c", "new"])
        XCTAssertEqual(t.shown, ["c", "new"])
        XCTAssertEqual(Set(t.ids), ["a", "b", "c", "new"], "nothing closed")
        t.show(["b"])
        XCTAssertEqual(t.shown, ["b"])
        XCTAssertEqual(t.ids.count, 4)
        t.show(["b", "b", "c", "a"])
        XCTAssertEqual(t.shown, ["b", "c"], "two at most, no repeats")
        t.show([])
        XCTAssertEqual(t.shown, ["b", "c"], "nothing to show: as it was")
    }

    func testOtherSide() {
        // One showing: it moves right, the nearest other tab takes its place.
        var t = tabs(["a", "b", "c"], shown: ["b"])
        XCTAssertTrue(t.canMoveToOtherSide("b"))
        t.toOtherSide("b")
        XCTAssertEqual(t.shown, ["c", "b"])
        XCTAssertEqual(t.activeID, "b")
        // Two showing swap.
        t.toOtherSide("b")
        XCTAssertEqual(t.shown, ["b", "c"])
        XCTAssertEqual(t.activeID, "b")
        // Waiting in the strip: it shows beside the one with the focus.
        t.toOtherSide("a")
        XCTAssertEqual(t.shown, ["b", "a"])
        // The only tab can't.
        var one = tabs(["a"], shown: ["a"])
        XCTAssertFalse(one.canMoveToOtherSide("a"))
        one.toOtherSide("a")
        XCTAssertEqual(one.shown, ["a"])
        t.unsplit()
        XCTAssertEqual(t.shown, ["a"], "the one with the focus stays")
        XCTAssertEqual(t.ids.count, 3)
    }

    /// A tab dropped on a side of the column (CommentaryBeside's drop): it shows there with the focus.
    func testATabDroppedOnASideShowsThere() {
        var t = tabs(["a", "b", "c"], shown: ["a"])
        t.place("b", side: 1)
        XCTAssertEqual(t.shown, ["a", "b"], "on the right half of a lone tab: side by side")
        XCTAssertEqual(t.activeID, "b")
        t.place("c", side: 0)
        XCTAssertEqual(t.shown, ["c", "b"], "on the left: in the left's place")
        XCTAssertEqual(t.activeID, "c")
        t.place("b", side: 0)
        XCTAssertEqual(t.shown, ["b", "c"], "showing on the other side: they swap")
        XCTAssertEqual(t.activeID, "b")
        t.place("b", side: 0)
        XCTAssertEqual(t.shown, ["b", "c"], "dropped where it is: nothing moves")
        t.place("nope", side: 1)
        XCTAssertEqual(t.shown, ["b", "c"])
        var one = tabs(["a", "b"], shown: ["a"])
        one.place("b", side: 0)
        XCTAssertEqual(one.shown, ["b"], "on the left half of a lone tab: in its place")
    }

    func testClosingATabShowingGivesItsPlaceToTheNearest() {
        var t = tabs(["a", "b", "c", "d"], shown: ["b", "c"])
        XCTAssertTrue(t.close("b"))
        XCTAssertEqual(t.shown, ["d", "c"], "the next not showing on the other side")
        XCTAssertTrue(t.close("d"))
        XCTAssertEqual(t.shown, ["a", "c"], "else the one before it")
        XCTAssertTrue(t.close("a"))
        XCTAssertEqual(t.shown, ["c"], "none left for that side: one showing")
        XCTAssertEqual(t.active, 0)
        XCTAssertFalse(t.close("c"))
        XCTAssertTrue(t.isEmpty)
        XCTAssertEqual(t.shown, [])
        var waiting = tabs(["a", "b"], shown: ["a"])
        waiting.close("b")
        XCTAssertEqual(waiting.shown, ["a"], "a tab waiting closes without moving anything")
        var others = tabs(["a", "b", "c"], shown: ["a", "c"])
        others.closeOthers("c")
        XCTAssertEqual(others.ids, ["c"])
        XCTAssertEqual(others.shown, ["c"])
    }

    func testReorderingReplacingAndStepping() {
        var t = tabs(["a", "b", "c", "d"], shown: ["b"])
        t.move("d", before: "a")
        XCTAssertEqual(t.ids, ["d", "a", "b", "c"])
        t.move("d", before: nil)
        XCTAssertEqual(t.ids, ["a", "b", "c", "d"])
        t.move("b", before: "b")
        XCTAssertEqual(t.ids, ["a", "b", "c", "d"])
        // Another source in a tab's place keeps its place and link.
        t.setLinked("b", false)
        t.replace("b", with: "z")
        XCTAssertEqual(t.ids, ["a", "z", "c", "d"])
        XCTAssertEqual(t.shown, ["z"])
        XCTAssertFalse(t.isLinked("z"))
        t.replace("z", with: "c")
        XCTAssertEqual(t.shown, ["c"], "open already: that one shows there")
        XCTAssertEqual(t.ids.count, 4)
        // ⌃Tab: along the strip, round to the start.
        t.step(1)
        XCTAssertEqual(t.shown, ["d"])
        t.step(1)
        XCTAssertEqual(t.shown, ["a"])
        t.step(-1)
        XCTAssertEqual(t.shown, ["d"])
        // With two showing, reaching the other side's tab moves the focus there.
        var two = tabs(["a", "b", "c"], shown: ["a", "b"], active: 0)
        two.step(1)
        XCTAssertEqual(two.shown, ["a", "b"])
        XCTAssertEqual(two.activeID, "b")
        two.step(1)
        XCTAssertEqual(two.shown, ["a", "c"])
    }

    func testNoRepeatsNoEmptiesAndAtMostTheLimit() {
        let t = BesideTabs(tabs: [.init(id: "a"), .init(id: "a"), .init(id: ""), .init(id: "b")], shown: ["x", "b", "b"], active: 5)
        XCTAssertEqual(t.ids, ["a", "b"])
        XCTAssertEqual(t.shown, ["b"], "only tabs show")
        XCTAssertEqual(t.active, 0)
        var many = tabs([], shown: [])
        for i in 0..<(BesideTabs.most + 5) { many.open("t\(i)", linked: true) }
        XCTAssertEqual(many.ids.count, BesideTabs.most)
        XCTAssertTrue(many.contains("t\(BesideTabs.most + 4)"), "the newest stays")
        XCTAssertTrue(many.side(of: "t\(BesideTabs.most + 4)") != nil)
    }

    func testRestoredFromBeforeTabs() {
        // Only besideColumns was kept: the columns are the tabs, following as the one switch said.
        let old = BesideTabs.restored(tabs: nil, shown: ["henry", "calvin"], unlinked: nil, active: 1, follow: false)
        XCTAssertEqual(old.ids, ["henry", "calvin"])
        XCTAssertEqual(old.shown, ["henry", "calvin"])
        XCTAssertEqual(old.activeID, "calvin")
        XCTAssertEqual(old.unlinked, ["henry", "calvin"])
        let new = BesideTabs.restored(tabs: ["a", "henry", "b"], shown: ["henry"], unlinked: ["b"], active: 0, follow: false)
        XCTAssertEqual(new.ids, ["a", "henry", "b"])
        XCTAssertEqual(new.unlinked, ["b"], "the tabs' own links, not the old switch")
        XCTAssertEqual(BesideTabs.restored(tabs: ["a"], shown: ["c"], unlinked: [], active: 0, follow: true).ids, ["a", "c"],
                       "a column showing that the tabs didn't list (a launch argument) is a tab")
    }

    func testBooksAreColumnsBesideTheText() {
        XCTAssertEqual(BesideTabs.column(for: "book:institutes"), "book:book:institutes", "a classic's resource")
        XCTAssertEqual(BesideTabs.column(for: "book:book:institutes"), "book:book:institutes")
        XCTAssertEqual(BesideTabs.column(for: "commentary:jfb"), "book:commentary:jfb")
        XCTAssertEqual(BesideTabs.column(for: "matthew-henry"), "matthew-henry")
        XCTAssertEqual(BesideTabs.column(for: "every-work"), "every-work")
        XCTAssertEqual(BesideTabs.column(for: "outline:abc"), "outline:abc")
        XCTAssertEqual(BesideTabs.column(for: "handwriting:n#0"), "handwriting:n#0")
    }

    // MARK: Sizes, as shares of the room offered

    func testSharesAreCleanedAndClamped() {
        XCTAssertNil(ReaderLayout.cleanShare(0))
        XCTAssertNil(ReaderLayout.cleanShare(-0.3))
        XCTAssertNil(ReaderLayout.cleanShare(.nan))
        XCTAssertNil(ReaderLayout.cleanShare(.infinity))
        XCTAssertEqual(ReaderLayout.cleanShare(0.01), 0.05)
        XCTAssertEqual(ReaderLayout.cleanShare(3), 0.95)
        XCTAssertEqual(ReaderLayout.cleanShare(0.4), 0.4)
        // Beside the text: the usual widths, a share of the reader, never under the column's least or
        // over what leaves the text its least.
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0, columns: 1, readerWidth: 1200), 350)
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0, columns: 2, readerWidth: 1200), 620)
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0, legacyWidth: 500, columns: 1, readerWidth: 1200), 500, "a width dragged before shares")
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0.5, columns: 1, readerWidth: 1200), 600)
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0.6, columns: 1, readerWidth: 800), 420, "the text keeps 380")
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0.1, columns: 1, readerWidth: 1000), ReaderLayout.columnMin)
        XCTAssertEqual(ReaderLayout.besideWidth(share: 0.9, columns: 1, readerWidth: 1000), 620)
        // The same share in another window: the same proportion, within limits.
        let share = ReaderLayout.besideShare(width: 450, readerWidth: 1000)
        XCTAssertEqual(share, 0.45, accuracy: 0.0001)
        XCTAssertEqual(ReaderLayout.besideWidth(share: share, columns: 1, readerWidth: 1366), 1366 * 0.45, accuracy: 0.001)
        XCTAssertEqual(ReaderLayout.besideShare(width: 100, readerWidth: 1000), 0.26, accuracy: 0.0001)
        XCTAssertEqual(ReaderLayout.besideShare(width: 2000, readerWidth: 1000), 0.62, accuracy: 0.0001)
        // Two side by side: each at least paneMin, half by default.
        XCTAssertEqual(ReaderLayout.splitWidth(share: 0, width: 709), 350)
        XCTAssertEqual(ReaderLayout.splitWidth(share: 0.1, width: 709), ReaderLayout.paneMin)
        XCTAssertEqual(ReaderLayout.splitWidth(share: 0.9, width: 709), 700 - ReaderLayout.paneMin)
        XCTAssertEqual(ReaderLayout.splitWidth(share: 0.3, width: 400), 196, "no room for both least: halves")
        XCTAssertEqual(ReaderLayout.splitShare(x: 350, width: 709), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ReaderLayout.splitShare(x: 10, width: 709), ReaderLayout.paneMin / 700, accuracy: 0.0001)
        // Dragged nearly to the edge: the column closes.
        XCTAssertTrue(ReaderLayout.closesBeside(draggedWidth: 120))
        XCTAssertFalse(ReaderLayout.closesBeside(draggedWidth: 200))
        XCTAssertTrue(ReaderLayout.closesBelow(draggedHeight: 80))
        XCTAssertFalse(ReaderLayout.closesBelow(draggedHeight: 140))
        // Below, wherever it was put there or there's no room.
        XCTAssertTrue(ReaderLayout.below(readerWidth: 1200, chosen: true))
        XCTAssertTrue(ReaderLayout.below(readerWidth: 600, chosen: false))
        XCTAssertFalse(ReaderLayout.below(readerWidth: 700, chosen: false))
    }

    /// On the Mac two tabs showing ask the chapter's column for room for both side by side: at 1600
    /// points one tab's 840 left the two 460 (under 2 × 260), so they took turns.
    func testTheMacsChapterColumnAsksForRoomForTwo() {
        XCTAssertEqual(ReaderLayout.macReaderMin(windowWidth: 1600), 731, "one, as before")
        XCTAssertEqual(ReaderLayout.macReaderMin(windowWidth: 1600, columns: 2), 901)
        XCTAssertEqual(ReaderLayout.macReaderMin(windowWidth: 1200, columns: 2), 678, "no more than the window spares")
        XCTAssertEqual(ReaderLayout.macBesideIdeal(columns: 1), ReaderLayout.macBesideIdeal)
        XCTAssertEqual(ReaderLayout.macBesideIdeal(columns: 2), 1100)
        // A 1600-point window: the column 1080 (the notes at their least), the two 620 wide, side by side.
        XCTAssertTrue(ReaderLayout.sideBySide(2, width: ReaderLayout.besideWidth(share: 0, columns: 2, readerWidth: 1080)))
        XCTAssertFalse(ReaderLayout.sideBySide(2, width: ReaderLayout.besideWidth(share: 0, columns: 2, readerWidth: 840)))
    }

    // MARK: Layouts with their tabs

    func testASetupFromBeforeTabsStillReads() throws {
        let old = #"{"beside":["matthew-henry","calvin"],"besideOpen":true,"bible":"","books":["book:institutes"],"follow":false,"interlinear":false,"parallel":"ESV"}"#
        let setup = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(old.utf8))
        XCTAssertEqual(setup.beside, ["matthew-henry", "calvin"])
        XCTAssertNil(setup.tabs)
        XCTAssertNil(setup.unlinked)
        XCTAssertNil(setup.share)
        XCTAssertNil(setup.below)
        XCTAssertNil(setup.closed)
        XCTAssertEqual(setup.besideTabs.ids, ["matthew-henry", "calvin"])
        XCTAssertEqual(setup.besideTabs.unlinked, ["matthew-henry", "calvin"], "its one switch, off")
        // Written again, it has no new keys (an older build reads exactly what it wrote).
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(StudyArrangement.json(setup).utf8)) as? [String: Any])
        XCTAssertEqual(Set(again.keys), ["beside", "besideOpen", "bible", "books", "follow", "interlinear", "parallel"])
    }

    func testASetupWithTabsRoundTripsAndAnOlderBuildReadsItsColumns() throws {
        let setup = StudyArrangement.Setup(beside: ["calvin", "book:book:institutes"], besideOpen: true, follow: false,
                                           tabs: ["matthew-henry", "calvin", "every-work", "book:book:institutes"], unlinked: ["calvin"],
                                           share: 0.42, split: 0.6, heightShare: 0.3, below: false,
                                           closed: .init(device: "iPad", deviceID: "d1", at: Date(timeIntervalSince1970: 1_800_000_000)))
        let json = StudyArrangement.json(setup)
        let back = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(json.utf8))
        XCTAssertEqual(back, setup)
        XCTAssertEqual(back.besideTabs.shown, ["calvin", "book:book:institutes"])
        XCTAssertEqual(back.besideTabs.unlinked, ["calvin"])
        // What an older build decodes: beside and follow, by the same names.
        struct OldSetup: Decodable { var beside: [String]; var besideOpen: Bool; var follow: Bool }
        let old = try JSONDecoder().decode(OldSetup.self, from: Data(json.utf8))
        XCTAssertEqual(old.beside, ["calvin", "book:book:institutes"])
        XCTAssertTrue(old.besideOpen)
        XCTAssertFalse(old.follow)
        // Odd values from elsewhere are cleaned.
        let odd = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(#"{"tabs":["a","","a","b"],"share":-1,"split":7,"heightShare":"x","below":"yes"}"#.utf8))
        XCTAssertEqual(odd.tabs, ["a", "b"])
        XCTAssertNil(odd.share)
        XCTAssertEqual(odd.split, 0.95)
        XCTAssertNil(odd.heightShare)
        XCTAssertNil(odd.below)
        // The check mark: the same study whatever the sizes or when it was kept.
        var dragged = setup
        dragged.share = 0.5
        dragged.closed = nil
        XCTAssertTrue(dragged.sameStudy(as: setup))
        dragged.unlinked = []
        XCTAssertFalse(dragged.sameStudy(as: setup))
        XCTAssertEqual(setup.summary(name: { $0 }), "calvin and book:book:institutes beside the text · 2 more tabs")
    }

    func testALayoutComesBackExactly() throws {
        let model = makeModel()
        model.besideTabs = tabs(["matthew-henry", "calvin", "every-work"], shown: ["calvin", "every-work"], active: 1)
        model.setBesideLink("calvin", false)
        model.besideOpen = true
        AppModel.viewDefaults.set(0.44, forKey: "besideShare")
        AppModel.viewDefaults.set(0.62, forKey: "besideSplit")
        AppModel.viewDefaults.set(0.35, forKey: "besideHeightShare")
        let setup = model.currentSetup
        XCTAssertEqual(setup.tabs, ["matthew-henry", "calvin", "every-work"])
        XCTAssertEqual(setup.beside, ["calvin", "every-work"])
        XCTAssertEqual(setup.unlinked, ["calvin"])
        XCTAssertFalse(setup.follow, "an older build's one switch: a column showing is unlinked")
        XCTAssertEqual(setup.share, 0.44)
        XCTAssertEqual(setup.split, 0.62)
        XCTAssertEqual(setup.heightShare, 0.35)
        let saved = try model.actions.saveArrangement(setup, named: "Two and Every work")
        // Something else entirely, then the layout.
        model.besideTabs = tabs(["barnes", "gill"], shown: ["gill"])
        model.besideOpen = false
        model.besideBelow = true
        AppModel.viewDefaults.set(0.2, forKey: "besideShare")
        AppModel.viewDefaults.removeObject(forKey: "besideSplit")
        model.use(saved)
        XCTAssertEqual(model.besideTabs.ids, ["matthew-henry", "calvin", "every-work"], "its tabs, the others closed")
        XCTAssertEqual(model.besideColumns, ["calvin", "every-work"])
        XCTAssertEqual(model.besideUnlinked, ["calvin"])
        XCTAssertTrue(model.besideOpen)
        XCTAssertFalse(model.besideBelow)
        XCTAssertEqual(AppModel.viewDefaults.double(forKey: "besideShare"), 0.44)
        XCTAssertEqual(AppModel.viewDefaults.double(forKey: "besideSplit"), 0.62)
        XCTAssertEqual(AppModel.viewDefaults.double(forKey: "besideHeightShare"), 0.35)
        XCTAssertEqual(model.message, "Arranged as “Two and Every work”")
        XCTAssertTrue(model.currentSetup.sameStudy(as: saved.setup))
        // The layout's tiles hold places for the column's tabs, never the tabs themselves (lane
        // Every tab, data safety 4): its commentaries have one home, its beside, tabs and unlinked.
        XCTAssertFalse(saved.setup.tiles?.allTabs.contains { AppModel.columnID($0) != nil } ?? true)
        XCTAssertEqual(saved.setup.tiles?.allTabs.filter(AppModel.isColumnPlace).map(AppModel.columnPlaceNumber).sorted(), [1, 2, 3],
                       "a place for each of its tabs")
        // One from before tabs: its columns show, the other tabs stay open, its switch is their link.
        let old = try model.actions.saveArrangement(.init(beside: ["barnes"], besideOpen: true, follow: false), named: "Old")
        model.use(old)
        XCTAssertTrue(model.besideColumns.contains("barnes"))
        XCTAssertTrue(model.besideTabs.contains("calvin"), "the other tabs stay")
        XCTAssertEqual(Set(model.besideUnlinked), ["calvin", "barnes"])
    }

    // MARK: The layout each device closed on

    func testEachDeviceKeepsItsNewestFiveClosedLayoutsWrittenOverInTurn() throws {
        let actions = StudyActions(context: container.mainContext)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func setup(_ n: Int) -> StudyArrangement.Setup { .init(beside: ["c\(n)"], besideOpen: true, tabs: ["c\(n)"], unlinked: []) }
        for n in 0..<7 {
            XCTAssertNotNil(try actions.keepClosedLayout(setup(n), device: "iPad", deviceID: "ipad-1", at: start.addingTimeInterval(Double(n) * 60)))
        }
        let mine = actions.closedLayouts(device: "ipad-1")
        XCTAssertEqual(mine.count, StudyActions.closedLayoutsKept)
        XCTAssertEqual(mine.map { $0.setup.beside }, [["c6"], ["c5"], ["c4"], ["c3"], ["c2"]], "the newest five, newest first")
        XCTAssertEqual(Set(mine.map(\.uid)), Set((0..<5).map { "closed-ipad-1-\($0)" }), "the same five records")
        XCTAssertEqual(actions.fetch(StudyArrangement.self).count, 5, "nothing more made, nothing deleted")
        // The same layout again writes nothing (leaving the foreground again sends nothing to iCloud).
        let newest = try XCTUnwrap(mine.first)
        let stamp = newest.updatedAt
        XCTAssertNil(try actions.keepClosedLayout(setup(6), device: "iPad", deviceID: "ipad-1", at: start.addingTimeInterval(3600)))
        XCTAssertEqual(newest.updatedAt, stamp)
        // Another device's are its own.
        try actions.keepClosedLayout(setup(9), device: "The author's MacBook Pro", deviceID: "mac-1", at: start.addingTimeInterval(9000))
        XCTAssertEqual(actions.closedLayouts(device: "ipad-1").count, 5)
        XCTAssertEqual(actions.closedLayouts().first?.setup.closed?.device, "The author's MacBook Pro")
        // Not among the arrangements he named, nor found by name.
        XCTAssertTrue(actions.arrangements().isEmpty)
        XCTAssertNil(actions.arrangement(named: try XCTUnwrap(mine.first?.name)))
        try actions.saveArrangement(setup(1), named: "Mine")
        XCTAssertEqual(actions.arrangements().map(\.name), ["Mine"])
        // Its name says the device and when.
        XCTAssertTrue(try XCTUnwrap(mine.first).name.hasPrefix("iPad, "))
    }

    func testTheModelKeepsTheLayoutItClosesOn() throws {
        let model = makeModel()
        model.besideTabs = tabs(["matthew-henry", "calvin"], shown: ["calvin"])
        model.besideOpen = true
        model.keepClosedLayout()
        let kept = try XCTUnwrap(model.actions.closedLayouts(device: Device.id).first)
        XCTAssertEqual(kept.setup.tabs, ["matthew-henry", "calvin"])
        XCTAssertEqual(kept.setup.closed?.deviceID, Device.id)
        model.keepClosedLayout()
        XCTAssertEqual(model.actions.closedLayouts(device: Device.id).count, 1, "unchanged: nothing written")
        // Another window's never is.
        let other = model.anotherWindow(slot: 1)
        other.besideTabs = tabs(["gill"], shown: ["gill"])
        other.keepClosedLayout()
        XCTAssertEqual(model.actions.closedLayouts(device: Device.id).count, 1)
        // Using it says whose it was.
        model.besideTabs = tabs(["gill"], shown: ["gill"])
        model.use(kept)
        XCTAssertEqual(model.besideColumns, ["calvin"])
        XCTAssertEqual(model.message, "Arranged as when \(Device.phrase(Device.name)) closed")
    }

    // MARK: The app model

    func testTheOldColumnsAPIOpensTabsAndKeepsTheOthers() {
        let model = makeModel()
        let active = model.tiles.activeFront
        model.besideColumns = ["matthew-henry", "calvin"]
        XCTAssertEqual(model.besideTabs.shown, ["matthew-henry", "calvin"])
        // On the Mac and the iPad each is a tab in the tiles (lane Every tab, E3), two showing side by side.
        let first = model.tiles.tile(holding: TabPage.column("matthew-henry").id)?.id
        let second = model.tiles.tile(holding: TabPage.column("calvin").id)?.id
        XCTAssertNotNil(first)
        XCTAssertNotEqual(first, second, "side by side, each in front of its tile")
        model.showBeside("barnes")
        XCTAssertEqual(model.besideColumns, ["barnes", "matthew-henry"])
        XCTAssertTrue(model.besideTabs.contains("calvin"), "the column it replaced stays a tab")
        XCTAssertTrue(model.besideOpen)
        // His handwriting as a tab of its own, in front; closing it leaves the commentaries as they were.
        model.readHandwriting(note: "n1", index: 0)
        XCTAssertTrue(model.besideColumns.contains("handwriting:n1#0"))
        model.readHandwriting(note: "n1", index: 1)
        XCTAssertEqual(model.besideTabs.ids.filter { $0.hasPrefix("handwriting:") }, ["handwriting:n1#1"], "one handwriting at a time")
        model.closeHandwriting()
        XCTAssertFalse(model.besideTabs.ids.contains { $0.hasPrefix("handwriting:") })
        XCTAssertEqual(Set(model.besideTabs.ids), ["barnes", "matthew-henry", "calvin"])
        // The active tile stays as it was (the Bible's): the column's tabs never take the keys.
        XCTAssertEqual(model.tiles.activeFront, active)
    }

    func testClosingTabsLinksAndTiling() {
        let model = makeModel()
        let tiles = model.tiles.tiles.count
        model.openBesideTab("calvin")
        XCTAssertEqual(model.besideTabs.ids, ["calvin"])
        XCTAssertTrue(model.besideOpen)
        XCTAssertEqual(model.tiles.tiles.count, tiles + 1, "a tile at the Bible's right")
        model.openBesideTab("barnes", split: true)
        XCTAssertEqual(model.besideColumns, ["calvin", "barnes"])
        XCTAssertEqual(model.tiling, .two)
        model.setBesideLink("barnes", false)
        XCTAssertEqual(model.besideUnlinked, ["barnes"])
        XCTAssertTrue(model.linkedColumnShowing, "calvin, linked, is in front: the reader follows for it")
        // Put away (⌥⌘C, the head's Commentary): the tabs close, and come back as they were.
        XCTAssertTrue(model.tile(.bible))
        XCTAssertFalse(model.besideOpen)
        XCTAssertTrue(model.besideTabs.isEmpty)
        model.besideOpen = true
        XCTAssertEqual(Set(model.besideTabs.ids), ["calvin", "barnes"])
        XCTAssertEqual(model.besideUnlinked, ["barnes"], "its link kept")
        // A tab's ×; the last one closed puts the column away.
        model.closeBesideTab("barnes")
        XCTAssertEqual(model.besideTabs.ids, ["calvin"])
        model.closeBesideTab("calvin")
        XCTAssertFalse(model.besideOpen)
        // Opened again with nothing kept: the usual commentary.
        model.columnTabs = BesideTabs()
        model.besideOpen = true
        XCTAssertEqual(model.besideTabs.ids, [AppModel.usualCommentary])
    }

    func testAnotherWindowsTabsAreNotTheOnesTheAppReopensWith() {
        let model = makeModel()
        model.besideColumns = ["matthew-henry", "calvin"]
        let other = model.anotherWindow(slot: 1)
        other.openBesideTab("gill")
        XCTAssertTrue(other.besideTabs.contains("gill"))
        XCTAssertFalse(model.besideTabs.contains("gill"), "each window's tabs are its tiles")
    }

    /// The word beside the text as a tab (choice 5): opened where the column's tabs are, closed with
    /// its word put away; the Bible keeps the keys.
    func testTheWordsTabOpensBesideTheCommentaryAndClosesWithItsWord() throws {
        let model = makeModel()
        let active = model.tiles.activeFront
        model.openBesideTab("calvin")
        model.openWordTab()
        XCTAssertTrue(model.wordTabOpen)
        let frames = model.tiles.frames(in: CGSize(width: 1000, height: 1000))
        let wordFrame = try XCTUnwrap(model.tiles.tile(holding: TabPage.word.id).flatMap { frames[$0.id] })
        let calvinFrame = try XCTUnwrap(model.tiles.tile(holding: TabPage.column("calvin").id).flatMap { frames[$0.id] })
        XCTAssertGreaterThanOrEqual(wordFrame.minY, calvinFrame.maxY - 1, "in a tile of its own under the commentary's")
        XCTAssertEqual(model.tiles.activeFront, active)
        XCTAssertEqual(TabPage(id: TabPage.word.id), .word)
        XCTAssertEqual(TabPage(id: TabPage.column("handwriting:n1#0").id), .column("handwriting:n1#0"))
        model.close(.page(.word))
        XCTAssertFalse(model.wordTabOpen)
        XCTAssertNil(model.wordBeside)
        // Put away, the column's tabs go and the word's stays: it isn't the column's.
        model.openWordTab()
        model.besideOpen = false
        XCTAssertTrue(model.wordTabOpen)
    }

    /// The iPad turned: the commentary's tile goes below the Bible upright and back to its right, as
    /// the column did; a tile he filled with other tabs too stays where he put it.
    func testTheCommentarysTileFollowsTheTurn() throws {
        let model = makeModel()
        model.openBesideTab("calvin")
        model.openWordTab()
        func place() throws -> (CGRect, CGRect) {
            let frames = model.tiles.frames(in: CGSize(width: 1000, height: 1000))
            let bible = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
            let column = try XCTUnwrap(model.tiles.tile(holding: TabPage.column("calvin").id)?.id)
            return (try XCTUnwrap(frames[bible]), try XCTUnwrap(frames[column]))
        }
        var (bible, column) = try place()
        XCTAssertGreaterThanOrEqual(column.minX, bible.maxX - 1, "at the Bible's right")
        model.columnFollowsTurn(upright: true)
        (bible, column) = try place()
        XCTAssertGreaterThanOrEqual(column.minY, bible.maxY - 1, "upright, below the Bible")
        let turned = model.tiles.frames(in: CGSize(width: 1000, height: 1000))
        let wordTurned = try XCTUnwrap(model.tiles.tile(holding: TabPage.word.id).flatMap { turned[$0.id] })
        XCTAssertGreaterThanOrEqual(wordTurned.minY, column.maxY - 1, "the Word's tile under the commentary's")
        model.columnFollowsTurn(upright: false)
        (bible, column) = try place()
        XCTAssertGreaterThanOrEqual(column.minX, bible.maxX - 1, "turned back, at its right")
        // With Today put in that tile by hand, it stays.
        let tile = try XCTUnwrap(model.tiles.tile(holding: TabPage.column("calvin").id)?.id)
        model.tiles.open(Tiles.Tab.today, in: tile)
        model.columnFollowsTurn(upright: true)
        (bible, column) = try place()
        XCTAssertGreaterThanOrEqual(column.minX, bible.maxX - 1, "a tile he arranged stays")
    }

    /// Codex's E3 review, round 1: layouts keep the column's commentaries put away, and every column
    /// tile as it was; a link changed behind the Bible leaves the Bible in front; saving a layout keeps
    /// the active tile; the `beside` op's tilings move the tiles.
    func testLayoutsKeepTheColumnPutAwayAndEachTileAsItWas() throws {
        let model = makeModel()
        // Put away: Calvin, unlinked, is what ⌥⌘C would bring back, and the layout keeps it.
        model.openBesideTab("calvin")
        model.setBesideLink("calvin", false)
        model.besideOpen = false
        let away = model.currentSetup
        XCTAssertFalse(away.besideOpen)
        XCTAssertEqual(away.tabs, ["calvin"])
        XCTAssertEqual(away.unlinked, ["calvin"])
        model.openBesideTab("barnes")
        model.use(away)
        XCTAssertFalse(model.besideOpen, "a layout with the column put away opens none")
        model.besideOpen = true
        XCTAssertEqual(model.besideTabs.ids, ["calvin"], "⌥⌘C brings the layout's back")
        XCTAssertEqual(model.besideUnlinked, ["calvin"])

        // Three tiles of the column's things, each its own: saved and used, each its own again.
        model.openBesideTab("barnes", split: true)
        model.openBesideTab("every-work")
        let everyWork = TabPage.column("every-work").id
        let barnesTile = try XCTUnwrap(model.tiles.tile(holding: TabPage.column("barnes").id)?.id)
        _ = model.tiles.split(everyWork, beside: barnesTile, edge: .right)
        func tilesOf(_ ids: [String]) -> Set<String> { Set(ids.compactMap { model.tiles.tile(holding: TabPage.column($0).id)?.id }) }
        XCTAssertEqual(tilesOf(["calvin", "barnes", "every-work"]).count, 3)
        model.tiles.select(Tiles.Tab.bible)
        let three = model.currentSetup
        XCTAssertEqual(three.tiles?.active, model.tiles.active, "saving a layout keeps the active tile")
        XCTAssertEqual(three.tiles?.allTabs.filter(AppModel.isColumnPlace).count, 3)
        model.besideOpen = false
        model.use(three)
        XCTAssertEqual(tilesOf(["calvin", "barnes", "every-work"]).count, 3, "each in its own tile again")
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.bible)

        // A link changed on a tab behind the Bible leaves the Bible in front.
        let bibleTile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        model.tiles.move(TabPage.column("calvin").id, to: bibleTile)
        model.tiles.select(Tiles.Tab.bible)
        model.setBesideLink("calvin", true)
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.front, Tiles.Tab.bible)
        XCTAssertTrue(model.isBesideLinked("calvin"))

        // The op's tilings move the tiles: one below the Bible, then beside it.
        XCTAssertTrue(model.tile(.below))
        XCTAssertEqual(model.tiling, .below)
        XCTAssertTrue(model.tile(.beside))
        XCTAssertEqual(model.tiling, .beside)
    }

    /// Codex's E3 review, round 2: a layout puts each column tab back where it stood (beside his own
    /// tabs, in its order, in front only if it was); an explicit open brings a tab out from behind
    /// the Bible; the op's tilings move a commentary out of a tile it shares with Notes; the device's
    /// old column books come into tiles with their links.
    func testLayoutsPutEachColumnTabBackWhereItStood() throws {
        let model = makeModel()
        let bibleTile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        // Calvin behind the Bible in its tile; Barnes, Every work and Gill in another, Barnes in front.
        model.openBesideTab("calvin")
        model.tiles.move(TabPage.column("calvin").id, to: bibleTile)
        model.tiles.select(Tiles.Tab.bible)
        model.openBesideTab("barnes")
        model.openBesideTab("every-work")
        model.openBesideTab("gill")
        let other = try XCTUnwrap(model.tiles.tile(holding: TabPage.column("barnes").id)?.id)
        for id in ["every-work", "gill"] where model.tiles.tile(holding: TabPage.column(id).id)?.id != other {
            model.tiles.move(TabPage.column(id).id, to: other)
        }
        model.revealColumnTab("barnes")
        model.tiles.select(Tiles.Tab.bible)
        let strips = model.tiles.tiles.map(\.tabs)
        let fronts = model.tiles.tiles.map(\.front)
        let layout = model.currentSetup
        model.besideOpen = false
        model.use(layout)
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), strips, "every tab back in its tile and order")
        XCTAssertEqual(model.tiles.tiles.map(\.front), fronts, "the Bible still in front of its tile, Barnes of his")
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.bible)

        // + › Commentary on the Bible's tile with Calvin behind it: Calvin comes forward.
        model.openBesideTab("calvin")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.front, TabPage.column("calvin").id)

        // A commentary sharing a tile with Notes: tile: below moves the commentaries out and below.
        let notes = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study)?.id)
        for id in model.columnTabIDs { model.tiles.move(TabPage.column(id).id, to: notes) }
        XCTAssertTrue(model.tile(.below))
        XCTAssertEqual(model.tiling, .below)
        XCTAssertNotEqual(model.tiles.tile(holding: TabPage.column("calvin").id)?.id, model.tiles.tile(holding: Tiles.Tab.study)?.id)
    }

    /// Codex's E3 review, round 3: a layout's tabs past its places keep their order; `tile: below`
    /// is judged by the commentary's tile, not his handwriting's.
    func testExtraLayoutTabsKeepTheirOrderAndBelowIsTheCommentarys() throws {
        let model = makeModel()
        model.openBesideTab("calvin")
        var layout = model.currentSetup
        layout.tabs = ["calvin", "barnes", "gill"]
        layout.beside = ["calvin"]
        model.besideOpen = false
        model.use(layout)
        let tile = try XCTUnwrap(model.tiles.tile(holding: TabPage.column("calvin").id))
        XCTAssertEqual(tile.tabs.compactMap(AppModel.columnID), ["calvin", "barnes", "gill"])
        XCTAssertEqual(tile.front, TabPage.column("calvin").id)
        // His handwriting in a tile left of the Bible, with Notes; Calvin's below the Bible.
        model.readHandwriting(note: "n1", index: 0)
        let notes = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study)?.id)
        model.tiles.move(TabPage.column("handwriting:n1#0").id, to: notes)
        XCTAssertTrue(model.tile(.below))
        XCTAssertEqual(model.tiling, .below)
    }

    func testThisDevicesOldColumnBooksComeIntoTilesWithTheirLinks() {
        let model = makeModel()
        let id = Reading.BookID(kind: .commentary, id: "darby-made-up")
        model.columnTabs = BesideTabs(tabs: [.init(id: "book:" + id.resource, linked: false), .init(id: "calvin")], shown: ["calvin"])
        model.moveBesideBooksIntoTiles()
        XCTAssertFalse(model.columnTabs.ids.contains { $0.hasPrefix("book:") }, "out of the stored column")
        XCTAssertEqual(model.columnTabs.ids, ["calvin"])
        if model.shelf.info(id) != nil {
            XCTAssertEqual(model.openBooks.first { $0.book == id }?.linked, false, "its link kept")
        }
    }

    /// The column as this device had it before tabs comes over once, never again.
    func testThisDevicesColumnComesIntoTheTilesOnce() {
        let model = makeModel()
        let store = UserDefaults(suiteName: "wol-brought-\(UUID().uuidString)")!
        model.columnTabs = BesideTabs(tabs: [.init(id: "calvin"), .init(id: "barnes", linked: false)], shown: ["calvin"])
        model.columnOpen = true
        model.bringColumnIntoTilesOnce(store)
        XCTAssertEqual(Set(model.besideTabs.ids), ["calvin", "barnes"])
        XCTAssertEqual(model.besideUnlinked, ["barnes"])
        for id in model.besideTabs.ids { model.closeBesideTab(id) }
        model.bringColumnIntoTilesOnce(store)
        XCTAssertTrue(model.besideTabs.isEmpty, "closed tabs stay closed")
    }

    // MARK: Claude's ops

    func run(_ ops: [[String: Any]], _ model: AppModel, dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "beside tabs", "dryRun": dryRun, "ops": ops],
                      name: "test", model: model)
    }

    func testBesideOps() {
        let model = makeModel()
        XCTAssertEqual(run([["op": "beside", "tab": "john-calvin"]], model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertFalse(model.besideTabs.contains("john-calvin"), "a dry run changes nothing")
        let report = run([["op": "beside", "tab": "john-calvin"], ["op": "beside", "tab": "barnes", "split": true],
                          ["op": "beside", "tab": "barnes", "linked": false]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did", "did"], "\(report.problems)")
        XCTAssertEqual(model.besideColumns, ["john-calvin", "barnes"])
        XCTAssertEqual(model.besideUnlinked, ["barnes"])
        XCTAssertEqual(run([["op": "beside", "tab": "john-calvin"], ["op": "beside", "tab": "barnes", "linked": false]], model).outcomes.map(\.status),
                       ["skip", "skip"], "so already")
        XCTAssertEqual(run([["op": "beside", "tile": "bible"]], model).outcomes.map(\.status), ["did"])
        XCTAssertFalse(model.besideOpen)
        XCTAssertEqual(run([["op": "beside", "tile": "below"]], model).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.besideBelow)
        XCTAssertEqual(run([["op": "beside", "tab": "john-calvin", "close": true]], model).outcomes.map(\.status), ["did"])
        XCTAssertFalse(model.besideTabs.contains("john-calvin"))
        XCTAssertEqual(run([["op": "beside", "tab": "john-calvin", "close": true]], model).outcomes.map(\.status), ["skip"])
        let bad = run([["op": "beside", "tile": "four"], ["op": "beside"], ["op": "beside", "tab": "outline:x", "linked": true]], model)
        XCTAssertEqual(bad.problems.count, 3, "\(bad.problems)")
    }

    /// Claude opens Your works, verse by verse, as it opens Every work (lane Verse by verse), named
    /// as the strip names it; the usual commentary never becomes it.
    func testBesideOpOpensVerseByVerse() {
        let model = makeModel()
        let report = run([["op": "beside", "tab": "verse-by-verse"]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did"], "\(report.problems)")
        XCTAssertTrue(model.besideTabs.contains(VerseByVerse.columnID))
        XCTAssertEqual(model.besideTabTitle(VerseByVerse.columnID), "Verse by verse")
        XCTAssertEqual(model.besideName(VerseByVerse.columnID), "Verse by verse")
        XCTAssertEqual(TabPage.column(VerseByVerse.columnID).symbol, "list.bullet.indent")
        let saved = AppModel.viewDefaults.object(forKey: "nativeCommentary")
        AppModel.viewDefaults.set(VerseByVerse.columnID, forKey: "nativeCommentary")
        XCTAssertEqual(AppModel.usualCommentary, "matthew-henry")
        if let saved { AppModel.viewDefaults.set(saved, forKey: "nativeCommentary") } else { AppModel.viewDefaults.removeObject(forKey: "nativeCommentary") }
    }

    func testArrangementOpKeepsTabsAndLinks() throws {
        let model = makeModel()
        let report = run([["op": "arrangement", "name": "Romans desk", "tabs": ["matthew-henry", "john-calvin", "every-work"],
                           "beside": ["john-calvin", "every-work"], "unlinked": ["john-calvin"], "below": false],
                          ["op": "open", "arrangement": "Romans desk"]], model)
        XCTAssertEqual(report.outcomes.map(\.status), ["did", "did"], "\(report.problems)")
        let saved = try XCTUnwrap(model.actions.arrangement(named: "romans desk")).setup
        XCTAssertEqual(saved.tabs, ["matthew-henry", "john-calvin", "every-work"])
        XCTAssertEqual(saved.beside, ["john-calvin", "every-work"])
        XCTAssertEqual(saved.unlinked, ["john-calvin"])
        XCTAssertFalse(saved.follow)
        XCTAssertTrue(saved.besideOpen)
        XCTAssertEqual(model.besideTabs.ids, ["matthew-henry", "john-calvin", "every-work"])
        XCTAssertEqual(model.besideColumns, ["john-calvin", "every-work"])
        XCTAssertEqual(model.besideUnlinked, ["john-calvin"])
        // Tabs only: the first shows. Unlinked must be one of them.
        XCTAssertEqual(run([["op": "arrangement", "name": "Just tabs", "tabs": ["barnes", "john-gill"]]], model).outcomes.map(\.status), ["did"])
        XCTAssertEqual(model.actions.arrangement(named: "Just tabs")?.setup.beside, ["barnes"])
        XCTAssertEqual(run([["op": "arrangement", "name": "Just tabs", "unlinked": ["nope"]]], model).problems.count, 1)
    }

    // MARK: Lane old-findings

    func twoTiles(_ shares: [Double], right: String = Tiles.Tab.study) -> (tiles: Tiles, bible: String, right: String) {
        let bible = Tiles.Tile(tabs: [Tiles.Tab.bible]), beside = Tiles.Tile(tabs: [right])
        return (Tiles(root: .split(.columns, [.leaf(bible), .leaf(beside)], shares), active: bible.id), bible.id, beside.id)
    }

    /// Show in a Tab in a window too narrow for a third tile (Bible | Notes in 940 points: the three
    /// need 1,022): a new tile at the Bible's right folded the Bible, the word and Notes into one
    /// strip, the word's tab behind the Bible's. By decision 130's rule it opens as a tab in the tile
    /// already beside the Bible; and while its tile is folded away a tapped word keeps its card.
    func testTheWordsTabOpensInTheTileBesideTheBibleWhereANewTileWouldFold() throws {
        let model = makeModel()
        let (tiles, bible, notes) = twoTiles([0.6, 0.4])
        model.tiles = tiles
        model.tilesRoom = CGSize(width: 940, height: 700)
        XCTAssertFalse(model.wordTabShows)
        XCTAssertNil(model.wordTabRefusal, "there's a place for it: Show in a Tab is on")
        XCTAssertTrue(model.openWordTab())
        let shown = model.tiles.shown(in: model.tilesRoom)
        XCTAssertEqual(shown.tiles.map(\.id), [bible, notes], "the Bible's tile and Notes' still stand side by side")
        XCTAssertEqual(shown.tile(holding: Tiles.Tab.study)?.id, notes, "Notes keeps its own tile")
        XCTAssertEqual(shown.tile(holding: Tiles.Tab.bible)?.front, Tiles.Tab.bible, "the Bible still in front of its tile")
        XCTAssertTrue(shown.fronts.contains(TabPage.word.id), "the word's tab is in front of a tile that shows")
        XCTAssertEqual(model.tiles.tile(holding: TabPage.word.id)?.id, notes)
        XCTAssertEqual(model.tiles.active, bible, "the Bible keeps the keys")
        XCTAssertTrue(model.wordTabShows, "a tapped word goes to its tab")
        // Asked again (each tap): nothing moves.
        let placed = model.tiles
        XCTAssertTrue(model.openWordTab())
        XCTAssertEqual(model.tiles, placed)

        // With room for a third tile it's still a tile of its own at the Bible's right.
        let wide = makeModel()
        wide.tiles = twoTiles([0.6, 0.4]).tiles
        wide.tilesRoom = CGSize(width: 1300, height: 700)
        XCTAssertTrue(wide.openWordTab())
        XCTAssertEqual(wide.tiles.tiles.count, 3)
        XCTAssertEqual(wide.tiles.shown(in: wide.tilesRoom).tiles.count, 3)
        XCTAssertEqual(wide.tiles.tile(holding: TabPage.word.id)?.tabs, [TabPage.word.id])
        XCTAssertTrue(wide.wordTabShows)
        // The window made narrow: its tile folds behind the Bible's, and a tapped word keeps its
        // card (the reader asks `wordTabShows`); Show in a Tab moves the tab to where it shows.
        wide.tilesRoom = CGSize(width: 940, height: 700)
        XCTAssertEqual(wide.tiles.shown(in: wide.tilesRoom).tiles.count, 1, "folded for room")
        XCTAssertFalse(wide.wordTabShows)
        XCTAssertTrue(wide.wordTabOpen)
        XCTAssertNil(wide.wordTabRefusal)
        XCTAssertTrue(wide.openWordTab())
        let moved = wide.tiles.shown(in: wide.tilesRoom)
        XCTAssertEqual(moved.tiles.count, 2, "the Bible's tile and Notes' again")
        XCTAssertEqual(moved.tile(holding: Tiles.Tab.study)?.front, TabPage.word.id, "the word's tab in the tile beside the Bible")
        XCTAssertTrue(wide.wordTabShows)
    }

    /// The same narrow window with a sermon's writing in the tile beside the Bible: the word's tab
    /// never goes in front of it (it would park the drawing box), so the card stays and Show in a Tab
    /// is off, saying why.
    func testTheWordKeepsItsCardBesideASermonsWritingInANarrowWindow() throws {
        let model = makeModel()
        let sermon = TabPage.sermonScroll("sermon-1").id
        let (tiles, _, right) = twoTiles([0.45, 0.55], right: sermon)
        model.tiles = tiles
        model.tilesRoom = CGSize(width: 1100, height: 700)
        XCTAssertEqual(model.tiles.shown(in: model.tilesRoom).tiles.count, 2, "the Bible and the sermon's writing side by side")
        XCTAssertEqual(model.passageTile, right)
        XCTAssertEqual(model.wordTabRefusal, "Not enough room for another tile side by side: widen the window")
        XCTAssertFalse(model.openWordTab())
        XCTAssertEqual(model.tiles, tiles, "nothing moved")
        XCTAssertFalse(model.wordTabOpen)
        XCTAssertFalse(model.wordTabShows, "a tapped word shows its card")
        // A compact window shows one tile: no tab to show the word in.
        model.tilesSingle = true
        XCTAssertEqual(model.wordTabRefusal, "Not enough room for another tile: widen the window")
        XCTAssertFalse(model.openWordTab())
        model.tilesSingle = false
        // A word's tab he put behind the sermon's writing himself stays behind it.
        model.tiles.open(TabPage.word.id, in: right, front: false)
        XCTAssertFalse(model.wordTabShows)
        XCTAssertFalse(model.openWordTab())
        XCTAssertEqual(model.tiles.tile(holding: sermon)?.front, sermon, "the sermon's writing stays in front")
    }

    /// ⌥⌘C off and on brings the commentary's tile back at the size it left at (it came back at half
    /// the Bible's tile, wherever the line between them had been dragged), unless a line was dragged
    /// while it was away; and its size is kept with the window's tabs through a relaunch.
    func testTheCommentarysTileComesBackAtTheSizeItLeftAt() throws {
        func assertShares(_ model: AppModel, _ wanted: [Double], _ why: String, line: UInt = #line) {
            let shares = model.tiles.root.shares ?? []
            XCTAssertEqual(shares.count, wanted.count, why, line: line)
            for (have, want) in zip(shares, wanted) { XCTAssertEqual(have, want, accuracy: 0.001, why, line: line) }
        }
        let model = makeModel()
        model.besideOpen = true
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible], [TabPage.column("matthew-henry").id], [Tiles.Tab.study]])
        model.tiles.resize(path: [], shares: [0.42, 0.33, 0.25])
        model.besideOpen = false
        assertShares(model, [0.75, 0.25], "its room went to the Bible's tile")
        XCTAssertNotNil(model.columnRoom)
        model.besideOpen = true
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible], [TabPage.column("matthew-henry").id], [Tiles.Tab.study]])
        assertShares(model, [0.42, 0.33, 0.25], "each tile as wide as it was")
        XCTAssertNil(model.columnRoom, "used once")
        // A line dragged while it was away: those sizes are his.
        model.besideOpen = false
        model.tiles.resize(path: [], shares: [0.6, 0.4])
        model.besideOpen = true
        assertShares(model, [0.3, 0.3, 0.4], "no sizes restored over a line he dragged")
        // Its tile shared with his handwriting: not the commentary's alone, nothing kept.
        model.readHandwriting(note: "n1", index: 0)
        model.besideOpen = false
        XCTAssertNil(model.columnRoom)
        model.closeHandwriting()
        // Kept beside the window's saved tiles, never in them: a relaunch brings it back too.
        model.besideOpen = true
        model.tiles.resize(path: [], shares: [0.42, 0.33, 0.25])
        model.besideOpen = false
        let kept = try XCTUnwrap(model.columnRoom)
        XCTAssertEqual(UserDefaults.standard.data(forKey: "readingTabs.columnRoom").flatMap { try? JSONDecoder().decode(Tiles.KeptRoom.self, from: $0) }, kept)
        let savedTiles = String(data: try XCTUnwrap(UserDefaults.standard.data(forKey: "readingTabs.tiles")), encoding: .utf8) ?? ""
        XCTAssertFalse(savedTiles.contains("without"), "the window's tiles hold none of it")
        XCTAssertNil(model.currentSetup.tiles.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }?.range(of: "without"),
                     "nor does a layout saved now")
        let again = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        again.location = .init(book: "Example", chapter: 1)
        again.restoreTabs()
        XCTAssertEqual(again.columnRoom, kept)
        again.besideOpen = true
        assertShares(again, [0.42, 0.33, 0.25], "after a relaunch too")
    }

    /// The window's tiles and a layout's setup exactly as main (0.156.1) writes them still read, and
    /// this build writes no key they didn't have: what Undo Close Tab and ⌥⌘C keep of a tile's size
    /// (`Tiles.KeptRoom`) is never a field of `Tiles`, which layouts sync and export.
    func testTilesAndASetupAsMainWritesThemStillDecode() throws {
        let tilesJSON = #"{"active":"tile-1a2b3c4d","lastReading":"tile-1a2b3c4d","root":{"axis":"columns","children":[{"tile":{"front":"bible","id":"tile-1a2b3c4d","recent":["bible"],"tabs":["bible","bible:NIV"]}},{"axis":"rows","children":[{"tile":{"front":"page:column\/matthew-henry","id":"tile-5e6f7a8b","recent":["page:column\/matthew-henry"],"tabs":["page:column\/matthew-henry"]}},{"tile":{"front":"page:word","id":"tile-9c0d1e2f","recent":["page:word"],"tabs":["page:word"]}}],"shares":[0.7,0.3]},{"tile":{"front":"study","id":"tile-3a4b5c6d","recent":["study"],"tabs":["study"]}}],"shares":[0.42,0.33,0.25]}}"#
        let tiles = try JSONDecoder().decode(Tiles.self, from: Data(tilesJSON.utf8))
        XCTAssertEqual(tiles.tiles.map(\.id), ["tile-1a2b3c4d", "tile-5e6f7a8b", "tile-9c0d1e2f", "tile-3a4b5c6d"])
        XCTAssertEqual(tiles.tiles.map(\.tabs), [["bible", "bible:NIV"], ["page:column/matthew-henry"], ["page:word"], ["study"]])
        XCTAssertEqual(tiles.active, "tile-1a2b3c4d")
        XCTAssertEqual(tiles.lastReading, "tile-1a2b3c4d")
        XCTAssertTrue(Tiles.sameShares(tiles.allShares, [[0.42, 0.33, 0.25], [0.7, 0.3]]), "\(tiles.allShares)")
        // Written again: the same keys at every level, no more.
        func keys(_ value: Any, into found: inout Set<String>) {
            if let object = value as? [String: Any] {
                for (key, inner) in object { found.insert(key); keys(inner, into: &found) }
            } else if let list = value as? [Any] {
                for inner in list { keys(inner, into: &found) }
            }
        }
        var written = Set<String>()
        keys(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(tiles)), into: &written)
        XCTAssertEqual(written, ["active", "lastReading", "root", "axis", "children", "shares", "tile", "front", "id", "recent", "tabs"])
        let again = try JSONDecoder().decode(Tiles.self, from: try JSONEncoder().encode(tiles))
        XCTAssertEqual(again.standing(), tiles.standing())
        XCTAssertEqual(again.signature, tiles.signature)
        XCTAssertTrue(Tiles.sameShares(again.allShares, tiles.allShares))

        let setupJSON = #"{"beside":["matthew-henry"],"besideOpen":true,"bible":"","books":[],"follow":true,"interlinear":false,"parallel":"","tabs":["matthew-henry"],"unlinked":[],"tiles":"# + tilesJSON + "}"
        let setup = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(setupJSON.utf8))
        XCTAssertEqual(setup.tiles, tiles)
        XCTAssertEqual(setup.tabs, ["matthew-henry"])
        var setupKeys = Set<String>()
        keys(try JSONSerialization.jsonObject(with: Data(StudyArrangement.json(setup).utf8)), into: &setupKeys)
        XCTAssertEqual(setupKeys, written.union(["beside", "besideOpen", "bible", "books", "follow", "interlinear", "parallel", "tabs", "unlinked", "tiles"]))
        let back = try JSONDecoder().decode(StudyArrangement.Setup.self, from: Data(StudyArrangement.json(setup).utf8))
        XCTAssertTrue(back.sameStudy(as: setup))
        XCTAssertEqual(back.tiles?.standing(), tiles.standing())
    }
}
