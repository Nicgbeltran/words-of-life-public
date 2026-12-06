import AppKit
import SwiftData
import XCTest

@MainActor
final class HistoryActionsTests: N5TestCase {
    override func tearDown() { StudyActions.failSaves = false; super.tearDown() }

    func testNoteEntryPointsUseResolvedCopyAndRefuseResolvedTrash() throws {
        for (winnerLive, reversed) in [(true, false), (true, true), (false, false), (false, true)] {
            let uid = UUID().uuidString, at = Date.now.addingTimeInterval(-100)
            let stale = Note(uid: uid, anchor: try anchor(1), createdAt: at)
            stale.title = "Stale copy"; stale.stateVersion = 1; stale.stateChangedAt = at
            stale.deletedAt = winnerLive ? at : nil; stale.stateDeleted = winnerLive
            let winner = Note(uid: uid, anchor: try anchor(2), createdAt: at.addingTimeInterval(1))
            winner.title = "Resolved winner"; winner.stateVersion = 2; winner.stateChangedAt = at.addingTimeInterval(2)
            winner.deletedAt = winnerLive ? nil : at.addingTimeInterval(2); winner.stateDeleted = !winnerLive
            for row in reversed ? [winner, stale] : [stale, winner] { container.mainContext.insert(row) }
            let old = NoteRevision(noteUID: uid, parentUID: nil, body: "Earlier words", createdAt: at)
            let head = NoteRevision(noteUID: uid, parentUID: old.uid, body: "Current words", createdAt: at.addingTimeInterval(1))
            container.mainContext.insert(old); container.mainContext.insert(head); try container.mainContext.save()
            XCTAssertEqual(actions.note(uid)?.title, winner.title, "the public read already resolves schema copies")
            let before = [actions.fetch(NoteRevision.self).count, actions.fetch(HistoryEvent.self).count]
            model.problem = nil
            if winnerLive {
                XCTAssertTrue(model.performBringBack(.init(kind: "note", item: uid), version: old.uid))
                model.open(stale)
                XCTAssertEqual(model.editing?.anchor, winner.anchor)
                XCTAssertEqual(model.editing?.title, winner.title)
                let current = try XCTUnwrap(actions.current(winner))
                _ = try actions.edit(stale, from: current, body: "Edited through the resolved copy")
                XCTAssertEqual(actions.body(winner), "Edited through the resolved copy")
                let edits = actions.fetch(HistoryEvent.self).filter { $0.kind == "note-edited" && $0.itemUID == uid }
                XCTAssertTrue(edits.allSatisfy { $0.detail == winner.anchor.reference }, "the edit audit must use the resolved baseline place")
                model.trash(uid)
                let fields = actions.historySnapshot().fields.filter { $0.item == uid }
                XCTAssertTrue(fields.contains { $0.state.values["title"] == winner.title && $0.state.values["removed"] == "false" })
                XCTAssertTrue(try actions.noteRows(uid).allSatisfy { $0.deletedAt != nil })
            } else {
                XCTAssertFalse(model.performBringBack(.init(kind: "note", item: uid), version: old.uid))
                XCTAssertTrue(model.problem?.contains("Trash") == true)
                XCTAssertThrowsError(try actions.edit(stale, from: head, body: "Must refuse"))
                let editing = AppModel.Editing(noteUID: uid, anchor: stale.anchor, baseUID: head.uid, body: "Current words", original: "Current words")
                XCTAssertThrowsError(try model.checkDrawingSave(editing, replacing: nil))
                XCTAssertEqual([actions.fetch(NoteRevision.self).count, actions.fetch(HistoryEvent.self).count], before)
                XCTAssertFalse(container.mainContext.hasChanges)
            }
        }
    }

    func testMissingResolvedNoteRefusesEditWithoutOrphanRevision() throws {
        let stale = Note(uid: "not-in-this-store", anchor: try anchor())
        let before = [actions.fetch(NoteRevision.self).count, actions.fetch(HistoryEvent.self).count]
        XCTAssertThrowsError(try actions.edit(stale, from: nil, body: "These words need a real note"))
        XCTAssertEqual([actions.fetch(NoteRevision.self).count, actions.fetch(HistoryEvent.self).count], before)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testBringBackSameNoteWordsStillCreatesANewCurrentHeadRevision() throws {
        let note = try actions.newNote(anchor(), body: "same words")
        let first = try XCTUnwrap(actions.current(note))
        let restored = try actions.bringBackNote(note.uid, version: first.uid)
        XCTAssertNotEqual(restored.uid, first.uid)
        XCTAssertEqual(restored.parentUID, first.uid)
        XCTAssertEqual(actions.revisions(of: note.uid).count, 2)
    }
    func testBringBackHighlightCopiesRemovedAndOriginalMeaningProvenance() throws {
        let holy = try holy()
        let mark = try actions.highlight(anchor(), color: "gold", meaning: holy)
        let first = try XCTUnwrap(actions.markVersions(of: mark.uid).first)
        try actions.remove(mark)
        let removed = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
        let back = try actions.bringBackHighlight(mark.uid, version: first.uid)
        XCTAssertFalse(back.removed); XCTAssertNil(mark.removedAt)
        XCTAssertEqual(back.baseUID, removed.uid)
        XCTAssertEqual(back.meaningSourceUID, first.uid)
        XCTAssertEqual(actions.shownMeaning(mark)?.name, "Holy")
        let backRemoved = try actions.bringBackHighlight(mark.uid, version: removed.uid)
        XCTAssertTrue(backRemoved.removed); XCTAssertNotNil(mark.removedAt)
        XCTAssertEqual(backRemoved.baseUID, back.uid)
    }
    func testBringBackWaitsForUnresolvedMeaningInsteadOfMakingJustColour() throws {
        let mark = Mark(anchor: try anchor(), color: "gold"); container.mainContext.insert(mark)
        var snapshot = MarkSnapshot(mark); snapshot.meaningKnown = false
        let version = MarkVersion(markUID: mark.uid, baseUID: "not-here", merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false, device: "tests")
        container.mainContext.insert(version); try container.mainContext.save()
        XCTAssertThrowsError(try actions.bringBackHighlight(mark.uid, version: version.uid))
        XCTAssertEqual(actions.markVersions(of: mark.uid).count, 1)
    }
    func testPlaceBringBackRestoresByNewRowsOnlyAndUndoKeepsMoveRemoval() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 4, lineEms: 1.5)
        let stroke = StrokeOpsTests.line(40, 55)
        try actions.write(room, strokes: [stroke], height: room.height)
        let original = try XCTUnwrap(actions.shownElements(place: room.uid).first)
        let movedStroke = StrokeOpsTests.line(240, 155)
        let moved = WritingElement.make(movedStroke, kind: "stroke")
        let at = Date.now.addingTimeInterval(0.01)
        let piece = WritingPiece(placeKind: "room", placeUID: room.uid, anchor: try anchor(), space: "page-ref18", elements: [moved], replaces: [moved.id: [original.id]], createdAt: at, device: "other")
        container.mainContext.insert(piece)
        let before = History.Moment(id: piece.uid, at: at, label: "Move written")
        let removal = WritingChange(placeUID: room.uid, action: "remove", elementIDs: [original.id], byPiece: piece.uid, createdAt: at.addingTimeInterval(0.01), device: "other")
        container.mainContext.insert(removal); try container.mainContext.save()
        let pieces = Set(actions.fetch(WritingPiece.self).map(\.uid))
        let group = try XCTUnwrap(actions.bringBackPlace(room.uid, moment: before))
        XCTAssertEqual(Set(actions.shownElements(place: room.uid).map(\.id)), [original.id, moved.id])
        XCTAssertEqual(Set(actions.fetch(WritingPiece.self).map(\.uid)), pieces)
        XCTAssertNotNil(actions.fetch(WritingChange.self).first { $0.action == "restore" && $0.undoesUID == removal.uid })
        try actions.undoPlaceBringBack(group)
        XCTAssertEqual(actions.shownElements(place: room.uid).map(\.id), [moved.id])
        XCTAssertEqual(PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room))), PageWritings.bounds(PageWritings.asKept([movedStroke])))
        XCTAssertEqual(actions.fetch(WritingChange.self).filter { $0.action == "remove" && $0.byPieceUID == piece.uid }.count, 2)
    }
    func testHeldPlaceRefusesAndLaterAdditionsAreSelectivelyRemoved() throws {
        let held = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .room, height: 3)
        held.drawing = try DrawingFormat.encode(.init(height: 100, paper: "plain", strokes: [StrokeOpsTests.line(20, 30)]))
        container.mainContext.insert(held); try container.mainContext.save()
        let moment = History.Moment(id: "old", at: .distantPast, label: "Writing")
        XCTAssertNotNil(actions.placeBringBackPlan(held.uid, moment: moment).0.refusal)
        XCTAssertThrowsError(try actions.bringBackPlace(held.uid, moment: moment))
        XCTAssertTrue(actions.fetch(WritingChange.self).isEmpty)
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 4, end: 4, lines: 4, lineEms: 1.5)
        try actions.write(room, strokes: [StrokeOpsTests.line(10, 20)], height: room.height)
        let first = try XCTUnwrap(History.placeMoments(actions.historySnapshot(), place: room.uid).first)
        try actions.write(room, strokes: [StrokeOpsTests.line(10, 20), StrokeOpsTests.line(10, 70)], height: room.height)
        let before = Set(actions.shownElements(place: room.uid).map(\.id))
        let group = try XCTUnwrap(actions.bringBackPlace(room.uid, moment: first))
        XCTAssertEqual(actions.shownElements(place: room.uid).count, 1)
        XCTAssertTrue(actions.writingChanges(place: room.uid).contains { $0.action == "history-remove" })
        try actions.undoPlaceBringBack(group)
        XCTAssertEqual(Set(actions.shownElements(place: room.uid).map(\.id)), before)
        let unknown = WritingPiece(placeKind: "room", placeUID: room.uid, anchor: try anchor(), space: "future-space", elements: [], device: "newer build")
        container.mainContext.insert(unknown); try container.mainContext.save()
        XCTAssertTrue(actions.placeBringBackPlan(room.uid, moment: first).0.refusal?.contains("cannot be read") == true)
        XCTAssertThrowsError(try actions.bringBackPlace(room.uid, moment: first))
    }
    func testFieldSnapshotsWithSameMillisecondKeepCausalOrderAfterArchiveRoundTrip() throws {
        let item = "field-test"
        let at = Date(timeIntervalSince1970: 1_700_000_000)
        // Fixed IDs in reverse lexical order deliberately reproduce archive millisecond ties.
        actions.keepHistoryField(item, .init(family: "place", values: ["text": "first"]), at: at)
        let first = try XCTUnwrap(actions.fetch(HistoryEvent.self).filter { $0.itemUID == item && $0.kind == "history-field" }.max { $0.at < $1.at })
        first.at = at; first.uid = "zz-first"
        actions.keepHistoryField(item, .init(family: "place", values: ["text": "last"]), at: at.addingTimeInterval(0.0001))
        let last = try XCTUnwrap(actions.fetch(HistoryEvent.self).first { $0.itemUID == item && $0.at > at && $0.kind == "history-field" && $0.detail.contains("last") })
        last.uid = "aa-last"
        try container.mainContext.save()
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let result = try StudyRetainedContext.importRows(StudyRetainedContext.exportRows(actions.fetch(HistoryEvent.self)), context: fresh.mainContext)
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        let restored = StudyActions(context: fresh.mainContext).historySnapshot()
        XCTAssertEqual(History.fieldState(restored, item: item, at: .distantFuture)?.values["text"], "last")
    }
    func testHistoricalInkRemovedAfterCutoffAndNotesDoNotLeakFutureTitles() throws {
        let ink = try actions.addInk(on: anchor(), strokes: [.init(color: "red", width: 0.08, points: [[0, 1, 0.5], [4, 1, 0.5]])])
        let note = try actions.newNote(anchor(), body: "earlier", title: "Earlier")
        let cutoff = Date.now
        try actions.erase(ink); try actions.retitle(note, to: "Future")
        let data = actions.historySnapshot(), ref = History.Reference(book: "Example", chapter: 1)
        XCTAssertTrue(History.pageState(data, reference: ref, at: cutoff).places.contains { $0.0.id == ink.uid })
        XCTAssertFalse(History.pageState(data, reference: ref, at: .distantFuture).places.contains { $0.0.id == ink.uid })
        XCTAssertEqual(History.pageState(data, reference: ref, at: cutoff).notes.first?.0.title, "Earlier")
    }
    func testFreshDrainsPendingStrokesAtSameBoundsThenHidesEveryPersonalLayer() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 4, lineEms: 1.5)
        let stroke = StrokeOpsTests.line(31, 52)
        model.strokeOps.hold = 60
        model.strokeOps.add(.init(target: .writing(uid: room.uid), change: .add([stroke]), lineEms: 1.5))
        _ = try actions.newNote(anchor(), body: "Personal")
        let word = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 2, end: 2, startOffset: 0, endOffset: 7)
        _ = try actions.highlight(word, color: "gold", style: HighlightStyle.keyWord)
        model.showHistoryMode(.fresh)
        XCTAssertTrue(model.historyIsFresh)
        XCTAssertEqual(PageWritings.bounds(PageWritings.strokes(actions.drawnDrawing(room))), PageWritings.bounds(PageWritings.asKept([stroke])))
        XCTAssertTrue(model.notesInChapter().isEmpty); XCTAssertTrue(model.marksInChapter().isEmpty)
        XCTAssertTrue(model.chapterInk.isEmpty); XCTAssertTrue(model.pageWritingBlocks().isEmpty)
        XCTAssertFalse(model.scriptureInk.active); XCTAssertFalse(model.scriptureInk.highlighting)
        model.showHistoryMode(.now)
        XCTAssertFalse(PageWritings.strokes(actions.drawnDrawing(room)).isEmpty)
    }
    func testFailedPendingSaveKeepsCanvasAndModeNow() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 4, lineEms: 1.5)
        model.strokeOps.hold = 60
        model.strokeOps.add(.init(target: .writing(uid: room.uid), change: .add([StrokeOpsTests.line(23, 44)]), lineEms: 1.5))
        StudyActions.failSaves = true
        model.showHistoryMode(.fresh)
        XCTAssertTrue(model.historyIsNow); XCTAssertNotNil(model.problem)
        XCTAssertFalse(model.strokeOps.pending().isEmpty)
    }
    func testModesAreWindowLocalNeverKeptAndPenReturnsToNow() throws {
        model.showHistoryMode(.fresh)
        let other = AppModel(library: library, context: container.mainContext, defaults: model.defaults, keepsArchive: false)
        XCTAssertTrue(other.historyIsNow)
        model.setInking(true)
        XCTAssertTrue(model.historyIsNow); XCTAssertTrue(model.scriptureInk.active)
        model.showHistoryMode(.asOf(.distantPast))
        XCTAssertTrue(model.marksInChapter().isEmpty)
        model.makeRoom(lines: 2)
        XCTAssertTrue(model.historyIsNow)
    }
    func testDirtyNoteExitFromHistoryDoesNotReenterAutosave() throws {
        let note = try actions.newNote(anchor(), body: "Original")
        model.open(note); model.showHistoryMode(.fresh)
        var editing = try XCTUnwrap(model.editing); editing.body = "Later"; model.editing = editing
        model.save()
        XCTAssertTrue(model.historyIsNow)
        XCTAssertEqual(actions.body(note), "Later")
    }
    func testHistoricalHighlightEraseReturnsToNowAndUsesTheCurrentIdentity() throws {
        let mark = try actions.highlight(anchor(), color: "gold")
        model.selection = .init(start: 2, end: 2)
        model.showHistoryMode(.asOf(.now))
        let dated = try XCTUnwrap(model.marksInChapter().first)
        model.removeHighlight(dated)
        XCTAssertTrue(model.historyIsNow)
        XCTAssertNotNil(mark.removedAt)
    }
    func testBringBackOpsDryRunReceiptsAndAliasesAreRepeatSafe() throws {
        let note = try actions.newNote(anchor(), body: "first"), first = try XCTUnwrap(actions.current(note))
        _ = try actions.edit(note, from: first, body: "second")
        let op: [String: Any] = ["op": "bringBack", "note": note.uid, "revision": first.uid]
        func run(_ ops: [[String: Any]], id: String, dry: Bool = false) -> ClaudeOps.Report {
            ClaudeOps.run(["id": id, "model": "tests", "request": "Synthetic history test", "dryRun": dry, "ops": ops], name: id, model: model)
        }
        XCTAssertEqual(run([op], id: "receipt", dry: true).outcomes.first?.status, "would")
        XCTAssertEqual(actions.revisions(of: note.uid).count, 2)
        StudyActions.failSaves = true
        XCTAssertFalse(run([op], id: "receipt").problems.isEmpty)
        StudyActions.failSaves = false
        XCTAssertEqual(actions.revisions(of: note.uid).count, 2)
        XCTAssertFalse(actions.fetch(HistoryEvent.self).contains { $0.kind == "history-op" })
        XCTAssertTrue(run([op], id: "receipt").problems.isEmpty)
        let back = try XCTUnwrap(actions.current(note))
        _ = try actions.edit(note, from: back, body: "later edit")
        XCTAssertEqual(run([op], id: "receipt").outcomes.first?.status, "skip")
        XCTAssertEqual(actions.body(note), "later edit")
        let mark = try actions.highlight(anchor(), color: "gold"); try actions.remove(mark)
        let restored = run([["op": "restoreHighlight", "highlight": mark.uid]], id: "alias")
        XCTAssertTrue(restored.problems.isEmpty, "\(restored.problems)")
        XCTAssertEqual(restored.outcomes.first?.op, "bringBack"); XCTAssertNil(mark.removedAt)
        XCTAssertEqual(run([["op": "restoreHighlight", "highlight": mark.uid]], id: "alias").outcomes.first?.status, "skip")
        XCTAssertFalse(run([["op": "bringBack", "note": note.uid, "revision": first.uid, "bad": true]], id: "bad").problems.isEmpty)
    }
    func testHistoricalWritingKeyChangesForLateRowsAndChapter() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 40, lineEms: 1.5)
        let at = Date.now.addingTimeInterval(-100)
        room.createdAt = at
        actions.keepHistoryField(room.uid, actions.historyField(room), at: at)
        try actions.write(room, strokes: [StrokeOpsTests.line(20, 40)], height: room.height)
        let cutoff = Date.now.addingTimeInterval(10)
        model.historyMode = .asOf(cutoff)
        _ = model.pageWritingBlocks(); let first = model.pageWritingSession.cacheKey
        let element = WritingElement.make(StrokeOpsTests.line(80, 60), kind: "stroke", id: "late")
        container.mainContext.insert(WritingPiece(placeKind: "room", placeUID: room.uid, anchor: try anchor(), space: "page-ref18",
            elements: [element], createdAt: at.addingTimeInterval(1), device: "offline iPad"))
        try container.mainContext.save(); model.changed()
        let blocks = model.pageWritingBlocks()
        XCTAssertTrue(blocks.contains { PageWritings.strokes($0.drawing).count == 2 })
        XCTAssertNotEqual(model.pageWritingSession.cacheKey, first, "same cutoff must relayout after dated rows arrive")
        let updated = model.pageWritingSession.cacheKey
        model.location = .init(book: "Example", chapter: 2)
        _ = model.pageWritingBlocks()
        XCTAssertNotEqual(model.pageWritingSession.cacheKey, updated, "chapter is part of a historical writing key")
    }

    func testHistoryMutationEntryPointsWaitForNowBeforeWriting() throws {
        let note = try actions.newNote(anchor(), body: "kept")
        let attachment = try actions.attach(note, to: anchor(3))
        let before = actions.fetch(HistoryEvent.self).count
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = mode
            HistoryCanvasRegistry.gates[model.historyOwner] = { _ in } // pending canvas has not handed off
            model.trash(note.uid)
            XCTAssertNil(note.deletedAt)
            model.changeAttachment(attachment)
            XCTAssertNil(attachment.deletedAt)
            XCTAssertThrowsError(try model.actions.retitle(note, to: "should wait"))
            XCTAssertEqual(note.title, "")
            XCTAssertFalse(model.attachNote(note, to: try anchor(1)))
            XCTAssertEqual(model.historyMode, mode)
            XCTAssertEqual(actions.fetch(HistoryEvent.self).count, before)
            HistoryCanvasRegistry.gates[model.historyOwner] = nil
        }
        defer { HistoryCanvasRegistry.gates[model.historyOwner] = nil }
        model.trash(note.uid)
        XCTAssertTrue(model.historyIsNow); XCTAssertNotNil(note.deletedAt)
        model.historyMode = .fresh
        HistoryCanvasRegistry.gates[model.historyOwner] = { _ in }
        model.trash(note.uid, restore: true)
        XCTAssertNotNil(note.deletedAt)
        HistoryCanvasRegistry.gates[model.historyOwner] = nil
        model.trash(note.uid, restore: true)
        XCTAssertTrue(model.historyIsNow); XCTAssertNil(note.deletedAt)
    }

    func testCommittedLiveInkCannotOverrideHistoricalSubsetOnEitherPlacementPath() throws {
        let chapter = try XCTUnwrap(model.chapter)
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        let storage = NSTextStorage(attributedString: layout.text), manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(box); manager.ensureLayout(for: box)
        let geometry = InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
        let at = try XCTUnwrap(geometry.place(verse: 2, offset: 18))
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 560, height: 600))
        layer.geometry = { geometry }
        var mark: PlacedInk?
        layer.onEvent = { event in
            switch event {
            case let .add(uid, verse, start, _, strokes): mark = PlacedInk(id: uid, verse: verse, offset: start, strokes: strokes)
            case let .append(_, strokes): mark?.strokes += strokes
            default: break
            }
        }
        layer.update(ChapterInk(chapter: "Example 1", active: true))
        func draw(_ y: CGFloat) {
            layer.began(CGPoint(x: at.origin.x, y: at.origin.y + y))
            for x in stride(from: CGFloat(5), through: 40, by: 5) { layer.moved(CGPoint(x: at.origin.x + x, y: at.origin.y + y)) }
            layer.ended()
        }
        draw(5); draw(35)
        let both = try XCTUnwrap(mark)
        XCTAssertEqual(both.strokes.count, 2)
        layer.update(ChapterInk(chapter: "Example 1", inks: [both], active: true))
        var earlier = both; earlier.strokes = [both.strokes[0]]
        let expected = InkStrokesLayer.bounds([InkArt(stroke: earlier.strokes[0].drawn(origin: at.origin, em: at.em))])
        func shownBox() -> CGRect { layer.layer?.sublayers?.compactMap { $0 as? InkStrokesLayer }.filter { !$0.frame.isEmpty }.reduce(.null) { $0.union($1.frame) } ?? .null }
        layer.update(ChapterInk(chapter: "Example 1", readOnly: true, inks: [earlier]))
        XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1, "incremental placement must drop committed B")
        layer.relayout()
        XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1, "full relayout must drop committed B")
        withExtendedLifetime(storage) {}
    }

    func testDateModeCardWordsUseProjectedRevisionBodyAndDate() throws {
        let note = try actions.newNote(anchor(), body: "first")
        let old = try XCTUnwrap(actions.current(note))
        old.createdAt = Date.now.addingTimeInterval(-100); note.createdAt = old.createdAt
        let page = try actions.saveDrawing(.init(height: 100, paper: "plain", strokes: [StrokeOpsTests.line(20, 40)]))
        _ = try actions.edit(note, from: old, body: "second\n" + DrawingFormat.reference(page.uid))
        model.historyMode = .asOf(old.createdAt.addingTimeInterval(20))
        let words = try XCTUnwrap(model.noteCardWords(note.uid))
        XCTAssertEqual(words.body, "first"); XCTAssertEqual(words.written, old.createdAt)
        XCTAssertTrue(DrawingFormat.references(in: words.body).isEmpty)
        model.historyMode = .asOf(old.createdAt.addingTimeInterval(-1))
        XCTAssertNil(model.noteCardWords(note.uid), "missing date revisions never fall back to current words")
    }

    func testActionsGateIsPerWindowAndProtectsDirectMenuMutations() throws {
        let note = try actions.newNote(anchor(), body: "kept")
        let other = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-other-\(UUID().uuidString)")!, keepsArchive: false)
        model.historyMode = .asOf(.now)
        XCTAssertThrowsError(try model.actions.retitle(note, to: "blocked"))
        XCTAssertEqual(note.title, "")
        _ = try other.actions.retitle(note, to: "other window")
        XCTAssertEqual(note.title, "other window"); XCTAssertFalse(model.historyIsNow)
        let count = actions.meaningVersions().count
        XCTAssertThrowsError(try model.actions.saveMeaning(name: "Blocked", color: "red"))
        XCTAssertEqual(actions.meaningVersions().count, count)
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testSuccessfulWordSaveAcknowledgesLiveInkBeforeNextProjection() throws {
        let chapter = try XCTUnwrap(model.chapter)
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        let storage = NSTextStorage(attributedString: layout.text), manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(box); manager.ensureLayout(for: box)
        let geometry = InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
        let at = try XCTUnwrap(geometry.place(verse: 2, offset: 18))
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 560, height: 600))
        layer.geometry = { geometry }
        layer.onKeep = { self.model.keepInk($0) }
        layer.update(ChapterInk(chapter: "Example 1", active: true))
        func draw(_ y: CGFloat) {
            layer.began(CGPoint(x: at.origin.x, y: at.origin.y + y))
            for x in stride(from: CGFloat(5), through: 40, by: 5) { layer.moved(CGPoint(x: at.origin.x + x, y: at.origin.y + y)) }
            layer.ended()
        }
        draw(5); draw(35) // both saved, but there has been no layer update acknowledging B
        let both = try XCTUnwrap(model.chapterInk.first)
        XCTAssertEqual(both.strokes.count, 2)
        var earlier = both; earlier.strokes = [both.strokes[0]]
        let expected = InkStrokesLayer.bounds([InkArt(stroke: earlier.strokes[0].drawn(origin: at.origin, em: at.em))])
        layer.update(ChapterInk(chapter: "Example 1", inks: [earlier], active: true))
        func shownBox() -> CGRect { layer.layer?.sublayers?.compactMap { $0 as? InkStrokesLayer }.filter { !$0.frame.isEmpty }.reduce(.null) { $0.union($1.frame) } ?? .null }
        XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1)
        layer.relayout(); XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1)
        withExtendedLifetime(storage) {}
    }

    func testWordReceiptDoesNotCountReturningToNowAsASave() throws {
        model.historyMode = .asOf(.now)
        let receipt = model.keepInk(.add(uid: "invalid", verse: 999, start: 0, end: 1,
            strokes: [.init(color: "red", width: 0.1, points: [[0, 0, 0.5], [1, 1, 0.5]])]))
        XCTAssertTrue(model.historyIsNow)
        XCTAssertNil(receipt, "returning to Now increments the view generation, not a save receipt")
        XCTAssertNil(actions.ink("invalid")); XCTAssertFalse(container.mainContext.hasChanges)
    }

    func testFailedNextWordStrokeShowsOnlyProjectedInkAndKeepsCanvasUntilRetry() throws {
        let chapter = try XCTUnwrap(model.chapter)
        let layout = ChapterLayout(chapter: chapter, marks: [], notes: [], fontSize: 20, dark: false)
        let storage = NSTextStorage(attributedString: layout.text), manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(box); manager.ensureLayout(for: box)
        let geometry = InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
        let at = try XCTUnwrap(geometry.place(verse: 2, offset: 18))
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 560, height: 600))
        layer.geometry = { geometry }
        var failed: [InkStroke] = []
        layer.onKeep = { event in
            if StudyActions.failSaves, case .append(_, let strokes) = event { failed = strokes }
            return self.model.keepInk(event)
        }
        model.scriptureInk.active = true
        layer.update(model.inkOnChapter(dark: false))
        func draw(_ y: CGFloat) {
            layer.began(CGPoint(x: at.origin.x, y: at.origin.y + y))
            for x in stride(from: CGFloat(5), through: 40, by: 5) { layer.moved(CGPoint(x: at.origin.x + x, y: at.origin.y + y)) }
            layer.ended()
        }
        draw(5); draw(35)
        let both = try XCTUnwrap(model.chapterInk.first)
        let piece = try XCTUnwrap(actions.writingPieces(place: both.id).min { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) })
        _ = try actions.bringBackPlace(both.id, moment: .init(id: piece.uid, at: piece.createdAt, label: "A"))
        model.pageChanged(ink: true)
        layer.update(model.inkOnChapter(dark: false))
        StudyActions.failSaves = true; draw(20)
        XCTAssertEqual(failed.count, 1)
        let expected = InkStrokesLayer.bounds(([both.strokes[0]] + failed).map { InkArt(stroke: $0.drawn(origin: at.origin, em: at.em)) })
        func shownBox() -> CGRect { layer.layer?.sublayers?.compactMap { $0 as? InkStrokesLayer }.filter { !$0.frame.isEmpty }.reduce(.null) { $0.union($1.frame) } ?? .null }
        XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1, "immediate redraw cannot resurrect B")
        layer.relayout(); XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1)
        model.showHistoryMode(.fresh)
        XCTAssertTrue(model.historyIsNow, "a failed word save must keep its canvas")
        StudyActions.failSaves = false; draw(25)
        XCTAssertEqual(model.chapterInk.flatMap(\.strokes).count, 3, "retry keeps C with D, without B")
        layer.update(model.inkOnChapter(dark: false))
        model.showHistoryMode(.fresh); XCTAssertTrue(model.historyIsFresh)
        HistoryCanvasRegistry.gates[model.historyOwner] = nil
        withExtendedLifetime(storage) {}
    }

    func testBookCanvasAcknowledgesDelayedDrainBeforeShowingSmallerSubset() throws {
        let book = Reading.BookID(kind: .classic, id: "history-book")
        let paragraphs = [Reading.Paragraph(kind: .text, text: "Made up words for this test.")]
        let page = Reading.Page(id: .init(book: book, key: "made-up", number: 1), bookTitle: "History book", author: "", title: "Page", path: [],
            paragraphs: paragraphs, previous: nil, next: nil, credit: "", sha256: Reading.hash(paragraphs))
        let session = BookSession(book: book, page: page.id, shelf: model.shelf, linked: false)
        session.show(page); model.openBooks.append(session)
        let place = try XCTUnwrap(model.inkPlace(session))
        let layout = ChapterLayout(chapter: page.asChapter, marks: [], notes: [], fontSize: 20, dark: false)
        let storage = NSTextStorage(attributedString: layout.text), manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let box = NSTextContainer(size: CGSize(width: 500, height: CGFloat.greatestFiniteMagnitude))
        manager.addTextContainer(box); manager.ensureLayout(for: box)
        let geometry = InkGeometry(layout: layout, manager: manager, container: box, origin: CGPoint(x: 28, y: 18))
        let at = try XCTUnwrap(geometry.place(verse: 1, offset: 0))
        let layer = ScriptureInkLayer(frame: CGRect(x: 0, y: 0, width: 560, height: 600))
        layer.geometry = { geometry }; layer.onKeep = { self.model.keepInk($0, drawnOn: place) }
        model.scriptureInk.active = true
        layer.update(try XCTUnwrap(model.inkOnBook(session, dark: false)))
        func draw(_ y: CGFloat) {
            layer.began(CGPoint(x: at.origin.x, y: at.origin.y + y))
            for x in stride(from: CGFloat(5), through: 40, by: 5) { layer.moved(CGPoint(x: at.origin.x + x, y: at.origin.y + y)) }
            layer.ended()
        }
        draw(5); draw(35)
        let both = try XCTUnwrap(model.inkOnPage(page).first)
        StudyActions.failSaves = true; draw(55)
        XCTAssertEqual(model.pendingWordInk.count, 1)
        StudyActions.failSaves = false
        XCTAssertTrue(model.drainWordInk()) // save acknowledgement arrives independently of the layer
        let first = try XCTUnwrap(actions.writingPieces(place: both.id).min { ($0.createdAt, $0.uid) < ($1.createdAt, $1.uid) })
        _ = try actions.bringBackPlace(both.id, moment: .init(id: first.uid, at: first.createdAt, label: "A"))
        model.pageChanged(ink: true)
        layer.update(try XCTUnwrap(model.inkOnBook(session, dark: false)))
        let expected = InkStrokesLayer.bounds([InkArt(stroke: both.strokes[0].drawn(origin: at.origin, em: at.em))])
        func shownBox() -> CGRect { layer.layer?.sublayers?.compactMap { $0 as? InkStrokesLayer }.filter { !$0.frame.isEmpty }.reduce(.null) { $0.union($1.frame) } ?? .null }
        XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1, "saved C must not return as a pending book stroke")
        layer.relayout(); XCTAssertEqual(shownBox().maxY, expected.maxY, accuracy: 1)
        withExtendedLifetime(storage) {}
    }

    func testPendingWordInkSurvivesCanvasRemovalAndRetriesAnOlderGroup() throws {
        let a = InkStroke(color: "red", width: 0.1, points: [[0, 0, 0.5], [1, 0, 0.5]])
        let c = InkStroke(color: "red", width: 0.1, points: [[0, 2, 0.5], [1, 2, 0.5]])
        XCTAssertNotNil(model.keepInk(.add(uid: "old-group", verse: 2, start: 0, end: 7, strokes: [a])))
        StudyActions.failSaves = true
        XCTAssertNil(model.keepInk(.append(uid: "old-group", strokes: [c])))
        XCTAssertEqual(model.pendingWordInk.count, 1)
        XCTAssertEqual(actions.ink("old-group").map { actions.drawnStrokes($0) }, [a])
        model.location = .init(book: "Example", chapter: 2)
        XCTAssertEqual(model.pendingWordInk.count, 1, "the pending event belongs to the window, not the discarded canvas")
        model.location = .init(book: "Example", chapter: 1)
        StudyActions.failSaves = false
        XCTAssertNotNil(model.keepInk(.add(uid: "new-group", verse: 2, start: 0, end: 7, strokes: [a])))
        XCTAssertTrue(model.pendingWordInk.isEmpty)
        XCTAssertEqual(actions.ink("old-group").map { actions.drawnStrokes($0) }, [a, c])
        XCTAssertEqual(actions.ink("new-group").map { actions.drawnStrokes($0) }, [a])
    }

    func testPendingWordStrokeRemainsRestorableWhenSyncRemovesItsGroup() throws {
        let a = InkStroke(color: "red", width: 0.1, points: [[0, 0, 0.5], [1, 0, 0.5]])
        let c = InkStroke(color: "red", width: 0.1, points: [[0, 2, 0.5], [1, 2, 0.5]])
        XCTAssertNotNil(model.keepInk(.add(uid: "removed-group", verse: 2, start: 0, end: 7, strokes: [a])))
        StudyActions.failSaves = true
        XCTAssertNil(model.keepInk(.append(uid: "removed-group", strokes: [c])))
        StudyActions.failSaves = false
        let row = try XCTUnwrap(actions.ink("removed-group"))
        try actions.erase(row) // another device removes the group while C waits locally
        XCTAssertNotNil(model.keepInk(.add(uid: "next-group", verse: 2, start: 0, end: 7, strokes: [a])))
        XCTAssertTrue(model.pendingWordInk.isEmpty, "removed groups cannot block later saves or restore ops")
        XCTAssertNotNil(row.removedAt, "retry must keep the original lifecycle removal")
        XCTAssertEqual(actions.drawnStrokes(row), [a, c], "the pending stroke remains restorable with its group")
        XCTAssertFalse(model.chapterInk.contains { $0.id == row.uid })
        try actions.erase(row, restore: true); model.pageChanged(ink: true)
        XCTAssertEqual(model.chapterInk.first { $0.id == row.uid }?.strokes, [a, c])
    }

    func testRefusedWordSaveKeepsUnrelatedPendingNoteRevision() throws {
        let note = try actions.newNote(anchor(), body: "first")
        let pending = try actions.edit(note, from: XCTUnwrap(actions.current(note)), body: "pending words", saving: false)
        XCTAssertTrue(container.mainContext.hasChanges)
        model.pageSaveWaiting = { throw StudyActions.SaveFailed(reason: "prerequisite save failed") }
        defer { model.pageSaveWaiting = nil }
        XCTAssertNil(model.keepInk(.add(uid: "bad-word", verse: 999, start: 0, end: 1,
            strokes: [.init(color: "red", width: 0.1, points: [[0, 0, 0.5], [1, 1, 0.5]])])))
        XCTAssertTrue(container.mainContext.hasChanges)
        XCTAssertTrue(actions.revisions(of: note.uid).contains { $0.uid == pending.uid })
        StudyActions.failSaves = false
        try container.mainContext.save()
        XCTAssertEqual(actions.body(note), "pending words")
    }

    func testMaintenanceReconcilesVersionFirstImportsInBothHistoryModes() throws {
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = .now
            let mark = try actions.highlight(anchor(), color: "gold")
            let prior = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            var remote = MarkSnapshot(mark); remote.color = "blue"
            let version = MarkVersion(markUID: mark.uid, baseUID: prior.uid, merges: [], snapshot: MarkVersions.canonical(remote),
                removed: false, createdAt: .now.addingTimeInterval(100), device: "remote")
            container.mainContext.insert(version); try container.mainContext.save()
            model.historyMode = mode
            XCTAssertNoThrow(try actions.reconcileMarks())
            XCTAssertEqual(mark.color, "blue", "version-first imports reconcile even while this window reads history")
            XCTAssertEqual(model.historyMode, mode)
            let legacy = Mark(anchor: try anchor(1), color: "green")
            container.mainContext.insert(legacy); try container.mainContext.save()
            XCTAssertNoThrow(try actions.ensureFirstVersions())
            XCTAssertEqual(actions.markVersions(of: legacy.uid).count, 1)
            let writing = PageWriting(book: "Example", chapter: 1, start: 2, end: 2, place: .margin, height: 40)
            writing.drawing = try PageWritings.encoded([StrokeOpsTests.line(20, 30)])
            container.mainContext.insert(writing); try container.mainContext.save()
            XCTAssertNoThrow(try actions.syncLegacy(actions.legacy(writing)))
            XCTAssertFalse(actions.writingPieces(place: writing.uid).isEmpty)
            XCTAssertEqual(model.historyMode, mode)
        }
    }

    func testBackgroundWordAndRoomDrainsKeepAcceptedWritingWithoutLeavingHistoryMode() throws {
        let a = InkStroke(color: "red", width: 0.1, points: [[0, 0, 0.5], [1, 0, 0.5]])
        let c = InkStroke(color: "red", width: 0.1, points: [[0, 2, 0.5], [1, 2, 0.5]])
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = .now
            let room = try actions.makeRoom(book: "Example", chapter: 1, start: 2, end: 2, lines: 8, lineEms: 1.5)
            let strokeCount = PageWritings.strokes(actions.drawnDrawing(room)).count
            let op = StrokeOp(target: .writing(uid: room.uid), change: .add([StrokeOpsTests.line(20, 40)]), lineEms: 1.5)
            model.strokeOps.hold = 3600; model.strokeOps.add(op)
            let uid = UUID().uuidString
            XCTAssertNotNil(model.keepInk(.add(uid: uid, verse: 2, start: 0, end: 7, strokes: [a])))
            StudyActions.failSaves = true
            XCTAssertNil(model.keepInk(.append(uid: uid, strokes: [c])))
            StudyActions.failSaves = false
            model.historyMode = mode
            model.drainPageWriting()
            XCTAssertTrue(model.pendingWordInk.isEmpty)
            XCTAssertEqual(actions.ink(uid).map { actions.drawnStrokes($0) }, [a, c])
            XCTAssertEqual(model.strokeOps.state(of: op.id), .committed)
            XCTAssertEqual(PageWritings.strokes(actions.drawnDrawing(room)).count, strokeCount + 1)
            XCTAssertEqual(model.historyMode, mode, "draining accepted work never changes the viewing mode")
            let refused = StrokeOp(target: .writing(uid: room.uid), change: .add([StrokeOpsTests.line(20, 80)]), lineEms: 1.5)
            model.strokeOps.add(refused)
            XCTAssertNil(model.strokeOps.state(of: refused.id), "refused work is never accepted into the queue")
            XCTAssertEqual(PageWritings.strokes(actions.drawnDrawing(room)).count, strokeCount + 1)
            XCTAssertTrue(model.historyReturnToNow(), "an unaccepted op must not leave a failed queue entry blocking Now")
            model.strokeOps.hold = 0
        }
    }

    func testSyncImportMaintenanceEntryKeepsTheWindowInEachHistoryMode() throws {
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = .now
            let mark = try actions.highlight(anchor(), color: "gold")
            let first = try XCTUnwrap(MarkVersions.heads(actions.markVersions(of: mark.uid)).first)
            var snapshot = MarkSnapshot(mark); snapshot.color = "green"
            let remote = MarkVersion(markUID: mark.uid, baseUID: first.uid, merges: [], snapshot: MarkVersions.canonical(snapshot), removed: false, device: "remote")
            container.mainContext.insert(remote); try container.mainContext.save()
            model.historyMode = mode
            try model.reconcileImportedMarks()
            XCTAssertEqual(mark.color, "green"); XCTAssertEqual(model.historyMode, mode)
        }
    }

    func testChangeMarkThrowsBeforeChangingARowInHistoryModes() throws {
        let mark = try actions.highlight(anchor(), color: "gold")
        let count = actions.markVersions(of: mark.uid).count
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = mode
            XCTAssertThrowsError(try actions.changeMark(mark) { $0.color = "green" })
            XCTAssertEqual(mark.color, "gold"); XCTAssertEqual(actions.markVersions(of: mark.uid).count, count)
            XCTAssertFalse(container.mainContext.hasChanges)
        }
    }

    func testPrayerPresentationReadDoesNotUseTheHistoryMutationGate() throws {
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = mode
            XCTAssertNoThrow(try actions.prayerPresentation(at: .now, preparesDay: false))
            XCTAssertFalse(container.mainContext.hasChanges)
            XCTAssertEqual(model.historyMode, mode)
        }
    }

    func testAcceptedPrayerAutosaveFinishesInEitherHistoryMode() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-history-autosave-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = .now
            var draft = PrayerUIDraft(kind: "review", fields: ["words": "Pending review"])
            let writer = PrayerDraftAutosave(delay: 10_000_000)
            var failure: Error?
            try writer.keep(&draft, actions: actions, folder: folder, flush: false, changed: {}, failed: { failure = $0 })
            model.historyMode = mode
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertNil(failure)
            XCTAssertEqual(try PrayerSyncedDrafts.versions(actions, id: draft.id).first?.draft.fields["words"], "Pending review")
            XCTAssertEqual(model.historyMode, mode)
        }
    }

    func testUnfinishedWritingAndDwellBookkeepingDrainInEitherHistoryMode() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-history-work-\(UUID().uuidString)")
        defer { model.continuity.keepsWork = false; model.continuity.task?.cancel(); model.continuity.placeTask?.cancel(); try? FileManager.default.removeItem(at: folder) }
        model.continuity.folder = folder; model.continuity.keepsWork = true; model.continuity.keepsPlaces = true
        for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
            model.historyMode = .now
            model.editing = .init(anchor: try anchor(), body: "Unfinished words", original: "")
            model.historyMode = mode
            model.writeWork(atOnce: true)
            let uid = try XCTUnwrap(model.continuity.workUID)
            XCTAssertEqual(actions.work(uid)?.editing?.body, "Unfinished words")
            model.finishWork(); XCTAssertEqual(actions.work(uid)?.state, "done")
            model.continuity.shownSince = (model.location, Date.now.addingTimeInterval(-ReadingAcross.dwell - 1))
            model.flushPlace()
            XCTAssertTrue(actions.visits().contains { $0.book == "Example" && $0.chapter == 1 })
            XCTAssertEqual(model.historyMode, mode)
        }
    }

    func testWritableResumeEntriesCheckHistoryBeforeOpeningOrReplacingWriting() throws {
        for entry in ["draft", "sermon", "workflow", "drawing", "new-drawing", "sermon-page", "facing", "question"] {
            for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
                for held in [false, true] {
                    let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                    let window = AppModel(library: library, context: store.mainContext, defaults: UserDefaults(suiteName: "wol-history-resume-\(UUID())")!, keepsArchive: false)
                    window.location = .init(book: "Example", chapter: 1)
                    let folder = FileManager.default.temporaryDirectory.appending(path: "wol-history-resume-\(UUID())")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    window.continuity.folder = folder; window.continuity.keepsWork = true
                    defer { window.continuity.task?.cancel(); HistoryCanvasRegistry.gates[window.historyOwner] = nil; try? FileManager.default.removeItem(at: folder) }
                    let actions = window.actions
                    let note = try actions.newNote(anchor(), body: "Saved words")
                    let page = try actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [StrokeOpsTests.line(20, 40)]))
                    let run: () -> Void
                    switch entry {
                    case "draft":
                        let draft = Draft(uid: "synthetic-draft", kind: "new-note"); draft.anchor = try anchor(); draft.body = "Proposed words"
                        store.mainContext.insert(draft); try store.mainContext.save()
                        run = { window.editDraft(draft) }
                    case "sermon", "sermon-page":
                        let sermon = try actions.startSermon(title: "Synthetic sermon")
                        _ = try actions.addPage(to: sermon, body: DrawingFormat.reference(page.uid))
                        if entry == "sermon-page" { window.enterSermon(sermon.uid) }
                        run = entry == "sermon" ? { _ = window.resumeSermonCapture(sermon) } : { _ = window.addSermonPage(handwritten: true) }
                    case "workflow":
                        let workflow = try actions.startWorkflow(StudyWorkflows.builtIns[0], anchor: anchor())
                        _ = try actions.answerWorkflow(workflow, step: "observe", body: "Saved answer", library: library)
                        run = { window.writeWorkflowAnswer(workflow, stepID: "observe", handwritten: true) }
                    case "drawing": window.open(note); run = { window.editDrawing(page.uid) }
                    case "new-drawing": window.open(note); run = { window.beginDrawing() }
                    case "question":
                        let item = QuestionItem(id: "synthetic-question", kind: .ink, note: note, text: "Question", drawingUID: page.uid, place: 0, since: .now)
                        run = { window.openQuestion(item) }
                    default: window.writeInto(note.uid); run = { window.openNoteLeaf(note) }
                    }
                    let before = window.editing, sermon = window.sermonUID, events = actions.fetch(HistoryEvent.self).count
                    window.historyMode = mode
                    if held { HistoryCanvasRegistry.gates[window.historyOwner] = { _ in } }
                    run()
                    if held {
                        XCTAssertEqual(window.historyMode, mode, entry)
                        XCTAssertEqual(window.editing, before, entry); XCTAssertNil(window.drawing, entry)
                        XCTAssertEqual(window.sermonUID, sermon, entry)
                        XCTAssertEqual(actions.fetch(HistoryEvent.self).count, events, entry)
                        window.writeWork(atOnce: true)
                        XCTAssertTrue(actions.unfinishedWork().isEmpty, entry)
                        XCTAssertFalse(FileManager.default.fileExists(atPath: DrawingCheckpoint.url(in: folder).path), entry)
                    } else {
                        XCTAssertTrue(window.historyIsNow, entry)
                        XCTAssertNotNil(window.editing, entry)
                        if entry != "draft" { XCTAssertNotNil(window.drawing, entry) }
                        if entry == "sermon" || entry == "sermon-page" {
                            XCTAssertNotNil(window.drawing?.sermonUID, entry); XCTAssertNil(window.sermonScrollUID, entry)
                        }
                    }
                }
            }
        }
    }

    func testReadingDatedNotesStaysReadOnlyUntilARealTextOrTitleChange() throws {
        for field in ["text", "title"] {
            for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
                for held in [false, true] {
                    let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                    let window = AppModel(library: library, context: store.mainContext, defaults: UserDefaults(suiteName: "wol-history-typing-\(UUID())")!, keepsArchive: false)
                    window.location = .init(book: "Example", chapter: 1)
                    let folder = FileManager.default.temporaryDirectory.appending(path: "wol-history-typing-\(UUID())")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    window.continuity.folder = folder; window.continuity.keepsWork = true
                    defer { window.continuity.task?.cancel(); HistoryCanvasRegistry.gates[window.historyOwner] = nil; try? FileManager.default.removeItem(at: folder) }
                    let note = try window.actions.newNote(anchor(), body: "Saved words")
                    window.historyMode = mode
                    window.open(note)
                    let before = window.editing
                    XCTAssertEqual(window.historyMode, mode, "opening a note to read does not accept new writing")
                    window.editorText = window.editorText; window.editingTitle = window.editingTitle
                    XCTAssertEqual(window.historyMode, mode, "programmatic equal-value echoes must not leave date mode")
                    if held { HistoryCanvasRegistry.gates[window.historyOwner] = { _ in } }
                    if field == "text" { window.editorText = "New words" } else { window.editingTitle = "New title" }
                    window.writeWork(atOnce: true)
                    if held {
                        XCTAssertEqual(window.historyMode, mode)
                        XCTAssertEqual(window.editing, before)
                        XCTAssertTrue(window.actions.unfinishedWork().isEmpty)
                    } else {
                        XCTAssertTrue(window.historyIsNow)
                        if field == "text" {
                            XCTAssertEqual(try XCTUnwrap(window.actions.unfinishedWork().first?.editing).body, "New words")
                        } else {
                            XCTAssertEqual(window.editing?.titleText, "New title")
                            XCTAssertTrue(window.editing?.titleChanged == true)
                        }
                    }
                }
            }
        }
    }

    func testAcceptedNoteContentChecksHistoryBeforeChangingDraftOrSaving() throws {
        for entry in ["prompt", "passage", "quotation", "reference", "remove-drawing"] {
            for mode in [BibleHistoryMode.fresh, .asOf(.now)] {
                for held in [false, true] {
                    let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
                    let window = AppModel(library: library, context: store.mainContext, defaults: UserDefaults(suiteName: "wol-history-insert-\(UUID())")!, keepsArchive: false)
                    window.location = .init(book: "Example", chapter: 1)
                    let folder = FileManager.default.temporaryDirectory.appending(path: "wol-history-insert-\(UUID())")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    window.continuity.folder = folder; window.continuity.keepsWork = true
                    defer { window.continuity.task?.cancel(); HistoryCanvasRegistry.gates[window.historyOwner] = nil; try? FileManager.default.removeItem(at: folder) }
                    let page = try window.actions.saveDrawing(.init(height: 300, paper: "plain", strokes: [StrokeOpsTests.line(20, 40)]))
                    let body = "Saved words" + (entry == "remove-drawing" ? "\n" + DrawingFormat.reference(page.uid) : "")
                    let note = try window.actions.newNote(anchor(), body: body)
                    window.historyMode = mode; window.open(note)
                    let before = try XCTUnwrap(window.editing), revisions = window.actions.revisions(of: note.uid).count
                    let events = window.actions.fetch(HistoryEvent.self).count
                    if held { HistoryCanvasRegistry.gates[window.historyOwner] = { _ in } }
                    let passage = Daily.Passage(book: "Example", chapter: 1, start: 2, end: 2)
                    switch entry {
                    case "prompt": window.insertPrompt("New prompt")
                    case "passage": window.addPassageToNote(passage)
                    case "quotation": _ = window.addQuotation(.init(words: "Synthetic quotation", work: "Synthetic work", place: "test"))
                    case "reference": window.addReferenceOnly(passage)
                    default: window.removeDrawing(page.uid)
                    }
                    window.writeWork(atOnce: true)
                    if held {
                        XCTAssertEqual(window.historyMode, mode, entry)
                        XCTAssertEqual(window.editing, before, entry)
                        XCTAssertEqual(window.actions.revisions(of: note.uid).count, revisions, entry)
                        XCTAssertEqual(window.actions.fetch(HistoryEvent.self).count, events, entry)
                        XCTAssertTrue(window.actions.unfinishedWork().isEmpty, entry)
                        let persisted = StudyActions(context: ModelContext(store))
                        XCTAssertEqual(persisted.current(try XCTUnwrap(persisted.note(note.uid)))?.body, before.body, entry)
                        XCTAssertTrue(persisted.unfinishedWork().isEmpty, entry)
                        XCTAssertFalse(store.mainContext.hasChanges, entry)
                    } else {
                        XCTAssertTrue(window.historyIsNow, entry)
                        XCTAssertNotEqual(window.editing?.body, before.body, entry)
                    }
                }
            }
        }
    }

}
