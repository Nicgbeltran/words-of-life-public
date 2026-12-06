import SwiftData
import XCTest

@MainActor
class NoteAttachmentTestCase: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var suite: String!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        suite = "NoteAttachmentsTests-\(UUID().uuidString)"
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: suite)!, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
    }
    override func tearDown() async throws { UserDefaults.standard.removePersistentDomain(forName: suite) }
    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }
}

@MainActor
final class NoteAttachmentsTests: NoteAttachmentTestCase {
    func testOneNoteAtTwoPlacesDetachAndRestoreNeverChangeItsWords() throws {
        let note = try model.actions.newNote(anchor(1), body: "One set of words")
        let row = try model.actions.attach(note, to: anchor(2))
        model.changed()
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 1, end: 1).map(\.uid), [note.uid])
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).map(\.uid), [note.uid])
        XCTAssertEqual(model.scriptureNotes(book: "Example", chapter: 1).map(\.uid), [note.uid])
        model.filter.query = "Example 1:2"
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        XCTAssertEqual(try model.actions.attach(note, to: anchor(2)).uid, row.uid)
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 1)
        _ = try model.actions.edit(note, from: model.actions.current(note), body: "Changed once")
        model.changed()
        XCTAssertEqual(model.lookup().words[model.notesAt(book: "Example", chapter: 1, start: 2, end: 2)[0].uid]?.body, "Changed once")
        try model.actions.detach(row); model.changed()
        XCTAssertEqual(model.allNotes().count, 0)
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 1, end: 1).count, 1)
        XCTAssertNil(note.deletedAt)
        XCTAssertEqual(model.actions.body(note), "Changed once")
        try model.actions.restoreAttachment(row); model.changed()
        XCTAssertEqual(model.allNotes().map(\.uid), [note.uid])
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).contains { $0.kind == "note-detached" })
        XCTAssertTrue(model.actions.fetch(HistoryEvent.self).contains { $0.kind == "note-attachment-restored" })
    }

    func testDedupeWithOwnAnchorMentionsAndSyncedCopies() throws {
        let note = try model.actions.newNote(anchor(1), body: "See Example 1:2")
        let row = try model.actions.attach(note, to: anchor(2))
        let copy = NoteAttachment(noteUID: note.uid, anchor: try anchor(2))
        container.mainContext.insert(copy)
        _ = try model.actions.attach(note, to: anchor(1))
        try container.mainContext.save(); model.changed()
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1).map(\.uid), [note.uid])
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).map(\.uid), [note.uid])
        XCTAssertEqual(model.attachments(of: note.uid).count, 2)
        try model.actions.detach(row); model.changed()
        XCTAssertNotNil(copy.deletedAt)
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).count, 1, "The words still name this verse")
        _ = try model.actions.edit(note, from: model.actions.current(note), body: "The reference is gone")
        model.changed()
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).count, 0)
        try model.actions.trash(note); model.changed()
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1).count, 0)
        XCTAssertThrowsError(try model.actions.restoreAttachment(row))
    }

    func testBookPagesUseTheirResourceAndRetainTheSameDrawing() throws {
        let fixture = BooksTests()
        try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let empty = FileManager.default.temporaryDirectory.appending(path: "absent-reference-\(UUID().uuidString)")
        let shelf = ReadingShelf(classic: fixture.books, vault: VaultData(folder: empty), library: OpenLibrary(folder: empty))
        let reader = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: suite)!, keepsArchive: false, shelf: shelf)
        let id = Reading.BookID(kind: .classic, id: "made-up")
        let page = try XCTUnwrap(shelf.page(Reading.PageID(book: id, key: "made-up", number: 2)))
        let target = try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, resource: id.resource)
        let drawing = try model.actions.saveDrawing(DrawingData(width: 1000, height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 3, points: [[100, 100, 0.5], [300, 120, 0.5]])]))
        let note = try model.actions.newNote(anchor(1), body: DrawingFormat.reference(drawing.uid))
        _ = try model.actions.attach(note, to: target)
        reader.changed()
        XCTAssertEqual(reader.notes(onPage: page).map { $0.note.uid }, [note.uid])
        XCTAssertEqual(reader.notes(inBook: id).map(\.uid), [note.uid])
        XCTAssertEqual(DrawingFormat.references(in: reader.actions.body(note)), [drawing.uid])
        // A commentary's numeric John-like page is never a Bible attachment.
        var commentary = try anchor(2); commentary.resource = "commentary:made-up"
        _ = try model.actions.attach(note, to: commentary); model.changed()
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).count, 0)
        XCTAssertEqual(model.notesAt(resource: commentary.resource, book: "Example", chapter: 1, start: 2, end: 2).count, 1)
    }

    func testExportVerifiedRestoreAndAdditiveImportRetainTombstones() throws {
        let note = try model.actions.newNote(anchor(1), body: "An archived note")
        let live = try model.actions.attach(note, to: anchor(2))
        let removed = try model.actions.attach(note, to: anchor(4))
        var bookPlace = try anchor(2); bookPlace.resource = "commentary:synthetic"
        let onBook = try model.actions.attach(note, to: bookPlace, label: "Synthetic commentary · Example 1")
        try model.actions.detach(removed)
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        XCTAssertEqual(report.noteAttachments, 3)
        let restored = try fresh.mainContext.fetch(FetchDescriptor<NoteAttachment>())
        XCTAssertNil(restored.first { $0.uid == live.uid }?.deletedAt)
        XCTAssertNotNil(restored.first { $0.uid == removed.uid }?.deletedAt)
        XCTAssertEqual(restored.first { $0.uid == onBook.uid }?.placeLabel, "Synthetic commentary · Example 1")
        XCTAssertEqual(restored.first { $0.uid == onBook.uid }?.resource, "commentary:synthetic")
        let freshActions = StudyActions(context: fresh.mainContext)
        try freshActions.detach(XCTUnwrap(restored.first { $0.uid == live.uid }))
        let again = try WebImport.run(data, context: fresh.mainContext, library: library)
        XCTAssertEqual(again.noteAttachments, 0)
        XCTAssertNotNil(restored.first { $0.uid == live.uid }?.deletedAt, "An old backup cannot restore an existing tombstone")
    }

    func testEveryAttachedVerseIsMarkedOnceAndReviewHasOneCard() throws {
        let note = try model.actions.newNote(anchor(1), body: "Synthetic")
        _ = try model.actions.attach(note, to: anchor(1))
        _ = try model.actions.attach(note, to: anchor(2))
        _ = try model.actions.attach(note, to: anchor(4))
        model.changed()
        XCTAssertEqual(model.mentionedVersesInChapter(), [2: 1, 4: 1])
        XCTAssertEqual(model.attachedNotes(book: "Example", chapter: 1, deduplicating: false).count, 3)
        XCTAssertEqual(model.notes(onVerse: 2).map(\.uid), [note.uid])
        XCTAssertEqual(model.actions.chapterCounts()["Example|1"]?.notes, 1)
        XCTAssertEqual(model.actions.reviewItems().filter { $0.type == "note" }.count, 1)
        XCTAssertTrue(ScriptureImport.anchored("NASB95", "Example", 1, context: container.mainContext))
    }

    func testAnAttachmentProtectsItsSourceEvenWhenRemoved() throws {
        var own = try anchor(1); own.resource = "book:synthetic"
        let note = try model.actions.newNote(own, body: "On a synthetic book")
        XCTAssertFalse(ScriptureImport.anchored("NASB95", "Example", 1, context: container.mainContext))
        let attachment = try model.actions.attach(note, to: anchor(4))
        XCTAssertTrue(ScriptureImport.anchored("NASB95", "Example", 1, context: container.mainContext))
        try model.actions.detach(attachment)
        XCTAssertTrue(ScriptureImport.anchored("NASB95", "Example", 1, context: container.mainContext))
    }

    /// A sermon's own notes aren't attached to it as well (lane old-findings): its page lists a note
    /// once, so Attach a note here saved a row nobody saw. Refused only where a row would be made.
    func testANoteAlreadyInASermonIsNotAttachedToIt() throws {
        let actions = model.actions
        let sermon = try actions.startSermon(title: "Synthetic sermon")
        let place = SermonRecord.anchor(sermon.uid)
        let page = try actions.addPage(to: sermon, body: "Written in the sermon")
        XCTAssertThrowsError(try actions.attach(page, to: place)) { error in
            XCTAssertEqual(error.localizedDescription, "This note is already in this sermon")
        }
        // A note on Scripture put in the sermon is in it too.
        let filed = try actions.newNote(anchor(1), body: "Put in the sermon")
        try actions.put(filed, in: sermon, part: "study")
        XCTAssertThrowsError(try actions.attach(filed, to: place))
        XCTAssertFalse(model.attachNote(filed, to: place), "the chooser's own call")
        XCTAssertEqual(actions.fetch(NoteAttachment.self).count, 0, "no row was made")
        XCTAssertEqual(actions.notesHeld(inSermon: sermon.uid), [page.uid, filed.uid], "what the chooser dims")

        // Taken out, it attaches as before; so does a page to another sermon.
        try actions.takeOut(filed, of: sermon)
        XCTAssertEqual(actions.notesHeld(inSermon: sermon.uid), [page.uid])
        XCTAssertEqual(actions.sermons(holding: filed).count, 0)
        let row = try actions.attach(filed, to: place)
        let other = try actions.startSermon(title: "Another sermon")
        _ = try actions.attach(page, to: SermonRecord.anchor(other.uid))
        XCTAssertEqual(actions.fetch(NoteAttachment.self).count, 2)

        // A row saved before the note was in the sermon is reused, and restored once removed.
        try actions.put(filed, in: sermon)
        XCTAssertEqual(try actions.attach(filed, to: place).uid, row.uid)
        try actions.detach(row)
        XCTAssertNotNil(row.deletedAt)
        XCTAssertEqual(try actions.attach(filed, to: place).uid, row.uid)
        XCTAssertNil(row.deletedAt)
        // So is one the old fault saved for a page of the sermon.
        let old = NoteAttachment(noteUID: page.uid, anchor: place, label: sermon.displayTitle)
        container.mainContext.insert(old)
        try container.mainContext.save()
        XCTAssertEqual(try actions.attach(page, to: place).uid, old.uid)
        XCTAssertEqual(actions.fetch(NoteAttachment.self).count, 3)
    }

    func testInvalidPlacesAndMissingParentsAreRefused() throws {
        let note = try model.actions.newNote(anchor(1), body: "Synthetic")
        var invalid = try anchor(2); invalid.end = 1
        XCTAssertThrowsError(try model.actions.attach(note, to: invalid))
        invalid = try anchor(2); invalid.resource = "unknown:place"
        XCTAssertThrowsError(try model.actions.attach(note, to: invalid))
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 0)
        var row = StudyExport.anchorRow(try anchor(2))
        row["id"] = "missing-parent"; row["note_id"] = "not-here"
        let report = try NoteAttachments.importRows([row], context: container.mainContext)
        XCTAssertEqual(report.added, 0); XCTAssertEqual(report.problems.count, 1)
    }
}
