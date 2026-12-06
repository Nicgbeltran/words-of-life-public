import XCTest

/// GoodNotes' other pens on the iPad, by touch (decision 79): the brush pen and the dashed pen drawn
/// by the app's own ink (PencilKit's drawing off), the pencil by PencilKit's pencil; a thickness
/// preset set to Dashed in its popover; the pen's settings opened by tapping the pen again; the
/// highlighter's Draw in Straight Line; Undo; PencilKit's precise eraser across a dashed line,
/// which comes back cut in two with every dash in place, and across its tail, which stays gone.
/// The strokes are read from WOL_DRAWING_DUMP.
final class PenUITests: XCTestCase {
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

    func strokes() -> [[String: Any]] { json()["strokes"] as? [[String: Any]] ?? [] }

    func wait(_ what: String, timeout: TimeInterval = 8, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("timed out: \(what) — strokes now \(strokes().map { "\($0["tool"] ?? "?") \($0["dash"] ?? "") \(($0["points"] as? [Any])?.count ?? 0)pts" })")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// Closes a popover with a tap beside it (on the chapter's side, so a tap that lands after it
    /// has closed writes nothing), again if the first didn't take.
    func dismiss(_ app: XCUIApplication, until closed: () -> Bool) {
        for _ in 0..<3 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.096)).tap()  // beside the chapter's title
            let end = Date().addingTimeInterval(2.5)
            while Date() < end {
                if closed() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            }
        }
        XCTFail("the popover stayed open")
    }

    /// A finger's stroke across the page, at a height (0 to 1 of the screen), slower than a flick.
    func write(_ app: XCUIApplication, at y: CGFloat, from x0: CGFloat = 0.6, to x1: CGFloat = 0.88, rise: CGFloat = 0.03) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y + rise)),
                   withVelocity: 500, thenHoldForDuration: 0)
    }

    func testTheNewPensByTouch() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "pens-dump.json")
        try? FileManager.default.removeItem(at: dump)
        try? FileManager.default.removeItem(atPath: dump.path + ".log")
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 30))
        sleep(3)
        // Draw and hold off, so a slow stroke isn't taken for a shape.
        let start = strokes().count

        // 1. The brush pen: the app's own ink. A finger has no pressure, so its speed sets the weight.
        let brush = app.buttons["Brush pen (from a hairline to bold as you press)"]
        XCTAssertTrue(brush.waitForExistence(timeout: 5), "no brush pen in the toolbar")
        brush.tap()
        wait("the brush") { json()["mode"] as? String == "brush" }
        write(app, at: 0.42)
        wait("a brush stroke") { strokes().count == start + 1 && strokes().last?["tool"] as? String == "brush" }
        let weights = Set((strokes().last?["points"] as? [[Double]] ?? []).map { $0[2] })
        XCTAssertGreaterThan(weights.count, 3, "the brush's weight should change along the stroke")
        shot("brush")

        // 2. Tapping the brush again opens its settings.
        brush.tap()
        XCTAssertTrue(app.staticTexts["Pressure Sensitivity"].waitForExistence(timeout: 5), "no pen settings")
        XCTAssertTrue(app.staticTexts["Stroke Stabilization"].exists)
        shot("brush settings")
        dismiss(app) { !app.staticTexts["Pressure Sensitivity"].exists }

        // 3. The fountain pen's Medium preset, set to Dashed in its thickness popover.
        app.buttons["Pen (an even line)"].tap()
        wait("the pen") { json()["mode"] as? String == "ball" }
        let medium = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Medium'")).firstMatch
        XCTAssertTrue(medium.waitForExistence(timeout: 5))
        medium.tap()
        if !app.segmentedControls.buttons["Dashed"].waitForExistence(timeout: 3) { medium.tap() }  // chosen already: one tap opens it
        XCTAssertTrue(app.segmentedControls.buttons["Dashed"].waitForExistence(timeout: 5), "no line styles in the thickness popover")
        app.segmentedControls.buttons["Dashed"].tap()
        shot("dashed preset")
        dismiss(app) { !app.segmentedControls.buttons["Dashed"].exists }
        write(app, at: 0.5, rise: 0)
        wait("a dashed stroke") { strokes().count == start + 2 && strokes().last?["dash"] as? String == "dashed" }
        XCTAssertEqual(strokes().last?["tool"] as? String, "pen")
        shot("dashed")

        // 4. The pencil: PencilKit's own.
        app.buttons["Pencil (graphite that shades)"].tap()
        wait("the pencil") { json()["mode"] as? String == "pencil" }
        write(app, at: 0.58)
        wait("a pencil stroke") { strokes().count == start + 3 && strokes().last?["tool"] as? String == "pencil" }
        // Near its Medium preset (3.5), as PencilKit's pencil drew it upright.
        let pencilSize = strokes().last?["size"] as? Double ?? 0
        XCTAssertTrue((2...5).contains(pencilSize), "pencil size \(pencilSize)")

        // 5. The highlighter's Draw in Straight Line, from its settings.
        let marker = app.buttons["Highlighter"]
        marker.tap()
        wait("the highlighter") { json()["mode"] as? String == "marker" }
        marker.tap()
        let straight = app.switches["Draw in Straight Line"]
        XCTAssertTrue(straight.waitForExistence(timeout: 5), "no Draw in Straight Line")
        if (straight.value as? String) != "1" { straight.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        wait("straight on") { (straight.value as? String) == "1" }
        dismiss(app) { !app.switches["Draw in Straight Line"].exists }
        write(app, at: 0.66, rise: 0.04)
        wait("a straight highlight") { strokes().count == start + 4 && strokes().last?["tool"] as? String == "marker" }
        // The app's own ink wrote it: its two ends only (the log of debug builds).
        let log = (try? String(contentsOf: URL(fileURLWithPath: dump.path + ".log"), encoding: .utf8)) ?? ""
        XCTAssertTrue(log.contains("ownInk tool=marker dash=solid points=2"), "not a straight line: \(log.suffix(300))")
        XCTAssertTrue(log.contains("ownInk tool=brush"))
        XCTAssertTrue(log.contains("ownInk tool=pen dash=dashed"))
        sleep(1)
        shot("pens")

        // 6. Undo takes the highlight away, as one step.
        app.buttons["Undo"].tap()
        wait("undone") { strokes().count == start + 3 }

        // 7. PencilKit's precise eraser across the dashed line's middle: cut in two (a dash it cut
        // short is a piece of its own), and every dash still where it was.
        func dashed() -> [[[Double]]] { strokes().filter { $0["dash"] as? String == "dashed" }.compactMap { $0["points"] as? [[Double]] } }
        func xs() -> [Double] { dashed().flatMap { $0.map { $0[0] } } }
        let line = try XCTUnwrap(dashed().first)
        let lo = line.map { $0[0] }.min()!, hi = line.map { $0[0] }.max()!
        app.buttons["Eraser"].tap()
        wait("the eraser") { json()["mode"] as? String == "eraser" }
        let across = app.coordinate(withNormalizedOffset: CGVector(dx: 0.74, dy: 0.46))
        across.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.745, dy: 0.54)))
        wait("the dashed line cut in two") { dashed().count >= 2 }
        let pieces = dashed().sorted { $0[0][0] < $1[0][0] }
        let gaps = zip(pieces, pieces.dropFirst()).map { $1.first![0] - $0.last![0] }
        XCTAssertGreaterThan(gaps.max() ?? 0, 4, "nothing taken between the pieces: \(gaps)")
        XCTAssertEqual(xs().min()!, lo, accuracy: 0.5)
        // The last piece ends at its last dash (the line's own end may lie in the gap after it).
        let end = xs().max()!
        XCTAssertTrue((hi - 12.5...hi + 0.5).contains(end), "the end moved: \(end) of \(hi)")
        shot("dashed line erased")

        // 8. And along its tail: the tail is gone from what's saved (and so stays gone when the
        // drawing is opened again), the rest as it was.
        let tail = app.coordinate(withNormalizedOffset: CGVector(dx: 0.862, dy: 0.5))
        tail.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.89, dy: 0.5)))
        wait("the tail erased") { (xs().max() ?? end) < end - 2 }
        // The middle stays erased too (PencilKit said one cut dash showed from the line's start).
        let after = dashed().sorted { $0[0][0] < $1[0][0] }
        let gapsAfter = zip(after, after.dropFirst()).map { $1.first![0] - $0.last![0] }
        XCTAssertGreaterThan(gapsAfter.max() ?? 0, 4, "the erased middle came back: \(after.map { [$0.first![0], $0.last![0]] })")
        XCTAssertEqual(xs().min()!, lo, accuracy: 0.5)
        XCTAssertTrue(xs().allSatisfy { (lo - 0.5...hi + 0.5).contains($0) })
        shot("dashed tail erased")

        // 9. Across the brush and the pencil, twice each: PencilKit's own masks, read from what they
        // hold, each cut staying a gap.
        func written(_ tool: String) -> [[[Double]]] {
            strokes().filter { $0["tool"] as? String == tool }.compactMap { $0["points"] as? [[Double]] }.sorted { $0[0][0] < $1[0][0] }
        }
        for (tool, y) in [("brush", 0.435), ("pencil", 0.595)] {
            for (n, x) in [(2, 0.70), (3, 0.80)] {
                app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y - 0.05))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x + 0.002, dy: y + 0.05)))
                wait("the \(tool) cut \(n - 1) times") { written(tool).count == n }
            }
            let p = written(tool)
            XCTAssertTrue(zip(p, p.dropFirst()).allSatisfy { $1.first![0] > $0.last![0] + 2 }, "\(tool): \(p.map { [$0.first![0], $0.last![0]] })")
        }
        shot("brush and pencil erased")
    }
}
