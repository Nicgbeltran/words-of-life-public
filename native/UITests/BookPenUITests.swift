import XCTest

/// The Bible's Pen on a book's page (lane Pen on books, App/BookPen.swift): the Pencil writes on a
/// classic book's words with no mode, as on the Bible; the book's head has the Pen, whose bar counts
/// the page's marks; the highlighter highlights the book's words rather than inking them; the eraser
/// takes the ink and the bar's Undo brings it back; turned to landscape the mark is still the page's.
/// The simulator has no Pencil: `WOL_FINGER_IS_PENCIL=1` (debug builds) makes a finger draw as it
/// would. The book is the Institutes' Introduction (books.sqlite3 among the reference files, as the
/// gate's `empty` items have them). A control is queried after each step. Where the ink is kept (its
/// word, by paragraph and offset) is read from the study after the run (the lane's record).
final class BookPenUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        // The book's text view writes its own targets ("-book" before the extension).
        let given = URL(fileURLWithPath: store).appendingPathComponent("book-pen-targets.json")
        targets = URL(fileURLWithPath: store).appendingPathComponent("book-pen-targets-book.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_READER_TARGETS"] = given.path
        // "publication", the first paragraph of prose's second word (paragraph 2 of the page).
        app.launchEnvironment["WOL_READER_WORDS"] = "2:publication"
        app.launchEnvironment["WOL_DEMO"] = "readbook=book:institutes@institutes@4"
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1"
        app.launchArguments += ["-besideOpen", "NO", "-unsavedNote:" + store, ""]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    private func point(_ p: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    private func stroke(from a: CGPoint, to b: CGPoint) {
        point(a).press(forDuration: 0.05, thenDragTo: point(b))
    }

    /// Where the book's text view says "publication" is, in window points.
    private func word() throws -> CGPoint {
        for _ in 0..<60 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points["word-2-publication"], xy.count == 2 { return CGPoint(x: xy[0], y: xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        throw XCTSkip("The Institutes isn't on this simulator (books.sqlite3 in Documents/Reference)")
    }

    /// The book's bar's button (the Bible's bar, kept built behind its tab in the same tile, has the
    /// same identifiers but isn't on screen).
    private func tapBar(_ id: String) {
        let found = app.buttons.matching(identifier: id).allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(found, "the book's bar's \(id)")
        found?.tap()
    }

    /// The book's page still answers: its Pen can be touched.
    private func checkAnswers(_ step: String) {
        let pen = app.buttons["book.inkOnText"]
        XCTAssertTrue(pen.waitForExistence(timeout: 8), "the book's Pen after \(step)")
        XCTAssertTrue(pen.isHittable, "the book's Pen after \(step)")
    }

    /// The book's bar's count of marks (the Bible's bar, behind its tab, isn't on screen).
    private func marks(_ label: String, _ step: String) {
        let count = app.staticTexts.matching(NSPredicate(format: "identifier == 'inkMarks' AND label == %@", label)).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 10), "\(label) after \(step)")
    }

    /// As on the Bible (PencilOnBibleUITests): the Pen on, Draw with Finger off, a finger's hold on a book's
    /// word selects it (the author, 2026-11-09: "counts for books too").
    func testAFingerHoldingABooksWordSelectsItWithThePenOn() throws {
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "0"
        app.launch()
        _ = try word()
        sleep(2)
        checkAnswers("launch")
        app.buttons["book.inkOnText"].tap()
        XCTAssertTrue(app.buttons["inkDone"].waitForExistence(timeout: 8), "the Pen's bar above the book")
        sleep(1)
        let toggle = app.descendants(matching: .any).matching(identifier: "inkDrawWithFinger").allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(toggle, "the book's bar's Draw with Finger").tap()
        sleep(1)
        let selected = app.buttons["selection-highlight"]
        point(try word()).press(forDuration: 1.0)
        XCTAssertTrue(selected.waitForExistence(timeout: 5), "holding a book's word didn't select it with the Pen on")
        shot("a book's word held with the Pen on")
    }

    /// A finger's hold on a reference in a book, the Pen on: it selects like any words (the reference's own
    /// hold, a preview that rests under the Pen, took the press and did nothing; lane bible-ink-speed's review).
    func testAFingerHoldingAReferenceInABookSelectsItWithThePenOn() throws {
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "0"
        app.launchEnvironment["WOL_DEMO"] = "readbook=book:institutes@institutes@46"
        app.launchEnvironment["WOL_READER_WORDS"] = "6:Gal. 4:1"
        app.launch()
        func reference() throws -> CGPoint {
            for _ in 0..<60 {
                if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
                   let xy = points["word-6-Gal. 4:1"], xy.count == 2 { return CGPoint(x: xy[0], y: xy[1]) }
                Thread.sleep(forTimeInterval: 0.25)
            }
            throw XCTSkip("The Institutes isn't on this simulator (books.sqlite3 in Documents/Reference)")
        }
        _ = try reference()
        sleep(2)
        checkAnswers("launch")
        app.buttons["book.inkOnText"].tap()
        XCTAssertTrue(app.buttons["inkDone"].waitForExistence(timeout: 8), "the Pen's bar above the book")
        sleep(1)
        let toggle = app.descendants(matching: .any).matching(identifier: "inkDrawWithFinger").allElementsBoundByIndex.first { $0.isHittable }
        try XCTUnwrap(toggle, "the book's bar's Draw with Finger").tap()
        sleep(1)
        point(try reference()).press(forDuration: 1.0)
        XCTAssertTrue(app.buttons["selection-highlight"].waitForExistence(timeout: 5), "holding a reference didn't select it with the Pen on")
        shot("a reference held with the Pen on")
    }

    func testThePencilWritesOnABooksWordsAndThePensBarCountsThem() throws {
        app.launch()
        let at = try word()
        sleep(2)
        checkAnswers("launch")
        XCTAssertFalse(app.buttons["inkDone"].exists, "no bar: the Pencil writes with no mode")
        // 1. Under "publication", the bar hidden. The first touch after launch can be dropped: again.
        stroke(from: CGPoint(x: at.x - 40, y: at.y + 9), to: CGPoint(x: at.x + 40, y: at.y + 10))
        sleep(2)
        checkAnswers("a stroke under a word")
        app.buttons["book.inkOnText"].tap()
        XCTAssertTrue(app.buttons["inkDone"].waitForExistence(timeout: 8), "the Pen's bar above the book")
        if !app.staticTexts.matching(NSPredicate(format: "identifier == 'inkMarks' AND label == '1 mark'")).firstMatch.waitForExistence(timeout: 3) {
            stroke(from: CGPoint(x: at.x - 40, y: at.y + 9), to: CGPoint(x: at.x + 40, y: at.y + 10))
            sleep(2)
        }
        marks("1 mark", "a stroke under a word")
        XCTAssertFalse(app.buttons["inkGlosses"].exists, "a book's bar has no Glosses")
        shot("ink under a book's word, its bar")

        // 2. The highlighter across the word: a highlight on the book, no new ink.
        tapBar("inkHighlighter")
        // The bar's second row changed with the tool, and the page moved: where the word is now.
        sleep(1)
        var now = try word()
        stroke(from: CGPoint(x: now.x - 45, y: now.y), to: CGPoint(x: now.x + 45, y: now.y + 1))
        sleep(2)
        checkAnswers("the highlighter")
        marks("1 mark", "the highlighter")
        shot("the highlighter on a book")

        // 3. The eraser over the ink takes it; the bar's Undo brings it back.
        tapBar("inkEraser")
        sleep(1)
        now = try word()
        stroke(from: CGPoint(x: now.x - 30, y: now.y + 9), to: CGPoint(x: now.x + 30, y: now.y + 10))
        sleep(2)
        checkAnswers("the eraser")
        // No bar counts a mark now (a Bible's bar kept behind its tab would say "0 marks" too).
        let one = app.staticTexts.matching(NSPredicate(format: "identifier == 'inkMarks' AND label == '1 mark'")).firstMatch
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: one)
        waitForExpectations(timeout: 10)
        let undo = app.buttons.matching(NSPredicate(format: "label == 'Undo ink'")).allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(undo, "the book's bar's Undo")
        undo?.tap()
        sleep(1)
        marks("1 mark", "Undo")

        // 4. Turned: the page's mark is still its own.
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the app turned to landscape")
        checkAnswers("turning")
        marks("1 mark", "turning")
        shot("the book's ink, landscape")
        tapBar("inkDone")
        XCTAssertFalse(app.buttons["inkDone"].waitForExistence(timeout: 2), "Done hides the bar")
        checkAnswers("Done")
    }

    /// The book page's writing as its layer dumps it (WOL_PAGE_WRITING_DUMP with "-book").
    private func dump(_ file: URL, until ok: ([String: Any]) -> Bool = { _ in true }) -> [String: Any] {
        var last: [String: Any] = [:]
        for _ in 0..<40 {
            if let data = try? Data(contentsOf: file), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                last = json
                if ok(json) { return json }
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return last
    }

    /// Step 2: Make room under a book's paragraph from its selection bar, a Pencil stroke in the room,
    /// and one in the writing margin beside the book's text where the page has room for it; turned, the
    /// writing stays. Where it was kept is read from the dump (its record's strokes) and the study.
    func testMakeRoomAndTheMarginOnABooksPage() throws {
        let store = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"])
        let dumpFile = URL(fileURLWithPath: store).appendingPathComponent("book-writing-book.json")
        try? FileManager.default.removeItem(at: dumpFile)
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = URL(fileURLWithPath: store).appendingPathComponent("book-writing.json").path
        app.launchEnvironment["WOL_DEMO"] = "readbook=book:institutes@institutes@4,booksel=2:4-15"
        app.launch()
        _ = try word()
        sleep(2)
        checkAnswers("launch")
        // 1. Make room, from the book's selection bar (or its More where the bar is narrow).
        if let make = app.buttons.matching(identifier: "selection-makeRoom").allElementsBoundByIndex.first(where: { $0.isHittable }) {
            make.tap()
        } else {
            let more = app.buttons.matching(NSPredicate(format: "label == 'More'")).allElementsBoundByIndex.first { $0.isHittable }
            XCTAssertNotNil(more, "the selection bar's More")
            more?.tap()
            let item = app.buttons["Space to write"]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Make room in More")
            item.tap()
        }
        var page = dump(dumpFile) { ($0["rooms"] as? [[String: Any]])?.isEmpty == false }
        let room = try XCTUnwrap((page["rooms"] as? [[String: Any]])?.first, "a room on the book's page: \(page)")
        XCTAssertEqual(room["end"] as? Int, 2, "under the paragraph selected")
        let frame = try XCTUnwrap(room["frame"] as? [Double])
        checkAnswers("Make room")
        shot("a room under a book's paragraph")
        // 2. A stroke in the room: kept in it.
        stroke(from: CGPoint(x: frame[0] + 40, y: frame[1] + 22), to: CGPoint(x: frame[0] + 220, y: frame[1] + 24))
        page = dump(dumpFile) { (($0["rooms"] as? [[String: Any]])?.first?["strokes"] as? Int ?? 0) >= 1 }
        XCTAssertEqual((page["rooms"] as? [[String: Any]])?.first?["strokes"] as? Int, 1, "the stroke kept in the room: \(page)")
        checkAnswers("a stroke in the room")
        // 3. The margin, where the page has room for it beside the book's text.
        if page["lane"] as? Bool == true, let lane = page["laneFrame"] as? [Double], let verseTop = (page["verses"] as? [String: Double])?["2"] {
            stroke(from: CGPoint(x: lane[0] + 20, y: verseTop + 12), to: CGPoint(x: lane[0] + min(140, lane[2] - 20), y: verseTop + 14))
            page = dump(dumpFile) { ($0["sections"] as? [[String: Any]])?.isEmpty == false }
            let section = try XCTUnwrap((page["sections"] as? [[String: Any]])?.first, "a margin section: \(page)")
            XCTAssertEqual([section["start"] as? Int, section["strokes"] as? Int], [2, 1], "beside paragraph 2, the stroke kept")
            XCTAssertEqual(section["ruled"] as? Int, 0, "the margin is plain paper: \(section)")
            XCTAssertEqual((page["rooms"] as? [[String: Any]])?.first?["ruled"] as? Int, 0, "a room is blank space, no ruled lines (lane bible-space)")
            shot("the margin beside a book's text")
        }
        // 4. Turned: the room and its writing are the page's still.
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the app turned to landscape")
        checkAnswers("turning")
        page = dump(dumpFile) { ($0["rooms"] as? [[String: Any]])?.first?["strokes"] as? Int == 1 }
        XCTAssertEqual((page["rooms"] as? [[String: Any]])?.first?["strokes"] as? Int, 1)
        shot("a book's room, landscape")
    }
}
