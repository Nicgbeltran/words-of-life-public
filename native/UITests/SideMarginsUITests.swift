import XCTest

/// Lane side-margins (docs/lanes/side-margins.md): with the writing margins on, the Bible's page is a
/// 300-point margin, the text and a 300-point margin. On an iPad in portrait that is wider than the
/// screen, so the page opens with the text centred and moves sideways under a finger (one way at a
/// time: a sideways drag doesn't scroll the chapter), Lock to the Text in the ⋯ menu holds it there,
/// and a stroke in the left margin is kept in a left section. Read from the writing layer's dump on a
/// well-used Romans 8 (WOL_DEMO=seed-page). A control is queried after each step.
final class SideMarginsUITests: XCTestCase {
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

    func alive(_ step: String) {
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Romans ", "Go to a passage")).firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8) && picker.isHittable, "the reader answers after \(step)")
    }

    func latest() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    @discardableResult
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

    func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    func frame(_ json: [String: Any], _ key: String) -> [Double] { json[key] as? [Double] ?? [0, 0, 0, 0] }
    func bars(_ json: [String: Any]) -> [String] { json["edgeBars"] as? [String] ?? [] }
    func sections(_ json: [String: Any]) -> [[String: Any]] { json["sections"] as? [[String: Any]] ?? [] }

    func launch(fingerWrites: Bool, orientation: UIDeviceOrientation = .portrait) throws {
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        let store = base + "-sides-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        dump = URL(fileURLWithPath: store).appending(path: "page-writing.json")
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = "seed-page"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = dump.path
        app.launchEnvironment["WOL_WRITING_MARGIN"] = "note"
        if fingerWrites { app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1" }
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        XCUIDevice.shared.orientation = orientation
        app.launch()
        state("the seeded Romans 8 with both margins", timeout: 180) {
            sections($0).count >= 2 && $0["laneFrame"] != nil && $0["leftLaneFrame"] != nil
        }
        alive("launch")
        sleep(3)
    }

    /// A finger dragged sideways moves the page to the right margin, not up or down; Lock to the Text
    /// brings it back to the text and holds it there.
    func testTheMarginsAreOneDragAwayAndLockToTheTextHoldsThePage() throws {
        try launch(fingerWrites: false)
        let home = latest()
        let visible = frame(home, "visible"), lane = frame(home, "laneFrame"), left = frame(home, "leftLaneFrame")
        let shownMax = visible[0] + visible[2]
        XCTAssertGreaterThan(lane[0] + lane[2], shownMax + 20, "the right margin lies past the screen's edge at home")
        XCTAssertLessThan(left[0], visible[0] - 20, "and the left margin past the other edge")
        XCTAssertTrue(bars(home).contains { $0.hasSuffix(":right") }, "an edge bar marks writing out of view: \(bars(home))")
        shot("home")

        // A sideways drag across the text: the page follows to the right margin.
        let y = visible[1] + visible[3] * 0.55
        point(shownMax - 80, y).press(forDuration: 0.05, thenDragTo: point(visible[0] + 80, y + 4),
                                      withVelocity: XCUIGestureVelocity(600), thenHoldForDuration: 0.4)
        let moved = state("the right margin in view") { j in
            let f = frame(j, "laneFrame"); return f[0] < lane[0] - 200 && !bars(j).contains { $0.hasSuffix(":right") }
        }
        alive("a sideways drag")
        // Sideways only: the chapter didn't scroll up or down.
        let before = home["offset"] as? [Double] ?? [0, 0], after = moved["offset"] as? [Double] ?? [0, 0]
        XCTAssertGreaterThan(after[0], before[0] + 200, "the page moved sideways")
        XCTAssertEqual(after[1], before[1], accuracy: 3, "the chapter didn't move up or down")
        shot("the right margin")

        // The Pen's ink bar opening above the page leaves it where it is sideways.
        let pen = app.buttons["inkOnText"]
        XCTAssertTrue(pen.waitForExistence(timeout: 8), "the Pen")
        pen.tap()
        sleep(2)
        let withBar = latest()
        let barLane = frame(withBar, "laneFrame"), barVisible = frame(withBar, "visible")
        XCTAssertLessThanOrEqual(barLane[0] + barLane[2], barVisible[0] + barVisible[2] + 4,
                                 "the right margin still in view as the ink bar opened: \(withBar["offset"] ?? "")")
        pen.tap()
        sleep(1)
        alive("the ink bar closed")

        // Lock to the Text from the ⋯ menu: back to the text, and a drag no longer moves it.
        let more = any("reader.more")
        XCTAssertTrue(more.waitForExistence(timeout: 8), "the reader's ⋯")
        more.tap()
        let lock = any("reader.lockToText")
        if !lock.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(lock.waitForExistence(timeout: 8), "Lock to the Text in the ⋯ menu")
        lock.tap()
        state("back home, locked") { j in abs(frame(j, "laneFrame")[0] - lane[0]) < 3 }
        alive("locking")
        point(shownMax - 80, y).press(forDuration: 0.05, thenDragTo: point(visible[0] + 80, y + 4),
                                      withVelocity: XCUIGestureVelocity(600), thenHoldForDuration: 0.4)
        sleep(2)
        XCTAssertEqual(frame(latest(), "laneFrame")[0], lane[0], accuracy: 3, "locked: the page stays with the text")
        XCTAssertTrue(bars(latest()).contains { $0.hasSuffix(":right") }, "the edge bars still show while locked")
        shot("locked")

        // Put the setting back.
        more.tap()
        if !lock.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
        lock.tap()
        alive("unlocking")
    }

    /// A stroke begun in the left margin (part of it in view at home, in landscape) is kept in a left
    /// section beside its verse.
    func testWritingInTheLeftMarginIsKeptOnTheLeft() throws {
        try launch(fingerWrites: true, orientation: .landscapeLeft)
        let home = latest()
        let visible = frame(home, "visible"), left = frame(home, "leftLaneFrame")
        let leftShownMax = left[0] + left[2]
        XCTAssertGreaterThan(leftShownMax, visible[0] + 60, "part of the left margin shows at home in landscape")
        let verses = (home["verses"] as? [String: Double] ?? [:]).compactMap { k, v in Int(k).map { ($0, v) } }.sorted { $0.0 < $1.0 }
        let used = Set(sections(home).compactMap { $0["start"] as? Int })
        guard let verse = verses.first(where: { $0.1 > visible[1] + 120 && $0.1 < visible[1] + visible[3] - 160 && !used.contains($0.0) }) else {
            return XCTFail("no free verse on screen")
        }
        let x0 = max(visible[0] + 12, leftShownMax - 110)
        point(x0, verse.1 + 10).press(forDuration: 0.05, thenDragTo: point(leftShownMax - 20, verse.1 + 13))
        let kept = state("a left section at verse \(verse.0)") { j in
            sections(j).contains { $0["start"] as? Int == verse.0 && $0["side"] as? String == "left" && ($0["strokes"] as? Int ?? 0) == 1 }
        }
        alive("a stroke in the left margin")
        let section = sections(kept).first { $0["start"] as? Int == verse.0 && $0["side"] as? String == "left" } ?? [:]
        let f = section["frame"] as? [Double] ?? [0, 0, 0, 0]
        XCTAssertEqual(f[0], left[0], accuracy: 2, "in the left margin's column")
        shot("written in the left margin")
    }
}
