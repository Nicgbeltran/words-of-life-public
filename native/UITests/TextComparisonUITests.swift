import XCTest

/// The Translations tab's comparison and stepping through Bibles on the iPad (TextComparisonView.swift,
/// BibleSwitcher.swift): a red dot tapped opens the base's words there and closes again; ⌥⌘→ on a
/// keyboard puts the next Bible with the chapter on the page and ⌥⌘← brings NASB95 back. Runs on a
/// scratch store (TEST_RUNNER_WOL_QA_STORE) whose simulator copy has Scripture and a library.sqlite3
/// with versions of the chapter; TEST_RUNNER_WOL_COMPARE_DEMO names the steps (the versions to
/// compare), e.g. "bible=NASB95,select=28,compare=ALPHA+BETA+GAMMA,column=context,reveal" for the lane's made-up
/// fixture, and TEST_RUNNER_WOL_COMPARE_NEXT the first Bible after NASB95 there ("Alpha"; BSB in the
/// real library) (docs/lanes/bible-compare-links.md).
final class TextComparisonUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        letKeyboardPromptPass()
    }

    func testARedDotOpensTheBasesWordsAndTheKeysStepTheBible() throws {
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = env["WOL_COMPARE_DEMO"] ?? "bible=NASB95,select=28,compare=BSB+KJV+YLT,column=context,reveal"
        app.launch()

        let mode = app.descendants(matching: .any)["translations.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 60), "the Translations group isn't open in the study column")
        let dot = app.links["•"].firstMatch
        XCTAssertTrue(dot.waitForExistence(timeout: 20), "no red dot: no version differs from the base here")
        dot.tap()
        let callout = app.descendants(matching: .any)["compare.callout"]
        XCTAssertTrue(callout.waitForExistence(timeout: 5), "tapping a red dot didn't open the base's words")
        dot.tap()
        XCTAssertTrue(callout.waitForNonExistence(timeout: 5), "tapping it again didn't close them")

        // The page's Bible by the keyboard (the simulator drops the first key: Escape first).
        let menu = app.descendants(matching: .any)["bibleMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertTrue(menu.label.hasPrefix("NASB95"), menu.label)
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        // A key the simulator drops is sent again (it dropped the first one after the taps above).
        func press(_ key: XCUIKeyboardKey, until done: (String) -> Bool) -> Bool {
            for _ in 0..<3 {
                app.typeKey(key, modifierFlags: [.command, .option])
                let deadline = Date.now.addingTimeInterval(3)
                while Date.now < deadline {
                    if done(menu.label) { return true }
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            return false
        }
        func press(_ key: XCUIKeyboardKey, until label: String) -> Bool { press(key, until: { $0.hasPrefix(label) }) }
        // The next Bible with the chapter, whichever the library holds next (the ESV since its
        // MacArthur text came in; BSB before): another Bible than NASB95 on the page.
        if let next = env["WOL_COMPARE_NEXT"] {
            XCTAssertTrue(press(XCUIKeyboardKey.rightArrow, until: next), "⌥⌘→ didn't put \(next) on the page: \(menu.label)")
        } else {
            XCTAssertTrue(press(XCUIKeyboardKey.rightArrow, until: { !$0.hasPrefix("NASB95") }), "⌥⌘→ didn't change the page's Bible: \(menu.label)")
        }
        XCTAssertTrue(press(XCUIKeyboardKey.leftArrow, until: "NASB95"), "⌥⌘← didn't bring NASB95 back: \(menu.label)")
        // The app still answers.
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
    }
    /// W1-32: the selection's More › Compare translations opens the comparison on those verses, with
    /// its head saying how many versions it compares with which base.
    func testCompareTranslationsFromTheSelectionsMore() throws {
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "bible=NASB95,select=28,reveal"
        app.launch()

        let more = app.descendants(matching: .any)["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 60), "no selection bar")
        let compare = app.buttons["selection-compare"]
        for _ in 0..<3 where !compare.exists {  // the simulator drops the first touch after launch
            more.tap()
            _ = compare.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(compare.exists, "More has no Compare translations")
        compare.tap()
        let head = app.descendants(matching: .any)["compare.head"]
        XCTAssertTrue(head.waitForExistence(timeout: 20), "the comparison didn't open")
        XCTAssertTrue(head.label.hasPrefix("Comparing "), head.label)
        XCTAssertTrue(head.label.hasSuffix("with NASB95"), head.label)
        XCTAssertTrue(app.descendants(matching: .any)["translations.mode"].exists)
    }
}
