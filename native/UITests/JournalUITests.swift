import SQLite3
import XCTest

/// The journal: a page for every day (lane journal, docs/lanes/journal.md › Proof; the author, 2026-12-02:
/// "a new journal entry comes every single day … an empty whiteboard (like a sermon page)"). A journal day
/// is opened in the sermon's drawing box and is never a sermon: these go through the app as he does, on the
/// iPad in both orientations and, run on an iPhone simulator, by its Today tab and its Browse row.
///
/// In the optimized build with the iPad's stack and the debug hooks (the gate's hooks build), on a scratch
/// study (`TEST_RUNNER_WOL_QA_STORE`), never the real one. The class's tests share that study: each counts
/// from what it found, tells its ink by where it is on the page, and the tests that take a day to the Trash
/// or write far down a page use a past day of their own, so today's page stays as the others expect it. A
/// page saves a moment after the writing pauses, so a save is awaited in the study's own file.
final class JournalUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUpWithError() throws {
        guard ReleaseGate.isOn("WOL_JOURNAL") else { throw ReleaseGate.skip("Set TEST_RUNNER_WOL_JOURNAL=1") }
        try ReleaseGate.requireIPadStack()
        continueAfterFailure = false
        letKeyboardPromptPass()
    }

    override func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    override class func tearDown() {
        XCUIDevice.shared.turnToPortrait()
        super.tearDown()
    }

    /// Turned as a test wants it; upright only when it isn't (Orientation.swift says why).
    private func turned(_ orientation: UIDeviceOrientation) {
        if orientation == .portrait { XCUIDevice.shared.turnToPortrait() } else { XCUIDevice.shared.orientation = orientation }
    }

    // MARK: The day, as the app names it

    /// The journal's day `back` days ago ("2026-12-02"): the device's calendar day of three hours ago, as
    /// `JournalDays.today` (the day turns at 3 a.m.). The runner is on the app's simulator: the same clock.
    private static func day(back: Int = 0) -> String {
        let calendar = Calendar.current
        let turned = calendar.startOfDay(for: Date().addingTimeInterval(-3 * 3600))
        let date = calendar.date(byAdding: .day, value: -back, to: turned) ?? turned
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func uid(_ day: String) -> String { "journal-" + day }

    // MARK: Launching

    /// A scratch study by WOL_STORE_DIR, the box's state in WOL_DRAWING_DUMP: as `SermonBoxJourney.launch`,
    /// with the box's debug steps when a test asks for them (`scroll=<y>`).
    /// `reference`: a scratch folder for the reference files (WOL_REFERENCE_DIR), for the FASTER stages' file.
    /// `pencilOnly`: as after Apple Pencil has touched the box (WOL_PENCIL_ONLY), so a tap is a finger's that doesn't write.
    private func launch(drawingOpen: String? = nil, reference: String? = nil, pencilOnly: Bool = false) throws -> (XCUIApplication, URL, String) {
        guard let store = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        // These tests write. Run by hand with the real folder, nothing else would stop them.
        guard !store.contains("/Library/Application Support/Words of Life") else { throw ReleaseGate.skip("WOL_QA_STORE is the real study, not a copy") }
        let dump = URL(fileURLWithPath: store).appendingPathComponent("journal-box-dump.json")
        try? FileManager.default.removeItem(at: dump)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store)) ?? [] where name.hasPrefix("DrawingInProgress") {
            try? FileManager.default.removeItem(atPath: store + "/" + name)
        }
        let app = XCUIApplication()
        app.launchEnvironment["WOL_STORE_DIR"] = store
        app.launchEnvironment["WOL_REFERENCE_SYNC"] = "0"
        app.launchEnvironment["WOL_DEMO_PLACE"] = "Romans 8"
        app.launchEnvironment["WOL_DRAWING_DUMP"] = dump.path
        if let drawingOpen { app.launchEnvironment["WOL_DRAWING_OPEN"] = drawingOpen }
        if let reference { app.launchEnvironment["WOL_REFERENCE_DIR"] = reference }
        if pencilOnly { app.launchEnvironment["WOL_PENCIL_ONLY"] = "1" }
        app.launchArguments = ["-unsavedNote:" + store, "", "-besideOpen", "NO", "-drawingTypedWordsOpen", "NO", "-drawingSermonTools", "simple"]
        app.launch()
        // The app answers, and the simulator's dropped first key goes on nothing that matters.
        let up = isPad ? app.buttons["tabs.sidebar"].firstMatch : app.buttons["phone.tab.today"]
        XCTAssertTrue(up.waitForExistence(timeout: 120), "the app didn't come up")
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        return (app, dump, store)
    }

    // MARK: Getting about

    /// A row of the iPad's sidebar, on screen: the sidebar shown when it isn't, its list scrolled to the row.
    /// True in `showed` when this showed the sidebar, so the test can put it away again.
    private func sidebarRow(_ app: XCUIApplication, _ id: String, showed: inout Bool) -> XCUIElement {
        let row = app.buttons[id].firstMatch
        if !(app.sidebarList.waitForExistence(timeout: 2) && app.sidebarShows) {
            let show = app.buttons["tabs.sidebar"].firstMatch
            XCTAssertTrue(show.waitForExistence(timeout: 30), "no sidebar button")
            show.tap()
            // The first touch after launch can be dropped.
            if !app.sidebarList.waitForExistence(timeout: 5) { show.tap() }
            XCTAssertTrue(app.sidebarList.waitForExistence(timeout: 10), "the sidebar didn't show")
            showed = true
        }
        app.scrollSidebar(to: row)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no \(id) in the sidebar")
        return row
    }

    /// The sidebar put away again, when a test showed it: a later class finds the window as it was.
    private func putSidebarAway(_ app: XCUIApplication, showed: Bool) {
        guard isPad, showed, app.sidebarShows else { return }
        let hide = app.buttons["tabs.sidebar"].firstMatch
        if hide.exists, hide.isHittable { hide.tap() }
    }

    /// A row of the iPhone's Browse, scrolled to.
    private func browseRow(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let browse = app.buttons["phone.tab.browse"]
        XCTAssertTrue(browse.waitForExistence(timeout: 30), "no Browse tab")
        browse.tap()
        let row = app.buttons[id].firstMatch
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no \(id) in Browse")
        return row
    }

    /// Today in front: its sidebar row on the iPad, its tab on the iPhone.
    private func showToday(_ app: XCUIApplication, showed: inout Bool) {
        if isPad {
            sidebarRow(app, "today.sidebar", showed: &showed).tap()
        } else {
            let tab = app.buttons["phone.tab.today"]
            XCTAssertTrue(tab.waitForExistence(timeout: 30), "no Today tab")
            tab.tap()
        }
    }

    /// The Journal page in front: its sidebar row on the iPad, Browse's row on the iPhone.
    private func showJournal(_ app: XCUIApplication, showed: inout Bool) {
        if app.buttons["journal.writeToday"].exists, app.buttons["journal.writeToday"].isHittable { return }
        if isPad { sidebarRow(app, "journal.sidebar", showed: &showed).tap() } else { browseRow(app, "journal.sidebar").tap() }
        XCTAssertTrue(app.buttons["journal.writeToday"].waitForExistence(timeout: 20), "the Journal page didn't open")
    }

    /// Today's line on Today (`today.journal`), tapped: today's journal day in the box.
    private func openTodayFromItsLine(_ app: XCUIApplication, showed: inout Bool) -> XCUIElement {
        showToday(app, showed: &showed)
        let line = app.buttons["today.journal"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 30), "Today has no journal line")
        line.tap()
        let done = app.buttons["saveAndClose"]
        if !done.waitForExistence(timeout: 8), line.exists, line.isHittable { line.tap() }  // a dropped first touch
        XCTAssertTrue(done.waitForExistence(timeout: 20), "Today's line didn't open the box")
        return line
    }

    /// A day's page opened from the Journal page: its row or its square (they share an identifier).
    private func openFromJournalPage(_ app: XCUIApplication, _ day: String, showed: inout Bool) {
        showJournal(app, showed: &showed)
        let entry = app.buttons.matching(identifier: "journal.day." + day).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 15), "the Journal page doesn't show \(day)")
        entry.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 20), "the day's page didn't open from the Journal page")
    }

    /// The box's head on a journal day; a sermon's is `sermonWritingContext`.
    private func journalHead(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["journalWritingContext"].firstMatch
    }

    /// A journal day's tab on the iPad: the sermon box's tab, on a day's record.
    private func journalTab(_ app: XCUIApplication, _ day: String? = nil) -> XCUIElement {
        let start = "tab.page:sermon-scroll/journal-" + (day ?? "")
        return app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", start)).firstMatch
    }

    /// Done: the box closes, and on the iPad the day's tab with it.
    private func done(_ app: XCUIApplication, _ day: String) {
        let done = app.buttons["saveAndClose"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "no Done")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 20), "Done didn't close the box")
        if isPad { XCTAssertTrue(journalTab(app, day).waitForNonExistence(timeout: 10), "Done didn't close the day's tab") }
    }

    // MARK: The box's page, as its dump says

    /// The dump of a box other than `old` (its request's id), once it has one: a page reopened is a new box.
    @discardableResult
    private func box(_ dump: URL, after old: String? = nil, _ what: String = "the box's page") -> [String: Any] {
        var found: [String: Any] = [:]
        SermonBoxJourney.wait(what, timeout: 30) {
            found = SermonBoxJourney.json(dump)
            guard let request = found["request"] as? String, !request.isEmpty, request != old else { return false }
            return found["strokes"] is [Any]
        }
        return found
    }

    private func request(_ dump: URL) -> String { SermonBoxJourney.json(dump)["request"] as? String ?? "" }

    /// Each stroke's bounds on the page [minX, minY, maxX, maxY] in the format's units, in the page's order.
    private func strokeBounds(_ dump: URL) -> [[Double]] {
        (SermonBoxJourney.json(dump)["strokes"] as? [[String: Any]] ?? []).compactMap { stroke in
            guard let points = stroke["points"] as? [[Double]] else { return nil }
            let xs = points.compactMap(\.first), ys = points.compactMap { $0.count > 1 ? $0[1] : nil }
            guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return nil }
            return [left, top, right, bottom]
        }
    }

    /// The part of the page in view [x, y, width, height], in the format's units.
    private func visible(_ dump: URL) -> [Double] { SermonBoxJourney.json(dump)["visible"] as? [Double] ?? [] }

    private func assertSame(_ now: [[Double]], _ before: [[Double]], _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(now.count, before.count, "\(what): \(now.count) strokes, were \(before.count)", file: file, line: line)
        for (a, b) in zip(now, before) { SermonBoxJourney.assertSameInk(a, b, file: file, line: line) }
    }

    /// One finger's stroke `down` points below the passage field; waits for it on the page and returns
    /// where it is. Its width says it is the stroke and not a dot.
    private func write(_ app: XCUIApplication, _ dump: URL, down: CGFloat, file: StaticString = #filePath, line: UInt = #line) -> [Double] {
        let had = strokeBounds(dump).count
        SermonBoxJourney.write(app, down: down)
        SermonBoxJourney.wait("the stroke on the page") { self.strokeBounds(dump).count == had + 1 }
        let made = strokeBounds(dump).last ?? []
        XCTAssertEqual(made.count, 4, "the stroke's bounds", file: file, line: line)
        if made.count == 4 { XCTAssertGreaterThan(made[2] - made[0], 100, "the stroke lost its width: \(made)", file: file, line: line) }
        return made
    }

    // MARK: The study's own file (read-only): a save is only a save when it's there

    private static func rows(_ store: String, _ sql: String) -> [[String]] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2((store as NSString).appendingPathComponent("Study.store"), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 2000)
        var row: OpaquePointer?
        defer { sqlite3_finalize(row) }
        guard sqlite3_prepare_v2(db, sql, -1, &row, nil) == SQLITE_OK else { return [] }
        var out: [[String]] = []
        while sqlite3_step(row) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(row)).map { column in sqlite3_column_text(row, column).map { String(cString: $0) } ?? "" })
        }
        return out
    }

    /// A journal day's pieces on its leaf, by page: the printed section's and the writing's.
    private static func pieces(_ store: String, day: String) -> [(session: String, page: String)] {
        SermonBoxJourney.sermonLeafPieces(store).filter { $0.session == uid(day) }
    }

    /// The printed SWORD section's pieces of a day: one, however often its page is saved.
    private static func sections(_ store: String, day: String) -> Int {
        rows(store, "SELECT ZUID FROM ZWRITINGPIECE WHERE ZSESSIONUID = '\(uid(day))' AND ZUID LIKE 'journal-section/%'").count
    }

    /// The sermon records that aren't journal days, and the journal days in the Trash.
    private static func sermons(_ store: String) -> [String] {
        rows(store, "SELECT ZUID FROM ZSERMONSESSION").compactMap(\.first).filter { !$0.hasPrefix("journal-") }
    }

    private static func inTrash(_ store: String, day: String) -> Bool {
        !rows(store, "SELECT ZUID FROM ZSERMONSESSION WHERE ZUID = '\(uid(day))' AND ZDELETEDAT IS NOT NULL").isEmpty
    }

    // MARK: Today's line opens today's page

    /// Today's line opens today's journal day in the sermon's box: the head is a journal day's (never a
    /// sermon's), the tab is named for the day, Done stands alone, and the first screen shows the SWORD
    /// section's Scripture heading over an open page. The iPad in both orientations; the iPhone upright.
    func testTodaysLineOpensTodaysPageWithItsSwordSection() throws {
        let today = Self.day()
        let turns: [UIDeviceOrientation] = isPad ? [.landscapeLeft, .portrait] : [.portrait]
        for turn in turns {
            turned(turn)
            let name = turn.isLandscape ? "turned" : "upright"
            let (app, dump, store) = try launch()
            var showed = false
            defer { putSidebarAway(app, showed: showed); app.terminate() }
            let had = Self.pieces(store, day: today).count
            _ = openTodayFromItsLine(app, showed: &showed)

            let head = journalHead(app)
            XCTAssertTrue(head.waitForExistence(timeout: 10), "the box's head isn't a journal day's, " + name)
            XCTAssertTrue(head.label.hasPrefix("Writing in the journal, "), "the head reads “\(head.label)”, " + name)
            XCTAssertFalse(app.buttons["sermonWritingContext"].exists, "a journal day's box has a sermon's head, " + name)
            XCTAssertFalse(app.descendants(matching: .any)["sermonStart"].exists, "a journal day asks for a speaker and a title, " + name)
            XCTAssertFalse(app.buttons["doneMenu"].exists, "a journal day's Done offers End sermon, " + name)
            XCTAssertFalse(app.buttons["sermonAddMain"].exists, "a journal day asks for a main passage, " + name)
            XCTAssertTrue(app.textFields["sermonGoTo"].waitForExistence(timeout: 10), "no Go to & cite on a journal day, " + name)
            XCTAssertTrue(app.buttons["saveAndClose"].isHittable, "Done, " + name)
            if isPad {
                let tab = journalTab(app, today)
                XCTAssertTrue(tab.waitForExistence(timeout: 10), "today's page has no tab of its own, " + name)
                XCTAssertTrue(tab.label.contains("Journal, "), "the tab is named “\(tab.label)”, " + name)
                XCTAssertTrue(app.buttons["tab.bible"].exists, "the Bible's tab is still there beside it, " + name)
            }

            // The page: 1900 wide, the five headings printed 600 apart, Scripture on the first screen.
            let page = box(dump)
            let texts = page["texts"] as? [[String: Any]] ?? []
            let headings = ["Scripture", "Wait", "Observe", "Request", "Dedicate"]
            let tops = headings.map { word in (texts.first { $0["text"] as? String == word }?["y"] as? Double) ?? -1 }
            XCTAssertFalse(tops.contains(-1), "the SWORD headings on the page are \(texts.compactMap { $0["text"] as? String }), " + name)
            for (above, below) in zip(tops, tops.dropFirst()) { XCTAssertEqual(below - above, 600, accuracy: 1, "a heading every 600 units, " + name) }
            XCTAssertEqual(page["width"] as? Int, 1900, "the page's width, " + name)
            XCTAssertGreaterThanOrEqual(page["height"] as? Int ?? 0, 6000, "the page starts twice a sermon's, " + name)
            XCTAssertEqual(page["paper"] as? String, "plain", name)
            var view: [Double] = []
            SermonBoxJourney.wait("the part of the page in view") { view = self.visible(dump); return view.count == 4 && view[2] > 0 && view[3] > 0 }
            XCTAssertTrue(view[1] <= tops[0] && tops[0] < view[1] + view[3], "Scripture (at \(tops[0])) isn't on the first screen (\(view)), " + name)

            // Opened and looked at: nothing of the day is kept (its first writing begins it).
            done(app, today)
            XCTAssertEqual(Self.pieces(store, day: today).count, had, "a page only looked at was saved, " + name)
        }
    }

    // MARK: The FASTER stages' dropdowns

    /// The author, 2026-12-05: "do B redesign with a dropdown to see the symptoms, so it can open up to see it".
    /// A stage the behaviours' file names has a dropdown beside it; a tap opens that stage's behaviours in a
    /// card over the page, and the page under it is as it was: nothing added, chosen or saved. The file here
    /// is made up and names two stages, so the other five have no dropdown.
    func testAStagesDropdownOpensItsBehavioursOverThePage() throws {
        guard let qa = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let today = Self.day()
        let reference = qa + "/faster-reference"
        try FileManager.default.createDirectory(atPath: reference, withIntermediateDirectories: true)
        let file = #"{"stages":[{"name":"Restoration","behaviours":["made-up one","made-up two","made-up three"]},"#
            + #"{"name":"Anxiety (A)","behaviours":["made-up four","made-up five","made-up six","made-up seven","made-up eight"]}]}"#
        try Data(file.utf8).write(to: URL(fileURLWithPath: reference + "/faster-scale.json"))
        turned(isPad ? .landscapeLeft : .portrait)
        // The check-in is under the SWORD section: its first stage a little down the screen.
        let (app, dump, store) = try launch(drawingOpen: "scroll=3200", reference: reference)
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: today).count
        _ = openTodayFromItsLine(app, showed: &showed)
        let before = box(dump)
        let printed = (before["texts"] as? [[String: Any]] ?? []).count
        // Today's page may hold the class's earlier ink (the tests share the study): counted from what was found.
        let inked = (before["strokes"] as? [Any] ?? []).count

        let anxiety = app.buttons["faster.stage.2"]
        XCTAssertTrue(anxiety.waitForExistence(timeout: 30), "no dropdown beside Anxiety (A)")
        XCTAssertTrue(app.buttons["faster.stage.0"].exists, "no dropdown beside Restoration")
        XCTAssertFalse(app.buttons["faster.stage.1"].exists, "a stage the file doesn't name has a dropdown")
        XCTAssertEqual(anxiety.label, "Anxiety (A), 5 behaviours")
        let card = app.descendants(matching: .any)["faster.card.2"].firstMatch
        anxiety.tap()
        if !card.waitForExistence(timeout: 8), anxiety.exists, anxiety.isHittable { anxiety.tap() }  // a dropped first touch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the dropdown didn't open the stage's behaviours")
        for behaviour in ["made-up four", "made-up eight"] {
            XCTAssertTrue(app.staticTexts[behaviour].waitForExistence(timeout: 5), "“\(behaviour)” isn't in the card")
        }
        XCTAssertFalse(app.staticTexts["made-up one"].exists, "another stage's behaviours are in the card")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "faster-dropdown-open"
        shot.lifetime = .keepAlways
        add(shot)

        // Closed by a tap off the card: the tap closes it and goes no further.
        SermonBoxJourney.dismissPopover(app)
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "the card stayed open")

        // The page is as it was: nothing printed, added or chosen, and no ink.
        let after = SermonBoxJourney.json(dump)
        XCTAssertEqual((after["texts"] as? [[String: Any]] ?? []).count, printed, "opening a dropdown changed the page's words")
        XCTAssertEqual((after["strokes"] as? [Any] ?? []).count, inked, "opening a dropdown left ink on the page")
        done(app, today)
        XCTAssertEqual(Self.pieces(store, day: today).count, had, "a page only looked at was saved")
    }

    /// The author, 2026-12-05: "build it as drawn, tap to add". A tap on a behaviour in a stage's list puts it on
    /// the page under that stage, a text box of his; the list stays open and ticks it, a second tap on it adds
    /// nothing, the next one tapped goes after it on its row, Undo takes the last off again, and the one left
    /// is saved with the day and is where it was when the day is opened again. The behaviours are made up,
    /// with a word of this run's so a page the class has used before still takes them. On a past day of its
    /// own (the Journal page's calendar opens it): what it leaves on the page is that day's latest writing,
    /// and on today's page the tests after it would open today scrolled down to it, not at its top.
    func testATapOnABehaviourPutsItOnThePageUnderItsStage() throws {
        guard let qa = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let day = Self.day(back: 4)
        let reference = qa + "/faster-reference"
        try FileManager.default.createDirectory(atPath: reference, withIntermediateDirectories: true)
        let run = String(UUID().uuidString.prefix(5)).lowercased()
        let one = "made-up \(run) one", two = "made-up \(run) two"
        let file = #"{"stages":[{"name":"Anxiety (A)","behaviours":[""# + one + #"",""# + two + #"","made-up three"]}]}"#
        try Data(file.utf8).write(to: URL(fileURLWithPath: reference + "/faster-scale.json"))
        turned(isPad ? .landscapeLeft : .portrait)
        let (app, dump, store) = try launch(drawingOpen: "scroll=3200", reference: reference)
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: day).count
        openFromJournalPage(app, day, showed: &showed)
        let before = box(dump)
        let printed = (before["texts"] as? [[String: Any]] ?? []).count
        func texts() -> [[String: Any]] { SermonBoxJourney.json(dump)["texts"] as? [[String: Any]] ?? [] }
        func placed(_ words: String) -> (x: Double, y: Double)? {
            texts().first { $0["text"] as? String == words }.flatMap { t in
                guard let x = t["x"] as? Double, let y = t["y"] as? Double else { return nil }
                return (x, y)
            }
        }

        let anxiety = app.buttons["faster.stage.2"]
        XCTAssertTrue(anxiety.waitForExistence(timeout: 30), "no dropdown beside Anxiety (A)")
        let card = app.descendants(matching: .any)["faster.card.2"].firstMatch
        anxiety.tap()
        if !card.waitForExistence(timeout: 8), anxiety.exists, anxiety.isHittable { anxiety.tap() }  // a dropped first touch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the dropdown didn't open the stage's behaviours")

        // The second behaviour, tapped: on the page, under Anxiety and above Speeding Up, where the stage's words begin.
        let second = app.buttons["faster.behaviour.2.1"]
        XCTAssertTrue(second.waitForExistence(timeout: 5), "the list's rows aren't buttons")
        second.tap()
        SermonBoxJourney.wait("the tapped behaviour on the page", timeout: 15) { placed(two) != nil }
        guard let stage = placed("Anxiety (A)"), let below = placed("Speeding Up (S)"), let first = placed(two) else {
            return XCTFail("the stage, the next stage or the tapped behaviour isn't on the page: \(texts().compactMap { $0["text"] as? String })")
        }
        XCTAssertEqual(texts().count, printed + 1)
        XCTAssertGreaterThan(first.y, stage.y, "it isn't under its stage")
        XCTAssertLessThan(first.y, below.y, "it is in the next stage's room")
        XCTAssertEqual(first.x, stage.x, accuracy: 1, "its words don't begin where the stage's do")

        // The list is still open and ticks it; a second tap on it adds nothing.
        XCTAssertTrue(card.exists, "the list closed on the tap")
        SermonBoxJourney.wait("the list ticking what was added", timeout: 10) { (second.value as? String) == "on the page" }
        second.tap()
        // The next one goes after it, on its row.
        let firstRow = app.buttons["faster.behaviour.2.0"]
        firstRow.tap()
        SermonBoxJourney.wait("the next behaviour on the page", timeout: 15) { placed(one) != nil }
        XCTAssertEqual(texts().count, printed + 2, "a tap on a ticked behaviour added it again")
        if let next = placed(one) {
            XCTAssertEqual(next.y, first.y, accuracy: 0.2, "the next isn't on the first's row")
            XCTAssertGreaterThan(next.x, first.x + 40, "the next isn't after the first")
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "faster-tap-to-add"
        shot.lifetime = .keepAlways
        add(shot)

        // Undo takes the last off again, as it does anything put on the page, and no more.
        SermonBoxJourney.dismissPopover(app)
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "the list stayed open")
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "no Undo in the box")
        undo.tap()
        SermonBoxJourney.wait("Undo taking the last one off", timeout: 10) { placed(one) == nil }
        XCTAssertEqual(placed(two)?.x, first.x, "Undo took both off, or moved the first")
        XCTAssertEqual(texts().count, printed + 1)

        // The one left is the day's writing: saved with the page, and where it was when the day is opened again.
        SermonBoxJourney.wait("the tapped behaviour in the study", timeout: 20) { Self.pieces(store, day: day).count > had }
        let opened = request(dump)
        done(app, day)
        openFromJournalPage(app, day, showed: &showed)
        box(dump, after: opened, "the page opened again")
        SermonBoxJourney.wait("the tapped behaviour back on the page", timeout: 15) { placed(two) != nil }
        if let back = placed(two) {
            XCTAssertEqual(back.x, first.x, accuracy: 0.11, "it moved across the page over a save")
            XCTAssertEqual(back.y, first.y, accuracy: 0.11, "it moved down the page over a save")
        }
        XCTAssertEqual(texts().count, printed + 1, "the page opened again with other words than it was saved with")
        XCTAssertNil(placed(one), "the one Undo took off came back")
        // And its list ticks it still.
        anxiety.tap()
        if !card.waitForExistence(timeout: 8), anxiety.exists, anxiety.isHittable { anxiety.tap() }
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the dropdown didn't open on the page opened again")
        SermonBoxJourney.wait("the list ticking what the day holds", timeout: 10) { (app.buttons["faster.behaviour.2.1"].value as? String) == "on the page" }
        SermonBoxJourney.dismissPopover(app)
        done(app, day)
    }

    /// Lane faster-stats: a behaviour tapped on a day's page is counted on FASTER Scale Statistics, which
    /// opens from its row on the Journal page; the day's row under Recent check-ins opens the day again.
    /// On a past day of its own, as the test above (other tests' days may hold behaviours too, so the
    /// figures are checked for this day, never as exact totals).
    func testTheStatisticsCountABehaviourTappedOnADay() throws {
        guard let qa = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let day = Self.day(back: 5)
        let reference = qa + "/faster-stats-reference"
        try FileManager.default.createDirectory(atPath: reference, withIntermediateDirectories: true)
        let run = String(UUID().uuidString.prefix(5)).lowercased()
        let one = "made-up \(run) counted", again = "made-up \(run) again"
        let file = #"{"stages":[{"name":"Anxiety (A)","behaviours":[""# + one + #"",""# + again + #""]}]}"#
        try Data(file.utf8).write(to: URL(fileURLWithPath: reference + "/faster-scale.json"))
        turned(isPad ? .landscapeLeft : .portrait)
        let (app, dump, store) = try launch(drawingOpen: "scroll=3200", reference: reference)
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: day).count
        openFromJournalPage(app, day, showed: &showed)
        box(dump)
        func onPage() -> Bool { (SermonBoxJourney.json(dump)["texts"] as? [[String: Any]] ?? []).contains { $0["text"] as? String == one } }

        let anxiety = app.buttons["faster.stage.2"]
        XCTAssertTrue(anxiety.waitForExistence(timeout: 30), "no dropdown beside Anxiety (A)")
        let card = app.descendants(matching: .any)["faster.card.2"].firstMatch
        anxiety.tap()
        if !card.waitForExistence(timeout: 8), anxiety.exists, anxiety.isHittable { anxiety.tap() }  // a dropped first touch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the dropdown didn't open the stage's behaviours")
        app.buttons["faster.behaviour.2.0"].tap()
        SermonBoxJourney.wait("the tapped behaviour on the page", timeout: 15) { onPage() }
        SermonBoxJourney.dismissPopover(app)
        SermonBoxJourney.wait("the tapped behaviour in the study", timeout: 20) { Self.pieces(store, day: day).count > had }
        let opened = request(dump)
        done(app, day)

        // The Journal page's row, a plain row with no figure on it, opens the statistics.
        showJournal(app, showed: &showed)
        let row = app.buttons["journal.fasterStats"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the Journal page has no FASTER Scale Statistics row")
        XCTAssertEqual(row.label, "FASTER Scale Statistics")
        row.tap()
        let checkIns = app.descendants(matching: .any)["faster.stats.checkIns"].firstMatch
        if !checkIns.waitForExistence(timeout: 10), row.exists, row.isHittable { row.tap() }
        XCTAssertTrue(checkIns.waitForExistence(timeout: 30), "the statistics showed no figures")
        XCTAssertGreaterThanOrEqual(Int(checkIns.value as? String ?? "") ?? 0, 1, "the day's check-in isn't counted")
        let stage = app.descendants(matching: .any)["faster.stats.stage.2"].firstMatch
        XCTAssertTrue(stage.waitForExistence(timeout: 10), "no count for Anxiety (A)")
        XCTAssertGreaterThanOrEqual(Int(stage.value as? String ?? "") ?? 0, 1, "the behaviour isn't counted under its stage")
        let top = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'faster.stats.top.' AND label == %@", one)).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 10), "the behaviour isn't among the most frequent")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "faster-stats"
        shot.lifetime = .keepAlways
        add(shot)

        // Its day under Recent check-ins, by its stage; a tap opens that day's page.
        let recent = app.buttons["faster.stats.recent." + day]
        XCTAssertTrue(recent.waitForExistence(timeout: 10), "the day isn't under Recent check-ins")
        XCTAssertTrue((recent.value as? String ?? "").hasPrefix("Anxiety (A), "), "the day's stage isn't the stage it was tapped under: \(recent.value ?? "")")
        if !recent.isHittable { app.swipeUp() }
        recent.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 20), "Recent check-ins didn't open the day's page")
        box(dump, after: opened, "the day opened from the statistics")
        SermonBoxJourney.wait("the day's page with its behaviour", timeout: 15) { onPage() }

        // A second behaviour tapped on that day: back on the statistics the day is read again, by the rows made
        // since the page last looked (`FasterCheckIns.touched`), in the build that ships.
        let more = Self.pieces(store, day: day).count
        anxiety.tap()
        if !card.waitForExistence(timeout: 8), anxiety.exists, anxiety.isHittable { anxiety.tap() }
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the dropdown didn't open a second time")
        app.buttons["faster.behaviour.2.1"].tap()
        SermonBoxJourney.wait("the second behaviour on the page", timeout: 15) {
            (SermonBoxJourney.json(dump)["texts"] as? [[String: Any]] ?? []).contains { $0["text"] as? String == again }
        }
        SermonBoxJourney.dismissPopover(app)
        SermonBoxJourney.wait("the second behaviour in the study", timeout: 20) { Self.pieces(store, day: day).count > more }
        done(app, day)
        let second = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'faster.stats.top.' AND label == %@", again)).firstMatch
        let tab = app.descendants(matching: .any)["tab.page:faster"].firstMatch
        if !second.waitForExistence(timeout: 10), tab.exists, tab.isHittable { tab.tap() }
        XCTAssertTrue(second.waitForExistence(timeout: 30), "the statistics didn't count the behaviour tapped since they were last read")
        XCTAssertTrue(top.exists, "the first behaviour is still counted")
    }

    /// With Apple Pencil in use a stage's button lets every touch through, so the Pencil writes where it
    /// stands (the review's first finding: a tick begun on a button opened the list instead). A finger's tap
    /// there is the canvas's, which opens the list; it chooses no text box and writes nothing.
    func testWithThePencilInUseAFingersTapOnAStagesButtonOpensItsBehaviours() throws {
        guard isPad else { throw XCTSkip("Apple Pencil is the iPad's; on the iPhone a finger writes and the button takes its own tap") }
        guard let qa = ProcessInfo.processInfo.environment["WOL_QA_STORE"] else { throw ReleaseGate.skip("A scratch WOL_QA_STORE is required") }
        let today = Self.day()
        let reference = qa + "/faster-reference"
        try FileManager.default.createDirectory(atPath: reference, withIntermediateDirectories: true)
        let file = #"{"stages":[{"name":"Restoration","behaviours":["made-up one","made-up two"]}]}"#
        try Data(file.utf8).write(to: URL(fileURLWithPath: reference + "/faster-scale.json"))
        turned(.landscapeLeft)
        let (app, dump, store) = try launch(drawingOpen: "scroll=3200", reference: reference, pencilOnly: true)
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: today).count
        _ = openTodayFromItsLine(app, showed: &showed)
        let before = box(dump)
        let printed = (before["texts"] as? [[String: Any]] ?? []).count
        let inked = (before["strokes"] as? [Any] ?? []).count

        let restoration = app.buttons["faster.stage.0"]
        XCTAssertTrue(restoration.waitForExistence(timeout: 30), "no dropdown beside Restoration")
        let card = app.descendants(matching: .any)["faster.card.0"].firstMatch
        let middle = restoration.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.tap()
        if !card.waitForExistence(timeout: 8) { middle.tap() }  // a dropped first touch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "a finger's tap on the button didn't open the stage's behaviours")
        XCTAssertTrue(app.staticTexts["made-up two"].waitForExistence(timeout: 5))
        SermonBoxJourney.dismissPopover(app)
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "the list stayed open")

        let after = SermonBoxJourney.json(dump)
        XCTAssertEqual((after["texts"] as? [[String: Any]] ?? []).count, printed, "the tap changed the page's words")
        XCTAssertEqual((after["strokes"] as? [Any] ?? []).count, inked, "the tap left ink on the page")
        done(app, today)
        XCTAssertEqual(Self.pieces(store, day: today).count, had, "a page only looked at was saved")
    }

    // MARK: A tap on the blank page leaves the pen in hand

    /// The stress test's first finding: with a panel under the headings, the whole first screen was one
    /// text box and a tap anywhere put the lasso in hand. A tap on the page away from a heading's word
    /// leaves the tool as it was with nothing chosen, and the stroke after it is ink where it was written.
    func testATapOnTheBlankPageLeavesThePenInHand() throws {
        guard isPad else { throw XCTSkip("The same canvas as the iPad's; its wide first screen is what the tap is on") }
        turned(.landscapeLeft)
        let today = Self.day()
        let (app, dump, store) = try launch()
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: today).count
        _ = openTodayFromItsLine(app, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10))
        let before = box(dump)
        let tool = before["mode"] as? String ?? ""
        XCTAssertFalse(["lasso", "text", "eraser", ""].contains(tool), "the box opened with \(tool) in hand")

        // Past the headings' words (the widest ends 292 units in, of the 1000 across the box), between
        // Scripture's line and Wait's: six tenths of the way from the passage field to Done.
        let field = app.textFields["sermonGoTo"], close = app.buttons["saveAndClose"]
        let x = field.frame.minX + 0.6 * (close.frame.maxX - field.frame.minX), y = field.frame.maxY + 220
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y)).tap()
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        let after = SermonBoxJourney.json(dump)
        XCTAssertEqual(after["mode"] as? String, tool, "a tap on the blank page changed the tool")
        XCTAssertEqual(after["selected"] as? Int, 0, "a tap on the blank page chose something")
        XCTAssertEqual(after["typing"] as? Bool, false, "a tap on the blank page opened the keyboard")
        XCTAssertNil(after["menu"] as? String, "a tap on the blank page opened a box's menu")

        // Still the pen: the next stroke is ink, under Scripture, where the finger went.
        let stroke = write(app, dump, down: 300)
        // Scripture's heading stands at 160 and Wait's at 760 (JournalDays.headingTop, band).
        XCTAssertGreaterThan(stroke[1], 200, "the stroke is on Scripture's own line: \(stroke)")
        XCTAssertLessThan(stroke[3], 760, "the stroke is below Wait: \(stroke)")
        XCTAssertEqual(SermonBoxJourney.json(dump)["mode"] as? String, tool)
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { Self.pieces(store, day: today).count > had }
        XCTAssertEqual(Self.sections(store, day: today), 1, "the printed section is kept once")
        XCTAssertEqual(Set(Self.pieces(store, day: today).map(\.page)).count, 1, "one page")
        done(app, today)
    }

    // MARK: Write, Done, reopen from the Journal page

    /// A stroke on today's page, Done, and the page opened again from the Journal page (which lists the
    /// day, and whose button and Today's line now say to keep writing): the ink is where it was, turned
    /// upright too. On the iPhone the same, by its Today tab and Browse's Journal row.
    func testInkIsWhereItWasWhenTheDayIsOpenedFromTheJournalPage() throws {
        turned(isPad ? .landscapeLeft : .portrait)
        let today = Self.day()
        let (app, dump, store) = try launch()
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: today).count
        let line = openTodayFromItsLine(app, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10))
        box(dump)
        let stroke = write(app, dump, down: 300)
        let ink = strokeBounds(dump)
        XCTAssertEqual(ink.last, stroke)
        // Saved a moment after the writing pauses, as the day's own leaf page.
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { Self.pieces(store, day: today).count > had }
        let first = request(dump)
        done(app, today)
        let kept = Self.pieces(store, day: today).count

        // Today's line turned with the writing (its typographic apostrophe is the unwritten line's).
        XCTAssertTrue(line.waitForExistence(timeout: 15), "Done didn't come back to Today")
        SermonBoxJourney.wait("Today's line to say keep writing") { line.label.hasPrefix("Journal · ") && line.label.hasSuffix("keep writing") }

        // The Journal page lists today's day, and opens it with its ink.
        showJournal(app, showed: &showed)
        let keepWriting = app.buttons["journal.writeToday"]
        SermonBoxJourney.wait("the Journal page to know today is written") { keepWriting.label == "Keep writing" }
        XCTAssertTrue(app.buttons.matching(identifier: "journal.day." + today).firstMatch.waitForExistence(timeout: 10), "the Journal page doesn't list today")
        openFromJournalPage(app, today, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10), "the day opened as a sermon")
        box(dump, after: first, "the page opened again")
        SermonBoxJourney.wait("the ink back") { self.strokeBounds(dump).count == ink.count }
        assertSame(strokeBounds(dump), ink, "opened from the Journal page")
        XCTAssertEqual(Self.pieces(store, day: today).count, kept, "opening the page wrote something")

        // Turned upright with the box open: the page answers and its ink hasn't moved.
        if isPad {
            XCTAssertTrue(XCUIDevice.shared.turn(app, to: .portrait), "the iPad didn't turn upright")
            XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 15), "the box didn't answer upright")
            XCTAssertTrue(journalHead(app).exists, "the head went with the turn")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            assertSame(strokeBounds(dump), ink, "upright")
        }
        done(app, today)
    }

    // MARK: A relaunch reopens at the latest writing

    /// The view of a page is kept in memory only, so after a relaunch a page opened at its top, a long way
    /// from where he was writing late in the day. A journal day's page opens at its latest writing. On a
    /// past day of its own (the Journal page's calendar opens it), written 3,600 units down.
    func testARelaunchReopensTheDayAtItsLatestWriting() throws {
        turned(isPad ? .landscapeLeft : .portrait)
        let day = Self.day(back: 3)
        let (app, dump, store) = try launch(drawingOpen: "scroll=3600")
        var showed = false
        let had = Self.pieces(store, day: day).count
        openFromJournalPage(app, day, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10))
        box(dump)
        // The debug step has scrolled the page (a finger writes in the simulator, so it can't).
        SermonBoxJourney.wait("the page scrolled down") { let v = self.visible(dump); return v.count == 4 && v[1] > 3000 }
        let stroke = write(app, dump, down: 300)
        XCTAssertGreaterThan(stroke[1], 3000, "the stroke wasn't written far down the page: \(stroke)")
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { Self.pieces(store, day: day).count > had }
        done(app, day)
        putSidebarAway(app, showed: showed)
        app.terminate()

        let (again, dumpAgain, _) = try launch()
        showed = false
        defer { putSidebarAway(again, showed: showed); again.terminate() }
        openFromJournalPage(again, day, showed: &showed)
        XCTAssertTrue(journalHead(again).waitForExistence(timeout: 10))
        box(dumpAgain)
        SermonBoxJourney.wait("the day's ink after a relaunch") { self.strokeBounds(dumpAgain).last.map { abs($0[1] - stroke[1]) < 1 } ?? false }
        // Not the top: the latest stroke is on screen.
        var view: [Double] = []
        SermonBoxJourney.wait("the page at its latest writing", timeout: 20) {
            view = self.visible(dumpAgain)
            return view.count == 4 && view[3] > 0 && view[1] <= stroke[1] && stroke[3] <= view[1] + view[3]
        }
        XCTAssertGreaterThan(view[1], 1000, "the page reopened at its top: \(view)")
        SermonBoxJourney.assertSameInk(strokeBounds(dumpAgain).last ?? [], stroke)
        done(again, day)
    }

    // MARK: Sermon after journalling

    /// Journalling in the morning never makes the journal "the sermon you're in": with a day's page written
    /// and closed, the Sermon button starts a sermon (a sermon's head, a new record, no ink of the day's),
    /// and the day opened again still has its own ink and gained nothing.
    func testTheSermonButtonAfterJournallingStartsASermon() throws {
        guard isPad else { throw XCTSkip("The iPad's tabs: SermonBoxUITests has the iPhone's Sermon button") }
        turned(.landscapeLeft)
        let today = Self.day()
        let (app, dump, store) = try launch()
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        let had = Self.pieces(store, day: today).count, sermonsBefore = Self.sermons(store)
        _ = openTodayFromItsLine(app, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10))
        box(dump)
        _ = write(app, dump, down: 360)
        let ink = strokeBounds(dump)
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { Self.pieces(store, day: today).count > had }
        let journalBox = request(dump)
        done(app, today)
        let kept = Self.pieces(store, day: today).count
        XCTAssertEqual(Self.sermons(store), sermonsBefore, "journalling made a sermon")

        // The Bible's Sermon button is still Sermon (it would say Back to writing were the day a sermon), and starts one.
        let bible = app.buttons["tab.bible"]
        XCTAssertTrue(bible.waitForExistence(timeout: 10), "the Bible's tab")
        bible.tap()
        XCTAssertFalse(app.buttons["sermonReaderBarWrite"].waitForExistence(timeout: 3), "the journal day became the sermon he's in")
        SermonBoxJourney.open(app)
        XCTAssertTrue(app.buttons["sermonWritingContext"].waitForExistence(timeout: 10), "the Sermon button didn't open a sermon's box")
        XCTAssertFalse(journalHead(app).exists, "the Sermon button opened the journal day")
        let sermonTab = SermonBoxJourney.tab(app)
        XCTAssertTrue(sermonTab.waitForExistence(timeout: 10), "the sermon has its tab")
        XCTAssertFalse(sermonTab.identifier.contains("journal-"), "the sermon's tab is the journal day's: \(sermonTab.identifier)")
        let sermonPage = box(dump, after: journalBox, "the sermon's page")
        XCTAssertEqual((sermonPage["strokes"] as? [Any])?.count, 0, "the sermon's page holds the journal's ink")
        SermonBoxJourney.wait("the sermon's record") { !Self.sermons(store).isEmpty }
        if sermonsBefore.isEmpty { XCTAssertEqual(Self.sermons(store).count, 1, "one sermon begun") }
        XCTAssertEqual(Self.pieces(store, day: today).count, kept, "the Sermon button wrote on the journal day")
        let sermonBox = request(dump)
        let close = app.buttons["saveAndClose"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20), "Done didn't close the sermon's box")
        // In the sermon still: the reader's Back to writing.
        let back = app.buttons["sermonReaderBarWrite"]
        XCTAssertTrue(back.waitForExistence(timeout: 15), "Done left the sermon")

        // The journal again: its own page and ink, and the sermon is still the one he's in.
        _ = openTodayFromItsLine(app, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10), "today's page opened as the sermon")
        box(dump, after: sermonBox, "the journal's page again")
        SermonBoxJourney.wait("the journal's ink back") { self.strokeBounds(dump).count == ink.count }
        assertSame(strokeBounds(dump), ink, "after a sermon")
        done(app, today)
        XCTAssertEqual(Self.pieces(store, day: today).count, kept, "coming back wrote on the journal day")
        bible.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 15), "journalling ended the sermon he was in")
        // The sermon in this test was opened and closed with nothing written, so its bar offers its first page:
        // "Write by hand". What matters is above: the bar is there, the sermon is still the one he's in.
        XCTAssertTrue(["Write by hand", "Back to writing"].contains(back.label), "the sermon bar's button reads “\(back.label)”")

        // The sermon ended, so the class's other tests (and a rerun) find no sermon under way.
        back.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 15), "Back to writing opens the sermon's box")
        XCTAssertTrue(app.buttons["sermonWritingContext"].waitForExistence(timeout: 10), "Back to writing went to the journal")
        let menu = app.buttons["doneMenu"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "Done's menu on a sermon")
        menu.tap()
        let end = app.buttons["endSermon"]
        XCTAssertTrue(end.waitForExistence(timeout: 5), "End sermon")
        end.tap()
        let confirm = app.buttons["End Sermon"]
        if confirm.waitForExistence(timeout: 2) { confirm.tap() }
        XCTAssertTrue(close.waitForNonExistence(timeout: 20), "End sermon didn't close the box")
        XCTAssertTrue(back.waitForNonExistence(timeout: 10), "End sermon didn't end it")
    }

    // MARK: Move to Trash, then Restore

    /// A day's row on the Journal page: Move to Trash takes it off the list, with its page; the Trash at the
    /// page's foot has it with Restore, which brings the day back with its ink where it was. On a past day
    /// of its own.
    func testADayMovedToTrashComesBackWithItsInk() throws {
        guard isPad else { throw XCTSkip("The row's menu by a long press, as on the iPad") }
        turned(.landscapeLeft)
        let day = Self.day(back: 2)
        let (app, dump, store) = try launch()
        var showed = false
        defer { putSidebarAway(app, showed: showed); app.terminate() }
        // A rerun on the same study may have left the day in the Trash: brought back first.
        showJournal(app, showed: &showed)
        let trash = app.buttons["journal.trash"].firstMatch, restore = app.buttons["journal.restore." + day].firstMatch
        if Self.inTrash(store, day: day) {
            XCTAssertTrue(trash.waitForExistence(timeout: 10), "a day in the Trash and no Trash on the page")
            if !restore.exists { trash.tap() }
            XCTAssertTrue(restore.waitForExistence(timeout: 10)); restore.tap()
            SermonBoxJourney.wait("the day restored") { !Self.inTrash(store, day: day) }
        }
        let had = Self.pieces(store, day: day).count
        openFromJournalPage(app, day, showed: &showed)
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10))
        box(dump)
        _ = write(app, dump, down: 300)
        let ink = strokeBounds(dump)
        SermonBoxJourney.wait("the stroke in the study", timeout: 20) { Self.pieces(store, day: day).count > had }
        let first = request(dump)
        done(app, day)
        let kept = Self.pieces(store, day: day).count

        // The day's row (its square in the calendar shares the identifier; the square says "written").
        XCTAssertTrue(app.buttons["journal.writeToday"].waitForExistence(timeout: 15), "Done didn't come back to the Journal page")
        let row = app.buttons.matching(NSPredicate(format: "identifier == %@ AND NOT (label CONTAINS 'written') AND NOT (label CONTAINS ', today')",
                                                   "journal.day." + day)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the day written isn't listed")
        row.press(forDuration: 1.2)
        let move = app.buttons["Move to Trash"]
        XCTAssertTrue(move.waitForExistence(timeout: 5), "the row's menu has no Move to Trash")
        // The menu opens with an animation, and a tap sent during it was dropped: the menu still stood open 13 s
        // later (2026-12-02). One tap, once the item stands still; a second would hide a tap the app itself drops.
        _ = settledFrame(of: move, "Move to Trash", within: 5)
        move.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 10), "the day is still listed after Move to Trash")
        SermonBoxJourney.wait("the day in the Trash") { Self.inTrash(store, day: day) }
        XCTAssertEqual(Self.pieces(store, day: day).count, kept, "its page went with it: nothing is deleted")
        XCTAssertFalse(app.alerts.firstMatch.exists)

        // Its way back, at the page's foot.
        XCTAssertTrue(trash.waitForExistence(timeout: 10), "no In Trash on the Journal page")
        if !restore.exists { trash.tap() }
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "the day isn't in the page's Trash")
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 10), "Restore left the day in the Trash")
        SermonBoxJourney.wait("the day restored") { !Self.inTrash(store, day: day) }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the restored day isn't listed")

        // And its ink.
        row.tap()
        XCTAssertTrue(app.buttons["saveAndClose"].waitForExistence(timeout: 20), "the restored day's page didn't open")
        XCTAssertTrue(journalHead(app).waitForExistence(timeout: 10))
        box(dump, after: first, "the restored day's page")
        SermonBoxJourney.wait("the ink back") { self.strokeBounds(dump).count == ink.count }
        assertSame(strokeBounds(dump), ink, "after Restore")
        done(app, day)
        XCTAssertEqual(Self.pieces(store, day: day).count, kept)
    }
}
