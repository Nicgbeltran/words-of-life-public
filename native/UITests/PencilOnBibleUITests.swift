import XCTest

/// Apple Pencil writes on the Bible with no mode (Written on the Page, step 1; ScriptureInkView.swift,
/// Model/InkKinds.swift). The simulator has no Pencil, so the app runs with `WOL_FINGER_IS_PENCIL=1`
/// (debug builds only): a finger draws as the Pencil would and two fingers scroll. Without opening
/// the ink bar: a slanting stroke and a level stroke under a word are each kept as written, neither
/// made an underline (decision 106); the Ink button's bar then counts both; the highlighter, chosen
/// in the bar, highlights rather than inks; Done hides the bar and the marks stay. A control is
/// queried after each step. Real Pencil touches, its double-tap and squeeze, and a finger scrolling while the
/// Pencil writes need a real iPad.
final class PencilOnBibleUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("pencil-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_READER_TARGETS"] = targets.path
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = ""
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1"
        // The text size the strokes below are measured at, and no commentary beside the text.
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO", "-unsavedNote:" + store, ""]
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// A point in the window, in points from its top left.
    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Where the reader says a word is (the middle of “condemnation”, Romans 8:1), in window points.
    private func target(_ name: String) throws -> CGPoint {
        for _ in 0..<40 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2 { return CGPoint(x: xy[0], y: xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("No reader touch target \(name)")
        throw NSError(domain: "PencilOnBibleUITests", code: 1)
    }

    private func stroke(from a: CGPoint, to b: CGPoint) {
        point(a.x, a.y).press(forDuration: 0.05, thenDragTo: point(b.x, b.y))
    }

    /// The reader still answers: the chapter's text is there and its passage button can be touched.
    private func checkAnswers(_ step: String) {
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 8), "the chapter after \(step)")
        let passage = app.buttons["Romans 8. Go to a passage"]
        XCTAssertTrue(passage.waitForExistence(timeout: 8), "the passage button after \(step)")
        XCTAssertTrue(passage.isHittable, "the passage button after \(step)")
    }

    /// Opens the ink bar (the toolbar's Ink, or the same in the toolbar's overflow in portrait)
    /// and returns its count of marks, whose value names their kinds.
    private func openBar() -> XCUIElement {
        if !app.buttons["inkDone"].exists {
            let ink = app.buttons["inkOnText"]
            if ink.exists, ink.isHittable {
                ink.tap()
            } else {
                let overflow = app.buttons["OverflowBarButtonItem"]
                XCTAssertTrue(overflow.waitForExistence(timeout: 5), "the toolbar's overflow")
                overflow.tap()
                let item = app.buttons.matching(NSPredicate(format: "label == 'Ink on the text' OR label == 'Ink'")).firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 5), "Ink in the overflow")
                item.tap()
            }
        }
        XCTAssertTrue(app.buttons["inkDone"].waitForExistence(timeout: 8), "the ink bar")
        return app.staticTexts["inkMarks"]
    }

    func testThePencilWritesWithNoModeAndKeepsInkAsWritten() throws {
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let word = try target("word-1")
        XCTAssertFalse(app.buttons["inkDone"].exists, "no ink bar: no mode")
        sleep(2)
        checkAnswers("launch")
        // 1. A slanting stroke over the words (above “condemnation” and down through it): free ink.
        // The first touch after launch can be dropped: then again.
        stroke(from: CGPoint(x: word.x - 70, y: word.y - 26), to: CGPoint(x: word.x + 10, y: word.y + 30))
        sleep(2)
        checkAnswers("a free stroke")
        var marks = openBar()
        if marks.label == "0 marks" {
            app.buttons["inkDone"].tap()
            stroke(from: CGPoint(x: word.x - 70, y: word.y - 26), to: CGPoint(x: word.x + 10, y: word.y + 30))
            sleep(2)
            marks = openBar()
        }
        expectation(for: NSPredicate(format: "label == '1 mark'"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(marks.value as? String, "1 free")
        shot("free ink drawn with no mode")
        app.buttons["inkDone"].tap()
        XCTAssertFalse(app.buttons["inkDone"].waitForExistence(timeout: 2), "Done hides the bar")
        checkAnswers("Done")

        // 2. With the bar hidden again, a level stroke just under “condemnation”: ink as written, not
        // an underline (decision 106).
        stroke(from: CGPoint(x: word.x - 55, y: word.y + 15), to: CGPoint(x: word.x + 55, y: word.y + 16))
        sleep(2)
        checkAnswers("a level stroke")
        marks = openBar()
        expectation(for: NSPredicate(format: "label == '2 marks'"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(marks.value as? String, "2 free")
        shot("a line drawn under condemnation, as written")

        // 3. The highlighter, chosen in the bar, then the bar hidden: a stroke through a word is a
        // highlight, not ink.
        app.buttons["inkHighlighter"].tap()
        XCTAssertTrue(app.buttons["inkHighlighter"].isSelected, "the highlighter is chosen")
        app.buttons["inkDone"].tap()
        XCTAssertFalse(app.buttons["inkDone"].waitForExistence(timeout: 2))
        let verse4 = try target("verse-4")
        stroke(from: CGPoint(x: verse4.x + 20, y: verse4.y), to: CGPoint(x: verse4.x + 180, y: verse4.y + 1))
        sleep(2)
        checkAnswers("a highlighter stroke")
        marks = openBar()
        XCTAssertEqual(marks.label, "2 marks", "the highlighter made a highlight, not ink")
        shot("highlighted with the highlighter")
        app.buttons["inkPen"].tap()
        app.buttons["inkDone"].tap()
        checkAnswers("the pen again")

        // 4. Turned and back, the marks are still there (moved with their words, as written).
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        checkAnswers("landscape")
        shot("landscape: the line under its word")
        XCUIDevice.shared.turnToPortrait()
        sleep(2)
        marks = openBar()
        XCTAssertEqual(marks.label, "2 marks")
        XCTAssertEqual(marks.value as? String, "2 free")
        app.buttons["inkDone"].tap()
        checkAnswers("the end")
    }

    /// A control in the ink bar, scrolled into reach (its tools scroll where the bar is narrow).
    private func barButton(_ id: String) -> XCUIElement {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5), id)
        var tries = 0
        while !button.isHittable, tries < 6 {
            app.scrollViews.containing(.button, identifier: id).firstMatch.swipeLeft()
            tries += 1
        }
        XCTAssertTrue(button.isHittable, "\(id) can be reached")
        return button
    }

    /// The ink bar offers the drawing box's pens (2026-10-16: the Pencil on the Bible "the same way it
    /// is used in a drawing"): the ballpoint and the pencil chosen with a thickness, each writing a
    /// mark; the choice kept on this device across a relaunch, with the marks.
    func testTheBarOffersTheDrawingBoxsPens() throws {
        // Its own copy of the study: the marks it draws must not meet the other test's counts
        // (the gate runs the class on one store).
        let base = try XCTUnwrap(app.launchEnvironment["WOL_STORE_DIR"])
        let own = base + "-pens-" + UUID().uuidString
        try FileManager.default.copyItem(atPath: base, toPath: own)
        app.launchEnvironment["WOL_STORE_DIR"] = own
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        let word = try target("word-1")
        sleep(2)
        checkAnswers("launch")
        _ = openBar()
        for id in ["inkPen", "inkPen-brush", "inkPen-pencil", "inkHighlighter", "inkEraser"] {
            XCTAssertTrue(app.buttons[id].exists, "the bar has \(id)")
        }
        // One pen (the ball pen; the fountain pen went, 2026-10-24).
        XCTAssertFalse(app.buttons["inkPen-ball"].exists, "no second pen")
        XCTAssertFalse(app.buttons["inkPen-pen"].exists, "no fountain pen")
        barButton("inkPen").tap()
        XCTAssertTrue(app.buttons["inkPen"].isSelected, "the pen is chosen")
        barButton("inkSize4").tap()
        XCTAssertTrue(app.buttons["inkSize4"].isSelected, "its thickest preset")
        shot("the bar with the box's pens")
        app.buttons["inkDone"].tap()
        checkAnswers("the pen chosen")
        stroke(from: CGPoint(x: word.x - 70, y: word.y - 26), to: CGPoint(x: word.x + 10, y: word.y + 30))
        sleep(2)
        var marks = openBar()
        if marks.label == "0 marks" {
            app.buttons["inkDone"].tap()
            stroke(from: CGPoint(x: word.x - 70, y: word.y - 26), to: CGPoint(x: word.x + 10, y: word.y + 30))
            sleep(2)
            marks = openBar()
        }
        expectation(for: NSPredicate(format: "label == '1 mark'"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        barButton("inkPen-pencil").tap()
        XCTAssertTrue(app.buttons["inkPen-pencil"].isSelected, "the pencil is chosen")
        app.buttons["inkDone"].tap()
        let verse4 = try target("verse-4")
        stroke(from: CGPoint(x: verse4.x + 30, y: verse4.y - 20), to: CGPoint(x: verse4.x + 160, y: verse4.y + 24))
        sleep(2)
        checkAnswers("a pencil stroke")
        marks = openBar()
        expectation(for: NSPredicate(format: "label == '2 marks'"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        shot("a ballpoint mark and a pencil mark")
        app.buttons["inkDone"].tap()

        // Relaunched: the pencil still in hand, the marks still there.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        sleep(2)
        marks = openBar()
        XCTAssertEqual(marks.label, "2 marks")
        XCTAssertTrue(app.buttons["inkPen-pencil"].isSelected, "the pen chosen is kept on this device")
        app.buttons["inkPen"].tap()
        app.buttons["inkDone"].tap()
        checkAnswers("the end")
    }

    /// "even when pen dropdown is chosen, if I hold on text with my finger, it will still highlight it"
    /// (2026-11-09). With Draw with Finger on the finger writes, so a hold selects nothing; off (as on his
    /// iPad), the finger's hold selects the word as with the Pen off, and the Pen stays on.
    func testAFingerHoldingAWordSelectsItWithThePenOn() throws {
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "0"
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 30))
        _ = try target("word-1")
        sleep(2)
        checkAnswers("launch")
        _ = openBar()
        sleep(1)
        let selected = app.buttons["selection-highlight"]
        var word = try target("word-1")
        point(word.x, word.y).press(forDuration: 1.0)
        XCTAssertFalse(selected.waitForExistence(timeout: 3), "Draw with Finger on: the finger writes, it doesn't select")
        XCTAssertTrue(app.buttons["inkDone"].exists, "the Pen is on")
        let toggle = app.descendants(matching: .any)["inkDrawWithFinger"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the ink bar's Draw with Finger")
        toggle.tap()
        sleep(1)
        word = try target("word-1")
        point(word.x, word.y).press(forDuration: 1.0)
        XCTAssertTrue(selected.waitForExistence(timeout: 5), "holding a word didn't select it with the Pen on")
        XCTAssertTrue(app.buttons["inkDone"].exists, "the Pen stays on")
        shot("a word held with the Pen on")
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }
}
