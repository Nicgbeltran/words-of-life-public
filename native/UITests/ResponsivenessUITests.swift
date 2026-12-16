import XCTest

/// The responsiveness repairs of 2026-10-15 (wol-1015-*), in Release with the 1 MB simulator stack:
/// the tip card laid out from the width it's offered, at full, narrow and medium window widths
/// (Windowed Apps, dragged to size), and the Library's topic and article search, which ran in the
/// view's body and now runs on a worker after a pause in the typing. A real control is queried after
/// every step: a process that is still running isn't one that answers (docs/ipad-reliability.md).
///
/// Opt-in, on a prepared simulator: a fresh install with sync off, the vault's NASB95 cloned into
/// the app's Documents/Import (a new study with no notes shows the first-use tips) and
/// library.sqlite3 into Documents/Reference (docs/verification.md). TEST_RUNNER_WOL_RESPONSIVENESS=1.
final class ResponsivenessUITests: XCTestCase {
    private var windowed = false

    override func setUp() {
        continueAfterFailure = false
        letKeyboardPromptPass()
        XCUIDevice.shared.turnToPortrait()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        if windowed { multitasking("fullScreenApps") }
        super.tearDown()
    }

    func testTipCardAndLibrarySearchAnswerAtWideAndNarrowWidths() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_RESPONSIVENESS") else {
            throw ReleaseGate.skip("Prepare a fresh simulator install (NASB95 in Documents/Import, library.sqlite3 in Documents/Reference); set TEST_RUNNER_WOL_RESPONSIVENESS=1")
        }
        try ReleaseGate.requireIPadStack()
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        // A new study opens on the front door first (lane w1-frontdoor): Not now puts it away.
        let justRead = app.buttons["frontDoor.dismiss"]
        if justRead.waitForExistence(timeout: 180) { justRead.tap() }
        // The verse-number tip on a new study (after NASB95's import), the window full width.
        let gotIt = app.buttons["Got it"]
        XCTAssertTrue(gotIt.waitForExistence(timeout: 180), "no verse-number tip: is NASB95 in Documents/Import?")
        let words = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Tap a verse number'")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5), "the tip's words")
        XCTAssertEqual(arrangement(words, gotIt, becoming: "beside"), "beside",
                       "a full-width window: the buttons beside the words (\(words.frame), \(gotIt.frame))")
        shot("tip, full width", app)

        // The Library's topic and article search, full width (a narrow window has no sidebar to
        // reach it from, and ⇧⌘L didn't reach the app there; the search doesn't depend on width).
        // Since decision 115 the Library is a tab, and the look-ups are under its Dictionaries and
        // lexicons kind.
        do {
            // Since lane Topics (decision 129) topics are found by the Library's one search, after a pause.
            let articles = app.textFields["Look up an article (Ephod, Pharisees, Corinth)"]
            openLibrary(app, articles)
            let search = app.descendants(matching: .any).matching(identifier: "library.search").firstMatch
            alive(app, "the Library opened", search)
            search.tap()
            search.typeText("adop")
            let adoption = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'adoption'")).firstMatch
            XCTAssertTrue(adoption.waitForExistence(timeout: 8), "no topic or subject found for “adop”")
            search.typeText("tion")
            alive(app, "typing on in the Library's search", adoption)
            XCTAssertTrue((search.value as? String ?? "").contains("option"), "the field kept the keys: \(search.value ?? "")")
            XCTAssertTrue(articles.waitForExistence(timeout: 5), "the article field")
            articles.tap()
            articles.typeText("Ephod")
            let ephod = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Ephod'")).firstMatch
            XCTAssertTrue(ephod.waitForExistence(timeout: 8), "no article found for “Ephod”")
            shot("library search", app)
            // Back to the Bible's tab, where the tip waits.
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            let bible = app.descendants(matching: .any).matching(identifier: "tab.bible").firstMatch
            XCTAssertTrue(bible.waitForExistence(timeout: 5), "the Bible's tab")
            bible.tap()
            if !search.waitForNonExistence(timeout: 3), bible.exists { bible.tap() }
            XCTAssertTrue(search.waitForNonExistence(timeout: 5), "the Bible's tab in front, the Library behind")
            alive(app, "the Library left", gotIt)
        }

        // Narrow, then wider, then medium: the card's buttons go under the words and back, from
        // the width the window offers, and the card still answers at each.
        windowedApps()
        app.activate()
        alive(app, "back from Settings", gotIt)
        var seen: [Int: String] = [:]
        for width in [420, 1000, 600, 760] {
            let actual = resize(app, width: CGFloat(width))
            alive(app, "the tip at \(Int(actual))", gotIt)
            // The card's room decides, not the window's: the Notes column can take half the window.
            // Inside its padding (12 each side) under 440 points: the buttons under the words.
            let card = cardWidth(app, words, gotIt)
            XCTAssertNotNil(card, "the tip card's container at \(Int(actual))")
            let room = card.map { $0 - 24 }
            let expected: String? = room.flatMap { $0 >= 446 ? "beside" : $0 < 434 ? "under" : nil }
            let shape = arrangement(words, gotIt, becoming: expected)
            seen[Int(actual)] = "\(shape) (card \(Int(card ?? 0)))"
            if let expected {
                XCTAssertEqual(shape, expected, "a card \(Int(card ?? 0)) wide in a window \(Int(actual)) wide (\(words.frame), \(gotIt.frame))")
            }
            XCTAssertNotEqual(shape, "overlapping", "the words and buttons overlap at \(Int(actual)) (\(words.frame), \(gotIt.frame))")
            shot("tip at \(Int(actual))", app)
        }
        print("RESPONSIVENESS tip arrangements by window width: \(seen)")
        XCTAssertTrue(seen.contains { $0.key < 500 && $0.value.hasPrefix("under") }, "a narrow window was reached: \(seen)")

        // Put the tip away at the narrow width: the next one comes, so the card answered.
        _ = resize(app, width: 420)
        gotIt.tap()
        // The next tip (the glosses' colours since lane w1-frontdoor) has a Got it of its own, so a
        // tap the simulator dropped is told by the verse-number tip's words still showing, never by
        // a Got it (that would put the next tip away too, and leave nothing to show the card answered).
        if !words.waitForNonExistence(timeout: 2) { gotIt.tap() }
        XCTAssertTrue(words.waitForNonExistence(timeout: 8), "Got it put the verse-number tip away at a narrow width")
        let next = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Lines in copper'")).firstMatch
        alive(app, "Got it at a narrow width", next)
        XCTAssertTrue(gotIt.exists, "the next tip's Got it")

        #endif
    }

    /// ⇧⌘L (the Library, a tab), again if the simulator dropped it, else the sidebar's Library row;
    /// then its Reference kind, which holds the topic and article look-ups (lane reshelving).
    private func openLibrary(_ app: XCUIApplication, _ field: XCUIElement) {
        let page = app.descendants(matching: .any).matching(identifier: "library.search").firstMatch
        for _ in 0..<3 where !page.exists {
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            app.typeKey("l", modifierFlags: [.command, .shift])
            if page.waitForExistence(timeout: 4) { break }
        }
        if !page.exists {
            let row = app.buttons["library.sidebar"]
            if !row.exists { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'")).firstMatch.tap() }
            if row.waitForExistence(timeout: 4) { row.tap() }
        }
        let dictionaries = app.descendants(matching: .any).matching(identifier: "facet.kind.reference").firstMatch
        XCTAssertTrue(dictionaries.waitForExistence(timeout: 10), "the Library's Reference kind")
        dictionaries.tap()
        if !field.waitForExistence(timeout: 4), dictionaries.exists { dictionaries.tap() }
    }

    /// The tip card's width: the smallest element holding both its words and its button (the card
    /// is one accessibility container, TipCard), with its padding.
    private func cardWidth(_ app: XCUIApplication, _ words: XCUIElement, _ button: XCUIElement) -> CGFloat? {
        let both = words.frame.union(button.frame)
        return app.otherElements.containing(.button, identifier: "Got it").allElementsBoundByIndex.map(\.frame)
            .filter { $0.contains(both) }.min { $0.width * $0.height < $1.width * $1.height }?.width
    }

    /// Where the card's buttons are against its words: "beside" (on their row, to the right),
    /// "under" (below them) or "overlapping".
    private func arrangement(_ words: XCUIElement, _ button: XCUIElement) -> String {
        let w = words.frame, b = button.frame
        if b.minY >= w.maxY - 1 { return "under" }
        if b.minX >= w.maxX - 1, b.midY > w.minY, b.midY < w.maxY + 8 { return "beside" }
        return "overlapping"
    }

    /// The arrangement once a resize has been laid out: `expected` as soon as it's there (within
    /// six seconds), else the same reading twice half a second apart.
    private func arrangement(_ words: XCUIElement, _ button: XCUIElement, becoming expected: String?) -> String {
        let end = Date().addingTimeInterval(6)
        var last = arrangement(words, button)
        while Date() < end, last != expected {
            Thread.sleep(forTimeInterval: 0.5)
            let now = arrangement(words, button)
            if expected == nil, now == last { return now }
            last = now
        }
        return last
    }

    private func alive(_ app: XCUIApplication, _ step: String, _ control: XCUIElement? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
        XCTAssertTrue((control ?? app.buttons.firstMatch).waitForExistence(timeout: 8),
                      "The app must answer after \(step)", file: file, line: line)
    }

    private func windowedApps() {
        windowed = true
        multitasking("windowedApps")
    }

    private func multitasking(_ choice: String) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 5) { settings.swipeUp() }
        guard row.waitForExistence(timeout: 5) else { return }
        row.tap()
        let button = settings.buttons["com.apple.settings.multitaskingAndGestures.\(choice)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "The multitasking mode must exist")
        if !button.isSelected { button.tap() }
        XCTAssertTrue(button.isSelected, "The multitasking mode must be selected")
        settings.terminate()
    }

    /// Drags the window's corner towards `width` (IPadReliabilityUITests' way: anchored to the
    /// window, which Windowed Apps may centre while reporting an origin of zero) and says the width reached.
    private func resize(_ app: XCUIApplication, width: CGFloat) -> CGFloat {
        for _ in 0..<4 {
            let window = app.windows.firstMatch
            let frame = settledFrame(of: window, "the window")
            guard abs(frame.width - width) >= 8 else { break }
            let origin = window.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: frame.width - 6, dy: frame.height - 6))
            let to = origin.withOffset(CGVector(dx: width - 6, dy: min(frame.height, 700) - 6))
            from.press(forDuration: 0.5, thenDragTo: to, withVelocity: 250, thenHoldForDuration: 0.2)
            alive(app, "a resize towards \(Int(width))")
            if abs(window.frame.width - frame.width) < 1 { break }
        }
        let actual = app.windows.firstMatch.frame.width
        print("RESPONSIVENESS resize target \(Int(width)): \(Int(actual))")
        return actual
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        // The whole screen: Windowed Apps' window isn't where app.screenshot() crops.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
