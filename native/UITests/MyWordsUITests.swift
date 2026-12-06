import XCTest

/// Lane my-words (W2-07): Keep in My words from a word study, the ★ on the word card, the My words page
/// (a tab on the iPad, a sheet on the iPhone) and a due word in Memory's practice. On a fresh copy of
/// the QA store; the word study's data from TEST_RUNNER_WOL_REFERENCE_DIR (a scratch copy of the
/// reference files, never the study). Never a real study.
final class MyWordsUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func launch(_ name: String, steps: String) throws -> (XCUIApplication, String) {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE") }
        let store = source + "-my-words-" + name
        try? FileManager.default.removeItem(atPath: store)
        try FileManager.default.copyItem(atPath: source, toPath: store)
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_REFERENCE_DIR"] = env["WOL_REFERENCE_DIR"]
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        return (app, store)
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    /// Keep in My words is in the word study's head, and once kept it reads In My words.
    func testKeepAWordFromItsWordStudy() throws {
        guard ProcessInfo.processInfo.environment["WOL_REFERENCE_DIR"] != nil else { throw XCTSkip("Set TEST_RUNNER_WOL_REFERENCE_DIR (a copy of wordstudy.sqlite3)") }
        let (app, store) = try launch("keep", steps: "select=28,word=G0025")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let keep = app.buttons["wordStudy.keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 30), "The word study's head must offer Keep in My words")
        keep.tap()
        let kept = app.buttons["wordStudy.inMyWords"]
        if !kept.waitForExistence(timeout: 5) { if keep.exists { keep.tap() } }
        XCTAssertTrue(kept.waitForExistence(timeout: 8), "Once kept it must read In My words")
        shot("my-words-kept", app)
    }

    /// The My words page lists a kept word; Memory's due practice shows it after the verses and grades it.
    func testMyWordsPageAndAWordInMemorysPractice() throws {
        let (app, store) = try launch("review", steps: "mywords-seed")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let sidebarToggle = app.buttons["tabs.sidebar"]
        let row = app.buttons["mywords.sidebar"]
        if !row.waitForExistence(timeout: 20), sidebarToggle.exists { sidebarToggle.tap() }
        if !row.waitForExistence(timeout: 8) {
            let browse = app.buttons["Browse"]  // the iPhone's sidebar is the Browse tab
            if browse.exists { browse.tap() }
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "My words must be in the sidebar after Memory")
        row.tap()
        let word = app.descendants(matching: .any)["mywords.word.G0025"]
        if !word.waitForExistence(timeout: 5) { row.tap() }
        XCTAssertTrue(word.waitForExistence(timeout: 10), "The kept word must be listed")
        shot("my-words-page", app)
        let done = app.buttons["Done"]
        if done.exists { done.tap() }

        let memory = app.buttons["memory.sidebar"]
        if !memory.waitForExistence(timeout: 5), sidebarToggle.exists { sidebarToggle.tap() }
        if !memory.exists, app.buttons["Browse"].exists { app.buttons["Browse"].tap() }
        XCTAssertTrue(memory.waitForExistence(timeout: 10))
        memory.tap()
        let practise = app.buttons["memory.practise"]
        XCTAssertTrue(practise.waitForExistence(timeout: 15))
        XCTAssertTrue(practise.isEnabled, "A due word makes Practise due available")
        practise.tap()
        let lemma = app.staticTexts["memory.word.lemma"]
        var guard_ = 0
        while !lemma.exists && guard_ < 10 {  // due verses come first in the QA store; skip past them
            let skip = app.buttons["Skip for now"].firstMatch
            if skip.exists { skip.tap() } else { break }
            guard_ += 1
        }
        XCTAssertTrue(lemma.waitForExistence(timeout: 10), "The due word must come up in the practice")
        app.buttons["memory.word.show"].tap()
        let good = app.buttons["memory.word.grade.good"]
        XCTAssertTrue(good.waitForExistence(timeout: 8))
        shot("my-words-practice", app)
        good.tap()
        XCTAssertTrue(lemma.waitForNonExistence(timeout: 8), "Grading moves on")
        let status = app.staticTexts["memory.word.status.G0025"]
        var swipes = 0
        while !status.exists && swipes < 8 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.hasPrefix("Next review"), status.label)
    }
}
