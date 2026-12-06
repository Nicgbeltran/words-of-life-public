import XCTest

/// Lane launch-phases (docs/lanes/launch-phases.md): a launch's rows say where its time went, up to the end of what
/// ran after its first frame; a launch the system ends is logged by the launch after it; and none of it costs the
/// launch anything to speak of.
@MainActor
final class LaunchPhasesTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-launch-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        TimingLog.stopForTest()
        try? FileManager.default.removeItem(at: folder)
    }

    func writer(version: String = "0.156.7", build: String = "214") -> TimingLog.Writer {
        TimingLog.Writer(folder: folder, remote: nil, flushAfter: 3600,
                         source: .init(kind: "ipad", model: "iPad14,10", os: "27.0.1", version: version, build: build))
    }

    func lines(_ writer: TimingLog.Writer) throws -> [[String: Any]] {
        guard FileManager.default.fileExists(atPath: writer.file.path) else { return [] }
        return try String(contentsOf: writer.file, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    func kept(_ writer: TimingLog.Writer) throws -> [String: Any]? {
        guard let data = try? Data(contentsOf: writer.launchFile) else { return nil }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Turns the main run loop, with a tick every 20 ms so it has passes to end (an idle test process has none).
    func turn(_ seconds: TimeInterval) {
        let tick = Timer(timeInterval: 0.02, repeats: true) { _ in }
        RunLoop.main.add(tick, forMode: .common)
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        tick.invalidate()
    }

    /// A launch begun in front, with a short quiet for its end.
    func begin(front: Bool = true, quiet: TimeInterval = 0.5, version: String = "0.156.7", build: String = "214") -> TimingLog.Writer {
        let writer = writer(version: version, build: build)
        TimingLog.frontForTest = front
        TimingLog.launchQuiet = quiet
        TimingLog.start(writer: writer)
        return writer
    }

    /// The rows on disk, with whatever was waiting written first.
    func rows(_ writer: TimingLog.Writer) throws -> [[String: Any]] {
        writer.flushAndWait()
        return try lines(writer)
    }

    func row(_ rows: [[String: Any]], _ event: String) -> [String: Any]? { rows.first { $0["e"] as? String == event } }

    /// A launch as the app makes one, up to the reader's first layout: the marks in the order the app reaches them.
    func launchToItsLayout() {
        for mark in [LaunchPhases.Mark.staged, .store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        TimingLog.windowBody()
        LaunchPhases.mark(.layout)
        LaunchPhases.span(.inputs) {
            LaunchPhases.span(.mentions) {}
            LaunchPhases.span(.rooms) {}
            LaunchPhases.span(.leaves) { Thread.sleep(forTimeInterval: 0.02) }
            LaunchPhases.span(.marks) { Thread.sleep(forTimeInterval: 0.005) }
        }
        LaunchPhases.span(.text) {}
        LaunchPhases.span(.text) {}
        LaunchPhases.mark(.laidOut)
        LaunchPhases.count(.mainPieces, 3)
        LaunchPhases.count(.mainElements, 40)
        LaunchPhases.fact(.coldWords)
    }

    static let order: [LaunchPhases.Mark] = [.appInit, .staged, .store, .library, .model, .warm, .ready, .window, .layout, .laidOut]

    func inOrder(_ reached: [String: Double], _ marks: [LaunchPhases.Mark], file: StaticString = #filePath, line: UInt = #line) throws {
        var before = 0.0
        for mark in marks {
            let at = try XCTUnwrap(reached[mark.name], mark.name, file: file, line: line)
            XCTAssertGreaterThanOrEqual(at, before, "\(mark.name) after what came before it", file: file, line: line)
            before = at
        }
    }

    // MARK: The rows

    /// The frame's row, then the text's, then the launch's closing row once it has been quiet: each with what was
    /// reached by then, and the file kept until the last.
    func testALaunchsRowsSayWhereItsTimeWent() throws {
        let writer = begin()
        launchToItsLayout()
        // Kept in its file as it goes, off this thread.
        writer.flushAndWait()
        let file = try XCTUnwrap(try kept(writer), "what the launch has reached is in its file")
        XCTAssertEqual(file["last"] as? String, "laid out")
        XCTAssertNil(file["in"], "no span is under way")
        XCTAssertEqual(file["b"] as? String, "214")
        turn(0.2)
        // The frame's row is on disk at once, with nobody asking for a write: the system may end the app seconds later.
        var onDisk: [[String: Any]] = []
        for _ in 0..<100 where row(onDisk, "first-frame") == nil { Thread.sleep(forTimeInterval: 0.01); onDisk = try lines(writer) }
        let frame = try XCTUnwrap(row(onDisk, "first-frame"), "\(onDisk)")
        XCTAssertNil(row(onDisk, "first-content")); XCTAssertNil(row(onDisk, "launch-settled"))
        let written = try String(contentsOf: writer.file, encoding: .utf8).split(separator: "\n").first { $0.contains("\"first-frame\"") }
        print("PHASES-ROW " + (written ?? ""))
        XCTAssertLessThan(written?.utf8.count ?? .max, 1_000, "a small row")
        let reached = try XCTUnwrap(frame["ph"] as? [String: Double])
        try inOrder(reached, Self.order + [.frame])
        XCTAssertNil(reached["content"], "the text hasn't come yet")
        XCTAssertLessThanOrEqual(try XCTUnwrap(reached["frame"]), try XCTUnwrap(frame["d"] as? Double) + 0.05, "the frame is the row's own time")
        let spent = try XCTUnwrap(frame["sp"] as? [String: Double]), times = try XCTUnwrap(frame["n"] as? [String: Int])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(spent["leaves"]), 0.02)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(spent["inputs"]), try XCTUnwrap(spent["leaves"]) + (try XCTUnwrap(spent["marks"])) - 0.002, "the inputs hold the leaves and the marks (each to the millisecond)")
        XCTAssertEqual(times, ["inputs": 1, "mentions": 1, "rooms": 1, "leaves": 1, "marks": 1, "text": 2])
        XCTAssertEqual(frame["c"] as? [String: Int], ["main pieces": 3, "main elements": 40])
        XCTAssertEqual(frame["f"] as? [String], ["cold words"])
        XCTAssertEqual(frame["first"] as? Bool, true, "this build's first launch in this folder")
        for absent in ["late", "in", "at", "end", "up"] { XCTAssertNil(frame[absent], absent) }
        XCTAssertEqual(frame["kind"] as? String, "ipad"); XCTAssertEqual(frame["v"] as? String, "0.156.7"); XCTAssertEqual(frame["b"] as? String, "214")
        XCTAssertEqual(frame["prewarm"] as? Bool, false)
        // The scene turns active as the launch draws (not something he did), then the Bible's text comes.
        TimingLog.foreground()
        TimingLog.firstContent()
        turn(0.1)
        let content = try XCTUnwrap(row(try rows(writer), "first-content"), "the text after the frame has its row")
        let later = try XCTUnwrap(content["ph"] as? [String: Double])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(later["content"]), try XCTUnwrap(later["frame"]), "the frame, then the text")
        XCTAssertNotNil(try kept(writer)?["ph"], "still kept: the launch isn't over")
        XCTAssertTrue(LaunchPhases.open)
        XCTAssertNil(row(try rows(writer), "launch-settled"))
        // Quiet for long enough: the launch is over, with one closing row and nothing left in its file.
        turn(0.9)
        let all = try rows(writer)
        XCTAssertEqual(all.compactMap { $0["e"] as? String }.filter { $0 != "stall" }, ["first-frame", "first-content", "launch-settled"])
        let settled = try XCTUnwrap(row(all, "launch-settled"))
        print("PHASES-ROW " + (try String(contentsOf: writer.file, encoding: .utf8).split(separator: "\n").first { $0.contains("\"launch-settled\"") } ?? ""))
        XCTAssertEqual(settled["end"] as? String, "quiet")
        let whole = try XCTUnwrap(settled["ph"] as? [String: Double])
        try inOrder(whole, Self.order + [.frame, .content])
        XCTAssertEqual((settled["sp"] as? [String: Double])?.keys.sorted(), spent.keys.sorted())
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(settled["d"] as? Double) + 0.05, try XCTUnwrap(whole["content"]), "its seconds are its last busy moment's")
        XCTAssertLessThan(try XCTUnwrap(settled["d"] as? Double), try XCTUnwrap(whole["content"]) + 0.3, "not the moment it was judged over")
        XCTAssertNil(try kept(writer))
        XCTAssertFalse(LaunchPhases.open)
        XCTAssertTrue(FileManager.default.fileExists(atPath: writer.buildFile.path))
    }

    /// What runs after the frame is the launch's too: the scene turning active and the upkeep it runs, a felt stall.
    /// (The real iPad, 2026-11-22: 3.64, 0.76, 0.96, 0.5 then 9.7 s, the last long after the frame's timer.)
    func testWhatRunsAfterTheFrameIsStillTheLaunchs() throws {
        let writer = begin()
        launchToItsLayout()
        turn(0.2)
        XCTAssertNotNil(row(try rows(writer), "first-frame"))
        DispatchQueue.main.async {
            TimingLog.foreground()
            LaunchPhases.span(.upkeep) { Thread.sleep(forTimeInterval: 0.12) }
        }
        turn(0.25)
        var all = try rows(writer)
        XCTAssertNil(row(all, "launch-settled"), "its stall ended a moment ago: not over yet")
        XCTAssertTrue(LaunchPhases.open, "the scene turning active doesn't end a launch")
        let stall = try XCTUnwrap(all.first { $0["e"] as? String == "stall" && $0["act"] as? String == "foreground" }, "\(all)")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(stall["d"] as? Double), 0.12)
        let file = try XCTUnwrap(try kept(writer))
        XCTAssertNotNil((file["ph"] as? [String: Double])?["frame"], "kept past the frame")
        XCTAssertNotNil((file["sp"] as? [String: Double])?["upkeep"])
        turn(0.9)
        all = try rows(writer)
        let settled = try XCTUnwrap(row(all, "launch-settled"), "\(all)")
        XCTAssertEqual(settled["end"] as? String, "quiet")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap((settled["sp"] as? [String: Double])?["upkeep"]), 0.12, "what ran after the frame is in the closing row")
        let frameAt = try XCTUnwrap((settled["ph"] as? [String: Double])?["frame"])
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(settled["d"] as? Double), frameAt + 0.12, "to the end of its last stall")
        XCTAssertNil(try kept(writer))
    }

    func testARowWithoutPhasesIsAsItWas() throws {
        let writer = writer()
        let line = writer.line(TimingLog.Entry(at: Date(), event: "stall", seconds: 0.1, screen: .bible, action: .named("chapter.turn"), ago: 0.01, front: true, prewarm: nil))
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(Set(row.keys), ["t", "e", "d", "kind", "model", "os", "v", "b", "scr", "act", "ago", "front"])
        let launch = writer.line(TimingLog.Entry(at: Date(), event: "first-frame", seconds: 2.5, screen: nil, action: nil, ago: nil, front: nil, prewarm: false))
        let launched = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(launch.utf8)) as? [String: Any])
        XCTAssertEqual(Set(launched.keys), ["t", "e", "d", "kind", "model", "os", "v", "b", "prewarm"])
        XCTAssertEqual(launched["d"] as? Double, 2.5)
    }

    func testTheSecondLaunchOfABuildIsNotItsFirst() throws {
        for (round, first) in [(1, true), (2, false)] {
            let writer = begin()
            launchToItsLayout()
            turn(0.2)
            let frame = try XCTUnwrap(try rows(writer).last { $0["e"] as? String == "first-frame" })
            XCTAssertEqual(frame["first"] as? Bool ?? false, first, "launch \(round)")
            TimingLog.background()
            TimingLog.stopForTest()
        }
        // Another build's first launch here.
        let newer = begin(build: "215")
        turn(0.2)
        XCTAssertEqual(try rows(newer).last { $0["e"] as? String == "first-frame" }?["first"] as? Bool, true)
    }

    // MARK: How a launch ends

    func testSomethingHeDoesEndsTheLaunchAndItsTextIsNotTheLaunchs() throws {
        let writer = begin()
        launchToItsLayout()
        turn(0.2)
        TimingLog.action("verse.select")
        XCTAssertFalse(LaunchPhases.open, "what he does from here on isn't the launch's")
        TimingLog.firstContent()
        turn(0.2)
        let all = try rows(writer)
        XCTAssertNil(row(all, "first-content"), "as before: \(all)")
        let settled = try XCTUnwrap(row(all, "launch-settled"))
        XCTAssertEqual(settled["end"] as? String, "action")
        XCTAssertNotNil((settled["ph"] as? [String: Double])?["frame"])
        XCTAssertNil(try kept(writer))
    }

    /// A sermon's box restored by the launch logs its opening as an action, before any frame: the launch's own
    /// doing, which mustn't end it there, at the very work the phases are for.
    func testAnActionBeforeTheFirstFrameIsTheLaunchsOwn() throws {
        let writer = begin()
        launchToItsLayout()
        TimingLog.action("drawing box.open")
        LaunchPhases.mark(.box)
        XCTAssertTrue(LaunchPhases.open)
        LaunchPhases.span(.canvas) { Thread.sleep(forTimeInterval: 0.01) }
        turn(0.2)
        var all = try rows(writer)
        XCTAssertNil(row(all, "launch-settled"), "\(all)")
        let frame = try XCTUnwrap(row(all, "first-frame"))
        XCTAssertNotNil((frame["ph"] as? [String: Double])?["box"], "the frame's row has its phases")
        XCTAssertEqual((frame["n"] as? [String: Int])?["canvas"], 1)
        turn(0.9)
        all = try rows(writer)
        XCTAssertEqual(row(all, "launch-settled")?["end"] as? String, "quiet")
    }

    /// Lane w1-launch-sermon (S17): the app's own work after the frame (the reading's steps, the box the launch opens) is
    /// named for the stalls after it, and isn't something he did: the launch goes on to its quiet end.
    func testTheAppsOwnWorkAfterTheFrameDoesNotEndTheLaunch() throws {
        let writer = begin()
        launchToItsLayout()
        turn(0.2)
        TimingLog.ownWork(.reading)
        TimingLog.ownWork(.box)
        XCTAssertTrue(LaunchPhases.open, "the launch's own doing")
        turn(0.9)
        XCTAssertEqual(row(try rows(writer), "launch-settled")?["end"] as? String, "quiet")
    }

    func testLeavingTheAppEndsTheLaunch() throws {
        let writer = begin(quiet: 30)
        launchToItsLayout()
        turn(0.2)
        XCTAssertNotNil(try kept(writer))
        TimingLog.background()
        let settled = try XCTUnwrap(row(try rows(writer), "launch-settled"))
        XCTAssertEqual(settled["end"] as? String, "background")
        XCTAssertNil(try kept(writer), "a launch he left isn't one cut short")
        XCTAssertFalse(LaunchPhases.open)
    }

    /// A launch is timed for only so long, and its text is its own for only so long: the scene turning active no
    /// longer rules a late text out, so the clock does.
    func testALaunchAndItsTextHaveALimit() throws {
        let writer = begin(quiet: 30)
        TimingLog.launchWithin = 0.3
        launchToItsLayout()
        turn(0.5)
        let settled = try XCTUnwrap(row(try rows(writer), "launch-settled"))
        XCTAssertEqual(settled["end"] as? String, "limit")
        XCTAssertFalse(LaunchPhases.open)
        // Nothing he did, and the scene didn't turn active again: only the clock says this text isn't the launch's.
        TimingLog.firstContent()
        turn(0.2)
        XCTAssertNil(row(try rows(writer), "first-content"), "a page shown this long after isn't the launch's")
    }

    // MARK: A launch cut short

    func testALaunchCutShortIsLoggedByTheLaunchAfterIt() throws {
        let first = begin(version: "0.156.6", build: "212")
        for mark in [LaunchPhases.Mark.store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        TimingLog.windowBody()
        LaunchPhases.mark(.layout)
        let inputs = LaunchPhases.begin(.inputs)
        LaunchPhases.span(.mentions) {}
        let leaves = LaunchPhases.begin(.leaves)
        Thread.sleep(forTimeInterval: 0.02)
        // The system ends it here, in the chapter's leaves: no frame, no row, nothing more runs.
        XCTAssertTrue(try rows(first).isEmpty, "a launch writes nothing to the log before its frame")
        XCTAssertEqual(try kept(first)?["in"] as? String, "leaves")
        TimingLog.stopForTest()
        _ = (inputs, leaves)

        let next = begin(version: "0.156.6", build: "213")
        let logged = try rows(next)
        XCTAssertEqual(logged.count, 1, "\(logged)")
        let cut = try XCTUnwrap(logged.first)
        XCTAssertEqual(cut["e"] as? String, "launch-cut-short")
        XCTAssertEqual(cut["in"] as? String, "leaves")
        XCTAssertEqual(cut["last"] as? String, "layout")
        XCTAssertEqual(cut["b"] as? String, "212", "the build that was cut short, not the one logging it")
        XCTAssertEqual(cut["first"] as? Bool, true)
        let reached = try XCTUnwrap(cut["ph"] as? [String: Double])
        XCTAssertEqual(Set(reached.keys), ["init", "store", "library", "model", "warm", "ready", "window", "layout"])
        try inOrder(reached, Self.order.filter { reached[$0.name] != nil })
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(cut["d"] as? Double), try XCTUnwrap(reached["layout"]), "what it had reached, in seconds")
        XCTAssertEqual(cut["d"] as? Double, cut["at"] as? Double)
        XCTAssertEqual((cut["n"] as? [String: Int]), ["mentions": 1], "only what had ended is counted as spent")
        XCTAssertNil(try kept(next), "its file is taken")
        // A launch that goes on to its end leaves nothing: the one after it logs no cut.
        launchToItsLayout()
        turn(1.0)
        XCTAssertNotNil(row(try rows(next), "launch-settled"))
        TimingLog.stopForTest()
        let third = begin(version: "0.156.6", build: "213")
        XCTAssertEqual(try rows(third).filter { $0["e"] as? String == "launch-cut-short" }.count, 1, "still only the first")
    }

    /// The system ends the app after its first frame, in what the frame's hold let go: its row says so, with the
    /// frame among what it reached. (Before, the file went at the frame and such a launch left nothing.)
    func testALaunchEndedAfterItsFrameIsLoggedByTheLaunchAfterIt() throws {
        let first = begin()
        launchToItsLayout()
        turn(0.2)
        XCTAssertNotNil(row(try rows(first), "first-frame"))
        TimingLog.foreground()
        let upkeep = LaunchPhases.begin(.upkeep)
        first.flushAndWait()
        let file = try XCTUnwrap(try kept(first), "what it reached is still in its file after the frame")
        XCTAssertNotNil((file["ph"] as? [String: Double])?["frame"])
        XCTAssertEqual(file["in"] as? String, "upkeep")
        TimingLog.stopForTest()
        _ = upkeep
        let next = begin()
        let cut = try XCTUnwrap(row(try rows(next), "launch-cut-short"))
        XCTAssertNotNil((cut["ph"] as? [String: Double])?["frame"], "it had its first frame: the reader says it ended after it")
        XCTAssertEqual(cut["in"] as? String, "upkeep")
    }

    func testALaunchWithNoWindowLeavesNothingToLog() throws {
        // A push starts the app: it reaches its own start and no window, and iOS may end it whenever.
        let first = begin(front: false)
        first.flushAndWait()
        XCTAssertNil(try kept(first), "the app's first line alone keeps nothing")
        for mark in [LaunchPhases.Mark.store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        turn(0.2)
        first.flushAndWait()
        XCTAssertNil(try kept(first), "its first frame's moment came with no window: nothing is kept from here")
        LaunchPhases.mark(.held)
        LaunchPhases.span(.upkeep) {}
        turn(0.6)
        XCTAssertNil(try kept(first))
        XCTAssertTrue(try rows(first).isEmpty, "and no row: nobody waited")
        TimingLog.stopForTest()
        let next = begin(front: false)
        XCTAssertTrue(try rows(next).isEmpty)
    }

    /// What the file may hold is nothing of his, but what is read from it is still only names that are cases and numbers.
    func testOnlyNamesAndNumbersAreReadBackFromTheFile() throws {
        let canary = "ZZCANARY"
        let writer = writer()
        let left: [String: Any] = ["t": "2026-11-22T18:20:05Z", "v": canary, "b": "212; " + canary, "at": 9.87, "last": canary, "in": canary, "first": true,
                                   "ph": ["init": 0.3, "layout": 1.7, canary: 2.0, "store": canary, "model": -4], "sp": ["leaves": 1.0, canary: 3.0],
                                   "n": ["leaves": 2, canary: 1], "c": [canary: 5, "main pieces": 7], "f": [canary, "cold words"], "end": canary, canary: canary]
        try JSONSerialization.data(withJSONObject: left).write(to: writer.launchFile)
        TimingLog.start(writer: writer)
        let text = try String(contentsOf: { writer.flushAndWait(); return writer.file }(), encoding: .utf8)
        XCTAssertFalse(text.contains(canary), text)
        let cut = try XCTUnwrap(try lines(writer).first)
        XCTAssertEqual(cut["e"] as? String, "launch-cut-short")
        XCTAssertEqual(cut["ph"] as? [String: Double], ["init": 0.3, "layout": 1.7])
        XCTAssertEqual(cut["f"] as? [String], ["cold words"])
        XCTAssertEqual(cut["v"] as? String, "0.156.7", "a version that isn't one is left as this launch's")
        XCTAssertEqual(cut["t"] as? String, "2026-11-22T18:20:05Z")
        XCTAssertNil(cut["in"]); XCTAssertNil(cut["last"]); XCTAssertNil(cut["end"])
        // A file that isn't one, or is far too big to be one, is taken away and logs nothing.
        for junk in [Data("not json".utf8), Data(repeating: 0x20, count: TimingLog.Writer.maxLaunchBytes + 1)] {
            TimingLog.stopForTest()
            try junk.write(to: writer.launchFile)
            let next = self.writer()
            TimingLog.start(writer: next)
            next.flushAndWait()
            XCTAssertEqual(try lines(next).count, 1)
            XCTAssertNil(try kept(next))
        }
    }

    /// Neither can be reached today, and neither may ever stop the app: a number that isn't one (JSON raises on it,
    /// past any `try`), two names alike (a dictionary made of unique keys traps).
    func testWhatIsNotANumberIsLeftOutAndNeverRaises() throws {
        XCTAssertNil(LaunchPhases.Report.seconds(.nan)); XCTAssertNil(LaunchPhases.Report.seconds(.infinity)); XCTAssertNil(LaunchPhases.Report.seconds(-1))
        XCTAssertEqual(LaunchPhases.Report.seconds(2.0794)?.stringValue, "2.079")
        var report = LaunchPhases.Report()
        report.marks = [.appInit: 0.3, .store: .nan, .layout: .infinity, .frame: 1.5]
        report.spans = [.leaves: .init(seconds: .nan, count: 2), .marks: .init(seconds: 0.1, count: 1)]
        report.up = .infinity
        report.at = .nan
        let writer = writer()
        for event in ["first-frame", "launch-cut-short"] {
            let line = writer.line(TimingLog.Entry(at: Date(), event: event, seconds: 1.5, screen: nil, action: nil, ago: nil, front: nil, prewarm: false, phases: report))
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], event)
            XCTAssertEqual(row["ph"] as? [String: Double], ["init": 0.3, "frame": 1.5])
            XCTAssertEqual(row["sp"] as? [String: Double], ["marks": 0.1])
            XCTAssertEqual(row["n"] as? [String: Int], ["marks": 1])
            XCTAssertNil(row["up"]); XCTAssertNil(row["at"])
        }
        XCTAssertEqual(writer.line(TimingLog.Entry(at: Date(), event: "stall", seconds: .nan, screen: .bible, action: nil, ago: .infinity, front: true, prewarm: nil)), "",
                       "a row that can't be written is none")
    }

    // MARK: A window made after the first frame's moment

    /// The scene connects a moment after the first frame's timer, in a young process: the launch itself, with
    /// everything it had reached. (Counted as a window opened later, it began again from nothing.)
    func testAWindowSoonAfterTheAppBeganIsTheLaunchItself() throws {
        let writer = begin(front: false)
        for mark in [LaunchPhases.Mark.staged, .store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        turn(0.2)
        XCTAssertTrue(try rows(writer).isEmpty)
        XCTAssertNil(try kept(writer), "nothing kept with no window")
        TimingLog.frontForTest = true
        TimingLog.windowBody()
        LaunchPhases.mark(.layout)
        LaunchPhases.mark(.laidOut)
        writer.flushAndWait()
        let file = try XCTUnwrap(try kept(writer), "kept again, with all it had reached")
        XCTAssertNotNil((file["ph"] as? [String: Double])?["store"])
        XCTAssertNil(file["late"])
        turn(0.2)
        let all = try rows(writer)
        XCTAssertNil(row(all, "window-frame"), "\(all)")
        let frame = try XCTUnwrap(row(all, "first-frame"), "\(all)")
        XCTAssertNil(frame["late"]); XCTAssertNil(frame["up"])
        try inOrder(try XCTUnwrap(frame["ph"] as? [String: Double]), Self.order + [.frame])
    }

    func testAWindowMadeLongAfterTheAppBeganIsTimedFromItsOwnBody() throws {
        let writer = begin(front: false)
        TimingLog.youngWithin = 0  // an old process: a push woke it, and he opens it now
        for mark in [LaunchPhases.Mark.store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        LaunchPhases.span(.leaves) {}
        turn(0.2)
        XCTAssertTrue(try rows(writer).isEmpty, "a launch nobody waited for is timed by no row")
        // He opens the app: the scene is made, its window's body runs, the page is laid out, the scene turns active.
        TimingLog.frontForTest = true
        TimingLog.windowBody()
        TimingLog.windowBody()
        LaunchPhases.mark(.layout)
        LaunchPhases.span(.box) { Thread.sleep(forTimeInterval: 0.01) }
        writer.flushAndWait()
        XCTAssertEqual(try kept(writer)?["late"] as? Bool, true, "kept again, for a window the system may end")
        TimingLog.foreground()
        TimingLog.firstContent()
        turn(0.2)
        var all = try rows(writer)
        XCTAssertNil(row(all, "first-frame"))
        let frame = try XCTUnwrap(row(all, "window-frame"), "\(all)")
        XCTAssertEqual(frame["late"] as? Bool, true)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(frame["up"] as? Double), 0.2, "how long the app had been running")
        let reached = try XCTUnwrap(frame["ph"] as? [String: Double])
        XCTAssertEqual(reached["window"], 0, "counted from the window's first body")
        XCTAssertNil(reached["store"], "what the launch reached before the window isn't this window's")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(reached["frame"]), try XCTUnwrap(reached["layout"]))
        XCTAssertEqual(frame["n"] as? [String: Int], ["box": 1], "nor what it spent before it")
        XCTAssertLessThan(try XCTUnwrap(frame["d"] as? Double), 5)
        XCTAssertNotNil(row(all, "window-content"), "the scene turning active isn't something he did: \(all)")
        turn(0.9)
        all = try rows(writer)
        let settled = try XCTUnwrap(row(all, "window-settled"), "\(all)")
        XCTAssertEqual(settled["late"] as? Bool, true)
        XCTAssertEqual(settled["end"] as? String, "quiet")
        XCTAssertLessThan(try XCTUnwrap(settled["d"] as? Double), 5, "from the window's body, as its frame is")
        XCTAssertNil(row(all, "launch-settled"))
        XCTAssertNil(try kept(writer))
        XCTAssertFalse(LaunchPhases.open)
    }

    func testAWindowThatWasThereAtTheLaunchIsNotALateOne() throws {
        // The Mac opened behind another app: its window is made by the launch, and nobody waited for its frame.
        let writer = begin(front: false)
        for mark in [LaunchPhases.Mark.store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        TimingLog.windowBody()
        turn(0.2)
        XCTAssertFalse(LaunchPhases.open, "the launch's phases are done")
        // He brings it forward; its body runs again, as it does at every change.
        TimingLog.frontForTest = true
        TimingLog.windowBody()
        LaunchPhases.mark(.layout)
        turn(0.6)
        // No launch time for a frame nobody waited for; one row of its own says where its time went (lane launch-speed).
        let logged = try rows(writer)
        XCTAssertEqual(logged.map { $0["e"] as? String }, ["launch-background"], "\(logged)")
        XCTAssertNil(try kept(writer))
    }

    // MARK: Out of sight (lane launch-speed)

    /// A launch that builds its window with the app not in front (a push woke the iPad, the Mac opened behind
    /// another app): no launch time, but a row of its own with what it reached, and it says it was out of sight.
    func testALaunchOutOfSightSaysWhereItsTimeWent() throws {
        let writer = begin(front: false)
        launchToItsLayout()
        turn(0.2)
        let logged = try rows(writer)
        XCTAssertEqual(logged.map { $0["e"] as? String }, ["launch-background"], "one row, and not a launch time: \(logged)")
        let row = try XCTUnwrap(logged.first)
        XCTAssertTrue((row["f"] as? [String] ?? []).contains("background"), "\(row)")
        let reached = try XCTUnwrap(row["ph"] as? [String: Double])
        try inOrder(reached, Self.order)
        XCTAssertNil(reached["frame"], "no frame of its own")
        XCTAssertNotNil((row["sp"] as? [String: Double])?["marks"], "with what it spent")
        XCTAssertNil(try kept(writer), "it is over: nothing left to read as a launch cut short")
        XCTAssertFalse(LaunchPhases.open)
    }

    /// The system ends a launch that was built out of sight before its first frame's moment (its main thread
    /// never came free): what it leaves for the next launch says it was in the background.
    func testALaunchCutShortOutOfSightSaysSo() throws {
        let first = begin(front: false, version: "0.156.6", build: "215")
        for mark in [LaunchPhases.Mark.store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        TimingLog.windowBody()
        LaunchPhases.mark(.layout)
        let marks = LaunchPhases.begin(.marks)
        first.flushAndWait()
        XCTAssertEqual(try kept(first)?["f"] as? [String], ["background"], "said with its first window, in the file")
        TimingLog.stopForTest()
        _ = marks
        let next = begin()
        let cut = try XCTUnwrap(row(try rows(next), "launch-cut-short"))
        XCTAssertEqual(cut["in"] as? String, "marks")
        XCTAssertEqual(cut["f"] as? [String], ["background"])
        // A launch in front leaves no such note.
        TimingLog.stopForTest()
        try? FileManager.default.removeItem(at: next.file)
        let seen = begin(version: "0.156.6", build: "216")
        for mark in [LaunchPhases.Mark.store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        TimingLog.windowBody()
        seen.flushAndWait()
        XCTAssertNil(try kept(seen)?["f"])
    }

    /// The Bible's text comes after the launch is over (another tab was in front; he turns to the Bible within
    /// the minute without anything named): its row still says what the launch reached. It was a bare row.
    func testATextAfterTheLaunchIsOverSaysWhatTheLaunchReached() throws {
        let writer = begin(quiet: 0.2)
        for mark in [LaunchPhases.Mark.staged, .store, .library, .model, .warm, .ready] { LaunchPhases.mark(mark) }
        TimingLog.windowBody()
        turn(0.8)
        XCTAssertNotNil(row(try rows(writer), "launch-settled"), "the launch is over, with no text")
        XCTAssertFalse(LaunchPhases.open)
        TimingLog.firstContent()
        turn(0.1)
        let text = try XCTUnwrap(row(try rows(writer), "first-content"))
        let reached = try XCTUnwrap(text["ph"] as? [String: Double], "\(text)")
        try inOrder(reached, [.appInit, .staged, .store, .library, .model, .warm, .ready, .window, .frame])
    }

    // MARK: From several threads

    /// A worker marks and counts too (`warmWriting`'s, a decode off the main thread), while the main thread begins a
    /// launch, moves it to a late window and closes it. Nothing here may crash or trap, whatever the order.
    func testMarksFromSeveralThreadsWhileALaunchBeginsMovesAndCloses() {
        let asked = AskCounter()
        let stop = AskCounter()
        let workers = DispatchGroup()
        for worker in 0..<6 {
            DispatchQueue.global(qos: .userInitiated).async(group: workers) {
                var turns = 0
                while stop.value == 0 {
                    LaunchPhases.mark(LaunchPhases.Mark.allCases[(turns + worker) % LaunchPhases.Mark.allCases.count])
                    let running = LaunchPhases.begin(LaunchPhases.Span.allCases[turns % LaunchPhases.Span.allCases.count])
                    LaunchPhases.decoded(elements: 3)
                    LaunchPhases.fact(.coldWords)
                    LaunchPhases.end(running)
                    _ = LaunchPhases.kept()
                    _ = LaunchPhases.open
                    turns += 1
                    // A breath now and then: six threads that never let go of an unfair lock starve the main one,
                    // which no worker in the app does (its asks are a decoded piece apart).
                    if turns % 20 == 0 { usleep(100) }
                }
            }
        }
        for _ in 0..<200 {
            LaunchPhases.begin(before: 0.1, keeping: { asked.add() })
            _ = LaunchPhases.report().fields
            LaunchPhases.stopKeeping()
            LaunchPhases.keepAgain { asked.add() }
            LaunchPhases.windowLater(keeping: { asked.add() })
            _ = LaunchPhases.report().reached
            LaunchPhases.close()
        }
        stop.add()
        XCTAssertEqual(workers.wait(timeout: .now() + 10), .success)
        XCTAssertGreaterThan(asked.value, 0)
        XCTAssertFalse(LaunchPhases.open)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(LaunchPhases.report().reached))
    }

    // MARK: The names

    func testEveryNameIsAShortNameOfItsOwn() throws {
        // What `server/timing.py` lets through (its TOKEN).
        let short = try NSRegularExpression(pattern: "^[A-Za-z0-9][A-Za-z0-9 ._,-]{0,39}$")
        let groups: [[String]] = [LaunchPhases.Mark.allCases.map(\.name), LaunchPhases.Span.allCases.map(\.name),
                                  LaunchPhases.Count.allCases.map(\.name), LaunchPhases.Fact.allCases.map(\.name), LaunchPhases.End.allCases.map(\.name)]
        for names in groups {
            XCTAssertEqual(Set(names).count, names.count, "\(names)")
            for name in names {
                XCTAssertEqual(short.numberOfMatches(in: name, range: NSRange(name.startIndex..., in: name)), 1, name)
            }
        }
        XCTAssertNil(TimingLog.Built(version: "0.156.6", build: "212 (beta)"))
        XCTAssertNil(TimingLog.Built(version: "", build: "212"))
        XCTAssertEqual(TimingLog.Built(version: "0.156.6", build: "212")?.build, "212")
    }

    // MARK: What it costs

    /// `TIMING-COST` lines go into the lane's record. Each is the quickest of several rounds, as TimingLogTests' are.
    func testWhatAMarkCosts() {
        let n = 200_000
        func each(_ work: () -> Void) -> Double {
            var best = Double.infinity
            for _ in 0..<6 {
                let begin = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<n { work() }
                best = min(best, Double(DispatchTime.now().uptimeNanoseconds - begin) / Double(n))
            }
            return best
        }
        LaunchPhases.close()
        let closedMark = each { LaunchPhases.mark(.layout) }
        let closedSpan = each { LaunchPhases.end(LaunchPhases.begin(.leaves)) }
        let closedCount = each { LaunchPhases.decoded(elements: 3) }
        let closedBody = each { TimingLog.windowBody() }
        LaunchPhases.begin(before: 0, keeping: nil)
        let mark = each { LaunchPhases.mark(.layout) }
        let span = each { LaunchPhases.end(LaunchPhases.begin(.leaves)) }
        let count = each { LaunchPhases.decoded(elements: 3) }
        // With the file kept: a write is asked for once and is "on its way" for the rest (nothing takes it here).
        LaunchPhases.begin(before: 0, keeping: {})
        let keptSpan = each { LaunchPhases.end(LaunchPhases.begin(.leaves)) }
        LaunchPhases.close()
        print(String(format: "TIMING-COST launch phases, once the launch is over: a mark %.1f ns, a span %.1f ns, a piece counted %.1f ns, a window's body %.1f ns",
                     closedMark, closedSpan, closedCount, closedBody))
        print(String(format: "TIMING-COST launch phases, during a launch: a mark %.1f ns, a span %.1f ns, a piece counted %.1f ns, a span with its file kept %.1f ns", mark, span, count, keptSpan))
        // Nanoseconds, in a Debug build (one ask of the table under its lock; a named action is about 85):
        // the limits are a long way above the figures, as TimingLogTests' are.
        for cost in [closedMark, closedCount, closedBody] { XCTAssertLessThan(cost, 500) }
        XCTAssertLessThan(closedSpan, 1_000)
        for cost in [mark, span, count, keptSpan] { XCTAssertLessThan(cost, 5_000) }
    }

    /// The file's write is asked for at most once until it is taken, however many marks come meanwhile.
    func testTheFileIsAskedForOnceUntilItIsWritten() {
        let asked = AskCounter()
        LaunchPhases.begin(before: 0, keeping: { asked.add() })
        for mark in LaunchPhases.Mark.allCases { LaunchPhases.mark(mark) }
        for _ in 0..<100 { LaunchPhases.span(.leaves) {} }
        XCTAssertEqual(asked.value, 1)
        XCTAssertNotNil(LaunchPhases.kept())
        LaunchPhases.span(.marks) {}
        XCTAssertEqual(asked.value, 2, "asked again once the first was taken")
        LaunchPhases.stopKeeping()
        _ = LaunchPhases.kept()
        LaunchPhases.span(.marks) {}
        XCTAssertEqual(asked.value, 2, "and never once nothing is kept")
        XCTAssertNil(LaunchPhases.kept())
        LaunchPhases.keepAgain { asked.add() }
        XCTAssertEqual(asked.value, 3, "kept again: what's reached is written at once")
        XCTAssertNotNil(LaunchPhases.kept())
        LaunchPhases.close()
        LaunchPhases.keepAgain { asked.add() }
        XCTAssertEqual(asked.value, 3, "not for a launch that's over")
    }
}

/// A count a `@Sendable` closure can add to.
final class AskCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
