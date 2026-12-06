import XCTest

/// Run on separate disposable QA stores on the 402 pt iPhone and the iPad. The logic target's
/// Mac build does not compile this iOS target; the integrator builds and runs it on each device.
final class SchemaWaveUITests: XCTestCase {
    var store: String!
    private var application: XCUIApplication?

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let folder = ProcessInfo.processInfo.environment["WOL_QA_STORE"],
              folder.hasPrefix("/tmp/") || folder.hasPrefix("/private/tmp/") || folder.contains("/.local/") else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a disposable scratch store in /tmp or .local")
        }
        XCUIApplication().terminate()
        let source = URL(fileURLWithPath: folder, isDirectory: true).standardizedFileURL
        let copy = source.deletingLastPathComponent().appending(path: source.lastPathComponent + "-schema-wave-" + UUID().uuidString)
        let files = FileManager.default
        try files.copyItem(at: source, to: copy)
        store = copy.path
        // Each test starts from the QA fixture, without an earlier run's recovered drawing.
        for name in try files.contentsOfDirectory(atPath: store) where name.hasPrefix("DrawingInProgress") {
            try files.removeItem(at: copy.appending(path: name))
        }
        XCUIDevice.shared.turnToPortrait()
    }

    func launch(drawing: Bool = false, selection: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        application = app
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = drawing ? "drawing" : selection.map { "select=\($0),reveal" } ?? ""
        app.launch()
        return app
    }

    override func tearDownWithError() throws {
        application?.terminate()
        XCUIDevice.shared.turnToPortrait()
        if let store { try FileManager.default.removeItem(atPath: store) }
        try super.tearDownWithError()
    }

    func testPhone402NotesTabOpensWithinFiveSeconds() throws {
        let app = launch()
        guard abs(app.windows.firstMatch.frame.width - 402) < 1 else { throw XCTSkip("Run on the 402 pt iPhone") }
        let notes = app.tabBars.buttons["Notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 20))
        let started = ProcessInfo.processInfo.systemUptime
        notes.tap()
        let add = app.buttons["yourWriting.newNote"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "Notes must finish layout and expose its actions")
        XCTAssertEqual(app.buttons.matching(identifier: "yourWriting.newNote").count, 1, "Way 51 has one selection-aware menu")
        XCTAssertTrue(notes.isSelected)
        XCTAssertTrue(add.isHittable)
        XCTAssertLessThanOrEqual(ProcessInfo.processInfo.systemUptime - started, 5, "Opening Notes must not stall in layout")
    }

    func saveNote(_ app: XCUIApplication) {
        let save = app.buttons["Save note"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        if save.isEnabled { save.tap() }
        XCTAssertTrue(app.staticTexts["Saved"].firstMatch.waitForExistence(timeout: 5))
        // Lane w1-navigation (S8): "Saved" stands alone, never beside a disabled Save note.
        XCTAssertTrue(save.waitForNonExistence(timeout: 5), "Save note shows only while there's something to save")
    }

    func chooseNoPassage(_ app: XCUIApplication) {
        let add = app.buttons["yourWriting.newNote"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10)); add.tap()
        let noPassage = app.buttons["No Passage Yet"].firstMatch
        XCTAssertTrue(noPassage.waitForExistence(timeout: 5)); noPassage.tap()
        XCTAssertTrue(app.staticTexts["No passage yet"].firstMatch.waitForExistence(timeout: 5))
    }

    func attachCrossChapter(_ app: XCUIApplication) {
        let attach = app.buttons["noteAttachment.attachTo"].firstMatch
        XCTAssertTrue(attach.waitForExistence(timeout: 5)); attach.tap()
        let passage = app.textFields["noteAttachment.passage"]
        XCTAssertTrue(passage.waitForExistence(timeout: 5)); passage.tap(); passage.typeText("Romans 7:24–8:2")
        app.buttons["noteAttachment.savePassage"].tap()
        XCTAssertFalse(app.staticTexts["noteAttachment.problem"].exists)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Romans 7:24–8:2")).firstMatch.waitForExistence(timeout: 5))
    }

    func testPhone402NotesMenuCaptureAndCrossChapterAttachment() throws {
        let app = launch()
        guard abs(app.windows.firstMatch.frame.width - 402) < 1 else { throw XCTSkip("Run on the 402 pt iPhone") }
        let notes = app.tabBars.buttons["Notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10)); notes.tap()
        chooseNoPassage(app)
        let editor = app.textViews["note-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); editor.tap(); editor.typeText("Invented schema-wave capture")
        saveNote(app)
        attachCrossChapter(app)
        let attachment = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "noteAttachment.open."))
        XCTAssertEqual(attachment.count, 1, "One attached place, independent of the header's reference label")
        XCTAssertLessThanOrEqual(editor.frame.maxX, 402)
    }

    func testPhone402OneNoteMenuKeepsTheSelectedVerses() throws {
        let app = launch(selection: "1")
        guard abs(app.windows.firstMatch.frame.width - 402) < 1 else { throw XCTSkip("Run on the 402 pt iPhone") }
        let notes = app.tabBars.buttons["Notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 20)); notes.tap()
        let add = app.buttons.matching(identifier: "yourWriting.newNote")
        XCTAssertTrue(add.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(add.count, 1)
        let menus = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@ OR label == %@",
                                                     "yourWriting.newNote", "Add a note", "New note"))
        XCTAssertEqual(menus.count, 1, "No second header menu with different anchoring")
        add.firstMatch.tap()
        // + Note names the verses selected (lane w1-navigation, S7), then Typed writes on them.
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "On Romans 8:1")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "+ Note's title names Romans 8:1, not the chapter")
        let selected = app.buttons["Typed"].firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 5)); selected.tap()
        XCTAssertTrue(app.textViews["note-text"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Romans 8:1"].firstMatch.waitForExistence(timeout: 5), "The shared menu keeps the selection instead of taking the whole chapter")
    }

    func testIPadStudyMenuFinishesDrawingBeforeOpeningCaptureAndCrossChapterAttachment() throws {
        let app = launch(drawing: true)
        guard app.windows.firstMatch.frame.width > 600 else { throw XCTSkip("Run on the iPad") }
        let save = app.buttons["saveAndClose"]
        XCTAssertTrue(save.waitForExistence(timeout: 10), "The drawing box must really be open")
        let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.55))
        page.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.6)))
        // Like DrawingSavingUITests, target a focused UIKit field in the open box.
        // This proves the Study command works while its writing has the keyboard.
        let words = app.textViews["The note’s words"]
        if !words.exists { app.buttons["typedWords"].tap() }
        XCTAssertTrue(words.waitForExistence(timeout: 5)); words.tap()
        words.typeKey(.rightArrow, modifierFlags: [])  // prime the simulator's first hardware key
        let capture = app.staticTexts["No passage yet"].firstMatch
        words.typeKey("n", modifierFlags: [.command, .alternate, .shift])
        // As in the other iPad keyboard tests, retry a dropped first hardware key only.
        if !capture.waitForExistence(timeout: 5), save.exists {
            words.typeKey("n", modifierFlags: [.command, .alternate, .shift])
        }
        XCTAssertTrue(capture.waitForExistence(timeout: 10))
        XCTAssertTrue(save.waitForNonExistence(timeout: 5), "The handoff goes through finishBox before replacing the editor")
        let editor = app.textViews["note-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); editor.tap(); editor.typeText("Invented iPad capture")
        saveNote(app)
        attachCrossChapter(app)
    }

    func testQuotationNamesAttachFilesOnlyAfterExplicitTap() throws {
        let app = launch()
        guard app.windows.firstMatch.frame.width > 600 else { throw XCTSkip("Run the Your writing Names row proof on the iPad") }
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 5), "The fresh store must not reopen another test's drawing")
        let notes = app.descendants(matching: .any)["tab.study"].firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 10)); notes.tap()
        let add = app.buttons["yourWriting.newNote"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10)); add.tap()
        let onChapter = app.buttons["Typed"].firstMatch
        XCTAssertTrue(onChapter.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["No Passage Yet"].firstMatch.exists, "The + Note menu must expose every start")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'By Hand' OR label == 'Write a note by hand'")).firstMatch.exists, "+ Note › By Hand")
        onChapter.tap()
        let editor = app.textViews["note-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5)); editor.tap()
        editor.typeText("“See Galatians 4:5.”\n— Invented work")
        saveNote(app)
        app.buttons["Close note"].firstMatch.tap()
        let attach = app.buttons["Attach to Galatians 4:5"].firstMatch
        XCTAssertTrue(attach.waitForExistence(timeout: 5)); attach.tap()
        XCTAssertTrue(attach.waitForNonExistence(timeout: 5), "An already attached quotation is not offered again")
        let words = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "See Galatians 4:5")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5)); words.tap()
        let place = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "noteAttachment.open.", "Galatians 4:5")).firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 5), "The note's actual places panel contains the explicit attachment")
    }
}
