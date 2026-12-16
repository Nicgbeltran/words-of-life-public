import SQLite3
import SwiftData
import XCTest

/// Lane launch-speed (2026-11-23): a chapter no sermon stands on reads none of the study's writing for its
/// sermon marks, and never loses one that the study's writing would make; the study-wide reading is built in
/// steps after the first frame; the missing-file check is answered once by whoever gets there first and kept
/// only when its scan finished; the books that are one book come from the launch's worker as they came from
/// the main thread.
@MainActor final class LaunchSpeedTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    private var containersOnDisk: [ModelContainer] = []
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }
    let zero = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-launch-speed-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    override func tearDown() async throws {
        DrawingFiles.forget()
        DrawingFiles.busyTimeout = 2000
        StudyActions.failMarkReads = false
        LeafMigrationCache.beforeCountingForTests = nil
        LeafMigrationCache.afterReadingForTests = nil
    }

    /// A study on disk with a second container on the same store: what another device's batch is to this one
    /// (rows committed by a context this model's cache hears nothing from until the main queue turns).
    private func studyOnDisk() throws -> (model: AppModel, second: ModelContainer) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-launch-speed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let made = AppModel(library: library, context: first.mainContext,
                            defaults: UserDefaults(suiteName: "wol-launch-speed-" + UUID().uuidString)!, keepsArchive: false)
        made.location = .init(book: "Example", chapter: 1)
        // A context doesn't keep its container alive.
        containersOnDisk += [first, second]
        return (made, second)
    }

    /// A sermon's piece committed through another container, off the main thread: its save's notices wait for
    /// the main queue, so until that turns only the store's counts can say it arrived.
    private func arrive(_ uid: String, through second: ModelContainer) {
        DispatchQueue.global().sync {
            let other = ModelContext(second)
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[70, 90, 0.5], [80, 110, 0.7]])
            let piece = WritingPiece(uid: uid, placeKind: "leaf", placeUID: "a-leaf-from-elsewhere",
                                     anchor: Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "", quote: "", startOffset: 0, endOffset: 0),
                                     space: "drawing-1000", elements: [WritingElement.make(stroke, kind: "stroke")], device: "elsewhere")
            piece.sessionUID = "a-sermon-from-elsewhere"; piece.pageUID = "page-1"
            other.insert(piece)
            try? other.save()
        }
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }
    /// A place the library has no chapter for: the marks ask only for a book and a chapter.
    private func elsewhere(_ book: String = "Other", _ chapter: Int = 3, verse: Int = 2) -> Anchor {
        Anchor(book: book, chapter: chapter, start: verse, end: verse, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
    }
    private let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[70, 90, 0.5], [80, 110, 0.7]])

    /// A sermon's piece on a leaf's page, as `writeSermonLeaf` makes one, at whatever leaf and anchor it is given.
    private func leafPiece(on leaf: String, at anchor: Anchor, sermon: String, page: String = "page-1") -> WritingPiece {
        let piece = WritingPiece(placeKind: "leaf", placeUID: leaf, anchor: anchor, space: "drawing-1000",
                                 elements: [.make(stroke, kind: "stroke")], device: "test")
        piece.sessionUID = sermon; piece.pageUID = page
        return piece
    }

    /// A sermon with a stroke on its own leaf, under a dropped verse.
    @discardableResult private func sermonWithWriting(on passage: PassageRef?, title: String = "Heard") throws -> SermonSession {
        let sermon = try actions.startSermon(title: title, passage: passage)
        try actions.startSermonScroll(sermon, at: zero)
        let leaf = try actions.sermonLeaf(sermon)
        context.insert(leafPiece(on: leaf.uid, at: leaf.anchor, sermon: sermon.uid))
        try context.save()
        return sermon
    }

    static let places: [(String, Int)] = [("Example", 1), ("Example", 2), ("Other", 3), ("Other", 4), ("Third", 1), ("", 0)]

    /// The rule the lane rests on, at every place: nothing could mark a chapter only when the study's writing
    /// marks nothing there, and what `sermonMarkBlocks` answers is what the study's writing answers.
    private func assertNoMarkIsLost(_ why: String = "", file: StaticString = #filePath, line: UInt = #line) {
        for (book, chapter) in Self.places {
            let whole = actions.sermonMarkBlocksOfTheStudy(book: book, chapter: chapter)
            if !actions.sermonMarkCandidates(book: book, chapter: chapter) {
                XCTAssertTrue(whole.isEmpty, "\(why): \(book) \(chapter) has a mark and nothing was said to be able to make it", file: file, line: line)
            }
            XCTAssertEqual(actions.sermonMarkBlocks(book: book, chapter: chapter).map(\.uid), whole.map(\.uid), "\(why): \(book) \(chapter)", file: file, line: line)
        }
    }
    private func marks(_ book: String, _ chapter: Int) -> [PageWritings.Block] { actions.sermonMarkBlocks(book: book, chapter: chapter) }

    // MARK: The sermon marks

    /// The chapter of a launch: no sermon stands on it, and its marks read no index, no change and no rule,
    /// in a study that has sermons elsewhere. The chapter a sermon stands on reads them as before.
    func testAChapterNoSermonStandsOnReadsNoneOfTheWriting() throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        LeafMigrationCache.of(context).dropForTests()
        let counters = ["leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt", "sermonVisibleComputed"]
        var before = counters.map(count)
        XCTAssertTrue(marks("Other", 3).isEmpty)
        XCTAssertEqual(counters.map(count), before, "nothing of the study's writing is read for a chapter no sermon stands on")
        before = counters.map(count)
        XCTAssertEqual(marks("Example", 1).count, 1, "the sermon's chapter has its mark")
        XCTAssertEqual(counters.map(count), before.map { $0 + 1 }, "and reads the writing for it, once")
        assertNoMarkIsLost()
    }

    /// The loop takes any leaf a sermon's piece names: a leaf that is no sermon's stands where its own anchor
    /// is, whatever the sermon's passage and the piece's own anchor say.
    func testASermonsPieceOnALeafThatIsNoSermons() throws {
        let sermon = try actions.startSermon(title: "Elsewhere", passage: .init(book: "Other", chapter: 4, verse: 1))
        context.insert(WritingLeaf(uid: "a-notes-leaf", anchor: try anchor(4)))
        context.insert(leafPiece(on: "a-notes-leaf", at: elsewhere("Third", 1), sermon: sermon.uid))
        try context.save()
        XCTAssertEqual(actions.sermonMarkBlocksOfTheStudy(book: "Example", chapter: 1).map(\.start), [4], "the study marks the leaf's chapter")
        XCTAssertEqual(marks("Example", 1).map(\.start), [4])
        assertNoMarkIsLost()
    }

    /// Ink on a verse dropped into the sermon from another chapter than its main passage: the mark is at the
    /// ink's own chapter (a piece on no leaf).
    func testInkOnADroppedVerseInAnotherChapter() throws {
        let sermon = try actions.startSermon(title: "Two chapters", passage: .init(book: "Other", chapter: 3, verse: 1))
        try actions.startSermonScroll(sermon, at: zero)
        let a = try anchor(2)
        let drop = try actions.dropInSermon(sermon, passage: .init(book: "Example", chapter: 1, verse: 2), anchor: a)
        try actions.writeSermonInk(sermon, drop: drop.uid, anchor: a, strokes: [InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]])])
        XCTAssertFalse(actions.sermonMarkBlocksOfTheStudy(book: "Example", chapter: 1).isEmpty, "the study marks the ink's chapter")
        XCTAssertFalse(marks("Example", 1).isEmpty)
        assertNoMarkIsLost()
    }

    /// Two rows of one leaf (two devices made it before they synced), anchored in different chapters: whichever
    /// the study takes, its chapter is one that could be marked.
    func testTwoRowsOfOneLeaf() throws {
        for newerHere in [true, false] {
            let sermon = try actions.startSermon(title: "Twice \(newerHere)", passage: .init(book: "Third", chapter: 1, verse: 1))
            let uid = "twice-\(newerHere)"
            let here = WritingLeaf(uid: uid, anchor: elsewhere("Example", 1, verse: 3), at: zero.addingTimeInterval(newerHere ? 100 : 0))
            let there = WritingLeaf(uid: uid, anchor: elsewhere("Other", 4), at: zero.addingTimeInterval(newerHere ? 0 : 100))
            context.insert(here); context.insert(there)
            context.insert(leafPiece(on: uid, at: elsewhere("", 0, verse: 0), sermon: sermon.uid))
            try context.save()
            XCTAssertEqual(actions.sermonMarkBlocksOfTheStudy(book: "Example", chapter: 1).contains { $0.sermonUID == sermon.uid }, newerHere)
            XCTAssertEqual(actions.sermonMarkBlocksOfTheStudy(book: "Other", chapter: 4).contains { $0.sermonUID == sermon.uid }, !newerHere)
            assertNoMarkIsLost("the newer row \(newerHere ? "here" : "elsewhere")")
        }
    }

    /// A sermon just begun: its leaf and its first stroke inserted and not yet saved. The mark is there at
    /// once, as the study's writing (read fresh with edits pending) has it.
    func testAPieceInsertedAndNotYetSaved() throws {
        let sermon = try actions.startSermon(title: "Just begun", passage: .init(book: "Example", chapter: 1, verse: 2))
        XCTAssertTrue(marks("Example", 1).isEmpty, "nothing written yet")
        let leaf = try actions.sermonLeaf(sermon, saving: false)
        context.insert(leafPiece(on: leaf.uid, at: leaf.anchor, sermon: sermon.uid))
        XCTAssertTrue(context.hasChanges, "not saved")
        XCTAssertEqual(actions.sermonMarkBlocksOfTheStudy(book: "Example", chapter: 1).count, 1)
        XCTAssertEqual(marks("Example", 1).count, 1, "the mark of writing not yet saved")
        assertNoMarkIsLost()
        // On no leaf at all, and in a chapter nothing saved stands on.
        let other = try actions.startSermon(title: "And ink", passage: .init(book: "Other", chapter: 3, verse: 1))
        let piece = WritingPiece(placeKind: "words", placeUID: "unsaved-ink", anchor: elsewhere("Third", 1), space: "word-em",
                                 elements: [.make(InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]]), kind: "stroke")], device: "test")
        piece.sessionUID = other.uid; piece.pageUID = "drop"
        context.insert(piece)
        XCTAssertTrue(actions.sermonMarkCandidates(book: "Third", chapter: 1), "an unsaved piece is asked of too")
        assertNoMarkIsLost("unsaved ink")
    }

    /// A piece whose leaf's row isn't here (it hasn't arrived from the other device yet) stands at its own anchor.
    func testAPieceWhoseLeafRowIsNotHere() throws {
        let sermon = try actions.startSermon(title: "Arriving", passage: .init(book: "Other", chapter: 3, verse: 1))
        context.insert(leafPiece(on: "a-leaf-not-here-yet", at: elsewhere("Example", 1, verse: 3), sermon: sermon.uid))
        try context.save()
        XCTAssertEqual(actions.sermonMarkBlocksOfTheStudy(book: "Example", chapter: 1).map(\.start), [3], "the study marks the piece's own place")
        XCTAssertEqual(marks("Example", 1).map(\.start), [3])
        assertNoMarkIsLost()
    }

    /// A sermon's main passage edited: its own leaf's mark goes with it, saved or not, and comes back with it.
    func testASermonWhosePassageWasEdited() throws {
        let sermon = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        XCTAssertEqual(marks("Example", 1).count, 1)
        sermon.mainPassage = PassageRef(book: "Other", chapter: 3, verse: 4)
        XCTAssertTrue(marks("Example", 1).isEmpty, "gone from the old chapter before the save")
        XCTAssertEqual(marks("Other", 3).map(\.start), [4], "and at the new one")
        assertNoMarkIsLost("edited, not saved")
        try context.save()
        XCTAssertEqual(marks("Other", 3).map(\.start), [4])
        assertNoMarkIsLost("edited and saved")
        sermon.mainPassage = PassageRef(book: "Example", chapter: 1, verse: 6)
        try context.save()
        XCTAssertEqual(marks("Example", 1).map(\.start), [6], "back again")
        XCTAssertTrue(marks("Other", 3).isEmpty)
        assertNoMarkIsLost("edited back")
    }

    /// A study with every way a mark is made and unmade, asked at every place after every step: nothing could
    /// mark a chapter only when the study's writing marks nothing there.
    func testNoChapterLosesAMarkInASeededStudy() throws {
        // His own leaves, with and without a passage; one deleted, one whose leaf is removed.
        let placed = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2), title: "Placed")
        assertNoMarkIsLost("a placed sermon")
        try sermonWithWriting(on: nil, title: "No passage yet")
        assertNoMarkIsLost("a sermon with no passage")
        let deleted = try sermonWithWriting(on: .init(book: "Other", chapter: 3, verse: 1), title: "Deleted")
        XCTAssertEqual(marks("Other", 3).count, 1)
        deleted.deletedAt = .now
        try context.save()
        XCTAssertTrue(marks("Other", 3).isEmpty, "a deleted sermon marks nothing")
        assertNoMarkIsLost("a deleted sermon")
        let removed = try sermonWithWriting(on: .init(book: "Other", chapter: 4, verse: 1), title: "Leaf removed")
        try XCTUnwrap(actions.leaf(SermonScroll.leafUID(removed.uid))).removedAt = .now
        try context.save()
        XCTAssertTrue(marks("Other", 4).isEmpty, "a removed leaf marks nothing")
        assertNoMarkIsLost("a removed leaf")
        // A second leaf of a sermon, at an anchor of its own; a piece on a leaf that is no sermon's; ink off any leaf.
        let second = try actions.sermonLeaf(placed, anchor: elsewhere("Third", 1, verse: 7))
        context.insert(leafPiece(on: second.uid, at: second.anchor, sermon: placed.uid, page: "page-2"))
        context.insert(WritingLeaf(uid: "a-notes-leaf", anchor: elsewhere("Example", 2, verse: 1)))
        context.insert(leafPiece(on: "a-notes-leaf", at: elsewhere("", 0, verse: 0), sermon: placed.uid, page: "page-3"))
        try context.save()
        XCTAssertEqual(marks("Third", 1).map(\.start), [7])
        XCTAssertEqual(marks("Example", 2).map(\.start), [1])
        assertNoMarkIsLost("more leaves")
        // Every stroke of the placed sermon's own leaf erased: its mark goes; taken back: it returns.
        let own = SermonScroll.leafUID(placed.uid)
        let ids = actions.fetch(WritingPiece.self, #Predicate { $0.placeUID == own }).flatMap { $0.elementList.map(\.id) }
        let removal = try XCTUnwrap(actions.removeElements(ids, place: own))
        XCTAssertTrue(marks("Example", 1).isEmpty, "erased, the page has no mark")
        assertNoMarkIsLost("an erased page")
        try actions.restoreElements(undoing: removal.uid, place: own)
        XCTAssertEqual(marks("Example", 1).count, 1, "and has it again when the erase is taken back")
        assertNoMarkIsLost("an erase taken back")
    }

    /// The read behind the candidates failing is never "nothing could mark it": the study's answer stands.
    func testAReadThatFailsSaysYes() throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        XCTAssertFalse(actions.sermonMarkCandidates(book: "Other", chapter: 3))
        StudyActions.failMarkReads = true
        XCTAssertTrue(actions.sermonMarkCandidates(book: "Other", chapter: 3), "a failed read says yes")
        XCTAssertEqual(marks("Example", 1).count, 1, "and the study's writing answers")
        XCTAssertTrue(marks("Other", 3).isEmpty)
        assertNoMarkIsLost("reads failing")
    }

    /// A sermon's ink on a book's page whose book and chapter happen to be the Bible chapter's: it could be a
    /// mark as far as the rows say, and the study's writing says it isn't (a mark stands on NASB95 only).
    func testAPieceOnABooksPageAtTheSameBookAndChapterMakesNoMark() throws {
        let sermon = try actions.startSermon(title: "On a book", passage: .init(book: "Other", chapter: 3, verse: 1))
        let onABook = Anchor(resource: "book:a-book", book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        let piece = WritingPiece(placeKind: "words", placeUID: "ink-on-a-book", anchor: onABook, space: "word-em",
                                 elements: [.make(InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]]), kind: "stroke")], device: "test")
        piece.sessionUID = sermon.uid; piece.pageUID = "drop"
        context.insert(piece)
        try context.save()
        XCTAssertTrue(actions.sermonMarkCandidates(book: "Example", chapter: 1), "the rows can't rule it out")
        XCTAssertTrue(marks("Example", 1).isEmpty, "the study's writing does: no mark for a book's page")
        assertNoMarkIsLost()
    }

    // MARK: The reading, after the first frame

    /// What the first layout no longer builds on a plain chapter is built after the frame in steps, each a pass
    /// of its own: something else on the main thread gets its turn between the index and the reading.
    func testTheReadingIsBuiltInStepsAfterTheFrame() async throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let cache = LeafMigrationCache.of(context)
        cache.dropForTests()
        XCTAssertTrue(marks("Other", 3).isEmpty)
        XCTAssertNil(cache.coverage, "the launch's first layout left it unbuilt")
        var seen: Set<String> = []
        let watching = Task { @MainActor in
            while !Task.isCancelled {
                seen.insert([cache.coverage != nil, cache.changes != nil, cache.reading != nil, cache.ruleSources != nil].map { $0 ? "1" : "0" }.joined())
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        let built = ["leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt"].map(count)
        await model.readWritingInSteps()
        watching.cancel()
        XCTAssertNotNil(cache.coverage); XCTAssertNotNil(cache.reading); XCTAssertNotNil(cache.ruleSources)
        XCTAssertEqual(["leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt"].map(count), built.map { $0 + 1 }, "each built once")
        for between in ["1000", "1100", "1110"] { XCTAssertTrue(seen.contains(between), "a turn for others after step \(between); saw \(seen.sorted())") }
        // Kept: the same again builds nothing, and the sermon's chapter finds it there.
        await model.readWritingInSteps()
        XCTAssertEqual(marks("Example", 1).count, 1)
        XCTAssertEqual(["leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt"].map(count), built.map { $0 + 1 })
    }

    /// The hold's end runs the steps before the upkeep, and a save between two steps is followed: what is kept
    /// at the end is the study as it is then.
    func testTheStepsFollowASaveBetweenThem() async throws {
        let sermon = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let cache = LeafMigrationCache.of(context)
        cache.dropForTests()
        let steps = Task { @MainActor in await model.readWritingInSteps() }
        // Between the steps: a second stroke on the sermon's page, saved.
        while cache.coverage == nil { try await Task.sleep(for: .milliseconds(1)) }
        let leaf = try actions.sermonLeaf(sermon)
        context.insert(leafPiece(on: leaf.uid, at: leaf.anchor, sermon: sermon.uid, page: "page-2"))
        try context.save()
        await steps.value
        let kept = try XCTUnwrap(cache.ruleSources).rows.count
        XCTAssertEqual(kept, actions.readableWritingPieces().count, "the stroke saved between two steps is in what was kept")
        XCTAssertEqual(marks("Example", 1).count, 2, "and has its mark")
    }

    /// The walk is the last step: after the steps, his first turn to a chapter a sermon could mark builds
    /// nothing (every launch's first layout used to leave the visible set kept; four steps left it to that turn).
    func testAfterTheStepsAChapterASermonCouldMarkBuildsNothing() async throws {
        try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        LeafMigrationCache.of(context).dropForTests()
        XCTAssertTrue(marks("Other", 3).isEmpty, "the launch's chapter: nothing read")
        await model.readWritingInSteps()
        let counters = ["sermonVisibleComputed", "sermonShownPiecesComputed", "leafIndexBuilt", "writingChangesFetched", "leafRuleSourcesBuilt"]
        let before = counters.map(count)
        XCTAssertEqual(marks("Example", 1).count, 1, "Sunday's passage")
        XCTAssertEqual(counters.map(count), before, "its marks are a read of what the steps kept")
    }

    /// A page's own announced save (a stroke kept as the Pencil lifts) between two steps is patched into what
    /// is kept, not dropped, and what the steps end with is the study as it is: after the index, after the
    /// changes, after the reading.
    func testAnAnnouncedSaveBetweenTheStepsIsInWhatIsKept() async throws {
        let sermon = try sermonWithWriting(on: .init(book: "Example", chapter: 1, verse: 2))
        let leaf = try actions.sermonLeaf(sermon), cache = LeafMigrationCache.of(context)
        for after in 1...3 {
            cache.dropForTests()
            let patched = count("leafCachePatched")
            let steps = Task { @MainActor in await model.readWritingInSteps() }
            func built() -> [Bool] { [cache.coverage != nil, cache.changes != nil, cache.reading != nil, cache.ruleSources != nil] }
            while !built()[after - 1] { try await Task.sleep(for: .milliseconds(1)) }
            XCTAssertFalse(built()[after], "between step \(after) and the next")
            context.insert(leafPiece(on: leaf.uid, at: leaf.anchor, sermon: sermon.uid, page: "page-after-\(after)"))
            actions.announceWritingSave(place: leaf.uid)
            try context.save()
            XCTAssertEqual(count("leafCachePatched"), patched + 1, "after step \(after): patched, not dropped")
            await steps.value
            let kept = try XCTUnwrap(cache.ruleSources).rows.map(\.uid).sorted()
            XCTAssertEqual(kept, actions.readableWritingPieces().map(\.uid).sorted(), "after step \(after): what is kept is every piece there is")
            let keptMarks = marks("Example", 1).map(\.uid)
            XCTAssertEqual(keptMarks.count, 1 + after, "after step \(after): the new page has its mark")
            cache.dropForTests()
            XCTAssertEqual(marks("Example", 1).map(\.uid), keptMarks, "after step \(after): as a rebuild has it")
        }
    }

    /// Another device's batch committing between two steps, noticed only by the store's counts (the arrival
    /// check): what the steps end with holds it.
    func testABatchArrivingBetweenTheStepsIsInWhatIsKept() async throws {
        let (model, second) = try studyOnDisk()
        let actions = model.actions, context = actions.context, cache = LeafMigrationCache.of(context)
        context.insert(leafPiece(on: "a-leaf", at: elsewhere("Example", 1), sermon: "a-sermon"))
        try context.save()
        for after in 1...3 {
            cache.dropForTests()
            let steps = Task { @MainActor in await model.readWritingInSteps() }
            func built() -> [Bool] { [cache.coverage != nil, cache.changes != nil, cache.reading != nil, cache.ruleSources != nil] }
            while !built()[after - 1] { try await Task.sleep(for: .milliseconds(1)) }
            XCTAssertFalse(built()[after], "between step \(after) and the next")
            arrive("arrived-after-\(after)", through: second)
            cache.checkArrivalsForTests()
            await steps.value
            let kept = try XCTUnwrap(cache.ruleSources).rows.map(\.uid).sorted()
            XCTAssertTrue(kept.contains("arrived-after-\(after)"), "after step \(after): the batch is in what is kept")
            XCTAssertEqual(kept, actions.readableWritingPieces().map(\.uid).sorted(), "after step \(after)")
        }
    }

    /// A batch that commits as the index is counting the study's rows, the index not built before: the reading
    /// made in that same build holds it. The reading's rows were fetched before the index counted, so the
    /// batch was counted and absent, and no arrival check ever dropped the reading.
    func testABatchArrivingAsTheIndexCountsIsInTheReading() throws {
        let (model, second) = try studyOnDisk()
        let actions = model.actions, context = actions.context, cache = LeafMigrationCache.of(context)
        context.insert(leafPiece(on: "a-leaf", at: elsewhere("Example", 1), sermon: "a-sermon"))
        try context.save()
        cache.dropForTests()
        XCTAssertNil(cache.coverage, "the index isn't built")
        var arrived = false
        LeafMigrationCache.beforeCountingForTests = { [self] in
            guard !arrived else { return }
            arrived = true
            arrive("arrived-as-it-counted", through: second)
        }
        // Built without the main queue turning: the other container's notices haven't been heard.
        XCTAssertFalse(actions.acceptedLeafReading().pieces.isEmpty)
        XCTAssertTrue(arrived)
        LeafMigrationCache.beforeCountingForTests = nil
        cache.checkArrivalsForTests()
        XCTAssertTrue(actions.acceptedLeafReading().pieces.contains { $0.uid == "arrived-as-it-counted" }, "counted, and in the reading")
        XCTAssertEqual(actions.acceptedLeafRuleSources().rows.map(\.uid).sorted(), actions.readableWritingPieces().map(\.uid).sorted())
    }

    /// And one that commits once the pieces are read, whose rows the same call hands to the reading (lane ipad-2x).
    func testABatchCommittingAfterTheIndexReadsThePiecesIsInTheNextReading() throws {
        let (model, second) = try studyOnDisk()
        let actions = model.actions, context = actions.context, cache = LeafMigrationCache.of(context)
        context.insert(leafPiece(on: "a-leaf", at: elsewhere("Example", 1), sermon: "a-sermon"))
        try context.save()
        cache.dropForTests()
        XCTAssertNil(cache.coverage, "the index isn't built")
        var arrived = false
        LeafMigrationCache.afterReadingForTests = { [self] in
            guard !arrived else { return }
            arrived = true
            arrive("arrived-after-it-read", through: second)
        }
        // Built without the main queue turning: the other container's notices haven't been heard.
        XCTAssertFalse(actions.acceptedLeafReading().pieces.isEmpty)
        XCTAssertTrue(arrived)
        LeafMigrationCache.afterReadingForTests = nil
        cache.checkArrivalsForTests()
        XCTAssertTrue(actions.acceptedLeafReading().pieces.contains { $0.uid == "arrived-after-it-read" }, "not counted, so the next look reads it again")
        XCTAssertEqual(actions.acceptedLeafRuleSources().rows.map(\.uid).sorted(), actions.readableWritingPieces().map(\.uid).sorted())
    }

    // MARK: Which files are missing

    /// A table of pieces as Core Data keeps it, one row pointing at a file that isn't there.
    private func storeWithAMissingFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-launch-speed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let made = "CREATE TABLE ZWRITINGPIECE (ZUID VARCHAR, ZELEMENTS BLOB);"
            + "INSERT INTO ZWRITINGPIECE VALUES ('here', x'017b7d');"
            + "INSERT INTO ZWRITINGPIECE VALUES ('lost', x'02" + Data("0A1B2C3D-0000-4000-8000-000000000000".utf8).map { String(format: "%02x", $0) }.joined() + "00');"
        XCTAssertEqual(sqlite3_exec(db, made, nil, nil, nil), SQLITE_OK)
        return url
    }

    /// A scan that another connection's lock stops is not an answer: it says none this once, as it always did,
    /// and is not kept, so the next ask finds the missing file. Kept as "none", every later read of that piece
    /// would have gone to its bytes.
    func testAScanUnderAnotherConnectionsLockIsNotKeptAsEmpty() throws {
        let url = try storeWithAMissingFile()
        XCTAssertEqual(DrawingFiles.scan(store: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), .read(["lost"]))
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &other), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        DrawingFiles.busyTimeout = 30
        XCTAssertEqual(DrawingFiles.scan(store: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), .failed, "the lock outlasts the wait")
        XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), [])
        XCTAssertFalse(DrawingFiles.isKept(at: url, table: "ZWRITINGPIECE"), "a scan that didn't finish is never kept")
        XCTAssertEqual(sqlite3_exec(other, "COMMIT", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), ["lost"], "asked again, the file is found missing")
        XCTAssertTrue(DrawingFiles.isKept(at: url, table: "ZWRITINGPIECE"))
        // A store with no such table (another layout) has nothing to find, and that is kept: no scan per ask.
        XCTAssertEqual(DrawingFiles.scan(store: url, table: "ZDRAWING"), .unknownLayout)
        XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZDRAWING"), [])
        XCTAssertTrue(DrawingFiles.isKept(at: url, table: "ZDRAWING"))
        // A file that isn't a store at all.
        XCTAssertEqual(DrawingFiles.scan(store: url.deletingLastPathComponent().appending(path: "nothing-here.store")), .failed)
    }

    /// A store that stays locked: three scans wait out the lock, and the asks after them (one per place read,
    /// on the main thread) answer at once. Not kept as an answer, and a new launch asks again.
    func testAStoreThatStaysLockedIsNotWaitedOnAtEveryAsk() throws {
        let url = try storeWithAMissingFile()
        var other: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &other), SQLITE_OK)
        defer { sqlite3_close(other) }
        XCTAssertEqual(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        DrawingFiles.busyTimeout = 100
        let began = Date()
        for _ in 0..<12 { XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), []) }
        let took = Date().timeIntervalSince(began)
        XCTAssertGreaterThan(took, 0.28, "three scans waited for the lock")
        XCTAssertLessThan(took, 0.8, "and nine asks didn't (twelve waits are 1.2 s)")
        XCTAssertTrue(DrawingFiles.gaveUp(at: url, table: "ZWRITINGPIECE"))
        XCTAssertFalse(DrawingFiles.isKept(at: url, table: "ZWRITINGPIECE"), "given up on, never kept as none missing")
        XCTAssertFalse(DrawingFiles.gaveUp(at: url, table: "ZDRAWING"), "one table's failures are its own")
        XCTAssertEqual(sqlite3_exec(other, "COMMIT", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), [], "for this launch, as a scan that didn't finish answers")
        // The next launch asks afresh.
        DrawingFiles.forget()
        XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), ["lost"])
        // A failure or two, then a scan that finishes: counted from nothing again.
        DrawingFiles.forget()
        XCTAssertEqual(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
        DrawingFiles.busyTimeout = 10
        for _ in 0..<2 { XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), []) }
        XCTAssertEqual(sqlite3_exec(other, "COMMIT", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), ["lost"])
        XCTAssertFalse(DrawingFiles.gaveUp(at: url, table: "ZWRITINGPIECE"))
    }

    /// The worker and whoever asks beside it get one answer, the whole one, however they meet at the lock.
    func testTheWorkerAndTheMainThreadGetOneAnswer() async throws {
        let url = try storeWithAMissingFile()
        for round in 0..<200 {
            DrawingFiles.forget()
            let worker = Task.detached(priority: .userInitiated) { DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS") }
            if round % 2 == 0 { await Task.yield() }
            XCTAssertEqual(DrawingFiles.missing(at: url, table: "ZWRITINGPIECE", column: "ZELEMENTS"), ["lost"], "round \(round): never a default")
            let found = await worker.value
            XCTAssertEqual(found, ["lost"], "round \(round)")
        }
    }

    /// The launch's own start of it, on a store on disk: begun from the container's URL, and the answer the
    /// model then asks for is the kept one.
    func testTheCheckBegunAsTheStoreOpens() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-launch-speed-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let onDisk = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let study = StudyActions(context: onDisk.mainContext)
        _ = try study.addPiece(placeKind: "words", place: "ink", anchor: try anchor(2), space: "word-em", elements: [])
        DrawingFiles.begin(onDisk)
        XCTAssertEqual(DrawingFiles.missingPieces(in: onDisk.mainContext), [], "asked at once: the worker's answer or its own, never a guess")
        for _ in 0..<400 where !(DrawingFiles.isKept(at: url, table: "ZWRITINGPIECE") && DrawingFiles.isKept(at: url, table: "ZDRAWING")) {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(DrawingFiles.isKept(at: url, table: "ZWRITINGPIECE"))
        XCTAssertTrue(DrawingFiles.isKept(at: url, table: "ZDRAWING"), "the drawings' check too")
        XCTAssertEqual(study.readableWritingPieces().count, 1)
        // A store in memory has no file to scan and begins nothing.
        DrawingFiles.begin(container)
        XCTAssertEqual(DrawingFiles.missingPieces(in: context), [])
    }

    // MARK: Worked out once

    /// The worker began it; whoever asks meanwhile waits for it, and it is worked out once.
    func testAValueWarmedOnceIsWorkedOutOnceAndWaitedFor() async {
        final class Times: @unchecked Sendable { let lock = NSLock(); var count = 0; func add() { lock.lock(); count += 1; lock.unlock() } }
        let times = Times(), warmed = WarmedOnce<[String: String]>()
        XCTAssertFalse(warmed.isMade)
        let began = DispatchSemaphore(value: 0)
        let worker = Task.detached(priority: .userInitiated) {
            warmed.value { began.signal(); Thread.sleep(forTimeInterval: 0.05); times.add(); return ["vault:a": "book:a"] }
        }
        began.wait()
        let asked = warmed.value { times.add(); return ["never": "this"] }
        XCTAssertEqual(asked, ["vault:a": "book:a"], "the worker's, waited for")
        let made = await worker.value
        XCTAssertEqual(made, asked)
        XCTAssertEqual(times.count, 1)
        XCTAssertTrue(warmed.isMade)
    }

    /// The books that are one book, from the launch's worker or from the first to ask: the map it always was.
    func testTheAliasMapIsTheSameFromTheWorker() async throws {
        let truth = Catalog.aliasMap(shelf: model.shelf)
        model.warmAliases()
        XCTAssertEqual(model.bookAliases, truth)
        for _ in 0..<400 where !model.aliasWarm.isMade { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(model.aliasWarm.isMade)
        // A model nobody warmed works it out when asked, as before.
        let cold = AppModel(library: library, context: context, defaults: UserDefaults(suiteName: "wol-launch-speed-" + UUID().uuidString)!, keepsArchive: false)
        XCTAssertEqual(cold.bookAliases, truth)
    }
}
