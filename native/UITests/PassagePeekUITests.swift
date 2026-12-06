import XCTest

/// Peek, pin and return: a cross-reference opens over the chapter instead of leaving it; Open goes
/// there and Back returns with the same verses selected; Add to note puts it in the open note.
final class PassagePeekUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        // Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // This run only: the commentary closed (its long text fills the test's view of the screen).
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private var firstCrossReference: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'John 3:18'")).firstMatch
    }

    /// The selection's cross references: the selection bar's Cross refs opens them in the commentary
    /// tab's band (lane Cross refs in the column; the notes column's strip before), nine of them on
    /// Romans 8:1 in the QA store.
    @discardableResult
    private func showCrossReferences() -> Bool {
        if firstCrossReference.waitForExistence(timeout: 2), firstCrossReference.isHittable { return true }
        let chip = app.buttons["selection-crossrefs"]
        guard chip.waitForExistence(timeout: 5) else { return false }
        chip.tap()
        return firstCrossReference.waitForExistence(timeout: 5) && firstCrossReference.isHittable
    }

    func testPeekOpenAndBack() {
        app.launchEnvironment["WOL_DEMO"] = "select=1,reveal"
        app.launch()
        XCTAssertTrue(app.buttons["This chapter"].waitForExistence(timeout: 20))
        // A note left open by another test shows its editor: the chapter's side has the references.
        if !firstCrossReference.waitForExistence(timeout: 3) { app.buttons["This chapter"].tap() }
        XCTAssertTrue(showCrossReferences(), "the strip didn't go to the cross-references")
        firstCrossReference.tap()
        let open = app.buttons["Open"]
        if !open.waitForExistence(timeout: 3) { firstCrossReference.tap() }  // a first tap after launch can be lost
        XCTAssertTrue(open.waitForExistence(timeout: 5), "the cross-reference didn't open a peek")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].exists, "the peek left the chapter")
        sleep(1)
        shot("peek over Romans 8")
        open.tap()
        XCTAssertTrue(app.buttons["John 3. Go to a passage"].waitForExistence(timeout: 5), "Open didn't go to John 3")
        let back = app.buttons["Back to Romans 8:1"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no Back after the jump")
        shot("John 3 with Back")
        back.tap()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 5), "Back didn't return")
        XCTAssertTrue(app.staticTexts["Romans 8:1"].waitForExistence(timeout: 5), "Back didn't keep the selection")
    }

    func testAddToNoteFromAPeek() {
        // A new note on Romans 8:1 with words typed (DebugScene's note step), then a cross-reference into it.
        app.launchEnvironment["WOL_DEMO"] = "note,reveal"
        app.launch()
        // The note's editor fills the notes column; the chapter's cross-references are a tap away.
        let chapter = app.buttons["This chapter"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 20))
        chapter.tap()
        if !firstCrossReference.waitForExistence(timeout: 3) { chapter.tap() }
        XCTAssertTrue(showCrossReferences(), "This chapter didn't show the cross-references")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Writing on Romans 8:1'")).firstMatch.exists)
        firstCrossReference.tap()
        let add = app.buttons["Add to note"]
        if !add.waitForExistence(timeout: 3) { firstCrossReference.tap() }
        XCTAssertTrue(add.waitForExistence(timeout: 5), "the peek has no Add to note while a note is open")
        add.tap()
        let added = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Added John 3:18'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5), "Add to note didn't say it added the passage")
        shot("added to the note")
        // Back to the note: it has the passage's words and reference.
        app.buttons["Note"].tap()
        let editor = app.textViews.matching(NSPredicate(format: "value CONTAINS 'John 3:18–19 (NASB95)'")).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "the note doesn't have the passage")
    }

    /// New window from a peek: the passage in a window of its own (its own Back, panels and
    /// note), the chapter it came from left as it was in the first.
    func testANewWindowFromAPeek() {
        app.launchEnvironment["WOL_DEMO"] = "select=1,reveal"
        app.launch()
        XCTAssertTrue(app.buttons["This chapter"].waitForExistence(timeout: 20))
        if !firstCrossReference.waitForExistence(timeout: 3) { app.buttons["This chapter"].tap() }
        XCTAssertTrue(showCrossReferences(), "the strip didn't go to the cross-references")
        firstCrossReference.tap()
        let newWindow = app.buttons["New window"]
        if !newWindow.waitForExistence(timeout: 3) { firstCrossReference.tap() }
        XCTAssertTrue(newWindow.waitForExistence(timeout: 5), "the peek has no New window on iPad")
        newWindow.tap()
        XCTAssertTrue(app.buttons["John 3. Go to a passage"].waitForExistence(timeout: 10), "the new window isn't at John 3")
        sleep(1)
        shot("a new window at John 3")
        XCTAssertFalse(app.buttons["Back to Romans 8:1"].exists, "the new window has a Back of its own")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == 'John 3:18–19' OR label == 'John 3:18-19'")).firstMatch.exists,
                      "the new window has the passage selected")
        // Closed again (⌘W): iPadOS brings a window back at the next launch, in front, and the next
        // test then started in it, at John 3 (testPeekOpenAndBack, 2026-10-06).
        // The simulator drops a test's first key: Escape (nothing to close) takes that place.
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        sleep(1)
        app.typeKey("w", modifierFlags: .command)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.buttons["John 3. Go to a passage"])
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 8), .completed, "⌘W didn't close the new window")
    }
}
