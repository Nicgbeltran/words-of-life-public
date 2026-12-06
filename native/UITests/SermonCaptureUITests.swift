import XCTest

/// A Sunday by touch on the iPad (App/SermonCaptureModel.swift): the reader's Sermon button opens a
/// page dated today in its tab, writing starts at once, a passage typed in the box's row is cited
/// and peeked without leaving the page, the main passage is given, and through it all the page keeps
/// its ink and its zoom; All tools brings the full toolbar above the page and returning restores it;
/// Done and Sermon again go back to the same page. The box's state is read from WOL_DRAWING_DUMP; on a
/// scratch store with Scripture imported.
final class SermonCaptureUITests: XCTestCase {
    override func setUp() { super.setUp(); XCUIDevice.shared.turnToPortrait() }
    override func tearDown() { XCUIDevice.shared.turnToPortrait(); super.tearDown() }

    private func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name; s.lifetime = .keepAlways; add(s)
    }

    /// The drawing's page: the scroll view under the box's rows, in its tile (the notes tile beside
    /// has one too).
    private func page(_ app: XCUIApplication, under field: XCUIElement) -> XCUIElement? {
        // Not the Bible's, built behind the sermon's tab in the same tile (it has an identifier; the page's scroll has none).
        app.scrollViews.allElementsBoundByIndex.first {
            $0.identifier.isEmpty && $0.frame.minX >= field.frame.minX - 40 && $0.frame.minX < field.frame.maxX && $0.frame.minY >= field.frame.maxY && $0.frame.height > 300
        }
    }

    func testASundayByTouch() throws {
        continueAfterFailure = false
        let (app, dump, _) = try SermonBoxJourney.launch(); defer { app.terminate() }
        func strokes() -> Int { SermonBoxJourney.strokes(dump) }

        // 1. The Sermon button: the box on a page dated today, the simple tools, no verse chosen.
        SermonBoxJourney.open(app)
        shot("1 the Sermon button")
        let go = app.textFields["sermonGoTo"], done = app.buttons["saveAndClose"]
        XCTAssertTrue(app.buttons["sermonTool Pen"].waitForExistence(timeout: 5), "not the simple sermon tools")
        XCTAssertTrue(app.buttons["sermonAddMain"].exists)
        let context = app.buttons["sermonWritingContext"]
        XCTAssertTrue(context.label.contains("Writing in Sermon, "), context.label)
        XCTAssertTrue(context.label.contains("Sermon capture"), context.label)

        // 2. Writing at once.
        SermonBoxJourney.write(app, down: 260)
        SermonBoxJourney.wait("the first stroke") { strokes() == 1 }
        shot("2 writing before any verse")

        // The start line (lane w1-launch-sermon): Speaker · Title · Passage · Skip, writing never waiting on it. Skip
        // hides it and writes nothing; the row is Go to & cite again.
        let skip = app.buttons["sermonStart.skip"]
        XCTAssertTrue(skip.exists, "a new sermon's start line")
        XCTAssertTrue(app.textFields["sermonStart.speaker"].exists)
        skip.tap()
        XCTAssertTrue(skip.waitForNonExistence(timeout: 5), "Skip hides it")
        XCTAssertEqual(strokes(), 1, "the page kept its ink")

        // 3. The pastor turns to John 3:16: typed in the row, it's cited, its peek over the page.
        go.tap(); go.typeText("John 3:16\n")
        let john = app.buttons["sermonCited John 3:16"]
        XCTAssertTrue(john.waitForExistence(timeout: 5), "John 3:16 wasn't cited")
        XCTAssertEqual(strokes(), 1, "the page kept its ink")
        XCTAssertTrue(done.exists, "the page stays in front")
        shot("3 John 3:16 cited, the page as it was")
        SermonBoxJourney.dismissPopover(app)

        // A mistake is said in the row, not in an alert.
        go.tap(); go.typeText("Hezekiah 4\n")
        XCTAssertTrue(app.descendants(matching: .any)["sermonGoProblem"].waitForExistence(timeout: 3), "no problem said in the row")
        XCTAssertFalse(app.alerts.firstMatch.exists, "an alert came up")
        // The words stay to fix: from their end, back over them.
        go.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
        go.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + "Psalm 23\n")
        XCTAssertTrue(app.buttons["sermonCited Psalms 23"].waitForExistence(timeout: 5), "Psalm 23 wasn't cited")
        SermonBoxJourney.dismissPopover(app)

        // 4. The main passage, given in the passage editor from its chip.
        app.buttons["sermonAddMain"].tap()
        let mainField = app.textFields["sermonMainField"]
        XCTAssertTrue(mainField.waitForExistence(timeout: 5), "no main passage field")
        mainField.tap(); mainField.typeText("Romans 8:28-39\n")
        XCTAssertTrue(app.buttons["sermonMainPassage"].waitForExistence(timeout: 5), "no Main passage chip")
        SermonBoxJourney.dismissPopover(app)
        shot("4 the main passage")

        // 5. Writing on: the page is where it was.
        SermonBoxJourney.write(app, down: 360)
        SermonBoxJourney.wait("the second stroke") { strokes() == 2 }
        XCTAssertEqual(SermonBoxJourney.json(dump)["zoom"] as? Double ?? 0, 1, accuracy: 0.01)

        // 6. All tools and back: All tools brings the full toolbar's rows above the page, as wide;
        // returning to simple tools restores the page.
        let canvas = try XCTUnwrap(page(app, under: go), "can't find the page")
        let before = canvas.frame
        XCTAssertTrue(app.buttons["sermonAllTools"].waitForExistence(timeout: 5), "the pens aren't out")
        app.buttons["sermonAllTools"].tap()
        XCTAssertTrue(app.buttons["Lasso (select to move, resize, turn or recolour)"].waitForExistence(timeout: 5), "not all the tools")
        let allTools = try XCTUnwrap(page(app, under: go)?.frame)
        XCTAssertEqual(allTools.minX, before.minX, accuracy: 1)
        XCTAssertEqual(allTools.width, before.width, accuracy: 1, "All tools changed the page's width")
        XCTAssertGreaterThan(allTools.minY, before.minY, "the full toolbar didn't sit above the page")
        XCTAssertEqual(strokes(), 2, "switching tools lost ink")
        shot("6 all tools")
        SermonBoxJourney.simpleTools(app)
        XCTAssertTrue(app.buttons["sermonTool Pen"].waitForExistence(timeout: 5))
        XCTAssertEqual(page(app, under: go)?.frame, before, "switching back moved the page")
        XCTAssertEqual(strokes(), 2)

        // 7. Done, then Sermon again: the same page, its ink.
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 15), "the box didn't close")
        XCTAssertTrue(app.buttons["sermonReaderBarWrite"].waitForExistence(timeout: 10), "no sermon strip over the chapter")
        shot("7 the reader's sermon strip")
        let sermon = app.buttons["sermonButton"]
        XCTAssertTrue(sermon.waitForExistence(timeout: 10)); sermon.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 15), "Sermon didn't go back to the page")
        SermonBoxJourney.wait("the page's ink back") { strokes() == 2 }
        shot("8 back on the same page")
    }
}
