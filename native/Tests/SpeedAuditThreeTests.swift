import SwiftData
import XCTest

/// Lane speed-audit-3 (2026-11-06): the reads the Mac still made on the main thread when Today, All
/// notes or the sermon box was opened, each now kept until the study changes (KeptReads.swift), and
/// a card's picture painted once on a worker (PreviewPictures).
@MainActor final class SpeedAuditThreeTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-3-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor() throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2) }
    private func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7], [x + 60, y + 4, 0.6]])
    }

    /// Today's questions and actions: scanned once per change of the study, the same as a fresh scan,
    /// and scanned again (with the new line) after a note is written.
    func testTodaysQuestionsAreScannedOncePerChange() throws {
        _ = try actions.newNote(try anchor(), body: "? Why does Paul say this\nAction: read the next chapter")
        _ = try actions.newNote(try anchor(), body: "A plain note")
        let was = count("questionsScanned")
        let questions = model.allQuestionsKept()
        XCTAssertEqual(questions.map(\.id), actions.allQuestions().map(\.id))
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(count("questionsScanned"), was + 1)
        XCTAssertEqual(model.allQuestionsKept().map(\.id), questions.map(\.id))
        XCTAssertEqual(count("questionsScanned"), was + 1, "the second ask is served from what was kept")
        let actions1 = model.allQuestionsKept(purpose: .action)
        XCTAssertEqual(actions1.map(\.id), actions.allActions().map(\.id))
        XCTAssertEqual(actions1.count, 1)
        XCTAssertEqual(count("questionsScanned"), was + 2, "each purpose is its own scan")
        // A save of what the scan doesn't read (a reading place) keeps it; a note written doesn't.
        try actions.visit(book: "Example", chapter: 1, verse: 1, deviceID: "speed-3")
        XCTAssertEqual(model.allQuestionsKept().map(\.id), questions.map(\.id))
        XCTAssertEqual(count("questionsScanned"), was + 2, "a reading place's save keeps the scan (every save dropped it)")
        _ = try actions.newNote(try anchor(), body: "? Who are the saints here")
        let again = model.allQuestionsKept()
        XCTAssertEqual(again.count, 2, "the new question is in the scan after the save")
        XCTAssertEqual(again.map(\.id), actions.allQuestions().map(\.id))
        XCTAssertEqual(count("questionsScanned"), was + 3)
    }

    /// The mark reader's vocabulary: built once per change of the study, the same as a fresh build.
    func testTheMarkVocabularyIsKeptUntilTheStudyChanges() throws {
        _ = try actions.newNote(try anchor(), body: "Zarephath and the widow")
        let was = count("markVocabularyBuilt")
        let words = model.markVocabularyKept()
        XCTAssertEqual(words, actions.markVocabulary())
        XCTAssertEqual(count("markVocabularyBuilt"), was + 1)
        XCTAssertEqual(model.markVocabularyKept(), words)
        XCTAssertEqual(count("markVocabularyBuilt"), was + 1)
        _ = try actions.newNote(try anchor(), body: "Naaman the Syrian")
        XCTAssertEqual(model.markVocabularyKept(), actions.markVocabulary())
        XCTAssertEqual(count("markVocabularyBuilt"), was + 2, "built again after the study changed")
    }

    /// Two prayer buttons on one page share one check of the prayer rows; a change checks them again.
    func testPrayerUpdateButtonsShareOneCheckOfThePrayerRows() throws {
        let robin = "00000000-0000-4000-8000-000000000001"
        func request(_ uid: String) throws -> PrayerItem {
            var input = Prayers.Request(title: "Synthetic " + uid, body: "Made-up words")
            input.subjectKind = "person"; input.personUID = robin; input.personName = "Made-up recipient"
            _ = try actions.addPrayer(input, uid: uid)
            return try XCTUnwrap(actions.prayer(uid))
        }
        let a = try request("synthetic-prayer-a"), b = try request("synthetic-prayer-b")
        let was = count("prayerReadsChecked")
        XCTAssertTrue(model.prayerUpdateSuggestionAllowed(a), "no boundary: an update may be suggested")
        XCTAssertTrue(model.prayerUpdateSuggestionAllowed(b))
        XCTAssertEqual(count("prayerReadsChecked"), was + 1, "one check for both buttons (the old code read every row twice per button)")
        XCTAssertTrue(model.prayerUpdateSuggestionAllowed(a))
        XCTAssertEqual(count("prayerReadsChecked"), was + 1)
        let day = try actions.prayerDay(at: model.prayerClockDate(.now)).key
        XCTAssertTrue(try actions.activePrayerBoundaries(prayerUID: a.id, kind: "contact", on: day, readsChecked: true).isEmpty)
        _ = try request("synthetic-prayer-c")
        XCTAssertTrue(model.prayerUpdateSuggestionAllowed(a))
        XCTAssertEqual(count("prayerReadsChecked"), was + 2, "checked again after the study changed")
    }

    /// Prayer's data for the hand card: loaded once per change, loaded again after a prayer is added.
    func testPrayersDataForTheHandCardIsLoadedOncePerChange() throws {
        var input = Prayers.Request(title: "Synthetic request", body: "Made-up words")
        input.subjectKind = "person"; input.personUID = "00000000-0000-4000-8000-000000000001"; input.personName = "Made-up recipient"
        _ = try actions.addPrayer(input, uid: "synthetic-prayer-hand")
        let was = count("prayerUILoaded")
        let first = try model.prayerUIKept()
        XCTAssertEqual(count("prayerUILoaded"), was + 1)
        XCTAssertEqual(try model.prayerUIKept().hands.count, first.hands.count)
        XCTAssertEqual(count("prayerUILoaded"), was + 1, "served from what was kept")
        try actions.visit(book: "Example", chapter: 1, verse: 2, deviceID: "speed-3")
        _ = try model.prayerUIKept()
        XCTAssertEqual(count("prayerUILoaded"), was + 1, "a reading place's save keeps it")
        _ = try actions.addPrayer(input, uid: "synthetic-prayer-hand-2")
        _ = try model.prayerUIKept()
        XCTAssertEqual(count("prayerUILoaded"), was + 2, "a prayer added loads it again")
    }

    /// The Library's reading state (places, finished, with notes, Up next): read once per save of
    /// what it reads; a visit's save keeps it, a note's save takes a new one.
    func testTheLibrarysReadingStateIsReadOncePerChange() throws {
        let was = count("catalogReadingBuilt")
        let first = model.catalogReading()
        XCTAssertEqual(count("catalogReadingBuilt"), was + 1)
        XCTAssertEqual(model.catalogReading().withNotes, first.withNotes)
        XCTAssertEqual(count("catalogReadingBuilt"), was + 1, "served from what was kept")
        try actions.visit(book: "Example", chapter: 1, verse: 3, deviceID: "speed-3")
        _ = model.catalogReading()
        XCTAssertEqual(count("catalogReadingBuilt"), was + 1, "a passage visit's save keeps it")
        _ = try actions.newNote(try anchor(), body: "A note on the chapter")
        _ = model.catalogReading()
        XCTAssertEqual(count("catalogReadingBuilt"), was + 2, "a note's save takes a new one")
    }

    /// Today's columns from the cards' heights: down one column and on into the next, every card its
    /// column's width, the hidden ones (no height) left out.
    func testTodayColumnsFramesFromHeights() {
        let heights: [CGFloat] = [100, 0, 200, 150, 50, 300, 120]
        let frames = TodayColumnBreaks.frames(heights: heights, column: 300, columns: 3, spacing: 26, gap: 14)
        XCTAssertEqual(frames.count, heights.count)
        XCTAssertEqual(frames[1], CGRect(x: 0, y: 0, width: 300, height: 0), "a hidden card takes no place")
        XCTAssertTrue(frames.allSatisfy { $0.width == 300 })
        let columns = Set(frames.enumerated().filter { heights[$0.offset] > 0 }.map { $0.element.minX })
        XCTAssertEqual(columns, [0, 326, 652], "three columns, each a column's width and the spacing on")
        // Within a column the cards follow one another, a gap between.
        for x in columns {
            let down = frames.enumerated().filter { $0.element.minX == x && heights[$0.offset] > 0 }.map(\.element).sorted { $0.minY < $1.minY }
            for (a, b) in zip(down, down.dropFirst()) { XCTAssertEqual(b.minY, a.maxY + 14) }
        }
        let starts = TodayColumnBreaks.starts(heights: [100, 200, 150, 50, 300, 120], columns: 3, gap: 14)
        XCTAssertEqual(starts.count, 3)
    }

    /// A card's picture: painted once on a worker, kept, and painted again for a new version of the page.
    func testACardsPictureIsPaintedOnceAndKept() async throws {
        PreviewPictures.dropForTests()
        let page = DrawingData(width: 1000, height: 1400, paper: "lined", strokes: [stroke(100, 120), stroke(300, 400)])
        let preview = DrawingPreview(page)
        let key = PreviewPictures.Key(id: "note/drawing/current", version: 1, dark: false)
        let was = count("previewPicturesPainted")
        let painted = await PreviewPictures.picture(key, of: preview)
        let picture = try XCTUnwrap(painted)
        XCTAssertEqual(picture.width, PreviewPictures.width)
        XCTAssertEqual(picture.height, Int((preview.region.height * CGFloat(PreviewPictures.width) / preview.region.width).rounded()))
        XCTAssertEqual(count("previewPicturesPainted"), was + 1)
        XCTAssertNotNil(PreviewPictures.kept(key))
        _ = await PreviewPictures.picture(key, of: preview)
        XCTAssertEqual(count("previewPicturesPainted"), was + 1, "kept: not painted again")
        let next = PreviewPictures.Key(id: key.id, version: 2, dark: false)
        let paintedNext = await PreviewPictures.picture(next, of: preview)
        XCTAssertNotNil(paintedNext)
        XCTAssertEqual(count("previewPicturesPainted"), was + 2, "a new version of the page is painted again")
        XCTAssertEqual(PreviewPictures.keptCount, 2)
    }

    /// A preview's version: one more each time the page changed under its uid, the same while the
    /// page is the same under a new stamp.
    func testAPreviewsVersionMovesWhenThePageChanges() throws {
        let a = DrawingData(width: 1000, height: 1400, paper: "lined", strokes: [stroke(100, 120)])
        let b = DrawingData(width: 1000, height: 1400, paper: "lined", strokes: [stroke(100, 120), stroke(500, 600)])
        let uid = "speed-3-preview-" + UUID().uuidString
        let first = try XCTUnwrap(DrawingPreview.of(uid, stamp: "1") { a }).version
        XCTAssertGreaterThan(first, 0)
        XCTAssertEqual(DrawingPreview.of(uid, stamp: "2") { a }?.version, first, "the same page under a new stamp keeps its version")
        let changed = try XCTUnwrap(DrawingPreview.of(uid, stamp: "3") { b }).version
        XCTAssertGreaterThan(changed, first, "the page changed: a new version, never one given before")
    }

    /// A reading place still waiting for a pause in his input is written on quitting (the Mac's
    /// `willTerminate` calls `flushPlace`, as the iPad's background does), once its dwell has passed.
    func testQuittingWritesAPlaceStillWaiting() throws {
        model.startKeepingPlaces()
        XCTAssertTrue(actions.visits().isEmpty)
        model.placeShown(now: Date.now.addingTimeInterval(-(ReadingAcross.dwell + 5)))
        model.flushPlace()
        let visit = try XCTUnwrap(actions.visits().first)
        XCTAssertEqual(visit.book, "Example")
        XCTAssertEqual(visit.chapter, 1)
        // Shown too briefly: nothing written, as before.
        let was = actions.visits().count
        model.placeShown(now: .now)
        model.flushPlace()
        XCTAssertEqual(actions.visits().count, was)
    }
}
