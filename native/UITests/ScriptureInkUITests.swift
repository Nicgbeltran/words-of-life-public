import XCTest

/// Ink on the chapter's words, by touch (the newcomer walkthrough's idea 23): Ink, then a stroke
/// on the text is kept as a mark once the pen pauses; the eraser takes it off, Undo brings it back;
/// Done leaves the mark and the text reads (and selects) as before. XCUITest's touches are a
/// finger's, so this runs with "Draw with Finger" on (the simulator's default) and the ink bar
/// showing; with Apple Pencil a finger scrolls instead, which only a real iPad can show.
final class ScriptureInkUITests: XCTestCase {
    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func testDrawEraseUndoAndDone() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "biblescroll=26,laneg-inkmode"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        let done = app.buttons["inkDone"]
        XCTAssertTrue(done.waitForExistence(timeout: 30), "Ink mode's bar")
        let marks = app.staticTexts["inkMarks"]
        XCTAssertEqual(marks.label, "0 marks", "a fresh scratch study")
        sleep(2)
        // A stroke across some words in the middle of the chapter (the first touch after launch
        // can be dropped: then again).
        let text = app.textViews.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { text.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        let one = NSPredicate(format: "label == %@", "1 mark")
        at(0.3, 0.5).press(forDuration: 0.05, thenDragTo: at(0.55, 0.52))
        sleep(3)
        if marks.label == "0 marks" { at(0.3, 0.5).press(forDuration: 0.05, thenDragTo: at(0.55, 0.52)) }
        expectation(for: one, evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        shot("a mark drawn on the text")
        // The eraser takes it off; Undo brings it back.
        app.buttons["inkEraser"].tap()
        at(0.3, 0.505).press(forDuration: 0.05, thenDragTo: at(0.56, 0.515))
        expectation(for: NSPredicate(format: "label == %@", "0 marks"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        shot("erased")
        app.buttons["Undo ink"].tap()
        expectation(for: one, evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        // Done: the bar goes, the mark stays on the text.
        done.tap()
        XCTAssertFalse(app.buttons["inkDone"].waitForExistence(timeout: 2))
        shot("done: the mark stays")
    }
}
