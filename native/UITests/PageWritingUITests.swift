import XCTest

/// Writing on the Bible's page by touch (lane 4, lane 5 and lane B, docs/written-on-the-page.md;
/// Model/PageWriting.swift): Make room opens ruled room under a highlighted verse (no highlight
/// opens it by itself since lane 5), a finger (the simulator's stand-in for the Pencil) writes in
/// it, writing in the margin lane beside a verse makes a section there, the section folds to one
/// line with its first words read from the ink, Open all brings it back, the iPad turns, and its
/// window is dragged narrower and wider (portrait first, then landscape), checking after every step
/// that the app still answers and the writing is still there. A second test taps a gloss under the
/// lane's empty canvas (it opens) and writes across another (it writes).
///
/// The writing layer's parts are inside the chapter's text view, which is one accessibility
/// element, so the app (DEBUG) writes where they are and what they hold to WOL_PAGE_WRITING_DUMP.
/// A fresh study per run; NASB95 comes from this simulator copy's Documents/Import (as
/// MemoryPageUITests). Run with TEST_RUNNER_WOL_QA_STORE and -parallel-testing-enabled NO.
final class PageWritingUITests: XCTestCase {
    var app: XCUIApplication!
    var dump: URL!
    var steps: [String] = []
    var windowed = false

    override func setUp() {
        continueAfterFailure = false
        letKeyboardPromptPass()
    }

    override func tearDown() {
        app?.terminate()
        XCUIDevice.shared.orientation = .portrait
        if windowed { multitasking("fullScreenApps") }
        super.tearDown()
    }

    override class func tearDown() {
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

    /// The step just taken, and the app still answering after it: a real control is queried (a hung
    /// app's queries time out; a process alive proves nothing).
    func alive(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        steps.append(step)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let running = app.state == .runningForeground
        // A real control answers: the reader's passage picker and text, or, where the split has
        // folded to one column showing Notes (docs/ipad-reliability.md), the Notes column's Write by
        // hand (its heading's, "Write a note by hand", since decision 105 took the empty column's
        // repeated chip away) or its Study tools.
        // Lane w1-navigation: Your writing's + Note holds Write by hand now.
        let notesColumn = app.buttons.matching(NSPredicate(format:
            "label == 'Write by hand' OR identifier == 'yourWriting.newNote' OR identifier == 'studyTools'")).firstMatch
        let answers = running && (readerShows() || notesColumn.waitForExistence(timeout: 8))
        if !(running && answers) {
            shot("stopped after \(step)")
            XCTFail("the app \(running ? "stopped answering" : "stopped") after: \(steps.joined(separator: " › "))", file: file, line: line)
        }
    }

    /// The reader (its passage picker and its text) is on screen, on whichever chapter (a test turns
    /// to Romans 9).
    func readerShows() -> Bool {
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Romans ", "Go to a passage")).firstMatch
        return picker.waitForExistence(timeout: 4) && picker.isHittable && app.textViews.firstMatch.waitForExistence(timeout: 4)
    }

    /// Where the split has folded to one column showing Notes: the reader brought forward through
    /// the sidebar's Bible (AppModel.leaveToday shows the reader's column).
    func showReader() {
        for _ in 0..<2 where !readerShows() {
            let sidebar = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'sidebar'")).firstMatch
            if sidebar.waitForExistence(timeout: 3) { sidebar.tap() }
            let bible = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Bible'")).firstMatch
            if bible.waitForExistence(timeout: 3) { bible.tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        if !readerShows() { shot("the reader not brought forward") }
        alive("the reader brought forward")
    }

    /// The right margin dragged into view by a finger (lane side-margins: at home in a tile beside Notes
    /// it lies mostly past the tile's edge), the page moving sideways only.
    func revealRightMargin() {
        guard let s = state("the page placed", { $0["visible"] != nil && $0["laneFrame"] != nil }),
              let visible = s["visible"] as? [Double], let lane = s["laneFrame"] as? [Double] else { return }
        let y = visible[1] + visible[3] * 0.4
        point(visible[0] + visible[2] - 60, y).press(forDuration: 0.05, thenDragTo: point(visible[0] + 60, y + 3),
                                                    withVelocity: XCUIGestureVelocity(600), thenHoldForDuration: 0.4)
        _ = state("the right margin in view") { j in
            let f = j["laneFrame"] as? [Double] ?? lane
            return f[0] + f[2] <= visible[0] + visible[2] + 4
        }
        alive("the right margin dragged into view")
    }

    /// What the writing layer last wrote, once `ok` holds (or nil after `timeout`).
    func state(_ what: String, timeout: TimeInterval = 10, quiet: Bool = false, _ ok: ([String: Any]) -> Bool) -> [String: Any]? {
        let end = Date().addingTimeInterval(timeout)
        var last: [String: Any] = [:]
        repeat {
            if let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                last = json
                if ok(json) { return json }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        if quiet { return nil }
        shot("not seen: \(what)")
        let attachment = XCTAttachment(string: "\(what)\n\(last)")
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("not seen: \(what)")
        return nil
    }

    func latest() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    func rows(_ json: [String: Any], _ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }

    /// The section's canvas, loaded afresh from the record, tells every stroke it holds as one it
    /// loaded (PencilKit kept their identity on a real canvas), so a save gives them back exactly as
    /// kept and the merge never takes one for new and keeps it twice (R3's review3-1017-wol-1).
    func allTold(_ row: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(row["exact"] as? Int, strokes(row), "strokes the canvas gives back exactly as kept", file: file, line: line)
    }

    /// A lane stroke drawn from 20 to 170 points into the lane, kept where it was drawn across its
    /// section: where its ink starts and how wide it is, in ems of the text (the R2 review's finding
    /// 1: from 0.77.0 to 0.80.0 every point was kept at x 0, a tick, while a count of strokes passed).
    func keptWhereDrawn(_ json: [String: Any], _ row: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        let em = json["em"] as? Double ?? 20
        XCTAssertEqual(row["inkMinX"] as? Double ?? -1, 20 / em, accuracy: 8 / em, "where the stroke starts across the section",
                       file: file, line: line)
        XCTAssertEqual(row["inkWidth"] as? Double ?? 0, 150 / em, accuracy: 25 / em, "as wide as it was drawn", file: file, line: line)
    }
    func frame(_ row: [String: Any], _ key: String = "frame") -> [Double] { (row[key] as? [Double]) ?? [0, 0, 0, 0] }
    func strokes(_ row: [String: Any]) -> Int { row["strokes"] as? Int ?? 0 }
    func roomWritten(_ json: [String: Any]) -> Bool { rows(json, "rooms").contains { $0["end"] as? Int == 2 && strokes($0) > 0 } }

    /// A finger's stroke across a frame at a fraction of its height.
    func write(in f: [Double], y fraction: Double = 0.45, from x0: Double = 0.1, to x1: Double = 0.6) {
        let y = f[1] + f[3] * fraction
        point(f[0] + f[2] * x0, y).press(forDuration: 0.05, thenDragTo: point(f[0] + f[2] * x1, y + 3))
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

    /// The window dragged by its corner to `size` (as near as the screen allows), slowly, as
    /// EditingStressUITests does it in portrait: iPadOS doesn't follow a drag to the point, so up
    /// to three more drags bring the width within 8 points, stopping when one doesn't move it.
    /// Returns the size reached.
    /// The drags are anchored to the window (as IPadReliabilityUITests' are): Windowed Apps reports
    /// the window's accessibility origin as zero while it stands centred, so a corner found from the
    /// screen's origin missed it (the drags of the run before didn't take). Where the window really
    /// stands on the screen comes from the app's dump, so the drag never leaves the screen.
    @discardableResult
    func resize(to size: CGSize, _ name: String) -> CGSize {
        let bounds = screen.frame
        let start = app.windows.firstMatch.frame.size
        var now = start
        for attempt in 0..<8 {
            let window = app.windows.firstMatch
            let f = window.frame
            // Room to grow to the screen's edge: known when the dump's window is this one (the
            // reader writes it as it's laid out); else a step at a time, never off the screen.
            var room = CGSize(width: 150, height: 150)
            // Where the window's top left really is: the app's own word when it's this window
            // (accessibility can say zero for a centred window); else the window element's.
            var origin = window.coordinate(withNormalizedOffset: .zero)
            if let w = latest()["window"] as? [Double], abs(w[2] - f.width) < 2, abs(w[3] - f.height) < 2 {
                // At most 150 points a drag, and never within 40 of the screen's edge (a drag that
                // ended by the edge was refused in landscape).
                room = CGSize(width: min(150, bounds.width - 40 - (w[0] + w[2])), height: min(150, bounds.height - 40 - (w[1] + w[3])))
                origin = point(w[0], w[1])
            }
            let goal = CGSize(width: min(size.width, bounds.width, f.width + max(0, room.width)),
                              height: min(size.height, bounds.height, f.height + max(0, room.height)))
            if abs(f.width - goal.width) <= 8 && abs(f.height - goal.height) <= 8 { break }
            origin.withOffset(CGVector(dx: f.width - 6, dy: f.height - 6))
                .press(forDuration: 0.5, thenDragTo: origin.withOffset(CGVector(dx: goal.width - 6, dy: goal.height - 6)),
                       withVelocity: 250, thenHoldForDuration: 0.2)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            alive(attempt == 0 ? name : "\(name), again")
            let before = now
            now = app.windows.firstMatch.frame.size
            if abs(now.width - before.width) < 1 && abs(now.height - before.height) < 1 { break }  // the drag didn't take
        }
        print("RESIZE \(name): \(Int(start.width))x\(Int(start.height)) -> \(Int(now.width))x\(Int(now.height))")
        return now
    }

    func launch(store: String, demo: String, words: String? = nil, extra: [String: String] = [:]) {
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DEMO"] = demo
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = dump.path
        app.launchEnvironment["WOL_WRITING_MARGIN"] = "note"
        // The ink's first words, as Vision would read them (Vision itself is checked in the logic tests).
        if let words { app.launchEnvironment["WOL_PAGE_WRITING_WORDS"] = words }
        // The simulator's finger is the Pencil, which writes beside the text any time (a finger
        // draws only while the ink bar shows); `extra` can set it back to a finger ("0").
        app.launchEnvironment["WOL_FINGER_IS_PENCIL"] = "1"
        for (key, value) in extra { app.launchEnvironment[key] = value }
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
        app.launchArguments += ["-besideOpen", "NO", "-fontSize", "20", "-unsavedNote:" + store, ""]
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
    }

    func scratch() throws -> String {
        guard let base = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder")
        }
        let store = base + "-writing-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: store, withIntermediateDirectories: true)
        dump = URL(fileURLWithPath: store).appending(path: "page-writing.json")
        return store
    }

    func testHighlightRoomWriteFoldTurnResizeAndPull() throws {
        let store = try scratch()
        // Full screen until the resizing (a window size remembered from a run before would start
        // the page narrow); Windowed Apps from step 6.
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait,select=2,reveal", words: "Spirit of life")

        // 1. A highlight on verse 2 opens ruled room under it.
        // The selection bar's colour button opens the colours (0.76.0, decision 93).
        let colours = app.buttons["selection-highlight"]
        XCTAssertTrue(colours.waitForExistence(timeout: 180), "the selection bar on Romans 8:2")
        colours.tap()
        let gold = app.buttons["Highlight gold"]
        if !gold.waitForExistence(timeout: 4) { colours.tap() }
        XCTAssertTrue(gold.waitForExistence(timeout: 6), "the colours")
        gold.tap()
        // The colours close (Escape, if they stay).
        if gold.waitForExistence(timeout: 1) { app.typeKey(XCUIKeyboardKey.escape, modifierFlags: []) }
        alive("highlight verse 2")
        // No room opens by itself (lane 5): one tap on the bar's Make room opens it (decision 105).
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        if let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            XCTAssertTrue(rows(json, "rooms").isEmpty, "a highlight opens no room")
        }
        let make = app.buttons["selection-makeRoom"]
        XCTAssertTrue(make.waitForExistence(timeout: 6), "Make room on the bar")
        make.tap()
        // The first touch after launch can be lost: once more if no room came.
        if state("a room under verse 2", timeout: 5, quiet: true, { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) == nil,
           make.exists, make.isHittable { make.tap() }
        alive("make room under verse 2")
        guard var s = state("room under verse 2", { rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) else { return }
        let room = rows(s, "rooms").first { $0["end"] as? Int == 2 }!
        XCTAssertGreaterThan(frame(room)[3], 120, "six ruled lines")
        shot("room under 8:2")

        // 2. A finger writes in it; the writing is kept.
        write(in: frame(room))
        alive("write in the room")
        guard let written = state("writing kept in the room", { self.roomWritten($0) }) else { return }
        s = written
        shot("written in the room")

        // 3. Writing in the lane beside verse 4 makes a section there.
        XCTAssertEqual(s["lane"] as? Bool, true, "the lane shows in landscape")
        let firstLane = Int((s["laneWidth"] as? Double ?? 0).rounded())
        XCTAssertEqual(firstLane, 300, "the right margin, full screen in landscape (lane side-margins)")
        guard let lane = s["laneFrame"] as? [Double], let verse4 = (s["verses"] as? [String: Double])?["4"] else {
            XCTFail("no lane or verse 4 in \(s)")
            return
        }
        let y4 = verse4 + 12
        point(lane[0] + 20, y4).press(forDuration: 0.05, thenDragTo: point(lane[0] + 170, y4 + 3))
        alive("write in the lane beside verse 4")
        guard let section = state("a section at verse 4", timeout: 12, { rows($0, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 } }) else { return }
        let row = rows(section, "sections").first { $0["start"] as? Int == 4 }!
        XCTAssertEqual(row["ruled"] as? Int, 0, "the margin is plain paper")
        shot("a section beside 8:4")

        // 4. It folds to one line, with its count and the first words read from its ink (on a
        // worker; the line's words change when they come, its height doesn't), and Open all opens it.
        let fold = frame(row, "fold")
        // The fold button sits at the margin's far end, past the tile's edge at home (lane side-margins),
        // and here a finger is the Pencil (it writes, it doesn't move the page): the button by its name,
        // which XCUITest scrolls into view.
        if let visible = section["visible"] as? [Double], fold[0] + fold[2] > visible[0] + visible[2] {
            let button = app.buttons["pageWriting.fold.4"]
            XCTAssertTrue(button.waitForExistence(timeout: 8), "verse 4's fold button")
            button.tap()
        } else {
            point(fold[0] + fold[2] / 2, fold[1] + fold[3] / 2).tap()
        }
        alive("fold the section")
        guard let folded = state("the section folded with its first words", { json in
            guard let r = self.rows(json, "sections").first(where: { $0["start"] as? Int == 4 }) else { return false }
            return r["folded"] as? Bool == true && (r["line"] as? String ?? "").contains("Spirit of life")
        }) else { return }
        let foldedRow = rows(folded, "sections").first { $0["start"] as? Int == 4 }!
        XCTAssertLessThan(frame(foldedRow)[3], 40, "one line")
        XCTAssertTrue((foldedRow["line"] as? String ?? "").contains("1 line"), "its count before its words: \(foldedRow["line"] ?? "")")
        shot("folded")
        if let bar = folded["foldAll"] as? [Double] {
            point(bar[0] + bar[2] - 20, bar[1] + bar[3] / 2).tap()
            alive("open all")
            _ = state("open again", { rows($0, "sections").first { $0["start"] as? Int == 4 }?["folded"] as? Bool == false })
        } else {
            XCTFail("no Fold all / Open all")
        }

        // 5. Turned to portrait: the room and the section stay, with their writing.
        XCUIDevice.shared.orientation = .portrait
        alive("turn to portrait")
        _ = state("writing after turning", { self.roomWritten($0) })
        shot("portrait")

        // 6. Real window resizing, portrait first (as EditingStressUITests resizes; a full-screen
        // landscape window took no corner drag). The window is dragged narrower and wider; where the
        // split folds to one column, the reader is brought forward (the sidebar's Bible). Since lane
        // side-margins the margin keeps its 300 points at every width (the page moves sideways where
        // it's wider than the tile), never narrowed or gone. The room and the section keep their
        // writing and the app answers throughout.
        multitasking("windowedApps")
        windowed = true
        app.activate()
        alive("Windowed Apps on")
        resize(to: CGSize(width: screen.frame.width, height: 1000), "portrait, shorter")
        var seen: [(window: Int, lane: Int)] = [(1366, firstLane)]
        for width: CGFloat in [900, 780, 700, 600, 560, 620, 650, 665, 680, 700, 900, screen.frame.width] {
            let reached = resize(to: CGSize(width: width, height: 1000), "portrait window \(Int(width))")
            if !readerShows() { showReader() }
            guard readerShows() else {
                seen.append((Int(reached.width), -1))  // one column, and it's Notes
                continue
            }
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))  // the layer placed again
            let now = latest()
            XCTAssertTrue(roomWritten(now), "the room's writing at \(Int(reached.width)): \(rows(now, "rooms"))")
            let laneWidth = now["lane"] as? Bool == true ? Int((now["laneWidth"] as? Double ?? 0).rounded()) : 0
            seen.append((Int(reached.width), laneWidth))
            shot("portrait \(Int(reached.width)), lane \(laneWidth)")
        }
        shot("portrait after resizing")

        // 7. Full screen again and turned to landscape: the margin as it was, with the writing.
        multitasking("fullScreenApps")
        windowed = false
        app.activate()
        XCUIDevice.shared.orientation = .landscapeLeft
        alive("full screen, landscape")
        if !readerShows() { showReader() }
        guard let back = state("the lane back", { $0["lane"] as? Bool == true && ($0["laneWidth"] as? Double ?? 0) > 240 }) else { return }
        seen.append((Int(app.windows.firstMatch.frame.width), Int((back["laneWidth"] as? Double ?? 0).rounded())))
        print("WIDTHS AND LANES: \(seen)")
        let lanes = seen.map(\.lane).filter { $0 >= 0 }
        XCTAssertTrue(seen.contains { $0.window < 700 }, "the window never got narrow (Windowed Apps off?): \(seen)")
        XCTAssertTrue(lanes.allSatisfy { $0 == 300 }, "the margin kept its width at every window width: \(seen)")
        XCTAssertEqual(lanes.last, 300, "the margin after resizing: \(seen)")
        _ = state("the section after resizing", { json in self.rows(json, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 } })
        shot("after resizing")
        if let latest = state("room still there", { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }),
           let again = rows(latest, "rooms").first(where: { $0["end"] as? Int == 2 }) {
            let before = strokes(again)
            write(in: frame(again), y: 0.7)
            alive("write in the room again")
            _ = state("a second stroke kept", { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 && self.strokes($0) > before } })
        }
    }

    /// The ink bar's Eraser reaches the writing beside the words (2026-10-16: "eraser doesn't seem
    /// to work… when writing on the bible itself"). Until 0.80.1 the room's and the lane's canvases
    /// kept their pen whatever the bar chose, so erasing there wrote more. Room is made under verse
    /// 2 and written in, the lane beside verse 4 is written in, then with the Eraser chosen (and the
    /// bar put away, as the Pencil works with it hidden) a rub across each takes its strokes off;
    /// choosing the pen again writes again.
    func testTheEraserTakesWritingOffTheRoomAndTheMargin() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait,select=2,reveal")
        let make = app.buttons["selection-makeRoom"]
        XCTAssertTrue(make.waitForExistence(timeout: 180), "Make room on the bar for Romans 8:2")
        make.tap()
        // The first touch after launch can be lost: once more if no room came.
        if state("a room under verse 2", timeout: 5, quiet: true, { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) == nil,
           make.exists, make.isHittable { make.tap() }
        alive("make room under verse 2")
        guard let made = state("room under verse 2", { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) else { return }
        let room = rows(made, "rooms").first { $0["end"] as? Int == 2 }!
        write(in: frame(room), y: 0.3)
        write(in: frame(room), y: 0.6)
        alive("write in the room")
        guard let written = state("writing kept in the room", { self.roomWritten($0) }) else { return }
        guard let lane = written["laneFrame"] as? [Double], let verse4 = (written["verses"] as? [String: Double])?["4"] else {
            XCTFail("no lane or verse 4 in \(written)")
            return
        }
        let y4 = verse4 + 12
        point(lane[0] + 20, y4).press(forDuration: 0.05, thenDragTo: point(lane[0] + 170, y4 + 3))
        alive("write in the lane beside verse 4")
        guard let both = state("a section at verse 4", timeout: 12, { self.rows($0, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 } }) else { return }
        // Where it was written, across the lane (until 0.80.1 every point landed at x 0: a tick).
        keptWhereDrawn(both, rows(both, "sections").first { $0["start"] as? Int == 4 }!)
        shot("written in the room and the margin")

        // The Eraser, chosen in the ink bar; the bar put away.
        let ink = app.buttons["inkOnText"]
        if ink.waitForExistence(timeout: 4), ink.isHittable {
            ink.tap()
        } else {
            let overflow = app.buttons["OverflowBarButtonItem"]
            XCTAssertTrue(overflow.waitForExistence(timeout: 5), "the toolbar's overflow")
            overflow.tap()
            let item = app.buttons.matching(NSPredicate(format: "label == 'Ink on the text' OR label == 'Ink'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Ink in the overflow")
            item.tap()
        }
        let eraser = app.buttons["inkEraser"]
        XCTAssertTrue(eraser.waitForExistence(timeout: 8), "the ink bar's Eraser")
        eraser.tap()
        XCTAssertTrue(eraser.isSelected, "the Eraser is chosen")
        app.buttons["inkDone"].tap()
        alive("the Eraser chosen")

        // A rub across each piece of writing takes it off.
        let roomNow = rows(both, "rooms").first { $0["end"] as? Int == 2 }!
        for y in [0.3, 0.6] { write(in: frame(roomNow), y: y, from: 0.05, to: 0.7) }
        alive("erase in the room")
        _ = state("the room's writing erased", timeout: 12, { json in
            self.rows(json, "rooms").contains { $0["end"] as? Int == 2 && self.strokes($0) == 0 }
        })
        // Passes across the whole section (where its stroke landed varies), short of its fold button.
        let section = frame(rows(both, "sections").first { $0["start"] as? Int == 4 }!)
        for y in [0.15, 0.35, 0.55, 0.75, 0.9] { write(in: section, y: y, from: 0.02, to: 0.85) }
        alive("erase in the margin")
        _ = state("the margin's writing erased", timeout: 12, { json in
            !self.rows(json, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 }
        })
        shot("erased from the room and the margin")

        // The pen again: the room writes again.
        let open = app.buttons["inkOnText"]
        if open.waitForExistence(timeout: 4), open.isHittable { open.tap() }
        let pen = app.buttons["inkPen"]
        if pen.waitForExistence(timeout: 8) {
            pen.tap()
            app.buttons["inkDone"].tap()
            write(in: frame(roomNow), y: 0.45)
            alive("write again with the pen")
            _ = state("the pen writes in the room again", timeout: 12, { self.roomWritten($0) })
        }
    }

    /// Writing not yet kept when the page turns is kept where it was written (0.80.2, the R2
    /// review's findings 2 and 3). The save delay is stretched to 30 s, so nothing saves on its own:
    /// only the page turn's flush can keep it. Writing beside Romans 8:4 then › keeps a section on
    /// Romans 8, not lost and not on Romans 9. Then writing inside that section and in the lane just
    /// below it, then ›: all three strokes are kept (the lane's used to be overwritten by the
    /// section's own save).
    func testWritingNotYetKeptIsKeptWhenThePageTurns() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait", extra: ["WOL_WRITING_SAVE_DELAY": "30"])
        guard let s = state("the lane beside Romans 8", timeout: 180, { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }),
              let lane = s["laneFrame"] as? [Double], let verse4 = (s["verses"] as? [String: Double])?["4"] else { return }
        let next = app.buttons["Next chapter: Romans 9"], previous = app.buttons["Previous chapter: Romans 8"]
        func turnAndBack(_ step: String) {
            XCTAssertTrue(next.waitForExistence(timeout: 8), "› before \(step)")
            next.tap()
            XCTAssertTrue(previous.waitForExistence(timeout: 8), "on Romans 9 after \(step)")
            alive("Romans 9 after \(step)")
            previous.tap()
            XCTAssertTrue(next.waitForExistence(timeout: 8), "back on Romans 8 after \(step)")
        }
        let y4 = verse4 + 12
        point(lane[0] + 20, y4).press(forDuration: 0.05, thenDragTo: point(lane[0] + 170, y4 + 3))
        turnAndBack("writing beside 8:4")
        guard let kept = state("the lane's writing kept on Romans 8:4", timeout: 12, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 }
        }) else { return }
        let section = rows(kept, "sections").first { $0["start"] as? Int == 4 }!
        keptWhereDrawn(kept, section)
        allTold(section)
        shot("kept on Romans 8:4 after the page turned")

        // Inside the section, then in the lane just below it (still verse 4's), then ›.
        let f = frame(section)
        let below = min(f[1] + f[3] + 8, ((kept["verses"] as? [String: Double])?["5"] ?? f[1] + f[3] + 30) - 6)
        point(f[0] + 20, f[1] + f[3] * 0.6).press(forDuration: 0.05, thenDragTo: point(f[0] + 140, f[1] + f[3] * 0.6 + 2))
        point(f[0] + 20, below).press(forDuration: 0.05, thenDragTo: point(f[0] + 170, below + 2))
        turnAndBack("writing in and below the section")
        if let three = state("all three strokes kept in the section", timeout: 12, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) == 3 }
        }) { allTold(rows(three, "sections").first { $0["start"] as? Int == 4 }!) }
        shot("three strokes kept")
    }

    /// Writing in the lane just below a section, then in the section, before either saves: the
    /// lane's writing goes into the section beside the section's own unsaved writing, never replaced
    /// by it (the R2 review's finding 3, 2026-10-16). No page turn: each saves on its own pause,
    /// stretched to 5 s so the two strokes land inside it (the lane's saves first, as when he writes
    /// below a section and then crosses a t in it). Until 0.80.2 the lane wrote the saved record and
    /// the section's own save then replaced it, so the lane's stroke went.
    func testLaneWritingBelowASectionIsKeptBesideItsUnsavedWriting() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait", extra: ["WOL_WRITING_SAVE_DELAY": "5"])
        guard let s = state("the lane beside Romans 8", timeout: 180, { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }),
              let lane = s["laneFrame"] as? [Double], let visible = s["visible"] as? [Double] else { return }
        // A verse of three lines or more on the screen, so there's lane left below a new section's
        // two lines and still beside that verse.
        let em = s["em"] as? Double ?? 20
        let tops = (s["verses"] as? [String: Double] ?? [:]).compactMap { key, top in Int(key).map { ($0, top) } }.sorted { $0.0 < $1.0 }
        guard let tall = zip(tops, tops.dropFirst()).first(where: { this, next in
            // Three lines (2.9 of the line height: the Bible's tile is 70% wide since decision 118,
            // so Romans 8's verses wrap to three lines at most here).
            next.1 - this.1 > em * 1.52 * 2.9 && this.1 > visible[1] + 10 && next.1 < visible[1] + visible[3] - 10
        }) else {
            XCTFail("no verse of three lines on the screen: \(tops) in \(visible)")
            return
        }
        let (verse, top) = tall.0, nextTop = tall.1.1
        point(lane[0] + 20, top + 12).press(forDuration: 0.05, thenDragTo: point(lane[0] + 170, top + 15))
        alive("write in the lane beside verse \(verse)")
        guard let made = state("a section at verse \(verse)", timeout: 15, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == verse && self.strokes($0) == 1 }
        }) else { return }
        let section = rows(made, "sections").first { $0["start"] as? Int == verse }!
        keptWhereDrawn(made, section)
        let f = frame(section)
        let below = f[1] + f[3] + 8
        XCTAssertLessThan(below, nextTop - 6, "lane left below the section beside verse \(verse) (\(f), the next verse at \(nextTop))")

        // The lane below the section first, then inside the section, within the pause.
        point(f[0] + 20, below).press(forDuration: 0.05, thenDragTo: point(f[0] + 170, below + 2))
        _ = state("the lane holds the stroke below the section", timeout: 4, { $0["lanePending"] as? Int == 1 })
        point(f[0] + 20, f[1] + f[3] * 0.6).press(forDuration: 0.05, thenDragTo: point(f[0] + 140, f[1] + f[3] * 0.6 + 2))
        alive("write below and in the section")
        _ = state("all three strokes kept in the section", timeout: 20, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == verse && self.strokes($0) == 3 }
        })
        // Past every pause: still three (the section's own save didn't replace them).
        RunLoop.current.run(until: Date().addingTimeInterval(7))
        alive("after the saves")
        let after = latest()
        XCTAssertEqual(rows(after, "sections").first { $0["start"] as? Int == verse }.map(strokes), 3, "kept: \(rows(after, "sections"))")
        XCTAssertEqual(after["lanePending"] as? Int ?? 0, 0, "nothing left waiting in the lane")
        shot("three strokes in the section")
    }

    /// The ink bar, opened from the toolbar (or its overflow in a narrow window).
    func openInkBar() {
        let ink = app.buttons["inkOnText"]
        if ink.waitForExistence(timeout: 4), ink.isHittable {
            ink.tap()
        } else {
            let overflow = app.buttons["OverflowBarButtonItem"]
            XCTAssertTrue(overflow.waitForExistence(timeout: 5), "the toolbar's overflow")
            overflow.tap()
            let item = app.buttons.matching(NSPredicate(format: "label == 'Ink on the text' OR label == 'Ink'")).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "Ink in the overflow")
            item.tap()
        }
        XCTAssertTrue(app.buttons["inkDone"].waitForExistence(timeout: 8), "the ink bar")
    }

    /// Draw with Finger: a finger writes in a room only while the ink bar shows; with the bar hidden
    /// it scrolls and taps, and only the Pencil writes (the author, 2026-10-18; until then a finger
    /// wrote beside the text whenever the toggle was on, the bar hidden too, where nothing showed it).
    func testAFingerWritesInARoomOnlyWhileTheInkBarShows() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait,select=2,reveal", extra: ["WOL_FINGER_IS_PENCIL": "0"])
        let make = app.buttons["selection-makeRoom"]
        XCTAssertTrue(make.waitForExistence(timeout: 180), "Make room on the bar for Romans 8:2")
        make.tap()
        if state("a room under verse 2", timeout: 5, quiet: true, { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) == nil,
           make.exists, make.isHittable { make.tap() }
        guard let made = state("room under verse 2", { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) else { return }
        func room(_ json: [String: Any]) -> [String: Any]? { rows(json, "rooms").first { $0["end"] as? Int == 2 } }
        // The bar hidden (Draw with Finger is on: the simulator's default): a finger doesn't write.
        write(in: frame(room(made)!), y: 0.4)
        alive("a finger in the room, the bar hidden")
        XCTAssertNil(state("nothing written by a finger with the bar hidden", timeout: 4, quiet: true, { self.roomWritten($0) }),
                     "a finger wrote with the ink bar hidden")
        // The bar showing, its toggle named Draw with Finger and on: a finger writes.
        openInkBar()
        let toggle = app.descendants(matching: .any)["inkDrawWithFinger"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the ink bar's Draw with Finger")
        XCTAssertEqual(toggle.label, "Draw with Finger")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard let shown = state("the room with the bar showing", { room($0) != nil }) else { return }
        write(in: frame(room(shown)!), y: 0.4)
        alive("a finger in the room, the bar showing")
        guard let written = state("a finger's writing kept with the bar showing", { self.roomWritten($0) }) else { return }
        let count = strokes(room(written)!)
        // Done: a finger doesn't write again.
        app.buttons["inkDone"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard let hidden = state("the room with the bar hidden again", { room($0) != nil }) else { return }
        write(in: frame(room(hidden)!), y: 0.7)
        alive("a finger in the room after Done")
        XCTAssertNil(state("no more writing after Done", timeout: 4, quiet: true, { json in room(json).map { self.strokes($0) > count } ?? false }),
                     "a finger wrote after Done")
        shot("a finger wrote only while the ink bar showed")
    }

    /// A finger with a tool PencilKit doesn't draw (the Eraser here), the ink bar showing and Draw with
    /// Finger on, works in the margin too (Codex's review of the Draw with Finger rule: the margin's
    /// layer lies over the ink layer, and the finger reached nothing; with the bar hidden it used to
    /// work, and the one rule took that way away).
    func testAFingerErasesInTheMarginWhileTheInkBarShows() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait", extra: ["WOL_FINGER_IS_PENCIL": "0"])
        guard state("the lane beside Romans 8", timeout: 180, { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }) != nil else { return }
        openInkBar()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard let shown = state("the lane with the bar showing", { $0["laneFrame"] != nil && ($0["verses"] as? [String: Double])?["4"] != nil }),
              let lane = shown["laneFrame"] as? [Double], let verse4 = (shown["verses"] as? [String: Double])?["4"] else { return }
        let y4 = verse4 + 12
        point(lane[0] + 20, y4).press(forDuration: 0.05, thenDragTo: point(lane[0] + 170, y4 + 3))
        alive("a finger writes in the lane, the bar showing")
        guard let written = state("a section at verse 4", timeout: 12, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 }
        }) else { return }
        let eraser = app.buttons["inkEraser"]
        XCTAssertTrue(eraser.waitForExistence(timeout: 8), "the ink bar's Eraser")
        eraser.tap()
        XCTAssertTrue(eraser.isSelected, "the Eraser is chosen")
        // Passes across the whole section (where its stroke landed varies), short of its fold button.
        let section = frame(rows(written, "sections").first { $0["start"] as? Int == 4 }!)
        for y in [0.15, 0.35, 0.55, 0.75, 0.9] { write(in: section, y: y, from: 0.02, to: 0.85) }
        alive("a finger erases in the margin, the bar showing")
        XCTAssertNotNil(state("the margin's writing erased by a finger", timeout: 12, { json in
            !self.rows(json, "sections").contains { $0["start"] as? Int == 4 && self.strokes($0) > 0 }
        }), "a finger with the Eraser reached the margin")
        shot("a finger erased in the margin with the bar showing")
    }

    /// The Eraser's "Erases" menu, and one of its choices.
    func eraserTakes(_ choice: String) {
        let menu = app.buttons["inkEraserTakes"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6), "the Eraser's Erases menu")
        menu.tap()
        let item = app.buttons[choice]
        if !item.waitForExistence(timeout: 3) { menu.tap() }
        XCTAssertTrue(item.waitForExistence(timeout: 5), "\(choice) in the menu")
        item.tap()
        XCTAssertTrue(app.buttons["inkEraserTakes"].waitForExistence(timeout: 5), "the bar after choosing")
    }

    /// The Eraser's menu (lane N1): "Ink on the Words Only" takes a mark on the words and leaves a
    /// room's writing; "Margin and Room Only" takes the room's writing; Done puts it back to taking
    /// everything. The UX review of N1: nothing chose anything but Everything.
    func testTheEraserMenuTakesOnlyItsKind() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait,select=2,reveal")
        let make = app.buttons["selection-makeRoom"]
        XCTAssertTrue(make.waitForExistence(timeout: 180), "Make room on the bar for Romans 8:2")
        make.tap()
        if state("a room under verse 2", timeout: 5, quiet: true, { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) == nil,
           make.exists, make.isHittable { make.tap() }
        guard let made = state("room under verse 2", { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) else { return }
        write(in: frame(rows(made, "rooms").first { $0["end"] as? Int == 2 }!), y: 0.4)
        alive("write in the room")
        guard let written = state("writing kept in the room", { self.roomWritten($0) }),
              let verse4 = (written["verses"] as? [String: Double])?["4"] else { return XCTFail("no room writing or verse 4") }
        // Ink on the words, the ink bar showing (a finger draws on the words then). The bar moves the
        // page down; the mark's placing writes the dump again, so the room is read again after it.
        openInkBar()
        let marks = app.staticTexts["inkMarks"]
        let x0 = frame(rows(written, "rooms").first { $0["end"] as? Int == 2 }!)
        let y4 = verse4 + 12
        point(x0[0] + x0[2] * 0.3, y4).press(forDuration: 0.05, thenDragTo: point(x0[0] + x0[2] * 0.6, y4 + 3))
        expectation(for: NSPredicate(format: "label == %@", "1 mark"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        alive("ink on the words")
        func placings(_ json: [String: Any]) -> Double { (json["work"] as? [String: [Double]])?["inkMarksPlaced"]?.first ?? 0 }
        guard let placed = state("the dump written again once the mark was placed", timeout: 10, { placings($0) > placings(written) }) else { return }
        let room = frame(rows(placed, "rooms").first { $0["end"] as? Int == 2 }!)
        print("ERASER MENU: the room moved from \(x0) to \(room) under the ink bar")
        shot("a mark on the words and writing in the room")

        // Ink on the Words Only: the mark goes, the room's writing stays.
        app.buttons["inkEraser"].tap()
        eraserTakes("Ink on the Words Only")
        write(in: room, y: 0.4, from: 0.05, to: 0.8)
        point(x0[0] + x0[2] * 0.25, y4 + 1).press(forDuration: 0.05, thenDragTo: point(x0[0] + x0[2] * 0.65, y4 + 4))
        expectation(for: NSPredicate(format: "label == %@", "0 marks"), evaluatedWith: marks)
        waitForExpectations(timeout: 10)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        alive("erasing ink only")
        XCTAssertTrue(roomWritten(latest()), "the room's writing stays")
        shot("ink only: the mark gone, the room's writing kept")

        // Margin and Room Only: the room's writing goes.
        eraserTakes("Margin and Room Only")
        for y in [0.3, 0.4, 0.5] { write(in: room, y: y, from: 0.05, to: 0.8) }
        _ = state("the room's writing erased", timeout: 12, { json in
            self.rows(json, "rooms").contains { $0["end"] as? Int == 2 && self.strokes($0) == 0 }
        })
        alive("erasing margin and room only")

        // Done, then the bar again: the eraser takes everything.
        app.buttons["inkDone"].tap()
        alive("the ink bar put away")
        openInkBar()
        let eraser = app.buttons["inkEraser"]
        if !eraser.isSelected { eraser.tap() }
        let menu = app.buttons["inkEraserTakes"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        XCTAssertTrue(menu.label.contains("Everything"), "Done puts the eraser back to Everything: \(menu.label)")
        shot("the eraser back to Everything")
    }

    // MARK: The lane hiding on the same page (R3's review3-1017-wol-2)

    /// Launched for the lane-hiding tests: a note written into (its strip opens the facing page), the
    /// save's pause stretched to 30 s, so only the lane's own keeping can save its writing, and room
    /// made under verse 2. The page must already hold writing: on a page with none, the page's
    /// writing goes away with the lane (no spec) and update's flush kept it, which hid the bug.
    func launchForLaneHiding() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait,note-on=28,close-note,select=2,reveal", extra: ["WOL_WRITING_SAVE_DELAY": "30"])
        let make = app.buttons["selection-makeRoom"]
        XCTAssertTrue(make.waitForExistence(timeout: 180), "Make room on the bar for Romans 8:2")
        make.tap()
        // The first touch after launch can be lost: once more if no room came.
        if state("a room under verse 2", timeout: 5, quiet: true, { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }) == nil,
           make.exists, make.isHittable { make.tap() }
        XCTAssertNotNil(state("room under verse 2", { self.rows($0, "rooms").contains { $0["end"] as? Int == 2 } }), "the page holds writing")
        alive("make room under verse 2")
    }

    /// A finger's stroke in the lane beside a verse with no section yet, two lines or more tall and
    /// on the screen; the verse.
    func writeBesideAFreeVerse(_ what: String) -> Int? {
        guard state("the lane \(what)", timeout: 120, { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }) != nil,
              let s = settled(what), let lane = s["laneFrame"] as? [Double], let visible = s["visible"] as? [Double] else { return nil }
        let em = s["em"] as? Double ?? 20
        let taken = Set(rows(s, "sections").compactMap { $0["start"] as? Int })
        let tops = (s["verses"] as? [String: Double] ?? [:]).compactMap { key, top in Int(key).map { ($0, top) } }.sorted { $0.0 < $1.0 }
        guard let (verse, top) = zip(tops, tops.dropFirst()).first(where: { this, next in
            !taken.contains(this.0) && next.1 - this.1 > em * 1.52 * 1.8 && this.1 > visible[1] + 30 && next.1 < visible[1] + visible[3] - 30
        })?.0 else {
            XCTFail("no free verse of two lines on the screen \(what): \(tops) in \(visible), sections at \(taken)")
            return nil
        }
        // The simulator drops the first touch after a launch: once more when nothing came.
        for attempt in 0..<2 {
            point(lane[0] + 20, top + 12).press(forDuration: 0.05, thenDragTo: point(lane[0] + 170, top + 15))
            if state("the lane holds the stroke \(what)", timeout: 5, quiet: attempt == 0, { $0["lanePending"] as? Int == 1 }) != nil { break }
            if attempt == 1 { return nil }
        }
        alive("write in the lane beside verse \(verse) \(what)")
        return verse
    }

    /// The layer's dump once the page has stopped moving (the same lane and verses a second apart): a
    /// note's strip coming in shifted the page after the lane first showed, so a stroke placed from
    /// the first dump landed beside the verse above, further into the lane (the app kept it there).
    func settled(_ what: String) -> [String: Any]? {
        var last: [String: Any] = [:]
        for _ in 0..<15 {
            let now = latest()
            if let a = now["laneFrame"] as? [Double], a == last["laneFrame"] as? [Double],
               (now["verses"] as? [String: Double]) == (last["verses"] as? [String: Double]) { return now }
            last = now
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTFail("the page kept moving \(what)")
        return nil
    }

    /// A section beside `verse` holding the lane's stroke, where it was drawn. The lane first (the dump
    /// lists sections only while the lane shows; under load the reader took over 15 s to bring it back).
    func keptBeside(_ verse: Int, after what: String, within: TimeInterval = 15) {
        guard state("the lane back after \(what)", timeout: 60, { $0["lane"] as? Bool == true }) != nil else { return }
        guard let json = state("kept beside verse \(verse) after \(what)", timeout: within, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == verse && self.strokes($0) == 1 }
        }) else { return }
        let row = rows(json, "sections").first { $0["start"] as? Int == verse }!
        keptWhereDrawn(json, row)
        allTold(row)
        shot("kept after \(what)")
    }

    /// Writing in the lane, then the iPad turned and back before any save: kept beside its verse.
    func testLaneWritingIsKeptWhenTheIPadTurns() throws {
        try launchForLaneHiding()
        guard let verse = writeBesideAFreeVerse("before turning") else { return }
        XCUIDevice.shared.orientation = .portrait
        alive("turned to portrait")
        let upright = latest()
        print("LANE upright: \(upright["lane"] ?? "-") \(upright["laneWidth"] ?? "-")")
        XCUIDevice.shared.orientation = .landscapeLeft
        alive("turned back to landscape")
        keptBeside(verse, after: "turning")
    }

    /// Writing in the lane, then the drawing box opened (Your writing's Write by hand; the facing page
    /// this tested went with N4) and closed before any save: kept beside its verse.
    func testLaneWritingIsKeptWhenTheLeafDrawingBoxOpens() throws {
        try launchForLaneHiding()
        guard let verse = writeBesideAFreeVerse("before the leaf") else { return }
        // Your writing's Write by hand (the notes column): the box on a new handwritten note. Not a
        // tap on the text, which the finger (the Pencil here) would write on.
        // + Note › By Hand (lane w1-navigation: the column's pen button went into + Note).
        let add = app.buttons["yourWriting.newNote"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10), "+ Note in Your writing")
        add.tap()
        let hand = app.buttons.matching(NSPredicate(format: "label == 'By Hand' OR label == 'Write a note by hand'")).firstMatch
        if !hand.waitForExistence(timeout: 3) { add.tap() }
        XCTAssertTrue(hand.waitForExistence(timeout: 10), "+ Note › By Hand")
        let done = app.buttons["saveAndClose"]
        hand.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10), "the drawing box")
        done.tap()
        // The page opens in a tab of its own now (lane leaf-tabs), and where that leaves the Bible's tile as
        // it was the lane never hides: the stroke is either kept already or still on the lane, never gone,
        // and it's kept when its pause (stretched to 30 s here) runs out.
        XCTAssertNotNil(state("the stroke still on the page after the leaf's drawing box", timeout: 20) { json in
            json["lanePending"] as? Int == 1 || self.rows(json, "sections").contains { $0["start"] as? Int == verse && self.strokes($0) == 1 }
        })
        keptBeside(verse, after: "the leaf's drawing box", within: 60)
    }

    /// Writing in the lane, then the window resized (Windowed Apps puts it at its windowed size, then
    /// it's dragged narrower) and full screen again before any save: kept beside its verse.
    func testLaneWritingIsKeptWhenTheWindowResizes() throws {
        try launchForLaneHiding()
        guard let verse = writeBesideAFreeVerse("before resizing") else { return }
        multitasking("windowedApps")
        windowed = true
        app.activate()
        alive("Windowed Apps on")
        let reached = resize(to: CGSize(width: 800, height: min(screen.frame.height, 900)), "narrower")
        print("LANE resized to \(reached): \(latest()["lane"] ?? "-") \(latest()["laneWidth"] ?? "-")")
        multitasking("fullScreenApps")
        windowed = false
        app.activate()
        XCUIDevice.shared.orientation = .landscapeLeft
        alive("full screen again")
        if !readerShows() { showReader() }
        keptBeside(verse, after: "resizing")
    }

    /// Writing in the facing page's room, then the text made larger before it saves: it's kept as it
    /// was written beside the words, at the size it was drawn at (R4's review4-1017-wol-1,
    /// 2026-10-17: the room took the new size before it kept its writing, so a stroke 7.5 ems wide
    /// was kept 6.25 ems wide and shifted, and the canvas never loaded again at the new size). The
    /// save's pause is stretched to 30 s, so the size change itself must keep it. It shows in the
    /// margin beside Romans 8:28 once the page folds (the same record).
    /// With a tool PencilKit doesn't draw (the Eraser here), the ink bar showing and Draw with Finger
    /// on, a finger's tap on a gloss in the lane opens it and erases nothing (Codex's second review of
    /// the Draw with Finger rule: the recognizer took the tap, the gloss didn't open, and the eraser
    /// took what was under it).
    func testATapOnAGlossWithTheEraserOpensIt() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        launch(store: store, demo: "wait,note-on=3,save,close-note", extra: ["WOL_FINGER_IS_PENCIL": "0"])
        let glosses = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your note'"))
        let end = Date().addingTimeInterval(120)
        while glosses.count < 1, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        XCTAssertGreaterThanOrEqual(glosses.count, 1, "no gloss for the note")
        revealRightMargin()
        openInkBar()
        let eraser = app.buttons["inkEraser"]
        XCTAssertTrue(eraser.waitForExistence(timeout: 8), "the ink bar's Eraser")
        eraser.tap()
        XCTAssertTrue(eraser.isSelected, "the Eraser is chosen")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        guard let s = state("the lane over the gloss", { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }) else { return }
        let lane = s["laneFrame"] as! [Double]
        guard let gloss = glosses.allElementsBoundByIndex.map(\.frame).first(where: { $0.minX >= lane[0] - 8 && $0.minX <= lane[0] + 40 }) else {
            return XCTFail("the gloss isn't under the lane")
        }
        // Near its start: the right margin runs past the tile's edge at home (lane side-margins).
        point(min(gloss.midX, gloss.minX + 40), gloss.minY + min(10, gloss.height / 2)).tap()
        alive("a tap on verse 3's gloss with the Eraser")
        // The gloss's own tap opens it (MarginGlosses' openGloss), which selects its verse: the
        // selection's Make room shows.
        XCTAssertTrue(app.buttons["selection-makeRoom"].waitForExistence(timeout: 8), "the gloss didn't open")
        shot("gloss opened with the Eraser chosen")
    }

    /// A finger's tap on a gloss under the lane's empty canvas opens the gloss, and leaves no ink;
    /// a stroke across another gloss writes, making a section at its verse (in the simulator a
    /// finger writes where the Pencil would; on an iPad a finger never reaches the lane).
    func testATapOnAGlossOpensItAndAStrokeAcrossOneWrites() throws {
        let store = try scratch()
        multitasking("fullScreenApps")
        // Notes on verses 3 and 6, so "Your notes" glosses stand beside both.
        // A finger moves the page to the right margin first (lane side-margins: it lies mostly past the
        // tile's edge at home), then writes with the ink bar showing, where the Pencil would.
        launch(store: store, demo: "wait,note-on=3,save,close-note,note-on=6,save,close-note", extra: ["WOL_FINGER_IS_PENCIL": "0"])
        let glosses = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your note'"))
        let end = Date().addingTimeInterval(120)
        while glosses.count < 2, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        XCTAssertGreaterThanOrEqual(glosses.count, 2, "no glosses for the two notes")
        alive("the notes' glosses")
        revealRightMargin()
        openInkBar()
        guard let s = state("the lane over the glosses", { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }) else { return }
        let lane = s["laneFrame"] as! [Double]
        // A gloss under the lane starts in it (it fills the margin's width, lane side-margins).
        let frames = glosses.allElementsBoundByIndex.map(\.frame).filter { $0.minX >= lane[0] - 8 && $0.minX <= lane[0] + 40 }.sorted { $0.minY < $1.minY }
        XCTAssertGreaterThanOrEqual(frames.count, 2, "the glosses aren't under the lane: \(frames) lane \(lane)")
        guard frames.count >= 2 else { return }
        shot("glosses under the lane")

        // A stroke across the second gloss (verse 6's), on its first line: it writes, kept at the verse
        // beside where it was drawn. The glosses stack under each other, so verse 6's can stand beside
        // a later verse's line (it did once the note strip no longer narrowed the page, lane Tidy
        // strips): the verse is read from where the page's verses are, not assumed.
        let second = frames[1]
        let y = second.minY + 10
        let tops = (s["verses"] as? [String: Any] ?? [:]).compactMap { k, v -> (Int, Double)? in
            guard let n = Int(k), let top = (v as? Double) ?? Double("\(v)") else { return nil }
            return (n, top)
        }
        let verse = tops.filter { $0.1 <= y + 1 }.max { $0.1 < $1.1 }?.0 ?? 6
        XCTAssertNotEqual(verse, 3, "the stroke would be beside verse 3, where the tap below must write nothing")
        point(second.minX + 8, y).press(forDuration: 0.05, thenDragTo: point(min(second.maxX - 12, second.minX + 120), second.minY + 13))
        alive("a stroke across verse 6's gloss")
        guard let written = state("a section at verse \(verse) with the stroke", timeout: 12, { json in
            self.rows(json, "sections").contains { $0["start"] as? Int == verse && self.strokes($0) > 0 }
        }) else { return }
        XCTAssertEqual(written["glossOpens"] as? Int, 0, "the stroke opened a gloss")
        shot("written across a gloss")

        // A tap on the first gloss (verse 3's): it opens, and nothing is written there.
        let first = frames[0]
        // Near its start: the right margin runs past the tile's edge at home (lane side-margins).
        point(min(first.midX, first.minX + 40), first.minY + min(10, first.height / 2)).tap()
        alive("a tap on verse 3's gloss")
        _ = state("the tap opened the gloss", { $0["glossOpens"] as? Int == 1 })
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))  // past the lane's save
        let after = latest()
        XCTAssertFalse(rows(after, "sections").contains { $0["start"] as? Int == 3 }, "the tap wrote a section: \(rows(after, "sections"))")
        XCTAssertTrue(rows(after, "sections").contains { $0["start"] as? Int == verse && self.strokes($0) > 0 }, "verse \(verse)'s writing went")
        shot("gloss opened")
    }
}
