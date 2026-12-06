import XCTest

/// A probe, run by hand on a private copy of a study (never the real one): what a stroke in the Bible's margin
/// costs against a stroke on the words, with the Bible alone and with the drawing box beside it (the author,
/// 2026-12-05: "writing on the side margin in the bible is super slow … writing on the bible words itself is
/// much faster"). It prints `MARGIN …` lines of numbers and span names only, and asserts nothing about speed.
///
///     TEST_RUNNER_WOL_MARGIN_PROBE=1 TEST_RUNNER_WOL_QA_STORE=<a copy> [TEST_RUNNER_WOL_MARGIN_PLACE="James 2"]
///
/// A profiler watching for `<store>/phase-<name>` attaches there (`sample <pid>`); each phase waits 3 s first.
final class MarginProbeUITests: XCTestCase {
    override func setUpWithError() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator only")
        #else
        guard ProcessInfo.processInfo.environment["WOL_MARGIN_PROBE"] == "1" else { throw XCTSkip("Run by hand (TEST_RUNNER_WOL_MARGIN_PROBE=1)") }
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .landscapeLeft
        #endif
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func hex(_ json: String) -> String { "<" + Data(json.utf8).map { String(format: "%02x", $0) }.joined() + ">" }

    private func lines(_ dump: String) -> [String] {
        ((try? String(contentsOfFile: dump, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func json(_ path: String, _ ok: ([String: Any]) -> Bool) -> [String: Any]? {
        for _ in 0..<240 {
            if let data = FileManager.default.contents(atPath: path), let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any], ok(row) { return row }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return nil
    }

    func testMarginAgainstWords() throws {
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"], !store.contains("/Library/Application Support/Words of Life") else { throw XCTSkip("WOL_QA_STORE must be a copy") }
        var book = "James", chapter = 2
        if let place = env["WOL_MARGIN_PLACE"], let space = place.lastIndex(of: " "), let number = Int(place[place.index(after: space)...]) {
            book = String(place[..<space]); chapter = number
        }
        let dump = store + "/speed.log", targets = store + "/margin-targets.json", writing = store + "/margin-writing.json"
        for path in [dump, targets, writing] { try? FileManager.default.removeItem(atPath: path) }
        let app = XCUIApplication()
        for (key, value) in ["WOL_STORE_DIR": store, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_SPEED_DUMP": dump,
                             "WOL_TIMING_DIR": store + "/timing", "WOL_FINGER_IS_PENCIL": "1", "WOL_READER_TARGETS": targets,
                             "WOL_PAGE_WRITING_DUMP": writing, "WOL_DEMO": "wait"] {
            app.launchEnvironment[key] = value
        }
        if let felt = env["WOL_SPEED_FELT"] { app.launchEnvironment["WOL_SPEED_FELT"] = felt }
        let alone = #"{"active":"tile-a","lastReading":"tile-a","root":{"tile":{"id":"tile-a","front":"bible","tabs":["bible"],"recent":["bible"]}}}"#
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-columnBroughtIntoTiles", "YES",
                               "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple",
                               "-location", hex(#"{"book":"\#(book)","chapter":\#(chapter)}"#), "-readingTabs.tiles", hex(alone)]
        app.launch()
        let sermon = app.buttons["sermonButton"]
        XCTAssertTrue(sermon.waitForExistence(timeout: 90), "no Sermon button")
        Thread.sleep(forTimeInterval: 12)
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])

        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        func stroke(_ x: Double, _ y: Double) {
            screen.withOffset(CGVector(dx: x, dy: y)).press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: x + 26, dy: y + 5)))
        }
        func report(_ name: String, from: TimeInterval, to: TimeInterval, strokes: Int) {
            let all = lines(dump)
            var stalls: [Double] = [], work: [String: Double] = [:], bodies = 0
            for line in all {
                let parts = line.split(separator: " ")
                if parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to { stalls.append(b - a) }
                if parts.count == 4, parts[0] == "work", let seconds = Double(parts[2]), let at = Double(parts[3]), at >= from, at <= to + 0.5 { work[String(parts[1]), default: 0] += seconds }
                if parts.count == 2, parts[0] == "body", let at = Double(parts[1]), at >= from, at <= to { bodies += 1 }
            }
            let spans = work.sorted { $0.value > $1.value }.prefix(10).map { "\($0.key) \(String(format: "%.3f", $0.value))" }.joined(separator: ", ")
            let sorted = stalls.sorted(by: >).prefix(14).map { String(format: "%.3f", $0) }.joined(separator: " ")
            print(String(format: "MARGIN %@: %d strokes, %d stalls, %.3f s stalled (%.3f a stroke), longest %.3f; box bodies %d", name, strokes, stalls.count,
                         stalls.reduce(0, +), stalls.reduce(0, +) / Double(max(1, strokes)), stalls.max() ?? 0, bodies))
            print("MARGIN \(name) stalls: \(sorted)")
            print("MARGIN \(name) spans: \(spans)")
        }
        func write(_ name: String, strokes: Int = 12, _ at: (Int) -> (Double, Double)) {
            FileManager.default.createFile(atPath: store + "/phase-" + name.replacingOccurrences(of: " ", with: "-"), contents: nil)
            Thread.sleep(forTimeInterval: 3)
            let from = ProcessInfo.processInfo.systemUptime
            for i in 0..<strokes { let (x, y) = at(i); stroke(x, y); Thread.sleep(forTimeInterval: 0.35) }
            Thread.sleep(forTimeInterval: 3)
            report(name, from: from, to: ProcessInfo.processInfo.systemUptime, strokes: strokes)
        }
        func places() throws -> (verse: [Double], lane: [Double]) {
            let verse = try XCTUnwrap(json(targets) { $0["verse-1"] != nil }?["verse-1"] as? [Double], "verse 1 isn't placed")
            let page = try XCTUnwrap(json(writing) { ($0["lane"] as? Bool) == true && $0["laneFrame"] != nil }, "no margin beside the Bible")
            return (verse, try XCTUnwrap(page["laneFrame"] as? [Double]))
        }

        var at = try places()
        print("MARGIN places alone: verse \(at.verse) lane \(at.lane)")
        stroke(at.verse[0] + 60, at.verse[1]) // the first touch after launch can be dropped
        Thread.sleep(forTimeInterval: 2)
        write("alone words") { i in (at.verse[0] + 60 + Double(i % 6) * 60, at.verse[1] + Double(i / 6) * 4) }
        // A new section's first strokes, then more into it.
        write("alone margin new") { i in (at.lane[0] + 16 + Double(i % 4) * 30, at.verse[1] + 60 + Double(i / 4) * 32) }
        write("alone margin more") { i in (at.lane[0] + 16 + Double(i % 4) * 30, at.verse[1] + 60 + Double(i / 4) * 32 + 6) }
        write("alone words again") { i in (at.verse[0] + 60 + Double(i % 6) * 60, at.verse[1] + 8 + Double(i / 6) * 4) }

        // The drawing box beside the Bible (a sermon's page: what the Sermon button opens).
        // The page lays itself out again beside the box and writes its places afresh.
        let alonePlaces = at
        sermon.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 60), "the box didn't open")
        Thread.sleep(forTimeInterval: 10)
        if let moved = try? places(), moved.lane != alonePlaces.lane || moved.verse != alonePlaces.verse {
            at = moved
            print("MARGIN places beside the box: verse \(at.verse) lane \(at.lane)")
            write("box words") { i in (at.verse[0] + 40 + Double(i % 6) * 30, at.verse[1] + 12 + Double(i / 6) * 4) }
            write("box margin") { i in (at.lane[0] + 16 + Double(i % 4) * 30, at.verse[1] + 60 + Double(i / 4) * 32 + 12) }
        } else {
            print("MARGIN beside the box: no margin shows there (or the page wasn't placed again)")
        }
        let kept = json(writing) { (($0["sections"] as? [[String: Any]])?.reduce(0) { $0 + ($1["strokes"] as? Int ?? 0) } ?? 0) >= 12 }
        print("MARGIN sections kept: \(((kept?["sections"] as? [[String: Any]]) ?? []).map { $0["strokes"] as? Int ?? 0 })")
        app.terminate()
    }

    /// Add to note with the leaf written in last open on its last page (the author, 2026-12-05: "it just took such a
    /// long time to add to note this section in James"). Prints `ADDNOTE …` lines: the stalls and the named work
    /// between the marks the debug steps leave around it. `phase-add` is made 5 s before it, for a profiler.
    func testAddToNoteOnAFullPage() throws {
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"], !store.contains("/Library/Application Support/Words of Life") else { throw XCTSkip("WOL_QA_STORE must be a copy") }
        var book = "James", chapter = 2
        if let place = env["WOL_MARGIN_PLACE"], let space = place.lastIndex(of: " "), let number = Int(place[place.index(after: space)...]) {
            book = String(place[..<space]); chapter = number
        }
        let dump = store + "/speed.log"
        try? FileManager.default.removeItem(atPath: dump)
        let app = XCUIApplication()
        for (key, value) in ["WOL_STORE_DIR": store, "WOL_LOCAL_ONLY": "1", "WOL_REFERENCE_SYNC": "0", "WOL_SPEED_DUMP": dump,
                             "WOL_TIMING_DIR": store + "/timing",
                             "WOL_DEMO": "wait,open-last-leaf,pause=20,select=14-17,mark=before-add,pause=5,add-to-note,pause=14,mark=after-add,select=18-19,mark=before-second,pause=1,add-to-note,pause=10,mark=after-second"] {
            app.launchEnvironment[key] = value
        }
        let alone = #"{"active":"tile-a","lastReading":"tile-a","root":{"tile":{"id":"tile-a","front":"bible","tabs":["bible"],"recent":["bible"]}}}"#
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-columnBroughtIntoTiles", "YES",
                               "-location", hex(#"{"book":"\#(book)","chapter":\#(chapter)}"#), "-readingTabs.tiles", hex(alone)]
        app.launch()
        func mark(_ name: String, timeout: Int) -> Double? {
            for _ in 0..<(timeout * 4) {
                for line in lines(dump) { let p = line.split(separator: " "); if p.count == 3, p[0] == "mark", p[1] == name { return Double(p[2]) } }
                Thread.sleep(forTimeInterval: 0.25)
            }
            return nil
        }
        let before = try XCTUnwrap(mark("before-add", timeout: 240), "the page never opened")
        FileManager.default.createFile(atPath: store + "/phase-add", contents: nil)
        print("ADDNOTE the box is open: \(app.buttons["saveAndClose"].exists)")
        let after = try XCTUnwrap(mark("after-add", timeout: 120))
        let second = mark("before-second", timeout: 30) ?? after, end = mark("after-second", timeout: 120) ?? after
        func report(_ name: String, from: Double, to: Double) {
            var stalls: [Double] = [], work: [String: Double] = [:]
            for line in lines(dump) {
                let parts = line.split(separator: " ")
                if parts.count == 3, parts[0] == "stall", let a = Double(parts[1]), let b = Double(parts[2]), b >= from, a <= to { stalls.append(b - a) }
                if parts.count == 4, parts[0] == "work", let seconds = Double(parts[2]), let at = Double(parts[3]), at >= from, at <= to { work[String(parts[1]), default: 0] += seconds }
            }
            print(String(format: "ADDNOTE %@: %d stalls, %.3f s stalled, longest %.3f", name, stalls.count, stalls.reduce(0, +), stalls.max() ?? 0))
            print("ADDNOTE \(name) stalls: " + stalls.sorted(by: >).prefix(12).map { String(format: "%.3f", $0) }.joined(separator: " "))
            print("ADDNOTE \(name) spans: " + work.sorted { $0.value > $1.value }.prefix(12).map { "\($0.key) \(String(format: "%.3f", $0.value))" }.joined(separator: ", "))
        }
        report("first", from: before, to: after)
        report("second", from: second, to: end)
        app.terminate()
    }
}
