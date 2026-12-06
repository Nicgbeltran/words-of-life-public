import XCTest

/// Make room by touch (lane 5; Model/PageWriting.swift, PageWritingSession.swift, PageWritingLayer.swift):
/// The author asked for room under a verse only when he wants it, as much as he chooses (2026-10-16).
/// Romans 8:2 selected: one tap on the selection bar's Make room opens as much kept room as the
/// verse wants (six lines; decision 105) under it and the bar goes; a stroke is written in it (the simulator's finger is the Pencil, `WOL_FINGER_IS_PENCIL=1`);
/// its grab handle dragged down grows it in whole lines; its ⋯ menu's Less room takes one line off;
/// after a relaunch the room is still there with its writing and size; turned to landscape and back
/// it stays; Remove room asks first (it has writing) and takes it off the page. A real control is
/// queried after each step.
///
/// The room's parts are inside the chapter's text view (one accessibility element), so the app
/// (DEBUG) writes where they are and what they hold to WOL_PAGE_WRITING_DUMP, as PageWritingUITests
/// reads it. A fresh study per run; NASB95 comes from this simulator copy's Documents/Import. Run
/// with TEST_RUNNER_WOL_QA_STORE and -parallel-testing-enabled NO.
final class MakeRoomUITests: XCTestCase {
    var app: XCUIApplication!
    var dump: URL!
    var store = ""
    var steps: [String] = []

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    var screen: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    /// A point on the screen (the dump's frames are in screen points).
    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// The step just taken, and the app still answering after it: a real control is queried.
    func alive(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        steps.append(step)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let running = app.state == .runningForeground
        let passage = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Romans 8")).firstMatch
        let answers = running && passage.waitForExistence(timeout: 8) && app.textViews.firstMatch.waitForExistence(timeout: 8)
        if !(running && answers) {
            shot("stopped after \(step)")
            XCTFail("the app \(running ? "stopped answering" : "stopped") after: \(steps.joined(separator: " › "))", file: file, line: line)
        }
    }

    /// What the writing layer last wrote, once `ok` holds (or nil after `timeout`).
    func state(_ what: String, timeout: TimeInterval = 10, quiet: Bool = false, _ ok: ([String: Any]) -> Bool) -> [String: Any]? {
        let end = Date().addingTimeInterval(timeout)
        var last: [String: Any] = [:]
        repeat {
            if let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                last = json
                if ok(json) { return json }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        if quiet { return nil }
        shot("not seen: \(what)")
        let attachment = XCTAttachment(string: "\(what)\n\(last)")
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("not seen: \(what)")
        return nil
    }

    func rooms(_ json: [String: Any]) -> [[String: Any]] { json["rooms"] as? [[String: Any]] ?? [] }
    func room(_ json: [String: Any]) -> [String: Any]? { rooms(json).first { $0["end"] as? Int == 2 } }
    func frame(_ row: [String: Any], _ key: String = "frame") -> [Double] { (row[key] as? [Double]) ?? [0, 0, 0, 0] }
    func strokes(_ row: [String: Any]) -> Int { row["strokes"] as? Int ?? 0 }
    func lines(_ row: [String: Any]) -> Int { row["lines"] as? Int ?? 0 }
    func centre(_ f: [Double]) -> XCUICoordinate { point(f[0] + f[2] / 2, f[1] + f[3] / 2) }

    func launch(select: Bool) {
        try? FileManager.default.removeItem(at: dump)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = select ? "wait,select=2,reveal" : "wait"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = dump.path
        app.launchEnvironment["WOL_WRITING_MARGIN"] = "note"
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1"
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        app.launch()
    }

    /// Waits until `element` is gone (waitForExistence returns at once while it's still there).
    func gone(_ element: XCUIElement, timeout: TimeInterval = 6) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    func testMakeRoomWriteDragLessRelaunchTurnAndRemove() throws {
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        store = base + "-room-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        dump = URL(fileURLWithPath: store).appending(path: "page-writing.json")
        XCUIDevice.shared.orientation = .portrait
        launch(select: true)

        // 1. Romans 8:2 selected: one tap on the bar's Make room (or More › Make room at the leanest
        // row) opens six lines, as much as one verse wants (decision 105).
        let bar = app.otherElements["selection-bar"]
        let colours = app.buttons["selection-highlight"]
        XCTAssertTrue(colours.waitForExistence(timeout: 180), "the selection bar on Romans 8:2")
        shot("the selection bar")
        let make = app.buttons["selection-makeRoom"]
        if make.waitForExistence(timeout: 3) {
            make.tap()
            // The first touch after launch can be lost: once more if no room came.
            if state("a room", timeout: 5, quiet: true, { self.room($0) != nil }) == nil, make.exists, make.isHittable { make.tap() }
        } else {
            let more = app.buttons["selection-more"]
            XCTAssertTrue(more.waitForExistence(timeout: 4), "the bar's More")
            more.tap()
            let item = app.buttons["Space to write"]
            XCTAssertTrue(item.waitForExistence(timeout: 4), "Make room under More")
            item.tap()
        }
        alive("Make room")
        XCTAssertTrue(gone(colours), "the selection bar goes once room is made")
        XCTAssertFalse(bar.exists, "no selection bar")
        guard var s = state("room under 8:2, 6 lines", { self.room($0).map { self.lines($0) == 6 } ?? false }), var r = room(s) else { return }
        let lineHeight = frame(r)[3] / 6
        XCTAssertGreaterThan(lineHeight, 20, "lines of space at the text's line height")
        XCTAssertEqual(r["ruled"] as? Int, 0, "blank space, no ruled lines (lane bible-space)")
        XCTAssertNotNil(r["handle"], "the grab handle")
        XCTAssertNotNil(r["menu"], "the ⋯ menu")
        shot("6 lines under 8:2")

        // 2. A stroke written in it is kept.
        let f = frame(r)
        let y = f[1] + lineHeight * 1.5
        point(f[0] + f[2] * 0.12, y).press(forDuration: 0.05, thenDragTo: point(f[0] + f[2] * 0.55, y + 3))
        alive("write in the room")
        guard let written = state("writing kept in the room", { self.room($0).map { self.strokes($0) > 0 } ?? false }) else { return }
        s = written
        r = room(s)!
        shot("written in the room")

        // 3. The handle dragged down about two and a half lines: it grows in whole lines (8 or 9).
        let handle = frame(r, "handle")
        let from = centre(handle)
        from.press(forDuration: 0.15, thenDragTo: point(handle[0] + handle[2] / 2, handle[1] + handle[3] / 2 + lineHeight * 2.6),
                   withVelocity: 300, thenHoldForDuration: 0.3)
        alive("drag the handle down")
        guard let grown = state("the room taller", { self.room($0).map { self.lines($0) >= 8 } ?? false }) else { return }
        r = room(grown)!
        let tall = lines(r)
        XCTAssertLessThanOrEqual(tall, 9, "snapped to whole lines from the distance dragged")
        XCTAssertEqual(strokes(r), 1, "the writing kept")
        XCTAssertGreaterThan(frame(r)[3], lineHeight * 7.5, "the room drawn taller")
        shot("dragged to \(tall) lines")

        // 4. Its ⋯ menu: Less room takes one line off.
        centre(frame(r, "menu")).tap()
        let less = app.buttons["Less room (−1 lines)"]
        if !less.waitForExistence(timeout: 4) { centre(frame(r, "menu")).tap() }
        XCTAssertTrue(less.waitForExistence(timeout: 4), "the room's menu")
        XCTAssertTrue(app.buttons["More room (+1 lines)"].exists)
        XCTAssertTrue(app.buttons["Remove room"].exists)
        shot("the room's menu")
        less.tap()
        alive("Less room")
        guard let smaller = state("one line less", { self.room($0).map { self.lines($0) == tall - 1 } ?? false }) else { return }
        XCTAssertEqual(strokes(room(smaller)!), 1)
        shot("less room")

        // 5. Relaunched: the room is still there, its size and its writing kept (kept room shows empty or not).
        app.terminate()
        launch(select: false)
        alive("relaunch")
        guard let back = state("the room after relaunch", timeout: 60, { self.room($0).map { self.lines($0) == tall - 1 && self.strokes($0) == 1 } ?? false }) else { return }
        shot("after relaunch")

        // 6. Turned to landscape and back: it stays.
        XCUIDevice.shared.orientation = .landscapeLeft
        alive("turn to landscape")
        _ = state("the room in landscape", { self.room($0).map { self.lines($0) == tall - 1 && self.strokes($0) == 1 } ?? false })
        shot("landscape")
        XCUIDevice.shared.orientation = .portrait
        alive("turn back to portrait")
        guard let upright = state("the room in portrait again", { self.room($0).map { self.lines($0) == tall - 1 && self.strokes($0) == 1 } ?? false }) else { return }
        _ = back

        // 7. Remove room: asked first (it has writing), then gone from the page.
        centre(frame(room(upright)!, "menu")).tap()
        let remove = app.buttons["Remove room"]
        if !remove.waitForExistence(timeout: 4) { centre(frame(room(upright)!, "menu")).tap() }
        XCTAssertTrue(remove.waitForExistence(timeout: 4), "the room's menu again")
        remove.tap()
        let confirm = app.alerts.buttons["Remove Room"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4), "asked first: it has writing")
        shot("remove room asks")
        confirm.tap()
        alive("remove room")
        _ = state("the room gone", { self.room($0) == nil })
        shot("room removed")
    }
}
