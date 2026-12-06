import XCTest

/// Every work on a verse and At a glance (decision 90) in a Release build with the iPad's 1 MB main stack
/// (docs/ipad-reliability.md): beside the text in landscape, turned to portrait, and in the middle
/// of the Bible, commentary and writing pad, where its column is narrow. After each step it asks a
/// real control for an answer: a running process doesn't prove the app responds. Run against an
/// isolated simulator with the reference library (and differ.sqlite3) in Documents/Reference and
/// NASB95 in Documents/Import, sync off: set TEST_RUNNER_WOL_EVERY_WORK_REGRESSION=1.
final class EveryWorkUITests: XCTestCase {
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func answers(_ app: XCUIApplication, _ element: XCUIElement, _ step: String, timeout: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(step): no answer", file: file, line: line)
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func first(_ app: XCUIApplication, _ prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch
    }

    /// Turns the iPad and waits until the app's window has turned (twice, 5 seconds each). On a
    /// simulator only ever run headless XCTest says it turned and the app never does (as
    /// CommentaryLayoutUITests found); every "landscape" screenshot of one run came out upright
    /// (2026-10-15), so a turn that doesn't happen fails rather than passing upright.
    private func turn(_ app: XCUIApplication, to orientation: UIDeviceOrientation, file: StaticString = #filePath, line: UInt = #line) {
        let wide = orientation.isLandscape
        for _ in 0..<2 {
            XCUIDevice.shared.orientation = orientation
            let end = Date().addingTimeInterval(5)
            while Date() < end {
                let w = app.windows.firstMatch.frame
                if (w.width > w.height) == wide { sleep(1); return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
            XCUIDevice.shared.orientation = wide ? .portrait : .landscapeLeft
            sleep(1)
        }
        XCTFail("the app didn't turn \(wide ? "to landscape" : "upright") (a simulator never shown in Simulator.app doesn't)", file: file, line: line)
    }

    private func go(_ app: XCUIApplication, to passage: String) {
        app.typeKey("k", modifierFlags: .command)
        let field = app.textFields["Type a reference, a book, or words to search"]
        if !field.waitForExistence(timeout: 5) { app.typeKey("k", modifierFlags: .command) }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the go-to box didn't open")
        field.typeText(passage + "\n")
    }

    func testEveryWorkBesideTheTextTurnedAndBesideThePad() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_EVERY_WORK_REGRESSION") else {
            throw ReleaseGate.skip("Prepare an isolated simulator; set TEST_RUNNER_WOL_EVERY_WORK_REGRESSION=1")
        }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // Only settings the test never changes go in as launch arguments: an argument overrides the
        // saved setting for the whole run, so a toggle it pre-set could never move (the box stayed
        // folded through every tap, 2026-10-15). A fresh install starts at the defaults: At a glance
        // beside the text, one line each in a narrow column, Where they differ folded.
        app.launchArguments = ["-besideOpen", "YES", "-besideColumns", "(\"every-work\")", "-besideFollow", "YES",
                               "-drawingBesideShare", "0.5", "-drawingSermonTools", "simple"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        turn(app, to: .landscapeLeft)  // turned before launch, it can come up upright
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        go(app, to: "Romans 8:28")
        answers(app, app.staticTexts["Romans 8:28"], "the verse beside the text", timeout: 30)

        // At a glance: the tiles, a commentary line opening its card; the verse's cross references
        // are the band above it (lane Cross refs in the column). The column keeps the view last used
        // (a run before this one leaves it on Every work).
        let tiles = app.buttons["glance-tile-words"]
        if !tiles.waitForExistence(timeout: 5) {
            answers(app, app.buttons["every-work-glance"], "the column's views")
            app.buttons["every-work-glance"].tap()
            if !tiles.waitForExistence(timeout: 5) { app.buttons["every-work-glance"].tap() }
        }
        answers(app, tiles, "At a glance's tiles")
        answers(app, app.buttons["column.crossrefs.toggle"], "the cross references' band")
        shot("landscape: At a glance")
        let worksTile = app.buttons["glance-tile-works"]
        worksTile.tap()
        let workLine = first(app, "glance-work-")
        if !workLine.waitForExistence(timeout: 5) { worksTile.tap() }  // the first touch after launch can be dropped
        answers(app, workLine, "a commentary line")
        workLine.tap()
        answers(app, app.buttons["Show less"].firstMatch, "a line opens its card in Every work")
        answers(app, app.buttons["every-work-next"], "the stack's steps")

        // Where they differ: open at first in a wide column, folded in a narrow one; the button says
        // which. Opening it scrolls it into view (its questions are off screen in a lazy stack).
        let differ = app.buttons["every-work-differ"]
        answers(app, differ, "Where they differ (install differ.sqlite3 in Documents/Reference)")
        let opened = NSPredicate(format: "value == 'open'")
        if differ.value as? String != "open" { differ.tap() }
        let opening = XCTNSPredicateExpectation(predicate: opened, object: differ)
        if XCTWaiter.wait(for: [opening], timeout: 5) != .completed { differ.tap() }  // a dropped touch
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: opened, object: differ)], timeout: 5)
        XCTAssertEqual(differ.value as? String, "open", "Where they differ didn't open")
        // Any of its questions: differ.sqlite3 is prepared again as more verses are added, and its
        // wording with them (Romans 8:28's changed on 2026-10-15).
        let question = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH '?' OR value ENDSWITH '?'")).firstMatch
        if !question.waitForExistence(timeout: 5) {
            print("EVERYWORK texts:", app.staticTexts.allElementsBoundByIndex.prefix(80).map(\.label))
        }
        answers(app, question, "the questions open")
        shot("landscape: Every work, Where they differ open")
        differ.tap()

        // A read tick, one line each, a line opening its card, and on to the next verse. A tick and
        // one line each are kept from run to run, so each is tapped again if it was already on.
        let tick = first(app, "every-work-read-")
        tick.tap()
        let someRead = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*· [1-9][0-9]* read")).firstMatch
        if !someRead.waitForExistence(timeout: 5) { tick.tap() }
        answers(app, someRead, "marked read")
        app.buttons["every-work-lines"].tap()
        let line = first(app, "every-work-line-")
        if !line.waitForExistence(timeout: 5) { app.buttons["every-work-lines"].tap() }
        answers(app, line, "one line for each work")
        line.tap()
        answers(app, first(app, "every-work-more-"), "a line opens its card")
        app.buttons["every-work-next"].tap()
        answers(app, app.staticTexts["Romans 8:29"], "stepped to 8:29")
        shot("landscape: Every work on 8:29")

        // Turned, with the stack showing: the other layout is made then.
        turn(app, to: .portrait)
        answers(app, app.buttons["every-work-previous"], "turned to portrait")
        app.buttons["every-work-previous"].tap()
        answers(app, app.staticTexts["Romans 8:28"], "back to 8:28 in portrait")
        shot("portrait")

        // The pad beside the chapter: the Bible, Every work narrow in the middle, the pad.
        turn(app, to: .landscapeLeft)
        OrdinaryHandwriting.open(app)
        // The ordinary box's Done stands for it (its pens are the toolbar's, not the head's Pen,
        // until Page only: DrawingSheet's usesPalette).
        let pen = app.buttons["saveAndClose"]
        XCTAssertTrue(pen.waitForExistence(timeout: 10), "the ordinary note's drawing box")
        answers(app, app.buttons["every-work-next"], "Every work beside the pad")
        let narrowMore = first(app, "every-work-more-")
        if narrowMore.waitForExistence(timeout: 5) {
            narrowMore.tap()
            answers(app, app.buttons["Show less"].firstMatch, "a card open beside the pad")
        } else {
            let narrowLine = first(app, "every-work-line-")
            answers(app, narrowLine, "a line beside the pad")
            narrowLine.tap()
            answers(app, first(app, "every-work-more-"), "a line opens its card beside the pad")
        }
        app.buttons["every-work-next"].tap()
        answers(app, app.buttons["every-work-previous"], "stepping beside the pad")
        answers(app, pen, "the pad still answers")
        shot("landscape: Bible, Every work, the pad")
        turn(app, to: .portrait)
        answers(app, pen, "turned with the pad open")
        app.terminate()
        #endif
    }

    /// Your works (lane Commentary order): two works ticked in the sheet, the second moved to the
    /// top, come first in Every work in that order, and Your works shows only them. The test takes
    /// them out again and goes back to All works (kept settings are put back).
    func testYourWorksComeFirstAndShowAlone() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_EVERY_WORK_REGRESSION") else {
            throw ReleaseGate.skip("Prepare an isolated simulator; set TEST_RUNNER_WOL_EVERY_WORK_REGRESSION=1")
        }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments = ["-besideOpen", "YES", "-besideColumns", "(\"every-work\")", "-besideFollow", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        turn(app, to: .landscapeLeft)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        go(app, to: "Romans 8:28")
        answers(app, app.staticTexts["Romans 8:28"], "the verse beside the text", timeout: 30)
        let every = app.buttons["every-work-every"]
        answers(app, every, "the column's views")
        every.tap()
        let order = app.buttons["every-work-order"]
        if !order.waitForExistence(timeout: 5) { every.tap() }  // the first touch after launch can be dropped
        answers(app, order, "Every work's order menu")

        // Two works with something on the verse: the first two cards.
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'every-work-card-' OR identifier BEGINSWITH 'every-work-line-'"))
        answers(app, cards.firstMatch, "the cards")
        let ids = (0..<2).map { i -> String in
            let id = cards.element(boundBy: i).identifier
            return String(id.dropFirst(id.hasPrefix("every-work-card-") ? "every-work-card-".count : "every-work-line-".count))
        }
        let (firstID, secondID) = (ids[0], ids[1])

        // The sheet: tick both, move the second to the top.
        order.tap()
        let choose = app.buttons["Choose Your Works…"]
        if !choose.waitForExistence(timeout: 5) { order.tap() }
        answers(app, choose, "Choose Your Works… in the order menu")
        choose.tap()
        let sheet = app.descendants(matching: .any)["commentary-order-sheet"]
        answers(app, sheet, "the Your works sheet")
        func tick(_ id: String) {
            let button = app.buttons["commentary-order-tick-\(id)"]
            answers(app, button, "\(id) in the sheet")
            var swipes = 0
            while !button.isHittable && swipes < 12 { app.swipeUp(); swipes += 1 }
            button.tap()
        }
        tick(firstID)
        tick(secondID)
        let top = app.buttons["commentary-order-top-\(secondID)"]
        answers(app, top, "Move to the top on the second work")
        if !top.isHittable { app.swipeDown(); app.swipeDown() }
        top.tap()
        XCTAssertTrue(app.buttons["commentary-order-top-\(firstID)"].waitForExistence(timeout: 5), "the first work moved down")
        shot("Your works sheet")
        app.buttons["commentary-order-done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the sheet closed")

        // Every work in Your order: the second work's card first.
        answers(app, cards.firstMatch, "the cards in your order")
        XCTAssertTrue(cards.firstMatch.identifier.hasSuffix(secondID), "Your order puts the work moved to the top first, not \(cards.firstMatch.identifier)")
        shot("Every work in your order")

        // Your works alone, then All works again.
        let yours = app.buttons["every-work-yours"]
        if yours.waitForExistence(timeout: 3) {
            yours.tap()
        } else {
            order.tap()
            answers(app, app.buttons["Your works"], "Your works in the narrow menu")
            app.buttons["Your works"].tap()
        }
        let deadline = Date().addingTimeInterval(5)
        while cards.count > 2 && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertEqual(cards.count, 2, "Your works shows only the two")
        shot("Your works alone")

        // Put it back: no works, All works.
        order.tap()
        answers(app, choose, "Choose Your Works… again")
        choose.tap()
        answers(app, sheet, "the sheet again")
        tick(secondID)
        tick(firstID)
        app.buttons["commentary-order-done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        if app.buttons["every-work-all"].waitForExistence(timeout: 3) { app.buttons["every-work-all"].tap() }
        answers(app, order, "the stack still answers")
        app.terminate()
        #endif
    }
}
