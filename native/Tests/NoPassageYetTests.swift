import SwiftData
import XCTest

@MainActor
final class NoPassageYetTests: SchemaWaveTestCase {
    func testCommandStartsTheOrdinaryEditorWithACanonicalCaptureAnchor() throws {
        XCTAssertTrue(model.newNoteWithoutPassage())
        let editing = try XCTUnwrap(model.editing)
        XCTAssertTrue(editing.anchor.resource.hasPrefix("thought:"))
        XCTAssertEqual(editing.anchor.book, ""); XCTAssertEqual(editing.anchor.start, 1); XCTAssertEqual(editing.anchor.end, 1)
        XCTAssertEqual(editing.anchor.reference, "No passage yet")
        model.editorText = "Invented capture"; model.save()
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        XCTAssertEqual(note.resource, "thought:\(note.uid)")
    }

    func testQueuedCaptureDoesNotReplaceEditorOrInkWhenDrawingSaveFails() throws {
        let original = try model.actions.newNote(anchor(1), body: "Keep these words")
        model.newNote(on: original.anchor)
        model.editing?.noteUID = original.uid
        model.editing?.baseUID = model.actions.current(original)?.uid
        model.editorText = "Keep these words"
        model.drawing = AppModel.DrawingRequest()
        let controller = DrawingController(); model.activeDrawing = controller
        let before = model.editing?.id
        XCTAssertTrue(model.newNoteWithoutPassage(), "A drawing queues the command for finishBox")
        XCTAssertEqual(model.editing?.id, before)
        XCTAssertNotNil(model.drawing)
        try model.actions.trash(original)
        let ink = DrawingData(height: 700, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 60, 0.6]])])
        XCTAssertFalse(model.finishDrawing(ink))
        XCTAssertEqual(model.editing?.id, before)
        XCTAssertEqual(model.editorText, "Keep these words")
        XCTAssertNotNil(model.drawing)
        XCTAssertTrue(model.actions.fetch(Note.self).allSatisfy { !$0.resource.hasPrefix("thought:") })
    }

    func testSavedNoteUsesItsOwnUIDAndListsOnlyWithoutAPassage() throws {
        model.newNote(on: noPassage("capture"))
        model.editing?.body = "Patience while waiting. See Example 2:2."
        model.save()
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        XCTAssertEqual(note.resource, "thought:\(note.uid)")
        XCTAssertEqual(note.book, ""); XCTAssertEqual(note.chapter, 1)
        XCTAssertEqual(note.start, 1); XCTAssertEqual(note.end, 1)
        XCTAssertEqual(note.anchor.reference, "No passage yet")
        var filter = NoteFilter(); filter.book = "unplaced"
        XCTAssertEqual(model.allNotes(filter).map(\.uid), [note.uid])
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        for chapter in 1...8 {
            XCTAssertFalse(model.notesAt(book: "Example", chapter: chapter).contains { $0.uid == note.uid })
        }
        XCTAssertNil(Reading.BookID(resource: note.resource))
    }

    func testAttachAndLastDetachPreserveWordsResourceRevisionsAndDrawing() throws {
        let uid = "capture", note = Note(uid: uid, anchor: noPassage(uid))
        container.mainContext.insert(note)
        let drawing = try model.actions.saveDrawing(.init(width: 1000, height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        _ = try model.actions.edit(note, from: nil, body: "Patience " + DrawingFormat.reference(drawing.uid))
        let before = model.actions.fetch(NoteRevision.self).map(\.uid)
        let place = try model.actions.attach(note, to: anchor(2)); model.changed()
        var filter = NoteFilter(); filter.book = "unplaced"
        XCTAssertTrue(model.allNotes(filter).isEmpty)
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).map(\.uid), [uid])
        XCTAssertEqual(note.resource, "thought:\(uid)")
        XCTAssertEqual(model.actions.fetch(NoteRevision.self).map(\.uid), before)
        XCTAssertEqual(DrawingFormat.references(in: model.actions.body(note)), [drawing.uid])
        try model.actions.detach(place); model.changed()
        XCTAssertEqual(model.allNotes(filter).map(\.uid), [uid])
        try model.actions.restoreAttachment(place); model.changed()
        XCTAssertTrue(model.allNotes(filter).isEmpty)
        XCTAssertEqual(model.actions.fetch(NoteRevision.self).map(\.uid), before)
    }

    func testSearchAskSourcesAndDailyReviewFindWordsWithoutCallingThemBibleVerses() async throws {
        let note = Note(uid: "capture", anchor: noPassage("capture")); container.mainContext.insert(note)
        _ = try model.actions.edit(note, from: nil, body: "Patience while waiting")
        model.changed()
        var filter = NoteFilter(); filter.query = "patience"
        XCTAssertEqual(model.allNotes(filter).map(\.uid), [note.uid])
        let hits = await StudyNotesSearch(model: model, byMeaning: false).search("patience")
        XCTAssertEqual(hits.count, 1)
        XCTAssertTrue(model.actions.reviewItems().contains { $0.uid == note.uid })
        XCTAssertEqual(model.noteOrigin(note), "No passage yet")
        XCTAssertTrue(model.notesInChapter().isEmpty)
    }
}
