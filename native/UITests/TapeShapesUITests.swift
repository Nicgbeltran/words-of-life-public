import XCTest

/// The Tape and Shapes tools and dotted paper in the iPad's drawing box, by touch (docs/native-plan.md
/// decision 76): a rectangle dragged out with the Shapes tool, a strip of tape laid across the page,
/// a tap on the tape lifting it and a second laying it down, the lasso taking the shape and the
/// Object Menu filling it, Erase Tape Only taking the tape and leaving the shape, Undo, and dotted
/// paper. Touches draw as Apple Pencil would (the simulator's fingers write until a Pencil is seen).
/// The box's state is read from WOL_DRAWING_DUMP.
final class TapeShapesUITests: XCTestCase {
    var dump: URL!

    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func json() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func shapes() -> [[String: Any]] { json()["shapes"] as? [[String: Any]] ?? [] }
    func tapes() -> [[String: Any]] { json()["tapes"] as? [[String: Any]] ?? [] }
    func revealed() -> Int { json()["revealed"] as? Int ?? -1 }

    func wait(_ what: String, timeout: TimeInterval = 8, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — shapes \(shapes().count), tapes \(tapes().count), revealed \(revealed()), mode \(json()["mode"] ?? "")")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func at(_ app: XCUIApplication, _ x: Double, _ y: Double) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    func testTapeAndShapesByTouch() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "tape-dump.json")
        try? FileManager.default.removeItem(at: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()

        // 1. The Shapes tool, Rectangle, dragged out on the page below the sample's writing.
        let shapesTool = app.buttons["Shapes (draw one and it's made clean, or drag one out)"]
        XCTAssertTrue(shapesTool.waitForExistence(timeout: 30))
        sleep(3)
        shapesTool.tap()
        wait("the Shapes tool") { (json()["mode"] as? String) == "shapes" }
        app.buttons["shapeKind"].tap()
        let rectangle = app.buttons["Rectangle"].firstMatch
        XCTAssertTrue(rectangle.waitForExistence(timeout: 5), "no Rectangle in the shape menu")
        rectangle.tap()
        at(app, 0.66, 0.62).press(forDuration: 0.05, thenDragTo: at(app, 0.86, 0.68))
        wait("a rectangle") { shapes().count == 1 }
        XCTAssertEqual(shapes()[0]["kind"] as? String, "rect")
        XCTAssertEqual((shapes()[0]["points"] as? [[Double]])?.count, 4)
        shot("a rectangle")

        // 2. The Tape tool: a strip laid across the page, straight.
        app.buttons["Tape (hide words to learn them; tap tape to see under it)"].tap()
        wait("the Tape tool") { (json()["mode"] as? String) == "tape" }
        at(app, 0.6, 0.76).press(forDuration: 0.05, thenDragTo: at(app, 0.92, 0.765))
        wait("a tape") { tapes().count == 1 }
        let line = tapes()[0]["points"] as? [[Double]] ?? []
        XCTAssertEqual(line.count, 2)
        XCTAssertEqual(line.first?[1], line.last?[1], "straight tape is made level")
        shot("tape down")

        // 3. A tap on the tape lifts it; a second lays it down again (nothing saved).
        at(app, 0.76, 0.762).tap()
        wait("lifted") { revealed() == 1 }
        shot("tape lifted")
        at(app, 0.76, 0.762).tap()
        wait("laid down") { revealed() == 0 }
        XCTAssertEqual(tapes().count, 1, "a tap lays no tape")

        // 4. The lasso (a rectangle) round the shape; the Object Menu's fill.
        app.buttons["Lasso (select to move, resize, turn or recolour)"].tap()
        let rectangleLasso = app.buttons["Rectangle"].firstMatch
        if rectangleLasso.waitForExistence(timeout: 3) { rectangleLasso.tap() }
        at(app, 0.63, 0.58).press(forDuration: 0.05, thenDragTo: at(app, 0.89, 0.71))
        wait("the shape chosen") { (json()["selected"] as? Int) == 1 }
        let fill = app.buttons["shapeFill"].firstMatch
        XCTAssertTrue(fill.waitForExistence(timeout: 5), "no fill in the Object Menu")
        fill.tap()
        let ink = app.buttons["Ink"].firstMatch
        XCTAssertTrue(ink.waitForExistence(timeout: 5))
        ink.tap()
        wait("filled") { (shapes().first?["fill"] as? String) != nil }
        shot("filled")

        // 4b. The shape and the tape together, duplicated: both copies come, both chosen (the
        // review's finding: the tape's copy was dropped from the selection); Undo takes both back.
        at(app, 0.58, 0.57).press(forDuration: 0.05, thenDragTo: at(app, 0.95, 0.8))
        wait("shape and tape chosen") { (json()["selected"] as? Int) == 2 }
        // The toolbar's Duplicate when it's in sight (the row scrolls), else the Object Menu's More.
        if !tapVisible(app, "Duplicate") {
            tapVisible(app, "More")
            sleep(1)
            XCTAssertTrue(tapVisible(app, "Duplicate"), "no Duplicate to press")
        }
        wait("duplicated") { shapes().count == 2 && tapes().count == 2 }
        wait("both copies chosen") { (json()["selected"] as? Int) == 2 }
        shot("duplicated")
        app.buttons["Undo"].firstMatch.tap()
        wait("one step back") { shapes().count == 1 && tapes().count == 1 }

        // 5. Erase Tape Only: a sweep across both takes the tape and leaves the shape.
        app.buttons["Eraser"].tap()
        let filter = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Erases'")).firstMatch
        XCTAssertTrue(filter.waitForExistence(timeout: 5))
        filter.tap()
        let tapeOnly = app.buttons["Tape Only"].firstMatch
        XCTAssertTrue(tapeOnly.waitForExistence(timeout: 5))
        tapeOnly.tap()
        at(app, 0.7, 0.6).press(forDuration: 0.05, thenDragTo: at(app, 0.72, 0.8))
        wait("the tape erased") { tapes().isEmpty }
        XCTAssertEqual(shapes().count, 1, "Tape Only leaves the shape")

        // 6. Undo brings the tape back.
        app.buttons["Undo"].firstMatch.tap()
        wait("undone") { tapes().count == 1 }

        // 6b. A text box under tape: a tap on the tape lifts it rather than choosing the words it
        // hides (the review's finding), even with the box chosen. High on the page, so typing in
        // the box doesn't scroll it up out of the way.
        app.buttons["Tape (hide words to learn them; tap tape to see under it)"].tap()
        at(app, 0.62, 0.42).press(forDuration: 0.05, thenDragTo: at(app, 0.92, 0.42))
        wait("a second tape") { tapes().count == 2 }
        app.buttons["Text (tap the page for a text box)"].tap()
        at(app, 0.7, 0.42).tap()
        let typing = app.textViews["Text box"]
        XCTAssertTrue(typing.waitForExistence(timeout: 5), "the Text tool made no box")
        typing.typeText("Hidden words")
        at(app, 0.95, 0.52).tap()
        wait("the box kept") { (json()["texts"] as? [Any])?.count == 1 && (json()["typing"] as? Bool) == false }
        at(app, 0.74, 0.42).tap()
        wait("lifted, not chosen") { revealed() == 1 && (json()["selected"] as? Int) == 0 }
        shot("tape over words, lifted")
        at(app, 0.74, 0.42).tap()
        wait("laid down") { revealed() == 0 }

        // 7. Dotted paper.
        let paper = app.buttons["Paper: plain"].firstMatch.exists ? app.buttons["Paper: plain"].firstMatch
            : app.buttons["drawingMore"]  // the narrow ⋯ (lane ni-ink)
        paper.tap()
        let dotted = app.buttons["Dotted"].firstMatch
        XCTAssertTrue(dotted.waitForExistence(timeout: 5), "no Dotted paper")
        dotted.tap()
        wait("dotted paper") { (json()["paper"] as? String) == "dotted" }
        shot("dotted paper")

        // 8. Save and close: the drawing goes into the note with its shape and tape. (Where the first
        // tape is, read now: the dump empties as the box closes.)
        let height = json()["height"] as? Double ?? 600, tape = tapes().first?["points"] as? [[Double]] ?? [[0, 0], [0, 0]]
        let save = app.buttons["saveAndClose"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForNonExistence(timeout: 10), "the box didn't close")
        sleep(2)
        shot("saved")

        // 9. The note's picture of it: the tape is down; a tap on it lifts it (GoodNotes' reveal
        // while reading), and a second lays it down; nothing opens the drawing box.
        let picture = app.descendants(matching: .any)["Tape over the writing"].firstMatch
        if !picture.waitForExistence(timeout: 20) {
            let tree = app.debugDescription.split(separator: "\n").filter { $0.localizedCaseInsensitiveContains("handwritten") || $0.localizedCaseInsensitiveContains("tape")
                || $0.localizedCaseInsensitiveContains("drawing") }
            XCTFail("the note's picture has no tape to tap; found: \(tree.joined(separator: " | "))")
            return
        }
        let f = picture.frame
        let spot = CGPoint(x: f.minX + f.width * (tape[0][0] + tape[1][0]) / 2 / 1000, y: f.minY + f.height * tape[0][1] / height)
        let down = pixel(spot)
        XCTAssertGreaterThan(down.0 - down.1, 40, "the tape is down (pink): \(down)")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.x, dy: spot.y)).tap()
        sleep(1)
        let up = pixel(spot)
        XCTAssertLessThan(up.0 - up.1, 30, "lifted, the paper shows: \(up)")
        XCTAssertFalse(app.buttons["saveAndClose"].exists, "a tap on tape doesn't open the drawing")
        shot("lifted in the note")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.x, dy: spot.y)).tap()
        sleep(1)
        XCTAssertGreaterThan(pixel(spot).0 - pixel(spot).1, 40, "laid down again")
    }

    /// Taps the first button with this label that's on screen (a menu's hidden items and a scrolled
    /// row's are left alone).
    @discardableResult
    func tapVisible(_ app: XCUIApplication, _ label: String) -> Bool {
        for e in app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
        where e.exists && e.frame.width > 0 && e.isHittable {
            e.tap()
            return true
        }
        return false
    }

    /// The screen's colour at a point (in points), from a screenshot.
    func pixel(_ p: CGPoint) -> (Int, Int, Int) {
        let image = XCUIScreen.main.screenshot().image
        guard let cg = image.cgImage, let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return (0, 0, 0) }
        let scale = CGFloat(cg.width) / image.size.width
        let x = Int(p.x * scale), y = Int(p.y * scale)
        ctx.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        guard let d = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return (0, 0, 0) }
        return (Int(d[0]), Int(d[1]), Int(d[2]))
    }
}
