import SwiftData
import XCTest

/// N7 round 2: these use APIs present before the selective Bring Back implementation.
@MainActor
final class BringBackTests: N5TestCase {
    let epoch = Date.now.addingTimeInterval(-1000)
    override func tearDown() { StudyActions.failSaves = false; DrawingFiles.forget(); super.tearDown() }

    func room() throws -> PageWriting {
        let row = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .room, height: 12)
        row.keep = true; row.createdAt = epoch; row.updatedAt = epoch
        container.mainContext.insert(row)
        return row
    }
    func add(_ id: String, to room: PageWriting, at second: Double, x: Double, replaces: [String: [String]] = [:]) throws -> WritingPiece {
        let element = WritingElement.make(StrokeOpsTests.line(x, 50 + second * 20), kind: "stroke", id: id)
        let piece = WritingPiece(uid: "piece-" + id, placeKind: "room", placeUID: room.uid, anchor: try anchor(), space: "page-ref18",
            elements: [element], replaces: replaces, createdAt: epoch.addingTimeInterval(second), device: "synthetic")
        container.mainContext.insert(piece)
        return piece
    }
    func moment(_ piece: WritingPiece) -> History.Moment { .init(id: piece.uid, at: piece.createdAt, label: "Writing") }
    func ids(_ room: PageWriting) -> Set<String> { Set(actions.shownElements(place: room.uid).map(\.id)) }
    func countRows() -> [Int] { [actions.fetch(WritingPiece.self).count, actions.fetch(WritingChange.self).count, actions.fetch(HistoryEvent.self).count] }
    func takeBack(_ room: PageWriting, _ target: History.Moment, file: StaticString = #filePath, line: UInt = #line) -> String? {
        do { return try actions.bringBackPlace(room.uid, moment: target) }
        catch { XCTFail("Bring Back must handle selective removals: \(error)", file: file, line: line); return nil }
    }

    func testPlaceMomentAddsOnlyRowsAndUndoKeepsMovesMoved() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        _ = try add("b", to: room, at: 2, x: 120)
        let moved = try add("moved", to: room, at: 3, x: 320, replaces: ["moved": ["a"]])
        let moveRemoval = WritingChange(uid: "move-removal", placeUID: room.uid, action: "remove", elementIDs: ["a"], byPiece: moved.uid,
            sourceRecordUID: "legacy/move", createdAt: epoch.addingTimeInterval(3), device: "iPad")
        container.mainContext.insert(moveRemoval); try container.mainContext.save()
        let pieces = Dictionary(uniqueKeysWithValues: actions.writingPieces(place: room.uid).map { ($0.uid, $0.elements) })
        let priorIDs = ids(room), priorBounds = PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room)))
        var saves = 0
        let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { saves += 1 }
        }
        guard let group = takeBack(room, moment(first)) else { NotificationCenter.default.removeObserver(observer); return }
        NotificationCenter.default.removeObserver(observer)
        XCTAssertEqual(saves, 1, "the group and receipt must save together")
        XCTAssertEqual(ids(room), ["a"])
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: actions.writingPieces(place: room.uid).map { ($0.uid, $0.elements) }), pieces)
        XCTAssertEqual(moveRemoval.action, "remove"); XCTAssertEqual(moveRemoval.byPieceUID, moved.uid)
        let hides = actions.writingChanges(place: room.uid).filter { $0.action == "history-remove" }
        XCTAssertEqual(Set(hides.flatMap(\.elementIDs)), ["b", "moved"])
        XCTAssertTrue(hides.allSatisfy { !WritingRule.change($0).carries })
        XCTAssertEqual(actions.writingChanges(place: room.uid).filter { $0.action == "remove" }.count, 1)
        try actions.undoPlaceBringBack(group)
        XCTAssertEqual(ids(room), priorIDs)
        XCTAssertEqual(PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room))), priorBounds)
        XCTAssertEqual(actions.writingChanges(place: room.uid).filter { $0.action == "remove" && $0.byPieceUID == moved.uid }.count, 2)
        XCTAssertTrue(actions.writingChanges(place: room.uid).filter { $0.byPieceUID == moved.uid }.allSatisfy { $0.sourceRecordUID == "legacy/move" })
        XCTAssertTrue(hides.allSatisfy { h in actions.writingChanges(place: room.uid).contains { $0.isRestore && $0.undoesUID == h.uid } })
        let after = countRows(); try actions.undoPlaceBringBack(group); XCTAssertEqual(countRows(), after, "Undo is repeat safe")
    }

    func testLateMovedDescendantSurvivesBringBack() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        _ = try add("b", to: room, at: 2, x: 120)
        try container.mainContext.save()
        guard let group = takeBack(room, moment(first)) else { return }
        XCTAssertEqual(ids(room), ["a"])
        // This move happened before Bring Back on another device, but its rows arrive afterward.
        let late = try add("late-move", to: room, at: 3, x: 420, replaces: ["late-move": ["b"]])
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["b"], byPiece: late.uid,
            createdAt: epoch.addingTimeInterval(3), device: "offline iPad"))
        try container.mainContext.save()
        XCTAssertEqual(ids(room), ["a", "late-move"])
        XCTAssertEqual(actions.shownElements(place: room.uid).first { $0.id == "late-move" }?.value(DrawingData.Stroke.self)?.points.first?[0], 420)
        try actions.undoPlaceBringBack(group)
        XCTAssertEqual(ids(room), ["a", "late-move"], "Undo cannot put a moved element back at its old position")
    }

    func testUndoAfterErasedStrokeIsBroughtBackThenMovedKeepsMovedBounds() throws {
        for late in [false, true] {
            let room = try room(), x = late ? "late-x" : "x", movedID = late ? "late-x-prime" : "x-prime"
            let first = try add(x, to: room, at: 1, x: 20)
            container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: [x],
                createdAt: epoch.addingTimeInterval(2), device: "eraser"))
            try container.mainContext.save()
            let group = try XCTUnwrap(actions.bringBackPlace(room.uid, moment: moment(first)))
            XCTAssertEqual(ids(room), [x])
            let moved = try add(movedID, to: room, at: 3, x: 420, replaces: [movedID: [x]])
            // Arrival, not a clock comparison, defines what this receipt knew. Exercise a
            // backdated offline move as well as one actually written after Bring Back.
            if !late { moved.createdAt = .now }
            container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: [x], byPiece: moved.uid, device: "lasso"))
            try container.mainContext.save()
            let before = PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room)))
            XCTAssertEqual(ids(room), [movedID])
            try actions.undoPlaceBringBack(group)
            XCTAssertEqual(ids(room), [movedID])
            XCTAssertEqual(PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room))), before)
            XCTAssertEqual(actions.shownElements(place: room.uid).first?.value(DrawingData.Stroke.self)?.points.first?[0], 420)
            XCTAssertFalse(ids(room).contains(x))
            XCTAssertTrue(actions.writingChanges(place: room.uid).contains { $0.action == "history-remove" && $0.elementIDs.contains(x) })
            XCTAssertEqual(actions.writingChanges(place: room.uid).filter { $0.action == "remove" && $0.byPieceUID == nil }.count, 1,
                           "Undo must not introduce a carrying erasure")
        }
    }

    func testSourcedLegacyDropUndoKeepsMovedLeafAndOtherRecordCopy() throws {
        try checkSourcedLegacyDropUndo(oldReceipt: false)
    }

    func testOldScopedReceiptRecoversLegacyDropSourceAfterArchiveRestore() throws {
        try checkSourcedLegacyDropUndo(oldReceipt: true)
    }

    private func checkSourcedLegacyDropUndo(oldReceipt: Bool) throws {
        let sourceNote = try actions.newNote(anchor(), body: "Source words")
        let copyNote = try actions.newNote(anchor(), body: "Copied words")
        let source = try actions.addLeaf(anchor(), noteUID: sourceNote.uid)
        let copy = try actions.addLeaf(anchor(), noteUID: copyNote.uid)
        source.createdAt = epoch; copy.createdAt = epoch
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 100, 0.5], [170, 120, 0.5]])
        var drawing = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [stroke])
        let original = try actions.writeLeaf(source, page: "page", baseline: [], drawing: drawing)
        let first = try XCTUnwrap(actions.writingPieces(place: source.uid).first)
        first.createdAt = epoch.addingTimeInterval(1)
        // Save-as-a-New-Note copies have their own IDs plus the original ancestry/body.
        let copied = WritingElement.make(stroke, kind: "stroke")
        let copyPiece = WritingPiece(placeKind: "leaf", placeUID: copy.uid, anchor: copy.anchor, space: "drawing-1000",
            elements: [copied], noteUID: copyNote.uid, replaces: [copied.id: original.map(\.id)],
            sourceRecordUID: "leaf-revision/copy", createdAt: epoch.addingTimeInterval(1), device: "test")
        copyPiece.pageUID = "page"; copyPiece.pageGeometryJSON = WritingLeaves.Geometry(drawing).json
        container.mainContext.insert(copyPiece)
        let provenance = "leaf-revision/legacy-drop"
        let drop = WritingChange(placeUID: source.uid, action: "remove", elementIDs: original.map(\.id),
            sourceRecordUID: provenance, createdAt: epoch.addingTimeInterval(2), device: "legacy save")
        container.mainContext.insert(drop); try container.mainContext.save()
        XCTAssertTrue(actions.leafElements(source).isEmpty)
        XCTAssertEqual(actions.leafElements(copy), [copied], "a legacy drop is not a cross-note user erase")
        let copyChanges = actions.writingChanges(place: copy.uid).map(\.uid)
        let group = try XCTUnwrap(actions.bringBackPlace(source.uid, moment: moment(first)))
        XCTAssertEqual(actions.leafElements(source), original)
        let event = try XCTUnwrap(actions.fetch(HistoryEvent.self).first { $0.kind == "history-bring-back" && $0.itemUID == group })
        var receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(event.detail.utf8)) as? [String: Any])
        let changes = try XCTUnwrap(receipt["changes"] as? [[String: Any]])
        XCTAssertEqual(changes.first?["sourceRecord"] as? String, provenance)
        XCTAssertEqual(changes.first?["hide"] as? [String], original.map(\.id))
        if oldReceipt {
            receipt["changes"] = changes.map { change in var old = change; old.removeValue(forKey: "sourceRecord"); return old }
            event.detail = String(decoding: try JSONSerialization.data(withJSONObject: receipt), as: UTF8.self)
        }
        drawing.strokes = DrawingFormat.shifted(drawing.strokes, dx: 320, dy: 100)
        let moved = try actions.writeLeaf(source, page: "page", baseline: original, drawing: drawing,
            replaces: [WritingElement.make(drawing.strokes[0], kind: "stroke").body: original.map(\.id)])
        XCTAssertEqual(actions.leafElements(source), moved)
        let movedBounds = CGRect(x: 416, y: 196, width: 78, height: 28)
        XCTAssertEqual(WritingLeaves.bounds(try XCTUnwrap(actions.leafPages(source).first?.1)), movedBounds)

        // Old receipts must recover provenance from the immutable removal even after import.
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(StudyExport.data(container.mainContext), context: restored.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let target = oldReceipt ? StudyActions(context: restored.mainContext) : actions
        let targetSource = try XCTUnwrap(target.leaf(source.uid)), targetCopy = try XCTUnwrap(target.leaf(copy.uid))
        try target.undoPlaceBringBack(group)
        XCTAssertEqual(target.leafElements(targetSource), moved)
        XCTAssertTrue(Set(target.leafElements(targetSource).map(\.id)).isDisjoint(with: original.map(\.id)))
        let page = try XCTUnwrap(target.leafPages(targetSource).first?.1)
        XCTAssertEqual(WritingLeaves.bounds(page), movedBounds)
        XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.height, 700); XCTAssertEqual(page.paper, "grid")
        XCTAssertEqual(page.strokes.first?.size, 8)
        let hide = try XCTUnwrap(target.writingChanges(place: source.uid).first { $0.action == "history-remove" })
        XCTAssertEqual(hide.elementIDs, original.map(\.id)); XCTAssertNil(hide.byPieceUID)
        XCTAssertEqual(hide.sourceRecordUID, provenance); XCTAssertFalse(WritingRule.change(hide).carries)
        XCTAssertEqual(target.writingChanges(place: copy.uid).map(\.uid), copyChanges)
        XCTAssertEqual(target.leafElements(targetCopy), [copied])
        XCTAssertEqual(WritingLeaves.bounds(try XCTUnwrap(target.leafPages(targetCopy).first?.1)), CGRect(x: 96, y: 96, width: 78, height: 28))
        XCTAssertEqual(History.placeState(target.historySnapshot(), place: source.uid, at: .distantFuture), moved)
        XCTAssertEqual(History.placeState(target.historySnapshot(), place: copy.uid, at: .distantFuture), [copied])
        var withoutMoveRemoval = target.historySnapshot()
        withoutMoveRemoval.changes.removeAll { $0.place == source.uid && $0.row.byPiece != nil }
        XCTAssertEqual(History.placeState(withoutMoveRemoval, place: source.uid, at: .distantFuture), moved,
                       "the selective compensation itself hides the old root, even without the lasso's removal")

        let again = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let roundTrip = try WebImport.run(StudyExport.data(target.context), context: again.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(roundTrip.problems.isEmpty, "\(roundTrip.problems)")
        let back = StudyActions(context: again.mainContext)
        XCTAssertEqual(back.writingChanges(place: source.uid).first { $0.uid == hide.uid }?.sourceRecordUID, provenance)
        XCTAssertEqual(back.leafElements(try XCTUnwrap(back.leaf(source.uid))), moved)
        XCTAssertEqual(back.leafElements(try XCTUnwrap(back.leaf(copy.uid))), [copied])
        XCTAssertEqual(WritingLeaves.bounds(try XCTUnwrap(back.leafPages(try XCTUnwrap(back.leaf(source.uid))).first?.1)), movedBounds)
    }

    func testUndoRehidesKnownErasedDescendantsButKeepsTheirLaterReplacement() throws {
        let room = try room(), root = try add("root", to: room, at: 1, x: 20)
        let old = try add("old-move", to: room, at: 2, x: 220, replaces: ["old-move": ["root"]])
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["root"], byPiece: old.uid,
            createdAt: epoch.addingTimeInterval(2), device: "old move"))
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["root"],
            createdAt: epoch.addingTimeInterval(3), device: "eraser"))
        try container.mainContext.save()
        XCTAssertTrue(ids(room).isEmpty)
        let group = try XCTUnwrap(actions.bringBackPlace(room.uid, moment: moment(old)))
        XCTAssertEqual(ids(room), ["old-move"])
        let moved = try add("new-move", to: room, at: 4, x: 620, replaces: ["new-move": ["old-move"]])
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["old-move"], byPiece: moved.uid, device: "lasso"))
        try container.mainContext.save()
        let before = countRows(), bounds = PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room)))
        StudyActions.failSaves = true
        XCTAssertThrowsError(try actions.undoPlaceBringBack(group))
        StudyActions.failSaves = false
        XCTAssertEqual(countRows(), before); XCTAssertEqual(ids(room), ["new-move"])
        XCTAssertFalse(container.mainContext.hasChanges)
        try actions.undoPlaceBringBack(group)
        XCTAssertEqual(ids(room), ["new-move"])
        XCTAssertEqual(PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room))), bounds)
        let compensation = actions.writingChanges(place: room.uid).filter { $0.action == "history-remove" }
        XCTAssertTrue(compensation.contains { Set($0.elementIDs).isSuperset(of: ["root", "old-move"]) })
        XCTAssertEqual(root.elementList.first?.id, "root")
    }

    func testLegacyErasureReceiptRefusesBeforeWritesAndCannotHideALateMove() throws {
        let room = try room(), first = try add("legacy-x", to: room, at: 1, x: 20)
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["legacy-x"], device: "eraser"))
        try container.mainContext.save()
        let group = try XCTUnwrap(actions.bringBackPlace(room.uid, moment: moment(first)))
        let event = try XCTUnwrap(actions.fetch(HistoryEvent.self).first { $0.kind == "history-bring-back" && $0.itemUID == group })
        var receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(event.detail.utf8)) as? [String: Any])
        receipt["changes"] = try XCTUnwrap(receipt["changes"] as? [[String: Any]]).map { change in
            var old = change; old.removeValue(forKey: "hide"); return old
        }
        event.detail = String(decoding: try JSONSerialization.data(withJSONObject: receipt), as: UTF8.self)
        try container.mainContext.save()
        let before = countRows()
        XCTAssertThrowsError(try actions.undoPlaceBringBack(group)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Earlier Versions"))
        }
        XCTAssertEqual(countRows(), before); XCTAssertFalse(container.mainContext.hasChanges)
        let moved = try add("legacy-moved", to: room, at: 3, x: 720, replaces: ["legacy-moved": ["legacy-x"]])
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["legacy-x"], byPiece: moved.uid, device: "offline lasso"))
        try container.mainContext.save()
        XCTAssertEqual(ids(room), ["legacy-moved"])
        let after = countRows()
        XCTAssertThrowsError(try actions.undoPlaceBringBack(group))
        XCTAssertEqual(countRows(), after); XCTAssertEqual(ids(room), ["legacy-moved"])
    }

    func testScopedUndoSurvivesArchiveAndKeepsReplacementDeliveredAfterUndo() throws {
        let room = try room(), first = try add("archived-x", to: room, at: 1, x: 20)
        container.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["archived-x"], device: "eraser"))
        try container.mainContext.save()
        let group = try XCTUnwrap(actions.bringBackPlace(room.uid, moment: moment(first)))
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        let restored = StudyActions(context: fresh.mainContext)
        try restored.undoPlaceBringBack(group)
        XCTAssertTrue(restored.shownElements(place: room.uid).isEmpty)
        let stroke = StrokeOpsTests.line(820, 180), element = WritingElement.make(stroke, kind: "stroke", id: "after-undo")
        let late = WritingPiece(placeKind: "room", placeUID: room.uid, anchor: try anchor(), space: "page-ref18",
            elements: [element], replaces: [element.id: ["archived-x"]], createdAt: epoch.addingTimeInterval(1.5), device: "offline iPad")
        fresh.mainContext.insert(late)
        fresh.mainContext.insert(WritingChange(placeUID: room.uid, action: "remove", elementIDs: ["archived-x"], byPiece: late.uid, device: "offline lasso"))
        try fresh.mainContext.save()
        let shown = restored.shownElements(place: room.uid)
        XCTAssertEqual(shown.map(\.id), [element.id])
        XCTAssertEqual(PageWritings.bounds(shown.compactMap { $0.value(DrawingData.Stroke.self) }), PageWritings.bounds(PageWritings.asKept([stroke])))
    }

    func testHeldPlaceRefusesWithoutWrites() throws {
        let room = try room()
        room.drawing = try DrawingFormat.encode(.init(height: 300, paper: "plain", strokes: [StrokeOpsTests.line(20, 50)]))
        try container.mainContext.save()
        let before = countRows()
        XCTAssertThrowsError(try actions.bringBackPlace(room.uid, moment: .init(id: "old", at: epoch, label: "Held")))
        XCTAssertEqual(countRows(), before)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testFailedSaveLeavesNoPartialGroup() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        _ = try add("b", to: room, at: 2, x: 120)
        try container.mainContext.save()
        let before = countRows()
        StudyActions.failSaves = true
        do { _ = try actions.bringBackPlace(room.uid, moment: moment(first)); XCTFail("the test save must fail") }
        catch is StudyActions.SaveFailed { }
        catch { XCTFail("expected to reach the single group save, got \(error)") }
        StudyActions.failSaves = false
        XCTAssertEqual(countRows(), before)
        XCTAssertEqual(ids(room), ["a", "b"])
        XCTAssertFalse(container.mainContext.hasChanges)
        guard let group = takeBack(room, moment(first)) else { return }
        let staged = countRows()
        StudyActions.failSaves = true
        XCTAssertThrowsError(try actions.undoPlaceBringBack(group))
        StudyActions.failSaves = false
        XCTAssertEqual(countRows(), staged)
        XCTAssertEqual(ids(room), ["a"])
        try actions.undoPlaceBringBack(group)
        XCTAssertEqual(ids(room), ["a", "b"])
    }

    func testHistoryRemoveAndGroupUndoSurviveArchiveRoundTrip() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        _ = try add("b", to: room, at: 2, x: 120)
        try container.mainContext.save()
        guard let group = takeBack(room, moment(first)) else { return }
        let hiding = try XCTUnwrap(actions.writingChanges(place: room.uid).first { $0.action == "history-remove" })
        let bytes = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(bytes, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let back = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(Set(back.shownElements(place: room.uid).map(\.id)), ["a"])
        XCTAssertEqual(back.writingChanges(place: room.uid).first { $0.uid == hiding.uid }?.action, "history-remove")
        try back.undoPlaceBringBack(group)
        XCTAssertEqual(Set(back.shownElements(place: room.uid).map(\.id)), ["a", "b"])
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let again = try WebImport.run(StudyExport.data(fresh.mainContext), context: second.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(again.problems.isEmpty, "\(again.problems)")
        XCTAssertEqual(Set(StudyActions(context: second.mainContext).shownElements(place: room.uid).map(\.id)), ["a", "b"])
    }

    func testRestoresSelectiveBlockerAndUndoKeepsItsKind() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        let hidden = WritingChange(placeUID: room.uid, action: "history-remove", elementIDs: ["a"],
            createdAt: epoch.addingTimeInterval(2), device: "other")
        container.mainContext.insert(hidden); try container.mainContext.save()
        guard let group = takeBack(room, moment(first)) else { return }
        XCTAssertEqual(ids(room), ["a"])
        XCTAssertTrue(actions.writingChanges(place: room.uid).contains { $0.isRestore && $0.undoesUID == hidden.uid })
        try actions.undoPlaceBringBack(group)
        XCTAssertTrue(ids(room).isEmpty)
        XCTAssertEqual(actions.writingChanges(place: room.uid).filter { $0.action == "history-remove" }.count, 2)
        XCTAssertFalse(actions.writingChanges(place: room.uid).contains { $0.action == "remove" })
    }

    func testAncestorMoveAndSelectiveRemovalAreNotRestoredAsBlockers() throws {
        let room = try room()
        _ = try add("a", to: room, at: 1, x: 20)
        let moved = try add("moved", to: room, at: 2, x: 320, replaces: ["moved": ["a"]])
        let move = WritingChange(uid: "move", placeUID: room.uid, action: "remove", elementIDs: ["a"], byPiece: moved.uid,
            createdAt: epoch.addingTimeInterval(2.1), device: "other")
        let selective = WritingChange(uid: "selective", placeUID: room.uid, action: "history-remove", elementIDs: ["a"],
            createdAt: epoch.addingTimeInterval(3), device: "other")
        let erase = WritingChange(uid: "erase", placeUID: room.uid, action: "remove", elementIDs: ["a"],
            createdAt: epoch.addingTimeInterval(4), device: "other")
        for row in [move, selective, erase] { container.mainContext.insert(row) }
        try container.mainContext.save()
        guard let group = takeBack(room, .init(id: selective.uid, at: selective.createdAt, label: "Earlier")) else { return }
        XCTAssertEqual(ids(room), ["moved"])
        XCTAssertEqual(Set(actions.writingChanges(place: room.uid).filter(\.isRestore).compactMap(\.undoesUID)), [erase.uid])
        try actions.undoPlaceBringBack(group)
        XCTAssertTrue(ids(room).isEmpty)
    }

    func testPlaceOpDryRunRetryAndFailedSaveAreAtomic() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        _ = try add("b", to: room, at: 2, x: 120)
        try container.mainContext.save()
        let op: [String: Any] = ["id": "place-group", "model": "tests", "request": "Synthetic earlier room",
            "ops": [["op": "bringBack", "writing": room.uid, "moment": first.uid]]]
        let before = countRows()
        let dry = ClaudeOps.run(op.merging(["dryRun": true]) { _, b in b }, name: "place-group", model: model)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)"); XCTAssertEqual(countRows(), before)
        StudyActions.failSaves = true
        let failed = ClaudeOps.run(op, name: "place-group", model: model)
        StudyActions.failSaves = false
        XCTAssertFalse(failed.problems.isEmpty)
        XCTAssertEqual(Array(countRows().prefix(2)), Array(before.prefix(2)))
        XCTAssertEqual(ids(room), ["a", "b"])
        // The generic ops runner retains its request audit even if a step fails. The failed
        // Bring Back must retain neither writing mutations nor a group/success receipt.
        XCTAssertTrue(actions.fetch(HistoryEvent.self).allSatisfy { $0.kind == "claude-ops" })
        let done = ClaudeOps.run(op, name: "place-group", model: model)
        XCTAssertTrue(done.problems.isEmpty, "\(done.problems)"); XCTAssertEqual(ids(room), ["a"])
        let after = countRows()
        let retry = ClaudeOps.run(op, name: "place-group", model: model)
        XCTAssertTrue(retry.problems.isEmpty, "\(retry.problems)"); XCTAssertEqual(countRows(), after)
        let alias: [String: Any] = ["id": "place-alias", "model": "tests", "request": "Synthetic newest removed writing",
            "ops": [["op": "pageWriting", "writing": room.uid, "earlier": true]]]
        let restored = ClaudeOps.run(alias, name: "place-alias", model: model)
        XCTAssertTrue(restored.problems.isEmpty, "\(restored.problems)"); XCTAssertEqual(ids(room), ["a", "b"])
    }

    func testMissingExternalPieceRefusesWithoutRemovingPresentWriting() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-n7-missing-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); DrawingFiles.forget() }
        let url = folder.appending(path: "Study.store")
        var uid = "", missingID = ""
        let at = epoch.addingTimeInterval(1)
        do {
            let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let room = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .room, height: 12)
            room.keep = true; room.createdAt = epoch; uid = room.uid
            store.mainContext.insert(room)
            let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: (0..<20_000).map { [Double($0) * 2.3, Double($0) * 9.7, 0.5] })
            let large = WritingPiece(placeKind: "room", placeUID: uid, anchor: try anchor(), space: "page-ref18",
                elements: [WritingElement.make(stroke, kind: "stroke", id: "missing")], createdAt: at, device: "other")
            missingID = large.uid; store.mainContext.insert(large)
            store.mainContext.insert(WritingPiece(placeKind: "room", placeUID: uid, anchor: try anchor(), space: "page-ref18",
                elements: [WritingElement.make(StrokeOpsTests.line(120, 50), kind: "stroke", id: "present")],
                createdAt: epoch.addingTimeInterval(2), device: "other"))
            try store.mainContext.save()
        }
        let external = folder.appending(path: ".Study_SUPPORT/_EXTERNAL_DATA", directoryHint: .isDirectory)
        let files = try FileManager.default.contentsOfDirectory(atPath: external.path)
        XCTAssertFalse(files.isEmpty)
        for name in files { try FileManager.default.removeItem(at: external.appending(path: name)) }
        DrawingFiles.forget()
        let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let study = StudyActions(context: store.mainContext)
        XCTAssertTrue(DrawingFiles.missingPieces(in: store.mainContext).contains(missingID))
        let moment = History.Moment(id: missingID, at: at, label: "Earlier")
        XCTAssertTrue(study.placeBringBackPlan(uid, moment: moment).0.refusal?.contains("arrived") == true)
        XCTAssertThrowsError(try study.bringBackPlace(uid, moment: moment))
        XCTAssertTrue(study.writingChanges(place: uid).isEmpty)
        XCTAssertEqual(Set(study.shownElements(place: uid).map(\.id)), ["present"])
        XCTAssertFalse(store.mainContext.hasChanges)
    }

    func testHighlightBringBackSettlesAllCurrentHeads() throws {
        let mark = try actions.highlight(anchor(), color: "gold")
        let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.remove(mark)
        _ = try actions.bringBackHighlight(mark.uid, version: first.uid)
        XCTAssertEqual(MarkVersions.heads(actions.markVersions(of: mark.uid)).count, 1)
        try actions.reconcileMarks()
        XCTAssertNil(mark.removedAt)
    }

    func testRestoreHighlightAliasRecoversOrphanWithoutInventingMeaning() throws {
        let mark = Mark(anchor: try anchor(), color: "gold")
        var snapshot = MarkSnapshot(mark); snapshot.meaningKnown = false
        let version = MarkVersion(markUID: mark.uid, baseUID: nil, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false, device: "older build")
        container.mainContext.insert(version); try container.mainContext.save()
        let op: [String: Any] = ["id": "orphan", "model": "tests", "request": "Recover a synthetic deleted highlight", "ops": [["op": "restoreHighlight", "highlight": mark.uid]]]
        let dry = ClaudeOps.run(op.merging(["dryRun": true]) { _, b in b }, name: "orphan", model: model)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertNil(actions.markRow(mark.uid))
        let result = ClaudeOps.run(op, name: "orphan", model: model)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        guard let restored = actions.markRow(mark.uid) else { return XCTFail("the incoming orphan recovery must remain callable through its alias") }
        XCTAssertNil(restored.removedAt)
        let head = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        XCTAssertFalse(try XCTUnwrap(MarkVersions.snapshot(head.snapshot)).meaningKnown)
        let undo = try XCTUnwrap(actions.latestHighlightAction())
        try actions.undo(undo)
        XCTAssertNotNil(restored.removedAt, "Undo keeps the recovered row as a tombstone")
    }
    func testNoteBringBackFailedSaveRollsBackRevisionAndLog() throws {
        let note = try actions.newNote(anchor(), body: "first")
        let first = try XCTUnwrap(actions.current(note))
        _ = try actions.edit(note, from: first, body: "second")
        let head = try XCTUnwrap(actions.current(note)).uid
        let revisions = actions.revisions(of: note.uid).count, events = actions.fetch(HistoryEvent.self).count
        StudyActions.failSaves = true
        XCTAssertThrowsError(try actions.bringBackNote(note.uid, version: first.uid))
        StudyActions.failSaves = false
        XCTAssertEqual(actions.current(note)?.uid, head)
        XCTAssertEqual(actions.revisions(of: note.uid).count, revisions)
        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, events)
        XCTAssertFalse(container.mainContext.hasChanges)
        try container.mainContext.save()
        XCTAssertEqual(actions.body(note), "second", "a later save must not keep the failed restoration")
    }

    func testUndoBringBackUsesChronologicalOrderAcrossAllThreeKinds() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        _ = try add("b", to: room, at: 2, x: 120)
        let note = try actions.newNote(anchor(), body: "first")
        let old = try XCTUnwrap(actions.current(note))
        _ = try actions.edit(note, from: old, body: "second")
        let mark = try actions.highlight(anchor(), color: "gold")
        let gold = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.changeMark(mark) { $0.color = "blue" }; try container.mainContext.save()
        XCTAssertTrue(model.performBringBack(.init(kind: "place", item: room.uid), version: first.uid))
        XCTAssertTrue(model.performBringBack(.init(kind: "note", item: note.uid), version: old.uid))
        XCTAssertTrue(model.performBringBack(.init(kind: "highlight", item: mark.uid), version: gold.uid))
        XCTAssertEqual(mark.color, "gold"); XCTAssertEqual(actions.body(note), "first"); XCTAssertEqual(ids(room), ["a"])
        model.undoHistoryBringBack()
        XCTAssertEqual(mark.color, "blue"); XCTAssertEqual(actions.body(note), "first"); XCTAssertEqual(ids(room), ["a"])
        model.undoHistoryBringBack()
        XCTAssertEqual(actions.body(note), "second"); XCTAssertEqual(ids(room), ["a"])
        model.undoHistoryBringBack()
        XCTAssertEqual(ids(room), ["a", "b"])
    }

    func testNoteBringBackUndoRefusesLaterEdits() throws {
        let note = try actions.newNote(anchor(), body: "first"), first = try XCTUnwrap(actions.current(note))
        _ = try actions.edit(note, from: first, body: "second")
        XCTAssertTrue(model.performBringBack(.init(kind: "note", item: note.uid), version: first.uid))
        _ = try actions.edit(note, from: XCTUnwrap(actions.current(note)), body: "later edit")
        let count = actions.revisions(of: note.uid).count
        model.undoHistoryBringBack()
        XCTAssertEqual(actions.body(note), "later edit")
        XCTAssertEqual(actions.revisions(of: note.uid).count, count)
        XCTAssertNotNil(model.problem)
    }

    func testRemovedPlaceBringBackRefusesWithoutWrites() throws {
        let room = try room(), first = try add("a", to: room, at: 1, x: 20)
        room.removedAt = .now; try container.mainContext.save()
        let before = countRows()
        let refusal = actions.placeBringBackPlan(room.uid, moment: moment(first)).0.refusal
        XCTAssertTrue(refusal?.contains("Restore") == true, "must explain that the place itself is removed")
        XCTAssertThrowsError(try actions.bringBackPlace(room.uid, moment: moment(first)))
        XCTAssertEqual(countRows(), before); XCTAssertNotNil(room.removedAt)
    }

    func testHighlightUndoUsesExactActionDespiteFutureDatedUnrelatedAction() throws {
        let mark = try actions.highlight(anchor(), color: "gold")
        let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.changeMark(mark) { $0.color = "blue" }; try container.mainContext.save()
        let other = try actions.highlight(anchor(1), color: "green")
        let futureID = actions.record(before: [MarkSnapshot(other)], after: [MarkSnapshot(other)])
        let future = try XCTUnwrap(actions.fetch(HighlightAction.self).first { $0.uid == futureID })
        future.createdAt = Date.now.addingTimeInterval(1_000_000); try container.mainContext.save()
        XCTAssertTrue(model.performBringBack(.init(kind: "highlight", item: mark.uid), version: first.uid))
        model.undoHistoryBringBack()
        XCTAssertEqual(mark.color, "blue"); XCTAssertEqual(other.color, "green"); XCTAssertNil(future.undoneAt)
    }

    func testHighlightUndoAttachmentChangesRollBackWithFailedSave() throws {
        let note = try actions.newNote(anchor(1), body: "shared note")
        let mark = try actions.highlight(anchor(), color: "gold", noteUID: note.uid)
        _ = try actions.joinNote(note.uid, at: mark.anchor)
        let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.remove(mark)
        XCTAssertTrue(model.performBringBack(.init(kind: "highlight", item: mark.uid), version: first.uid))
        let attachment = try XCTUnwrap(actions.fetch(NoteAttachment.self).first { $0.noteUID == note.uid })
        try actions.restoreAttachment(attachment)
        let before = countRows(), versions = actions.markVersions(of: mark.uid).count, state = attachment.stateVersion
        let stack = model.historyUndo
        StudyActions.failSaves = true
        model.undoHistoryBringBack()
        StudyActions.failSaves = false
        XCTAssertNil(mark.removedAt); XCTAssertNil(attachment.deletedAt); XCTAssertEqual(attachment.stateVersion, state)
        XCTAssertEqual(countRows(), before); XCTAssertEqual(actions.markVersions(of: mark.uid).count, versions)
        XCTAssertEqual(model.historyUndo, stack); XCTAssertFalse(container.mainContext.hasChanges)
        model.undoHistoryBringBack()
        XCTAssertNotNil(mark.removedAt); XCTAssertNotNil(attachment.deletedAt); XCTAssertTrue(model.historyUndo.isEmpty)
    }

    func testHighlightUndoRefusesVersionFirstRemoteChangeInBothHistoryModes() throws {
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = .now; model.editing = nil
            let mark = try actions.highlight(anchor(), color: "gold")
            let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            try actions.changeMark(mark) { $0.color = "blue" }; try container.mainContext.save()
            XCTAssertTrue(model.performBringBack(.init(kind: "highlight", item: mark.uid), version: first.uid))
            let broughtBack = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            var snapshot = MarkSnapshot(mark); snapshot.color = "green"
            let remote = MarkVersion(markUID: mark.uid, baseUID: broughtBack.uid, merges: [], snapshot: MarkVersions.canonical(snapshot),
                removed: false, createdAt: .now.addingTimeInterval(100), device: "remote")
            container.mainContext.insert(remote); try container.mainContext.save()
            let count = actions.markVersions(of: mark.uid).count, stack = model.historyUndo
            model.historyMode = mode
            model.undoHistoryBringBack()
            XCTAssertEqual(MarkVersions.heads(actions.markVersions(of: mark.uid)).map(\.uid), [remote.uid])
            XCTAssertEqual(actions.markVersions(of: mark.uid).count, count, "Undo may not supersede an imported head")
            XCTAssertEqual(model.historyUndo, stack); XCTAssertNotNil(model.problem)
            XCTAssertEqual(mark.color, "green", "Undo checks the reconciled identity, not its stale row")
        }
    }

    func testTwoSameNoteBringBacksUndoTwice() throws {
        let note = try actions.newNote(anchor(), body: "first"), first = try XCTUnwrap(actions.current(note))
        let second = try actions.edit(note, from: first, body: "second")
        XCTAssertTrue(model.performBringBack(.init(kind: "note", item: note.uid), version: first.uid))
        XCTAssertTrue(model.performBringBack(.init(kind: "note", item: note.uid), version: second.uid))
        model.undoHistoryBringBack(); XCTAssertEqual(actions.body(note), "first")
        model.undoHistoryBringBack(); XCTAssertEqual(actions.body(note), "second")
        XCTAssertTrue(model.historyUndo.isEmpty)
        XCTAssertEqual(actions.revisions(of: note.uid).count, 6, "both Undos append revisions")
    }

    func testRepeatedNoteUndoStillRefusesInterveningSyncedHead() throws {
        let note = try actions.newNote(anchor(), body: "first"), first = try XCTUnwrap(actions.current(note))
        let second = try actions.edit(note, from: first, body: "second")
        XCTAssertTrue(model.performBringBack(.init(kind: "note", item: note.uid), version: first.uid))
        let olderBringBack = try XCTUnwrap(actions.current(note))
        XCTAssertTrue(model.performBringBack(.init(kind: "note", item: note.uid), version: second.uid))
        model.undoHistoryBringBack()
        let afterUndo = try XCTUnwrap(actions.current(note))
        let remote = NoteRevision(noteUID: note.uid, parentUID: olderBringBack.uid, body: "remote words", device: "remote")
        container.mainContext.insert(remote); try container.mainContext.save()
        let count = actions.revisions(of: note.uid).count, stack = model.historyUndo
        model.undoHistoryBringBack()
        XCTAssertEqual(Set(actions.heads(of: note.uid).map(\.uid)), [afterUndo.uid, remote.uid])
        XCTAssertEqual(actions.revisions(of: note.uid).count, count)
        XCTAssertEqual(model.historyUndo, stack); XCTAssertNotNil(model.problem)
    }

    func testHighlightUndoRefusesNonwinningConcurrentVersionHead() throws {
        let mark = try actions.highlight(anchor(), color: "gold")
        let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        try actions.changeMark(mark) { $0.color = "blue" }; try container.mainContext.save()
        XCTAssertTrue(model.performBringBack(.init(kind: "highlight", item: mark.uid), version: first.uid))
        let local = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        var snapshot = MarkSnapshot(mark); snapshot.color = "green"
        let remote = MarkVersion(markUID: mark.uid, baseUID: first.uid, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false,
            createdAt: first.createdAt.addingTimeInterval(-100), device: "remote")
        container.mainContext.insert(remote); try container.mainContext.save()
        let count = actions.markVersions(of: mark.uid).count, stack = model.historyUndo
        model.undoHistoryBringBack()
        XCTAssertEqual(mark.color, "gold", "the remote branch deliberately loses the identity projection")
        XCTAssertEqual(Set(MarkVersions.heads(actions.markVersions(of: mark.uid)).map(\.uid)), [local.uid, remote.uid])
        XCTAssertEqual(actions.markVersions(of: mark.uid).count, count)
        XCTAssertEqual(model.historyUndo, stack); XCTAssertNotNil(model.problem)
    }

}
