import XCTest

/// Launch and chapter-open baselines on the iPad simulator, in Release with the 1 MB stack
/// (docs/verification.md › "The release gate").
///
/// Launch: XCTest's launch metric, and the time from `launch()` to the reader's passage button
/// answering. Chapter open: the reader's own Next chapter control, timed until the passage button
/// names the new chapter and the page answers a query again (which waits for the main thread, so a
/// slow layout shows). Each judged on its median against the recorded baseline: a result fails when
/// it is clearly worse, over `factor` times the baseline and at least `slack` seconds more. Both
/// include XCUITest's own cost (a tap waits for the app to go idle; each query is a snapshot), which
/// is steady; XCTest's launch metric (first frame, responsive) is reported beside it in the log.
///
/// Opt-in, on a populated simulator (a scratch study with NASB95 in the app's Native folder, sync
/// off; release-gate.sh prepares it): `TEST_RUNNER_WOL_BASELINES=1`, or the gate's
/// `TEST_RUNNER_WOL_RELEASE_GATE=1`. `TEST_RUNNER_WOL_BASELINE_RECORD=1` prints without judging, and
/// `TEST_RUNNER_WOL_BASELINE_REPORT=<folder>` also writes each result there as JSON.
final class PerformanceBaselineUITests: XCTestCase {
    /// Medians in seconds, recorded 2026-10-15: iPad Air 13-inch (M4) simulator, iOS 26.5, Release
    /// with the 1 MB stack, the QA study (NASB95, no notes), on the M5 Pro (Mac17,8) with three other
    /// sessions' simulators running (load average 20–80). XCTest's launch metric was 2.53 s then.
    static let launchBaseline = 3.67
    static let chapterBaseline = 0.50
    static let factor = 1.5
    static let slack = 1.0

    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw ReleaseGate.skip("Simulator only")
        #else
        guard ReleaseGate.isOn("WOL_BASELINES") else {
            throw ReleaseGate.skip("Prepare a populated simulator (release-gate.sh does); set TEST_RUNNER_WOL_BASELINES=1")
        }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        letKeyboardPromptPass()
        XCUIDevice.shared.turnToPortrait()
        #endif
    }

    /// Sync off, no commentary column, opening at `place` (the `location` preference, this run only).
    private func app(at book: String, _ chapter: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["WOL_LOCAL_ONLY"] = "1"
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        let place = Data(#"{"book":"\#(book)","chapter":\#(chapter)}"#.utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-besideOpen", "NO", "-location", "<\(place)>"]
        return app
    }

    private func passage(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ". Go to a passage")).firstMatch
    }

    private static var options: XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        return options
    }

    func testLaunchTime() {
        let app = app(at: "Romans", 8)
        var samples: [Double] = []
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: Self.options) {
            let began = ProcessInfo.processInfo.systemUptime
            app.launch()
            let launched = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(appears(passage(app), within: 60), "the reader after launch: is the study in the app's Native folder?")
            samples.append(ProcessInfo.processInfo.systemUptime - began)
            print(String(format: "BASELINE parts: launch %.3f, reader %.3f", launched - began, ProcessInfo.processInfo.systemUptime - launched))
            XCTAssertEqual(passage(app).label, "Romans 8. Go to a passage", "the -location launch argument opens Romans 8")
            app.terminate()
        }
        judge("iPad launch", samples, baseline: Self.launchBaseline)
    }

    func testChapterOpenTime() {
        let app = app(at: "Romans", 8)
        app.launch()
        XCTAssertTrue(passage(app).waitForExistence(timeout: 60), "the reader after launch")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Next chapter: ")).firstMatch
        var samples: [Double] = []
        var opened: [String] = []
        // Romans 9 to 13: each opened for the first time, as when reading on.
        measure(metrics: [XCTClockMetric()], options: Self.options) {
            guard next.waitForExistence(timeout: 10) else { return XCTFail("the reader's Next chapter control") }
            let target = String(next.label.dropFirst("Next chapter: ".count))
            let shown = app.buttons.matching(NSPredicate(format: "label == %@", target + ". Go to a passage")).firstMatch
            let began = ProcessInfo.processInfo.systemUptime
            next.tap()
            let tapped = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(appears(shown, within: 30), "opening \(target)")
            let named = ProcessInfo.processInfo.systemUptime
            XCTAssertTrue(appears(next, within: 30), "the page answers after opening \(target)")
            samples.append(ProcessInfo.processInfo.systemUptime - began)
            print(String(format: "BASELINE parts: tap %.3f, named %.3f, answered %.3f", tapped - began, named - tapped, ProcessInfo.processInfo.systemUptime - named))
            opened.append(target)
        }
        XCTAssertEqual(app.state, .runningForeground)
        print("BASELINE iPad chapters opened: \(opened)")
        judge("iPad chapter open", samples, baseline: Self.chapterBaseline)
        app.terminate()
    }

    /// `waitForExistence` checks about once a second, which alone took 1.08 s for an element already
    /// there: ask again at once instead (each query is a snapshot, which waits for the main thread).
    private func appears(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if element.exists { return true }
        } while ProcessInfo.processInfo.systemUptime < end
        return false
    }

    private func judge(_ name: String, _ samples: [Double], baseline: Double, file: StaticString = #filePath, line: UInt = #line) {
        guard !samples.isEmpty else { return XCTFail("\(name): no samples", file: file, line: line) }
        let median = samples.sorted()[samples.count / 2]
        let limit = max(baseline * Self.factor, baseline + Self.slack)
        let shown = samples.map { String(format: "%.3f", $0) }.joined(separator: ", ")
        let summary = "BASELINE \(name): median \(String(format: "%.3f", median)) s; samples \(shown); baseline \(baseline) s, limit \(String(format: "%.3f", limit)) s"
        print(summary)
        let note = XCTAttachment(string: summary)
        note.name = name
        note.lifetime = .keepAlways
        add(note)
        let env = ProcessInfo.processInfo.environment
        if let folder = env["WOL_BASELINE_REPORT"] {
            let row: [String: Any] = ["name": name, "median": median, "samples": samples, "baseline": baseline, "limit": limit]
            let output = URL(fileURLWithPath: folder).appending(path: name.replacingOccurrences(of: " ", with: "-") + ".json")
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: row, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        }
        if env["WOL_BASELINE_RECORD"] == "1" { return }
        XCTAssertGreaterThan(baseline, 0, "\(name): no baseline recorded yet", file: file, line: line)
        XCTAssertLessThanOrEqual(median, limit, "\(name) is clearly worse than its baseline: median \(String(format: "%.3f", median)) s against \(baseline) s (limit \(String(format: "%.3f", limit)) s)", file: file, line: line)
    }
}
