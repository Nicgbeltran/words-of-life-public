import XCTest

/// All notes in the iPad's notes column: Select's bar fits the column, and a held card chooses
/// everything up to it (the Mac's Shift-click).
final class NotesListUITests: XCTestCase {
    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func testChoosingCardsInTheNarrowColumn() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = ""
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
        // Two notes to choose from (DebugScene's note and save steps, each launch one more).
        for _ in 0..<2 {
            app.launchEnvironment["WOL_DEMO"] = "note,save"
            app.launch()
            // The editor's "Saved", which stays: the three-second "Note saved" can come and go
            // before launch() returns (2026-10-06).
            XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 20), "the note wasn't saved")
            app.terminate()
        }
        app.launchEnvironment["WOL_DEMO"] = ""
        app.launch()
        let all = app.buttons["All notes"]
        XCTAssertTrue(all.waitForExistence(timeout: 20))
        all.tap()
        if !app.switches["Select"].waitForExistence(timeout: 3) && !app.buttons["Select"].exists { all.tap() }
        let select = app.switches["Select"].exists ? app.switches["Select"] : app.buttons["Select"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        select.tap()
        XCTAssertTrue(app.staticTexts["Tap cards to choose them"].waitForExistence(timeout: 5))
        let cards = app.images.matching(identifier: "circle")
        XCTAssertGreaterThanOrEqual(cards.count, 2)
        cards.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["1 chosen"].waitForExistence(timeout: 5))
        let last = app.images.matching(identifier: "circle").element(boundBy: app.images.matching(identifier: "circle").count - 1)
        last.press(forDuration: 1.0)
        let upTo = app.buttons["Choose up to here"]
        XCTAssertTrue(upTo.waitForExistence(timeout: 5), "holding a card has no Choose up to here")
        upTo.tap()
        let chosen = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' chosen'")).firstMatch
        XCTAssertTrue(chosen.waitForExistence(timeout: 5))
        XCTAssertNotEqual(chosen.label, "1 chosen", "the range wasn't chosen")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "select in the notes column"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
