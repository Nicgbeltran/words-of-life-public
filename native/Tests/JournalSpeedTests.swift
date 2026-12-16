import SwiftData
import XCTest

/// Lane journal (docs/lanes/journal.md › "Saves are the scaling risk, not the page", "One test for 'is this a
/// journal day', at every door"): he writes a page a day, so a journal day's pieces soon outnumber the rest of
/// the study. None of them is read by what runs at launch, at each save, at a turn of the page or when a batch
/// arrives; a day's page is read from its own rows; a day never stands on a chapter of the Bible, marks none
/// and is in no verse's history; a day's page saves only its new strokes; and its handwriting is the journal's.
///
/// What each test fails on, on the code before the lane, is said in it. Two are held by a count the lane
/// added and not by a result the old code got wrong (`StudyActions.markRowsRead`, `ReaderWork`'s
/// "leafSavesAppended"): the old candidates gave the same answer after reading every leaf and record, and the
/// old save wrote the same piece after checking the whole page. No test here is a time bound: the Mac that
/// runs them is loaded, and each is held by what was read instead.
@MainActor final class JournalSpeedTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    private var containersOnDisk: [ModelContainer] = []
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }
    let zero = Date(timeIntervalSince1970: 1_000_000)
    private let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[70, 90, 0.5], [80, 110, 0.7]])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-journal-speed-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    override func tearDown() async throws {
        DrawingFiles.forget()
        StudyActions.failMarkReads = false
        LeafMigrationCache.beforeCountingForTests = nil
    }

    // MARK: The speed test's own seed

    /// The seed's full days are the seed's: in the speed test's copy the page he wrote that day comes out whole, one
    /// that holds just the day's strokes is kept, and his other days and sermons stay.
    func testTheSpeedTestsSeedTakesOutOnlyTheDayItFills() throws {
        let uids = try seedJournal(days: 3, pieces: 4, from: "2026-12-11")
        context.insert(SermonPassage(sermonUID: uids[1], passage: PassageRef(book: "Example", chapter: 1, verse: 1), position: 1))
        let sermon = try sermonWithWriting(on: nil)
        try context.save()

        XCTAssertFalse(try JournalSeed.clears(uids[1], unless: 4, in: context), "the page the seed made is kept")
        XCTAssertEqual(try JournalSeed.strokes(uids[1], in: context), 4)
        XCTAssertTrue(try JournalSeed.clears(uids[1], unless: 5, in: context))
        try context.save()
        XCTAssertEqual(try JournalSeed.strokes(uids[1], in: context), 0)
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<SermonSession>()).map(\.uid)), [uids[0], uids[2], sermon.uid])
        XCTAssertFalse(try context.fetch(FetchDescriptor<WritingLeaf>()).contains { $0.sessionUID == uids[1] })
        XCTAssertTrue(try context.fetch(FetchDescriptor<SermonPassage>()).isEmpty)
        for uid in [uids[0], uids[2]] { XCTAssertEqual(try JournalSeed.strokes(uid, in: context), 4, uid) }
        XCTAssertEqual(try JournalSeed.strokes(sermon.uid, in: context), 1)
    }

    /// No other study ever loses a day to it, however its folder is reached.
    func testTheSpeedTestsSeedTakesADayOutOnlyInItsOwnCopy() throws {
        let files = FileManager.default, home = files.temporaryDirectory.appending(path: "journal-seed-" + UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let copy = home.appending(path: "study-journal"), study = home.appending(path: "Native"), link = home.appending(path: "link-journal")
        for folder in [copy, study] { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        try files.createSymbolicLink(at: link, withDestinationURL: study)
        XCTAssertTrue(JournalSeed.replaces(folder: copy, isScratch: true))
        XCTAssertFalse(JournalSeed.replaces(folder: copy, isScratch: false), "never outside a scratch run")
        XCTAssertFalse(JournalSeed.replaces(folder: study, isScratch: true))
        XCTAssertFalse(JournalSeed.replaces(folder: link, isScratch: true), "nor through a link that only has the copy's name")
    }

    // MARK: A study to read

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }

    /// Journal days seeded as rows, as another device's would arrive: a record, its leaf on no chapter, and
    /// its pieces on the day's first page, each one stroke. Returns the days' uids, the oldest first.
    @discardableResult
    private func seedJournal(days: Int, pieces: Int, from first: String = "2025-01-01", in context: ModelContext? = nil) throws -> [String] {
        let context = context ?? self.context
        let start = try XCTUnwrap(Day.date(first)).addingTimeInterval(43_200)
        let body = WritingElement.make(stroke, kind: "stroke").body
        var uids: [String] = []
        for d in 0..<days {
            let day = Day.string(start.addingTimeInterval(Double(d) * 86_400))
            let uid = try XCTUnwrap(JournalDays.uid(day))
            let record = SermonSession(uid: uid)
            record.startedAt = zero
            context.insert(record)
            let leaf = WritingLeaf(uid: SermonScroll.leafUID(uid), anchor: StudyActions.onNoChapter, at: zero)
            leaf.kind = "sermon"; leaf.sessionUID = uid
            context.insert(leaf)
            for n in 0..<pieces {
                let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
                                         elements: [WritingElement(id: "\(uid)/\(n)", kind: "stroke", body: body)],
                                         createdAt: zero.addingTimeInterval(Double(n)), device: "elsewhere")
                piece.sessionUID = uid; piece.pageUID = JournalDays.firstPage(day)
                context.insert(piece)
            }
            uids.append(uid)
        }
        try context.save()
        XCTAssertEqual(Set(uids).count, days, "a day each")
        return uids
    }

    /// A sermon's piece on a leaf's page, as `writeSermonLeaf` makes one.
    private func leafPiece(on leaf: String, at anchor: Anchor, sermon: String, page: String = "page-1") -> WritingPiece {
        let piece = WritingPiece(placeKind: "leaf", placeUID: leaf, anchor: anchor, space: "drawing-1000",
                                 elements: [.make(stroke, kind: "stroke")], device: "test")
        piece.sessionUID = sermon; piece.pageUID = page
        return piece
    }

    /// A sermon he heard with a stroke on its own leaf.
    @discardableResult private func sermonWithWriting(on passage: PassageRef?, title: String = "Heard") throws -> SermonSession {
        let sermon = try actions.startSermon(title: title, passage: passage)
        try actions.startSermonScroll(sermon, at: zero)
        let leaf = try actions.sermonLeaf(sermon)
        context.insert(leafPiece(on: leaf.uid, at: leaf.anchor, sermon: sermon.uid))
        try context.save()
        return sermon
    }

    /// One journal day with a record and a leaf and nothing written: what opening a day leaves.
    private func journalDay(_ day: String) throws -> (record: SermonSession, leaf: WritingLeaf, page: String) {
        let uid = try XCTUnwrap(JournalDays.uid(day))
        let record = SermonSession(uid: uid)
        record.startedAt = zero
        context.insert(record)
        try context.save()
        let leaf = try actions.sermonLeaf(record)
        XCTAssertEqual(leaf.kind, "sermon")
        XCTAssertEqual(leaf.sessionUID, uid)
        return (record, leaf, JournalDays.firstPage(day))
    }

    /// A page of strokes as he writes them: each where no other is, inside a journal day's page.
    private func page(strokes: Int, from first: Int = 0) -> [DrawingData.Stroke] {
        (first..<first + strokes).map { i in
            let x = 50.0 + Double(i % 60) * 30, y = 40.0 + Double(i / 60) * 24
            return DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[x, y, 0.5], [x + 12, y + 8, 0.7]])
        }
    }

    private func box(_ stroke: DrawingData.Stroke) throws -> CGRect {
        try XCTUnwrap(WritingLeaves.bounds(DrawingData(height: 100, paper: "plain", strokes: [stroke])))
    }

    private func assertSameBox(_ a: DrawingData.Stroke?, _ b: DrawingData.Stroke, _ what: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let got = try box(try XCTUnwrap(a, what, file: file, line: line)), wanted = try box(b)
        XCTAssertEqual(got.minX, wanted.minX, accuracy: 0.01, what, file: file, line: line)
        XCTAssertEqual(got.minY, wanted.minY, accuracy: 0.01, what, file: file, line: line)
        XCTAssertEqual(got.width, wanted.width, accuracy: 0.01, what, file: file, line: line)
        XCTAssertEqual(got.height, wanted.height, accuracy: 0.01, what, file: file, line: line)
    }

    // MARK: The study-wide reads hold no journal day

    /// 400 days of 20 pieces beside a sermon and a room's ink: the read behind the index, the reading, the
    /// rule's sources and the walk holds every piece of the study and none of the journal's, and the store
    /// itself left them out. Before the lane every one of the 8,000 was in each.
    func testTheStudysReadsHoldNoJournalDaysPiece() async throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        // A piece with no session at all: the store's test of a session must not lose it.
        let room = WritingPiece(placeKind: "room", placeUID: "a-room", anchor: Anchor(book: "Example", chapter: 1, start: 3, end: 3, sourceHash: "", quote: "", startOffset: 0, endOffset: 0),
                                space: "page-ref18", elements: [.make(stroke, kind: "stroke")], device: "test")
        context.insert(room)
        // A note's page on a journal day's leaf (none is made; an older build could): it stays in the study's reads.
        let days = try seedJournal(days: 400, pieces: 20)
        let noted = leafPiece(on: SermonScroll.leafUID(days[0]), at: StudyActions.onNoChapter, sermon: days[0], page: "a-notes-page")
        noted.noteUID = "a-note"
        context.insert(noted)
        try context.save()
        let refused = JournalWriting.wholeReads
        let study = actions.readableWritingPieces()
        XCTAssertEqual(JournalWriting.wholeReads, refused, "the store answered the scoped read itself")
        XCTAssertFalse(study.contains(where: \.isJournalDays), "no journal day's own piece")
        XCTAssertEqual(study.count, 3, "the sermon's, the room's and the note's page")
        XCTAssertTrue(study.contains { $0.uid == room.uid }, "a piece with no session is read")
        XCTAssertTrue(study.contains { $0.uid == noted.uid }, "a note's piece on a day's leaf is read with the study")
        // The store's two reads are each other's rest: together every row, once.
        let every = actions.fetch(WritingPiece.self)
        XCTAssertEqual(every.count, 8_003)
        XCTAssertEqual(Set(actions.studyWritingPieces().map(\.uid)), Set(every.filter { !$0.isJournalDays }.map(\.uid)))
        XCTAssertEqual(JournalWriting.count(in: context), 8_000)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WritingPiece>(predicate: JournalWriting.inside())).count, 8_000)
        XCTAssertEqual(actions.studyLeafRows().count, 1, "the sermon's leaf, and none of the 400 days'")
        // The index, the reading, the rule's sources and the walk, as the launch builds them in its steps.
        let cache = LeafMigrationCache.of(context)
        cache.dropForTests()
        await model.readWritingInSteps()
        XCTAssertNotNil(cache.coverage, "the index was built")
        let reading = try XCTUnwrap(cache.reading, "the reading was built")
        XCTAssertEqual(reading.pieces.count, 3)
        XCTAssertFalse(reading.pieces.contains(where: \.isJournalDays), "the reading holds none")
        XCTAssertFalse(try XCTUnwrap(cache.ruleSources).rows.contains(where: \.isJournalDays), "nor the rule's sources")
        XCTAssertFalse(actions.sermonShownPieces().all.contains(where: \.isJournalDays), "nor the sermon marks' walk")
        XCTAssertEqual(JournalWriting.wholeReads, refused, "and never by reading every row")
    }

    /// A piece not yet saved is asked of as the saved ones are: an unsaved journal day's piece is out of the
    /// study's read, an unsaved sermon's is in it.
    func testThePiecesNotYetSavedAreAskedOfToo() throws {
        let day = try journalDay("2026-12-02")
        let sermon = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let own = leafPiece(on: day.leaf.uid, at: day.leaf.anchor, sermon: day.record.uid, page: day.page)
        let heard = leafPiece(on: SermonScroll.leafUID(sermon.uid), at: StudyActions.onNoChapter, sermon: sermon.uid)
        context.insert(own); context.insert(heard)
        XCTAssertTrue(context.hasChanges)
        let study = Set(actions.studyWritingPieces().map(\.uid))
        XCTAssertFalse(study.contains(own.uid), "the day's unsaved piece is not the study's")
        XCTAssertTrue(study.contains(heard.uid), "the sermon's unsaved piece is")
    }

    /// The study's pieces, read by identifier past the journal's, still come in the order they were saved, as the
    /// single read gave them (where the first of a uid is kept, `WritingRule.shown`, the same copy is kept), and
    /// with no sort by when made: that cost the plain launch 0.8 s of freeze in the five-year timing's round 3.
    /// The launch's move of older writing reads every piece and change once, and again only after the writing
    /// changed: at the next launch, with every record already moved, the old pass read them once per twenty records
    /// (14 reads, 2.7 s in one freeze on five years of journal).
    func testTheLaunchsMoveReadsTheWritingAgainOnlyWhenItChanged() async throws {
        let previous = Store.n2Backup
        defer { Store.n2Backup = previous }
        Store.n2Backup = true
        var sections: [PageWriting] = []
        for verse in 1...60 {
            let section = PageWriting(book: "Example", chapter: 1, start: verse, end: verse, place: .margin, height: 40)
            section.drawing = try PageWritings.encoded([DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])])
            context.insert(section)
            sections.append(section)
        }
        try context.save()

        // The first move: each twenty records it moves are saved, and the next twenty read the writing again.
        var reads = ReaderWork.count(of: "writingMoveReads")
        model.moveWritingInBackground()
        for _ in 0..<200 where sections.contains(where: { model.actions.writingPieces(place: $0.uid).isEmpty }) {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(sections.contains { model.actions.writingPieces(place: $0.uid).isEmpty }, "every record moved")
        try await settle { ReaderWork.count(of: "writingMoveReads") }
        XCTAssertEqual(ReaderWork.count(of: "writingMoveReads") - reads, 3, "read again after each save of what it moved")

        // The next launch: every record is looked at again and none has anything to move.
        let next = AppModel(library: library, context: container.mainContext,
                            defaults: UserDefaults(suiteName: "wol-journal-speed-next-" + UUID().uuidString)!, keepsArchive: false)
        reads = ReaderWork.count(of: "writingMoveReads")
        next.moveWritingInBackground()
        try await settle { ReaderWork.count(of: "writingMoveReads") }
        XCTAssertEqual(ReaderWork.count(of: "writingMoveReads") - reads, 1, "nothing changed between its pauses: one read")
        XCTAssertEqual(sections.map { model.actions.writingPieces(place: $0.uid).count }, Array(repeating: 1, count: 60), "nothing moved twice")
    }

    /// Waits until a count has stayed the same for half a second (the move's pauses are turns of the main actor).
    private func settle(_ count: () -> Int) async throws {
        var last = count(), still = 0
        for _ in 0..<200 where still < 20 {
            try await Task.sleep(for: .milliseconds(25))
            let now = count()
            still = now == last ? still + 1 : 0
            last = now
        }
    }

    /// The Journal page's two lists come from one read of the journal's records, kept until a record is saved: the
    /// Trash was read again each time the page came forward.
    func testTheJournalsListsAreOneReadKeptUntilARecordIsSaved() throws {
        let written = try journalDay("2026-12-01"), trashed = try journalDay("2026-11-30")
        try actions.trash(trashed.record)
        try context.save()
        let reads = ReaderWork.count(of: "journalRecordReads")
        XCTAssertEqual(model.journalRows().map(\.day), ["2026-12-01"])
        XCTAssertEqual(model.journalTrash().map(\.day), ["2026-11-30"])
        XCTAssertEqual(model.journalRows().map(\.day), ["2026-12-01"])
        XCTAssertEqual(ReaderWork.count(of: "journalRecordReads") - reads, 1, "one read for both lists")

        try actions.trash(trashed.record, restore: true)
        try context.save()
        XCTAssertEqual(model.journalTrash().map(\.day), [], "a record saved: read again")
        XCTAssertEqual(Set(model.journalRows().map(\.day)), ["2026-12-01", "2026-11-30"])
        XCTAssertEqual(ReaderWork.count(of: "journalRecordReads") - reads, 2)
        _ = written
    }

    /// An import from another device reads the lists again: a day trashed or restored there moves no save count here,
    /// and the kept Trash list showed it as before (the re-check's P2; old code: no read after the import).
    func testAnImportFromAnotherDeviceReadsTheJournalsListsAgain() throws {
        _ = try journalDay("2026-12-01")
        try context.save()
        model.isAppActiveForSync = { true }
        XCTAssertEqual(model.journalTrash().map(\.day), [])
        let reads = ReaderWork.count(of: "journalRecordReads")
        _ = model.journalRows()
        XCTAssertEqual(ReaderWork.count(of: "journalRecordReads") - reads, 0, "kept")
        model.handleSuccessfulSyncImport()
        _ = model.journalTrash()
        XCTAssertEqual(ReaderWork.count(of: "journalRecordReads") - reads, 1, "read again after the import")
    }

    /// The quiet moment reads the Journal page's lists, so the page coming forward reads none (old code: the warm-up
    /// left them, and the first `journalRows` after it read the records).
    func testTheQuietMomentReadsTheJournalsListsBeforeThePageComesForward() async throws {
        _ = try journalDay("2026-12-01")
        try context.save()
        UserActivity.demoInput = .distantPast
        defer { UserActivity.demoInput = nil }
        XCTAssertTrue(model.mayWarm, "a quiet moment")
        await model.warmReads()
        let reads = ReaderWork.count(of: "journalRecordReads")
        XCTAssertEqual(model.journalRows().map(\.day), ["2026-12-01"])
        XCTAssertEqual(model.journalTrash().map(\.day), [])
        XCTAssertEqual(ReaderWork.count(of: "journalRecordReads") - reads, 0, "read in the quiet moment, kept for the page")
    }

    /// A day's heading names the same day in any time zone the device is in (its date is local midnight, and the
    /// formatters are kept).
    func testADaysHeadingNamesTheSameDayInEachTimeZone() {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        for zone in ["America/Edmonton", "America/Los_Angeles", "Pacific/Auckland", "America/Edmonton"] {
            NSTimeZone.default = TimeZone(identifier: zone)!
            XCTAssertEqual(JournalDays.heading("2026-12-02", today: "2026-12-06"), "Wednesday, 2 December", zone)
            XCTAssertEqual(JournalDays.title("2026-12-02"), "Journal, 2 December 2026", zone)
        }
    }

    func testTheStudysPiecesComeInTheOrderTheyWereSaved() throws {
        let anchor = Anchor(book: "Example", chapter: 1, start: 3, end: 3, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let day = try journalDay("2026-12-02")
        // Saved newest first, one save each, sessions and journal rows between them; two share a uid.
        var saved: [String] = []
        for (offset, uid, session) in [(30.0, "c", "sermon-z"), (20.0, "b", nil), (10.0, "z", "sermon-a"), (10.0, "a", "sermon-m"), (5.0, "b", nil)] as [(Double, String, String?)] {
            let piece = WritingPiece(placeKind: "room", placeUID: "room-" + uid, anchor: anchor, space: "page-ref18",
                                     elements: [.make(stroke, kind: "stroke")], device: "test")
            piece.uid = uid
            piece.sessionUID = session
            piece.createdAt = start.addingTimeInterval(offset)
            context.insert(piece)
            context.insert(leafPiece(on: day.leaf.uid, at: day.leaf.anchor, sermon: day.record.uid, page: day.page))
            try context.save()
            saved.append(String(describing: piece.persistentModelID))
        }
        let read = actions.studyWritingPieces()
        XCTAssertEqual(read.map(\.uid), ["c", "b", "z", "a", "b"])
        XCTAssertEqual(read.map { String(describing: $0.persistentModelID) }, saved, "each copy where it was saved")
    }

    // MARK: The index, when a journal day's piece comes

    /// A journal day's piece in the context and not yet saved (a save of its page under way) builds no index:
    /// before the lane any unsaved piece did, so each save of a day's page read every piece of the study.
    func testAJournalPieceWaitingToBeSavedBuildsNoIndex() throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let day = try journalDay("2026-12-02")
        let cache = LeafMigrationCache.of(context)
        _ = cache.index(actions)
        let built = count("leafIndexBuilt")
        context.insert(leafPiece(on: day.leaf.uid, at: day.leaf.anchor, sermon: day.record.uid, page: day.page))
        XCTAssertTrue(context.hasChanges)
        _ = cache.index(actions)
        _ = actions.acceptedLeafPieces(actions.writingPieces(place: day.leaf.uid))
        XCTAssertEqual(count("leafIndexBuilt"), built, "the index stands while a day's piece waits")
        // The control: a sermon's piece waiting builds it, as it always has.
        context.rollback()
        let sermon = try actions.startSermon(title: "Another")
        context.insert(leafPiece(on: "a-leaf", at: StudyActions.onNoChapter, sermon: sermon.uid))
        _ = cache.index(actions)
        XCTAssertEqual(count("leafIndexBuilt"), built + 1, "a sermon's unsaved piece is read")
    }

    /// A save of a journal day's page (its own new piece, announced as every page's is) leaves the index, the
    /// reading and the rule's sources the very ones they were, with no piece of the day in them. Before the
    /// lane the piece was added to the reading and the sources were made again at each such save.
    func testASaveOfAJournalDaysPageKeepsTheStudysReading() throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let day = try journalDay("2026-12-02")
        let cache = LeafMigrationCache.of(context)
        _ = actions.sermonShownPieces()
        let sources = try XCTUnwrap(cache.ruleSources), walk = try XCTUnwrap(cache.sermonVisible)
        let counters = ["leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt", "sermonVisibleComputed"], before = counters.map(count)
        let drawing = DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: page(strokes: 3))
        _ = try actions.writeLeaf(day.leaf, page: day.page, baseline: [], drawing: drawing)
        XCTAssertEqual(actions.leafPages(day.leaf).first?.1.strokes.count, 3, "the page holds what was written")
        XCTAssertNotNil(cache.coverage, "the index is kept")
        XCTAssertTrue(cache.ruleSources === sources, "the rule's sources are the ones they were")
        XCTAssertEqual(cache.sermonVisible, walk, "the sermon marks' walk is kept")
        XCTAssertEqual(try XCTUnwrap(cache.reading).pieces.contains(where: \.isJournalDays), false, "the reading took no piece of the day")
        _ = actions.sermonShownPieces()
        XCTAssertEqual(counters.map(count), before, "nothing of the study was read again for the day's save")
    }

    /// A box reopened from its recovery copy (the app was killed before the save, or the page was taken up from the
    /// other device) has the unsaved page as the page it opened on and the saved page as its baseline. One stroke
    /// erased and one written leaves the same number of strokes, and the quick save took the baseline's bodies for
    /// them: the erased stroke came back and the rewritten one was lost (the lane's data-safety review, P1).
    func testAQuickSaveIsNeverTakenFromAPageTheBaselineDoesntDescribe() throws {
        let day = try journalDay("2026-12-02")
        func drawing(_ strokes: [DrawingData.Stroke]) -> DrawingData {
            DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: strokes)
        }
        let made = page(strokes: 40), a = Array(made.prefix(20)), b = made[20], rest = Array(made.dropFirst(21))
        let x = page(strokes: 1, from: 5_000)[0], s = page(strokes: 1, from: 5_001)[0]
        let saved = try actions.writeLeaf(day.leaf, page: day.page, baseline: [], drawing: drawing(a + [b] + rest))
        // The recovered box: opened on [a…, rest…, x] (b erased, x written, never saved), then s written.
        let recovered = a + rest + [x]
        _ = try actions.writeLeaf(day.leaf, page: day.page, baseline: saved, drawing: drawing(recovered + [s]), appendedTo: drawing(recovered))
        let shown = try XCTUnwrap(actions.leafPages(day.leaf).first?.1.strokes)
        let boxes = try shown.map(box), wanted = try (recovered + [s]).map(box)
        XCTAssertEqual(shown.count, 41, "a erased b written x, then s: forty-one strokes")
        XCTAssertEqual(Set(boxes.map { "\($0)" }), Set(wanted.map { "\($0)" }), "each stroke where it was drawn")
        XCTAssertFalse(try boxes.contains(box(b)), "the erased stroke stays erased")
        XCTAssertTrue(try boxes.contains(box(x)), "the stroke written before the box was reopened is kept")
        XCTAssertTrue(try boxes.contains(box(s)), "and the one written after")
        // The erased stroke the last on the page: the same count again, and only the last place differs.
        let other = try journalDay("2026-12-03")
        let first = try actions.writeLeaf(other.leaf, page: other.page, baseline: [], drawing: drawing(a + [b]))
        _ = try actions.writeLeaf(other.leaf, page: other.page, baseline: first, drawing: drawing(a + [x, s]), appendedTo: drawing(a + [x]))
        let last = try XCTUnwrap(actions.leafPages(other.leaf).first?.1.strokes).map(box)
        XCTAssertEqual(last.count, 22)
        XCTAssertFalse(try last.contains(box(b)))
        XCTAssertTrue(try last.contains(box(x)))
        // The sample itself: the page as saved matches, the page with one erased and one written does not.
        XCTAssertTrue(WritingLeaves.strokesMatch(a + [b] + rest, baseline: saved))
        XCTAssertFalse(WritingLeaves.strokesMatch(recovered, baseline: saved))
    }

    /// A study on disk with a second container on the same store: what another device's batch is to this one.
    private func studyOnDisk() throws -> (model: AppModel, second: ModelContainer) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-journal-speed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let made = AppModel(library: library, context: first.mainContext,
                            defaults: UserDefaults(suiteName: "wol-journal-speed-" + UUID().uuidString)!, keepsArchive: false)
        made.location = .init(book: "Example", chapter: 1)
        containersOnDisk += [first, second]
        return (made, second)
    }

    /// A piece committed through another container, off the main thread: only the store's counts say it arrived.
    private func arrive(_ uid: String, on leaf: String, session: String, page: String, at x: Double, through second: ModelContainer) {
        // On a thread of its own, truly off the main one: `DispatchQueue.global().sync` runs its block on the
        // caller's thread, and a save seen on the main thread is settled at once as a local save nobody
        // announced, which drops everything whatever was saved. An arrival from another device is no save of
        // a context here at all: only the store's counts tell of it.
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { done.signal() }
            let other = ModelContext(second)
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[x, 90, 0.5], [x + 10, 110, 0.7]])
            let piece = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leaf,
                                     anchor: Anchor(book: "", chapter: 0, start: 0, end: 0, sourceHash: "", quote: "", startOffset: 0, endOffset: 0),
                                     space: "drawing-1000", elements: [WritingElement.make(stroke, kind: "stroke")], device: "elsewhere")
            piece.sessionUID = session; piece.pageUID = page
            other.insert(piece)
            try? other.save()
        }
        done.wait()
    }

    /// A journal day's writing arriving from another device: the index and the study's reading stand, and
    /// the day's own page is read again with what arrived. Before the lane the count of every piece moved,
    /// and the index, the reading and every kept page went with it. A sermon's piece arriving still drops them.
    func testAJournalDaysWritingArrivingDropsOnlyTheJournalsPages() throws {
        let (model, second) = try studyOnDisk()
        let actions = model.actions, context = actions.context, cache = LeafMigrationCache.of(context)
        let sermon = try actions.startSermon(title: "Heard", passage: .init(book: "Example", chapter: 1, verse: 2))
        let heard = try actions.sermonLeaf(sermon)
        context.insert(leafPiece(on: heard.uid, at: heard.anchor, sermon: sermon.uid))
        let uid = try XCTUnwrap(JournalDays.uid("2026-12-02")), page = JournalDays.firstPage("2026-12-02")
        let record = SermonSession(uid: uid)
        context.insert(record)
        try context.save()
        let leaf = try actions.sermonLeaf(record)
        context.insert(leafPiece(on: leaf.uid, at: leaf.anchor, sermon: uid, page: page))
        try context.save()
        _ = actions.sermonShownPieces()
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.count, 1)
        XCTAssertEqual(actions.leafPages(heard).first?.1.strokes.count, 1)
        let counters = ["leafIndexBuilt", "leafRuleSourcesBuilt", "sermonVisibleComputed"]
        var before = counters.map(count)
        arrive("a-days-writing-from-elsewhere", on: leaf.uid, session: uid, page: page, at: 300, through: second)
        cache.checkArrivalsForTests()
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.count, 2, "the day's page shows what arrived")
        _ = actions.sermonShownPieces()
        XCTAssertEqual(actions.leafPages(heard).first?.1.strokes.count, 1)
        XCTAssertEqual(counters.map(count), before, "and nothing of the study was read again for it")
        // The control: a sermon's piece arriving is followed by everything, as before.
        before = counters.map(count)
        arrive("a-sermons-writing-from-elsewhere", on: heard.uid, session: sermon.uid, page: "page-1", at: 300, through: second)
        cache.checkArrivalsForTests()
        _ = actions.sermonShownPieces()
        XCTAssertEqual(counters.map(count), before.map { $0 + 1 }, "a sermon's piece arriving reads the study again")
        XCTAssertEqual(actions.leafPages(heard).first?.1.strokes.count, 2)
    }

    // MARK: A journal day's page, read from its own rows

    /// A day's page is the rule over that day alone: with nothing of the study kept, opening it builds no
    /// index, no reading and no sources, and it shows what the rule over its rows shows through an erase and
    /// the erase taken back. Before the lane it was read out of the study-wide reading, built for it.
    func testAJournalDaysPageIsReadFromItsOwnRows() throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        try seedJournal(days: 3, pieces: 4)
        let day = try journalDay("2026-12-02")
        let strokes = page(strokes: 6)
        let kept = try actions.writeLeaf(day.leaf, page: day.page, baseline: [],
                                         drawing: DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: strokes))
        XCTAssertEqual(kept.count, 6)
        let cache = LeafMigrationCache.of(context)
        cache.dropForTests()
        let counters = ["leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt"], before = counters.map(count)
        let read = try XCTUnwrap(actions.leafPages(day.leaf).first { $0.0 == day.page }?.1)
        XCTAssertEqual(read.strokes.count, 6)
        XCTAssertEqual(read.width, JournalDays.width)
        XCTAssertEqual(read.height, JournalDays.height)
        try assertSameBox(read.strokes.first, strokes[0], "the first stroke is where it was written")
        try assertSameBox(read.strokes.last, strokes[5], "and the last")
        XCTAssertEqual(actions.leafElements(day.leaf, page: day.page).map(\.id), kept.map(\.id), "the page's elements, in order")
        XCTAssertEqual(counters.map(count), before, "nothing of the study was built to open the day's page")
        // An erase, and the erase taken back, as the study-wide rule answers them for these rows.
        func ruled() -> [String] {
            WritingRule.shown(pieces: actions.fetch(WritingPiece.self).filter(WritingRule.drawable).map(WritingRule.piece),
                              changes: actions.fetch(WritingChange.self).map(WritingRule.change)).map(\.id).filter(Set(kept.map(\.id)).contains)
        }
        let removal = try XCTUnwrap(actions.removeElements([kept[2].id], place: day.leaf.uid))
        XCTAssertEqual(actions.leafElements(day.leaf).map(\.id), ruled(), "an erase is followed")
        XCTAssertEqual(actions.leafPages(day.leaf).first?.1.strokes.count, 5)
        try actions.restoreElements(undoing: removal.uid, place: day.leaf.uid)
        XCTAssertEqual(actions.leafElements(day.leaf).map(\.id), ruled(), "and its return")
        XCTAssertEqual(actions.leafPages(day.leaf).first?.1.strokes.count, 6)
    }

    // MARK: A turn of the page

    /// With 400 journal days in the study, asking what could mark a chapter and which leaves stand on it reads
    /// a handful of rows: the chapter's own. Before the lane the candidates read every leaf and every sermon
    /// record (800 rows here, a day's two more every day), and the chapter's leaves read every leaf and asked
    /// for each one's record.
    func testATurnOfThePageReadsNoJournalDaysRows() throws {
        let heard = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        try seedJournal(days: 400, pieces: 20)
        StudyActions.markRowsRead = 0
        XCTAssertFalse(actions.sermonMarkCandidates(book: "Other", chapter: 3), "nothing stands on this chapter")
        XCTAssertEqual(StudyActions.markRowsRead, 0, "and no leaf or record was read to learn it")
        XCTAssertTrue(actions.sermonMarkCandidates(book: "Example", chapter: 1), "the sermon's chapter")
        XCTAssertLessThanOrEqual(StudyActions.markRowsRead, 3, "the sermon's leaf and record, and no journal day's")
        XCTAssertEqual(actions.sermonMarkBlocks(book: "Example", chapter: 1).map(\.sermonUID), [heard.uid])
        XCTAssertFalse(actions.sermonMarkCandidates(book: "", chapter: 0), "400 leaves on no chapter are no candidates")
        XCTAssertEqual(actions.leaves(book: "Example", chapter: 1).map(\.uid), [SermonScroll.leafUID(heard.uid)], "the sermon's leaf stands on its chapter")
        XCTAssertTrue(actions.leaves(book: "", chapter: 0).isEmpty, "and no journal day's leaf stands anywhere it could be asked for")
        XCTAssertTrue(actions.leaves(book: "Other", chapter: 3).isEmpty)
    }

    // MARK: A journal day never stands on the Bible

    /// A journal day whose record was given a main passage (forced into the row: no door sets one), who cited
    /// that passage and wrote on it, and whose leaf an older build kept at the chapter: no leaf on the chapter,
    /// no mark, nothing in the verse's history, no sermon heard on it. A sermon with the same passage, citation
    /// and writing has all four. Before the lane the day's page had all four too.
    func testAJournalDayStandsOnNoChapterAndASermonDoes() throws {
        let passage = PassageRef(book: "Example", chapter: 1, verse: 2)
        let reference = History.Reference(book: "Example", chapter: 1, verse: 2)
        let day = try journalDay("2026-12-02")
        day.record.mainPassage = passage
        context.insert(SermonPassage(sermonUID: day.record.uid, passage: passage, position: 0))
        context.insert(leafPiece(on: day.leaf.uid, at: day.leaf.anchor, sermon: day.record.uid, page: day.page))
        try context.save()
        func onTheChapter() -> [String] { actions.leaves(book: "Example", chapter: 1).map(\.uid) }
        func marks() -> [String] { actions.sermonMarkBlocks(book: "Example", chapter: 1).compactMap(\.sermonUID) }
        func story() -> [String] { History.verseStory(actions.historySnapshot(), reference: reference).filter { $0.kind == "sermon" }.map(\.item) }
        func heardOnIt() -> [String] {
            SermonPrepGathered.sermonsHeard(actions.fetch(SermonSession.self), passages: actions.fetch(SermonPassage.self), passage: passage).map(\.id)
        }
        XCTAssertEqual(actions.sermonLeafAnchor(day.leaf).book, "", "the day's leaf stands on no chapter")
        XCTAssertEqual(actions.sermonLeafAnchor(day.leaf).chapter, 0)
        XCTAssertTrue(onTheChapter().isEmpty, "no leaf of the day on the chapter")
        XCTAssertTrue(marks().isEmpty, "no mark")
        XCTAssertTrue(actions.sermonMarkBlocksOfTheStudy(book: "Example", chapter: 1).isEmpty, "nor from the study's own walk")
        XCTAssertTrue(story().isEmpty, "nothing in the verse's history")
        XCTAssertTrue(heardOnIt().isEmpty, "no sermon heard on it")
        // Its leaf is never moved onto the chapter, and one an older build kept there stays off it.
        try actions.placeUnplacedSermonLeaf(day.record)
        XCTAssertEqual(day.leaf.book, "", "the leaf's own row is not moved")
        day.leaf.book = "Example"; day.leaf.chapter = 1; day.leaf.afterVerse = 2
        try context.save()
        XCTAssertTrue(onTheChapter().isEmpty, "a row kept at the chapter by an older build still shows nowhere")
        XCTAssertTrue(marks().isEmpty)
        XCTAssertFalse(actions.sermonMarkCandidates(book: "Example", chapter: 1), "and nothing of the day could mark it")
        // The control: a sermon he heard.
        let sermon = try sermonWithWriting(on: passage)
        context.insert(SermonPassage(sermonUID: sermon.uid, passage: passage, position: 0))
        try context.save()
        XCTAssertEqual(onTheChapter(), [SermonScroll.leafUID(sermon.uid)], "the sermon's leaf, and only it")
        XCTAssertEqual(marks(), [sermon.uid], "the sermon's mark")
        XCTAssertEqual(Set(story()), [sermon.uid], "the sermon in the verse's history")
        XCTAssertEqual(heardOnIt(), ["heard/" + sermon.uid], "the sermon heard on it")
    }

    // MARK: A journal day's page saves only its new strokes

    /// A day's page of 3,000 strokes, then five more: the save takes the path that checks and encodes only the
    /// five (the count the lane added says so: before it, only a study board's page took it), writes a piece
    /// holding only the five, and the page reads back whole, its first and last strokes where they were
    /// written. An erase after that takes the whole-page path and loses nothing else.
    func testAJournalDaysPageSavesOnlyWhatIsNew() throws {
        let day = try journalDay("2026-12-02")
        func drawing(_ strokes: [DrawingData.Stroke]) -> DrawingData {
            DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: strokes)
        }
        let first = page(strokes: 3_000), more = page(strokes: 5, from: 3_000)
        var appended = count("leafSavesAppended")
        let saved = try actions.writeLeaf(day.leaf, page: day.page, baseline: [], drawing: drawing(first))
        XCTAssertEqual(saved.count, 3_000)
        XCTAssertEqual(count("leafSavesAppended"), appended, "a first save is the whole page")
        let grown = try actions.writeLeaf(day.leaf, page: day.page, baseline: saved, drawing: drawing(first + more), appendedTo: drawing(first))
        XCTAssertEqual(count("leafSavesAppended"), appended + 1, "five new strokes on a day's page are saved as five")
        appended += 1
        XCTAssertEqual(grown.count, 3_005)
        XCTAssertEqual(Array(grown.prefix(3_000)).map(\.id), saved.map(\.id), "what was there keeps its identities")
        XCTAssertEqual(actions.writingPieces(place: day.leaf.uid).map { $0.elementList.count }.sorted(), [5, 3_000], "the new piece holds only the five")
        var read = try XCTUnwrap(actions.leafPages(day.leaf).first { $0.0 == day.page }?.1)
        XCTAssertEqual(read.strokes.count, 3_005, "the page reads back whole")
        XCTAssertEqual(read.width, JournalDays.width)
        XCTAssertEqual(read.height, JournalDays.height)
        try assertSameBox(read.strokes.first, first[0], "the first stroke is where it was written")
        try assertSameBox(read.strokes.last, more[4], "and the last of the five")
        // An erase: not only new strokes, so the whole page is saved, and nothing but the erased stroke goes.
        var erased = first + more
        erased.remove(at: 10)
        let after = try actions.writeLeaf(day.leaf, page: day.page, baseline: grown, drawing: drawing(erased), appendedTo: drawing(first + more))
        XCTAssertEqual(count("leafSavesAppended"), appended, "an erase takes the whole-page path")
        XCTAssertEqual(after.count, 3_004)
        XCTAssertFalse(after.map(\.id).contains(grown[10].id), "the erased stroke is gone")
        XCTAssertEqual(Set(after.map(\.id)), Set(grown.map(\.id)).subtracting([grown[10].id]), "and every other stroke is the one it was")
        read = try XCTUnwrap(actions.leafPages(day.leaf).first { $0.0 == day.page }?.1)
        XCTAssertEqual(read.strokes.count, 3_004)
        try assertSameBox(read.strokes.first, first[0], "the first stroke still where it was")
        try assertSameBox(read.strokes.last, more[4], "and the last")
        // A sermon's page keeps the whole-page save in this lane.
        let sermon = try actions.startSermon(title: "Heard")
        let leaf = try actions.sermonLeaf(sermon)
        let base = try actions.writeLeaf(leaf, page: "a-page", baseline: [], drawing: drawing(page(strokes: 4)))
        _ = try actions.writeLeaf(leaf, page: "a-page", baseline: base, drawing: drawing(page(strokes: 5)), appendedTo: drawing(page(strokes: 4)))
        XCTAssertEqual(count("leafSavesAppended"), appended, "a sermon's page is saved whole")
    }

    /// The page's limits are the whole page's on the short path too: a page pushed past the strokes a drawing
    /// holds is refused, and nothing is written.
    func testTheShortSaveKeepsThePagesLimit() throws {
        let day = try journalDay("2026-12-02")
        func drawing(_ strokes: [DrawingData.Stroke]) -> DrawingData {
            DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: strokes)
        }
        let full = page(strokes: DrawingFormat.maxStrokes), one = page(strokes: 1, from: DrawingFormat.maxStrokes)
        let saved = try actions.writeLeaf(day.leaf, page: day.page, baseline: [], drawing: drawing(full))
        let pieces = actions.writingPieces(place: day.leaf.uid).count
        XCTAssertThrowsError(try actions.writeLeaf(day.leaf, page: day.page, baseline: saved, drawing: drawing(full + one), appendedTo: drawing(full)))
        context.rollback()
        XCTAssertEqual(actions.writingPieces(place: day.leaf.uid).count, pieces, "nothing was written")
        XCTAssertEqual(actions.leafPages(day.leaf).first?.1.strokes.count, DrawingFormat.maxStrokes, "and the page is as it was")
    }

    // MARK: Handwriting

    /// A journal day's page is in the handwriting inventory as the journal's: its source is "Journal", never
    /// "Sermons", and it is named by its day. Its days are read one at a time and again only when they
    /// changed: a save elsewhere reads no day, a save of a day's page reads that day. Before the lane the page
    /// was a sermon's ("Sermons"), and every piece of every day was read at each build.
    func testAJournalDaysHandwritingIsTheJournals() async throws {
        let heard = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let old = try seedJournal(days: 40, pieces: 2)
        let day = try journalDay("2026-12-02")
        let strokes = page(strokes: 3)
        let saved = try actions.writeLeaf(day.leaf, page: day.page, baseline: [],
                                          drawing: DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: strokes))
        let held = JournalHandwritingDays.of(context)
        var inventory = model.handwritingInventory()
        let own = inventory.sources.filter(\.isJournalDays)
        XCTAssertEqual(Set(own.compactMap(\.session)).count, JournalHandwritingDays.daysHeld, "the newest days are held, a day each")
        XCTAssertTrue(own.contains { $0.session == day.record.uid }, "today's among them")
        XCTAssertFalse(own.contains { $0.session == old[0] }, "the oldest of 41 days is not")
        XCTAssertEqual(held.daysRead, JournalHandwritingDays.daysHeld, "each held day was read once")
        XCTAssertEqual(inventory.sources.filter { $0.session == heard.uid }.count, 1, "the sermon's piece is in the study's part")
        let places = try await Task.detached { [inventory] in try PieceHandwritingStore.places(inventory) }.value
        let place = try XCTUnwrap(places.first { $0.source.session == day.record.uid })
        XCTAssertEqual(place.facet, "Journal", "the journal's, not a sermon's")
        XCTAssertEqual(place.label, JournalDays.title("2026-12-02"), "named by its day")
        XCTAssertEqual(place.source.title, JournalDays.title("2026-12-02"))
        XCTAssertEqual(place.drawing.strokes.count, 3, "with what was written on it")
        XCTAssertEqual(try XCTUnwrap(places.first { $0.source.session == heard.uid }).facet, "Sermons", "a sermon's page is still a sermon's")
        XCTAssertTrue(PieceHandwritingStore.facets.contains("Journal"))
        let whole = HandwritingReadInputs(inventory)
        XCTAssertTrue(places.allSatisfy { $0.readInputs == whole }, "every place, the study's and the journal's, answers for the whole inventory")
        // A save elsewhere: the inventory is read again, and no day of the journal.
        let another = try actions.startSermon(title: "Another")
        let leaf = try actions.sermonLeaf(another)
        _ = try actions.writeLeaf(leaf, page: "a-page", baseline: [], drawing: DrawingData(width: 1900, height: 3000, paper: "plain", strokes: page(strokes: 2)))
        var read = held.daysRead
        inventory = model.handwritingInventory()
        XCTAssertEqual(held.daysRead, read, "a sermon's save reads no journal day again")
        XCTAssertTrue(inventory.sources.contains { $0.session == another.uid })
        // A save of the day's page: that day, and no other.
        _ = try actions.writeLeaf(day.leaf, page: day.page, baseline: saved,
                                  drawing: DrawingData(width: JournalDays.width, height: JournalDays.height, paper: "plain", strokes: strokes + page(strokes: 2, from: 3)))
        read = held.daysRead
        inventory = model.handwritingInventory()
        XCTAssertEqual(held.daysRead, read + 1, "the day written on is read again, alone")
        XCTAssertEqual(inventory.sources.filter { $0.session == day.record.uid }.flatMap { WritingElement.decode($0.elements) }.count, 5)
        // A day in the Trash shows nothing in the search.
        day.record.deletedAt = .now
        try context.save()
        inventory = model.handwritingInventory()
        XCTAssertFalse(inventory.sources.contains { $0.session == day.record.uid && $0.pageVisible }, "a day in the Trash is not searched")
    }
}
