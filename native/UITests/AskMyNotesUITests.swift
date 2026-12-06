import XCTest

/// Ask my notes on the iPad by touch (Model/AskMyNotes.swift, decision 91): Labs in the reader's
/// More turns it on and off, then More › Ask My Notes asks a question and the answer (or why
/// there's none) shows; a source opens what it cites and the reader still answers. On a scratch
/// study beside TEST_RUNNER_WOL_QA_STORE; in a Debug build `WOL_DEMO=askseed` puts made-up notes
/// and prayers in it (a Release build has no debug scene, so its study is empty and the answer is
/// "nothing matches", which still runs the sheet with the 1 MB stack). Real controls are queried
/// after each step and on each turn of the iPad; screenshots are attached.
final class AskMyNotesUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let base = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder") }
        let store = base + "-ask"
        try? FileManager.default.removeItem(atPath: store)
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO"] = "askseed"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { $0.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Closes a page's tab from its menu (lane Every tab: the pages that were sheets are tabs, with
    /// no Done; a touch and hold on the tab opens its menu).
    private func closeTab(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.descendants(matching: .any).matching(identifier: "tab." + id).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 8), "no tab \(id)", file: file, line: line)
        for _ in 0..<3 {
            tab.press(forDuration: 1.0)
            let close = app.buttons["Close Tab"].firstMatch
            if close.waitForExistence(timeout: 4) { close.tap(); return }
        }
        XCTFail("no Close Tab in \(id)'s menu", file: file, line: line)
    }


    /// The reader's More, opened (a first tap after launch can be lost).
    private func openMore() {
        let more = any("reader.more")
        XCTAssertTrue(more.waitForExistence(timeout: 30), "the reader's More answers")
        more.tap()
        if !any("reader.labs").waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(any("reader.labs").waitForExistence(timeout: 5), "More opened")
    }

    private func closeMenu() {
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
        if any("reader.labs").exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap() }
    }

    /// Labs' switch to `on`, through More › Labs.
    private func setAskMyNotes(_ on: Bool) {
        openMore()
        any("reader.labs").tap()
        let toggle = app.switches["labs.askMyNotes"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "Labs opened")
        if (toggle.value as? String == "1") != on {
            toggle.tap()
            if (toggle.value as? String == "1") != on { toggle.switches.firstMatch.tap() }
        }
        XCTAssertEqual(toggle.value as? String == "1", on)
        if on { XCTAssertTrue(app.descendants(matching: .any)["labs.askModel"].waitForExistence(timeout: 5), "the model's picker shows once it's on") }
        shot("labs " + (on ? "on" : "off"))
        any("labs.done").tap()
        XCTAssertTrue(any("reader.more").waitForExistence(timeout: 10), "back in the reader")
    }

    func testAskMyNotesFromLabsToAnAnswer() throws {
        app.launch()
        XCTAssertTrue(any("reader.more").waitForExistence(timeout: 60))
        // Off: no Ask in More.
        setAskMyNotes(false)
        openMore()
        XCTAssertFalse(any("reader.ask").exists, "off: More has no Ask My Notes")
        closeMenu()
        // On: More › Ask My Notes.
        setAskMyNotes(true)
        openMore()
        XCTAssertTrue(any("reader.ask").waitForExistence(timeout: 5), "on: More has Ask My Notes")
        any("reader.ask").tap()
        let field = any("ask.question")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the sheet opened")
        field.tap()
        field.typeText("What have I written about anxiety and rest?")
        any("ask.ask").tap()
        let outcomes = ["ask.answer", "ask.notInNotes", "ask.noModel", "ask.nothingFound", "ask.failed"]
        let deadline = Date().addingTimeInterval(120)
        var shown: String?
        while shown == nil, Date() < deadline {
            shown = outcomes.first { any($0).exists }
            if shown == nil { _ = any("ask.done").waitForExistence(timeout: 2) }
        }
        let outcome = try XCTUnwrap(shown, "an answer, or why there's none, within two minutes")
        XCTAssertNotEqual(outcome, "ask.failed", app.descendants(matching: .any)["ask.failed"].label)
        shot("answer landscape (\(outcome))")
        XCTAssertTrue(any("ask.question").exists, "the sheet answers after the model")
        // Turned with the answer showing: still there, still answering.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(any(outcome).waitForExistence(timeout: 10), "the answer kept through the turn")
        XCTAssertTrue(any("ask.question").waitForExistence(timeout: 5))
        shot("answer portrait (\(outcome))")
        XCUIDevice.shared.orientation = .landscapeLeft
        // A source opens what it cites, and the sheet closes.
        let first = any("ask.source.1")
        if first.waitForExistence(timeout: 3) {
            first.tap()
            XCTAssertTrue(any("ask.question").waitForNonExistence(timeout: 10), "the sheet closed for the source")
            shot("opened source 1")
        } else {
            // Ask my notes is a tab (lane Every tab): closed from its menu.
            closeTab("page:ask")
            XCTAssertTrue(any("ask.question").waitForNonExistence(timeout: 10))
        }
        XCTAssertTrue(any("reader.more").waitForExistence(timeout: 10), "the reader answers afterwards")
        openMore()
        XCTAssertTrue(any("reader.ask").exists)
        closeMenu()
    }

    /// A question typed and not asked comes back when Ask my notes opens again after its tab closed
    /// (lane ask-unfinished-question, W2-06); asked, it's gone.
    func testAnUnfinishedQuestionComesBackAfterTheTabCloses() throws {
        app.launch()
        XCTAssertTrue(any("reader.more").waitForExistence(timeout: 60))
        setAskMyNotes(true)
        openMore()
        any("reader.ask").tap()
        let field = any("ask.question")
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Ask my notes opened")
        field.tap()
        let typed = "What have I written about rest"
        field.typeText(typed)
        shot("typed, not asked")
        if any("tab.page:ask").exists { closeTab("page:ask") } else { any("ask.done").tap() }
        XCTAssertTrue(any("ask.question").waitForNonExistence(timeout: 10), "closed")
        openMore()
        any("reader.ask").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10), "opened again")
        XCTAssertEqual(field.value as? String, typed, "the unfinished question is back")
        shot("the question back")
    }
}
