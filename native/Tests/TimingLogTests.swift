import XCTest

@MainActor
final class TimingLogTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-timing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        TimingLog.stopForTest()
        TimingLog.clockForTest = nil
        try? FileManager.default.removeItem(at: folder)
    }

    let source = TimingLog.Source(kind: "ipad", model: "iPad14,10", os: "27.0.1", version: "0.154.0", build: "199")

    func writer(flushAfter: TimeInterval = 3600) -> TimingLog.Writer {
        TimingLog.Writer(folder: folder, remote: nil, flushAfter: flushAfter, source: source)
    }

    func lines(_ writer: TimingLog.Writer) throws -> [[String: Any]] {
        try String(contentsOf: writer.file, encoding: .utf8).split(separator: "\n").map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
        }
    }

    func entry(_ seconds: Double = 0.1) -> TimingLog.Entry {
        TimingLog.Entry(at: Date(), event: "stall", seconds: seconds, screen: .bible, action: .named("chapter.turn"), ago: 0.01, front: true, prewarm: nil)
    }

    /// Turns the main run loop for a while, so its observers see passes.
    func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    // MARK: A pass

    func testOnlyAPassOfFeltLengthIsAStall() {
        var pass = TimingLog.Pass()
        XCTAssertNil(pass.wake(10))
        XCTAssertNil(pass.sleep(10.049), "under felt")
        XCTAssertNil(pass.wake(20))
        XCTAssertEqual(pass.sleep(20.2)?.seconds ?? 0, 0.2, accuracy: 0.0001)
    }

    func testSleepIsNotAStall() {
        var pass = TimingLog.Pass()
        XCTAssertNil(pass.wake(10))
        XCTAssertNil(pass.sleep(10.01))
        XCTAssertNil(pass.wake(500), "the hours it slept between passes")
        XCTAssertNil(pass.sleep(500.01))
    }

    func testGoingRoundWithoutSleepingClosesThePassBefore() {
        var pass = TimingLog.Pass()
        XCTAssertNil(pass.round(10))
        let stall = pass.round(10.3)
        XCTAssertEqual(stall?.began, 10)
        XCTAssertEqual(stall?.seconds ?? 0, 0.3, accuracy: 0.0001)
        XCTAssertNil(pass.sleep(10.31), "the next pass starts at 10.3")
    }

    func testOneWakingIsOnePassThroughItsFirstRound() {
        // A main-queue task, then the round's sources and the commit: one hitch of 80 ms, not two of 40.
        var pass = TimingLog.Pass()
        XCTAssertNil(pass.wake(10))
        XCTAssertNil(pass.round(10.04))
        let stall = pass.sleep(10.08)
        XCTAssertEqual(stall?.began, 10)
        XCTAssertEqual(stall?.seconds ?? 0, 0.08, accuracy: 0.0001)
    }

    func testAClicksWorkOutsideTheRunLoopIsTimed() {
        // AppKit leaves the run loop to run a click's or a key's handler.
        var pass = TimingLog.Pass()
        XCTAssertNil(pass.wake(10))
        XCTAssertNil(pass.left(10.01))
        let stall = pass.round(10.41)
        XCTAssertEqual(stall?.began, 10.01)
        XCTAssertEqual(stall?.seconds ?? 0, 0.4, accuracy: 0.0001)
    }

    func testAPassFrozenByTheSystemIsNotAStall() {
        var pass = TimingLog.Pass()
        pass.longest = 60
        XCTAssertNil(pass.wake(10))
        XCTAssertNil(pass.sleep(3610), "suspended an hour in the middle of a pass")
        XCTAssertNil(pass.wake(4000))
        XCTAssertEqual(pass.sleep(4012)?.seconds ?? 0, 12, accuracy: 0.0001, "a long real one still counts")
    }

    // MARK: The real run loop

    func testABlockedMainThreadIsLoggedWithItsScreenAndAction() throws {
        let writer = writer()
        TimingLog.start(writer: writer)
        TimingLog.screen = { .sermonWriting }
        turn(0.2)
        DispatchQueue.main.async {
            TimingLog.action("verse.select")
            Thread.sleep(forTimeInterval: 0.12)
        }
        turn(0.3)
        TimingLog.quitting()
        let stalls = try lines(writer).filter { $0["e"] as? String == "stall" && $0["act"] as? String == "verse.select" }
        let stall = try XCTUnwrap(stalls.first, "the blocked pass was logged")
        XCTAssertEqual(stalls.count, 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(stall["d"] as? Double), 0.12)
        XCTAssertLessThan(try XCTUnwrap(stall["d"] as? Double), 0.5)
        XCTAssertEqual(stall["scr"] as? String, "sermon writing")
        XCTAssertEqual(stall["kind"] as? String, "ipad")
        XCTAssertEqual(stall["v"] as? String, "0.154.0")
    }

    // MARK: Spans (lane w1-ink)

    /// A stall names the spans that ran in it, the largest first, by the names in TimingWork.swift: the log said only
    /// what he did last ("drawing box.stroke"), never what the app was busy with.
    func testAStallNamesTheWorkThatRanInIt() throws {
        let writer = writer()
        TimingLog.start(writer: writer)
        turn(0.2)
        DispatchQueue.main.async {
            TimingLog.action("drawing box.stroke")
            TimingWork.span(.leafSave) { Thread.sleep(forTimeInterval: 0.08) }
            TimingWork.span(.pageRead) { Thread.sleep(forTimeInterval: 0.03) }
        }
        turn(0.3)
        // A later pass with no span names nothing: the slate was cleared with the pass.
        DispatchQueue.main.async { TimingLog.action("verse.select"); Thread.sleep(forTimeInterval: 0.07) }
        turn(0.3)
        TimingLog.quitting()
        let rows = try lines(writer).filter { $0["e"] as? String == "stall" }
        let stall = try XCTUnwrap(rows.first { $0["act"] as? String == "drawing box.stroke" })
        let spans = try XCTUnwrap(stall["w"] as? [String: Double], "\(stall)")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(spans["leaf save"]), 0.08)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(spans["page read"]), 0.03)
        XCTAssertEqual(spans.count, 2)
        let later = try XCTUnwrap(rows.first { $0["act"] as? String == "verse.select" })
        XCTAssertNil(later["w"], "\(later)")
    }

    /// The first round after a waking is the same pass: its spans stay with it.
    func testSpansLastThroughTheFirstRoundAfterAWaking() {
        _ = TimingLog.endPassForTest()
        TimingWork.span(.room) { Thread.sleep(forTimeInterval: 0.003) }
        let top = TimingLog.endPassForTest()
        XCTAssertEqual(top.map(\.work), [.room])
        XCTAssertTrue(TimingLog.endPassForTest().isEmpty, "the slate is cleared with the pass")
    }

    /// At most three, the largest first; nothing off the main thread.
    func testOnlyTheThreeLargestSpansAreKept() {
        _ = TimingLog.endPassForTest()
        TimingWork.span(.room) { Thread.sleep(forTimeInterval: 0.001) }
        TimingWork.span(.leafSave) { Thread.sleep(forTimeInterval: 0.006) }
        TimingWork.span(.pageRead) { Thread.sleep(forTimeInterval: 0.004) }
        TimingWork.span(.zoomWindow) { Thread.sleep(forTimeInterval: 0.002) }
        let off = expectation(description: "off main")
        DispatchQueue.global().async { TimingWork.span(.toolsKept) { Thread.sleep(forTimeInterval: 0.01) }; off.fulfill() }
        wait(for: [off], timeout: 2)
        XCTAssertEqual(TimingLog.endPassForTest().map(\.work), [.leafSave, .pageRead, .zoomWindow])
    }

    /// One list of names: every launch span is a TimingWork case by the same name, so a launch row's `sp` and a stall
    /// row's `w` say the same thing the same way.
    func testEveryLaunchSpanIsATimingSpanByTheSameName() {
        for span in LaunchPhases.Span.allCases {
            XCTAssertEqual(TimingWork(span).name, span.name, "\(span)")
        }
        let names = TimingWork.allCases.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "a name used twice")
        for name in names { XCTAssertNil(name.range(of: "[^a-z -]", options: .regularExpression), name) }
    }

    /// Lane w1-launch-sermon (S17): a stall in the app's own work names that work, where it said "foreground" or no
    /// named action at all (519 of the iPhone's felt stalls on the Bible page in a week).
    func testAStallInTheAppsOwnWorkNamesIt() throws {
        let writer = writer()
        TimingLog.start(writer: writer)
        TimingLog.screen = { .bible }
        turn(0.2)
        TimingLog.foreground()
        DispatchQueue.main.async {
            TimingLog.ownWork(.mentions)
            Thread.sleep(forTimeInterval: 0.12)
        }
        turn(0.3)
        TimingLog.quitting()
        let stalls = try lines(writer).filter { $0["e"] as? String == "stall" && ($0["d"] as? Double ?? 0) >= 0.12 }
        XCTAssertEqual(stalls.first?["act"] as? String, "app.mentions", "\(stalls)")
    }

    /// The real run loop and its real observers, on a clock moved by hand: on a busy Mac a 5 ms pass really did take
    /// longer than `felt`, and this failed for it. The stall on the real clock is the first test of this part.
    func testAShortPassAndIdleLogNothing() throws {
        TimingLog.clockForTest = 1_000
        let writer = writer()
        TimingLog.start(writer: writer)
        // Stands for the sleep between passes: five seconds each time the run loop goes to wait. Last in line and
        // added after the log's own observer, so the log has closed the pass when the clock moves.
        var slept = 0
        let sleeps = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { _, _ in
            MainActor.assumeIsolated {
                slept += 1
                TimingLog.clockForTest? += 5
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleeps, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), sleeps, .commonModes) }
        func stalls() throws -> [[String: Any]] {
            TimingLog.quitting()
            return ((try? lines(writer)) ?? []).filter { $0["e"] as? String == "stall" }
        }
        turn(0.2)
        DispatchQueue.main.async {
            TimingLog.action("verse.select")
            TimingLog.clockForTest? += 0.005
        }
        turn(0.4)
        XCTAssertEqual(TimingLog.clockForTest ?? 0, 1_000.005 + 5 * Double(slept), accuracy: 0.0001, "the short pass ran")
        XCTAssertGreaterThan(slept, 0, "the run loop went to wait")
        let quiet = try stalls()
        XCTAssertTrue(quiet.isEmpty, "a 5 ms pass and seconds of waiting: \(quiet)")
        // The same log on the same clock does log a pass that is felt, as long as it was.
        DispatchQueue.main.async {
            TimingLog.action("verse.select")
            TimingLog.clockForTest? += 0.06
        }
        turn(0.4)
        let felt = try stalls()
        XCTAssertEqual(felt.count, 1, "\(felt)")
        XCTAssertEqual(felt.first?["act"] as? String, "verse.select")
        XCTAssertEqual(try XCTUnwrap(felt.first?["d"] as? Double), 0.06, accuracy: 0.002)
    }

    // MARK: The file

    func testWaitingEntriesAreCappedAndTheNewestKept() throws {
        let writer = writer()
        for n in 0..<300 { writer.add(entry(Double(n))) }
        writer.flushAndWait()
        let rows = try lines(writer)
        XCTAssertEqual(rows.count, TimingLog.Writer.maxWaiting)
        XCTAssertEqual(rows.last?["d"] as? Double, 299)
        XCTAssertEqual(rows.first?["d"] as? Double, 100)
    }

    func testTheFileIsBoundedAndKeepsWholeNewestLines() throws {
        let writer = writer()
        var n = 0
        while n < 12_000 {
            for _ in 0..<TimingLog.Writer.maxWaiting { writer.add(entry(Double(n))); n += 1 }
            writer.flushAndWait()
        }
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: writer.file.path)[.size] as? Int)
        XCTAssertLessThanOrEqual(size, TimingLog.Writer.maxBytes)
        let rows = try lines(writer)
        XCTAssertEqual(rows.last?["d"] as? Double, Double(n - 1))
        XCTAssertTrue(rows.allSatisfy { $0["e"] as? String == "stall" }, "every kept line is whole")
    }

    func testQuittingWritesWhatIsWaitingWithoutCopying() throws {
        let target = folder.appending(path: "iCloud/Timing/ipad-abc.jsonl")
        let writer = TimingLog.Writer(folder: folder, remote: { target }, flushAfter: 3600, source: source)
        writer.add(entry())
        writer.flushBriefly()
        XCTAssertEqual(try lines(writer).count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "no iCloud on the way out")
    }

    func testAWriterCopiesWhereTheRemoteSays() throws {
        let target = folder.appending(path: "iCloud/Timing/ipad-abc.jsonl")
        let writer = TimingLog.Writer(folder: folder, remote: { target }, flushAfter: 3600, source: source)
        writer.add(entry())
        let done = expectation(description: "copied")
        writer.flush(copyNow: true) { done.fulfill() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: writer.file))
    }

    // MARK: Nothing of his

    func testNoWordOfHisReachesTheLog() throws {
        let canary = "ZZCANARY"
        let book = try XCTUnwrap(Reading.BookID(resource: "book:" + canary))
        let page = Reading.PageID(book: book, key: canary, number: 1)
        let reference = History.Reference(resource: canary, book: canary, chapter: 1, verse: 1)
        var pages: [TabPage] = [.search, .verseStory(reference), .unanchored(reference), .clippings, .drafts, .sermons, .sermonScroll(canary), .trash, .readiness,
                                .myWords, .askNotes, .vault, .vaultDocument(id: 1, at: nil), .reference(.init(kind: .word, id: canary, name: canary)),
                                .about(canary), .facsimile(canary), .column("handwriting:" + canary), .word, .passage(canary)]
        pages += [OpenLibrary.Page.guide(canary), .study(canary), .creed(canary, item: nil), .addTo(canary)].map { TabPage.library($0) }
        let tabs: [ReaderTab] = pages.map { .page($0) } + [.bible, .bibleTab(canary), .library, .book(book), .study, .today, .prayer, .memory, .sermon(page), .unknown(canary)]
        let screens = Set(TimingScreen.allCases.map(\.rawValue))
        let writer = writer()
        for tab in tabs {
            let screen = TimingScreen(tab)
            let line = writer.line(TimingLog.Entry(at: Date(), event: "stall", seconds: 0.1, screen: screen, action: .opened(screen), ago: 0, front: true, prewarm: nil))
            XCTAssertFalse(line.contains(canary), "\(tab) put its contents in the log: \(line)")
            let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            XCTAssertTrue(screens.contains(try XCTUnwrap(row["scr"] as? String)))
            XCTAssertEqual(row["act"] as? String, "open " + screen.rawValue)
        }
    }

    // MARK: Who logs

    let production = URL(fileURLWithPath: "/tmp/wol-real/Native", isDirectory: true)
    let real = URL(fileURLWithPath: "/tmp/wol-real/Timing", isDirectory: true)

    func startup(_ environment: [String: String] = [:], isMac: Bool = false, isDebug: Bool = false, isSimulator: Bool = false, path: String = "/var/containers/Bundle/WordsOfLife.app") -> StoreStartup {
        StoreStartup(bundlePath: path, home: "/Users/x", environment: environment, productionFolder: production, temporaryDirectory: URL(fileURLWithPath: "/tmp"),
                     scratchID: "t", isMac: isMac, isDebug: isDebug, cloudSync: true, isSimulator: isSimulator)
    }

    func mode(_ start: StoreStartup, _ environment: [String: String] = [:], isDebug: Bool = false, isSimulator: Bool = false) -> TimingLog.Mode {
        TimingLog.mode(startup: start, environment: environment, isDebug: isDebug, isSimulator: isSimulator, realFolder: real)
    }

    func testOnlyAReleaseBuildOnARealDeviceLogsForReal() {
        XCTAssertEqual(mode(startup()), .real, "a real iPad's installed app")
        XCTAssertEqual(mode(startup(isMac: true, path: "/Applications/Words of Life.app"), [:]), .real, "the Mac's installed app")
        XCTAssertEqual(mode(startup(isDebug: true), isDebug: true), .off, "a Debug build on the iPad")
        XCTAssertEqual(mode(startup(isSimulator: true), isSimulator: true), .off, "a simulator's own study")
        XCTAssertEqual(mode(startup(isMac: true, path: "/tmp/build/Words of Life.app")), .off, "a copy from a build folder")
        let scratch = ["WOL_STORE_DIR": "/tmp/scratch"]
        XCTAssertEqual(mode(startup(scratch, isDebug: true), scratch, isDebug: true), .off, "a scratch study")
        XCTAssertEqual(mode(startup(), ["WOL_TIMING": "0"]), .off, "turned off")
    }

    func testATestFolderIsForTestsAndIsNeverTheRealOne() {
        let asked = ["WOL_TIMING_DIR": "/tmp/wol-test-timing"]
        XCTAssertEqual(mode(startup(), asked, isDebug: true), .folder(URL(fileURLWithPath: "/tmp/wol-test-timing", isDirectory: true)))
        XCTAssertEqual(mode(startup(), asked, isSimulator: true), .folder(URL(fileURLWithPath: "/tmp/wol-test-timing", isDirectory: true)))
        XCTAssertEqual(mode(startup(), asked), .off, "an installed app ignores a stale setting")
        XCTAssertEqual(mode(startup(), ["WOL_TIMING_DIR": real.path], isDebug: true), .off)
        XCTAssertEqual(mode(startup(), ["WOL_TIMING_DIR": real.appending(path: "inside").path], isDebug: true), .off)
    }

    // MARK: What it costs

    /// `TIMING-COST` lines are copied into the lane's record. Each figure is the quickest of several rounds, so another
    /// process's load (a gate's simulators) can't fail them; the limits are a long way above the figures.
    func quickest(_ rounds: Int = 6, _ round: () -> Double) -> Double {
        var best = Double.infinity
        for _ in 0..<rounds { best = min(best, round()) }
        return best
    }

    func testWhatAPassCosts() {
        // Measure on a dedicated non-common mode with a dummy source so CFRunLoopRunInMode enters
        // the loop and fires TimingLog's real `starts`/`ends` observers on every pass, without
        // inheriting Core Animation / SwiftUI `.commonModes` observers left by earlier tests.
        let mode = CFRunLoopMode("\(AppIdentity.bundleID).TimingCost" as CFString)
        var ctx = CFRunLoopSourceContext()
        let source = CFRunLoopSourceCreate(nil, 0, &ctx)!
        CFRunLoopAddSource(CFRunLoopGetMain(), source, mode)
        defer { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, mode) }
        let turns = 30_000
        func passes() -> Double {
            let begin = ProcessInfo.processInfo.systemUptime
            for _ in 0..<turns { CFRunLoopRunInMode(mode, 0, true) }
            return (ProcessInfo.processInfo.systemUptime - begin) / Double(turns)
        }
        var without = Double.infinity
        var with = Double.infinity
        for _ in 0..<6 {
            without = min(without, passes())
            TimingLog.start(writer: writer(), mode: mode)
            with = min(with, passes())
            TimingLog.stopForTest()
        }
        let extra = (with - without) * 1_000_000
        print(String(format: "TIMING-COST pass without %.3f us, with %.3f us, extra %.3f us", without * 1_000_000, with * 1_000_000, extra))
        XCTAssertLessThan(extra, 5, "microseconds per pass of the run loop")
    }

    func testWhatAStallsRecordCosts() {
        let writer = writer()
        let n = 150
        let each = quickest {
            let begin = ProcessInfo.processInfo.systemUptime
            for _ in 0..<n { writer.add(entry()) }
            let spent = ProcessInfo.processInfo.systemUptime - begin
            writer.flushAndWait()
            return spent / Double(n) * 1_000_000
        }
        print(String(format: "TIMING-COST a stall's hand-over %.3f us", each))
        XCTAssertLessThan(each, 50)
    }

    func testWhatANamedActionCosts() {
        let turns = 200_000
        let each = quickest {
            let begin = ProcessInfo.processInfo.systemUptime
            for _ in 0..<turns { TimingLog.action("drawing box.stroke") }
            return (ProcessInfo.processInfo.systemUptime - begin) / Double(turns) * 1_000_000_000
        }
        print(String(format: "TIMING-COST a named action %.1f ns", each))
        XCTAssertLessThan(each, 2_000)
    }
}
