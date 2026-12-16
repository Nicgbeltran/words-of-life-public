import XCTest

/// Run against an isolated simulator with the reference library and a study installed.
/// The commentary preference also widens the Today column: testing only its narrow
/// default missed the layout feedback loop (docs/verification.md, 2026-10-12).
final class TodayNavigationUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        letKeyboardPromptPass()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testTodayRemainsResponsiveAndReturnsToBible() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_TODAY_REGRESSION") else {
            throw ReleaseGate.skip("Prepare an isolated simulator; set TEST_RUNNER_WOL_TODAY_REGRESSION=1")
        }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // The kept Beside column becomes a tile once on each install (`AppModel.columnsBroughtKey`), so Barnes opened here
        // only if nothing had launched the app on this simulator before. Each pass now says which it is. First the page
        // with nothing beside it (the two-column page); then the pass this test is for, Barnes open beside a narrow
        // Today (docs/verification.md, 2026-10-12).
        for commentary in ["NO", "YES"] {
            app.launchArguments = ["-besideOpen", commentary, "-besideColumns", "(barnes)",
                                   "-columnBroughtIntoTiles", commentary == "YES" ? "NO" : "YES"]
            XCUIDevice.shared.orientation = .portrait
            app.launch()
            // The window drawn before any key (a ⌘⇧T during a slow first draw went nowhere).
            XCTAssertTrue(app.buttons["tab.bible"].waitForExistence(timeout: 30), "the Bible's tab")
            app.buttons["tab.bible"].firstMatch.tap()  // the app's first touch, before any key
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            if commentary == "YES" {
                XCTAssertTrue(app.descendants(matching: .any)["tab.page:column/barnes"].firstMatch.waitForExistence(timeout: 8),
                              "Barnes must be open beside Today: the layout this pass checks")
            }
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = orientation
                var began = Date()
                app.typeKey("t", modifierFlags: [.command, .shift])
                let back = app.staticTexts["Read today"].firstMatch  // Today showing (a tab since decision 118)
                // The simulator can drop the first key after a launch or a relaunch (as the soak test
                // knows): once more only while the Bible still answers, never turning a hang into a pass.
                if !back.waitForExistence(timeout: 3), app.buttons["tab.bible"].firstMatch.exists {
                    began = Date()  // timed from the press that was taken
                    app.typeKey("t", modifierFlags: [.command, .shift])
                }
                XCTAssertTrue(back.waitForExistence(timeout: 8), "Today must answer its navigation controls")
                XCTAssertLessThan(Date().timeIntervalSince(began), 8, "Opening Today must not stall the app")
                XCTAssertTrue(app.staticTexts["Read today"].exists)
                XCTAssertTrue(app.buttons["Read on"].firstMatch.exists, "Install the reference library: an empty Today misses the failure")
                if commentary == "NO", orientation == .landscapeLeft {
                    // The page's own count: on 2026-12-01 the day's devotional ran long enough that
                    // "Practise and think" no longer started the second column, though there were two.
                    let columns = app.descendants(matching: .any)
                        .matching(NSPredicate(format: "identifier IN %@", ["today.columns.2", "today.columns.3"])).firstMatch
                    XCTAssertTrue(columns.waitForExistence(timeout: 4), "Exercise the two-column layout")
                }
                // Rotate while the page is open, crossing its one/two-column boundary.
                XCUIDevice.shared.orientation = orientation == .portrait ? .landscapeLeft : .portrait
                XCTAssertTrue(back.waitForExistence(timeout: 8), "Rotation must leave Today responsive")
                let scroll = app.scrollViews.containing(.staticText, identifier: "Read today").firstMatch
                XCTAssertTrue(scroll.exists)
                scroll.swipeUp()
                XCTAssertTrue(back.waitForExistence(timeout: 8), "Scrolling must leave navigation usable")
                app.buttons["tab.bible"].firstMatch.tap()
                XCTAssertTrue(back.waitForNonExistence(timeout: 4), "The Bible's tab must take Today's place")
            }
            app.terminate()
        }
        #endif
    }
}
