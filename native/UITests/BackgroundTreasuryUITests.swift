import XCTest

/// Decision 110 on the iPad: the cross references by phrase (the commentary tab's band since lane
/// Cross refs in the column; the Notes column's Cross refs tab before) (the Treasury of Scripture Knowledge,
/// Enhanced) and the IVP Bible Background Commentary beside the text, each answering after its
/// controls are used and the iPad turned. It looks at structure only (identifiers, a heading's
/// passage), never the commentary's words. Run on a scratch store with Scripture
/// (TEST_RUNNER_WOL_QA_STORE) and reference files with the TSKe in crossrefs.sqlite3 and IVP in
/// library.sqlite3 (TEST_RUNNER_WOL_REFERENCE_DIR, or the gate's copies in Documents/Reference).
final class BackgroundTreasuryUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        // Where each reference is drawn (a debug hook): a link in selectable text has no frame for XCUITest.
        targets = URL(fileURLWithPath: store).appendingPathComponent("passage-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app.launchEnvironment["WOL_PASSAGE_TARGETS"] = targets.path
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        // No "-crossrefsBy" here: a launch argument holds a setting for the whole run, and this one is switched.
    }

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

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Taps a reference drawn inside `element` (where the app says it drew it), if one shows.
    private func tapReference(in element: XCUIElement) -> Bool {
        let window = app.windows.firstMatch
        for _ in 0..<20 {
            let frame = element.frame, origin = window.frame.origin
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [[Double]]].self, from: data) {
                for (url, all) in points where url.hasPrefix("wol-passage:") {
                    for xy in all where xy.count == 2 && frame.contains(CGPoint(x: origin.x + xy[0], y: origin.y + xy[1])) {
                        window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: xy[0], dy: xy[1])).tap()
                        return true
                    }
                }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return false
    }

    func testTheCrossRefsTabByPhraseAnswersAfterItsControlsAndATurn() throws {
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "select=28,crossrefs"
        app.launch()
        let by = element("crossrefs.by")
        XCTAssertTrue(by.waitForExistence(timeout: 30), "no By phrase / Strongest first (is the TSKe in crossrefs.sqlite3?)")
        let phrase = element("tsk.phrase.0")
        if !phrase.waitForExistence(timeout: 5) { app.buttons["By phrase"].tap() } // a run before may have left Strongest first
        XCTAssertTrue(phrase.waitForExistence(timeout: 10), "no phrase from the Treasury on Romans 8:28")
        shot("Romans 8:28 by phrase")
        // Strongest first lists rows; By phrase brings the Treasury back.
        app.buttons["Strongest first"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'crossref.row.'")).firstMatch
            .waitForExistence(timeout: 8), "Strongest first listed nothing")
        shot("strongest first")
        app.buttons["By phrase"].tap()
        XCTAssertTrue(phrase.waitForExistence(timeout: 8), "By phrase didn't come back")
        // The verses pointing here, all of them.
        let all = element("tsk.pointing.showAll")
        if all.waitForExistence(timeout: 3) {
            all.tap()
            XCTAssertTrue(element("tsk.pointing").waitForExistence(timeout: 5))
        }
        // Turned and back, still answering.
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the iPad didn't turn")
        XCTAssertTrue(by.waitForExistence(timeout: 10), "the Cross refs tab stopped answering after the turn")
        shot("by phrase, landscape")
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait), "the iPad didn't turn back")
        XCTAssertTrue(phrase.waitForExistence(timeout: 10), "the Cross refs tab stopped answering after turning back")
        // A reference by phrase previews as Strongest first's rows do (decision 107): its verse in its
        // section, named, with the colours to highlight it.
        let open = app.buttons["passage.preview.open"]
        // The band's list from its top again (Show all above scrolled it), so the first phrase shows.
        let list = element("column.crossrefs.list")
        if list.exists { for _ in 0..<3 where !phrase.isHittable { list.swipeDown() } }
        XCTAssertTrue(tapReference(in: phrase), "no reference drawn in the first phrase")
        if !open.waitForExistence(timeout: 4) { _ = tapReference(in: phrase) } // the first touch after launch can be lost
        XCTAssertTrue(open.waitForExistence(timeout: 8), "a reference by phrase showed no preview")
        XCTAssertTrue(element("passage.preview.section").waitForExistence(timeout: 4), "its section isn't named")
        XCTAssertTrue(app.buttons["passage.preview.highlight.green"].exists, "no colours to highlight it")
        shot("a reference by phrase, in its section")
    }

    func testTheBackgroundCommentaryBesideTheTextAnswers() throws {
        app.launchEnvironment["WOL_DEMO_PLACE"] = "John 18"
        app.launchEnvironment["WOL_DEMO"] = "beside=ivp,select=1"
        app.launch()
        // A section's heading, by its passage (its words are the commentary's).
        let heading = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH '18:1-11'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 30), "no section heading from IVP beside John 18 (is IVP in library.sqlite3?)")
        shot("IVP beside John 18")
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the iPad didn't turn")
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "IVP beside the text stopped answering after the turn")
        shot("IVP beside, landscape")
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait), "the iPad didn't turn back")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10), "the chapter stopped answering after turning back")
    }

    func testABDBAbbreviationExplainsItselfWhenTapped() throws {
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Genesis 1"
        // The lexicons are under the word study's Go deeper since decision 124: scroll-lexicon opens it
        // there, scrolled to the BDB entry.
        app.launchEnvironment["WOL_DEMO"] = "scroll-lexicon,word=H1254"
        app.launch()
        // Paul Haupt's siglum in בָּרָא's BDB entry, dotted under and linked.
        let siglum = app.links["Hpt"].firstMatch
        XCTAssertTrue(siglum.waitForExistence(timeout: 30), "no Hpt in the BDB entry (are BDB's abbreviations in library.sqlite3?)")
        XCTAssertTrue(element("lexicon.abbreviations").exists, "no list of the entry's abbreviations")
        siglum.tap()
        XCTAssertTrue(element("lexicon.abbreviation").waitForExistence(timeout: 8), "tapping Hpt explained nothing")
        shot("Hpt explained")
    }
}
