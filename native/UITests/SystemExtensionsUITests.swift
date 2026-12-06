import XCTest

/// Text shared to Words of Life as a Note (decision 176), by touch on the iPad and iPhone: a hand-off
/// left by the share extension becomes a note with No Passage Yet when the app comes forward, and opens in
/// the editor with its words. A scratch run reads its own store's `NoteCapture/` (never the real group
/// container), so the test places the hand-off there before launch. A control is queried after every step.
///
/// On a scratch store with Scripture (`TEST_RUNNER_WOL_QA_STORE`, a fresh copy for each run).
final class SystemExtensionsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var store: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let path = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        store = URL(fileURLWithPath: path, isDirectory: true)
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = path
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-besideOpen", "NO"]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testASharedNoteIsSavedAndOpensWhenTheAppComesForward() throws {
        let id = UUID()
        let folder = store.appending(path: "NoteCapture", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let words = "Shared from Safari: invented words about patience"
        let handoff: [String: Any] = ["id": id.uuidString, "text": words, "sourceURL": "https://example.com/patience"]
        let file = folder.appending(path: id.uuidString + ".json")
        try JSONSerialization.data(withJSONObject: handoff).write(to: file)

        app.launch()
        let editor = app.textViews["note-text"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "the shared note didn't open in the editor")
        let shown = (editor.value as? String) ?? ""
        XCTAssertTrue(shown.contains(words), "the editor doesn't hold the shared words: \(shown.prefix(120))")
        XCTAssertTrue(shown.contains("https://example.com/patience"), "the page's link isn't in the note")
        XCTAssertTrue(app.staticTexts["No passage yet"].firstMatch.waitForExistence(timeout: 5), "it isn't a note with No Passage Yet")
        shot("shared note open")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the hand-off stayed after the note was saved")
    }
}
