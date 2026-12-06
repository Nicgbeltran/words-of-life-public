import SQLite3
import XCTest

/// A leaf he writes on is its own tab (lane leaf-tabs; the author, 2026-12-05: "leaves should act like
/// independent tabs, just like sermons do right now"). On the iPad, in the optimized build with its 1 MB
/// stack, on scratch studies: Write by hand opens the page in a tab with the app around it and the box's
/// tools; the tab goes behind and comes back with its ink where it was; a second page parks the first and
/// each tab keeps its own page; the tab's Close Tab is Done; a relaunch brings the tab back. The box's
/// state is read from WOL_DRAWING_DUMP and a save from the study's own file: writing is checked by where
/// the ink is, never by a count alone.
final class LeafTabsUITests: XCTestCase {
    private var usedWindowing = false

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        if usedWindowing { _ = SermonScrollWindow.multitasking("fullScreenApps") }
        super.tearDown()
    }

    private func guardGate() throws {
        guard ReleaseGate.isOn("WOL_LEAF_TABS") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_LEAF_TABS=1") }
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("The iPhone's page is its full screen, as before") }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
    }

    /// A scratch study with Romans 8:28 selected, in a full-screen window or a real narrow one.
    private func launch(window: String = "1376x1032") throws -> (app: XCUIApplication, dump: URL, store: String) {
        let dimensions = window.split(separator: "x").compactMap { Double($0) }
        let size = CGSize(width: dimensions[0], height: dimensions[1])
        if size.width < 1000 {
            usedWindowing = true
            _ = SermonScrollWindow.multitasking("windowedApps")
        } else {
            _ = SermonScrollWindow.multitasking("fullScreenApps")
        }
        let result = try SermonBoxJourney.launch(demo: "wait,select=28")
        if size.width < 1000 {
            SermonScrollWindow.resize(result.0, to: size)
            XCTAssertLessThan(result.0.windows.firstMatch.frame.width, 800, "The real iPad window never narrowed")
        }
        return result
    }

    private func leafTabs(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.page:leaf/'"))
    }

    /// The tabs' identifiers, in the order the strips have them.
    private func leafTabIDs(_ app: XCUIApplication) -> [String] {
        Array(Set(leafTabs(app).allElementsBoundByIndex.map(\.identifier))).sorted()
    }

    private func tab(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// Write by hand on the selection, whether or not a page is already open (`OrdinaryHandwriting.open`
    /// stops at an open box).
    private func writeByHand(_ app: XCUIApplication) {
        let write = app.buttons["Write by hand"], more = app.buttons["selection-more"]
        let end = Date().addingTimeInterval(60)
        while !write.exists, !more.exists, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        if !write.waitForExistence(timeout: 1) { more.tap() }
        XCTAssertTrue(write.waitForExistence(timeout: 10), "no Write by hand for the selection"); write.tap()
    }

    /// A finger's stroke on the open page, `down` points below the box's head.
    private func write(_ app: XCUIApplication, down: CGFloat) {
        let head = app.descendants(matching: .any)["drawingReference"]
        XCTAssertTrue(head.waitForExistence(timeout: 10), "the drawing box's head")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = head.frame.minX + 40, y = head.frame.maxY + down
        origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x + 200, dy: y + 14)))
    }

    private func leaf(_ dump: URL) -> String { SermonBoxJourney.json(dump)["leafUID"] as? String ?? "" }
    private func request(_ dump: URL) -> String { SermonBoxJourney.json(dump)["request"] as? String ?? "" }

    /// The writing kept for a leaf in the study's own file, read-only: a save is only a save when it's there.
    private func pieces(_ store: String, leaf: String) -> Int {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2((store as NSString).appendingPathComponent("Study.store"), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return -1 }
        sqlite3_busy_timeout(db, 2000)
        var row: OpaquePointer?
        defer { sqlite3_finalize(row) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM ZWRITINGPIECE WHERE ZPLACEKIND = 'leaf' AND ZPLACEUID = ?", -1, &row, nil) == SQLITE_OK else { return -1 }
        sqlite3_bind_text(row, 1, (leaf as NSString).utf8String, -1, nil)
        return sqlite3_step(row) == SQLITE_ROW ? Int(sqlite3_column_int(row, 0)) : -1
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// The + of the strip a tab is in: the nearest one at its right on its row.
    private func newTabButton(_ app: XCUIApplication, besideTab element: XCUIElement) -> XCUIElement? {
        let row = element.frame
        return app.buttons.matching(identifier: "tabs.new").allElementsBoundByIndex
            .filter { abs($0.frame.midY - row.midY) < 30 && $0.frame.minX >= row.minX }
            .min { $0.frame.minX < $1.frame.minX }
    }

    // MARK: Tests

    /// Write by hand opens the page in a tab of its own with the app around it, the box's tools in it, and
    /// Done closes the tab. Wide and narrow, turned and upright.
    func testWriteByHandOpensThePageInATabOfItsOwn() throws {
        try guardGate()
        for (window, turned) in [("1376x1032", true), ("1032x1376", false), ("700x1300", false), ("700x1000", true)] {
            XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
            let (app, _, _) = try launch(window: window)
            defer { app.terminate() }
            OrdinaryHandwriting.open(app)
            let done = app.buttons["saveAndClose"]
            XCTAssertEqual(leafTabs(app).count, 1, "the page has its tab at " + window)
            XCTAssertTrue(app.buttons["tab.bible"].exists, "the Bible's tab is still there at " + window)
            XCTAssertTrue(app.buttons["tabs.sidebar"].exists, "the app is around the page, not under it, at " + window)
            XCTAssertEqual(app.buttons.matching(identifier: "saveAndClose").count, 1, "one box, not two canvases")
            XCTAssertTrue(done.isHittable, "Done at " + window)
            let head = app.descendants(matching: .any)["drawingReference"]
            XCTAssertTrue(head.waitForExistence(timeout: 5), "the box's head at " + window)
            let shown = app.windows.firstMatch.frame
            XCTAssertGreaterThanOrEqual(done.frame.minX, shown.minX); XCTAssertLessThanOrEqual(done.frame.maxX, shown.maxX + 1)
            // Every tool of the box: its toolbar's own, or under More where the box is narrow.
            let lasso = app.buttons["Lasso (select to move, resize, turn or recolour)"], more = app.buttons["drawingMore"]
            XCTAssertTrue(lasso.waitForExistence(timeout: 5) || more.exists, "the box's tools at " + window)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            shot("the page in its tab at " + window)
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 15), "Done closes the box at " + window)
            XCTAssertTrue(leafTabs(app).firstMatch.waitForNonExistence(timeout: 10), "Done closes the tab at " + window)
            XCTAssertTrue(app.buttons["tab.bible"].exists, "the Bible is still there after Done at " + window)
        }
    }

    /// The tab goes behind another tab: its page is saved and the box parks. It comes back with its ink
    /// where it was, goes on taking writing, and Done closes it.
    func testTheTabGoesBehindAndComesBackWithItsInk() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump, store) = try launch()
        defer { app.terminate() }
        OrdinaryHandwriting.open(app)
        let done = app.buttons["saveAndClose"]
        write(app, down: 280)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let bounds = SermonBoxJourney.inkBounds(dump), uid = leaf(dump)
        XCTAssertEqual(bounds.count, 4); XCTAssertGreaterThan(bounds[2] - bounds[0], 100, "the stroke lost its width")
        XCTAssertFalse(uid.isEmpty, "the dump names no leaf")
        let id = try XCUnwrapID(leafTabIDs(app).first)
        let mine = tab(app, id)

        // At once, before the pause's save: going behind saves it.
        let plus = try XCTUnwrap(newTabButton(app, besideTab: mine), "no + in the page's strip")
        plus.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15), "the box is behind")
        XCTAssertTrue(mine.exists, "the tab stays")
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { self.pieces(store, leaf: uid) >= 1 }
        let kept = pieces(store, leaf: uid)
        shot("the page's tab behind the Library")

        mine.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "the box came back with its tab")
        SermonBoxJourney.wait("the stroke back") { SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), bounds)
        XCTAssertEqual(leaf(dump), uid, "the same leaf")
        write(app, down: 420)
        SermonBoxJourney.wait("a second stroke") { SermonBoxJourney.strokes(dump) == 2 }
        let both = SermonBoxJourney.inkBounds(dump)
        XCTAssertEqual(both[1], bounds[1], accuracy: 1, "the first stroke stayed where it was")
        XCTAssertGreaterThan(both[3], bounds[3] + 50, "the second is below it")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        XCTAssertTrue(mine.waitForNonExistence(timeout: 10), "Done closes the tab")
        XCTAssertGreaterThan(pieces(store, leaf: uid), kept, "the second stroke is in the study")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// A second page opened while the first is being written: the first parks, saved, its tab left where it
    /// was, and each tab opens its own page with its own ink. When the second is done the first, in front
    /// again, opens by itself.
    func testASecondPageParksTheFirstAndEachTabKeepsItsOwnPage() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump, store) = try launch()
        defer { app.terminate() }
        OrdinaryHandwriting.open(app)
        let done = app.buttons["saveAndClose"]
        write(app, down: 280)
        SermonBoxJourney.wait("the first page's stroke") { SermonBoxJourney.strokes(dump) == 1 }
        let firstInk = SermonBoxJourney.inkBounds(dump), firstLeaf = leaf(dump), firstRequest = request(dump)
        let firstID = try XCUnwrapID(leafTabIDs(app).first)

        // Write by hand again, with the first page open beside the Bible.
        writeByHand(app)
        SermonBoxJourney.wait("the second page", timeout: 20) { !self.leaf(dump).isEmpty && self.leaf(dump) != firstLeaf }
        let secondLeaf = leaf(dump)
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        XCTAssertEqual(leafTabIDs(app).count, 2, "each page has its tab")
        XCTAssertEqual(app.buttons.matching(identifier: "saveAndClose").count, 1, "one box live")
        XCTAssertGreaterThanOrEqual(pieces(store, leaf: firstLeaf), 1, "the first page was saved as it parked")
        let secondID = try XCUnwrapID(leafTabIDs(app).first { $0 != firstID })
        write(app, down: 440)
        SermonBoxJourney.wait("the second page's stroke") { SermonBoxJourney.strokes(dump) == 1 && self.leaf(dump) == secondLeaf }
        let secondInk = SermonBoxJourney.inkBounds(dump)
        XCTAssertGreaterThan(secondInk[1], firstInk[1] + 50, "the test's premise: the two pages' ink is in different places")
        shot("two pages, each in its tab")

        // The first tab: its own page, its ink where it was. The second parks, saved.
        tab(app, firstID).tap()
        SermonBoxJourney.wait("the first page back", timeout: 20) { self.leaf(dump) == firstLeaf && SermonBoxJourney.strokes(dump) == 1 }
        XCTAssertNotEqual(request(dump), firstRequest, "the test's premise: the box was opened again, not left open")
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), firstInk)
        SermonBoxJourney.wait("the second page in the study", timeout: 20) { self.pieces(store, leaf: secondLeaf) >= 1 }
        XCTAssertEqual(app.buttons.matching(identifier: "saveAndClose").count, 1, "one box live")

        // And the second again.
        tab(app, secondID).tap()
        SermonBoxJourney.wait("the second page back", timeout: 20) { self.leaf(dump) == secondLeaf && SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), secondInk)

        // Done on the second: its tab goes; the first is in front again and opens by itself.
        XCTAssertTrue(done.waitForExistence(timeout: 10)); done.tap()
        XCTAssertTrue(tab(app, secondID).waitForNonExistence(timeout: 15), "Done closes its tab")
        XCTAssertTrue(tab(app, firstID).exists, "and leaves the other page's")
        SermonBoxJourney.wait("the first page open again", timeout: 25) { self.leaf(dump) == firstLeaf && SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), firstInk)
        XCTAssertTrue(done.waitForExistence(timeout: 10)); done.tap()
        XCTAssertTrue(leafTabs(app).firstMatch.waitForNonExistence(timeout: 15), "no page's tab left")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// In a narrow window the page is a tab in the one tile showing: the Bible's tab parks it, saved, and
    /// its tab brings it back.
    func testInANarrowWindowTheBiblesTabParksThePage() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .portrait
        let (app, dump, store) = try launch(window: "700x1300")
        defer { app.terminate() }
        OrdinaryHandwriting.open(app)
        let done = app.buttons["saveAndClose"]
        write(app, down: 280)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let bounds = SermonBoxJourney.inkBounds(dump), uid = leaf(dump)
        let id = try XCUnwrapID(leafTabIDs(app).first)
        let bible = app.buttons["tab.bible"]
        XCTAssertTrue(bible.isHittable, "the Bible's tab is in the page's strip")
        bible.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15), "the page is behind the Bible")
        XCTAssertTrue(tab(app, id).exists, "its tab stays")
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { self.pieces(store, leaf: uid) >= 1 }
        tab(app, id).tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "the page came back with its tab")
        SermonBoxJourney.wait("the stroke back") { SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), bounds)
        shot("the page back in a narrow window")
    }

    /// The tab's own Close Tab on a page being written is Done: the page is saved, then the tab goes.
    func testCloseTabOnALivePageIsDone() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump, store) = try launch()
        defer { app.terminate() }
        OrdinaryHandwriting.open(app)
        let done = app.buttons["saveAndClose"]
        write(app, down: 280)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let uid = leaf(dump)
        let id = try XCUnwrapID(leafTabIDs(app).first)
        let mine = tab(app, id)
        var closed = false
        for _ in 0..<3 where !closed {
            mine.press(forDuration: 1.0)
            let close = app.buttons["Close Tab"].firstMatch
            if close.waitForExistence(timeout: 4) { close.tap(); closed = true }
        }
        XCTAssertTrue(closed, "no Close Tab in the page's tab menu")
        XCTAssertTrue(done.waitForNonExistence(timeout: 15), "the box closed")
        XCTAssertTrue(mine.waitForNonExistence(timeout: 10), "and its tab")
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { self.pieces(store, leaf: uid) >= 1 }
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// The tab and its ink come back after a relaunch. On the app's own study in this simulator: a scratch
    /// store's copy keeps no tabs (`keepsViewSettings`).
    func testARelaunchKeepsTheTab() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        _ = SermonScrollWindow.multitasking("fullScreenApps")
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let dump = URL(fileURLWithPath: store).appendingPathComponent("leaf-tabs-own-dump.json")
        func launchOwn(demo: String?) -> XCUIApplication {
            try? FileManager.default.removeItem(at: dump)
            let app = XCUIApplication()
            app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
            app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
            app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
            app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
            if let demo { app.launchEnvironment["WOL_DEMO"] = demo }
            app.launchArguments = ["-besideOpen", "NO", "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple"]
            app.launch(); return app
        }
        // The study's Scripture first (its first launch reads it in), so the selection has a chapter.
        let first = launchOwn(demo: nil)
        XCTAssertTrue(first.buttons["tab.bible"].waitForExistence(timeout: 60))
        var button = first.buttons["sermonButton"]
        if !button.waitForExistence(timeout: 240) { button = first.descendants(matching: .any)["reader.more"] }
        XCTAssertTrue(button.waitForExistence(timeout: 30), "the study never had its Bible")
        first.terminate()

        let app = launchOwn(demo: "wait,select=28")
        OrdinaryHandwriting.open(app)
        write(app, down: 280)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let bounds = SermonBoxJourney.inkBounds(dump), uid = leaf(dump)
        let id = try XCUnwrapID(leafTabIDs(app).first)
        // Saved in the study (going behind saves it) before the app goes.
        let plus = try XCTUnwrap(newTabButton(app, besideTab: tab(app, id)), "no + in the page's strip")
        plus.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 15))
        tab(app, id).tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15))
        SermonBoxJourney.wait("the stroke back before the relaunch") { SermonBoxJourney.strokes(dump) == 1 }
        app.terminate()

        let again = launchOwn(demo: nil)
        defer { again.terminate() }
        let mine = tab(again, id)
        XCTAssertTrue(mine.waitForExistence(timeout: 120), "the page's tab after a relaunch")
        let done = again.buttons["saveAndClose"]
        if !done.waitForExistence(timeout: 20) { mine.tap() }
        XCTAssertTrue(done.waitForExistence(timeout: 20), "the box in its tab after a relaunch")
        SermonBoxJourney.wait("the stroke after a relaunch") { SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), bounds)
        XCTAssertEqual(leaf(dump), uid, "the same leaf")
        // Leave nothing behind for the next test on this simulator's own study.
        done.tap()
        XCTAssertTrue(mine.waitForNonExistence(timeout: 15))
    }
}

/// A tab's identifier, or the test stops: no tab to look for.
private func XCUnwrapID(_ id: String?, file: StaticString = #filePath, line: UInt = #line) throws -> String {
    try XCTUnwrap(id, "no page tab in the strips", file: file, line: line)
}
