import XCTest

/// "Did that save?" and the sermon conveniences in the iPad's drawing box, by touch (the newcomer
/// walkthrough's ideas 12, 13, 24, 25, 68 and 72, 2026-10-06): writing makes a recovery copy, Save
/// keeps the box open with the drawing in the study, more writing is a recovery copy again, the
/// typed words fold and open, Dim paper turns, and Continue writing after a paste takes up the pen.
/// The box's state is read from WOL_DRAWING_DUMP.
final class DrawingSavingUITests: XCTestCase {
    var dump: URL!

    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func status() -> String { json()["status"] as? String ?? "" }

    func wait(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — status \(status()), mode \(json()["mode"] ?? "-")")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// A finger's stroke across the page, at a height (0 to 1 of the screen).
    func write(_ app: XCUIApplication, at y: CGFloat) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.62, dy: y))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y + 0.02)))
    }

    func keptStrokeCount() -> Int { (json()["keptStrokes"] as? [[String: Any]])?.count ?? 0 }

    func waitForKeptStroke(after count: Int) {
        wait("saved another stroke", timeout: 25) { keptStrokeCount() > count }
    }

    func assertLastKeptStrokeMatchesPage() throws {
        let saved = try XCTUnwrap((json()["keptStrokes"] as? [[String: Any]])?.last)
        let drawn = try XCTUnwrap((json()["strokes"] as? [[String: Any]])?.last)
        XCTAssertEqual(try XCTUnwrap(saved["size"] as? Double), try XCTUnwrap(drawn["size"] as? Double), accuracy: 0.1)
        let keptPoints = try XCTUnwrap(saved["points"] as? [[Double]]), shownPoints = try XCTUnwrap(drawn["points"] as? [[Double]])
        for axis in [0, 1] {
            XCTAssertEqual(try XCTUnwrap(keptPoints.map { $0[axis] }.min()), try XCTUnwrap(shownPoints.map { $0[axis] }.min()), accuracy: 0.2)
            XCTAssertEqual(try XCTUnwrap(keptPoints.map { $0[axis] }.max()), try XCTUnwrap(shownPoints.map { $0[axis] }.max()), accuracy: 0.2)
        }
    }

    func testSaveKeepsWritingAndTheSermonSwitches() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "saving-dump.json")
        try? FileManager.default.removeItem(at: dump)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "copytext"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        // The box's saves by itself (lane S2 step 2) with their waits a hundredth as long: two
        // minutes' pause 1.2 seconds, the ten minutes between saves 6 seconds.
        app.launchEnvironment["WOL_AUTOSAVE_SCALE"] = "0.01"
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()

        // 1. Writing: saved into the note by itself once the writing pauses; no Save button.
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        sleep(3)
        // The pen (the tool in hand is kept between runs: an earlier test may have left the lasso).
        if json()["mode"] as? String != "ball" { app.buttons["Pen (an even line)"].tap() }
        wait("the pen") { json()["mode"] as? String == "ball" }
        write(app, at: 0.55)
        wait("saved by itself") { status().hasPrefix("Saved") }
        XCTAssertTrue(json()["replacing"] is String || json()["leafUID"] is String, "the box now edits the saved page")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"), "the recovery copy let go")
        XCTAssertFalse(app.buttons["saveDrawingNow"].exists, "no Save button: it saves itself")
        XCTAssertTrue(app.buttons["Close"].exists, "Done says Close when nothing is new")
        shot("saved by itself")

        // 2. More writing is kept again. N3's leaf page keeps its identity; the immutable legacy
        // Drawing UID may stop changing when the box redirects to it. Check actual saved ink.
        let firstKeptCount = (json()["keptStrokes"] as? [[String: Any]])?.count ?? 0
        XCTAssertGreaterThan(firstKeptCount, 0)
        write(app, at: 0.62)
        let wrote = Date()
        wait("saved again by itself", timeout: 25) { ((json()["keptStrokes"] as? [[String: Any]])?.count ?? 0) > firstKeptCount }
        if json()["leafUID"] == nil { XCTAssertGreaterThan(Date().timeIntervalSince(wrote), 1, "legacy pages wait for the pause; leaves save at the lift") }
        let saved = try XCTUnwrap((json()["keptStrokes"] as? [[String: Any]])?.last)
        let drawn = try XCTUnwrap((json()["strokes"] as? [[String: Any]])?.last)
        XCTAssertEqual(try XCTUnwrap(saved["size"] as? Double), try XCTUnwrap(drawn["size"] as? Double), accuracy: 0.1)
        let keptPoints = try XCTUnwrap(saved["points"] as? [[Double]]), shownPoints = try XCTUnwrap(drawn["points"] as? [[Double]])
        for axis in [0, 1] {
            XCTAssertEqual(try XCTUnwrap(keptPoints.map { $0[axis] }.min()), try XCTUnwrap(shownPoints.map { $0[axis] }.min()), accuracy: 0.2)
            XCTAssertEqual(try XCTUnwrap(keptPoints.map { $0[axis] }.max()), try XCTUnwrap(shownPoints.map { $0[axis] }.max()), accuracy: 0.2)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"))

        // 4. The typed words: one line, opened by a tap, folded by another.
        let typed = app.buttons["typedWords"]
        XCTAssertTrue(typed.exists)
        typed.tap()
        XCTAssertTrue(app.textViews["The note’s words"].waitForExistence(timeout: 5))
        shot("typed words open")
        typed.tap()
        wait("folded") { !app.textViews["The note’s words"].exists }

        // 5. Dim paper, on and off.
        let dim = app.buttons["dimPaper"]
        XCTAssertTrue(dim.exists)
        dim.tap()
        wait("dim") { (dim.value as? String) == "On" }
        shot("dim paper")
        dim.tap()
        wait("light") { (dim.value as? String) == "Off" }

        // 6. Paste, then Continue writing: the words stay, the pen comes back.
        app.buttons["pasteOntoPage"].tap()
        wait("pasted") { json()["mode"] as? String == "lasso" }
        let carryOn = app.buttons["continueWriting"]
        XCTAssertTrue(carryOn.waitForExistence(timeout: 5))
        shot("pasted")
        carryOn.tap()
        wait("the pen again") { json()["mode"] as? String == "ball" && (json()["selected"] as? Int) == 0 }
        XCTAssertEqual((json()["texts"] as? [Any])?.count, 1)

        // 7. Done: saved as it closes, the recovery copy let go.
        app.buttons["saveAndClose"].tap()
        wait("closed") { !app.buttons["saveAndClose"].exists }
        XCTAssertFalse(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"))
    }

    /// The typed words while the box is open on a saved drawing (2026-10-12): saved when writing
    /// on the page takes the keyboard away, or by a save while the typed editor stays open,
    /// they keep the space just typed (it was trimmed, and the next word joined on), and a
    /// Backspace into the drawing's `[✎ drawing 1]` leaves it whole (it took the drawing out of
    /// the note).
    func testTypedWordsKeepTheirSpaceAndTheDrawingsPlaceholder() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "typed-dump.json")
        try? FileManager.default.removeItem(at: dump)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchEnvironment["WOL_AUTOSAVE_SCALE"] = "0.01"  // the box's saves by itself, a hundredth as slow
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()

        // A drawing saved in the note by itself, the box left open on it.
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        sleep(3)
        if json()["mode"] as? String != "ball" { app.buttons["Pen (an even line)"].tap() }
        wait("the pen") { json()["mode"] as? String == "ball" }
        let initialKeptCount = keptStrokeCount()
        write(app, at: 0.55)
        waitForKeptStroke(after: initialKeptCount)
        try assertLastKeptStrokeMatchesPage()

        // Words typed after the drawing's placeholder, ending in a space; then writing on the page.
        let typed = app.buttons["typedWords"]
        if !app.textViews["The note’s words"].exists { typed.tap() }
        let words = app.textViews["The note’s words"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        func text() -> String { words.value as? String ?? "" }
        wait("the placeholder shown") { text().hasSuffix("[✎ drawing 1]") }
        // Focused, at the end of the words. A new simulator shows its keyboard notice the first
        // time, which can take the first keys: typed again only if nothing arrived.
        func typeAtEnd(_ s: String, then suffix: String) {
            let before = text()
            if !((words.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { words.tap() }
            sleep(1)
            words.typeKey(.downArrow, modifierFlags: .command)
            words.typeText(s)
            let end = Date().addingTimeInterval(4)
            while !text().hasSuffix(suffix), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
            if text() == before {
                words.typeKey(.downArrow, modifierFlags: .command)
                words.typeText(s)
            }
            wait("typed \(s.debugDescription): \(text().debugDescription)") { text().hasSuffix(suffix) }
        }
        sleep(3)
        typeAtEnd("\nGod is ", then: "[✎ drawing 1]\nGod is ")
        let typedKeptCount = keptStrokeCount()
        write(app, at: 0.5)
        waitForKeptStroke(after: typedKeptCount)
        try assertLastKeptStrokeMatchesPage()
        shot("typed words saved by writing")
        XCTAssertTrue(text().hasSuffix("[✎ drawing 1]\nGod is "), "the space typed is kept: \(text().debugDescription)")
        typeAtEnd("good", then: "\nGod is good")

        // A Backspace just after the placeholder's "]": it stays whole.
        for _ in 0..<"\nGod is good".count { words.typeKey(.leftArrow, modifierFlags: []) }
        words.typeKey(.delete, modifierFlags: [])
        sleep(1)
        shot("backspace into the placeholder")
        XCTAssertTrue(text().hasSuffix("[✎ drawing 1]\nGod is good"), "the placeholder is whole: \(text().debugDescription)")
        XCTAssertFalse(text().contains("[✎ drawing 1\n"))

        // Leaves save at lift, so type the space before that lift. Keep this editor open across
        // the proven ink save, then type the next word: it must not join onto "and".
        typeAtEnd(" and ", then: "God is good and ")
        let whileTypingKeptCount = keptStrokeCount()
        write(app, at: 0.47)
        waitForKeptStroke(after: whileTypingKeptCount)
        try assertLastKeptStrokeMatchesPage()
        sleep(1)
        shot("saved while typing")
        XCTAssertTrue(text().hasSuffix("[✎ drawing 1]\nGod is good and "), "Save keeps the space and whole placeholder: \(text().debugDescription)")
        typeAtEnd("true", then: "God is good and true")

        // Folded (which saves them, and takes the keyboard off Save and close), then Save and close.
        typed.tap()
        wait("folded") { !words.exists }
        app.buttons["saveAndClose"].tap()
        wait("closed") { !app.buttons["saveAndClose"].exists }
    }
}
