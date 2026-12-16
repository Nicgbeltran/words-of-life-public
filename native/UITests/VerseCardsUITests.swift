import XCTest

/// Maps on the iPad (lane 3, docs/written-on-the-page.md › Pages with a lot on them): verses from
/// three books added to a handwritten page on Romans 8 ask once for a title ("This is becoming a
/// map"); More › Turn Pasted Verses into Cards makes them cards; a card folded by touch stays folded
/// after Save and close and reopening; and the reader's margin then shows "↗ Map" beside Romans
/// 8:28, which a tap opens. The page is read from WOL_DRAWING_DUMP; a control is queried after each
/// step (docs/ipad-reliability.md).
///
/// Run on a fresh simulator whose app has NASB95 in Documents/Import, with
/// TEST_RUNNER_WOL_QA_STORE pointing at a new empty folder (docs/lanes/lane3-maps.md has the commands).
final class VerseCardsUITests: XCTestCase {
    var dump: URL!

    override func setUp() {
        super.setUp()
        letKeyboardPromptPass()
        XCUIDevice.shared.orientation = .landscapeLeft
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func texts() -> [[String: Any]] { json()["texts"] as? [[String: Any]] ?? [] }
    func cards() -> [Bool] { texts().map { $0["card"] as? Bool ?? false } }
    func folded() -> [Bool] { texts().map { $0["folded"] as? Bool ?? false } }

    func wait(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — texts now \(texts())")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// The box answers: a real control, queried after a risky step (a hung app still "runs").
    func alive(_ app: XCUIApplication, _ step: String) {
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 8), "the box stopped answering after \(step)")
    }

    func testVerseCardsFoldAndTheMapTab() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        dump = URL(fileURLWithPath: store).appending(path: "cards-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchEnvironment["WOL_PENCIL_ONLY"] = "1"
        // The note is on Romans 8:1: Titus makes two books, Acts the third (a map), Romans 8:28 a verse here.
        app.launchEnvironment["WOL_VERSE_CARDS_ADD"] = "Titus 3:12|Acts 17:26|Romans 8:28"
        app.launchArguments += ["-unsavedNote:" + store, ""]
        // The writing margin on, as he has it (lane B): in the simulator a finger writes in the
        // margin's empty lane over the glosses, and a tap on the map's tab still opens it.
        app.launch()

        // 1. The three verses on the page, as Add to note puts them; the map is offered a title once.
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 120), "no drawing box")
        wait("three verses added", timeout: 30) { texts().count == 3 }
        XCTAssertEqual(cards(), [false, false, false], "pasted verses are plain boxes until he turns them")
        let offer = app.buttons["map.title"]
        XCTAssertTrue(offer.waitForExistence(timeout: 10), "no “This is becoming a map” offer")
        shot("map offered")
        offer.tap()
        let field = app.textFields["map.titleField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Why does God bring certain people")
        app.buttons["map.setTitle"].tap()
        XCTAssertTrue(app.buttons["map.setTitle"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["map.title"].exists, "asked once")
        alive(app, "the title")

        // 2. More › Turn Pasted Verses into Cards (on the wide row, its own menu: the wide ⋯ doesn't repeat it).
        let more = app.buttons["drawingMore"]  // the toolbar's ⋯ (its label no longer starts "Paper:", lane ni-ink)
        let wideMenu = app.buttons["drawing.verseCardsMenu"]
        if wideMenu.exists { wideMenu.tap() } else { XCTAssertTrue(more.waitForExistence(timeout: 5)); more.tap() }
        let turn = app.buttons["drawing.verseCards"]
        XCTAssertTrue(turn.waitForExistence(timeout: 5), "no Turn Pasted Verses into Cards")
        turn.tap()
        wait("cards") { cards() == [true, true, true] }
        let strokesBefore = (json()["strokes"] as? [Any])?.count ?? -1
        alive(app, "turning into cards")
        shot("cards")

        // 3. Titus's card folded by a finger on its fold (the label row's end).
        let card = app.otherElements["verseCard.Titus 3:12"]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the card isn't there to touch")
        XCTAssertEqual(card.value as? String, "open")
        card.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0)).withOffset(CGVector(dx: -22, dy: 22)).tap()
        wait("folded") { folded().first == true }
        XCTAssertEqual(folded(), [true, false, false])
        XCTAssertEqual((json()["strokes"] as? [Any])?.count ?? -1, strokesBefore, "no stroke changed")
        alive(app, "folding")
        shot("folded")

        // 4. Save and close, open the drawing again: still folded.
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 10))
        let edit = app.buttons["Edit drawing"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "no Edit drawing on the saved note")
        try? FileManager.default.removeItem(at: dump)
        edit.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 10))
        wait("reopened folded") { folded() == [true, false, false] && cards() == [true, true, true] }
        XCTAssertEqual(app.otherElements["verseCard.Titus 3:12"].value as? String, "folded")
        shot("reopened")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 10))

        // 5. The reader's margin: "↗ Map" beside Romans 8:28, named after the map; a tap opens the note.
        // The note closed first, so the tab is what opens it again.
        let close = app.buttons["Close note"]
        if close.waitForExistence(timeout: 5) { close.tap() }
        XCTAssertTrue(app.buttons["Edit drawing"].firstMatch.waitForNonExistence(timeout: 5), "the note is still open")
        // Not the note's own gloss at 8:1 ("Your notes, Why does God…"): the map's, at 8:28, on screen.
        let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '↗ Map' AND label CONTAINS 'Why does God bring certain people'")).firstMatch
        var tries = 0
        while !(tab.exists && tab.isHittable), tries < 14 {
            // Down the chapter (the reader's at the left; the note's column at the right).
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35)))
            tries += 1
        }
        XCTAssertTrue(tab.waitForExistence(timeout: 5) && tab.isHittable, "no map tab in the margin beside Romans 8:28")
        shot("map tab")
        tab.tap()
        XCTAssertTrue(app.buttons["Edit drawing"].firstMatch.waitForExistence(timeout: 10), "the map's note didn't open")
        shot("map opened")
    }

    /// The same in a Release build with the 1 MB main stack (docs/ipad-reliability.md), where the
    /// debug hooks aren't: on a study seeded with the map the Debug test made (its Study.store,
    /// Library.sqlite and .Study_SUPPORT copied into the app's own Native folder; lane3-maps.md).
    /// The margin's tab opens the note, the box opens on its cards, a fold turns and turns back,
    /// the iPad turns with the box open, and the fold is kept through Save and close. Opt-in:
    /// TEST_RUNNER_WOL_VERSE_CARDS_RELEASE=1.
    func testReleaseCardsOnASeededMap() throws {
        guard ProcessInfo.processInfo.environment["WOL_VERSE_CARDS_RELEASE"] == "1" else {
            throw XCTSkip("Seed the simulator's study with a map; set TEST_RUNNER_WOL_VERSE_CARDS_RELEASE=1")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // As after Apple Pencil has touched the box: a finger's tap is a tap, not ink.
        app.launchEnvironment["WOL_PENCIL_ONLY"] = "1"
        // Romans 8 in the reader ({"book":"Romans","chapter":8}), the commentary column closed.
        app.launchArguments = ["-location", "<7b22626f6f6b223a22526f6d616e73222c2263686170746572223a387d>", "-besideOpen", "NO"]
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        let tab = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '↗ Map'")).firstMatch
        var tries = 0
        while !(tab.exists && tab.isHittable), tries < 14 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35)))
            tries += 1
        }
        XCTAssertTrue(tab.waitForExistence(timeout: 30) && tab.isHittable, "no map tab beside Romans 8:28")
        tab.tap()
        let edit = app.buttons["Edit drawing"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10), "the map's note didn't open")
        edit.tap()
        alive(app, "opening the map's page")
        let card = app.otherElements["verseCard.Titus 3:12"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card on the page")
        XCTAssertEqual(card.value as? String, "folded", "the seeded fold")
        // A tap on the fold, then the card's value until it changes (the first touch after a
        // launch can be dropped: tapped once more if nothing changed).
        func fold(_ element: XCUIElement, to value: String) {
            for _ in 0..<2 {
                element.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0)).withOffset(CGVector(dx: -22, dy: 22)).tap()
                let end = Date().addingTimeInterval(3)
                while Date() < end, element.value as? String != value { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
                if element.value as? String == value { return }
            }
            XCTFail("the fold didn't turn to \(value)")
        }
        fold(card, to: "open")
        alive(app, "opening the card")
        shot("release open")
        // Turned with the box open, and back: the cards are laid out again from the page's width.
        XCUIDevice.shared.orientation = .portrait
        alive(app, "turning to portrait")
        XCTAssertTrue(app.otherElements["verseCard.Titus 3:12"].waitForExistence(timeout: 10))
        shot("release portrait")
        XCUIDevice.shared.orientation = .landscapeLeft
        alive(app, "turning back")
        let again = app.otherElements["verseCard.Titus 3:12"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        fold(again, to: "folded")
        alive(app, "folding")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(edit.waitForExistence(timeout: 10))
        edit.tap()
        alive(app, "reopening")
        XCTAssertTrue(app.otherElements["verseCard.Titus 3:12"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.otherElements["verseCard.Titus 3:12"].value as? String, "folded", "the fold kept")
        shot("release reopened")
        app.buttons["saveAndClose"].tap()
    }
}
