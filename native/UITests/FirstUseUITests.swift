import XCTest

/// A newcomer's first minutes on the iPad (docs/newcomer-walkthrough.md ideas 2, 3, 4 and 7): the
/// tips above the chapter, one after the other; the toolbar's names; a note on a chapter that has
/// none; tags added with Add, said to be waiting until they are.
final class FirstUseUITests: XCTestCase {
    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func testTipsAChapterNoteAndItsTags() throws {
        continueAfterFailure = false
        guard let shared = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        // A copy of its own beside the shared store: earlier tests in a run leave a note or ink in
        // progress there, which reopens at launch and hides the empty chapter's actions; and this
        // test's note on Psalms 117 mustn't be there next time.
        let store = shared + "-first-use"
        let fm = FileManager.default
        try? fm.removeItem(atPath: store)
        try fm.copyItem(atPath: shared, toPath: store)
        for name in (try? fm.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? fm.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = ""
        // A chapter with no notes in a scratch store (others' runs write notes on Romans 8).
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Psalms 117"
        app.launchEnvironment["WOL_HINTS"] = "show"
        // Button names as a newcomer's study has them: on by themselves (lane w1-frontdoor, S2).
        app.launchEnvironment["WOL_BUTTON_NAMES"] = "auto"
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()

        // 1. The front door first (lane w1-frontdoor, S1): Study a passage offers Read closely above
        // the chapter, and Not now writes nothing and puts the offer away.
        let passage = app.buttons["frontDoor.studyPassage"]
        XCTAssertTrue(passage.waitForExistence(timeout: 30), "no front door")
        shot("the front door", app)
        passage.tap()
        if passage.waitForExistence(timeout: 2) { passage.tap() }
        let notNow = app.buttons["frontDoor.offer.notNow"]
        XCTAssertTrue(notNow.waitForExistence(timeout: 10), "no study offered")
        XCTAssertTrue(app.buttons["frontDoor.offer.start"].exists, "Read closely can't be started")
        shot("Read closely offered", app)
        notNow.tap()
        XCTAssertFalse(notNow.waitForExistence(timeout: 2), "the offer stayed")

        // 2. How a verse number selects its verse; put away with Got it.
        let gotIt = app.buttons["Got it"]
        XCTAssertTrue(gotIt.waitForExistence(timeout: 10), "no verse-number tip")
        shot("the verse-number tip", app)
        gotIt.tap()
        if app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Tap a verse number'")).firstMatch.waitForExistence(timeout: 2) { gotIt.tap() }

        // Names beside the icons with no tip to ask: on the iPad the head's ‹ and Aa have
        // "Previous" and "Reader options". The iPhone's head has only ‹ ›, the chip and ⋯.
        if UIDevice.current.userInterfaceIdiom != .phone {
            let named = app.staticTexts.matching(NSPredicate(format: "label IN %@", ["Previous", "Reader options"])).firstMatch
            XCTAssertTrue(named.waitForExistence(timeout: 5), "the toolbar shows no names for a newcomer")
            shot("the toolbar with names", app)
            // The glosses' colours (the margin shows on the iPad): Got it.
            let colours = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Lines in copper'")).firstMatch
            if colours.waitForExistence(timeout: 5) { gotIt.tap() }
        }

        // 3. The chapter has no notes: a hint, and + Note › Typed on the whole chapter (lane
        // w1-navigation, S7: the empty chapter's own Note on Psalms 117 button went into + Note).
        XCTAssertFalse(app.buttons["Note on Psalms 117"].exists, "no fifth way to start a note")
        let add = app.buttons["yourWriting.newNote"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "no + Note")
        add.tap()
        let whole = app.buttons["Typed"].firstMatch
        if !whole.waitForExistence(timeout: 3) { add.tap() }
        XCTAssertTrue(whole.waitForExistence(timeout: 5), "no + Note › Typed")
        whole.tap()
        XCTAssertTrue(app.staticTexts["New note"].waitForExistence(timeout: 5), "no new note")

        // 4. Tags (under the words, in File in…): typed ones wait, said so, until Add.
        let fileIn = app.buttons["noteEditor.fileIn"].firstMatch
        XCTAssertTrue(fileIn.waitForExistence(timeout: 5), "no File in… under the words")
        let field = app.textFields["Add tags, commas between"]
        if !field.exists { fileIn.tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        // A leading comma: the simulator may drop the test's first key, and an empty tag is no tag.
        field.typeText(", assurance, hope")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Not added yet'")).firstMatch.waitForExistence(timeout: 5),
                      "typed tags weren't said to be waiting")
        shot("tags waiting", app)
        app.buttons["Add"].tap()
        XCTAssertTrue(app.buttons["Remove tag assurance"].waitForExistence(timeout: 5), "no #assurance chip")
        XCTAssertTrue(app.buttons["Remove tag hope"].exists, "no #hope chip")
        shot("tags added", app)
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
