import XCTest

/// The surfaces the "pending runtime" sections of docs/ipad-reliability.md name, in a true Release
/// build with the 1 MB stack and no debug hooks: the Memory page in each input mode (rounds 2–4,
/// with Vision itself reading the ink, not the injected reader), Memory opened beside an unfinished
/// drawing (round 2), and the reader's More opening Clippings (round 4, the clippings shelf) — at
/// full width, turned, and in narrow Windowed Apps windows. After every risky step a real control
/// is queried: a hung app still reports `runningForeground` (docs/ipad-reliability.md).
///
/// The Debug-hook classes (MemoryPageUITests and the rest) check the same rounds' details on a
/// scratch study; release-gate.sh runs them in an optimized build with the 1 MB stack too.
///
/// Opt-in, on a populated simulator (a scratch study with NASB95 in the app's Native folder and the
/// reference files in Documents/Reference, sync off; release-gate.sh prepares it):
/// `TEST_RUNNER_WOL_PENDING_RELEASE=1`, or the gate's `TEST_RUNNER_WOL_RELEASE_GATE=1`.
final class ReleaseGateUITests: XCTestCase {
    private var app: XCUIApplication!
    private var windowed = false

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_PENDING_RELEASE") else {
            throw ReleaseGate.skip("Prepare a populated simulator (release-gate.sh does); set TEST_RUNNER_WOL_PENDING_RELEASE=1")
        }
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // This run only: no commentary column, the typed words folded. Not `-memoryInputMode`: an
        // argument outranks the saved mode, so the page would go back to it whenever a narrow window
        // builds the view again (a fresh install starts in First letters anyway).
        app.launchArguments = ["-besideOpen", "NO", "-drawingTypedWordsOpen", "NO"]
        addUIInterruptionMonitor(withDescription: "Keyboard Detected") { alert in alert.label.contains("Keyboard Detected") }
        // The stack check launches nothing: no turn for it (a turn back has waited minutes on SpringBoard).
        if !name.contains("testTheAppUnderTestHasTheIPadsStack") { XCUIDevice.shared.orientation = .landscapeLeft }
        #endif
    }

    override func tearDown() {
        app?.terminate()
        if windowed { multitasking("fullScreenApps") }
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    /// Whichever build the gate runs, the app under test must have the iPad's 1 MB main stack.
    func testTheAppUnderTestHasTheIPadsStack() {
        XCTAssertEqual(ReleaseGate.appMainStackSize(), ReleaseGate.oneMegabyte,
                       "build for testing with -configuration Release: project.yml links the simulator's Release app with a 1 MB stack")
    }

    func testMemoryAnswersInEachInputModeWideTurnedAndNarrow() throws {
        try ReleaseGate.requireIPadStack()
        launch()
        openMemory()
        let uid = addVerse("Ps 23:1")
        tap(app.buttons["memory.practiseAny." + uid], opens: app.buttons["memory.input.fullWords"], "free practice")

        tap(app.buttons["memory.input.firstLetters"], opens: app.textFields["memory.practice.field"], "First letters")
        let letters = visible(app.textFields["memory.practice.field"])
        letters.tap()
        letters.typeText("xq")
        alive("typing first letters", letters)

        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"], "Full words")
        let words = visible(app.textViews["memory.words.field"])
        words.tap()
        words.typeText("invented words for the gate")
        tap(app.buttons["memory.writing.check"], opens: any("memory.writing.result"), "Check whole words")
        alive("checking whole words", app.buttons["memory.writing.check"])

        tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"), "Handwriting")
        let finger = app.buttons["Finger ink"]
        if finger.waitForExistence(timeout: 3) { visible(finger).tap() } // Release is Pencil-only until asked
        let canvas = inView(any("memory.ink.canvas"))
        let from = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.2))
        let to = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.3))
        from.press(forDuration: 0.1, thenDragTo: to)
        if require(any("memory.ink.strokes"), "the stroke count").label.hasPrefix("0 ") { from.press(forDuration: 0.1, thenDragTo: to) }
        let strokes = any("memory.ink.strokes").label
        XCTAssertFalse(strokes.hasPrefix("0 "), "a finger stroke must write ink: \(strokes)")
        // Vision reads the page on its worker; the page answers while it does and after.
        visible(app.buttons["memory.writing.check"]).tap()
        alive("checking ink", any("memory.ink.canvas"))
        require(any("memory.writing.result"), "Vision's reading of the ink", timeout: 90)
        alive("ink checked", app.buttons["memory.writing.check"])
        shot("Memory, handwriting checked, landscape")

        turn(to: .portrait)
        alive("turned to portrait", app.buttons["memory.writing.check"])
        XCTAssertEqual(require(any("memory.ink.strokes"), "strokes after turning").label, strokes, "the same canvas after turning")
        tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"], "Full words in portrait")
        tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"), "Handwriting in portrait")
        XCTAssertEqual(require(any("memory.ink.strokes"), "strokes after switching").label, strokes, "the ink stays across modes")
        turn(to: .landscapeLeft)
        alive("turned back", app.buttons["memory.writing.check"])

        // Narrow windows: the same page, canvas and ink, at each width the window really reaches.
        // Pencil only again first, or the drags that resize the window would ink the page.
        let pencil = app.buttons["Pencil only"]
        if pencil.waitForExistence(timeout: 3) { visible(pencil).tap() }
        windowedApps()
        app.activate()
        var reached: [Int] = []
        for width in [860, 744, 600, 420] {
            reached.append(Int(resize(to: CGFloat(width))))
            backToMemoryIfCollapsed()
            alive("Memory at \(reached.last!) points", any("memory.ink.canvas"))
            XCTAssertEqual(require(any("memory.ink.strokes"), "strokes at \(reached.last!)").label, strokes, "the ink stays at \(reached.last!) points")
            tap(app.buttons["memory.input.fullWords"], opens: app.textViews["memory.words.field"], "Full words at \(reached.last!)")
            tap(app.buttons["memory.input.handwriting"], opens: any("memory.ink.canvas"), "Handwriting at \(reached.last!)")
            alive("modes at \(reached.last!) points", app.buttons["memory.writing.check"])
        }
        shot("Memory, narrow window")
        print("RELEASE GATE Memory widths reached: \(reached)")
        XCTAssertTrue(reached.contains { $0 < 600 }, "a compact window: \(reached)")
    }

    func testMemoryBesideAnUnfinishedDrawingKeepsItsWordsAndInk() throws {
        try ReleaseGate.requireIPadStack()
        launch()
        let close = startDrawing(words: "Release gate words")
        press("m", [.command, .shift], until: any("memory.page")) // Go › Memory
        require(any("memory.page"), "Memory beside the unfinished drawing")
        alive("Memory beside the drawing", app.buttons["memory.add.button"])
        shot("Memory beside the unfinished drawing")
        let back = app.buttons["memory.back"].exists ? app.buttons["memory.back"] : app.buttons["memory.drawing.backToWriting"]
        require(back, "Memory's way back").tap()
        alive("back from Memory", close)
        // Unsaved ink: the box's one button reads Done (Close with nothing to save; lane S2 step 2).
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'saveAndClose' AND label == 'Done'")).firstMatch.waitForExistence(timeout: 8), "the unsaved ink is still there")
        assertWords("Release gate words")
        turn(to: .portrait)
        alive("the drawing turned", close)
        press("m", [.command, .shift], until: any("memory.page"))
        require(any("memory.page"), "Go › Memory in portrait")
        alive("Memory in portrait", app.buttons["memory.add.button"])
        let again = app.buttons["memory.back"].exists ? app.buttons["memory.back"] : app.buttons["memory.drawing.backToWriting"]
        require(again, "Memory's way back in portrait").tap()
        // Upright, the page's tab shares one strip with the Bible's (lane leaf-tabs, decision 245): Memory's way
        // back is to the Bible, and the page stays open behind it, its typed words and ink not yet saved. Its
        // own tab brings it forward again.
        pageTabForward()
        alive("back in portrait", close)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'saveAndClose' AND label == 'Done'")).firstMatch.waitForExistence(timeout: 8), "the unsaved ink is still there in portrait")
        assertWords("Release gate words")
        // Saved, so the next test doesn't open on this drawing (the app reopens unfinished ink).
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "Save and close closes the box")
        alive("the note saved", reader())
    }

    func testReaderMoreOpensClippingsWideTurnedAndNarrow() throws {
        try ReleaseGate.requireIPadStack()
        launch()
        var seen: [String] = []
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeLeft] {
            turn(to: orientation)
            alive("turned to \(orientation.rawValue)", reader())
            openAndCloseClippings("orientation \(orientation.rawValue)")
            seen.append("orientation \(orientation.rawValue)")
        }
        windowedApps()
        app.activate()
        for width in [860, 744, 600, 420] {
            let actual = Int(resize(to: CGFloat(width)))
            backToTheBibleIfCollapsed()
            alive("the reader at \(actual) points", reader())
            openAndCloseClippings("\(actual) points")
            seen.append("\(actual) points")
        }
        print("RELEASE GATE Clippings opened at: \(seen)")
        XCTAssertTrue(seen.contains { ($0.split(separator: " ").first.flatMap { Int($0) } ?? 9999) < 600 }, "a compact window: \(seen)")
    }

    // MARK: Steps

    private func launch() {
        app.launch()
        turn(to: .landscapeLeft) // turned before launch, it can come up upright
        require(reader(), "the reader after launch: is the study in the app's Native folder?", timeout: 60)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        // An earlier test's unfinished drawing reopens at launch (and covers a narrow reader): save it.
        let recovered = app.buttons["saveAndClose"]
        if recovered.waitForExistence(timeout: 3) {
            recovered.tap()
            XCTAssertTrue(recovered.waitForNonExistence(timeout: 10), "a recovered drawing closes")
        }
    }

    private func reader() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch
    }

    private func openMemory() {
        let row = app.buttons["memory.sidebar"]
        if !app.sidebarShows, app.buttons["Show Sidebar"].firstMatch.exists {
            app.buttons["Show Sidebar"].firstMatch.tap()
        }
        // Memory is in Practice, under the window's edge on a study with notebooks and sermons (lane
        // w1-navigation: the sidebar by purpose): the sidebar's list scrolled to it.
        app.scrollSidebar(to: row)
        tap(row, opens: app.textFields["memory.add.field"], "Memory from the sidebar")
        require(any("memory.page"), "the Memory page")
    }

    /// The verse's id; adding it again (a rerun) finds the one already there.
    private func addVerse(_ reference: String) -> String {
        let existing = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "memory.practiseAny.")).firstMatch
        if !existing.waitForExistence(timeout: 2) {
            let field = visible(app.textFields["memory.add.field"])
            field.tap()
            field.typeText(reference)
            visible(app.buttons["memory.add.button"]).tap()
        }
        let practise = require(existing, "the added verse")
        return String(practise.identifier.dropFirst("memory.practiseAny.".count))
    }

    /// A narrow window can show the Notes column instead of the page it was on (at 671 points it
    /// did; at 378–458 it kept the page), and the keyboard's shortcuts didn't reach the app there.
    /// Come back as a person would: Show Sidebar, which there went back to the page's column (a few
    /// seconds later, with no sidebar), else the page's row in the sidebar. Neither starts anything
    /// (`showMemory` and `leaveToday` only choose the column), so whatever is missing was lost.
    private func comeBack(through row: XCUIElement, until shown: XCUIElement, _ what: String) {
        if shown.waitForExistence(timeout: 3) { return }
        let sidebar = app.buttons["Show Sidebar"].firstMatch
        // The simulator can drop the touch after a resize (2026-10-17's gates, twice at 671 points:
        // Show Sidebar tapped, no sidebar, no page): try again until the page or its row shows.
        for _ in 0..<3 {
            if sidebar.exists, sidebar.isHittable { sidebar.tap() }
            if shown.waitForExistence(timeout: 8) { return }
            if row.exists || app.sidebarShows { break }
        }
        // The row may sit under the sidebar's edge (lane w1-navigation: the sidebar by purpose).
        app.scrollSidebar(to: row)
        tap(row, opens: shown, what)
    }

    private func backToMemoryIfCollapsed() {
        comeBack(through: app.buttons["memory.sidebar"], until: any("memory.page"), "Memory from the sidebar in a narrow window")
        // Round 2 keeps the canvas and the results across width changes: a page without its
        // practice is a failure, not a reason to start again.
        if !app.buttons["memory.input.handwriting"].waitForExistence(timeout: 5) {
            shot("Memory without its practice after a width change")
            XCTFail("Memory's practice is still open after a width change")
        }
    }

    private func backToTheBibleIfCollapsed() {
        comeBack(through: app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bible'")).firstMatch, until: reader(),
                 "the Bible from the sidebar in a narrow window")
    }

    /// A shortcut, pressed once more if the simulator dropped it (it drops keys now and then).
    private func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags, until result: XCUIElement) {
        app.typeKey(key, modifierFlags: modifiers)
        if !result.waitForExistence(timeout: 4) { app.typeKey(key, modifierFlags: modifiers) }
    }

    /// A new handwritten note with typed words and a finger stroke, left unsaved; its Save and close.
    private func startDrawing(words: String) -> XCUIElement {
        if app.buttons["Close note"].exists { app.buttons["Close note"].tap() }
        if app.buttons["Show your writing"].exists { app.buttons["Show your writing"].tap() }
        // + Note › By Hand (lane w1-navigation: the column's pen button went into + Note).
        let add = require(app.buttons["yourWriting.newNote"].firstMatch, "+ Note")
        add.tap()
        let writing = app.buttons.matching(NSPredicate(format: "label == 'By Hand' OR label == 'Write a note by hand'")).firstMatch
        if !writing.waitForExistence(timeout: 3) { add.tap() }
        require(writing, "+ Note › By Hand").tap()
        let close = require(app.buttons["saveAndClose"], "the drawing box", timeout: 15)
        let fold = require(app.buttons["typedWords"], "typed words")
        fold.tap()
        let text = app.textViews["The note’s words"]
        if !text.waitForExistence(timeout: 3) { fold.tap() }
        require(text, "the note's words").tap()
        text.typeText(words)
        fold.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 3), "the typed words fold away")
        require(app.buttons["Pen (an even line)"], "the pen").tap()
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.62))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.64)))
        require(app.buttons.matching(NSPredicate(format: "identifier == 'saveAndClose' AND label == 'Done'")).firstMatch, "a real stroke makes unsaved ink")  // Done, not Close (lane S2 step 2)
        alive("writing in the drawing box", close)
        return close
    }

    /// The page being written, in front: where its tab stands behind another in its strip, its tab is tapped.
    private func pageTabForward() {
        let done = app.buttons["saveAndClose"]
        if done.waitForExistence(timeout: 3), done.isHittable { return }
        let tab = require(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab.page:leaf/'")).firstMatch, "the page's own tab")
        tab.tap()
        let end = Date().addingTimeInterval(8)
        while Date() < end, !(done.exists && done.isHittable) { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertTrue(done.exists && done.isHittable, "the page's tab brings its box forward")
    }

    private func assertWords(_ words: String) {
        let fold = require(app.buttons["typedWords"], "typed words")
        fold.tap()
        let text = app.textViews["The note’s words"]
        if !text.waitForExistence(timeout: 3) { fold.tap() }
        XCTAssertTrue((require(text, "the note's words").value as? String ?? "").contains(words), "the typed words are kept")
        fold.tap()
    }

    private func openAndCloseClippings(_ step: String) {
        let more = require(app.buttons.matching(NSPredicate(format: "identifier == 'reader.more' OR label == 'More reader actions'")).firstMatch,
                           "the reader's More, \(step)")
        XCTAssertTrue(more.isHittable, "More is reachable without an overflow menu or the sidebar, \(step)")
        let item = app.buttons.matching(NSPredicate(format: "label == 'Clippings' OR identifier == 'clippings.shelf'")).firstMatch
        tap(more, opens: item, "Clippings in More, \(step)")
        // Clippings is a tab (lane Every tab): open, answering, then closed from its menu.
        tap(item, opens: any("clippings.page"), "the Clippings tab, \(step)")
        let picker = require(any("clippings.collections"), "the Clippings tab answers, \(step)")
        alive("the Clippings tab open, \(step)", picker)
        shot("Clippings, \(step)")
        closeTab("page:clippings")
        XCTAssertTrue(any("clippings.page").waitForNonExistence(timeout: 8), "the Clippings tab closes, \(step)")
        alive("the shelf closed, \(step)", reader())
    }

    // MARK: Helpers

    /// Turns the iPad and waits until the app's window has turned (EveryWorkUITests' check): on a
    /// simulator only ever run headless XCTest can report a turn the app never makes.
    private func turn(to orientation: UIDeviceOrientation, file: StaticString = #filePath, line: UInt = #line) {
        let wide = orientation.isLandscape
        for _ in 0..<2 {
            XCUIDevice.shared.orientation = orientation
            let end = Date().addingTimeInterval(5)
            while Date() < end {
                let frame = app.windows.firstMatch.frame
                if (frame.width > frame.height) == wide { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
            XCUIDevice.shared.orientation = wide ? .portrait : .landscapeLeft
            sleep(1)
        }
        XCTFail("the app didn't turn \(wide ? "to landscape" : "upright")", file: file, line: line)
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


    /// The app is in front and a real control answers a query (which waits for the main thread).
    private func alive(_ step: String, _ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
        require(control, "the app answers after \(step)", file: file, line: line)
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

    /// The simulator drops the first touch after a launch, a turn or a sheet: tap again when what
    /// the tap opens doesn't come.
    private func tap(_ control: XCUIElement, opens result: XCUIElement, _ what: String) {
        visible(control).tap()
        if !result.waitForExistence(timeout: 3), control.exists, control.isHittable { control.tap() }
        require(result, what)
    }

    /// The handwriting canvas scrolled wholly into the Memory page's view, by its frame (MemoryWritingUITests'
    /// `inView`: accessibility's hit test stops above the Memory page with the Bible's sideways scroller kept
    /// behind it, while touches reach the canvas; the stroke drawn next is the proof).
    private func inView(_ canvas: XCUIElement) -> XCUIElement {
        require(canvas, "exists: \(canvas.identifier)")
        let scroll = app.scrollViews.containing(.textField, identifier: "memory.add.field").firstMatch
        func gutter(up: Bool) {
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.8 : 0.2))
            from.press(forDuration: 0.01, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.2 : 0.8)))
        }
        if scroll.exists {
            for _ in 0..<6 where !scroll.frame.contains(canvas.frame) { gutter(up: true) }
            for _ in 0..<6 where !scroll.frame.contains(canvas.frame) { gutter(up: false) }
        }
        XCTAssertTrue(scroll.frame.contains(canvas.frame), "in view: \(canvas.identifier)")
        return canvas
    }
    /// Scrolls the Memory page (in its right-hand gutter, off the canvas) until the control is hittable.
    @discardableResult
    private func visible(_ control: XCUIElement) -> XCUIElement {
        require(control, "exists: \(control.identifier)")
        guard !control.isHittable else { return control }
        let scroll = app.scrollViews.containing(.textField, identifier: "memory.add.field").firstMatch
        func gutter(up: Bool) {
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.8 : 0.2))
            from.press(forDuration: 0.01, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: up ? 0.2 : 0.8)))
        }
        if scroll.exists {
            for _ in 0..<6 where !control.isHittable { gutter(up: true) }
            for _ in 0..<6 where !control.isHittable { gutter(up: false) }
        }
        XCTAssertTrue(control.isHittable, "reachable: \(control.identifier)")
        return control
    }

    private func shot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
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

    /// Drags the window's bottom-right corner, in screen points, by the width still wanted (as
    /// MemoryDrawingUITests does), a few times while it moves, and returns the width it reached.
    /// Windowed Apps may stop short or go past; the tests judge by the widths actually reached.
    private func resize(to width: CGFloat) -> CGFloat {
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let bounds = screen.frame
        let zero = screen.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<5 {
            let frame = app.windows.firstMatch.frame
            if abs(frame.width - width) < 24 { break }
            let corner = CGPoint(x: frame.maxX - 6, y: frame.maxY - 6)
            let x = min(max(corner.x + width - frame.width, frame.minX + 60), bounds.maxX - 8)
            zero.withOffset(CGVector(dx: corner.x, dy: corner.y))
                .press(forDuration: 0.5, thenDragTo: zero.withOffset(CGVector(dx: x, dy: min(corner.y, bounds.maxY - 8))),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
            XCTAssertEqual(app.state, .runningForeground, "resizing towards \(Int(width))")
            if abs(app.windows.firstMatch.frame.width - frame.width) < 1 { break }
        }
        let actual = app.windows.firstMatch.frame.width
        print("RELEASE GATE resize target \(Int(width)): \(Int(actual))")
        return actual
    }
}
