import SwiftData
import AppKit
import XCTest

@MainActor final class LeafEditingTests: XCTestCase {
    func testOlderDeviceControlIsAccessibleAndOpensTheSeparateDrawing() throws {
        let view = WritingBlockView(uid: "leaf-page")
        view.frame = CGRect(x: 0, y: 0, width: 650, height: 500)
        var block = PageWritings.Block(uid: "leaf-page", place: .room, start: 1, end: 1, height: 100, leafUID: "leaf", pageUID: "page", leafFirst: true)
        func buttons(_ node: NSView) -> [NSButton] { (node as? NSButton).map { [$0] } ?? node.subviews.flatMap(buttons) }
        view.show(block, em: 18, lineHeight: 24, lineEms: 1.4, dark: false)
        XCTAssertFalse(buttons(view).contains { $0.accessibilityIdentifier() == "leaf.olderDevice" && !$0.isHidden && $0.superview?.isHidden == false })
        block.leafOlderDevice = true
        var opened: String?
        view.onLeaf = { event in if case .olderDevice(let uid) = event { opened = uid }; return true }
        view.show(block, em: 18, lineHeight: 24, lineEms: 1.4, dark: false)
        let button = try XCTUnwrap(buttons(view).first { $0.accessibilityIdentifier() == "leaf.olderDevice" })
        XCTAssertEqual(button.title, "Edited on an older device")
        XCTAssertFalse(button.superview?.isHidden ?? true)
        button.performClick(nil); XCTAssertEqual(opened, "leaf")
        XCTAssertEqual(view.canvasOrigin.y, 48)
        var plain = block; plain.leafOlderDevice = false
        XCTAssertEqual(PageWritings.shownHeight(block,lineEms:1.4)-PageWritings.shownHeight(plain,lineEms:1.4),1.4,accuracy:0.001)
    }

    func testArchivePreservesSubmillisecondLeafPieceOrderAndIdentity() throws {
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(first) {} }
        let actions = StudyActions(context:first.mainContext)
        let anchor = Anchor(book:"Example",chapter:1,start:1,end:1,sourceHash:"h",quote:"example",startOffset:0,endOffset:7)
        let leaf = try actions.addLeaf(anchor)
        for (id,page,at,x,width) in [("z-first","source",100.1231,100.0,1300),("a-second","later",100.1232,1200.0,2600)] {
            let stroke = DrawingData.Stroke(tool:"pen",color:"red",size:8,points:[[x,100,0.5],[x+70,120,0.5]])
            let piece = WritingPiece(uid:id,placeKind:"leaf",placeUID:leaf.uid,anchor:anchor,space:"drawing-1000",
                elements:[WritingElement.make(stroke,kind:"stroke",id:id)],createdAt:Date(timeIntervalSince1970:at),device:"")
            piece.pageUID = page; piece.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(width:width,height:700,paper:"grid",strokes:[])).json
            first.mainContext.insert(piece)
        }
        try first.mainContext.save()
        let expected = actions.leafPages(leaf)
        XCTAssertEqual(expected.map(\.0),["source","later"])
        let archive = try StudyExport.data(first.mainContext)
        let second = try ModelContainer(for: Schema(StudySchema.models),configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        defer { withExtendedLifetime(second) {} }
        _ = try WebImport.run(archive,context:second.mainContext)
        let reader = StudyActions(context:second.mainContext)
        let shown = reader.leafPages(try XCTUnwrap(reader.leaf(leaf.uid)))
        XCTAssertEqual(shown.map(\.0),expected.map(\.0)); XCTAssertEqual(shown.map(\.1),expected.map(\.1))
        XCTAssertEqual(shown.first?.1.width,1300); XCTAssertEqual(shown.last?.1.width,2600)
        XCTAssertEqual(shown.first.flatMap { WritingLeaves.bounds($0.1) },CGRect(x:96,y:96,width:78,height:28))
        XCTAssertEqual(shown.first?.1.strokes.first.map { $0.size * 650 / 1300 },4)
        let old = try XCTUnwrap(JSONSerialization.jsonObject(with:archive) as? [String:Any])
        let new = try XCTUnwrap(JSONSerialization.jsonObject(with:StudyExport.data(second.mainContext)) as? [String:Any])
        XCTAssertEqual(try JSONSerialization.data(withJSONObject:XCTUnwrap(old["writing_pieces"]),options:.sortedKeys),
                       try JSONSerialization.data(withJSONObject:XCTUnwrap(new["writing_pieces"]),options:.sortedKeys))
    }

    func testLeafFieldHistorySurvivesFullArchiveRestore() throws {
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(first) {} }
        let actions = StudyActions(context: first.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = WritingLeaf(uid: UUID().uuidString.lowercased(), anchor: anchor, title: "Earlier", at: Date(timeIntervalSince1970: 1))
        first.mainContext.insert(leaf)
        actions.keepHistoryField(leaf.uid, actions.historyField(leaf), at: Date(timeIntervalSince1970: 2))
        leaf.title = "Later"; leaf.minHeight = 400; leaf.order = 2
        actions.keepHistoryField(leaf.uid, actions.historyField(leaf), at: Date(timeIntervalSince1970: 3))
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100,100,0.5],[170,120,0.5]])
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke]))
        let exported = try StudyExport.data(first.mainContext)
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(second) {} }
        let report = try WebImport.run(exported, context: second.mainContext)
        XCTAssertEqual(report.retainedContext, 2)
        let restored = StudyActions(context: second.mainContext), snapshot = restored.historySnapshot()
        XCTAssertEqual(History.fieldState(snapshot, item: leaf.uid, at: Date(timeIntervalSince1970: 2.5))?.values["title"], "Earlier")
        XCTAssertEqual(History.fieldState(snapshot, item: leaf.uid, at: Date(timeIntervalSince1970: 4))?.values["height"], "400.0")
        let row = try XCTUnwrap(restored.leaf(leaf.uid)), data = try XCTUnwrap(restored.leafPages(row).first?.1)
        XCTAssertEqual(data.width, 1300); XCTAssertEqual(WritingLeaves.bounds(data), CGRect(x: 96, y: 96, width: 78, height: 28))
        XCTAssertEqual(data.strokes[0].size * 650 / Double(data.width), 4)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(second.mainContext)) as? [String: Any])
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: XCTUnwrap(archive["retained_study_context"]), options: .sortedKeys),
                       try JSONSerialization.data(withJSONObject: XCTUnwrap(again["retained_study_context"]), options: .sortedKeys))
    }

    func testLiveLeafSaveBatchesErasesApartFromReplacementRemovals() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        let strokes: [DrawingData.Stroke] = (0..<3).map { i in
            let x = Double(100 + i * 200)
            return DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x,100,0.5],[x+70,120,0.5]])
        }
        let original = DrawingData(width: 1300, height: 700, paper: "grid", strokes: strokes)
        let baseline = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: original)
        var next = original; next.strokes = DrawingFormat.shifted([strokes[0]], dx: 100, dy: 0)
        _ = try actions.writeLeaf(leaf, page: "page", baseline: baseline, drawing: next,
            replaces: [WritingElement.make(next.strokes[0], kind: "stroke").body: [baseline[0].id]])
        let removals = actions.writingChanges(place: leaf.uid).filter { $0.action == "remove" }
        XCTAssertEqual(removals.count, 2)
        let erased = Set(baseline.dropFirst().map { $0.id })
        XCTAssertEqual(Set(removals.first { $0.byPieceUID == nil }?.elementIDs ?? []), erased)
        XCTAssertEqual(removals.first { $0.byPieceUID != nil }?.elementIDs, [baseline[0].id])
        let data = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(data.strokes, next.strokes); XCTAssertEqual(data.width, 1300)
        XCTAssertEqual(WritingLeaves.bounds(data), CGRect(x: 196, y: 96, width: 78, height: 28))
        XCTAssertEqual(data.strokes[0].size * 650 / Double(data.width), 4)
    }

    func testOneEraseBatchesItsIDsAndPartialUndoKeepsIndependentErases() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        defer { withExtendedLifetime(container) {} }
        let original = store.strokesList
        store.clear(); try saveBox(actions, leaf, controller, store)
        let removal = try XCTUnwrap(actions.writingChanges(place: leaf.uid).first { $0.action == "remove" })
        XCTAssertEqual(actions.writingChanges(place: leaf.uid).filter { $0.action == "remove" }.count, 1)
        XCTAssertEqual(Set(removal.elementIDs), Set(ids))
        let history = controller.leafHistory
        let all = LeafCanvasSnapshot(scope: history.scope, kinds: LeafWritingHistory.kinds, elements: ids.enumerated().map { WritingElement.make(original[$0.offset], kind: "stroke", id: $0.element) }, removals: [removal.uid])
        var partial = all; partial.elements = Array(all.elements.prefix(1))
        history.restore(partial)
        let one = DrawingData(height: 700, paper: "plain", strokes: [original[0]])
        let kept = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: one, history: history)
        history.saved(kept)
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), [ids[0]])
        try actions.removeElements([ids[0]], place: leaf.uid)
        history.restore(all)
        _ = try actions.writeLeaf(leaf, page: "page", baseline: kept, drawing: DrawingData(height: 700, paper: "plain", strokes: original), history: history)
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), [ids[1]])
        let data = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(DrawingSelection.bounds(data.strokes), CGRect(x: 298, y: 98, width: 74, height: 24))
        XCTAssertEqual(data.width, 1000); XCTAssertEqual(data.strokes[0].size * 650 / Double(data.width), 2.6)
    }

    func testN2SelectiveAndUnknownActionsKeepLeafCopiesAndLassoAncestry() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "synthetic", quote: "Synthetic words", startOffset: 0, endOffset: 15)
        let sourceNote = try actions.newNote(anchor, body: "Source words"), copyNote = try actions.newNote(anchor, body: "Copy words")
        let source = try actions.addLeaf(anchor, noteUID: sourceNote.uid), copy = try actions.addLeaf(anchor, noteUID: copyNote.uid)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 100, 0.5], [170, 120, 0.5]])
        var drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke])
        let a = try actions.writeLeaf(source, page: "page", baseline: [], drawing: drawing)
        let copied = WritingElement.make(stroke, kind: "stroke")
        let piece = WritingPiece(placeKind: "leaf", placeUID: copy.uid, anchor: anchor, space: "drawing-1000", elements: [copied],
            noteUID: copyNote.uid, replaces: [copied.id: [a[0].id]], sourceRecordUID: "leaf-revision/copy", device: "test")
        piece.pageUID = "page"; piece.pageGeometryJSON = WritingLeaves.Geometry(drawing).json; container.mainContext.insert(piece)
        drawing.strokes = DrawingFormat.shifted(drawing.strokes, dx: 100, dy: 50)
        let b = try actions.writeLeaf(source, page: "page", baseline: a, drawing: drawing,
            replaces: [WritingElement.make(drawing.strokes[0], kind: "stroke").body: [a[0].id]])
        _ = try actions.removeElements([a[0].id], place: source.uid, onlyThese: true)
        XCTAssertEqual(actions.leafElements(source).map(\.id), b.map(\.id))
        XCTAssertEqual(actions.leafElements(copy).map(\.id), [copied.id], "history-remove is never a cross-note canonical erase")
        let local = try XCTUnwrap(actions.removeElements([copied.id], place: copy.uid, onlyThese: true))
        XCTAssertTrue(actions.leafElements(copy).isEmpty, "selective history removal still hides the exact leaf element")
        _ = try actions.restoreElements(undoing: local.uid, place: copy.uid)
        let unknown = WritingChange(placeUID: source.uid, action: "future-remove", elementIDs: b.map(\.id), device: "test")
        unknown.undoesUID = actions.writingChanges(place: source.uid).first { $0.byPieceUID != nil }?.uid
        container.mainContext.insert(unknown); try container.mainContext.save()
        XCTAssertEqual(actions.leafElements(source).map(\.id), b.map(\.id))
        for (leaf, bounds) in [(source, CGRect(x: 196, y: 146, width: 78, height: 28)), (copy, CGRect(x: 96, y: 96, width: 78, height: 28))] {
            let page = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            XCTAssertEqual(WritingLeaves.bounds(page), bounds); XCTAssertEqual(page.width, 1300)
            XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 4)
        }
        let erase = try XCTUnwrap(actions.removeElements(a.map(\.id), place: source.uid))
        let future = WritingChange(placeUID: source.uid, action: "future-restore", undoes: erase.uid, device: "test")
        container.mainContext.insert(future); try container.mainContext.save()
        XCTAssertTrue(actions.leafElements(source).isEmpty); XCTAssertTrue(actions.leafElements(copy).isEmpty)
    }

    func testContinuationOrderWaitsForItsParentAndNeverGuessesThroughACycle() {
        let parents = ["tail": "source", "last": "tail"]
        XCTAssertEqual(WritingLeaves.orderedPages(["later", "last", "tail"], parents: parents), ["later"])
        XCTAssertEqual(WritingLeaves.orderedPages(["source", "later", "last", "tail"], parents: parents), ["source", "tail", "last", "later"])
        XCTAssertEqual(WritingLeaves.orderedPages(["a", "b", "later"], parents: ["a": "b", "b": "a"]), ["later"])
    }

    func testBoxUndoRedoAcrossSavesKeepsFlagAncestryAndIndependentErase() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let flag = QuestionFlag(uid: "undo-flag"); flag.leafUID = leaf.uid; flag.pageUID = "page"
        flag.elementIDsJSON = WritingRule.json([ids[0]]); container.mainContext.insert(flag)
        var tools = DrawingTools(); tools.select(.lasso); tools.lassoStyle = .rectangle
        drag(store, from: (50, 50), to: (220, 160), tools: tools)
        XCTAssertEqual(store.extras.chosenCount, 1)
        drag(store, from: (135, 110), to: (235, 210), tools: tools)
        try saveBox(actions, leaf, controller, store)
        XCTAssertEqual(actions.leafFlagRegion(flag), CGRect(x: 196, y: 196, width: 78, height: 28))
        for redo in [false, true, false] {
            redo ? store.redo() : store.undo()
            try saveBox(actions, leaf, controller, store)
            let expected = redo ? CGRect(x: 196, y: 196, width: 78, height: 28) : CGRect(x: 96, y: 96, width: 78, height: 28)
            XCTAssertEqual(actions.leafFlagRegion(flag), expected, "the flag follows each restored object after autosave")
            let data = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            let restored = try XCTUnwrap(data.strokes.first { $0.color == "red" })
            XCTAssertEqual(restored.size, 8)
            XCTAssertEqual(DrawingSelection.bounds([restored]), expected)
        }
        XCTAssertEqual(flag.elementIDsJSON, WritingRule.json([ids[0]]))
        try actions.removeElements([ids[0]], place: leaf.uid)
        XCTAssertNil(actions.leafFlagRegion(flag), "an independent erase of A also hides the undone lasso replacement")
        XCTAssertEqual(actions.leafElements(leaf).count, 1)
    }

    func testBoxConversionLinksEveryStrokeAndDoesNotEraseCopiedHandwriting() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let original = store.strokesList
        let copyNote = Note(uid: "copy-note", anchor: leaf.anchor); container.mainContext.insert(copyNote)
        let copy = try actions.addLeaf(leaf.anchor, noteUID: copyNote.uid)
        let copied = WritingPiece(placeKind: "leaf", placeUID: copy.uid, anchor: copy.anchor, space: "drawing-1000",
            elements: LeafMigration.elements(DrawingData(height: 700, paper: "plain", strokes: original), note: copyNote.uid, root: "copy-page"),
            noteUID: copyNote.uid, sourceRecordUID: "leaf-revision/copy", device: "test")
        copied.pageUID = "copy-page"; container.mainContext.insert(copied)
        let flags = ids.map { id -> QuestionFlag in
            let flag = QuestionFlag(uid: id + "-flag"); flag.leafUID = leaf.uid; flag.pageUID = "page"
            flag.elementIDsJSON = WritingRule.json([id]); container.mainContext.insert(flag); return flag
        }
        var tools = DrawingTools(); tools.select(.lasso); tools.lassoStyle = .rectangle
        drag(store, from: (50, 50), to: (420, 160), tools: tools)
        XCTAssertEqual(store.extras.chosenCount, 2)
        let text = DrawingData.Text(x: 90, y: 80, width: 500, size: 24, color: "ink", text: "Converted words")
        store.perform(.replaceHandwriting(text))
        try saveBox(actions, leaf, controller, store)
        let converted = try XCTUnwrap(actions.leafElements(leaf).first)
        let piece = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first { $0.elementList.contains { $0.id == converted.id } })
        XCTAssertEqual(Set(piece.replaces[converted.id] ?? []), Set(ids), "the text replaces every converted stroke")
        XCTAssertTrue(actions.fetch(WritingChange.self).filter { $0.placeUID == leaf.uid }.allSatisfy { $0.byPieceUID != nil })
        let bounds = DrawingTexts.bounds(try XCTUnwrap(converted.value(DrawingData.Text.self)))
        for flag in flags { XCTAssertEqual(actions.leafFlagRegion(flag), bounds) }
        let untouched = try XCTUnwrap(actions.leafPages(copy).first?.1)
        XCTAssertEqual(untouched.strokes, original); XCTAssertEqual(untouched.strokes.first?.size, 8)
        XCTAssertEqual(WritingLeaves.bounds(untouched), CGRect(x: 96, y: 96, width: 276, height: 28))
        store.undo(); try saveBox(actions, leaf, controller, store)
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, original)
        for (flag, stroke) in zip(flags, original) { XCTAssertEqual(actions.leafFlagRegion(flag), DrawingSelection.bounds([stroke])) }
        XCTAssertEqual(Set(actions.leafElements(leaf).map(\.id)), Set(ids), "Undo restores the actual original identities")
        store.redo(); try saveBox(actions, leaf, controller, store)
        for flag in flags { XCTAssertEqual(actions.leafFlagRegion(flag), bounds) }
        XCTAssertEqual(actions.leafPages(copy).first?.1.strokes, original)
        store.undo(); try saveBox(actions, leaf, controller, store)
        try actions.removeElements([ids[0]], place: leaf.uid)
        XCTAssertNil(actions.leafFlagRegion(flags[0]))
        XCTAssertEqual(actions.leafFlagRegion(flags[1]), DrawingSelection.bounds([original[1]]))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [original[1]], "erasing A must never erase independent B")
    }

    func testEraseSaveUndoRestoresOriginalIDsButNeverAnotherDevicesErase() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let original = store.strokesList
        let flag = QuestionFlag(uid: "erase-undo"); flag.leafUID = leaf.uid; flag.pageUID = "page"
        flag.elementIDsJSON = WritingRule.json([ids[0]]); container.mainContext.insert(flag)
        store.clear(); try saveBox(actions, leaf, controller, store)
        XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        store.undo(); try saveBox(actions, leaf, controller, store)
        XCTAssertEqual(Set(actions.leafElements(leaf).map(\.id)), Set(ids))
        XCTAssertEqual(actions.leafFlagRegion(flag), DrawingSelection.bounds([original[0]]))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.first?.size, 8)
        store.redo(); try saveBox(actions, leaf, controller, store)
        try actions.removeElements([ids[0]], place: leaf.uid)
        store.undo(); try saveBox(actions, leaf, controller, store)
        XCTAssertNil(actions.leafFlagRegion(flag))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [original[1]])
    }

    func testPendingUndoRecoveryKeepsItsIDsAndRemovalLeases() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let original = store.strokesList
        store.clear(); try saveBox(actions, leaf, controller, store)
        store.undo()
        let editor = AppModel.Editing(noteUID: nil, anchor: leaf.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        let checkpoint = DrawingCheckpoint(editing: editor, replacing: nil, drawing: DrawingData(height: 700, paper: "plain", strokes: original),
            savedAt: .now, questions: [], leafUID: leaf.uid, pageUID: "page", leafBaseline: WritingElement.encode([]), leafCanvasSnapshot: controller.leafHistory.recovery)
        let state = try XCTUnwrap(DrawingMarkState(checkpoint))
        let decoded = try JSONDecoder().decode(DrawingMarkState.self, from: state.encoded())
        let recovered = DrawingController(); recovered.leafHistory.recover(try XCTUnwrap(decoded.leafCanvasSnapshot))
        XCTAssertEqual(Set(recovered.leafHistory.current.map(\.id)), Set(ids))
        XCTAssertEqual(recovered.leafHistory.ownedRemovals, controller.leafHistory.ownedRemovals)
        try actions.removeElements([ids[0]], place: leaf.uid)
        let kept = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: checkpoint.drawing, history: recovered.leafHistory)
        recovered.leafBaseline = kept; recovered.saved(checkpoint.drawing)
        XCTAssertEqual(actions.leafElements(leaf).map(\.id), [ids[1]])
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [original[1]])
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.first?.size, 4)
        _ = container
    }

    func testUndoAfterCopyRebasesItsSnapshotsWithoutTouchingTheOriginalNote() throws {
        let (container, actions, originalLeaf, controller, store, _) = try boxStudy()
        var tools = DrawingTools(); tools.select(.lasso); tools.lassoStyle = .rectangle
        drag(store, from: (50, 50), to: (220, 160), tools: tools)
        drag(store, from: (135, 110), to: (235, 210), tools: tools)
        try saveBox(actions, originalLeaf, controller, store)
        let beforeCopy = store.drawing(width: 1000, height: 700, paper: "plain")
        let note = Note(uid: "undo-copy", anchor: originalLeaf.anchor); container.mainContext.insert(note)
        let copy = try actions.addLeaf(note.anchor, noteUID: note.uid)
        let copied = try actions.writeLeaf(copy, page: "page", baseline: [], drawing: beforeCopy)
        controller.leafHistory.rebase(copied); controller.leafBaseline = copied; controller.saved(beforeCopy)
        let flag = QuestionFlag(uid: "copy-undo"); flag.leafUID = copy.uid; flag.pageUID = "page"
        flag.elementIDsJSON = WritingRule.json([copied[0].id]); container.mainContext.insert(flag)
        store.undo(); try saveBox(actions, copy, controller, store)
        XCTAssertEqual(actions.leafFlagRegion(flag), CGRect(x: 96, y: 96, width: 78, height: 28))
        XCTAssertEqual(actions.leafPages(originalLeaf).first?.1.strokes.first { $0.color == "red" }?.points, beforeCopy.strokes[0].points)
        store.redo(); try saveBox(actions, copy, controller, store)
        XCTAssertEqual(actions.leafFlagRegion(flag), CGRect(x: 196, y: 196, width: 78, height: 28))
        XCTAssertEqual(actions.leafPages(copy).first?.1.strokes.first { $0.color == "red" }?.size, 8)
    }

    func testPendingEditRecoveryKeepsItsReplacementPointers() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let flag = QuestionFlag(uid: "recovered-edit"); flag.leafUID = leaf.uid; flag.pageUID = "page"
        flag.elementIDsJSON = WritingRule.json([ids[0]]); container.mainContext.insert(flag)
        var tools = DrawingTools(); tools.select(.lasso); tools.lassoStyle = .rectangle
        drag(store, from: (50, 50), to: (220, 160), tools: tools)
        drag(store, from: (135, 110), to: (235, 210), tools: tools)
        let data = store.drawing(width: 1000, height: 700, paper: "plain")
        let bytes = try JSONEncoder().encode(controller.leafHistory.recovery)
        let recovered = DrawingController()
        recovered.leafHistory.recover(try JSONDecoder().decode(LeafCanvasSnapshot.self, from: bytes))
        XCTAssertEqual(recovered.leafHistory.replacements, controller.leafHistory.replacements)
        let kept = try actions.writeLeaf(leaf, page: "page", baseline: controller.canvasLeafBaseline, drawing: data, history: recovered.leafHistory)
        recovered.leafBaseline = kept; recovered.saved(data)
        XCTAssertEqual(actions.leafFlagRegion(flag), CGRect(x: 196, y: 196, width: 78, height: 28))
        let page = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(page.strokes.sorted { $0.color < $1.color }, data.strokes.sorted { $0.color < $1.color })
        let recoveredRed = try XCTUnwrap(page.strokes.first { $0.color == "red" })
        XCTAssertEqual(recoveredRed, data.strokes[0])
        XCTAssertEqual(DrawingSelection.bounds([recoveredRed]), CGRect(x: 196, y: 196, width: 78, height: 28))
        XCTAssertEqual(recoveredRed.size, 8)
        XCTAssertEqual(WritingLeaves.stack([("page", page)], textWidth: 650, lineHeight: 20)[0].scale * recoveredRed.size, 5.2, accuracy: 0.001)
        try actions.removeElements([ids[0]], place: leaf.uid)
        XCTAssertNil(actions.leafFlagRegion(flag))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [data.strokes[1]])
    }

    func testSavingKnownInkKeepsOpaqueFutureElements() throws {
        let (container, actions, leaf, controller, store, _) = try boxStudy()
        let opaque = WritingElement(id: "opaque", kind: "future-object", body: "{\"future\":true}")
        let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: [opaque], device: "future")
        piece.pageUID = "page"; container.mainContext.insert(piece); try container.mainContext.save()
        controller.leafBaseline.append(opaque)
        try saveBox(actions, leaf, controller, store)
        XCTAssertTrue(actions.leafElements(leaf).contains(opaque))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.first?.size, 8)
        let current = actions.leafElements(leaf)
        try actions.writeLeaf(leaf, page: "page", baseline: current, drawing: store.drawing(width: 1000, height: 700, paper: "plain"))
        XCTAssertTrue(actions.leafElements(leaf).contains(opaque), "older clients cannot erase an object they never rendered")
    }

    func testNativeObjectKeysKeepPreparedEditsAndRestoreErasedVersions() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        defer { withExtendedLifetime(container) {} }
        let before = store.drawing(width: 1000, height: 700, paper: "plain")
        controller.leafNativeStrokeKeys = ["first", "second"]
        let old = try XCTUnwrap(controller.leafSnapshot(before, kinds: ["stroke"]))
        var after = before; after.strokes[0].points = [[200, 200, 0.5], [270, 220, 0.5]]
        controller.leafObjectsEdited(from: before, to: after, snapshot: old)
        _ = controller.leafSnapshot(before, kinds: ["stroke"])
        XCTAssertEqual(controller.leafHistory.current.first?.value(DrawingData.Stroke.self), after.strokes[0], "capturing Undo must not overwrite the prepared edit")
        _ = controller.leafSnapshot(after, kinds: ["stroke"])
        controller.leafHistory.endTransition(); store.strokesList = after.strokes; try saveBox(actions, leaf, controller, store)
        let moved = try XCTUnwrap(controller.leafBaseline.first?.id)
        controller.leafNativeStrokeKeys = ["second"]
        var erased = after; erased.strokes.removeFirst()
        _ = controller.leafSnapshot(erased, kinds: ["stroke"]); store.strokesList = erased.strokes; try saveBox(actions, leaf, controller, store)
        controller.leafNativeStrokeKeys = ["first", "second"]
        _ = controller.leafSnapshot(after, kinds: ["stroke"]); store.strokesList = after.strokes; try saveBox(actions, leaf, controller, store)
        XCTAssertEqual(controller.leafBaseline.map(\.id), [moved, ids[1]])
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes.first { $0.color == "red" }?.size, 8)
        XCTAssertEqual(DrawingSelection.bounds([after.strokes[0]]), CGRect(x: 196, y: 196, width: 78, height: 28))
    }

    func testConversionSnapshotsSurviveSeparateNativeInkAndTextCallbacks() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let before = store.drawing(width: 1000, height: 700, paper: "plain")
        controller.leafNativeStrokeKeys = ["first", "second"]
        _ = controller.leafSnapshot(before)
        let text = DrawingData.Text(x: 90, y: 80, width: 500, size: 24, color: "ink", text: "Only A converted")
        controller.leafHandwritingConverted(from: before, strokes: [0], to: text)
        let convertedID = try XCTUnwrap(controller.leafHistory.current.first { $0.kind == "text" }?.id)
        // UIKit registers ink and text Undo separately, with the untouched B still on canvas.
        _ = controller.leafSnapshot(before, kinds: ["stroke"])
        controller.leafNativeStrokeKeys = ["second"]
        var after = before; after.strokes.removeFirst()
        _ = controller.leafSnapshot(after, kinds: ["stroke"])
        let oldText = DrawingData(height: 700, paper: "plain", strokes: [])
        let oldSnapshot = controller.leafSnapshot(oldText, kinds: ["text"])
        let newText = DrawingData(height: 700, paper: "plain", strokes: [], texts: [text])
        controller.leafObjectsEdited(from: oldText, to: newText, snapshot: oldSnapshot)
        _ = controller.leafSnapshot(newText, kinds: ["text"])
        after.texts.append(text)
        let kept = try actions.writeLeaf(leaf, page: "page", baseline: controller.canvasLeafBaseline, drawing: after, history: controller.leafHistory)
        XCTAssertEqual(kept.first { $0.kind == "text" }?.id, convertedID)
        let piece = try XCTUnwrap(actions.writingPieces(place: leaf.uid).first { $0.elementList.contains { $0.id == convertedID } })
        XCTAssertEqual(piece.replaces[convertedID], [ids[0]])
        let flag = QuestionFlag(uid: "partial-conversion"); flag.leafUID = leaf.uid; flag.pageUID = "page"
        flag.elementIDsJSON = WritingRule.json([ids[0]]); container.mainContext.insert(flag)
        XCTAssertEqual(actions.leafFlagRegion(flag), DrawingTexts.bounds(text))
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, [before.strokes[1]])
        XCTAssertEqual(before.strokes[1].size, 4)
    }

    func testUnchangedLeafFlagWordsCannotOverwriteANewerCorrection() throws {
        let (container, actions, leaf, _, _, ids) = try boxStudy()
        let flag = QuestionFlag(uid: "stale-leaf-words"); flag.leafUID = leaf.uid; flag.pageUID = "page"
        flag.elementIDsJSON = WritingRule.json([ids[0]]); container.mainContext.insert(flag)
        try actions.label(flag, "First correction")
        let opened = actions.leafQuestionMarks(leaf, page: "page")
        try actions.label(flag, "Newer correction")
        let revision = flag.wordRevision
        try actions.recordLeafQuestions(opened, baseline: opened, leaf: leaf, page: "page")
        XCTAssertEqual(flag.wordLabel, "Newer correction"); XCTAssertEqual(flag.wordRevision, revision)
        let pending = MarkLabel.correcting(try XCTUnwrap(opened.first), words: "Stale pending correction")
        XCTAssertThrowsError(try actions.recordLeafQuestions([pending], baseline: opened, leaf: leaf, page: "page"))
        XCTAssertEqual(flag.wordLabel, "Newer correction")
        let machine = QuestionFlag(uid: "same-text-correction"); machine.leafUID = leaf.uid; machine.pageUID = "page"
        machine.elementIDsJSON = WritingRule.json([ids[0]])
        machine.label = "Same words"; machine.labelOrigin = "recognized"; machine.labelRevision = "machine"
        container.mainContext.insert(machine)
        let baseline = actions.leafQuestionMarks(leaf, page: "page")
        let corrected = baseline.map { $0.id == machine.uid ? MarkLabel.correcting($0, words: "Same words") : $0 }
        try actions.recordLeafQuestions(corrected, baseline: baseline, leaf: leaf, page: "page")
        XCTAssertEqual(machine.wordLabel, "Same words")
        XCTAssertEqual(machine.wordOrigin, "user", "confirming the same words must still protect them from OCR")
    }

    func testLeafLoopIsStoredAndReopensAtItsMovedElements() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let loop: [Double] = [96, 96, 174, 96, 174, 124, 96, 124]
        let mark = QuestionMark(id: "loop", rect: CGRect(x: 96, y: 96, width: 78, height: 28), outline: loop)
        try actions.recordLeafQuestions([mark], baseline: [], leaf: leaf, page: "page")
        let flag = try XCTUnwrap(actions.questionFlag("loop"))
        XCTAssertEqual(flag.loop, loop)
        XCTAssertEqual(actions.leafQuestionMarks(leaf, page: "page").first?.outline, loop)
        var tools = DrawingTools(); tools.select(.lasso); tools.lassoStyle = .rectangle
        drag(store, from: (50, 50), to: (220, 160), tools: tools)
        drag(store, from: (135, 110), to: (235, 210), tools: tools)
        try saveBox(actions, leaf, controller, store)
        let shown = try XCTUnwrap(actions.leafQuestionMarks(leaf, page: "page").first)
        XCTAssertEqual(flag.elementIDsJSON, WritingRule.json([ids[0]]))
        XCTAssertEqual(flag.loop, loop, "the original outline stays immutable during a move")
        XCTAssertEqual(shown.outline, loop.map { $0 + 100 })
        XCTAssertEqual(shown.rect, CGRect(x: 196, y: 196, width: 78, height: 28))
        let page = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(650 / Double(page.width) * (page.strokes.first { $0.color == "red" }?.size ?? 0), 5.2, accuracy: 0.001)
        _ = container
    }

    /// A page with a mark on it, saved as the drawing box saves it at each pause (`keepLeafDrawing`: the
    /// piece staged with `saving: false`, then the page's marks recorded, which saves): a mark that already
    /// has its flag needs nothing read. With the piece staged no read of the writing is kept, so reading the
    /// page's elements there built the study's index again three times and read every piece and every
    /// change, at every save: 0.5 s on the Mac and 1.6 s on his iPad through a whole sermon (2026-11-22).
    func testASaveOfAPageWithAFlaggedMarkReadsNoneOfTheStudysWriting() throws {
        let (container, actions, leaf, _, _, _) = try boxStudy()
        let context = container.mainContext
        try actions.recordLeafQuestions([QuestionMark(id: "kept", rect: CGRect(x: 80, y: 80, width: 110, height: 60))], baseline: [], leaf: leaf, page: "page")
        let marks = actions.leafQuestionMarks(leaf, page: "page")
        XCTAssertEqual(marks.map(\.id), ["kept"])
        var baseline = actions.leafElements(leaf, page: "page")
        var drawing = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == "page" }?.1)
        _ = LeafMigrationCache.of(context).index(actions)
        func count(_ name: String) -> Int { ReaderWork.count(of: name) }
        for n in 0..<4 {
            drawing.strokes.append(.init(tool: "pen", color: "ink", size: 4, points: [[500 + Double(n) * 40, 300, 0.5], [520 + Double(n) * 40, 320, 0.5]]))
            try actions.checkQuestionSave(marks, baseline: marks)
            let kept = try actions.writeLeaf(leaf, page: "page", baseline: baseline, drawing: drawing, saving: false)
            XCTAssertTrue(context.hasChanges, "the piece is staged, as the box stages it")
            let index = count("leafIndexBuilt"), places = count("placePieceFetches")
            try actions.recordLeafQuestions(marks, baseline: marks, leaf: leaf, page: "page")
            XCTAssertEqual(count("leafIndexBuilt") - index, 0, "save \(n + 1): the study's index isn't built again for a mark that has its flag")
            XCTAssertEqual(count("placePieceFetches") - places, 0, "save \(n + 1): nor the leaf's pieces fetched")
            XCTAssertFalse(context.hasChanges, "recording the marks is what saves the page")
            baseline = kept
        }
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "page" }?.1.strokes.count, 6, "every stroke kept")
        XCTAssertEqual(actions.leafQuestionMarks(leaf, page: "page").map(\.id), ["kept"])
        XCTAssertEqual(actions.questionFlag("kept")?.elementIDsJSON, WritingRule.json([baseline[0].id]), "the mark's elements as it was made with")
    }

    /// A mark made in a save holds the elements under it, the stroke of that same save among them: the ids
    /// worked out here from the page's elements and each mark's rect, in the page's order, byte for byte.
    /// Two new marks in one call, alone and after a mark that has its flag and changes its kind or its
    /// words in that call (either saves the page before the new marks are reached).
    func testANewMarkHoldsTheElementsUnderItWhateverComesBeforeItInTheSave() throws {
        enum Before: CaseIterable { case nothing, kindChanged, wordsCorrected }
        for before in Before.allCases {
            let (container, actions, leaf, _, _, ids) = try boxStudy()
            var opened: [QuestionMark] = []
            if before != .nothing {
                try actions.recordLeafQuestions([QuestionMark(id: "old", rect: CGRect(x: 80, y: 80, width: 110, height: 60))], baseline: [], leaf: leaf, page: "page")
                opened = actions.leafQuestionMarks(leaf, page: "page")
                XCTAssertEqual(opened.map(\.id), ["old"])
            }
            var changed = opened
            if before == .kindChanged { changed[0].purpose = .action }
            if before == .wordsCorrected { changed[0] = MarkLabel.correcting(changed[0], words: "Corrected words") }
            let baseline = actions.leafElements(leaf, page: "page")
            var drawing = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == "page" }?.1)
            drawing.strokes.append(.init(tool: "pen", color: "ink", size: 4, points: [[400, 100, 0.5], [450, 120, 0.5]]))
            let kept = try actions.writeLeaf(leaf, page: "page", baseline: baseline, drawing: drawing, saving: false)
            let written = try XCTUnwrap(kept.last?.id)
            XCTAssertFalse(ids.contains(written), "the stroke of this save")
            let left = QuestionMark(id: "left", rect: CGRect(x: 80, y: 80, width: 110, height: 60))
            let right = QuestionMark(id: "right", rect: CGRect(x: 280, y: 80, width: 200, height: 60), purpose: .action)
            try actions.recordLeafQuestions(changed + [left, right], baseline: opened, leaf: leaf, page: "page")
            XCTAssertFalse(container.mainContext.hasChanges)
            // Worked out apart from the save: the page's elements as the box holds them, each with its bounds.
            func under(_ mark: QuestionMark) -> [String] { kept.filter { WritingLeaves.bounds($0)?.intersects(mark.rect) == true }.map(\.id) }
            XCTAssertEqual(under(left), [ids[0]], "\(before)")
            XCTAssertEqual(under(right), [ids[1], written], "\(before)")
            XCTAssertEqual(actions.questionFlag("left")?.elementIDsJSON, WritingRule.json([ids[0]]), "\(before)")
            XCTAssertEqual(actions.questionFlag("right")?.elementIDsJSON, WritingRule.json([ids[1], written]), "\(before): the staged stroke too, in the page's order")
            XCTAssertEqual(actions.questionFlag("right")?.purposeKind, .action, "\(before)")
            if before == .kindChanged { XCTAssertEqual(actions.questionFlag("old")?.purposeKind, .action) }
            if before == .wordsCorrected { XCTAssertEqual(actions.questionFlag("old")?.wordLabel, "Corrected words") }
            XCTAssertEqual(Set(actions.leafQuestionMarks(leaf, page: "page").map(\.id)), Set(opened.map(\.id) + ["left", "right"]), "\(before)")
            XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "page" }?.1.strokes.count, 3, "\(before)")
        }
    }

    func testOrdinaryLeafSavesKeepGeometryIncludingSettingsOnlyAndEmptyPages() throws {
        let (container, actions, leaf, _, _, _) = try boxStudy()
        for useHistory in [false, true] {
            let page = useHistory ? "history-settings" : "plain-settings"
            let ink = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[200, 100, 0.5], [300, 120, 0.5]])
            var drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [ink])
            let history = useHistory ? LeafWritingHistory() : nil
            let kept = try actions.writeLeaf(leaf, page: page, baseline: [], drawing: drawing, history: history)
            history?.saved(kept)
            XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == page }?.1, drawing)
            drawing.width = 1600; drawing.height = 900; drawing.paper = "lined"
            let again = try actions.writeLeaf(leaf, page: page, baseline: kept, drawing: drawing, history: history)
            XCTAssertEqual(again, kept, "changing paper/space must not give unchanged ink a new ID")
            let reopened = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == page }?.1)
            XCTAssertEqual(reopened, drawing)
            XCTAssertEqual(WritingLeaves.bounds(reopened), CGRect(x: 196, y: 96, width: 108, height: 28))
            XCTAssertEqual(650 / Double(reopened.width) * reopened.strokes[0].size, 3.25, accuracy: 0.001)
        }
        let empty = DrawingData(width: 1300, height: 700, paper: "dotted", strokes: [])
        try actions.writeLeaf(leaf, page: "empty", baseline: [], drawing: empty)
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "empty" }?.1, empty)
        _ = container
    }

    func testUnsupportedGeometryWithholdsTheWholePageButKeepsOtherPagesAndRows() throws {
        let (container, actions, leaf, _, _, _) = try boxStudy()
        let data = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [.init(tool: "pen", color: "red", size: 8, points: [[200, 100, 0.5], [300, 120, 0.5]])])
        let first = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: WritingLeaves.elements(data), device: "future")
        first.pageUID = "blocked"; first.pageGeometryJSON = "{\"width\":7000,\"height\":700,\"paper\":\"future\"}"; container.mainContext.insert(first)
        try actions.writeLeaf(leaf, page: "blocked", baseline: [], drawing: data)
        XCTAssertFalse(actions.leafPages(leaf).contains { $0.0 == "blocked" })
        XCTAssertTrue(actions.leafElements(leaf, page: "blocked").isEmpty)
        XCTAssertFalse(actions.leafPages(leaf).isEmpty, "the supported page remains visible")
        XCTAssertNotNil(first.pageGeometryJSON)
        XCTAssertGreaterThanOrEqual(actions.writingPieces(place: leaf.uid).filter { $0.pageUID == "blocked" }.count, 2)
    }

    func testPencilShiftSnapshotsKeepPointsPastTheOldWidthBeforeGeometryUpdates() throws {
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 600, 0.5], [1250, 650, 0.5]])
        let drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke])
        let old = PencilConversion.pencilKit(drawing, width: 1000)
        let shifted = old.transformed(using: CGAffineTransform(translationX: 200, y: 100))
        let values = PencilConversion.strokes(shifted, width: 1000, height: 700, pageWidth: 1300, clampingToPage: false)
        let saved = try XCTUnwrap(values.first)
        XCTAssertEqual(saved.points.first, [1400, 700, 0.5]); XCTAssertEqual(saved.points.last, [1450, 750, 0.5])
        XCTAssertEqual(saved.size, 8)
        XCTAssertEqual(DrawingSelection.bounds(values), CGRect(x: 1396, y: 696, width: 58, height: 58))
        XCTAssertEqual(saved.size * 650 / 1500, 52.0 / 15, accuracy: 0.001)
    }

    func testAddingRoomShiftsEveryObjectWithAncestryAndUndoKeepsTheCopy() throws {
        let (container, actions, leaf, controller, store, _) = try boxStudy()
        store.textList = [.init(x: 100, y: 220, width: 200, size: 20, color: "ink", text: "Synthetic words")]
        store.shapeList = [.init(kind: "rect", points: [[400, 100], [440, 100], [440, 140], [400, 140]], color: "red", size: 2)]
        store.tapeList = [.init(color: "blue", size: 12, points: [[500, 300], [560, 300]])]
        let original = store.drawing(width: 1000, height: 700, paper: "plain")
        let baseline = try actions.writeLeaf(leaf, page: "page", baseline: controller.leafBaseline, drawing: original)
        controller.leafBaseline = baseline; controller.saved(original)
        let copyNote = Note(uid: "shift-copy", anchor: leaf.anchor); container.mainContext.insert(copyNote)
        let copy = try actions.addLeaf(leaf.anchor, noteUID: copyNote.uid)
        let piece = WritingPiece(placeKind: "leaf", placeUID: copy.uid, anchor: leaf.anchor, space: "drawing-1000",
            elements: LeafMigration.elements(original, note: copyNote.uid, root: "copy-page"), noteUID: copyNote.uid,
            sourceRecordUID: "leaf-revision/synthetic-copy", device: "other")
        piece.pageUID = "copy-page"; piece.pageGeometryJSON = WritingLeaves.Geometry(original).json
        container.mainContext.insert(piece); try container.mainContext.save()
        store.shift(dx: 100, dy: 50); try saveBox(actions, leaf, controller, store)
        let shifted = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(shifted.strokes, DrawingFormat.shifted(original.strokes, dx: 100, dy: 50))
        XCTAssertEqual(DrawingSelection.bounds([shifted.strokes[0]]), CGRect(x: 196, y: 146, width: 78, height: 28))
        XCTAssertEqual(shifted.width, 1000); XCTAssertEqual(shifted.strokes[0].size * 650 / 1000, 5.2)
        let pointers = actions.writingPieces(place: leaf.uid).flatMap { Array($0.replaces.values) }.flatMap { $0 }
        XCTAssertTrue(Set(baseline.map(\.id)).isSubset(of: Set(pointers)), "all four object kinds carry their own replacement ancestry")
        XCTAssertEqual(actions.leafPages(copy).first?.1, original, "adding room must not emit a standing erase of the copied original")
        store.undo(); try saveBox(actions, leaf, controller, store)
        XCTAssertEqual(Set(actions.leafElements(leaf).map(\.id)), Set(baseline.map(\.id)))
        XCTAssertEqual(actions.leafPages(leaf).first?.1, original)
        store.redo(); try saveBox(actions, leaf, controller, store)
        XCTAssertEqual(actions.leafPages(copy).first?.1, original)
        try actions.removeElements([baseline[0].id], place: leaf.uid)
        XCTAssertFalse(actions.leafElements(leaf).contains { $0.value(DrawingData.Stroke.self) == shifted.strokes[0] })
        store.undo(); try saveBox(actions, leaf, controller, store)
        XCTAssertFalse(actions.leafElements(leaf).contains { $0.id == baseline[0].id }, "Undo never takes back the other device's erase")
        _ = container
    }

    /// After each drawing-box save, and at its open, the page's marks get their leases (what a reading or a
    /// word correction is checked against). They used to read the leaf, its pieces and the page's elements
    /// once per mark: 94 ms after each save of his Galatians 2 sermon page, 4 marks (lane leases-speed,
    /// 2026-12-07). Now the pieces are fetched once a call. The values are checked against geometry worked
    /// out here (where each mark's writing is now), not against the one-flag form, so they hold on the old
    /// code too; only the fetch count fails there.
    func testLeasesAfterASaveReadTheLeafOnceAndMatchEachMarksOwn() throws {
        let (container, actions, leaf, controller, store, ids) = try boxStudy()
        let context = container.mainContext
        let blue = store.strokesList[1]
        func flag(_ uid: String, _ elements: [String], words: String, page: String = "page", leafUID: String? = nil) -> QuestionFlag {
            let flag = QuestionFlag(uid: uid); flag.leafUID = leafUID ?? leaf.uid; flag.pageUID = page
            flag.elementIDsJSON = WritingRule.json(elements); flag.label = words; flag.labelOrigin = "user"
            context.insert(flag); return flag
        }
        let moved = flag("moved", [ids[0]], words: "Moved words")
        moved.region = CGRect(x: 96, y: 96, width: 78, height: 28)  // the red stroke as drawn, before the lasso
        moved.outline = Questions.outlineText([96, 96, 174, 96, 174, 124, 96, 124])
        let still = flag("still", [ids[1]], words: "Still words")
        let part = flag("part", [ids[1], "erased-elsewhere"], words: "Part words")  // half its writing gone
        _ = flag("gone", ["erased-elsewhere"], words: "Gone words")                 // all of it gone: no region
        let removed = flag("removed", [ids[1]], words: "Removed words"); removed.removedAt = .now
        _ = flag("other-page", [ids[1]], words: "Other page", page: "other")
        _ = flag("other-leaf", [ids[1]], words: "Other leaf", leafUID: "leaf/elsewhere")
        try context.save()
        // The lasso moves the red stroke 100 points right and down; the box saves.
        var tools = DrawingTools(); tools.select(.lasso); tools.lassoStyle = .rectangle
        drag(store, from: (50, 50), to: (220, 160), tools: tools)
        drag(store, from: (135, 110), to: (235, 210), tools: tools)
        try saveBox(actions, leaf, controller, store)

        let movedBox = CGRect(x: 196, y: 196, width: 78, height: 28), blueBox = try XCTUnwrap(DrawingSelection.bounds([blue]))
        let expected: [String: (box: CGRect, words: String)] = [
            "moved": (movedBox, "Moved words"), "still": (blueBox, "Still words"), "part": (blueBox, "Part words")]
        func check(_ leases: [String: MarkLabel.Lease], on leaf: WritingLeaf, removedAt: Date? = nil, _ when: String) {
            XCTAssertEqual(Set(leases.keys), Set(expected.keys), "\(when): the page's live marks with writing left, no other")
            let shown = actions.leafElements(leaf, page: "page").map(\.id)
            XCTAssertEqual(shown.count, 2, when)
            for (uid, want) in expected {
                guard let lease = leases[uid] else { continue }
                XCTAssertEqual(CGRect(x: lease.mark.x, y: lease.mark.y, width: lease.mark.width, height: lease.mark.height), want.box, "\(when) \(uid): where its writing is now")
                XCTAssertEqual(lease.mark.label, want.words, "\(when) \(uid): its own words, never another mark's")
                XCTAssertEqual(lease.leafUID, leaf.uid, when); XCTAssertEqual(lease.pageUID, "page", when)
                XCTAssertEqual(lease.drawingUID, "leaf-page/\(leaf.uid)/page", when)
                XCTAssertEqual(lease.elements?.map(\.id), shown, "\(when) \(uid): the page's shown writing")
                XCTAssertEqual(lease.removedAt, removedAt, "\(when) \(uid)")
                XCTAssertEqual(lease, actions.markLease(actions.questionFlag(uid)!), "\(when) \(uid): the one-flag lease")
            }
            XCTAssertEqual(leases["moved"]?.mark.outline, [196, 196, 274, 196, 274, 224, 196, 224], "\(when): the loop moved with its writing")
        }
        func count(_ name: String) -> Int { ReaderWork.count(of: name) }

        // Cold, as after a save (the cache's regions dropped): the leaf's pieces fetched once, not once per mark.
        XCTAssertFalse(context.hasChanges)
        let fetches = count("placePieceFetches"), reads = count("leafLeaseReads")
        let afterSave = actions.questionLeases(onLeaf: leaf, page: "page")
        XCTAssertEqual(count("placePieceFetches") - fetches, 1, "one fetch of the leaf's pieces for all the marks, not one per mark")
        XCTAssertEqual(count("leafLeaseReads") - reads, 1)
        check(afterSave, on: leaf, "after the save")
        check(actions.questionLeases(onLeaf: leaf, page: "page"), on: leaf, "warm")
        // A page with no marks reads none of the writing.
        let empty = count("placePieceFetches")
        XCTAssertEqual(actions.questionLeases(onLeaf: leaf, page: "no-marks"), [:])
        XCTAssertEqual(count("placePieceFetches") - empty, 0, "a page with no marks fetches no pieces")
        // An unsaved change in the context (nothing cached): the leaf in Trash, then its note.
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        leaf.removedAt = day
        XCTAssertTrue(context.hasChanges)
        check(actions.questionLeases(onLeaf: leaf, page: "page"), on: leaf, removedAt: day, "the leaf in Trash")
        leaf.removedAt = nil
        let note = try XCTUnwrap(actions.note("box-note")); note.deletedAt = day
        check(actions.questionLeases(onLeaf: leaf, page: "page"), on: leaf, removedAt: day, "its note in Trash")
        note.deletedAt = nil; try context.save()
        // Two copies of the leaf (CloudKit): the stale one passed in, the leases follow the copy that wins.
        let stale = WritingLeaf(uid: leaf.uid, anchor: leaf.anchor, noteUID: leaf.noteUID)
        stale.updatedAt = .distantPast; stale.removedAt = day; context.insert(stale); try context.save()
        XCTAssertTrue(actions.leaf(leaf.uid) === leaf)
        check(actions.questionLeases(onLeaf: stale, page: "page"), on: leaf, "a stale copy passed in")

        // Opening the box asks for the same leases.
        let model = AppModel(library: try Library.inMemory(), context: context,
                             defaults: UserDefaults(suiteName: "wol-leases-\(UUID().uuidString)")!, keepsArchive: false)
        let opened = DrawingController()
        model.prepareMarkReading(opened, replacing: nil, leafUID: leaf.uid, pageUID: "page")
        check(opened.savedMarkLeases, on: leaf, "the box opened")
        XCTAssertEqual(still.uid, "still"); XCTAssertEqual(part.uid, "part")
    }

    /// A leaf whose note hasn't arrived yet (CloudKit can bring the leaf first) and a sermon's leaf, with no
    /// note: both still get the whole lease, as the one-flag form gives it.
    func testLeasesOnALeafWithoutItsNoteRowOrWithNoNote() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext), context = container.mainContext
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        for noteUID in ["note-not-arrived", nil] as [String?] {
            let leaf = try actions.addLeaf(anchor, noteUID: noteUID)
            let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 6, points: [[40, 40, 0.5], [140, 90, 0.5]])
            let kept = try actions.writeLeaf(leaf, page: "p", baseline: [], drawing: DrawingData(height: 400, paper: "plain", strokes: [stroke]))
            let flag = QuestionFlag(uid: "mark-\(noteUID ?? "sermon")"); flag.leafUID = leaf.uid; flag.pageUID = "p"
            flag.elementIDsJSON = WritingRule.json([kept[0].id]); flag.label = "Words"; context.insert(flag); try context.save()
            let lease = try XCTUnwrap(actions.questionLeases(onLeaf: leaf, page: "p")[flag.uid], noteUID ?? "sermon")
            XCTAssertEqual(lease.leafUID, leaf.uid, noteUID ?? "sermon")
            XCTAssertEqual(lease.elements?.map(\.id), [kept[0].id], noteUID ?? "sermon")
            XCTAssertEqual(CGRect(x: lease.mark.x, y: lease.mark.y, width: lease.mark.width, height: lease.mark.height),
                           DrawingSelection.bounds([stroke]), noteUID ?? "sermon")
            XCTAssertEqual(lease, actions.markLease(flag), noteUID ?? "sermon")
        }
    }

    private func boxStudy() throws -> (ModelContainer, StudyActions, WritingLeaf, DrawingController, StrokeStore, [String]) {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let note = Note(uid: "box-note", anchor: anchor); container.mainContext.insert(note)
        let leaf = try actions.addLeaf(anchor, noteUID: note.uid)
        let strokes = [DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 100, 0.5], [170, 120, 0.5]]),
                       DrawingData.Stroke(tool: "pen", color: "blue", size: 4, points: [[300, 100, 0.5], [370, 120, 0.5]])]
        let data = DrawingData(height: 700, paper: "plain", strokes: strokes)
        let baseline = try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: data)
        let controller = DrawingController(), store = StrokeStore()
        controller.leafBaseline = baseline; controller.saved(data); controller.surface = store
        store.controller = controller; store.extras.controller = controller; store.strokesList = strokes
        return (container, actions, leaf, controller, store, baseline.map(\.id))
    }

    private func saveBox(_ actions: StudyActions, _ leaf: WritingLeaf, _ controller: DrawingController, _ store: StrokeStore) throws {
        let data = store.drawing(width: 1000, height: 700, paper: "plain")
        let kept = try actions.writeLeaf(leaf, page: "page", baseline: controller.canvasLeafBaseline, drawing: data, replaces: controller.leafReplacements, history: controller.leafHistory)
        controller.leafBaseline = kept; controller.leafReplacements = [:]; controller.saved(data)
    }

    private func drag(_ store: StrokeStore, from: (Double, Double), to: (Double, Double), tools: DrawingTools) {
        store.begin([from.0, from.1, 0.5], tools: tools)
        store.extend([to.0, to.1, 0.5], tools: tools)
        store.end(height: 700, tools: tools, at: [to.0, to.1, 0.5])
    }

    func testLeafWritingAndPrayerRemovalCommitTogetherOrBothRollback() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        func page(_ x: Double) -> DrawingData { DrawingData(height: 300, paper: "plain", strokes: [.init(tool: "pen", color: "red", size: 4, points: [[x, 20, 0.5], [x + 50, 30, 0.5]])]) }
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: page(10))
        let mark = QuestionMark(rect: CGRect(x: 0, y: 0, width: 90, height: 90), purpose: .prayer)
        let question = QuestionMark(rect: CGRect(x: 0, y: 0, width: 90, height: 90))
        let marks = [question, mark]
        try actions.recordLeafQuestions(marks, baseline: [], leaf: leaf, page: "page")
        let baseline = actions.leafElements(leaf, page: "page")
        func save(_ saving: StudyActions) throws {
            try saving.withLeafQuestionSave(marks: [], baseline: marks) {
                try saving.writeLeaf(leaf, page: "page", baseline: baseline, drawing: page(110), saving: false)
                try saving.recordLeafQuestions([], baseline: marks, leaf: leaf, page: "page")
            }
        }
        let failing = StudyActions(context: container.mainContext, prayerSave: { _ in throw StudyActions.Problem.message("Synthetic failed save") })
        XCTAssertThrowsError(try save(failing))
        XCTAssertNil(actions.questionFlag(mark.id)?.removedAt)
        XCTAssertNil(actions.questionFlag(question.id)?.removedAt)
        XCTAssertEqual(actions.leafPages(leaf).first?.1.strokes, page(10).strokes)
        XCTAssertFalse(container.mainContext.hasChanges)
        var saves = 0
        let counting = StudyActions(context: container.mainContext, prayerSave: { context in saves += 1; try context.save() })
        try save(counting)
        XCTAssertEqual(saves, 1, "no intermediate commit can keep only the ink or the flag removal")
        XCTAssertNotNil(actions.questionFlag(mark.id)?.removedAt)
        XCTAssertNotNil(actions.questionFlag(question.id)?.removedAt)
        let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.strokes, page(110).strokes); XCTAssertEqual(kept.strokes.first?.size, 4)
        XCTAssertEqual(WritingLeaves.bounds(kept)?.minX, 108)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testConcurrentEditsKeepBothDevicesAndFlagFollowsReplacementBounds() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "hash", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        let a = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 20, 0.5], [70, 30, 0.5]])
        let b = DrawingData.Stroke(tool: "pen", color: "blue", size: 7, points: [[210, 220, 0.5], [270, 230, 0.5]])
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: DrawingData(height: 300, paper: "plain", strokes: [a]))
        let baseline = actions.leafElements(leaf, page: "page"), id = try XCTUnwrap(baseline.first?.id)
        let flag = QuestionFlag(uid: "flag"); flag.leafUID = leaf.uid; flag.pageUID = "page"; flag.elementIDsJSON = WritingRule.json([id]); flag.region = CGRect(x: 0, y: 0, width: 100, height: 100)
        container.mainContext.insert(flag)
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: DrawingData(height: 300, paper: "plain", strokes: [b]))
        var moved = a; moved.points = [[110, 120, 0.5], [170, 130, 0.5]]
        let body = WritingElement.make(moved, kind: "stroke").body
        try actions.writeLeaf(leaf, page: "page", baseline: baseline, drawing: DrawingData(height: 300, paper: "plain", strokes: [moved]), replaces: [body: [id]])
        let shown = actions.leafElements(leaf, page: "page")
        XCTAssertEqual(shown.count, 2)
        XCTAssertTrue(shown.contains { $0.value(DrawingData.Stroke.self) == b })
        let bounds = try XCTUnwrap(actions.leafFlagRegion(flag))
        XCTAssertEqual(bounds.minX, 108, accuracy: 0.1); XCTAssertEqual(bounds.maxY, 132, accuracy: 0.1)
        XCTAssertEqual(flag.elementIDsJSON, WritingRule.json([id]))
        let output = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(output.strokes.first { $0 == moved }?.size, 4)
        try actions.removeElements([id], place: leaf.uid)
        XCTAssertFalse(actions.leafElements(leaf).contains { $0.body == body })
    }

    func testRecoveryCarriesLeafPageBaselineAndReplacementPointers() throws {
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let editing = AppModel.Editing(noteUID: nil, anchor: anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        let copy = DrawingCheckpoint(editing: editing, replacing: nil, drawing: DrawingData(height: 300, paper: "plain", strokes: []), savedAt: .now, questions: [], leafNoteUID: "pending", leafUID: "leaf", pageUID: "page", leafBaseline: Data("[]".utf8), leafReplacements: ["new": ["old"]])
        let state = try XCTUnwrap(DrawingMarkState(copy))
        XCTAssertEqual(state.leafNoteUID, "pending")
        XCTAssertEqual(state.leafUID, "leaf"); XCTAssertEqual(state.pageUID, "page")
        XCTAssertEqual(state.leafReplacements, ["new": ["old"]])
        let decoded = try JSONDecoder().decode(DrawingMarkState.self, from: state.encoded())
        XCTAssertEqual(decoded, state)
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let payload = try XCTUnwrap(WorkPayload.make(editing: editing, checkpoint: copy.encoded()))
        let work = try StudyActions(context: container.mainContext).keepWork(payload, uid: "leaf-work", deviceID: "test", slot: 0)
        XCTAssertEqual(work.markStateVersion, 2, "an older build must refuse a destination it cannot read")
    }

    func testCanvasRoundingKeepsIDsAndFlagReplacementPointers() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        let a = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 20, 0.5], [70, 30, 0.5]])
        try actions.writeLeaf(leaf, page: "page", baseline: [], drawing: DrawingData(height: 300, paper: "plain", strokes: [a]))
        let baseline = actions.leafElements(leaf), id = try XCTUnwrap(baseline.first?.id)
        var roundtrip = a; roundtrip.points[0][0] += 0.003
        let controller = DrawingController(); controller.leafBaseline = baseline; controller.baseline = [roundtrip]
        XCTAssertEqual(controller.canvasLeafBaseline.first?.body, baseline.first?.body, "conversion noise is rounded before matching saved elements")
        let flag = QuestionFlag(uid: "rounded-flag"); flag.leafUID = leaf.uid; flag.pageUID = "page"; flag.elementIDsJSON = WritingRule.json([id])
        container.mainContext.insert(flag)
        var moved = a; moved.points = [[110.037, 120.037, 0.5], [170.037, 130.037, 0.5]]
        try actions.writeLeaf(leaf, page: "page", baseline: baseline, drawing: DrawingData(height: 300, paper: "plain", strokes: [moved]),
                              replaces: [WritingElement.make(moved, kind: "stroke").body: [id]])
        let bounds = try XCTUnwrap(actions.leafFlagRegion(flag))
        XCTAssertEqual(bounds.minX, 108, accuracy: 0.01); XCTAssertEqual(bounds.maxY, 132, accuracy: 0.01)
        XCTAssertEqual(flag.elementIDsJSON, WritingRule.json([id]))
        // Two moves before Save, with another PencilKit round trip between them, still name the
        // element originally loaded by the box, rather than the intermediate unsaved value.
        let before = DrawingData(height: 300, paper: "plain", strokes: [roundtrip])
        controller.leafObjectsEdited(from: before, to: DrawingData(height: 300, paper: "plain", strokes: [moved]))
        var intermediate = moved; intermediate.points[0][0] -= 0.003
        var movedAgain = moved; movedAgain.points = [[210.037, 220.037, 0.5], [270.037, 230.037, 0.5]]
        controller.leafObjectsEdited(from: DrawingData(height: 300, paper: "plain", strokes: [intermediate]), to: DrawingData(height: 300, paper: "plain", strokes: [movedAgain]))
        XCTAssertEqual(controller.leafReplacements[WritingElement.make(movedAgain, kind: "stroke").body], [id])
    }

    func testCanvasRoundtripKeepsExactBodiesAndReservesExactOccurrencesBeforeRounding() throws {
        let a = DrawingData.Stroke(tool: "pen", color: "ink", size: 4.123,
            points: [[10.123, 20.456, 0.543], [80.456, 40.123, 0.789]])
        var b = a; b.points[0][0] = 10.124
        let first = WritingElement.make(a, kind: "stroke", id: "first"), second = WritingElement.make(b, kind: "stroke", id: "second")
        let history = LeafWritingHistory()
        var noisy = a; noisy.points[0][0] += 0.003
        let snapshot = history.capture(.init(height: 300, paper: "plain", strokes: [noisy, b]), baseline: [second, first])
        XCTAssertEqual(snapshot.elements, [first, second], "reserve b's exact identity before matching a's native conversion noise")
        for tracked in [false, true] {
            let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let actions = StudyActions(context: container.mainContext)
            let leaf = try actions.addLeaf(Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7))
            let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000", elements: [first, second], device: "import")
            piece.pageUID = "page"; container.mainContext.insert(piece); try container.mainContext.save()
            let body = piece.elements
            let ledger = tracked ? LeafWritingHistory() : nil
            let kept = try actions.writeLeaf(leaf, page: "page", baseline: [first, second],
                drawing: .init(height: 300, paper: "plain", strokes: [noisy, b]), history: ledger)
            XCTAssertEqual(kept, [first, second]); XCTAssertEqual(piece.elements, body)
            let drawn = try XCTUnwrap(actions.leafPages(leaf).first?.1)
            XCTAssertEqual(drawn.strokes, [a, b]); XCTAssertEqual(drawn.width, 1000)
            XCTAssertEqual(WritingLeaves.bounds(drawn), WritingLeaves.bounds(.init(height: 300, paper: "plain", strokes: [a, b])))
        }
    }
}

@MainActor final class LeafArchiveTests: XCTestCase {
    func testRetainedLeafHistoryImportsWithoutDroppingItsBaselineOrSettings() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "hash", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor, title: "Original title")
        try actions.retitle(leaf, "Later title")
        let expected = actions.fetch(HistoryEvent.self).filter { $0.kind == "history-field" }
        XCTAssertGreaterThanOrEqual(expected.count, 2)
        XCTAssertTrue(expected.allSatisfy { (try? JSONDecoder().decode(History.FieldState.self, from: Data($0.detail.utf8)))?.family == "leaf" })
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try StudyRetainedContext.importRows(StudyRetainedContext.exportRows(expected), context: restored.mainContext)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.added, expected.count)
        try restored.mainContext.save()
        let saved = StudyActions(context: restored.mainContext).fetch(HistoryEvent.self)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: saved.map { ($0.uid, $0.detail) }),
                       Dictionary(uniqueKeysWithValues: expected.map { ($0.uid, $0.detail) }))
        for original in expected {
            let row = try XCTUnwrap(saved.first { $0.uid == original.uid })
            XCTAssertEqual(row.kind, original.kind); XCTAssertEqual(row.itemUID, original.itemUID)
            XCTAssertEqual(row.at.timeIntervalSince1970, original.at.timeIntervalSince1970, accuracy: 0.001)
            XCTAssertEqual(row.device, original.device)
        }
    }

    func testCopiedPageGeometryIsOptionalAndFutureChoicesAreKeptUndrawn() throws {
        let entity = try XCTUnwrap(Schema(StudySchema.models).entities.first { $0.name == "WritingPiece" })
        XCTAssertEqual(entity.attributes.first { $0.name == "pageGeometryJSON" }?.isOptional, true)
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let piece = WritingPiece(placeKind: "leaf", placeUID: "leaf", anchor: anchor, space: "drawing-1000", elements: [], device: "test")
        piece.pageUID = "page"; piece.pageGeometryJSON = "{\"width\":7000,\"height\":700,\"paper\":\"future-paper\",\"future\":true}"
        container.mainContext.insert(piece); try container.mainContext.save()
        XCTAssertFalse(WritingRule.drawable(piece))
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let row = try XCTUnwrap((archive["writing_pieces"] as? [[String: Any]])?.first)
        XCTAssertEqual((row["page_geometry"] as? [String: Any])?["future"] as? Bool, true)
    }

    func testUnreadablePageSpaceExportsAndRoundTripsVerbatimWithoutDrawing() throws {
        for geometry in ["broken", "{\"width\":\"future\",\"paper\":null}", "[1,2,3]", "null"] {
            let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            defer { withExtendedLifetime(container) {} }
            let actions = StudyActions(context: container.mainContext)
            let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
            let leaf = try actions.addLeaf(anchor)
            let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100,100,0.5],[170,120,0.5]])
            let piece = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
                elements: [WritingElement.make(stroke, kind: "stroke", id: "retained")], device: "test")
            piece.pageUID = "page"; piece.pageGeometryJSON = geometry
            container.mainContext.insert(piece); try container.mainContext.save()
            XCTAssertFalse(WritingRule.drawable(piece)); XCTAssertTrue(actions.leafPages(leaf).isEmpty)
            let exported = try StudyExport.data(container.mainContext)
            let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
            let rows = try XCTUnwrap(archive["writing_pieces"] as? [[String: Any]])
            XCTAssertEqual(rows.first?["page_geometry_raw"] as? String, geometry)
            let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            defer { withExtendedLifetime(restored) {} }
            _ = try WebImport.run(exported, context: restored.mainContext)
            try restored.mainContext.save()
            let kept = try XCTUnwrap(StudyActions(context: restored.mainContext).fetch(WritingPiece.self).first)
            XCTAssertEqual(kept.pageGeometryJSON, geometry); XCTAssertEqual(kept.elementList, piece.elementList)
            XCTAssertFalse(WritingRule.drawable(kept))
            XCTAssertEqual(kept.elementList.first?.value(DrawingData.Stroke.self), stroke)
            XCTAssertEqual(DrawingSelection.bounds([stroke]), CGRect(x: 96, y: 96, width: 78, height: 28))
            XCTAssertEqual(stroke.size * 650 / 1300, 4)
            let again = WritingArchive.pieceRow(kept, iso: { _ in NSNull() })
            XCTAssertEqual(again["page_geometry_raw"] as? String, geometry)
            let reexport = try XCTUnwrap(JSONSerialization.jsonObject(with: StudyExport.data(restored.mainContext)) as? [String: Any])
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: rows, options: .sortedKeys),
                           try JSONSerialization.data(withJSONObject: XCTUnwrap(reexport["writing_pieces"]), options: .sortedKeys))
        }
    }

    func testFailedLeafBackupRemovesOnlyItsPartialDirectoryOnEveryRetry() throws {
        let fm = FileManager.default, folder = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let store = folder.appending(path: "Study.store"), marker = folder.appending(path: "Study.n3-backup")
        let bytes = Data("synthetic study".utf8); try bytes.write(to: store)
        let complete = folder.appending(path: "Backups/before-n3-leaves-completed")
        try fm.createDirectory(at: complete, withIntermediateDirectories: true)
        try bytes.write(to: complete.appending(path: "Study.store"))
        // The store copies first, then an unreadable external asset fails the partial copy.
        let unreadable = folder.appending(path: ".Study_SUPPORT/unreadable")
        try fm.createDirectory(at: unreadable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: unreadable)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }
        for _ in 0..<2 {
            XCTAssertFalse(Store.copyBeforeLeaves(store))
            XCTAssertFalse(fm.fileExists(atPath: marker.path))
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: complete.deletingLastPathComponent().path), [complete.lastPathComponent])
            XCTAssertEqual(try Data(contentsOf: store), bytes)
            XCTAssertEqual(try Data(contentsOf: complete.appending(path: "Study.store")), bytes)
        }
    }
    func testDuplicateSettingsAndArchiveRoundTripKeepOneLeafAndEveryPointer() throws {
        let first = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: first.mainContext)
        let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "hash", quote: "example", startOffset: 0, endOffset: 7)
        let old = WritingLeaf(uid: "leaf", anchor: anchor, title: "Old", at: Date(timeIntervalSince1970: 1))
        let new = WritingLeaf(uid: "leaf", anchor: anchor, title: "Title", at: Date(timeIntervalSince1970: 2)); new.order = 0.5; new.minHeight = 100
        first.mainContext.insert(old); first.mainContext.insert(new)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 10, 0.5], [1250, 120, 0.5]])
        try actions.writeLeaf(new, page: "page", baseline: [], drawing: DrawingData(width: 1300, height: 300, paper: "grid", strokes: [stroke]))
        let leafRows = WritingLeaves.exportRows(actions.fetch(WritingLeaf.self), iso: { date in if let date { return ISO8601DateFormatter().string(from: date) }; return NSNull() })
        XCTAssertEqual(leafRows.count, 1); XCTAssertEqual(leafRows.first?["title"] as? String, "Title")
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        try WritingLeaves.importRows(leafRows, context: second.mainContext); try second.mainContext.save()
        let rowsAgain = WritingLeaves.exportRows(StudyActions(context: second.mainContext).fetch(WritingLeaf.self), iso: { date in if let date { return ISO8601DateFormatter().string(from: date) }; return NSNull() })
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: leafRows, options: .sortedKeys), try JSONSerialization.data(withJSONObject: rowsAgain, options: .sortedKeys))
    }

    func testBackupIsCheckedAndFailureNeverWritesTheMarker() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Study.store")
        try Data("synthetic store".utf8).write(to: url)
        try Data("blocked directory".utf8).write(to: folder.appending(path: "Backups"))
        XCTAssertFalse(Store.copyBeforeLeaves(url)); XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: "Study.n3-backup").path))
        try FileManager.default.removeItem(at: folder.appending(path: "Backups"))
        XCTAssertTrue(Store.copyBeforeLeaves(url))
        let marker = try String(contentsOf: folder.appending(path: "Study.n3-backup"), encoding: .utf8)
        XCTAssertEqual(try Data(contentsOf: folder.appending(path: "Backups/" + marker + "/Study.store")), Data("synthetic store".utf8))
    }
}

final class LeafRoutingTests: XCTestCase {
    // MARK: Lane bible-space: writing never opens space; margin writing stays in the margin

    /// The text 20–420, the lane 440–640; verses 1 (0–60), 2 (70–100), 3 (110–200).
    private let spaceSpans = [1: VerseSpan(top: 0, bottom: 60), 2: VerseSpan(top: 70, bottom: 100), 3: VerseSpan(top: 110, bottom: 200)]
    private let spaceLane = CGRect(x: 440, y: 0, width: 200, height: 400)

    /// A stroke begun just under a verse that ends a line (a low underline) used to open a room there.
    /// Now nothing a stroke does makes a room: it's ink on the words.
    func testAStrokeUnderAVerseMakesNoRoom() {
        let targets = PageWritingTargets(areas: [], lane: spaceLane, spans: spaceSpans, blocks: [], em: 20, lineHeight: 30, lineEms: 1.5)
        XCTAssertNil(targets.destination(start: CGPoint(x: 60, y: 62), bounds: CGRect(x: 60, y: 58, width: 200, height: 6)))
        XCTAssertFalse(targets.takes(CGPoint(x: 60, y: 62)), "the strip under a verse takes no Pencil")
    }

    /// A margin stroke that ran past the lane's outer edge was kept as ink on the nearest word (on the
    /// text). It stays margin writing now, at x ≥ 0 from the section's ink (nothing clamped).
    func testAMarginStrokePastTheLanesOuterEdgeStaysInTheMargin() throws {
        let section = PageWritingTargets.Area(uid: "s", place: .margin, start: 1, end: 1,
            frame: CGRect(x: 440, y: 0, width: 200, height: 90), inkOrigin: CGPoint(x: 440, y: 0))
        let block = PageWritings.Block(uid: "s", place: .margin, start: 1, end: 1, height: 3)
        let targets = PageWritingTargets(areas: [section], lane: spaceLane, spans: spaceSpans, blocks: [block], em: 20, lineHeight: 30, lineEms: 1.5)
        let into = try XCTUnwrap(targets.destination(start: CGPoint(x: 600, y: 20), bounds: CGRect(x: 600, y: 18, width: 60, height: 8)))
        XCTAssertEqual(into, .area(uid: "s", origin: CGPoint(x: 440, y: 0)))
        let fresh = PageWritingTargets(areas: [section], lane: spaceLane, spans: spaceSpans, blocks: [block], em: 20, lineHeight: 30, lineEms: 1.5)
            .destination(start: CGPoint(x: 600, y: 120), bounds: CGRect(x: 600, y: 118, width: 70, height: 8))
        XCTAssertEqual(fresh, .newSection(verse: 3, origin: CGPoint(x: 440, y: 110)), "beside a verse with none: a new section there")
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[600, 20, 0.5], [660, 26, 0.5]])
        let kept = PageWritings.reference(stroke, origin: CGPoint(x: 440, y: 0), em: 20)
        XCTAssertEqual(kept.points.map { $0[0] }.min() ?? -1, 144, accuracy: 0.001, "never below 0, so nothing is clamped")
        // Onto the text by more than the slack: whole, as ink on the words (a kept stroke has no negative x).
        XCTAssertNil(targets.destination(start: CGPoint(x: 460, y: 20), bounds: CGRect(x: 400, y: 18, width: 60, height: 8)))
    }

    // MARK: The left margin (lane side-margins)

    private let leftLane = CGRect(x: 20, y: 0, width: 200, height: 400)

    /// A stroke begun in the left margin beside a verse that has a section in the right margin makes a
    /// left section (the data-safety review: routing that didn't know the side kept it in the right
    /// record, its x below 0, squashed flat at the section's edge); its kept strokes keep the drawn width.
    func testALeftMarginStrokeMakesALeftSectionBesideARightOne() throws {
        let right = PageWritingTargets.Area(uid: "r", place: .margin, start: 1, end: 1,
            frame: CGRect(x: 440, y: 0, width: 200, height: 90), inkOrigin: CGPoint(x: 440, y: 0))
        let block = PageWritings.Block(uid: "r", place: .margin, start: 1, end: 1, height: 3)
        let targets = PageWritingTargets(areas: [right], lane: spaceLane, leftLane: leftLane, spans: spaceSpans, blocks: [block],
                                         em: 20, lineHeight: 30, lineEms: 1.5)
        let origin = PageWritingTargets.leftOrigin(leftLane, em: 20)
        XCTAssertEqual(origin, 220 - 800 * 20 / 18, accuracy: 0.001)
        let at = try XCTUnwrap(targets.destination(start: CGPoint(x: 60, y: 20), bounds: CGRect(x: 60, y: 18, width: 120, height: 8)))
        XCTAssertEqual(at, .newSection(verse: 1, origin: CGPoint(x: origin, y: 0), side: .left))
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[60, 20, 0.5], [180, 26, 0.5]])
        let kept = PageWritings.reference(stroke, origin: CGPoint(x: origin, y: 0), em: 20)
        let xs = kept.points.map { $0[0] }
        XCTAssertGreaterThan(xs.min() ?? -1, 0, "never below 0, so nothing is squashed")
        XCTAssertEqual((xs.max() ?? 0) - (xs.min() ?? 0), 120 * 18 / 20, accuracy: 0.001, "the drawn width, kept")
        // The right margin still routes as before.
        XCTAssertEqual(targets.destination(start: CGPoint(x: 600, y: 20), bounds: CGRect(x: 600, y: 18, width: 30, height: 8)),
                       .area(uid: "r", origin: CGPoint(x: 440, y: 0)))
    }

    /// With a section in each margin at a verse, a stroke goes into its own margin's.
    func testAStrokeGoesIntoItsOwnMarginsSection() throws {
        let origin = PageWritingTargets.leftOrigin(leftLane, em: 20)
        let right = PageWritingTargets.Area(uid: "r", place: .margin, start: 1, end: 1,
            frame: CGRect(x: 440, y: 0, width: 200, height: 90), inkOrigin: CGPoint(x: 440, y: 0))
        let left = PageWritingTargets.Area(uid: "l", place: .margin, start: 1, end: 1,
            frame: CGRect(x: 20, y: 0, width: 200, height: 90), inkOrigin: CGPoint(x: origin, y: 0), side: .left)
        // The right section is tall (6 ems: 120 points), the left one short (3 ems: 60).
        let blocks = [PageWritings.Block(uid: "r", place: .margin, start: 1, end: 1, height: 6),
                      PageWritings.Block(uid: "l", place: .margin, start: 1, end: 1, height: 3, side: .left)]
        let targets = PageWritingTargets(areas: [right, left], lane: spaceLane, leftLane: leftLane, spans: spaceSpans, blocks: blocks,
                                         em: 20, lineHeight: 30, lineEms: 1.5)
        XCTAssertEqual(targets.destination(start: CGPoint(x: 100, y: 20), bounds: CGRect(x: 100, y: 18, width: 40, height: 8)),
                       .area(uid: "l", origin: CGPoint(x: origin, y: 0)))
        XCTAssertEqual(targets.destination(start: CGPoint(x: 500, y: 20), bounds: CGRect(x: 500, y: 18, width: 40, height: 8)),
                       .area(uid: "r", origin: CGPoint(x: 440, y: 0)))
        // Each margin stacks alone: verse 2's new left section sits at verse 2 (70), never pushed below
        // the tall right section (which would put it at 124).
        let fresh = targets.destination(start: CGPoint(x: 100, y: 75), bounds: CGRect(x: 100, y: 92, width: 40, height: 6))
        XCTAssertEqual(fresh, .newSection(verse: 2, origin: CGPoint(x: origin, y: 70), side: .left))
    }

    /// A left-margin stroke that runs onto the text is ink on the words, whole; nothing is clamped.
    func testALeftMarginStrokeOntoTheTextIsInkOnTheWords() {
        let targets = PageWritingTargets(areas: [], lane: spaceLane, leftLane: leftLane, spans: spaceSpans, blocks: [],
                                         em: 20, lineHeight: 30, lineEms: 1.5)
        XCTAssertNil(targets.destination(start: CGPoint(x: 200, y: 20), bounds: CGRect(x: 200, y: 18, width: 60, height: 8)))
        XCTAssertTrue(targets.takes(CGPoint(x: 100, y: 20)), "the left margin takes the Pencil")
    }

    /// Left ink keeps its gap to the text at any type size (the data-safety review: an origin on the
    /// outer edge moved it against the verses as the size changed, onto them at a larger size).
    func testLeftInkKeepsItsGapToTheTextAtAnySize() {
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[210, 20, 0.5], [212, 22, 0.5]])
        let kept = PageWritings.reference(stroke, origin: CGPoint(x: PageWritingTargets.leftOrigin(leftLane, em: 18), y: 0), em: 18)
        for em: CGFloat in [12, 18, 24] {
            let x = PageWritingTargets.leftOrigin(leftLane, em: em) + CGFloat(kept.points[0][0]) * em / 18
            XCTAssertEqual(leftLane.maxX - x, 10 * em / 18, accuracy: 0.001, "at \(em) pt")
        }
    }

    /// A tall section above pushed verse 2's section below verse 2. A stroke level with verse 2 went
    /// to the words; it goes into the section it's level with.
    func testAStrokeBesideAPushedDownSectionGoesToTheSectionLevelWithIt() throws {
        let tall = PageWritingTargets.Area(uid: "tall", place: .margin, start: 1, end: 1,
            frame: CGRect(x: 440, y: 0, width: 200, height: 150), inkOrigin: CGPoint(x: 440, y: 0))
        let pushed = PageWritingTargets.Area(uid: "two", place: .margin, start: 2, end: 2,
            frame: CGRect(x: 440, y: 150, width: 200, height: 30), inkOrigin: CGPoint(x: 440, y: 150))
        let blocks = [PageWritings.Block(uid: "tall", place: .margin, start: 1, end: 1, height: 5),
                      PageWritings.Block(uid: "two", place: .margin, start: 2, end: 2, height: 1)]
        let targets = PageWritingTargets(areas: [tall, pushed], lane: spaceLane, spans: spaceSpans, blocks: blocks, em: 20, lineHeight: 30, lineEms: 1.5)
        let at = try XCTUnwrap(targets.destination(start: CGPoint(x: 500, y: 80), bounds: CGRect(x: 500, y: 78, width: 40, height: 6)))
        XCTAssertEqual(at, .area(uid: "tall", origin: CGPoint(x: 440, y: 0)))
    }

    /// Margin writing that runs below the page's end gets exactly that much blank space after the
    /// last verse (branch review of lane bible-space: with sections no longer pushing the text, a
    /// tall one near the end sat below anything that could be scrolled to).
    func testMarginWritingPastThePagesEndGetsThatMuchSpaceAfterTheLastVerse() {
        XCTAssertEqual(PageWritings.endOverflow(lowest: 300, textEnd: 400, em: 20), 0, "above the end: nothing")
        XCTAssertEqual(PageWritings.endOverflow(lowest: 400.2, textEnd: 400, em: 20), 0, "a rounding's worth: nothing")
        XCTAssertEqual(PageWritings.endOverflow(lowest: 461, textEnd: 400, em: 20), 3.1, accuracy: 0.0001, "61 pt at 20: 3.05 ems, up to 3.1")
        let rooms = [2: 4.5, 9: 3.0]
        XCTAssertEqual(PageWritings.withEndOverflow(rooms, overflow: 3.1, last: 9), [2: 4.5, 9: 6.1], "on top of the room under the last verse")
        XCTAssertEqual(PageWritings.withEndOverflow(rooms, overflow: 2, last: 12), [2: 4.5, 9: 3.0, 12: 2])
        XCTAssertEqual(PageWritings.withEndOverflow(rooms, overflow: 0, last: 9), rooms)
    }

    /// Space on the Bible is blank paper: rooms and leaves draw no ruled lines; a margin section fills
    /// with the page's paper as before.
    @MainActor func testRoomsAndLeavesDrawNoRuledLines() {
        let rules = RulesView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        rules.show(lineHeight: 30, first: 0, dark: false, page: false, hidden: false)
        let room = rules.ruled
        XCTAssertEqual(room, 0, "a room: blank (the old code drew 10 lines here)")
        rules.show(lineHeight: 30, first: 0, dark: false, page: true, hidden: false)
        let margin = rules.ruled
        XCTAssertEqual(margin, 0)
    }
    func testMegabyteStackRetainsBoundsAndWidthsWhenAnEarlierPageGrows() throws {
        let strokes: [DrawingData.Stroke] = (0..<200).map { line in
            let points: [[Double]] = (0..<180).map { point in
                let x = 40.0 + Double(point % 90) * 13
                let y = 40.0 + Double(line) * 7 + Double(point % 2) * 5
                return [x, y, 0.5]
            }
            return DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: points)
        }
        var first = DrawingData(width: 1300, height: 1500, paper: "grid", strokes: strokes)
        let bytes = try DrawingFormat.encode(first)
        XCTAssertGreaterThan(bytes.count * 4, 1_048_576)
        let before = WritingLeaves.stack([("a", first), ("b", first), ("c", first), ("d", first)], textWidth: 650, lineHeight: 20)
        first.strokes.append(.init(tool: "pen", color: "blue", size: 8, points: [[50, 1800, 0.5], [300, 1820, 0.5]]))
        let after = WritingLeaves.stack([("a", first), ("b", before[1].drawing), ("c", before[2].drawing), ("d", before[3].drawing)], textWidth: 650, lineHeight: 20)
        XCTAssertGreaterThan(after[1].originY, before[1].originY)
        for page in after { XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.scale, 0.5); XCTAssertEqual(page.drawing.strokes[0].size, 4) }
        XCTAssertEqual(WritingLeaves.bounds(after[1].drawing), WritingLeaves.bounds(before[1].drawing))
        XCTAssertEqual(after[1].drawing.strokes[0].points, before[1].drawing.strokes[0].points)
    }

    func testNarrowReaderKeepsSubPointLeafScaleForMouseBoundsAndPenWidth() throws {
        let area = PageWritingTargets.Area(uid: "wide", place: .room, start: 2, end: 2,
            frame: CGRect(x: 30, y: 200, width: 300, height: 300), inkOrigin: CGPoint(x: 30, y: 230), leafUID: "leaf", pageUID: "page", drawingWidth: 6000, leafLast: true)
        let targets = PageWritingTargets(areas: [area], lane: nil, spans: [:], blocks: [], em: 20, lineHeight: 30, lineEms: 1.5)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 2, points: [[180, 250, 0.5], [230, 252, 0.5]])
        let destination = try XCTUnwrap(targets.destination(start: CGPoint(x: 180, y: 250), bounds: CGRect(x: 180, y: 250, width: 50, height: 2)))
        guard case let .leaf(_, _, origin, em) = destination else { return XCTFail("expected leaf") }
        XCTAssertEqual(em, 0.9, accuracy: 0.0001)
        let kept = PageWritings.reference(stroke, origin: origin, em: em)
        XCTAssertEqual(kept.points[0][0], 3000, accuracy: 0.0001)
        XCTAssertEqual(kept.points[1][0], 4000, accuracy: 0.0001)
        XCTAssertEqual(kept.points[0][1], 400, accuracy: 0.0001)
        XCTAssertEqual(kept.size, 40, accuracy: 0.0001)
        let drawing = try DrawingFormat.checked(DrawingData(width: 6000, height: 700, paper: "grid", strokes: [kept]))
        let shown = WritingLeaves.stack([("page", drawing)], textWidth: 300, lineHeight: 30)[0]
        XCTAssertEqual(shown.scale * kept.points[0][0] + origin.x, 180, accuracy: 0.0001)
        XCTAssertEqual(shown.scale * kept.size, 2, accuracy: 0.0001)
        let bounds = try XCTUnwrap(WritingLeaves.bounds(drawing))
        XCTAssertEqual(bounds.minX, 2980, accuracy: 0.0001); XCTAssertEqual(bounds.maxX, 4020, accuracy: 0.0001)
    }

    func testLeafRoutingCapturesWidthAndStartsANewPageBelowTheLast() throws {
        let area = PageWritingTargets.Area(uid: "render", place: .room, start: 2, end: 2,
            frame: CGRect(x: 30, y: 200, width: 650, height: 300), inkOrigin: CGPoint(x: 30, y: 230), leafUID: "leaf", pageUID: "page", drawingWidth: 1300, leafLast: true)
        let targets = PageWritingTargets(areas: [area], lane: nil, spans: [:], blocks: [], em: 20, lineHeight: 30, lineEms: 1.5)
        let destination = try XCTUnwrap(targets.destination(start: CGPoint(x: 50, y: 250), bounds: CGRect(x: 50, y: 250, width: 100, height: 2)))
        guard case let .leaf(uid, page, origin, em) = destination else { return XCTFail("the stroke belongs to its named leaf page") }
        XCTAssertEqual(uid, "leaf"); XCTAssertEqual(page, "page"); XCTAssertEqual(origin, area.inkOrigin)
        XCTAssertEqual(em, 9, accuracy: 0.0001)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[50, 250, 0.5], [150, 252, 0.5]])
        let kept = PageWritings.reference(stroke, origin: origin, em: em)
        XCTAssertEqual(kept.points.first?[0], 40); XCTAssertEqual(kept.points.last?[0], 240); XCTAssertEqual(kept.size, 8)
        guard case .newLeafPage = targets.destination(start: CGPoint(x: 50, y: 485), bounds: CGRect(x: 50, y: 485, width: 100, height: 2)) else { return XCTFail("writing below the last page starts another page") }
    }

    @MainActor func testRoomNeverShrinksOverUnmovedLegacyBoundsAndWritingDoesNotSetHeight() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let actions = StudyActions(context: container.mainContext)
        let room = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .room, height: 0)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 4, points: [[10, 480, 0.5], [200, 500, 0.5]])
        room.drawing = try PageWritings.encoded([stroke]); container.mainContext.insert(room); try container.mainContext.save()
        let block = PageWritings.Block(uid: room.uid, place: .room, start: 2, end: 2, height: 0, drawing: actions.drawnDrawing(room))
        XCTAssertGreaterThanOrEqual(PageWritings.shownHeight(block, lineEms: 1.5) * 18, 502 + 27)
        XCTAssertEqual(PageWritings.strokes(block.drawing).first?.size, 4)
        let queue = StrokeOpQueue(actions: actions)
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .add([stroke]), lineEms: 1.5)); queue.drain()
        XCTAssertEqual(room.height, 0, "only Make room and its handle set height")
    }
}
