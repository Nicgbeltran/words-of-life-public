import XCTest

/// Lane Tidy strips by touch (docs/lanes/tidy-strips.md), in a true Release build with the 1 MB
/// stack: a window's saved tiles, seeded as three tiles of four or five tabs (the iPad of
/// 2026-10-23) and as one strip of nine. Every tab is at least its readable width (until the lane
/// they shrank to an icon), the front tab is whole inside its strip, a sideways swipe reaches a tab
/// past the strip's end and, tapped, it comes whole into view; upright and back. After every risky
/// step a real control is queried (docs/ipad-reliability.md).
///
/// Opt-in, on a simulator with a study (release-gate.sh's `populated` or `empty`):
/// `TEST_RUNNER_WOL_TILES=1`, or the gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class TidyStripsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var steps: [String] = []

    /// StripRoom's least widths on the iPad (Model/StripRoom.swift).
    private let tabMin: CGFloat = 112
    private let frontMin: CGFloat = 168

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_TILES") else {
            throw ReleaseGate.skip("Prepare a simulator with a study (release-gate.sh does); set TEST_RUNNER_WOL_TILES=1")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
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

    /// Three tiles of four and five tabs, the sidebar closed (the first strip holds the window's
    /// controls' room and the sidebar's button), each front tab at its strip's far end.
    func testThreeTilesOfFourOrFiveTabsReadAndScroll() throws {
        try ReleaseGate.requireIPadStack()
        launch(tiles: [
            (["bible", "today", "prayer", "memory"], "memory"),
            (["study", "page:search", "page:clippings", "page:sermons", "page:drafts"], "page:drafts"),
            (["library", "page:trash", "page:readiness", "page:vault"], "page:vault"),
        ], shares: [0.4, 0.3, 0.3])
        XCTAssertGreaterThanOrEqual(strips().count, 3, "three tiles")
        shot("1 three tiles, landscape")
        checkEveryStrip("landscape")
        reachAndTapATabPastTheEnd("landscape")

        turn(to: .portrait)
        alive("turned upright", any("tabs.new"))
        shot("2 upright")
        checkEveryStrip("portrait")
        reachAndTapATabPastTheEnd("portrait")

        turn(to: .landscapeLeft)
        alive("turned back", any("tabs.new"))
        checkEveryStrip("landscape again")
        XCTAssertFalse(any("tabs.overview").exists, "no tab count on the iPad's strips (every tab's menu has Show All Tabs)")
    }

    /// One strip of nine tabs beside Notes: it scrolls, and the front at its end is in view.
    func testAStripOfNineTabsScrollsWithItsFrontInView() throws {
        try ReleaseGate.requireIPadStack()
        launch(tiles: [
            (["bible", "today", "prayer", "memory", "library", "page:search", "page:clippings", "page:sermons", "page:drafts"], "page:drafts"),
            (["study", "page:trash"], "study"),
        ], shares: [0.65, 0.35])
        shot("1 nine tabs")
        checkEveryStrip("nine tabs")
        reachAndTapATabPastTheEnd("nine tabs")
        turn(to: .portrait)
        alive("turned upright", any("tabs.new"))
        checkEveryStrip("nine tabs, upright")
        shot("2 nine tabs, upright")
    }

    // MARK: Checks

    /// In every strip: each tab at least its least width, the front one whole between the strip's
    /// start and its + (the scroll's end).
    private func checkEveryStrip(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let all = strips()
        XCTAssertFalse(all.isEmpty, "strips \(when)", file: file, line: line)
        for strip in all {
            let faces = tabs(in: strip)
            XCTAssertFalse(faces.isEmpty, "tabs in a strip \(when)", file: file, line: line)
            for face in faces {
                XCTAssertGreaterThanOrEqual(face.frame.width, (face.isSelected ? min(frontMin, tabMin) : tabMin) - 1,
                                            "\(face.identifier) is \(face.frame.width) wide \(when)", file: file, line: line)
            }
            guard let front = faces.first(where: \.isSelected) else {
                XCTFail("a front tab in every strip \(when)", file: file, line: line)
                continue
            }
            let end = scrollEnd(of: strip)
            XCTAssertGreaterThanOrEqual(front.frame.minX, visibleStart(of: strip) - 1, "\(front.identifier) starts in its strip \(when)", file: file, line: line)
            XCTAssertLessThanOrEqual(front.frame.maxX, end + 1, "\(front.identifier) whole before the strip's + \(when): \(front.frame) ends past \(end)",
                                     file: file, line: line)
        }
    }

    /// The first strip with a tab out of its scroll's view: swiped toward it, the tab comes into
    /// view (and no tile is made); tapped, it's the front tab, whole.
    private func reachAndTapATabPastTheEnd(_ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let before = strips().count
        for strip in strips() {
            let start = visibleStart(of: strip), end = scrollEnd(of: strip)
            guard let hidden = tabs(in: strip).first(where: { $0.frame.maxX > end + 1 || $0.frame.minX < start - 1 }) else { continue }
            let id = hidden.identifier
            let leftward = hidden.frame.maxX > end + 1  // the strip's end comes in by a swipe to the left
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let y = strip.frame.midY
            for _ in 0..<6 {
                let target = any(id)
                if target.frame.minX >= start - 1, target.frame.maxX <= end + 1 { break }
                // Inside the scroll, past the active tile's ribbon at its start.
                let from = leftward ? end - 40 : start + 40
                let to = leftward ? max(start + 4, from - 260) : min(end - 4, from + 260)
                origin.withOffset(CGVector(dx: from, dy: y))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: to, dy: y)), withVelocity: .fast, thenHoldForDuration: 0.1)
            }
            alive("swiped toward \(id) \(when)", any("tabs.new"))
            let target = any(id)
            XCTAssertLessThanOrEqual(target.frame.maxX, end + 1, "\(id) reached by a sideways swipe \(when): \(target.frame)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(target.frame.minX, start - 1, "\(id) reached by a sideways swipe \(when): \(target.frame)", file: file, line: line)
            XCTAssertEqual(strips().count, before, "no tile made by a sideways swipe \(when)", file: file, line: line)
            target.tap()
            alive("tapped \(id) \(when)", any(id))
            XCTAssertTrue(any(id).waitForSelected(timeout: 5), "\(id) in front after a tap \(when)", file: file, line: line)
            sleep(1)  // the scroll into view
            let shown = any(id).frame
            let strip = strips().first { s in tabs(in: s).contains { $0.identifier == id } } ?? strip
            XCTAssertLessThanOrEqual(shown.maxX, scrollEnd(of: strip) + 1, "\(id) whole in view after the tap \(when): \(shown)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(shown.minX, visibleStart(of: strip) - 1, "\(id) whole in view after the tap \(when): \(shown)", file: file, line: line)
            shot("\(id) reached and tapped \(when)")
            return
        }
        XCTFail("a strip with a tab out of view \(when)", file: file, line: line)
    }

    // MARK: Steps

    /// The window's saved tiles (BookSession.saveTabs' `readingTabs.tiles`), side by side.
    private func launch(tiles: [([String], String)], shares: [Double]) {
        let children = tiles.enumerated().map { i, t -> [String: Any] in
            ["tile": ["id": "tile-s4-\(i)", "tabs": t.0, "front": t.1, "recent": [t.1]]]
        }
        let saved: [String: Any] = ["root": ["axis": "columns", "children": children, "shares": shares], "active": "tile-s4-0"]
        let data = try! JSONSerialization.data(withJSONObject: saved)
        // An old-style property list's data, as a launch argument reads it.
        let hex = "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-readingTabs", "()", "-readingTabs.library", "-1",
                               "-readingTabs.showing", "", "-readingTabs.bibles", "()", "-readingTabs.unlinked", "()",
                               "-readingTabs.tiles", hex, "-besideOpen", "NO"]
        app.launch()
        turn(to: .landscapeLeft)
        require(any("tab.bible"), "the Bible's tab after launch: is the study in the app's Native folder?", timeout: 90)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let recovered = app.buttons["saveAndClose"]
        if recovered.waitForExistence(timeout: 3) {
            recovered.tap()
            XCTAssertTrue(recovered.waitForNonExistence(timeout: 10), "a recovered drawing closes")
        }
        // The sidebar closed: the first strip holds the window's controls' room and its button.
        if app.buttons["Hide Sidebar"].exists { app.buttons["Hide Sidebar"].tap() }
        alive("launched with seeded tiles", any("tabs.new"))
    }

    // MARK: Helpers

    private func strips() -> [XCUIElement] {
        app.descendants(matching: .any).matching(identifier: "reader.tabs").allElementsBoundByIndex.filter(\.exists)
    }

    /// A strip's tab faces (its own descendants: the strip is a container).
    private func tabs(in strip: XCUIElement) -> [XCUIElement] {
        strip.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'")).allElementsBoundByIndex.filter(\.exists)
    }

    /// Where the strip's scroll ends: before what follows it (the pill, Hide Other Tiles, +).
    private func scrollEnd(of strip: XCUIElement) -> CGFloat {
        let ends = strip.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ["tabs.new", "tiles.hideOthers", "tiles.pill"]))
            .allElementsBoundByIndex.filter(\.exists).map(\.frame.minX)
        return ends.min() ?? strip.frame.maxX
    }

    /// Where the strip's scroll starts: after the sidebar's button in the first strip.
    private func visibleStart(of strip: XCUIElement) -> CGFloat {
        let sidebar = strip.descendants(matching: .any).matching(identifier: "tabs.sidebar").firstMatch
        return sidebar.exists ? sidebar.frame.maxX : strip.frame.minX
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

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

private extension XCUIElement {
    func waitForSelected(timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if isSelected { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return isSelected
    }
}
