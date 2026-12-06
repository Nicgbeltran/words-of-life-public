import XCTest

/// Lane Tab drag by touch, in a true Release build with the 1 MB stack (docs/lanes/tab-drag.md): a
/// held tab rides in its strip and a neighbour gives way after half a tab; let go on its own place,
/// nothing moves; dropped on another tile's strip, it joins it there; and in a strip that scrolls, a
/// still hold of a moment then a move lifts it, while a quick swipe still scrolls and a hold kept
/// still is the tab menu, and a move from there carries it (lane tab-hold-drag: on 0.153.0 a hold past
/// half a second was the menu's and nothing lifted). Each check names its strip (the integrator, round 2). On 0.128.0 a tab moved
/// 0.7 of its width stayed put, and a hold then a sideways move scrolled the strip instead. A class of
/// its own (a fresh install); the tabs come from a debug step (`opentab=`), never the study.
///
/// Opt-in, on a populated simulator (release-gate.sh prepares it): `TEST_RUNNER_WOL_TILES=1`, or the
/// gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class TabDragUITests: XCTestCase {
    private var app: XCUIApplication!
    private var steps: [String] = []
    private let today = "tab.today", prayer = "tab.prayer", memory = "tab.memory", study = "tab.study"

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

    /// A strip that fits: Today, Prayer and Memory beside the Bible in its wide tile.
    func testAlongAStripThatFitsATabRidesAndANeighbourGivesWayAfterHalfATab() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1,opentab=memory:1")
        XCTAssertEqual(order([today, prayer, memory]), [today, prayer, memory], "the strip as opened")

        // Today 0.3 of its width right: its own place (nothing moves, nothing saved).
        drag(today, by: 0.3)
        alive("Today let go on its own place", any(today))
        XCTAssertEqual(order([today, prayer, memory]), [today, prayer, memory], "let go on its own place: as it was")

        // 0.7 of its width right: past half of Prayer, it takes Prayer's place (on 0.128.0 it stayed).
        drag(today, by: 0.7)
        alive("Today 0.7 right", any(today))
        shot("1 today after prayer")
        XCTAssertEqual(order([today, prayer, memory]), [prayer, today, memory], "a neighbour gave way after half a tab")

        // Memory two places left in one gesture, after a still hold of a moment ("I hold the tab"):
        // the drag goes on after its own place closes.
        drag(memory, by: -2.1, hold: 0.4)
        alive("Memory two places left", any(memory))
        XCTAssertEqual(order([today, prayer, memory]), [memory, prayer, today], "two places in one gesture")
    }

    /// Two tiles' strips: Prayer from the Bible's strip onto the other tile's.
    func testATabDroppedOnAnotherTilesStripJoinsItThere() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1")
        // The second tile's tabs: right of the Bible's strip's last tab (the tiles side by side).
        let bibleRight = max(any("tab.bible").frame.maxX, any(today).frame.maxX, any(prayer).frame.maxX)
        let theirs = allTabs().filter { $0.frame.minX > bibleRight + 20 }
        let target = try XCTUnwrap(theirs.max { $0.frame.maxX < $1.frame.maxX }, "a tab in the second strip")
        let targetID = target.identifier, targetX = target.frame.maxX
        let face = any(prayer).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: face.midX, dy: face.midY))
        // Its face wholly past the other strip's last tab (held by its middle): after it.
        let to = origin.withOffset(CGVector(dx: targetX + face.width / 2 + 16, dy: target.frame.midY))
        from.press(forDuration: 0.35, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.6)
        alive("Prayer onto the other strip", any(prayer))
        shot("2 prayer in the other strip")
        XCTAssertGreaterThan(any(prayer).frame.minX, bibleRight, "it left the Bible's strip for the other tile's")
        XCTAssertEqual(order([targetID, prayer]), [targetID, prayer], "it joined the other strip after its last tab")
    }

    /// A strip that scrolls: Notes, Today and Prayer in the narrow tile beside the Bible (they don't
    /// fit; on 0.128.0 a hold then a sideways move scrolled it).
    /// The first real-mouse run recorded a tile's lone tab far from where it was drawn, and the drop
    /// reads those places: over its leading half, the dropped tab goes before it.
    func testATabDroppedOnALoneTabsLeadingHalfGoesBeforeIt() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1")
        let bibleRight = max(any("tab.bible").frame.maxX, any(today).frame.maxX, any(prayer).frame.maxX)
        let theirs = allTabs().filter { $0.frame.minX > bibleRight + 20 }
        XCTAssertEqual(theirs.count, 1, "the second tile holds one tab")
        let target = try XCTUnwrap(theirs.first, "a tab in the second strip")
        let targetID = target.identifier, targetFrame = target.frame
        let face = any(prayer).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: face.midX, dy: face.midY))
        // Held by its middle: its leading edge just inside the lone tab's.
        let to = origin.withOffset(CGVector(dx: targetFrame.minX + face.width / 2 + 4, dy: targetFrame.midY))
        from.press(forDuration: 0.35, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.6)
        alive("Prayer onto the lone tab", any(prayer))
        shot("5 prayer before the lone tab")
        XCTAssertEqual(order([targetID, prayer]), [prayer, targetID], "it went before the lone tab")
    }

    func testInAStripThatScrollsAHoldThenAMoveLiftsAQuickSwipeScrollsAndAStillHoldIsTheMenu() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=study:2,opentab=today:2,opentab=prayer:2")
        let three = [study, today, prayer]
        let start = order(three)
        XCTAssertEqual(start, three, "the strip as opened")
        XCTAssertGreaterThan(any(study).frame.minX, any("tab.bible").frame.maxX, "in the tile beside the Bible's")
        shot("3 a strip that scrolls")

        // A still hold of a moment, then a move left past half of Today: Prayer (the front tab, in
        // view) lifts and takes Today's place.
        drag(prayer, by: -0.8, hold: 0.4)
        alive("a hold then a move", any(prayer))
        shot("4 held then moved")
        XCTAssertEqual(order(three), [study, prayer, today], "the hold lifted it along its strip")

        // A quick swipe right on Prayer: the strip scrolls toward its start, nothing lifts.
        let x0 = any(prayer).frame.minX
        drag(prayer, by: 0.8, hold: 0.02, velocity: .fast)
        alive("a quick swipe on the strip", any(prayer))
        XCTAssertEqual(order(three), [study, prayer, today], "a quick swipe moved no tab")
        XCTAssertGreaterThan(any(prayer).frame.minX, x0 + 20, "the strip scrolled")

        // Held still past half a second: the tab menu, and nothing drags.
        // On Notes, at the strip's start now in view.
        let held = order(three)
        any(study).press(forDuration: 1.2)
        let menu = app.buttons["Close Other Tabs"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 4), "a still hold opened the tab menu")
        shot("5 the tab menu")
        dismissMenu(menu)
        alive("the menu dismissed", any(prayer))
        XCTAssertEqual(order(three), held, "a still hold moved nothing")

        // Held past the menu's half second and then moved: the menu goes and the tab is carried
        // ("hold a tab and simply drag and drop it", 2026-11-09; on 0.153.0 nothing lifted).
        drag(study, by: 1.2, hold: 0.9)
        alive("a late move", any(prayer))
        shot("5b carried after the menu")
        XCTAssertFalse(any("tabs.menu").exists, "the move put the menu away")
        XCTAssertFalse(app.buttons["Close Other Tabs"].exists, "no menu left over from the hold")
        XCTAssertEqual(order(three), [prayer, study, today], "the hold past half a second still carried it")
    }

    /// Held a full second, as a finger does, then carried onto the other tile's strip.
    func testHeldASecondThenCarriedOntoAnotherTilesStrip() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1")
        let bibleRight = max(any("tab.bible").frame.maxX, any(today).frame.maxX, any(prayer).frame.maxX)
        let theirs = allTabs().filter { $0.frame.minX > bibleRight + 20 }
        let target = try XCTUnwrap(theirs.max { $0.frame.maxX < $1.frame.maxX }, "a tab in the second strip")
        let targetID = target.identifier, targetX = target.frame.maxX, targetY = target.frame.midY
        let face = any(prayer).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: face.midX, dy: face.midY))
            .press(forDuration: 1.0, thenDragTo: origin.withOffset(CGVector(dx: targetX + face.width / 2 + 16, dy: targetY)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.6)
        alive("Prayer held then onto the other strip", any(prayer))
        shot("9 held a second, in the other strip")
        XCTAssertFalse(any("tabs.menu").exists, "no menu after a carry")
        XCTAssertGreaterThan(any(prayer).frame.minX, bibleRight, "it left the Bible's strip for the other tile's")
        XCTAssertEqual(order([targetID, prayer]), [targetID, prayer], "it joined the other strip")
    }

    /// Held a full second, then carried to the lower part of the Bible's page: a new tile below.
    func testHeldASecondThenCarriedToATilesEdgeMakesATile() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1")
        let before = strips().count
        let face = any(prayer).frame
        let bible = any("tab.bible").frame
        let height = app.windows.firstMatch.frame.height
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: face.midX, dy: face.midY))
            .press(forDuration: 1.0, thenDragTo: origin.withOffset(CGVector(dx: bible.maxX + 40, dy: height * 0.85)),
                   withVelocity: .slow, thenHoldForDuration: 0.4)
        Thread.sleep(forTimeInterval: 0.8)
        alive("Prayer held then to an edge", any(prayer))
        shot("10 held a second, a new tile")
        XCTAssertEqual(strips().count, before + 1, "a tile of its own")
        XCTAssertGreaterThan(any(prayer).frame.minY, any("tab.bible").frame.maxY, "the new tile is below")
    }

    /// Held still and let go: the tab's menu with its items and a submenu that opens, and nothing moved.
    func testHeldStillAndLetGoShowsTheTabsMenu() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1")
        let tabs = [today, prayer]
        let start = order(tabs)
        any(prayer).press(forDuration: 1.0)
        require(any("tabs.menu"), "the tab's menu after a hold let go")
        shot("11 the tab's menu")
        for name in ["New Tab", "Close Tab", "Close Other Tabs", "Close All Tabs", "Show All Tabs"] {
            XCTAssertTrue(app.buttons[name].firstMatch.exists, "\(name) in the menu")
        }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move to a New Tile'")).firstMatch.exists, "Move to a New Tile")
        XCTAssertEqual(order(tabs), start, "a hold let go moved nothing")

        let move = app.buttons["Move to Tile"].firstMatch
        require(move, "Move to Tile").tap()
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tile '")).firstMatch
        require(tile, "Move to Tile's tiles")
        tile.tap()
        Thread.sleep(forTimeInterval: 0.8)
        alive("a tile chosen from the submenu", any(prayer))
        XCTAssertFalse(any("tabs.menu").exists, "a row chosen put the menu away")

        any(today).press(forDuration: 1.0)
        require(any("tabs.menu"), "the menu again")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).tap()
        for _ in 0..<12 where any("tabs.menu").exists { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(any("tabs.menu").exists, "a touch elsewhere put the menu away")
    }

    /// A row of a submenu that opens a tab puts the card away, and so does anything that changes the
    /// tiles under it (on tip 71ed0f6c the tab opened behind a card still up).
    func testTheCardGoesWhenABibleIsChosenOrTheTilesChange() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1")
        any("tab.bible").press(forDuration: 1.0)
        require(any("tabs.menu"), "the Bible tab's menu")
        require(app.buttons["Open in New Tab"].firstMatch, "Open in New Tab").tap()
        let study = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'NASB95'")).firstMatch
        require(study, "the Bibles in Open in New Tab").tap()
        for _ in 0..<16 where any("tabs.menu").exists { Thread.sleep(forTimeInterval: 0.25) }
        shot("13 a Bible chosen")
        XCTAssertFalse(any("tabs.menu").exists, "a Bible chosen put the card away")

        // Close Tab from the keyboard while the card is up: the tiles change under it.
        any(prayer).tap()
        XCTAssertTrue(waitSelected(prayer), "Prayer in front")
        any(prayer).press(forDuration: 1.0)
        require(any("tabs.menu"), "Prayer's menu")
        app.typeKey("w", modifierFlags: .control)
        for _ in 0..<16 where any(prayer).exists { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(any(prayer).exists, "the keyboard closed Prayer")
        for _ in 0..<16 where any("tabs.menu").exists { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(any("tabs.menu").exists, "the tiles changed under it: the card went")
    }

    /// A press longer than a tap but let go before the menu: still a tap, on the tab or on its ×.
    func testASlowTapSelectsAndASlowTapOnTheCloseButtonCloses() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1,opentab=memory:1")
        any(today).press(forDuration: 0.3)
        XCTAssertTrue(waitSelected(today), "a slow tap selected Today")
        XCTAssertFalse(any("tabs.menu").exists, "no menu before the half second")
        Thread.sleep(forTimeInterval: 0.8)
        let face = any(today).frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: face.maxX - 22, dy: face.midY)).press(forDuration: 0.3)
        for _ in 0..<12 where any(today).exists { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(any(today).exists, "a slow tap on the × closed Today")
    }

    /// Upright, a tab held a second and carried along its strip.
    func testHeldASecondThenCarriedWhileUpright() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1,opentab=memory:1")
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait), "the app turned upright")
        Thread.sleep(forTimeInterval: 1)
        let three = [today, prayer, memory]
        XCTAssertEqual(order(three), three, "the strip as opened")
        drag(today, by: 0.8, hold: 1.0)
        alive("Today held upright", any(today))
        shot("12 upright")
        XCTAssertEqual(order(three), [prayer, today, memory], "held a second, it took Prayer's place")
    }

    /// What the tab's press still does while the pan may run beside it (the branch review): a tap
    /// selects, and a drag that lifts doesn't also select or close.
    func testATapSelectsAndADragNeitherSelectsNorCloses() throws {
        try ReleaseGate.requireIPadStack()
        launch(tabs: "opentab=today:1,opentab=prayer:1,opentab=memory:1")

        any(today).tap()
        XCTAssertTrue(waitSelected(today), "a tap selected Today")
        shot("6 today selected")

        // A short slide on Prayer, a tab behind: it rides and goes home, and isn't brought forward.
        drag(prayer, by: 0.2)
        alive("a short slide on a tab behind", any(prayer))
        shot("7 after the slide on prayer")
        XCTAssertFalse(any(prayer).isSelected, "the slide didn't also select Prayer")
        XCTAssertTrue(any(today).isSelected, "Today stayed the front tab")

        // A short slide that starts on Today's ×: it may lift, and must not close it.
        let face = any(today).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        origin.withOffset(CGVector(dx: face.maxX - 22, dy: face.midY))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: face.maxX - 22 - 15, dy: face.midY)),
                   withVelocity: .slow, thenHoldForDuration: 0.2)
        Thread.sleep(forTimeInterval: 0.6)
        shot("8 after the slide on the close button")
        XCTAssertTrue(any(today).exists, "a slide from the × didn't close Today")
    }

    // MARK: Helpers

    private func waitSelected(_ id: String) -> Bool {
        for _ in 0..<20 where !any(id).isSelected { Thread.sleep(forTimeInterval: 0.25) }
        return any(id).isSelected
    }

    private func dismissMenu(_ menu: XCUIElement) {
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        if menu.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).tap() }
    }

    private func launch(tabs: String) {
        app.launchEnvironment["WOL_DEMO"] = tabs
        app.launch()
        turn(to: .landscapeLeft)
        require(any("tab.bible"), "the Bible's tab", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        require(any(tabs.contains("prayer") ? prayer : today), "the tabs opened by the debug step", timeout: 20)
    }

    /// A tab dragged sideways by `widths` of its own width, held `hold` seconds first, let go after a
    /// short rest (the face settles).
    private func drag(_ id: String, by widths: CGFloat, hold: TimeInterval = 0.2,
                      velocity: XCUIGestureVelocity = .slow) {
        let face = any(id).frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let from = origin.withOffset(CGVector(dx: face.midX, dy: face.midY))
        let to = origin.withOffset(CGVector(dx: face.midX + face.width * widths, dy: face.midY))
        from.press(forDuration: hold, thenDragTo: to, withVelocity: velocity, thenHoldForDuration: 0.3)
        // The settle (150 ms) and the move.
        Thread.sleep(forTimeInterval: 0.6)
    }

    /// Tabs of one strip, left to right by where they stand (scrolled-away ones too). The strips
    /// stand side by side at one height, so a strip is told by its tabs, not by a container.
    private func order(_ ids: [String]) -> [String] {
        ids.sorted { any($0).frame.minX < any($1).frame.minX }
    }

    private func strips() -> [XCUIElement] {
        app.descendants(matching: .any).matching(identifier: "reader.tabs").allElementsBoundByIndex.filter(\.exists)
    }

    private func allTabs() -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.'")).allElementsBoundByIndex
            .filter(\.exists)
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
        // Already turned (with the Mac locked the simulator doesn't turn from a test; the runner turns
        // it first with `devicectl device orientation set`): what matters is the window's shape.
        let window = app.windows.firstMatch.frame
        if orientation.isLandscape, window.width > window.height { return }
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: orientation),
                      "the app didn't turn \(orientation.isLandscape ? "to landscape" : "upright") (a simulator never shown doesn't)",
                      file: file, line: line)
    }
}
