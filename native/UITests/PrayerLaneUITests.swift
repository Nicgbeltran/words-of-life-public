import XCTest

/// Lane Prayer (W1-07, W1-08, W1-19, W1-54): Prayer reached from the reader, and the Prayer page's
/// list keys, on a fresh copy of the QA store with the synthetic prayer fixture. Never a real study.
final class PrayerLaneUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func launch(_ name: String, steps: String, landscape: Bool = false) throws -> (XCUIApplication, String) {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE") }
        let store = source + "-prayer-lane-" + name
        let files = FileManager.default
        try? files.removeItem(atPath: store)
        try files.copyItem(atPath: source, toPath: store)
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launchEnvironment["WOL_PRAYER_ZONE"] = "UTC"
        app.launchEnvironment["WOL_PRAYER_INSTANT"] = "1791806400" // 2026-10-12 12:00 UTC
        app.launchEnvironment["WOL_PRAYER_INTRODUCTION"] = "hide"
        app.launchArguments += ["-besideOpen", "NO", "-prayerRestingOpen", "NO", "-unsavedNote:" + store, ""]
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) // the simulator drops the first key
        return (app, store)
    }

    /// One hardware key at a time, as the walk typed (GAP-PAGES-2), not typeText's inserted string.
    private func press(_ text: String, _ app: XCUIApplication) {
        for character in text { app.typeKey(String(character), modifierFlags: []) }
    }

    private func shot(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    private func tapWhenHittable(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 12 { app.swipeUp(); swipes += 1 }
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(element) should exist", file: file, line: line)
        element.tap()
    }

    /// W1-07: Prayer from these verses opens the prayer editor holding its passage, never a blank
    /// sheet, and it always has a working Close.
    func testPrayerFromVersesOpensTheEditorWithItsPassage() throws {
        let (app, store) = try launch("from-verses", steps: "select=28,reveal")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "The selection bar must offer More")
        more.tap()
        let prayer = app.buttons["Prayer from these verses…"]
        if !prayer.waitForExistence(timeout: 3) { more.tap() } // the first touch after launch can drop
        XCTAssertTrue(prayer.waitForExistence(timeout: 8), "More must offer Prayer from these verses…")
        prayer.tap()
        let words = app.textViews["prayerRequestWords"]
        let opened = words.waitForExistence(timeout: 10)
        shot("prayer-from-verses", app)
        XCTAssertTrue(opened, "The prayer editor must open with its fields, not a blank sheet")
        XCTAssertTrue(app.staticTexts["Romans 8:28"].exists, "The editor must name the selected passage")
        let close = app.buttons["prayer-editor-close"]
        XCTAssertTrue(close.exists, "The sheet must always have a usable Close")
        close.tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 8), "Close must dismiss the sheet")
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 8), "The reader must answer after Close")
    }

    /// W1-08: with a hardware keyboard, E and P typed into an editor opened from a request row reach
    /// the editor; the list's E (edit) and P (prayed) keys never take them.
    func testListKeysLeaveTypedLettersToTheRowsEditors() throws {
        let (app, store) = try launch("keys", steps: "prayer-page", landscape: true)
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 30), "The Prayer page must answer")
        let prayedBefore = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'prayer-prayed-'")).allElementsBoundByIndex.map { "\($0.identifier)=\(String(describing: $0.value))" }
        // Selected words… is in a request's detail since this lane (W1-19); the Pray for card's rows open it.
        tapWhenHittable(app.buttons.matching(NSPredicate(format: "label == %@", "Detail / timeline")).firstMatch, in: app)
        let selectedWords = app.buttons.matching(NSPredicate(format: "label == %@", "Selected words…")).firstMatch
        tapWhenHittable(selectedWords, in: app)
        let audience = app.textFields["prayer-share-audience"]
        if !audience.waitForExistence(timeout: 5) { selectedWords.tap() }
        XCTAssertTrue(audience.waitForExistence(timeout: 10), "Selected words… must open its editor")
        audience.tap()
        press("pepe deep", app)
        let selected = app.textViews["prayer-share-selected"]
        selected.tap()
        press("keep praying", app)
        shot("prayer-keys-in-editor", app)
        // The keyboard capitalizes the first letter; every letter must arrive.
        XCTAssertEqual((audience.value as? String)?.lowercased(), "pepe deep", "Every typed letter must reach the audience field")
        XCTAssertEqual((selected.value as? String)?.lowercased(), "keep praying", "Every typed letter must reach the selected-words editor")
        XCTAssertFalse(app.staticTexts["Record prayer today for “"].exists)
        XCTAssertEqual(app.sheets.count + app.alerts.count, 0, "No Prayed confirmation may open from typing")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(audience.waitForNonExistence(timeout: 8))
        let detailClose = app.buttons["Close"].firstMatch
        if detailClose.waitForExistence(timeout: 3) { detailClose.tap() }
        XCTAssertFalse(app.buttons["Prayed today"].exists, "Typing P must never offer to record prayer")
        app.swipeDown(); app.swipeDown(); app.swipeDown()
        let prayedAfter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'prayer-prayed-'")).allElementsBoundByIndex.map { "\($0.identifier)=\(String(describing: $0.value))" }
        XCTAssertEqual(prayedAfter, prayedBefore, "No request may be marked prayed by typing")
    }

    /// W1-19 and W1-54: the page leads with Add a request and one ⋯ menu; Read Together is in that menu;
    /// a new request says where it went and Add to today’s session puts it in today's session.
    func testThePageLeadsWithAddAndOneMenuAndSaysWhereANewRequestWent() throws {
        let (app, store) = try launch("plain-page", steps: "prayer-page")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        let add = app.buttons["prayer-add"], more = app.buttons["prayer-more"]
        XCTAssertTrue(add.waitForExistence(timeout: 30), "The Prayer page must answer")
        XCTAssertTrue(more.exists, "The page's other tools must be in one ⋯ menu")
        for chip in ["Week preview", "Short session", "Paste requests", "Retention review"] {
            XCTAssertFalse(app.buttons[chip].exists, chip + " must not sit on the page as a chip")
        }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Prayer settings")).count, 1, "Prayer settings in one place: the card's gear")
        XCTAssertTrue(app.buttons["Start a short session"].exists, "The Pray for card keeps its one way to start")
        shot("prayer-page-head", app)

        more.tap()
        let together = app.buttons["Continue reading together…"]
        if !together.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(together.waitForExistence(timeout: 8), "Read Together must be in Prayer's ⋯")
        together.tap()
        let link = app.buttons["shared-reading-add"]
        XCTAssertTrue(link.waitForExistence(timeout: 8), "The People agreements panel must open")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(link.waitForNonExistence(timeout: 8))

        add.tap()
        let title = app.textFields["prayer-title"]
        if !title.waitForExistence(timeout: 3) { add.tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap(); title.typeText("Lane synthetic request")
        let words = app.textViews["prayer-words"]
        words.tap(); words.typeText("Made-up words for the lane test.")
        let save = app.buttons["prayer-editor-save"]
        XCTAssertTrue(save.isEnabled, "A title and words must be enough to save")
        save.tap()
        let note = app.otherElements["prayer-just-added"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), "The Pray for card must say where the new request went")
        shot("prayer-just-added", app)
        let today = app.buttons["prayer-just-added-today"]
        XCTAssertTrue(today.exists, "The note must offer Add to today’s session")
        today.tap()
        XCTAssertTrue(app.staticTexts["prayer-added-today"].waitForExistence(timeout: 8), "Adding must be confirmed")
        XCTAssertTrue(note.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Added to today’s session"].waitForExistence(timeout: 8), "The request must be in today's session")
    }

    /// W1-54: the reader no longer offers Read Together anywhere (head, its ⋯, the selection's More).
    func testTheReaderHasNoReadTogetherEntrance() throws {
        let (app, store) = try launch("no-read-together", steps: "select=28,reveal", landscape: true)
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["shared-reading-open"].exists)
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        let prayer = app.buttons["Prayer from these verses…"]
        if !prayer.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(prayer.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Continue reading together…"].exists, "The selection's More must not offer Read Together")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let readerMore = app.buttons["More reader actions"]
        if readerMore.waitForExistence(timeout: 5) {
            readerMore.tap()
            XCTAssertFalse(app.buttons["Read Together"].waitForExistence(timeout: 2), "The reader's ⋯ must not offer Read Together")
        }
    }

    /// W1-07, data safety: words typed into Prayer from these verses come back from Unfinished drafts
    /// after the app is closed, and a sheet opened and closed untouched leaves no draft behind.
    func testPrayerFromVersesKeepsTypedWordsAndLeavesNothingWhenUntouched() throws {
        let (app, store) = try launch("from-verses-drafts", steps: "select=28,reveal")
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: store) }
        func openPrayer() {
            let more = app.buttons["selection-more"]
            XCTAssertTrue(more.waitForExistence(timeout: 30)); more.tap()
            let prayer = app.buttons["Prayer from these verses…"]
            if !prayer.waitForExistence(timeout: 3) { more.tap() }
            XCTAssertTrue(prayer.waitForExistence(timeout: 8)); prayer.tap()
        }
        openPrayer()
        let words = app.textViews["prayerRequestWords"]
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        app.buttons["prayer-editor-close"].tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 8), "An untouched editor closes at once")
        openPrayer()
        XCTAssertTrue(words.waitForExistence(timeout: 10))
        words.tap(); words.typeText("Synthetic words to keep")
        sleep(2)
        app.terminate()
        app.launchEnvironment["WOL_DEMO"] = "prayer-resume"
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let more = app.buttons["prayer-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30)); more.tap()
        let drafts = app.buttons["Unfinished drafts"]
        if !drafts.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(drafts.waitForExistence(timeout: 8)); drafts.tap()
        let resume = app.buttons.matching(NSPredicate(format: "label == %@", "Resume"))
        XCTAssertTrue(resume.firstMatch.waitForExistence(timeout: 8), "The typed prayer must be kept as an unfinished draft")
        shot("prayer-from-verses-draft", app)
        XCTAssertEqual(resume.count, 1, "Only the typed prayer is a draft; the untouched one left nothing")
    }

    /// W1-07 on the iPhone: the drawing box covers the screen; Prayer from these verses… from the chapter
    /// slid over it must still open the editor (the box's cover presents it, not the window's root).
    func testPrayerFromVersesOpensOverTheIPhonesDrawingBox() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("The iPad's box stands beside the app") }
        let env = ProcessInfo.processInfo.environment
        guard let source = env["WOL_QA_STORE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE") }
        let store = source + "-prayer-lane-over-box"
        try? FileManager.default.removeItem(atPath: store)
        try FileManager.default.copyItem(atPath: source, toPath: store)
        defer { try? FileManager.default.removeItem(atPath: store) }
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "drawing,select=28,reveal"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = "chapter"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
        app.launch()
        defer { app.terminate() }
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertTrue(app.buttons["Back to the drawing"].waitForExistence(timeout: 30), "The chapter must slide over the box")
        let more = app.buttons["selection-more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "The chapter over the box must show the selection bar")
        more.tap()
        let prayer = app.buttons["Prayer from these verses…"]
        if !prayer.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(prayer.waitForExistence(timeout: 8)); prayer.tap()
        let words = app.textViews["prayerRequestWords"]
        let opened = words.waitForExistence(timeout: 10)
        shot("prayer-over-drawing-box", app)
        XCTAssertTrue(opened, "Over the drawing box the prayer editor must still open")
        app.buttons["prayer-editor-close"].tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Back to the drawing"].exists, "Closing the editor leaves the chapter over the box")
    }
}
