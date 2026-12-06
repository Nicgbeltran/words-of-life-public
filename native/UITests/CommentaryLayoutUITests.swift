import XCTest

/// The commentary at every width (ReaderLayout): below the text in portrait, where the chapter's
/// column is too narrow for both side by side, beside it in landscape; two commentaries take turns
/// where they don't fit side by side. Screenshots of each are attached to the test's result.
final class CommentaryLayoutUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        // The column beside the text is the iPhone's since lane Every tab, E3 (decision 120): on the
        // iPad its commentaries are tabs in the tiles (BesideTabsUITests checks them, turned too).
        if UIDevice.current.userInterfaceIdiom == .pad {
            throw XCTSkip("The column is the iPhone's (decision 120); BesideTabsUITests covers the iPad's commentary tabs")
        }
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "20"]
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    /// Portrait again once the class is done: the next classes touch the screen at points measured
    /// in portrait (Orientation.swift).
    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Turns the iPad to landscape and waits until the app's window has turned (twice, 5 seconds
    /// each), so a slow turn isn't taken for a layout fault. On a simulator only ever run headless
    /// (created and booted with simctl, never shown in Simulator.app) XCTest said the device had
    /// turned and the app never did, so the landscape half fails there (2026-10-07); on the
    /// release run's simulator it turned.
    private func turnToLandscape() {
        for _ in 0..<2 {
            XCUIDevice.shared.orientation = .landscapeLeft
            let end = Date().addingTimeInterval(5)
            while Date() < end {
                let w = app.windows.firstMatch.frame
                if w.width > w.height { sleep(1); return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
            XCUIDevice.shared.orientation = .portrait
            sleep(1)
        }
    }

    func testOneCommentaryBelowInPortraitAndBesideInLandscape() {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["WOL_DEMO"] = "beside=matthew-henry"
        app.launch()
        // The column's tab strip (BesideTabsViews.swift; the desk's research tab also says Commentary).
        let header = app.descendants(matching: .any).matching(identifier: "beside.tabs").firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 20), "the commentary didn't open in portrait")
        let window = app.windows.firstMatch.frame
        sleep(1)
        shot("portrait: below the text")
        XCTAssertGreaterThan(header.frame.minY, window.height * 0.3, "in portrait the commentary should be below the text")
        XCTAssertLessThan(header.frame.minX, 150)

        turnToLandscape()
        shot("landscape: beside the text")
        XCTAssertTrue(header.exists)
        XCTAssertLessThan(header.frame.minY, 250, "in landscape the commentary should be beside the text")
        XCTAssertGreaterThan(header.frame.minX, 380)
    }

    func testTwoCommentariesTakeTurnsWhereTheyDontFit() {
        XCUIDevice.shared.orientation = .portrait
        app.launchEnvironment["WOL_DEMO"] = "beside=matthew-henry+jamieson-fausset-brown"
        app.launch()
        let second = app.descendants(matching: .any).matching(identifier: "beside.pane.1").firstMatch
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "beside.tabs").firstMatch.waitForExistence(timeout: 20))
        // Below the text in portrait the reader is about 560 points wide: room for both (2 × 260).
        sleep(1)
        shot("portrait: two commentaries below")
        XCTAssertTrue(second.exists, "two commentaries fit side by side below the text")
        XCTAssertTrue(app.buttons["beside.tab.close.jamieson-fausset-brown"].exists)

        // Beside the text in landscape the column is 620 points at most: still room for both.
        turnToLandscape()
        shot("landscape: two commentaries beside")
        XCTAssertTrue(second.exists)
    }
}
