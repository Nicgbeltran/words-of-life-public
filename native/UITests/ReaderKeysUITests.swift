import XCTest

/// The reader on the iPad, driven as a finger and a keyboard would (XCUITest), on a scratch store:
/// holding a verse number takes the selection to it, H and ⌘Z work while the chapter has the
/// keyboard, and the menu bar's shortcuts work with the sidebar hidden (portrait).
final class ReaderKeysUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        letKeyboardPromptPass()
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        // Portrait (the coordinates below are measured in it), turning only when it isn't: setting
        // it when it already is left the menu bar's shortcuts without a window to go to.
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("reader-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_READER_TARGETS"] = targets.path
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // This run only: the text size the coordinates below were measured at, and no commentary
        // beside the text (the commentary tests leave two open, which made each chapter slow
        // enough to draw that a shortcut seemed lost, 2026-10-06).
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
        // The page's look the coordinates were measured in (decision 62), whatever a run before chose.
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
    }

    private func launch(_ demo: String) {
        app.launchEnvironment["WOL_DEMO"] = demo
        app.launch()
    }

    /// The simulator sends a test's keys to the app only after a first touch in it, and drops the
    /// first key: tap the chapter's left margin, beside the words (a tap on a word opens its card,
    /// decision 94), then press Escape (nothing to close).
    private func focus() {
        point(12, 600).tap()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        sleep(1)
    }

    /// A shortcut, pressed once more if the simulator dropped it (it does now and then): only
    /// while `still` shows nothing changed, so a late first press can't count twice.
    @discardableResult
    private func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags, until done: XCUIElement, still: XCUIElement) -> Bool {
        app.typeKey(key, modifierFlags: modifiers)
        if done.waitForExistence(timeout: 6) { return true }
        if still.exists { app.typeKey(key, modifierFlags: modifiers) }
        return done.waitForExistence(timeout: 5)
    }

    /// A point in the window, in points from its top left.
    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Find a letter in the current layout instead of keeping coordinates from an older design.
    private func target(_ name: String) throws -> XCUICoordinate {
        for _ in 0..<40 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2 { return point(xy[0], xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("No reader touch target \(name)")
        throw NSError(domain: "ReaderKeysUITests", code: 1)
    }

    /// The next chapter, after reading far down this one, opens at its top: verse 1 in view under the
    /// head, never the old chapter's offset (the new-user walk, READING-1, 2026-10-20: Acts 2 opened at
    /// v10, Acts 3 at v18; the reset ran before the new text was laid out and didn't hold).
    func testTheNextChapterOpensAtItsTop() throws {
        launch("topline=20")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 20))
        sleep(2)
        let next = app.buttons["Next chapter: Romans 9"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), "the head's next-chapter arrow")
        try? FileManager.default.removeItem(at: targets)
        next.tap()
        XCTAssertTrue(app.buttons["Romans 9. Go to a passage"].waitForExistence(timeout: 10))
        sleep(2)
        let verse1 = try target("verse-1").screenPoint
        XCTAssertGreaterThan(verse1.y, 0, "verse 1 is above the page: the old chapter's offset was kept")
        XCTAssertLessThan(verse1.y, 450, "verse 1 is far down: the old chapter's offset was kept (\(verse1.y))")
    }

    func testHoldingAVerseNumberExtendsTheSelection() throws {
        launch("select=1,reveal")
        XCTAssertTrue(app.staticTexts["Romans 8:1"].waitForExistence(timeout: 20))
        // Hold the actual verse number after the page has laid out.
        try target("verse-4").press(forDuration: 0.8)
        let range = app.staticTexts.matching(NSPredicate(format: "label == 'Romans 8:1–4' OR label == 'Romans 8:1-4'")).firstMatch
        XCTAssertTrue(range.waitForExistence(timeout: 5), "the selection didn't run to verse 4")
    }

    func testKeysWorkWhileTheChapterHasTheKeyboard() throws {
        launch("")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 20))
        focus()
        // Hold a word ("condemnation", verse 1, beside the chapter's numeral): iOS selects it and
        // the chapter takes the keyboard.
        try target("word-1").press(forDuration: 0.9)
        XCTAssertTrue(app.staticTexts["Romans 8:1"].waitForExistence(timeout: 5), "holding a word didn't select it")
        // H highlights it in the last style: the More menu then has a change to undo.
        app.typeKey("h", modifierFlags: [])
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "More: copy")).firstMatch
        more.tap()
        // The first tap may only close iOS's own menu (Copy, Look Up…) that holding the word opened.
        if !app.buttons["Undo highlight change"].waitForExistence(timeout: 2) { more.tap() }
        XCTAssertTrue(app.buttons["Undo highlight change"].waitForExistence(timeout: 5), "the More menu didn't open")
        XCTAssertTrue(app.buttons["Undo highlight change"].isEnabled, "H didn't highlight the selected word")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        // Back in the chapter, ⌘Z undoes it.
        try target("word-1").press(forDuration: 0.9)
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Highlight change undone"].waitForExistence(timeout: 5), "⌘Z didn't undo the highlight H made")
    }

    func testMenuShortcutsWorkWithTheSidebarHidden() {
        launch("")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 20))
        focus()
        XCTAssertTrue(press("]", .command, until: app.buttons["Romans 9. Go to a passage"], still: app.buttons["Romans 8. Go to a passage"]),
                      "⌘] didn't go to the next chapter")
        XCTAssertTrue(press("[", [.command, .option], until: app.buttons["Acts 1. Go to a passage"], still: app.buttons["Romans 9. Go to a passage"]),
                      "⌥⌘[ didn't go to the previous book")
        // Today's way back names the chapter it goes back to (newcomer idea 67; it was "Reader").
        let backToActs = app.buttons["Back to Acts 1"]
        XCTAssertTrue(press("t", [.command, .shift], until: backToActs, still: app.buttons["Acts 1. Go to a passage"]),
                      "⇧⌘T didn't open Today")
        // ⌘] from Today: the reader again, a chapter on. Leaving Today draws the chapter afresh,
        // and the simulator now and then repeats the key meanwhile (Acts 3, in one run of three;
        // alone it passed), so a chapter or two on is what's asked.
        let onward = app.buttons.matching(NSPredicate(format: "label IN {'Acts 2. Go to a passage', 'Acts 3. Go to a passage'}")).firstMatch
        XCTAssertTrue(press("]", .command, until: onward, still: backToActs),
                      "⌘] from Today didn't open the reader")
    }
}
