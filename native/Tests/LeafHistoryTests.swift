import SwiftData
import XCTest

@MainActor final class LeafHistoryTests: XCTestCase {
    private func store() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    private var anchor: Anchor { Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "synthetic", quote: "Synthetic words", startOffset: 0, endOffset: 15) }
    private func add(_ actions: StudyActions, _ leaf: WritingLeaf, id: String, x: Double = 100, parents: [String] = [], at: Double = 1) -> WritingPiece {
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, 100, 0.5], [x + 70, 120, 0.5]])
        let p = WritingPiece(uid: id, placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
            elements: [WritingElement.make(stroke, kind: "stroke", id: id)], noteUID: leaf.noteUID, replaces: [id: parents], createdAt: Date(timeIntervalSince1970: at), device: "test")
        p.pageUID = "page"; p.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])).json
        actions.context.insert(p); return p
    }
    /// 2026-11-01: the launch's prayer and question lists replayed every writing change twice per
    /// ink flag; a saved study now replays a leaf once, and any save or unsaved edit replays again.
    func testSavedLeafReplaysOnceUntilTheNextSave() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), leaf = try a.addLeaf(anchor)
        _ = add(a, leaf, id: "A"); _ = add(a, leaf, id: "B", x: 200); try a.context.save()
        let cache = LeafMigrationCache.of(a.context)
        XCTAssertEqual(a.leafElements(leaf).map(\.id).sorted(), ["A", "B"])
        XCTAssertEqual(cache.shown[leaf.uid]?.map(\.id).sorted(), ["A", "B"])
        XCTAssertEqual(a.leafElements(leaf, page: "page").map(\.id).sorted(), ["A", "B"])
        _ = add(a, leaf, id: "C", x: 300)
        XCTAssertEqual(a.leafElements(leaf).map(\.id).sorted(), ["A", "B", "C"], "an unsaved piece is shown at once")
        _ = try a.removeElements(["A"], place: leaf.uid, onlyThese: true)
        if a.context.hasChanges { try a.context.save() }
        XCTAssertNil(cache.shown[leaf.uid], "a save clears what was kept")
        XCTAssertEqual(a.leafElements(leaf).map(\.id).sorted(), ["B", "C"])
    }
    func testHistorySelectiveRemovalHidesOnlyTheNamedLeafElement() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), leaf = try a.addLeaf(anchor)
        _ = add(a, leaf, id: "A"); _ = add(a, leaf, id: "B", x: 200)
        _ = try a.removeElements(["A"], place: leaf.uid, onlyThese: true)
        XCTAssertEqual(History.placeState(a.historySnapshot(), place: leaf.uid, at: .distantFuture).map(\.id), ["B"])
        XCTAssertEqual(a.leafElements(leaf).map(\.id), ["B"])
        let page = try XCTUnwrap(a.leafPages(leaf).first?.1)
        XCTAssertEqual(WritingLeaves.bounds(page), CGRect(x: 196, y: 96, width: 78, height: 28)); XCTAssertEqual(page.width, 1300)
        XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
    }
    func testHistorySelectiveRemovalNeverPropagatesThroughReplacementAncestry() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), leaf = try a.addLeaf(anchor)
        _ = add(a, leaf, id: "A"); _ = add(a, leaf, id: "B", x: 200, parents: ["A"], at: 2); _ = add(a, leaf, id: "C", x: 300, parents: ["B"], at: 3)
        _ = try a.removeElements(["A", "B"], place: leaf.uid, onlyThese: true)
        XCTAssertEqual(History.placeState(a.historySnapshot(), place: leaf.uid, at: .distantFuture).map(\.id), ["C"])
        XCTAssertEqual(a.leafElements(leaf).map(\.id), ["C"])
        let page = try XCTUnwrap(a.leafPages(leaf).first?.1)
        XCTAssertEqual(WritingLeaves.bounds(page), CGRect(x: 296, y: 96, width: 78, height: 28)); XCTAssertEqual(page.width, 1300)
        XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
    }
    func testHistorySelectiveRemovalNeverCrossesNotesAsStandingErase() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext)
        let n = try a.newNote(anchor, body: "Source"), c = try a.newNote(anchor, body: "Copy")
        let source = try a.addLeaf(anchor, noteUID: n.uid), copy = try a.addLeaf(anchor, noteUID: c.uid)
        _ = add(a, source, id: "A")
        let p = add(a, copy, id: "copy", parents: ["A"]); p.sourceRecordUID = "leaf-revision/copy"
        _ = try a.removeElements(["A"], place: source.uid, onlyThese: true)
        XCTAssertEqual(History.placeState(a.historySnapshot(), place: copy.uid, at: .distantFuture).map(\.id), ["copy"])
        XCTAssertEqual(a.leafElements(copy).map(\.id), ["copy"])
        let page = try XCTUnwrap(a.leafPages(copy).first?.1)
        XCTAssertEqual(WritingLeaves.bounds(page), CGRect(x: 96, y: 96, width: 78, height: 28)); XCTAssertEqual(page.width, 1300)
        XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
        _ = try a.removeElements(["A"], place: source.uid)
        XCTAssertTrue(History.placeState(a.historySnapshot(), place: copy.uid, at: .distantFuture).isEmpty)
        XCTAssertTrue(a.leafElements(copy).isEmpty)
    }
    /// Lane margin-writing: a leaf has no ↺ at its corner on the page any more; its versions are
    /// reached from the page's Earlier Versions… row, one row a leaf, by the leaf's own uid.
    func testALeafsVersionsOpenFromThePagesRow() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), leaf = try a.addLeaf(anchor)
        _ = add(a, leaf, id: "A"); _ = add(a, leaf, id: "B", x: 1200, at: 2); try a.context.save()
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "margin-leaf-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
        XCTAssertNotNil(model.leafBlocks(book: "Example", chapter: 1).first { $0.leafUID == leaf.uid }, "the leaf is on the page")
        model.openPageVersions()
        XCTAssertEqual(model.historyTarget?.kind, "page")
        let row = try XCTUnwrap(model.historyPlaces?.rows.first)
        XCTAssertEqual([row.id, row.title], [leaf.uid, "Leaf after verse 1"])
        XCTAssertEqual(History.placeMoments(model.historyData, place: row.id).count, 2, "the versions the sheet's second level shows")
    }
    func testLeafHistoryKeepsGeometryAndBringBackSelectivelyRemovesLaterWriting() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), leaf = try a.addLeaf(anchor)
        leaf.createdAt = Date(timeIntervalSince1970: 0)
        _ = add(a, leaf, id: "A"); _ = add(a, leaf, id: "B", x: 1200, at: 2)
        let moment = History.Moment(id: "A", at: Date(timeIntervalSince1970: 1), label: "Writing")
        let receipt = try XCTUnwrap(a.bringBackPlace(leaf.uid, moment: moment))
        XCTAssertEqual(a.leafElements(leaf).map(\.id), ["A"])
        let page = try XCTUnwrap(a.leafPages(leaf).first?.1)
        XCTAssertEqual((page.width), 1300); XCTAssertEqual(page.height, 700); XCTAssertEqual(page.paper, "grid")
        XCTAssertEqual(WritingLeaves.bounds(page), CGRect(x: 96, y: 96, width: 78, height: 28)); XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
        try a.undoPlaceBringBack(receipt)
        XCTAssertEqual(Set(a.leafElements(leaf).map(\.id)), ["A", "B"])
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n3-history-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.historyMode = .asOf(Date(timeIntervalSince1970: 1.5))
        let block = try XCTUnwrap(model.historyBlocks()?.first { $0.leafUID == leaf.uid })
        XCTAssertEqual(block.pageUID, "page"); XCTAssertEqual(block.leafWidth, 1300)
        let drawn = try DrawingFormat.decode(block.drawing)
        XCTAssertEqual(drawn.paper, "grid"); XCTAssertEqual(drawn.width, 1300)
        XCTAssertEqual(WritingLeaves.bounds(drawn), CGRect(x: 96, y: 96, width: 78, height: 28)); XCTAssertEqual(drawn.strokes[0].size * 650 / Double(drawn.width), 4)
    }
    func testOlderBringBackUndoWaitsAtomicallyForItsRecordedRemoval() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext), leaf = try actions.addLeaf(anchor)
        leaf.createdAt = Date(timeIntervalSince1970: 0)
        _ = add(actions, leaf, id: "A")
        let drop = WritingChange(placeUID: leaf.uid, action: "remove", elementIDs: ["A"],
            sourceRecordUID: "leaf-revision/legacy-drop", createdAt: Date(timeIntervalSince1970: 2), device: "test")
        actions.context.insert(drop)
        _ = add(actions, leaf, id: "B", x: 200, at: 3)
        try actions.context.save()
        let moment = History.Moment(id: "A", at: Date(timeIntervalSince1970: 1), label: "Earlier writing")
        let group = try XCTUnwrap(actions.bringBackPlace(leaf.uid, moment: moment))
        let event = try XCTUnwrap(actions.fetch(HistoryEvent.self).first { $0.kind == "history-bring-back" && $0.itemUID == group })
        var receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(event.detail.utf8)) as? [String: Any])
        var changes = try XCTUnwrap(receipt["changes"] as? [[String: Any]])
        for i in changes.indices { changes[i].removeValue(forKey: "sourceRecord") }
        receipt["changes"] = changes
        event.detail = String(decoding: try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]), as: UTF8.self)
        // This temporary store simulates the old receipt arriving before its original removal.
        actions.context.delete(drop); try actions.context.save()
        let before = Set(actions.writingChanges(place: leaf.uid).map(\.uid))
        XCTAssertThrowsError(try actions.undoPlaceBringBack(group))
        XCTAssertEqual(Set(actions.writingChanges(place: leaf.uid).map(\.uid)), before)
        XCTAssertFalse(actions.fetch(HistoryEvent.self).contains { $0.kind == "history-undo" && $0.itemUID == group })
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), ["A"], "the selective removal of B must not be undone before provenance arrives")
        let shown = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(shown.width, 1300); XCTAssertEqual(shown.height, 700); XCTAssertEqual(shown.paper, "grid")
        XCTAssertEqual(WritingLeaves.bounds(shown), CGRect(x: 96, y: 96, width: 78, height: 28))
        XCTAssertEqual(shown.strokes[0].size * 650 / Double(shown.width), 4)
    }

    func testDatedNotePreviewsReadLeafPagesAtTheCutoffWithTheirOwnGeometry() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), note = try a.newNote(anchor, body: "Synthetic note")
        let leaf = try a.addLeaf(anchor, noteUID: note.uid)
        note.createdAt = Date(timeIntervalSince1970: 0); leaf.createdAt = note.createdAt
        a.current(note)?.createdAt = note.createdAt
        _ = add(a, leaf, id: "A"); _ = add(a, leaf, id: "B", x: 1200, at: 2)
        let library = try Library.inMemory()
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n3-dated-preview-" + UUID().uuidString)!, keepsArchive: false)
        model.historyMode = .asOf(Date(timeIntervalSince1970: 1.5))
        let page = try XCTUnwrap(model.notePages(note).first?.1)
        XCTAssertEqual(page.strokes.count, 1); XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.height, 700); XCTAssertEqual(page.paper, "grid")
        XCTAssertEqual(WritingLeaves.bounds(page), CGRect(x: 96, y: 96, width: 78, height: 28)); XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
        XCTAssertEqual(model.noteDrawing(leaf.uid, noteUID: note.uid), page)
        model.historyMode = .now
        XCTAssertEqual(model.notePages(note).first?.1?.strokes.count, 2)
    }
    func testCrossChapterNoteLeafFollowsTheTailWithoutChangingTheNoteAnchor() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext), library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        let anchor = try StudyActions.anchor(in: library, passage: PassageRef(book: "Example", chapter: 1, verse: 4, endChapter: 2, endVerse: 2))
        let note = try a.newNote(anchor, body: "Across the chapters"), leaf = try a.addLeaf(anchor, noteUID: note.uid)
        XCTAssertEqual(note.anchor, anchor)
        XCTAssertEqual(leaf.chapter, 2); XCTAssertEqual(leaf.afterVerse, 2)
        XCTAssertEqual(leaf.sourceHash, try XCTUnwrap(library.chapter("Example", 2)).sha256)
        XCTAssertEqual(leaf.quote, try XCTUnwrap(library.chapter("Example", 2)?.verses.first { $0.number == 2 }).text)
        let next = try a.addLeaf(anchor)
        XCTAssertGreaterThan(next.order, leaf.order)
        let moved = try a.addLeaf(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1))
        try a.move(moved, after: anchor)
        XCTAssertEqual(moved.anchor, leaf.anchor)
    }
    func testHeldLegacyNoteNeverProjectsItsPartlyMovedLeaf() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let a = StudyActions(context: container.mainContext)
        let drawing = try a.saveDrawing(DrawingData(width: 1300, height: 700, paper: "grid", strokes: [StrokeOpsTests.line(1200,100)]))
        let note = try a.newNote(anchor, body: DrawingFormat.reference(drawing.uid))
        let leaf = try a.addLeaf(anchor, noteUID: note.uid)
        _ = add(a, leaf, id: "partial")
        let data = a.historySnapshot()
        XCTAssertNotNil(data.places.first { $0.id == leaf.uid }?.unavailable)
        XCTAssertTrue(History.leafPages(data, place: leaf.uid, at: .distantFuture).isEmpty)
        XCTAssertTrue(History.placeState(data, place: leaf.uid, at: .distantFuture).isEmpty)
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: UserDefaults(suiteName: "n3-held-preview-" + UUID().uuidString)!, keepsArchive: false)
        model.historyMode = .asOf(.distantFuture)
        XCTAssertEqual(model.noteDrawing(drawing.uid, noteUID: note.uid), a.drawing(drawing.uid))
    }
    func testLeafBoxEntriesWaitForHistoryCanvasBeforeCreatingOrOpeningWriting() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n3-history-box-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let note = try model.actions.newNote(anchor, body: "Saved words"), leaf = try model.actions.addLeaf(anchor)
        model.open(note)
        let before = model.actions.fetch(WritingLeaf.self).count
        model.historyMode = .asOf(.distantPast)
        HistoryCanvasRegistry.gates[model.historyOwner] = { _ in }
        defer { HistoryCanvasRegistry.gates[model.historyOwner] = nil }
        model.openLeaf(leaf); XCTAssertNil(model.drawing)
        model.openNoteLeaf(note); XCTAssertNil(model.drawing)
        model.beginDrawing(); XCTAssertNil(model.drawing)
        model.beginLeafHandwriting(on: anchor); XCTAssertNil(model.drawing)
        XCTAssertEqual(model.actions.fetch(WritingLeaf.self).count, before)
        XCTAssertEqual(model.historyMode, .asOf(.distantPast))
    }
    func testLeafMutationGateRefusesEveryWriteBeforeChangingRows() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        var a = StudyActions(context: container.mainContext); let leaf = try a.addLeaf(anchor)
        let page = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])
        a.historyMutation = { false }
        XCTAssertThrowsError(try a.addLeaf(anchor)); XCTAssertThrowsError(try a.retitle(leaf, "Changed"))
        XCTAssertThrowsError(try a.move(leaf, after: anchor)); XCTAssertThrowsError(try a.remove(leaf))
        XCTAssertThrowsError(try a.typeOnLeaf(leaf, page: "page", point: .init(x: 100, y: 100), text: "Words"))
        XCTAssertThrowsError(try a.writeLeaf(leaf, page: "page", baseline: [], drawing: page))
        XCTAssertTrue(a.writingPieces(place: leaf.uid).isEmpty); XCTAssertEqual(leaf.title, ""); XCTAssertNil(leaf.removedAt)
    }
}
