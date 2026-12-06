import SwiftData
import XCTest

/// Review regressions use only synthetic pages and temporary/in-memory studies.
@MainActor
final class NoteAttachmentsReviewTests: NoteAttachmentTestCase {
    private func page(_ words: [String]) -> Reading.Page {
        let paragraphs = words.map { Reading.Paragraph(kind: .text, text: $0) }
        return Reading.Page(id: Reading.PageID(book: .init(kind: .vault, id: "synthetic"), key: "made-up.md", number: 1),
                            bookTitle: "Synthetic book", author: "", title: "Synthetic page", path: [],
                            paragraphs: paragraphs, previous: nil, next: nil, credit: "", sha256: Reading.hash(paragraphs))
    }

    func testDisjointWordSpansHaveIndependentIdentityAndRemoval() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let first = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 0, endOffset: 5)
        let second = try StudyActions.anchor(in: chapter, start: 2, end: 2, startOffset: 12, endOffset: 17)
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        let a = try model.actions.attach(note, to: first)
        let b = try model.actions.attach(note, to: second)
        model.changed()
        XCTAssertNotEqual(a.uid, b.uid)
        XCTAssertEqual(a.anchor, first); XCTAssertEqual(b.anchor, second)
        XCTAssertEqual(model.attachments(of: note.uid).count, 2)
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).count, 1)
        try model.actions.detach(a); model.changed()
        XCTAssertNotNil(a.deletedAt); XCTAssertNil(b.deletedAt)
        XCTAssertEqual(model.attachments(of: note.uid).map(\.anchor), [second])
        try model.actions.restoreAttachment(a); model.changed()
        XCTAssertEqual(model.attachments(of: note.uid).count, 2)
    }

    func testDisjointBookWordSpansRemainTwoLocatedPlacesAndOneListedNote() throws {
        let page = page(["alpha and more omega."])
        let first = try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, startOffset: 0, endOffset: 5, resource: page.id.book.resource)
        let second = try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, startOffset: 15, endOffset: 20, resource: page.id.book.resource)
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        let a = try model.actions.attach(note, to: first)
        let b = try model.actions.attach(note, to: second)
        model.changed()
        XCTAssertNotEqual(a.uid, b.uid)
        XCTAssertEqual(model.notePlaces(onPage: page).map { $0.anchor.quote }, ["alpha", "omega"])
        XCTAssertEqual(model.notes(onPage: page).count, 1)
        try model.actions.detach(a); model.changed()
        XCTAssertEqual(model.notePlaces(onPage: page).map { $0.anchor.quote }, ["omega"])
    }

    func testLateInitialCopyCannotReviveRemovalAndLateRemovalCannotUndoRestore() throws {
        var own = try anchor(1); own.resource = "book:synthetic"
        let note = try model.actions.newNote(own, body: "Synthetic note")
        let target = try anchor(2)
        let original = try model.actions.attach(note, to: target)
        try model.actions.detach(original)
        // The other device's initial attach arrives only AFTER removal. Its wall clock is
        // ahead: logical generation, not arrival order or a creation timestamp, must win.
        let lateInitial = NoteAttachment(noteUID: note.uid, anchor: target)
        lateInitial.createdAt = .now.addingTimeInterval(86_400)
        container.mainContext.insert(lateInitial)
        try container.mainContext.save(); model.changed()
        XCTAssertTrue(model.attachments(of: note.uid).isEmpty)
        XCTAssertEqual(model.attachments(of: note.uid, removed: true).count, 1)
        XCTAssertTrue(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).isEmpty)
        XCTAssertEqual(model.mentionedVersesInChapter(), [:])
        XCTAssertEqual(model.actions.chapterCounts()["Example|1"]?.notes ?? 0, 0)

        let staleRemoval = NoteAttachment(noteUID: note.uid, anchor: target)
        staleRemoval.deletedAt = original.deletedAt
        staleRemoval.stateVersion = original.stateVersion
        staleRemoval.stateChangedAt = .now.addingTimeInterval(172_800)
        staleRemoval.stateChangeUID = "late-removal"
        // Restore through the stale initial ID; the action must inspect the logical place.
        try model.actions.restoreAttachment(lateInitial)
        container.mainContext.insert(staleRemoval)
        try container.mainContext.save(); model.changed()
        XCTAssertEqual(model.attachments(of: note.uid).count, 1)
        XCTAssertTrue(model.attachments(of: note.uid, removed: true).isEmpty)
        XCTAssertEqual(model.notesAt(book: "Example", chapter: 1, start: 2, end: 2).map(\.uid), [note.uid])
        XCTAssertEqual(model.actions.chapterCounts()["Example|1"]?.notes, 1)
        let rows = model.actions.fetch(NoteAttachment.self)
        XCTAssertEqual(NoteAttachments.resolved(rows).map(\.uid), NoteAttachments.resolved(Array(rows.reversed())).map(\.uid))
    }

    func testOrderedRemovalSurvivesArchiveRestoreAndAnotherLateInitialCopy() throws {
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        let target = try anchor(2)
        let row = try model.actions.attach(note, to: target)
        try model.actions.detach(row)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext,
                                       library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        let restored = try XCTUnwrap(fresh.mainContext.fetch(FetchDescriptor<NoteAttachment>()).first)
        XCTAssertEqual(restored.stateVersion, row.stateVersion)
        XCTAssertFalse(restored.stateChangeUID.isEmpty)
        let late = NoteAttachment(noteUID: note.uid, anchor: target)
        late.createdAt = .now.addingTimeInterval(86_400)
        fresh.mainContext.insert(late); try fresh.mainContext.save()
        let lookup = try NoteAttachmentLookup(context: fresh.mainContext)
        XCTAssertTrue(lookup.byPage.values.flatMap { $0 }.isEmpty)
        XCTAssertNotNil(lookup.byNote[note.uid]?.first?.deletedAt)
    }

    func testRepeatedWordsRelocateByContextAfterChangeAndArchiveRestore() throws {
        let original = page(["First grace, then grace follows.", "An unrelated paragraph."])
        let offset = (original.paragraphs[0].text as NSString).range(of: "grace", options: .backwards).location
        let target = try StudyActions.anchor(in: original.asChapter, start: 1, end: 1, startOffset: offset,
                                            endOffset: offset + 5, resource: original.id.book.resource)
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        let row = try model.actions.attach(note, to: target)
        var changed = original
        changed.paragraphs[1].text = "Revised unrelated words."
        changed.sha256 = Reading.hash(changed.paragraphs)
        XCTAssertNotEqual(original.sha256, changed.sha256)
        XCTAssertEqual(row.anchor.contextBefore, target.contextBefore)
        XCTAssertEqual(row.anchor.contextAfter, target.contextAfter)
        model.changed()
        XCTAssertEqual(model.notePlaces(onPage: changed).first?.anchor.startOffset, offset)

        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(StudyExport.data(container.mainContext), context: fresh.mainContext,
                             library: library, mode: .verifiedFreshRestore)
        let back = try XCTUnwrap(fresh.mainContext.fetch(FetchDescriptor<NoteAttachment>()).first)
        XCTAssertEqual(back.anchor, target)
        XCTAssertEqual(Reading.locate(back.anchor, in: changed)?.startOffset, offset)
    }

    func testVanishedQuoteStaysUnresolvedWithoutUnrelatedParagraphMarker() throws {
        let original = page(["Unrelated first paragraph.", "Selected words to attach.", "Unrelated final paragraph."])
        let target = try StudyActions.anchor(in: original.asChapter, start: 2, end: 2, resource: original.id.book.resource)
        let note = try model.actions.newNote(anchor(1), body: "Synthetic note")
        _ = try model.actions.attach(note, to: target); model.changed()
        XCTAssertEqual(model.notePlaces(onPage: original).count, 1)
        for replacement in [["Unrelated first paragraph.", "Entirely different replacement.", "Unrelated final paragraph."],
                            ["Unrelated first paragraph."]] {
            let changed = page(replacement)
            XCTAssertNil(Reading.locate(target, in: changed))
            XCTAssertTrue(model.notePlaces(onPage: changed).isEmpty)
            XCTAssertTrue(model.notes(onPage: changed).isEmpty)
            XCTAssertEqual(model.attachments(of: note.uid).count, 1, "The unresolved attachment remains recoverable")
            XCTAssertEqual(model.notes(inBook: changed.id.book).map(\.uid), [note.uid])
        }
    }
}
