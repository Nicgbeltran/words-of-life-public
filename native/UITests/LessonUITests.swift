import XCTest

/// A group lesson's tap-a-verse on the iPad, by touch (lane w1-lesson; the integrator's required
/// change 4). Tapping a question makes it the target: it is highlighted and the line over the verses
/// names it; a tapped verse goes to it. An iPad with no keyboard has no Escape, so a tap away from
/// the questions (or Done) leaves it, and a verse tapped then starts an observation question.
/// Run on an isolated simulator with TEST_RUNNER_WOL_QA_STORE a scratch copy of a study with NASB95
/// (the gate's QA study); the lesson is made up by WOL_DEMO's lesson-demo step (Romans 8:1-8).
final class LessonUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        letKeyboardPromptPass()
        XCUIDevice.shared.turnToPortrait()
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func launch() throws -> XCUIApplication {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Isolated simulator only")
        #else
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch copy of a study with NASB95")
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait,lesson-demo"
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()
        return app
        #endif
    }

    /// The line over the verses (there are two in the view tree when ViewThatFits lays out both
    /// layouts; the one on screen is read).
    func targetLine(_ app: XCUIApplication) -> String {
        let lines = app.staticTexts.matching(identifier: "lesson.target").allElementsBoundByIndex
        let shown = lines.first { $0.frame.width > 0 && $0.frame.minX >= 0 && $0.isHittable } ?? lines.first
        return shown?.label ?? ""
    }

    func waitFor(_ what: String, _ app: XCUIApplication, timeout: TimeInterval = 8, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        shot("timed out: " + what)
        XCTFail("timed out: \(what); the line says “\(targetLine(app))”")
    }

    /// The verse button on screen, opening the narrow layout's Passage fold when the verses aren't shown.
    func verse(_ app: XCUIApplication, _ n: Int) -> XCUIElement {
        let button = app.buttons["lesson.verse.8.\(n)"]
        if !(button.exists && button.isHittable) {
            let fold = app.buttons["lesson.passageFold"].exists ? app.buttons["lesson.passageFold"] : app.disclosureTriangles["lesson.passageFold"]
            if fold.exists { fold.tap() }
        }
        return app.buttons["lesson.verse.8.\(n)"]
    }

    /// A tap on the row's own padding, left of its number: the row, not one of its controls.
    func tapRow(_ app: XCUIApplication, _ n: Int) {
        let row = app.otherElements["lesson.row.\(n)"]
        XCTAssertTrue(row.waitForExistence(timeout: 8), "no question \(n)")
        row.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 4, dy: 6)).tap()
    }

    func testTapAVerseTargetIsShownAndATapAwayLeavesIt() throws {
        continueAfterFailure = false
        let app = try launch()
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the iPad didn't turn")
        XCTAssertTrue(app.otherElements["lesson.row.2"].waitForExistence(timeout: 40), "the demo lesson didn't open")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])  // the simulator drops the first key
        waitFor("the line with no target", app) { targetLine(app) == "Tap a verse to start an observation question" }
        XCTAssertFalse(app.buttons["lesson.target.done"].exists)
        shot("the lesson, no target")

        // Tap question 2: it is the target, and the line names it.
        tapRow(app, 2)
        if targetLine(app) != "Tap a verse for observation question 2" { tapRow(app, 2) }  // the first touch after launch can be dropped
        waitFor("question 2 as the target", app) { targetLine(app) == "Tap a verse for observation question 2" }
        XCTAssertEqual(app.otherElements["lesson.row.2"].value as? String, "Tapped verses go here")
        XCTAssertTrue(app.buttons["lesson.target.done"].exists)
        shot("question 2 is the target")

        // A tapped verse goes to question 2 (it was tied to 8:2 in the demo).
        let five = verse(app, 5)
        XCTAssertTrue(five.waitForExistence(timeout: 8))
        five.tap()
        waitFor("question 2 on verse 5", app) { app.buttons["lesson.verseChip.2"].label.contains("v. 5") }

        // A tap away from the questions leaves it: below the last section, in the room kept there.
        app.swipeUp(); app.swipeUp()
        let last = app.otherElements["lesson.section.application"]
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        let below = last.frame.maxY + 50
        XCTAssertLessThan(below, app.windows.firstMatch.frame.maxY - 10, "no room below the last section to tap")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: last.frame.midX, dy: below)).tap()
        waitFor("no target after a tap away", app) { targetLine(app) == "Tap a verse to start an observation question" }
        XCTAssertFalse(app.buttons["lesson.target.done"].exists)
        XCTAssertNotEqual(app.otherElements["lesson.row.2"].value as? String, "Tapped verses go here")
        shot("a tap away left it")

        // With no target, a tapped verse starts an observation question on it (the demo had three).
        app.swipeDown(); app.swipeDown()
        let balance = app.staticTexts["lesson.balance"]
        XCTAssertTrue(balance.waitForExistence(timeout: 8))
        XCTAssertTrue(balance.label.hasPrefix("Observation 3"), balance.label)
        verse(app, 7).tap()
        waitFor("a fourth observation question", app) { app.staticTexts["lesson.balance"].label.hasPrefix("Observation 4") }

        // Done leaves it too.
        waitFor("the new question as the target", app) { targetLine(app).hasPrefix("Tap a verse for observation question") }
        app.buttons["lesson.target.done"].tap()
        waitFor("no target after Done", app) { targetLine(app) == "Tap a verse to start an observation question" }
        shot("Done left it")
    }
}
