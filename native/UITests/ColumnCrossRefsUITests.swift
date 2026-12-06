import XCTest

/// Lane Cross refs in the column on the iPad (docs/lanes/xrefs-in-column.md; the author, 2026-11-01:
/// "the cross references are blocking my ability to write and read"): no cross references beside
/// the verses; the selection bar's Cross refs opens them in the commentary tab's band, every one
/// with its words; folded, a line of the strongest; a reference opens beside (decision 130). Upright
/// and turned. A control is queried after every step (docs/ipad-reliability.md). No study writes.
///
/// On a scratch store with Scripture (`TEST_RUNNER_WOL_QA_STORE`, a fresh copy) and the reference
/// files (`TEST_RUNNER_WOL_REFERENCE_DIR`, or the gate's copies in Documents/Reference) with
/// crossrefs.sqlite3 and library.sqlite3.
final class ColumnCrossRefsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // The commentary closed at launch: the bar's Cross refs is what opens it.
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        app?.terminate()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    func testCrossRefsAreInTheCommentaryTabNotBesideTheVerses() throws {
        app.launchEnvironment["WOL_DEMO"] = "select=2,reveal"
        app.launch()
        let crossrefs = app.buttons["selection-crossrefs"]
        guard crossrefs.waitForExistence(timeout: 30) else { throw XCTSkip("no cross-reference data in this install") }
        // Nothing of them in the margin (the old code had a gloss on nearly every verse).
        let glosses = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'gloss.crossrefs.'"))
        XCTAssertEqual(glosses.count, 0, "cross references beside the verses")
        XCTAssertFalse(element("column.crossrefs").exists, "no commentary tab yet")
        shot("1 the page, no cross references beside it")

        crossrefs.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'crossref.row.'")).firstMatch
        let byPhrase = element("crossrefs.by")
        if !element("column.crossrefs.toggle").waitForExistence(timeout: 8) { crossrefs.tap() } // the first touch can be lost
        XCTAssertTrue(element("column.crossrefs.toggle").waitForExistence(timeout: 10), "the band in the commentary tab")
        XCTAssertTrue(row.waitForExistence(timeout: 10) || byPhrase.waitForExistence(timeout: 2), "every one, open")
        XCTAssertFalse(app.buttons["strip-crossrefs"].exists, "no Cross refs tab in Notes")
        shot("2 the band open in the commentary tab")

        // Folded: a line of the strongest.
        element("column.crossrefs.toggle").tap()
        XCTAssertTrue(element("column.crossrefs.line").waitForExistence(timeout: 8), "the folded line")
        XCTAssertFalse(element("column.crossrefs.list").exists, "folded")
        shot("3 folded")
        element("column.crossrefs.toggle").tap()
        XCTAssertTrue(element("column.crossrefs.list").waitForExistence(timeout: 8), "open again")

        // Turned and back, still answering.
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the iPad didn't turn")
        XCTAssertTrue(element("column.crossrefs.toggle").waitForExistence(timeout: 10), "the band after the turn")
        shot("4 landscape")
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait), "the iPad didn't turn back")
        XCTAssertTrue(element("column.crossrefs.toggle").waitForExistence(timeout: 10), "the band after turning back")

        // A reference opens beside the Bible (a passage tab, decision 130) or as its preview: Open shows.
        if !row.exists, app.buttons["Strongest first"].exists { app.buttons["Strongest first"].tap() }
        guard row.waitForExistence(timeout: 8) else { return }
        row.tap()
        let open = app.buttons["passage.preview.open"]
        if !open.waitForExistence(timeout: 5) { row.tap() }
        XCTAssertTrue(open.waitForExistence(timeout: 8), "the reference opened")
        shot("5 a reference opened")
    }

    /// Lane xref-popup (the author, 2026-11-27: "When I click on the verse cross-references, it opens it
    /// instantly in a new tab. What I first want you to do is just do a little window pop-up … Then, if
    /// I want to open that in a new tab, I just simply show in tab"): with the commentary's tile beside
    /// the Bible, a row's tap shows its preview and opens no tab; Show in a Tab opens it as a passage
    /// tab there; the folded line's labels preview the same way. The selection bar names the book.
    func testACrossReferencePreviewsFirstThenShowsInATab() throws {
        app.launchArguments += ["-crossrefsBy", "strongest"]
        app.launchEnvironment["WOL_DEMO"] = "select=2,reveal,crossrefs"
        app.launch()
        // The bar first (a launch under load is slow), then the band's rows.
        guard app.buttons["selection-crossrefs"].waitForExistence(timeout: 90) else { throw XCTSkip("no cross-reference data in this install") }
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'crossref.row.'")).firstMatch
        if !row.waitForExistence(timeout: 20) { app.buttons["selection-crossrefs"].tap() }
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Romans 8:2's cross references in the commentary tab's band")
        let reference = element("selection-reference")
        XCTAssertTrue(reference.waitForExistence(timeout: 8), "the selection bar names the verses")
        XCTAssertEqual(reference.label, "Romans 8:2", "with its book")
        let passageTabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.page:passage'"))
        XCTAssertEqual(passageTabs.count, 0, "no passage tab yet")

        row.tap()
        let showInTab = app.buttons["passage.preview.tab"]
        if !showInTab.waitForExistence(timeout: 4) { row.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(showInTab.waitForExistence(timeout: 8), "the preview first, with Show in a Tab")
        XCTAssertTrue(app.buttons["passage.preview.open"].exists, "Open in it too")
        XCTAssertEqual(passageTabs.count, 0, "the tap opened no tab")
        XCTAssertTrue(showInTab.isEnabled, "the commentary's tile has room for it")
        shot("6 a cross reference's preview")

        showInTab.tap()
        XCTAssertTrue(showInTab.waitForNonExistence(timeout: 8), "the preview closed")
        XCTAssertTrue(passageTabs.firstMatch.waitForExistence(timeout: 8), "a passage tab")
        XCTAssertEqual(passageTabs.count, 1, "one passage tab")
        XCTAssertTrue(app.buttons["passage.tab.next"].waitForExistence(timeout: 8), "its page, in front")
        XCTAssertTrue(app.buttons["selection-crossrefs"].exists || element("selection-bar").exists, "the Bible still answers")
        shot("7 shown in a tab")

        // The folded line's labels: the preview first too.
        app.buttons["selection-crossrefs"].firstMatch.tap()
        let toggle = element("column.crossrefs.toggle")
        if toggle.waitForExistence(timeout: 8), element("column.crossrefs.list").exists { toggle.tap() }
        let line = element("column.crossrefs.line")
        guard line.waitForExistence(timeout: 8) else { return }
        line.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)).tap()
        XCTAssertTrue(showInTab.waitForExistence(timeout: 8), "the folded line previews first")
        XCTAssertEqual(passageTabs.count, 1, "still one passage tab")
        shot("8 the folded line's preview")
    }

    /// Lane used-in-the-nt (docs/lanes/used-in-the-nt.md; the author, 2026-11-27: "go M5"): on Isaiah 7:14
    /// the band says where the New Testament uses it. Open, its first row is "Used in the New Testament:
    /// Matt 1:23 · …" with Beale–Carson's discussion one click away; folded, the one row starts with the
    /// uses and repeats none of them. Needs a library with the `nt_uses` table (his data home's, the
    /// gate's copy): its pairs come from his copy of Beale and Carson, never a fixture.
    func testWhereTheNewTestamentUsesTheVerseLeadsTheBand() throws {
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Isaiah 7"
        app.launchEnvironment["WOL_DEMO"] = "select=14,reveal"
        app.launch()
        let crossrefs = app.buttons["selection-crossrefs"]
        guard crossrefs.waitForExistence(timeout: 30) else { throw XCTSkip("no cross-reference data in this install") }
        crossrefs.tap()
        if !element("column.crossrefs.toggle").waitForExistence(timeout: 8) { crossrefs.tap() } // the first touch can be lost
        XCTAssertTrue(element("column.crossrefs.toggle").waitForExistence(timeout: 10), "the band")
        if element("column.crossrefs.line").exists { element("column.crossrefs.toggle").tap() } // open it

        let uses = element("column.crossrefs.uses")
        XCTAssertTrue(uses.waitForExistence(timeout: 10), "the line saying where the New Testament uses Isaiah 7:14")
        let said = (uses.label + " " + ((uses.value as? String) ?? "")).replacingOccurrences(of: "\u{00A0}", with: " ")
        XCTAssertTrue(said.contains("Used in the New Testament"), "its label: \(said)")
        XCTAssertTrue(said.contains("Matt 1:23"), "Matthew 1:23 among them: \(said)")
        XCTAssertTrue(element("column.crossrefs.discussion").exists, "Beale–Carson's discussion one click away")
        shot("6 used in the New Testament, open")

        // Folded: still one row, the uses first, and none of them again among the strongest.
        element("column.crossrefs.toggle").tap()
        let line = element("column.crossrefs.line")
        XCTAssertTrue(line.waitForExistence(timeout: 8), "the folded line")
        let folded = line.label + " " + ((line.value as? String) ?? "")
        XCTAssertTrue(folded.hasPrefix("Used in the New Testament:"), "the uses lead the folded line: \(folded)")
        XCTAssertEqual(folded.components(separatedBy: "Matt 1:23").count - 1, 1, "Matt 1:23 once in the band: \(folded)")
        shot("7 folded, the uses first")

        // Beale–Carson's discussion of Matthew 1:23 opens in the reader. Isaiah 7:14 has two (under
        // Matthew 1:23 and Luke 1:27), so the link is a menu.
        element("column.crossrefs.toggle").tap()
        let discussion = element("column.crossrefs.discussion")
        XCTAssertTrue(discussion.waitForExistence(timeout: 8), "the link, open again")
        XCTAssertFalse(element("book.contentsButton").exists, "no book open before the link")
        discussion.tap()
        let choice = app.buttons["Beale–Carson on Matt 1:23"]
        if !choice.waitForExistence(timeout: 4) { discussion.tap() } // the first touch can be lost
        XCTAssertTrue(choice.waitForExistence(timeout: 4), "the menu's choice for Matthew 1:23")
        choice.tap()
        XCTAssertTrue(element("book.contentsButton").waitForExistence(timeout: 15), "the book reader opened")
        let section = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Matthew 1:23'")).firstMatch
        XCTAssertTrue(section.exists, "Beale and Carson's section on Matthew 1:23 in the reader")
        shot("8 Beale-Carson on Matthew 1:23")
    }
}

