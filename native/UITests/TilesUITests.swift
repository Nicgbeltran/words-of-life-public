import XCTest

/// The window's tiles by touch (decision 118, docs/lanes/tiles.md), in a true Release build with the
/// 1 MB stack: a new window is the Bible with Notes at its right; a commentary opened from the
/// Library is dragged onto the Bible tile's right edge and becomes a tile of its own; Notes dragged
/// onto the commentary's strip joins it and its tile closes; a starting point from the sidebar's
/// Layouts sets three tiles; turned upright and back; relaunched with the tiles kept. After every
/// risky step a real control is queried: a hung app still reports `runningForeground`
/// (docs/ipad-reliability.md).
///
/// Opt-in, on a populated simulator (release-gate.sh prepares it): `TEST_RUNNER_WOL_TILES=1`, or the
/// gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class TilesUITests: XCTestCase {
    private var app: XCUIApplication!
    private var steps: [String] = []

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_TILES") else {
            throw ReleaseGate.skip("Prepare a populated simulator (release-gate.sh does); set TEST_RUNNER_WOL_TILES=1")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // No tabs or tiles kept from an earlier run at the first launch (the model reads these once).
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-readingTabs", "()", "-readingTabs.library", "-1",
                               "-readingTabs.showing", "", "-readingTabs.tiles", "", "-besideOpen", "NO"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func testTabsDraggedIntoTilesALayoutChosenTurnedAndRelaunched() throws {
        try ReleaseGate.requireIPadStack()
        launch()

        // A new window: the Bible, Notes at its right; no bar above the strips.
        require(any("tab.bible"), "the Bible's tab")
        require(any("tab.study"), "Notes' tab")
        XCTAssertGreaterThan(any("tab.study").frame.minX, any("tab.bible").frame.maxX, "Notes at the Bible's right")
        XCTAssertEqual(app.navigationBars.count, 0, "no bar above the strips")
        shot("1 the Bible and Notes")

        // A commentary from the Library opens in the Bible's tile (the active one).
        openLibraryFromMore()
        require(any("facet.kind.commentaries"), "Commentaries among the kinds").tap()
        let commentary = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'work.commentary:'")).firstMatch
        require(commentary, "a commentary's cover").tap()
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.commentary:'")).firstMatch
        require(tab, "the commentary's tab")
        XCTAssertLessThan(tab.frame.minX, any("tab.study").frame.minX, "in the Bible's tile, left of Notes")
        alive("the commentary opened", tab)

        // Dragged onto the right part of the Bible's tile: a tile of its own, between the Bible and Notes.
        let window = app.windows.firstMatch.frame
        let bibleTile = CGRect(x: window.minX, y: any("tab.bible").frame.minY, width: any("tab.study").frame.minX - window.minX,
                               height: window.maxY - any("tab.bible").frame.minY)
        drag(tab, to: CGPoint(x: bibleTile.minX + bibleTile.width * 0.88, y: bibleTile.midY))
        alive("the commentary dragged to the Bible tile's edge", tab)
        XCTAssertGreaterThan(tab.frame.minX, any("tab.bible").frame.maxX + 40, "a tile of its own at the Bible's right")
        XCTAssertLessThan(tab.frame.minX, any("tab.study").frame.minX, "before Notes")
        XCTAssertEqual(strips().count, 3, "three tiles")
        shot("2 the commentary in its own tile")

        // Notes dragged onto the commentary's strip: it joins it, its own tile closes.
        drag(any("tab.study"), to: CGPoint(x: tab.frame.maxX + 30, y: tab.frame.midY))
        alive("Notes dragged onto the commentary's strip", any("tab.study"))
        XCTAssertEqual(strips().count, 2, "Notes' tile closed")
        XCTAssertEqual(any("tab.study").frame.midY, tab.frame.midY, accuracy: 4, "on the commentary's strip")
        shot("3 Notes on the commentary's strip")

        // A starting point from the sidebar's Layouts: three tiles again.
        require(any("tabs.sidebar"), "the sidebar's button in the first strip").tap()
        // Housekeeping folds at the sidebar's foot (lane w1-navigation), under the window's edge on a
        // study with notebooks and sermons: the sidebar's list scrolled to it, opened, then to Layouts.
        _ = app.sidebarList.waitForExistence(timeout: 3)
        app.openSidebarHousekeeping()
        app.scrollSidebar(to: any("layouts.menu"))
        let layouts = require(any("layouts.menu"), "the sidebar's Layouts")
        layouts.tap()
        var point = app.buttons["Bible, Commentary and Notes"].firstMatch
        if !point.waitForExistence(timeout: 4) { layouts.tap(); point = app.buttons["Bible, Commentary and Notes"].firstMatch }
        require(point, "Layouts › Bible, Commentary and Notes").tap()
        alive("a starting point chosen", any("tab.bible"))
        if app.buttons["Hide Sidebar"].exists { app.buttons["Hide Sidebar"].tap() }
        XCTAssertGreaterThanOrEqual(strips().count, 3, "the Bible, a commentary and Notes")
        shot("4 Bible, Commentary and Notes")

        // Upright: the tiles fold to the room and still answer; back to landscape.
        turn(to: .portrait)
        alive("turned upright", any("tab.bible"))
        shot("5 portrait")
        turn(to: .landscapeLeft)
        alive("turned back", any("tab.bible"))

        // A relaunch keeps the tiles (this device's, per window).
        let before = strips().count
        app.terminate()
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-besideOpen", "NO"]
        app.launch()
        turn(to: .landscapeLeft)
        require(any("tab.bible"), "the Bible's tab after a relaunch", timeout: 60)
        alive("relaunched", any("tab.study"))
        XCTAssertEqual(strips().count, before, "the same tiles after a relaunch")
    }

    // MARK: Steps

    private func launch(to orientation: UIDeviceOrientation = .landscapeLeft) {
        app.launch()
        turn(to: orientation)
        require(reader(), "the reader after launch: is the study in the app's Native folder?", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let recovered = app.buttons["saveAndClose"]
        if recovered.waitForExistence(timeout: 3) {
            recovered.tap()
            XCTAssertTrue(recovered.waitForNonExistence(timeout: 10), "a recovered drawing closes")
        }
    }

    private func openLibraryFromMore() {
        let more = require(any("reader.more"), "the reader's More")
        more.tap()
        var item = app.buttons["Library"].firstMatch
        if !item.waitForExistence(timeout: 4) {
            more.tap()  // the first touch after launch can be dropped
            item = app.buttons["Library"].firstMatch
        }
        require(item, "More › Library").tap()
    }

    /// A tab dragged by touch (a short hold, a slow move, a moment at the place) to a point on screen.
    private func drag(_ element: XCUIElement, to point: CGPoint) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let end = origin.withOffset(CGVector(dx: point.x, dy: point.y))
        start.press(forDuration: 0.35, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
    }

    /// Each tile's strip.
    private func strips() -> [XCUIElement] {
        app.descendants(matching: .any).matching(identifier: "reader.tabs").allElementsBoundByIndex.filter(\.exists)
    }

    private func reader() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
    }

    // MARK: Helpers

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// The app is in front and a real control answers a query (which waits for the main thread).
    private func alive(_ step: String, _ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        steps.append(step)
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
        require(control, "the app answers after \(steps.suffix(4).joined(separator: " › "))", file: file, line: line)
    }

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

    private func turn(to orientation: UIDeviceOrientation, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: orientation),
                      "the app didn't turn \(orientation.isLandscape ? "to landscape" : "upright") (a simulator never shown doesn't)",
                      file: file, line: line)
    }
}
