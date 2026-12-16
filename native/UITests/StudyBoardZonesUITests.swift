import XCTest

/// Lane study-board-zones on the iPad: Set Up Zones makes a zone (drag, name, chapters, Done), writing comes
/// back with the drawing box's own bars along the board's top, a touch in the new zone moves the writing
/// there, and a stroke that runs past the zone's edge is saved in that zone (where it began), past its edge,
/// with the zone it ran over untouched. Scratch study only (WOL_QA_STORE); finger strokes draw in the simulator.
final class StudyBoardZonesUITests: XCTestCase {
    var app: XCUIApplication!
    override func tearDown() { app?.terminate(); super.tearDown() }

    private func launch(demo: String = "board-zones", place: String? = nil, pencilOnly: Bool = false) throws {
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-zones-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = demo
        if let place { app.launchEnvironment["WOL_DEMO_PLACE"] = place }
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        // As after Apple Pencil has touched the box: a click is a finger, which doesn't write.
        if pencilOnly { app.launchEnvironment["WOL_PENCIL_ONLY"] = "1" }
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

    /// Types into a zone sheet field in place of what it holds (lane board-zones-pin: the sheet suggests the next
    /// chapter's name and number).
    private func replace(_ field: XCUIElement, _ text: String) {
        field.tap()
        let old = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count) + text)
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
        replace(name, "Beatitudes")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        replace(chapters, "5")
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
        let handle = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Size zone from the bottom right corner of Birth'")).firstMatch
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

    /// Lane board-zones-pin: a tap on empty board in Set Up Zones makes a zone of the least size, its sheet
    /// suggesting the next chapter no zone has (fails before: a tap did nothing, a small drag was refused).
    func testATapInSetUpZonesMakesTheLeastZoneForTheNextChapter() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        setUp.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        let origin = canvas.frame.origin
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: origin.x + 60, dy: origin.y + 320)).tap()
        let name = app.textFields["studyBoard.zone.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "a tap opens the zone sheet")
        XCTAssertEqual(name.value as? String, "Matthew 3", "the first chapter no zone has (Birth 1–2, the Sermon 5–7)")
        XCTAssertEqual(app.textFields["studyBoard.zone.chapters"].value as? String, "3")
        shot("zone-tap-sheet")
        app.buttons["studyBoard.zone.save"].tap()
        XCTAssertTrue(waitForSummary("Matthew 3=0@"), summary)
        let made = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Matthew 3=") })
        let frame = made.split(separator: "@")[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        XCTAssertEqual(Array(frame.dropFirst(2)), [200, 100], "the least size: \(made)")
        shot("zone-tap-made")
        setUp.tap()
    }

    /// The "Grip card" entry of the summary ("Grip card@480,380,w240"): its centre and width.
    private func gripCard() -> (x: Double, y: Double, w: Double)? { boardCard("Grip card") }

    /// A card's entry in the summary ("Zone card@530,190,w200"): its centre and width on the board.
    private func boardCard(_ title: String) -> (x: Double, y: Double, w: Double)? {
        guard let at = summary.range(of: title + "@") else { return nil }
        let parts = summary[at.upperBound...].split(separator: ",").prefix(3).map { $0.split(separator: ";").first.map(String.init) ?? "" }
        guard parts.count == 3, let x = Double(parts[0]), let y = Double(parts[1]), parts[2].hasPrefix("w"),
              let w = Double(parts[2].dropFirst()) else { return nil }
        return (x, y, w)
    }

    /// Lane board-card-grip (the author, 2026-12-07: "let me size it and it stays that way"): with the Pen off, the
    /// card's corner grip makes it half as big again, text and all, about its centre; the size is kept (the summary's width) and
    /// survives a zoom (fails before: no grip). With the Pen on in Book notes, fingers scrolling, the grip shows too
    /// (lane board-finger-cards: a finger sizes it there). That a tap or an unchanged width writes nothing is
    /// WaveFourStudyBoardTests'.
    func testACardsCornerGripSizesItAndItStaysThatSize() throws {
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        XCTAssertTrue(app.descendants(matching: .any)["studyBoard.cardGrip"].waitForExistence(timeout: 10), "with the Pen on, Book notes shows the grip")
        let pen = app.buttons["studyBoard.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 10))
        pen.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        let card = app.descendants(matching: .any)["studyBoard.card"].firstMatch
        let grip = app.descendants(matching: .any)["studyBoard.cardGrip"].firstMatch
        XCTAssertTrue(grip.waitForExistence(timeout: 10), "the grip with the Pen off")
        XCTAssertEqual(grip.label, "Size Grip card")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let before = card.frame
        shot("grip-before")
        let from = grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // Half as big again (twice as big runs past the board's edge in portrait beside Notes).
        from.press(forDuration: 0.15, thenDragTo: from.withOffset(CGVector(dx: before.width / 4, dy: before.height / 4)))
        XCTAssertTrue(waitForSummary(",w3"), summary)
        let sized = try XCTUnwrap(gripCard(), summary)
        XCTAssertEqual(sized.w, 360, accuracy: 16, summary)
        XCTAssertEqual(sized.x, 480, accuracy: 0.5, "sized about its centre: \(summary)")
        XCTAssertEqual(sized.y, 380, accuracy: 0.5, summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let after = card.frame
        shot("grip-after")
        XCTAssertEqual(after.width / before.width, sized.w / 240, accuracy: 0.06, "\(before) → \(after)")
        XCTAssertEqual((after.height / after.width) / (before.height / before.width), 1, accuracy: 0.05, "text and all: \(before) → \(after)")
        XCTAssertEqual(after.midX, before.midX, accuracy: 3); XCTAssertEqual(after.midY, before.midY, accuracy: 3)
        // A zoom keeps the size he gave it. The card's element keeps its laid-out frame under a scale (until the card
        // changes), so its size as drawn is read from the grip, on its drawn corner: twice the grip's offset from the
        // card's centre.
        func drawn() -> CGSize {
            let g = app.descendants(matching: .any)["studyBoard.cardGrip"].firstMatch.frame, c = card.frame
            return CGSize(width: (g.midX - c.midX) * 2, height: (g.midY - c.midY) * 2)
        }
        let at100 = drawn()
        XCTAssertEqual(at100.width, after.width, accuracy: 4, "the grip on the drawn corner: \(at100) \(after)")
        app.buttons["studyBoard.zoomOut"].tap()
        XCTAssertTrue(app.buttons["85%"].waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let at85 = drawn()
        XCTAssertEqual(at85.width / at100.width, 0.85, accuracy: 0.04, "\(at100) → \(at85)")
        XCTAssertEqual(at85.height / at100.height, 0.85, accuracy: 0.04, "\(at100) → \(at85)")
        XCTAssertEqual(gripCard()?.w, sized.w, summary)
    }

    /// Lane board-text-boxes (the author, 2026-12-15: "You add a box that you can do markdown on and resize and such"): with
    /// the Pen off, a double-tap on open board makes a card he types in; a tap outside keeps it, with no title asked for;
    /// its side re-wraps its words at the same type size, the other side staying; the trash removes it, Undo brings it back.
    func testATextCardIsTypedOnTheBoardSizedAndRemoved() throws {
        try launch(demo: "board-zones", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        let pen = app.buttons["studyBoard.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 10))
        pen.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let board = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        let open = board.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        // Under the zones and over the card, clear of the keyboard.
        let outside = board.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3))
        open.doubleTap()
        let editor = app.textViews["studyBoard.cardEditor"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "a card to type in: \(summary)")
        XCTAssertTrue(summary.contains("cards=;"), "nothing is on the board until he types: \(summary)")
        XCTAssertTrue(summary.contains("landing=none"), "a double-tap sets no landing point: \(summary)")
        shot("text-card-empty")
        app.typeText("Chosen in Him before the foundation of the world, holy and blameless before Him\n- to the praise of His glory")
        shot("text-card-typing")
        outside.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5), "a tap outside ends the typing")
        XCTAssertTrue(waitForSummary("Chosen in Him"), summary)
        XCTAssertTrue(summary.contains("landing=none"), "that tap does nothing else: \(summary)")
        let card = app.descendants(matching: .any)["studyBoard.textCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        shot("text-card-kept")

        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let side = app.descendants(matching: .any)["studyBoard.cardSide.right"].firstMatch
        XCTAssertTrue(side.waitForExistence(timeout: 5), "selected: its sides")
        XCTAssertTrue(app.buttons["studyBoard.cardBar.edit"].exists, "and its bar")
        shot("text-card-selected")
        let grip = side.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), before = side.frame, tall = before.height
        grip.press(forDuration: 0.15, thenDragTo: grip.withOffset(CGVector(dx: 90, dy: 0)))
        let z = boardZoom()
        XCTAssertTrue(waitForSummary(",w\(Int((240 + 90 / z) / 10))"), "wider by the drag: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertLessThan(app.descendants(matching: .any)["studyBoard.cardSide.right"].firstMatch.frame.height, tall, "its words re-wrapped onto fewer lines")
        shot("text-card-wider")

        // Again, by its bar, and the words it had are there.
        app.buttons["studyBoard.cardBar.edit"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains("praise of His glory") == true, "\(String(describing: editor.value))")
        outside.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))

        card.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let trash = app.buttons["studyBoard.cardBar.remove"]
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        trash.tap()
        XCTAssertTrue(waitForSummary("cards=;"), "removed: \(summary)")
        shot("text-card-removed")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "Undo on the line")
        undo.tap()
        XCTAssertTrue(waitForSummary("Chosen in Him"), "back: \(summary)")
    }

    /// Lane board-finger-cards (review 2026-12-10): with the Pen off, a finger's drag still moves a card, written once
    /// at the lift through the save the Pen-on finger now shares (`finishCardMove`); the grip's Pen-off size is
    /// testACardsCornerGripSizesItAndItStaysThatSize's.
    func testWithThePenOffAFingerStillMovesACard() throws {
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        let pen = app.buttons["studyBoard.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 10))
        pen.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        let card = app.descendants(matching: .any)["studyBoard.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let z = boardZoom()
        shot("penoff-card-move-before")
        let from = card.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 90, dy: 50)))
        let moved = try XCTUnwrap(waitForCard("Grip card", moved: (480, 380)), summary)
        XCTAssertEqual(moved.x, 480 + 90 / z, accuracy: 3, "moved by the drag: \(summary)")
        XCTAssertEqual(moved.y, 380 + 50 / z, accuracy: 3, summary)
        XCTAssertEqual(moved.w, 240, "its size kept")
        XCTAssertTrue(summary.contains("writing=none"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("penoff-card-move-after")
    }

    /// Lane board-card-shape: zooming out makes a card smaller as a whole; its height to width
    /// stays (fails before: the card's frame was `width * zoom` with fixed-point type, so its text re-wrapped
    /// and the card grew taller as it narrowed).
    func testACardKeepsItsShapeWhenZoomed() throws {
        // The board filling its tab, the card wholly in its view (a card partly out of view takes no touches and is
        // hidden from accessibility), the Pen off so the board's own layer is in front.
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("Grip card@480,380", timeout: 120), summary)
        let pen = app.buttons["studyBoard.pen"]
        XCTAssertTrue(pen.waitForExistence(timeout: 10))
        pen.tap()
        XCTAssertTrue(waitForSummary("writing=none"), summary)
        let card = app.descendants(matching: .any)["studyBoard.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the card shows")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let before = card.frame
        let zoomOut = app.buttons["studyBoard.zoomOut"]
        for _ in 0..<3 { zoomOut.tap() }
        XCTAssertTrue(app.buttons["55%"].waitForExistence(timeout: 5), "zoomed to 55%")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let after = card.frame
        shot("card-at-55")
        XCTAssertGreaterThan(before.width, 100, "\(before)"); XCTAssertGreaterThan(after.width, 20, "\(after)")
        // An element's frame here is the card's laid-out frame, which a zoom (a scale) leaves as it was until the card
        // changes; the screenshot shows it drawn at 55%. Its centre moves with the zoom, and its shape is what an
        // old card lost: narrowed to `width * zoom`, its words re-wrapped (2.9 times as tall for its width).
        XCTAssertLessThan(after.midX, before.midX - 20, "the card moved in with the zoom: \(before) → \(after)")
        let ratio = (after.height / after.width) / (before.height / before.width)
        XCTAssertEqual(ratio, 1, accuracy: 0.04, "the same shape: \(before) → \(after)")
    }

    /// Lane board-zones-pin: with the board in a tile beside Matthew 5 and verse 3 selected, the selection bar's
    /// Pin puts the verse in the Sermon on the Mount's zone (380…680 across), not on the board's top-left grid
    /// (fails before: the bar had no Pin; the board's own Pin put every card at the grid's top left).
    func testTheBarsPinPutsTheVerseInItsChaptersZone() throws {
        try launch(demo: "board-zones,board-beside,select=3", place: "Matthew 5")
        let pin = app.buttons["selection-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 120), "the bar's Pin while a board of Matthew shows")
        XCTAssertEqual(pin.label, "Pin to The King Has Come")
        // The board beside shows the selection in its Pin field's placeholder (lane board-add-verses).
        let field = app.textFields["studyBoard.pinField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the board's Pin field beside the Bible")
        XCTAssertEqual(field.placeholderValue, "Pin Matthew 5:3, or type verses", "the selection named")
        shot("bar-pin")
        shot("after-selection")
        pin.tap()
        XCTAssertTrue(waitForSummary("cards=Matthew 5:3@"), summary)
        let card = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("cards=") })
        let at = card.split(separator: "@").last?.split(separator: ",").compactMap { Double($0) } ?? []
        XCTAssertEqual(at.count, 2, String(card))
        XCTAssertTrue((380...680).contains(at.first ?? 0) && (40...260).contains(at.last ?? 0), "in the Sermon's zone: \(card)")
        XCTAssertTrue(summary.contains("message=Matthew 5:3 pinned to Sermon on the Mount"), summary)
        shot("bar-pin-pinned")
    }

    /// Decision 262 amended (the author, picking the auto zone): the bar's Pin on a chapter with no zone (Matthew 3)
    /// makes the zone "Matthew 3" at the least size that holds the card, with the card in it.
    func testTheBarsPinOnAChapterWithNoZoneMakesItsZone() throws {
        try launch(demo: "board-zones,board-beside,select=3", place: "Matthew 3")
        let pin = app.buttons["selection-pin"]
        XCTAssertTrue(pin.waitForExistence(timeout: 120), "the bar's Pin while a board of Matthew shows")
        pin.tap()
        XCTAssertTrue(waitForSummary("cards=Matthew 3:3@"), summary)
        let zone = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("Matthew 3=") }.map(String.init), "the zone made: \(summary)")
        let frame = zone.split(separator: "@").dropFirst().first?.split(separator: " ").first?.split(separator: ",").compactMap { Double($0) } ?? []
        XCTAssertEqual(Array(frame.suffix(2)), [280, 150], zone)
        let card = try XCTUnwrap(summary.split(separator: ";").first { $0.contains("cards=") })
        let at = card.split(separator: "@").last?.split(separator: ",").compactMap { Double($0) } ?? []
        XCTAssertEqual(frame.count, 4, zone); XCTAssertEqual(at.count, 2, String(card))
        if frame.count == 4, at.count == 2 {
            XCTAssertTrue((frame[0]...(frame[0] + frame[2])).contains(at[0]) && (frame[1]...(frame[1] + frame[3])).contains(at[1]), "in its zone: \(zone) \(card)")
        }
        XCTAssertTrue(summary.contains("message=Matthew 3:3 pinned to a new zone, Matthew 3"), summary)
        shot("bar-pin-auto-zone")
    }

    /// Lane board-zones-pin: a side handle moves that side only; on a zone with writing the top and left
    /// handles are dimmed and move nothing (they'd carry its ink across the board).
    func testASideHandleSizesOneSideAndAnInkedZonesTopLeftStays() throws {
        try launch()
        let setUp = app.buttons["studyBoard.setUpZones"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("Birth=2@40,40,300,200"), summary)
        setUp.tap()
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        func handle(_ label: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        // Birth's right side (the Sermon's right edge lies past the board's view in portrait; no handles are drawn there).
        let right = handle("Move the zone's right edge of Birth")
        XCTAssertTrue(right.waitForExistence(timeout: 10), "Birth's right side handle")
        shot("zone-handles")
        let r = right.frame
        at(r.midX, r.midY).press(forDuration: 0.2, thenDragTo: at(r.midX + 60, r.midY + 40))
        XCTAssertTrue(waitForSummary("Birth=2@40,40,360,200"), "only the right side moved, on a zone with ink: \(summary)")
        let corner = handle("Size zone from the top left corner of Birth")
        XCTAssertTrue(corner.waitForExistence(timeout: 10), "Birth's top-left handle, dimmed")
        let c = corner.frame
        at(c.midX, c.midY).press(forDuration: 0.2, thenDragTo: at(c.midX + 30, c.midY + 30))
        sleep(2)
        XCTAssertTrue(waitForSummary("Birth=2@40,40,360,200"), "a zone with ink keeps its top-left: \(summary)")
        XCTAssertTrue(waitForSummary("message=A zone with writing grows up or left"), "the dimmed handle says why: \(summary)")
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
            replace(field, name)
            let chapters = app.textFields["studyBoard.zone.chapters"]
            replace(chapters, chapter)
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
        replace(field, "Tools")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        replace(chapters, "12")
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
        replace(field, "Paged")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        replace(chapters, "13")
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

    /// Lane board-fill-pan (the author, 2026-12-07: "why so much empty space for whiteboard"): the board fills its tab
    /// to the foot, as a sermon's box does, with no empty band under it.
    func testTheBoardFillsItsTab() throws {
        try launch()
        XCTAssertTrue(app.buttons["studyBoard.setUpZones"].waitForExistence(timeout: 120), "the board opened")
        let canvas = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch
        XCTAssertTrue(canvas.waitForExistence(timeout: 8))
        let board = canvas.frame, window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(board.maxY, window.maxY - 60, "the board reaches the tab's foot: board \(board) window \(window)")
        XCTAssertGreaterThan(board.height, 560, "taller than the old 540 band: \(board)")
        shot("board-fills-its-tab")
    }

    /// Lane board-fill-pan (the author, 2026-12-07: "why can't I move unless pen is clicked off, I like how in the
    /// sermon, I can move with the pen option still enabled"): with the Pen on and fingers not writing, a finger's
    /// drag pans the board on a zone in Book notes, inside the zone written in and on the board round it, and the
    /// writing stays where it was; a tap still moves it; a finger writes nothing.
    func testAFingerPansTheBoardWithThePenOn() throws {
        try launch(pencilOnly: true)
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
        func zone(_ name: String) -> CGRect {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Write in \(name)")).firstMatch.frame
        }
        func pan() -> String {
            summary.components(separatedBy: "pan=").dropFirst().first?.components(separatedBy: ";").first ?? ""
        }
        func waitForPan(other than: String, timeout: TimeInterval = 8) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            repeat {
                if !pan().isEmpty, pan() != than { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            } while Date() < deadline
            return false
        }
        // How many strokes each holds, without the zones' frames (a pan never moves a zone on the board).
        func counts() -> [String] {
            summary.components(separatedBy: "; ").filter { $0.hasPrefix("Birth=") || $0.hasPrefix("Book notes=") || $0.hasPrefix("Sermon on the Mount=") }
                .map { $0.components(separatedBy: "@").first ?? $0 }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = counts()

        // Book notes, a finger dragged across Birth: the board pans and the writing stays in Book notes.
        let birth = zone("Birth")
        XCTAssertGreaterThan(birth.height, 20, "Birth's catcher in view: \(birth) board \(board)")
        var was = pan()
        at(birth.midX, birth.midY).press(forDuration: 0.05, thenDragTo: at(birth.midX - 80, birth.midY - 60))
        XCTAssertTrue(waitForPan(other: was), "a finger's drag on a zone panned the board: was \(was) \(summary)")
        XCTAssertTrue(summary.contains("writing=Book notes"), "the drag didn't move the writing: \(summary)")
        shot("finger-pan-book-notes")

        // A tap on Birth moves the writing there, as before.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let tapped = zone("Birth")
        at(tapped.midX, tapped.midY).tap()
        XCTAssertTrue(waitForSummary("writing=Birth"), "a tap moved the writing to Birth: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        // Inside the zone written in (its canvas lies where Birth's catcher was): the board pans, the writing stays.
        was = pan()
        at(tapped.midX, tapped.midY).press(forDuration: 0.05, thenDragTo: at(tapped.midX - 60, tapped.midY - 40))
        XCTAssertTrue(waitForPan(other: was), "a finger's drag in the zone written in panned the board: was \(was) \(summary)")
        XCTAssertTrue(summary.contains("writing=Birth"), "the writing stayed in Birth: \(summary)")
        shot("finger-pan-in-zone")

        // On the board round the zone: the board pans, the writing stays in Birth.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        was = pan()
        at(board.maxX - 60, board.maxY - 60).press(forDuration: 0.05, thenDragTo: at(board.maxX - 160, board.maxY - 140))
        XCTAssertTrue(waitForPan(other: was), "a finger's drag on the board round the zone panned it: was \(was) \(summary)")
        XCTAssertTrue(summary.contains("writing=Birth"), "the writing stayed in Birth: \(summary)")

        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(counts(), before, "a finger wrote nothing: \(summary)")
    }

    /// Lane board-add-verses: with the Pen on and pencil only, a finger tap on open board sets the landing point,
    /// inks nothing and keeps the writing in Book notes; typed passages land there and 140 below; a bad chapter
    /// stays in the field with its line; a tap on a zone moves the writing and sets no point; Pin with the field
    /// empty and nothing selected pins nothing; a tap on the cross clears the point.
    func testATypedPassageLandsWhereHeTapped() throws {
        try launch(pencilOnly: true)
        XCTAssertTrue(app.buttons["studyBoard.setUpZones"].waitForExistence(timeout: 120), "the board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes"), summary)
        XCTAssertTrue(waitForSummary("Birth=2@40,40,300,200"), summary)
        let field = app.textFields["studyBoard.pinField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the Pin field in the board's toolbar")
        XCTAssertEqual(field.label, "Type verses to pin")
        XCTAssertEqual(field.placeholderValue, "Verses to pin: Rom 8:28; Ps 23", "nothing selected")
        XCTAssertTrue(waitForSummary("landing=none"), summary)
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        func zone(_ name: String) -> CGRect {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Write in \(name)")).firstMatch.frame
        }
        func part(_ name: String) -> String {
            summary.components(separatedBy: name + "=").dropFirst().first?.components(separatedBy: ";").first ?? ""
        }
        func counts() -> [String] {
            summary.components(separatedBy: "; ").filter { $0.hasPrefix("Birth=") || $0.hasPrefix("Book notes=") || $0.hasPrefix("Sermon on the Mount=") }
                .map { $0.components(separatedBy: "@").first ?? $0 }
        }
        func card(_ title: String) -> [Double] {
            let list = part("cards").components(separatedBy: ",w")
            guard let hit = list.first(where: { $0.contains(title + "@") }) else { return [] }
            return hit.components(separatedBy: "@").last?.split(separator: ",").compactMap { Double($0) } ?? []
        }
        func cardCount() -> Int { part("cards").components(separatedBy: "@").count - 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        // The board's units on screen, from Birth's catcher (Birth is 40,40,300,200 on the board). The catcher is kept
        // to the part of the board the box's bars leave showing, so its top is cut off: measure from its foot (240).
        let birth = zone("Birth")
        XCTAssertGreaterThan(birth.height, 20, "Birth's catcher in view: \(birth)")
        let z = Double(birth.width) / 300
        func onScreen(_ x: Double, _ y: Double) -> XCUICoordinate { at(Double(birth.minX) + (x - 40) * z, Double(birth.maxY) + (y - 240) * z) }
        let before = counts()
        // Branch review: every toolbar button whole and on screen, the board upright beside Notes (before: 0244).
        func toolbarWhole(_ when: String) {
            let board = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
            for id in ["studyBoard.pinPassage", "studyBoard.addCard", "studyBoard.connect", "studyBoard.setUpZones", "studyBoard.pen",
                       "studyBoard.zoomOut", "studyBoard.zoomIn"] {
                let b = app.buttons[id]
                XCTAssertTrue(b.exists && b.isHittable, "\(id) on the toolbar, \(when)")
                XCTAssertTrue(b.frame.minX >= board.minX - 1 && b.frame.maxX <= board.maxX + 1, "\(id) whole, \(when): \(b.frame) board \(board)")
            }
            XCTAssertTrue(field.frame.minX >= board.minX - 1 && field.frame.maxX <= board.maxX + 1, "the field whole, \(when): \(field.frame)")
        }
        toolbarWhole("upright beside Notes")
        shot("pin-field-before")
        shot("after-0244-width")

        // A finger tap on open board below the zones (they end by 260; Book notes' ink is at 520).
        onScreen(160, 360).tap()
        let deadline = Date().addingTimeInterval(10)
        while (part("landing").isEmpty || part("landing") == "none"), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertNotEqual(part("landing"), "none", "the tap set the landing point: \(summary)")
        let landing = part("landing").split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(landing.count, 2, summary)
        if landing.count == 2 {
            XCTAssertEqual(landing[0], 160, accuracy: 12, "where he tapped: \(summary)"); XCTAssertEqual(landing[1], 360, accuracy: 12, summary)
        }
        XCTAssertTrue(summary.contains("writing=Book notes"), "the tap kept the writing in Book notes: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(counts(), before, "the finger inked nothing: \(summary)")

        // Typed passages land there and 140 below; no zone is made for their chapters.
        field.tap()
        field.typeText("Mt 3:1-2; 4:1\n")
        XCTAssertTrue(waitForSummary("Matthew 4:1@"), summary)
        let first = card("Matthew 3:1–2"), second = card("Matthew 4:1")
        XCTAssertEqual(first.count, 2, summary); XCTAssertEqual(second.count, 2, summary)
        if landing.count == 2, first.count == 2, second.count == 2 {
            XCTAssertEqual(first[0], landing[0].rounded(), accuracy: 1); XCTAssertEqual(first[1], landing[1].rounded(), accuracy: 1, summary)
            XCTAssertEqual(second[0], first[0], accuracy: 1); XCTAssertEqual(second[1], first[1] + 140, accuracy: 1, summary)
        }
        XCTAssertFalse(summary.contains("Matthew 3=") || summary.contains("Matthew 4="), "no zone made: \(summary)")
        XCTAssertTrue(summary.contains("pinned where you tapped"), summary)
        XCTAssertEqual((field.value as? String) ?? "", field.placeholderValue ?? "", "a clean Return empties the field")
        shot("pin-typed-landed")

        // A bad chapter stays in the field with its line; nothing more is pinned.
        field.tap()
        field.typeText("Mt 29:1\n")
        let problem = app.staticTexts["studyBoard.pinProblem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 8), "the problem line")
        XCTAssertEqual(problem.label, "Matthew has 28 chapters.")
        XCTAssertEqual(field.value as? String, "Mt 29:1")
        XCTAssertEqual(cardCount(), 2, summary)
        shot("pin-problem")

        // Pin with the field empty and nothing selected pins nothing.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7))
        app.buttons["studyBoard.pinPassage"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(cardCount(), 2, "an empty Pin pins nothing: \(summary)")
        XCTAssertFalse(problem.exists, "the line went with its text")

        // A tap on Birth (low in it: its top is under the box's bars) moves the writing there and leaves the landing point.
        let point = part("landing")
        onScreen(190, 220).tap()
        XCTAssertTrue(waitForSummary("writing=Birth"), summary)
        XCTAssertEqual(part("landing"), point, "a tap on a zone sets no point: \(summary)")

        // A tap on the cross (drawn at the next spot, 280 below the point) clears it.
        if landing.count == 2 {
            onScreen(landing[0], landing[1] + 280).tap()
            XCTAssertTrue(waitForSummary("landing=none"), "the cross cleared it: \(summary)")
            XCTAssertTrue(waitForSummary("writing=Book notes"), "and the tap moved the writing to Book notes, as before: \(summary)")
        }

        // A mode turned on never moves the toolbar (re-check of 0a63f5ea): Set Up Zones and Connect on, the field and
        // the buttons where they were, then off again.
        let setUp = app.buttons["studyBoard.setUpZones"], connect = app.buttons["studyBoard.connect"]
        let addCard = app.buttons["studyBoard.addCard"]
        let fieldAt = field.frame, addAt = addCard.frame, connectAt = connect.frame, setUpAt = setUp.frame
        let canvasAt = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
        setUp.tap()
        XCTAssertTrue(app.staticTexts["studyBoard.settingUpZones"].waitForExistence(timeout: 8), "Set Up Zones on: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(field.frame, fieldAt, "the field stayed")
        XCTAssertEqual(addCard.frame, addAt, "Text Card stayed")
        XCTAssertEqual(connect.frame, connectAt, "Connect stayed")
        XCTAssertEqual(setUp.frame.minY, setUpAt.minY, accuracy: 0.5, "Set Up Zones' row stayed")
        XCTAssertEqual(app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame.minY, canvasAt.minY, accuracy: 0.5, "the board stayed")
        toolbarWhole("Set Up Zones on")
        shot("after-0244-zones-on")
        setUp.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(app.staticTexts["studyBoard.settingUpZones"].exists, "Set Up Zones off")
        connect.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(field.frame, fieldAt, "Connect on: the field stayed")
        XCTAssertEqual(addCard.frame, addAt, "Connect on: Text Card stayed")
        XCTAssertEqual(app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame.minY, canvasAt.minY, accuracy: 0.5, "Connect on: the board stayed")
        connect.tap()  // Cancel Arrow
        RunLoop.current.run(until: Date().addingTimeInterval(1))

        // Landscape at the before picture's width (0237): every button whole.
        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        toolbarWhole("landscape")
        shot("after-0237-width")
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(2))

        // The board narrowed below 600 points (the line between the tiles dragged left): the field has its own row.
        let line = app.descendants(matching: .any)["tiles.line"].firstMatch
        if line.exists {
            let mid = line.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            mid.press(forDuration: 0.1, thenDragTo: mid.withOffset(CGVector(dx: -240, dy: 0)))
            _ = waitForSummary("pinRow=own", timeout: 6)
        }
        let row = part("pinRow")
        if row.hasPrefix("own") {
            XCTAssertLessThanOrEqual(field.frame.maxY, app.buttons["studyBoard.addCard"].frame.minY + 1, "the field above the buttons: \(row)")
        } else {
            XCTAssertLessThan(abs(field.frame.midY - app.buttons["studyBoard.addCard"].frame.midY), 12, "the field in the toolbar row: \(row)")
        }
        XCTAssertTrue(row.hasPrefix("own"), "below 600 points the field has its own row: \(row)")
        toolbarWhole("narrowed below 600 points")
        shot("pin-field-row-\(row.hasPrefix("own") ? "own" : "toolbar")")
    }

    /// Nothing he draws may vanish: a stroke begun in Book notes and dragged down past the board's bottom
    /// edge is kept in Book notes, and one begun in a zone near the board's foot and dragged past that edge
    /// is kept in the zone (its zone by touch-down), its ink where it went.
    func testAStrokeDraggedPastTheBoardsBottomEdgeIsKept() throws {
        try strokePastTheBoardsBottomEdge()
    }

    /// The same in landscape (the board fills the window's height there too, lane board-fill-pan).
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
        // The board fills its tab (lane board-fill-pan): only its padding lies under it to drag into.
        let below = min(board.maxY + 10, window.maxY - 2)
        XCTAssertGreaterThan(below, board.maxY + 4, "room under the board to drag into: board \(board) window \(window)")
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
        at(board.minX + 60, board.maxY - 240).press(forDuration: 0.1, thenDragTo: at(board.minX + 420, min(board.maxY + 60, window.maxY - 2)))
        let name = app.textFields["studyBoard.zone.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8), "the zone sheet asks its name and chapters")
        replace(name, "Foot")
        let chapters = app.textFields["studyBoard.zone.chapters"]
        replace(chapters, "8")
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
        let handle = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Size zone from the bottom right corner of Matthew 28'")).firstMatch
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
        // The fixture's ink fills zone 27 to its edges, so the corner grows it (decision 262: a resize never
        // cuts off ink the zone covers), then a drag back in stops where its ink reaches.
        at(h.midX, h.midY).press(forDuration: 0.2, thenDragTo: at(h.midX + 60, h.midY + 80))
        XCTAssertTrue(waitForSummary("Matthew 28=\(strokesBefore + 1)@4720,21900,1260,2080", timeout: 30), "resized by the corner drag: \(zone27()) \(summary.split(separator: ";").suffix(4).joined(separator: ";"))")
        let grown = handle.frame
        at(grown.midX, grown.midY).press(forDuration: 0.2, thenDragTo: at(grown.midX - 200, grown.midY - 150))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        // Its width stays (ink runs past the right edge); its height stops at the ink's foot (y..2060).
        XCTAssertTrue(summary.contains("Matthew 28=\(strokesBefore + 1)@4720,21900,1260,206"), "a drag in stops at its ink: \(zone27())")
        setUp.tap()
        XCTAssertTrue(app.staticTexts["studyBoard.settingUpZones"].waitForNonExistence(timeout: 15))
        XCTAssertEqual(zone27().split(separator: " ").filter { $0.hasPrefix("y") || $0.hasPrefix("x") }, inkBefore, "resizing never touches its ink")
        shot("massive-board-after")
    }

    // MARK: - Lane board-finger-cards: with the Pen on, a finger moves and sizes cards (decision 265)

    /// Where a point of the board is on the screen, from a zone's catcher ("Write in <zone>") and that zone's far
    /// corner on the board (its right and foot: the catcher's top and left can be cut off by the bars or the view).
    private func boardToScreen(zone: String, right: Double, foot: Double, width: Double) -> (Double, Double) -> XCUICoordinate {
        let r = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Write in \(zone)")).firstMatch.frame
        let z = Double(r.width) / width
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        return { x, y in
            screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: Double(r.maxX) + (x - right) * z, dy: Double(r.maxY) + (y - foot) * z))
        }
    }

    private func boardZoom() -> Double {
        Double(summary.components(separatedBy: "zoom=").dropFirst().first?.split(separator: " ").first ?? "") ?? 1
    }

    private func inkCounts() -> [String] {
        summary.components(separatedBy: "; ").filter { $0.hasPrefix("Birth=") || $0.hasPrefix("Book notes=") || $0.hasPrefix("Sermon on the Mount=") }
            .map { $0.components(separatedBy: "@").first ?? $0 }
    }

    private func waitForCard(_ title: String, moved from: (x: Double, y: Double), timeout: TimeInterval = 10) -> (x: Double, y: Double, w: Double)? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let c = boardCard(title), abs(c.x - from.x) > 0.5 || abs(c.y - from.y) > 0.5 { return c }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < deadline
        return boardCard(title)
    }

    private func fingerRadius() -> String {
        summary.components(separatedBy: "radius=").dropFirst().first?.components(separatedBy: ";").first ?? "?"
    }

    /// A: with the Pen on in Book notes, fingers scrolling, a finger's drag from a card moves it by the drag, written
    /// once at the lift; the writing stays in Book notes and nothing is inked (fails before: the finger scrolled
    /// Book notes' canvas, the card stayed).
    func testAFingerMovesACardUnderBookNotes() throws {
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        XCTAssertTrue(waitForSummary("Birth=2@"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = inkCounts(), z = boardZoom()
        let at = boardToScreen(zone: "Birth", right: 340, foot: 240, width: 300)
        shot("finger-card-move-before")
        at(470, 390).press(forDuration: 0.05, thenDragTo: at(470, 390).withOffset(CGVector(dx: 100, dy: 60)))
        let moved = try XCTUnwrap(waitForCard("Grip card", moved: (480, 380)), summary)
        print("board-finger-cards UI: Book notes move to \(moved), zoom \(z), finger radius \(fingerRadius())")
        XCTAssertEqual(moved.x, 480 + 100 / z, accuracy: 3, "moved by the drag: \(summary)")
        XCTAssertEqual(moved.y, 380 + 60 / z, accuracy: 3, summary)
        XCTAssertEqual(moved.w, 240, "its size kept")
        XCTAssertTrue(summary.contains("writing=Book notes"), "the writing stayed: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("finger-card-move-after")
        XCTAssertEqual(inkCounts(), before, "the finger inked nothing: \(summary)")
    }

    /// B: with the Pen on in Book notes, the card's grip shows and a finger's drag on it makes the card half as big
    /// again about its centre (fails before: no grip under Book notes' canvas).
    func testAFingerSizesACardWithThePenOn() throws {
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        let grip = app.descendants(matching: .any)["studyBoard.cardGrip"].firstMatch
        XCTAssertTrue(grip.waitForExistence(timeout: 10), "the grip under Book notes, the Pen on")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = inkCounts(), g = grip.frame
        let card = app.descendants(matching: .any)["studyBoard.card"].firstMatch.frame
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let from = screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: g.midX, dy: g.midY))
        shot("finger-grip-before")
        // Half as big again, along the card's diagonal (as the Pen-off grip test).
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: card.width / 4, dy: card.height / 4)))
        XCTAssertTrue(waitForSummary("Grip card@480,380,w3"), summary)
        let sized = try XCTUnwrap(gripCard(), summary)
        print("board-finger-cards UI: Book notes grip to \(sized), finger radius \(fingerRadius())")
        XCTAssertEqual(sized.w, 360, accuracy: 16, summary)
        XCTAssertEqual(sized.x, 480, accuracy: 0.5, "sized about its centre: \(summary)")
        XCTAssertEqual(sized.y, 380, accuracy: 0.5, summary)
        XCTAssertTrue(summary.contains("writing=Book notes"), "the writing stayed: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("finger-grip-after")
        XCTAssertEqual(inkCounts(), before, "the finger inked nothing: \(summary)")
    }

    /// C (a guard): with the Pen on in Book notes, a finger's drag beside a card still pans the board and leaves the
    /// card; a 6-point drag on a card is a tap, which sets the landing point there and moves nothing.
    func testAFingerBesideACardStillPansAndATapOnItStillLands() throws {
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        XCTAssertTrue(waitForSummary("landing=none"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = inkCounts()
        func pan() -> String { summary.components(separatedBy: "pan=").dropFirst().first?.components(separatedBy: ";").first ?? "" }
        let was = pan(), z = boardZoom()
        let at = boardToScreen(zone: "Birth", right: 340, foot: 240, width: 300)
        // Beside the card (it spans about 360-600 across): open board left of it, under the zones. Slowly, held at the
        // end, so the canvas doesn't coast on.
        at(250, 420).press(forDuration: 0.05, thenDragTo: at(250, 420).withOffset(CGVector(dx: -50, dy: -40)), withVelocity: 200, thenHoldForDuration: 0.5)
        let deadline = Date().addingTimeInterval(15)
        while pan() == was, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertNotEqual(pan(), was, "a drag beside the card panned the board: \(summary)")
        XCTAssertTrue(summary.contains("Grip card@480,380,w240"), "the card stayed: \(summary)")
        shot("finger-beside-card-panned")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        // The board's points moved by the pan (from 0,0 at the start).
        let moved = pan().split(separator: ",").compactMap { Double($0) }
        let dx = moved.count == 2 ? moved[0] / z : 0, dy = moved.count == 2 ? moved[1] / z : 0
        at(470 + dx, 395 + dy).press(forDuration: 0.05, thenDragTo: at(470 + dx, 395 + dy).withOffset(CGVector(dx: 6, dy: 0)))
        let tapped = Date().addingTimeInterval(10)
        func landing() -> String { summary.components(separatedBy: "landing=").dropFirst().first?.components(separatedBy: ";").first ?? "" }
        while landing() == "none" || landing().isEmpty, Date() < tapped { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        let point = landing().split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(point.count, 2, "a 6-point drag on the card is a tap: the landing point set: \(summary)")
        if point.count == 2 { XCTAssertEqual(point[0], 470, accuracy: 14, summary); XCTAssertEqual(point[1], 395, accuracy: 14, summary) }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("finger-tap-on-card-landing")
        XCTAssertTrue(summary.contains("Grip card@480,380,w240"), "the tap moved nothing: \(summary)")
        XCTAssertTrue(summary.contains("writing=Book notes"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(inkCounts(), before, "the finger inked nothing: \(summary)")
    }

    /// Review 2026-12-10, the catchers' touches: two fingers on a zone's catcher do what they did before the catchers
    /// heard several touches. Moved together they pan the board once; a pinch moves it only by the finger followed and, with
    /// the Pen on, doesn't zoom it (the same on main, run 2026-12-12: the zoom buttons do). Neither writes anything or moves
    /// the writing, and the catcher is left free: one finger pans after.
    func testTwoFingersOnAZonePanTheBoardAsBefore() throws {
        try launch(pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Birth=2@"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        func pan() -> CGPoint {
            let p = (summary.components(separatedBy: "pan=").dropFirst().first?.components(separatedBy: ";").first ?? "").split(separator: ",").compactMap { Double($0) }
            return p.count == 2 ? CGPoint(x: p[0], y: p[1]) : .zero
        }
        func birth() -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Write in Birth")).firstMatch }
        let before = inkCounts(), z = boardZoom()
        // Two fingers side by side, moved together: whatever moves, moves once and never zooms.
        var f = birth().frame, was = pan()
        twoFingers(from: (CGPoint(x: f.midX - 40, y: f.midY), CGPoint(x: f.midX + 40, y: f.midY)), by: CGVector(dx: -70, dy: -50))
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let dragged = pan()
        print("board-finger-cards UI: two-finger drag on Birth: pan \(was) -> \(dragged), zoom \(z) -> \(boardZoom()), \(summary.prefix(400))")
        shot("two-finger-pan-on-zone")
        XCTAssertEqual(dragged.x - was.x, -70, accuracy: 25, "the board followed two fingers: \(summary)")
        XCTAssertEqual(dragged.y - was.y, -50, accuracy: 25, summary)
        XCTAssertEqual(boardZoom(), z, accuracy: 0.03, "it didn't zoom")
        // A pinch.
        birth().pinch(withScale: 1.6, velocity: 1)
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        print("board-finger-cards UI: pinch on Birth: pan \(dragged) -> \(pan()), zoom \(z) -> \(boardZoom()), \(summary.prefix(400))")
        shot("pinch-on-zone")
        XCTAssertEqual(pan().x, dragged.x, accuracy: 60, "no jump: \(summary)")
        XCTAssertEqual(pan().y, dragged.y, accuracy: 60, summary)
        XCTAssertTrue(summary.contains("writing=Book notes"), "the writing stayed: \(summary)")
        // One finger after it.
        f = birth().frame; was = pan()
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        let from = screen.withOffset(CGVector(dx: f.midX, dy: f.midY))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: -40, dy: -30)), withVelocity: 200, thenHoldForDuration: 0.3)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertNotEqual(pan(), was, "one finger still pans: \(summary)")
        XCTAssertEqual(inkCounts(), before, "nothing inked: \(summary)")
    }

    /// Two fingers landing on a card under Book notes pan the board and leave the card where it was (the pitch's way to
    /// start a pan on a card, now that one finger there moves it).
    func testTwoFingersOnACardPanTheBoard() throws {
        try launch(demo: "board-zones,board-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = inkCounts()
        func pan() -> String { summary.components(separatedBy: "pan=").dropFirst().first?.components(separatedBy: ";").first ?? "" }
        let was = pan()
        let c = boardToScreen(zone: "Birth", right: 340, foot: 240, width: 300)(480, 380).screenPoint
        twoFingers(from: (CGPoint(x: c.x - 35, y: c.y), CGPoint(x: c.x + 35, y: c.y)), by: CGVector(dx: -60, dy: -50))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        shot("two-finger-pan-on-card")
        print("board-finger-cards UI: two-finger drag on a card: pan \(was) -> \(pan()), \(summary.prefix(300))")
        XCTAssertNotEqual(pan(), was, "two fingers on a card panned the board: \(summary)")
        XCTAssertTrue(summary.contains("Grip card@480,380,w240"), "the card stayed: \(summary)")
        XCTAssertEqual(inkCounts(), before, "nothing inked: \(summary)")
    }

    /// Two fingers down together, moved by `d` over half a second and lifted. XCUITest has a pinch and a rotation but no
    /// two-finger drag, so this goes through its own event record, as the pinch does underneath.
    private func twoFingers(from p: (CGPoint, CGPoint), by d: CGVector) {
        guard let pathType = NSClassFromString("XCPointerEventPath") as? NSObject.Type,
              let recordType = NSClassFromString("XCSynthesizedEventRecord") as? NSObject.Type else { return XCTFail("no event record") }
        typealias PointTime = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>?
        typealias MovePoint = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        func imp<T>(_ o: AnyObject, _ name: String, _ t: T.Type) -> T { unsafeBitCast(o.method(for: NSSelectorFromString(name)), to: t) }
        let alloc = NSSelectorFromString("alloc")
        func path(_ at: CGPoint) -> AnyObject? {
            guard let raw = pathType.perform(alloc)?.takeUnretainedValue() else { return nil }
            let begin = "initForTouchAtPoint:offset:"
            guard let made = imp(raw, begin, PointTime.self)(raw, NSSelectorFromString(begin), at, 0)?.takeUnretainedValue() else { return nil }
            for i in 1...20 {
                let k = Double(i) / 20
                let move = "moveToPoint:atOffset:"
                imp(made, move, MovePoint.self)(made, NSSelectorFromString(move), CGPoint(x: at.x + d.dx * k, y: at.y + d.dy * k), 0.05 + 0.5 * k)
            }
            let lift = "liftUpAtOffset:"
            imp(made, lift, Lift.self)(made, NSSelectorFromString(lift), 0.9)
            return made
        }
        guard let raw = recordType.perform(alloc)?.takeUnretainedValue(),
              let record = raw.perform(NSSelectorFromString("initWithName:"), with: "two-finger drag")?.takeUnretainedValue(),
              let a = path(p.0), let b = path(p.1) else { return XCTFail("no event paths") }
        for q in [a, b] { _ = record.perform(NSSelectorFromString("addPointerEventPath:"), with: q) }
        _ = record.perform(NSSelectorFromString("synthesizeWithError:"), with: nil)
    }

    /// D: a card lying in another zone moves under a finger with the Pen on, both while Book notes is written in and
    /// while a zone is; the writing stays where it was and nothing is inked (fails before: the zone's catcher took
    /// the finger and panned the board).
    func testAFingerMovesACardInAnotherZone() throws {
        try launch(demo: "board-zones,board-card,board-zone-card", pencilOnly: true)
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Zone card@530,190,w200"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let before = inkCounts(), z = boardZoom()
        var at = boardToScreen(zone: "Sermon on the Mount", right: 680, foot: 260, width: 300)
        shot("finger-zone-card-before")
        at(530, 200).press(forDuration: 0.05, thenDragTo: at(530, 200).withOffset(CGVector(dx: 40, dy: 30)))
        let first = try XCTUnwrap(waitForCard("Zone card", moved: (530, 190)), summary)
        print("board-finger-cards UI: zone card (Book notes) to \(first), finger radius \(fingerRadius())")
        XCTAssertEqual(first.x, 530 + 40 / z, accuracy: 3, "moved by the drag: \(summary)")
        XCTAssertEqual(first.y, 190 + 30 / z, accuracy: 3, summary)
        XCTAssertTrue(summary.contains("writing=Book notes"), "the writing stayed in Book notes: \(summary)")
        shot("finger-zone-card-after")

        // Writing in Birth: the card in Sermon on the Mount still moves, and the writing stays in Birth.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let birth = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Write in Birth")).firstMatch.frame
        XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: birth.midX, dy: birth.maxY - 30)).tap()
        XCTAssertTrue(waitForSummary("writing=Birth"), "a tap moved the writing to Birth: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let z2 = boardZoom()
        at = boardToScreen(zone: "Sermon on the Mount", right: 680, foot: 260, width: 300)
        at(first.x, first.y + 10).press(forDuration: 0.05, thenDragTo: at(first.x, first.y + 10).withOffset(CGVector(dx: -30, dy: -20)))
        let second = try XCTUnwrap(waitForCard("Zone card", moved: (first.x, first.y)), summary)
        XCTAssertEqual(second.x, first.x - 30 / z2, accuracy: 3, "moved while Birth is written in: \(summary)")
        XCTAssertEqual(second.y, first.y - 20 / z2, accuracy: 3, summary)
        XCTAssertTrue(summary.contains("writing=Birth"), "the writing stayed in Birth: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        shot("finger-zone-card-in-zone-mode")
        XCTAssertEqual(inkCounts(), before, "the finger inked nothing: \(summary)")
    }

    /// E (a guard): where a finger writes (no Apple Pencil seen), a finger's drag on a card inks, in Book notes and as
    /// the first stroke in another zone, and never moves the card; no grip shows under Book notes.
    func testAFingerThatWritesNeverTakesACard() throws {
        try launch(demo: "board-zones,board-card,board-zone-card")
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 120), summary)
        XCTAssertTrue(waitForSummary("Zone card@530,190,w200"), summary)
        XCTAssertTrue(waitForSummary("Grip card@480,380,w240"), summary)
        XCTAssertTrue(waitForSummary("Book notes=1"), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        XCTAssertFalse(app.descendants(matching: .any)["studyBoard.cardGrip"].exists, "no grip where a finger writes under Book notes")
        var at = boardToScreen(zone: "Birth", right: 340, foot: 240, width: 300)
        at(470, 390).press(forDuration: 0.05, thenDragTo: at(470, 390).withOffset(CGVector(dx: 100, dy: 60)))
        XCTAssertTrue(waitForSummary("Book notes=2"), "the finger inked in Book notes: \(summary)")
        XCTAssertTrue(summary.contains("Grip card@480,380,w240"), "the card stayed: \(summary)")
        shot("finger-writes-over-card")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        at = boardToScreen(zone: "Sermon on the Mount", right: 680, foot: 260, width: 300)
        at(530, 200).press(forDuration: 0.05, thenDragTo: at(530, 200).withOffset(CGVector(dx: 40, dy: 30)))
        XCTAssertTrue(waitForSummary("Sermon on the Mount=1@", timeout: 15), "the first stroke kept in the zone: \(summary)")
        XCTAssertTrue(summary.contains("Zone card@530,190,w200"), "the zone's card stayed: \(summary)")
    }

    /// F (the speed lane test, WOL_MASSIVE): on the massive board with the Pen on, fingers scrolling, four finger
    /// drags of a card under Book notes move it, stall the main thread no more than 0.1 s beyond four pans of the same
    /// length beside it, and run the box's body no more often (the pitch's test: more, and the drag offset moves to an
    /// @Observable the cards read). Measured against the pans, not against nothing: with the Pen on, XCUITest's own
    /// snapshot before each touch holds the app's main thread about 1.5 s on this board (PencilKit's accessibility
    /// walks the canvas's strokes; sampled 2026-12-10), for a pan as much as for a card, and a real finger takes none.
    /// What a card adds is its write at the lift: about 0.25 s here (a debug build in the simulator), the same write as the
    /// Pen-off drag's, as the board reads its near zones' ink again after any change; the drag itself adds nothing.
    func testTheMassiveBoardMovesACardWithoutAStall() throws {
        guard ProcessInfo.processInfo.environment["WOL_MASSIVE"] == "1" else { throw XCTSkip("the massive board runs with WOL_MASSIVE=1") }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-massive-cards-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        let dump = store + "/speed.txt"
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "board-massive"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        app.launchEnvironment["WOL_PENCIL_ONLY"] = "1"
        app.launchEnvironment["WOL_SPEED_DUMP"] = dump
        app.launch()
        XCTAssertTrue(app.buttons["studyBoard.pen"].waitForExistence(timeout: 400), "the massive board opened")
        XCTAssertTrue(waitForSummary("writing=Book notes", timeout: 90), summary)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)) }
        func lines() -> [[Substring]] { ((try? String(contentsOfFile: dump, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: " ") } }
        func stalls(from: TimeInterval, to: TimeInterval) -> [Double] {
            lines().compactMap { l -> Double? in
                guard l.count == 3, l[0] == "stall", let a = Double(l[1]), let b = Double(l[2]), b >= from, a <= to else { return nil }
                return b - a
            }
        }
        func bodies(from: TimeInterval, to: TimeInterval) -> Int {
            lines().filter { $0.count == 2 && $0[0] == "body" && (Double($0[1]).map { $0 >= from && $0 <= to } ?? false) }.count
        }
        let board = app.descendants(matching: .any)["studyBoard.canvas"].firstMatch.frame
        // To the cards by finger, as he would: Book notes' canvas scrolls and the board follows (the first cards sit in
        // the gaps under the first row of zones, from 1110, 3640). Slow drags, held at the end, so nothing coasts.
        for _ in 0..<7 {
            at(board.midX + 150, board.midY + 250).press(forDuration: 0.05, thenDragTo: at(board.midX - 150, board.midY - 250),
                                                       withVelocity: 400, thenHoldForDuration: 0.3)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let z = boardZoom()
        func pan() -> (x: Double, y: Double) {
            let p = (summary.components(separatedBy: "pan=").dropFirst().first?.components(separatedBy: ";").first ?? "").split(separator: ",").compactMap { Double($0) }
            return p.count == 2 ? (p[0], p[1]) : (0, 0)
        }
        // A card wholly in the board's view, from the summary's cards (title@x,y,wW: its centre on the board).
        let cards = (summary.components(separatedBy: "cards=").dropFirst().first?.components(separatedBy: ";").first ?? "")
            .split(separator: ",").map(String.init)
        var found: (title: String, x: Double, y: Double)?
        var k = 0
        while k + 2 < cards.count, found == nil {
            let head = cards[k].components(separatedBy: "@")
            if head.count == 2, let x = Double(head[1]), let y = Double(cards[k + 1]), cards[k + 2].hasPrefix("w") {
                let sx = board.minX + x * z + pan().x, sy = board.minY + y * z + pan().y
                if sx > board.minX + 160, sx < board.maxX - 380, sy > board.minY + 120, sy < board.maxY - 160 { found = (head[0], x, y) }
            }
            k += 3
        }
        let target = try XCTUnwrap(found, "a card wholly in the board's view after the pans: \(summary)")
        func cardAt() -> String { summary.components(separatedBy: target.title + "@").dropFirst().first?.components(separatedBy: ",w").first ?? "" }
        let was = cardAt(), p0 = pan()
        shot("massive-card-before")
        let moved = ProcessInfo.processInfo.systemUptime
        // No element read inside the measured stretch (each is another snapshot): the card's place is worked out from the
        // drags, which move it 240 points right in all.
        var c = CGPoint(x: board.minX + target.x * z + p0.x, y: board.minY + target.y * z + p0.y + 8)
        for (dx, dy) in [(60.0, 40.0), (60.0, -40.0), (60.0, 40.0), (60.0, -40.0)] {
            let t0 = ProcessInfo.processInfo.systemUptime
            at(c.x, c.y).press(forDuration: 0.05, thenDragTo: at(c.x + dx, c.y + dy), withVelocity: 600, thenHoldForDuration: 0.05)
            print(String(format: "massive board UI: card drag %.3f-%.3f from %.0f,%.0f", t0, ProcessInfo.processInfo.systemUptime, c.x, c.y))
            c = CGPoint(x: c.x + dx, y: c.y + dy)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        let moveEnd = ProcessInfo.processInfo.systemUptime
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(was, "\(Int(target.x)),\(Int(target.y))", summary)
        XCTAssertEqual(cardAt(), "\(Int(target.x + 240 / z)),\(Int(target.y))", "the four drags moved \(target.title) 240 points right: \(summary)")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        // Pans of the same length, on open board beside the card (Book notes' canvas scrolls; the board follows).
        let panned = ProcessInfo.processInfo.systemUptime
        let open = CGPoint(x: board.minX + 60, y: board.maxY - 80)
        for (dx, dy) in [(60.0, 40.0), (-60.0, 40.0), (60.0, -40.0), (-60.0, -40.0)] {
            at(open.x + 60, open.y - 40).press(forDuration: 0.05, thenDragTo: at(open.x + 60 + dx, open.y - 40 + dy), withVelocity: 600, thenHoldForDuration: 0.05)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        let panEnd = ProcessInfo.processInfo.systemUptime
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let moves = stalls(from: moved, to: moveEnd), pans = stalls(from: panned, to: panEnd)
        let moveBodies = bodies(from: moved, to: moveEnd), panBodies = bodies(from: panned, to: panEnd)
        print(String(format: "massive board UI: card moves %.1f s, stalls %@ s, box bodies %d; pans %.1f s, stalls %@ s, box bodies %d; card %@ -> %@",
                     moveEnd - moved, moves.map { String(format: "%.3f", $0) }.joined(separator: ","), moveBodies,
                     panEnd - panned, pans.map { String(format: "%.3f", $0) }.joined(separator: ","), panBodies,
                     "\(was)", cardAt()))
        print("massive board UI: summary \(summary)")
        print("massive board UI: stall lines \(lines().filter { $0.first == "stall" }.map { $0.joined(separator: " ") }.suffix(30))")
        shot("massive-card-after")
        XCTAssertLessThan((moves.max() ?? 0) - (pans.max() ?? 0), 0.1, "no card-move stall over 0.1 s beyond a pan's")
        XCTAssertLessThanOrEqual(moveBodies, panBodies + 4, "a card's drag runs the box's body no more than a pan")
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

    /// The massive board is built, closed and opens again on the iPad with its controls answering. How long that takes
    /// is SpeedUITests' to judge, on a settled Mac after the push (the author, 2026-12-13): here, beside three other
    /// simulators, a busy Mac failed landings for nothing. Printed all the same.
    func testOpeningTheMassiveBoardOnTheIPad() throws {
        guard ProcessInfo.processInfo.environment["WOL_MASSIVE"] == "1" else { throw XCTSkip("the massive board runs with WOL_MASSIVE=1") }
        let root = try XCTUnwrap(ProcessInfo.processInfo.environment["WOL_QA_STORE"] ?? ProcessInfo.processInfo.environment["TEST_RUNNER_WOL_QA_STORE"], "Name the scratch-store root")
        let store = root + "-board-massive-open-" + UUID().uuidString
        app = XCUIApplication()
        try MassiveBoard.build(app, store: store)
        app = XCUIApplication()
        let run = try MassiveBoard.reopen(app, store: store)
        print(String(format: "massive board UI: opened (asked to first drawn) in %.3f s; longest stall %.3f s", run.opened, run.stall))
        shot("massive-board-reopened")
    }
}

/// The massive board (Model/MassiveBoardFixture.swift) in a scratch study of its own, opened as it stands: what the
/// landing's test above and SpeedUITests' timing of it share.
enum MassiveBoard {
    /// Builds the board in a first launch and closes it with its writing off, so the next launch opens the board alone.
    static func build(_ app: XCUIApplication, store: String) throws {
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "board-massive"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_BOARD_SUMMARY"] = "1"
        app.launch()
        let pen = app.buttons["studyBoard.pen"], summary = app.staticTexts["studyBoard.inkSummary"]
        func says(_ words: String, within: TimeInterval) -> Bool {
            let deadline = Date().addingTimeInterval(within)
            repeat {
                if summary.exists, summary.label.contains(words) { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            } while Date() < deadline
            return false
        }
        XCTAssertTrue(pen.waitForExistence(timeout: 400), "the massive board built and opened")
        XCTAssertTrue(says("writing=Book notes", within: 90), "the board writes in Book notes once it is built")
        pen.tap()
        XCTAssertTrue(says("writing=none", within: 30), "the Pen's button turns the writing off")
        app.terminate()
    }

    /// A launch on that study that opens the board (WOL_DEMO=board-open). By the app's own meter: from the open asked
    /// for to the board first drawn, and the longest main-thread stall from the open to a second after.
    static func reopen(_ app: XCUIApplication, store: String) throws -> (opened: Double, stall: Double) {
        let dump = store + "/speed-open.txt"
        try? FileManager.default.removeItem(atPath: dump)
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
        return (drawn - asked, stalls.max() ?? 0)
    }
}
