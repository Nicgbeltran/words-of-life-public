import SwiftData
import XCTest

/// Lane speed-audit, after the landing (2026-11-06): what the Mac tour on main's head still froze on.
/// A typed note's save dropped every kept read of the writing (the leaf index, every leaf's shown
/// elements and pages, 3–9 s on his study), the review queue hashed twice per comparison, and the
/// sidebar counted the Trash at every redraw.
@MainActor final class SpeedAuditTwoTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-speed-2-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7], [x + 60, y + 4, 0.6]])
    }
    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor() throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: 2, end: 2) }

    /// A typed note written, edited, filed: the leaf reads stay. Trashing it, restoring it, or a
    /// revision naming a drawing or a leaf: dropped, as before, and the pages read again say the same.
    func testATypedNotesSaveKeepsTheLeafReads() throws {
        let sermon = try actions.startSermon(), cache = LeafMigrationCache.of(container.mainContext)
        // A page written in the sermon by hand, and a page note of its own moved onto the shared leaf.
        let pageDrawing = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: [stroke(1200, 40)]))
        let pageNote = try actions.addPage(to: sermon, body: DrawingFormat.reference(pageDrawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(pageNote))
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(sermon.uid)))
        let page = DrawingData(height: 3000, paper: "plain", strokes: [stroke(20, 40), stroke(80, 100)])
        _ = try actions.writeLeaf(leaf, page: "start", baseline: [], drawing: page)
        let pages = actions.leafPages(leaf), shown = actions.leafElements(leaf)
        XCTAssertEqual(pages.count, 2)
        XCTAssertTrue(shown.contains { WritingLeaves.bounds($0)?.minX ?? 0 > 1100 }, "the page note's stroke is on the leaf")
        func reads() -> (fetched: Int, built: Int, kept: Int) { (count("writingChangesFetched"), count("leafIndexBuilt"), count("leafCacheKeptThroughNotes")) }
        var was = reads()
        let note = try actions.newNote(try anchor(), body: "A typed note")
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(actions.leafElements(leaf), shown)
        // What's kept is what a rebuild gives.
        cache.dropForTests()
        XCTAssertEqual(actions.leafElements(leaf), shown)
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        was = reads()
        _ = try actions.newNote(try anchor(), body: "Another typed note")
        XCTAssertEqual(actions.leafElements(leaf), shown)
        XCTAssertEqual(count("writingChangesFetched"), was.fetched, "a typed note's save keeps the reading (the old code fetched every change row again)")
        XCTAssertEqual(count("leafCacheKeptThroughNotes"), was.kept + 1)
        _ = try actions.edit(note, from: actions.current(note), body: "A typed note, edited")
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(count("writingChangesFetched"), was.fetched, "an edit keeps it too")
        XCTAssertEqual(count("leafCacheKeptThroughNotes"), was.kept + 2)
        // The store's remote-change notice follows every local save: the arrivals check expects the rows.
        LeafMigrationCache.of(container.mainContext).checkArrivalsForTests()
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(count("writingChangesFetched"), was.fetched, "the new note and revision rows aren't read as an arrival")
        // Trashed: dropped (a trashed contributor's strokes leave a sermon leaf).
        was = reads()
        model.trash(note.uid)
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(count("writingChangesFetched"), was.fetched + 1, "trashing a note drops the reading")
        XCTAssertEqual(count("leafCacheKeptThroughNotes"), was.kept)
        // Restored: dropped.
        was = reads()
        model.trash(note.uid, restore: true)
        XCTAssertNil(actions.note(note.uid)?.deletedAt)
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(count("writingChangesFetched"), was.fetched + 1, "restoring a note drops the reading")
        XCTAssertEqual(count("leafCacheKeptThroughNotes"), was.kept)
        // A revision naming a drawing: dropped (the index's raw pages follow the words).
        let drawing = try actions.saveDrawing(.init(width: 1300, height: 700, paper: "grid", strokes: [stroke(100, 100)]))
        _ = actions.leafPages(leaf)
        was = reads()
        _ = try actions.edit(note, from: actions.current(note), body: "With a page\n\n" + DrawingFormat.reference(drawing.uid))
        XCTAssertEqual(actions.leafPages(leaf).map(\.1), pages.map(\.1))
        XCTAssertEqual(count("writingChangesFetched"), was.fetched + 1, "a revision with a drawing drops the reading")
        XCTAssertEqual(count("leafCacheKeptThroughNotes"), was.kept)
        // The page note trashed: its strokes leave the shared leaf, as a rebuild has it (the contributor rule).
        _ = actions.leafElements(leaf)
        was = reads()
        model.trash(pageNote.uid)
        XCTAssertEqual(count("leafCacheKeptThroughNotes"), was.kept)
        let afterTrash = actions.leafElements(leaf)
        XCTAssertFalse(afterTrash.contains { WritingLeaves.bounds($0)?.minX ?? 0 > 1100 }, "the trashed page's stroke left the leaf")
        XCTAssertEqual(afterTrash.count, 2)
        cache.dropForTests()
        XCTAssertEqual(actions.leafElements(leaf), afterTrash)
    }

    /// The queue's order is the same with the hash worked out once per card.
    func testTheReviewQueuesOrderIsUnchanged() throws {
        for i in 0..<12 { _ = try actions.newNote(try anchor(), body: "Note \(i)") }
        let today = "2026-11-06"
        let items = actions.reviewItems()
        XCTAssertGreaterThanOrEqual(items.count, 12)
        let reference = items.filter { $0.state == nil }.sorted { Daily.order(today, $0.type, $0.uid) < Daily.order(today, $1.type, $1.uid) }.map(\.uid)
        let queue = actions.reviewQueue(today: today, more: 10, items: items)
        XCTAssertEqual(queue.cards.map(\.uid), Array(reference.prefix(queue.cards.count)))
        XCTAssertEqual(queue.waiting, reference.count)
    }

    /// The Trash is counted once per change of the study, not at every redraw of the sidebar.
    func testTheTrashIsCountedOncePerChange() throws {
        let note = try actions.newNote(try anchor(), body: "To the Trash")
        let was = count("trashedRead")
        XCTAssertEqual(model.trashed().count, 0)
        XCTAssertEqual(model.trashed().count, 0)
        XCTAssertEqual(count("trashedRead"), was + 1, "read once, then served (the old code fetched and sorted every time)")
        model.trash(note.uid)
        XCTAssertEqual(model.trashed().map(\.uid), [note.uid])
        XCTAssertEqual(count("trashedRead"), was + 2)
        model.trash(note.uid, restore: true)
        XCTAssertEqual(model.trashed().count, 0)
    }
}
