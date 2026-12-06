import XCTest

/// The Greek sentence of a tapped word (decision 108). In the card: "conformed" in 1 Peter 1:14 opens
/// its card, the sentence opens to 1 Peter 1:14–16 with συσχηματιζόμενοι lit, and a word of the
/// sentence tapped takes the card to the English word rendering it. With the column beside the text
/// open: a tap shows the word at the column's top, no card over the text, the line under it drags
/// it taller, the arrows and a turn of the iPad leave it answering, and its close puts it away. And
/// the card's Show beside the text opens the column with the word there.
/// Run on a scratch store with Scripture (TEST_RUNNER_WOL_QA_STORE) and the reference files with
/// nasb_align.sqlite3, linguistics.sqlite3 and a commentary (TEST_RUNNER_WOL_REFERENCE_DIR, or the
/// simulator's own). Screenshots of each step are attached.
final class GreekSentenceUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("reader-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_READER_TARGETS"] = targets.path
        app.launchEnvironment["WOL_READER_WORDS"] = "14:conformed,14:ignorance"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "1 Peter 1"
        app.launchEnvironment["WOL_DEMO"] = "wait"
        app.launchArguments += ["-fontSize", "20", "-besideBelow", "NO", "-wordsBeside", "YES"]
    }

    override func tearDown() {
        app?.terminate()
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

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    /// Where a named word is now, in the window, measured from the real layout (ChapterText's debug
    /// targets, written after every reflow and scroll).
    private func place(of name: String) throws -> CGPoint {
        for _ in 0..<60 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2 { return CGPoint(x: xy[0], y: xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("No reader touch target \(name)")
        throw NSError(domain: "GreekSentenceUITests", code: 1)
    }

    /// A named word brought into view: verse 14 is below the fold at this size, so the chapter is
    /// dragged slowly (no fling) until the word stands in the upper part of the window, where the
    /// text shows whether the column is beside it or below.
    private func target(_ name: String) throws -> XCUICoordinate {
        let window = app.windows.firstMatch.frame
        let band = (window.minY + 180)...(window.minY + window.height * 0.42)
        var last: CGFloat?
        for _ in 0..<14 {
            let xy = try place(of: name)
            if band.contains(xy.y) { return point(xy.x, xy.y) }
            // At the end of its scroll the chapter can't bring the word higher: with the margins on (lane
            // side-margins) the text keeps its measure beside the Words column, so 1 Peter 1 is shorter and
            // verse 14 stopped 3 points under the band (release gate, 2026-12-02). In the window's upper half
            // it's in view, above where a column below the text would stand.
            if let last, abs(last - xy.y) < 1, xy.y > band.lowerBound, xy.y < window.minY + window.height * 0.5 {
                return point(xy.x, xy.y)
            }
            last = xy.y
            let x = xy.x  // on the text's column, wherever the sidebar and the column stand
            let from = window.minY + window.height * 0.38, to = window.minY + window.height * 0.24
            let up = xy.y > band.upperBound
            point(x, up ? from : to).press(forDuration: 0.05, thenDragTo: point(x, up ? to : from), withVelocity: .slow,
                                           thenHoldForDuration: 0.2)
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTFail("\(name) never came into view")
        throw NSError(domain: "GreekSentenceUITests", code: 2)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }
    private var card: XCUIElement { element("wordCard") }
    private var beside: XCUIElement { element("wordBeside") }

    private func word(is label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'wordCard.word' AND label == %@", label)).firstMatch
    }

    /// Taps a word until what it opens shows (the simulator can drop the first touch after launch).
    private func tap(_ name: String, until shown: XCUIElement) throws {
        let at = try target(name)
        for _ in 0..<3 {
            at.tap()
            if shown.waitForExistence(timeout: 4) { return }
        }
    }

    /// The card's sentence open, whatever an earlier run left it.
    private func openSentence() {
        let toggle = app.buttons["wordCard.sentenceToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the card has no Greek sentence")
        if (toggle.value as? String) != "open" { toggle.tap() }
        XCTAssertTrue(element("wordCard.sentence").waitForExistence(timeout: 5), "the sentence didn't open")
    }

    func testTheCardShowsTheWholeSentenceAndAWordOfItTakesTheCardToItsEnglish() throws {
        app.launchArguments += ["-besideOpen", "NO"]
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        try tap("word-14-conformed", until: card)
        XCTAssertTrue(word(is: "conformed").exists, "no card for conformed")
        XCTAssertTrue(app.staticTexts["wordCard.original"].label.hasPrefix("συσχηματιζ"), app.staticTexts["wordCard.original"].label)
        XCTAssertTrue(app.staticTexts["wordCard.form"].exists, "the card doesn't say the word's form")
        openSentence()
        XCTAssertEqual(app.staticTexts["wordCard.sentenceLabel"].label, "1 Peter 1:14–16", "the sentence isn't the one running over three verses")
        let lit = element("wordCard.sentence.14.5")
        XCTAssertTrue(lit.exists, "συσχηματιζόμενοι isn't in its sentence")
        XCTAssertEqual(lit.value as? String, "this word")
        XCTAssertTrue(element("wordCard.sentence.16.2").exists, "the sentence stops before verse 16")
        XCTAssertFalse(element("wordCard.sentence.13.19").exists, "the sentence takes in verse 13's")
        shot("conformed: its card with the Greek sentence")

        // ἀγνοίᾳ: the card goes to "ignorance", lit in the text.
        element("wordCard.sentence.14.10").tap()
        XCTAssertTrue(word(is: "ignorance").waitForExistence(timeout: 5), "a word of the sentence didn't take the card to its English")
        XCTAssertEqual(element("wordCard.sentence.14.10").value as? String, "this word")
        shot("ἀγνοίᾳ tapped: ignorance")
        // The card answers after it: still a control to query.
        XCTAssertTrue(app.buttons["wordCard.next"].waitForExistence(timeout: 3))
    }

    /// Lane Every tab, choice 5: on the iPad the word beside the text is a tab of its own, which
    /// follows each tap (Show in a Tab), the card put away.
    func testShowInATabOpensTheWordsTabWhichFollowsEachTap() throws {
        app.launchArguments += ["-besideOpen", "NO", "-wordsBeside", "YES"]
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30))
        try tap("word-14-ignorance", until: card)
        XCTAssertTrue(word(is: "ignorance").exists)
        let button = app.buttons["wordCard.beside"]
        XCTAssertTrue(button.exists, "the card has no Show in a Tab")
        button.tap()
        XCTAssertTrue(beside.waitForExistence(timeout: 10), "the word didn't go to its tab")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "the card stayed over the text")
        XCTAssertTrue(element("tab.page:word").exists, "no Word tab")
        XCTAssertTrue(word(is: "ignorance").exists)
        shot("ignorance in the Word tab")

        // Another word tapped: the tab follows it, no card over the text.
        try tap("word-14-conformed", until: element("wordCard.sentence.14.5"))
        XCTAssertTrue(word(is: "conformed").waitForExistence(timeout: 5), "the Word tab didn't follow the tap")
        XCTAssertFalse(card.exists, "a card opened over the text too")
        XCTAssertEqual(app.staticTexts["wordCard.sentenceLabel"].label, "1 Peter 1:14–16")
        // The arrows step on in the tab; a word of the sentence goes to its English.
        app.buttons["wordCard.next"].tap()
        XCTAssertTrue(word(is: "to").waitForExistence(timeout: 5), "→ didn't step to the next word")
        element("wordCard.sentence.14.10").tap()
        XCTAssertTrue(word(is: "ignorance").waitForExistence(timeout: 5), "a word of the sentence didn't go to its English in the tab")

        // Turned and back, it still answers.
        if XCUIDevice.shared.turn(app, to: .landscapeLeft) {
            XCTAssertTrue(beside.waitForExistence(timeout: 5), "the word went when the iPad turned")
            XCTAssertTrue(app.buttons["wordCard.previous"].waitForExistence(timeout: 5))
            shot("landscape")
            XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait))
        }
        // Its tab's × closes it: a tap shows the card again.
        XCTAssertTrue(app.buttons["wordBeside.close"].waitForExistence(timeout: 5))
        app.buttons["wordBeside.close"].tap()
        XCTAssertTrue(beside.waitForNonExistence(timeout: 5), "the close didn't put the word away")
        shot("closed")
    }
}
