import XCTest

/// GoodNotes' pen gestures in the iPad's drawing box, by touch (decision 78): a scribble over a
/// written word erases it and one Undo brings it back; a loop round it, then a finger held on the
/// loop, chooses it with the lasso and letting go gives the pen back; the laser pointer leaves no
/// ink; Draw with Finger and the Ruler; three fingers swiped left undo and right redo. The scribble,
/// the loop and the swipes are drawn through XCTest's own event synthesis (a finger along a path,
/// several fingers at once), which XCUICoordinate's straight drags can't do. The box's state is read
/// from WOL_DRAWING_DUMP and its `.gestures.json` (PenGestureDebug).
final class PenGesturesUITests: XCTestCase {
    var dump: URL!

    /// Portrait, as the touches below were measured, whatever a class before left (Orientation.swift).
    override func setUp() {
        super.setUp()
        XCUIDevice.shared.turnToPortrait()
    }

    func json(_ url: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: url), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }
    func box() -> [String: Any] { json(dump) }
    func gestures() -> [String: Any] { json(URL(fileURLWithPath: dump.path + ".gestures.json")) }
    func strokes() -> Int { (box()["strokes"] as? [Any])?.count ?? -1 }

    func wait(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let log = (try? String(contentsOfFile: dump.path + ".log", encoding: .utf8))?.split(separator: "\n").filter { $0.hasPrefix("gestures") }.suffix(4) ?? []
        XCTFail("timed out: \(what) — box \(box()["mode"] ?? "?") strokes \(strokes()) selected \(box()["selected"] ?? "?"), log \(log), gestures \(gestures())")
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    func launch(_ open: String, pencilOnly: Bool = false) throws -> XCUIApplication {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "gestures-dump.json")
        try? FileManager.default.removeItem(at: dump)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: dump.path + ".gestures.json"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: dump.path + ".log"))
        // A page left open by the last test (its app was stopped mid-box) would reopen first.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO"] = "drawing"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_OPEN"] = open
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        if pencilOnly { app.launchEnvironment["WOL_PENCIL_ONLY"] = "1" }
        // No note left unsaved by an earlier run to reopen.
        app.launchArguments += ["-unsavedNote:" + store, ""]
        app.launch()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 40), "no drawing box")
        wait("the gestures dump") { !(gestures()["page"] as? [Double] ?? []).isEmpty }
        return app
    }

    /// A page point (the format's units) in window points.
    func onScreen(_ x: Double, _ y: Double) -> CGPoint {
        var page = gestures()["page"] as? [Double] ?? []
        if page.count < 3 { page = [0, 0, 1] }
        return CGPoint(x: page[0] + x * page[2], y: page[1] + y * page[2])
    }

    func tap(_ app: XCUIApplication, _ p: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y)).tap()
    }

    /// The paper menu (or the ⋯ menu where the box is narrow), where Pen Gestures are.
    func openPaperMenu(_ app: XCUIApplication) {
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paper'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "no paper menu")
        menu.tap()
    }

    func menuSwitch(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// The word written by PenGestureDebug's gest-word: three strokes between x 300 and 470.
    func zigzag() -> [CGPoint] {
        var points: [CGPoint] = []
        for leg in 0..<10 {
            let (a, b) = leg % 2 == 0 ? (288.0, 482.0) : (482.0, 288.0)
            let y = 254 + 4.2 * Double(leg)
            for k in 0..<12 { points.append(onScreen(a + (b - a) * Double(k) / 12, y + 4.2 * Double(k) / 12)) }
        }
        return points
    }

    // MARK: Tests

    func testScribbleToEraseByTouch() throws {
        continueAfterFailure = false
        let app = try launch("gest-blank,gest-word")
        wait("the word") { strokes() == 3 }
        shot("a written word")
        try Touches.path(zigzag())
        shot("the scribble")
        wait("scribbled out") { strokes() == 0 }
        XCTAssertEqual(gestures()["gestureDone"] as? Int, 1)
        shot("scribbled out")
        app.buttons["Undo"].tap()
        wait("one Undo brings the word back, without the scribble") { strokes() == 3 }
        shot("undone")
        // Off: a scribble is ink.
        openPaperMenu(app)
        let off = menuSwitch(app, "Scribble to Erase")
        XCTAssertTrue(off.waitForExistence(timeout: 5))
        off.tap()
        wait("turned off") { (gestures()["scribbleErase"] as? Bool) == false }
        try Touches.path(zigzag())
        wait("the scribble kept as ink") { strokes() == 4 }
    }

    func testCircleToLassoByTouch() throws {
        continueAfterFailure = false
        let app = try launch("gest-blank,gest-word")
        wait("the word") { strokes() == 3 }
        let loop = (0...76).map { k -> CGPoint in
            let a = Double(k) / 72 * 2 * .pi - .pi / 2
            return onScreen(390 + 175 * cos(a), 272 + 75 * sin(a))
        }
        // Slowly enough that a busy simulator drops none of it (a dropped stretch cut a letter off).
        try Touches.path(loop, step: 0.025)
        shot("the loop drawn")
        wait("the loop is ink, remembered") { strokes() == 4 && gestures()["loopPoint"] is [Double] }
        shot("a loop round the word")
        // A finger held on the loop's line.
        let at = gestures()["loopPoint"] as? [Double] ?? [0, 0]
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: at[0], dy: at[1])).press(forDuration: 1.2)
        wait("the lasso holds the word") { (box()["selected"] as? Int) == 3 && (box()["mode"] as? String) == "lasso" }
        XCTAssertEqual(strokes(), 3, "the loop is gone")
        XCTAssertTrue(app.buttons["objectMenu.more"].waitForExistence(timeout: 5) || app.otherElements["Lasso selection"].exists, "the lasso's menu")
        shot("circle to lasso")
        // A tap away lets go, and the pen is back.
        tap(app, onScreen(700, 600))
        wait("the pen is back") { (box()["mode"] as? String) == "ball" && (box()["selected"] as? Int) == 0 }
        shot("pen again")
    }

    func testTheLaserLeavesNoInk() throws {
        continueAfterFailure = false
        let app = try launch("gest-blank")
        let laser = app.buttons["Laser pointer (shows, never saves)"]
        XCTAssertTrue(laser.waitForExistence(timeout: 5))
        laser.tap()
        let trail = app.buttons["Trail"]
        XCTAssertTrue(trail.waitForExistence(timeout: 5))
        trail.tap()
        try Touches.path((0...40).map { k in onScreen(200 + Double(k) * 12, 400 + 40 * sin(Double(k) / 6)) })
        shot("the laser's trail")
        XCTAssertEqual(gestures()["laser"] as? Bool, true)
        wait("it fades") { (gestures()["laser"] as? Bool) == false }
        XCTAssertEqual(strokes(), 0, "nothing on the page")
        shot("faded")
    }

    /// The review's third finding: a loop drawn, then Circle to Lasso turned off, or the laser taken
    /// up and the pen again: a finger held on the loop chooses nothing and the loop stays ink.
    func testALoopIsForgottenWhenTheGestureIsOffOrAnotherToolIsTaken() throws {
        continueAfterFailure = false
        let app = try launch("gest-blank,gest-word")
        wait("the word") { strokes() == 3 }
        func loop() throws {
            let points = (0...76).map { k -> CGPoint in
                let a = Double(k) / 72 * 2 * .pi - .pi / 2
                return onScreen(390 + 175 * cos(a), 272 + 75 * sin(a))
            }
            try Touches.path(points, step: 0.025)
        }
        func hold(_ at: [Double]) {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: at[0], dy: at[1])).press(forDuration: 1.2)
            sleep(1)
        }
        // Circle to Lasso turned off after the loop.
        try loop()
        wait("the loop remembered") { strokes() == 4 && gestures()["loopPoint"] is [Double] }
        let at = gestures()["loopPoint"] as? [Double] ?? [0, 0]
        openPaperMenu(app)
        let circle = menuSwitch(app, "Circle to Lasso")
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        circle.tap()
        wait("turned off, the loop forgotten") { (gestures()["circleLasso"] as? Bool) == false && gestures()["loopPoint"] == nil }
        hold(at)
        XCTAssertEqual(box()["selected"] as? Int, 0, "nothing chosen")
        XCTAssertEqual(box()["mode"] as? String, "ball")
        XCTAssertGreaterThanOrEqual(strokes(), 4, "the loop is still ink")
        shot("off: the loop stays ink")
        // On again; a new loop, then the laser and back to the pen.
        openPaperMenu(app)
        menuSwitch(app, "Circle to Lasso").tap()
        wait("on again") { (gestures()["circleLasso"] as? Bool) == true }
        // A new loop (drawn again if a busy simulator dropped part of it, which a hand never does).
        for _ in 0..<3 where gestures()["loopPoint"] == nil {
            let before = strokes()
            try loop()
            let end = Date().addingTimeInterval(5)
            while Date() < end, gestures()["loopPoint"] == nil { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
            if gestures()["loopPoint"] == nil, strokes() > before { app.buttons["Undo"].tap() }
        }
        wait("a new loop remembered") { gestures()["loopPoint"] is [Double] }
        let at2 = gestures()["loopPoint"] as? [Double] ?? [0, 0]
        app.buttons["Laser pointer (shows, never saves)"].tap()
        wait("the laser forgets the loop") { (gestures()["mode"] as? String) == "laser" && gestures()["loopPoint"] == nil }
        app.buttons["Pen (an even line)"].tap()
        wait("the pen again") { (gestures()["mode"] as? String) == "ball" }
        hold(at2)
        XCTAssertEqual(box()["selected"] as? Int, 0, "nothing chosen after the laser")
        XCTAssertEqual(box()["mode"] as? String, "ball")
    }

    func testDrawWithFingerAndTheRuler() throws {
        continueAfterFailure = false
        let app = try launch("gest-blank", pencilOnly: true)
        XCTAssertEqual(gestures()["policy"] as? String, "pencilOnly")
        try Touches.path((0...20).map { k in onScreen(200 + Double(k) * 10, 700) })
        sleep(1)
        XCTAssertEqual(strokes(), 0, "a finger scrolls")
        openPaperMenu(app)
        let finger = menuSwitch(app, "Draw with Finger")
        XCTAssertTrue(finger.waitForExistence(timeout: 5))
        finger.tap()
        wait("a finger draws") { (gestures()["policy"] as? String) == "anyInput" }
        try Touches.path((0...20).map { k in onScreen(200 + Double(k) * 10, 700) })
        wait("a stroke") { strokes() == 1 }
        openPaperMenu(app)
        let ruler = menuSwitch(app, "Ruler")
        XCTAssertTrue(ruler.waitForExistence(timeout: 5))
        ruler.tap()
        wait("the ruler") { (gestures()["ruler"] as? Bool) == true }
        shot("the ruler on the page")
    }

    func testThreeFingerSwipesUndoAndRedo() throws {
        continueAfterFailure = false
        _ = try launch("gest-blank,gest-word")
        wait("the word") { strokes() == 3 }
        // One more step: a line written by a finger.
        try Touches.path((0...20).map { k in onScreen(200 + Double(k) * 10, 700) })
        wait("the line") { strokes() == 4 }
        try Touches.swipe(fingers: 3, from: onScreen(700, 900), by: CGVector(dx: -260, dy: 0))
        wait("one step undone (not two)") { strokes() == 3 }
        sleep(1)
        XCTAssertEqual(strokes(), 3, "a single step: the system's own swipe didn't undo too")
        try Touches.swipe(fingers: 3, from: onScreen(300, 900), by: CGVector(dx: 260, dy: 0))
        wait("redone") { strokes() == 4 }
    }
}

/// Touches along any path, and several fingers at once, through XCTest's own event synthesis
/// (XCPointerEventPath and XCSynthesizedEventRecord in XCUIAutomation, as the public drags use).
/// Points are the screen's, in portrait.
enum Touches {
    private typealias InitRecord = @convention(c) (AnyObject, Selector, NSString, Int) -> AnyObject
    private typealias InitPath = @convention(c) (AnyObject, Selector, CGPoint, Double) -> AnyObject
    private typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
    private typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
    private typealias Add = @convention(c) (AnyObject, Selector, AnyObject) -> Void
    private typealias Synthesize = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool

    private static func make(_ name: String, _ selector: String) throws -> (AnyObject, Selector, IMP) {
        guard let cls = NSClassFromString(name) as? NSObject.Type else { throw XCTSkip("no \(name) in this Xcode") }
        let object = cls.perform(NSSelectorFromString("alloc")).takeRetainedValue()
        let sel = NSSelectorFromString(selector)
        guard let method = class_getInstanceMethod(cls, sel) else { throw XCTSkip("no \(selector)") }
        return (object, sel, method_getImplementation(method))
    }

    private static func call(_ object: AnyObject, _ selector: String) throws -> IMP {
        let sel = NSSelectorFromString(selector)
        guard let cls = object_getClass(object), let method = class_getInstanceMethod(cls, sel) else { throw XCTSkip("no \(selector)") }
        return method_getImplementation(method)
    }

    /// One finger along `points`, `step` seconds apart.
    static func path(_ points: [CGPoint], step: Double = 0.012) throws {
        try perform([points], step: step)
    }

    /// `fingers` fingers side by side, swiped by `d` in a quarter of a second.
    static func swipe(fingers: Int, from start: CGPoint, by d: CGVector) throws {
        let paths = (0..<fingers).map { f -> [CGPoint] in
            let s = CGPoint(x: start.x, y: start.y + CGFloat(f) * 60)
            return (0...12).map { k in CGPoint(x: s.x + d.dx * CGFloat(k) / 12, y: s.y + d.dy * CGFloat(k) / 12) }
        }
        try perform(paths, step: 0.02)
    }

    private static func perform(_ paths: [[CGPoint]], step: Double) throws {
        let (recordAlloc, initRecordSel, initRecordIMP) = try make("XCSynthesizedEventRecord", "initWithName:interfaceOrientation:")
        let record = unsafeBitCast(initRecordIMP, to: InitRecord.self)(recordAlloc, initRecordSel, "pen gesture" as NSString, 1)
        for points in paths {
            guard let first = points.first else { continue }
            let (pathAlloc, initPathSel, initPathIMP) = try make("XCPointerEventPath", "initForTouchAtPoint:offset:")
            let path = unsafeBitCast(initPathIMP, to: InitPath.self)(pathAlloc, initPathSel, first, 0)
            let move = unsafeBitCast(try call(path, "moveToPoint:atOffset:"), to: Move.self)
            for (i, p) in points.enumerated().dropFirst() { move(path, NSSelectorFromString("moveToPoint:atOffset:"), p, Double(i) * step) }
            let lift = unsafeBitCast(try call(path, "liftUpAtOffset:"), to: Lift.self)
            lift(path, NSSelectorFromString("liftUpAtOffset:"), Double(points.count) * step)
            let add = unsafeBitCast(try call(record, "addPointerEventPath:"), to: Add.self)
            add(record, NSSelectorFromString("addPointerEventPath:"), path)
        }
        let synthesize = unsafeBitCast(try call(record, "synthesizeWithError:"), to: Synthesize.self)
        var error: NSError?
        guard synthesize(record, NSSelectorFromString("synthesizeWithError:"), &error) else {
            throw error ?? NSError(domain: "Touches", code: 1)
        }
        Thread.sleep(forTimeInterval: 0.4)
    }
}
