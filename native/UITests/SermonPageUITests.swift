import XCTest

/// A sermon's page in the iPad's notes column, by touch (App/SermonModel.swift, docs/native-plan.md
/// decision 55): Add reference only on a selected verse cites it, a typed page goes into My study
/// and the page shows it, a main point's menu moves it with its notes, and Back to writing returns
/// to the sermon's handwriting. On a scratch store with Scripture imported; the demo
/// sermons are made by DebugScene's sermon-demo.
final class SermonPageUITests: XCTestCase {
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
    func reach(_ e: XCUIElement, in app: XCUIApplication, up: Bool = false) {
        guard let column = app.collectionViews.allElementsBoundByIndex.max(by: { $0.frame.minX < $1.frame.minX }) else {
            XCTFail("no notes column"); return
        }
        for _ in 0..<12 where !(e.exists && e.isHittable) {
            if up { column.swipeDown() } else { column.swipeUp() }
        }
        XCTAssertTrue(e.exists && e.isHittable, "can't reach \(e)")
    }

    /// The sidebar's Sermons I heard: the demo sermons as cards, and New sermon starting one dated
    /// today, open on its scroll with its typed page a tap away.
    func testTheSidebarStartsASermon() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "sermon-demo"
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO"]
        app.launch()
        // The sidebar starts hidden on the iPad: its button brings it.
        let toggle = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'")).firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 30), "no sidebar button")
        toggle.tap()
        let new = app.buttons["New sermon"]
        if !new.waitForExistence(timeout: 5) { toggle.tap() }
        XCTAssertTrue(new.waitForExistence(timeout: 5), "no Sermons I heard in the sidebar")
        XCTAssertTrue(app.staticTexts["Held by God"].exists || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Held by God'")).firstMatch.exists)
        shot("the sidebar's sermons")
        new.tap()
        let done = app.buttons["saveAndClose"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "New sermon didn't open its box")
        XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10))
        XCTAssertTrue(done.isHittable)
        let context = app.buttons["sermonWritingContext"]
        XCTAssertTrue(context.label.contains("Sermon, "), "the box isn't named for the new sermon: " + context.label)
        // Done stays in the sermon; its page is on the reader's bar, with Back to writing first.
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
        let title = app.buttons["sermonReaderBarTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 15)); title.tap()
        XCTAssertTrue(app.buttons["sermonPageBackToWriting"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Passages cited"].exists)
        shot("a new sermon")
    }

    func testASermonByTouch() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "sermon-demo,sermon=first,select=1,reveal"
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO"]
        app.launch()

        // 1. The page, with its four passages cited.
        XCTAssertTrue(app.staticTexts["Passages cited (4)"].waitForExistence(timeout: 30), "no sermon page")
        shot("the sermon's page")

        // The shelf, from the page's header: every sermon as a card, the day first.
        app.buttons["All the sermons you heard"].tap()
        XCTAssertTrue(app.staticTexts["Sermons I heard"].waitForExistence(timeout: 5), "no shelf")
        shot("the shelf of sermons")
        // Sermons I heard is a tab (lane Every tab): closed from its menu.
        closeTab("page:sermons")
        XCTAssertTrue(app.staticTexts["Passages cited (4)"].waitForExistence(timeout: 5), "opening the shelf closed the current sermon")

        // 2. Add reference only on the selected verse: a fifth citation, nothing quoted.
        let refOnly = app.buttons["Add reference only"]
        XCTAssertTrue(refOnly.waitForExistence(timeout: 10), "no Add reference only in the selection bar")
        refOnly.tap()
        // The simulator can drop the first touch after the shelf's sheet closes. Citing is
        // idempotent, so retry once when the list has not received the new passage.
        if !app.staticTexts["Passages cited (5)"].waitForExistence(timeout: 3) { refOnly.tap() }
        XCTAssertTrue(app.staticTexts["Passages cited (5)"].waitForExistence(timeout: 5), "Romans 8:1 wasn't cited")

        // 3. A typed page in My study: the editor opens on it, named by the sermon and part.
        let type = app.buttons["sermon-type-study"]
        reach(type, in: app)
        type.tap()
        let heading = app.buttons.matching(NSPredicate(format: "label CONTAINS 'My study'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "the editor doesn't name the sermon's part")
        // The note's text view, in the notes column (the chapter's is the first).
        XCTAssertTrue(app.textViews.element(boundBy: 1).waitForExistence(timeout: 5))
        let editor = app.textViews.element(boundBy: app.textViews.count - 1)
        editor.tap()
        sleep(1)
        editor.typeText("Typed on the iPad in My study")
        app.buttons["Save note"].tap()
        XCTAssertTrue(app.staticTexts["Saved"].waitForExistence(timeout: 5))
        shot("a page typed in My study")
        app.buttons["Close note"].tap()
        let typed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Typed on the iPad in My study'")).firstMatch
        XCTAssertTrue(app.staticTexts["Passages cited (5)"].waitForExistence(timeout: 5) || typed.waitForExistence(timeout: 5),
                      "closing the page didn't go back to the sermon")
        reach(typed, in: app)

        // 4. The second main point, held: it moves up with its notes.
        let point = app.staticTexts["Nothing can separate us from His love"]
        reach(point, in: app, up: true)
        point.press(forDuration: 1.2)
        let up = app.buttons["Move this point (and its notes) up"]
        if !up.waitForExistence(timeout: 3) { point.press(forDuration: 1.2) }
        XCTAssertTrue(up.waitForExistence(timeout: 5), "a main point's menu has no Move up")
        up.tap()
        sleep(1)
        shot("the second point moved up")

        // 5. The typed page's handwriting entry opens the sermon's box in its tab.
        let hand = app.buttons["sermonPageBackToWriting"]
        reach(hand, in: app, up: true); hand.tap()
        let done = app.buttons["saveAndClose"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), "no sermon box")
        XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10))
        shot("writing by hand in the sermon")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15))
    }
}

extension SermonPageUITests {
    /// Closes a page's tab from its menu (lane Every tab).
    func closeTab(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let app = XCUIApplication()
        let tab = app.descendants(matching: .any).matching(identifier: "tab." + id).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 8), "no tab \(id)", file: file, line: line)
        for _ in 0..<3 {
            tab.press(forDuration: 1.0)
            let close = app.buttons["Close Tab"].firstMatch
            if close.waitForExistence(timeout: 4) { close.tap(); return }
        }
        XCTFail("no Close Tab in \(id)'s menu", file: file, line: line)
    }
}
