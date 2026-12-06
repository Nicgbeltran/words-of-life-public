import XCTest

/// The retained form-button regression: Edit › New instead must not also submit the form.
/// Meanings… replaces My styles…; new meanings must appear in the selection key immediately.
final class HighlightStylesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "discard,select=28,reveal"
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO", "-unsavedNote:" + store, ""]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// The Styles menu, on the selection bar or under its highlight button where the bar is narrow.
    private func openStyles() {
        let styles = app.buttons["Styles"].firstMatch
        if !(styles.exists && styles.isHittable) {
            let button = app.buttons["Highlight: colours and styles"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10), "the bar's highlight button")
            button.tap()
        }
        XCTAssertTrue(styles.waitForExistence(timeout: 8), "Styles")
        styles.tap()
        if !app.collectionViews.firstMatch.waitForExistence(timeout: 3) { styles.tap() }
    }

    /// A menu item, scrolled to (the Styles menu holds 70 styles and more).
    @discardableResult
    private func reveal(_ label: String) -> XCUIElement {
        let item = app.buttons[label].firstMatch
        let menu = app.collectionViews.firstMatch
        for i in 0..<16 where !(item.exists && item.isHittable) {
            if i < 8 { menu.swipeDown() } else { menu.swipeUp() }
        }
        return item
    }

    func testMeaningsFormButtonsStayOpenForANewMeaning() {
        app.launch()
        XCTAssertTrue(app.buttons["Add note"].firstMatch.waitForExistence(timeout: 30), "the selection bar on Romans 8:28")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        sleep(2)
        openStyles()
        let mine = reveal("Meanings…")
        XCTAssertTrue(mine.exists, "Meanings… in Styles")
        mine.tap()
        let back = app.buttons["Back to Meanings"].firstMatch
        if back.waitForExistence(timeout: 2) { back.tap() }
        let name = app.textFields["meaning-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Meanings' form")
        name.tap()
        name.typeText("Gap test")
        app.buttons["Add meaning"].tap()
        let edit = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "edit-")).firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 6), "the saved style, with Edit")
        edit.tap()
        let instead = app.buttons["New instead"].firstMatch
        XCTAssertTrue(instead.waitForExistence(timeout: 6))
        instead.tap()
        sleep(2)
        shot("New instead: a new style's form, still open")
        XCTAssertTrue(app.buttons["Add meaning"].exists, "the form stays open for a new style")
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '1–40'")).firstMatch.exists,
                       "no complaint about a name nobody saved")
        XCTAssertTrue(app.textFields["meaning-name"].firstMatch.exists)
        app.buttons["Done"].firstMatch.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.buttons["Add meaning"].firstMatch)
        waitForExpectations(timeout: 6)

        // The key is updated at once, and built-in styles keep their appearance labels.
        sleep(1)
        let chip = app.buttons["Highlight meaning Gap test"].firstMatch
        if !chip.exists { app.buttons["Highlight: colours and styles"].firstMatch.tap() }
        let keyRow = app.scrollViews.containing(.button, identifier: "Highlight meaning Gap test").firstMatch
        for _ in 0..<5 where !chip.isHittable { keyRow.swipeLeft() }
        XCTAssertTrue(chip.waitForExistence(timeout: 6), "the new meaning in the highlighter")
        openStyles()
        shot("Gap test in the key")
        XCTAssertTrue(reveal("Box — shows as a highlight").exists, "Box says how it shows")
        XCTAssertTrue(reveal("Underline").exists, "a style drawn as named keeps its name")
        shot("the Styles menu says how each style shows")
        reveal("Underline").tap()
        XCTAssertTrue(app.buttons["Add note"].firstMatch.waitForExistence(timeout: 8) || app.textViews.firstMatch.exists, "the app still answers")
    }
}
