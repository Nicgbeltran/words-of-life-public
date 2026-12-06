import XCTest

/// Opt-in, synthetic-only populated writing checks. The orchestrator runs on iPad and iPhone.
final class PrayerWUEditorUITests: XCTestCase {
    private var scratch: URL?
    override func tearDown() {
        // The first device run omitted WU's automatic hierarchy attachments.
        // Keep evidence before termination, including failures of isHittable/exists.
        if let run = testRun, run.totalFailureCount > 0 {
            let app = XCUIApplication()
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Prayer WU failure UI hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            let screen = XCTAttachment(screenshot: app.screenshot())
            screen.name = "Prayer WU failure screen"; screen.lifetime = .keepAlways; add(screen)
        }
        XCUIApplication().terminate()
        XCUIDevice.shared.orientation = .portrait
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        super.tearDown()
    }
    private func launch(largeText: Bool = false, introduction: Bool = false) throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Prayer WU fixtures run only in a simulator")
        #else
        guard ProcessInfo.processInfo.environment["WOL_WU_UI_TESTS"] == "1", let root = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_WU_UI_TESTS=1 and TEST_RUNNER_WOL_QA_STORE=<empty scratch folder>")
        }
        continueAfterFailure = false
        let folder = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("synthetic-wu-" + UUID().uuidString, isDirectory: true)
        scratch = folder; try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = folder.path
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"; app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO"] = "prayer-page"; app.launchEnvironment["WOL_PRAYER_ZONE"] = "UTC"
        app.launchEnvironment["WOL_PRAYER_INSTANT"] = "1791806400"
        app.launchEnvironment["WOL_PRAYER_INTRODUCTION"] = introduction ? "show" : "hide"
        app.launchArguments = ["-besideOpen", "NO"]
        if largeText { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        XCTAssertTrue(app.staticTexts["prayer-hand-saved"].waitForExistence(timeout: 30))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        return app
        #endif
    }
    private func tap(_ button: XCUIElement, app: XCUIApplication, towardTop: Bool = false) {
        for _ in 0..<6 {
            if button.waitForExistence(timeout: 1) && button.isHittable { break }
            if towardTop { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        XCTAssertTrue(button.isHittable); button.tap()
    }
    /// The page's other tools are in its ⋯ menu since lane prayer-plain (W1-19).
    private func tool(_ label: String, app: XCUIApplication) {
        let more = app.buttons["prayer-more"]
        tap(more, app: app, towardTop: true)
        let item = app.buttons[label]
        if !item.waitForExistence(timeout: 3) { more.tap() } // a dropped first touch
        XCTAssertTrue(item.waitForExistence(timeout: 8), label + " must be in More prayer tools")
        item.tap()
    }
    func testLongWritingRemainsReachableAfterRotationAndRecoversAfterRelaunch() throws {
        let app = try launch()
        let original = app.staticTexts["prayer-hand-saved"].value as? String
        tap(app.buttons["prayer-add"], app: app)
        let title = app.textFields["prayer-title"]
        if !title.waitForExistence(timeout: 3) { app.buttons["prayer-add"].tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 8))
        title.tap(); title.typeText("WU synthetic recovery request")
        let words = app.textViews["prayer-words"]
        XCTAssertTrue(words.waitForExistence(timeout: 8)); words.tap()
        let marker = "Made-up long writing retained through a cold relaunch."
        words.typeText(Array(repeating: marker, count: 15).joined(separator: "\n"))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Add request"].waitForExistence(timeout: 8), "A real save control must answer after rotation")
        XCTAssertTrue((words.value as? String)?.contains(marker) == true)
        tap(app.buttons["Close"].firstMatch, app: app)
        tap(app.buttons["Keep draft on my devices and close"], app: app)
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 8))
        app.terminate(); app.launchEnvironment["WOL_DEMO"] = "prayer-resume"; app.launch()
        XCTAssertTrue(app.staticTexts["prayer-hand-saved"].waitForExistence(timeout: 30))
        tool("Unfinished drafts", app: app)
        tap(app.buttons["Resume"].firstMatch, app: app)
        XCTAssertTrue(words.waitForExistence(timeout: 8))
        XCTAssertEqual(title.value as? String, "WU synthetic recovery request")
        XCTAssertTrue((words.value as? String)?.contains(marker) == true)
        tap(app.buttons["Add request"], app: app)
        tap(app.buttons["Close without changing drafts"], app: app)
        XCTAssertTrue(app.staticTexts["prayer-hand-saved"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["prayer-hand-saved"].value as? String, original, "Saving a request must keep today’s hand")
        let search = app.textFields["prayer-search"]
        tap(search, app: app); search.typeText("WU synthetic recovery request")
        XCTAssertTrue(app.buttons["WU synthetic recovery request"].waitForExistence(timeout: 8), "The recovered request must be in the saved request list")
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Recovered long writing saved without changing the hand"; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testHistoricalBrowsingAndForecastRetainSavedSelection() throws {
        let app = try launch()
        let original = app.staticTexts["prayer-hand-saved"].value as? String
        tool("History", app: app)
        tap(app.buttons["Previous day"], app: app)
        XCTAssertTrue(app.staticTexts["No saved selection for this day. Nothing is created by this view."].waitForExistence(timeout: 8))
        tap(app.buttons["Close"].firstMatch, app: app)
        XCTAssertEqual(app.staticTexts["prayer-hand-saved"].value as? String, original)
        tool("Week preview", app: app)
        XCTAssertTrue(app.staticTexts["Read-only week preview"].waitForExistence(timeout: 8))
        tap(app.buttons["Close"].firstMatch, app: app)
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["prayer-hand-saved"].value as? String, original)
    }
    func testRecoveryWriteFailureKeepsWritingSheetOpen() throws {
        let app = try launch()
        let folder = try XCTUnwrap(scratch)
        try Data("Synthetic blocked recovery folder".utf8).write(to: folder.appendingPathComponent("PrayerDrafts"))
        tap(app.buttons["prayer-add"], app: app)
        let title = app.textFields["prayer-title"]
        if !title.waitForExistence(timeout: 3) { app.buttons["prayer-add"].tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 8)); title.tap(); title.typeText("Synthetic retained writing")
        let words = app.textViews["prayer-words"]; words.tap(); words.typeText("Made-up words retained after a recovery write failure.")
        tap(app.buttons["Close"].firstMatch, app: app)
        tap(app.buttons["Keep draft on my devices and close"], app: app)
        XCTAssertTrue(title.waitForExistence(timeout: 8), "A failed recovery write must not close the editor")
        XCTAssertTrue((words.value as? String)?.contains("Made-up words retained") == true)
    }

    private func recoveryFile(id: String, kind: String, uid: String? = nil, pinKind: String = "none", pinValue: String = "") throws -> URL {
        let folder = try XCTUnwrap(scratch).appendingPathComponent("PrayerDrafts", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var value: [String: Any] = ["id": id, "kind": kind, "at": Date.now.timeIntervalSinceReferenceDate,
                                  "fields": ["title": "WU synthetic pinned request", "body": "Made-up request words for recovery.",
                                             "subject": "topic", "pinKind": pinKind, "pinValue": pinValue]]
        if let uid { value["prayerUID"] = uid }
        let file = folder.appendingPathComponent(id + ".json")
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: file)
        return file
    }
    private func resumeOnlyDraft(_ app: XCUIApplication) {
        tool("Unfinished drafts", app: app)
        tap(app.buttons["Resume"].firstMatch, app: app)
    }
    private func pinSummary(_ app: XCUIApplication) -> XCUIElement {
        let pin = app.staticTexts["prayer-editor-pin"]
        for _ in 0..<6 { if pin.waitForExistence(timeout: 1) { break }; app.swipeUp() }
        XCTAssertTrue(pin.waitForExistence(timeout: 8))
        return pin
    }
    func testRecoveredSundayPinSurvivesOpeningAndSaving() throws {
        let app = try launch()
        _ = try recoveryFile(id: "wu-sunday", kind: "add", pinKind: "weekday", pinValue: "sunday")
        resumeOnlyDraft(app)
        let pin = pinSummary(app)
        XCTAssertEqual(pin.label, "Always include on: Sunday")
        tap(app.buttons["Add request"], app: app)
        tap(app.buttons["Close without changing drafts"], app: app)
        let search = app.textFields["prayer-search"]
        tap(search, app: app); search.typeText("WU synthetic pinned request")
        tap(app.buttons["WU synthetic pinned request"].firstMatch, app: app)
        tap(app.buttons["Edit request"].firstMatch, app: app)
        XCTAssertEqual(pinSummary(app).label, "Always include on: Sunday", "Opening a saved editor must not default the weekday")
    }
    func testRecoveredFutureDatePinDoesNotDefaultToToday() throws {
        let app = try launch()
        _ = try recoveryFile(id: "wu-future", kind: "add", pinKind: "date", pinValue: "2027-04-20")
        resumeOnlyDraft(app)
        let pin = pinSummary(app)
        XCTAssertEqual(pin.label, "Always include on: 2027-04-20")
        XCTAssertTrue(app.buttons["Add request"].waitForExistence(timeout: 8))
    }
    func testUnavailableRecoveredEditOffersRetryAndKeepsOriginalWithoutAdd() throws {
        let app = try launch()
        let file = try recoveryFile(id: "wu-missing-edit", kind: "edit", uid: "synthetic-not-yet-synced")
        let original = try Data(contentsOf: file)
        resumeOnlyDraft(app)
        XCTAssertTrue(app.buttons["Retry original request"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Add request"].exists)
        XCTAssertTrue(app.staticTexts["Original request ID: synthetic-not-yet-synced"].exists)
        tap(app.buttons["Retry original request"], app: app)
        XCTAssertTrue(app.buttons["Retry original request"].waitForExistence(timeout: 8))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testPersonCardAndSessionRemainResponsiveAtLargeTextAfterRotation() throws {
        let app = try launch(largeText: true)
        let hand = app.staticTexts["prayer-hand-saved"].value as? String
        tool("Person prayer cards", app: app)
        let name = app.textFields["prayerPersonName"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        name.tap(); name.typeText("WU2 made-up person")
        tap(app.buttons["Open this person's prayer card"], app: app)
        XCTAssertTrue(app.textFields["prayer-person-card-name"].waitForExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["prayer-editor-save"].waitForExistence(timeout: 8))
        tap(app.buttons["Prayed for this person today"], app: app)
        XCTAssertTrue(app.buttons["Undo this Prayed tap"].waitForExistence(timeout: 8))
        tap(app.buttons["Undo this Prayed tap"], app: app)
        // Undo shows what it did: its own button goes, and the day can be recorded again.
        XCTAssertTrue(app.buttons["Undo this Prayed tap"].waitForNonExistence(timeout: 8), "Undo this Prayed tap must go once it has undone the tap")
        XCTAssertTrue(app.buttons["Prayed for this person today"].isEnabled, "After Undo the day can be recorded again")
        // Lane old-findings (R4): Add to today's session says what it did (it showed nothing).
        tap(app.buttons["Add this person to today's session"], app: app)
        let added = app.staticTexts["prayer-person-added-today"]
        XCTAssertTrue(added.waitForExistence(timeout: 8), "Add this person to today's session must say the person is in today's Pray for")
        XCTAssertEqual(added.label, "“WU2 made-up person” is in today’s Pray for.")
        tap(app.buttons["prayer-editor-close"], app: app)
        XCTAssertTrue(app.textFields["prayer-person-card-name"].waitForNonExistence(timeout: 8), "Wait for the person card to close before closing its parent")
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        tap(app.buttons["prayer-people-close"], app: app)
        XCTAssertTrue(name.waitForNonExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["prayer-hand-saved"].value as? String, hand)
        // Person-card scrolling leaves the page below its top actions. The Pray for card's
        // Start a short session is the one way in since lane prayer-plain; return toward the top.
        tap(app.buttons["Start a short session"], app: app, towardTop: true)
        XCTAssertTrue(app.buttons["Next — records nothing"].waitForExistence(timeout: 8))
        tap(app.buttons["Next — records nothing"], app: app)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["Resume later"].waitForExistence(timeout: 8))
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Large text person card and short session"; attachment.lifetime = .keepAlways; add(attachment)
    }

    /// Lane boundary-escape (finding wol-gap-1020-escape-loses-statement): Escape in a boundary
    /// statement's date calendar closes the calendar and keeps the words; Escape again asks before
    /// anything typed goes, as the editor's Close does. A second Escape closed the statement with no
    /// question, and the words were gone (iPad simulator, by hand, 2026-11-09).
    func testEscapeInABoundaryStatementNeverLosesItsWords() throws {
        let app = try launch()
        let detail = app.buttons.matching(NSPredicate(format: "label == %@", "Detail / timeline")).firstMatch
        tap(detail, app: app)
        let boundaries = app.buttons["Contact and disclosure boundaries"].firstMatch
        XCTAssertTrue(boundaries.waitForExistence(timeout: 8), "the request's detail must open")
        boundaries.tap()
        let add = app.buttons["Add boundary statement…"].firstMatch
        if !add.waitForExistence(timeout: 3) { boundaries.tap() }
        tap(add, app: app)
        let statement = app.textViews["prayer-boundary-statement"]
        XCTAssertTrue(statement.waitForExistence(timeout: 8), "the statement editor must open")
        statement.tap(); statement.typeText("Please keep this between us")
        let words = "Please keep this between us"
        // The calendar, then Escape: only the calendar goes.
        let day = app.datePickers.firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertTrue(statement.waitForExistence(timeout: 5), "Escape in the calendar closed the statement")
        XCTAssertEqual(statement.value as? String, words)
        // Escape again: the statement stays, or its Discard question shows; never gone unasked.
        statement.tap()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let discard = app.buttons["Discard unsaved changes"]
        let asked = discard.waitForExistence(timeout: 4)
        XCTAssertTrue(asked || statement.exists, "a second Escape closed the statement without asking, and its words went")
        if asked {
            let keep = app.buttons["Continue editing"]
            XCTAssertTrue(keep.waitForExistence(timeout: 3))
            keep.tap()
        }
        XCTAssertTrue(statement.waitForExistence(timeout: 5), "the statement must still be open")
        XCTAssertEqual(statement.value as? String, words, "its words must still be there")
    }

    func testSyncedContinuationCanBeComparedWithoutApplyingWriting() throws {
        let app = try launch()
        tap(app.buttons["prayer-add"], app: app)
        let title = app.textFields["prayer-title"]
        if !title.waitForExistence(timeout: 3) { app.buttons["prayer-add"].tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 8)); title.tap(); title.typeText("WU2 synced continuation")
        let words = app.textViews["prayer-words"]; words.tap(); words.typeText("Made-up writing for explicit cross-device continuation.")
        tap(app.buttons["Close"].firstMatch, app: app)
        tap(app.buttons["Keep draft on my devices and close"], app: app)
        tool("Unfinished drafts", app: app)
        tap(app.buttons["Review / copy draft"].firstMatch, app: app)
        tap(app.buttons["Continue with these words"].firstMatch, app: app)
        tap(app.switches["I compared these versions and want to continue this writing"], app: app)
        let resume = app.buttons["Keep chosen words as pending and resume"]
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertTrue(resume.isEnabled, "Explicit comparison must enable continuation")
        tap(resume, app: app)
        XCTAssertTrue(words.waitForExistence(timeout: 8))
        XCTAssertEqual(title.value as? String, "WU2 synced continuation")
        XCTAssertTrue((words.value as? String)?.contains("Made-up writing") == true)
        XCTAssertTrue(app.buttons["prayer-editor-save"].waitForExistence(timeout: 8))
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = "Reviewed synced draft resumed without application"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testIntroductionOpensReviewedImportAndCanBeDismissed() throws {
        let app = try launch(introduction: true)
        tap(app.buttons["Import existing prayers…"], app: app)
        let chooseArchive = app.buttons["Choose a Words of Life study archive…"]
        XCTAssertTrue(chooseArchive.waitForExistence(timeout: 8))
        tap(app.buttons["Close"].firstMatch, app: app)
        XCTAssertTrue(chooseArchive.waitForNonExistence(timeout: 8), "Wait for import review to close before dismissing the introduction")
        tap(app.buttons["Dismiss introduction"], app: app)
        XCTAssertTrue(app.buttons["Import existing prayers…"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["prayer-add"].waitForExistence(timeout: 8))
        app.terminate(); app.launchEnvironment["WOL_DEMO"] = "prayer-resume"; app.launch()
        XCTAssertTrue(app.staticTexts["prayer-hand-saved"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Import existing prayers…"].exists, "Dismissal must survive a cold relaunch without reseeding the preference")
        XCTAssertFalse(app.buttons["Dismiss introduction"].exists)
    }

}
