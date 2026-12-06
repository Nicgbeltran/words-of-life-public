import XCTest

/// The meaning flow on iPad and iPhone, including a 402-point portrait phone. Uses only the
/// caller's scratch store. No launch setting stands in for the meaning or rename interactions.
final class HighlightMeaningsUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch study") }
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "discard,select=28,reveal"
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO", "-unsavedNote:" + store, ""]
        app.launch()
        XCTAssertTrue(app.buttons["Add note"].firstMatch.waitForExistence(timeout: 30))
    }
    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }
    private func highlighter() {
        if !app.buttons["Styles"].firstMatch.isHittable {
            let button = app.buttons["Highlight: colours and styles"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 8)); button.tap()
        }
    }
    private func key() {
        highlighter()
        app.buttons["Styles"].firstMatch.tap()
        let item = app.buttons["Meanings…"].firstMatch
        let menu = app.collectionViews.firstMatch
        for i in 0..<16 where !item.isHittable { if i < 8 { menu.swipeDown() } else { menu.swipeUp() } }
        XCTAssertTrue(item.exists); item.tap()
        let back = app.buttons["Back to Meanings"].firstMatch
        if back.waitForExistence(timeout: 2) { back.tap() }
        XCTAssertTrue(app.textFields["meaning-name"].firstMatch.waitForExistence(timeout: 8))
    }
    func testMeaningRenameKeepsOldNameOnHighlightInSearch() {
        highlighter()
        let holy = app.buttons["Highlight meaning Holy"].firstMatch
        XCTAssertTrue(holy.waitForExistence(timeout: 8)); holy.tap()
        key()
        let edit = app.buttons["edit-meaning/holy"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5)); edit.tap()
        let name = app.textFields["meaning-name"].firstMatch
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (name.value as? String ?? "").count) + "Set apart")
        app.buttons["Save meaning"].tap()
        XCTAssertTrue(app.staticTexts["Set apart"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        // The iPad's sidebar opens from the strip; the iPhone's is the Browse tab.
        let search = app.buttons["search.sidebar"].firstMatch
        let sidebar = app.buttons["tabs.sidebar"].firstMatch
        if !search.waitForExistence(timeout: 2) {
            if sidebar.exists { sidebar.tap() } else if app.buttons["Browse"].exists { app.buttons["Browse"].tap() }
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap()
        let field = app.textFields["search.field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8)); field.tap(); field.typeText("highlight: Holy\n")
        XCTAssertTrue(app.staticTexts["Holy"].firstMatch.waitForExistence(timeout: 8), "the highlight keeps the name assigned before the rename")
        XCTAssertTrue(app.staticTexts["search.count"].firstMatch.exists)
    }
    func testReviewCanReopenAndJustColourKeepsTheAppResponsive() {
        key()
        app.buttons["What your colours mean"].firstMatch.tap()
        let just = app.buttons["Just colour"].firstMatch
        if just.waitForExistence(timeout: 4) { just.tap() }
        let back = app.buttons["Back to Meanings"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8)); back.tap()
        XCTAssertTrue(app.textFields["meaning-name"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.textFields["meaning-name"].firstMatch.waitForNonExistence(timeout: 6))
    }
}
