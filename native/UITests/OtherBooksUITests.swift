import XCTest

/// W1-63: a text opens in the book reader; regular-width text chips use the existing tile action.
/// WOL_DEMO=library=other opens the list on the isolated study supplied by the runner.
final class OtherBooksUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ReleaseGate.isOn("WOL_OTHER_BOOKS") else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_OTHER_BOOKS=1")
        }
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_QA_STORE to an isolated study with the reference library")
        }
        try ReleaseGate.requireIPadStack()
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .phone ? .portrait : .landscapeLeft
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO"] = "library=other"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func reveal(_ chip: XCUIElement) {
        XCTAssertTrue(chip.waitForExistence(timeout: 30), "the text chip is loaded")
        let scroll = app.scrollViews.containing(.button, identifier: chip.identifier).firstMatch
        for _ in 0..<8 where !chip.isHittable { scroll.swipeUp() }
        XCTAssertTrue(chip.isHittable, "the text chip is visible")
    }

    func testAChipOpensItsBookAndAnotherTextOpensInANewTile() throws {
        app.launch()
        let douay = app.buttons["other-text-TOB-DRA"]
        reveal(douay)
        douay.tap()
        let douayHead = app.staticTexts["Tobit · Douay"].firstMatch
        XCTAssertTrue(douayHead.waitForExistence(timeout: 10), "Tobit · Douay opened")
        XCTAssertTrue(douayHead.isHittable, "the opened book is on screen")
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(douay.waitForNonExistence(timeout: 8), "the list sheet closed over the book")
            return
        }
        // The list remains a tab; bring it forward to use another text chip's context menu.
        let list = app.buttons["tab.page:lib/otherbooks"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        list.tap()
        let kjv = app.buttons["other-text-TOB-KJVA"]
        reveal(kjv)
        kjv.press(forDuration: 1.0)
        let newTile = app.buttons["Open in a New Tile"]
        XCTAssertTrue(newTile.waitForExistence(timeout: 8))
        newTile.tap()
        let kjvHead = app.staticTexts["Tobit · KJV"].firstMatch
        XCTAssertTrue(kjvHead.waitForExistence(timeout: 10), "the second text has its own tile")
        // Splitting the tile can scroll Douay's tab out of view. Close the list through its menu
        // so Douay comes to the front without depending on the strip's scroll position or its ×.
        list.tap()
        list.press(forDuration: 1.0)
        let closeTab = app.buttons["Close Tab"].firstMatch
        XCTAssertTrue(closeTab.waitForExistence(timeout: 8))
        closeTab.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 10), "the list tab closed")
        XCTAssertTrue(douayHead.waitForExistence(timeout: 10), "Douay is showing in the first tile")
        XCTAssertTrue(kjvHead.waitForExistence(timeout: 10), "KJV stays in the new tile")
        XCTAssertTrue(douayHead.isHittable && kjvHead.isHittable, "both book headings are on screen")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "Two Tobit texts in tiles"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
