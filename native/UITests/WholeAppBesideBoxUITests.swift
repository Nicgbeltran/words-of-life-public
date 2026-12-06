import XCTest

/// The whole app beside a page he is writing on the iPad (lane S1 sermon-whole-app; the author's sermon notes
/// of 2026-10-23: "remove ALL restrictions there seems to be when a sermon is open. Make it like a
/// normal tab"; since N4 a sermon is written on its scroll, and since lane leaf-tabs a leaf's page is a tab
/// of its own among the tiles, not a pane outside them). With the page open on Romans 8:28 and a stroke on
/// it: the sidebar opens, a tapped word's Word study opens in its popup (over the window, the page's tile
/// too) and the page takes writing again when it closes, Search finds verses, its tab closes with its ×,
/// and through it all the box is the same box (its request and controller) with its ink where it was
/// written. Landscape, then portrait; then a narrow window, where the page is a tab in the one tile: the
/// Bible's tab saves it and puts it behind, the app works whole, and the page's tab brings it back with
/// its ink where it was. (The pane beside the app, its Show Bible and Back to writing are still a Memory
/// page's: MemoryDrawingUITests.) The box's state is read from WOL_DRAWING_DUMP and the words' places from
/// WOL_READER_TARGETS; on a scratch store with Scripture imported and the reference files (the release
/// gate's "empty" kind).
final class WholeAppBesideBoxUITests: XCTestCase {
    private var app: XCUIApplication!
    private var dump: URL!
    private var targets: URL!
    private var escapeTrace: URL?

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        try ReleaseGate.requireIPadStack()
        dump = URL(fileURLWithPath: store).appending(path: "s1-dump.json")
        targets = URL(fileURLWithPath: store).appending(path: "s1-targets.json")
        for url in [dump!, targets!] { try? FileManager.default.removeItem(at: url) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_WORD_POPUP_ESCAPE_TRACE"] = "1"
        escapeTrace = URL(fileURLWithPath: store).appendingPathComponent("word-popup-escape.txt")
        if let escapeTrace { try? FileManager.default.removeItem(at: escapeTrace) }
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait,select=28"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchEnvironment["WOL_READER_TARGETS"] = targets.path
        app.launchEnvironment["WOL_READER_WORDS"] = "1:condemnation,26:weakness,28:purpose,29:foreknew,37:conquer"
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-drawingTypedWordsOpen", "NO",
                                "-drawingBesideShare", "0.5", "-drawingSermonTools", "simple", "-fontSize", "20"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
    }

    override func tearDown() {
        app?.terminate()
        if let escapeTrace, let trace = try? String(contentsOf: escapeTrace, encoding: .utf8) {
            let attachment = XCTAttachment(string: trace)
            attachment.name = "word study popup Escape responder trace"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    // MARK: Helpers

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("missing: " + what)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree at: " + what
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(what)
        }
        return element
    }

    private func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    /// The box as the dump has it: which request and controller, and its strokes, points and all.
    private struct Box: Equatable {
        var request: String
        var controller: String
        var strokes: Data
        var count: Int
    }

    private func box() -> Box {
        let j = json()
        let strokes = j["strokes"] as? [Any] ?? []
        let data = (try? JSONSerialization.data(withJSONObject: strokes, options: [.sortedKeys])) ?? Data()
        return Box(request: j["request"] as? String ?? "", controller: j["controller"] as? String ?? "", strokes: data, count: strokes.count)
    }

    private func wait(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        shot("timed out: " + what)
        XCTFail("timed out: \(what) — strokes \(box().count)")
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Where a named word of the Bible's page is on screen now (ChapterText's debug targets).
    private func target(_ name: String) -> XCUICoordinate? {
        for _ in 0..<40 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2 { return point(xy[0], xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    /// A word of Romans 8 on screen beside the box, tapped until its card opens. Where the page stands
    /// depends on the window (the box opening beside it scrolled it down to 8:29–37 on the gate's
    /// iPad), so a word from each part of the chapter is named and the one on screen is tapped.
    private func tapAWordOnScreen(besides box: XCUIElement?, above limit: CGFloat? = nil) {
        let window = app.windows.firstMatch.frame, card = app.staticTexts["wordCard.word"]
        for _ in 0..<3 {
            guard let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data) else {
                Thread.sleep(forTimeInterval: 0.5); continue
            }
            for name in ["word-1-condemnation", "word-26-weakness", "word-28-purpose", "word-29-foreknew", "word-37-conquer"] {
                guard let xy = points[name], xy.count == 2 else { continue }
                let at = CGPoint(x: xy[0], y: xy[1])
                guard window.insetBy(dx: 10, dy: 60).contains(at), box.map({ !$0.exists || at.x < $0.frame.minX }) ?? true,
                      limit.map({ at.y < $0 }) ?? true else { continue }
                point(at.x, at.y).tap()
                if card.waitForExistence(timeout: 4) { return }
            }
        }
    }

    /// Write by hand on the selected Romans 8:28: the page in its tab, and a finger's stroke on it. The
    /// head's reference (the box's leading edge) stands for the box. A sermon's box is in its own tab
    /// (lane sermon-box, SermonBoxUITests): only a note's page is tested here.
    private func openTheBoxAndWrite() -> (go: XCUIElement, box: Box) {
        OrdinaryHandwriting.open(app)
        let go = require(app.descendants(matching: .any)["drawingReference"], "the drawing box's head")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = go.frame.minX + 40, y = go.frame.maxY + 280
        origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x + 200, dy: y + 14)))
        // The request too: a dump read while it's being written reads empty.
        wait("the first stroke") { box().count == 1 && !box().request.isEmpty }
        let written = box()
        XCTAssertFalse(written.request.isEmpty, "the dump names no request")
        return (go, written)
    }

    /// The sidebar put away: the split view's own Hide Sidebar where it shows one, else the strip's button.
    private func hideSidebar() {
        let hide = app.buttons["Hide Sidebar"].firstMatch
        if hide.exists, hide.isHittable { hide.tap() } else if app.buttons["tabs.sidebar"].exists { app.buttons["tabs.sidebar"].tap() }
    }

    private func assertTheBoxIsAsWritten(_ written: Box, _ go: XCUIElement, _ when: String) {
        XCTAssertTrue(go.exists, "the box went away: \(when)")
        let now = box()
        XCTAssertEqual(now.request, written.request, "another drawing request: \(when)")
        XCTAssertEqual(now.controller, written.controller, "the box was built again: \(when)")
        XCTAssertEqual(now.count, written.count, "strokes changed: \(when)")
        XCTAssertEqual(now.strokes, written.strokes, "the ink moved: \(when)")
    }

    private func openWordPopupFromCard(above limit: CGFloat) throws {
        // The Bible's tile is above the page's here: a word on screen above the page's strip.
        tapAWordOnScreen(besides: nil, above: limit)
        let card = app.staticTexts["wordCard.word"]
        require(card, "no word card beside the box")
        require(app.buttons["wordCard.study"], "no Study on the word card").tap()
        require(app.buttons["wordStudyPopup.close"], "the word study popup didn't open")
    }

    // MARK: Tests

    func testTheWholeAppWorksBesideTheBox() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        let (go, initial) = openTheBoxAndWrite()
        var written = initial
        shot("1 the box open, a stroke on its page")

        // The sidebar: its button at the start of the first strip, beside the box.
        let sidebar = require(app.buttons["tabs.sidebar"], "no sidebar button beside the box (the box hid the app)")
        XCTAssertTrue(sidebar.isHittable, "the sidebar button can't be touched")
        sidebar.tap()
        let library = app.buttons["library.sidebar"]
        if !library.waitForExistence(timeout: 4) { sidebar.tap() }
        require(library, "the sidebar didn't open beside the box")
        shot("2 the sidebar beside the box")
        assertTheBoxIsAsWritten(written, go, "the sidebar opened")
        hideSidebar()
        XCTAssertTrue(library.waitForNonExistence(timeout: 5) || !library.isHittable, "the sidebar didn't fold away")

        // A tapped word's Word study, where it can be seen.
        tapAWordOnScreen(besides: go)
        let card = app.staticTexts["wordCard.word"]
        require(card, "no word card for a tapped word beside the box")
        require(app.buttons["wordCard.study"], "no Word study on the card").tap()
        let study = require(app.staticTexts["wordStudy.title"], "the word study didn't open beside the box")
        XCTAssertTrue(study.isHittable, "the word study opened where it can't be seen")
        let popup = require(app.otherElements["wordStudyPopup"], "the word study opened behind the page's tile")
        XCTAssertTrue(popup.frame.contains(study.frame), "the study escaped the popup")
        // The popup is the window's, over the page's tile too (lane leaf-tabs: the page is a tile among the
        // tiles, with no side of the window of its own to keep clear), and the page under it is the same box.
        let dim = require(app.buttons["wordStudyPopup.dim"], "no popup backdrop")
        XCTAssertGreaterThan(dim.frame.maxX, go.frame.minX, "the popup kept off the page's tile, as beside the old pane")
        shot("3 a word study over the window")
        assertTheBoxIsAsWritten(written, go, "the word study's popup over the page")
        require(app.buttons["wordStudyPopup.close"], "no popup close").tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        require(go, "the drawing box didn't answer after closing the study")
        XCTAssertTrue(go.isHittable, "the page can't be used after the popup closed")
        // The page takes writing again. A finger stands in for Pencil here; native Pencil input still needs
        // physical proof.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = go.frame.minX + 65, y = go.frame.maxY + 325
        origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05,
            thenDragTo: origin.withOffset(CGVector(dx: x + 140, dy: y + 14)))
        wait("a stroke after the popup") { box().count == written.count + 1 }
        let after = box()
        XCTAssertEqual(after.request, written.request)
        XCTAssertEqual(after.controller, written.controller)
        let strokes = json()["strokes"] as? [[String: Any]] ?? []
        let old = try JSONSerialization.data(withJSONObject: Array(strokes.prefix(written.count)), options: [.sortedKeys])
        XCTAssertEqual(old, written.strokes, "the previous ink changed under the popup")
        let points = strokes.last?["points"] as? [[Double]] ?? []
        let xs = points.compactMap { $0.first }
        XCTAssertGreaterThan((xs.max() ?? 0) - (xs.min() ?? 0), 80, "the new stroke lost its width")
        XCTAssertGreaterThanOrEqual(xs.min() ?? -1, 0)
        XCTAssertLessThanOrEqual(xs.max() ?? .infinity, (json()["width"] as? Double) ?? 0)
        written = after
        shot("3b the page written on again")
        assertTheBoxIsAsWritten(written, go, "the word study opened and closed")

        // Search, from the sidebar: it finds verses, and its tab closes with its ×.
        require(app.buttons["tabs.sidebar"], "no sidebar button after the word study").tap()
        let searchRow = app.buttons["search.sidebar"]
        if !app.sidebarList.waitForExistence(timeout: 4) { sidebar.tap() }
        // Search is in Find, under the window's edge on a study with notebooks and sermons (lane
        // w1-navigation: the sidebar by purpose): the sidebar's list scrolled to it.
        app.scrollSidebar(to: searchRow)
        require(searchRow, "no Search in the sidebar").tap()
        hideSidebar()
        let field = require(app.textFields["search.field"], "Search didn't open beside the box")
        field.tap()
        field.typeText("condemnation\n")
        let count = require(app.staticTexts["search.count"], "no count under the search")
        wait("verses found") { count.label.hasSuffix("verses") || count.label.contains("verses,") }
        shot("4 Search beside the box")
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.page:search'")).firstMatch
        require(tab, "no tab for Search")
        if app.keyboards.firstMatch.exists { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) }
        tab.tap()
        tab.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        if !tab.waitForNonExistence(timeout: 4) { tab.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
        XCTAssertTrue(tab.waitForNonExistence(timeout: 6), "Search's × didn't close its tab")
        shot("5 Search's tab closed")
        assertTheBoxIsAsWritten(written, go, "Search's tab closed")

        // Notes in front of the left tile: the app still answers, the box as it was. (Typing a passage
        // to cite is a sermon's, in SermonBoxUITests.)
        let notes = app.descendants(matching: .any).matching(identifier: "tab.study").firstMatch
        if notes.exists { notes.tap() }
        XCTAssertTrue(app.buttons["tabs.sidebar"].waitForExistence(timeout: 5), "the app stopped answering")
        shot("5b Notes in front")
        assertTheBoxIsAsWritten(written, go, "Notes in front")

        // Turned upright: the app beside the box still, the box as it was.
        guard XCUIDevice.shared.turn(app, to: .portrait) else { return XCTFail("the iPad didn't turn upright") }
        require(app.buttons["tabs.sidebar"], "no sidebar button beside the box, upright")
        XCTAssertTrue(app.buttons["tabs.sidebar"].isHittable)
        shot("6 upright")
        assertTheBoxIsAsWritten(written, go, "turned upright")
    }

    /// Held upright in a narrow window, the page gets a tile of its own below the Bible (the placement
    /// rule's fourth case: every tile showing still shows), with the app whole above it: the sidebar's
    /// button and a word study's popup the window's width. The page under the popup is the same box, and
    /// takes a stroke once the popup closes. (The Bible's tab putting a page behind where both share one
    /// strip, and its tab bringing it back, is LeafTabsUITests' in a real narrow window.)
    func testUprightInANarrowWindowThePageSitsBelowTheBibleAndTheAppIsWhole() throws {
        XCUIDevice.shared.turnToPortrait()
        app.launchEnvironment["WOL_WINDOW"] = "700x1300"
        app.launch()
        let (go, written) = openTheBoxAndWrite()
        let mine = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.page:leaf/'")).firstMatch
        require(mine, "the page has no tab in the narrow window")
        let bible = require(app.buttons["tab.bible"], "no Bible's tab above the page")
        XCTAssertTrue(bible.isHittable, "the Bible's tab can't be touched above the page")
        XCTAssertGreaterThan(mine.frame.minY, bible.frame.maxY + 200, "the page isn't in a tile of its own below the Bible")
        require(app.buttons["tabs.sidebar"], "the app isn't whole above the page (no sidebar button)")
        XCTAssertTrue(app.buttons["tabs.sidebar"].isHittable)
        shot("narrow 1 the Bible above, the page in its tile below")
        try openWordPopupFromCard(above: mine.frame.minY - 20)
        let popup = require(app.otherElements["wordStudyPopup"], "no popup over the app")
        let dim = require(app.buttons["wordStudyPopup.dim"], "no backdrop in the narrow window")
        XCTAssertGreaterThan(dim.frame.width, 600, "the narrow popup stayed inside part of the window's width")
        assertTheBoxIsAsWritten(written, go, "the word study's popup over the narrow window")
        require(app.buttons["wordStudyPopup.close"], "no popup close in the narrow window").tap()
        XCTAssertTrue(popup.waitForNonExistence(timeout: 5))
        require(go, "the drawing box didn't answer after closing the study")
        XCTAssertTrue(go.isHittable, "the page can't be used after the popup closed")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = go.frame.minX + 65, y = go.frame.maxY + 325
        origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05,
            thenDragTo: origin.withOffset(CGVector(dx: x + 140, dy: y + 14)))
        wait("a stroke after the popup") { box().count == written.count + 1 }
        let after = box()
        XCTAssertEqual(after.request, written.request, "another drawing request after the popup")
        XCTAssertEqual(after.controller, written.controller, "the box was built again after the popup")
        let strokes = json()["strokes"] as? [[String: Any]] ?? []
        let old = try JSONSerialization.data(withJSONObject: Array(strokes.prefix(written.count)), options: [.sortedKeys])
        XCTAssertEqual(old, written.strokes, "the previous ink changed under the popup")
        let xs = (strokes.last?["points"] as? [[Double]] ?? []).compactMap { $0.first }
        XCTAssertGreaterThan((xs.max() ?? 0) - (xs.min() ?? 0), 80, "the new stroke lost its width")
        shot("narrow 2 a stroke after the popup")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }
}
