import XCTest

/// Reader options (decision 62) on the iPad, by touch, on a scratch store: the toolbar's Aa (or its
/// place in the toolbar's overflow menu, where the reader is narrow) opens the panel, and Dark and
/// White turn the page whatever the simulator is set to.
final class ReaderOptionsUITests: XCTestCase {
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
        app.launchEnvironment["WOL_DEMO"] = ""
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTheOptionsOpenFromTheToolbarAndTurnThePage() {
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        sleep(2)
        let options = app.buttons["readerOptions"]
        if options.waitForExistence(timeout: 3), options.isHittable {
            options.tap()
        } else {
            // Narrow: the toolbar's overflow menu (…) has it as an item.
            let more = app.buttons.matching(NSPredicate(format: "label == 'More' OR identifier == 'More'")).firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 5), "the toolbar's overflow button")
            more.tap()
            let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reader options'")).firstMatch
            if !item.waitForExistence(timeout: 3) { more.tap() }  // the first tap after launch can be dropped
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Reader options in the overflow menu")
            item.tap()
        }
        let dark = app.buttons["Dark"]
        XCTAssertTrue(dark.waitForExistence(timeout: 5), "the panel didn't open")
        XCTAssertTrue(app.buttons["Light"].isSelected, "Light is the first choice")
        shot("Reader options open")
        dark.tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: dark)
        waitForExpectations(timeout: 5)
        shot("Dark chosen")
        // Iowan Old Style from the list, then back to Light.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Iowan Old Style'")).firstMatch.tap()
        app.buttons["Light"].tap()
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: app.buttons["Light"])
        waitForExpectations(timeout: 5)
        shot("Light again, in Iowan")
        // As it was, for the next class on this simulator.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Charter'")).firstMatch.tap()
    }
}
