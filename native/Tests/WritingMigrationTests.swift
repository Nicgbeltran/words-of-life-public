import SwiftData
import XCTest

/// Lane N2 (docs/lanes/n2-writing-pieces.md › "How existing writing moves over"): a legacy record's
/// writing moves into pieces with nothing lost, earlier versions replayed as removals, older builds'
/// changes adopted as rows, and the legacy blob never rewritten. Synthetic strokes only.
@MainActor
final class WritingMigrationTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-migration-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
    }

    func stroke(_ n: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, n, 0.5], [160, n + 4, 0.5]])
    }

    /// A section as an older build leaves it: its writing in the blob, no pieces.
    func legacySection(_ strokes: [DrawingData.Stroke], at: Date = Date(timeIntervalSince1970: 1_000)) throws -> PageWriting {
        let section = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .margin, height: 40)
        section.drawing = try PageWritings.encoded(strokes)
        section.updatedAt = at
        container.mainContext.insert(section)
        try container.mainContext.save()
        return section
    }

    /// An older build's save: the blob rewritten, a later `updatedAt`.
    func olderBuildWrites(_ section: PageWriting, _ strokes: [DrawingData.Stroke], at seconds: Double) throws {
        section.drawing = try PageWritings.encoded(strokes)
        section.updatedAt = Date(timeIntervalSince1970: seconds)
        try container.mainContext.save()
    }

    func shown(_ section: PageWriting) -> [DrawingData.Stroke] { PageWritings.strokes(actions.drawnDrawing(section)) }
    func sourcedChanges(_ section: PageWriting) -> [WritingChange] {
        actions.writingChanges(place: section.uid).filter { $0.sourceRecordUID == section.uid }
    }

    /// The first move keeps every stroke where it was, adds content-addressed rows only, leaves the
    /// blob as it was, and a second run adds nothing.
    func testTheFirstMoveKeepsEveryStrokeAndRunsOnce() throws {
        let strokes = (0..<5).map { stroke(Double($0) * 10) }
        let section = try legacySection(strokes + [stroke(0)])  // two byte-identical strokes stay two
        let blob = section.drawing
        XCTAssertGreaterThan(try actions.syncLegacy(actions.legacy(section)), 0)
        XCTAssertEqual(shown(section), strokes + [stroke(0)])
        XCTAssertEqual(actions.writingPieces(place: section.uid).allSatisfy { $0.device == "" && $0.sourceRecordUID == section.uid }, true)
        XCTAssertEqual(try actions.syncLegacy(actions.legacy(section)), 0, "moved twice")
        XCTAssertEqual(section.drawing, blob, "the legacy blob was rewritten")
    }

    /// Two devices moving the same record make the same rows (so one each once they sync).
    func testTwoDevicesMovingOneRecordMakeTheSameRows() throws {
        let section = try legacySection([stroke(0), stroke(10)])
        let record = actions.legacy(section)
        XCTAssertEqual(WritingMigration.plan(record, sourcedPieces: [], sourcedChanges: []),
                       WritingMigration.plan(record, sourcedPieces: [], sourcedChanges: []))
    }

    /// An older build's history: erase b, erase d, Bring Back twice, erase e (each erase kept an
    /// earlier version). Moved, the page shows a b c d, e's removal stands and comes back on its own.
    func testEarlierVersionsReplayAsRemovals() throws {
        let (a, b, c, d, e) = (stroke(0), stroke(10), stroke(20), stroke(30), stroke(40))
        let section = try legacySection([a, c, d, e])
        actions.keepEarlier(section, now: Date(timeIntervalSince1970: 100), bytes: try PageWritings.encoded([a, b, c, d, e]))
        actions.keepEarlier(section, now: Date(timeIntervalSince1970: 200), bytes: try PageWritings.encoded([a, c, d, e]))
        actions.keepEarlier(section, now: Date(timeIntervalSince1970: 300), bytes: try PageWritings.encoded([a, b, c, d, e]))
        try olderBuildWrites(section, [a, b, c, d], at: 400)
        try actions.syncLegacy(actions.legacy(section))
        XCTAssertEqual(shown(section), [a, b, c, d])
        let standing = actions.standingRemovals(section.uid)
        XCTAssertEqual(standing.count, 1, "b's removal was taken back by the version after it")
        XCTAssertEqual(try actions.bringBackNewestRemovals(section), 1)
        try container.mainContext.save()
        XCTAssertEqual(Set(shown(section).map { $0.points[0][1] }), [0, 10, 20, 30, 40])
    }

    /// After the move an older build erases c, Undoes, erases c again: three rows, c not shown.
    func testAnOlderBuildsChangesAfterTheMoveAreAdopted() throws {
        let (a, b, c) = (stroke(0), stroke(10), stroke(20))
        let section = try legacySection([a, b, c])
        try actions.syncLegacy(actions.legacy(section))
        try olderBuildWrites(section, [a, b], at: 2_000)
        try actions.syncLegacy(actions.legacy(section))
        try olderBuildWrites(section, [a, b, c], at: 3_000)
        try actions.syncLegacy(actions.legacy(section))
        try olderBuildWrites(section, [a, b], at: 4_000)
        try actions.syncLegacy(actions.legacy(section))
        XCTAssertEqual(sourcedChanges(section).map(\.action).sorted(), ["remove", "remove", "restore"])
        XCTAssertEqual(shown(section), [a, b])
    }

    /// A stroke removed on an N2 build stays removed though the legacy blob (never rewritten) still
    /// holds it; the save is rows, and the blob is untouched.
    func testAStrokeRemovedOnN2StaysRemoved() throws {
        let (a, b) = (stroke(0), stroke(10))
        let section = try legacySection([a, b])
        let blob = section.drawing
        try actions.write(section, strokes: [a], height: 40, base: actions.drawnDrawing(section))
        XCTAssertEqual(shown(section), [a])
        XCTAssertEqual(try actions.syncLegacy(actions.legacy(section)), 0)
        XCTAssertEqual(shown(section), [a], "the blob brought an erased stroke back")
        XCTAssertEqual(section.drawing, blob)
        XCTAssertFalse(section.isEmpty)
    }

    /// A blob that can't be read (its file isn't here) is never read as empty: no removals.
    func testAnUnreadableBlobIsNeverARemoval() throws {
        let section = try legacySection([stroke(0)])
        try actions.syncLegacy(actions.legacy(section))
        section.drawing = Data("not a drawing".utf8)
        section.updatedAt = Date(timeIntervalSince1970: 5_000)
        XCTAssertNil(actions.legacy(section).current)
        XCTAssertEqual(try actions.syncLegacy(actions.legacy(section)), 0)
        XCTAssertTrue(sourcedChanges(section).isEmpty)
    }

    /// Ink on the words: a blob's strokes move into pieces and draw the same.
    func testInkOnTheWordsMovesAndDrawsTheSame() throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let strokes = [InkStroke(color: "ink", width: 0.1, points: [[0, 0], [1, 0.5]]), InkStroke(color: "red", width: 0.1, points: [[0, 1], [2, 1]])]
        let ink = ScriptureInk(anchor: anchor, strokes: strokes)
        container.mainContext.insert(ink)
        try container.mainContext.save()
        XCTAssertGreaterThan(try actions.syncLegacy(actions.legacy(ink)), 0)
        XCTAssertEqual(actions.drawnStrokes(ink), strokes)
        try actions.appendInk(ink, strokes: [InkStroke(color: "ink", width: 0.1, points: [[3, 3], [4, 4]])])
        XCTAssertEqual(actions.drawnStrokes(ink).count, 3)
        XCTAssertEqual(ink.inkStrokes, strokes, "the legacy blob was rewritten")
    }

    /// Saving what a place shows again adds and removes nothing, whatever digits its numbers have
    /// (a body made by JSONEncoder and one read back from the study once differed, and every save
    /// removed and re-added every stroke).
    func testSavingTheSameWritingAgainChangesNothing() throws {
        let odd = DrawingData.Stroke(tool: "pen", color: "ink", size: 2.4, points: [[10.1 + 0.2, 256.0 / 3, 0.35], [1e-7, 1e21, 0.7]])
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 40)
        try actions.write(section, strokes: [odd, stroke(10)], height: 40)
        let pieces = actions.writingPieces(place: section.uid).count
        try actions.write(section, strokes: PageWritings.strokes(section.drawn), height: 40, base: section.drawn)
        XCTAssertTrue(actions.writingChanges(place: section.uid).isEmpty, "a save of the same writing removed strokes")
        XCTAssertEqual(actions.writingPieces(place: section.uid).count, pieces)
    }

    /// Bring Back takes back a whole eraser go (each stroke is its own removal, made as it's taken),
    /// not only its last second: removals each under 3 s from the next are one erasing.
    func testBringBackTakesBackTheWholeEraserGo() {
        let t = Date(timeIntervalSince1970: 1_000)
        func removal(_ s: Double) -> WritingChange { WritingChange(placeUID: "p", action: "remove", elementIDs: ["e\(s)"], createdAt: t + s, device: "") }
        let newestFirst = [removal(20), removal(18), removal(16), removal(14), removal(8), removal(7)]
        XCTAssertEqual(StudyActions.newestRun(newestFirst).count, 4, "a six-second go comes back in one")
        XCTAssertEqual(StudyActions.newestRun(Array(newestFirst.dropFirst(4))).count, 2)
    }

    /// With no copy before the move, the sync details say so in a line of their own; the iCloud
    /// headline is left alone.
    func testTheBackupWaitingIsAQuietDetailNotTheICloudProblem() {
        var ledger = SyncLedger()
        let headline = ledger.headline(enabled: true, problem: nil, device: "Mac")
        ledger.olderWritingWaits = true
        XCTAssertEqual(ledger.headline(enabled: true, problem: nil, device: "Mac"), headline)
        XCTAssertTrue(ledger.details(enabled: true, device: "Mac").contains { $0.hasPrefix("Older writing not updated yet") })
    }

    // MARK: The data-safety review's cases

    /// Erased on the Mac (N2); the iPhone, on an older build that still shows it, adds a stroke before
    /// the move catches up: the erased stroke stays erased, drawn and after the next save.
    func testAnEraseStaysErasedWhenAnOlderBuildWritesBeforeTheMoveCatchesUp() throws {
        let (a, b, c, d) = (stroke(0), stroke(10), stroke(20), stroke(30))
        let section = try legacySection([a, b, c])
        try actions.syncLegacy(actions.legacy(section))
        try actions.write(section, strokes: [a, c], height: 40, base: section.drawn)
        try olderBuildWrites(section, [a, b, c, d], at: 5_000)
        XCTAssertEqual(Set(shown(section).map(\.points)), Set([a, c, d].map(\.points)), "the erased stroke drew again")
        try actions.write(section, strokes: shown(section), height: 40, base: section.drawn)
        XCTAssertFalse(shown(section).contains(b), "the next save made the erased stroke permanent")
        XCTAssertTrue(shown(section).contains(d))
    }

    /// Writing on N2 below the legacy blob's height: the export's drawing holds it, and a verified
    /// fresh restore takes the archive.
    func testWritingPastTheLegacyBlobsSizeStillRestores() throws {
        let low = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 300, 0.5], [1300, 320, 0.5]])
        let section = try legacySection([stroke(0)])
        XCTAssertEqual(try DrawingFormat.decode(section.drawing).height, 100)
        try actions.write(section, strokes: shown(section) + [low], height: 60, base: section.drawn)
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let back = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(PageWritings.strokes(back.drawnDrawing(try XCTUnwrap(back.pageWriting(section.uid)))).count, 2)
    }

    /// An older build erasing a moved section's last strokes writes no bytes at all: adopted, each a
    /// removal (an archive's place-only row, an empty drawing, is not).
    func testAnOlderBuildErasingTheLastStrokesIsAdopted() throws {
        let section = try legacySection([stroke(0), stroke(10)])
        try actions.syncLegacy(actions.legacy(section))
        try olderBuildWrites(section, [], at: 6_000)
        XCTAssertTrue(section.drawing.isEmpty)
        try actions.syncLegacy(actions.legacy(section))
        XCTAssertTrue(shown(section).isEmpty, "the older build's erase was undone")
        XCTAssertEqual(actions.standingRemovals(section.uid).count, 2, "each comes back on its own")
    }

    /// An earlier version an older build kept after the move, holding a stroke written and erased
    /// there before it synced: it comes in removed, and Bring Back reaches it.
    func testAnEarlierVersionArrivingAfterTheMoveIsReachedByBringBack() throws {
        let (a, x) = (stroke(0), stroke(50))
        let section = try legacySection([a])
        try actions.syncLegacy(actions.legacy(section))
        actions.keepEarlier(section, now: Date(timeIntervalSince1970: 7_000), bytes: try PageWritings.encoded([a, x]))
        try olderBuildWrites(section, [a], at: 7_001)
        try actions.syncLegacy(actions.legacy(section))
        XCTAssertEqual(shown(section), [a])
        XCTAssertGreaterThan(try actions.bringBackNewestRemovals(section), 0)
        XCTAssertTrue(shown(section).contains(x), "the late version's stroke can't be brought back")
        XCTAssertEqual(try actions.syncLegacy(actions.legacy(section)), 0, "replayed twice")
    }

    /// A room written into on N2 is kept, so an older build doesn't close it as empty.
    func testARoomWrittenOnN2IsKeptOpen() throws {
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 2, end: 2, lineEms: 1.52, keep: false)
        try actions.write(room, strokes: [stroke(10)], height: room.height)
        XCTAssertTrue(room.keep)
    }

    /// An ink group whose strokes are all in pieces this build doesn't draw (a later lane's, or not
    /// synced yet) exports `"[]"` and still restores, verified.
    func testAnInkGroupShowingNothingStillRestores() throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 4, end: 4)
        let ink = ScriptureInk(anchor: anchor, strokes: [])
        container.mainContext.insert(ink)
        try actions.addPiece(placeKind: "leaf", place: ink.uid, anchor: anchor, space: "word-em",
                             elements: [WritingElement.make(InkStroke(color: "ink", width: 0.1, points: [[0, 0], [1, 1]]), kind: "stroke")])
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertEqual(StudyActions(context: fresh.mainContext).writingPieces(place: ink.uid).count, 1)
    }

    // MARK: Codex's branch review

    func restored(_ data: Data) throws -> (ModelContainer, StudyActions) {
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        keep.append(fresh)  // a container released while its context is used traps
        return (fresh, StudyActions(context: fresh.mainContext))
    }
    var keep: [ModelContainer] = []

    /// An older build's erase not yet taken in when the backup is made: the restore takes it in too.
    func testAnEraseNotYetTakenInStillGoesOutWithTheBackup() throws {
        let (a, b) = (stroke(0), stroke(10))
        let section = try legacySection([a, b])
        try actions.syncLegacy(actions.legacy(section))
        try olderBuildWrites(section, [a], at: 8_000)
        XCTAssertEqual(shown(section), [a])
        let (fresh, back) = try restored(StudyExport.data(container.mainContext))
        XCTAssertEqual(PageWritings.strokes(back.drawnDrawing(try XCTUnwrap(back.pageWriting(section.uid)))), [a], "the erased stroke came back")
        _ = fresh
    }

    /// New writing erased to nothing restores, verified, and exports the same again.
    func testWritingErasedToNothingRestoresTheSame() throws {
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 40)
        try actions.write(section, strokes: [stroke(10)], height: 40)
        try actions.write(section, strokes: [], height: 40, base: section.drawn)
        let data = try StudyExport.data(container.mainContext)
        let (fresh, _) = try restored(data)
        let rows = { (d: Data) in ((try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["page_writing"] as? [String: Any])?["writing"] as? [[String: Any]] }
        XCTAssertEqual(rows(data)?.first?["drawing"] is NSNull, rows(try StudyExport.data(fresh.mainContext))?.first?["drawing"] is NSNull)
    }

    /// A restored section (its place only) still takes in an earlier version that arrives later, so
    /// Bring Back reaches what it holds.
    func testARestoredSectionStillTakesInALateEarlierVersion() throws {
        let (a, x) = (stroke(0), stroke(60))
        let section = try legacySection([a])
        try actions.syncLegacy(actions.legacy(section))
        let (_, back) = try restored(StudyExport.data(container.mainContext))
        let there = try XCTUnwrap(back.pageWriting(section.uid))
        back.keepEarlier(there, now: Date(timeIntervalSince1970: 9_000), bytes: try PageWritings.encoded([a, x]))
        XCTAssertGreaterThan(try back.bringBackNewestRemovals(there), 0)
        XCTAssertTrue(PageWritings.strokes(back.drawnDrawing(there)).contains(x))
    }

    /// A record whose legacy blob can't be read goes out as it is and comes back as it is.
    func testAnUnreadableBlobComesBackAsItIs() throws {
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 40)
        section.drawing = Data("not a drawing".utf8)
        try container.mainContext.save()
        let (_, back) = try restored(StudyExport.data(container.mainContext))
        XCTAssertEqual(try XCTUnwrap(back.pageWriting(section.uid)).drawing, Data("not a drawing".utf8))
    }

    /// A section whose external file is missing reads as kept, not empty, without trapping.
    func testASectionWhoseFileIsMissingIsKeptAndDoesntTrap() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n2-missing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); DrawingFiles.forget() }
        let url = folder.appending(path: "Study.store")
        var uid = ""
        do {
            let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let study = StudyActions(context: store.mainContext)
            let section = try study.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 40)
            section.drawing = try PageWritings.encoded((0..<60).map { i in
                DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: (0..<400).map { j in [10 + Double(j) * 2.3, 20 + Double(i) * 9.7, 0.5] })
            })
            try study.context.save()
            uid = section.uid
        }
        let external = folder.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA", directoryHint: .isDirectory)
        for name in try FileManager.default.contentsOfDirectory(atPath: external.path) { try FileManager.default.removeItem(at: external.appending(path: name)) }
        DrawingFiles.forget()
        let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let study = StudyActions(context: store.mainContext)
        let section = try XCTUnwrap(study.pageWriting(uid))
        XCTAssertFalse(section.isEmpty, "writing whose file is missing read as empty")
        XCTAssertNil(study.legacy(section).current, "read as empty instead of unreadable")
        XCTAssertThrowsError(try StudyExport.data(store.mainContext), "the backup left the writing out")
    }

    // MARK: The archive

    /// Export → fresh import: a moved section (with a stroke erased on N2), an unmoved one and ink
    /// with a new piece each show what they showed, nothing twice; a second export has the same rows.
    func testTheArchiveBringsEachRecordBackOnce() throws {
        let (a, b, c) = (stroke(0), stroke(10), stroke(20))
        let moved = try legacySection([a, b])
        try actions.write(moved, strokes: [a], height: 40, base: actions.drawnDrawing(moved))
        let unmoved = try legacySection([c])
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 4, end: 4)
        let ink = try actions.addInk(on: anchor, strokes: [InkStroke(color: "ink", width: 0.1, points: [[0, 0], [1, 1]])])
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let legacy = try XCTUnwrap(archive["legacy_writing"] as? [String: Any])
        XCTAssertEqual((legacy["writing"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, [unmoved.uid], "only the unmoved record's blob")
        XCTAssertFalse((archive["writing_pieces"] as? [[String: Any]] ?? []).isEmpty)

        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, library: library)
        let back = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(PageWritings.strokes(back.drawnDrawing(try XCTUnwrap(back.pageWriting(moved.uid)))), [a], "the erased stroke came back")
        XCTAssertEqual(PageWritings.strokes(back.drawnDrawing(try XCTUnwrap(back.pageWriting(unmoved.uid)))), [c])
        XCTAssertEqual(back.drawnStrokes(try XCTUnwrap(back.ink(ink.uid))).count, 1, "ink came back twice or not at all")

        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(fresh.mainContext)) as? [String: Any])
        for key in ["writing_pieces", "writing_changes"] {
            XCTAssertEqual(Set((again[key] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }),
                           Set((archive[key] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }), key)
        }
        let strokes = { (a: [String: Any]) in ((a["page_writing"] as? [String: Any])?["writing"] as? [[String: Any]] ?? []).count }
        XCTAssertEqual(strokes(again), strokes(archive))
        XCTAssertNoThrow(try WebImport.verifyRestored(data, context: fresh.mainContext))
    }

    // MARK: The copy before the move

    /// The copy before the move is the whole study: the store, its `-wal` and `-shm` (recent saves
    /// live in the -wal until SQLite checkpoints) and `.Study_SUPPORT` (large drawings live there as
    /// files). Opened on its own, the copy has every note, every stroke and the large drawing whole.
    func testTheCopyBeforeTheMoveOpensWithEveryNoteAndStroke() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n2-restore-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        // A file store kept open, as the app's is when it copies (the copy is taken before it opens,
        // but a store a crash left with a full -wal is copied just the same).
        var live: ModelContainer? = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let study = StudyActions(context: try XCTUnwrap(live).mainContext)
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        for verse in [1, 2, 4] { _ = try study.newNote(try StudyActions.anchor(in: chapter, start: verse, end: verse), body: "Note on \(verse)") }
        // Big enough that Core Data keeps it as a file in .Study_SUPPORT.
        let dense = (0..<60).map { i in
            DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: (0..<400).map { j in [10 + Double(j) * 2.3, 20 + Double(i) * 9.7, 0.5] })
        }
        let section = try study.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 40)
        section.drawing = try PageWritings.encoded(dense)
        let ink = ScriptureInk(anchor: try StudyActions.anchor(in: chapter, start: 4, end: 4),
                               strokes: [InkStroke(color: "ink", width: 0.1, points: [[0, 0], [1, 1]])])
        study.context.insert(ink)
        try study.context.save()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path + "-wal"), "no -wal to copy")
        let support = folder.appending(path: ".Study_SUPPORT", directoryHint: .isDirectory)
        XCTAssertTrue(FileManager.default.fileExists(atPath: support.path), "the drawing wasn't kept as a file")

        XCTAssertTrue(Store.copyBeforeWritingPieces(url))
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path)
        let copy = folder.appending(path: "Backups/\(try XCTUnwrap(copies.first))", directoryHint: .isDirectory)
        for name in ["Study.store", "Study.store-wal", "Study.store-shm", ".Study_SUPPORT"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: copy.appending(path: name).path), "\(name) wasn't copied")
        }
        let (sectionUID, inkUID) = (section.uid, ink.uid)
        live = nil

        let restored = try ModelContainer(for: Schema(StudySchema.models),
                                          configurations: ModelConfiguration(url: copy.appending(path: "Study.store"), cloudKitDatabase: .none))
        let back = StudyActions(context: restored.mainContext)
        XCTAssertEqual(Set(back.fetch(Note.self).map { $0.anchor.start }), [1, 2, 4], "a note is missing from the copy")
        XCTAssertEqual(PageWritings.strokes(try XCTUnwrap(back.pageWriting(sectionUID)).drawing), PageWritings.strokes(try PageWritings.encoded(dense)),
                       "the large drawing isn't whole in the copy")
        XCTAssertEqual(back.ink(inkUID)?.inkStrokes.count, 1)
    }

    /// The first N2 build copies the study before anything moves, and writes the marker only after;
    /// later launches copy nothing; a new study needs no copy.
    func testTheStudyIsCopiedOnceBeforeAnythingMoves() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n2-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        try Data("study".utf8).write(to: url)
        try Data("wal".utf8).write(to: folder.appending(path: "Study.store-wal"))
        XCTAssertTrue(Store.copyBeforeWritingPieces(url))
        let backups = try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path)
        XCTAssertEqual(backups.filter { $0.hasPrefix("before-n2-pieces-") }.count, 1)
        let copy = folder.appending(path: "Backups/\(backups[0])/Study.store")
        XCTAssertEqual(try Data(contentsOf: copy), Data("study".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: Store.n2Marker(url).path))
        XCTAssertTrue(Store.copyBeforeWritingPieces(url))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path).count, 1, "copied twice")

        let empty = folder.appending(path: "new", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertTrue(Store.copyBeforeWritingPieces(empty.appending(path: "Study.store")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.appending(path: "Backups").path))
    }
}
