import XCTest

/// Lane study-board-zones on the iPad: Set Up Zones makes a zone (drag, name, chapters, Done), writing comes
/// back with the drawing box's own bars along the board's top, a touch in the new zone moves the writing
/// there, and a stroke that runs past the zone's edge is saved in that zone (where it began), past its edge,
/// with the zone it ran over untouched. Scratch study only (WOL_QA_STORE); finger strokes draw in the simulator.
final class StudyBoardZonesUITests: XCTestCase {
    var app: XCUIApplication!
    override func tearDown() { app?.terminate(); super.tearDown() }

    private func launch() throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-zones-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "board-zones"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        app.launch()
    }

    private var summary: String { app.staticTexts["studyBoard.inkSummary"].label }

    private func waitForSummary(_ contains: String, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if app.staticTexts["studyBoard.inkSummary"].exists, summary.contains(contains) { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return false
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testSetUpAZoneThenWriteInItAndPastItsEdge() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        // No mode on: the iPad writes, with the drawing box's own bars on the board (Book notes to start).
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 10), "the box's Done along the board's top")
        shot("board-writing-book-notes")

        setUp.tap()
        XCTAssertTrue(app.staticTexts["studyBoard.settingUpZones"].waitForExistence(timeout: 8), "Setting up zones shows")
        XCTAssertTrue(waitForSummary("writing=none"), "Set Up Zones saved and closed the writing: \(summary)")
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        let origin = canvas.frame.origin
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate {
            screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: origin.x + x, dy: origin.y + y))
        }
        // Under the seeded zones (both end by y 260), clear of the box's bars once writing comes back.
        at(60, 300).press(forDuration: 0.1, thenDragTo: at(400, 500))
        let name = app.textFields["studyBoard.zone.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "the zone sheet asks its name and chapters")
        name.tap(); name.typeText("Beatitudes")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        chapters.tap(); chapters.typeText("5")
        app.buttons["studyBoard.zone.save"].tap()
        XCTAssertTrue(waitForSummary("Beatitudes=0@"), summary)
        // Where the drag's start landed on the board (the canvas element's frame isn't exactly the board's).
        let made = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Beatitudes=") })
        let frame = made.split(separator: "@")[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        XCTAssertEqual(frame.count, 4); XCTAssertEqual(Array(frame.dropFirst(2)), [340, 200], "the zone is the drag's size: \(made)")
        let dx = frame[0] - 60, dy = frame[1] - 300
        setUp.tap()  // Done
        XCTAssertTrue(app.staticTexts["studyBoard.settingUpZones"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(waitForSummary("writing=Book notes"), "leaving the mode brings the writing back: \(summary)")

        // A touch in the new zone moves the writing there; a stroke begun in it runs on past its foot.
        at(230 - dx, 400 - dy).tap()
        XCTAssertTrue(waitForSummary("writing=Beatitudes"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))  // the zone's canvas lays out and loads its page
        // Begun in the zone (100…440 across), ending past its right edge, still on the board.
        at(150 - dx, 420 - dy).press(forDuration: 0.05, thenDragTo: at(560 - dx, 470 - dy))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        shot("board-writing-zone")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        XCTAssertTrue(waitForSummary("Beatitudes=1@"), "the stroke is the zone's where it began: \(summary)")
        XCTAssertTrue(summary.contains("Sermon on the Mount=0@") && summary.contains("Book notes=1;"), "nothing else got it: \(summary)")
        let beat = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Beatitudes=") })
        let xs = try XCTUnwrap(beat.split(separator: " ").last { $0.hasPrefix("x") }).dropFirst().split(separator: ".").compactMap { Int($0) }
        XCTAssertEqual(xs.count, 2, String(beat))
        XCTAssertGreaterThan(xs.last ?? 0, 360, "ink past the zone's right edge (340 wide) stays where it was drawn: \(beat)")
        XCTAssertFalse(app.buttons["Save note"].exists, "Done leaves no empty note editor behind")
        shot("board-after-done")
        XCTAssertEqual(app.buttons["studyBoard.pen"].value as? String, "Off", "Done left the writing until Pen")
    }

    /// The first stroke in another zone is kept there (it used to only move the writing): from Book notes a
    /// stroke drawn straight into Birth lands in Birth (its two strokes become three) and the writing moves
    /// there; from Birth a stroke straight into the Sermon on the Mount lands in it; from there a stroke on the
    /// empty board lands in Book notes. A tap still only moves the writing.
    func testTheFirstStrokeInAnotherZoneIsKeptThere() throws {
        try launch()
        XCTAssertTrue(app.buttons["studyBoard.setUpZones"].waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        XCTAssertTrue(waitForSummary("Birth=2@"), summary)
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        let board = canvas.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate {
            screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        // Where the zones stand on screen, from the zone elements (Birth is the first, the Sermon on the Mount the second).
        func zone(_ name: String) -> CGRect {
            // By its label: the board's own identifier stands over its children's.
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Write in \(name)")).firstMatch.frame
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let birth = zone("Birth")
        XCTAssertGreaterThan(birth.height, 20, "Birth's catcher in view: \(birth) board \(board)")
        // Straight into Birth from Book notes: one stroke, no tap first.
        // Begun 6 points in from Birth's left edge: its ink then reaches further left than Birth's own (x 30).
        at(birth.minX + 6, birth.maxY - 30).press(forDuration: 0.05, thenDragTo: at(birth.minX + 150, birth.maxY - 10))
        XCTAssertTrue(waitForSummary("writing=Birth"), "the stroke took the writing to Birth: \(summary)")
        XCTAssertTrue(waitForSummary("Birth=3@"), "the first stroke in Birth is kept there: \(summary)")
        func range(_ zone: String, _ axis: String) -> [Int] {
            let line = summary.split(separator: ";").first { $0.contains(zone + "=") } ?? ""
            return line.split(separator: " ").first { $0.hasPrefix(axis) }.map { $0.dropFirst().split(separator: ".").compactMap { Int($0) } } ?? []
        }
        XCTAssertTrue((2...12).contains(range("Birth", "x").first ?? -1), "the kept stroke where it was drawn, 6 in from Birth's edge: \(summary)")
        shot("first-stroke-birth")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let sermon = zone("Sermon on the Mount")
        XCTAssertGreaterThan(sermon.height, 20, "the Sermon on the Mount's catcher in view: \(sermon)")
        at(sermon.minX + 30, sermon.maxY - 40).press(forDuration: 0.05, thenDragTo: at(sermon.minX + 150, sermon.maxY - 25))
        XCTAssertTrue(waitForSummary("writing=Sermon on the Mount"), summary)
        XCTAssertTrue(waitForSummary("Sermon on the Mount=1@"), "the first stroke in the Sermon on the Mount is kept there: \(summary)")
        // In the zone's own units where it was drawn: 30..150 across, 40..25 above its foot (220 tall).
        let sx = range("Sermon on the Mount", "x"), sy = range("Sermon on the Mount", "y")
        XCTAssertTrue(sx.count == 2 && abs(sx[0] - 30) <= 6 && abs(sx[1] - 150) <= 6, "kept where drawn across: \(sx) \(summary)")
        XCTAssertTrue(sy.count == 2 && abs(sy[0] - 180) <= 6 && abs(sy[1] - 195) <= 6, "kept where drawn down: \(sy) \(summary)")
        XCTAssertTrue(summary.contains("Birth=3@"), "Birth kept its three: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        // On the empty board, under the zones: Book notes.
        at(board.minX + 300, board.maxY - 60).press(forDuration: 0.05, thenDragTo: at(board.minX + 420, board.maxY - 40))
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        XCTAssertTrue(waitForSummary("Book notes=2;"), "the first stroke on Book notes is kept there: \(summary)")
        shot("first-stroke-book-notes")
        // A tap on Birth only moves the writing there.
        at(zone("Birth").midX, zone("Birth").midY).tap()
        XCTAssertTrue(waitForSummary("writing=Birth"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(summary.contains("Birth=3@") && summary.contains("Book notes=2;") && summary.contains("Sermon on the Mount=1@"),
                      "a tap writes nothing: \(summary)")
    }

    /// Set Up Zones: a zone's corner handle sizes it (Birth 300 x 200 dragged out by 60 x 40), its ink untouched.
    func testAZonesCornerHandleSizesIt() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("Birth=2@40,40,300,200"), summary)
        let before = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Birth=") }).split(separator: " ").filter { $0.hasPrefix("y") || $0.hasPrefix("x") }
        setUp.tap()
        let handle = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Size zone Birth'")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 10), "Birth's corner handle")
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        let h = handle.frame
        at(h.midX, h.midY).press(forDuration: 0.2, thenDragTo: at(h.midX + 60, h.midY + 40))
        XCTAssertTrue(waitForSummary("Birth=2@40,40,360,240"), "the corner drag sized the zone: \(summary)")
        let after = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Birth=") }).split(separator: " ").filter { $0.hasPrefix("y") || $0.hasPrefix("x") }
        XCTAssertEqual(after, before, "sizing never touches its ink")
        setUp.tap()
    }

    /// Overlapping zones (data-safety S3): writing in the zone on top, a stroke begun where it lies over the zone
    /// under it is the top zone's, never the one underneath (fails before: the lower zone's catcher lay over the
    /// written zone's canvas there and took the stroke).
    func testAStrokeInAnOverlapIsTheTopZones() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        let board = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: board.minX + x, dy: board.minY + y)) }
        func make(_ name: String, _ chapter: String, from: (Double, Double), to: (Double, Double)) {
            at(from.0, from.1).press(forDuration: 0.1, thenDragTo: at(to.0, to.1))
            let field = app.textFields["studyBoard.zone.name"]
            XCTAssertTrue(field.waitForExistence(timeout: 8), "the zone sheet for \(name)")
            field.tap(); field.typeText(name)
            let chapters = app.textFields["studyBoard.zone.chapters"]
            chapters.tap(); chapters.typeText(chapter)
            app.buttons["studyBoard.zone.save"].tap()
            XCTAssertTrue(waitForSummary(name + "=0@"), summary)
        }
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        make("Lower", "10", from: (60, 300), to: (360, 470))
        make("Upper", "11", from: (560, 520), to: (250, 380))  // made later: on top; dragged out from empty board
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        // Into Upper by a tap where it lies alone, then a stroke begun where it lies over Lower.
        at(500, 500).tap()
        XCTAssertTrue(waitForSummary("writing=Upper"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        at(290, 420).press(forDuration: 0.05, thenDragTo: at(340, 450))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        XCTAssertTrue(waitForSummary("Upper=1@"), "the stroke in the overlap is the top zone's: \(summary)")
        XCTAssertTrue(summary.contains("Lower=0@"), "the zone underneath got nothing: \(summary)")
    }

    /// Upright with Notes beside it, the board fits its tile: its right edge is short of the Notes tile, and the
    /// zoom controls are in reach at the toolbar's end. Zoomed out, a book's board goes down to 10%.
    func testTheBoardFitsItsTileUprightBesideNotes() throws {
        XCUIDevice.shared.orientation = .portrait
        try launch()
        XCTAssertTrue(app.buttons["studyBoard.setUpZones"].waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
        let notes = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Notes'")).allElementsBoundByIndex
            .map(\.frame).filter { $0.minX > 300 && $0.minY < 140 }.min { $0.minX < $1.minX }
        let tileEdge = try XCTUnwrap(notes, "the Notes tile's tab").minX
        XCTAssertLessThanOrEqual(canvas.maxX, tileEdge, "the board fits its tile: board \(canvas), Notes from \(tileEdge)")
        let zoomOut = app.buttons["studyBoard.zoomOut"], zoomIn = app.buttons["studyBoard.zoomIn"]
        XCTAssertTrue(zoomOut.isHittable && zoomIn.isHittable, "the zoom in reach upright: \(zoomOut.frame) \(zoomIn.frame)")
        XCTAssertLessThanOrEqual(zoomIn.frame.maxX, tileEdge)
        shot("board-upright-beside-notes")
        for _ in 0..<12 { zoomOut.tap() }
        XCTAssertTrue(waitForSummary("zoom=0.10"), "a book's board down to 10%: \(summary)")
        shot("board-at-ten-percent")
    }

    /// The drawing box's tools on a zone: Add room above and below grow the zone's frame with the page, its ink
    /// staying where it is on the board; Zone Pages › New Page writes a second page; Paper keeps a zone's
    /// paper; the Zoom Window opens along the foot of the zone's part in view, not cut off.
    func testTheBoxsToolsOnAZone() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        let board = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: board.minX + x, dy: board.minY + y)) }
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        at(60, 330).press(forDuration: 0.1, thenDragTo: at(420, 520))
        let field = app.textFields["studyBoard.zone.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap(); field.typeText("Tools")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        chapters.tap(); chapters.typeText("12")
        app.buttons["studyBoard.zone.save"].tap()
        XCTAssertTrue(waitForSummary("Tools=0@"), summary)
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        at(240, 500).tap()
        XCTAssertTrue(waitForSummary("writing=Tools"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        at(100, 440).press(forDuration: 0.05, thenDragTo: at(300, 470))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        // Where the zone stands and its ink, on the board (frame origin + the ink's range in the zone's units).
        func place() -> (frame: [Double], ys: [Double]) {
            let line = String(summary.split(separator: ";").first { $0.contains("Tools=") } ?? "")
            let frame = line.split(separator: "@").dropFirst().first.map { $0.split(separator: " ")[0].split(separator: ",").compactMap { Double($0) } } ?? []
            let ys = line.split(separator: " ").first { $0.hasPrefix("y") }.map { $0.dropFirst().split(separator: ".").compactMap { Double($0) } } ?? []
            return (frame, ys.count == 2 && frame.count == 4 ? ys.map { $0 + frame[1] } : [])
        }
        // After Done the writing is off until Pen; Pen opens Book notes, and a tap takes it to the zone.
        func writeInTools(_ x: Double, _ y: Double) {
            if summary.contains("writing=none") {
                app.buttons["studyBoard.pen"].tap()
                XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
            }
            at(x, y).tap()
            XCTAssertTrue(waitForSummary("writing=Tools"), summary)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
        func addRoom(_ side: String) {
            app.buttons["addRoom"].tap()
            let item = app.buttons["Add Room \(side)"]
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Add Room \(side) in the box's menu")
            item.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        }
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("Tools=1@"), summary)
        let before = place()
        XCTAssertEqual(before.frame.count, 4, summary); XCTAssertEqual(before.ys.count, 2, summary)
        writeInTools(240, 500)
        addRoom("Above")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        let above = place()
        XCTAssertEqual(above.frame[1], before.frame[1] - 300, accuracy: 1, "the zone grew up by the room added: \(summary)")
        XCTAssertEqual(above.frame[3], before.frame[3] + 300, accuracy: 1, summary)
        XCTAssertEqual(above.ys, before.ys, "its ink where it was on the board: \(summary)")
        shot("zone-room-above")
        // Below, from the zone again (its part in view is lower now: tap where the ink is).
        writeInTools(200, 455)
        addRoom("Below")
        // Paper: a zone's paper keeps its zone kind (the menu reads Lined after).
        let paper = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Paper'")).firstMatch
        if paper.waitForExistence(timeout: 3) {
            paper.tap()
            let lined = app.buttons["Lined"]
            if lined.waitForExistence(timeout: 3) { lined.tap() }
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Paper: lined'")).firstMatch.waitForExistence(timeout: 5), "a zone's paper lined")
        }
        // The Zoom Window opens along the foot of what shows of the zone.
        let zoomWindow = app.buttons["Zoom Window"].firstMatch
        if zoomWindow.waitForExistence(timeout: 3) {
            zoomWindow.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            shot("zone-zoom-window")
            zoomWindow.tap()
        }
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        let below = place()
        XCTAssertEqual(below.frame[1], above.frame[1], accuracy: 1, summary)
        XCTAssertEqual(below.frame[3], above.frame[3] + 300, accuracy: 1, "the zone grew down by the room added: \(summary)")
        XCTAssertEqual(below.ys, before.ys, "its ink where it was on the board: \(summary)")
        // Zone Pages › New Page: a second page, written on.
        writeInTools(200, 455)
        let pages = app.buttons["leaf.pages"].firstMatch
        XCTAssertTrue(pages.waitForExistence(timeout: 5), "the box's Zone Pages menu")
        XCTAssertEqual(pages.label, "Zone Pages")
        pages.tap()
        app.buttons["New Page"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        at(120, 470).press(forDuration: 0.05, thenDragTo: at(260, 480))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("Tools=2@"), "a stroke on the zone's second page: \(summary)")
    }

    /// Where a zone and its ink stand on the board: its frame, and its ink's top and bottom in board units.
    private func zonePlace(_ name: String) -> (frame: [Double], ys: [Double]) {
        let line = String(summary.split(separator: ";").first { $0.contains(name + "=") } ?? "")
        let frame = line.split(separator: "@").dropFirst().first.map { $0.split(separator: " ")[0].split(separator: ",").compactMap { Double($0) } } ?? []
        let ys = line.split(separator: " ").first { $0.hasPrefix("y") }.map { $0.dropFirst().split(separator: ".").compactMap { Double($0) } } ?? []
        return (frame, ys.count == 2 && frame.count == 4 ? ys.map { $0 + frame[1] } : [])
    }

    /// Add Room Above on a zone 40 from the board's top (Birth), which can't move its corner up 300: every stroke
    /// keeps its place on the board (fails before: the zone stayed and its ink shifted 300 down on the board).
    func testAddRoomAboveOnAZoneAtTheBoardsTopKeepsItsInk() throws {
        try launch()
        XCTAssertTrue(app.buttons["studyBoard.setUpZones"].waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        XCTAssertTrue(waitForSummary("Birth=2@40,40,300,200"), summary)
        let before = zonePlace("Birth")
        let birth = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Write in Birth'")).firstMatch.frame
        XCTAssertGreaterThan(birth.height, 10, "Birth's catcher in view: \(birth)")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: birth.midX, dy: birth.maxY - 8)).tap()
        XCTAssertTrue(waitForSummary("writing=Birth"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.buttons["addRoom"].tap()
        let above = app.buttons["Add Room Above"]
        XCTAssertTrue(above.waitForExistence(timeout: 5))
        if above.isEnabled { above.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9)).tap() }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let after = zonePlace("Birth")
        XCTAssertEqual(after.frame, before.frame, summary)
        XCTAssertEqual(after.ys, before.ys, "Birth's ink where it was on the board: \(summary)")
    }

    /// Add Room Above on a zone's second page grows that page and leaves the zone where it is, so the first page's
    /// ink (what the board draws) stays put (fails before: the zone's corner moved up 300, taking page 1's ink).
    func testAddRoomAboveOnAZonesSecondPageLeavesTheFirstPagesInk() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        let board = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: board.minX + x, dy: board.minY + y)) }
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        at(60, 330).press(forDuration: 0.1, thenDragTo: at(420, 520))
        let field = app.textFields["studyBoard.zone.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap(); field.typeText("Paged")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        chapters.tap(); chapters.typeText("13")
        app.buttons["studyBoard.zone.save"].tap()
        XCTAssertTrue(waitForSummary("Paged=0@"), summary)
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        at(240, 500).tap()
        XCTAssertTrue(waitForSummary("writing=Paged"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        at(100, 440).press(forDuration: 0.05, thenDragTo: at(300, 470))
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))  // saved at the lift
        XCTAssertTrue(waitForSummary("Paged=1@"), summary)
        let before = zonePlace("Paged")
        let pages = app.buttons["leaf.pages"].firstMatch
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        pages.tap()
        app.buttons["New Page"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        app.buttons["addRoom"].tap()
        let above = app.buttons["Add Room Above"]
        XCTAssertTrue(above.waitForExistence(timeout: 5))
        above.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let after = zonePlace("Paged")
        XCTAssertEqual(after.frame.first, before.frame.first); XCTAssertEqual(after.frame.dropFirst().first, before.frame.dropFirst().first, "the zone's corner stayed: \(summary)")
        XCTAssertEqual(after.ys, before.ys, "page 1's ink where it was on the board: \(summary)")
    }

    /// Nothing he draws may vanish: a stroke begun in Book notes and dragged down past the board's bottom
    /// edge is kept in Book notes, and one begun in a zone near the board's foot and dragged past that edge
    /// is kept in the zone (its zone by touch-down), its ink where it went.
    func testAStrokeDraggedPastTheBoardsBottomEdgeIsKept() throws {
        try strokePastTheBoardsBottomEdge()
    }

    /// The same in landscape, where the page round the board is taller than the window and scrolls.
    func testAStrokeDraggedPastTheBoardsBottomEdgeIsKeptInLandscape() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        try strokePastTheBoardsBottomEdge()
    }

    private func strokePastTheBoardsBottomEdge() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        let board = canvas.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate {
            screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        let window = app.windows.firstMatch.frame
        let below = min(board.maxY + 70, window.maxY - 10)
        XCTAssertGreaterThan(below, board.maxY + 20, "room under the board to drag into: board \(board) window \(window)")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        // Book notes: begun on the board, dragged down past its foot.
        at(board.minX + 520, board.maxY - 90).press(forDuration: 0.05, thenDragTo: at(board.minX + 560, below))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        shot("past-bottom-book-notes")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)

        // A zone at the board's foot (Set Up Zones, a drag), then a stroke begun in it and dragged past the board's foot.
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=none"), "Set Up Zones saved and closed the writing: \(summary)")
        XCTAssertTrue(summary.contains("Book notes=2;"), "the stroke dragged past the board's foot is kept in Book notes: \(summary)")
        at(board.minX + 60, board.maxY - 240).press(forDuration: 0.1, thenDragTo: at(board.minX + 420, board.maxY + 60))
        let name = app.textFields["studyBoard.zone.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "the zone sheet asks its name and chapters")
        name.tap(); name.typeText("Foot")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        chapters.tap(); chapters.typeText("8")
        app.buttons["studyBoard.zone.save"].tap()
        XCTAssertTrue(waitForSummary("Foot=0@"), summary)
        setUp.tap()  // Done
        XCTAssertTrue(waitForSummary("writing=Book notes"), "leaving the mode brings the writing back: \(summary)")
        at(board.minX + 200, board.maxY - 150).tap()
        XCTAssertTrue(waitForSummary("writing=Foot"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        at(board.minX + 150, board.maxY - 120).press(forDuration: 0.05, thenDragTo: at(board.minX + 220, below))
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        shot("past-bottom-zone")
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        XCTAssertTrue(waitForSummary("Foot=1@", timeout: 8), "the stroke begun in the zone and dragged past the board's foot is the zone's: \(summary)")
        let foot = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Foot=") })
        let ys = try XCTUnwrap(foot.split(separator: " ").first { $0.hasPrefix("y") }).dropFirst().split(separator: ".").compactMap { Int($0) }
        XCTAssertEqual(ys.count, 2, String(foot))
        XCTAssertGreaterThan(ys.last ?? 0, 150, "ink past the zone's foot (and the board's) stays where it was drawn: \(foot)")
        XCTAssertTrue(summary.contains("Book notes=2;"), "Book notes kept its two and got nothing more: \(summary)")
    }

    /// The massive board (Model/MassiveBoardFixture.swift, 107,068 strokes), opened scrolled to zone 27's
    /// corner: how long until the board answers, a stroke in zone 27 saved there, then Set Up Zones, a corner
    /// drag that sizes it, and Done, its ink untouched. Prints the times it measured.
    func testTheMassiveBoardWritesAndResizesZone27() throws {
        // Builds 107,068 strokes in the app first (about 30-60 s): run with TEST_RUNNER_WOL_MASSIVE=1.
        // Open on 2026-11-30: fails at the first Set Up Zones tap ("not hittable") on this board only.
        guard ProcessInfo.processInfo.environment["WOL_MASSIVE"] == "1" else { throw XCTSkip("the massive board runs with WOL_MASSIVE=1") }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-massive-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "board-massive"
        app.launchEnvironment["WOL_BOARD_PAN_ZONE"] = "27"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        let launched = Date()
        app.launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 300), "the massive board opened")
        let shown = Date().timeIntervalSince(launched)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 60), summary)
        let answering = Date().timeIntervalSince(launched)
        print(String(format: "massive board UI: board's controls %.1f s after launch (the fixture is built in that time), writing open %.1f s", shown, answering))
        shot("massive-board")
        func zone27() -> String { summary.split(separator: ";").first { $0.contains("Matthew 28=") }.map(String.init) ?? "" }
        let strokesBefore = Int(zone27().split(separator: "=")[1].split(separator: "@")[0]) ?? -1
        XCTAssertGreaterThan(strokesBefore, 0, zone27())
        // Its size handle's place, read in Set Up Zones.
        setUp.tap()
        let handle = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Size zone Matthew 28'")).firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 30), "zone 27's corner handle in view")
        let corner = handle.frame
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 30), summary)
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        at(corner.midX - 150, corner.midY - 120).tap()
        XCTAssertTrue(waitForSummary("writing=Matthew 28", timeout: 30), summary)
        // The board stays where it stood as the writing moves to a zone (lane leaf-tabs' refused landing,
        // 2026-12-05: it jumped to its top-left corner, and the stroke below landed in Matthew 1).
        XCTAssertFalse(summary.contains(" pan=0,0"), "the board's view didn't jump to its corner: \(summary.split(separator: ";").last ?? "")")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        XCTAssertTrue(summary.contains("Matthew 28=\(strokesBefore)@"), "the tap that took the writing there wrote nothing: \(zone27())")
        shot("massive-board-zone27-open")
        let wrote = Date()
        at(corner.midX - 260, corner.midY - 160).press(forDuration: 0.05, thenDragTo: at(corner.midX - 80, corner.midY - 140))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        app.buttons["saveAndClose"].tap()
        XCTAssertTrue(waitForSummary("Matthew 28=\(strokesBefore + 1)@", timeout: 30), "the stroke saved in zone 27: \(zone27())")
        print(String(format: "massive board UI: stroke to saved in zone 27 %.1f s (with the 0.5 s wait and Done)", Date().timeIntervalSince(wrote)))
        let inkBefore = zone27().split(separator: " ").filter { $0.hasPrefix("y") || $0.hasPrefix("x") }
        // Set Up Zones, the corner dragged in, Done: the zone smaller, its ink as it was.
        setUp.tap()
        XCTAssertTrue(handle.waitForExistence(timeout: 30))
        let h = handle.frame
        print("massive board UI: zone 27's handle at \(h)")
        shot("massive-board-handle")
        at(h.midX, h.midY).press(forDuration: 0.2, thenDragTo: at(h.midX - 200, h.midY - 150))
        XCTAssertTrue(waitForSummary("Matthew 28=\(strokesBefore + 1)@4720,21900,1000,1850", timeout: 30), "resized by the corner drag: \(zone27()) \(summary.split(separator: ";").suffix(4).joined(separator: ";"))")
        setUp.tap()
        XCTAssertTrue(app.staticTexts["studyBoard.settingUpZones"].waitForNonExistence(timeout: 15))
        XCTAssertEqual(zone27().split(separator: " ").filter { $0.hasPrefix("y") || $0.hasPrefix("x") }, inkBefore, "resizing never touches its ink")
        shot("massive-board-after")
    }

    /// The massive board pans and zooms with no main-thread stall over 0.1 s (target 3), by the app's own meter
    /// (SpeedMeter, WOL_SPEED_DUMP): writing off (Pen), four drags across the board by SpringBoard coordinates,
    /// the zoom buttons out and in, and a pinch. Nothing is asked of the app while it moves. Prints each stall.
    func testTheMassiveBoardPansAndZoomsWithoutAStall() throws {
        guard ProcessInfo.processInfo.environment["WOL_MASSIVE"] == "1" else { throw XCTSkip("the massive board runs with WOL_MASSIVE=1") }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-massive-speed-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        let dump = store + "/speed.txt"
        // Landscape: the board's zoom buttons in its toolbar's view.
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "board-massive"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        app.launchEnvironment["WOL_SPEED_DUMP"] = dump
        app.launch()
        let pen = app.buttons["studyBoard.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 400), "the massive board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 90), summary)
        pen.tap()  // writing off: a drag pans the board
        XCTAssertTrue(waitForSummary("writing=none", timeout: 30), summary)
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        let board = canvas.frame
        let minus = app.buttons["studyBoard.zoomOut"].frame, plus = app.buttons["studyBoard.zoomIn"].frame
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        func stalls(from: TimeInterval, to: TimeInterval) -> [Double] {
            ((try? String(contentsOfFile: dump, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { line -> Double? in
                let parts = line.split(separator: " ")
                guard parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to else { return nil }
                return b - a
            }
        }
        let panned = ProcessInfo.processInfo.systemUptime
        for (dx, dy) in [(-300.0, -250.0), (-300.0, -250.0), (250.0, 300.0), (-200.0, 150.0)] {
            at(board.midX, board.midY).press(forDuration: 0.05, thenDragTo: at(board.midX + dx, board.midY + dy), withVelocity: 600, thenHoldForDuration: 0.05)
        }
        let panEnd = ProcessInfo.processInfo.systemUptime
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let zoomed = ProcessInfo.processInfo.systemUptime
        for _ in 0..<3 { at(minus.midX, minus.midY).tap() }
        for _ in 0..<3 { at(plus.midX, plus.midY).tap() }
        canvas.pinch(withScale: 0.6, velocity: -0.8)
        let zoomEnd = ProcessInfo.processInfo.systemUptime
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let pans = stalls(from: panned, to: panEnd), zooms = stalls(from: zoomed, to: zoomEnd)
        print(String(format: "massive board UI: panning %.1f s, stalls %@ s; zooming %.1f s, stalls %@ s", panEnd - panned,
                     pans.map { String(format: "%.3f", $0) }.joined(separator: ","), zoomEnd - zoomed, zooms.map { String(format: "%.3f", $0) }.joined(separator: ",")))
        shot("massive-board-panned-zoomed")
        XCTAssertLessThan(pans.max() ?? 0, 0.1, "no pan stall over 0.1 s")
        XCTAssertLessThan(zooms.max() ?? 0, 0.1, "no zoom stall over 0.1 s")
    }

    /// Opening the massive board on the iPad (target 1.5 s): the board built in a first launch, then a second
    /// launch on that study opens it as it stands (WOL_DEMO=board-open). By the app's own meter: from the open
    /// asked for to the board first drawn, and the longest main-thread stall from the open to a second after.
    func testOpeningTheMassiveBoardOnTheIPad() throws {
        guard ProcessInfo.processInfo.environment["WOL_MASSIVE"] == "1" else { throw XCTSkip("the massive board runs with WOL_MASSIVE=1") }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-massive-open-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "board-massive"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["studyBoard.pen"].waitForExistence(timeout: 400), "the massive board built and opened")
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 90), summary)
        app.buttons["studyBoard.pen"].tap()  // writing off, so the second launch opens the board alone
        XCTAssertTrue(waitForSummary("writing=none", timeout: 30), summary)
        app.terminate()
        let dump = store + "/speed-open.txt"
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "wait,board-open"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        // No debug summary: it reads every page, which the board itself no longer does.
        app.launchEnvironment["WOL_SPEED_DUMP"] = dump
        app.launch()
        XCTAssertTrue(app.buttons["studyBoard.setUpZones"].waitForExistence(timeout: 120), "the board opened again")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let lines = ((try? String(contentsOfFile: dump, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: " ") }
        func mark(_ name: String) -> Double? { lines.first { $0.count == 3 && $0[0] == "mark" && $0[1] == name }.flatMap { Double($0[2]) } }
        let asked = try XCTUnwrap(mark("board-open"), "the open marked"), drawn = try XCTUnwrap(mark("board-drawn"), "the board drawn marked")
        let stalls = lines.compactMap { l -> Double? in
            guard l.count == 3, l[0] == "stall", let a = Double(l[1]), let b = Double(l[2]), b >= asked, a <= drawn + 1 else { return nil }
            return b - a
        }
        print(String(format: "massive board UI: opened (asked to first drawn) in %.3f s; longest stall %.3f s", drawn - asked, stalls.max() ?? 0))
        shot("massive-board-reopened")
        XCTAssertLessThan(drawn - asked, 1.5, "the iPad's target for opening the board")
    }
}
