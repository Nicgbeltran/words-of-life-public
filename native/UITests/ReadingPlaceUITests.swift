import XCTest

/// The verse at the top stays at the top when text above it grows (lane ni-fixes, W1-77). The iPad
/// tour turned on KJV under each verse at 21:15 and the page jumped to 21:7: the reader kept
/// its pixel offset while a line went in under every verse above. Now the reader holds the verse at
/// the top through the change, and the writing on the page keeps its geometry (it re-lays out with
/// the text; nothing stored moves). Run on a fresh copy of the QA store with the reference files
/// (KJV is in library.sqlite3); `seed-page` writes rooms and margin sections on Romans 8, and the
/// page writing layer's dump (WOL_PAGE_WRITING_DUMP) says where each verse's top is on the screen
/// and where each piece's ink is, in ems of what's stored.
final class ReadingPlaceUITests: XCTestCase {
    private var app: XCUIApplication!
    private var dump: URL!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        guard let store = env["WOL_QA_STORE"] else {
            throw XCTSkip("Set TEST_RUNNER_WOL_QA_STORE to a scratch store folder (with Scripture imported) and the reference files")
        }
        XCUIDevice.shared.turnToPortrait()
        dump = URL(fileURLWithPath: store).appending(path: "reading-place.json")
        try? FileManager.default.removeItem(at: dump)
        app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        if let reference = env["WOL_REFERENCE_DIR"] { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        app.launchEnvironment["WOL_PAGE_WRITING_DUMP"] = dump.path
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        // The page made a well-used one, then verse 15 brought to the top as Back does.
        app.launchEnvironment["WOL_DEMO"] = "seed-page,wait,topline=15"
        for (key, value) in ["WOL_TYPEFACE": "charter", "WOL_SPACING": "book", "WOL_MEASURE": "book", "WOL_APPEARANCE": "white"] {
            app.launchEnvironment[key] = value
        }
        app.launchArguments += ["-fontSize", "20", "-besideOpen", "NO", "-unsavedNote:" + store, ""]
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func latest() -> [String: Any] {
        guard let data = try? Data(contentsOf: dump), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }

    private func verses(_ json: [String: Any]) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for (k, v) in json["verses"] as? [String: Double] ?? [:] { if let n = Int(k) { out[n] = v } }
        return out
    }

    /// Each piece of writing's stored ink, by its ID: where it starts across and how wide, in ems.
    private func ink(_ json: [String: Any]) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        for key in ["rooms", "sections"] {
            for row in json[key] as? [[String: Any]] ?? [] {
                guard let uid = row["uid"] as? String else { continue }
                out[uid] = [row["inkMinX"] as? Double ?? -1, row["inkWidth"] as? Double ?? -1, Double(row["strokes"] as? Int ?? -1)]
            }
        }
        return out
    }

    /// The dump once `test` holds of it, or nil after `timeout` seconds.
    private func state(_ what: String, timeout: TimeInterval = 20, _ test: ([String: Any]) -> Bool) -> [String: Any]? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            let json = latest()
            if test(json) { return json }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        } while Date() < end
        shot("not seen: \(what)")
        XCTFail("not seen: \(what): \(latest()["verses"] ?? "no dump")")
        return nil
    }

    /// The Bible menu open at its Under each verse submenu (below the Bibles on the page: the menu
    /// scrolls to it).
    private func openUnder(_ chip: XCUIElement) {
        chip.tap()
        let under = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Under each verse'")).firstMatch
        if !app.buttons["NASB95 · your study text"].waitForExistence(timeout: 4) { chip.tap() }
        for _ in 0..<6 where !(under.exists && under.isHittable) {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(under.waitForExistence(timeout: 6), "Under each verse in the Bible menu")
        under.tap()
    }

    func testUnderEachVerseKeepsTheVerseAtTheTopAndTheInkAsWritten() throws {
        // The writing on the page is laid out only where the page has room for it (never on the
        // iPhone, main included): there the verse at the top is checked alone, the ink skipped.
        let checksInk = UIDevice.current.userInterfaceIdiom != .phone
        app.launch()
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].waitForExistence(timeout: 60), "the reader")
        let height = Double(app.windows.firstMatch.frame.height)
        // Settled with verse 15 at the top and the seeded writing laid out.
        guard var before = state("verse 15 at the top", { json in
            guard let top = self.verses(json)[15] else { return false }
            return top > 0 && top < height / 3 && (!checksInk || self.ink(json).count >= 6)
        }) else { return }
        sleep(2)
        before = latest()
        let top = try XCTUnwrap(verses(before)[15])
        let gap = try XCTUnwrap(verses(before)[16]) - top
        shot("verse 15 at the top")

        // Under each verse: KJV, from the Bible chip at the page's head.
        let chip = app.buttons["bibleMenu"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the Bible chip")
        openUnder(chip)
        // The submenu's KJV (the menu's own list of Bibles on the page has one too, first).
        let kjv = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'KJV ·'"))
        XCTAssertTrue(kjv.firstMatch.waitForExistence(timeout: 6), "KJV under each verse (the reference files)")
        sleep(1)
        kjv.allElementsBoundByIndex.last?.tap()

        // The KJV line in under each verse (the gap from 15 to 16 grows), and verse 15 where it was.
        guard let after = state("KJV under the verses", { json in
            guard let a = self.verses(json)[15], let b = self.verses(json)[16] else { return false }
            return b - a > gap + 20
        }) else { return }
        sleep(2)
        let now = latest()
        shot("KJV under each verse: verse 15 still at the top")
        XCTAssertEqual(try XCTUnwrap(verses(now)[15]), top, accuracy: 6,
                       "the verse at the top stays there (was \(top), now \(verses(now)[15] ?? -1); before the fix the page jumped)")
        // The writing on the page keeps its geometry: every piece's stored ink as it was.
        if checksInk {
            XCTAssertEqual(ink(after), ink(before), "the ink's bounds, in ems, as written")
            XCTAssertEqual(ink(now), ink(before))
        }
        XCTAssertTrue(app.buttons["Romans 8. Go to a passage"].isHittable, "the reader still answers")

        // And back to nothing under the verses: verse 15 again where it was.
        openUnder(chip)
        let nothing = app.buttons["Nothing under the verses"].firstMatch
        XCTAssertTrue(nothing.waitForExistence(timeout: 6))
        nothing.tap()
        _ = state("nothing under the verses", { json in
            guard let a = self.verses(json)[15], let b = self.verses(json)[16] else { return false }
            return abs((b - a) - gap) < 4
        })
        sleep(2)
        XCTAssertEqual(try XCTUnwrap(verses(latest())[15]), top, accuracy: 6, "back again: verse 15 at the top")
        if checksInk { XCTAssertEqual(ink(latest()), ink(before)) }
    }
    /// After a Go to, Under each verse keeps the verse gone to near the top (the iPhone re-tour,
    /// 2026-10-28: John 3:16 gone to, KJV turned on, and the page went back to 3:6). Run as the
    /// iPhone reads: its own size and look, no writing on the page (the dump still says where each
    /// verse is). The far jump laid out new lines, the text grew, and UITextView put back its old
    /// offset; this harness doesn't bring that about (it passes on the old code too, so the fix was
    /// shown failing first by hand on a fresh study, decision 141), and it guards the steps.
    /// The iPhone only: on the iPad another chapter view kept behind a tile writes the same dump.
    func testUnderEachVerseHoldsTheVerseGoneTo() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("the iPhone's page (the iPad's dump is written by more than one chapter view)") }
        app.launchEnvironment["WOL_DEMO_PLACE"] = "John 3"
        app.launchEnvironment["WOL_DEMO"] = "wait"
        if let i = app.launchArguments.firstIndex(of: "-fontSize") { app.launchArguments.removeSubrange(i...(i + 1)) }
        for key in ["WOL_TYPEFACE", "WOL_SPACING", "WOL_MEASURE", "WOL_APPEARANCE"] { app.launchEnvironment[key] = nil }
        app.launch()
        let head = app.buttons["John 3. Go to a passage"]
        XCTAssertTrue(head.waitForExistence(timeout: 60), "the reader")
        guard state("the page laid out", { !self.verses($0).isEmpty }) != nil else { return }
        head.tap()
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Type a reference'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6), "the passage picker")
        field.tap()
        field.typeText("jn 3:16")
        app.buttons["Go"].firstMatch.tap()
        let height = Double(app.windows.firstMatch.frame.height)
        guard state("verse 16 near the top", { json in
            guard let top = self.verses(json)[16] else { return false }
            return top > 0 && top < height / 2
        }) != nil else { return }
        sleep(2)
        let top = try XCTUnwrap(verses(latest())[16])
        let gap = try XCTUnwrap(verses(latest())[17]) - top
        shot("John 3:16 gone to")

        let chip = app.buttons["bibleMenu"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the Bible chip")
        openUnder(chip)
        let kjv = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'KJV ·'"))
        XCTAssertTrue(kjv.firstMatch.waitForExistence(timeout: 6), "KJV under each verse (the reference files)")
        sleep(1)
        kjv.allElementsBoundByIndex.last?.tap()
        // The KJV line in (the gap from 16 to 17 grows); verse 16 at most a few KJV lines lower (the
        // verse held is the one at the top edge, above it), never a screen away.
        _ = state("KJV under the verses", { json in
            guard let a = self.verses(json)[16], let b = self.verses(json)[17] else { return false }
            return b - a > gap + 20
        })
        sleep(2)
        shot("KJV under each verse: verse 16 still near the top")
        let now = try XCTUnwrap(verses(latest())[16], "verse 16 laid out: \(latest()["verses"] ?? "no dump")")
        XCTAssertGreaterThan(now, top - 6, "verse 16 doesn't go up (was \(top), now \(now))")
        XCTAssertLessThan(now, top + 200, "verse 16 stays near the top (was \(top), now \(now); before the fix the page went back to verse 6)")
        XCTAssertTrue(head.isHittable, "the reader still answers")

        // Nothing under the verses again: the setting outlives the launch, and the next test starts
        // from none (left on, Romans 8 opened with KJV already under it).
        openUnder(chip)
        let nothing = app.buttons["Nothing under the verses"].firstMatch
        XCTAssertTrue(nothing.waitForExistence(timeout: 6))
        nothing.tap()
        sleep(1)
    }
}
