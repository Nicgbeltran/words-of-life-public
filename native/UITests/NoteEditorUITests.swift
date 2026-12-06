import XCTest

/// The note editor without its markers (docs/native-plan.md decision 77), typed on the iPad's
/// keyboard: ⌘B on and off, typing on at a bold word's end, ← and → one shown character a press
/// past hidden markers, and Backspace beside them taking a letter, never a marker. The note's text
/// (the text view's value) keeps its `**` throughout. Run on a scratch store with Scripture
/// imported (TEST_RUNNER_WOL_QA_STORE); the note is made by DebugScene's `sermonink` and opened.
final class NoteEditorUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "20", "-noteEditorMarkup", "NO"]
        XCUIDevice.shared.orientation = .landscapeLeft
        // A new simulator's first key brings SpringBoard's "… Keyboard Detected" notice, which
        // goes by itself; XCUITest's own handler then fails looking for its Cancel button.
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in
            alert.label.contains("Keyboard Detected")
        }
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// Portrait again once the class is done: the next classes touch the screen at points measured
    /// in portrait (Orientation.swift).
    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func key(_ k: XCUIKeyboardKey, _ flags: XCUIElement.KeyModifierFlags = [], times: Int = 1) {
        for _ in 0..<times { app.typeKey(k.rawValue, modifierFlags: flags) }
    }

    func testTypingArrowsAndCommandBAsIfTheMarkersWerentThere() {
        app.launchEnvironment["WOL_DEMO"] = "sermonink,open"
        app.launch()
        let text = app.textViews["note-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        func value() -> String { text.value as? String ?? "" }
        // The value, once the app has caught up with the keys (it can lag a moment behind them).
        func starts(_ prefix: String) -> Bool {
            let deadline = Date().addingTimeInterval(4)
            while !value().hasPrefix(prefix) && Date() < deadline { usleep(200_000) }
            return value().hasPrefix(prefix)
        }
        // The simulator drops the first key and touch after launch (and a new one shows its
        // keyboard notice then, for a moment).
        key(.escape)
        sleep(3)
        text.tap()
        if !((text.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) { text.tap() }
        key(.upArrow, .command)
        app.typeText("Grace ")
        key(.leftArrow)
        key(.leftArrow, [.shift, .alternate])
        app.typeKey("b", modifierFlags: .command)
        XCTAssertTrue(starts("**Grace** "), value())
        shot("⌘B on the selected word: bold, its markers faint round the selection")

        // → leaves the cursor inside the run after its last letter: typing carries on bold.
        key(.rightArrow)
        app.typeText("!")
        XCTAssertTrue(starts("**Grace!** "), value())
        // ⌘B with nothing selected: what's typed next is plain.
        app.typeKey("b", modifierFlags: .command)
        app.typeText(" is")
        XCTAssertTrue(starts("**Grace!** is "), value())
        shot("the cursor past the bold word, no markers in sight")

        // Three presses of ←: s, i and the space, one shown character each (none sticks on the
        // hidden **), leaving the cursor after "!", inside the run.
        key(.leftArrow, times: 3)
        app.typeText("?")
        XCTAssertTrue(starts("**Grace!?** is "), value())

        // → past the space, then Backspace twice: the space, then the "?" (not a hidden *).
        key(.rightArrow)
        // (The on-screen keyboard's delete key, as typed at a sermon: deleteBackward.)
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2))
        XCTAssertTrue(starts("**Grace!**is "), value())
        XCTAssertTrue(value().contains("[✎ drawing 1]"), "the drawing's placeholder stays whole")
        shot("Backspace beside the hidden markers took the letter")

        // Nothing unsaved left for the next launch to bring back (DebugScene's `discard`).
        app.terminate()
        app.launchEnvironment["WOL_DEMO"] = "discard"
        app.launch()
        XCTAssertTrue(app.textViews["note-text"].waitForExistence(timeout: 30))
        XCTAssertFalse((app.textViews["note-text"].value as? String ?? "").hasPrefix("**Grace"), "the typed words should be gone")
        app.terminate()
    }

    /// Whether the note's text has the keyboard (the text view's own focus, as XCUITest sees it).
    private func focused(_ text: XCUIElement, within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if (text.value(forKey: "hasKeyboardFocus") as? Bool) == true { return true }
            usleep(200_000)
        } while Date() < deadline
        return false
    }

    /// A new note takes the first key at once (lane ni-fixes, W1-03): Note on the selection bar, and
    /// ⇧⌘N, open the note editor with the cursor in its text, so the first character typed with no
    /// tap is the note's first (until then the editor opened without the keyboard and the first
    /// keys went nowhere). Write by hand never takes the keyboard: its page is for the Pencil.
    func testANewNoteTakesTheFirstKeyAtOnce() {
        app.launchEnvironment["WOL_DEMO"] = "discard,select=28,reveal"
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .phone { XCUIDevice.shared.orientation = .portrait }
        let add = app.buttons["Add note"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 30), "Note on the selection bar")
        // The simulator drops the first key and touch after launch (and a new one shows its keyboard
        // notice then, for a moment).
        key(.escape)
        sleep(3)
        if !add.exists { app.terminate(); app.launch(); XCTAssertTrue(add.waitForExistence(timeout: 30)) }
        add.tap()
        let text = app.textViews["note-text"]
        if !text.waitForExistence(timeout: 5) { add.tap() }
        XCTAssertTrue(text.waitForExistence(timeout: 10), "the note editor")
        XCTAssertTrue(focused(text, within: 5), "the new note's text has the keyboard, with no tap")
        shot("Note: the cursor in the new note")
        app.typeText("Grace first")
        let typed = NSPredicate(format: "value BEGINSWITH 'Grace first'")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: typed, evaluatedWith: text)], timeout: 6), .completed,
                       "the first key typed is the note's first: \(text.value as? String ?? "")")
        app.terminate()
        app.launchEnvironment["WOL_DEMO"] = "discard"
        app.launch()
        sleep(3)
        app.terminate()
    }

    /// ⇧⌘N on the selection: the same as Note. Where the simulator's keys don't reach the app's
    /// menu (no hardware keyboard connected to it), it says so and skips.
    func testShiftCommandNTakesTheFirstKeyToo() throws {
        let text = app.textViews["note-text"]
        app.launchEnvironment["WOL_DEMO"] = "discard,select=20,reveal"
        app.launch()
        XCTAssertTrue(app.buttons["Add note"].firstMatch.waitForExistence(timeout: 30))
        // No Escape here: it would put the selection away, and ⇧⌘N needs it. A tap on the bar's
        // verse (plain text, which does nothing) gives the window the keys; the simulator drops the
        // first keys after launch, so again while no editor has come.
        sleep(3)
        let verse = app.staticTexts["8:20"].firstMatch
        if verse.waitForExistence(timeout: 5) { verse.tap() }
        sleep(1)
        for _ in 0..<4 where !text.exists {
            app.typeKey("n", modifierFlags: [.command, .shift])
            _ = text.waitForExistence(timeout: 4)
        }
        if !text.waitForExistence(timeout: 6) {
            app.terminate()
            throw XCTSkip("⇧⌘N never reached the app's menu on this simulator (its keys come from the on-screen keyboard)")
        }
        XCTAssertTrue(focused(text, within: 5), "⇧⌘N's new note has the keyboard")
        app.typeText("Called")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "value BEGINSWITH 'Called'"), evaluatedWith: text)], timeout: 6),
                       .completed, "⇧⌘N: the first key is the note's first: \(text.value as? String ?? "")")
        app.terminate()
        app.launchEnvironment["WOL_DEMO"] = "discard"
        app.launch()
        sleep(3)
        app.terminate()
    }

    /// Write by hand: the box opens for the Pencil, and the note's text doesn't take the keyboard.
    func testWriteByHandLeavesTheKeyboardAlone() {
        let text = app.textViews["note-text"]
        app.launchEnvironment["WOL_DEMO"] = "discard,select=12,reveal"
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .phone { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.buttons["Add note"].firstMatch.waitForExistence(timeout: 30), "the selection bar")
        key(.escape)
        sleep(3)
        // On the bar, or under its More on a narrow one (the iPhone).
        var byHand = app.buttons["Write by hand"].firstMatch
        if !(byHand.exists && byHand.isHittable) {
            let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More: copy'")).firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 5), "the bar's More")
            more.tap()
            byHand = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Write by hand' OR label BEGINSWITH 'Write by Hand'")).firstMatch
        }
        XCTAssertTrue(byHand.waitForExistence(timeout: 6), "Write by hand")
        byHand.tap()
        sleep(3)
        XCTAssertFalse(text.exists && focused(text, within: 2), "Write by hand leaves the keyboard alone")
        shot("Write by hand: no keyboard")
        // Closed with nothing written, the box takes its new note with it (closeDrawingBox).
        let close = app.buttons["Close"].firstMatch
        if close.waitForExistence(timeout: 5) { close.tap() }
        sleep(1)
        app.terminate()

        // Nothing unsaved left for the next launch to bring back.
        app.launchEnvironment["WOL_DEMO"] = "discard"
        app.launch()
        sleep(3)
        app.terminate()
    }
}
