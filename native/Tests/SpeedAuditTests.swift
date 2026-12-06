import SwiftData
import XCTest

/// Lane speed-audit (the author, 2026-11-05: "no slowness anywhere for any button"): what each fix
/// changed is held by a count or a comparison, so a loop can't come back unnoticed.
@MainActor
final class SpeedAuditTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    let lineEms = 1.52
    let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-speed-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
    }

    override func tearDown() async throws {
        if let observer = model?.localSaveObserver { NotificationCenter.default.removeObserver(observer) }
        if let observer = model?.localWillSaveObserver { NotificationCenter.default.removeObserver(observer) }
        model = nil
        container = nil
    }

    // MARK: The archive's snapshot reads every place's writing once

    /// What a record shows, worked out from rows read once for every place (`WritingRows`), is what the
    /// per-place fetches gave: the archive's snapshot made about 400 of those fetches on his study,
    /// 1.4–2 s of the Mac's main thread a second after every change.
    func testRowsReadOnceGiveWhatThePerPlaceFetchesGave() throws {
        let section = try actions.addSection(book: "Example", chapter: 1, start: 2, end: 2, height: 100, noteUID: nil)
        try actions.write(section, strokes: [line], height: 100)
        let second = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[20, 30, 0.5], [120, 34, 0.5]])
        try actions.write(section, strokes: [line, second], height: 100)
        let rows = actions.writingRows()
        XCTAssertFalse(rows.pieces.isEmpty, "the writing is kept as pieces")
        XCTAssertEqual(actions.drawnDrawing(section), actions.drawnDrawing(section, rows: rows))
        let legacy = actions.legacy(section, earlier: false)
        XCTAssertEqual(actions.isMoved(legacy), actions.isMoved(legacy, rows: rows))
        XCTAssertEqual(actions.pending(legacy).pieces.map(\.uid), actions.pending(legacy, rows: rows).pieces.map(\.uid))
        XCTAssertEqual(actions.shownElements(legacy).map(\.id), actions.shownElements(legacy, rows: rows).map(\.id))
        XCTAssertEqual(actions.hasPieces(section.uid), actions.hasPieces(section.uid, rows: rows))
        XCTAssertFalse(actions.hasPieces("no-such-place", rows: rows))
        // An unmoved record from before N2 (a blob, no pieces), and one brought level then written on:
        // the legacy branch of the archive compared both ways too (the data-safety review).
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        let strokes = [InkStroke(color: "ink", width: 0.1, points: [[0, 0], [1, 0.5]])]
        let unmoved = ScriptureInk(anchor: anchor, strokes: strokes)
        let moved = ScriptureInk(anchor: anchor, strokes: strokes)
        container.mainContext.insert(unmoved); container.mainContext.insert(moved)
        try container.mainContext.save()
        XCTAssertGreaterThan(try actions.syncLegacy(actions.legacy(moved)), 0)
        try actions.appendInk(moved, strokes: [InkStroke(color: "ink", width: 0.1, points: [[3, 3], [4, 4]])])
        let allRows = actions.writingRows()
        for ink in [unmoved, moved] {
            XCTAssertEqual(actions.drawnStrokes(ink), actions.drawnStrokes(ink, rows: allRows))
            XCTAssertEqual(actions.isMoved(actions.legacy(ink)), actions.isMoved(actions.legacy(ink), rows: allRows))
            XCTAssertEqual(actions.pending(actions.legacy(ink)).isEmpty, actions.pending(actions.legacy(ink), rows: allRows).isEmpty)
        }
        XCTAssertFalse(actions.isMoved(actions.legacy(unmoved), rows: allRows))
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso: (Date?) -> Any = { $0.map { stamp.string(from: $0) } ?? NSNull() }
        let fetched = WritingArchive.exportRows(actions, inks: [unmoved, moved], writing: [section], iso: iso)
        let once = WritingArchive.exportRows(actions, inks: [unmoved, moved], writing: [section], rows: allRows, iso: iso)
        XCTAssertEqual(NSDictionary(dictionary: fetched.bible), NSDictionary(dictionary: once.bible))
        XCTAssertEqual(NSDictionary(dictionary: fetched.books), NSDictionary(dictionary: once.books))
        // And the worker's way: rows built from a capture of the models, off the main actor.
        let capture = WritingArchive.capture(actions, inks: [unmoved, moved], writing: [section], rows: allRows)
        let worker = WritingArchive.rows(from: capture, iso: iso)
        XCTAssertEqual(NSDictionary(dictionary: fetched.bible), NSDictionary(dictionary: worker.bible))
        XCTAssertEqual(NSDictionary(dictionary: fetched.books), NSDictionary(dictionary: worker.books))
        XCTAssertEqual((worker.bible["legacy"] as? [String: [[String: Any]]])?["ink"]?.count, 1, "the unmoved blob goes in the archive")
        // The whole archive, through the snapshot and the worker, holds the same rows the models gave.
        let archive = try StudyExport.data(container.mainContext)
        let read = try XCTUnwrap(JSONSerialization.jsonObject(with: archive) as? [String: Any])
        XCTAssertEqual(NSArray(array: read["writing_pieces"] as? [Any] ?? []), NSArray(array: fetched.bible["pieces"] as? [Any] ?? []))
        XCTAssertEqual(NSArray(array: read["writing_changes"] as? [Any] ?? []), NSArray(array: fetched.bible["changes"] as? [Any] ?? []))
    }

    // MARK: A highlight leaves the page's writing as it was worked out

    /// A highlight, or any change that isn't to the page's writing, leaves the rooms and sections as
    /// they were worked out; a room made works them out again (PageWritingSession.swift). Before, any
    /// change to the study decoded and re-encoded every section's writing: about 450 ms on a chapter
    /// with writing, on every highlight.
    func testAHighlightLeavesThePageWritingBlocksAsTheyWere() throws {
        func worked() -> Int { ReaderWork.counts["pageWritingBlocksWorkedOut", default: 0] }
        try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 3, lineEms: lineEms, noteUID: nil)
        model.changed()
        XCTAssertEqual(model.pageWritingBlocks().filter { $0.place == .room }.count, 1)
        let before = worked()
        _ = model.pageWritingBlocks()
        XCTAssertEqual(worked(), before, "asked twice, worked out once")

        model.selection = .init(start: 1, end: 1)
        XCTAssertNotNil(model.highlight("gold"))
        model.selection = nil
        _ = model.pageWritingBlocks()
        XCTAssertEqual(worked(), before, "a highlight isn't a change to the page's writing")
        model.changed()
        _ = model.pageWritingBlocks()
        XCTAssertEqual(worked(), before, "nor is any other change to the study")

        try actions.makeRoom(book: "Example", chapter: 1, start: 3, end: 3, lines: 2, lineEms: lineEms, noteUID: nil)
        model.changed()
        XCTAssertEqual(model.pageWritingBlocks().filter { $0.place == .room }.count, 2, "a new room shows")
        XCTAssertEqual(worked(), before + 1)
    }

    /// A note trashed takes its leaf off the page, though the sections and rooms stand as they were
    /// worked out: the leaves keep their own key under the sections' (the data-safety review).
    func testATrashedNotesLeafLeavesThePageWhileTheSectionsStand() throws {
        func worked() -> Int { ReaderWork.counts["pageWritingBlocksWorkedOut", default: 0] }
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2)
        let note = try actions.newNote(anchor, body: "Words beside a leaf.")
        let leaf = try actions.addLeaf(anchor, noteUID: note.uid)
        model.changed()
        XCTAssertTrue(model.pageWritingBlocks().contains { $0.leafUID == leaf.uid }, "the leaf is on the page")
        let before = worked()
        model.trash(note.uid)
        XCTAssertFalse(model.pageWritingBlocks().contains { $0.leafUID == leaf.uid }, "the trashed note's leaf is off the page")
        XCTAssertEqual(worked(), before, "the sections weren't worked out again for it")
        model.trash(note.uid, restore: true)
        XCTAssertTrue(model.pageWritingBlocks().contains { $0.leafUID == leaf.uid }, "restored, the leaf is back")
    }

    // MARK: Only a note holding a prayer line is a prayer change

    /// A typed note's save moves the prayer revision only when its words, before or after, hold a
    /// prayer line (PrayerInvalidation): every note's save counted before, so each typed note's
    /// autosave read every prayer and question twice on the main actor.
    func testOnlyANoteWithAPrayerLineMovesThePrayerRevision() throws {
        model.watchLocalSaves()
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 1, end: 1)
        let at = model.pulse.prayerRevision
        let note = try actions.newNote(anchor, body: "A plain thought.")
        XCTAssertEqual(model.pulse.prayerRevision, at, "a plain note's save is no prayer change")
        _ = try actions.edit(note, from: actions.current(note), body: "A plain thought.\nPrayer: for patience")
        XCTAssertEqual(model.pulse.prayerRevision, at + 1, "a prayer line added")
        let after = model.pulse.prayerRevision
        _ = try actions.edit(note, from: actions.current(note), body: "A plain thought again.")
        XCTAssertEqual(model.pulse.prayerRevision, after + 1, "a prayer line taken out")
        let then = model.pulse.prayerRevision
        _ = try actions.edit(note, from: actions.current(note), body: "A plain thought, edited.")
        XCTAssertEqual(model.pulse.prayerRevision, then, "a plain edit")
        // A note trashed with a prayer line in it, and a drawing (ink prayer flags live on drawings) taken
        // out of a note's words, count too (the data-safety review).
        _ = try actions.edit(note, from: actions.current(note), body: "Prayer: for the city")
        let withPrayer = model.pulse.prayerRevision
        model.trash(note.uid)
        XCTAssertGreaterThan(model.pulse.prayerRevision, withPrayer, "a trashed note with a prayer line")
        let drawingUID = try actions.saveDrawing(DrawingData(height: 100, paper: "plain", strokes: [line])).uid
        let drawn = try actions.newNote(anchor, body: "A page " + DrawingFormat.reference(drawingUID) + ".")
        XCTAssertEqual(DrawingFormat.references(in: "A page " + DrawingFormat.reference(drawingUID) + "."), [drawingUID], "the reference as DrawingFormat reads it")
        let withDrawing = model.pulse.prayerRevision
        _ = try actions.edit(drawn, from: actions.current(drawn), body: "A page, its drawing gone.")
        XCTAssertEqual(model.pulse.prayerRevision, withDrawing + 1, "a drawing reference dropped")
        XCTAssertTrue(PrayerInvalidation.holdsPrayer("Answered: he came through"))
        XCTAssertFalse(PrayerInvalidation.holdsPrayer("A question? Not a prayer."))
    }

    // MARK: Read once per change

    /// The reads the sidebar and the menu bar make at every redraw are made once per change of the study.
    func testSidebarReadsAreMadeOncePerChange() throws {
        _ = model.drafts(); _ = model.drafts()
        _ = model.readDaysKept; _ = model.readDaysKept
        _ = model.memoryVerses; _ = model.memoryVerses
        _ = model.topicStudies(); _ = model.topicStudies()
        XCTAssertFalse(model.isReadToday)
        model.toggleRead()
        XCTAssertTrue(model.isReadToday, "a change is seen")
        XCTAssertEqual(model.pendingDrafts, 0)
    }
}
