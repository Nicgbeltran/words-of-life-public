import XCTest

/// Lane H by touch in the iPad simulator (docs/native-plan.md, the sermon extras decision): the
/// church's outline kept with a sermon and read beside the text, a pasted one added, a page from a
/// template, and the resume card's Continue. On a scratch store with Scripture imported; the demo
/// sermons and made-up outlines come from DebugScene's sermon-demo and h-… steps.
final class SermonExtrasUITests: XCTestCase {
    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// Scrolls the notes column until the element can be tapped.
    func reach(_ e: XCUIElement, in app: XCUIApplication) {
        // SwiftUI can enumerate the rail after the notes List; use the column's position.
        guard let column = app.collectionViews.allElementsBoundByIndex.max(by: { $0.frame.minX < $1.frame.minX }) else {
            XCTFail("no notes column"); return
        }
        for _ in 0..<12 where !(e.exists && e.isHittable) { column.swipeUp() }
        XCTAssertTrue(e.exists && e.isHittable, "can't reach \(e)")
    }

    func launch(_ steps: String, place: String = "Romans 8") throws -> XCUIApplication {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = place
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        return app
    }

    func testTheChurchsOutlineAndATemplatePageByTouch() throws {
        continueAfterFailure = false
        let app = try launch("sermon-demo,sermon=Held by God,h-outline-text")
        // 1. The pasted outline is kept with the sermon and reads beside the text.
        let header = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'church’s outline (1)'")).firstMatch
        XCTAssertTrue(app.staticTexts["Passages cited (4)"].waitForExistence(timeout: 30), "no sermon page")
        // The redesigned header and fields can put this section below the visible List rows.
        reach(header, in: app)
        XCTAssertTrue(app.descendants(matching: .any)["outline-reader"].waitForExistence(timeout: 10), "the outline isn't beside the text")
        shot("an outline beside the text")

        // 2. Paste another: the sheet, its words typed, kept.
        let paste = app.buttons["outline-paste"]
        reach(paste, in: app)
        paste.tap()
        let words = app.textViews["outline-text"]
        if !words.waitForExistence(timeout: 5) { paste.tap() }
        XCTAssertTrue(words.waitForExistence(timeout: 5), "no paste sheet")
        words.tap()
        words.typeText("1. Called\n2. Kept")
        shot("pasting an outline")
        app.buttons["outline-keep"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'church’s outline (2)'")).firstMatch.waitForExistence(timeout: 10),
                      "the pasted outline wasn't kept")

        // 3. A page from a template: the sermon's box opens on it, in its tab.
        let template = app.buttons["sermon-template"]
        reach(template, in: app)
        shot("the capture's buttons, Template beside them")
        template.tap()
        let pqa = app.buttons["Points / Questions / Application"]
        if !pqa.waitForExistence(timeout: 5) { template.tap() }
        XCTAssertTrue(pqa.waitForExistence(timeout: 5), "no template menu")
        pqa.tap()
        let saveAndClose = app.buttons["saveAndClose"]
        XCTAssertTrue(saveAndClose.waitForExistence(timeout: 15), "the drawing box didn't open")
        XCTAssertTrue(SermonBoxJourney.tab(app).waitForExistence(timeout: 5), "the box isn't in the sermon's tab")
        shot("a page from a template, in the sermon's tab")

        // 4. Its printed headings aren't writing: untouched, there's nothing to save (DrawingSheet.pageBlank):
        //    no "Not saved yet" and no recovery copy. The save status is either absent or says the page
        //    is already in the study (the template's page is made there). A sermon's page has one Done
        //    that never reads Close (lane w1-launch-sermon, S12), so what's saved shows in the save
        //    status beside it, not in Done's label.
        XCTAssertEqual(saveAndClose.label, "Done", "a sermon's page has one Done")
        let status = app.descendants(matching: .any)["drawingSaveStatus"]
        let untouched = status.exists ? status.label : ""
        XCTAssertTrue(untouched.isEmpty || untouched.hasPrefix("Saved in your study"),
                      "an untouched template page has something to save: \(untouched)")
        let notSaved = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Not saved yet'")).firstMatch
        XCTAssertFalse(notSaved.exists, "an untouched template page says Not saved yet")
        // A line written on it is writing: now there's something to save, and the status says where
        // it is (not saved yet, a recovery copy, or saved). Upper left, where the page is whether the
        // box fills the window or shares it with the outline's tile below (lane turn-keeps-tiles: the
        // keyboard pasting the outline no longer moves that tile to the right).
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.36))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.40, dy: 0.38)))
        // The status moves off what the untouched page said: Not saved yet, a recovery copy, or saved at a time.
        let moved = NSPredicate(format: "exists == true AND label != %@", untouched)
        expectation(for: moved, evaluatedWith: status)
        waitForExpectations(timeout: 8)
        shot("a line written on the template page")
        saveAndClose.tap()
    }

    func testTheResumeCardContinuesTheSermon() throws {
        continueAfterFailure = false
        let app = try launch("sermon-demo,h-resume", place: "John 3")
        let continueButton = app.buttons["resume-continue"]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 30), "no resume card")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Held by God'")).firstMatch.exists)
        shot("the resume card")
        continueButton.tap()
        if continueButton.exists { continueButton.tap() }  // the simulator drops the first touch after launch
        let done = app.buttons["saveAndClose"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Continue did not open the box")
        XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10))
        // The sermon's tab stands in front of the reader. Done brings that reader back,
        // where Continue must have restored the place read beside this sermon.
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        let back = app.buttons["sermonReaderBarWrite"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Romans"].exists || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Romans'")).firstMatch.exists,
                      "the reader isn't at the place read beside it")
        XCTAssertFalse(continueButton.exists, "answered: the card is gone")
        shot("continued: the sermon and Romans 8:28")
        back.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Back to writing did not open the box")
        XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10))
    }
}
