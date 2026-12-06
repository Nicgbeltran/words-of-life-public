import XCTest

/// Lane Tab drop zones by touch, in a true Release build with the 1 MB stack: a strip of ten tabs
/// scrolls; a sideways drag on it scrolls it and lifts nothing; a tab pulled down lifts and, let go
/// in its tile's bottom quarter, makes a tile of its own below (on 0.93 the tab's drag fought the
/// strip's scroll: the task tracker). A class of its own, so the gate gives it a fresh install (ten
/// works opened in TilesUITests left the next test's tiles changed). After every risky step a real
/// control is queried (docs/ipad-reliability.md). Lane tabs-fixes adds readable faces at two to
/// seven tabs and Move to a New Tile disabled for a tile's only tab (each launch resets the tabs).
///
/// Opt-in, on a populated simulator (release-gate.sh prepares it): `TEST_RUNNER_WOL_TILES=1`, or the
/// gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class TileDropUITests: XCTestCase {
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
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-readingTabs", "()", "-readingTabs.library", "-1",
                               "-readingTabs.showing", "", "-readingTabs.tiles", "", "-readingTabs.unlinked", "()",
                               "-besideOpen", "NO"]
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

    func testAStripOfTenTabsScrollsSidewaysAndLiftsATabPulledDown() throws {
        try ReleaseGate.requireIPadStack()
        app.launch()
        turn(to: .landscapeLeft)
        require(any("tab.bible"), "the Bible's tab", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        // Nine works from the Library into the Bible's tile, each from its + (books, commentaries,
        // vault works and sermons: a Bible would join the Bibles' one tab group).
        var opened: Set<String> = []
        let works = NSPredicate(format: "identifier BEGINSWITH 'work.book:' OR identifier BEGINSWITH 'work.commentary:' OR identifier BEGINSWITH 'work.vault:' OR identifier BEGINSWITH 'work.sermons:'")
        for round in 0..<9 {
            let plus = app.descendants(matching: .any).matching(identifier: "tabs.new").firstMatch
            require(plus, "a strip's + (round \(round))").tap()
            let covers = app.descendants(matching: .any).matching(works)
            require(covers.firstMatch, "a work in the Library (round \(round))")
            // A work not opened yet, the Library scrolled on until one shows.
            // Only covers on screen are asked whether they're hittable: one scrolled away has no
            // activation point, and asking fails the test (round 4, 2026-10-24).
            let screen = app.windows.firstMatch.frame
            func unopened() -> XCUIElement? {
                covers.allElementsBoundByIndex.first { cover in
                    !opened.contains(cover.identifier) && screen.contains(CGPoint(x: cover.frame.midX, y: cover.frame.midY)) && cover.isHittable
                }
            }
            var found = unopened()
            for _ in 0..<6 where found == nil {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.75))
                    .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35)))
                found = unopened()
            }
            guard let cover = found else { return XCTFail("a work not opened yet in the Library (round \(round))") }
            opened.insert(cover.identifier)
            cover.tap()
            alive("work \(round + 1) opened", any("tab.bible"))
        }
        let workTabs = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'tab.book:' OR identifier BEGINSWITH 'tab.commentary:' OR identifier BEGINSWITH 'tab.vault:' OR identifier BEGINSWITH 'tab.sermons:'"))
        // By its own tabs: the Bible's tab is scrolled out of view now that the front tab (the last
        // work, at the strip's end) is brought into it (lane Tidy strips).
        let bibleStrip = strips().first { $0.descendants(matching: .any).matching(identifier: "tab.bible").firstMatch.exists }
        guard let strip = bibleStrip else { return XCTFail("the Bible's strip") }
        let inStrip = workTabs.allElementsBoundByIndex.filter { abs($0.frame.midY - strip.frame.midY) < 20 }
        XCTAssertGreaterThanOrEqual(inStrip.count + 1, 9, "nine tabs or more in the Bible's strip (it scrolls)")
        shot("1 ten tabs")

        // Sideways on the strip's tabs: it scrolls, nothing is lifted, the tiles stay as they were.
        // The front tab (the last work opened, at the strip's end) is in view (lane Tidy strips), so
        // the swipe goes right, toward the strip's start.
        let before = strips().count
        guard let shown = workTabs.allElementsBoundByIndex.first(where: { onStrip($0, strip) }) else {
            return XCTFail("a work's tab on screen")
        }
        let shownID = shown.identifier
        let shownX = shown.frame.minX
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let y = shown.frame.midY
        let from = origin.withOffset(CGVector(dx: shown.frame.midX, dy: y))
        let to = origin.withOffset(CGVector(dx: min(strip.frame.maxX - 120, shown.frame.midX + 440), dy: y))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.1)
        alive("the strip swiped sideways", any("tabs.new"))
        shot("2 swiped sideways")
        XCTAssertEqual(strips().count, before, "no tile made by a sideways swipe")
        XCTAssertGreaterThan(any(shownID).frame.minX, shownX + 40, "the strip scrolled")

        // A work's tab on screen, pulled straight down to the bottom of its tile: lifted (not a
        // scroll), and let go in the bottom quarter it's a tile of its own below.
        guard let tab = workTabs.allElementsBoundByIndex.first(where: { onStrip($0, strip) }) else {
            return XCTFail("a work's tab on screen after the scroll")
        }
        let id = tab.identifier
        let window = app.windows.firstMatch.frame
        let start = origin.withOffset(CGVector(dx: tab.frame.midX, dy: tab.frame.midY))
        let bottom = origin.withOffset(CGVector(dx: tab.frame.midX, dy: window.maxY - 70))
        start.press(forDuration: 0.35, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.5)
        alive("a tab pulled down to its tile's bottom", any(id))
        XCTAssertEqual(strips().count, before + 1, "a tile of its own")
        XCTAssertGreaterThan(any(id).frame.minY, window.midY - 40, "the new tile is below")
        shot("3 a tile of its own from a scrolling strip")
    }

    /// Lane tabs-fixes: Move to a New Tile on Notes, its tile's only tab, shows disabled (it was
    /// enabled and did nothing: CRAWL-TILES-21); then, works opened one by one into the Bible's tile,
    /// every face showing keeps a readable width with no overlap (or the strip scrolls), and a tap
    /// on each brings that tab, never its neighbour (walk TILES-3/4, CRAWL-TILES-1).
    func testTabFacesStayReadableAndATilesOnlyTabSaysWhyItCantMove() throws {
        // Landscape tiles are the iPad's: the iPhone app is portrait only (and its tabs are a tab bar,
        // decision 117), so this can't apply there.
        if UIDevice.current.userInterfaceIdiom == .phone {
            throw XCTSkip("Tiles side by side in landscape are the iPad's; the iPhone app is portrait only (decision 117)")
        }
        try ReleaseGate.requireIPadStack()
        app.launch()
        turn(to: .landscapeLeft)
        require(any("tab.bible"), "the Bible's tab", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        // Notes alone in its tile: its menu's Move to a New Tile is there, disabled.
        let notes = require(any("tab.study"), "Notes' tab")
        var move = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move to a New Tile'")).firstMatch
        for _ in 0..<2 where !move.exists {
            notes.press(forDuration: 1.2)
            _ = move.waitForExistence(timeout: 4)
            move = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move to a New Tile'")).firstMatch
        }
        require(move, "Move to a New Tile in Notes' menu")
        shot("4 Notes' menu")
        XCTAssertFalse(move.isEnabled, "Move to a New Tile is disabled for a tile's only tab")
        // The menu put away (a tap outside it).
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)).tap()
        _ = move.waitForNonExistence(timeout: 5)
        alive("Notes' menu put away", any("tab.bible"))

        // Works from the Library into the Bible's tile, the faces checked at each count.
        var opened: Set<String> = []
        let works = NSPredicate(format: "identifier BEGINSWITH 'work.book:' OR identifier BEGINSWITH 'work.commentary:' OR identifier BEGINSWITH 'work.vault:' OR identifier BEGINSWITH 'work.sermons:'")
        for round in 0..<6 {
            require(biblePlus(), "the Bible's strip's + (round \(round))").tap()
            let covers = app.descendants(matching: .any).matching(works)
            require(covers.firstMatch, "a work in the Library (round \(round))")
            var found = covers.allElementsBoundByIndex.first { $0.isHittable && !opened.contains($0.identifier) }
            for _ in 0..<6 where found == nil {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.75))
                    .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35)))
                found = covers.allElementsBoundByIndex.first { $0.isHittable && !opened.contains($0.identifier) }
            }
            guard let cover = found else { return XCTFail("a work not opened yet in the Library (round \(round))") }
            opened.insert(cover.identifier)
            cover.tap()
            alive("work \(round + 1) opened", any("tab.bible"))
            checkFaces(count: round + 2)
        }
        shot("5 seven tabs in the Bible's strip")
    }

    /// The Bible's tile's strip: the left one (a new window's Bible at the left, Notes at its right).
    private func bibleStrip() -> XCUIElement? { strips().min { $0.frame.minX < $1.frame.minX } }

    /// The + in the Bible's strip.
    private func biblePlus() -> XCUIElement {
        let all = app.descendants(matching: .any).matching(identifier: "tabs.new")
        guard let strip = bibleStrip()?.frame else { return all.firstMatch }
        return all.allElementsBoundByIndex.first { strip.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } ?? all.firstMatch
    }

    /// Every face showing in the Bible's strip (between its start and its +) is at least the iPad's
    /// least (112 points, StripRoom.tabMin, decision 134), none overlaps the next, and a tap on each
    /// brings that tab to the front.
    private func checkFaces(count: Int, file: StaticString = #filePath, line: UInt = #line) {
        guard let strip = bibleStrip() else { return XCTFail("the Bible's strip at \(count) tabs", file: file, line: line) }
        let plus = biblePlus().frame
        func shown() -> [XCUIElement] {
            app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'")).allElementsBoundByIndex
                .filter { abs($0.frame.midY - strip.frame.midY) < 20 && $0.frame.minX >= strip.frame.minX - 0.5 && $0.frame.maxX <= plus.minX + 0.5 && $0.isHittable }
                .sorted { $0.frame.minX < $1.frame.minX }
        }
        let faces = shown()
        XCTAssertFalse(faces.isEmpty, "faces showing at \(count) tabs", file: file, line: line)
        for face in faces {
            XCTAssertGreaterThanOrEqual(face.frame.width, 111.5, "\(face.identifier) readable at \(count) tabs (\(face.frame.width) wide)", file: file, line: line)
        }
        for (a, b) in zip(faces, faces.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.frame.minX, a.frame.maxX - 0.5, "\(a.identifier) and \(b.identifier) overlap at \(count) tabs", file: file, line: line)
        }
        // Each face's own tab comes forward where it's tapped.
        for id in faces.map(\.identifier) {
            let face = any(id)
            guard face.isHittable else { continue }
            face.tap()
            let selected = NSPredicate(format: "isSelected == true")
            let took = XCTWaiter().wait(for: [expectation(for: selected, evaluatedWith: any(id))], timeout: 4) == .completed
            XCTAssertTrue(took, "a tap on \(id) brought it forward at \(count) tabs", file: file, line: line)
        }
        alive("faces checked at \(count) tabs", any("tab.bible"))
    }

    /// The Link to the Bible picker in a finger's menu: a choice puts the card away, as the system's
    /// menu went (on tip 71ed0f6c it stayed up).
    func testChoosingALinkPutsTheTabsMenuAway() throws {
        try ReleaseGate.requireIPadStack()
        app.launch()
        turn(to: .landscapeLeft)
        require(any("tab.bible"), "the Bible's tab", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        require(any("tabs.new"), "a strip's +").tap()
        let works = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'work.commentary:'"))
        require(works.firstMatch, "a commentary in the Library").tap()
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.' AND identifier CONTAINS 'commentary:'")).firstMatch
        require(tab, "the commentary's tab").press(forDuration: 1.0)
        require(any("tabs.menu"), "the commentary tab's menu")
        let picker = any("tabs.menu").descendants(matching: .button).matching(NSPredicate(format: "label CONTAINS 'Link to the Bible'")).firstMatch
        require(picker, "Link to the Bible in the menu")
        let current = (picker.value as? String) ?? picker.label
        picker.tap()
        let other = current.contains("Unlinked") ? "Follows the Bible" : "Unlinked"
        require(app.buttons[other].firstMatch, "the choice \(other)").tap()
        for _ in 0..<16 where any("tabs.menu").exists { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(any("tabs.menu").exists, "a link chosen put the card away")
    }

    // MARK: Helpers

    /// A tab face shown whole in the strip's scroll (asked whether it's hittable only then: a face
    /// scrolled away may have no activation point).
    private func onStrip(_ face: XCUIElement, _ strip: XCUIElement) -> Bool {
        let f = face.frame, s = strip.frame
        return abs(f.midY - s.midY) < 20 && f.minX >= s.minX && f.maxX <= s.maxX && face.isHittable
    }

    private func strips() -> [XCUIElement] {
        app.descendants(matching: .any).matching(identifier: "reader.tabs").allElementsBoundByIndex.filter(\.exists)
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
