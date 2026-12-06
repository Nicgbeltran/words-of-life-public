import XCTest

/// The Bible beside a commentary and the writing pad (wol-1015-ipad-three-pane-bible-clipped): with
/// the pad beside the chapter and a verse selected, the selection bar asked for more than the Bible's
/// column (about 380 points), the page grew past its frame, and its right side ran under the column
/// beside it: words cut off mid-line ("those who are i…"), More and the bar's last buttons hidden.
/// The page has to stay inside its column. Checked by the frames XCUITest reports, in real
/// landscape. Run against an isolated simulator with NASB95 in Documents/Import (and the reference
/// library in Documents/Reference for Every work's cards), sync off: set
/// TEST_RUNNER_WOL_THREE_PANE_REGRESSION=1.
final class ThreePaneUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testTheBibleStaysInItsColumnBesideACommentaryAndThePad() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_THREE_PANE_REGRESSION"] == "1" else {
            throw XCTSkip("Prepare an isolated simulator; set TEST_RUNNER_WOL_THREE_PANE_REGRESSION=1")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments = ["-besideOpen", "YES", "-besideColumns", "(\"every-work\")", "-besideFollow", "YES",
                               "-verseColumnModeBeside", "every", "-drawingBesideShare", "0.5", "-drawingSermonTools", "simple"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft),
                      "the app didn't turn to landscape (a simulator never shown in Simulator.app doesn't)")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        // Romans 8:28, selected, then the pad beside the chapter.
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields["Type a reference, a book, or words to search"]
        if !field.waitForExistence(timeout: 5) { app.typeKey("k", modifierFlags: .command) }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the go-to box didn't open")
        field.typeText("Romans 8:28\n")
        let column = app.descendants(matching: .any)["every-work"]
        XCTAssertTrue(column.waitForExistence(timeout: 30), "Every work beside the text")
        OrdinaryHandwriting.open(app)
        let pen = app.buttons["toolsPalette"]
        XCTAssertTrue(pen.waitForExistence(timeout: 10), "the ordinary note's pens")
        // The bar's "8:28" (VoiceOver hears "Romans 8:28", as Every work's head says): the one left of
        // the column beside the text and lowest, at the foot of the Bible's column.
        let named = NSPredicate(format: "label == '8:28' OR label == 'Romans 8:28'")
        XCTAssertTrue(app.staticTexts.matching(named).firstMatch.waitForExistence(timeout: 10), "8:28 selected")
        sleep(1)
        shot("landscape: the Bible, Every work and the pad, 8:28 selected")

        // The Bible's text is the left-most tall text view.
        let texts = app.textViews.allElementsBoundByIndex.filter { $0.frame.height > 300 }
        let bible = try XCTUnwrap(texts.min { $0.frame.minX < $1.frame.minX }, "the chapter's text")
        let more = app.descendants(matching: .any)["reader.more"]
        XCTAssertTrue(more.exists, "the reader's More")
        let window = app.windows.firstMatch.frame
        let c = column.frame
        // Beside the text, the Bible ends where the column begins; below it, inside the column's width.
        let edge = c.minX > bible.frame.minX + 100 ? c.minX : c.maxX
        let label = try XCTUnwrap(app.staticTexts.matching(named).allElementsBoundByIndex
            .filter { $0.frame.minX < bible.frame.maxX && $0.frame.width > 0 }
            .max { $0.frame.maxY < $1.frame.maxY }, "the selection bar's 8:28")
        for (name, element) in [("the chapter's text", bible), ("More", more), ("8:28", label)] {
            let f = element.frame
            // The text view sits a few points past the window's edge, its words inset; the page's own
            // head and bar start on the screen.
            if element != bible { XCTAssertGreaterThanOrEqual(f.minX, window.minX - 1, "\(name) starts off the screen: \(f)") }
            XCTAssertLessThanOrEqual(f.maxX, edge + 1, "\(name) runs under the column beside it: \(f), the column at \(c)")
        }
        // Every button of the selection bar's row is inside the Bible's column too.
        let row = label.frame
        let bar = app.buttons.allElementsBoundByIndex.filter { b in
            let f = b.frame
            return f.width > 0 && abs(f.midY - row.midY) < 30 && f.minX >= row.minX - 1 && f.minX < edge
        }
        XCTAssertFalse(bar.isEmpty, "the selection bar's buttons")
        for b in bar {
            XCTAssertLessThanOrEqual(b.frame.maxX, edge + 1, "the bar's \(b.label) runs under the column beside it: \(b.frame)")
        }
        XCTAssertTrue(pen.isHittable, "the pad still answers")
        app.terminate()
        #endif
    }
}
