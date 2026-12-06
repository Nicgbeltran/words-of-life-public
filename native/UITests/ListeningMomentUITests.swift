import XCTest

/// Opt-in scratch study only. Does not fetch or save a real church recording.
final class ListeningMomentUITests: XCTestCase {
    func testRecordingListenShowsTheSermonInTheSharedAudioBar() throws {
        continueAfterFailure = false
        guard ReleaseGate.isOn("WOL_LISTENING_MOMENT") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_LISTENING_MOMENT=1") }
        try ReleaseGate.requireIPadStack()
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        XCUIDevice.shared.turnToPortrait()
        defer { XCUIDevice.shared.turnToPortrait() }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "sermon-demo,sermon=Held by God"
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO"]
        app.launch()
        defer { app.terminate() }
        let paste = app.buttons["sermonRecordingPasteLink"]
        XCTAssertTrue(paste.waitForExistence(timeout: 45), "The sermon's Recording row did not open")
        for _ in 0..<8 where !paste.isHittable {
            app.collectionViews.allElementsBoundByIndex.max(by: { $0.frame.minX < $1.frame.minX })?.swipeUp()
        }
        XCTAssertTrue(paste.isHittable)
        paste.tap()
        let field = app.textFields["sermonRecordingLink"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        // Enter a synthetic local address through the same field used to paste a link.
        field.typeText("file:///tmp/discard-this-synthetic.mp3")
        app.buttons["sermonRecordingCancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Cancel did not dismiss the sheet")
        paste.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(["", "Recording link"].contains(try XCTUnwrap(field.value as? String)), "A reopened sheet kept discarded text")
        field.tap()
        field.typeText("file:///tmp/listening-moment-synthetic.mp3")
        app.buttons["sermonRecordingSet"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Set Recording did not dismiss the sheet")
        // Reopen after saving too; Return submits through the same action as Set Recording.
        paste.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(["", "Recording link"].contains(try XCTUnwrap(field.value as? String)), "A reopened sheet kept the saved link")
        field.tap()
        field.typeText("file:///tmp/listening-moment-replacement.mp3\n")
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "Return did not submit the recording link")
        let listen = app.buttons["sermonRecordingListen"]
        XCTAssertTrue(listen.waitForExistence(timeout: 10))
        listen.tap()
        let source = app.staticTexts["audioSourceTitle"]
        XCTAssertTrue(source.waitForExistence(timeout: 15), "Listen did not show the existing audio bar")
        XCTAssertEqual(source.label, "Held by God")
        XCTAssertTrue(app.buttons["Audio source"].exists, "The shared bar did not offer its two sources")
    }

    /// Review P1-1: the ▶︎ beside a sermon mark on the Bible page takes the tap (the writing layer
    /// passes only its controls through).
    func testSermonMarkListenPlaysTheSermonFromItsMoment() throws {
        continueAfterFailure = false
        guard ReleaseGate.isOn("WOL_LISTENING_MOMENT") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_LISTENING_MOMENT=1") }
        try ReleaseGate.requireIPadStack()
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        XCUIDevice.shared.turnToPortrait()
        defer { XCUIDevice.shared.turnToPortrait() }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "sermon-demo,sermon=Held by God,h-listen-mark"
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO"]
        app.launch()
        defer { app.terminate() }
        let play = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'sermon-mark-listen/'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 60), "The sermon mark's ▶︎ did not show on the Bible page")
        XCTAssertTrue(play.label.hasPrefix("Listen from "), play.label)
        for _ in 0..<6 where !play.isHittable { app.swipeUp() }
        XCTAssertTrue(play.isHittable)
        play.tap()
        let source = app.staticTexts["audioSourceTitle"]
        XCTAssertTrue(source.waitForExistence(timeout: 15), "The mark's ▶︎ did not play in the shared audio bar")
        XCTAssertEqual(source.label, "Held by God")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
