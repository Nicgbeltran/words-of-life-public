import XCTest

/// A tour of the app's buttons on a private copy of his study, each one timed (lane speed-audit,
/// 2026-11-05: "no slowness anywhere for any button"). Exploratory, not a gate check: it records, it
/// doesn't judge. For each step: the longest freeze of the main thread in a quiet window right after
/// the tap (`SpeedMeter`, no query of the app in that window, so XCUITest's own snapshots can't be
/// counted), how many freezes over 0.1 s and their sum, then how long until the control that
/// answers the tap exists (coarse: polled every 0.2 s after the quiet window). Steps that can't
/// find their control are recorded as such and the tour goes on. Numbers only, in `SPEED-TOUR`
/// lines and `speed-tour.json` in the store's folder: nothing of his writing leaves the copy.
final class SpeedTourUITests: XCTestCase {
    private static let runs = Int(ProcessInfo.processInfo.environment["WOL_SPEED_TOUR_RUNS"] ?? "") ?? 2
    private static let felt = 0.1

    private var records: [[String: Any]] = []
    private var dump = ""

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_SPEED_TOUR"] == "1" else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_SPEED_TOUR=1 and TEST_RUNNER_WOL_QA_STORE to a copy of a real study")
        }
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func study() throws -> String {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A copy of a study in WOL_QA_STORE is required") }
        guard !store.contains("/Library/Application Support/Words of Life") else { throw ReleaseGate.skip("WOL_QA_STORE is the real study, not a copy") }
        return store
    }

    private func launched(store: String) -> XCUIApplication {
        try? FileManager.default.removeItem(atPath: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_SPEED_DUMP"] = dump
        app.launchEnvironment["WOL_READER_TARGETS"] = store + "/tour-targets.json"
        app.launchEnvironment["WOL_READER_WORDS"] = "1:condemnation,2:Spirit,4:walk"
        func hex(_ json: String) -> String { "<" + Data(json.utf8).map { String(format: "%02x", $0) }.joined() + ">" }
        let tiles = #"{"active":"tile-a","lastReading":"tile-a","root":{"axis":"columns","shares":[0.36,0.32,0.32],"children":["#
            + #"{"tile":{"id":"tile-a","front":"bible","tabs":["bible"],"recent":["bible"]}},"#
            + #"{"tile":{"id":"tile-b","front":"study","tabs":["study"],"recent":["study"]}},"#
            + #"{"tile":{"id":"tile-c","front":"today","tabs":["today"],"recent":["today"]}}]}}"#
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-columnBroughtIntoTiles", "YES",
                               "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple",
                               "-location", hex(#"{"book":"Romans","chapter":8}"#), "-readingTabs.tiles", hex(tiles)]
        app.launch()
        return app
    }

    // MARK: Reading the meter

    private func lines() -> [String] {
        ((try? String(contentsOfFile: dump, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func stalls(from: TimeInterval, to: TimeInterval) -> [(TimeInterval, TimeInterval)] {
        lines().compactMap { line in
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to else { return nil }
            return (a, b)
        }
    }

    private func firstFrame() -> Double? {
        for _ in 0..<600 {
            for line in lines() where line.hasPrefix("first-frame ") { return Double(line.dropFirst("first-frame ".count)) }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: One step

    /// Acts, keeps quiet for `quiet` seconds (the meter alone watches), then asks whether the answer is
    /// there. `answer` nil: the quiet window is the whole measurement.
    @discardableResult
    private func step(_ run: Int, _ name: String, quiet: TimeInterval = 1.2, within: TimeInterval = 20,
                      answer: (() -> Bool)? = nil, act: () -> Void) -> Bool {
        let from = now
        act()
        Thread.sleep(forTimeInterval: quiet)
        let window = stalls(from: from, to: now)
        let freeze = window.map { $0.1 - $0.0 }.max() ?? 0
        let felt = window.filter { $0.1 - $0.0 >= Self.felt }
        var answered: Double? = nil
        var found = true
        if let answer {
            if answer() { answered = now - from } else {
                found = false
                let end = from + within
                while now < end {
                    Thread.sleep(forTimeInterval: 0.2)
                    if answer() { answered = now - from; found = true; break }
                }
            }
        }
        let row: [String: Any] = ["run": run, "step": name, "freeze": freeze, "stalls": felt.count,
                                  "stalled": felt.reduce(0) { $0 + $1.1 - $1.0 }, "answered": answered ?? -1, "found": found, "quiet": quiet]
        records.append(row)
        print(String(format: "SPEED-TOUR run %d | %@ | freeze %.3f s | stalls %d (%.3f s) | answered %@ | %@",
                     run, name, freeze, felt.count, felt.reduce(0) { $0 + $1.1 - $1.0 },
                     answered.map { String(format: "%.2f s%@", $0, $0 <= quiet + 0.05 ? " (within the quiet window)" : "") } ?? "-",
                     found ? "ok" : "NOT FOUND"))
        return found
    }

    private func target(_ store: String, _ name: String) -> CGPoint? {
        guard let data = FileManager.default.contents(atPath: store + "/tour-targets.json"),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [String: [Double]], let at = rows[name], at.count == 2 else { return nil }
        return CGPoint(x: at[0], y: at[1])
    }

    /// Taps a control when it's there; otherwise the step records NOT FOUND and the tour goes on.
    private func tapIfThere(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        element.tap()
        return true
    }

    private func tap(_ app: XCUIApplication, at point: CGPoint) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y)).tap()
    }

    private func write(_ records: [[String: Any]], to store: String) {
        let out = URL(fileURLWithPath: store + "/speed-tour.json")
        if let data = try? JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: out) }
    }

    // MARK: The tour

    func testTheTour() throws {
        let store = try study()
        dump = store + "/speed.log"
        for run in 1...Self.runs {
            let began = now
            let app = launched(store: store)
            let first = firstFrame() ?? -1
            let bible = app.buttons["tab.bible"], sermon = app.buttons["sermonButton"], done = app.buttons["saveAndClose"]
            XCTAssertTrue(sermon.waitForExistence(timeout: 60), "no Sermon button")
            Thread.sleep(forTimeInterval: 10)
            let launchStalls = stalls(from: began + max(first, 0), to: now)
            records.append(["run": run, "step": "launch", "freeze": launchStalls.map { $0.1 - $0.0 }.max() ?? 0, "stalls": launchStalls.filter { $0.1 - $0.0 >= Self.felt }.count,
                            "stalled": launchStalls.filter { $0.1 - $0.0 >= Self.felt }.reduce(0) { $0 + $1.1 - $1.0 }, "answered": first, "found": first > 0, "quiet": 10])
            print(String(format: "SPEED-TOUR run %d | launch | first frame %.3f s | freeze after it %.3f s | stalls %d", run, first,
                         launchStalls.map { $0.1 - $0.0 }.max() ?? 0, launchStalls.filter { $0.1 - $0.0 >= Self.felt }.count))

            // The simulator drops the first key and the first touch after launch: both on something harmless.
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            _ = bible.waitForExistence(timeout: 10)
            bible.tap()
            Thread.sleep(forTimeInterval: 1)

            // The chapter's head: ‹ › by the keys.
            func title(_ chapter: String) -> XCUIElement {
                app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ OR label BEGINSWITH %@", chapter + ".", chapter + ".")).firstMatch
            }
            step(run, "next chapter (→)", answer: { title("Romans 9").exists }) { app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: []) }
            step(run, "next chapter again (→)", answer: { title("Romans 10").exists }) { app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: []) }
            step(run, "previous chapter (←)", answer: { title("Romans 9").exists }) { app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: []) }
            step(run, "previous chapter again (←)", answer: { title("Romans 8").exists }) { app.typeKey(XCUIKeyboardKey.leftArrow.rawValue, modifierFlags: []) }
            Thread.sleep(forTimeInterval: 2) // the targets file follows the layout

            // Selecting and the selection bar.
            let highlight = app.buttons["selection-highlight"], clear = app.buttons["selection-clear"]
            if let verse = target(store, "verse-3") {
                step(run, "tap verse 3", answer: { highlight.exists }) { tap(app, at: verse) }
                step(run, "Highlight", quiet: 1.5) { highlight.tap() }
                step(run, "Clear selection", answer: { !highlight.exists }) { if !tapIfThere(clear) { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) } }
                step(run, "tap verse 3 again", answer: { highlight.exists }) { tap(app, at: verse) }
                let room = app.buttons["selection-makeRoom"]
                if room.exists { step(run, "Make room", quiet: 2.0) { room.tap() } }
                step(run, "clear after Make room", quiet: 1.0) { if clear.exists { clear.tap() } else { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) } }
                if let again = target(store, "verse-5") {
                    step(run, "tap verse 5", answer: { highlight.exists }) { tap(app, at: again) }
                    let xrefs = app.buttons["selection-crossrefs"]
                    if xrefs.exists { step(run, "Cross refs", quiet: 1.5) { xrefs.tap() } }
                    step(run, "clear after Cross refs", quiet: 1.0) { if clear.exists { clear.tap() } else { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) } }
                }
            } else {
                print("SPEED-TOUR run \(run) | verse targets | NOT FOUND (no tour-targets.json)")
            }

            // A word's card and its study.
            let card = app.staticTexts["wordCard.word"]
            if let word = target(store, "word-1-condemnation") {
                step(run, "tap a word (card)", answer: { card.exists }) { tap(app, at: word) }
                let study = app.buttons["wordCard.study"], studyTitle = app.staticTexts["wordStudy.title"]
                if study.exists {
                    step(run, "Word study from the card", quiet: 1.5, answer: { studyTitle.exists }) { study.tap() }
                    let close = app.buttons["wordStudyPopup.close"]
                    step(run, "close the word study", answer: { !studyTitle.exists }) { if close.exists { close.tap() } else { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) } }
                } else {
                    step(run, "close the card", answer: { !card.exists }) { app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: []) }
                }
            }

            // Tiles and tabs.
            let today = app.buttons.matching(NSPredicate(format: "identifier == 'tab.today' OR identifier BEGINSWITH 'tab.page:today'")).firstMatch
            let study = app.buttons.matching(NSPredicate(format: "identifier == 'tab.study' OR identifier BEGINSWITH 'tab.study'")).firstMatch
            var there = tapIfThere(today)
            step(run, "Today's tab", quiet: 1.5, answer: { there }) {}
            there = tapIfThere(study)
            step(run, "the study tile's tab", quiet: 1.5, answer: { there }) {}
            step(run, "the Bible's tab", answer: { sermon.exists }) { _ = tapIfThere(bible) }

            // The sidebar.
            let sidebar = app.buttons["tabs.sidebar"], libraryRow = app.descendants(matching: .any)["library.sidebar"]
            step(run, "open the sidebar", answer: { libraryRow.exists }) { _ = tapIfThere(sidebar) }
            let search = app.descendants(matching: .any)["search.sidebar"], field = app.textFields["search.field"]
            if search.exists {
                step(run, "Search in the sidebar", answer: { field.exists }) { search.tap() }
                if field.exists {
                    field.tap()
                    for letter in ["l", "o", "v", "e"] { step(run, "search key '\(letter)'", quiet: 0.8) { app.typeText(letter) } }
                    step(run, "search Return", quiet: 1.5, answer: { app.descendants(matching: .any)["search.count"].exists }) { app.typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: []) }
                }
                app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            }
            step(run, "close the sidebar", answer: { !libraryRow.exists }) { _ = tapIfThere(sidebar) }

            // The Library as a tab, and a commentary from it.
            let more = app.descendants(matching: .any)["reader.more"], page = app.descendants(matching: .any)["library.page"]
            if more.exists {
                step(run, "More", answer: { app.buttons["Library"].firstMatch.exists }) { more.tap() }
                let item = app.buttons["Library"].firstMatch
                if item.exists {
                    step(run, "Library (from More)", quiet: 1.5, answer: { page.exists }) { item.tap() }
                    let kind = app.descendants(matching: .any)["facet.kind.commentaries"]
                    if kind.exists {
                        step(run, "Commentaries kind", quiet: 1.2) { kind.tap() }
                        let cover = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'work.commentary:'")).firstMatch
                        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'tab.commentary:'")).firstMatch
                        if cover.exists { step(run, "open a commentary", quiet: 1.5, answer: { tab.exists }) { cover.tap() } }
                    }
                    step(run, "the Bible's tab (from the library)", answer: { sermon.exists }) { bible.tap() }
                } else {
                    app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
                }
            }

            // The sermon's box and its tools, from the Bible's tab (Search's tab may be in front of it).
            _ = tapIfThere(bible)
            Thread.sleep(forTimeInterval: 1.5)
            step(run, "Sermon", quiet: 1.5, within: 30, answer: { done.exists && app.textFields["sermonGoTo"].exists }) { _ = tapIfThere(sermon) }
            if done.exists {
                step(run, "three strokes and their save", quiet: 3.0) { for down: CGFloat in [120, 170, 220] { SermonBoxJourney.write(app, down: down) } }
                let palette = app.buttons["toolsPalette"], pens = app.descendants(matching: .any)["toolsPaletteRow"]
                if palette.exists && !pens.exists { step(run, "Pens (palette)", answer: { pens.exists }) { palette.tap() } }
                let all = app.buttons["sermonAllTools"], lasso = app.buttons["Lasso (select to move, resize, turn or recolour)"]
                if all.exists { step(run, "All tools", answer: { lasso.exists }) { all.tap() } }
                let undo = app.buttons["Undo"].firstMatch
                if undo.exists { step(run, "Undo a stroke", quiet: 1.5) { undo.tap() } }
                let zoom = app.buttons["Zoom Window"].firstMatch
                if zoom.exists {
                    step(run, "Zoom Window", quiet: 1.5) { zoom.tap() }
                    step(run, "Zoom Window off", quiet: 1.0) { zoom.tap() }
                }
                let dim = app.descendants(matching: .any)["dimPaper"].firstMatch
                if dim.exists {
                    step(run, "Dim", quiet: 1.0) { dim.tap() }
                    step(run, "Dim off", quiet: 1.0) { dim.tap() }
                }
                if lasso.exists { step(run, "Lasso tool", quiet: 1.0) { lasso.tap() } }
                let back = app.buttons["sermonReaderBarWrite"]
                step(run, "Done (saveAndClose)", quiet: 1.5, answer: { back.exists }) { _ = tapIfThere(done) }
                step(run, "Back to writing", quiet: 1.5, answer: { done.exists }) { _ = tapIfThere(back) }
                let sermonTab = SermonBoxJourney.tab(app)
                step(run, "to the Bible's tab from the box", quiet: 1.5, answer: { back.exists }) { _ = tapIfThere(bible) }
                step(run, "the sermon's tab back", quiet: 1.5, answer: { done.exists }) { if sermonTab.exists { sermonTab.tap() } }
                // End sermon is in Done's menu since lane w1-launch-sermon.
                let menu = app.buttons["doneMenu"]
                if menu.exists {
                    menu.tap()
                    let end = app.buttons["endSermon"]
                    if end.waitForExistence(timeout: 3) { step(run, "End sermon", quiet: 2.0, within: 60, answer: { !done.exists }) { end.tap() } }
                }
            }
            write(records, to: store)
            app.terminate()
        }
        write(records, to: store)
    }
}
