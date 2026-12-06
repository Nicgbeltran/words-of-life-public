import XCTest

/// The author, 2026-10-11: on the iPad the app "bugs out and crashes" when a note is being edited and
/// he switches tabs or resizes while it's still a writing note. These walk the iPad's drawing box
/// through that by touch: words typed in it with the keyboard up, the sermon's tabs switched, the
/// window dragged by its corner through every width (iPadOS's Windowed Apps, turned on here) and
/// the iPad turned, writing in between, checking after every step that the app still answers.
/// It didn't: a box 720 to 859 points wide measured the toolbar's overflow as its own width and
/// flipped between two toolbars forever (DrawingSheet's `boxWidth`), so the app hung and iPadOS
/// stopped it. On a scratch store with Scripture imported (TEST_RUNNER_WOL_QA_STORE).
final class EditingStressUITests: XCTestCase {
    var dump: URL!
    var steps: [String] = []

    override func setUp() {
        continueAfterFailure = false
    }

    /// Whether this test turned on Windowed Apps, which the next class's tests don't expect.
    var windowed = false

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        if windowed { multitasking("fullScreenApps") }
        super.tearDown()
    }

    /// Portrait again once the class is done: the next classes touch the screen by its fractions.
    override class func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func shot(_ name: String) {
        let s = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        s.name = name
        s.lifetime = .keepAlways
        add(s)
    }

    /// The step just taken, and the app still answering after it: a hung app can't say whether
    /// the box is there (the query times out), a stopped one isn't running.
    func alive(_ app: XCUIApplication, _ step: String, _ check: XCUIElement? = nil, file: StaticString = #filePath, line: UInt = #line) {
        steps.append(step)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let running = app.state == .runningForeground
        let answers = running && (check ?? app.buttons.firstMatch).waitForExistence(timeout: 8)
        if !(running && answers) {
            shot("stopped after \(step)")
            XCTFail("the app \(running ? "stopped answering" : "stopped") after: \(steps.joined(separator: " › "))", file: file, line: line)
        }
    }

    var screen: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    /// The part of the app's window a finger can reach: on screen (the on-screen keyboard pushes the
    /// window down past the screen's foot, and a window remembered from a run before can stand off to
    /// one side), and above the keyboard.
    func reachable(_ app: XCUIApplication) -> CGRect {
        var area = app.windows.firstMatch.frame.intersection(screen.frame)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists, keyboard.frame.minY < area.maxY { area.size.height = max(0, keyboard.frame.minY - area.minY) }
        return area
    }

    func point(_ p: CGPoint) -> XCUICoordinate {
        screen.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    /// A finger's stroke on the page, at fractions of the reachable window: right of the middle, so
    /// never on the divider beside the chapter (dragging it changes this device's split for later tests).
    func write(_ app: XCUIApplication, x: CGFloat = 0.66, y: CGFloat) {
        var area = reachable(app)
        // Right of the divider whatever the window's place: a window partly off the screen put
        // "two thirds across" on it, and the split it moved stayed for the next classes.
        let divider = app.descendants(matching: .any)["Divider between the app and the drawing box"]
        if divider.exists, divider.frame.maxX + 40 < area.maxX {
            let left = max(area.minX, divider.frame.maxX + 30)
            area = CGRect(x: left, y: area.minY, width: area.maxX - left, height: area.height)
        }
        let from = CGPoint(x: area.minX + area.width * x, y: area.minY + area.height * y)
        let to = CGPoint(x: min(from.x + area.width * 0.2, area.maxX - 10), y: min(from.y + area.height * 0.02, area.maxY - 10))
        point(from).press(forDuration: 0.05, thenDragTo: point(to))
    }

    /// The typed words' box in the drawing box (its right half, or all of a narrow window).
    func wordsBox(_ app: XCUIApplication) -> XCUIElement? {
        let window = app.windows.firstMatch.frame
        let from = window.width < 752 ? window.minX : window.midX - 40
        return app.textViews.allElementsBoundByIndex.first { $0.frame.minX >= from && $0.frame.height > 30 && $0.frame.height < 200 }
    }

    func type(_ app: XCUIApplication, _ text: String, _ step: String) {
        guard let words = wordsBox(app) else { return }
        words.tap()
        words.typeText(text)
        alive(app, step)
    }

    /// The app's window dragged by its corner to `size` (as near as the screen allows), slowly, so it
    /// passes through the sizes between, with the on-screen keyboard away (it covers the corner).
    /// iPadOS doesn't follow a drag to the point, so up to three more drags bring the width within 8
    /// points of it.
    @discardableResult
    func resize(_ app: XCUIApplication, to size: CGSize, _ name: String, _ check: XCUIElement? = nil) -> CGSize {
        let bounds = screen.frame
        let start = app.windows.firstMatch.frame
        var now = start.size
        for attempt in 0..<4 {
            let frame = app.windows.firstMatch.frame
            let goal = CGPoint(x: min(frame.minX + size.width, bounds.maxX - 2) - 6, y: min(frame.minY + size.height, bounds.maxY - 2) - 6)
            if attempt > 0, abs(frame.maxX - 6 - goal.x) <= 8 { break }
            guard bounds.insetBy(dx: 2, dy: 2).contains(CGPoint(x: frame.maxX - 6, y: frame.maxY - 6)) else { break }  // the corner off screen
            point(CGPoint(x: frame.maxX - 6, y: frame.maxY - 6)).press(forDuration: 0.5, thenDragTo: point(goal), withVelocity: 250, thenHoldForDuration: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            alive(app, attempt == 0 ? name : "\(name), again", check)
            let before = now
            now = app.windows.firstMatch.frame.size
            if attempt > 0, abs(now.width - before.width) < 1 { break }  // the drag didn't take: no use trying again
        }
        print("RESIZE \(name): \(Int(start.width))x\(Int(start.height)) -> \(Int(now.width))x\(Int(now.height))")
        return now
    }

    func store() throws -> String {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        dump = URL(fileURLWithPath: store).appending(path: "stress-dump.json")
        try? FileManager.default.removeItem(at: dump)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        return store
    }

    /// Settings › Multitasking & Gestures › Windowed Apps, so the app's window has a corner to drag
    /// (and Full Screen Apps again after).
    func windowedApps() {
        multitasking("windowedApps")
        windowed = true
    }

    func multitasking(_ choice: String) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 5) { settings.swipeUp() }
        guard row.waitForExistence(timeout: 5) else { return }
        row.tap()
        let button = settings.buttons["com.apple.settings.multitaskingAndGestures.\(choice)"]
        if button.waitForExistence(timeout: 5), !button.isSelected { button.tap() }
        settings.terminate()
    }

    func launch(_ store: String, demo: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        if let demo { app.launchEnvironment["WOL_DEMO"] = demo }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        app.launchArguments += ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-drawingTypedWordsOpen", "NO"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        return app
    }

    /// The widths a window passes through when it's narrowed, around every width the box's rows
    /// change at (the chapter beside it from 752; its toolbars at 860, 720 and 520).
    static let widths: [CGFloat] = [1000, 900, 870, 850, 820, 780, 752, 745, 735, 721, 700, 640, 560, 520, 470, 420, 380]

    /// A note's drawing box with its typed words open and typed into, the page written on, and the
    /// window narrowed a step at a time from 1000 points to 380 and back, writing between (the old
    /// code hung around 721–751). The words are typed before and after the sweep, not between: the
    /// on-screen keyboard pushes the window's corner off the screen, out of a finger's reach, while
    /// with the hardware keyboard the author uses there's none.
    func testResizingWhileTyping() throws {
        windowedApps()
        let store = try store()
        let app = launch(store, demo: "drawing")
        let typed = app.buttons["typedWords"]
        XCTAssertTrue(typed.waitForExistence(timeout: 30), "no drawing box")
        typed.tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        type(app, " before resizing", "typed")
        write(app, y: 0.7)  // the keyboard away, the words saved
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        var reached: [Int] = []
        for (i, width) in (Self.widths + Self.widths.reversed().dropFirst()).enumerated() {
            reached.append(Int(resize(app, to: CGSize(width: width, height: 760), "\(i): \(Int(width)) wide", typed).width))
            write(app, x: 0.66, y: 0.6 + 0.02 * CGFloat(i % 10))
            alive(app, "\(i): wrote at \(Int(width))", typed)
        }
        if !(wordsBox(app)?.exists ?? false) { typed.tap(); RunLoop.current.run(until: Date().addingTimeInterval(0.6)) }
        type(app, " after", "typed after the sweep")
        shot("resized and back")
        print("WIDTHS REACHED: \(reached)")
        // The widths that hung before: a box 720 to 859 points wide, here the whole window's below 752.
        XCTAssertTrue(reached.contains { (720..<752).contains($0) }, "the window never reached 720–751 points (Windowed Apps off?): \(reached)")
    }

    /// A sermon's box in its tab: a passage typed in its row, the window narrowed and widened
    /// between them, and the iPad turned.
    func testSermonBoxWhileResizing() throws {
        windowedApps()
        let app = launch(try store(), demo: nil)
        SermonBoxJourney.open(app)
        let go = app.textFields["sermonGoTo"]
        let done = app.buttons["saveAndClose"]
        var widths: [Int] = []
        for width in [900, 740, 560, 470, 1004] {
            widths.append(Int(resize(app, to: CGSize(width: width, height: 900), "box at \(width)", done).width))
            SermonBoxJourney.type("Romans 8:28\n", in: go)
            alive(app, "cited at \(width)", done)
            // The passage's peek, over the page where the Bible is behind: put away for the next width.
            SermonBoxJourney.dismissPopover(app)
        }
        XCTAssertTrue(widths.contains { $0 < 752 })
        XCUIDevice.shared.orientation = .landscapeLeft
        alive(app, "box turned", done)
        done.tap(); XCTAssertTrue(done.waitForNonExistence(timeout: 10))
    }

    /// The box beside the chapter in landscape with the divider dropped where the box is 720 to 859
    /// points wide (shares of 0.37 to 0.465 on a 13-inch iPad): the old code hung as soon as the
    /// box opened, no resizing needed, and again at every launch, which reopens the box. Each share
    /// for a run of its own, the box's width read from the dump, the app still answering.
    func testTheBoxBesideTheChapterAtWiderShares() throws {
        let store = try store()
        for share in ["0.37", "0.40", "0.42", "0.465"] {
            let app = XCUIApplication()
            app.launchEnvironment["WOL_STORE_DIR"] = store
            app.launchEnvironment["WOL_DEMO"] = "drawing"
            app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
            app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
            app.launchArguments += ["-unsavedNote:" + store, "", "-drawingTypedWordsOpen", "NO", "-drawingBesideShare", share]
            XCUIDevice.shared.orientation = .landscapeLeft
            app.launch()
            let save = app.buttons["saveAndClose"]
            XCTAssertTrue(save.waitForExistence(timeout: 30), "no drawing box at a share of \(share)")
            alive(app, "opened at a share of \(share)", save)
            // Laid out once and left: the canvas's frame (the dump's view) the same over three
            // seconds. The old code laid the box out again every frame, the toolbar flipping.
            var views = Set<String>(), box: Double?
            for _ in 0..<6 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.5))
                let dumped = (try? JSONSerialization.jsonObject(with: Data(contentsOf: dump))).flatMap { $0 as? [String: Any] }
                if let view = dumped?["view"] as? String { views.insert(view.components(separatedBy: " offset").first ?? view) }
                box = dumped?["box"] as? Double
            }
            print("SHARE \(share): box \(box ?? -1), canvas \(views) in a window \(app.windows.firstMatch.frame.width) wide")
            XCTAssertEqual(views.count, 1, "the box kept being laid out again at a share of \(share): \(views)")
            // Its buttons inside the window, not drawn past its edge.
            XCTAssertLessThanOrEqual(save.frame.maxX, app.windows.firstMatch.frame.maxX + 1, "Save and close past the window's edge")
            // The width it was given is in the band that flipped (dumps before 2026-10-11 have none).
            if let box { XCTAssertTrue((720..<860).contains(box), "share \(share) gave a box \(box) wide, not 720–859") }
            write(app, x: 0.8, y: 0.7)
            alive(app, "wrote at a share of \(share)", save)
            app.buttons["typedWords"].tap()
            type(app, " beside", "typed at a share of \(share)")
            app.terminate()
        }
    }

    /// The iPad turned with the keyboard up in a note's box, the words folded while turned.
    func testTurningWhileTyping() throws {
        let store = try store()
        let app = launch(store, demo: "drawing")
        let typed = app.buttons["typedWords"]
        XCTAssertTrue(typed.waitForExistence(timeout: 30), "no drawing box")
        for round in 1...3 {
            typed.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            type(app, " round \(round)", "\(round): typed")
            XCUIDevice.shared.orientation = .landscapeRight
            alive(app, "\(round): turned while typing", typed)
            type(app, " turned", "\(round): typed turned")
            typed.tap()
            alive(app, "\(round): folded while turned", typed)
            write(app, x: 0.66, y: 0.7)
            alive(app, "\(round): wrote in landscape", typed)
            XCUIDevice.shared.orientation = .portrait
            alive(app, "\(round): portrait", typed)
            write(app, y: 0.6 + 0.04 * CGFloat(round))
            alive(app, "\(round): wrote in portrait", typed)
        }
        shot("turned")
    }
}
