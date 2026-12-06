import XCTest

/// Lane F of the newcomer walkthrough's ideas by touch on the iPad: a note's title typed and saved
/// (idea 6), All notes by kind (58), the handwriting's words corrected (56), and Try one verse (5).
final class FindingUITests: XCTestCase {
    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    /// A copy of the shared QA store of this test's own (`TEST_RUNNER_WOL_QA_STORE`).
    private func launch(_ demo: String, place: String = "Romans 8", extra: [String: String] = [:], copy suffix: String) throws -> XCUIApplication {
        guard let shared = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let store = shared + "-" + suffix
        let fm = FileManager.default
        try? fm.removeItem(atPath: store)
        try fm.copyItem(atPath: shared, toPath: store)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = demo
        app.launchEnvironment["WOL_DEMO_PLACE"] = place
        for (k, v) in extra { app.launchEnvironment[k] = v }
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()
        return app
    }

    func testATitleTypedIsSavedAndLeadsItsCard() throws {
        continueAfterFailure = false
        let app = try launch("note", copy: "title")
        let field = app.textFields["Note title, optional"]
        XCTAssertTrue(field.waitForExistence(timeout: 30), "no title field")
        field.tap()
        if !field.hasFocus { field.tap() }
        // A leading space: the simulator may drop the first key, and the title is tidied.
        field.typeText(" Held by God")
        XCTAssertTrue(app.staticTexts["Unsaved changes"].waitForExistence(timeout: 5))
        app.buttons["Save note"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5), "the note didn't save")
        shot("the title saved", app)
        app.buttons["Close note"].tap()
        XCTAssertTrue(app.staticTexts["Held by God"].waitForExistence(timeout: 5), "the card doesn't lead with the title")
        shot("the card with its title", app)
        // All notes by kind: the new note is typed, so Handwritten leaves it out.
        app.buttons["All notes"].tap()
        let handwritten = app.buttons["Handwritten"]
        XCTAssertTrue(handwritten.waitForExistence(timeout: 5), "no kind of note")
        handwritten.tap()
        XCTAssertFalse(app.staticTexts["Held by God"].waitForExistence(timeout: 2), "a typed note under Handwritten")
        shot("handwritten notes only", app)
        app.buttons["Typed"].tap()
        XCTAssertTrue(app.staticTexts["Held by God"].waitForExistence(timeout: 5))
    }

    func testTheHandwritingsWordsAreCorrected() throws {
        continueAfterFailure = false
        let app = try launch("handwritten=Held by God/Grace upon grace,wait,wait,wait,wait,open",
                             extra: ["WOL_HANDWRITING_DELAY": "0"], copy: "handwriting")
        let correct = app.buttons["Correct…"]
        XCTAssertTrue(correct.waitForExistence(timeout: 60), "the handwriting wasn't read")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Searched as recognized'")).firstMatch.exists)
        shot("searched as recognized", app)
        correct.tap()
        if !app.staticTexts["Words for this handwriting"].waitForExistence(timeout: 3) { correct.tap() }
        XCTAssertTrue(app.staticTexts["Words for this handwriting"].waitForExistence(timeout: 5), "no correction sheet")
        let words = app.textViews.firstMatch
        words.tap()
        words.typeText(" today")
        shot("correcting", app)
        app.buttons["Save my words"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Searched as your words'")).firstMatch.waitForExistence(timeout: 5),
                      "the correction isn't what's searched")
        shot("searched as your words", app)
    }

    func testTryOneVerseIsOfferedAndWalked() throws {
        continueAfterFailure = false
        // Since lane w1-frontdoor the walk is offered at the front door's foot (its own tip retired).
        let app = try launch("", place: "John 3", extra: ["WOL_HINTS": "frontDoor"], copy: "walk")
        let start = app.buttons["frontDoor.tryOneVerse"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "not offered")
        start.tap()
        if start.waitForExistence(timeout: 2) { start.tap() }
        XCTAssertTrue(app.staticTexts["Choose a verse"].waitForExistence(timeout: 5), "no first step")
        shot("step 1", app)
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.staticTexts["Give the verse a colour"].waitForExistence(timeout: 5), "Skip didn't move on")
        XCTAssertTrue(app.staticTexts["Saved in your study"].exists, "the step doesn't say it writes to the study")
        app.buttons["End"].tap()
        XCTAssertFalse(app.staticTexts["Give the verse a colour"].waitForExistence(timeout: 2), "End didn't end it")
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
