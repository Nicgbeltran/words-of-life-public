import XCTest

/// Memory beside an unfinished drawing, and over it in an actual narrow iPad window.
/// Each test owns a fresh scratch study beside TEST_RUNNER_WOL_QA_STORE. NASB95 is imported
/// from the simulator copy's Documents/Import. No real study data or licensed text is in fixtures.
final class MemoryDrawingUITests: XCTestCase {
    private var app: XCUIApplication!
    private var store: String!
    private var dump: URL!
    private var windowed = false
    private let words = " Memory navigation must keep these unfinished words."

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        store = base + "-memory-drawing-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        dump = URL(fileURLWithPath: store).appending(path: "memory-drawing-dump.json")
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "drawing,today"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-besideOpen", "NO", "-drawingTypedWordsOpen", "NO",
                                "-drawingBesideShare", "0.5", "-unsavedNote:" + store, ""]
        letKeyboardPromptPass()
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        app?.terminate()
        if windowed { multitasking("fullScreenApps") }
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ name: String, timeout: TimeInterval = 8) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("Missing: " + name)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.lifetime = .keepAlways; add(tree)
            XCTFail(name)
        }
        return element
    }

    private func wait(_ name: String, until condition: () -> Bool) {
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        shot("Timed out: " + name)
        XCTFail(name)
    }

    private func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private func launchDrawing() {
        app.launch()
        require(app.buttons["saveAndClose"], "unfinished drawing", timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        wait("the drawing has loaded its sample ink") { !(json()["strokes"] as? [Any] ?? []).isEmpty }
    }

    private func typeWordsAndWrite() -> [String: Any] {
        let fold = require(app.buttons["typedWords"], "typed words")
        fold.tap()
        let text = app.textViews["The note’s words"]
        if !text.waitForExistence(timeout: 3) { fold.tap() }
        require(text, "unfinished words editor").tap()
        text.typeText(words)
        XCTAssertTrue((text.value as? String ?? "").contains(words))
        fold.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 3))
        // A tap on the pen in hand opens its settings over the page (where the stroke below would
        // land, once the narrow box's head took two rows, decision 93): take it up only if it isn't.
        let pen = require(app.buttons["Pen (an even line)"], "the pen")
        if !pen.isSelected { pen.tap() }
        let before = (json()["strokes"] as? [Any] ?? []).count
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let frame = app.windows.firstMatch.frame.intersection(screen.frame)
        let start = screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.minX + frame.width * 0.72, dy: frame.minY + frame.height * 0.68))
        let end = screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.minX + frame.width * 0.90, dy: frame.minY + frame.height * 0.70))
        start.press(forDuration: 0.05, thenDragTo: end)
        wait("the finger stroke is in the unfinished drawing") { (json()["strokes"] as? [Any] ?? []).count > before }
        // Unsaved ink: the box's one button reads Done (Close with nothing to save; lane S2 step 2).
        require(app.buttons.matching(NSPredicate(format: "identifier == 'saveAndClose' AND label == 'Done'")).firstMatch, "unsaved ink still responds")
        return json()
    }

    private func assertPreserved(_ before: [String: Any]) throws {
        require(app.buttons["saveAndClose"], "the same unfinished drawing still answers")
        // The debug dump runs twice a second. Read a frame after the navigation, not a stale one.
        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        let after = json()
        for key in ["request", "controller"] {
            let identity = try XCTUnwrap(before[key] as? String)
            XCTAssertFalse(identity.isEmpty)
            XCTAssertEqual(after[key] as? String, identity, "Memory must retain the drawing's \(key)")
        }
        for key in ["strokes", "texts"] {
            let old = try JSONSerialization.data(withJSONObject: XCTUnwrap(before[key]), options: [.sortedKeys])
            let kept = try JSONSerialization.data(withJSONObject: XCTUnwrap(after[key]), options: [.sortedKeys])
            XCTAssertEqual(kept, old, "Memory must preserve all \(key)")
        }
        app.buttons["typedWords"].tap()
        let text = require(app.textViews["The note’s words"], "words after returning")
        XCTAssertTrue((text.value as? String ?? "").contains(words))
        app.buttons["typedWords"].tap()
    }

    private func openFromToday() {
        let open = require(app.buttons["memory.today.open"], "Today's Open Memory")
        let scroll = app.scrollViews.containing(.button, identifier: "memory.today.open").firstMatch
        // A drag well inside the page: `swipeUp` starts 5 points above the scroll view's bottom, which
        // under Windowed Apps is the window's own edge, and iPadOS takes it as resizing the window.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        for _ in 0..<12 {
            if open.isHittable { break }
            let page = require(scroll, "Today's scroll view").frame
            screen.withOffset(CGVector(dx: page.midX, dy: page.minY + page.height * 0.75))
                .press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: page.midX, dy: page.minY + page.height * 0.2)))
        }
        XCTAssertTrue(open.isHittable)
        open.tap()
        if !any("memory.page").waitForExistence(timeout: 3), open.exists && open.isHittable { open.tap() }
        require(any("memory.page"), "Memory while drawing")
        require(app.buttons["memory.add.button"], "Memory actually answers")
        XCTAssertGreaterThanOrEqual(require(app.textFields["memory.add.field"], "reference field").frame.height, 44)
    }

    /// Back to writing, once it is in the window and takes a tap. On 2026-11-04 and 11-28 the button was there to a
    /// query and stood 347 points off the window's left edge, the folded panel's own place, for over 2 seconds after
    /// the panel had been asked for: a stale frame, or a panel that never came in (an app bug). So this waits its 8
    /// seconds and then fails with what was on screen; it never presses the shortcut again or taps by a point.
    private func tapBackToWriting(_ step: String) {
        let back = require(app.buttons["memory.drawing.backToWriting"], "Back to writing, " + step)
        let end = Date().addingTimeInterval(8)
        var frame = back.frame, window = app.windows.firstMatch.frame
        var ready = window.intersects(frame) && back.isHittable
        while !ready, Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            frame = back.frame
            window = app.windows.firstMatch.frame
            ready = window.intersects(frame) && back.isHittable
        }
        guard ready else {
            shot("Back to writing not in the window, " + step)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.lifetime = .keepAlways; add(tree)
            let page = any("memory.page")
            XCTFail("Back to writing never came into the window after \(step): the button at \(frame), the window \(window), "
                    + "Memory's page \(page.exists ? "at \(page.frame), hittable \(page.isHittable)" : "not there")")
            return
        }
        back.tap()
    }

    func testMemoryBesideUnfinishedDrawingKeepsWordsInkAndCanvas() throws {
        launchDrawing()
        XCTAssertTrue(any("Divider between the app and the drawing box").exists)
        let before = typeWordsAndWrite()
        openFromToday()
        shot("Memory beside the unfinished drawing")
        require(app.buttons["memory.back"], "back to the reader").tap()
        require(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch, "the reader beside the drawing")
        try assertPreserved(before)
        app.typeKey("m", modifierFlags: [.command, .shift]) // Go › Memory
        require(any("memory.page"), "Go Memory beside the drawing")
        require(app.buttons["memory.back"], "Memory's back button").tap()
        try assertPreserved(before)
    }

    func testMemoryOverNarrowUnfinishedDrawingKeepsWordsInkAndCanvas() throws {
        multitasking("windowedApps")
        windowed = true
        launchDrawing()
        // Resize the real window while the keyboard is away, as EditingStressUITests does.
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let bounds = screen.frame
        for _ in 0..<5 {
            let frame = settledFrame(of: app.windows.firstMatch, "the window")
            if frame.width < 740 { break }
            let from = screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.maxX - 6, dy: frame.maxY - 6))
            let to = screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: min(frame.minX + 700, bounds.maxX - 8), dy: min(frame.minY + 900, bounds.maxY - 8)))
            from.press(forDuration: 0.5, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
            require(app.buttons["saveAndClose"], "drawing responds after resizing")
        }
        XCTAssertLessThan(settledFrame(of: app.windows.firstMatch, "the window").width, 740, "the test must reach ChapterOver")
        let before = typeWordsAndWrite()
        let show = require(app.buttons["Show Bible"], "Show Bible in the narrow drawing")
        show.tap()
        if !app.buttons["memory.today.open"].waitForExistence(timeout: 3) { show.tap() }
        openFromToday()
        shot("Memory over the narrow unfinished drawing")
        tapBackToWriting("Memory opened from Today")
        try assertPreserved(before)
        // Go must bring the panel back even while it is closed, retaining the same canvas.
        app.typeKey("m", modifierFlags: [.command, .shift])
        require(any("memory.page"), "Go Memory reopens the folded drawing panel")
        require(app.buttons["memory.add.button"], "Memory answers in the narrow panel")
        tapBackToWriting("Go Memory")
        try assertPreserved(before)
    }

    private func multitasking(_ choice: String) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 3) { settings.swipeUp() }
        require(row, "Multitasking & Gestures").tap()
        let button = require(settings.buttons["com.apple.settings.multitaskingAndGestures." + choice], choice)
        if !button.isSelected { button.tap() }
        settings.terminate()
    }
}
