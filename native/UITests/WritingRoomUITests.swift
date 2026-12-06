import SQLite3
import XCTest

/// Lane S2 (writing-room), from the author's sermon on 2026-10-23: more room to write and Page only
/// ("Make the actual white board space larger and allow all else to be hidden"), and a lasso that
/// takes what's written on the verse boxes it takes, fast and safely ("The lasso must take all not
/// just the verses, it did it but super slowly"). The box's state is read from WOL_DRAWING_DUMP;
/// the lasso's from the debug bench beside it (CanvasTools.benchLasso, benchSafety).
final class WritingRoomUITests: XCTestCase {
    var dump: URL!

    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func json(_ suffix: String = "") -> [String: Any] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: dump.path + suffix)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func canvas() -> CGSize {
        let c = json()["canvas"] as? [Double] ?? [0, 0]
        return CGSize(width: c.first ?? 0, height: c.count > 1 ? c[1] : 0)
    }

    func strokes() -> Int { (json()["strokes"] as? [Any])?.count ?? -1 }

    func wait(_ what: String, timeout: TimeInterval = 15, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what)")
    }

    /// The same wait, failing nothing: for a touch the simulator may drop, tried once more.
    func waitQuietly(timeout: TimeInterval = 4, _ until: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return false
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func store() throws -> String {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        return store
    }

    func launch(_ store: String, name: String, open: String? = nil, arguments: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        dump = URL(fileURLWithPath: store).appending(path: "\(name)-dump.json")
        for suffix in ["", ".bench.json", ".bench-column.json", ".safety.json", ".scale.json", ".tall.json"] {
            try? FileManager.default.removeItem(atPath: dump.path + suffix)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        if let open { app.launchEnvironment["WOL_DRAWING_OPEN"] = open }
        for (key, value) in environment { app.launchEnvironment[key] = value }
        // Not Page only's key: a launch argument would pin it, and the test turns it on and off.
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO"] + arguments
        app.launch()
        return app
    }

    /// The typed words start folded however they were left (his were open: 85 points of the page at
    /// every sermon), and Page only folds the head to its slim line for a page that fills the box,
    /// keeps the writing not yet saved (and its recovery copy) through the switch, comes back with
    /// the same button, and Done in the slim line finishes the box.
    func testThePageIsLargerAndPageOnlyFillsTheBox() throws {
        continueAfterFailure = false
        let store = try store()
        let app = launch(store, name: "room", arguments: ["-drawingTypedWordsOpen", "YES"])
        let save = app.buttons["saveAndClose"]
        let pageOnly = app.buttons["pageOnly"]
        XCTAssertTrue(pageOnly.waitForExistence(timeout: 30))
        sleep(3)
        // Page only is kept on the device: an earlier run may have left it on.
        if json()["pageOnly"] as? Bool == true { pageOnly.tap() }
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        let typed = app.buttons["typedWords"]
        XCTAssertTrue(typed.waitForExistence(timeout: 5))
        XCTAssertFalse(typed.label.contains("open"), "the typed words start folded: \(typed.label)")
        wait("the page's size in the dump") { canvas().height > 100 }
        let normal = canvas()

        // Writing not yet saved (the pen taken up unless it's in hand: tapped again, it opens its settings).
        if json()["mode"] as? String != "ball" { app.buttons["Pen (an even line)"].tap() }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.6))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.62)))
        wait("a recovery copy") { (json()["status"] as? String ?? "").hasPrefix("Recovery copy") }
        let written = strokes()
        XCTAssertGreaterThan(written, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"))

        // Page only (step 3: the head's drop-down): the head folds to its slim line with Done and the
        // Pen in it, the toolbar's rows go, the pens float over the page, and the page has the room.
        XCTAssertTrue(pageOnly.exists)
        pageOnly.tap()
        wait("Page only") { json()["pageOnly"] as? Bool == true && canvas().height > normal.height + 60 }
        XCTAssertTrue(save.exists, "Done in the slim line")
        XCTAssertTrue(app.buttons["toolsPalette"].exists, "the Pen in the slim line")
        XCTAssertFalse(typed.exists, "the head isn't folded to its slim line")
        let window = app.windows.firstMatch.frame
        let full = canvas()
        XCTAssertGreaterThanOrEqual(full.height, window.height - 120, "the page fills the box: \(full) in \(window)")
        XCTAssertEqual(strokes(), written, "the writing stays")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"), "its recovery copy stays")
        shot("page only")

        // Back with the same button, lit.
        XCTAssertTrue(app.buttons["pageOnly"].isSelected)
        app.buttons["pageOnly"].tap()
        XCTAssertTrue(typed.waitForExistence(timeout: 5), "the head didn't open again")
        wait("the page back at its size") { abs(canvas().height - normal.height) < 3 }
        sleep(1)
        XCTAssertEqual(strokes(), written)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"))

        // Done from the slim line saves and closes the box.
        app.buttons["pageOnly"].tap()
        wait("Page only again") { json()["pageOnly"] as? Bool == true }
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10), "Done didn't close the box")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"), "saved: the recovery copy let go")

        // Page only is kept on the device, and the simulator keeps it even across an uninstall: put
        // it back off, or every box opened after this (other classes, later runs) opens folded.
        app.terminate()
        let again = launch(store, name: "room")
        XCTAssertTrue(again.buttons["pageOnly"].waitForExistence(timeout: 30))
        sleep(2)
        if json()["pageOnly"] as? Bool == true { again.buttons["pageOnly"].tap() }
        wait("Page only off again") { json()["pageOnly"] as? Bool == false }
        XCTAssertTrue(again.buttons["saveAndClose"].waitForExistence(timeout: 5))
    }

    /// How many of the study's note revisions name a drawing, read from the store file itself.
    func revisionsNamingADrawing(_ store: String) -> Int {
        var db: OpaquePointer?
        // Read-write though it only reads: a scratch copy never opened by the app has no -shm, and
        // SQLite won't open a WAL store read-only without one.
        guard sqlite3_open_v2(store + "/Study.store", &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM ZNOTEREVISION WHERE ZBODY LIKE '%(drawing:%'", -1, &statement, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Int(sqlite3_column_int(statement, 0)) : -1
    }

    /// Lane S2 step 2 ("auto-save sermons/all notes so then I just close it when I want"): a page
    /// written and left, the app stopped with no Done and no Save, is in its note in the study.
    func testAPageWrittenAndLeftIsInItsNote() throws {
        continueAfterFailure = false
        let store = try store()
        let before = revisionsNamingADrawing(store)
        XCTAssertGreaterThanOrEqual(before, 0, "the store reads")
        let app = launch(store, name: "autosave", environment: ["WOL_AUTOSAVE_SCALE": "0.01"])
        XCTAssertTrue(app.buttons["pageOnly"].waitForExistence(timeout: 30), "the box open (with its head or in Page only)")
        sleep(3)
        // Any pen writes (the old code named it otherwise, and this is about the save, not the pen).
        let pen = app.buttons["Pen (an even line)"]
        if json()["mode"] as? String != "ball", pen.exists { pen.tap() }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.6))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.62)))
        wait("saved by itself") { (json()["status"] as? String ?? "").hasPrefix("Saved") }
        app.terminate()
        XCTAssertEqual(revisionsNamingADrawing(store), before + 1, "the page is in its note, with nothing pressed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store + "/DrawingInProgress.json"), "nothing left only in a recovery copy")
    }

    /// Lane S2 step 3 (the author, 2026-10-24, after 0.106.0: "The top and the bottom: make them like
    /// drop-downs ... For the right side, the toolbar: make it so it's kind of like a toolbar that
    /// can be open and closed"): Page only folds a note's head to one line, the page taller by the
    /// band and its ink where it was; there the tools are the Pen's (no dock beside the page, no foot
    /// under it), and the Pen puts the pens away and brings them back without moving the page. A
    /// sermon's capture page, which had the Pen with the head open, went with N4 (the scroll).
    func testTheHeadFoldsAndThePensComeAndGo() throws {
        continueAfterFailure = false
        let store = try store()
        dump = URL(fileURLWithPath: store).appending(path: "fold-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "wait,handwrite=28"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-drawingTypedWordsOpen", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 60), "no drawing box")
        let pageOnly = app.buttons["pageOnly"]
        XCTAssertTrue(pageOnly.waitForExistence(timeout: 15), "no Page only")
        wait("the box's dump") { strokes() >= 0 }
        sleep(1)
        // Kept on the device: an earlier run may have left Page only on or the pens away.
        if json()["pageOnly"] as? Bool == true {
            pageOnly.tap()
            if !waitQuietly({ json()["pageOnly"] as? Bool == false }) { pageOnly.tap() }  // a dropped first touch
            wait("Page only off") { json()["pageOnly"] as? Bool == false }
        }
        // A stroke low on the page, under the verse's box, for the ink's bounds.
        let pen = app.buttons["Pen (an even line)"]
        if json()["mode"] as? String != "ball", pen.exists { pen.tap() }
        // The page is in its own tab (lane leaf-tabs), a tile beside the Bible where there's room: the stroke
        // goes by the box's head (its leading edge), not by a fraction of the window.
        let head = app.descendants(matching: .any)["drawingReference"]
        XCTAssertTrue(head.waitForExistence(timeout: 10), "the drawing box's head")
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = head.frame.minX + 40, y = app.windows.firstMatch.frame.height * 0.8
        let from = origin.withOffset(CGVector(dx: x, dy: y)), to = origin.withOffset(CGVector(dx: x + 200, dy: y + 14))
        from.press(forDuration: 0.05, thenDragTo: to)
        if !waitQuietly({ strokes() >= 1 }) { from.press(forDuration: 0.05, thenDragTo: to) }
        wait("a stroke on the page") { strokes() >= 1 }
        let ink = json()["inkBounds"] as? [Double] ?? []
        XCTAssertEqual(ink.count, 4, "the ink's bounds in the dump")
        let headOpen = canvas()
        let pens = app.buttons["toolsPalette"]

        // Page only folds the head to its slim line: the page taller by the band, the ink where it was.
        pageOnly.tap()
        wait("the head folded") { json()["pageOnly"] as? Bool == true && canvas().height > headOpen.height + 60 }
        XCTAssertTrue(app.buttons["saveAndClose"].exists, "no Done in the slim line")
        XCTAssertTrue(pens.waitForExistence(timeout: 5), "no Pen in the slim line")
        XCTAssertEqual(json()["inkBounds"] as? [Double] ?? [], ink, "folding the head moved the ink")
        if json()["palette"] as? Bool != true {
            pens.tap()
            wait("the pens out") { json()["palette"] as? Bool == true }
        }
        sleep(1)

        // No dock beside the page and no foot under it: Done is in the slim line.
        let box = json()["box"] as? Double ?? 0
        let open = canvas()
        XCTAssertGreaterThan(open.width, box - 40, "the page isn't the box's width: \(open.width) of \(box)")
        XCTAssertFalse(app.staticTexts["Add room"].exists, "a foot under the page")
        XCTAssertTrue(app.buttons["sermonTool Highlighter"].exists, "the pens aren't out")
        shot("1 Page only, the pens out")

        // The Pen puts the pens away and brings them back; the page doesn't move.
        pens.tap()
        wait("the pens away") { json()["palette"] as? Bool == false && !app.buttons["sermonTool Highlighter"].exists }
        XCTAssertEqual(canvas().width, open.width, accuracy: 1, "putting the pens away moved the page")
        XCTAssertEqual(canvas().height, open.height, accuracy: 1, "putting the pens away moved the page")
        shot("2 the pens away")
        pens.tap()
        wait("the pens back") { json()["palette"] as? Bool == true && app.buttons["sermonTool Highlighter"].exists }

        // Page only again: the head opens, the page as it was, the ink where it was.
        pageOnly.tap()
        wait("the head open again") { json()["pageOnly"] as? Bool == false && abs(canvas().height - headOpen.height) < 3 }
        XCTAssertEqual(json()["inkBounds"] as? [Double] ?? [], ink, "opening the head moved the ink")
        shot("3 the head open")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 10), "Done didn't close the box")
    }

    /// A loop drawn round a column of ten verse boxes takes the boxes and what's written on them,
    /// moves the ink by the boxes' offset, and a lasso move round everything stays quick.
    func testTheLassoTakesTheInkOnTheBoxesQuickly() throws {
        continueAfterFailure = false
        let store = try store()
        _ = launch(store, name: "lasso", open: "bench-seed,lasso-bench-column")
        wait("the column bench", timeout: 60) { json(".bench-column.json")["moveMeanMs"] != nil }
        let column = json(".bench-column.json")
        XCTAssertEqual(column["textsTaken"] as? Int, 10)
        XCTAssertGreaterThanOrEqual(column["strokesTaken"] as? Int ?? 0, 110, "the writing on the boxes goes with them: \(column)")
        let before = column["inkBefore"] as? [Double] ?? [], after = column["inkAfter"] as? [Double] ?? []
        let boxesBefore = column["boxesBefore"] as? [[Double]] ?? [], boxesAfter = column["boxesAfter"] as? [[Double]] ?? []
        XCTAssertEqual(before.count, 4)
        XCTAssertFalse(boxesBefore.isEmpty)
        let dx = (boxesAfter.first?[0] ?? 0) - (boxesBefore.first?[0] ?? 0), dy = (boxesAfter.first?[1] ?? 0) - (boxesBefore.first?[1] ?? 0)
        XCTAssertGreaterThan(abs(dx) + abs(dy), 10, "the boxes moved")
        XCTAssertEqual(after[1] - before[1], dy, accuracy: 2, "the ink moved down with the boxes")
        XCTAssertEqual(after[2] - before[2], dx, accuracy: 2, "the ink moved across with the boxes")
        // Quick: no verse box is drawn again while the drag carries it (the old code drew all ten at
        // every step, 600 times in this drag). Counted, not timed, so a loaded Mac can't fail it; the
        // times are in the bench's file for the record.
        XCTAssertEqual(column["boxesRedrawnDuringDrag"] as? Int, 0, "boxes drawn again during the drag: \(column)")
        XCTAssertNotNil(column["moveP90Ms"])
    }

    /// A page as full as his (1,600 strokes, fifteen verse boxes), everything under its top lines chosen
    /// with one loop and moved: "if there are verses AND writings, they often freeze for a while before
    /// moving" (2026-11-21). Closing the loop read every stroke on the page once for each stroke chosen
    /// (0.6 s here; his iPad logged stalls of 3 to 5 s), and the put-down emptied the cache of stroke bodies midway and
    /// worked them out again. The loop is timed with a wide limit (0.6 s before, 0.01 s now); the put-down is counted,
    /// so a loaded Mac can't fail it: three bodies for each stroke moved, each worked out once.
    func testALassoOnAFullPageStaysQuick() throws {
        continueAfterFailure = false
        let store = try store()
        _ = launch(store, name: "lasso-full", open: "bench-seed,lasso-bench", environment: ["WOL_BENCH_BOXES": "15", "WOL_BENCH_WORDS": "280"])
        wait("the bench on a full page", timeout: 120) { json(".bench.json")["putDownMs"] != nil }
        let bench = json(".bench.json")
        let taken = bench["strokesTaken"] as? Int ?? 0
        XCTAssertEqual(bench["textsTaken"] as? Int, 15)
        XCTAssertGreaterThanOrEqual(bench["strokes"] as? Int ?? 0, 1_600, "a page as full as his: \(bench)")
        XCTAssertGreaterThanOrEqual(taken, 1_500, "the loop takes the writing with the boxes: \(bench)")
        let before = bench["inkBefore"] as? [Double] ?? [], after = bench["inkAfter"] as? [Double] ?? []
        let boxesBefore = bench["boxesBefore"] as? [[Double]] ?? [], boxesAfter = bench["boxesAfter"] as? [[Double]] ?? []
        XCTAssertEqual(before.count, 4)
        XCTAssertEqual(after.count, 4)
        let dx = (boxesAfter.first?[0] ?? 0) - (boxesBefore.first?[0] ?? 0), dy = (boxesAfter.first?[1] ?? 0) - (boxesBefore.first?[1] ?? 0)
        XCTAssertGreaterThan(abs(dx) + abs(dy), 10, "the boxes moved")
        XCTAssertEqual(after[1] - before[1], dy, accuracy: 2, "the ink moved down with the boxes")
        XCTAssertEqual(after[0] - before[0], dx, accuracy: 2, "the ink moved across with the boxes")
        XCTAssertLessThan(bench["chooseMs"] as? Double ?? .infinity, 200, "closing the loop froze the page: \(bench)")
        let bodies = bench["bodiesWorkedOut"] as? Int ?? .max
        XCTAssertLessThanOrEqual(bodies, taken * 7 / 2, "stroke bodies worked out more than once in the put-down: \(bench)")
        XCTAssertEqual(bench["boxesRedrawnDuringDrag"] as? Int, 0, "boxes drawn again during the drag: \(bench)")
    }

    /// The ink keeps step with the verse boxes through a move: "it did go back but it took like 2 seconds"
    /// (2026-11-21, with a picture of a verse box in its new place and the writing on it still where it had
    /// been). The boxes are views and move at once; the ink is PencilKit's, drawn a while after it's given,
    /// and given the page as it was and then the page as moved it left the ink in the old place. So: the
    /// lifted ink is cut out of the canvas at the lift, the picture that followed the drag is still there
    /// when the put-down returns and gone once the canvas has drawn the page, and what the canvas then shows
    /// is where the ink is (`inkShownError`: 0.82 on the old code two seconds after a move, 0.06 now), also
    /// for a move let go at once.
    func testAMovedPagesInkShowsWhereItIs() throws {
        continueAfterFailure = false
        let store = try store()
        _ = launch(store, name: "lasso-shown", open: "bench-seed,lasso-bench", environment: ["WOL_BENCH_BOXES": "15", "WOL_BENCH_WORDS": "280"])
        wait("the bench on a full page", timeout: 150) { json(".bench.json")["putDownMs"] != nil }
        let bench = json(".bench.json")
        XCTAssertGreaterThanOrEqual(bench["strokesTaken"] as? Int ?? 0, 1_500, "the loop takes the writing with the boxes: \(bench)")
        XCTAssertEqual(bench["cutAtLift"] as? Bool, true, "the lifted ink still shows where it stood: \(bench)")
        XCTAssertEqual(bench["cutGoneWhileCarried"] as? Bool, true, "the cut stayed after the canvas had drawn the page without the ink: \(bench)")
        XCTAssertEqual(bench["heldAtPutDown"] as? Bool, true, "the picture went before the canvas had drawn the ink in its place: \(bench)")
        XCTAssertEqual(bench["letGoOnceDrawn"] as? Bool, true, "the picture or the cut stayed after the canvas had drawn the page: \(bench)")
        // 0.06 to 0.10 when the canvas shows the ink where it is; 0.82 and more with the ink left where it had
        // been. Between them (0.16 to 0.39, in one 20-minute stretch of runs on a Mac with other simulators at
        // work) PencilKit had left a tile or two of the page undrawn: not this test's to fail on.
        XCTAssertLessThan(bench["inkShownError"] as? Double ?? 9, 0.6, "the canvas shows the ink where it isn't: \(bench)")
        // Let go at once (the same turn as the lift), and 30 ms after it, with the canvas still drawing the
        // lift's page: the picture outlasts every drawing the canvas finishes (the data-safety review's question:
        // the lift's page said drawn would have let the picture go before the moved ink was there).
        let quick = bench["quick"] as? [String: Any] ?? [:]
        for name in ["", "Later"] {
            XCTAssertEqual(quick["heldAtPutDown" + name] as? Bool, true, "a move let go at once: \(quick)")
            XCTAssertEqual(quick["letGoOnceDrawn" + name] as? Bool, true, "a move let go at once: \(quick)")
            XCTAssertGreaterThan(quick["renderedMs" + name] as? Double ?? 0, 0, "the canvas never said it had drawn the page: \(quick)")
            XCTAssertLessThanOrEqual(quick["renderedMs" + name] as? Double ?? .infinity, quick["settleMs" + name] as? Double ?? 0,
                                     "the picture went before the canvas had drawn the moved ink: \(quick)")
            XCTAssertLessThan(quick["inkShownError" + name] as? Double ?? 9, 0.6, "a move let go at once shows the ink where it isn't: \(quick)")
        }
    }

    /// A page of 5,000 strokes and 40 verse boxes, in a sermon's box: "how big can these sermon notes get
    /// before it lags to add more verses and writings? I want it to be able to handle A TON" (2026-11-21).
    /// A stroke added, a verse added and a passage of ten added each work out only what's new at the save
    /// that follows. The cache of stroke bodies was smaller than such a page needs, so every save worked the
    /// whole page out again several times: 0.7 s frozen after each stroke at 5,000 strokes and 4 s at 9,400.
    /// Counted, not timed.
    func testABigPageSavesOnlyWhatIsNew() throws {
        continueAfterFailure = false
        let store = try store()
        _ = launch(store, name: "big-page", open: "bench-seed,scale-bench",
                   environment: ["WOL_DEMO": "sermonbox", "WOL_BENCH_BOXES": "40", "WOL_BENCH_WORDS": "900"])
        wait("the bench on a big page", timeout: 240) { json(".scale.json")["done"] as? Bool == true }
        let bench = json(".scale.json")
        XCTAssertGreaterThanOrEqual(bench["strokes"] as? Int ?? 0, 4_900, "a page of 5,000 strokes: \(bench)")
        for name in ["stroke2", "stroke3", "verse", "passage"] {
            let action = bench[name] as? [String: Any] ?? [:]
            XCTAssertNotNil(action["callMs"], "\(name) didn't run: \(bench)")
            XCTAssertLessThanOrEqual(action["bodiesWorkedOut"] as? Int ?? .max, 60, "\(name) worked the page's strokes out again: \(action)")
        }
        // The verse and all ten of the passage's verses, each in its box: the page was full at the old
        // 6,000 and grew to take them (lane tall-pages). Before, it took the verse and the first of the
        // ten (42 boxes) and said it held no more.
        XCTAssertEqual(bench["textsAfter"] as? Int, 51, "the verse and the passage are on the page: \(bench)")
        XCTAssertGreaterThan(bench["pageHeightAfter"] as? Double ?? Double(bench["pageHeightAfter"] as? Int ?? 0), 6_000,
                             "the page grew past the old limit to take them: \(bench)")
    }

    /// A sermon's page grown past the old 6,000 units (lane tall-pages, 2026-11-21: "I want it to be able to
    /// handle A TON"): seeded 20,000 units tall with 6,000 strokes and 80 verse boxes. Add Room Below
    /// still adds its step, a stroke written near the new foot is kept where it was drawn (not flattened
    /// onto y 6,000, as the old limit did), and a lasso round everything under the top lines stays inside
    /// the full-page bench's limits, its lifted picture inside the 24-megapixel budget.
    func testAPageGrownPastTheOldLimitTakesRoomWritingAndALasso() throws {
        continueAfterFailure = false
        let store = try store()
        _ = launch(store, name: "tall", open: "bench-seed,tall-bench,lasso-bench",
                   environment: ["WOL_DEMO": "sermonbox", "WOL_BENCH_HEIGHT": "20000", "WOL_BENCH_BOXES": "80", "WOL_BENCH_WORDS": "1020"])
        wait("room and a stroke at the foot of a tall page", timeout: 240) { json(".tall.json")["done"] as? Bool == true }
        let tall = json(".tall.json")
        let before = tall["heightBefore"] as? Int ?? 0, roomed = tall["heightAfterRoom"] as? Int ?? 0
        XCTAssertGreaterThanOrEqual(before, 20_000, "the page was seeded past the old limit: \(tall)")
        XCTAssertEqual(tall["canAddRoom"] as? Bool, true, "Add Room Below is grey on a 20,000-unit page: \(tall)")
        XCTAssertEqual(roomed, before + 300, "Add Room Below added its step: \(tall)")
        let foot = tall["footY"] as? Double ?? -1
        XCTAssertGreaterThan(foot, 20_000, "the stroke was drawn near the new foot: \(tall)")
        XCTAssertEqual(tall["drawnLowest"] as? Double ?? -1, foot, accuracy: 2, "the stroke isn't where it was drawn: \(tall)")
        XCTAssertEqual(tall["keptLowest"] as? Double ?? -1, foot, accuracy: 2, "the stroke wasn't kept where it was drawn: \(tall)")
        XCTAssertGreaterThanOrEqual(tall["heightAfterStroke"] as? Int ?? 0, roomed)
        XCTAssertLessThanOrEqual(tall["heightAfterStroke"] as? Int ?? .max, 24_000, "the page passed the tallest page: \(tall)")
        XCTAssertGreaterThanOrEqual(tall["strokes"] as? Int ?? 0, 6_000, "a page of 6,000 strokes: \(tall)")
        // The guard's edge: under a wide marker that ends on the page's foot (its outline 15 units past it),
        // a fine stroke 10 units below the foot. Its outline isn't lower than the marker's, so the lowest ink
        // hasn't moved down; its own points are past the foot, so it gets room and stays where it was drawn
        // (without room it was read back flattened onto the foot).
        let edgeFoot = tall["edgeFoot"] as? Double ?? -1, edgeY = tall["edgeY"] as? Double ?? -1
        XCTAssertGreaterThan(edgeFoot, 20_000, "the edge was set up on the tall page: \(tall)")
        XCTAssertEqual(edgeY, edgeFoot + 10, accuracy: 0.01)
        XCTAssertGreaterThan(Double(tall["heightAfterEdge"] as? Int ?? 0), edgeY, "the page grew to hold a stroke below its foot: \(tall)")
        XCTAssertEqual(tall["drawnLowestAfterEdge"] as? Double ?? -1, edgeY, accuracy: 2, "the stroke was flattened onto the foot: \(tall)")
        XCTAssertEqual(tall["keptLowestAfterEdge"] as? Double ?? -1, edgeY, accuracy: 2, "the stroke wasn't kept where it was drawn: \(tall)")

        wait("the lasso bench on a tall page", timeout: 300) { json(".bench.json")["putDownMs"] != nil }
        let bench = json(".bench.json")
        let taken = bench["strokesTaken"] as? Int ?? 0
        XCTAssertEqual(bench["textsTaken"] as? Int, 80)
        XCTAssertGreaterThanOrEqual(taken, 5_900, "the loop takes the writing with the boxes: \(bench)")
        let inkBefore = bench["inkBefore"] as? [Double] ?? [], inkAfter = bench["inkAfter"] as? [Double] ?? []
        let boxesBefore = bench["boxesBefore"] as? [[Double]] ?? [], boxesAfter = bench["boxesAfter"] as? [[Double]] ?? []
        XCTAssertEqual(inkBefore.count, 4)
        XCTAssertEqual(inkAfter.count, 4)
        guard inkBefore.count == 4, inkAfter.count == 4 else { return }
        let dx = (boxesAfter.first?[0] ?? 0) - (boxesBefore.first?[0] ?? 0), dy = (boxesAfter.first?[1] ?? 0) - (boxesBefore.first?[1] ?? 0)
        XCTAssertGreaterThan(abs(dx) + abs(dy), 10, "the boxes moved")
        XCTAssertEqual(inkAfter[1] - inkBefore[1], dy, accuracy: 2, "the ink moved down with the boxes")
        XCTAssertEqual(inkAfter[0] - inkBefore[0], dx, accuracy: 2, "the ink moved across with the boxes")
        XCTAssertGreaterThan(inkAfter[3], 19_000, "the ink near the foot is still near the foot, not flattened: \(bench)")
        // The full-page bench's own limits (testALassoOnAFullPageStaysQuick), on a page four times as full.
        XCTAssertLessThan(bench["chooseMs"] as? Double ?? .infinity, 200, "closing the loop froze the page: \(bench)")
        let bodies = bench["bodiesWorkedOut"] as? Int ?? .max
        XCTAssertLessThanOrEqual(bodies, taken * 7 / 2, "stroke bodies worked out more than once in the put-down: \(bench)")
        XCTAssertEqual(bench["boxesRedrawnDuringDrag"] as? Int, 0, "boxes drawn again during the drag: \(bench)")
        XCTAssertLessThanOrEqual(bench["liftPictureMegapixels"] as? Double ?? .infinity, 24.5, "the lifted picture passed its budget: \(bench)")
    }

    /// The data-safety review's checks: a save mid-drag reads every stroke where it was; an Undo
    /// mid-drag can't crash or bring back what it took; a move undoes and redoes; a lift put down
    /// where it was makes no step to undo.
    func testALassoMoveKeepsThePageSafe() throws {
        continueAfterFailure = false
        let store = try store()
        _ = launch(store, name: "safety", open: "bench-seed,lasso-safety")
        wait("the safety checks", timeout: 60) { json(".safety.json")["done"] as? Bool == true }
        let r = json(".safety.json")
        let strokes = r["strokes"] as? Int ?? -1
        XCTAssertGreaterThan(strokes, 100)
        XCTAssertEqual(r["midDragStrokes"] as? Int, strokes, "mid-drag, a save sees every stroke: \(r)")
        XCTAssertEqual(r["midDragKeepsBounds"] as? Bool, true)
        XCTAssertEqual(r["afterUndoTexts"] as? Int, (r["texts"] as? Int ?? 0) - 1, "Undo took back the box added last")
        XCTAssertEqual(r["afterUndoStrokes"] as? Int, strokes, "and no stroke was lost or came back twice")
        XCTAssertEqual(r["afterUndoKeepsBounds"] as? Bool, true)
        let moved = r["movedBy"] as? [Double] ?? []
        XCTAssertEqual(moved.count, 4)
        // The ink's left and bottom edges are the boxes' writing (the writing above them stays put).
        XCTAssertEqual(moved.first ?? 0, -10, accuracy: 1)
        XCTAssertEqual(moved.count > 3 ? moved[3] : 0, 70, accuracy: 1)
        XCTAssertEqual(r["undoPutsBack"] as? Bool, true)
        XCTAssertEqual(r["redoMovesAgain"] as? Bool, true)
        XCTAssertEqual(r["tapChangesNothing"] as? Bool, true)
        XCTAssertEqual(r["tapMadeNoStep"] as? Bool, true)
        XCTAssertEqual(r["canvasStrokes"] as? Int, strokes)
    }
}
