import XCTest

/// N7: touch the actual controls. The fixture seeds history, never a mode or a reader setting.
final class HistoryUITests: XCTestCase {
    private var app: XCUIApplication!
    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ReleaseGate.isOn("WOL_HISTORY") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_HISTORY=1") }
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("History needs a scratch study with Scripture imported") }
        try ReleaseGate.requireIPadStack()
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "discard,history-seed"
    }
    override func tearDownWithError() throws {
        XCUIDevice.shared.turnToPortrait()
        app?.terminate()
    }
    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private func tap(_ id: String) {
        let control = element(id)
        XCTAssertTrue(control.waitForExistence(timeout: 15), id)
        XCTAssertTrue(control.isHittable, id)
        control.tap()
    }
    private func gone(_ id: String) {
        let control = element(id)
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: control)
        waitForExpectations(timeout: 10)
    }
    /// Reader options' Read Fresh or Show My Bible as in…. The iPhone's ⋯ lists both itself, and
    /// iOS menu items don't carry their identifiers, so they're found by label there; Reader
    /// Options' sheet would open below them. The simulator can drop the first touch after launch,
    /// so More is tapped again when the menu doesn't show.
    private func choose(_ id: String, label: String) {
        if element("readerOptions").waitForExistence(timeout: 3), element("readerOptions").isHittable { tap("readerOptions"); tap(id); return }
        // The iPad's More; the iPhone's ⋯ is "More reader actions" (ReaderView.phoneBarActions).
        let more = app.buttons.matching(NSPredicate(format: "label == 'More' OR identifier == 'More' OR label == 'More reader actions'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        let item = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label BEGINSWITH %@", id, label)).firstMatch
        let reader = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reader options' OR label BEGINSWITH 'Reader Options'")).firstMatch
        for _ in 0..<3 {
            more.tap()
            let deadline = Date().addingTimeInterval(6)
            while Date() < deadline {
                if item.exists, item.isHittable { item.tap(); return }
                if reader.exists, reader.isHittable { reader.tap(); tap(id); return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
        }
        XCTFail("More opened neither \(label) nor Reader Options")
    }
    func testNoteEarlierVersionsAndCompareByTouch() {
        app.launchEnvironment["WOL_DEMO"] = "discard,history-seed,history-note"
        app.launch()
        tap("history.earlier.note")
        tap("history.compare")
        XCTAssertTrue(element("history.textCompare").waitForExistence(timeout: 10))
        tap("history.compareDone"); gone("history.textCompare")
        XCTAssertTrue(element("history.bringBack").exists)
        tap("history.versionsDone"); gone("history.versionsDone")
        XCTAssertTrue(element("history.earlier.note").exists)
    }
    /// The page's Earlier Versions… row (Aa), then the room in its list, then Compare (lane
    /// margin-writing: until it, a ↺ stood at the room's own corner).
    func testRoomEarlierVersionsFromThePagesRowAndCompareByTouch() {
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        XCTAssertFalse(element("history.earlier.place").exists, "nothing puts an arrow on the page")
        choose("history.pageVersions", label: "Earlier Versions")
        XCTAssertTrue(element("history.places.heading").waitForExistence(timeout: 10))
        tap("history.place")
        XCTAssertTrue(element("history.places.back").waitForExistence(timeout: 10), "a step back to the page's list")
        tap("history.compare")
        XCTAssertTrue(element("history.inkCompare").waitForExistence(timeout: 10))
        tap("history.compareDone"); gone("history.inkCompare")
        tap("history.versionsDone"); gone("history.versionsDone")
        XCTAssertTrue(element("readerOptions").exists || app.buttons["Romans 8. Go to a passage"].exists)
    }
    func testReadFreshAndShowMyBibleAsInAreTransientWithRealBars() {
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        choose("history.readFresh", label: "Read Fresh")
        XCTAssertTrue(app.staticTexts["Reading fresh"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Show My Marks"].exists)
        tap("history.backToNow"); gone("history.bar")
        choose("history.pickDate", label: "Show My Bible")
        XCTAssertTrue(element("history.date").waitForExistence(timeout: 10))
        let year = Calendar.current.component(.year, from: Date())
        tap("history.year.\(year)")
        tap("history.showDate")
        XCTAssertTrue(element("history.bar").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Back to Now"].exists)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        XCTAssertFalse(element("history.bar").exists)
        XCTAssertTrue(element("readerOptions").exists || app.buttons["Romans 8. Go to a passage"].isHittable)
    }
}
