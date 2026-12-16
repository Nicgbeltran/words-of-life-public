import Foundation
import SwiftData
import XCTest

@MainActor
final class HandwritingFindingTests: XCTestCase {
    func testSyntheticFindingLeafKeepsIndexedElementsWhenCanvasAddsRoom() async throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let leaf = try actions.addLeaf(anchor)
        let fixture = try await Task.detached { try SyntheticHandwriting.findingPage() }.value
        for (n, stroke) in fixture.strokes.enumerated() {
            let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
                elements: [WritingElement.make(stroke, kind: "stroke", id: "lift-\(n)")], device: "Synthetic")
            piece.pageUID = "page"
            if n == 0 { piece.pageGeometryJSON = WritingLeaves.Geometry(fixture).json }
            container.mainContext.insert(piece)
        }
        try container.mainContext.save()
        func inventory() -> HandwritingInventory {
            .init(sources: actions.fetch(WritingPiece.self).map { p in
                .init(uid: p.uid, place: leaf.uid, kind: "leaf", resource: "NASB95", book: "Example", chapter: 1, verse: 2,
                    offset: 0, space: "drawing-1000", page: "page", note: nil, session: nil, title: "Synthetic", created: p.createdAt,
                    elements: p.elements, replaces: p.replacesJSON, geometry: p.pageGeometryJSON, migrated: false)
            }, changes: actions.fetch(WritingChange.self).map(WritingRule.change))
        }
        let before = inventory()
        let firstPlace = try await Task.detached { try PieceHandwritingStore.places(before).first }.value
        let first = try XCTUnwrap(firstPlace)
        let indexed = try await PieceHandwritingStore(folder: nil).read(first, recognize: { _ in
            [.init(text: "Lev 11:44", x: 28, y: 178, width: 300, height: 75)]
        })
        let initial = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        let (rendered, bottom) = await LatestSearch.onWorker {
            let native = PencilConversion.pencilKit(initial, width: DrawingFormat.width)
            return (PencilConversion.strokes(native, width: DrawingFormat.width, height: initial.height), Double(native.bounds.maxY))
        }
        XCTAssertEqual(DrawingFormat.room(below: bottom, height: initial.height), initial.height, "loading the fixture must not grow and autosave its page")
        let controller = DrawingController()
        controller.usesLeafHistory = true; controller.leafBaseline = actions.leafElements(leaf, page: "page")
        controller.baseline = rendered; controller.baselineTexts = []
        controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
        var grown = initial; grown.strokes = rendered
        grown.height += 200
        let snapshot = try XCTUnwrap(controller.leafSnapshot(grown))
        _ = try actions.writeLeaf(leaf, page: "page", baseline: controller.canvasLeafBaseline, drawing: grown, history: controller.leafHistory)
        XCTAssertEqual(snapshot.elements.map(\.id), controller.leafBaseline.map(\.id))
        let after = inventory()
        let currentPlace = try await Task.detached { try PieceHandwritingStore.places(after).first }.value
        let current = try XCTUnwrap(currentPlace)
        XCTAssertEqual(current.inputHash, first.inputHash, "opening the synthetic fixture must keep the indexed element set while recognition is paused")
        let offers = await LatestSearch.onWorker {
            var current = current
            current.lines = current.inputHash == indexed.inputHash ? indexed.lines : []
            return PieceHandwritingStore.search([current], inventory: after, query: "Lev").flatMap {
                PieceHandwritingStore.references($0, books: [("Example", 1), ("Leviticus", 27)], choices: [])
            }
        }
        XCTAssertEqual(offers.count, 1, "the existing indexed reference remains available in the open leaf")
        XCTAssertEqual(offers.first?.hit.line.elementIDs, indexed.lines.first?.elementIDs)
    }
    func testPieceCorrectionWithoutDrawingRoundTripsAndResetKeepsHistory() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let piece = try actions.addPiece(placeKind: "margin", place: "place", anchor: anchor, space: "page-ref18", elements: [])
        _ = try actions.correctHandwriting(.piece(piece.uid), to: "Synthetic lantern", recognized: "lantern")
        _ = try actions.correctHandwriting(.piece(piece.uid), to: "", recognized: "lantern")
        XCTAssertEqual(actions.fetch(HandwritingCorrection.self).count, 2)
        XCTAssertTrue(actions.fetch(Drawing.self).isEmpty)
        let first = try actions.referenceChoice(piece: piece.uid, reference: "Example 1:4", elements: ["element"])
        _ = try actions.referenceChoice(piece: piece.uid, reference: "Example 1:4", elements: ["element"], undoing: first.uid)
        let data = try StudyExport.data(container.mainContext)
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: restored.mainContext, library: library)
        _ = try WebImport.run(data, context: restored.mainContext, library: library)
        let kept = StudyActions(context: restored.mainContext)
        XCTAssertEqual(kept.fetch(HandwritingCorrection.self).count, 2)
        XCTAssertEqual(Set(kept.fetch(HandwritingCorrection.self).compactMap(\.pieceUID)), [piece.uid])
        XCTAssertEqual(kept.fetch(ReferenceChoice.self).count, 2)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(archive["pieces.sqlite3"])
    }
    func testMovedHandwritingStopsMatchingYourNotesButTypedWordsRemain() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-\(UUID())")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let drawing = try model.actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[0, 0, 0.5], [20, 20, 0.5]])]))
        let note = try model.actions.newNote(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2), body: "Typed telescope\n" + DrawingFormat.reference(drawing.uid))
        model.handwritingIndex = HandwritingIndex(folder: nil)
        model.handwritingIndex?.store(drawing.uid, [.init(text: "Synthetic lantern", x: 0, y: 0, width: 20, height: 20)])
        model.filter.query = "lantern"; model.changed()
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note))
        model.changed()
        XCTAssertTrue(model.allNotes().isEmpty)
        model.filter.query = "telescope"
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        // The moved writing's own piece (the move's record and copy proofs are pieces too, holding no elements).
        let written = model.handwritingInventory().sources.first { !WritingElement.decode($0.elements).isEmpty }
        XCTAssertEqual(written?.page, drawing.uid, "the lineage root names the moved page")
    }
    /// Merge review (main's leaf rule): a moved note later edited on an older build stays moved. Its
    /// leaf is still Your handwriting's, and the legacy page kept beside it is still found in Your notes
    /// by its own reading, never sent to the leaf's root page (where it was found nowhere).
    func testAMovedNoteEditedOnAnOlderBuildKeepsBothItsLeafAndItsNewPageFindable() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-\(UUID())")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[0, 0, 0.5], [20, 20, 0.5]])
        let first = try model.actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [stroke]))
        let note = try model.actions.newNote(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2), body: "Typed telescope\n" + DrawingFormat.reference(first.uid))
        model.handwritingIndex = HandwritingIndex(folder: nil)
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note))
        // An older build adds a page the move never saw.
        let later = try model.actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [stroke]))
        let old = NoteRevision(noteUID: note.uid, parentUID: model.actions.current(note)?.uid,
                               body: "Typed telescope\n" + DrawingFormat.reference(first.uid) + "\n" + DrawingFormat.reference(later.uid))
        old.leafVersion = 0; container.mainContext.insert(old); try container.mainContext.save()
        model.handwritingIndex?.store(later.uid, [.init(text: "Synthetic beacon", x: 0, y: 0, width: 20, height: 20)])
        model.changed()
        XCTAssertTrue(model.handwritingHasMoved(note), "a completed move stays moved, as main's noteHandwritingMoved")
        let leaf = WritingLeaves.noteUID(note.uid)
        let leafSources = model.handwritingInventory().sources.filter { $0.place == leaf && !WritingElement.decode($0.elements).isEmpty }
        XCTAssertFalse(leafSources.isEmpty)
        XCTAssertTrue(leafSources.allSatisfy(\.pageVisible), "the leaf's writing is still a search candidate")
        // Main keeps the edited note's pages beside its leaf (notePages draws both), the new one among them.
        XCTAssertTrue(model.actions.legacyNoteDrawings(note).contains(later.uid))
        model.filter.query = "beacon"; model.changed()
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid], "the page kept beside the leaf is found by its own reading")
    }
    /// Merge review with N4: a sermon page's writing moves into its sermon's leaf, at the page
    /// main names for it (SermonScroll.legacyPage). The page's old correction still applies there, and
    /// a page or sermon in the Trash takes its writing out of Your handwriting, as the scroll hides it.
    func testAMovedSermonPageKeepsItsCorrectionAndTheTrashHidesIt() async throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-\(UUID())")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let sermon = try model.actions.startSermon()
        let drawing = try model.actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[0, 0, 0.5], [20, 20, 0.5]])]))
        let note = try model.actions.addPage(to: sermon, body: DrawingFormat.reference(drawing.uid))
        try model.actions.correctHandwriting(drawing.uid, to: "Synthetic lantern", recognized: "Recognized telescope")
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note)); model.changed()
        XCTAssertTrue(model.handwritingHasMoved(note), "a sermon page moves into its sermon's leaf")
        let page = SermonScroll.legacyPage(note.uid, drawing.uid)
        let inventory = model.handwritingInventory()
        XCTAssertEqual(inventory.legacyRoots[note.uid + "|" + drawing.uid], page)
        let written = try XCTUnwrap(inventory.sources.first { $0.page == page && !WritingElement.decode($0.elements).isEmpty })
        XCTAssertTrue(written.pageVisible)
        let places = try await Task.detached { try PieceHandwritingStore.places(inventory) }.value
        let place = try XCTUnwrap(places.first { $0.source.page == page })
        let indexed = try await PieceHandwritingStore(folder: nil).read(place, recognize: { _ in [.init(text: "Recognized telescope", x: 0, y: 0, width: 20, height: 20)] })
        let found = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: inventory, query: "lantern") }
        XCTAssertEqual(found.count, 1, "his correction of the page applies at the page it became")
        XCTAssertTrue(found.first?.corrected == true)
        try model.actions.trash(note); model.changed()
        XCTAssertFalse(model.handwritingInventory().sources.contains { $0.page == page && $0.pageVisible }, "a page in the Trash")
        try model.actions.trash(note, restore: true); try model.actions.trash(sermon); model.changed()
        XCTAssertFalse(model.handwritingInventory().sources.contains { $0.page == page && $0.pageVisible }, "a sermon in the Trash")
        try model.actions.trash(sermon, restore: true); model.changed()
        XCTAssertTrue(model.handwritingInventory().sources.contains { $0.page == page && $0.pageVisible })
    }
    func testOldPageCorrectionAppliesOnceAndPieceResetReturnsToRecognition() async throws {
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[0, 0, 0.5], [20, 20, 0.5]])
        let elements = [WritingElement.make(stroke, kind: "stroke", id: "element")]
        let source = HandwritingSourceSnapshot(uid: "piece", place: "leaf", kind: "leaf", resource: "NASB95", book: "Example", chapter: 1, verse: 2,
            offset: 0, space: "drawing-1000", page: "root", note: "note", session: nil, title: "Synthetic", created: .now,
            elements: WritingElement.encode(elements), replaces: "{}", geometry: nil, migrated: false)
        var inventory = HandwritingInventory(sources: [source], changes: [], corrections: [.init(uid: "old", piece: nil, drawing: "later-drawing", text: "Page lantern", at: .distantPast)], legacyRoots: ["note|later-drawing": "root"])
        let places = try await Task.detached { try PieceHandwritingStore.places(inventory) }.value
        let indexed = try await PieceHandwritingStore(folder: nil).read(XCTUnwrap(places.first), recognize: { _ in [.init(text: "Recognized telescope", x: 0, y: 0, width: 20, height: 20)] })
        let firstInventory = inventory
        let found = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: firstInventory, query: "lantern") }
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.corrected == true)
        inventory.corrections.append(.init(uid: "reset", piece: "piece", drawing: "", text: "", at: .now))
        let resetInventory = inventory
        let reset = await LatestSearch.onWorker { PieceHandwritingStore.search([indexed], inventory: resetInventory, query: "telescope") }
        XCTAssertEqual(reset.count, 1); XCTAssertFalse(reset.first?.corrected ?? true)
        var margin = indexed; margin.source.kind = "margin"; margin.source.page = nil
        let noPage = margin
        let unrelated = await LatestSearch.onWorker { PieceHandwritingStore.search([noPage], inventory: firstInventory, query: "telescope") }
        XCTAssertEqual(unrelated.count, 1, "nil lineage must not match every legacy drawing correction")
    }
    func testRevealOpensCurrentWritingAndLaterNavigationInvalidatesIt() async throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-reveal-\(UUID())")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)
        container.mainContext.insert(ScriptureInk(uid: "place", anchor: anchor, strokes: []))
        _ = try model.actions.addPiece(placeKind: "words", place: "place", anchor: anchor, space: "word-em",
            elements: [WritingElement.make(InkStroke(color: "red", width: 0.2, points: [[0, 0], [10, 2]]), kind: "stroke", id: "element")])
        let index = HandwritingIndex(folder: nil); model.handwritingIndex = index; index.delay = .zero
        KeptAlive.keep(container)
        let inventory = model.handwritingInventory()
        let places = try await Task.detached { try PieceHandwritingStore.places(inventory, library: library) }.value
        let place = try XCTUnwrap(places.first)
        _ = try await index.worker.read(place, recognize: { _ in [.init(text: "lantern", x: 0, y: 0, width: 200, height: 80)] })
        index.catchUp(model)
        let until = Date().addingTimeInterval(5)
        while index.places.isEmpty, Date() < until { try await Task.sleep(for: .milliseconds(10)) }
        let hits = await model.findHandwriting("lantern"), hit = try XCTUnwrap(hits.first)
        let oldTicket = model.handwritingNavigation
        model.show(PassageRef(book: "Example", chapter: 1, verse: 4))
        model.revealHandwriting(hit, requestedAt: oldTicket)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(model.handwritingReveal, "same-chapter navigation invalidates delayed opens too")
        model.revealHandwriting(hit)
        while model.handwritingReveal == nil, Date() < until { try await Task.sleep(for: .milliseconds(10)) }
        let reveal = try XCTUnwrap(model.handwritingReveal)
        XCTAssertEqual(reveal.hit.line.elementIDs, ["element"])
        XCTAssertTrue(HandwritingReveals.live.contains(reveal.id))
        XCTAssertEqual(model.selection?.start, 2)
        model.show(PassageRef(book: "Example", chapter: 1, verse: 4))
        XCTAssertNil(model.handwritingReveal)
        XCTAssertFalse(HandwritingReveals.live.contains(reveal.id), "a queued native scroll cannot override the new navigation")
    }

    /// Something he writes on, for `HandwritingIndex.writing`.
    @MainActor private final class Page {}

    /// He starts to write just as the last place is read: the reading stops there, without going on to read every note's
    /// words for what is waiting, and takes itself up again and finishes when he stops.
    func testReadingStopsWhenHeWritesAsTheLastPlaceIsReadAndFinishesAfterwards() async throws {
        UserActivity.demoInput = .distantPast  // nobody at the Mac: the reading's own wait for a pause is over at once
        defer { UserActivity.demoInput = nil }
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        KeptAlive.keep(container)
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-pause-\(UUID())")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)
        container.mainContext.insert(ScriptureInk(uid: "place", anchor: anchor, strokes: []))
        _ = try model.actions.addPiece(placeKind: "words", place: "place", anchor: anchor, space: "word-em",
            elements: [WritingElement.make(InkStroke(color: "red", width: 0.2, points: [[0, 0], [10, 2]]), kind: "stroke", id: "element")])
        let index = HandwritingIndex(folder: nil); model.handwritingIndex = index; index.delay = .zero
        let inventory = model.handwritingInventory()
        let found = try await Task.detached { try PieceHandwritingStore.places(inventory, library: library) }.value
        XCTAssertEqual(found.count, 1, "one place, so the first one published is the last")
        _ = try await index.worker.read(XCTUnwrap(found.first), recognize: { _ in [.init(text: "lantern", x: 0, y: 0, width: 200, height: 80)] })
        func waitFor(_ what: String, until done: () -> Bool) async throws {
            let end = Date().addingTimeInterval(10)
            while !done(), Date() < end { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(done(), "\(what): \(index.progress)")
        }

        // Told as the places are published, on the main actor, before the reading's next line runs.
        let page = Page()
        withObservationTracking { _ = index.places } onChange: {
            MainActor.assumeIsolated { index.writing(page, true) }
        }
        index.catchUp(model)
        try await waitFor("the reading stopped") { !index.catchingUp }
        XCTAssertEqual(index.places.count, 1, "the place read before he wrote is kept")
        XCTAssertTrue(index.paused)
        XCTAssertNotEqual(index.progress, "1 places read on this device", "it went on past the pause")

        index.writing(page, false)
        try await waitFor("the reading finished") { index.progress == "1 places read on this device" && !index.catchingUp }
        XCTAssertEqual(index.places.count, 1)
    }

    func testRemovedParentRecordsHideWritingAndRestoreReturnsIt() async throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-parent-\(UUID())")!, keepsArchive: false)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let ink = try model.actions.addInk(on: anchor, strokes: [.init(color: "red", width: 1, points: [[0, 0], [10, 2]])])
        var parents: [PageWriting] = []
        for kind in [PageWritings.Place.margin, .room] {
            let row = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: kind, height: 20)
            container.mainContext.insert(row); parents.append(row)
            _ = try model.actions.addPiece(placeKind: kind.rawValue, place: row.uid, anchor: anchor, space: "page-ref18",
                elements: [WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [200, 70, 0.5]]), kind: "stroke")])
        }
        XCTAssertEqual(model.handwritingInventory().sources.filter(\.pageVisible).count, 3)
        ink.removedAt = .now; for row in parents { row.removedAt = .now }; try container.mainContext.save()
        let removed = model.handwritingInventory()
        XCTAssertTrue(removed.sources.filter(\.pageVisible).isEmpty, "an intact piece does not outlive its parent's tombstone")
        let hidden = try await Task.detached { try PieceHandwritingStore.places(removed, library: library) }.value
        XCTAssertTrue(hidden.isEmpty, "no search or reference candidate survives removing its parent")
        ink.removedAt = nil; for row in parents { row.removedAt = nil }; try container.mainContext.save()
        XCTAssertEqual(model.handwritingInventory().sources.filter(\.pageVisible).count, 3)
    }

    func testConversionRefusesAReadFromBeforeNewWriting() async throws {
        let (container, model, leaf, index) = try await conversionFixture()
        let page = try XCTUnwrap(model.actions.leafPages(leaf).first?.0)
        let before = model.actions.leafElements(leaf, page: page)
        var drawing = try XCTUnwrap(model.actions.leafPages(leaf).first?.1)
        drawing.strokes.append(.init(tool: "pen", color: "ink", size: 3, points: [[30, 140, 0.5], [180, 170, 0.5]]))
        _ = try model.actions.writeLeaf(leaf, page: page, baseline: before, drawing: drawing)
        let ids = model.actions.leafElements(leaf, page: page).map(\.id)
        let report = ClaudeOps.run(["model": "Tests", "request": "Synthetic conversion", "ops": [["op": "convertHandwriting", "note": try XCTUnwrap(leaf.noteUID), "drawing": page]]], name: "synthetic", model: model)
        XCTAssertFalse(report.problems.isEmpty, "a changed visible-element hash requires a retry")
        XCTAssertEqual(model.actions.leafElements(leaf, page: page).map(\.id), ids)
        withExtendedLifetime((container, index)) {}
    }

    func testConversionRevalidatesAfterPlanningBeforeWriting() async throws {
        let (container, model, leaf, index) = try await conversionFixture()
        let ops = ClaudeOps(model: model, id: "synthetic", author: "Test", modelName: "Test", request: "Synthetic conversion", sources: [])
        let page = try XCTUnwrap(model.actions.leafPages(leaf).first?.0)
        let op: [String: Any] = ["op": "convertHandwriting", "note": try XCTUnwrap(leaf.noteUID), "drawing": page]
        let step = try XCTUnwrap(ops.checkLeafWritingOp(0, "convertHandwriting", op, ClaudeOps.Plan()))
        let before = model.actions.leafElements(leaf, page: page)
        var drawing = try XCTUnwrap(model.actions.leafPages(leaf).first?.1)
        drawing.strokes.append(.init(tool: "pen", color: "ink", size: 3, points: [[30, 140, 0.5], [180, 170, 0.5]]))
        _ = try model.actions.writeLeaf(leaf, page: page, baseline: before, drawing: drawing)
        let ids = model.actions.leafElements(leaf, page: page).map(\.id)
        XCTAssertThrowsError(try step.run?(), "a change after checking must not be converted with older words")
        XCTAssertEqual(model.actions.leafElements(leaf, page: page).map(\.id), ids)
        withExtendedLifetime((container, index)) {}
    }

    func testConversionWithCurrentReadStillConverts() async throws {
        let (container, model, leaf, index) = try await conversionFixture()
        let page = try XCTUnwrap(model.actions.leafPages(leaf).first?.0)
        let report = ClaudeOps.run(["model": "Tests", "request": "Synthetic conversion", "ops": [["op": "convertHandwriting", "note": try XCTUnwrap(leaf.noteUID), "drawing": page]]], name: "synthetic", model: model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let converted = try XCTUnwrap(model.actions.leafPages(leaf).first?.1)
        XCTAssertTrue(converted.strokes.isEmpty)
        XCTAssertEqual(converted.texts.map(\.text), ["lantern"])
        withExtendedLifetime((container, index)) {}
    }

    private func conversionFixture() async throws -> (ModelContainer, AppModel, WritingLeaf, HandwritingIndex) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory(); try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "n6-convert-\(UUID())")!, keepsArchive: false)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let drawing = try model.actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 20, 0.5], [200, 70, 0.5]])]))
        let note = try model.actions.newNote(anchor, body: DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(note.uid)))
        let index = HandwritingIndex(folder: nil); index.delay = .zero; model.handwritingIndex = index
        KeptAlive.keep(container)
        let inventory = model.handwritingInventory()
        let places = try await Task.detached { try PieceHandwritingStore.places(inventory, library: library) }.value
        _ = try await index.worker.read(XCTUnwrap(places.first), recognize: { _ in [.init(text: "lantern", x: 8, y: 18, width: 200, height: 60)] })
        index.catchUp(model)
        let until = Date().addingTimeInterval(5)
        while index.places.isEmpty, Date() < until { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(index.places.isEmpty)
        return (container, model, leaf, index)
    }

    func testUnsupportedOrMissingContinuationPageIsNeverIndexed() async throws {
        let element = WritingElement.make(DrawingData.Stroke(tool: "pen", color: "ink", size: 3, points: [[0, 0, 0.5], [20, 20, 0.5]]), kind: "stroke", id: "element")
        var source = HandwritingSourceSnapshot(uid: "piece", place: "leaf", kind: "leaf", resource: "NASB95", book: "Example", chapter: 1, verse: 2,
            offset: 0, space: "drawing-1000", page: "page", note: nil, session: nil, title: "", created: .now,
            elements: WritingElement.encode([element]), replaces: "{}", geometry: "{}", migrated: false)
        var inventory = HandwritingInventory(sources: [source], changes: [])
        let badInventory = inventory
        let bad = try await Task.detached { try PieceHandwritingStore.places(badInventory) }.value
        XCTAssertTrue(bad.isEmpty)
        source.geometry = WritingLeaves.Geometry(.init(height: 300, paper: "plain", strokes: []), continuationOf: "not-arrived").json
        inventory.sources = [source]
        let heldInventory = inventory
        let held = try await Task.detached { try PieceHandwritingStore.places(heldInventory) }.value
        XCTAssertTrue(held.isEmpty)
    }
}
