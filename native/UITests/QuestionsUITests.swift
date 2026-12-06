import XCTest

/// Questions and long pages in the iPad's drawing box, by touch (the newcomer walkthrough's ideas
/// 16, 22, 34 and 60): Question then a tap flags a spot, the pen stays in hand, Save puts the flag
/// in the study with the drawing and the note lists it; Mark Answered and Answer… from the list;
/// Today's questions; the page overview's Top and Latest. Touches here are a finger's (XCUITest has
/// no Pencil), with the simulator's "anything draws". The box's state comes from WOL_DRAWING_DUMP.
final class QuestionsUITests: XCTestCase {
    var dump: URL!

    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func questions() -> Int { (json()["questions"] as? [Any])?.count ?? -1 }
    func visibleTop() -> Double { ((json()["visible"] as? [Double]) ?? [0, -1])[1] }

    func wait(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — \(json().filter { $0.key != "strokes" && $0.key != "texts" })")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// Taps the match that's on screen, of several laid out: the simple sermon toolbar's narrow rows
    /// are each laid out in turn (ViewThatFits), and the rows not shown are found too, with no
    /// frame and in no steady order (a match bound by index came back frameless when tapped, and
    /// isHittable fails a test outright on one). So the tap goes where an on-screen match was.
    func tapOnScreen(_ app: XCUIApplication, _ identifier: String, timeout: TimeInterval = 8) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let frames = app.buttons.matching(identifier: identifier).allElementsBoundByIndex.map(\.frame)
            if let f = frames.first(where: { $0.minX.isFinite && $0.minY.isFinite && $0.width > 0 && $0.minX >= 0 }) {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        return false
    }

    func launch(_ steps: String, open: String = "", env: [String: String] = [:]) throws -> XCUIApplication {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "questions-dump.json")
        try? FileManager.default.removeItem(at: dump)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = steps
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = open
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        for (key, value) in env { app.launchEnvironment[key] = value }
        app.launchArguments += ["-unsavedNote:" + store, "", "-" + "drawingPageOverview", "NO"]
        app.launch()
        return app
    }

    func testQuestionThenATapFlagsItAndSaveKeepsIt() throws {
        continueAfterFailure = false
        let app = try launch("laneg-sermon,laneg-page,wait,laneg-box")
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        // The simulator drops the first touch after launch. A sermon's capture page opens with the
        // simple sermon toolbar (lane C2), whose pen is "Pen"; the full toolbar's is Pen (an even line).
        let simple = app.buttons["sermonTool Pen"].waitForExistence(timeout: 3)
        func pen() {
            if simple { XCTAssertTrue(tapOnScreen(app, "sermonTool Pen"), "no Pen on screen") } else { app.buttons["Pen (an even line)"].tap() }
        }
        pen()
        sleep(2)
        pen()
        wait("the box's dump") { questions() == 2 }
        // One tap on Question, then one on the page: a third question, where tapped.
        XCTAssertTrue(tapOnScreen(app, "questionButton"), "no Question on screen")
        XCTAssertTrue(app.buttons["cancelQuestion"].waitForExistence(timeout: 5), "Question says what to do next")
        wait("Question waiting for its mark") { json()["placingQuestion"] as? Bool == true }
        shot("question pressed")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.42)).tap()
        wait("a third question") { questions() == 3 }
        XCTAssertEqual(json()["placingQuestion"] as? Bool, false)
        XCTAssertFalse(app.buttons["cancelQuestion"].exists)
        XCTAssertEqual(json()["mode"] as? String, "ball", "the pen stays in hand")
        // Writing goes on at once.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.71)))
        shot("flagged and writing on")
        // Done: the question goes into the study with the drawing as the box closes (lane S2 step 2);
        // the note lists three.
        app.buttons["saveAndClose"].tap()
        let three = app.staticTexts["Questions in this note (3 open)"]
        XCTAssertTrue(three.waitForExistence(timeout: 10))
        shot("the note's questions")
    }

    func testAnswerAndMarkAnsweredFromTheList() throws {
        continueAfterFailure = false
        let app = try launch("laneg-sermon,laneg-page")
        let two = app.staticTexts["Questions in this note (2 open)"]
        XCTAssertTrue(two.waitForExistence(timeout: 30))
        app.buttons["Mark Answered"].firstMatch.tap()
        if !app.staticTexts["Questions in this note (1 open)"].waitForExistence(timeout: 5) {
            app.buttons["Mark Answered"].firstMatch.tap()  // the first touch after launch can be dropped
        }
        XCTAssertTrue(app.staticTexts["Questions in this note (1 open)"].waitForExistence(timeout: 10))
        app.buttons["Answer…"].firstMatch.tap()
        let answer = app.textViews["questionAnswer"]
        if !answer.waitForExistence(timeout: 4) {
            shot("after Answer…")
            app.buttons["Answer…"].firstMatch.tap()
        }
        XCTAssertTrue(answer.waitForExistence(timeout: 10))
        answer.tap()
        answer.typeText("Called: brought to faith by God.")
        shot("answer sheet")
        app.buttons["markAnswered"].tap()
        XCTAssertTrue(app.staticTexts["Questions in this note"].waitForExistence(timeout: 10), "none open now")
        // Answered ones are folded under the open ones (docs/redesign.md): open the fold to see the answer.
        let fold = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Answered ('")).firstMatch
        if fold.waitForExistence(timeout: 5) { fold.tap() }
        _ = app.staticTexts["Called: brought to faith by God."].waitForExistence(timeout: 5)
        XCTAssertTrue(app.staticTexts["Called: brought to faith by God."].exists || app.buttons["Called: brought to faith by God."].exists
                      || app.descendants(matching: .any)["Called: brought to faith by God."].exists)
        shot("answered in the list")
    }

    func testTodayListsTheQuestions() throws {
        continueAfterFailure = false
        let app = try launch("laneg-sermon,wait,laneg-today")
        let title = app.staticTexts["Open questions"]
        var tries = 0
        while !(title.exists && title.isHittable), tries < 12 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(title.exists)
        XCTAssertTrue(app.staticTexts["What does “called” mean here?"].exists)
        XCTAssertTrue(app.staticTexts["Who are the called: everyone, or those who love Him?"].exists)
        shot("today's questions")
    }

    /// Deterministic UI regression: actual ink/region selection, worker hand-off, Save and list.
    /// The injected reader still requires visible pen ink inside the marked region.
    func testMarkedActionReadsWordsWithInjectedRecognizer() throws {
        continueAfterFailure = false
        let words = "Synthetic marked words"
        let app = try launch("laneg-sermon,laneg-page,wait,laneg-box", env: ["WOL_MARK_RECOGNIZER": words])
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        XCTAssertTrue(tapOnScreen(app, "sermonTool Pen"))
        XCTAssertTrue(tapOnScreen(app, "sermonTool Pen"))
        wait("initial marks") { questions() == 2 }
        let writtenBefore = (json()["strokes"] as? [Any])?.count ?? 0
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: 0.63))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.64)))
        wait("new visible ink") { ((json()["strokes"] as? [Any])?.count ?? 0) > writtenBefore }
        XCTAssertTrue(tapOnScreen(app, "actionButton"))
        XCTAssertTrue(app.buttons["cancelQuestion"].waitForExistence(timeout: 5))
        let corner = app.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.59))
        corner.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: 0.69)))
        wait("action words from the worker") {
            (json()["questions"] as? [[String: Any]])?.contains { $0["purpose"] as? String == "action" && $0["label"] as? String == words } == true
        }
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 8), "the app still answers after recognition")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["mark.words.correct"].firstMatch.waitForExistence(timeout: 8))
        shot("marked action words in the note")
    }

    /// Idea 18: the Zoom Window's strip has a switch for moving on by itself (on unless turned off).
    func testTheZoomWindowsMoveOnSwitch() throws {
        continueAfterFailure = false
        let app = try launch("laneg-sermon,laneg-page,wait,laneg-box", open: "zoomwindow")
        let advance = app.buttons["zoomWindowAdvance"]
        XCTAssertTrue(advance.waitForExistence(timeout: 30))
        XCTAssertEqual(advance.value as? String, "On")
        shot("zoom window: its edge and where Next line goes")
        advance.tap()
        if advance.value as? String == "On" { advance.tap() }  // the first touch after launch can be dropped
        XCTAssertEqual(advance.value as? String, "Off")
        advance.tap()
        XCTAssertEqual(advance.value as? String, "On")
    }

    func purposes() -> [String] { (json()["questions"] as? [[String: Any]])?.compactMap { $0["purpose"] as? String } ?? [] }

    /// Change to … (BACKLOG wol-1009-redesign-mark-kind): a question marked by mistake becomes a
    /// prayer from its badge's menu, Undo takes it back and Redo does it again, Save keeps it (the
    /// note lists a prayer), and the list's … menu makes it an action. The page overview shows each
    /// kind's own mark.
    func testChangingAMarksKindByTouch() throws {
        continueAfterFailure = false
        // As after Apple Pencil touched the box: a finger's tap is a tap, not ink (the simulator's
        // touches otherwise draw, as the Pencil does).
        let app = try launch("laneg-sermon,laneg-prayers,laneg-page,wait,laneg-box", open: "overview", env: ["WOL_PENCIL_ONLY": "1"])
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        wait("the box's dump") { purposes().count == 4 }
        XCTAssertEqual(purposes().filter { $0 == "question" }.count, 2)
        sleep(2)  // the overview's picture
        shot("the page overview: questions and prayers")
        // The first question's badge (the simulator drops the first touch after launch: tap again).
        let changeTo = app.buttons["changeToPrayer"]
        for _ in 0..<3 where !changeTo.exists {
            XCTAssertTrue(tapOnScreen(app, "questionBadge"), "no question badge on screen")
            _ = changeTo.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(changeTo.exists, "the badge's menu offers Change to Prayer")
        XCTAssertTrue(app.buttons["changeToAction"].exists)
        XCTAssertFalse(app.buttons["changeToQuestion"].exists, "not the kind it is")
        shot("a question's badge: Change to Prayer, Change to Action")
        changeTo.tap()
        wait("a third prayer") { purposes().filter { $0 == "prayer" }.count == 3 }
        XCTAssertEqual(purposes().count, 4, "the same marks")
        shot("changed to a prayer")
        XCTAssertTrue(tapOnScreen(app, "Undo"), "no Undo on screen")
        wait("Undo puts it back") { purposes().filter { $0 == "question" }.count == 2 }
        XCTAssertTrue(tapOnScreen(app, "Redo"), "no Redo on screen")
        wait("Redo changes it again") { purposes().filter { $0 == "prayer" }.count == 3 }
        app.buttons["saveAndClose"].tap()
        let prayers = app.staticTexts["Prayers in this note (3 open)"]
        XCTAssertTrue(prayers.waitForExistence(timeout: 15), "saved: the note lists it as a prayer")
        XCTAssertTrue(app.staticTexts["Questions in this note (1 open)"].exists)
        shot("the note's lists after the change")
        // From the list: … › Change to Action.
        let more = app.buttons.matching(identifier: "questionMore").firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let toAction = app.buttons["changeToAction"]
        if !toAction.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(toAction.waitForExistence(timeout: 5))
        shot("a row's … menu: Change to …")
        toAction.tap()
        XCTAssertTrue(app.staticTexts["Actions in this note (1 open)"].waitForExistence(timeout: 10))
        shot("changed to an action from the list")
    }

    func testThePageOverviewGoesToTopAndLatest() throws {
        continueAfterFailure = false
        // Zoomed in, the sermon's page runs well past the view.
        let app = try launch("laneg-sermon,laneg-page,wait,laneg-box", open: "zoom")
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        let button = app.buttons["pageOverviewButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        if !app.buttons["pageOverviewLatest"].waitForExistence(timeout: 3) { button.tap() }
        XCTAssertTrue(app.buttons["pageOverviewLatest"].waitForExistence(timeout: 5))
        sleep(2)  // the page's picture, made a moment after it opens
        shot("page overview")
        // A tap low on the overview goes there; Top goes back up.
        let overview = app.descendants(matching: .any)["pageOverview"]
        overview.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        wait("the overview's tap") { visibleTop() > 1000 }
        shot("page overview after a jump")
        app.buttons["pageOverviewTop"].tap()
        wait("back to the top") { visibleTop() < 1 }
        // Latest: the last stroke written (the sample's arrow, about 770 down) a third of the way
        // down the view.
        let height = ((json()["visible"] as? [Double]) ?? [0, 0, 0, 0])[3]
        app.buttons["pageOverviewLatest"].tap()
        wait("to the latest writing") { abs(visibleTop() - (770 - height / 3)) < 60 }
    }
}
