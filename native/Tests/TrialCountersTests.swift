import AppKit
import SwiftData
import XCTest

/// Lane trial-counters (docs/lanes/trial-counters.md): each feature on trial counts one deliberate use, once,
/// where the act completes, and nothing for what stands beside it (a cancel, a refusal, the same thing
/// asked twice, Claude's op, a page a launch brings back). Made-up text only; counts go to a store of the
/// test's own.
@MainActor
final class TrialCountersTests: NoteAttachmentTestCase {
    var usageContainer: ModelContainer!
    var writer: FeatureUseRecorder!

    override func setUp() async throws {
        try await super.setUp()
        usageContainer = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        writer = FeatureUseRecorder(container: usageContainer, deviceID: "device-a", deviceKind: "mac",
                                    timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        FeatureUse.recorder = writer
    }

    override func tearDown() async throws {
        FeatureUse.recorder = nil
        try await super.tearDown()
    }

    /// Every count kept so far, by feature id.
    func counts() async throws -> [String: Int] {
        try await writer.flush()
        let rows = try ModelContext(usageContainer).fetch(FetchDescriptor<FeatureUse>()).filter { $0.featureID != FeatureUse.countingStartID }
        return Dictionary(rows.map { ($0.featureID, $0.count) }, uniquingKeysWith: +)
    }

    // MARK: 234 Add a Book

    func testABookAddedCountsOnceAndTheSameFileAgainOrACancelCountsNothing() async throws {
        let book = OwnBookReader.Book(title: "A Made-Up Book", author: "", kind: .pdf, sections: [], split: .whole, pages: 0, warnings: [])
        let file = Data("made-up file".utf8), sha = OwnBookReader.sha256(file)
        let uid = try model.actions.addOwnBook(book, title: "A Made-Up Book", author: "", fileName: "made-up.pdf", file: file, fileSHA: sha)
        // The same file again is the same book (opened, or back from Trash): nothing added.
        XCTAssertEqual(try model.actions.addOwnBook(book, title: "", author: "", fileName: "made-up.pdf", file: file, fileSHA: sha), uid)
        try model.actions.trashOwnBook(uid)
        XCTAssertEqual(try model.actions.addOwnBook(book, title: "", author: "", fileName: "made-up.pdf", file: file, fileSHA: sha), uid)
        // A file read and then cancelled at the check: nothing added.
        let pending = FileManager.default.temporaryDirectory.appending(path: "trial-counters-\(UUID().uuidString).pdf")
        model.ownBookAdding = OwnBookAdding(fileName: "other.pdf", fileSHA: OwnBookReader.sha256(Data("other".utf8)), pending: pending)
        model.cancelAddBook()
        XCTAssertNil(model.ownBookAdding)
        XCTAssertEqual(model.actions.allOwnBooks().count, 1)
        let kept = try await counts()
        XCTAssertEqual(kept["ownBook.add"], 1)
        XCTAssertEqual(kept.count, 1, "nothing else is counted, and nothing of the book is in the count: \(kept)")
    }

    // MARK: 235 Read aloud

    /// The first test to call `readAloud` on `AudioPlayer.shared` (ReadAloudTests reads aloud on players
    /// of its own, each with a scratch voice folder). Every call from the first Listen to `clearSource()`
    /// must stay synchronous: each start leaves a render task waiting for the main actor, and
    /// `clearSource()` cancels it before it has run. An `await` added in between would let that task go on
    /// to `voice.prepare()`, a model install from the stand-in folder, racing the `unsetenv` in the defer.
    /// It writes nothing to the real cache folder (`ReadAloudCache.folder`, the shared player's): a
    /// cancelled render only looks there for these made-up sentences, which aren't there, and stops.
    func testListenStartsOneReadAloudAndPlayAfterAPauseOrTheNextChapterReadOnCountsNothing() async throws {
        let player = AudioPlayer.shared
        // Without the voice in the build Listen is the WEB recording, as before: not a use of read aloud.
        if !player.canReadAloud { _ = model.listenToChapter("Example", 1) }
        // The voice in the build (a stand-in folder: nothing is rendered, the player is cleared before any
        // work of the voice's can start, and nothing is heard).
        let scratch = FileManager.default.temporaryDirectory.appending(path: "trial-counters-voice-\(UUID().uuidString)")
        setenv("WOL_PHONON_MODELS", scratch.appending(path: "models").path, 1)
        setenv("WOL_PHONON_INSTALL", scratch.appending(path: "installed").path, 1)
        defer { unsetenv("WOL_PHONON_MODELS"); unsetenv("WOL_PHONON_INSTALL") }
        try XCTSkipUnless(player.canReadAloud, "this build doesn't link the voice")
        defer { player.clearSource(); model.listening = false }
        XCTAssertNil(model.listenToChapter("Example", 1))
        let text = try XCTUnwrap(player.spoken)
        XCTAssertEqual(text.place, .bible(bible: StudyBible.id, book: "Example", chapter: 1))
        // Play after a pause: Listen on the chapter being read only plays it on.
        player.pause()
        XCTAssertNil(model.listenToChapter("Example", 1))
        XCTAssertTrue(player.playing)
        // The next text read on by itself, as the player does at a chapter's end and for the bar's Next.
        let next = SpokenText(place: .bible(bible: StudyBible.id, book: "Example", chapter: 2), title: "Example 2", from: StudyBible.id,
                              units: [SpeechUnit(text: "A made-up chapter.", verses: 1...1), SpeechUnit(text: "Its second line.", verses: 2...2)])
        player.readAloud(next, play: false)
        XCTAssertEqual(player.spoken?.title, "Example 2")
        // Listen from a verse is a start he asked for, on the chapter read or another.
        XCTAssertNil(model.listenToChapter("Example", 1, from: 2))
        player.clearSource()
        let kept = try await counts()
        XCTAssertEqual(kept["readAloud.start"], 2, "Listen, then Listen from a verse: \(kept)")
        XCTAssertEqual(kept.count, 1, "\(kept)")
    }

    // MARK: 237 Study board zones

    func testAZoneMadeCountsOnceAndARefusedZoneOrClaudesOpCountsNothing() async throws {
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        _ = try model.actions.addBoardZone(board, title: "Birth", chapters: [1, 2], x: 40, y: 40, width: 400, height: 300)
        // Refused (too small; a chapter the book hasn't): nothing made, nothing counted.
        XCTAssertThrowsError(try model.actions.addBoardZone(board, title: "Tiny", chapters: [3], x: 0, y: 0, width: 150, height: 300))
        XCTAssertThrowsError(try model.actions.addBoardZone(board, title: "Past", chapters: [29], x: 0, y: 0, width: 400, height: 300))
        // Moved, named and removed: the zone was made once.
        let zone = try XCTUnwrap(model.actions.boardZones(board).first?.leaf)
        try model.actions.renameBoardZone(zone, "The birth")
        // Claude's op makes a zone too: counted as Claude's, never as his.
        let report = ClaudeOps.run(["id": "trial-zone", "model": "test-model", "request": "Synthetic", "ops": [
            ["op": "studyBoardZone", "board": board.uid, "title": "Mount", "chapters": [5, 6, 7], "x": 600, "y": 40, "width": 400, "height": 300],
        ]], name: "trial-zone", model: model)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        XCTAssertEqual(model.actions.boardZones(board).count, 2)
        let kept = try await counts()
        XCTAssertEqual(kept["board.zone.add"], 1, "\(kept)")
        XCTAssertNil(kept.keys.first { !$0.hasPrefix("claude.") && $0 != "board.zone.add" }, "\(kept)")
    }

    // MARK: 238 All days

    func testAllDaysOpenedCountsOnceAndTheSheetShowingClosingOrARowDrawnAgainCountsNothing() async throws {
        var door = AllDaysDoor()
        XCTAssertFalse(door.showing)
        door.open()
        XCTAssertTrue(door.showing)
        // Asked again while it shows (a second tap behind the sheet): the same opening.
        door.open()
        // Done: SwiftUI's sheet sets the binding back. Closing is no use.
        door.showing = false
        // The row drawn again (another launch, Today scrolled back into view): a new row's door, shut.
        let again = AllDaysDoor()
        XCTAssertFalse(again.showing)
        let kept = try await counts()
        XCTAssertEqual(kept["plan.allDays"], 1, "\(kept)")
        XCTAssertEqual(kept.count, 1, "\(kept)")
    }

    // MARK: 239 Listen on bibleproject.com

    func testAListenLinkOpenedCountsOnceAndAnotherSitesLinkOrThePageDrawnCountsNothing() async throws {
        let listen = try XCTUnwrap(URL(string: "https://bibleproject.com/podcasts/a-made-up-episode/"))
        let other = try XCTUnwrap(URL(string: "https://example.org/a-made-up-page/"))
        var opened: [URL] = []
        // The page drawn with its link on it: nothing opened, nothing counted.
        let words = "BibleProject · 2026-11-09 · Listen on bibleproject.com"
        let link = Reading.WebLink(range: (words as NSString).range(of: "Listen on bibleproject.com"), url: listen)
        let paragraphs = [Reading.Paragraph(kind: .text, text: words, webs: [link])]
        let page = Reading.Page(id: Reading.PageID(book: .init(kind: .classic, id: "made-up"), key: "", number: 1), bookTitle: "Made Up",
                                author: "BibleProject", title: "An Episode", path: [], paragraphs: paragraphs, previous: nil, next: nil,
                                credit: "", sha256: Reading.hash(paragraphs))
        _ = ChapterLayout(page: page, marks: [], notes: [], fontSize: 16, dark: false)
        // A link of another site in a book's words opens and is no Listen link.
        model.openWebLink(other) { opened.append($0) }
        model.openWebLink(listen) { opened.append($0) }
        XCTAssertEqual(opened, [other, listen], "every web link still opens, once")
        XCTAssertTrue(AppModel.isBibleProject(try XCTUnwrap(URL(string: "https://www.bibleproject.com/explore/"))))
        XCTAssertFalse(AppModel.isBibleProject(try XCTUnwrap(URL(string: "https://notbibleproject.com/"))))
        let kept = try await counts()
        XCTAssertEqual(kept["bibleProject.listen"], 1, "\(kept)")
        XCTAssertEqual(kept.count, 1, "\(kept)")
    }

    // MARK: 241 Side margins

    func testAMarginOpenedByHandCountsOncePerMoveAndAMoveThatDidntOpenOneCountsNothing() async throws {
        let home: CGFloat = 300
        // The rule, by where a move began and where it came to rest.
        XCTAssertTrue(SideMarginUse.opened(from: home, to: home + 200, home: home), "from the text out to the right margin")
        XCTAssertTrue(SideMarginUse.opened(from: home, to: 0, home: home), "from the text out to the left margin")
        XCTAssertTrue(SideMarginUse.opened(from: 0, to: home + 250, home: home), "from one margin across to the other")
        XCTAssertFalse(SideMarginUse.opened(from: home, to: home + 12, home: home), "a wobble while scrolling down")
        XCTAssertFalse(SideMarginUse.opened(from: home + 120, to: home + 290, home: home), "further into the margin already open")
        XCTAssertFalse(SideMarginUse.opened(from: home + 200, to: home, home: home), "back to the text")
        XCTAssertFalse(SideMarginUse.opened(from: home, to: home, home: home), "Lock to the Text, or a page no wider than its tile")

        try await theMacsOwnPageCountsAMarginOpenedByHand()
    }

    /// The Mac's page as the reader makes it (`ChapterTextView.scrollable()`: no window, no study), with the
    /// watch it was given there and its own `home`, the margins on and the page wider than its tile. A scroll
    /// by hand is as AppKit tells it: once when it starts and once when it has come to rest, however many
    /// scroll events lie between (each of which moves the page and tells no one). The events themselves are
    /// stood in for: `sidewaysByHand` set as `scrollWheel(with:)` and the scroller's `mouseDown` set it, and
    /// the clip scrolled.
    private func theMacsOwnPageCountsAMarginOpenedByHand() async throws {
        let (scroll, view) = ChapterTextView.scrollable()
        let page = try XCTUnwrap(scroll as? ChapterTextView.ChapterScrollView)
        XCTAssertNotNil(page.marginWatch, "the reader's scroll view has its watch")
        scroll.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
        view.string = String(repeating: "A made-up line of a made-up page. ", count: 400)
        view.measure = 420
        view.gutterGap = PageRoom.glossGap
        view.gutter = PageRoom.marginWidth + PageRoom.glossGap
        view.leftGutter = PageRoom.marginWidth + PageRoom.glossGap
        view.sizeToFit()
        page.fitDocument()
        page.goHome()
        let clip = scroll.contentView
        let home = view.homeX, far = view.frame.width - clip.bounds.width
        XCTAssertGreaterThanOrEqual(home, 245, "a left margin to move to: the page is \(view.frame.width) wide in \(clip.bounds.width)")
        XCTAssertGreaterThanOrEqual(far - home, 245, "a right margin to move to")
        XCTAssertEqual(clip.bounds.origin.x, home, accuracy: 1, "the page starts with the text centred")

        func move(to x: CGFloat, steps: Int = 14) {
            let from = clip.bounds.origin
            page.sidewaysByHand = true
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            for step in 1...steps {
                // Through the clip's constraint, as AppKit scrolls for a hand (`scroll(to:)` alone skips it,
                // and the constraint is what holds the page at home under Lock to the Text).
                let wanted = NSPoint(x: from.x + (x - from.x) * CGFloat(step) / CGFloat(steps), y: from.y + CGFloat(step) * 3)
                clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: wanted, size: clip.bounds.size)).origin)
                NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
            }
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        }
        move(to: home + 200)   // out to the right margin: one
        XCTAssertEqual(clip.bounds.origin.x, home + 200, accuracy: 1, "the page moved to where the hand took it")
        move(to: home + 240)   // further into it: none
        move(to: home)         // back to the text: none
        move(to: home + 8)     // down the page with a wobble: none
        move(to: 10)           // out to the left margin: two
        XCTAssertEqual(clip.bounds.origin.x, 10, accuracy: 1)
        // Code moving the page (a verse brought into view, a jump) is no scroll by hand: AppKit tells of none.
        clip.scroll(to: NSPoint(x: home + 200, y: 0))
        // Lock to the Text: the page goes home and the clip keeps it there, whatever the hand does.
        view.lockedToText = true
        XCTAssertEqual(clip.bounds.origin.x, home, accuracy: 1, "locked: the text centred")
        move(to: home + 200)
        XCTAssertEqual(clip.bounds.origin.x, home, accuracy: 1, "locked: the page stayed")
        view.lockedToText = false
        // Another scroll view's scroll is not this page's.
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: NSScrollView())
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: NSScrollView())
        let kept = try await counts()
        XCTAssertEqual(kept["margin.side.open"], 2, "\(kept)")
        XCTAssertEqual(kept.count, 1, "\(kept)")
    }

    // MARK: 247 Journal

    func testAJournalDayOpenedCountsOncePerOpenAndARelaunchARefusalOrTheDayAlreadyOpenCountsNothing() async throws {
        // The day's own count only: on the Mac and the iPad every sermon box that opens brings its tab forward,
        // which is a page opened (`toolbar.page`, as before this lane), and a day in Trash shows the Journal.
        func opens() async throws -> Int { try await counts()["journal.day.open"] ?? 0 }
        let day = "2026-12-02", uid = JournalDays.prefix + day
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.sermonUID, uid, model.problem ?? "the day's box didn't open")
        let first = try await opens()
        XCTAssertEqual(first, 1, "the day opened by him: one")
        // Asked for again while its page is open (Today's line, ⌥⌘J): the same opening.
        model.openJournalDay(day)
        // A day in Trash doesn't open.
        let trashed = "2026-11-30"
        _ = try model.actions.ensureJournalDay(trashed)
        model.drawing = nil
        XCTAssertTrue(model.trashJournalDay(trashed))
        model.openJournalDay(trashed)
        XCTAssertNil(model.drawing)
        // Not a day at all.
        model.openJournalDay("someday")
        XCTAssertNil(model.drawing)
        // The page a launch brings back, and a sermon tab coming forward, open the box without his asking for the day.
        let record = try XCTUnwrap(model.actions.journalDay(day))
        model.openSermonBox(record)
        XCTAssertEqual(model.drawing?.sermonUID, uid)
        model.drawing = nil
        // Claude's op opens the day too: counted as Claude's, never as his.
        let report = ClaudeOps.run(["id": "trial-journal", "model": "test-model", "request": "Synthetic",
                                    "ops": [["op": "open", "journal": day]]], name: "trial-journal", model: model)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        XCTAssertEqual(model.drawing?.sermonUID, uid)
        model.drawing = nil
        let afterNonUses = try await opens()
        XCTAssertEqual(afterNonUses, 1, "the day already open, a day in Trash, no day, a page brought back and Claude's open: none")
        // Opened again later: another use.
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.sermonUID, uid)
        model.drawing = nil
        let last = try await opens()
        XCTAssertEqual(last, 2, "opened again later: two")
    }

    /// The seven are in the catalog under the ids the trials list names, and a count's row holds only the id,
    /// the device, the week and a number.
    func testTheSevenAreCatalogFeaturesAndACountHoldsNoContent() async throws {
        let ids = ["ownBook.add", "readAloud.start", "board.zone.add", "plan.allDays", "bibleProject.listen", "margin.side.open", "journal.day.open"]
        XCTAssertEqual(ids.compactMap(FeatureCatalog.init(rawValue:)).count, 7)
        for id in ids { FeatureUse.count(try XCTUnwrap(FeatureCatalog(rawValue: id))) }
        try await writer.flush()
        let rows = try ModelContext(usageContainer).fetch(FetchDescriptor<FeatureUse>()).filter { $0.featureID != FeatureUse.countingStartID }
        XCTAssertEqual(Set(rows.map(\.featureID)), Set(ids))
        for row in rows {
            XCTAssertEqual(row.count, 1)
            XCTAssertEqual(row.uid, "\(row.featureID)|device-a|\(row.bucket)")
        }
    }
}
