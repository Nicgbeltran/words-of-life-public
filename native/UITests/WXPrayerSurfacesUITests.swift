import XCTest
import UIKit

/// The orchestrator runs this in Debug for synthetic seeding. Populated Release resize proof
/// also uses TodayNavigationUITests and IPadReliabilityUITests per docs/ipad-reliability.md.
final class WXPrayerSurfacesUITests: XCTestCase {
    private var commandTraceFolder: URL?
    private var commandTraceApp: XCUIApplication?
    override func tearDown() {
        // continueAfterFailure=false can bypass a Swift defer; attach in XCTest's
        // teardown as well so a failed shortcut leaves diagnostic evidence.
        if let folder = commandTraceFolder {
            attachCommandTrace(folder)
            commandTraceApp?.terminate()
            try? FileManager.default.removeItem(at: folder)
        }
        commandTraceFolder = nil
        commandTraceApp = nil
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }
    private func attachCommandTrace(_ folder: URL) {
        let trace = (try? String(contentsOf: folder.appendingPathComponent("prayer-command-trace.txt"), encoding: .utf8)) ?? "No Prayer command trace was written."
        let attachment = XCTAttachment(string: trace)
        attachment.name = "Prayer scene command focus trace"; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testGenericRoutesKeyboardRotationAndBackgroundDoNotRecordPrayer() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixtures: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_UI_TESTS"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw XCTSkip("Set WOL_PRAYER_UI_TESTS and WOL_QA_STORE through TEST_RUNNER_ variables") }
        continueAfterFailure = false
        let folder = URL(fileURLWithPath: root).appending(path: "wx-ui-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        commandTraceFolder = folder
        commandTraceApp = app
        defer {
            attachCommandTrace(folder); commandTraceFolder = nil; commandTraceApp = nil
            app.terminate(); try? FileManager.default.removeItem(at: folder)
        }
        app.launchEnvironment = ["WOL_STORE_DIR": folder.path, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_DEMO": "prayer-page",
                                 "WOL_PRAYER_ZONE": "UTC", "WOL_PRAYER_INSTANT": "1791806400", "WOL_PRAYER_COMMAND_TRACE": "1"]
        app.launchArguments = ["-besideOpen", "NO", "-prayerRestingOpen", "NO"]
        app.launch()
        let saved = app.staticTexts["prayer-hand-saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 30))
        let original = try XCTUnwrap(saved.value as? String)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 8), "An actual control must answer after rotation")
            XCTAssertEqual(saved.value as? String, original)
        }
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
        app.activate()
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 8))
        XCTAssertEqual(saved.value as? String, original)
        // Keep this route independent of a text editor or imported chapter.
        // Prayer supplies a UIKit command route; inert text is no editor.
        XCTAssertTrue(saved.isHittable)
        saved.tap()
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Prayer command focus must not show a software keyboard")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        app.typeKey("n", modifierFlags: [.command, .control])
        let review = app.staticTexts["Review prayer request"]
        XCTAssertTrue(review.waitForExistence(timeout: 8), "New request keyboard command must route inside the app")
        let title = app.textFields["prayer.capture.title"]
        let words = app.textViews["prayer.capture.words"]
        XCTAssertTrue(title.waitForExistence(timeout: 8)); title.tap(); title.typeText("Synthetic unsaved title")
        XCTAssertTrue(words.waitForExistence(timeout: 8)); words.tap(); words.typeText("Synthetic unsaved words")
        app.typeKey("n", modifierFlags: [.command, .control])
        XCTAssertEqual(title.value as? String, "Synthetic unsaved title", "Repeated Add must keep the active draft")
        XCTAssertEqual(words.value as? String, "Synthetic unsaved words")
        app.buttons["Cancel…"].tap()
        XCTAssertTrue(app.buttons["Discard draft"].waitForExistence(timeout: 8))
        app.buttons["Discard draft"].tap()
        // The queued Add opens only after explicit completion of the original.
        let queued = NSPredicate { _, _ in
            title.exists && words.exists && title.value as? String != "Synthetic unsaved title"
                && words.value as? String != "Synthetic unsaved words"
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: queued, object: nil)], timeout: 8), .completed, "Wait for the queued editor, not the dismissing editor's fields")
        XCTAssertNotEqual(title.value as? String, "Synthetic unsaved title")
        app.buttons["Cancel…"].tap()
        XCTAssertTrue(app.buttons["Discard draft"].waitForExistence(timeout: 8)); app.buttons["Discard draft"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 8), "The second capture must finish dismissing")
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 8))
        XCTAssertEqual(saved.value as? String, original)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "WX prayer after rotation, resume and capture cancel"; attachment.lifetime = .keepAlways; add(attachment)
        #endif
    }

    func testNewRequestShortcutWorksWithoutChapterOrTextFocus() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixtures: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_UI_TESTS"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set WOL_PRAYER_UI_TESTS and WOL_QA_STORE through TEST_RUNNER_ variables")
        }
        continueAfterFailure = false
        let folder = URL(fileURLWithPath: root).appending(path: "wx-keys-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        commandTraceFolder = folder
        commandTraceApp = app
        defer {
            attachCommandTrace(folder); commandTraceFolder = nil; commandTraceApp = nil
            app.terminate(); try? FileManager.default.removeItem(at: folder)
        }
        app.launchEnvironment = ["WOL_STORE_DIR": folder.path, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_DEMO": "prayer-page",
                                 "WOL_PRAYER_ZONE": "UTC", "WOL_PRAYER_INSTANT": "1791806400", "WOL_PRAYER_COMMAND_TRACE": "1"]
        app.launchArguments = ["-besideOpen", "NO", "-prayerRestingOpen", "NO"]
        app.launch()
        let saved = app.staticTexts["prayer-hand-saved"]
        XCTAssertTrue(saved.waitForExistence(timeout: 30))
        let original = try XCTUnwrap(saved.value as? String)
        // Prime XCUITest's first touch/key without giving a text field the keyboard.
        XCTAssertTrue(saved.isHittable); saved.tap()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        app.typeKey("n", modifierFlags: [.command, .control])
        XCTAssertTrue(app.staticTexts["Review prayer request"].waitForExistence(timeout: 8), "Prayer's New request command must work with no chapter or focused editor")
        let title = app.textFields["prayer.capture.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        app.buttons["Cancel…"].tap()
        XCTAssertTrue(app.buttons["Discard draft"].waitForExistence(timeout: 8)); app.buttons["Discard draft"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 8))
        XCTAssertEqual(saved.value as? String, original, "Opening and discarding capture keeps the saved hand")
        #endif
    }

    func testPrayerCaptureAccessibilityAtLargeText() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Synthetic fixtures: simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_PRAYER_AX_AUDIT"] == "1",
              let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_PRAYER_AX_AUDIT=1 and a synthetic TEST_RUNNER_WOL_QA_STORE")
        }
        let folder = URL(fileURLWithPath: root).appending(path: "wx-ax-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        defer { app.terminate(); try? FileManager.default.removeItem(at: folder) }
        app.launchEnvironment = ["WOL_STORE_DIR": folder.path, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_DEMO": "prayer-page",
                                 "WOL_PRAYER_ZONE": "UTC", "WOL_PRAYER_INSTANT": "1791806400"]
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 30))
        let heading = app.staticTexts["Bring these before God. Keep the answers here."]
        XCTAssertTrue(heading.waitForExistence(timeout: 8)); XCTAssertTrue(heading.isHittable); heading.tap()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        app.typeKey("n", modifierFlags: [.command, .control])
        XCTAssertTrue(app.textViews["prayer.capture.words"].waitForExistence(timeout: 8))
        try app.performAccessibilityAudit()
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "WX capture at accessibility XXXL"; attachment.lifetime = .keepAlways; add(attachment)
        #endif
    }
}
