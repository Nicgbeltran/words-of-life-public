import SwiftData
import XCTest

/// Lane page-move-freeze (docs/lanes/page-move-freeze.md): "it freezes before it lets me move" (2026-11-04), and
/// `SpeedUITests`' "page move freeze" at its 0.5 s limit through four landings (2026-12-02 to 12-05). The stall
/// was the save of the page he had just written on, and most of that save was the study's leaf index built
/// again on the main thread: every piece of writing and every note revision in the study read, to be told that
/// the page's own rows are accepted, which they are whatever the index holds.
///
/// No test here is a time bound: the Mac that runs them is loaded. Each is held by what was read
/// (`ReaderWork`'s "leafIndexBuilt" and "everyPieceFetches"), and by the page holding what was written.
@MainActor final class PageMoveFreezeTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-page-move-freeze-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    override func tearDown() async throws {
        DrawingFiles.forget()
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }

    private func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7]])
    }

    private func page(_ strokes: [DrawingData.Stroke]) -> DrawingData {
        DrawingData(height: 3000, paper: "plain", strokes: strokes)
    }

    /// A sermon begun and its box open, as the Sermon button leaves them.
    private func sermonBox() throws -> (sermon: SermonSession, controller: DrawingController) {
        let sermon = try XCTUnwrap(model.startNewSermon())
        let controller = DrawingController()
        model.activeDrawing = controller
        return (sermon, controller)
    }

    // MARK: A sermon page's save reads none of the study

    /// The save of a sermon's page after the leaf index was dropped (a batch arrived from another device, or a
    /// save that isn't this page's own landed: the typed words beside the page, a note): the page's rows are what
    /// he wrote in the box, which the index accepts without being asked, so it isn't built for them.
    ///
    /// On the code before the lane each such save built the index: every piece and every note revision of the
    /// study, read on the main thread while the page waited to move.
    func testASermonPagesSaveBuildsNoIndexAfterItWasDropped() throws {
        let (sermon, _) = try sermonBox()
        var strokes = [stroke(100, 200)]
        XCTAssertTrue(model.keepLeafDrawing(page(strokes), close: false), model.problem ?? "")
        let cache = LeafMigrationCache.of(context)
        for n in 0..<3 {
            cache.dropForTests()
            let built = count("leafIndexBuilt"), every = count("everyPieceFetches")
            strokes.append(stroke(100, 300 + Double(n) * 80))
            XCTAssertTrue(model.keepLeafDrawing(page(strokes), close: false), model.problem ?? "")
            XCTAssertEqual(count("leafIndexBuilt") - built, 0, "save \(n + 2): the study's index isn't built for a page of his own writing")
            XCTAssertEqual(count("everyPieceFetches") - every, 0, "save \(n + 2): nor every piece of the study fetched")
        }
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == pageUID }?.1.strokes.count, 4, "every stroke kept")
    }

    /// A sermon's first writing: its leaf is made in the same save, so the leaf and then the page's first piece
    /// wait in the context while the save looks at the page's rows. With writing waiting, every ask of the index
    /// builds it again: before the lane the first save of every sermon built it more than once.
    func testASermonsFirstSaveBuildsNoIndex() throws {
        let (sermon, _) = try sermonBox()
        let cache = LeafMigrationCache.of(context)
        _ = cache.index(actions)  // built and current, as a launch's quiet moment leaves it
        let built = count("leafIndexBuilt"), every = count("everyPieceFetches")
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200), stroke(100, 300)]), close: false), model.problem ?? "")
        XCTAssertEqual(count("leafIndexBuilt") - built, 0, "the leaf and the first piece waiting to be saved build nothing")
        XCTAssertEqual(count("everyPieceFetches") - every, 0, "and no piece of the study is fetched for them")
        XCTAssertNotNil(cache.coverage, "the save was the page's own: the index made before it stands")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == pageUID }?.1.strokes.count, 2, "the first strokes kept")
    }

    // MARK: Only what the index never decides is taken without it

    private func piece(note: String?, source: String?, place: String = "a-leaf") -> WritingPiece {
        let made = WritingPiece(placeKind: "leaf", placeUID: place, anchor: StudyActions.onNoChapter, space: "drawing-1000",
                                elements: [WritingElement.make(stroke(10, 10), kind: "stroke")], noteUID: note, sourceRecordUID: source, device: "test")
        made.pageUID = "a-page"
        return made
    }

    /// The short way round is exactly `accepts`' own first test: a piece or a change that asks nothing of the index
    /// is accepted by any index, and one the index refuses is one that asks. An index that holds a moved note
    /// (its snapshot) refuses that note's pieces from a revision the snapshot doesn't hold.
    func testWhatAsksNothingOfTheIndexIsWhatEveryIndexAccepts() throws {
        let snapshot = try XCTUnwrap(LeafMoveSnapshot.read(#"{"firstPages":{},"geometries":{},"pages":{},"requiredPieces":[],"revisions":{"known":"x"},"roots":{}}"#))
        var held = LeafMigrationCache.Coverage()
        held.snapshots["moved"] = snapshot
        held.owners["late"] = ["moved"]
        let empty = LeafMigrationCache.Coverage()
        let pieces = [piece(note: nil, source: nil), piece(note: "moved", source: nil), piece(note: nil, source: "leaf-revision/late"),
                      piece(note: "moved", source: "leaf-moved/moved"), piece(note: "other", source: "leaf-revision/late"),
                      piece(note: "moved", source: "leaf-revision/late"), piece(note: "moved", source: "leaf-revision/known")]
        for row in pieces where !LeafMigrationCache.Coverage.asksTheIndex(row) {
            XCTAssertTrue(held.accepts(row), "accepted by an index that holds its note: \(row.noteUID ?? "-") \(row.sourceRecordUID ?? "-")")
            XCTAssertTrue(empty.accepts(row), "and by an empty one")
        }
        XCTAssertEqual(pieces.map(LeafMigrationCache.Coverage.asksTheIndex), [false, false, false, false, true, true, true])
        XCTAssertFalse(held.accepts(pieces[5]), "a moved note's piece from a revision its snapshot doesn't hold is refused: it asks")
        let changes = [WritingChange(placeUID: "a-leaf", action: "remove", elementIDs: ["e"], device: "test"),
                       WritingChange(placeUID: "a-leaf", action: "remove", elementIDs: ["e"], sourceRecordUID: "leaf-moved/moved", device: "test"),
                       WritingChange(placeUID: "a-leaf", action: "remove", elementIDs: ["e"], sourceRecordUID: "leaf-revision/late", device: "test")]
        for row in changes where !LeafMigrationCache.Coverage.asksTheIndex(row) {
            XCTAssertTrue(held.accepts(row)); XCTAssertTrue(empty.accepts(row))
        }
        XCTAssertEqual(changes.map(LeafMigrationCache.Coverage.asksTheIndex), [false, false, true])
        XCTAssertFalse(held.accepts(changes[2]), "a change from a revision its owner's snapshot doesn't hold is refused: it asks")
    }

    /// Rows that hold a piece from the move of a note's handwriting are still put to the index, built when it
    /// isn't there: the lane takes nothing from what the index decides.
    func testRowsFromAMoveAreStillPutToTheIndex() throws {
        let cache = LeafMigrationCache.of(context)
        _ = cache.index(actions)
        cache.dropForTests()
        var built = count("leafIndexBuilt")
        let own = [piece(note: nil, source: nil), piece(note: "a-note", source: nil)]
        XCTAssertEqual(actions.acceptedLeafPieces(own).map(\.uid), own.map(\.uid))
        XCTAssertEqual(actions.acceptedLeafPieces([]).count, 0)
        XCTAssertEqual(actions.acceptedLeafChanges([WritingChange(placeUID: "a-leaf", action: "remove", elementIDs: ["e"], device: "test")]).count, 1)
        XCTAssertEqual(count("leafIndexBuilt"), built, "his own rows: no index")
        let moved = own + [piece(note: "a-note", source: "leaf-revision/a-revision")]
        XCTAssertEqual(actions.acceptedLeafPieces(moved).map(\.uid), moved.map(\.uid), "no snapshot for the note: all accepted, by the index")
        XCTAssertEqual(count("leafIndexBuilt"), built + 1, "a row from the move asks the index")
        cache.dropForTests()
        built = count("leafIndexBuilt")
        _ = actions.acceptedLeafChanges([WritingChange(placeUID: "a-leaf", action: "remove", elementIDs: ["e"], sourceRecordUID: "leaf-revision/a-revision", device: "test")])
        XCTAssertEqual(count("leafIndexBuilt"), built + 1, "a change from the move asks the index")
    }

    // MARK: Writing from another device is still followed

    private var containersOnDisk: [ModelContainer] = []

    /// A study in a file with two containers on it: this app's, and one that stands for another device's batch.
    private func studyOnDisk() throws -> (model: AppModel, second: ModelContainer) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-page-move-freeze-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let made = AppModel(library: library, context: first.mainContext,
                            defaults: UserDefaults(suiteName: "wol-page-move-freeze-" + UUID().uuidString)!, keepsArchive: false)
        made.location = .init(book: "Example", chapter: 1)
        containersOnDisk += [first, second]
        return (made, second)
    }

    /// A piece committed through the other container on a thread of its own: no save of a context here, so only
    /// the store's counts say it arrived (as `JournalSpeedTests.arrive`).
    private func arrive(_ uid: String, on leaf: String, session: String, page: String, through second: ModelContainer) {
        let done = DispatchSemaphore(value: 0)
        let ink = stroke(400, 600)
        Thread.detachNewThread {
            defer { done.signal() }
            let other = ModelContext(second)
            let piece = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leaf,
                                     anchor: Anchor(book: "", chapter: 0, start: 0, end: 0, sourceHash: "", quote: "", startOffset: 0, endOffset: 0),
                                     space: "drawing-1000", elements: [WritingElement.make(ink, kind: "stroke")], device: "elsewhere")
            piece.sessionUID = session; piece.pageUID = page
            other.insert(piece)
            try? other.save()
        }
        done.wait()
    }

    /// The page saved with no index ever built, then a stroke for the same page arrives from another device: the
    /// arrivals check still sees the count move and the page shows it. The index's build was also where the
    /// study's rows were counted for that check; the short way round counts them when nothing has
    /// (`countIfUncounted`), so the page's own saves aren't taken for arrivals and a real one isn't missed.
    func testWritingArrivingAfterASaveWithNoIndexIsShown() throws {
        let (onDisk, second) = try studyOnDisk()
        model = onDisk
        let live = onDisk.actions.context
        let sermon = try XCTUnwrap(onDisk.startNewSermon())
        onDisk.activeDrawing = DrawingController()
        let built = count("leafIndexBuilt")
        XCTAssertTrue(onDisk.keepLeafDrawing(page([stroke(100, 200)]), close: false), onDisk.problem ?? "")
        XCTAssertTrue(onDisk.keepLeafDrawing(page([stroke(100, 200), stroke(100, 300)]), close: false), onDisk.problem ?? "")
        XCTAssertEqual(count("leafIndexBuilt"), built, "two saves of his own page, and no index")
        let cache = LeafMigrationCache.of(live)
        let leaf = try XCTUnwrap(onDisk.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(onDisk.drawing?.pageUID)
        XCTAssertEqual(onDisk.actions.leafPages(leaf).first { $0.0 == pageUID }?.1.strokes.count, 2)
        // The saves' own notices ask for the check; the rows were counted and each save's rows added, so nothing
        // reads as an arrival and what is kept stands.
        let unknown = LeafMigrationCache.unknownSaves
        cache.checkArrivalsForTests()
        _ = LeafMigrationCache.of(live)
        XCTAssertEqual(LeafMigrationCache.unknownSaves, unknown, "his own saves aren't arrivals")
        arrive("a-stroke-from-elsewhere", on: leaf.uid, session: sermon.uid, page: pageUID, through: second)
        cache.checkArrivalsForTests()
        XCTAssertEqual(onDisk.actions.leafPages(leaf).first { $0.0 == pageUID }?.1.strokes.count, 3, "the page shows what arrived")
        XCTAssertEqual(LeafMigrationCache.unknownSaves, unknown + 1, "and every kept read follows the arrival")
    }

    /// A count held from before a drop: the index built, then a save nobody announced drops it (its row is in no
    /// count), then the page saved with no index. The count is one short, so the next check reads as an arrival
    /// and drops: toward dropping, never toward keeping. A stroke that then arrives is on the page.
    func testACountHeldFromBeforeADropErrsTowardDropping() throws {
        let (onDisk, second) = try studyOnDisk()
        model = onDisk
        let live = onDisk.actions.context
        let sermon = try XCTUnwrap(onDisk.startNewSermon())
        onDisk.activeDrawing = DrawingController()
        XCTAssertTrue(onDisk.keepLeafDrawing(page([stroke(100, 200)]), close: false), onDisk.problem ?? "")
        let cache = LeafMigrationCache.of(live)
        _ = cache.index(onDisk.actions)
        live.insert(piece(note: nil, source: nil, place: "another-leaf"))
        try live.save()
        XCTAssertNil(cache.coverage, "a save nobody announced drops the index")
        let built = count("leafIndexBuilt")
        XCTAssertTrue(onDisk.keepLeafDrawing(page([stroke(100, 200), stroke(100, 300)]), close: false), onDisk.problem ?? "")
        XCTAssertEqual(count("leafIndexBuilt"), built, "the page's save builds none")
        let leaf = try XCTUnwrap(onDisk.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let pageUID = try XCTUnwrap(onDisk.drawing?.pageUID)
        let unknown = LeafMigrationCache.unknownSaves
        cache.checkArrivalsForTests()
        _ = LeafMigrationCache.of(live)
        XCTAssertEqual(LeafMigrationCache.unknownSaves, unknown + 1, "the count was short: read as an arrival, and dropped")
        XCTAssertEqual(onDisk.actions.leafPages(leaf).first { $0.0 == pageUID }?.1.strokes.count, 2)
        arrive("a-stroke-from-elsewhere", on: leaf.uid, session: sermon.uid, page: pageUID, through: second)
        cache.checkArrivalsForTests()
        XCTAssertEqual(onDisk.actions.leafPages(leaf).first { $0.0 == pageUID }?.1.strokes.count, 3, "the page shows what arrived")
    }

    // MARK: The index's build has a name in the timing log

    /// The build is one of the pass's named spans (`TimingWork.index`), so a stall it runs in says so on his
    /// devices: before the lane only the fetch of every piece inside it had a name, and half the build had none.
    func testTheIndexBuildIsNamedInItsPass() throws {
        let cache = LeafMigrationCache.of(context)
        _ = try sermonBox()
        cache.dropForTests()
        _ = TimingWork.endPass(most: TimingWork.allCases.count)
        _ = cache.index(actions)
        let pass = TimingWork.endPass(most: TimingWork.allCases.count)
        XCTAssertTrue(pass.contains { $0.work == .index }, "the build is named: \(pass.map(\.work.name))")
    }
}
