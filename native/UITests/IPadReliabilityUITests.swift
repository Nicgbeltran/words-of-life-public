import XCTest

/// Populated Release coverage complements the drawing stress tests. A process being alive
/// is insufficient: query real controls after every resize, navigation and rotation.
final class IPadReliabilityUITests: XCTestCase {
    private var windowed = false

    override func setUp() {
        continueAfterFailure = false
        letKeyboardPromptPass()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        if windowed { multitasking("fullScreenApps") }
        super.tearDown()
    }

    private func alive(_ app: XCUIApplication, _ step: String, _ control: XCUIElement? = nil,
                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, step, file: file, line: line)
        XCTAssertTrue((control ?? app.buttons.firstMatch).waitForExistence(timeout: 8),
                      "App must answer after \(step)", file: file, line: line)
    }

    private func windowedApps() {
        windowed = true
        multitasking("windowedApps")
    }

    private func multitasking(_ choice: String) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 5) { settings.swipeUp() }
        guard row.waitForExistence(timeout: 5) else { return }
        row.tap()
        let button = settings.buttons["com.apple.settings.multitaskingAndGestures.\(choice)"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Requested multitasking mode must exist")
        if !button.isSelected { button.tap() }
        XCTAssertTrue(button.isSelected, "Requested multitasking mode must actually be selected")
        settings.terminate()
    }
    func testPopulatedNavigationAcrossWindowSizes() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_RELIABILITY_AUDIT") else {
            throw ReleaseGate.skip("Prepare an isolated populated simulator; set TEST_RUNNER_WOL_RELIABILITY_AUDIT=1")
        }
        try ReleaseGate.requireIPadStack()
        windowedApps()
        var reached: [Int] = []
        for commentary in ["YES", "NO"] {
            let app = XCUIApplication()
            app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
            app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
            // The column beside the text: Barnes, or another (TEST_RUNNER_WOL_RELIABILITY_BESIDE=every-work
            // sweeps Every work and At a glance, decision 90).
            let column = ProcessInfo.processInfo.environment["WOL_RELIABILITY_BESIDE"] ?? "barnes"
            app.launchArguments = ["-besideOpen", commentary, "-besideColumns", "(\"\(column)\")"]
            XCUIDevice.shared.orientation = .portrait
            app.launch()
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            alive(app, "launch, commentary \(commentary)")
            for width in [1000, 860, 744, 600, 420, 900] {
                let actual = resizeOfferedWindow(app, width: CGFloat(width))
                reached.append(Int(actual))
                app.typeKey("t", modifierFlags: [.command, .shift])
                let back = app.staticTexts["Read today"].firstMatch  // Today showing (a tab since decision 118)
                // The simulator can drop the first key after a launch or a relaunch (as the soak test
                // knows): once more only while the Bible still answers, never turning a hang into a pass.
                if !back.waitForExistence(timeout: 3), app.buttons["tab.bible"].firstMatch.exists {
                    app.typeKey("t", modifierFlags: [.command, .shift])
                }
                alive(app, "Today at \(Int(actual)), commentary \(commentary)", back)
                XCTAssertTrue(app.buttons["Read on"].firstMatch.exists, "Reference data must populate Today")
                let scroll = app.scrollViews.containing(.staticText, identifier: "Read today").firstMatch
                XCTAssertTrue(scroll.exists)
                scroll.swipeUp()
                alive(app, "scrolled Today", back)
                app.buttons["tab.bible"].firstMatch.tap()  // the Bible's tab takes Today's place
            XCTAssertTrue(back.waitForNonExistence(timeout: 4), "The Bible's tab must take Today's place")
                alive(app, "Back")
            }
            for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
                app.typeKey("t", modifierFlags: [.command, .shift])
                let back = app.staticTexts["Read today"].firstMatch  // Today showing (a tab since decision 118)
                // The simulator can drop the first key after a launch or a relaunch (as the soak test
                // knows): once more only while the Bible still answers, never turning a hang into a pass.
                if !back.waitForExistence(timeout: 3), app.buttons["tab.bible"].firstMatch.exists {
                    app.typeKey("t", modifierFlags: [.command, .shift])
                }
                alive(app, "Today before rotation", back)
                XCUIDevice.shared.orientation = orientation
                alive(app, "Today after rotation", back)
                app.buttons["tab.bible"].firstMatch.tap()  // the Bible's tab takes Today's place
                alive(app, "Bible after rotation")
            }
            app.terminate()
        }
        print("RELIABILITY widths reached: \(reached)")
        XCTAssertTrue(reached.contains { (720..<860).contains($0) }, "Exercise medium windows: \(reached)")
        XCTAssertTrue(reached.contains { $0 < 600 }, "Exercise compact windows: \(reached)")
        #endif
    }

    /// Windowed Apps can report an AX origin of zero while the window is centred.
    /// Anchor both drag coordinates to that window, rather than SpringBoard's origin.
    private func resizeOfferedWindow(_ app: XCUIApplication, width: CGFloat) -> CGFloat {
        for _ in 0..<4 {
            let window = app.windows.firstMatch
            let frame = window.frame
            let origin = window.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: frame.width - 6, dy: frame.height - 6))
            let to = origin.withOffset(CGVector(dx: width - 6, dy: min(frame.height, 500) - 6))
            from.press(forDuration: 0.5, thenDragTo: to, withVelocity: 250, thenHoldForDuration: 0.2)
            alive(app, "resize towards \(Int(width))")
            let after = window.frame.width
            if abs(after - width) < 8 || abs(after - frame.width) < 1 { break }
        }
        let actual = app.windows.firstMatch.frame.width
        print("RELIABILITY resize target \(Int(width)): \(Int(actual))")
        return actual
    }

    /// Opt-in sustained Release activity, on a private populated simulator with sync off.
    /// Report progress outside the moving app container so a stalled query has useful evidence.
    func testExtendedReleaseSession() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        // The gate can't turn this one on by itself: it needs a private copied study, a report path
        // and the paired durability check (docs/ipad-reliability.md › Sustained-session checks).
        // release-gate.sh runs this class's other two tests by name and leaves this one to its own run.
        let env = ProcessInfo.processInfo.environment
        guard let seconds = env["WOL_SOAK_SECONDS"].flatMap(Double.init), seconds >= 30,
              let path = env["WOL_SOAK_REPORT"], path.contains("/.local/") else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_SOAK_SECONDS and private TEST_RUNNER_WOL_SOAK_REPORT")
        }
        try ReleaseGate.requireIPadStack()
        let began = ProcessInfo.processInfo.systemUptime
        let run = UUID().uuidString
        var cycles = 0, rotations = 0, resumes = 0, relaunches = 0, recovered = 0
        var coldRelaunches = 0, commentaryOff = 0
        var step = "setup"
        var inkEvidence: [[String: Any]] = []
        var longest: Double = 0
        func report(_ finished: Bool) throws {
            let value: [String: Any] = [
                "completed": finished, "requestedSeconds": seconds,
                "runID": run,
                "elapsedSeconds": ProcessInfo.processInfo.systemUptime - began,
                "cycles": cycles, "rotations": rotations, "backgroundReturns": resumes,
                "relaunches": relaunches, "recoveredDrawings": recovered,
                "coldRelaunches": coldRelaunches, "commentaryOffLaunches": commentaryOff,
                "slowestCycleSeconds": longest, "currentStep": step, "inkEvidence": inkEvidence
            ]
            try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: path), options: .atomic)
        }
        try report(false)
        multitasking("fullScreenApps")
        let app = releaseFixture(commentary: "YES")
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        alive(app, "soak launch")
        while ProcessInfo.processInfo.systemUptime - began < seconds {
            step = "navigation cycle \(cycles + 1)"
            try report(false)
            let cycleStart = ProcessInfo.processInfo.systemUptime
            let passage = app.buttons.matching(NSPredicate(format: "label ENDSWITH '. Go to a passage'")).firstMatch
            XCTAssertTrue(passage.waitForExistence(timeout: 8))
            let original = passage.label
            let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Next chapter:'")).firstMatch
            XCTAssertTrue(next.waitForExistence(timeout: 8))
            next.tap()
            alive(app, "next chapter")
            let previous = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Previous chapter:'")).firstMatch
            previous.tap()
            XCTAssertTrue(app.buttons[original].waitForExistence(timeout: 8), "Chapter navigation must return")

            app.typeKey("t", modifierFlags: [.command, .shift])
            let back = app.staticTexts["Read today"].firstMatch  // Today showing (a tab since decision 118)
            // The simulator can drop the first key after restoring a drawing. Retry only
            // when the Bible still answers, so this never turns a frozen process into a pass.
            if !back.waitForExistence(timeout: 2), app.buttons[original].exists {
                app.typeKey("t", modifierFlags: [.command, .shift])
            }
            alive(app, "Today during soak", back)
            XCTAssertTrue(app.buttons["Read on"].firstMatch.exists, "Today must be populated")
            let scroll = app.scrollViews.containing(.staticText, identifier: "Read today").firstMatch
            XCTAssertTrue(scroll.exists)
            scroll.swipeUp()
            alive(app, "Today scroll during soak", back)
            if cycles % 2 == 0 {
                XCUIDevice.shared.orientation = XCUIDevice.shared.orientation == .portrait ? .landscapeLeft : .portrait
                rotations += 1
                alive(app, "Today rotation during soak", back)
            }
            app.buttons["tab.bible"].firstMatch.tap()  // the Bible's tab takes Today's place
            XCTAssertTrue(app.buttons[original].waitForExistence(timeout: 8))
            cycles += 1

            if cycles % 5 == 0 {
                step = "drawing recovery \(cycles)"
                try report(false)
                let words = "Synthetic soak \(run) cycle \(cycles)"
                let ink = try recoverSyntheticDrawing(app, words: words)
                inkEvidence.append(["words": words, "drawing": ink])
                recovered += 1
                relaunches += 1
            }
            if cycles % 9 == 0 {
                step = "background return \(cycles)"
                try report(false)
                XCUIDevice.shared.press(.home)
                XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended,
                              "A stopped app must not count as a successful background return")
                app.activate()
                resumes += 1
                alive(app, "return from background")
                XCTAssertTrue(app.buttons[original].waitForExistence(timeout: 8), "Backgrounding must retain the passage")
            }
            if cycles % 12 == 0 {
                step = "cold launch \(cycles)"
                try report(false)
                app.terminate()
                app.launchArguments = fixtureArguments(commentary: cycles % 24 == 0 ? "YES" : "NO")
                app.launch()
                app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
                relaunches += 1
                coldRelaunches += 1
                if cycles % 24 != 0 { commentaryOff += 1 }
                alive(app, "cold relaunch during soak")
            }
            longest = max(longest, ProcessInfo.processInfo.systemUptime - cycleStart)
            try report(false)
            print("SOAK cycles=\(cycles) elapsed=\(Int(ProcessInfo.processInfo.systemUptime - began)) recovered=\(recovered)")
        }
        XCTAssertGreaterThan(cycles, 0)
        if seconds >= 300 {
            XCTAssertGreaterThanOrEqual(cycles, 24, "The full soak must exercise both commentary configurations")
            XCTAssertGreaterThan(coldRelaunches, 0)
            XCTAssertGreaterThan(commentaryOff, 0)
            XCTAssertGreaterThan(resumes, 0)
            XCTAssertGreaterThan(recovered, 0)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Completed extended Release session"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
        step = "finished"
        try report(true)
        #endif
    }

    func testStageManagerNavigationAndResize() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_STAGE_MANAGER_AUDIT") else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_STAGE_MANAGER_AUDIT=1 on a private simulator")
        }
        try ReleaseGate.requireIPadStack()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let row = settings.staticTexts["Multitasking & Gestures"]
        if !row.waitForExistence(timeout: 5) { settings.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let buttons = settings.buttons.allElementsBoundByIndex
        print("MULTITASKING MODES: \(buttons.map { "\($0.identifier): \($0.label)" })")
        guard let stage = buttons.first(where: {
            $0.identifier.lowercased().contains("stagemanager") || $0.label.lowercased().contains("stage manager")
        }) else {
            settings.terminate()
            throw ReleaseGate.skip("This simulator's Settings don't offer Stage Manager (an iPad Air 13-inch simulator on iOS 26.5 does)")
        }
        windowed = true  // Arm cleanup before changing the mode, including assertion failures.
        if !stage.isSelected { stage.tap() }
        XCTAssertTrue(stage.isSelected, "Stage Manager must actually be selected")
        settings.terminate()
        let app = releaseFixture(commentary: "YES")
        app.launch()
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        var widths: [CGFloat] = []
        for width in [900, 600, 980] {
            widths.append(resizeOfferedWindow(app, width: CGFloat(width)))
            let passage = app.buttons.matching(NSPredicate(format: "label ENDSWITH '. Go to a passage'")).firstMatch
            let original = passage.label
            app.typeKey("t", modifierFlags: [.command, .shift])
            let back = app.staticTexts["Read today"].firstMatch  // Today showing (a tab since decision 118)
            alive(app, "Stage Manager Today", back)
            let scroll = app.scrollViews.containing(.staticText, identifier: "Read today").firstMatch
            XCTAssertTrue(scroll.exists)
            scroll.swipeUp()
            alive(app, "Stage Manager scrolling", back)
            app.buttons["tab.bible"].firstMatch.tap()  // the Bible's tab takes Today's place
            XCTAssertTrue(back.waitForNonExistence(timeout: 4), "Stage Manager: the Bible's tab must take Today's place")
            XCTAssertTrue(app.buttons[original].waitForExistence(timeout: 8))
            alive(app, "Stage Manager Back")
        }
        XCTAssertGreaterThan((widths.max() ?? 0) - (widths.min() ?? 0), 100, "Stage Manager must actually resize")
        app.terminate()
        #endif
    }

    private func fixtureArguments(commentary: String) -> [String] {
        ["-besideOpen", commentary, "-besideColumns", "(barnes)", "-drawingTypedWordsOpen", "NO"]
    }

    private func releaseFixture(commentary: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchArguments = fixtureArguments(commentary: commentary)
        return app
    }

    private func recoverSyntheticDrawing(_ app: XCUIApplication, words: String) throws -> [String: Any] {
        let noteClose = app.buttons["Close note"]
        if noteClose.exists { noteClose.tap() }
        let unfold = app.buttons["Show your writing"]
        if unfold.exists { unfold.tap() }
        // + Note › By Hand (lane w1-navigation: the column's pen button went into + Note).
        let add = app.buttons["yourWriting.newNote"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let writing = app.buttons.matching(NSPredicate(format: "label == 'By Hand' OR label == 'Write a note by hand'")).firstMatch
        if !writing.waitForExistence(timeout: 3) { add.tap() }
        XCTAssertTrue(writing.waitForExistence(timeout: 8))
        writing.tap()
        let close = app.buttons["saveAndClose"]
        alive(app, "new synthetic drawing", close)
        app.buttons["typedWords"].tap()
        let text = app.textViews["The note’s words"]
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        text.tap()
        text.typeText(words)
        XCTAssertTrue((text.value as? String)?.contains(words) == true)
        app.buttons["typedWords"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 2))
        app.buttons["Pen (an even line)"].tap()
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.62))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.64)))
        // Unsaved ink: the box's one button reads Done (Close with nothing to save; lane S2 step 2).
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'saveAndClose' AND label == 'Done'")).firstMatch.waitForExistence(timeout: 8), "A real stroke must make unsaved ink")
        let checkpoint = try waitForCheckpoint(words: words)
        let ink = try XCTUnwrap(checkpoint["drawing"] as? [String: Any])
        app.terminate()
        app.launch()
        alive(app, "recovered synthetic drawing", close)
        let restored = try waitForCheckpoint(words: words)
        let restoredInk = try XCTUnwrap(restored["drawing"] as? [String: Any])
        if let path = ProcessInfo.processInfo.environment["WOL_SOAK_REPORT"], path.contains("/.local/") {
            let file = URL(fileURLWithPath: path).deletingLastPathComponent().appending(path: "ink-\(words).json")
            try JSONSerialization.data(withJSONObject: ["before": ink, "after": restoredInk], options: [.sortedKeys])
                .write(to: file, options: .atomic)
        }
        XCTAssertTrue(sameInk(ink, restoredInk), "Restoring must retain the actual ink")
        app.buttons["typedWords"].tap()
        XCTAssertTrue(text.waitForExistence(timeout: 8))
        XCTAssertTrue((text.value as? String)?.contains(words) == true, "Recovery must retain the typed words")
        app.buttons["typedWords"].tap()
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 2), "Save and close must return to the Bible")
        alive(app, "saved recovered drawing")
        if noteClose.exists { noteClose.tap() }
        return ink
    }

    /// PencilKit re-samples its path. Require the same contour within 0.05 page point,
    /// pressure within 0.0001, and exact stroke count/order/style and strings.
    private func sameInk(_ left: Any, _ right: Any) -> Bool {
        if let a = left as? [String: Any], let b = right as? [String: Any] {
            return Set(a.keys) == Set(b.keys) && a.allSatisfy {
                if $0.key == "points", let x = $0.value as? [[Double]], let y = b[$0.key] as? [[Double]],
                   x.allSatisfy({ $0.count == 3 }), y.allSatisfy({ $0.count == 3 }) {
                    return samePath(x, y)
                }
                return sameInk($0.value, b[$0.key]!)
            }
        }
        if let a = left as? [Any], let b = right as? [Any] {
            return a.count == b.count && zip(a, b).allSatisfy { sameInk($0, $1) }
        }
        if let a = left as? NSNumber, let b = right as? NSNumber {
            return abs(a.doubleValue - b.doubleValue) <= 0.0001
        }
        if let a = left as? String, let b = right as? String { return a == b }
        return left is NSNull && right is NSNull
    }

    private func samePath(_ a: [[Double]], _ b: [[Double]]) -> Bool {
        guard a.count > 1, b.count > 1 else { return a == b }
        func directed(_ source: [[Double]], _ target: [[Double]]) -> Bool {
            var samples: [[Double]] = []
            for (x, y) in zip(source, source.dropFirst()) {
                let count = max(1, Int(ceil(hypot(y[0] - x[0], y[1] - x[1]) / 0.025)))
                for i in 0..<count {
                    let t = Double(i) / Double(count)
                    samples.append(zip(x, y).map { $0 + t * ($1 - $0) })
                }
            }
            samples.append(source.last!)
            return samples.allSatisfy { p in
                var nearest = Double.infinity, pressure = 0.0
                for (x, y) in zip(target, target.dropFirst()) {
                    let dx = y[0] - x[0], dy = y[1] - x[1], squared = dx * dx + dy * dy
                    let t = squared > 0 ? min(1, max(0, ((p[0] - x[0]) * dx + (p[1] - x[1]) * dy) / squared)) : 0
                    let distance = hypot(p[0] - x[0] - t * dx, p[1] - x[1] - t * dy)
                    if distance < nearest { nearest = distance; pressure = x[2] + t * (y[2] - x[2]) }
                }
                return nearest <= 0.05 && abs(p[2] - pressure) <= 0.0001
            }
        }
        return directed(a, b) && directed(b, a)
    }

    private func waitForCheckpoint(words: String) throws -> [String: Any] {
        let end = Date().addingTimeInterval(8)
        while Date() < end {
            let folder = try nativeFixtureFolder()
            if let data = try? Data(contentsOf: folder.appending(path: "DrawingInProgress.json")),
               let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let editing = value["editing"] as? [String: Any], (editing["body"] as? String)?.contains(words) == true,
               let drawing = value["drawing"] as? [String: Any],
               let strokes = drawing["strokes"] as? [[String: Any]], !strokes.isEmpty {
                return value
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        throw NSError(domain: "IPadReliabilityUITests", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "No durable recovery copy with the current words and ink"])
    }

    private func nativeFixtureFolder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["WOL_SOAK_DEVICE_DATA"],
              path.contains("/CoreSimulator/Devices/"), path.hasSuffix("/data/Containers/Data/Application") else {
            throw NSError(domain: "IPadReliabilityUITests", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "A simulator-only WOL_SOAK_DEVICE_DATA root is required"])
        }
        let folders = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path),
                                                                 includingPropertiesForKeys: nil)
            .map { $0.appending(path: "Library/Application Support/Words of Life/Native") }
            .filter { FileManager.default.fileExists(atPath: $0.appending(path: "Study.store").path) }
        XCTAssertEqual(folders.count, 1, "Resolve the current moving app container without using a stale path")
        return try XCTUnwrap(folders.first)
    }
}
