import SwiftData
import XCTest

/// Lane speed-audit-15 (2026-11-08): what a card's first build no longer does on the main thread. The strokes are
/// decoded ahead on a worker, the sermon leaves share one read of the notes, and the Library's areas are counted in one pass.
@MainActor final class SpeedAuditFifteenTests: XCTestCase {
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
                         defaults: UserDefaults(suiteName: "wol-speed-15-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }

    func testAWarmedStrokeIsntDecodedAgain() throws {
        let id = "speed-15-" + UUID().uuidString
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 30, 0.7]])
        let element = WritingElement.make(stroke, kind: "stroke", id: id)
        ElementValues.warm(element)
        let decodes = count("elementDecodes")
        let read = try XCTUnwrap(ElementValues.read(element, DrawingData.Stroke.self))
        XCTAssertEqual(count("elementDecodes"), decodes, "found decoded")
        XCTAssertEqual(read, try XCTUnwrap(element.value(DrawingData.Stroke.self)), "the value as it would be decoded")
        ElementValues.warm(WritingElement(id: id + "-unknown", kind: "later-kind", body: "{}"))  // kept and drawn nowhere: nothing to decode
    }

    /// The sermon leaves share one read of the notes until a note is saved, and see what it changed.
    func testTheNotesAreReadOnceUntilOneIsSaved() throws {
        _ = try actions.newNote(try anchor(), body: "One")
        let first = try XCTUnwrap(actions.noteRowsKept())
        XCTAssertEqual(first.count, 1)
        let reads = count("everyNoteRead")
        XCTAssertEqual(actions.noteRowsKept()?.count, 1)
        XCTAssertEqual(count("everyNoteRead"), reads, "kept")
        _ = try actions.newNote(try anchor(4), body: "Two")
        XCTAssertEqual(actions.noteRowsKept()?.count, 2, "a note saved: read again")
        XCTAssertEqual(count("everyNoteRead"), reads + 1)
        context.insert(Note(anchor: try anchor(1)))
        XCTAssertNil(actions.noteRowsKept(), "unsaved edits: nothing kept")
        context.rollback()
    }

    /// A sermon's parts through the kept notes are the ones read on their own: a page with its entry, a page whose
    /// entry hasn't arrived, a page in the Trash.
    func testASermonsItemsAreTheSameFromTheKeptNotes() throws {
        let sermon = try actions.startSermon(title: "On hope")
        func page(_ body: String) throws -> Note {
            let note = Note(anchor: Anchor(resource: sermon.resource, book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "", startOffset: 0, endOffset: 0))
            context.insert(note)
            context.insert(NoteRevision(noteUID: note.uid, parentUID: nil, body: body, device: "Test"))
            return note
        }
        let entered = try page("With its entry"), waiting = try page("No entry yet"), trashed = try page("In the Trash")
        context.insert(SermonEntry(sermonUID: sermon.uid, noteUID: entered.uid, part: SermonRecord.parts[0], kind: "page", position: 1))
        context.insert(SermonEntry(sermonUID: sermon.uid, noteUID: trashed.uid, part: SermonRecord.parts[0], kind: "page", position: 2))
        trashed.deletedAt = .now
        try context.save()
        XCTAssertNotNil(waiting.uid)
        for inTrash in [false, true] {
            let own = actions.items(in: sermon, trashed: inTrash).map(\.note.uid)
            XCTAssertFalse(own.isEmpty)
            XCTAssertEqual(actions.items(in: sermon, trashed: inTrash, among: actions.noteRowsKept()).map(\.note.uid), own)
        }
    }

    /// The rows are the reading context's: a throwaway context's die with it.
    func testKeptNotesBelongToTheContextAskingForThem() throws {
        _ = try actions.newNote(try anchor(), body: "One")
        let other = ModelContext(container)
        _ = try XCTUnwrap(StudyActions(context: other).noteRowsKept())
        XCTAssertTrue(try XCTUnwrap(actions.noteRowsKept()).allSatisfy { $0.modelContext === context })
    }

    /// A long chain of replacements doesn't run out of stack on the worker, as it wouldn't on the main thread.
    func testALongChainOfReplacementsWorksOutOnTheWorker() async throws {
        let steps = 1_200
        var pieces: [WritingRule.Piece] = []
        for n in 0..<steps {
            let element = WritingElement(id: "c\(n)", kind: "stroke", body: "{}")
            pieces.append(WritingRule.Piece(uid: "p\(n)", elements: [element], replaces: n == 0 ? [:] : ["c\(n)": ["c\(n - 1)"]],
                                            createdAt: Date(timeIntervalSince1970: Double(n)), noteUID: "n", placeUID: "leaf"))
        }
        let values = WritingRule.SourceValues(pieces: pieces, changes: [], owners: WritingRule.owners(of: pieces))
        let copy = pieces
        let shown = await WritingRule.onDeepStack { WritingRule.shown(pieces: copy, values: values) }
        XCTAssertEqual(shown.count, steps, "nothing removed: every version shows")
    }

    /// The inventory read in stages is the one read at once, and a save while it's read means a fresh read.
    func testTheInventoryInStagesIsTheInventoryAtOnce() async throws {
        let leaf = WritingLeaf(uid: "speed-15-inv", anchor: try anchor(2))
        context.insert(leaf)
        let row = WritingPiece(uid: "speed-15-inv-p", placeKind: "leaf", placeUID: leaf.uid, anchor: try anchor(), space: "drawing-1000",
                               elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[1, 1, 0.5], [2, 2, 0.5]]), kind: "stroke", id: "inv-e")],
                               createdAt: .now, device: "Test")
        row.pageUID = "page-1"
        context.insert(row)
        try context.save()
        model.changed()
        let atOnce = model.handwritingInventory()
        model.handwritingInventoryCache = nil
        let pacedRead = await model.handwritingInventoryPaced()
        let paced = try XCTUnwrap(pacedRead)
        XCTAssertEqual(paced.sources.map(\.uid), atOnce.sources.map(\.uid))
        XCTAssertEqual(paced.sources.map(\.pageVisible), atOnce.sources.map(\.pageVisible))
        XCTAssertEqual(paced.changes, atOnce.changes)
        XCTAssertEqual(paced.legacyRoots, atOnce.legacyRoots)
        XCTAssertEqual(paced.ancestry, atOnce.ancestry)
        XCTAssertNotNil(model.handwritingInventoryCache, "kept, as the plain read keeps it")
    }

    /// A leaf's elements worked out on a worker are the ones worked out on the main thread, and are kept for the build.
    func testALeafsElementsOnAWorkerAreTheRulesAndAreKept() async throws {
        let leafA = WritingLeaf(uid: "speed-15-a", anchor: try anchor(2))
        context.insert(leafA)
        func stroke(_ n: Double) -> DrawingData.Stroke { DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[n, 10, 0.5], [40, 30, 0.7]]) }
        func piece(_ uid: String, page: String, at step: Double, _ ids: [String]) throws {
            let elements = ids.enumerated().map { WritingElement.make(stroke(Double($0.offset) + step), kind: "stroke", id: $0.element) }
            let row = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leafA.uid, anchor: try anchor(), space: "drawing-1000", elements: elements,
                                   createdAt: Date(timeIntervalSince1970: 1_800_000_000 + step), device: "Test")
            row.pageUID = page
            context.insert(row)
        }
        try piece("speed-15-p1", page: "page-1", at: 1, ["e1", "e2"])
        try piece("speed-15-p2", page: "page-2", at: 2, ["e3"])
        try piece("speed-15-p3", page: "page-1", at: 3, ["e4"])
        context.insert(WritingChange(uid: "speed-15-x", placeUID: leafA.uid, action: "remove", elementIDs: ["e2"], device: "Test"))
        try context.save()
        let onMain = actions.leafElements(leafA)
        let pagesOnMain = actions.leafPages(leafA)
        XCTAssertEqual(onMain.map(\.id), ["e1", "e3", "e4"])
        XCTAssertEqual(pagesOnMain.map(\.0), ["page-1", "page-2"])
        XCTAssertEqual(pagesOnMain[0].1.strokes.count, 2)
        XCTAssertEqual(pagesOnMain[1].1.strokes.count, 1)
        let cache = LeafMigrationCache.of(context)
        cache.dropForTests()
        let worked = count("leafShownOnWorker")
        await actions.prepareLeafShown(leafA)
        XCTAssertEqual(count("leafShownOnWorker"), worked + 1)
        XCTAssertEqual(cache.shown[leafA.uid], onMain, "the rule's elements")
        XCTAssertEqual(actions.leafElements(leafA), onMain)
        let pages = actions.leafPages(leafA)
        XCTAssertEqual(pages.map(\.0), pagesOnMain.map(\.0))
        XCTAssertEqual(pages.map(\.1), pagesOnMain.map(\.1), "the same pages as built on the main thread")
        await actions.prepareLeafShown(leafA)
        XCTAssertEqual(count("leafShownOnWorker"), worked + 1, "already built: nothing to do")
    }

    /// Worked out from a reading that's gone by the time it's done, it isn't kept.
    func testAnElementsResultFromAnOldReadingIsntKept() async throws {
        let leaf = WritingLeaf(uid: "speed-15-old", anchor: try anchor(2))
        context.insert(leaf)
        let row = WritingPiece(uid: "speed-15-old-p", placeKind: "leaf", placeUID: leaf.uid, anchor: try anchor(), space: "drawing-1000",
                               elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[1, 1, 0.5], [2, 2, 0.5]]), kind: "stroke", id: "old-e")],
                               createdAt: .now, device: "Test")
        row.pageUID = "page-1"
        context.insert(row)
        try context.save()
        let cache = LeafMigrationCache.of(context)
        cache.dropForTests()
        let run = Task { @MainActor in await self.actions.prepareLeafShown(leaf) }
        await Task.yield()
        cache.dropForTests()
        await run.value
        XCTAssertNil(cache.shown[leaf.uid], "a drop while it ran: nothing kept")
    }

    /// A work counts once in an area, however many of its subjects it's about, as filtering each area counts it.
    func testTheAreasAreCountedAsFilteringThemWould() {
        func subject(_ id: String, _ area: String) -> Subjects.Subject {
            Subjects.Subject(id: id, area: area, name: id, about: "", order: 0, works: 0, sections: 0, sermons: 0, documents: 0)
        }
        func work(_ id: String, _ about: [String]) -> Catalog.Work {
            var w = Catalog.Work(id: id, kind: .books, title: id, author: "", when: "", tradition: nil, fromVault: false, size: "", opens: .about("jfb"))
            w.about = Dictionary(uniqueKeysWithValues: about.map { ($0, 1.0) })
            return w
        }
        let areas = [Subjects.Area(id: "a", name: "A", about: "", subjects: [subject("a1", "a"), subject("a2", "a")]),
                     Subjects.Area(id: "b", name: "B", about: "", subjects: [subject("b1", "b")]),
                     Subjects.Area(id: "c", name: "C", about: "", subjects: [subject("c1", "c")])]
        let works = [work("one", ["a1", "a2"]), work("two", ["a2", "b1"]), work("three", ["b1"]), work("four", ["unknown"]), work("five", [])]
        let counts = Catalog.areaCounts(areas, works: works)
        for area in areas {
            let ids = Set(area.subjects.map(\.id))
            XCTAssertEqual(counts[area.id] ?? 0, works.filter { $0.about.keys.contains(where: ids.contains) }.count, area.id)
        }
        XCTAssertEqual(counts["a"], 2)
    }
}
