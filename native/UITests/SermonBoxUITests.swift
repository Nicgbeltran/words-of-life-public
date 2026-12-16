import SQLite3
import XCTest

/// A sermon in the old drawing box, in its tab (lane sermon-box, 2026-11-03: "I want ALL back"; "I do
/// like the fact that the sermon is just a tab I can move around"). In the optimized build with the
/// iPad stack, on scratch studies. A leaf page saves after writing pauses, so saves are awaited in
/// the store itself, never expected when the finger lifts.
final class SermonBoxUITests: XCTestCase {
    private var usedWindowing = false
    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        if usedWindowing { _ = SermonScrollWindow.multitasking("fullScreenApps") }
        super.tearDown()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func guardGate() throws {
        guard ReleaseGate.isOn("WOL_SERMON_BOX") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_SERMON_BOX=1") }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
    }

    private func launch(window: String) throws -> (XCUIApplication, URL, String) {
        let dimensions = window.split(separator: "x").compactMap { Double($0) }
        let size = CGSize(width: dimensions[0], height: dimensions[1])
        if isPad {
            if size.width < 1000 {
                usedWindowing = true
                _ = SermonScrollWindow.multitasking("windowedApps")
            } else {
                _ = SermonScrollWindow.multitasking("fullScreenApps")
            }
        }
        let result = try SermonBoxJourney.launch()
        if isPad, size.width < 1000 {
            SermonScrollWindow.resize(result.0, to: size)
            XCTAssertLessThan(result.0.windows.firstMatch.frame.width, 800, "The real iPad window never narrowed")
        }
        return result
    }

    private func sermonTab(_ app: XCUIApplication) -> XCUIElement { SermonBoxJourney.tab(app) }

    /// Sermon opens the box in a tab, with the app around it, and every tool of the box is there.
    func testSermonOpensTheBoxInATabWithEveryTool() throws {
        try guardGate()
        let windows = isPad ? ["1376x1032", "700x1300"] : ["402x874"]
        for window in windows {
            XCUIDevice.shared.orientation = window == "1376x1032" ? .landscapeLeft : .portrait
            let (app, _, _) = try launch(window: window)
            defer { app.terminate() }
            SermonBoxJourney.open(app)
            XCTAssertFalse(app.scrollViews["sermonScroll"].exists, "the retired scroll")
            if isPad {
                XCTAssertTrue(sermonTab(app).waitForExistence(timeout: 5), "the sermon has its tab at " + window)
                XCTAssertTrue(app.buttons["tab.bible"].exists, "the Bible's tab is still there beside it")
                XCTAssertTrue(app.buttons["tabs.sidebar"].exists, "the app is around the box, not under it")
            }
            let go = app.textFields["sermonGoTo"]
            XCTAssertEqual(app.textFields.matching(identifier: "sermonGoTo").count, 1, "one box, not two canvases")
            XCTAssertTrue(go.isHittable); XCTAssertGreaterThanOrEqual(go.frame.width, 100)
            let shown = app.windows.firstMatch.frame
            XCTAssertGreaterThanOrEqual(go.frame.minX, shown.minX)
            XCTAssertLessThanOrEqual(go.frame.maxX, shown.maxX)
            XCTAssertTrue(app.buttons["saveAndClose"].isHittable, "Done")
            // A way to name the main passage: + Main passage, its chip, or (a new sermon's start line, lane
            // w1-launch-sermon S10) the line's Passage field, which stands for + Main passage in a narrow box.
            let startLine = app.descendants(matching: .any)["sermonStart"]
            XCTAssertTrue(app.buttons["sermonAddMain"].exists || app.buttons["sermonMainPassage"].exists || startLine.exists,
                          "no way to name the main passage at " + window)
            // The pens, opened and closed from the head, don't move the page.
            let palette = app.buttons["toolsPalette"], pens = app.descendants(matching: .any)["toolsPaletteRow"]
            XCTAssertTrue(palette.waitForExistence(timeout: 5), "no Pens in the head at " + window)
            if !pens.exists { palette.tap() }
            XCTAssertTrue(pens.waitForExistence(timeout: 5), "the pens float over the page at " + window)
            for id in ["sermonAllTools", "dimPaper", "pasteOntoPage"] {
                XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 5), id + " at " + window)
            }
            palette.tap()
            XCTAssertTrue(pens.waitForNonExistence(timeout: 5), "Pens put them away")
            palette.tap()
            XCTAssertTrue(pens.waitForExistence(timeout: 5))
            // All tools: the full toolbar, and back to the simple ones.
            app.buttons["sermonAllTools"].tap()
            let lasso = app.buttons["Lasso (select to move, resize, turn or recolour)"]
            XCTAssertTrue(lasso.waitForExistence(timeout: 5), "all the tools at " + window)
            XCTAssertTrue(app.descendants(matching: .any)["sermon.pages"].exists, "the sermon's pages at " + window)
            XCTAssertTrue(app.buttons["saveAndClose"].isHittable)
            SermonBoxJourney.simpleTools(app)
            app.buttons["saveAndClose"].tap()
            XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 15))
            if isPad { XCTAssertTrue(sermonTab(app).waitForNonExistence(timeout: 10), "Done closes the tab") }
        }
    }

    /// A stroke reaches the store where it was written; Done closes the tab and stays in the sermon;
    /// Back to writing brings the tab back with the stroke where it was.
    func testAStrokeSavesAndDoneClosesTheTabAndBackToWriting() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump, store) = try SermonBoxJourney.launch()
        defer { app.terminate() }
        // The class's tests share one scratch study: count from where this one began.
        let had = SermonBoxJourney.sermonLeafPieces(store).count
        SermonBoxJourney.open(app)
        SermonBoxJourney.write(app, down: 300)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let bounds = SermonBoxJourney.inkBounds(dump)
        XCTAssertEqual(bounds.count, 4)
        XCTAssertGreaterThan(bounds[2] - bounds[0], 100, "the stroke lost its width")
        // Saved a moment after the writing pauses, as a sermon's leaf page, with no note made of it.
        SermonBoxJourney.wait("the stroke in the store", timeout: 20) { SermonBoxJourney.sermonLeafPieces(store).count == had + 1 }
        let piece = try XCTUnwrap(SermonBoxJourney.sermonLeafPieces(store).last)
        XCTAssertFalse(piece.session.isEmpty); XCTAssertFalse(piece.page.isEmpty)

        let done = app.buttons["saveAndClose"]
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        XCTAssertTrue(sermonTab(app).waitForNonExistence(timeout: 10), "Done closes the tab")
        // Still in the sermon: the reader's bar, and its Back to writing.
        let back = app.buttons["sermonReaderBarWrite"]
        XCTAssertTrue(back.waitForExistence(timeout: 15), "Done left the sermon")
        XCTAssertEqual(back.label, "Back to writing")
        XCTAssertEqual(SermonBoxJourney.sermonLeafPieces(store).count, had + 1, "Done added nothing: the page was saved")
        // Lane sermon-box-page: the sermon's page shows the page written in the box under Sermon
        // capture; it said "Nothing written yet" (by hand in a simulator, 2026-11-09).
        let sermonView = app.buttons["Sermon"].firstMatch
        if sermonView.waitForExistence(timeout: 10) { sermonView.tap() }
        let pageOne = app.buttons["sermon-box-page-1"]
        // Sermon capture is below the page's fields: scroll the column the Sermon view is in, not the Bible.
        let column = sermonView.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        var swipes = 0
        while !(pageOne.exists && pageOne.isHittable) && swipes < 10 {
            origin.withOffset(CGVector(dx: column.midX, dy: column.maxY + 500))
                .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: column.midX, dy: column.maxY + 150)))
            swipes += 1
        }
        XCTAssertTrue(pageOne.waitForExistence(timeout: 15), "the sermon's page doesn't show the page written in the box")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nothing written yet'")).firstMatch.exists,
                       "the sermon's page says Nothing written yet beside its written page")
        // Its Write on this page opens that page in the box, in the Notes tab's place (decision 186).
        pageOne.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Write on this page opens the box")
        SermonBoxJourney.wait("the page's stroke") { SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), bounds)
        XCTAssertFalse(app.buttons["tab.study"].exists, "the box took the Notes tab's place")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        back.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Back to writing opens the box")
        XCTAssertTrue(sermonTab(app).waitForExistence(timeout: 5), "in its tab")
        SermonBoxJourney.wait("the stroke back") { SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), bounds)
        // End sermon ends it.
        // End sermon is in Done's menu (lane w1-launch-sermon).
        let menu = app.buttons["doneMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "Done's menu is in the head")
        menu.tap()
        let end = app.buttons["endSermon"]
        XCTAssertTrue(end.waitForExistence(timeout: 5), "End sermon is in Done's menu")
        XCTAssertEqual(end.label, "End sermon")
        end.tap()
        let confirm = app.buttons["End Sermon"]
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        XCTAssertTrue(back.waitForNonExistence(timeout: 10), "End sermon ended it")
    }

    /// The tab goes behind another tab: its page is saved and the box parks. It comes back with its
    /// stroke, where it was, and goes on taking writing.
    func testTheTabGoesBehindAndComesBackWithItsStroke() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump, store) = try SermonBoxJourney.launch()
        defer { app.terminate() }
        let had = SermonBoxJourney.sermonLeafPieces(store).count
        SermonBoxJourney.open(app)
        SermonBoxJourney.write(app, down: 300)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let bounds = SermonBoxJourney.inkBounds(dump)
        let done = app.buttons["saveAndClose"]

        // At once, before the pause's save: going behind saves it.
        let bible = app.buttons["tab.bible"]
        XCTAssertTrue(bible.exists)
        bible.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15), "the box is behind")
        XCTAssertTrue(sermonTab(app).exists, "the tab stays")
        SermonBoxJourney.wait("the stroke in the store") { SermonBoxJourney.sermonLeafPieces(store).count == had + 1 }

        sermonTab(app).tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "the box came back with its tab")
        SermonBoxJourney.wait("the stroke back") { SermonBoxJourney.strokes(dump) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dump), bounds)
        SermonBoxJourney.write(app, down: 420)
        SermonBoxJourney.wait("a second stroke") { SermonBoxJourney.strokes(dump) == 2 }
        SermonBoxJourney.wait("the second stroke in the store", timeout: 20) { SermonBoxJourney.sermonLeafPieces(store).count == had + 2 }
        XCTAssertEqual(Set(SermonBoxJourney.sermonLeafPieces(store).dropFirst(had).map(\.page)).count, 1, "the same page")
    }

    /// The tab and its stroke come back after a relaunch. On the app's own study in this simulator: a
    /// scratch store's copy keeps no tabs (`keepsViewSettings`).
    func testARelaunchKeepsTheTab() throws {
        try guardGate()
        guard isPad else { throw XCTSkip("The iPhone has no tabs") }
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump) = try SermonBoxJourney.launchOnOwnStudy()
        SermonBoxJourney.open(app, timeout: 240)
        let tabID = sermonTab(app).identifier
        SermonBoxJourney.write(app, down: 300)
        SermonBoxJourney.wait("the stroke on the page") { SermonBoxJourney.strokes(dump) == 1 }
        let bounds = SermonBoxJourney.inkBounds(dump)
        // Saved in the study (by the pause, and by going behind) before the app goes.
        app.buttons["tab.bible"].tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 15))
        sermonTab(app).tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15))
        app.terminate()

        let (again, dumpAgain) = try SermonBoxJourney.launchOnOwnStudy()
        defer { again.terminate() }
        let tab = again.descendants(matching: .any)[tabID].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 120), "the sermon's tab after a relaunch")
        let done = again.buttons["saveAndClose"]
        if !done.waitForExistence(timeout: 20) { tab.tap() }
        XCTAssertTrue(done.waitForExistence(timeout: 20), "the box in the tab after a relaunch")
        SermonBoxJourney.wait("the stroke after a relaunch") { SermonBoxJourney.strokes(dumpAgain) == 1 }
        SermonBoxJourney.assertSameInk(SermonBoxJourney.inkBounds(dumpAgain), bounds)
    }

    /// Go to with the Bible behind the tab: the page stays in front, the passage is cited, and it
    /// shows in a peek. No printed verse and no mark at that verse.
    func testGoToKeepsThePageInFrontAndPeeks() throws {
        try guardGate()
        XCUIDevice.shared.orientation = .landscapeLeft
        let (app, dump, _) = try SermonBoxJourney.launch()
        defer { app.terminate() }
        SermonBoxJourney.open(app)
        SermonBoxJourney.write(app, down: 300)
        SermonBoxJourney.wait("the stroke") { SermonBoxJourney.strokes(dump) == 1 }
        // A new sermon's start line first (lane w1-launch-sermon): skipped, the row is Go to & cite again.
        let skip = app.buttons["sermonStart.skip"]
        if skip.waitForExistence(timeout: 3) { skip.tap() }
        let go = app.textFields["sermonGoTo"]
        go.tap(); go.typeText("John 3:16\n")
        XCTAssertTrue(app.buttons["sermonCited John 3:16"].waitForExistence(timeout: 10), "John 3:16 wasn't cited")
        XCTAssertTrue(app.popovers.firstMatch.waitForExistence(timeout: 5), "no peek of the passage")
        XCTAssertTrue(app.buttons["saveAndClose"].exists, "the page is still in front")
        XCTAssertEqual(SermonBoxJourney.strokes(dump), 1, "the page kept its ink")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testThePassageEditor() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        try checkThePassageEditor(window: "1376x1032")
    }

    func testThePassageEditorInANarrowWindow() throws {
        XCUIDevice.shared.orientation = .portrait
        try checkThePassageEditor(window: "700x1300")
    }

    private func checkThePassageEditor(window: String) throws {
        try guardGate()
        let (app, _, _) = try launch(window: window); defer { app.terminate() }
        SermonBoxJourney.open(app)
        let main = app.buttons["sermonMainPassage"]
        let addMain = app.buttons["sermonAddMain"]
        // In a narrow box a new sermon's start line (lane w1-launch-sermon, S10) holds the row: Skip, which
        // writes nothing, puts back the Go to & cite field and + Main passage. Wide, + Main passage is beside it.
        if !addMain.waitForExistence(timeout: 5) { SermonBoxJourney.skipStartLine(app) }
        XCTAssertTrue(addMain.waitForExistence(timeout: 5), "no chip for the main passage")
        addMain.tap()
        let editor = app.descendants(matching: .any)["sermonPassagesEditor"].firstMatch
        // The editor's own field: in landscape the sermon page in the tile beside has a
        // sermonMainField too (its Passage row).
        let field = editor.textFields["sermonMainField"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        SermonBoxJourney.wait("the passage field") { field.isHittable }
        func typeIn(_ text: String) { field.tap(); field.typeText(text) }
        XCTAssertGreaterThan(field.frame.width, 100)
        let shown = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(field.frame.minX, shown.minX)
        XCTAssertLessThanOrEqual(field.frame.maxX, shown.maxX)
        let set = app.buttons["sermonPassagesSet"]
        XCTAssertTrue(set.exists); XCTAssertFalse(set.isEnabled, "Set waits for a passage")
        typeIn("Romans 8:28-39; John 3:16")
        XCTAssertTrue(set.isEnabled); set.tap()
        let romans = app.buttons["sermonPassage Romans 8:28–39"], john = app.buttons["sermonPassage John 3:16"]
        XCTAssertTrue(romans.waitForExistence(timeout: 10)); XCTAssertTrue(john.exists)
        XCTAssertTrue(main.label.contains("Romans 8:28–39"))
        app.buttons["sermonPassageMain John 3:16"].tap()
        XCTAssertTrue(main.label.contains("John 3:16")); XCTAssertTrue(romans.exists, "the old main stays cited")
        app.buttons["sermonPassageRemove Romans 8:28–39"].tap()
        XCTAssertTrue(romans.waitForNonExistence(timeout: 5))
        typeIn("Hezekiah 4\n")
        XCTAssertTrue(app.descendants(matching: .any)["sermonPassagesProblem"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists); XCTAssertTrue(main.label.contains("John 3:16"))
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Passage editor " + window; screenshot.lifetime = .keepAlways; add(screenshot)
    }
}

enum SermonBoxJourney {
    /// A scratch study by WOL_STORE_DIR, the box's state in WOL_DRAWING_DUMP.
    static func launch(demo: String? = nil) throws -> (XCUIApplication, URL, String) {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let dump = URL(fileURLWithPath: store).appendingPathComponent("sermon-box-dump.json")
        try? FileManager.default.removeItem(at: dump)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        if let demo { app.launchEnvironment["WOL_DEMO"] = demo }
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple"]
        app.launch(); return (app, dump, store)
    }

    /// The app's own study in its container, as TilesUITests launches: tabs are kept.
    static func launchOnOwnStudy() throws -> (XCUIApplication, URL) {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let dump = URL(fileURLWithPath: store).appendingPathComponent("sermon-box-own-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments = ["-besideOpen", "NO", "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple"]
        app.launch(); return (app, dump)
    }

    /// The Sermon button: the box, wherever the button stands on this device.
    static func open(_ app: XCUIApplication, timeout: TimeInterval = 60) {
        let done = app.buttons["saveAndClose"]
        var button = app.buttons["sermonButton"]
        if !button.waitForExistence(timeout: min(timeout, 20)) {
            let more = app.descendants(matching: .any)["reader.more"]
            if more.waitForExistence(timeout: 5) { more.tap(); button = app.buttons["reader.sermon"] }
        }
        XCTAssertTrue(button.waitForExistence(timeout: timeout), "no Sermon button")
        button.tap()
        if !done.waitForExistence(timeout: 8), button.exists { button.tap() }  // the first touch after launch can be dropped
        XCTAssertTrue(done.waitForExistence(timeout: 20), "Sermon didn't open the box")
        XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10), "a sermon's box has its passage field")
    }

    /// A new sermon's start line (lane w1-launch-sermon, S10), put away with its Skip: nothing is written, and the
    /// row is the Go to & cite field and + Main passage again. Nothing to do when the line isn't showing.
    static func skipStartLine(_ app: XCUIApplication) {
        let line = app.descendants(matching: .any)["sermonStart"]
        guard line.waitForExistence(timeout: 3) else { return }
        let skip = app.buttons["sermonStart.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "the start line has no Skip")
        skip.tap()  // scrolled into view where the narrow line scrolls sideways
        XCTAssertTrue(line.waitForNonExistence(timeout: 5), "Skip didn't put the start line away")
    }

    static func tab(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.page:sermon-scroll/'")).firstMatch
    }

    /// A finger's stroke across the page, `down` points below the passage field.
    static func write(_ app: XCUIApplication, down: CGFloat) {
        let field = app.textFields["sermonGoTo"]
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = field.frame.minX + 30, y = field.frame.maxY + down
        origin.withOffset(CGVector(dx: x, dy: y))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x + 220, dy: y + 12)))
    }

    /// A peek or an editor over the page: put away by a tap off it, which only dismisses. Low on the
    /// window, then its far side: in a narrow window it fills most of what's below its row.
    static func dismissPopover(_ app: XCUIApplication) {
        let popover = app.popovers.firstMatch
        guard popover.exists else { return }
        for spot in [CGVector(dx: 0.25, dy: 0.9), CGVector(dx: 0.95, dy: 0.97), CGVector(dx: 0.03, dy: 0.97)] where popover.exists {
            app.coordinate(withNormalizedOffset: spot).tap()
            if popover.waitForNonExistence(timeout: 3) { return }
        }
        // Whether it covered all three spots or the app ignored the taps (2026-12-02, unknown): what stood where.
        let window = app.windows.firstMatch.frame, over = popover.exists ? popover.frame : .null
        XCTContext.runActivity(named: "the popover that stayed") { activity in
            let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screen.name = "the popover that stayed"
            screen.lifetime = .keepAlways
            activity.add(screen)
        }
        XCTFail("the popover stayed over the page: the popover \(over), the window \(window)")
    }

    /// Types in a field, once it has the keyboard: the first tap after a window changes size can be dropped.
    static func type(_ text: String, in field: XCUIElement) {
        field.tap()
        if (field.value(forKey: "hasKeyboardFocus") as? Bool) != true { field.tap() }
        field.typeText(text)
    }

    /// Back from All tools to the simple ones, wherever this width keeps the button.
    static func simpleTools(_ app: XCUIApplication) {
        let simple = app.buttons["sermonSimpleTools"], more = app.buttons["drawingMore"]
        if simple.exists { simple.tap() } else if more.exists {
            more.tap()
            let item = app.buttons["Simple Sermon Tools"]
            if !item.waitForExistence(timeout: 3) { more.tap() }
            if item.waitForExistence(timeout: 3) { item.tap() }
        }
    }

    static func json(_ url: URL) -> [String: Any] { (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
    static func strokes(_ dump: URL) -> Int { (json(dump)["strokes"] as? [Any])?.count ?? -1 }
    static func inkBounds(_ dump: URL) -> [Double] { json(dump)["inkBounds"] as? [Double] ?? [] }

    static func assertSameInk(_ now: [Double], _ before: [Double], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(now.count, before.count, "ink bounds \(now) and \(before)", file: file, line: line)
        for (a, b) in zip(now, before) { XCTAssertEqual(a, b, accuracy: 1, "the ink moved: \(now) was \(before)", file: file, line: line) }
    }

    static func wait(_ what: String = "the box", timeout: TimeInterval = 15, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end { if condition() { return }; RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTFail("Timed out waiting for " + what)
    }

    /// The sermon's writing as it is in the study's own file, read-only: a save is only a save when
    /// it's there. Leaf pieces of a sermon, by session and page.
    static func sermonLeafPieces(_ store: String) -> [(session: String, page: String)] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2((store as NSString).appendingPathComponent("Study.store"), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 2000)
        var row: OpaquePointer?
        defer { sqlite3_finalize(row) }
        let sql = "SELECT ZSESSIONUID, ZPAGEUID FROM ZWRITINGPIECE WHERE ZPLACEKIND = 'leaf' AND ZSESSIONUID IS NOT NULL ORDER BY ZCREATEDAT"
        guard sqlite3_prepare_v2(db, sql, -1, &row, nil) == SQLITE_OK else { return [] }
        var out: [(session: String, page: String)] = []
        while sqlite3_step(row) == SQLITE_ROW {
            out.append((sqlite3_column_text(row, 0).map { String(cString: $0) } ?? "", sqlite3_column_text(row, 1).map { String(cString: $0) } ?? ""))
        }
        return out
    }
}

/// Touch journeys use an actual iPad window. DebugScene.Window is a screenshot-only
/// scaled viewport: UIKit popovers and touch hit tests do not share its transform.
enum SermonScrollWindow {
    @discardableResult
    static func multitasking(_ choice: String) -> Bool {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        defer { settings.terminate() }
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 5) { settings.swipeUp() }
        guard row.waitForExistence(timeout: 5) else { XCTFail("Multitasking & Gestures is unavailable"); return false }
        row.tap()
        let button = settings.buttons["com.apple.settings.multitaskingAndGestures.\(choice)"]
        guard button.waitForExistence(timeout: 5) else { XCTFail("Windowing option is unavailable: " + choice); return false }
        guard !button.isSelected else { return false }
        button.tap()
        return true
    }

    static func resize(_ app: XCUIApplication, to size: CGSize) {
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let bounds = screen.frame
        func point(_ p: CGPoint) -> XCUICoordinate {
            screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
        }
        // The window animates to its new size and place: read it once two readings agree.
        func settled() -> CGRect {
            var last = app.windows.firstMatch.frame
            for _ in 0..<10 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                let now = app.windows.firstMatch.frame
                if now == last { break }
                last = now
            }
            return last
        }
        for attempt in 0..<4 {
            let frame = settled()
            print("RESIZE \(attempt): window \(frame), goal \(size)")
            // Stop on the width reached: a narrowed window moves, so a goal worked out again from
            // its new left edge dragged the corner back out (2026-10-31, iPad at 1024 after 4 drags).
            if frame.width <= size.width + 8 { break }
            let corner = CGPoint(x: frame.maxX - 6, y: frame.maxY - 6)
            let goal = CGPoint(x: min(frame.minX + size.width, bounds.maxX - 2) - 6,
                               y: min(frame.minY + size.height, bounds.maxY - 2) - 6)
            guard bounds.insetBy(dx: 2, dy: 2).contains(corner) else { break }
            point(corner).press(forDuration: 0.5, thenDragTo: point(goal), withVelocity: 250, thenHoldForDuration: 0.2)
            let now = settled()
            if attempt > 0, abs(now.width - frame.width) < 1 { break }
        }
        print("RESIZE done: window \(settled())")
    }
}

/// Other app journeys still exercise the ordinary note drawing box after sermon capture retires.
enum OrdinaryHandwriting {
    static func open(_ app: XCUIApplication) {
        if app.buttons["saveAndClose"].exists { return }
        let write = app.buttons["Write by hand"], more = app.buttons["selection-more"]
        // The selection bar first (it comes after launch): Write by hand on it, or under its More
        // where the bar is narrow. Checked at once, More was tapped before the bar had come and its
        // menu hid the bar's own Write by hand (batch 15's gate).
        let end = Date().addingTimeInterval(60)
        while !write.exists, !more.exists, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        if !write.waitForExistence(timeout: 1) { more.tap() }
        XCTAssertTrue(write.waitForExistence(timeout: 10)); write.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15))
    }
}
