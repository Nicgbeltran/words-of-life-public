import XCTest

/// GoodNotes' eraser and lasso extras in the iPad's drawing box, by touch (Model/SelectionTools.swift):
/// Take Screenshot from the Object Menu (the picture goes to a file the test names, never a
/// clipboard), Included in Selection from the lasso's bar, Auto-deselect after erasing, and Convert
/// to Text with one Undo back. Handwriting is traced onto the page and chosen by the debug step
/// `write`; the box's state is read from WOL_DRAWING_DUMP. Fingers write here, as before the
/// Pencil has touched the box.
final class SelectionToolsUITests: XCTestCase {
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

    func strokes() -> Int { (json()["strokes"] as? [Any])?.count ?? -1 }
    func texts() -> [[String: Any]] { json()["texts"] as? [[String: Any]] ?? [] }
    func mode() -> String { json()["mode"] as? String ?? "" }
    func selected() -> Int { json()["selected"] as? Int ?? -1 }

    func wait(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — mode \(mode()), selected \(selected()), strokes \(strokes()), texts \(texts().count)")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func launch(_ store: String, dumpName: String, clipboard: URL? = nil) -> XCUIApplication {
        dump = URL(fileURLWithPath: store).appending(path: dumpName)
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // "Held by God" and "Romans 8 28" traced as pen strokes, pasted onto the page and chosen.
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "write"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        if let clipboard { app.launchEnvironment["WOL_CLIPBOARD_FILE"] = clipboard.path }
        // No note left unsaved by an earlier run to reopen (it would ask to finish the drawing first).
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        return app
    }

    /// An item of the menu just opened, once it shows: `others` is how many elements outside the
    /// menu have the same name (the toolbar's Highlighter, the lasso bar's Take Screenshot), so the
    /// menu's own, which comes last, is the one tapped.
    func menuItem(_ app: XCUIApplication, _ label: String, others: Int = 0) -> XCUIElement {
        let named = NSPredicate(format: "label == %@", label)
        let end = Date().addingTimeInterval(6)
        while Date() < end {
            let items = app.menuItems.matching(named)
            if items.count > 0 { return items.element(boundBy: items.count - 1) }
            let buttons = app.buttons.matching(named)
            if buttons.count > others { return buttons.element(boundBy: buttons.count - 1) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("the menu shows no \(label)")
        return app.buttons.matching(named).firstMatch
    }

    /// A point on the screen, from the app's top left.
    func at(_ app: XCUIApplication, _ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func testScreenshotIncludedInSelectionAndAutoDeselect() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let clipboard = URL(fileURLWithPath: store).appending(path: "clipboard.png")
        try? FileManager.default.removeItem(at: clipboard)
        let app = launch(store, dumpName: "select-dump.json", clipboard: clipboard)
        let chosen = app.otherElements["Lasso selection"]
        XCTAssertTrue(chosen.waitForExistence(timeout: 30), "the traced handwriting isn't chosen")
        wait("chosen") { selected() > 4 }
        let written = selected(), all = strokes()
        let frame = chosen.frame
        shot("handwriting chosen")

        // 1. Take Screenshot, from the Object Menu's More: the picture made and copied at once.
        // The lasso's bar has a Take Screenshot button too: the menu's comes last. (A tap the
        // simulator drops leaves the menu closed: tapped again.)
        app.buttons["objectMenu.more"].tap()
        if app.buttons.matching(NSPredicate(format: "label == %@", "Take Screenshot")).count < 2 {
            sleep(2)
            if app.buttons.matching(NSPredicate(format: "label == %@", "Take Screenshot")).count < 2 { app.buttons["objectMenu.more"].tap() }
        }
        let take = menuItem(app, "Take Screenshot", others: 1)
        XCTAssertTrue(take.waitForExistence(timeout: 5), "no Take Screenshot in More")
        take.tap()
        let status = app.staticTexts["screenshotStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "no screenshot sheet")
        wait("copied") { (app.staticTexts["screenshotStatus"].label).hasPrefix("Copied") }
        let png = try Data(contentsOf: clipboard)
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "a PNG went to the clipboard")
        XCTAssertTrue(app.buttons["Save…"].exists)
        shot("screenshot sheet")
        app.buttons["Done"].tap()
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))

        // 2. Included in Selection: text boxes only, so a rectangle round the handwriting takes
        // nothing; with Handwriting back on, it takes the writing again.
        app.buttons["Rectangle"].tap()
        let included = app.buttons["includedInSelection"]
        XCTAssertTrue(included.waitForExistence(timeout: 5))
        included.tap()
        menuItem(app, "Handwriting").tap()
        included.tap()
        menuItem(app, "Highlighter", others: 1).tap()
        // Shapes and Tape (decision 76) off too.
        included.tap()
        menuItem(app, "Shapes").tap()
        included.tap()
        menuItem(app, "Tape").tap()
        wait("text boxes only") { included.label.contains("Text Boxes only") }
        shot("text boxes only")
        let around = { self.at(app, frame.minX - 30, frame.minY - 30).press(forDuration: 0.1, thenDragTo: self.at(app, frame.maxX + 30, frame.maxY + 30)) }
        around()
        wait("nothing taken") { selected() == 0 }
        XCTAssertFalse(app.otherElements["Lasso selection"].exists)
        included.tap()
        menuItem(app, "Handwriting").tap()
        wait("handwriting again") { included.label.contains("Handwriting, Text Boxes") }
        around()
        wait("the writing taken") { selected() == written }

        // 3. Auto-deselect: the highlighter, then the eraser with Auto-deselect on; a sweep through
        // the first line erases it and the highlighter is back in hand.
        app.buttons["Highlighter"].firstMatch.tap()
        wait("the highlighter") { mode() == "marker" }
        app.buttons["Eraser"].tap()
        wait("the eraser") { mode() == "eraser" }
        let auto = app.buttons["autoDeselect"]
        XCTAssertTrue(auto.waitForExistence(timeout: 5))
        auto.tap()
        wait("Auto-deselect on") { auto.value as? String == "On" }
        shot("auto-deselect on")
        let line = frame.minY + frame.height * 0.15
        at(app, frame.minX - 20, line).press(forDuration: 0.05, thenDragTo: at(app, frame.maxX + 20, line))
        wait("erased") { strokes() != all }
        wait("back to the highlighter") { mode() == "marker" }
        shot("erased, back to the highlighter")
    }

    /// Auto-deselect after erasing in the Zoom Window's strip, which has a canvas of its own.
    func testAutoDeselectInTheZoomWindow() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "zoom-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "zoomwindow"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        let back = app.buttons["Move the box back"]
        XCTAssertTrue(back.waitForExistence(timeout: 30), "no Zoom Window")
        app.buttons["Highlighter"].firstMatch.tap()
        wait("the highlighter") { mode() == "marker" }
        app.buttons["Eraser"].tap()
        wait("the eraser") { mode() == "eraser" }
        let auto = app.buttons["autoDeselect"]
        XCTAssertTrue(auto.waitForExistence(timeout: 5))
        if auto.value as? String != "On" { auto.tap() }
        wait("Auto-deselect on") { auto.value as? String == "On" }
        // A sweep in the strip's writing area, under its buttons.
        let frame = back.frame
        let y = frame.maxY + 50
        at(app, frame.minX + 20, y).press(forDuration: 0.05, thenDragTo: at(app, frame.minX + 420, y + 10))
        wait("back to the highlighter") { mode() == "marker" }
        shot("erased in the Zoom Window, back to the highlighter")
    }

    func testConvertHandwritingToTextAndUndo() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = launch(store, dumpName: "convert-dump.json")
        XCTAssertTrue(app.otherElements["Lasso selection"].waitForExistence(timeout: 30), "the traced handwriting isn't chosen")
        wait("chosen") { selected() > 4 }
        let written = selected(), all = strokes()
        XCTAssertTrue(texts().isEmpty)

        // The Object Menu's Convert: the words read on the iPad, to check before they replace the ink.
        let convert = app.buttons["Convert to Text"].firstMatch
        XCTAssertTrue(convert.waitForExistence(timeout: 5), "no Convert in the Object Menu")
        convert.tap()
        let status = app.staticTexts["convertStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "no convert sheet")
        wait("read", timeout: 30) { !status.label.hasPrefix("Reading") }
        let words = app.textViews["convertWords"]
        let read = (words.value as? String) ?? ""
        shot("convert sheet: \(status.label)")
        if status.label.hasPrefix("No words") {
            // Nothing read (the simulator's recognizer can be missing): typed instead.
            words.tap()
            words.typeText("Held by God\nRomans 8:28")
        } else {
            XCTAssertTrue(read.lowercased().contains("held") || read.lowercased().contains("god"), "read: \(read)")
        }
        app.buttons["convertNow"].tap()
        wait("converted") { texts().count == 1 && strokes() == all - written }
        XCTAssertTrue(app.otherElements["Chosen text box"].waitForExistence(timeout: 5), "the new box is chosen")
        let text = texts().first?["text"] as? String ?? ""
        XCTAssertFalse(text.isEmpty)
        shot("converted: \(text)")

        // One Undo brings the handwriting back and takes the box away.
        app.buttons["Undo"].tap()
        wait("undone") { texts().isEmpty && strokes() == all }
        shot("undone")
    }
}
