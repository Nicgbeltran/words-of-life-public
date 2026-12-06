import SwiftData
import XCTest

@MainActor
final class SchemaWaveArchiveTests: SchemaWaveTestCase {
    func testVerifiedRestoreKeepsMeaningsBesideCrossChapterCaptureStateDraftAndUsage() throws {
        let note = try model.actions.newNote(crossChapter(), body: "Across chapters")
        try model.actions.trash(note)
        try model.actions.trash(note, restore: true)
        let capture = try model.actions.newNote(noPassage("capture"), body: "Waiting for a passage")
        let draft = Draft(uid: "pending-capture", kind: "new-note")
        draft.anchor = noPassage("pending-capture"); draft.body = "Proposed capture"
        container.mainContext.insert(draft)
        let meaning = try model.actions.saveMeaning(name: "Mercy", color: "blue")
        let bibleMark = try model.actions.highlight(firstPart(), color: "blue", meaning: meaning)
        var bookAnchor = try anchor(1)
        bookAnchor.resource = "other:DRA/TOB"; bookAnchor.book = "TOB"
        let bookMark = try model.actions.highlight(bookAnchor, color: "blue", meaning: meaning)
        _ = try model.actions.attach(capture, to: bookAnchor)
        container.mainContext.insert(FeatureUse(uid: "note.save|merge-device|2026-W44", featureID: FeatureCatalog.noteSave.rawValue,
                                               deviceID: "merge-device", deviceKind: "mac", bucket: "2026-W44", count: 3))
        container.mainContext.insert(FeatureUse(uid: "_counting.started|merge-device", featureID: FeatureUse.countingStartID,
                                               deviceID: "merge-device", deviceKind: "mac", bucket: "", count: 0))
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        let fresh = try freshContainer()
        XCTAssertTrue(try WebImport.preview(data, context: fresh.mainContext).canRestoreFresh)
        let report = try WebImport.run(data, context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        let restored = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(restored.note(note.uid)?.anchor, try crossChapter())
        XCTAssertEqual(restored.note(note.uid)?.stateVersion, note.stateVersion)
        XCTAssertEqual(restored.note(note.uid)?.stateDeleted, false)
        XCTAssertEqual(restored.note(capture.uid)?.resource, "thought:capture")
        XCTAssertEqual(restored.fetch(NoteAttachment.self).first { $0.noteUID == capture.uid }?.anchor, bookAnchor)
        XCTAssertEqual(restored.fetch(Draft.self).first?.anchor, draft.anchor)
        XCTAssertEqual(restored.markRow(bibleMark.uid)?.meaningUID, meaning.meaningUID)
        XCTAssertEqual(restored.markRow(bookMark.uid)?.meaningUID, meaning.meaningUID)
        XCTAssertEqual(restored.meaningVersions().map(\.uid), [meaning.uid])
        XCTAssertEqual(restored.fetch(FeatureUse.self).first { $0.featureID == FeatureCatalog.noteSave.rawValue }?.count, 3)
        XCTAssertEqual(restored.fetch(FeatureUse.self).filter { $0.featureID == FeatureUse.countingStartID }.count, 1)
        XCTAssertTrue(try WebImport.preview(data, context: fresh.mainContext).conflicting.isEmpty)
    }

    func testCrossChapterNoteAttachmentAndAcceptedDraftSurviveVerifiedFreshRestore() throws {
        let note = try model.actions.newNote(crossChapter(), body: "Across two chapters")
        let other = try StudyActions.anchor(in: library, passage: PassageRef(book: "Example", chapter: 7, verse: 23, endChapter: 8, endVerse: 5))
        _ = try model.actions.attach(note, to: other)
        let draft = Draft(uid: "accepted-cross", kind: "new-note")
        draft.anchor = try firstPart(); draft.body = "Across two chapters"; draft.status = "accepted"
        draft.resultNoteUID = note.uid; draft.resultRevision = model.actions.current(note)?.uid
        draft.modelName = "test-model"; draft.request = "Synthetic request"; draft.decidedAt = .now
        container.mainContext.insert(draft); try container.mainContext.save()
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertEqual(rows("notes", in: archive).first?["end_chapter"] as? Int, 8)
        XCTAssertEqual(rows("note_attachments", in: archive).first?["end_verse"] as? Int, 5)
        let fresh = try freshContainer()
        let report = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        let exported = try StudyExport.build(fresh.mainContext)
        XCTAssertEqual(rows("notes", in: exported).first?["tail_quote"] as? String, try crossChapterRow()["tail_quote"] as? String)
        XCTAssertEqual(rows("note_attachments", in: exported).first?["end_verse"] as? Int, 5)
        let kept = try XCTUnwrap(try fresh.mainContext.fetch(FetchDescriptor<Draft>()).first)
        XCTAssertEqual(kept.resultNoteUID, note.uid); XCTAssertEqual(kept.status, "accepted")
        XCTAssertEqual(kept.anchor.end, 25, "Provenance draft remains a first-chapter proposal")
    }

    func testNoPassageNoteFilingReviewAndPendingAndAcceptedDraftsRoundTrip() throws {
        let note = Note(uid: "capture", anchor: noPassage("capture")); container.mainContext.insert(note)
        let revision = try model.actions.edit(note, from: nil, body: "Invented capture")
        let notebook = try model.actions.notebook(named: "Invented notebook")
        try model.actions.file("note", note.uid, in: notebook)
        try model.actions.addTag("invented", to: "note", note.uid)
        let review = ReviewState(itemType: "note", itemUID: note.uid); review.dueOn = "2026-11-01"; review.reviews = 2
        container.mainContext.insert(review)
        for status in ["pending", "accepted"] {
            let draft = Draft(uid: "capture-\(status)", kind: "new-note")
            draft.anchor = noPassage(status == "accepted" ? note.uid : "pending-capture")
            draft.status = status; draft.body = "Invented \(status) capture"
            draft.modelName = "test-model"; draft.request = "Synthetic request"
            if status == "accepted" { draft.resultNoteUID = note.uid; draft.resultRevision = revision.uid; draft.decidedAt = .now }
            container.mainContext.insert(draft)
        }
        try container.mainContext.save()
        let archive = try StudyExport.build(container.mainContext)
        XCTAssertTrue(rows("notes", in: archive).isEmpty)
        XCTAssertTrue(rows("drafts", in: archive).isEmpty, "No non-Bible proposal may enter the web's Bible drafts")
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        XCTAssertEqual(rows("notes", in: books).map { $0["resource"] as? String }, ["thought:capture"])
        XCTAssertEqual(Set(rows("drafts", in: books).compactMap { $0["status"] as? String }), ["pending", "accepted"])
        let fresh = try freshContainer()
        let report = try WebImport.run(JSONSerialization.data(withJSONObject: archive), context: fresh.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertTrue(report.problems.isEmpty, report.problems.joined(separator: "; "))
        let actions = StudyActions(context: fresh.mainContext)
        XCTAssertEqual(actions.fetch(Note.self).first?.resource, "thought:capture")
        XCTAssertEqual(actions.fetch(NoteRevision.self).first?.body, revision.body)
        XCTAssertEqual(actions.fetch(Draft.self).count, 2)
        XCTAssertEqual(actions.fetch(ReviewState.self).first?.reviews, 2)
        XCTAssertEqual(actions.tags(of: note.uid).map(\.name), ["invented"])
        XCTAssertEqual(actions.fetch(Notebook.self).map(\.name), ["Invented notebook"])
    }
}
