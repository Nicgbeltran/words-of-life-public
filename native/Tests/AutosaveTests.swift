import PencilKit
import SwiftData
import XCTest

/// Lane S2 step 2 (the author, 2026-10-23: "auto-save sermons/all notes so then I just close it when I
/// want but not save it"): the drawing box saves the page into its note by itself. When it saves
/// (AutosaveClock), and the checks its data-safety review asked for: a save that would be refused
/// leaves no drawing no note names, a save while typing keeps the title as typed, another version
/// arriving stops it, and a page whose note can't take it is saved as a new note.
@MainActor
final class AutosaveTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() throws -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)))
        return model
    }

    func drawing(_ x: Double) -> DrawingData {
        DrawingData(height: 700, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[x, 10, 0.5], [x + 40, 60, 0.6]])])
    }

    func testOlderDeviceDrawingRemainsSeparateAndNeverReplaysIntoTheCompletedLeaf() throws {
        for eraseFirst in [false, true] { for drawingFirst in [false, true] {
            container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let model = try makeModel(), actions = model.actions
            var original = drawing(100); original.width = 1300; original.paper = "grid"
            let a = try actions.saveDrawing(original)
            let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: DrawingFormat.reference(a.uid))
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            var live = original; live.strokes += drawing(500).strokes
            _ = try actions.writeLeaf(leaf, page: a.uid, baseline: actions.leafElements(leaf), drawing: live)
            let erased = try XCTUnwrap(actions.leafElements(leaf).first { $0.value(DrawingData.Stroke.self)?.points.first?.first == 100 })
            model.changed()
            XCTAssertFalse(model.leafBlocks(book: "Example", chapter: 1).first?.leafOlderDevice ?? true)
            _ = try actions.edit(note, from: actions.current(note), body: "N3 typed words\n\n" + DrawingFormat.reference(a.uid))
            model.changed()
            XCTAssertFalse(model.leafBlocks(book: "Example", chapter: 1).first?.leafOlderDevice ?? true, "ordinary N3 typing is not an old-device edit")
            if eraseFirst { _ = try actions.removeElements([erased.id], place: leaf.uid) }
            let pieces = try JSONSerialization.data(withJSONObject: actions.writingPieces(place: leaf.uid).map { WritingArchive.pieceRow($0, iso: { _ in NSNull() }) }, options: .sortedKeys)
            var older = original; older.width = 2600; older.strokes += drawing(900).strokes
            let id = UUID().uuidString.lowercased()
            let revision = NoteRevision(noteUID: note.uid, parentUID: actions.current(note)?.uid, body: DrawingFormat.reference(id))
            revision.leafVersion = 0
            let old = Drawing(uid: id, data: try DrawingFormat.encode(older))
            if drawingFirst { container.mainContext.insert(old); try container.mainContext.save() }
            container.mainContext.insert(revision); try container.mainContext.save(); model.changed()
            XCTAssertTrue(model.leafBlocks(book: "Example", chapter: 1).first?.leafOlderDevice ?? false)
            if !drawingFirst { container.mainContext.insert(old); try container.mainContext.save(); model.changed() }
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: actions.writingPieces(place: leaf.uid).map { WritingArchive.pieceRow($0, iso: { _ in NSNull() }) }, options: .sortedKeys), pieces)
            if !eraseFirst { _ = try actions.removeElements([erased.id], place: leaf.uid) }
            let shown = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            XCTAssertEqual(shown.strokes, drawing(500).strokes); XCTAssertEqual(shown.width, 1300)
            XCTAssertEqual(WritingLeaves.bounds(shown), CGRect(x:498,y:8,width:44,height:54))
            model.openNoteLeaf(note, drawingUID: id)
            XCTAssertEqual(model.drawing?.replacing, id); XCTAssertNil(model.drawing?.leafUID)
            XCTAssertEqual(model.drawing?.initial, older)
            let checkpoint = DrawingCheckpoint(editing:try XCTUnwrap(model.editing),replacing:id,drawing:older,savedAt:.now,legacyOnly:model.drawing?.legacyOnly)
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            let recovered = try decoder.decode(DrawingCheckpoint.self,from:checkpoint.encoded())
            XCTAssertEqual(DrawingMarkState(recovered)?.legacyOnly,true)
            XCTAssertEqual(WritingLeaves.bounds(try XCTUnwrap(model.drawing?.initial)), CGRect(x:98,y:8,width:844,height:54))
            let export = try XCTUnwrap(model.handwritingSource(note, only: id)?.drawings.last)
            XCTAssertEqual(export, older); XCTAssertEqual(export.width,2600)
            var continued = older; continued.strokes += drawing(1100).strokes
            XCTAssertTrue(model.keepDrawing(continued), model.problem ?? "the separate box saves legacy writing")
            XCTAssertEqual(actions.leafPages(leaf).first?.1,shown)
            model.closeSavedDrawing()
            let menuExport = model.handwritingSource(editing:try XCTUnwrap(model.editing))
            XCTAssertTrue(menuExport?.subtitle.contains("Edited on an older device") ?? false)
            for body in ["Old device deleted the link", DrawingFormat.reference(a.uid), DrawingFormat.reference(id)] {
                let revision = NoteRevision(noteUID: note.uid, parentUID: actions.current(note)?.uid, body: body)
                revision.leafVersion = 0; container.mainContext.insert(revision); try container.mainContext.save()
                XCTAssertTrue(try actions.moveNoteHandwriting(note))
                XCTAssertEqual(actions.leafPages(leaf).first?.1,shown)
                let readerPages = actions.notePages(note)
                XCTAssertEqual(Set(readerPages.map(\.0)).count,readerPages.count,"legacy and leaf cards need distinct identities")
                if let page = readerPages.first, page.0.hasPrefix("leaf-page/") {
                    XCTAssertEqual(actions.noteDrawing(page.0,noteUID:note.uid),shown)
                }
                XCTAssertEqual(try JSONSerialization.data(withJSONObject: actions.writingPieces(place: leaf.uid).map { WritingArchive.pieceRow($0, iso: { _ in NSNull() }) }, options: .sortedKeys),pieces)
            }
            model.open(note) // refresh the saved editor after the simulated remote revisions
            model.openNoteLeaf(note,drawingUID:id)
            XCTAssertTrue(model.saveDrawingAsNewNote(older),model.problem ?? "an explicit copy of the separate stored drawing is safe")
            let copy = try XCTUnwrap(model.editing?.noteUID.flatMap(actions.note))
            let copiedLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
            let copiedPage = try XCTUnwrap(actions.leafPages(copiedLeaf).first?.1)
            XCTAssertEqual(copiedPage.strokes,drawing(900).strokes)
            XCTAssertEqual(copiedPage.width,2600); XCTAssertEqual(WritingLeaves.bounds(copiedPage),CGRect(x:898,y:8,width:44,height:54))
            XCTAssertEqual(actions.leafPages(leaf).first?.1,shown)
            XCTAssertTrue(model.handwritingSource(note)?.subtitle.contains("Edited on an older device") ?? false)
            let missing = UUID().uuidString.lowercased()
            let waiting = Note(anchor:note.anchor); container.mainContext.insert(waiting)
            let arriving = NoteRevision(noteUID:waiting.uid,parentUID:nil,body:DrawingFormat.reference(missing)); arriving.leafVersion = 0
            container.mainContext.insert(arriving); try container.mainContext.save()
            XCTAssertFalse(try actions.moveNoteHandwriting(waiting))
            container.mainContext.insert(Drawing(uid:missing,data:try DrawingFormat.encode(drawing(1100))))
            try container.mainContext.save()
            XCTAssertTrue(try actions.moveNoteHandwriting(waiting),"a note not yet moved retries when its drawing arrives")
            XCTAssertEqual(actions.notePages(waiting).compactMap(\.1).flatMap(\.strokes),drawing(1100).strokes)
        } }
    }

    func testKnownLeafBoxDefersWhenItsStoredBaselineHasNotArrived() throws {
        let model = try makeModel(), actions = model.actions
        let saved = try actions.saveDrawing(drawing(100))
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor,body:DrawingFormat.reference(saved.uid))
        model.open(note); model.drawing = AppModel.DrawingRequest(replacing:saved.uid,initial:drawing(100))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        try actions.removeElements(actions.leafElements(leaf).map(\.id),place:leaf.uid)
        container.mainContext.delete(saved); try container.mainContext.save()
        let request = model.drawing, count = actions.writingPieces(place:leaf.uid).count
        XCTAssertFalse(model.keepDrawing(drawing(100)),"an immutable alias cannot supply a missing checked baseline")
        XCTAssertEqual(model.drawing,request)
        XCTAssertEqual(actions.writingPieces(place:leaf.uid).count,count)
        XCTAssertTrue(actions.leafElements(leaf).isEmpty,"a missing baseline must never recreate an erased stroke")
        container.mainContext.insert(Drawing(uid:try XCTUnwrap(request?.replacing),data:try DrawingFormat.encode(drawing(100))))
        try container.mainContext.save()
        XCTAssertTrue(model.keepDrawing(drawing(100)),model.problem ?? "retry when the stored baseline arrives")
        XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        XCTAssertEqual(actions.writingPieces(place:leaf.uid).count,count)
    }

    func testColdLegacyReplacementCopyUsesPersistedIDsAndDoesNotReviveAnErase() throws {
        let model = try makeModel(), actions = model.actions
        let a = try actions.saveDrawing(drawing(100))
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor,body:DrawingFormat.reference(a.uid))
        var raw = drawing(100); raw.width = 1300; raw.strokes += drawing(900).strokes
        let b = try actions.saveDrawing(raw)
        _ = try actions.edit(note,from:actions.current(note),body:DrawingFormat.reference(b.uid))
        model.open(note); model.drawing = AppModel.DrawingRequest(replacing:b.uid,initial:raw)
        let controller = DrawingController(); _ = controller.leafHistory.capture(raw,baseline:[]); model.activeDrawing = controller
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        let erased = try XCTUnwrap(actions.leafElements(leaf).first { $0.value(DrawingData.Stroke.self)?.points.first?.first == 100 })
        try actions.removeElements([erased.id],place:leaf.uid)
        LeafMigrationCache.of(actions.context).replays.removeAll()
        let before = actions.fetch(Note.self).count
        let copied = model.saveDrawingAsNewNote(raw)
        if !copied {
            XCTAssertEqual(actions.fetch(Note.self).count,before); XCTAssertEqual(model.drawing?.replacing,b.uid)
            // Cold reads resolve persisted first-move aliases without replaying later legacy edits.
            XCTAssertNotNil(model.drawing)
        } else {
            let copy = try XCTUnwrap(model.editing?.noteUID.flatMap(actions.note))
            let copiedLeaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
            XCTAssertEqual(actions.leafPages(copiedLeaf).flatMap { $0.1.strokes },drawing(900).strokes)
            XCTAssertFalse(actions.body(copy).contains("drawing:"))
            XCTAssertEqual(actions.leafPages(copiedLeaf).first?.1.width,1300)
        }
    }

    func drawings(_ model: AppModel) -> Int { model.actions.fetch(Drawing.self).count }

    // MARK: When

    func testReopenedOrdinaryPenKeepsItsSavedIDsAndBodiesAcrossMacAndPencilSaves() throws {
        for pencil in [false, true] {
            let model = try makeModel(), actions = model.actions
            let note = try actions.newNote(XCTUnwrap(model.editing).anchor, body: "Ordinary saved pen")
            let leaf = try actions.addLeaf(note.anchor, noteUID: note.uid)
            let pen = DrawingData.Stroke(tool: "pen", color: "red", size: 8,
                points: [[100, 100, 0.2], [140, 190, 0.8], [210, 110, 0.35], [300, 180, 0.6]])
            let original = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [pen])
            let elements = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: original)
            let hash = WritingRule.contentUID(elements.map { $0.id + "|" + $0.body })
            let flag = QuestionFlag(); flag.noteUID = note.uid; flag.leafUID = leaf.uid; flag.pageUID = "page"
            flag.elementIDsJSON = WritingRule.json(elements.map(\.id)); container.mainContext.insert(flag)
            try container.mainContext.save()
            for round in 0..<4 {
                model.closeSavedDrawing(); model.activeDrawing = nil; model.openLeaf(leaf, page: "page")
                let opened = try XCTUnwrap(model.drawing?.initial)
                let controller = DrawingController(), store = StrokeStore()
                model.activeDrawing = controller; controller.surface = store; controller.usesLeafHistory = true
                store.controller = controller; store.extras.controller = controller
                var values = opened.strokes
                if pencil {
                    // The actual iOS conversion path, including a native drawing round trip.
                    let native = try PKDrawing(data: PencilConversion.pencilKit(opened, width: DrawingFormat.width).dataRepresentation())
                    let loaded = PencilConversion.LoadedStrokes(opened.strokes, shown: native)
                    values = loaded.strokes(native, width: DrawingFormat.width, height: opened.height + 100, pageWidth: opened.width)
                    XCTAssertEqual(values, opened.strokes, "an untouched ordinary pen must not go through spline resampling")
                    controller.leafNativeStrokeKeys = native.strokes.map { String($0.path.creationDate.timeIntervalSinceReferenceDate) }
                }
                store.strokesList = values; store.textList = opened.texts
                controller.baseline = values; controller.baselineTexts = opened.texts
                controller.baselineShapes = opened.shapes; controller.baselineTapes = opened.tapes
                if round.isMultiple(of: 2) {
                    controller.leafBaseline = try XCTUnwrap(model.drawing?.leafBaseline)
                    _ = controller.leafSnapshot(opened)
                } else {
                    // The native child may load before the sheet supplies persisted identities.
                    _ = controller.leafSnapshot(opened)
                    controller.leafBaseline = try XCTUnwrap(model.drawing?.leafBaseline)
                    controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
                }
                XCTAssertEqual(controller.canvasLeafBaseline.filter { $0.kind == "stroke" }, elements)
                controller.saved(opened)
                store.textList = [.init(x: 100, y: 300, width: 500, size: 20, color: "ink", text: "Another edit \(round)")]
                let next = store.drawing(width: 1300, height: opened.height + 100, paper: "grid")
                XCTAssertTrue(model.keepDrawing(next), model.problem ?? "repeat save must succeed")
                let kept = actions.leafElements(leaf, page: "page").filter { $0.kind == "stroke" }
                XCTAssertEqual(kept, elements)
                XCTAssertEqual(WritingRule.contentUID(kept.map { $0.id + "|" + $0.body }), hash)
                let page = try XCTUnwrap(actions.leafPages(leaf).first?.1)
                XCTAssertEqual(page.strokes, [pen]); XCTAssertEqual(page.width, 1300)
                XCTAssertEqual(page.height, 800 + round * 100); XCTAssertEqual(page.paper, "grid")
                XCTAssertEqual(WritingLeaves.bounds(DrawingData(height: page.height, paper: page.paper, strokes: page.strokes)), CGRect(x: 96, y: 96, width: 208, height: 98))
                XCTAssertEqual(actions.leafFlagRegion(flag), CGRect(x: 96, y: 96, width: 208, height: 98))
                XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4, accuracy: 0.001)
                XCTAssertFalse(actions.writingChanges(place: leaf.uid).contains { !$0.elementIDs.filter { elements.map(\.id).contains($0) }.isEmpty })
            }
            model.closeSavedDrawing(); model.activeDrawing = nil
        }
    }

    func testRawLegacySaveRedirectsWithStoredIDsAndEraseLeavesNothing() throws {
        let model = try makeModel(), controller = DrawingController(), store = StrokeStore()
        model.drawing = AppModel.DrawingRequest(); model.activeDrawing = controller
        controller.surface = store; store.controller = controller; store.extras.controller = controller
        controller.baseline = []; controller.baselineTexts = []; controller.baselineShapes = []; controller.baselineTapes = []
        let raw = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [
            .init(tool: "pen", color: "red", size: 8.04, points: [[100.04, 100.04, 0.501], [170.04, 120.04, 0.501]])])
        store.strokesList = raw.strokes; controller.leafNativeStrokeKeys = ["raw-path"]
        XCTAssertTrue(model.keepDrawing(raw)); controller.saved(raw)
        let stored = try XCTUnwrap(model.drawing?.replacing.flatMap(model.actions.drawing))
        XCTAssertNotEqual(raw, stored, "this regression requires real format rounding")
        let note = try XCTUnwrap(model.editing?.noteUID.flatMap(model.actions.note))
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(note.uid)))
        let original = model.actions.leafElements(leaf)
        XCTAssertEqual(original.count, 1)
        XCTAssertTrue(model.keepDrawing(raw), model.problem ?? "redirect save failed")
        let page = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(model.actions.leafElements(leaf), original)
        XCTAssertEqual(model.actions.writingPieces(place: leaf.uid).flatMap(\.elementList), original,
                       "redirect must not add another identity for the rounded stroke")
        XCTAssertEqual(model.actions.writingPieces(place: leaf.uid).filter(WritingRule.drawable).count, 1)
        let kept = try XCTUnwrap(model.actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.strokes, stored.strokes); XCTAssertEqual(kept.width, 1300)
        XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 96, y: 96, width: 78, height: 28))
        XCTAssertEqual(kept.strokes[0].size * 650 / Double(kept.width), 4)
        var empty = raw; empty.strokes = []; store.strokesList = []; controller.leafNativeStrokeKeys = []
        XCTAssertTrue(model.keepDrawing(empty), model.problem ?? "erase save failed")
        XCTAssertTrue(model.actions.leafElements(leaf, page: page).isEmpty)
        XCTAssertTrue(model.actions.leafPages(leaf).allSatisfy { $0.1.strokes.isEmpty })
        XCTAssertEqual(model.actions.fetch(Drawing.self).count, 1)
    }

    func testLegacyBoxKeepsSavingActualInkAfterItRedirectsToALeaf() throws {
        let model = try makeModel(), controller = DrawingController(), store = StrokeStore()
        model.drawing = AppModel.DrawingRequest(); model.activeDrawing = controller
        controller.surface = store; store.controller = controller; store.extras.controller = controller
        controller.baseline = []; controller.baselineTexts = []; controller.baselineShapes = []; controller.baselineTapes = []
        let first = drawing(100)
        store.strokesList = first.strokes; controller.leafNativeStrokeKeys = ["first-native-stroke"]
        XCTAssertTrue(model.keepDrawing(first)); controller.saved(first)
        let oldDrawing = try XCTUnwrap(model.drawing?.replacing)
        let note = try XCTUnwrap(model.editing?.noteUID.flatMap(model.actions.note))
        let flag = try model.actions.flagQuestion(on: note, drawing: oldDrawing, region: CGRect(x: 90, y: 0, width: 70, height: 80))
        XCTAssertTrue(try model.actions.moveNoteHandwriting(note))
        let originalIDs = flag.elementIDsJSON
        var second = first; second.strokes += drawing(300).strokes
        store.strokesList = second.strokes; controller.leafNativeStrokeKeys += ["second-native-stroke"]; controller.changes += 1
        XCTAssertTrue(model.keepDrawing(second)); controller.saved(second)
        let leaf = try XCTUnwrap(model.drawing?.leafUID.flatMap(model.actions.leaf)), page = try XCTUnwrap(model.drawing?.pageUID)
        var third = second; third.strokes += drawing(700).strokes
        store.strokesList = third.strokes; controller.leafNativeStrokeKeys += ["third-native-stroke"]; controller.changes += 1
        XCTAssertTrue(model.keepDrawing(third)); controller.saved(third)
        XCTAssertEqual(model.drawing?.pageUID, page, "saving again must keep the named leaf page")
        let kept = try XCTUnwrap(model.actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.strokes, third.strokes); XCTAssertEqual(controller.baseline, third.strokes)
        XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 98, y: 8, width: 644, height: 54))
        XCTAssertEqual(flag.elementIDsJSON, originalIDs)
        XCTAssertEqual(model.actions.leafFlagRegion(flag), CGRect(x: 98, y: 8, width: 44, height: 54))
        XCTAssertTrue(controller.saving.inStudy); XCTAssertFalse(controller.writing)
        XCTAssertEqual(model.actions.fetch(Drawing.self).count, 1, "the retired replacement UID need not change")
        XCTAssertEqual(WritingLeaves.stack([(page, kept)], textWidth: 650, lineHeight: 20)[0].scale * kept.strokes[0].size, 2.6, accuracy: 0.001)
    }

    func testStandaloneLeafRescueUsesItsOwnAnchorAndNoUnrelatedNoteWordsOrFiling() throws {
        let model = try makeModel()
        model.editorText = "Unrelated note words"; model.editing?.titleText = "Unrelated title"
        model.editing?.notebookUID = try model.actions.notebook(named: "Unrelated notebook").uid
        model.editing?.tags = ["Unrelated tag"]; model.save()
        let unrelated = try XCTUnwrap(model.editing?.noteUID.flatMap(model.actions.note))
        XCTAssertNotNil(unrelated.notebookUID)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)
        let leaf = try model.actions.addLeaf(anchor, title: "Leaf title")
        model.openLeaf(leaf)
        try model.actions.remove(leaf)
        XCTAssertTrue(model.saveLeafAsNewNote(drawing(200)), model.problem ?? "rescue should save")
        let rescued = try XCTUnwrap(model.editing?.noteUID.flatMap(model.actions.note))
        XCTAssertTrue(rescued.anchor.sameWords(anchor))
        XCTAssertEqual(rescued.title, "Leaf title")
        XCTAssertFalse(model.actions.body(rescued).contains("Unrelated"))
        XCTAssertNil(rescued.notebookUID); XCTAssertTrue(model.editing?.tags.isEmpty == true)
        XCTAssertEqual(model.actions.body(unrelated), "Unrelated note words")
        let saved = try XCTUnwrap(model.actions.leafPages(try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(rescued.uid)))).first?.1)
        XCTAssertEqual(saved.strokes, drawing(200).strokes); XCTAssertEqual(saved.strokes.first?.size, 4)
        XCTAssertEqual(saved.width, 1000); XCTAssertEqual(saved.height, 700)
        XCTAssertEqual(WritingLeaves.bounds(saved), CGRect(x: 198, y: 8, width: 44, height: 54))
        XCTAssertEqual(WritingLeaves.stack([("rescued", saved)], textWidth: 650, lineHeight: 20)[0].scale * saved.strokes[0].size, 2.6, accuracy: 0.001)
    }

    func testCopyKeepsPageGeometryAfterReopenAndArchiveRoundTrip() throws {
        let model = try makeModel(), actions = model.actions
        let id = UUID().uuidString.lowercased()
        var data = drawing(200); data.width = 1300; data.height = 700; data.paper = "grid"; data.strokes[0].size = 8
        container.mainContext.insert(Drawing(uid: id, data: try DrawingFormat.encode(data)))
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: "![Handwritten note](drawing:\(id))")
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        model.openLeaf(try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid))))
        XCTAssertTrue(model.saveLeafAsNewNote(data))
        let uid = try XCTUnwrap(model.editing?.noteUID), leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(uid)))
        model.closeSavedDrawing(); model.openLeaf(leaf)
        XCTAssertEqual(model.drawing?.initial, data)
        let archive = try StudyExport.data(container.mainContext)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(archive, context: other.mainContext, library: library)
        let there = StudyActions(context: other.mainContext), restored = try XCTUnwrap(there.leaf(leaf.uid))
        let pages = there.leafPages(restored)
        XCTAssertEqual(pages.count, 1); XCTAssertEqual(pages.first?.1, data)
        let stack = WritingLeaves.stack(pages, textWidth: 650, lineHeight: 20)
        XCTAssertEqual(stack[0].scale * data.strokes[0].size, 4, accuracy: 0.001)
        XCTAssertEqual(WritingLeaves.bounds(pages[0].1), CGRect(x: 196, y: 6, width: 48, height: 58))
    }

    func testCopyOfQueuedLeafInkKeepsMovedSourceAncestryForEarlyAndLateErases() throws {
        for early in [true, false] {
            let model = try makeModel(), actions = model.actions
            let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: "Synthetic source")
            let leaf = try actions.addLeaf(note.anchor, noteUID: note.uid)
            let original = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [])
            try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: original)
            let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 100, 0.5], [170, 120, 0.5]])
            let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "page"), change: .add([stroke]), lineEms: 1.5)
            model.strokeOps.add(op); model.strokeOps.drain()
            XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
            let ancestor = try XCTUnwrap(actions.leafElements(leaf).first?.id)
            model.openLeaf(leaf)
            let controller = DrawingController(), store = StrokeStore()
            controller.surface = store; store.controller = controller; store.extras.controller = controller
            model.activeDrawing = controller; controller.usesLeafHistory = true
            controller.leafBaseline = actions.leafElements(leaf)
            let before = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            store.strokesList = before.strokes; controller.saved(before)
            store.shift(dx: 100, dy: 50)
            let moved = store.drawing(width: 1300, height: 700, paper: "grid")
            XCTAssertTrue(model.keepDrawing(moved), model.problem ?? "source move saved")
            let sourceID = try XCTUnwrap(actions.leafElements(leaf).first?.id)
            XCTAssertNotEqual(sourceID, ancestor)
            var removal: WritingChange?
            if early { removal = try actions.removeElements([ancestor], place: leaf.uid) }
            XCTAssertTrue(model.saveLeafAsNewNote(moved), model.problem ?? "copy saved")
            let copy = try XCTUnwrap(model.drawing?.leafUID.flatMap(actions.leaf))
            let page = try XCTUnwrap(model.drawing?.pageUID)
            let elements = actions.writingPieces(place: copy.uid).flatMap(\.elementList)
            let copied = try XCTUnwrap(elements.first)
            let pointers = actions.writingPieces(place: copy.uid).flatMap { $0.replaces[copied.id] ?? [] }
            XCTAssertTrue(Set([sourceID, ancestor]).isSubset(of: Set(pointers)))
            if !early {
                let kept = try XCTUnwrap(actions.leafPages(copy).first?.1)
                XCTAssertEqual(kept, moved)
                XCTAssertEqual(kept.width, 1300); XCTAssertEqual(kept.strokes[0].size * 650 / 1300, 4)
                XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 196, y: 146, width: 78, height: 28))
                removal = try actions.removeElements([ancestor], place: leaf.uid)
            }
            XCTAssertTrue(actions.leafElements(leaf).isEmpty)
            XCTAssertTrue(actions.leafElements(copy).isEmpty, "neither an early nor a late erase can be bypassed by copying")
            let archive = try StudyExport.data(container.mainContext)
            let restoredStore = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            _ = try WebImport.run(archive, context: restoredStore.mainContext, library: library)
            let restoredActions = StudyActions(context: restoredStore.mainContext)
            let restoredCopy = try XCTUnwrap(restoredActions.leaf(copy.uid))
            XCTAssertTrue(restoredActions.leafElements(restoredCopy).isEmpty, "archive restoration follows the same source erase")
            let restoredEdges = restoredActions.writingPieces(place: copy.uid).flatMap { $0.replaces[copied.id] ?? [] }
            XCTAssertEqual(Set(restoredEdges), Set(pointers))
            try actions.restoreElements(undoing: XCTUnwrap(removal).uid, place: leaf.uid)
            let returned = try XCTUnwrap(actions.leafPages(copy).first { $0.0 == page }?.1)
            XCTAssertEqual(returned, moved)
            XCTAssertEqual(returned.width, 1300); XCTAssertEqual(returned.paper, "grid")
            XCTAssertEqual(WritingLeaves.bounds(returned), CGRect(x: 196, y: 146, width: 78, height: 28))
            XCTAssertEqual(returned.strokes[0].size * 650 / 1300, 4)
        }
    }

    func testLegacySourceDropNeverCrossesCopyAncestryInEitherArrivalOrder() throws {
        for early in [false, true] {
            let model = try makeModel(), actions = model.actions
            var data = drawing(200); data.width = 1300; data.paper = "grid"; data.strokes[0].size = 8
            let source = try actions.saveDrawing(data)
            let note = try actions.newNote(XCTUnwrap(model.editing).anchor, body: DrawingFormat.reference(source.uid))
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            model.openLeaf(leaf)
            if early {
                _ = try actions.edit(note, from: actions.current(note), body: "Source page removed")
                XCTAssertTrue(try actions.moveNoteHandwriting(note))
            }
            XCTAssertTrue(model.saveLeafAsNewNote(data), model.problem ?? "copy saved")
            let copy = try XCTUnwrap(model.drawing?.leafUID.flatMap(actions.leaf))
            if !early {
                _ = try actions.edit(note, from: actions.current(note), body: "Source page removed")
                XCTAssertTrue(try actions.moveNoteHandwriting(note))
            }
            let page = try XCTUnwrap(actions.leafPages(copy).first?.1)
            XCTAssertEqual(page, data)
            XCTAssertEqual(WritingLeaves.bounds(page), CGRect(x: 196, y: 6, width: 48, height: 58))
            XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
            XCTAssertEqual(actions.leafPages(leaf).first?.1,data,"the old-device link deletion never changes N3 ink")
        }
    }

    func testUndoBringBackKeepsLegacyDropProvenanceAndTheSaveAsNewNoteCopyForBothReceiptFormats() throws {
        for olderReceipt in [false, true] {
            let model = try makeModel(), actions = model.actions
            var data = drawing(200); data.width = 1300; data.paper = "grid"; data.strokes[0].size = 8
            let source = try actions.saveDrawing(data)
            let note = try actions.newNote(XCTUnwrap(model.editing).anchor, body: DrawingFormat.reference(source.uid))
            let revision = try actions.edit(note,from:actions.current(note),body:"Source page removed on 0.111")
            XCTAssertTrue(try actions.moveNoteHandwriting(note))
            let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
            let first = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first { WritingRule.drawable($0) && !$0.elementList.isEmpty })
            // One accepted FIRST move covers the drop. Its immutable change can lag its
            // completion/pieces; a later competing snapshot must never supply this drop.
            let delayed = try XCTUnwrap(actions.writingChanges(place:leaf.uid).first { $0.sourceRecordUID == "leaf-revision/" + revision.uid })
            let delayedID = delayed.uid, delayedElements = delayed.elementIDs, delayedDate = delayed.createdAt
            container.mainContext.delete(delayed); try container.mainContext.save()
            let moment = History.Moment(id: first.uid, at: first.createdAt, label: "Before the old-build page drop")
            model.openLeaf(leaf)
            XCTAssertTrue(model.saveLeafAsNewNote(data), model.problem ?? "copy saved")
            let copy = try XCTUnwrap(model.drawing?.leafUID.flatMap(actions.leaf))
            let copyIDs = actions.leafElements(copy).map(\.id)
            let migrated = WritingChange(uid:delayedID,placeUID:leaf.uid,action:"remove",elementIDs:delayedElements,sourceRecordUID:"leaf-revision/"+revision.uid,createdAt:delayedDate,device:"")
            container.mainContext.insert(migrated); try container.mainContext.save()
            let drop = try XCTUnwrap(actions.writingChanges(place: leaf.uid).first {
                $0.action == "remove" && $0.sourceRecordUID == "leaf-revision/" + revision.uid
            })
            XCTAssertNil(drop.byPieceUID)
            XCTAssertTrue(actions.leafElements(leaf).isEmpty)
            XCTAssertEqual(actions.leafElements(copy).map(\.id), copyIDs)
            let group = try XCTUnwrap(actions.bringBackPlace(leaf.uid, moment: moment))
            XCTAssertEqual(actions.leafElements(leaf).count, 1)
            XCTAssertEqual(actions.leafElements(copy).map(\.id), copyIDs)
            let event = try XCTUnwrap(actions.fetch(HistoryEvent.self).first {
                $0.kind == "history-bring-back" && $0.itemUID == group
            })
            var receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(event.detail.utf8)) as? [String: Any])
            var changes = try XCTUnwrap(receipt["changes"] as? [[String: Any]])
            XCTAssertEqual(changes.count, 1)
            XCTAssertEqual(changes.first?["removal"] as? String, drop.uid)
            if olderReceipt {
                for i in changes.indices { changes[i].removeValue(forKey: "sourceRecord") }
                receipt["changes"] = changes
                event.detail = String(decoding: try JSONSerialization.data(withJSONObject: receipt, options: [.sortedKeys]), as: UTF8.self)
                try actions.context.save()
            } else {
                XCTAssertEqual(changes.first?["sourceRecord"] as? String, drop.sourceRecordUID)
            }
            let previous = Set(actions.writingChanges(place: leaf.uid).map(\.uid))
            try actions.undoPlaceBringBack(group)
            // N7's follow-up: the compensation hides only the frozen scope (history-remove), never a
            // carrying erase, and keeps the drop's provenance.
            let compensation = try XCTUnwrap(actions.writingChanges(place: leaf.uid).first {
                !previous.contains($0.uid) && $0.action == "history-remove"
            })
            XCTAssertEqual(compensation.sourceRecordUID, drop.sourceRecordUID)
            XCTAssertTrue(actions.leafElements(leaf).isEmpty)
            XCTAssertEqual(actions.leafElements(copy).map(\.id), copyIDs, "Undo of a legacy drop must never become a standing erase in another note")
            let shown = try XCTUnwrap(actions.leafPages(copy).first?.1)
            XCTAssertEqual(shown, data)
            XCTAssertEqual(shown.width, 1300); XCTAssertEqual(shown.height, 700); XCTAssertEqual(shown.paper, "grid")
            XCTAssertEqual(WritingLeaves.bounds(shown), CGRect(x: 196, y: 6, width: 48, height: 58))
            XCTAssertEqual(shown.strokes[0].size * 650 / Double(shown.width), 4, accuracy: 0.001)
            try actions.undoPlaceBringBack(group)
            XCTAssertEqual(actions.writingChanges(place: leaf.uid).filter { !previous.contains($0.uid) }.count, 1, "Undo remains idempotent")
        }
    }

    func testLaterUnreplayableDrawingStaysReachableBesideCompletedLeaf() async throws {
        let model = try makeModel(), actions = model.actions
        var shared = drawing(100); shared.width = 1300; shared.paper = "grid"
        let a = try actions.saveDrawing(shared), b = try actions.saveDrawing(shared)
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor,
            body: "Two pages\n\n" + DrawingFormat.reference(a.uid) + "\n\n" + DrawingFormat.reference(b.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        _ = try actions.edit(note, from: actions.current(note), body: "Both pages dropped")
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        var added = shared; added.strokes = drawing(500).strokes
        _ = try actions.writeLeaf(leaf, page: a.uid, baseline: actions.leafElements(leaf,page:a.uid), drawing: added)
        var pending = shared; pending.strokes += drawing(900).strokes
        let c = try actions.saveDrawing(pending)
        _ = try actions.edit(note, from: actions.current(note), body: "Reappended\n\n" + DrawingFormat.reference(c.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note), "completed notes never inspect a later tied graph")
        XCTAssertTrue(actions.noteHandwritingMoved(note), "the already saved leaf stays moved")
        XCTAssertNil(LeafMigrationCache.of(container.mainContext).held[note.uid])
        XCTAssertEqual(actions.leafPages(leaf).first?.1, added)
        let previous = Store.n3Backup; Store.n3Backup = true
        defer { Store.n3Backup = previous }
        if let task = model.moveLeavesInBackground(replaying: { input in XCTFail("completed notes must never reach the replay worker"); return LeafMigration.replay(input) }) { await task.value }
        XCTAssertEqual(model.pulse.ledger.olderDeviceLeaves,1)
        if let task = model.moveLeavesInBackground(replaying: { input in XCTFail("completed notes must never reach the replay worker"); return LeafMigration.replay(input) }) { await task.value }
        XCTAssertEqual(model.pulse.ledger.olderDeviceLeaves,1,"a repeated background pass cannot substitute the last good replay for the pending graph")
        let pages = actions.notePages(note)
        XCTAssertEqual(pages.compactMap(\.1), [added,shared,pending], "both N3 writing and unreplayable legacy ink are readable/exportable")
        XCTAssertEqual(actions.noteDrawing(c.uid, noteUID: note.uid), pending)
        model.openNoteLeaf(note, drawingUID: c.uid)
        XCTAssertEqual(model.drawing?.replacing, c.uid); XCTAssertNil(model.drawing?.leafUID)
        XCTAssertEqual(model.drawing?.initial, pending)
        let exported = try XCTUnwrap(model.handwritingSource(note, only: c.uid)?.drawings.first)
        XCTAssertEqual(exported, pending); XCTAssertEqual(exported.width,1300)
        XCTAssertEqual(WritingLeaves.bounds(exported), CGRect(x: 98,y: 8,width: 844,height: 54))
        XCTAssertTrue(exported.strokes.allSatisfy { $0.size * 650 / Double(exported.width) == 2 })
        var edited = pending; edited.strokes += drawing(1100).strokes
        XCTAssertTrue(model.keepDrawing(edited), model.problem ?? "the unresolved old box must stay writable")
        let saved = try XCTUnwrap(model.drawing?.replacing)
        XCTAssertEqual(actions.drawing(saved), edited)
        XCTAssertEqual(actions.leafPages(leaf).first?.1,added)
    }

    func testColdCacheCopyUsesDurableAliasesWithoutKeepingTheSelectedFrozenLink() throws {
        let model = try makeModel(), actions = model.actions
        var original = drawing(100); original.width = 1300; original.paper = "grid"
        let a = try actions.saveDrawing(original)
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: DrawingFormat.reference(a.uid))
        var replacement = original; replacement.strokes = drawing(300).strokes
        let b = try actions.saveDrawing(replacement)
        _ = try actions.edit(note, from: actions.current(note), body: DrawingFormat.reference(b.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        var live = replacement; live.strokes = drawing(500).strokes
        _ = try actions.writeLeaf(leaf, page: a.uid, baseline: actions.leafElements(leaf), drawing: live)
        LeafMigrationCache.of(container.mainContext).replays.removeAll()
        model.openLeaf(leaf, page: a.uid)
        XCTAssertTrue(model.saveLeafAsNewNote(live),model.problem ?? "durable first-move aliases resolve with a cold replay cache")
        let copy = try XCTUnwrap(model.editing?.noteUID.flatMap(actions.note))
        XCTAssertTrue(DrawingFormat.references(in: actions.body(copy)).isEmpty)
        _ = try actions.moveNoteHandwriting(copy)
        let pages = actions.notePages(copy).compactMap(\.1)
        XCTAssertEqual(pages,[live]); XCTAssertEqual(pages.first?.width,1300)
        XCTAssertEqual(pages.first.flatMap(WritingLeaves.bounds),CGRect(x:498,y:8,width:44,height:54))
        XCTAssertEqual(pages.first?.strokes.first.map { $0.size * 650 / 1300 },2)
    }

    func testCompletedLeafKeepsLaterOldBoxSavesSeparate() throws {
        let model = try makeModel(), actions = model.actions
        let first = try actions.saveDrawing(drawing(100))
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: DrawingFormat.reference(first.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        var changed = drawing(200); changed.width = 1300; changed.paper = "grid"; changed.strokes[0].size = 8
        let later = try actions.saveDrawing(changed)
        _ = try actions.edit(note, from: actions.current(note), body: DrawingFormat.reference(later.uid))
        model.open(note)
        model.drawing = .init(replacing: later.uid, initial: changed)
        let pieces = actions.fetch(WritingPiece.self).count
        XCTAssertTrue(model.keepDrawing(changed),model.problem ?? "the old-device drawing saves separately")
        XCTAssertNil(model.drawing?.leafUID)
        XCTAssertEqual(actions.fetch(WritingPiece.self).count,pieces)
        XCTAssertTrue(actions.noteHandwritingMoved(note))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        XCTAssertEqual(actions.leafPages(leaf).first?.1,drawing(100))
        XCTAssertEqual(actions.drawing(try XCTUnwrap(model.drawing?.replacing)),changed)
    }

    func testNewLegacyRevisionKeepsLeafAndLegacyEntryPermanentlySeparate() throws {
        let model = try makeModel(), actions = model.actions
        let a = try actions.saveDrawing(drawing(100))
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: DrawingFormat.reference(a.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        model.open(note)
        var newer = drawing(200); newer.width = 1300; newer.paper = "grid"; newer.strokes[0].size = 8
        let c = try actions.saveDrawing(newer)
        _ = try actions.edit(note, from: actions.current(note), body: DrawingFormat.reference(c.uid))
        XCTAssertTrue(actions.noteHandwritingMoved(note), "a new legacy revision cannot unmove saved leaf writing")
        model.editDrawing(c.uid)
        XCTAssertNil(model.drawing?.leafUID)
        XCTAssertEqual(model.drawing?.replacing,c.uid)
        XCTAssertEqual(model.drawing?.initial,newer,"new legacy writing remains reachable beside the completed leaf")
        XCTAssertEqual(actions.notePages(note).compactMap(\.1),[drawing(100),newer])
        model.drawing = nil
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        XCTAssertTrue(actions.noteHandwritingMoved(note))
        model.openNoteLeaf(note, drawingUID: c.uid)
        XCTAssertNil(model.drawing?.leafUID); XCTAssertEqual(model.drawing?.replacing,c.uid)
        XCTAssertEqual(model.drawing?.initial?.strokes, newer.strokes)
        let data = try XCTUnwrap(model.drawing?.initial)
        XCTAssertEqual(WritingLeaves.bounds(data), CGRect(x: 196, y: 6, width: 48, height: 58))
        XCTAssertEqual(650 / Double(data.width) * data.strokes[0].size, 4, accuracy: 0.001)
    }

    func testInlineLeafUndoKeepsOriginalIDsAndOnlyItsOwnRemovals() throws {
        for independentErase in [false, true] {
            let model = try makeModel(), actions = model.actions
            let leaf = try actions.addLeaf(try XCTUnwrap(model.editing).anchor)
            var data = drawing(200); data.width = 1300; data.paper = "grid"; data.strokes[0].size = 8
            let elements = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: data)
            let id = try XCTUnwrap(elements.first?.id)
            let flag = QuestionFlag(); flag.leafUID = leaf.uid; flag.pageUID = "page"
            flag.elementIDsJSON = WritingRule.json([id]); container.mainContext.insert(flag)
            let queue = model.strokeOps
            XCTAssertTrue(queue.actions.context === model.context, "a recycled model address must never reuse another window's queue")
            let seen = try PageWritings.encoded(data.strokes)
            let space = LeafStrokeSpace(source: .init(uid: "page", geometry: WritingLeaves.Geometry(data), elements: elements))
            let prepared = try StrokeOps.prepare(.remove(data.strokes, seen: seen), on: seen, leafSpace: space)
            XCTAssertEqual(prepared.leafRemovedIDs, [id], "the size-8 stroke matches exactly on the 1300-wide grid; no reader rescaling")
            let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "page"), change: .remove(data.strokes, seen: seen), lineEms: 1.5)
            queue.add(op); queue.drain()
            XCTAssertEqual(queue.state(of: op.id), .committed)
            XCTAssertEqual(queue.entries.first { $0.op.id == op.id }?.applied?.leafRemovedIDs, [id])
            XCTAssertTrue(actions.leafElements(leaf).isEmpty)
            if independentErase { try actions.removeElements([id], place: leaf.uid) }
            model.undoInk()
            let restored = actions.leafElements(leaf)
            XCTAssertEqual(restored.map(\.id), independentErase ? [] : [id])
            if independentErase { XCTAssertNil(actions.leafFlagRegion(flag)) }
            else {
                let shown = try XCTUnwrap(actions.leafPages(leaf).first?.1)
                XCTAssertEqual(shown.strokes, data.strokes)
                XCTAssertEqual(actions.leafFlagRegion(flag), CGRect(x: 196, y: 6, width: 48, height: 58))
                XCTAssertEqual(shown.width, 1300)
                XCTAssertEqual(650 / Double(shown.width) * shown.strokes[0].size, 4, accuracy: 0.001)
            }
        }
    }

    func testLiveExportSourceKeepsMovedLeafInkAndUnmovedLegacyFallback() throws {
        let model = try makeModel(), actions = model.actions
        model.editorText = "Fresh leaf-only note"; model.save()
        let note = try XCTUnwrap(model.editing?.noteUID.flatMap(actions.note))
        let leaf = try actions.addLeaf(note.anchor, noteUID: note.uid)
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: drawing(300))
        model.changed()
        XCTAssertEqual(model.handwritingSource(note)?.drawings.first?.strokes, drawing(300).strokes)
        XCTAssertEqual(actions.notePages(note).first?.1?.strokes, drawing(300).strokes)
        let id = UUID().uuidString.lowercased()
        container.mainContext.insert(Drawing(uid: id, data: try DrawingFormat.encode(drawing(100))))
        let legacy = try actions.newNote(note.anchor, body: "![Handwritten note](drawing:\(id))")
        XCTAssertTrue(try actions.moveNoteHandwriting(legacy))
        let moved = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(legacy.uid)))
        try actions.writeLeaf(moved, page: id, baseline: actions.leafElements(moved), drawing: drawing(500))
        XCTAssertEqual(model.handwritingSource(legacy, only: id)?.drawings.first?.strokes, drawing(500).strokes)
        XCTAssertEqual(model.handwritingSource(legacy, only: id)?.drawings.first?.strokes.first?.size, 4)
        let live = try XCTUnwrap(actions.notePages(legacy).first?.1)
        XCTAssertEqual(live.strokes, drawing(500).strokes)
        XCTAssertEqual(WritingLeaves.bounds(live), CGRect(x: 498, y: 8, width: 44, height: 54))
        XCTAssertEqual(WritingLeaves.stack([(id, live)], textWidth: 650, lineHeight: 20)[0].scale * live.strokes[0].size, 2.6, accuracy: 0.001)
        LeafMigrationCache.of(container.mainContext).held[legacy.uid] = "Synthetic arriving history"
        XCTAssertEqual(model.handwritingSource(legacy, only: id)?.drawings.first?.strokes, drawing(500).strokes, "an old hold entry cannot unmove completed writing")
        XCTAssertEqual(actions.notePages(legacy).first?.1?.strokes, drawing(500).strokes)
        let untouched = try actions.saveDrawing(drawing(100))
        let held = try actions.newNote(note.anchor,body:DrawingFormat.reference(untouched.uid))
        LeafMigrationCache.of(container.mainContext).held[held.uid] = "Synthetic initial hold"
        XCTAssertEqual(model.handwritingSource(held)?.drawings.first?.strokes,drawing(100).strokes)
        XCTAssertEqual(actions.notePages(held).first?.1?.strokes,drawing(100).strokes)
    }

    func testLiveNotePageIDOpensTheRequestedPageInTheBox() throws {
        let model = try makeModel(), actions = model.actions
        model.editorText = "Two live pages"; model.save()
        let note = try XCTUnwrap(model.editing?.noteUID.flatMap(actions.note))
        let leaf = try actions.addLeaf(note.anchor, noteUID: note.uid)
        try actions.writeLeaf(leaf, page: "first", baseline: [], drawing: drawing(100))
        try actions.writeLeaf(leaf, page: "second", baseline: [], drawing: drawing(500))
        model.editDrawing("second")
        XCTAssertEqual(model.drawing?.pageUID, "second")
        XCTAssertEqual(model.drawing?.initial?.strokes, drawing(500).strokes)
        XCTAssertEqual(model.drawing?.initial?.strokes.first?.size, 4)
        XCTAssertEqual(model.drawing?.initial.flatMap(WritingLeaves.bounds), CGRect(x: 498, y: 8, width: 44, height: 54))
    }

    func testCopyingAMovedLeafPageDoesNotImportItsFrozenLinkAgain() throws {
        let model = try makeModel(), actions = model.actions
        let selected = UUID().uuidString.lowercased(), other = UUID().uuidString.lowercased()
        let selectedPage = DrawingData(width: 1300, height: 700, paper: "grid", strokes: drawing(1200).strokes)
        container.mainContext.insert(Drawing(uid: selected, data: try DrawingFormat.encode(selectedPage)))
        container.mainContext.insert(Drawing(uid: other, data: try DrawingFormat.encode(drawing(300))))
        let words = "Keep these words\n\n![Handwritten note](drawing:\(selected))\n\n![Handwritten note](drawing:\(other))"
        let note = try actions.newNote(try XCTUnwrap(model.editing).anchor, body: words)
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let source = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        model.openLeaf(source, page: selected)
        XCTAssertNil(model.drawing?.replacing, "the copy starts from a moved page, not a legacy box")
        XCTAssertTrue(model.saveLeafAsNewNote(selectedPage), model.problem ?? "copy should save")
        let copy = try XCTUnwrap(model.editing?.noteUID.flatMap(actions.note))
        XCTAssertNotEqual(copy.uid, note.uid)
        XCTAssertEqual(DrawingFormat.references(in: actions.body(copy)), [other], "only the selected lineage's link is reconciled")
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(copy.uid)))
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2, "one copied page plus the other legacy page, never the selected page twice")
        let copied = try XCTUnwrap(pages.first { $0.0 == model.drawing?.pageUID }?.1)
        XCTAssertEqual(copied.strokes, selectedPage.strokes)
        XCTAssertEqual(copied.strokes.first?.size, 4)
        XCTAssertEqual(WritingLeaves.bounds(copied), CGRect(x: 1198, y: 8, width: 44, height: 54))
        XCTAssertEqual(actions.body(note), words, "the original frozen revision is untouched")
        XCTAssertTrue(try actions.moveNoteHandwriting(copy))
        XCTAssertEqual(actions.leafPages(leaf).count, 2, "continuous replay is idempotent")
    }

    func testHandwritingAddedToTypedNoteKeepsBoxPerVerseWithoutABodyLink() throws {
        let model = try makeModel()
        model.editorText = "Typed words stay"
        model.save()
        let note = try XCTUnwrap(model.editing?.noteUID.flatMap(model.actions.note))
        XCTAssertFalse(model.addsToHandwriting)
        model.drawInNote()
        XCTAssertNotNil(model.drawing?.leafUID)
        XCTAssertTrue(model.finishDrawing(drawing(100)))
        XCTAssertNil(model.drawing)
        XCTAssertEqual(model.actions.body(note), "Typed words stay")
        XCTAssertTrue(model.addsToHandwriting, "a live note leaf does not need a body link")
        model.selection = .init(start: 2, end: 2)
        model.addSelectionToNote()
        XCTAssertEqual(model.drawing?.leafUID, WritingLeaves.noteUID(note.uid))
        XCTAssertNotNil(model.drawing?.adding?.passage)
        model.closeSavedDrawing()
        let leaf = try XCTUnwrap(model.actions.leaf(WritingLeaves.noteUID(note.uid)))
        try model.actions.remove(leaf); model.changed()
        XCTAssertFalse(model.addsToHandwriting, "removed leaf handwriting is not a writable destination")
        try model.actions.remove(leaf, restore: true); model.changed()
        XCTAssertTrue(model.addsToHandwriting)
    }

    func testTheClockSavesAtAPauseAndAtMostEveryTenMinutes() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var clock = AutosaveClock()
        XCTAssertNil(clock.delay(now: t0), "nothing written, nothing to save")
        clock.changed(at: t0)
        XCTAssertEqual(clock.delay(now: t0), 120, "two minutes after writing pauses")
        clock.changed(at: t0 + 60)
        XCTAssertEqual(clock.delay(now: t0 + 60), 120, "counted from the latest change")
        // Steady writing, a stroke every 30 seconds: saved ten minutes after the first unsaved change.
        var t = t0 + 60
        while t < t0 + 900 { t += 30; clock.changed(at: t) }
        XCTAssertEqual(clock.delay(now: t), 0, "due: ten minutes into steady writing")
        // Saved as the page was at t0 + 600; writing went on: the next save no sooner than ten
        // minutes after that one, however soon the writing pauses.
        clock.saved(startedAt: t0 + 600)
        XCTAssertEqual(clock.delay(now: t0 + 900), 300)
        // A failure pauses it; a save by hand ends the pause.
        clock.failed()
        XCTAssertNil(clock.delay(now: t0 + 2000))
        clock.saved(startedAt: t0 + 2000)
        XCTAssertNil(clock.delay(now: t0 + 2000), "nothing written since")
        clock.changed(at: t0 + 2100)
        XCTAssertEqual(clock.delay(now: t0 + 2100), 500, "the floor: ten minutes after the last save")
        clock.nothingToSave()
        XCTAssertNil(clock.delay(now: t0 + 2100))
    }

    // MARK: Checked before the drawing is saved

    /// A save the note would refuse makes no drawing: a note in Trash, a title too long to keep.
    /// The box's saves by itself would otherwise leave a drawing no note names at every try.
    func testARefusedSaveLeavesNoDrawingNoNoteNames() throws {
        let model = try makeModel()
        model.editorText = "Held by God"
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.keepDrawing(drawing(1)))
        let before = drawings(model)

        model.editingTitle = String(repeating: "Long ", count: 60)
        XCTAssertFalse(model.keepDrawing(drawing(2)))
        XCTAssertFalse(model.finishDrawing(drawing(2)))
        XCTAssertEqual(drawings(model), before, "no drawing made for a save that was refused")
        model.editingTitle = ""

        let note = try XCTUnwrap(model.actions.note(XCTUnwrap(model.editing?.noteUID)))
        try model.actions.trash(note)
        XCTAssertFalse(model.keepDrawing(drawing(3)))
        XCTAssertEqual(drawings(model), before)
    }

    /// The way out of a failed save: the page as a new note on the same words, the old note
    /// untouched (here in Trash, still holding its page).
    func testAPageItsNoteCantTakeIsSavedAsANewNote() throws {
        let model = try makeModel()
        model.editorText = "Held by God"
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.keepDrawing(drawing(1)))
        let oldNote = try XCTUnwrap(model.editing?.noteUID)
        try model.actions.trash(XCTUnwrap(model.actions.note(oldNote)))
        XCTAssertFalse(model.keepDrawing(drawing(2)))

        XCTAssertTrue(model.saveDrawingAsNewNote(drawing(2)))
        let newNote = try XCTUnwrap(model.editing?.noteUID)
        XCTAssertNotEqual(newNote, oldNote)
        let body = try XCTUnwrap(model.actions.current(XCTUnwrap(model.actions.note(newNote)))?.body)
        XCTAssertTrue(body.hasPrefix("Held by God"), "its typed words come with it")
        let leaf = try XCTUnwrap(model.drawing?.leafUID.flatMap(model.actions.leaf))
        let page = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(model.actions.leafPages(leaf).first { $0.0 == page }?.1.strokes.first?.points.first?.first, 2)
        XCTAssertNil(model.drawing?.replacing, "the box goes on with the leaf; no new Drawing")
        let old = try XCTUnwrap(model.actions.note(oldNote))
        XCTAssertNotNil(old.deletedAt, "the old note stays in Trash")
        XCTAssertEqual(DrawingFormat.references(in: model.actions.current(old)?.body ?? "").count, 1, "with its page")
    }

    /// The way out keeps the page's marks with it, listed under the new note; and when a mark
    /// stops the save (one a recovery copy brought back that needs comparing), nothing is made and
    /// the old note stays open.
    func testSavingAsANewNoteKeepsTheMarksAndMakesNothingWhenStopped() throws {
        let model = try makeModel()
        let controller = DrawingController()
        model.activeDrawing = controller
        model.editorText = "Held by God"
        let prayer = QuestionMark(rect: CGRect(x: 10, y: 10, width: 60, height: 40), purpose: .prayer)
        controller.questions = [prayer]
        controller.questionsBaseline = []
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.keepDrawing(drawing(1)))
        let oldNote = try XCTUnwrap(model.editing?.noteUID)
        try model.actions.trash(XCTUnwrap(model.actions.note(oldNote)))
        XCTAssertFalse(model.keepDrawing(drawing(2)))

        // Stopped by a mark that needs comparing: no note made, the old one still open.
        let notes = model.actions.fetch(Note.self).count, pages = drawings(model)
        controller.questionsNeedingComparison = [prayer.id]
        XCTAssertFalse(model.saveDrawingAsNewNote(drawing(2)))
        XCTAssertEqual(model.actions.fetch(Note.self).count, notes)
        XCTAssertEqual(drawings(model), pages, "no drawing made either")
        XCTAssertEqual(model.editing?.noteUID, oldNote)

        // Compared: saved as a new note, the prayer on the new page and named by the new note.
        controller.questionsNeedingComparison = []
        let generation = controller.generation
        XCTAssertTrue(model.saveDrawingAsNewNote(drawing(2)))
        let newNote = try XCTUnwrap(model.editing?.noteUID)
        let page = try XCTUnwrap(model.drawing?.pageUID)
        let flags = model.actions.fetch(QuestionFlag.self).filter { $0.kind == "ink" && $0.removedAt == nil && $0.noteUID == newNote }
        XCTAssertEqual(flags.count, 1)
        XCTAssertEqual(flags.first?.pageUID, page)
        XCTAssertEqual(flags.first?.noteUID, newNote, "listed with the new note")

        // The box goes on from the page just saved, as after Done's save: nothing new to save, and a
        // mark taken off afterwards stays off (it read as made elsewhere and came back on the next
        // page: the data-safety re-review).
        XCTAssertTrue(controller.saving.inStudy)
        XCTAssertTrue(model.activeDrawing === controller, "the same box continues on the saved leaf")
        XCTAssertGreaterThan(controller.generation, generation, "the successful save advances the recovery generation")
        XCTAssertEqual(controller.questionsBaseline.map(\.id), controller.questions.map(\.id))
        XCTAssertEqual(model.drawing?.questionsBaseline?.map(\.id), controller.questions.map(\.id), "reopening the request keeps the copied mark identities")
        controller.questions = []
        XCTAssertTrue(model.keepDrawing(drawing(3)), model.problem ?? "the leaf and prayer removal should save together")
        let latest = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertEqual(latest, page, "a named leaf page keeps its identity")
        let live = model.actions.fetch(QuestionFlag.self).filter { $0.kind == "ink" && $0.removedAt == nil && $0.noteUID == newNote }
        XCTAssertTrue(live.isEmpty, "the prayer taken off came back: \(live.map(\.drawingUID))")
        XCTAssertTrue(controller.saving.inStudy)
        XCTAssertTrue(controller.questionsBaseline.isEmpty)
        let saved = try XCTUnwrap(model.actions.leafPages(try XCTUnwrap(model.drawing?.leafUID.flatMap(model.actions.leaf))).first { $0.0 == page }?.1)
        XCTAssertEqual(saved.strokes, drawing(3).strokes, "the writing saves with the flag removal")
        XCTAssertEqual(saved.strokes.first?.size, 4)
        XCTAssertFalse(model.context.hasChanges)
    }

    // MARK: Typed notes

    /// The editor's words save themselves (30 seconds after typing pauses, NoteEditorView), kept as
    /// typed, one revision for each stretch of typing; switching note saves the open one first.
    func testTypedWordsSaveThemselvesAndSwitchingSavesFirst() throws {
        let model = try makeModel()
        model.editorText = "Grace "
        XCTAssertTrue(model.autosaveNote())
        let noteUID = try XCTUnwrap(model.editing?.noteUID)
        XCTAssertEqual(model.editing?.body, "Grace ", "as typed, the space kept")
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 1)
        XCTAssertTrue(model.autosaveNote(), "nothing new: nothing to save")
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 1, "no revision for nothing")
        model.editorText = "Grace upon grace"
        // Another note opened: the open one saves itself first, rather than asking.
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)))
        XCTAssertEqual(model.actions.revisions(of: noteUID).count, 2)
        XCTAssertEqual(model.actions.current(try XCTUnwrap(model.actions.note(noteUID)))?.body, "Grace upon grace")
        XCTAssertNil(model.editing?.noteUID, "the new note is open")
    }

    /// A save that fails (a title too long to keep) keeps the editor open with its words, saying why,
    /// and another note can't take its place; a draft from Claude never saves by itself.
    func testAFailedSaveKeepsTheWords() throws {
        let model = try makeModel()
        model.editorText = "Held by God"
        model.editingTitle = String(repeating: "Long ", count: 60)
        XCTAssertFalse(model.autosaveNote())
        XCTAssertNotNil(model.noteSaveProblem)
        XCTAssertFalse(model.newNote(on: try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2)))
        XCTAssertEqual(model.editing?.body, "Held by God", "the words are still open")
        model.editingTitle = "Held"
        XCTAssertTrue(model.autosaveNote())
        XCTAssertNil(model.noteSaveProblem)

        var e = try XCTUnwrap(model.editing)
        e.draftUID = "draft-1"
        e.body += " more"
        model.editing = e
        XCTAssertFalse(model.autosaveNote(), "a draft waits for Accept")
    }

    // MARK: Typing and other versions

    func testWritingAutosaveKeepsTypedWhitespaceAfterTheKeyboardHandoff() throws {
        for moved in [false,true] { for wordsSaveFirst in [false,true] { for ending in [" "," \n","\t "] {
            container = try ModelContainer(for:Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
            let model = try makeModel()
            model.editorText = "Words before the drawing"
            model.drawing = AppModel.DrawingRequest()
            var first = drawing(100); first.width = 1300
            var words = DrawingTypedWords()
            XCTAssertTrue(model.keepDrawing(first, keepingTyped: words.keepingTyped(focused: false, automatically: true)))
            XCTAssertTrue(model.editorText.hasSuffix("[✎ drawing 1]"), "the first ink save tidies the placeholder's trailing newline")
            let note = try XCTUnwrap(model.editing?.noteUID.flatMap(model.actions.note))
            if moved { XCTAssertTrue(try model.actions.moveNoteHandwriting(note)) }
            let typed = model.editorText + "\nGod is" + ending
            model.editorText = typed
            words.changed() // the typed words' binding, before focus can leave for the pen
            // Keyboard hiding and ink autosave can save in either order, after focus is gone.
            if wordsSaveFirst { model.save(keepingTyped:true); words.saved() }
            XCTAssertEqual(model.editorText,typed)
            var written = first; written.strokes += drawing(500).strokes
            XCTAssertTrue(model.keepDrawing(written, keepingTyped: words.keepingTyped(focused: false, automatically: true)),
                          model.problem ?? "the stroke saves after keyboard dismissal")
            XCTAssertEqual(model.editorText,typed,"ink saving must not tidy a space or Return just typed")
            // A redirected leaf save handles ink independently; the keyboard callback saves
            // any remaining typed note body after it.
            if !wordsSaveFirst, model.editing?.isUnsaved == true { model.save(keepingTyped:true); words.saved() }
            XCTAssertEqual(model.editing?.body,model.editing?.original)
            XCTAssertTrue(model.editing?.body.hasSuffix(ending) ?? false)
            XCTAssertEqual(DrawingFormat.references(in:try XCTUnwrap(model.editing?.body)).count,1)
            let kept = moved ? model.drawing?.leafUID.flatMap(model.actions.leaf).flatMap { model.actions.leafPages($0).first?.1 }
                             : model.drawing?.replacing.flatMap(model.actions.drawing)
            XCTAssertEqual(kept,written); XCTAssertEqual(kept?.width,1300)
            XCTAssertEqual(kept.flatMap(WritingLeaves.bounds),CGRect(x:98,y:8,width:444,height:54))
            let stored = model.actions.body(note)
            XCTAssertTrue(stored.hasSuffix("God is"), "the revision stays tidy while the live editor keeps its space")
            model.editorText += "good"
            XCTAssertTrue(model.editorText.hasSuffix("God is" + ending + "good"),"the next word follows the space, without joining on")
            if !moved {
                model.editorText += " "
                XCTAssertTrue(model.keepDrawing(written, keepingTyped: words.keepingTyped(focused: false, automatically: false)))
                XCTAssertTrue(model.editorText.hasSuffix("good"), "explicit Save outside typing still tidies")
                words.folded()
                XCTAssertFalse(words.keepingTyped(focused: false, automatically: true), "folding the words ends their typing session")
            }
        } } }
    }

    /// A save made while typing (the box's saves by itself) keeps the title as typed, a space at its
    /// end included; the saved title is the tidied one, and nothing reads as unsaved.
    func testASaveWhileTypingKeepsTheTitleAsTyped() throws {
        let model = try makeModel()
        model.editorText = "Held by God"
        model.editingTitle = "Grace "
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.keepDrawing(drawing(1), keepingTyped: true))
        XCTAssertEqual(model.editing?.titleText, "Grace ", "as typed")
        XCTAssertEqual(model.editing?.savedTitle, "Grace")
        XCTAssertEqual(model.editing?.isUnsaved, false)
        // A save not made while typing tidies the field, as always.
        model.editingTitle = "Grace upon grace "
        XCTAssertTrue(model.keepDrawing(drawing(2)))
        XCTAssertEqual(model.editing?.titleText, "Grace upon grace")
    }

    /// Another version of the note arriving while the box is open (another device, another window,
    /// Claude) stops the box's saves: the versions are filled in, so saving waits for the choice.
    func testAnotherVersionStopsTheBoxsSaves() throws {
        let model = try makeModel()
        model.editorText = "Held by God"
        model.drawing = AppModel.DrawingRequest()
        XCTAssertTrue(model.keepDrawing(drawing(1)))
        XCTAssertFalse(model.noticeOtherVersions(), "no other version yet")
        XCTAssertNil(model.drawingWaits)
        let e = try XCTUnwrap(model.editing)
        let note = try XCTUnwrap(model.actions.note(XCTUnwrap(e.noteUID)))
        let base = model.actions.revisions(of: note.uid).first { $0.uid == e.baseUID }
        _ = try model.actions.edit(note, from: base, body: e.body + "\nTyped on the Mac")
        XCTAssertTrue(model.noticeOtherVersions())
        XCTAssertEqual(model.drawingWaits, .versions)
        XCTAssertFalse(model.editing?.otherHeads.isEmpty ?? true)
    }
}
