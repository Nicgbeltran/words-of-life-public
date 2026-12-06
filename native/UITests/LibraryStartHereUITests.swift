import XCTest

/// Lane w1-library (newcomer audit S24): a new study's Library starts with Start here, up to five
/// free works each under its slot caption, none of them repeated in the grid below, and No thanks
/// puts it away.
///
/// A Debug build on a scratch copy of `TEST_RUNNER_WOL_QA_STORE` (`WOL_STORE_DIR`, which a Release
/// build refuses), with `WOL_HINTS=startHere` (a scratch run's Start here starts put away
/// otherwise), and the reference files in the simulator copy's Documents/Reference (library.sqlite3
/// at least). Its own class, apart from LibraryTabUITests, which the gate runs as a Release build on
/// the populated simulator's own study. The gate runs this one in its Debug (hooks) build.
final class LibraryStartHereUITests: XCTestCase {
    private var app: XCUIApplication!
    private var store: String?

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        guard !base.contains("/Library/Application Support/Words of Life") else { throw ReleaseGate.skip("WOL_QA_STORE is the real study") }
        continueAfterFailure = false
        let copy = base + "-starthere-" + UUID().uuidString
        try FileManager.default.copyItem(atPath: base, toPath: copy)
        store = copy
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = copy
        app.launchEnvironment["WOL_HINTS"] = "startHere"
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-readingTabs", "()", "-readingTabs.library", "-1",
                               "-readingTabs.showing", "", "-readingTabs.tiles", "", "-besideOpen", "NO"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        app?.terminate()
        if let store { try? FileManager.default.removeItem(atPath: store) }
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func testANewStudyStartsHere() throws {
        app.launch()
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the app didn't turn to landscape")
        require(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch,
                "the reader after launch", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        let more = require(any("reader.more"), "the reader's More")
        more.tap()
        var item = app.buttons["Library"].firstMatch
        if !item.waitForExistence(timeout: 4) {
            more.tap()  // the first touch after launch can be dropped
            item = app.buttons["Library"].firstMatch
        }
        require(item, "More › Library").tap()
        require(any("library.page"), "the Library from More")

        let shelf = require(any("library.startHere"), "Start here above All works", timeout: 20)
        let ids = shelf.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'work.'"))
            .allElementsBoundByIndex.map(\.identifier)
        // Up to five: a slot whose preferred and free works aren't installed is left out, so a QA
        // library with fewer reference files can give fewer.
        XCTAssertTrue((1...5).contains(ids.count), "one to five works on Start here, not \(ids.count): \(ids)")
        XCTAssertEqual(Set(ids).count, ids.count, "no work twice on Start here: \(ids)")
        for id in ids {
            XCTAssertEqual(app.descendants(matching: .any).matching(identifier: id).count, 1, "\(id) shows once, not again in the grid")
        }
        shot("Start here on a new study")

        require(any("library.startHere.noThanks"), "Start here's No thanks").tap()
        XCTAssertTrue(shelf.waitForNonExistence(timeout: 10), "No thanks puts Start here away")
        XCTAssertEqual(app.state, .runningForeground, "Start here put away")
        require(any("library.search"), "the app answers after No thanks")
        shot("Start here put away")
    }

    // MARK: Helpers

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("missing: " + what)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree: " + what
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(what, file: file, line: line)
        }
        return element
    }

    private func shot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
