import XCTest

/// References as links everywhere (docs/lanes/passage-links.md), by touch on the iPad: a tap on a
/// reference in a commentary beside the text, and on one in a note's words, shows its preview over
/// the page without leaving it; Open goes there with Back; Back returns. A control is queried after
/// every step (docs/ipad-reliability.md), never the process alone.
///
/// Opt-in: `TEST_RUNNER_WOL_PASSAGE_LINKS=1` (or the release gate), on a scratch store with
/// Scripture (`TEST_RUNNER_WOL_QA_STORE`, a fresh copy for each run) and the reference files
/// (`TEST_RUNNER_WOL_REFERENCE_DIR`: library.sqlite3 for Barnes). The app writes where each
/// reference is drawn (`WOL_PASSAGE_TARGETS`, a debug hook): a link in selectable text has no frame
/// for XCUITest. Screenshots of each step are attached.
final class PassageLinksUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard ReleaseGate.isOn("WOL_PASSAGE_LINKS") else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_PASSAGE_LINKS=1 to run the reference-link checks")
        }
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        try ReleaseGate.requireIPadStack()
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("passage-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_PASSAGE_TARGETS"] = targets.path
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "20"]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private var romans8: XCUIElement { app.buttons["Romans 8. Go to a passage"] }
    private var previewOpen: XCUIElement { app.buttons["passage.preview.open"] }

    /// Where a reference (its link's URL starting so) is drawn now, on screen in the column between
    /// `columns` (fractions of the window's width); the column is scrolled on until it is.
    private func reference(_ prefix: String, columns: ClosedRange<CGFloat>, rows: ClosedRange<CGFloat> = 0.5...0.97) -> XCUICoordinate? {
        let window = app.windows.firstMatch
        let x = (columns.lowerBound + columns.upperBound) / 2
        for attempt in 0..<12 {
            let shown = window.frame
            for _ in 0..<8 {
                if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [[Double]]].self, from: data) {
                    for (url, all) in points where url.hasPrefix(prefix) {
                        for xy in all where xy.count == 2 {
                            let p = CGPoint(x: xy[0], y: xy[1])
                            if p.x > shown.width * columns.lowerBound, p.x < shown.width * columns.upperBound,
                               p.y > shown.height * rows.lowerBound, p.y < shown.height * rows.upperBound {
                                return window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
                            }
                        }
                    }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
            guard attempt < 11 else { break }
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.9))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.75)))
        }
        shot("no \(prefix) on screen")
        return nil
    }

    /// Taps until the preview shows (the simulator can drop the first touch after launch).
    private func tapForPreview(_ at: XCUICoordinate) -> Bool {
        for _ in 0..<3 {
            at.tap()
            if previewOpen.waitForExistence(timeout: 4) { return true }
        }
        return false
    }

    func testAReferenceInACommentaryPreviewsThenOpens() throws {
        // Barnes beside the text (below it, in portrait), following the selection to its note on
        // Romans 8:8, which cites Rom 7:18.
        app.launchEnvironment["WOL_DEMO"] = "beside=barnes,select=8,reveal"
        app.launch()
        XCTAssertTrue(romans8.waitForExistence(timeout: 30), "the reader didn't open at Romans 8")
        let commentary = app.staticTexts.matching(identifier: "Commentary").firstMatch
        XCTAssertTrue(commentary.waitForExistence(timeout: 20), "the commentary didn't open")
        // Where Barnes is: its tab beside the Bible or below it (lane Every tab, E3: the column's
        // things are tabs on the iPad), from its page itself.
        let pane = app.descendants(matching: .any)["column.barnes"].firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 10), "Barnes's pane")
        let window = app.windows.firstMatch.frame, f = pane.frame
        let across = max(0, f.minX / window.width)...min(1, f.maxX / window.width)
        let down = max(0, f.minY / window.height + 0.02)...min(0.97, f.maxY / window.height)
        let at = try XCTUnwrap(reference("wol-passage://open?book=Romans&chapter=7&verse=18", columns: across, rows: down),
                               "Barnes on Romans 8:8 has no Rom 7:18 on screen")
        XCTAssertTrue(tapForPreview(at), "a tap on Rom 7:18 didn't show its preview")
        // The preview is over the page: the reader is still at Romans 8.
        XCTAssertTrue(romans8.exists, "the first tap left the chapter")
        XCTAssertTrue(app.buttons["Romans 7:18"].exists, "the preview isn't of Romans 7:18")
        sleep(1)
        shot("preview of Rom 7:18 over Romans 8 (commentary)")
        previewOpen.tap()
        // Open: the reader goes there, Back returning.
        XCTAssertTrue(app.buttons["Romans 7. Go to a passage"].waitForExistence(timeout: 8), "Open didn't go to Romans 7")
        let back = app.buttons["Back to Romans 8:8"]
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no Back after Open")
        shot("Romans 7 open from the commentary, with Back")
        back.tap()
        XCTAssertTrue(romans8.waitForExistence(timeout: 8), "Back didn't return to Romans 8")
    }

    func testAReferenceInANoteRunsTheSameWay() throws {
        // A note on Romans 8:1 whose words cite John 3:16 and Romans 12:1, saved, then shown as read.
        app.launchEnvironment["WOL_DEMO"] = "note,notewords=See Jn 3:16 and Rom 12:1 again.,save,reveal"
        app.launch()
        XCTAssertTrue(romans8.waitForExistence(timeout: 30), "the reader didn't open at Romans 8")
        // The note's words as read (the editor's Preview): its references are links there.
        let preview = app.buttons["Preview"].exists ? app.buttons["Preview"] : app.switches["Preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15), "the note's editor isn't showing")
        preview.tap()
        let at = try XCTUnwrap(reference("wol-passage://open?book=John&chapter=3&verse=16", columns: 0.55...1, rows: 0.15...0.97),
                               "the note's Jn 3:16 isn't a link on screen")
        XCTAssertTrue(tapForPreview(at), "a tap on Jn 3:16 in the note didn't show its preview")
        XCTAssertTrue(romans8.exists, "the first tap left the chapter")
        sleep(1)
        shot("preview of Jn 3:16 over the note")
        previewOpen.tap()
        XCTAssertTrue(app.buttons["John 3. Go to a passage"].waitForExistence(timeout: 8), "Open didn't go to John 3")
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to Romans 8'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "no Back after Open")
        shot("John 3 open from the note, with Back")
        back.tap()
        XCTAssertTrue(romans8.waitForExistence(timeout: 8), "Back didn't return to Romans 8")
    }

    /// A cross reference in the Cross refs tab (decision 106; the author: "a small pop-up comes up with
    /// that verse and a section, the way Logos does it", "all the cross-reference verses I can
    /// highlight"): a tap shows the verse inside its NASB section, named; a colour highlights it
    /// (Remove is offered then); Open goes there with Back. The margin's labels open the same
    /// preview until lane Cross refs in the column took them to the commentary tab's band, whose rows
    /// these are now (with that tab beside the Bible a row opens as a passage tab there, decision 130,
    /// with the same colours, Open and Back).
    func testACrossReferencePreviewsItsVerseInItsSectionAndHighlightsIt() throws {
        // Strongest first's rows; the Treasury's references by phrase (decision 110, the tab's
        // default) preview the same way, checked in BackgroundTreasuryUITests.
        app.launchArguments += ["-crossrefsBy", "strongest"]
        // The selection's Cross refs: the commentary tab's band, open (lane Cross refs in the column).
        app.launchEnvironment["WOL_DEMO"] = "select=2,reveal,crossrefs"
        app.launch()
        XCTAssertTrue(romans8.waitForExistence(timeout: 30), "the reader")
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'crossref.row.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Romans 8:2's cross references in the commentary tab's band")
        shot("1 the Cross refs tab")
        row.tap()
        if !previewOpen.waitForExistence(timeout: 4) { row.tap() }  // the first touch after launch can be lost
        XCTAssertTrue(previewOpen.waitForExistence(timeout: 8), "the preview")
        let section = app.descendants(matching: .any)["passage.preview.section"]
        XCTAssertTrue(section.waitForExistence(timeout: 4), "its section named")
        XCTAssertFalse(section.label.isEmpty)
        shot("2 the verse in its section")
        let green = app.buttons["passage.preview.highlight.green"]
        XCTAssertTrue(green.exists, "the colours")
        green.tap()
        let remove = app.buttons["passage.preview.highlight.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 6), "highlighted: Remove is offered")
        XCTAssertTrue(app.buttons["passage.preview.highlight.green"].label.contains("its colour now"), "green is its colour")
        shot("3 highlighted green")
        previewOpen.tap()
        XCTAssertTrue(romans8.waitForNonExistence(timeout: 8), "Open left Romans 8")
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to Romans 8'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8), "Back to Romans 8")
        shot("4 opened, with Back")
        back.tap()
        XCTAssertTrue(romans8.waitForExistence(timeout: 8), "back on Romans 8")
    }
}

