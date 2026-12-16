import XCTest

/// The open note as a layer (docs/written-on-the-page.md, step 2), by touch on the iPad: a highlight
/// made with no note open is only a highlight (nothing offers to start a note from it since lane
/// Tidy strips); a note written into shows on the Writing into bar at the page's top, reading
/// across. Title makes selected words the title of the note written into. A fresh study per test; NASB95 comes from this
/// simulator copy's Documents/Import (as MemoryPageUITests). Run with TEST_RUNNER_WOL_QA_STORE and
/// -parallel-testing-enabled NO.
final class NoteLayerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        letKeyboardPromptPass()
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        let store = base + "-notelayer-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func any(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @discardableResult
    private func require(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) -> XCUIElement {
        if !element.waitForExistence(timeout: timeout) {
            shot("missing: " + what)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree: " + what
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail(what)
        }
        return element
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The simulator drops the first touch after a launch or a rotation: tap again when nothing came.
    private func tap(_ element: XCUIElement, opens result: XCUIElement, _ what: String, timeout: TimeInterval = 8) {
        element.tap()
        if !result.waitForExistence(timeout: 3), element.exists, element.isHittable { element.tap() }
        require(result, what, timeout: timeout)
    }

    private func readerAnswers(_ what: String, timeout: TimeInterval = 10) {
        require(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Go to a passage")).firstMatch, what, timeout: timeout)
    }

    private func launch(_ steps: String) {
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launch()
        // NASB95 is imported at a fresh study's first launch.
        readerAnswers("the reader after launch", timeout: 120)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
    }

    private func labelled(_ id: String, _ format: String, _ value: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label \(format) %@", id, value)).firstMatch
    }

    /// No note open: a highlight is only a highlight, and nothing on the page claims it. Until lane
    /// Tidy strips the strip at the page's right offered "Start a note from these marks" (a highlight
    /// joins a note through Add note or Attach). Turned upright, still nothing.
    func testAHighlightWithNoNoteOpenIsOnlyAHighlight() {
        launch("wait,select=1,reveal")
        XCTAssertFalse(any("noteStrip").exists, "no note and no marks: no Writing into bar")
        // The colours are on the bar when it has room, else behind its highlight button (decision 93).
        let gold = app.buttons["Highlight gold"]
        if !gold.waitForExistence(timeout: 20) {
            tap(require(app.buttons["selection-highlight"], "the selection bar's highlight button"), opens: gold, "the colours")
        }
        gold.tap()
        readerAnswers("the reader after the highlight")
        XCTAssertFalse(any("noteStrip.start").waitForExistence(timeout: 4), "no Start offer on the iPad's page")
        XCTAssertFalse(any("noteStrip").exists, "no Writing into bar for a highlight with no note open")
        shot("1 one highlight, nothing claims it")

        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        readerAnswers("the reader in portrait")
        XCTAssertFalse(any("noteStrip").exists, "still nothing upright")
        shot("2 portrait")
    }

    /// Title remains in selection More, acting on the explicit open editor.
    func testTitleFromWordsUsesTheOpenEditorWithoutAStrip() {
        launch("wait,note-on=28,select=1,reveal")
        XCTAssertFalse(any("noteStrip").exists)
        let field = app.textFields["Note title, optional"]
        let before = field.value as? String
        let title = app.buttons["selection.title.menu"]
        tap(require(app.buttons["selection-more"], "selection More"), opens: title, "Title from these words")
        title.tap()
        require(field, "the open note's title")
        XCTAssertNotEqual(field.value as? String, before)
        readerAnswers("the reader after Title")
    }
    func testAddToNoteUsesOnlyTheOpenEditor() {
        launch("wait,note-on=28,select=4,reveal")
        XCTAssertFalse(any("noteStrip").exists)
        let gold = app.buttons["Highlight gold"]
        if !gold.waitForExistence(timeout: 10) { tap(require(app.buttons["selection-highlight"], "highlight"), opens: gold, "colours") }
        gold.tap()
        let add = require(app.buttons["Add to note"], "Add to note in the selection bar")
        add.tap()
        let editor = require(app.textViews["note-text"], "the note's words")
        XCTAssertTrue((editor.value as? String)?.contains("Romans 8:4") == true)
        XCTAssertFalse(any("noteStrip").exists)
        readerAnswers("after explicitly adding to the note")
    }
}
