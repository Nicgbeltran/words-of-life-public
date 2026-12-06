import XCTest

/// Lane reader-nav on the iPhone and the iPad, on a scratch store: ‹ › stay in the head while Back
/// shows (W1-74), the card at a chapter's end goes on (W1-75), ← → and Space in the scrolling reader
/// (decision 4a), a near tap on a verse number takes it (W1-79), Reader options opens whatever the
/// head dropped (W1-47) and its panel takes Light at once (W1-93).
final class ReaderNavUITests: XCTestCase {
    private var app: XCUIApplication!
    private var targets: URL!
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported)")
        }
        XCUIDevice.shared.turnToPortrait()
        targets = URL(fileURLWithPath: store).appendingPathComponent("reader-targets.json")
        try? FileManager.default.removeItem(at: targets)
        app = XCUIApplication()
        app.launchEnvironment["WOL_READER_TARGETS"] = targets.path
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO"]
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
    }

    override class func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func launch(_ demo: String) {
        app.launchEnvironment["WOL_DEMO"] = demo
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }

    private func target(_ name: String) throws -> XCUICoordinate {
        for _ in 0..<40 {
            if let data = try? Data(contentsOf: targets), let points = try? JSONDecoder().decode([String: [Double]].self, from: data),
               let xy = points[name], xy.count == 2 { return point(xy[0], xy[1]) }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("No reader touch target \(name)")
        throw NSError(domain: "ReaderNavUITests", code: 1)
    }

    private func title(_ chapter: String) -> XCUIElement { app.buttons["\(chapter). Go to a passage"] }

    /// W1-74: after a jump (Back showing) the head keeps ‹ ›, and the next chapter is one tap.
    func testTheArrowsStayInTheHeadWithBack() {
        launch("goto=John 3")
        XCTAssertTrue(title("John 3").waitForExistence(timeout: 30))
        let back = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to Romans 8'")).firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5), "Back to Romans 8")
        let next = app.buttons["Next chapter: John 4"]
        XCTAssertTrue(next.waitForExistence(timeout: 5), "the head dropped › while Back shows")
        XCTAssertTrue(next.isHittable)
        XCTAssertTrue(app.buttons["Previous chapter: John 2"].isHittable)
        shot("head with Back")
        next.tap()
        XCTAssertTrue(title("John 4").waitForExistence(timeout: 10))
    }

    /// The wide iPad keeps a touch path on a chapter outside every reading plan.
    func testTheWideIPadMoreMenuMarksANonPlanChapterRead() throws {
        guard !phone else { throw XCTSkip("Wide iPad menu") }
        XCUIDevice.shared.orientation = .landscapeLeft
        // A fresh study with only the scratch library: no plans, reads, notes or drawings copied.
        let source = try XCTUnwrap(app.launchEnvironment["WOL_STORE_DIR"])
        let scratch = source + "-reader-mark-read-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        defer { app.terminate(); try? FileManager.default.removeItem(atPath: scratch) }
        let library = source + "/Library.sqlite"
        XCTAssertTrue(FileManager.default.fileExists(atPath: library), "scratch Scripture library required")
        for name in ["Library.sqlite", "Library.sqlite-wal", "Library.sqlite-shm"] {
            let path = source + "/" + name
            if FileManager.default.fileExists(atPath: path) {
                try FileManager.default.copyItem(atPath: path, toPath: scratch + "/" + name)
            }
        }
        app.launchEnvironment["WOL_STORE_DIR"] = scratch
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Psalms 117"
        app.launchEnvironment["WOL_READER_TARGETS"] = scratch + "/reader-targets.json"
        launch("arrange=one,topline=2")
        // The head shows "Psalm 117"; its accessibility label keeps the book, Psalms (decision 144).
        XCTAssertTrue(title("Psalms 117").waitForExistence(timeout: 30))
        // This head has the tools beside its title, so this specifically exercises the wide path.
        XCTAssertTrue(app.buttons["Bookmark this chapter"].exists, "the head must be wide")
        XCTAssertFalse(app.buttons["reader.endCard.markRead"].exists, "no plan reading in the fresh study")
        // reader.more is the container; the button is "More reader actions". iOS 27's menu items carry
        // no identifier, so the item is found by its label too.
        let more = app.buttons["More reader actions"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let read = app.buttons.matching(NSPredicate(format: "identifier == 'reader.markRead' OR label == 'Mark Read'")).firstMatch
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        XCTAssertEqual(read.label, "Mark Read")
        shot("wide iPad Mark Read outside a plan")
        read.tap()
        more.tap()
        XCTAssertTrue(app.buttons["Read Today (Take Back)"].waitForExistence(timeout: 5))
        app.buttons["Read Today (Take Back)"].tap()
        more.tap()
        XCTAssertTrue(app.buttons["Mark Read"].waitForExistence(timeout: 5))
    }

    /// Lane old-findings (R3): the side chapter map's arrow back to the top is a target a finger finds
    /// (it was 11 by 13 points) and puts the map back on top of the page. The map is put down the
    /// side by the strip's own button, not a launch argument: the test changes that setting, and its
    /// last tap leaves it as it found it (on top).
    func testTheSideChapterMapsArrowIsAFingersTargetAndPutsTheMapBackOnTop() throws {
        guard !phone else { throw XCTSkip("The chapter map goes down the side of a wide page only") }
        // A narrow measure, so the thread has room beside the text on any iPad held sideways.
        app.launchEnvironment["WOL_MEASURE"] = "narrow"
        launch("arrange=one")
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 30))
        let toTop = app.buttons["chapterMap.toTop"]
        let toSide = app.buttons["Show the chapter map down the side"]
        // If the test stops halfway, the map still goes back on top (while the page is still wide),
        // and the iPad upright again.
        addTeardownBlock {
            if toTop.exists { toTop.tap() }
            XCUIDevice.shared.turnToPortrait()
        }
        XCTAssertTrue(XCUIDevice.shared.turn(app, to: .landscapeLeft), "the iPad never turned to landscape")
        // An earlier run that stopped halfway may have left it down the side already.
        if !toTop.waitForExistence(timeout: 3) {
            XCTAssertTrue(toSide.waitForExistence(timeout: 10), "no room for the chapter map down the side of this page")
            toSide.tap()
        }
        XCTAssertTrue(toTop.waitForExistence(timeout: 10), "the side chapter map has no arrow back to the top")
        XCTAssertFalse(toSide.exists, "the strip stayed on top with the thread down the side")
        shot("the chapter map down the side")
        // A finger's target: 44 points each way (half a point for rounding to pixels).
        XCTAssertGreaterThanOrEqual(toTop.frame.width, 27.5, "\(toTop.frame)") // the spine's column: the stops beside it keep their taps
        XCTAssertGreaterThanOrEqual(toTop.frame.height, 43.5, "\(toTop.frame)")
        XCTAssertTrue(toTop.isHittable)
        toTop.tap()
        XCTAssertTrue(toTop.waitForNonExistence(timeout: 10), "the arrow didn't take the map off the side")
        let thread = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Chapter thread'")).firstMatch
        XCTAssertTrue(thread.waitForNonExistence(timeout: 5), "the thread stayed down the side")
        XCTAssertTrue(toSide.waitForExistence(timeout: 10), "the map didn't come back on top of the page")
        XCTAssertTrue(title("Romans 8").exists)
    }

    /// W1-26: Back then Forward by touch.
    func testForwardByTouchAfterBack() {
        launch("goto=John 3")
        XCTAssertTrue(title("John 3").waitForExistence(timeout: 30))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Back to Romans 8'")).firstMatch.tap()
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 10))
        let forward = app.buttons["reader.forward"]
        XCTAssertTrue(forward.waitForExistence(timeout: 5), "no Forward after Back")
        forward.tap()
        XCTAssertTrue(title("John 3").waitForExistence(timeout: 10))
    }

    /// W1-75: at Romans 8's end the card goes on to Romans 9, and is gone at Romans 9's top.
    func testTheCardAtAChaptersEndGoesOn() {
        launch("topline=39")
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 30))
        let card = app.buttons["reader.endCard.next"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), "no card at the chapter's end")
        XCTAssertTrue(card.label.hasPrefix("Next: Romans 9"), card.label)
        shot("the card at Romans 8's end")
        card.tap()
        XCTAssertTrue(title("Romans 9").waitForExistence(timeout: 10))
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "the card stayed at the new chapter's top")
    }

    /// Decision 4a on the iPad's keyboard: → and ← turn chapters; Space pages down to the end.
    func testArrowsAndSpaceInTheScrollingReader() throws {
        guard !phone else { throw XCTSkip("an iPad's keyboard") }
        launch("")
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 30))
        // The simulator sends keys only after a first touch, and drops the first key.
        point(12, 600).tap()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        sleep(1)
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
        if !title("Romans 9").waitForExistence(timeout: 6), title("Romans 8").exists {
            app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
        }
        XCTAssertTrue(title("Romans 9").waitForExistence(timeout: 6), "→ didn't turn to the next chapter")
        app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: [])
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 6), "← didn't turn back")
        sleep(1)
        let card = app.buttons["reader.endCard.next"]
        for _ in 0..<14 where !card.exists {
            app.typeKey(" ", modifierFlags: [])
            usleep(400_000)
        }
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Space didn't page down to the chapter's end")
        XCTAssertTrue(title("Romans 8").exists, "Space turned the chapter")
    }

    /// W1-79: a tap beside a verse number (within a finger's 44 points, off its glyph) selects the
    /// verse instead of opening a word's card.
    func testANearTapOnAVerseNumberSelectsItsVerse() throws {
        launch("")
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 30))
        sleep(2)
        try target("verse-4").withOffset(CGVector(dx: 13, dy: 9)).tap()
        XCTAssertTrue(app.staticTexts["Romans 8:4"].waitForExistence(timeout: 5), "the near tap didn't take the verse number")
    }

    /// W1-47: Aa opens Reader options with Back showing (the narrowest head drops the Bible's chip,
    /// which held the panel).
    func testReaderOptionsOpenWhateverTheHeadDropped() {
        launch("goto=John 3")
        XCTAssertTrue(title("John 3").waitForExistence(timeout: 30))
        openOptions()
        XCTAssertTrue(app.buttons["Light"].waitForExistence(timeout: 5), "Reader options didn't open")
    }

    /// W1-93: Light after Dark recolours the open panel at once.
    func testThePanelTakesLightAtOnce() throws {
        app.launchEnvironment["WOL_APPEARANCE"] = "dark"
        launch("")
        XCTAssertTrue(title("Romans 8").waitForExistence(timeout: 30))
        openOptions()
        let light = app.buttons["Light"]
        XCTAssertTrue(light.waitForExistence(timeout: 5))
        light.tap()
        sleep(2)
        // A point of the panel's own background, below its Appearance row and clear of controls.
        let frame = light.frame
        let screenshot = XCUIScreen.main.screenshot()
        shot("panel after Light")
        let probe = CGPoint(x: frame.minX - 8, y: frame.maxY + 6)
        let brightness = try XCTUnwrap(Self.brightness(of: screenshot.image, at: probe))
        XCTAssertGreaterThan(brightness, 0.6, "the panel stayed dark after Light (\(brightness))")
    }

    private func openOptions() {
        // The head's Aa where it shows (the iPad), else ⋯ › Reader Options (the iPhone).
        let direct = app.buttons["readerOptions"]
        if direct.waitForExistence(timeout: 3), direct.isHittable {
            direct.tap()
            return
        }
        let more = app.buttons["More reader actions"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        // iOS 27's menu items carry no identifier: find Reader Options by its label too.
        let item = app.buttons.matching(NSPredicate(format: "identifier == 'readerOptions' OR label == 'Reader Options'")).firstMatch
        more.tap()
        if !item.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 5), "⋯ › Reader Options")
        item.tap()
    }

    /// The brightness (0–1) of a screenshot's pixel at a point in screen points.
    static func brightness(of image: UIImage, at point: CGPoint) -> CGFloat? {
        guard let cg = image.cgImage else { return nil }
        let scale = image.scale
        let x = Int(point.x * scale), y = Int(point.y * scale)
        guard x >= 0, y >= 0, x < cg.width, y < cg.height, let crop = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (CGFloat(pixel[0]) + CGFloat(pixel[1]) + CGFloat(pixel[2])) / (3 * 255)
    }
}
