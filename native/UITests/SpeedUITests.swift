import XCTest

/// What he feels, timed on a private copy of his own study (lane speed-checks; "why you are so terrible
/// at knowing before release how slow the app is", 2026-11-03). A limit here is a fixed number, what he
/// can bear on a Mac faster than his iPad: never a baseline, which slow code raises for itself.
///
/// The hooks build, on the study at `WOL_QA_STORE`, in landscape with three tiles as he has them, three
/// cold runs judged on the median. Times to a page come from outside (a tap until the page answers
/// a query, XCUITest's steady cost included); freezes come from inside (`SpeedMeter`). The gate runs this
/// alone at the end with a copy of the real study, and keeps only the `SPEED` lines of numbers: nothing
/// from it may be written here that isn't a number or a control's name.
final class SpeedUITests: XCTestCase {
    static let firstFrameLimit = 5.0
    static let afterLaunchFreezeLimit = 3.0
    static let sermonOpenLimit = 2.5
    static let sermonOpenFreezeLimit = 1.0
    static let writingFreezeLimit = 0.75
    static let toBibleLimit = 2.0
    static let tabBackLimit = 1.5
    static let tabBackFreezeLimit = 0.75
    static let endSermonLimit = 2.5
    static let endSermonFreezeLimit = 1.0
    static let pageMoveFreezeLimit = 0.5
    static let fullPageWritingFreezeLimit = 0.25
    /// Lane w1-ink: each stroke on a full page, its lift and what follows it at once: the 95th percentile of the
    /// longest stall of each of the three runs' 45 strokes pooled (15 strokes alone would make it the slowest). It is
    /// TimingLog.felt, the gate's SpeedMeter threshold: a shorter stall is never written down, so with the gate's
    /// default it means "no felt stall in more than 2 of 45 strokes". The lane's aim is lower (0.04 s here, about
    /// 0.1 s on his iPad Air, about 2.5 times slower); a bench run with WOL_SPEED_FELT=0.02 shows it.
    static let fullPageStroke95Limit = 0.05
    /// The slowest writing pause of a run (its save, as the next stroke would wait behind it), the median of the runs.
    /// Not yet at the lane's aim: what's left of a pause after the save is the window behind the box worked out again
    /// because `model.drawing` is assigned at each save (docs/reliability/ink-at-a-tenth-of-a-second-2026-11-27.md).
    /// A limit against slipping back, at the full page's freeze limit.
    static let fullPageSlowestPauseLimit = 0.25
    /// The slowest of a run's tool changes on a full page (a pen, the eraser, the highlighter, the lasso), the median
    /// of the runs. Twice TimingLog.felt: one stall just past the threshold on a loaded Mac doesn't fail a landing,
    /// and 0.1 s here is about 0.25 s on his iPad, under the 0.33 s 95th of "drawing box.tool" there (2026-11-27).
    static let fullPageSlowestToolLimit = 0.1
    static let bookWordsFreezeLimit = 0.25
    static let bookMarginFreezeLimit = 0.25
    static let bibleInkFreezeLimit = 0.4
    static let bibleRoomOpenFreezeLimit = 1.5
    /// The massive board (107,068 strokes), from the open asked for to the board first drawn. The landing's own limit
    /// until 2026-12-13, unchanged.
    static let massiveBoardOpenLimit = 1.5

    /// Three cold runs, judged on the median. `WOL_SPEED_RUNS` asks for more on a bench (lane page-move); the gate never sets it.
    private static let runs = ProcessInfo.processInfo.environment["WOL_SPEED_RUNS"].flatMap(Int.init).map { max(1, $0) } ?? 3

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_SPEED"] == "1" else {
            throw ReleaseGate.skip("Set TEST_RUNNER_WOL_SPEED=1 and TEST_RUNNER_WOL_QA_STORE to a copy of a real study")
        }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func study() throws -> String {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A copy of a study in WOL_QA_STORE is required") }
        // This test writes. Run by hand with the real folder, nothing else would stop it.
        // By its own path or through a link to it.
        guard ![store, URL(fileURLWithPath: store).resolvingSymlinksInPath().path].contains(where: { $0.contains("/Library/Application Support/Words of Life") }) else {
            throw ReleaseGate.skip("WOL_QA_STORE is the real study, not a copy")
        }
        return store
    }

    private func launched(store: String, dump: String, extra: [String: String] = [:], oneTile: Bool = false, stacked: Bool = false) -> XCUIApplication {
        try? FileManager.default.removeItem(atPath: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_SPEED_DUMP"] = dump
        // Timed as it ships, with the timing log on (lane real-use-timing); WOL_TIMING=0 to compare without it.
        app.launchEnvironment["WOL_TIMING_DIR"] = store + "/timing"
        if let off = ProcessInfo.processInfo.environment["WOL_TIMING"] { app.launchEnvironment["WOL_TIMING"] = off }
        // A finer stall for a bench (lane w1-ink): SpeedMeter's threshold, 0.05 s unless asked.
        if let felt = ProcessInfo.processInfo.environment["WOL_SPEED_FELT"] { app.launchEnvironment["WOL_SPEED_FELT"] = felt }
        for (key, value) in extra { app.launchEnvironment[key] = value }
        func hex(_ json: String) -> String { "<" + Data(json.utf8).map { String(format: "%02x", $0) }.joined() + ">" }
        let tiles = #"{"active":"tile-a","lastReading":"tile-a","root":{"axis":"columns","shares":[0.36,0.32,0.32],"children":["#
            + #"{"tile":{"id":"tile-a","front":"bible","tabs":["bible"],"recent":["bible"]}},"#
            + #"{"tile":{"id":"tile-b","front":"study","tabs":["study"],"recent":["study"]}},"#
            + #"{"tile":{"id":"tile-c","front":"today","tabs":["today"],"recent":["today"]}}]}}"#
        let alone = #"{"active":"tile-a","lastReading":"tile-a","root":{"tile":{"id":"tile-a","front":"bible","tabs":["bible"],"recent":["bible"]}}}"#
        // The Bible over another page, as he has it on the iPad (2026-11-09); not yet what a launch comes up with.
        let lower = ProcessInfo.processInfo.environment["WOL_SPEED_LOWER"] ?? "study"
        let over = #"{"active":"tile-a","lastReading":"tile-a","root":{"axis":"rows","shares":[0.5,0.5],"children":["#
            + #"{"tile":{"id":"tile-a","front":"bible","tabs":["bible"],"recent":["bible"]}},"#
            + #"{"tile":{"id":"tile-b","front":"\#(lower)","tabs":["\#(lower)"],"recent":["\#(lower)"]}}]}}"#
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-columnBroughtIntoTiles", "YES",
                               "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple",
                               "-location", hex(#"{"book":"Romans","chapter":8}"#), "-readingTabs.tiles", hex(stacked ? over : oneTile ? alone : tiles)]
        if let pen = extra["BIBLE_PEN"] { app.launchArguments += ["-bibleInkPen", hex(pen)] }
        app.launch()
        return app
    }

    /// `waitForExistence` checks about once a second; asking at once times what's being timed.
    private func appears(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if element.exists { return true }
        } while ProcessInfo.processInfo.systemUptime < end
        return false
    }

    /// The same for going: `waitForNonExistence` also checks about once a second, which put every "end sermon"
    /// sample on a whole second past the tap's own return (1.61–1.64 s before lane w1-launch-sermon, 3.39–3.44 s
    /// after, End sermon in Done's menu: two polls later, so the true time was anywhere in the second before).
    /// Each `exists` is a snapshot, which waits for the main thread.
    private func gone(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if !element.exists { return true }
        } while ProcessInfo.processInfo.systemUptime < end
        return false
    }

    private func read(_ dump: String) -> [String] {
        ((try? String(contentsOfFile: dump, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// The longest freeze that overlapped these times, by the app's own timer.
    private func freeze(_ dump: String, from: TimeInterval, to: TimeInterval) -> Double {
        read(dump).compactMap { line -> Double? in
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to else { return nil }
            return b - a
        }.max() ?? 0
    }

    /// A profiler, when one's watching for this file, attaches.
    private func phase(_ store: String, _ name: String) {
        guard ProcessInfo.processInfo.environment["WOL_SPEED_PROFILE"] == "1" else { return }
        FileManager.default.createFile(atPath: store + "/phase-" + name, contents: nil)
        Thread.sleep(forTimeInterval: 3)
    }

    /// Lane w1-ink: each stall overlapping these times, by the app's own timer.
    private func stalls(_ lines: [String], from: TimeInterval, to: TimeInterval) -> [Double] {
        lines.compactMap { line -> Double? in
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to else { return nil }
            return b - a
        }
    }

    /// Lane w1-ink: the seconds each named span (TimingWork) took between these times (`work <name> <seconds> <at>`).
    private func spans(_ lines: [String], from: TimeInterval, to: TimeInterval) -> [String: Double] {
        var total: [String: Double] = [:]
        for line in lines {
            let parts = line.split(separator: " ")
            guard parts.count == 4, parts[0] == "work", let seconds = Double(parts[2]), let at = Double(parts[3]), at >= from, at <= to + 0.5 else { continue }
            total[String(parts[1]), default: 0] += seconds
        }
        return total
    }

    /// Lane w1-ink: how many `<kind> <uptime>` lines fell between these times (`read`: the page's strokes read on the
    /// main thread; `body`: the drawing box's body worked out).
    private func count(_ kind: String, _ lines: [String], from: TimeInterval, to: TimeInterval) -> Int {
        lines.filter { line in
            let parts = line.split(separator: " ")
            guard parts.count == 2, parts[0] == kind, let at = Double(parts[1]) else { return false }
            return at >= from && at <= to
        }.count
    }

    private static func percentile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded(.up)))]
    }

    private func report(_ name: String, _ spans: [String: Double], reads: Int, bodies: Int) {
        let top = spans.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key) \(String(format: "%.3f", $0.value))" }.joined(separator: ", ")
        print("SPEED \(name) spans: \(top); main-thread page reads \(reads); box bodies \(bodies)")
    }

    /// All the time the app couldn't answer between these times, by its own timer.
    private func stalled(_ dump: String, from: TimeInterval, to: TimeInterval) -> Double {
        read(dump).compactMap { line -> Double? in
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to else { return nil }
            return b - a
        }.reduce(0, +)
    }

    /// Lane page-move: what ran inside a judged freeze, on a `SPEED` line the gate's log keeps (numbers and the names of
    /// spans and of the test's own steps, nothing of his). The longest stall that overlapped these times, when it began
    /// and ended (seconds after `from`), the named work (`TimingWork`) that ran inside it and how long none of it
    /// accounts for, how many times the box's body ran and the page was read on the main thread inside it, where the
    /// test's own steps fell (`moments`), and the window's other stalls. A measure that creeps (0.30 s to 0.51 s in
    /// four weeks, 2026-12-05) then says in each landing's log which part of it grew.
    private func explain(_ name: String, run: Int, dump: String, from: TimeInterval, to: TimeInterval, moments: [(String, TimeInterval)] = []) {
        var all: [(a: Double, b: Double)] = []
        var work: [(name: String, a: Double, b: Double)] = []
        var bodies: [Double] = [], reads: [Double] = []
        for line in read(dump) {
            let parts = line.split(separator: " ")
            if parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to { all.append((a, b)) }
            if parts.count == 4, parts[0] == "work", let seconds = Double(parts[2]), let at = Double(parts[3]) { work.append((String(parts[1]), at - seconds, at)) }
            if parts.count == 2, parts[0] == "body", let at = Double(parts[1]) { bodies.append(at) }
            if parts.count == 2, parts[0] == "read", let at = Double(parts[1]) { reads.append(at) }
        }
        func f(_ value: Double) -> String { String(format: "%.3f", value) }
        func after(_ at: Double) -> String { String(format: "%+.2f", at - from) }
        let steps = moments.map { $0.0 + " " + after($0.1) }.joined(separator: ", ")
        guard let worst = all.max(by: { $0.b - $0.a < $1.b - $1.a }) else {
            return print("SPEED \(name) work: run \(run): no stall; steps \(steps)")
        }
        // Each span's time inside the stall, and the time any span covers (spans nest: `leaf_save` holds `leases`).
        // A span that ran more than once says how many times: the same read asked three times is its own finding.
        var named: [String: Double] = [:], times: [String: Int] = [:], covered: [(a: Double, b: Double)] = []
        for span in work {
            let a = max(span.a, worst.a), b = min(span.b, worst.b)
            guard b > a else { continue }
            named[span.name, default: 0] += b - a
            times[span.name, default: 0] += 1
            covered.append((a, b))
        }
        var union = 0.0, edge = worst.a
        for span in covered.sorted(by: { $0.a < $1.a }) where span.b > edge { union += span.b - max(span.a, edge); edge = span.b }
        let spans = named.sorted { $0.value > $1.value }
            .map { $0.key + " " + f($0.value) + ((times[$0.key] ?? 1) > 1 ? " in \(times[$0.key] ?? 1)" : "") }.joined(separator: ", ")
        let others = all.filter { $0.a != worst.a }.sorted { $0.b - $0.a > $1.b - $1.a }.prefix(6)
            .map { f($0.b - $0.a) + " at " + after($0.a) }.joined(separator: ", ")
        let bodiesInside = bodies.filter { $0 >= worst.a && $0 <= worst.b }.count, readsInside = reads.filter { $0 >= worst.a && $0 <= worst.b }.count
        print("SPEED \(name) work: run \(run): stall \(f(worst.b - worst.a)) s from \(after(worst.a)) to \(after(worst.b)); "
            + "named \(spans.isEmpty ? "nothing" : spans); unnamed \(f(worst.b - worst.a - union)); "
            + "box bodies \(bodiesInside); main-thread page reads \(readsInside); steps \(steps); other stalls \(others.isEmpty ? "none" : others)")
    }

    private func firstFrame(_ dump: String) -> Double? {
        for _ in 0..<600 {
            for line in read(dump) where line.hasPrefix("first-frame ") { return Double(line.dropFirst("first-frame ".count)) }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    func testWhatHeFeels() throws {
        let store = try study()
        let dump = store + "/speed.log"
        var samples: [String: [Double]] = [:]
        for _ in 0..<Self.runs {
            let began = ProcessInfo.processInfo.systemUptime
            let app = launched(store: store, dump: dump)
            samples["first frame", default: []].append(try XCTUnwrap(firstFrame(dump), "the first frame"))
            let button = app.buttons["sermonButton"]
            XCTAssertTrue(button.waitForExistence(timeout: 60), "no Sermon button")
            // A person waits for nothing here: the freeze just after the page shows is what he hits reaching for Sermon.
            Thread.sleep(forTimeInterval: 10)
            samples["after launch freeze", default: []].append(freeze(dump, from: began + (samples["first frame"]?.last ?? 0), to: ProcessInfo.processInfo.systemUptime))
            // The simulator drops a test's first key and first touch after launch, so those go on nothing that
            // matters. Never a second try at the timed tap: that would restart the clock on a slow open.
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            let bible = app.buttons["tab.bible"]
            XCTAssertTrue(bible.waitForExistence(timeout: 10), "the Bible's tab")
            bible.tap()

            let page = app.textFields["sermonGoTo"]
            phase(store, "sermon")
            let tapped = ProcessInfo.processInfo.systemUptime
            button.tap()
            XCTAssertTrue(appears(page, within: 30), "Sermon didn't open the page")
            XCTAssertTrue(appears(app.buttons["saveAndClose"], within: 30), "the page answers")
            samples["sermon open", default: []].append(ProcessInfo.processInfo.systemUptime - tapped)
            Thread.sleep(forTimeInterval: 1.5)
            samples["sermon open freeze", default: []].append(freeze(dump, from: tapped, to: ProcessInfo.processInfo.systemUptime))

            let writing = ProcessInfo.processInfo.systemUptime
            for down: CGFloat in [120, 170, 220] { SermonBoxJourney.write(app, down: down) }
            Thread.sleep(forTimeInterval: 3) // the pause that saves them
            samples["writing freeze", default: []].append(freeze(dump, from: writing, to: ProcessInfo.processInfo.systemUptime))

            let sermon = SermonBoxJourney.tab(app), back = app.buttons["sermonReaderBarWrite"]
            var from = ProcessInfo.processInfo.systemUptime
            bible.tap()
            XCTAssertTrue(appears(back, within: 30), "the Bible's tab came forward")
            samples["to Bible", default: []].append(ProcessInfo.processInfo.systemUptime - from)
            Thread.sleep(forTimeInterval: 2)

            XCTAssertTrue(sermon.waitForExistence(timeout: 10), "the sermon's tab")
            from = ProcessInfo.processInfo.systemUptime
            sermon.tap()
            XCTAssertTrue(appears(page, within: 30), "the sermon's tab came back")
            XCTAssertTrue(appears(app.buttons["saveAndClose"], within: 30), "the page answers after coming back")
            let shown = ProcessInfo.processInfo.systemUptime
            samples["tab back", default: []].append(shown - from)
            Thread.sleep(forTimeInterval: 1)
            samples["tab back freeze", default: []].append(freeze(dump, from: from, to: ProcessInfo.processInfo.systemUptime))

            let done = app.buttons["saveAndClose"]
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 30), "Done closes the box")
            app.terminate()
        }
        continueAfterFailure = true // every number in the log, not only the first over its limit
        judge("first frame", samples, limit: Self.firstFrameLimit)
        judge("after launch freeze", samples, limit: Self.afterLaunchFreezeLimit)
        judge("sermon open", samples, limit: Self.sermonOpenLimit)
        judge("sermon open freeze", samples, limit: Self.sermonOpenFreezeLimit)
        judge("writing freeze", samples, limit: Self.writingFreezeLimit)
        judge("to Bible", samples, limit: Self.toBibleLimit)
        judge("tab back", samples, limit: Self.tabBackLimit)
        judge("tab back freeze", samples, limit: Self.tabBackFreezeLimit)
    }

    /// End sermon, from the tap until the Bible's page answers. 10 s on his iPad, 2026-11-04 ("End sermon it
    /// took 10 seconds to close it"), 1.7–1.9 s of freeze here; a full reader's body read every note's handwriting.
    func testEndingASermon() throws {
        let store = try study()
        let dump = store + "/speed.log"
        var samples: [String: [Double]] = [:]
        for _ in 0..<Self.runs {
            let app = try opened(store: store, dump: dump)
            let done = app.buttons["saveAndClose"]
            for down: CGFloat in [120, 170, 220, 270, 320] { SermonBoxJourney.write(app, down: down) }
            Thread.sleep(forTimeInterval: 4)
            // End sermon is in Done's menu since lane w1-launch-sermon; timed from the item's tap, as before.
            let menu = app.buttons["doneMenu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 10), "Done's menu")
            menu.tap()
            let end = app.buttons["endSermon"]
            XCTAssertTrue(end.waitForExistence(timeout: 10), "End sermon")
            let from = ProcessInfo.processInfo.systemUptime
            end.tap()
            // Timed as `sermon open` is, asking at once rather than once a second (`gone`); the limit is unchanged.
            XCTAssertTrue(gone(done, within: 60), "End sermon closes the box")
            samples["end sermon", default: []].append(ProcessInfo.processInfo.systemUptime - from)
            Thread.sleep(forTimeInterval: 3)
            samples["end sermon freeze", default: []].append(freeze(dump, from: from, to: ProcessInfo.processInfo.systemUptime))
            app.terminate()
        }
        continueAfterFailure = true
        judge("end sermon", samples, limit: Self.endSermonLimit)
        judge("end sermon freeze", samples, limit: Self.endSermonFreezeLimit)
    }

    /// A finger moving the page just after writing, as the save comes due ("it freezes before it lets me move",
    /// 2026-11-04). In the simulator a finger moves the page only with WOL_PENCIL_ONLY; the ink is pasted.
    func testMovingThePageAfterWriting() throws {
        let store = try study()
        let dump = store + "/speed.log", state = store + "/speed-box.json"
        var samples: [String: [Double]] = [:]
        for run in 1...Self.runs {
            try? FileManager.default.removeItem(atPath: state)
            let app = try opened(store: store, dump: dump, extra: ["WOL_PENCIL_ONLY": "1", "WOL_DRAWING_OPEN": "write,pen", "WOL_DRAWING_DUMP": state])
            let url = URL(fileURLWithPath: state)
            SermonBoxJourney.wait("the ink on the page") { SermonBoxJourney.strokes(url) > 0 }
            let from = ProcessInfo.processInfo.systemUptime
            Thread.sleep(forTimeInterval: 1.0) // the save comes due 1.5 s after the last change
            // The test's own steps, for `explain` (lane page-move): what it asks the app, and each drag.
            var moments = [("ask", ProcessInfo.processInfo.systemUptime)]
            let field = app.textFields["sermonGoTo"]
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let x = field.frame.minX + 200, y = field.frame.maxY + 500
            moments.append(("asked", ProcessInfo.processInfo.systemUptime))
            for (start, end) in [(y, y - 350), (y - 50, y - 400), (y - 400, y)] {
                moments.append(("drag", ProcessInfo.processInfo.systemUptime))
                origin.withOffset(CGVector(dx: x, dy: start))
                    .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: end)), withVelocity: .default, thenHoldForDuration: 0.1)
                moments.append(("dragged", ProcessInfo.processInfo.systemUptime))
            }
            let moved = ProcessInfo.processInfo.systemUptime
            samples["page move freeze", default: []].append(freeze(dump, from: from, to: moved))
            explain("page move freeze", run: run, dump: dump, from: from, to: moved, moments: moments)
            app.terminate()
        }
        continueAfterFailure = true
        judge("page move freeze", samples, limit: Self.pageMoveFreezeLimit)
    }

    /// Writing on a page as full as his fullest, pausing as a person does: "I write and it adds it like
    /// 3-4 second later" (2026-11-05). Each pause saves the page, so the longest freeze is what the next word
    /// waits behind. Touches go through SpringBoard, and nothing asks the app anything while they do:
    /// XCUITest's accessibility pass reads every stroke on the canvas, seconds on a full page, which is the
    /// test's cost and not his (a first version of this test measured 3.9 s, mostly that).
    func testWritingOnAFullPage() throws {
        let store = try study()
        let dump = store + "/speed.log"
        var samples: [String: [Double]] = [:]
        var mainReads = 0
        for _ in 0..<Self.runs {
            let app = try opened(store: store, dump: dump, extra: ["WOL_DRAWING_OPEN": "fullpage,pen"])
            let field = app.textFields["sermonGoTo"]
            let x = field.frame.minX + 30, y = field.frame.maxY + 120
            Thread.sleep(forTimeInterval: 6) // the paste's own save isn't what's timed
            let before = changes(dump)
            FileManager.default.createFile(atPath: store + "/phase-end", contents: nil)
            Thread.sleep(forTimeInterval: 6) // the profiler, when one's watching for that file, attaches
            let screen = quietScreen().coordinate(withNormalizedOffset: .zero)
            let from = ProcessInfo.processInfo.systemUptime
            // Lane w1-ink: each stroke's window (down to a quarter second past its lift) and each pause's.
            var strokeWindows: [(TimeInterval, TimeInterval)] = [], pauseWindows: [(TimeInterval, TimeInterval)] = []
            for round in 0..<5 {
                for line in 0..<3 {
                    let down = y + CGFloat(line) * 50 + CGFloat(round) * 12
                    let began = ProcessInfo.processInfo.systemUptime
                    screen.withOffset(CGVector(dx: x, dy: down))
                        .press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: x + 220, dy: down + 12)))
                    strokeWindows.append((began, ProcessInfo.processInfo.systemUptime + 0.25))
                }
                let paused = ProcessInfo.processInfo.systemUptime + 0.25
                Thread.sleep(forTimeInterval: 1.7) // past the pause that saves them
                pauseWindows.append((paused, ProcessInfo.processInfo.systemUptime))
            }
            let to = ProcessInfo.processInfo.systemUptime
            Thread.sleep(forTimeInterval: 0.5) // the meter's last lines written
            let written = changes(dump) - before
            let lines = read(dump)
            samples["full page writing freeze", default: []].append(freeze(dump, from: from, to: to))
            let perStroke = strokeWindows.map { stalls(lines, from: $0.0, to: $0.1).max() ?? 0 }
            let perPause = pauseWindows.map { stalls(lines, from: $0.0, to: $0.1).max() ?? 0 }
            samples["full page slowest stroke", default: []].append(perStroke.max() ?? 0)
            samples["full page slowest pause", default: []].append(perPause.max() ?? 0)
            let reads = count("read", lines, from: from, to: to)
            mainReads += reads
            report("full page writing", spans(lines, from: from, to: to), reads: reads, bodies: count("body", lines, from: from, to: to))
            print("SPEED full page writing strokes: " + perStroke.map { String(format: "%.3f", $0) }.joined(separator: " ")
                  + "; pauses: " + perPause.map { String(format: "%.3f", $0) }.joined(separator: " "))
            XCTAssertGreaterThanOrEqual(written, 15, "the strokes didn't reach the page")
            app.terminate()
        }
        continueAfterFailure = true
        judge("full page writing freeze", samples, limit: Self.fullPageWritingFreezeLimit)
        // Lane w1-ink: each run's slowest stroke and pause are printed beside it, not judged here: XCUITest's
        // accessibility pass at each touch is in them (testInkOnAFullPage judges the app's own). No stroke reads the
        // whole page on the main thread.
        for name in ["full page slowest stroke", "full page slowest pause"] {
            let shown = (samples[name] ?? []).map { String(format: "%.3f", $0) }.joined(separator: ", ")
            print("SPEED \(name) (with XCUITest's accessibility pass): \(shown)")
        }
        if ProcessInfo.processInfo.environment["WOL_SPEED_RECORD"] != "1" {
            XCTAssertEqual(mainReads, 0, "the page's strokes were read on the main thread \(mainReads) times while writing")
        }
    }

    /// Lane w1-ink: strokes on a page as full as his fullest, written from inside the app as a lift writes them
    /// (DrawingCanvas.Coordinator.benchInk), pausing as a person does. What the app itself does at each lift and in
    /// each pause, without XCUITest's accessibility pass (which reads every stroke on the canvas at each touch and
    /// was most of what `testWritingOnAFullPage` measured, by Time Profiler, 2026-11-28).
    func testInkOnAFullPage() throws {
        let store = try study()
        let dump = store + "/speed.log"
        var samples: [String: [Double]] = [:]
        var mainReads = 0
        var strokeBodies: [Int] = []
        var allStrokes: [Double] = []
        for _ in 0..<Self.runs {
            let app = try opened(store: store, dump: dump, extra: ["WOL_DRAWING_OPEN": "fullpage,pen,wait=8,ink-bench"])
            var lines: [String] = []
            for _ in 0..<900 {
                lines = read(dump)
                if lines.contains(where: { $0.hasPrefix("mark ink-done ") }) { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            Thread.sleep(forTimeInterval: 0.3)
            lines = read(dump)
            let marks = lines.compactMap { line -> (String, Double)? in
                let parts = line.split(separator: " ")
                guard parts.count == 3, parts[0] == "mark", ["stroke", "pause", "ink-done"].contains(parts[1]), let at = Double(parts[2]) else { return nil }
                return (String(parts[1]), at)
            }
            XCTAssertEqual(marks.filter { $0.0 == "stroke" }.count, 15, "the strokes didn't all run")
            guard marks.count >= 2, let first = marks.first?.1, let last = marks.last?.1 else { app.terminate(); continue }
            var perStroke: [Double] = [], perPause: [Double] = []
            for (mark, next) in zip(marks, marks.dropFirst()) {
                let longest = stalls(lines, from: mark.1, to: next.1).max() ?? 0
                if mark.0 == "stroke" { perStroke.append(longest) } else if mark.0 == "pause" { perPause.append(longest) }
            }
            // The box's own body in each stroke's window (its lift and the 0.35 s after): none, since only the stroke
            // watcher, Done and the save status hear a stroke. Counted, so it holds whatever the machine's load.
            strokeBodies.append(zip(marks, marks.dropFirst()).filter { $0.0.0 == "stroke" }.map { count("body", lines, from: $0.0.1, to: $0.1.1) }.reduce(0, +))
            allStrokes += perStroke
            samples["full page ink slowest pause", default: []].append(perPause.max() ?? 0)
            let reads = count("read", lines, from: first, to: last)
            mainReads += reads
            report("full page ink", spans(lines, from: first, to: last), reads: reads, bodies: count("body", lines, from: first, to: last))
            print("SPEED full page ink strokes: " + perStroke.map { String(format: "%.3f", $0) }.joined(separator: " ")
                  + "; pauses: " + perPause.map { String(format: "%.3f", $0) }.joined(separator: " "))
            app.terminate()
        }
        continueAfterFailure = true
        // A real 95th needs enough strokes: all three runs' pooled (45), judged as one sample.
        XCTAssertGreaterThanOrEqual(allStrokes.count, 40, "too few strokes for a 95th")
        samples["full page ink stroke 95th", default: []].append(Self.percentile(allStrokes, 0.95))
        judge("full page ink stroke 95th", samples, limit: Self.fullPageStroke95Limit)
        judge("full page ink slowest pause", samples, limit: Self.fullPageSlowestPauseLimit)
        print("SPEED full page ink box bodies in the strokes' windows: " + strokeBodies.map(String.init).joined(separator: ", "))
        if ProcessInfo.processInfo.environment["WOL_SPEED_RECORD"] != "1" {
            XCTAssertEqual(mainReads, 0, "the page's strokes were read on the main thread \(mainReads) times while writing")
            XCTAssertEqual(strokeBodies.max() ?? 0, 0, "the drawing box's body ran at the strokes (\(strokeBodies)): a stroke works it all out again")
        }
    }

    /// Lane w1-ink: a pen, the eraser, the highlighter and the lasso chosen on a page as full as his, each change
    /// timed from inside (DrawingSheet's `mark=` step lays each change's window in the meter's log). "drawing
    /// box.tool" had a 95th of 1.21 s on his iPad (2026-11-27).
    func testChangingToolOnAFullPage() throws {
        let store = try study()
        let dump = store + "/speed.log"
        let changes = ["eraser", "pen", "marker", "pen", "lasso", "pen", "eraser", "pen"]
        let steps = ["fullpage", "pen", "wait=8"] + changes.flatMap { ["mark=tool", $0, "wait=1"] } + ["mark=tools-done"]
        var samples: [String: [Double]] = [:]
        var mainReads = 0
        for _ in 0..<Self.runs {
            let app = try opened(store: store, dump: dump, extra: ["WOL_DRAWING_OPEN": steps.joined(separator: ",")])
            var lines: [String] = []
            for _ in 0..<600 {
                lines = read(dump)
                if lines.contains(where: { $0.hasPrefix("mark tools-done ") }) { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            let marks = lines.compactMap { line -> Double? in
                let parts = line.split(separator: " ")
                guard parts.count == 3, parts[0] == "mark", parts[1] == "tool" || parts[1] == "tools-done" else { return nil }
                return Double(parts[2])
            }
            XCTAssertEqual(marks.count, changes.count + 1, "the tool changes didn't all run")
            guard marks.count >= 2 else { app.terminate(); continue }
            let windows = zip(marks, marks.dropFirst()).map { ($0, $1) }
            let perChange = windows.map { stalls(lines, from: $0.0, to: $0.1).max() ?? 0 }
            samples["full page tool slowest change", default: []].append(perChange.max() ?? 0)
            let reads = count("read", lines, from: marks[0], to: marks[marks.count - 1])
            mainReads += reads
            report("full page tool", spans(lines, from: marks[0], to: marks[marks.count - 1]), reads: reads,
                   bodies: count("body", lines, from: marks[0], to: marks[marks.count - 1]))
            print("SPEED full page tool changes: " + perChange.map { String(format: "%.3f", $0) }.joined(separator: " "))
            app.terminate()
        }
        continueAfterFailure = true
        judge("full page tool slowest change", samples, limit: Self.fullPageSlowestToolLimit)
        if ProcessInfo.processInfo.environment["WOL_SPEED_RECORD"] != "1" {
            XCTAssertEqual(mainReads, 0, "the page's strokes were read on the main thread \(mainReads) times while changing tools")
        }
    }

    private func changes(_ dump: String) -> Int {
        // `changes <n>`, or (lane w1-ink) `changes <n> reads <main-thread page reads> bodies <box bodies> at <uptime>`.
        read(dump).reversed().first { $0.hasPrefix("changes ") }.flatMap { Int($0.split(separator: " ")[1]) } ?? 0
    }

    /// A book's margin against its words, with the Pencil writing short strokes as letters come: "letter
    /// shows up like 3 seconds" later in the margin, "quick to write directly on the book" (2026-11-05).
    /// The longest freeze is what the next letter waits behind. In the whole window, where the margin has room.
    func testWritingInABooksMargin() throws {
        let store = try study()
        let dump = store + "/speed.log", targets = store + "/book-margin-targets-book.json", writing = store + "/book-margin-book.json"
        var samples: [String: [Double]] = [:]
        for _ in 0..<Self.runs {
            try? FileManager.default.removeItem(atPath: targets)
            try? FileManager.default.removeItem(atPath: writing)
            let app = launched(store: store, dump: dump, extra: [
                "WOL_DEMO": "readbook=book:institutes@institutes@4", "WOL_FINGER_IS_PENCIL": "1", "WOL_READER_WORDS": "2:publication",
                "WOL_READER_TARGETS": store + "/book-margin-targets.json", "WOL_PAGE_WRITING_DUMP": store + "/book-margin.json",
            ], oneTile: true)
            func json(_ path: String, _ ok: ([String: Any]) -> Bool) -> [String: Any]? {
                for _ in 0..<240 {
                    if let data = FileManager.default.contents(atPath: path), let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any], ok(row) { return row }
                    Thread.sleep(forTimeInterval: 0.25)
                }
                return nil
            }
            let word = try XCTUnwrap(json(targets) { $0["word-2-publication"] != nil }?["word-2-publication"] as? [Double], "the Institutes isn't on this simulator")
            Thread.sleep(forTimeInterval: 10)
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            let origin = app.coordinate(withNormalizedOffset: .zero)
            func stroke(_ x: Double, _ y: Double) {
                origin.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x + 24, dy: y + 4)))
            }
            stroke(word[0] - 30, word[1] + 9) // the first touch after launch can be dropped
            Thread.sleep(forTimeInterval: 2)
            var from = ProcessInfo.processInfo.systemUptime
            for i in 0..<12 { stroke(word[0] - 30 + Double(i % 3) * 4, word[1] + 9) }
            Thread.sleep(forTimeInterval: 2)
            samples["book words freeze", default: []].append(freeze(dump, from: from, to: ProcessInfo.processInfo.systemUptime))

            let page = try XCTUnwrap(json(writing) { $0["lane"] as? Bool == true && $0["laneFrame"] != nil }, "no margin beside the book's text")
            let lane = try XCTUnwrap(page["laneFrame"] as? [Double]), top = try XCTUnwrap((page["verses"] as? [String: Double])?["2"])
            from = ProcessInfo.processInfo.systemUptime
            for i in 0..<12 { stroke(lane[0] + 16 + Double(i % 4) * 30, top + 14 + Double(i / 4) * 32) }
            Thread.sleep(forTimeInterval: 2)
            samples["book margin freeze", default: []].append(freeze(dump, from: from, to: ProcessInfo.processInfo.systemUptime))
            let kept = json(writing) { (($0["sections"] as? [[String: Any]])?.reduce(0) { $0 + ($1["strokes"] as? Int ?? 0) } ?? 0) >= 12 }
            XCTAssertNotNil(kept, "the margin's strokes weren't kept")
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "book margin"; picture.lifetime = .keepAlways
            if ProcessInfo.processInfo.environment["WOL_RELEASE_GATE"] != "1" { add(picture) }
            app.terminate()
        }
        continueAfterFailure = true
        judge("book words freeze", samples, limit: Self.bookWordsFreezeLimit)
        judge("book margin freeze", samples, limit: Self.bookMarginFreezeLimit)
    }

    /// Writing on the Bible (2026-11-09: "slowness of writing on the bible"): on the words, in a room Make room
    /// opened, and in the margin, by PencilKit's pen and then by the ink layer's own (the brush). The longest
    /// freeze is what the next letter waits behind. Touches go through SpringBoard, with no query of the app
    /// while they do (testWritingOnAFullPage says why). `stacked` asks for the Bible over another tile, as he
    /// has it, but these runs came up with the Bible beside Notes: what's timed is that.
    func testWritingOnTheBible() throws {
        let store = try study()
        let dump = store + "/speed.log", targets = store + "/bible-targets.json", writing = store + "/bible-writing.json"
        let env = ["WOL_FINGER_IS_PENCIL": "1", "WOL_READER_TARGETS": targets, "WOL_PAGE_WRITING_DUMP": writing]
        var samples: [String: [Double]] = [:]
        func json(_ path: String, _ ok: ([String: Any]) -> Bool) -> [String: Any]? {
            for _ in 0..<240 {
                if let data = FileManager.default.contents(atPath: path), let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any], ok(row) { return row }
                Thread.sleep(forTimeInterval: 0.25)
            }
            return nil
        }
        let screen = quietScreen().coordinate(withNormalizedOffset: .zero)
        func stroke(_ x: Double, _ y: Double) {
            screen.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: x + 26, dy: y + 5)))
        }
        // A phase's strokes; what froze from the first to the end of the pause after them.
        func write(_ name: String, _ at: (Int) -> (Double, Double)) {
            phase(store, name)
            let from = ProcessInfo.processInfo.systemUptime
            for i in 0..<12 { let (x, y) = at(i); stroke(x, y) }
            Thread.sleep(forTimeInterval: 2.5) // the pause after them
            let to = ProcessInfo.processInfo.systemUptime
            samples["bible \(name) freeze", default: []].append(freeze(dump, from: from, to: to))
            samples["bible \(name) stalled per stroke", default: []].append(stalled(dump, from: from, to: to) / 12)
        }
        func wordsTarget() throws -> [Double] {
            try XCTUnwrap(json(targets) { $0["verse-1"] != nil }?["verse-1"] as? [Double], "verse 1 isn't placed")
        }
        for run in 0..<Self.runs {
            for path in [targets, writing] { try? FileManager.default.removeItem(atPath: path) }
            // A chapter a run: Make room opens a room once per verse.
            let app = launched(store: store, dump: dump, extra: env.merging(["WOL_DEMO_PLACE": "Romans \(8 + run)", "WOL_DEMO": "wait,select=2,reveal"]) { a, _ in a }, stacked: true)
            let make = app.buttons["selection-makeRoom"]
            XCTAssertTrue(make.waitForExistence(timeout: 60), "Make room on the selection bar")
            Thread.sleep(forTimeInterval: 10)
            let verse = try wordsTarget()
            phase(store, "open")
            let opening = ProcessInfo.processInfo.systemUptime
            make.tap()
            _ = try XCTUnwrap(json(writing) { (($0["rooms"] as? [[String: Any]])?.isEmpty == false) }, "the room didn't open")
            Thread.sleep(forTimeInterval: 2)
            samples["bible room open freeze", default: []].append(freeze(dump, from: opening, to: ProcessInfo.processInfo.systemUptime))
            // Read again once the page has settled round it.
            let opened = try XCTUnwrap(json(writing) { (($0["rooms"] as? [[String: Any]])?.isEmpty == false) }, "the room")
            let rooms = try XCTUnwrap(opened["rooms"] as? [[String: Any]], "the rooms")
            let room = try XCTUnwrap(rooms.first { $0["start"] as? Int == 2 }?["frame"] as? [Double], "the room's frame")
            let first = try XCTUnwrap(json(writing) { ($0["lane"] as? Bool) == true && $0["laneFrame"] != nil }, "no margin beside the Bible")
            let lane = try XCTUnwrap(first["laneFrame"] as? [Double])
            stroke(room[0] + 30, room[1] + 30) // the first touch can be dropped
            Thread.sleep(forTimeInterval: 2)
            write("room") { i in (room[0] + 40 + Double(i % 6) * 60, room[1] + 30 + Double(i / 6) * 28) }
            func madeRoom(_ row: [String: Any]) -> [String: Any]? { (row["rooms"] as? [[String: Any]])?.first { $0["start"] as? Int == 2 } }
            let kept = try XCTUnwrap(json(writing) { (madeRoom($0)?["strokes"] as? Int ?? 0) >= 12 }, "the room's strokes weren't kept")
            XCTAssertGreaterThan(madeRoom(kept)?["inkWidth"] as? Double ?? 0, 5, "the room's ink is where it was written")
            write("words") { i in (verse[0] + 60 + Double(i % 6) * 60, verse[1] + Double(i / 6) * 4) }
            write("margin") { i in (lane[0] + 16 + Double(i % 4) * 30, verse[1] + Double(i / 4) * 32) }
            let margin = json(writing) { (($0["sections"] as? [[String: Any]])?.reduce(0) { $0 + ($1["strokes"] as? Int ?? 0) } ?? 0) >= 12 }
            XCTAssertNotNil(margin, "the margin's strokes weren't kept")
            app.terminate()

            // The ink layer's own recogniser: the brush, on the words.
            try? FileManager.default.removeItem(atPath: targets)
            let brushed = launched(store: store, dump: dump, extra: env.merging(["WOL_DEMO_PLACE": "Romans \(8 + run)", "WOL_DEMO": "wait", "BIBLE_PEN": #"{"pen":"brush","color":"red","size":1}"#]) { a, _ in a }, stacked: true)
            XCTAssertTrue(brushed.buttons["sermonButton"].waitForExistence(timeout: 60), "no Sermon button")
            Thread.sleep(forTimeInterval: 10)
            let top = try wordsTarget()
            stroke(top[0] + 60, top[1] + 40)
            Thread.sleep(forTimeInterval: 2)
            write("brush") { i in (top[0] + 60 + Double(i % 6) * 60, top[1] + 40 + Double(i / 6) * 4) }
            brushed.terminate()
        }
        continueAfterFailure = true
        judge("bible room open freeze", samples, limit: Self.bibleRoomOpenFreezeLimit)
        for name in ["words", "room", "margin", "brush"] {
            judge("bible \(name) freeze", samples, limit: Self.bibleInkFreezeLimit)
            judge("bible \(name) stalled per stroke", samples, limit: Self.bibleInkFreezeLimit)
        }
    }

    /// Launched and the box open from the Bible's tab.
    private func opened(store: String, dump: String, extra: [String: String] = [:]) throws -> XCUIApplication {
        let app = launched(store: store, dump: dump, extra: extra)
        let button = app.buttons["sermonButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 60), "no Sermon button")
        Thread.sleep(forTimeInterval: 10)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let bible = app.buttons["tab.bible"]
        XCTAssertTrue(bible.waitForExistence(timeout: 10), "the Bible's tab")
        bible.tap()
        button.tap()
        XCTAssertTrue(appears(app.textFields["sermonGoTo"], within: 30), "Sermon didn't open the page")
        XCTAssertTrue(appears(app.buttons["saveAndClose"], within: 30), "the page answers")
        return app
    }

    // MARK: Lane journal: five years of journal in the study (docs/lanes/journal.md › Proof)
    //
    // "the app MUST be blazing fast, super well built so this won't lag things" (the author, 2026-12-02). A journal adds
    // 35,000–70,000 pieces a year, so what is timed is a study with five years of it: 1,825 journal days of about 150
    // pieces each, today's page 2,000 strokes and yesterday's 5,000, on pages 1900 × 6000 (400 empty days and a page of
    // 442 strokes, the first plan, would have caught nothing). The app seeds it itself, rows inserted and never drawn
    // (`journal-seed`, App/DebugScene+Journal.swift), into a copy of the study beside it, so the tests above keep the
    // study they had. Every limit is a fixed number. On a page this full nothing is asked of the app inside a timed
    // window (testWritingOnAFullPage says why): touches go through SpringBoard and the numbers come from SpeedMeter.

    static let journalSeedDays = 1_825, journalSeedPieces = 150
    static let journalSeedToday = 2_000, journalSeedFull = 5_000
    /// Today's page (2,000 strokes) from Today's line until the box has settled: the limits a sermon's box is held to.
    static let journalOpenLimit = sermonOpenLimit
    static let journalOpenFreezeLimit = sermonOpenFreezeLimit
    /// Write, pause, save on the 5,000-stroke page: the pitch's 0.25 s, which is the full page's limit above.
    static let journalFullPageFreezeLimit = fullPageWritingFreezeLimit
    /// The 5,000-stroke page opened from the Journal page, and again after Done: the sermon box's limits, until measured.
    static let journalFullPageOpenLimit = 2.5  // JOURNAL-LIMIT: confirm on first run (sermonOpenLimit)
    static let journalFullPageOpenFreezeLimit = 1.0  // JOURNAL-LIMIT: confirm on first run (sermonOpenFreezeLimit)
    /// A chapter turn with the journal in the study: what PerformanceBaselineUITests allows a chapter's opening
    /// (0.50 s recorded, times 1.5 or plus 1 s: 1.5 s), here a fixed number; and its longest freeze.
    static let journalChapterTurnLimit = 1.5
    static let journalChapterTurnFreezeLimit = 0.75  // JOURNAL-LIMIT: confirm on first run (tabBackFreezeLimit)
    /// The Journal page coming forward: all the time the app couldn't answer, 150 ms (the pitch's number).
    static let journalPageWorkLimit = 0.15
    /// Launch, where PerformanceBaselineUITests' 1.5× or +1 s could hide a year of journal: the first frame and the
    /// freeze after it as above, and hard caps on the launch's own work on the writing, by name (LaunchPhases' spans:
    /// the index, the study-wide reading, the sermon marks' walk). His study's index took 125 ms on the Mac with 2,336
    /// pieces; were the journal's 273,750 read with them it would be seconds, so any of these caps catches it.
    static let journalLaunchIndexLimit = 0.5  // JOURNAL-LIMIT: confirm on first run (pageMoveFreezeLimit)
    static let journalLaunchReadingLimit = 1.0  // JOURNAL-LIMIT: confirm on first run (sermonOpenFreezeLimit)
    static let journalLaunchWalkLimit = 1.0  // JOURNAL-LIMIT: confirm on first run (sermonOpenFreezeLimit)
    /// How long a full page is left alone after the touch that opens it, before anything is asked of the app.
    private static let journalQuiet = 8.0

    /// How long the app has, from its launch, to begin the seed step (the step writes `journal-seed.json` as it
    /// begins). Not a limit on anything the author feels: the wait for the seed itself stays twenty minutes.
    private static let journalSeedBegins: TimeInterval = 120
    /// Set by the first test of a run that found the seed step missing from the build, for the tests after it.
    private static var journalSeedMissing: JournalNotSeeded?

    private struct JournalNotSeeded: Error, CustomStringConvertible, LocalizedError {
        let description: String
        var errorDescription: String? { description }
    }

    /// The journal's day now, as the app says it (`JournalDays.today`): the calendar day of three hours ago.
    private func journalToday() -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date().addingTimeInterval(-3 * 3600))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The study with five years of journal in it: a copy of the study beside it (`<store>-journal`), seeded once by the
    /// app's own debug step, which says so in `journal-seed.json`. Its folder, today's day (2,000 strokes) and the full
    /// page's (5,000). A copy seeded on an earlier day is seeded again for the days since.
    private func journalStudy() throws -> (store: String, today: String, full: String) {
        let base = try study()
        let store = base + "-journal", marker = store + "/journal-seed.json"
        let files = FileManager.default, today = journalToday()
        func kept() -> [String: Any] {
            files.contents(atPath: marker).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        func ready(_ row: [String: Any]) -> Bool {
            row["done"] as? Bool == true && row["today"] as? String == today && row["pieces"] as? Int == Self.journalSeedPieces
                && (row["days"] as? Int ?? 0) >= Self.journalSeedDays && row["full"] is String
                && row["todayStrokes"] is Int && row["fullStrokes"] is Int
        }
        var row = kept()
        if !ready(row) {
            // The seed step isn't in this build (found by an earlier test of this run): said at once, not waited for again.
            if let missing = Self.journalSeedMissing { throw missing }
            // No app has the study open while it is copied.
            XCUIApplication().terminate()
            if !files.fileExists(atPath: store + "/Study.store") {
                try? files.removeItem(atPath: store)
                try files.copyItem(atPath: base, toPath: store)
                try? files.removeItem(atPath: store + "/speed.log")
            }
            let app = XCUIApplication()
            app.launchEnvironment["WOL_STORE_DIR"] = store
            app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
            app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
            app.launchEnvironment["WOL_TIMING"] = "0"
            app.launchEnvironment["WOL_DEMO"] = "journal-seed=\(Self.journalSeedDays)x\(Self.journalSeedPieces)"
            app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO"]
            // The step writes the file as it begins, before its first day. A file this launch never wrote means the
            // step isn't in this build: on the iPad `DebugScene.perform` called `journalStep` inside `#if os(macOS)`,
            // so each of the two tests waited out the whole twenty minutes on every landing's timing step (2026-12-05).
            func written() -> Date? { (try? files.attributesOfItem(atPath: marker))?[.modificationDate] as? Date }
            let before = written()
            app.launch()
            let began = ProcessInfo.processInfo.systemUptime
            var stepBegan = false
            // Twenty minutes: 273,750 rows on a loaded Mac. The file alone says it ended.
            while ProcessInfo.processInfo.systemUptime - began < 1_200 {
                row = kept()
                if ready(row) || row["problem"] != nil { break }
                if !stepBegan { stepBegan = written() != before }
                if !stepBegan, ProcessInfo.processInfo.systemUptime - began > Self.journalSeedBegins { break }
                Thread.sleep(forTimeInterval: 1)
            }
            app.terminate()
            print(String(format: "SPEED journal seed: %d days in the study, %.0f s", row["days"] as? Int ?? 0, ProcessInfo.processInfo.systemUptime - began))
            if !stepBegan, !ready(row), row["problem"] == nil {
                let missing = JournalNotSeeded(description: String(format: "the journal-seed step is not in this build: the app wrote no journal-seed.json "
                    + "in %.0f s of its launch with WOL_DEMO=journal-seed, so no journal was seeded and nothing was measured. "
                    + "DebugScene.perform must call journalStep on this platform (DebugScene+Journal.swift)", Self.journalSeedBegins))
                print("SPEED journal seed: FAILED, " + missing.description)
                Self.journalSeedMissing = missing
                throw missing
            }
            guard ready(row) else {
                throw JournalNotSeeded(description: "the app didn't seed the journal in the study's copy: "
                    + (row["problem"] as? String ?? (row.isEmpty ? "no journal-seed.json: does DebugScene.perform call journalStep (DebugScene+Journal.swift)?"
                                                     : "it stopped at \(row["days"] as? Int ?? 0) days")))
            }
        }
        // The pages that are about to be timed, as the store holds them. From 2026-12-12's journal page on, the "full"
        // day was one he had written himself: the seed left it alone, and his ordinary page passed for 5,000 strokes.
        XCTAssertEqual(row["todayStrokes"] as? Int, Self.journalSeedToday, "today's page isn't the seed's: its times would say nothing")
        XCTAssertEqual(row["fullStrokes"] as? Int, Self.journalSeedFull, "the full day's page isn't the seed's: its times would say nothing")
        return (store, today, row["full"] as? String ?? "")
    }

    /// Launched on the seeded study as `launched` launches the study: landscape, three tiles with the Bible, Today and
    /// Notes in front, and the Journal page's tab behind Notes, so Today's line and the Journal page are one touch away.
    private func journalLaunched(store: String, dump: String, extra: [String: String] = [:]) -> XCUIApplication {
        try? FileManager.default.removeItem(atPath: dump)
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_SPEED_DUMP"] = dump
        app.launchEnvironment["WOL_TIMING_DIR"] = store + "/timing"
        if let off = ProcessInfo.processInfo.environment["WOL_TIMING"] { app.launchEnvironment["WOL_TIMING"] = off }
        if let felt = ProcessInfo.processInfo.environment["WOL_SPEED_FELT"] { app.launchEnvironment["WOL_SPEED_FELT"] = felt }
        for (key, value) in extra { app.launchEnvironment[key] = value }
        func hex(_ json: String) -> String { "<" + Data(json.utf8).map { String(format: "%02x", $0) }.joined() + ">" }
        // The tiles come from the app's own step, not a `-readingTabs.tiles` argument: an app on a scratch study
        // restores no tabs (`keepsViewSettings`), so the argument did nothing and both tests failed on "the
        // Journal page's tab isn't in the tiles" the first time their seed ran on the iPad (2026-12-05).
        app.launchEnvironment["WOL_DEMO"] = "journal-tiles"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-columnBroughtIntoTiles", "YES",
                               "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple",
                               "-location", hex(#"{"book":"Romans","chapter":8}"#)]
        app.launch()
        return app
    }

    /// SpringBoard, to touch the screen through with the app asked nothing. Going through it isn't enough: before each
    /// touch XCUITest looks for an alert in the way in every app in front whose alerts it has no settled count of, ours
    /// included, and that look reads every stroke on the canvas. On the journal's full day it was 3.7-4.0 s before each
    /// of the fifteen strokes, written down as a 4 s writing freeze (2026-12-10 to 12-13, the same on 0.180.0 and
    /// 0.181.0; the runs without it had a page of his own in front, see `journalStudy`). Told SpringBoard's alerts aren't handled, XCUITest doesn't look. The
    /// setting isn't public: if an Xcode drops it, this fails by name rather than timing XCUITest again.
    private func quietScreen(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if screen.responds(to: NSSelectorFromString("setDoesNotHandleUIInterruptions:")) {
            screen.setValue(true, forKey: "doesNotHandleUIInterruptions")
        } else {
            XCTFail("this Xcode can't leave out XCUITest's look for alerts, so a freeze here could be XCUITest's own", file: file, line: line)
        }
        return screen
    }

    /// A touch at a place on the screen, through SpringBoard: the app is asked nothing for it.
    private func touch(_ place: CGRect) {
        quietScreen().coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: place.midX, dy: place.midY)).tap()
    }

    /// From a touch until the box it opened had settled, by the app's own timer, with nothing asked of the app: until
    /// the box's first body and the end of the busy stretch that followed the touch (stalls less than 0.3 s apart;
    /// a hiccup seconds later isn't the opening's). Nil when the box's body never ran: nothing opened.
    private func boxSettled(_ lines: [String], from: TimeInterval, quiet: TimeInterval) -> Double? {
        let bodies = lines.compactMap { line -> Double? in
            let parts = line.split(separator: " ")
            guard parts.count == 2, parts[0] == "body", let at = Double(parts[1]), at >= from, at <= from + quiet else { return nil }
            return at
        }
        guard let first = bodies.min() else { return nil }
        let after = lines.compactMap { line -> (Double, Double)? in
            let parts = line.split(separator: " ")
            guard parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= from + quiet else { return nil }
            return (a, b)
        }.sorted { $0.0 < $1.0 }
        var end = first, reach = max(first, from + 0.5) + 0.3
        for (a, b) in after {
            guard a <= reach else { break }
            end = max(end, b)
            reach = max(reach, b + 0.3)
        }
        return end - from
    }

    /// The seconds a launch spent in each named piece of its own work (`sp` of the timing log's launch rows written
    /// since `skipping` lines: LaunchPhases' spans), the most any row says.
    private func launchSpans(_ path: String, skipping: Int) -> [String: Double] {
        var spent: [String: Double] = [:]
        for line in read(path).dropFirst(skipping) {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let spans = row["sp"] as? [String: Any] else { continue }
            for (name, value) in spans {
                guard let seconds = (value as? NSNumber)?.doubleValue else { continue }
                spent[name] = max(spent[name] ?? 0, seconds)
            }
        }
        return spent
    }

    /// Launch with five years of journal, the Journal page coming forward, a chapter turned and today's page (2,000
    /// strokes) opened from Today's line.
    func testJournalFiveYearsLaunchPagesAndAChapterTurn() throws {
        let seeded = try journalStudy()
        let store = seeded.store, dump = store + "/speed.log", timing = store + "/timing/timing.jsonl"
        var samples: [String: [Double]] = [:]
        for _ in 0..<Self.runs {
            let rowsBefore = read(timing).count
            let began = ProcessInfo.processInfo.systemUptime
            // A finer stall for the Journal page's own work: 0.02 s, where 0.05 would pass five pieces of 40 ms.
            let app = journalLaunched(store: store, dump: dump, extra: ["WOL_SPEED_FELT": "0.02"])
            let first = try XCTUnwrap(firstFrame(dump), "the first frame")
            samples["journal first frame", default: []].append(first)
            XCTAssertTrue(app.buttons["sermonButton"].waitForExistence(timeout: 60), "no Sermon button")
            Thread.sleep(forTimeInterval: 10)
            let settled = ProcessInfo.processInfo.systemUptime
            samples["journal after launch freeze", default: []].append(freeze(dump, from: began + first, to: settled))
            // The launch's own work on the writing: from the timing log's launch rows, and (the reading and the walk,
            // which the meter hears too, after the launch as well) from the meter.
            let heard = spans(read(dump), from: began, to: settled), logged = launchSpans(timing, skipping: rowsBefore)
            for name in ["index", "reading", "walk"] {
                samples["journal launch " + name, default: []].append(max(heard[name] ?? 0, logged[name] ?? 0))
            }

            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            let bible = app.buttons["tab.bible"]
            XCTAssertTrue(bible.waitForExistence(timeout: 10), "the Bible's tab")
            bible.tap()
            Thread.sleep(forTimeInterval: 1)

            // A chapter turned, as SpeedTourUITests turns one: the key, until the chapter's head names it.
            let turnedTo = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ OR label BEGINSWITH %@", "Romans 9.", "Romans 9.")).firstMatch
            phase(store, "journal-chapter")
            var from = ProcessInfo.processInfo.systemUptime
            app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
            XCTAssertTrue(appears(turnedTo, within: 30), "the next chapter didn't open")
            samples["journal chapter turn", default: []].append(ProcessInfo.processInfo.systemUptime - from)
            Thread.sleep(forTimeInterval: 1)
            samples["journal chapter turn freeze", default: []].append(freeze(dump, from: from, to: ProcessInfo.processInfo.systemUptime))

            // The Journal page, its tab brought forward: the list of 1,825 days, their passages, the calendar.
            let tab = app.descendants(matching: .any)["tab.page:journal"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "the Journal page's tab isn't in the tiles")
            let tabPlace = tab.frame
            Thread.sleep(forTimeInterval: 2)  // what that question cost the app is over
            phase(store, "journal-page")
            from = ProcessInfo.processInfo.systemUptime
            touch(tabPlace)
            Thread.sleep(forTimeInterval: 2.5)
            samples["journal page work", default: []].append(stalled(dump, from: from, to: ProcessInfo.processInfo.systemUptime))
            XCTAssertTrue(app.buttons["journal.writeToday"].waitForExistence(timeout: 15), "the Journal page didn't come forward")
            XCTAssertTrue(app.buttons.matching(identifier: "journal.day." + seeded.full).firstMatch.waitForExistence(timeout: 15),
                          "the Journal page doesn't show the day before today")

            // Today's page, 2,000 strokes in 150 pieces, from Today's line.
            let line = app.buttons["today.journal"].firstMatch
            XCTAssertTrue(line.waitForExistence(timeout: 15), "Today has no journal line")
            let linePlace = line.frame
            Thread.sleep(forTimeInterval: 2)
            phase(store, "journal-open")
            from = ProcessInfo.processInfo.systemUptime
            touch(linePlace)
            Thread.sleep(forTimeInterval: Self.journalQuiet)
            let opened = try XCTUnwrap(boxSettled(read(dump), from: from, quiet: Self.journalQuiet), "Today's line didn't open the day's page")
            samples["journal open", default: []].append(opened)
            samples["journal open freeze", default: []].append(freeze(dump, from: from, to: from + Self.journalQuiet))
            // Today's line opens the day it is now: past 3 a.m. that is a new, empty page, not the seed's 2,000 strokes.
            XCTAssertEqual(journalToday(), seeded.today, "the journal's day turned during the run: today's page isn't the seed's")
            XCTAssertTrue(app.descendants(matching: .any)["journalWritingContext"].firstMatch.waitForExistence(timeout: 60), "the box isn't a journal day's")
            let done = app.buttons["saveAndClose"]
            XCTAssertTrue(done.waitForExistence(timeout: 60), "the page answers")
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 60), "Done closes the box")
            app.terminate()
        }
        continueAfterFailure = true
        judge("journal first frame", samples, limit: Self.firstFrameLimit)
        judge("journal after launch freeze", samples, limit: Self.afterLaunchFreezeLimit)
        judge("journal launch index", samples, limit: Self.journalLaunchIndexLimit)
        judge("journal launch reading", samples, limit: Self.journalLaunchReadingLimit)
        judge("journal launch walk", samples, limit: Self.journalLaunchWalkLimit)
        judge("journal chapter turn", samples, limit: Self.journalChapterTurnLimit)
        judge("journal chapter turn freeze", samples, limit: Self.journalChapterTurnFreezeLimit)
        judge("journal page work", samples, limit: Self.journalPageWorkLimit)
        judge("journal open", samples, limit: Self.journalOpenLimit)
        judge("journal open freeze", samples, limit: Self.journalOpenFreezeLimit)
    }

    /// The fullest day: its 5,000-stroke page opened from the Journal page, written on with pauses that save it
    /// (each save takes only the new strokes, or the next word waits behind the whole page), closed, and opened again.
    func testJournalWritingOnAFullDay() throws {
        let seeded = try journalStudy()
        let store = seeded.store, dump = store + "/speed.log"
        var samples: [String: [Double]] = [:]
        var mainReads = 0
        for _ in 0..<Self.runs {
            let app = journalLaunched(store: store, dump: dump, extra: ["WOL_DRAWING_OPEN": "pen"])
            XCTAssertTrue(app.buttons["sermonButton"].waitForExistence(timeout: 60), "no Sermon button")
            Thread.sleep(forTimeInterval: 10)
            app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
            let bible = app.buttons["tab.bible"]
            XCTAssertTrue(bible.waitForExistence(timeout: 10), "the Bible's tab")
            bible.tap()
            let tab = app.descendants(matching: .any)["tab.page:journal"].firstMatch
            XCTAssertTrue(tab.waitForExistence(timeout: 10), "the Journal page's tab isn't in the tiles")
            tab.tap()
            let day = app.buttons.matching(identifier: "journal.day." + seeded.full).firstMatch
            XCTAssertTrue(day.waitForExistence(timeout: 20), "the Journal page doesn't show the full day")
            let head = app.descendants(matching: .any)["journalWritingContext"].firstMatch
            let field = app.textFields["sermonGoTo"], done = app.buttons["saveAndClose"]

            // Opened, then closed and opened again: each timed from the touch, with nothing asked for eight seconds.
            for name in ["journal full page open", "journal full page reopen"] {
                XCTAssertTrue(day.waitForExistence(timeout: 30), "the Journal page isn't back in front")
                let dayPlace = day.frame
                Thread.sleep(forTimeInterval: 2)
                phase(store, name.replacingOccurrences(of: " ", with: "-"))
                let from = ProcessInfo.processInfo.systemUptime
                touch(dayPlace)
                Thread.sleep(forTimeInterval: Self.journalQuiet)
                let opened = try XCTUnwrap(boxSettled(read(dump), from: from, quiet: Self.journalQuiet), "the full day's page didn't open")
                samples[name, default: []].append(opened)
                samples[name + " freeze", default: []].append(freeze(dump, from: from, to: from + Self.journalQuiet))
                // Asked only now: each of these reads every stroke on the canvas, the test's cost and not his.
                XCTAssertTrue(head.waitForExistence(timeout: 120), "the box isn't a journal day's")
                XCTAssertTrue(field.waitForExistence(timeout: 120), "no passage field on the day's page")
                guard name == "journal full page open" else { break }

                // Write, pause, save, five times, as testWritingOnAFullPage does on a page a tenth as full.
                let x = field.frame.minX + 30, y = field.frame.maxY + 120
                let donePlace = done.frame
                Thread.sleep(forTimeInterval: 6)
                let before = changes(dump)
                phase(store, "journal-writing")
                let screen = quietScreen().coordinate(withNormalizedOffset: .zero)
                let began = ProcessInfo.processInfo.systemUptime
                for round in 0..<5 {
                    for row in 0..<3 {
                        let down = y + CGFloat(row) * 50 + CGFloat(round) * 12
                        screen.withOffset(CGVector(dx: x, dy: down))
                            .press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: x + 220, dy: down + 12)))
                    }
                    Thread.sleep(forTimeInterval: 1.7) // past the pause that saves them
                }
                let to = ProcessInfo.processInfo.systemUptime
                Thread.sleep(forTimeInterval: 0.5) // the meter's last lines written
                let written = changes(dump) - before
                let lines = read(dump)
                samples["journal full page writing freeze", default: []].append(freeze(dump, from: began, to: to))
                let reads = count("read", lines, from: began, to: to)
                mainReads += reads
                report("journal full page writing", spans(lines, from: began, to: to), reads: reads, bodies: count("body", lines, from: began, to: to))
                XCTAssertGreaterThanOrEqual(written, 15, "the strokes didn't reach the page")

                // Done, through SpringBoard too: the page it leaves is the Journal page's.
                touch(donePlace)
                Thread.sleep(forTimeInterval: 4)
            }
            XCTAssertTrue(done.waitForExistence(timeout: 120), "the page answers")
            done.tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 60), "Done closes the box")
            app.terminate()
        }
        continueAfterFailure = true
        judge("journal full page open", samples, limit: Self.journalFullPageOpenLimit)
        judge("journal full page open freeze", samples, limit: Self.journalFullPageOpenFreezeLimit)
        judge("journal full page writing freeze", samples, limit: Self.journalFullPageFreezeLimit)
        judge("journal full page reopen", samples, limit: Self.journalFullPageOpenLimit)
        judge("journal full page reopen freeze", samples, limit: Self.journalFullPageOpenFreezeLimit)
        if ProcessInfo.processInfo.environment["WOL_SPEED_RECORD"] != "1" {
            XCTAssertEqual(mainReads, 0, "the page's strokes were read on the main thread \(mainReads) times while writing on the full day")
        }
    }

    /// The massive board opened as it stands, three times over, in a scratch study of its own beside the private copy:
    /// nothing of his is in it.
    func testOpeningTheMassiveBoard() throws {
        let store = try study() + "-massive-board"
        try? FileManager.default.removeItem(atPath: store)
        defer { try? FileManager.default.removeItem(atPath: store) }
        try MassiveBoard.build(XCUIApplication(), store: store)
        var samples: [String: [Double]] = [:]
        for _ in 0..<Self.runs {
            let app = XCUIApplication()
            let run = try MassiveBoard.reopen(app, store: store)
            samples["massive board open", default: []].append(run.opened)
            samples["massive board open stall", default: []].append(run.stall)
            app.terminate()
        }
        let stalls = samples["massive board open stall", default: []].map { String(format: "%.3f", $0) }.joined(separator: ", ")
        print("SPEED massive board open stall: samples \(stalls); no limit of its own")
        judge("massive board open", samples, limit: Self.massiveBoardOpenLimit)
    }

    private func judge(_ name: String, _ all: [String: [Double]], limit: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard let samples = all[name], !samples.isEmpty else { return XCTFail("\(name): no samples", file: file, line: line) }
        let median = samples.sorted()[samples.count / 2]
        let shown = samples.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        print("SPEED \(name): median \(String(format: "%.3f", median)) s; samples \(shown); limit \(limit) s")
        let env = ProcessInfo.processInfo.environment
        if let folder = env["WOL_BASELINE_REPORT"] {
            let row: [String: Any] = ["name": name, "median": median, "samples": samples, "limit": limit]
            let output = URL(fileURLWithPath: folder).appending(path: "speed-" + name.replacingOccurrences(of: " ", with: "-") + ".json")
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: row, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        }
        if env["WOL_SPEED_RECORD"] == "1" { return }
        XCTAssertLessThanOrEqual(median, limit, "\(name) is too slow: median \(String(format: "%.3f", median)) s against a limit of \(limit) s", file: file, line: line)
    }
}
