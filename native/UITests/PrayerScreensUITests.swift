import XCTest

/// A real Prayed tap followed by a terminated-process relaunch, using only an empty scratch
/// study and made-up fixtures. DebugScene seeds once; the second launch only opens the page.
final class PrayerScreensUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testPrayedSurvivesColdRelaunchWithoutReseedingOrChangingTheSavedHand() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic prayer regression: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_UI_TESTS"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Run Debug with TEST_RUNNER_WOL_PRAYER_UI_TESTS=1 and TEST_RUNNER_WOL_QA_STORE=<scratch directory>")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        // Never copy an existing study. Keep this test's store under the orchestrator's scratch
        // directory, outside the moving simulator app container, and keep it through relaunch.
        let folder = URL(fileURLWithPath: root, isDirectory: true).appending(path: "synthetic-prayer-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: folder)
        }
        app.launchEnvironment["WOL_STORE_DIR"] = folder.path
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO"] = "prayer-page"
        app.launchEnvironment["WOL_PRAYER_ZONE"] = "UTC"
        app.launchEnvironment["WOL_PRAYER_INSTANT"] = "1791806400" // 2026-10-12 12:00 UTC
        app.launchArguments += ["-besideOpen", "NO", "-prayerRestingOpen", "NO", "-unsavedNote:" + folder.path, ""]
        app.launch()
        let saved = app.staticTexts["prayer-hand-saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 30), "A populated saved hand must answer")
        let original = try XCTUnwrap(saved.value as? String)
        let split = try XCTUnwrap(original.firstIndex(of: "/"))
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(original[original.index(after: split)...].utf8)) as? [[String: Any]])
        XCTAssertEqual(entries.count, 5, "The synthetic fixture must populate the full hand")
        XCTAssertEqual(app.staticTexts.matching(identifier: "prayer-hand").count, 0, "The card identifier must not replace its texts' identifiers")
        XCTAssertEqual(app.buttons.matching(identifier: "prayer-hand").count, 0, "The card identifier must not replace its controls' identifiers")
        for entry in entries {
            let prayerUID = try XCTUnwrap(entry["prayerUID"] as? String)
            XCTAssertTrue(app.buttons["prayer-prayed-" + prayerUID].waitForExistence(timeout: 8), "Each saved row must keep its own Prayed identifier")
        }
        let uid = try XCTUnwrap(entries.first?["prayerUID"] as? String)
        let button = app.buttons["prayer-prayed-" + uid]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertTrue(button.isEnabled)
        XCTAssertEqual(button.value as? String, "Not marked prayed")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) // prime the simulator's first hardware key
        button.tap()
        let tick = NSPredicate { _, _ in button.exists && button.value as? String == "Prayed" && !button.isEnabled }
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tick, object: button)], timeout: 3) != .completed {
            button.tap() // the simulator can drop its first touch after launch
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tick, object: button)], timeout: 8), .completed)
        XCTAssertEqual(saved.value as? String, original, "The tap must keep candidate, membership, title snapshots and order")
        shot("Prayed through the button", app)

        app.terminate()
        XCTAssertEqual(app.state, .notRunning)
        app.launchEnvironment["WOL_DEMO"] = "prayer-resume" // no seed and no direct prayed action
        app.launch()
        XCTAssertTrue(saved.waitForExistence(timeout: 30), "Cold launch must read the persisted hand")
        XCTAssertEqual(saved.value as? String, original, "A fresh process must retain the exact saved hand")
        XCTAssertTrue(button.waitForExistence(timeout: 8), "The saved row must answer after relaunch")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: tick, object: button)], timeout: 8), .completed)
        let add = app.buttons["prayer-add"]
        XCTAssertTrue(add.waitForExistence(timeout: 8), "A real control must still answer")
        shot("Prayed after cold relaunch", app)
        add.tap()
        let title = app.textFields["prayer-title"]
        if !title.waitForExistence(timeout: 3) { add.tap() } // prime the first touch after relaunch
        XCTAssertTrue(title.waitForExistence(timeout: 8), "The request title must keep its field identifier")
        let words = app.textViews["prayer-words"]
        XCTAssertTrue(words.waitForExistence(timeout: 8), "The request words must keep their editor identifier")
        XCTAssertEqual(words.label, "Request words", "VoiceOver should name the editor with its visible heading")
        #endif
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
