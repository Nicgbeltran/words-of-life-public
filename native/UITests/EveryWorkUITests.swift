import XCTest

/// Every work on a verse and At a glance (decision 90) in a Release build with the iPad's 1 MB main stack
/// (docs/ipad-reliability.md): beside the text in landscape, turned to portrait, and in the middle
/// of the Bible, commentary and writing pad, where its column is narrow. After each step it asks a
/// real control for an answer: a running process doesn't prove the app responds. Run against an
/// isolated simulator with the reference library (and differ.sqlite3) in Documents/Reference and
/// NASB95 in Documents/Import, sync off: set TEST_RUNNER_WOL_EVERY_WORK_REGRESSION=1.
final class EveryWorkUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        letKeyboardPromptPass()
    }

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
            XCTAssertTrue(app.showEveryWorkMode("glance"), "the column's views")
            if !tiles.waitForExistence(timeout: 5) { app.showEveryWorkMode("glance") }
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
        // Narrow beside the pad, the modes are still all reachable: the row, or the one menu named
        // for the mode showing (lane Everything beside); Everything opens and comes back.
        XCTAssertTrue(app.showEveryWorkMode("everything"), "Everything from the narrow head")
        answers(app, app.descendants(matching: .any)["every-work-everything-list"], "Everything beside the pad")
        XCTAssertTrue(app.showEveryWorkMode("every"), "Every source again from the narrow head")
        answers(app, app.buttons["every-work-next"], "Every source beside the pad again")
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
        XCTAssertTrue(app.showEveryWorkMode("every"), "the column's views")
        let order = app.buttons["every-work-order"]
        if !order.waitForExistence(timeout: 5) { app.showEveryWorkMode("every") }  // the first touch after launch can be dropped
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
        let choose = app.buttons["Templates…"]
        if !choose.waitForExistence(timeout: 5) { order.tap() }
        answers(app, choose, "Templates… in the order menu")
        choose.tap()
        let sheet = app.descendants(matching: .any)["commentary-order-sheet"]
        answers(app, sheet, "the Templates sheet")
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
        shot("Templates sheet")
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
        answers(app, choose, "Templates… again")
        choose.tap()
        answers(app, sheet, "the sheet again")

        // A second template (lane Commentary templates): made from the sheet's menu as a copy, named,
        // shown; then removed, Your order showing again.
        let menu = app.buttons["commentary-template-menu"]
        answers(app, menu, "the sheet's template menu")
        menu.tap()
        let new = app.buttons["commentary-template-new"]
        if !new.waitForExistence(timeout: 5) { menu.tap() }
        answers(app, new, "New Template…")
        new.tap()
        let field = app.textFields["commentary-template-name"]
        if !field.waitForExistence(timeout: 4) && new.exists && new.isHittable { new.tap() }
        answers(app, field, "the name field")
        field.tap()
        field.typeText("Gospels")
        app.buttons["commentary-template-name-done"].tap()
        answers(app, app.navigationBars["Gospels"], "the sheet titled with the new template")
        XCTAssertTrue(app.buttons["commentary-order-top-\(firstID)"].waitForExistence(timeout: 5), "the copy keeps Your order's works")
        shot("A second template")
        menu.tap()
        let remove = app.buttons["commentary-template-remove"]
        if !remove.waitForExistence(timeout: 5) { menu.tap() }
        answers(app, remove, "Remove Template")
        remove.tap()
        // A menu item tapped as the menu opens can be dropped (gate, 2026-12-07): once more if so.
        if !app.navigationBars["Your order"].waitForExistence(timeout: 4) && remove.exists && remove.isHittable { remove.tap() }
        answers(app, app.navigationBars["Your order"], "Your order showing again")
        tick(secondID)
        tick(firstID)
        app.buttons["commentary-order-done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5))
        if app.buttons["every-work-all"].waitForExistence(timeout: 3) { app.buttons["every-work-all"].tap() }
        answers(app, order, "the stack still answers")
        app.terminate()
        #endif
    }

    /// A drag in Every source (lane Commentary templates): in one line each, the second work held and
    /// dragged onto the first lands above it, the Order becomes the template's, and it holds after a
    /// relaunch. One move: the rest keep their places. Named to run after the tests that need the
    /// column a fresh install brings into the tiles on its first launch (ColumnTabs'
    /// bringColumnIntoTilesOnce); it puts the cards back when it's done.
    func testWorkDraggedInEverySourceKeepsItsPlace() throws {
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
        XCTAssertTrue(app.showEveryWorkMode("every"), "the column's views")
        let toggle = app.buttons["every-work-lines"]
        if !toggle.waitForExistence(timeout: 5) { app.showEveryWorkMode("every") }
        answers(app, toggle, "one line each")
        let lineQuery = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'every-work-line-'"))
        if !lineQuery.firstMatch.waitForExistence(timeout: 3) { toggle.tap() }
        answers(app, lineQuery.firstMatch, "the works one line each")
        func order() -> [String] {
            (0..<min(lineQuery.count, 4)).map { String(lineQuery.element(boundBy: $0).identifier.dropFirst("every-work-line-".count)) }
        }
        let before = order()
        XCTAssertGreaterThanOrEqual(before.count, 3, "three works on the verse")
        // Held until it lifts, moved slowly and held over the target so the drop lands. Under a busy
        // gate the simulator lifted nothing in a 1-second hold (the recording, 2026-12-07): the list
        // settles first, the hold is longer, and it tries again while nothing moved.
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        func drag() {
            lineQuery.element(boundBy: 1).press(forDuration: 2.0, thenDragTo: lineQuery.element(boundBy: 0),
                                                withVelocity: .slow, thenHoldForDuration: 1.0)
            let deadline = Date().addingTimeInterval(5)
            while order().first != before[1] && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        }
        for _ in 0..<3 where order() == before { drag() }
        XCTAssertEqual(order(), [before[1], before[0]] + before.dropFirst(2), "the second work above the first, the rest in place")
        shot("A work dragged to the top")

        app.terminate()
        app.launch()
        turn(app, to: .landscapeLeft)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        go(app, to: "Romans 8:28")
        answers(app, app.staticTexts["Romans 8:28"], "the verse after a relaunch", timeout: 30)
        XCTAssertTrue(app.showEveryWorkMode("every"))
        answers(app, lineQuery.firstMatch, "the works one line each after a relaunch", timeout: 30)
        XCTAssertEqual(order().first, before[1], "his order holds after a relaunch")
        // The cards again, as the other tests find them.
        if app.buttons["every-work-lines"].waitForExistence(timeout: 3) { app.buttons["every-work-lines"].tap() }
        app.terminate()
        #endif
    }

    /// Everything beside the text (lane Everything beside): from a commentary tab, the Everything
    /// chip turns the tab into the whole library on the verse; Chapter is one tap; an At a glance
    /// card's All N opens that kind whole in Everything; One work goes back to the commentary.
    func testEverythingFromACommentaryTab() throws {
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
        // A commentary beside the text, following the reading. The mode and the scope are never
        // given as arguments: the test changes both (an argument would pin them for the run).
        app.launchArguments = ["-besideOpen", "YES", "-besideColumns", "(\"matthew-henry\")", "-besideFollow", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        turn(app, to: .landscapeLeft)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        go(app, to: "Romans 8:28")

        // The chip (or, in a narrow head, the Show menu's line) turns the tab into Everything.
        XCTAssertTrue(app.showFromCommentaryTab("everything", timeout: 30), "Everything in the commentary tab's head")
        let list = app.descendants(matching: .any)["every-work-everything-list"]
        if !list.waitForExistence(timeout: 5) { app.showFromCommentaryTab("everything", timeout: 3) }  // a dropped first touch
        answers(app, list, "Everything's list in the tab's place")
        let scope = app.descendants(matching: .any)["everything.scope"]
        answers(app, scope, "Verses, Chapter and Book at its top")
        let whole = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'the whole library'")).firstMatch
        answers(app, whole, "the line under the verse says what Everything lists")
        XCTAssertFalse(app.buttons["every-work-order"].exists, "the cards' order isn't Everything's")
        XCTAssertFalse(app.buttons["every-work-lines"].exists, "one line each isn't Everything's")
        // Gathered: the count names its works, and a kind's heading shows.
        let counted = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "the whole library · [0-9]+ works?")).firstMatch
        answers(app, counted, "the library gathered for the verse", timeout: 30)
        shot("Everything on Romans 8:28")

        // One tap to the chapter, and back to the verse.
        scope.buttons["Chapter"].tap()
        let spread = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'spread.work' OR identifier == 'spread.bar'")).firstMatch
        if !spread.waitForExistence(timeout: 10) { scope.buttons["Chapter"].tap() }
        answers(app, spread, "where the library cites the chapter", timeout: 20)
        shot("Everything on Romans 8")
        scope.buttons["Verses"].tap()
        answers(app, counted, "back to the verse", timeout: 20)

        // At a glance says it lists the first of each kind; a card's All N opens that kind whole.
        XCTAssertTrue(app.showEveryWorkMode("glance"), "At a glance from Everything")
        answers(app, app.buttons["glance-tile-words"], "At a glance's tiles")
        XCTAssertTrue(app.staticTexts["the first of each kind"].waitForExistence(timeout: 5), "At a glance's line under the verse")
        let all = first(app, "glance-all-")
        answers(app, all, "an All N under a card with more than its lines", timeout: 30)
        all.tap()
        if !list.waitForExistence(timeout: 5) { all.tap() }
        answers(app, list, "All N opens Everything")
        answers(app, counted, "on the same verse, gathered once")
        shot("All N: a kind whole in Everything")

        // Every source keeps its own line and controls.
        XCTAssertTrue(app.showEveryWorkMode("every"), "Every source from Everything")
        answers(app, app.buttons["every-work-order"], "Every source's order menu")
        let commentaries = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[0-9]+ commentar(y|ies) · [0-9]+ read")).firstMatch
        answers(app, commentaries, "Every source's line names commentaries")

        // One work: the commentary back in the tab's place, its head offering Everything again.
        let one = app.buttons["every-work-one"]
        if one.exists {
            one.tap()
        } else {
            app.descendants(matching: .any)["every-work-mode"].firstMatch.tap()
            answers(app, app.buttons["every-work-menu-one"], "One work in the head's menu")
            app.buttons["every-work-menu-one"].tap()
        }
        let back = NSPredicate(format: "identifier == 'column-everything' OR identifier == 'column-show'")
        answers(app, app.descendants(matching: .any).matching(back).firstMatch, "the commentary's head again")

        // Narrow, beside the drawing pad: every one of Every source, Verse by verse and Everything is
        // still in reach, as a chip that can be touched or a line of the head's Show menu.
        OrdinaryHandwriting.open(app)
        answers(app, app.descendants(matching: .any).matching(back).firstMatch, "the commentary's head beside the pad")
        // Each of the three is a chip that can be touched or a line of Show's menu (which holds
        // Everything alone while the other two still fit as chips).
        let showMenu = app.descendants(matching: .any)["column-show"].firstMatch
        if showMenu.exists {
            XCTAssertGreaterThanOrEqual(showMenu.frame.width, 44, "Show is a 44-point target")
            XCTAssertGreaterThanOrEqual(showMenu.frame.height, 44, "Show is a 44-point target")
        }
        let chips = ["every-work", "verse-by-verse", "everything"].filter { app.buttons["column-\($0)"].exists }
        for what in chips {
            XCTAssertTrue(app.buttons["column-\(what)"].isHittable, "the \(what) chip beside the pad")
        }
        let inMenu = ["every-work", "verse-by-verse", "everything"].filter { !chips.contains($0) }
        if !inMenu.isEmpty {
            XCTAssertTrue(showMenu.exists, "\(inMenu) neither a chip nor in Show")
            showMenu.tap()
            if !app.buttons["column-show-\(inMenu[0])"].waitForExistence(timeout: 3) { showMenu.tap() }
            for what in inMenu {
                answers(app, app.buttons["column-show-\(what)"], "\(what) in the Show menu", timeout: 3)
            }
        }
        shot("beside the pad: the commentary head, chips \(chips), Show \(inMenu)")
        if inMenu.contains("everything") { app.buttons["column-show-everything"].tap() } else { app.buttons["column-everything"].tap() }
        answers(app, list, "Everything from the narrow head")
        app.terminate()
        #endif
    }

    /// The study column (Notes › Commentary in Every source) has At a glance and Every source only:
    /// Everything is Notes › Context's, one tab over. A card's All N there opens Context's Everything
    /// with the group open, not folded shut (the branch review's P1).
    func testTheStudyColumnsAllNOpensContextsEverything() throws {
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
        // Pinned for the run (the test changes none of them): nothing beside the text, Notes'
        // Commentary tab in Every work, At a glance. A saved "everything" there would read as Every
        // source (EveryWork.Mode.read), so the head never offers it either way.
        app.launchArguments = ["-besideOpen", "NO", "-commentaryEveryWork", "YES", "-verseColumnModeTab", "glance",
                               "-studyColumnTab", "commentary", "-studyColumnTab.crossrefsFirst", "YES"]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        turn(app, to: .landscapeLeft)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        go(app, to: "Romans 8:28")
        let tab = app.buttons["strip-commentary"]
        if !tab.waitForExistence(timeout: 10) { app.typeKey("n", modifierFlags: [.command, .option]) }  // Notes ⌥⌘N
        answers(app, tab, "Notes' Commentary tab", timeout: 20)
        // Every source on this verse may be open beside the text too (tiles an earlier test left):
        // everything below is looked for in Notes' own, the head under Notes' Commentary tab, and
        // in its width.
        let heads = app.descendants(matching: .any).matching(identifier: "every-work-head")
        func notesHead() -> XCUIElement? {
            heads.allElementsBoundByIndex.first { h in
                let f = h.frame, t = tab.frame
                return f.minX <= t.midX && t.midX <= f.maxX && f.minY > t.minY
            }
        }
        var head = notesHead()
        if head == nil { tab.tap(); _ = heads.firstMatch.waitForExistence(timeout: 10); head = notesHead() }
        let notes = try XCTUnwrap(head, "Every source on this verse in Notes' Commentary tab")
        func inNotes(_ e: XCUIElement) -> Bool { e.frame.midX >= notes.frame.minX && e.frame.midX <= notes.frame.maxX }
        func inNotes(_ query: XCUIElementQuery) -> [XCUIElement] { query.allElementsBoundByIndex.filter(inNotes) }

        // Its modes: At a glance and Every source, never Everything.
        let modeQuery = NSPredicate(format: "identifier IN %@", ["every-work-glance", "every-work-mode"])
        let deadline = Date().addingTimeInterval(10)
        while notes.descendants(matching: .any).matching(modeQuery).count == 0 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertGreaterThan(notes.descendants(matching: .any).matching(modeQuery).count, 0, "the study column's modes")
        XCTAssertFalse(notes.buttons["every-work-everything"].exists, "no Everything mode in the study column")
        let menu = notes.descendants(matching: .any)["every-work-mode"].firstMatch
        if menu.exists {
            menu.tap()
            let glance = app.buttons["every-work-menu-glance"]
            if !glance.waitForExistence(timeout: 3) { menu.tap() }
            answers(app, glance, "the study column's mode menu", timeout: 3)
            XCTAssertFalse(app.buttons["every-work-menu-everything"].exists, "no Everything in the study column's menu")
            // Closed by choosing the mode showing (Escape leaves an iPad menu open over the cards).
            glance.tap()
            XCTAssertTrue(glance.waitForNonExistence(timeout: 3), "the mode menu closed")
        } else {
            notes.buttons["every-work-glance"].tap()
        }
        shot("the study column: At a glance, no Everything")

        // All N: Context's Everything, open on the verse, and not a second list in Notes.
        let allQuery = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'glance-all-'"))
        let allEnd = Date().addingTimeInterval(30)
        while inNotes(allQuery).isEmpty && Date() < allEnd { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        let all = try XCTUnwrap(inNotes(allQuery).first, "an All N under a card with more than its lines, in Notes")
        let notesX = (notes.frame.minX, notes.frame.maxX)
        all.tap()
        let scopes = app.descendants(matching: .any).matching(identifier: "everything.scope")
        func scopeInNotes() -> Bool { scopes.allElementsBoundByIndex.contains { $0.frame.midX >= notesX.0 && $0.frame.midX <= notesX.1 } }
        var end = Date().addingTimeInterval(5)
        while !scopeInNotes() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        if !scopeInNotes(), all.exists { all.tap() }
        end = Date().addingTimeInterval(10)
        while !scopeInNotes() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertTrue(scopeInNotes(), "All N opens Notes › Context's Everything, open")
        XCTAssertEqual(app.state, .runningForeground)
        let lists = app.descendants(matching: .any).matching(identifier: "every-work-everything-list").allElementsBoundByIndex
        XCTAssertFalse(lists.contains { $0.frame.midX >= notesX.0 && $0.frame.midX <= notesX.1 }, "no Everything list in Notes' Commentary tab")
        shot("the study column's All N: Context's Everything")
        app.terminate()
        #endif
    }
}
