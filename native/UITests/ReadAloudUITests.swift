import XCTest

/// Read aloud (lane read-aloud) on the iPad: Listen on the Bible's head plays the chapter on the page
/// at once in the voice on the device (the simulator has no Neural Engine, so it runs on the CPU), the
/// bar says what's heard, its time moves, The chapter after reads the next chapter, and the bar holds
/// through a turn. A scratch study only.
final class ReadAloudUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.turnToPortrait()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func testListenReadsTheChapterAloudAtOnce() throws {
        guard ReleaseGate.isOn("WOL_READ_ALOUD") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_READ_ALOUD=1") }
        try ReleaseGate.requireIPadStack()
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        // The place takes only with a demo step (DebugScene); "wait" does nothing else.
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Psalms 23"
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO"]
        app.launch()
        defer { app.terminate() }

        // The wide head shows Listen; a narrower one (portrait) keeps it in the reader's actions.
        var listen = app.buttons["Listen to this chapter"]
        if !listen.waitForExistence(timeout: 30) {
            let more = app.buttons["More reader actions"]
            XCTAssertTrue(more.waitForExistence(timeout: 15), "the head has Listen or its actions")
            more.tap()
            listen = app.buttons["Listen"]
            XCTAssertTrue(listen.waitForExistence(timeout: 10), "Listen in the reader's actions")
        }
        listen.tap()
        let source = app.staticTexts["audioSourceTitle"]
        XCTAssertTrue(source.waitForExistence(timeout: 15), "Listen opened the player")
        XCTAssertEqual(source.label, "NASB95, read aloud")
        XCTAssertFalse(app.staticTexts["Not NASB95"].exists, "read aloud is the page's own Bible")
        XCTAssertEqual(app.staticTexts["audio.title"].label, "Psalm 23")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "Listen plays at once")
        XCTAssertTrue(app.buttons["Close the player"].exists, "the player can be closed")

        // The voice reads (the first load compiles its model: allow for it on a busy Mac's CPU).
        let time = app.staticTexts["audio.time"]
        XCTAssertTrue(time.waitForExistence(timeout: 5))
        let moved = NSPredicate { _, _ in !(time.label.hasPrefix("0:00") || time.label.hasPrefix("0:01")) }
        let reading = expectation(for: moved, evaluatedWith: time)
        wait(for: [reading], timeout: 150)
        XCTAssertFalse(app.staticTexts["audio.preparingVoice"].exists)

        // On to the next chapter: read aloud as well, and the reader follows.
        app.buttons["The chapter after"].tap()
        let next = NSPredicate(format: "label == %@", "Psalm 24")
        wait(for: [expectation(for: next, evaluatedWith: app.staticTexts["audio.title"])], timeout: 20)
        XCTAssertEqual(source.label, "NASB95, read aloud")

        // The bar holds through a turn, still answering.
        guard XCUIDevice.shared.turn(app, to: .landscapeLeft) else { return XCTFail("the iPad didn't turn") }
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10) || app.buttons["Play"].exists)
        XCUIDevice.shared.turnToPortrait()

        // Listen again closes it.
        app.buttons["Close the player"].firstMatch.tap()
        XCTAssertTrue(source.waitForNonExistence(timeout: 10), "Close the player closed the bar")
    }
}
