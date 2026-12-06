import XCTest

/// The column beside the text's things as tabs in the tiles on the iPad (lane Every tab, E3; before
/// it, the column of docs/lanes/beside-tabs.md) by the hardware keyboard and touch, in a true Release
/// build with the 1 MB stack: ⌥⌘C, the commentary's +, a second compared side by side, the iPad
/// turned (below the Bible upright), the tabs coming back after a relaunch. After every risky step a
/// real control is queried: a hung app still reports `runningForeground` (docs/ipad-reliability.md).
///
/// The column's sizes are shares of the room the reader offers and its layout is chosen from that
/// room alone, so nothing here should loop; this is the check that it doesn't, in the part of the
/// app the iPad's layout hangs came from.
///
/// Opt-in, on a populated simulator (a scratch study with NASB95 in the app's Native folder and the
/// reference files in Documents/Reference, sync off; release-gate.sh prepares it):
/// `TEST_RUNNER_WOL_BESIDE_TABS=1`, or the gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class BesideTabsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var windowed = false
    private var steps: [String] = []

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_BESIDE_TABS") else {
            throw ReleaseGate.skip("Prepare a populated simulator (release-gate.sh does); set TEST_RUNNER_WOL_BESIDE_TABS=1")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // The first launch starts from Henry alone, whatever an earlier run kept: the model reads these
        // once, at launch. Not the sizes, which the column reads as it draws (an argument would outrank
        // every drag), and not at the relaunch, which checks the tabs the app kept.
        app.launchArguments = ["-drawingTypedWordsOpen", "NO", "-besideTabs", "()", "-besideColumns", "(\"matthew-henry\")",
                               "-besideUnlinked", "()", "-besideOpen", "NO", "-besideBelow", "NO", "-besideActive", "0"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        app?.terminate()
        if windowed { multitasking("fullScreenApps") }
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    /// Lane Every tab, E3: on the iPad the column's things are tabs in the tiles. ⌥⌘C opens the
    /// usual commentary as a tab of its own at the Bible's right, linked; its + opens Every work and
    /// compares a second commentary side by side; upright, a commentary opens below the Bible; a
    /// relaunch keeps them; the Bible keeps the keys throughout.
    func testColumnTabsOpenedLinkedComparedTurnedAndRelaunched() throws {
        try ReleaseGate.requireIPadStack()
        launch()
        let bible = require(any("tab.bible"), "the Bible's tab")
        // ⌥⌘C: Henry's tab, in a tile at the Bible's right.
        let henry = any("tab.page:column/matthew-henry")
        press("c", [.command, .option], until: henry)
        require(henry, "⌥⌘C opened the usual commentary as a tab")
        XCTAssertGreaterThan(henry.frame.minX, bible.frame.maxX - 1, "at the Bible's right")
        alive("⌥⌘C", henry)
        shot("landscape: the commentary as a tab at the Bible's right")

        // Its + : Every work as a tab beside it, then Barnes compared side by side in a tile of its own.
        add("Every Source on This Verse", choosing: nil)
        let everyWork = require(any("tab.page:column/every-work"), "Every work as a tab")
        XCTAssertEqual(everyWork.frame.minY, henry.frame.minY, accuracy: 4, "in the commentary's tile, on its strip")
        alive("Every work opened", everyWork)
        require(henry, "Henry's tab still there").tap()
        add("Compare with a Second Commentary…", choosing: "Barnes")
        let barnes = require(any("tab.page:column/barnes"), "Barnes as a tab")
        XCTAssertGreaterThan(barnes.frame.minX, henry.frame.minX + 40, "side by side, at its right")
        alive("compared", barnes)
        shot("landscape: two commentaries side by side beside the Bible")

        // Put away and opened again upright: below the Bible (as before tiles, decision 118's 0.91.1).
        // Off: the tabs close (pressed again only if the simulator dropped the key).
        app.typeKey("c", modifierFlags: [.command, .option])
        if !henry.waitForNonExistence(timeout: 4) { app.typeKey("c", modifierFlags: [.command, .option]) }
        XCTAssertTrue(henry.waitForNonExistence(timeout: 5), "⌥⌘C again closed the commentary tabs")
        turn(to: .portrait)
        alive("turned upright", bible)
        press("c", [.command, .option], until: henry)
        require(henry, "⌥⌘C brought them back")
        XCTAssertGreaterThan(henry.frame.minY, bible.frame.maxY + 40, "upright, below the Bible")
        alive("upright", henry)
        shot("portrait: the commentary below the Bible")
        turn(to: .landscapeLeft)
        alive("turned back", henry)

        // Relaunched: the tabs are kept.
        app.terminate()
        app.launchArguments = ["-drawingTypedWordsOpen", "NO"]
        launch()
        require(any("tab.page:column/matthew-henry"), "Henry's tab after a relaunch", timeout: 30)
        alive("relaunched", any("tab.bible"))
    }

    // MARK: Steps

    private var column: XCUIElement { any("beside.column") }

    private func chip(_ id: String) -> XCUIElement { app.buttons["beside.tab.\(id)"] }

    /// The tabs in the strip, in order.
    private func tabs() -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'beside.tab.' AND NOT (identifier BEGINSWITH 'beside.tab.link.') AND NOT (identifier BEGINSWITH 'beside.tab.close.')"))
            .allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }.map { String($0.identifier.dropFirst("beside.tab.".count)) }
    }

    /// The tab with the focus.
    private func focusedTab() -> String? {
        let focused = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'beside.tab.' AND value == 'focused'")).firstMatch
        return focused.waitForExistence(timeout: 3) ? String(focused.identifier.dropFirst("beside.tab.".count)) : nil
    }

    /// + and one of its items, and (a commentary) the work chosen in the chooser by its name.
    private func add(_ item: String, choosing work: String?) {
        let plus = require(app.buttons["beside.add"], "+ beside the text")
        let entry = app.buttons[item].firstMatch
        plus.tap()
        if !entry.waitForExistence(timeout: 3) { plus.tap() }
        require(entry, item).tap()
        guard let work else { return }
        // The chooser's rows ("Barnes, 12 notes…"), not a tab ("Barnes, showing").
        let title = app.staticTexts[item.hasPrefix("Compare") ? "Compare with a second commentary" : "A commentary beside the text"]
        require(title, "the chooser", timeout: 10)
        // Found by name, as he would in a long list (the rows load as they scroll).
        let find = app.textFields["Find by title, writer or kind"]
        if find.waitForExistence(timeout: 3) {
            find.tap()
            find.typeText(String(work.dropLast()))
        }
        let choice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT (identifier BEGINSWITH 'beside.tab')", work)).firstMatch
        require(choice, "\(work) in the chooser", timeout: 10).tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the chooser closes")
    }

    /// ⋯ beside the text and the items along its path.
    private func arrange(_ path: [String]) {
        let menu = require(app.buttons["beside.arrange"], "⋯ beside the text")
        menu.tap()
        if !app.buttons[path[0]].firstMatch.waitForExistence(timeout: 3) { menu.tap() }
        for item in path { require(app.buttons[item].firstMatch, item).tap() }
    }

    /// The sidebar's Layouts (decision 118: layouts left the column's ⋯) and the items along its path;
    /// the sidebar put away again after.
    private func layouts(_ path: [String]) {
        let menu = app.buttons["layouts.menu"].firstMatch
        if !menu.exists || !menu.isHittable {
            let show = app.buttons["Show Sidebar"].firstMatch
            if show.exists { show.tap() }
            // Housekeeping folds at the sidebar's foot (lane w1-navigation): open it first.
            let housekeeping = app.buttons["rail.fold.Housekeeping"].firstMatch
            if housekeeping.waitForExistence(timeout: 3), housekeeping.value as? String == "Folded" { housekeeping.tap() }
        }
        require(menu, "the sidebar's Layouts").tap()
        if !app.buttons[path[0]].firstMatch.waitForExistence(timeout: 3) { menu.tap() }
        for item in path { require(app.buttons[item].firstMatch, item).tap() }
        let hide = app.buttons["Hide Sidebar"].firstMatch
        if hide.waitForExistence(timeout: 2), hide.isHittable { hide.tap() }
    }

    /// A divider dragged sideways from its middle, slowly.
    private func drag(_ handle: XCUIElement, by dx: CGFloat) {
        require(handle, "the divider \(handle.identifier)")
        let from = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.3, thenDragTo: from.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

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

    private func reader() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
    }

    private func backToTheBibleIfCollapsed() {
        if reader().waitForExistence(timeout: 3) { return }
        let sidebar = app.buttons["Show Sidebar"].firstMatch
        if sidebar.exists { sidebar.tap() }
        if reader().waitForExistence(timeout: 10) { return }
        let bible = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bible'")).firstMatch
        require(bible, "the Bible in the sidebar").tap()
        require(reader(), "the Bible from the sidebar in a narrow window")
    }

    /// A shortcut, pressed once more if the simulator dropped it.
    private func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags, until result: XCUIElement) {
        app.typeKey(key, modifierFlags: modifiers)
        if !result.waitForExistence(timeout: 4) { app.typeKey(key, modifierFlags: modifiers) }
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

    private func windowedApps() {
        windowed = true // armed before the change, so a failure still restores Full Screen Apps
        multitasking("windowedApps")
    }

    private func multitasking(_ choice: String) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 5) { settings.swipeUp() }
        guard row.waitForExistence(timeout: 5) else { return XCTFail("Settings › Multitasking & Gestures") }
        row.tap()
        let button = settings.buttons["com.apple.settings.multitaskingAndGestures.\(choice)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the \(choice) mode")
        if !button.isSelected { button.tap() }
        XCTAssertTrue(button.isSelected, "the \(choice) mode is selected")
        settings.terminate()
    }

    /// Drags the window's bottom-right corner towards a width (IPadReliabilityUITests' way: anchored
    /// to the window, as Windowed Apps can report an origin of zero for a centred window) and returns
    /// the width reached; the test judges by the widths actually reached.
    private func resize(to width: CGFloat) -> CGFloat {
        for _ in 0..<4 {
            let window = app.windows.firstMatch
            let frame = window.frame
            let origin = window.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: frame.width - 6, dy: frame.height - 6))
            let to = origin.withOffset(CGVector(dx: width - 6, dy: min(frame.height, 500) - 6))
            from.press(forDuration: 0.5, thenDragTo: to, withVelocity: 250, thenHoldForDuration: 0.2)
            XCTAssertEqual(app.state, .runningForeground, "resizing towards \(Int(width))")
            let after = window.frame.width
            if abs(after - width) < 8 || abs(after - frame.width) < 1 { break }
        }
        let actual = app.windows.firstMatch.frame.width
        print("BESIDE TABS resize target \(Int(width)): \(Int(actual))")
        return actual
    }
}
