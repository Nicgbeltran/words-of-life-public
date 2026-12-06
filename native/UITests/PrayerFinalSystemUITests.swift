import XCTest

/// The orchestrator runs this on an isolated iPad simulator with synthetic data.
final class PrayerFinalSystemUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }
    func testPrivacyDestinationsOpensImplementedReminderSettings() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixture: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_UI_TESTS"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_PRAYER_UI_TESTS=1 and a synthetic TEST_RUNNER_WOL_QA_STORE")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let folder = URL(fileURLWithPath: root).appending(path: "final-system-ui-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        defer { app.terminate(); try? FileManager.default.removeItem(at: folder) }
        app.launchEnvironment = ["WOL_STORE_DIR": folder.path, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0",
                                 "WOL_DEMO": "prayer-page", "WOL_PRAYER_ZONE": "UTC", "WOL_PRAYER_INSTANT": "1791806400"]
        app.launchArguments = ["-besideOpen", "NO"]
        app.launch()
        XCTAssertTrue(app.staticTexts["prayer-hand-saved"].waitForExistence(timeout: 30), "The populated fixture must finish before navigating")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let privacy = app.buttons["Privacy destinations"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 8)); privacy.tap()
        let privacyPanel = app.navigationBars["Privacy destinations"]
        if !privacyPanel.waitForExistence(timeout: 2), privacy.isHittable { privacy.tap() }
        XCTAssertTrue(privacyPanel.waitForExistence(timeout: 8))
        let settings = app.buttons["prayer.privacy.reminder-settings"]
        // Form rows are lazy on iPad. Scroll the presented form before expecting an
        // offscreen button; tapping the underlying Privacy button dismisses its popover.
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 8))
        for _ in 0..<6 {
            if settings.exists && settings.isHittable { break }
            form.swipeUp()
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        XCTAssertTrue(settings.isHittable); settings.tap()
        let disclosure = app.buttons["Quiet prayer reminders"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 8)); disclosure.tap()
        XCTAssertTrue(app.switches["prayer-reminders-enabled"].waitForExistence(timeout: 8), "The current reminder controls must answer from the privacy route")
        #endif
    }
}
