import XCTest

/// A stroke kept on the Bible's page lays out nothing (lane N1, docs/lanes/n1-verse-blocks.md): on a
/// well-used Romans 8 (WOL_DEMO=seed-page: highlights, ink, rooms, margin sections, notes), a finger
/// standing in for the Pencil writes in a room, in a margin section and on the words, and the reader's
/// own counters (ReaderWork, in the writing layer's dump) show no chapter layout built, no text set,
/// no line laid out and no study-wide refresh for any of them; each stroke is kept where it was drawn.
/// Before N1 every one of those strokes built the chapter, set its text, laid out all of it (about 117
/// lines) and refreshed the whole app. Writing near a room's foot leaves it as sized (decision 233);
/// a stroke run past its foot shows the room down to it, its verse's spacing spliced in, the text never set. A control is queried after each step.
final class PageSaveUITests: XCTestCase {
    var app: XCUIApplication!
    var dump: URL!

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    var screen: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// The reader still answers: a real control is queried.
    func alive(_ step: String) {
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Romans ", "Go to a passage")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8) && picker.isHittable, "the reader answers after \(step)")
    }

    func latest() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func state(_ what: String, timeout: TimeInterval = 20, _ ok: ([String: Any]) -> Bool) -> [String: Any] {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let json = latest()
            if ok(json) { return json }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        shot("not seen: \(what)")
        XCTFail("not seen: \(what)\n\(latest())")
        return [:]
    }

    func rows(_ json: [String: Any], _ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }
    func frame(_ row: [String: Any]) -> [Double] { row["frame"] as? [Double] ?? [0, 0, 0, 0] }
    func strokes(_ row: [String: Any]) -> Int { row["strokes"] as? Int ?? 0 }
    /// A ReaderWork count from the dump.
    func work(_ json: [String: Any], _ name: String) -> Int { Int((json["work"] as? [String: [Double]])?[name]?.first ?? 0) }

    func write(_ x0: Double, _ x1: Double, _ y: Double) {
        point(x0, y).press(forDuration: 0.05, thenDragTo: point(x1, y + 3))
    }

    /// Nothing laid out for the chapter's text since `before`.
    func laidOutNothing(_ before: [String: Any], _ after: [String: Any], _ step: String, file: StaticString = #filePath, line: UInt = #line) {
        for name in ["layoutBuilds", "textSets", "textSplices", "linesLaidOut", "studyChanges"] {
            XCTAssertEqual(work(after, name), work(before, name), "\(name) after \(step)", file: file, line: line)
        }
    }

    func testAStrokeKeptOnThePageLaysOutNothing() throws {
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        let store = base + "-pagesave-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        dump = URL(fileURLWithPath: store).appending(path: "page-writing.json")
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "seed-page"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = dump.path
        app.launchEnvironment["WOL_WRITING_MARGIN"] = "note"
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1"
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        // The seeded chapter, its rooms and sections placed.
        _ = state("the seeded Romans 8", timeout: 180) { rows($0, "rooms").count >= 2 && rows($0, "sections").count >= 2 }
        alive("launch")
        sleep(4)
        var before = state("settled") { _ in true }
        guard let visible = before["visible"] as? [Double] else { return XCTFail("no visible area") }
        let top = visible[1] + 80, bottom = visible[1] + visible[3] - 80
        func shown(_ row: [String: Any]) -> Bool { let f = frame(row); return f[1] + f[3] * 0.3 > top && f[1] + f[3] * 0.6 < bottom }

        // 1. In a room: kept there, where it was drawn; nothing laid out.
        guard let room = rows(before, "rooms").first(where: shown) else { return XCTFail("no room on screen") }
        let r = frame(room), roomUID = room["uid"] as? String ?? ""
        write(r[0] + r[2] * 0.2, r[0] + r[2] * 0.5, r[1] + 20)
        var after = state("the stroke kept in the room") { j in rows(j, "rooms").contains { $0["uid"] as? String == roomUID && strokes($0) == strokes(room) + 1 } }
        alive("a stroke in a room")
        laidOutNothing(before, after, "a stroke in a room")
        XCTAssertGreaterThan(work(after, "opsCommitted"), work(before, "opsCommitted"), "kept as an op")
        shot("a stroke kept in a room")

        // 2. In a margin section: kept there; nothing laid out.
        before = after
        guard let section = rows(before, "sections").first(where: { shown($0) && ($0["folded"] as? Bool) != true }) else { return XCTFail("no section on screen") }
        let s = frame(section), sectionUID = section["uid"] as? String ?? ""
        write(s[0] + s[2] * 0.15, s[0] + s[2] * 0.6, s[1] + min(s[3] * 0.5, 40))
        after = state("the stroke kept in the section") { j in rows(j, "sections").contains { $0["uid"] as? String == sectionUID && strokes($0) == strokes(section) + 1 } }
        alive("a stroke in a section")
        laidOutNothing(before, after, "a stroke in a section")

        // 3. On the words: a mark kept; nothing laid out.
        before = after
        let verses = (before["verses"] as? [String: Double] ?? [:]).compactMap { k, v in Int(k).map { ($0, v) } }.sorted { $0.0 < $1.0 }
        let roomVerses = Set(rows(before, "rooms").compactMap { $0["end"] as? Int })
        guard let verse = verses.first(where: { $0.1 > top && $0.1 < bottom - 60 && !roomVerses.contains($0.0) }) else {
            return XCTFail("no verse on screen")
        }
        write(r[0] + r[2] * 0.15, r[0] + r[2] * 0.4, verse.1 + 12)
        after = state("the mark kept") { j in work(j, "inkMarksPlaced") > work(before, "inkMarksPlaced") }
        alive("a stroke on the words")
        laidOutNothing(before, after, "a stroke on the words")
        shot("a stroke kept on the words")

        // 4. Near the room's foot, inside it: kept there, the room the space he chose; nothing laid out
        //    (decision 233: writing never grows a room).
        before = after
        let sized = rows(before, "rooms").first { $0["uid"] as? String == roomUID } ?? room
        let g = frame(sized)
        write(g[0] + g[2] * 0.2, g[0] + g[2] * 0.5, g[1] + g[3] - 12)
        after = state("the stroke near the foot kept in the room") { j in rows(j, "rooms").contains { $0["uid"] as? String == roomUID && strokes($0) == strokes(sized) + 1 } }
        alive("a stroke near the room's foot")
        laidOutNothing(before, after, "a stroke near the room's foot")
        let kept = rows(after, "rooms").first { $0["uid"] as? String == roomUID } ?? sized
        XCTAssertEqual(frame(kept)[3], g[3], accuracy: 0.5, "writing near its foot doesn't grow the room")

        // 5. A stroke begun in the room that runs past its foot: the room shows down to it on lift, so the
        //    ink is never hidden; its verse's spacing is spliced in, the text never set.
        before = after
        point(g[0] + g[2] * 0.3, g[1] + g[3] - 10).press(forDuration: 0.05, thenDragTo: point(g[0] + g[2] * 0.4, g[1] + g[3] + 14))
        after = state("the room grown") { j in rows(j, "rooms").contains { $0["uid"] as? String == roomUID && frame($0)[3] > g[3] } }
        alive("the room grown")
        XCTAssertEqual(work(after, "textSets"), work(before, "textSets"), "the text isn't set again when a room grows")
        XCTAssertGreaterThan(work(after, "textSplices"), work(before, "textSplices"), "its spacing is spliced in")
        print("PAGE SAVE: room growth laid out \(work(after, "linesLaidOut") - work(before, "linesLaidOut")) lines")
        shot("the room grown")
    }
}
