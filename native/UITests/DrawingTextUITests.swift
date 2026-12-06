import XCTest

/// Text boxes in the iPad's drawing box, by touch, as GoodNotes 7.1 has them (measured 2026-10-06):
/// a verse pasted with the system's Paste button and chosen with its side pills, a pill dragged (the
/// words wrap again), the box moved, a tap to type in it, the Text tool's new box, and Paste from a
/// finger held on the page; the lasso's Resize, which scales and turns; and the Object Menu's Front,
/// Bold and size slider. The box's state is read from WOL_DRAWING_DUMP.
final class DrawingTextUITests: XCTestCase {
    var dump: URL!

    override func setUp() {
        super.setUp()
        // These page-edge drags need the landscape drawing workspace. Don't inherit the
        // previous class's orientation (its portrait reader can put a handle at the screen edge).
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    /// Portrait again once the class is done: the next classes touch the screen at points measured
    /// in portrait, and SermonCaptureUITests failed after this class left the iPad in landscape
    /// (2026-10-12, Orientation.swift). Not after each test: the next one turns it back in setUp.
    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    /// The text boxes as the box last wrote them.
    func texts() -> [[String: Any]] { json()["texts"] as? [[String: Any]] ?? [] }

    func wait(_ what: String, timeout: TimeInterval = 8, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — texts now \(texts())")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func drag(_ e: XCUIElement, by d: CGVector) {
        // A pasted box spans the page: its right pill and corner are centred on the canvas
        // edge. Start in their visible inner portion, so UIKit receives the touch on the canvas.
        let from = e.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.25))
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(d))
    }

    func page(_ app: XCUIApplication) throws -> XCUIElement {
        try XCTUnwrap(app.scrollViews.allElementsBoundByIndex.first {
            $0.frame.minX > app.frame.midX && $0.frame.height > 100
        }, "no drawing page beside the reader")
    }

    func endTyping(_ app: XCUIApplication) throws {
        // Use the page's left gutter, outside its text boxes and above the keyboard. A fraction
        // of the whole window can land on a keyboard key after the landscape keyboard opens.
        try page(app).coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.3)).tap()
    }

    func testTextBoxesByTouch() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "text-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // The verse on the pasteboard, as Copy in the chapter puts it; fingers don't write.
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "copytext"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchEnvironment["WOL_PENCIL_ONLY"] = "1"
        // No note left unsaved by an earlier run to reopen (it would ask to finish the drawing first).
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()

        // 1. The system's Paste button: the verse goes on the page, chosen.
        let paste = app.buttons["pasteOntoPage"]
        XCTAssertTrue(paste.waitForExistence(timeout: 30))
        sleep(3)
        paste.tap()
        wait("pasted") { texts().count == 1 }
        XCTAssertTrue((texts()[0]["text"] as? String ?? "").hasSuffix("Romans 8:28 (NASB95)"))
        let box = app.otherElements["Chosen text box"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["objectMenu.more"].waitForExistence(timeout: 5), "no Object Menu above the box")
        shot("pasted and chosen")

        // 2. Its right side, dragged in: narrower, the words wrapped again.
        let wide = texts()[0]["width"] as? Double ?? 0
        drag(app.otherElements["Resize right"], by: CGVector(dx: -150, dy: 0))
        wait("narrower") { (texts().first?["width"] as? Double ?? wide) < wide - 50 }

        // 3. The box, dragged down.
        let top = texts()[0]["y"] as? Double ?? 0
        drag(box, by: CGVector(dx: 0, dy: 120))
        wait("moved") { (texts().first?["y"] as? Double ?? top) > top + 60 }

        XCTAssertTrue(app.otherElements["Resize right"].exists, "the pills stay with the box")
        XCTAssertFalse(app.otherElements["Rotate"].exists, "a tapped box has no turning handle (the lasso's Resize has)")
        shot("resized and moved")

        // 5. A tap on the chosen box types in it; a tap on the page goes back to the box chosen.
        app.otherElements["Chosen text box"].tap()
        let typing = app.textViews["Text box"]
        XCTAssertTrue(typing.waitForExistence(timeout: 5), "no typing box")
        typing.typeText("  Amen")
        shot("typing")
        try endTyping(app)
        // The caret goes where the box was tapped (GoodNotes), here inside the verse.
        wait("typed") { (texts().first?["text"] as? String ?? "").contains("  Amen") }
        wait("typing ended") { !app.textViews["Text box"].exists }
        XCTAssertTrue(app.otherElements["Chosen text box"].waitForExistence(timeout: 5), "back to the box chosen")

        // 6. The Text tool: a tap on the page makes a box to type in.
        app.buttons["Text (tap the page for a text box)"].tap()
        try page(app).coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
        let fresh = app.textViews["Text box"]
        XCTAssertTrue(fresh.waitForExistence(timeout: 5), "the Text tool made no box")
        fresh.typeText("xxNew box")
        shot("a new box")
        try endTyping(app)
        wait("a second box") { texts().count == 2 }
        XCTAssertTrue((texts()[1]["text"] as? String ?? "").hasSuffix("New box"))

        // 7. A finger held on empty page: the page's menu offers Paste.
        wait("typing ended") { !app.textViews["Text box"].exists }
        try page(app).coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.7)).press(forDuration: 1.2)
        let menuPaste = app.menuItems["Paste"]
        XCTAssertTrue(menuPaste.waitForExistence(timeout: 5), "holding a finger on the page offered no Paste")
        shot("page menu")
        menuPaste.tap()
        wait("pasted from the page's menu") { texts().count == 3 }
        shot("three boxes")
    }

    /// The lasso's Resize: a loop over a pasted verse, Resize, then a corner scales it and Rotate
    /// turns it (fingers write here, as before the Pencil has touched the box).
    func testTheLassosResizeScalesAndTurns() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "lasso-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "pastetext,rectangle"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        let box = app.otherElements["Chosen text box"]
        XCTAssertTrue(box.waitForExistence(timeout: 30), "the pasted verse isn't chosen")
        wait("pasted") { texts().count == 1 }
        if json()["mode"] as? String != "lasso" { app.buttons["Lasso (select to move, resize, turn or recolour)"].tap() }
        wait("the lasso") { json()["mode"] as? String == "lasso" }
        let size = texts()[0]["size"] as? Double ?? 0

        // A rectangle dragged round the box (from the page below it) takes it: the dashed box, no
        // pills. Most of the box has to be inside it (2026-10-28: a loop that only grazes a box leaves it).
        // Under load the box's frame came back null for a moment after the lasso was taken up
        // (the release run of 2026-10-06 crashed on an infinite point): wait for a real one.
        wait("the box's frame") { box.exists && !box.frame.isNull && !box.frame.isInfinite && box.frame.width > 0 }
        let frame = box.frame
        let page = app.coordinate(withNormalizedOffset: .zero)
        page.withOffset(CGVector(dx: frame.minX - 8, dy: frame.maxY + 60))
            .press(forDuration: 0.1, thenDragTo: page.withOffset(CGVector(dx: frame.maxX - 4, dy: frame.minY - 12)))
        let lasso = app.otherElements["Lasso selection"]
        XCTAssertTrue(lasso.waitForExistence(timeout: 5), "the loop took nothing")
        XCTAssertFalse(app.otherElements["Resize right"].exists)
        shot("lassoed")

        // Resize: corner squares and Rotate below the box.
        app.buttons["Resize"].tap()
        let rotate = app.otherElements["Rotate"]
        XCTAssertTrue(rotate.waitForExistence(timeout: 5), "Resize showed no Rotate")
        // The pasted box spans the page, so it scales down (it can't grow past the page).
        drag(app.otherElements["Scale from the bottom right"], by: CGVector(dx: -140, dy: -50))
        wait("scaled") { (texts().first?["size"] as? Double ?? size) < size - 4 }
        drag(rotate, by: CGVector(dx: 200, dy: -40))
        wait("turned") { abs(texts().first?["angle"] as? Double ?? 0) > 5 }
        shot("scaled and turned")
    }

    /// The Object Menu: Front, Bold and a size from its slider, on a pasted verse.
    func testObjectMenuFormats() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "menu-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "pastetext"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchEnvironment["WOL_PENCIL_ONLY"] = "1"
        // No note left unsaved by an earlier run to reopen (it would ask to finish the drawing first).
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        let more = app.buttons["objectMenu.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30), "no Object Menu after the paste")
        wait("pasted") { texts().count == 1 }

        more.tap()
        let front = app.buttons["Bring to Front (over the ink)"]
        XCTAssertTrue(front.waitForExistence(timeout: 5))
        front.tap()
        wait("in front") { texts().first?["front"] as? Bool == true }

        app.buttons["Format"].tap()
        let bold = app.switches["Bold"].exists ? app.switches["Bold"] : app.buttons["Bold"]
        XCTAssertTrue(bold.waitForExistence(timeout: 5))
        bold.tap()
        wait("bold") { texts().first?["bold"] as? Bool == true }

        // GoodNotes' Text Size: points, a slider with − and +; Modern 24 pt to start.
        app.buttons["Text size 24"].tap()
        let larger = app.buttons["Larger"]
        XCTAssertTrue(larger.waitForExistence(timeout: 5))
        larger.tap()
        larger.tap()
        wait("26 pt") { abs((texts().first?["size"] as? Double ?? 0) - 26 / 0.6) < 0.2 }
        shot("formatted")
    }
}
