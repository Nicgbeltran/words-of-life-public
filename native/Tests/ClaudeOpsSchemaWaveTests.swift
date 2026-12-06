import SwiftData
import XCTest

extension ClaudeOpsTests {
    func testCrossChapterAddNoteKeepsFirstChapterAcceptedProvenanceAndAttachSupportsTail() async throws {
        let fixture = SchemaWaveTestCase(); try await fixture.setUp()
        defer { UserDefaults.standard.removePersistentDomain(forName: fixture.suite) }
        let model = try XCTUnwrap(fixture.model)
        let report = run([["op": "addNote", "passage": "Example 7:24–8:2", "body": "Synthetic cross-chapter note"]], model)
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        XCTAssertEqual(note.start, 24); XCTAssertEqual(note.end, 25)
        XCTAssertEqual(StudyExport.anchorRow(note.anchor)["end_chapter"] as? Int, 8)
        let draft = try XCTUnwrap(model.actions.fetch(Draft.self).first)
        XCTAssertEqual(draft.status, "accepted"); XCTAssertEqual(draft.resultNoteUID, note.uid)
        XCTAssertEqual(draft.start, 24); XCTAssertEqual(draft.end, 25)
        XCTAssertNil(StudyExport.anchorRow(draft.anchor)["end_chapter"] as? Int)
        XCTAssertEqual(model.actions.current(note)?.draftUID, draft.uid)
        let attached = run([["op": "attach", "note": note.uid, "passage": "Example 7:23–8:5"]], model)
        XCTAssertTrue(attached.problems.isEmpty, "\(attached.problems)")
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 1)
        XCTAssertEqual(StudyExport.anchorRow(try XCTUnwrap(model.actions.fetch(NoteAttachment.self).first).anchor)["end_verse"] as? Int, 5)
    }

    func testNoPassageAddNoteDryRunAndAttachKeepAcceptedDraftAndWords() throws {
        let model = makeModel(), operation: [[String: Any]] = [["op": "addNote", "body": "Invented capture"]]
        XCTAssertEqual(run(operation, model, dryRun: true).outcomes.map(\.status), ["would"])
        XCTAssertTrue(model.actions.fetch(Note.self).isEmpty)
        let done = run(operation, model)
        XCTAssertTrue(done.problems.isEmpty, "\(done.problems)")
        let note = try XCTUnwrap(model.actions.fetch(Note.self).first)
        XCTAssertEqual(note.resource, "thought:\(note.uid)")
        let draft = try XCTUnwrap(model.actions.fetch(Draft.self).first)
        XCTAssertEqual(draft.status, "accepted"); XCTAssertEqual(draft.resultNoteUID, note.uid)
        let before = model.actions.fetch(NoteRevision.self).map(\.uid)
        XCTAssertTrue(run([["op": "attach", "note": note.uid, "passage": "Example 1:2"]], model).problems.isEmpty)
        XCTAssertEqual(note.resource, "thought:\(note.uid)")
        XCTAssertEqual(model.actions.fetch(NoteRevision.self).map(\.uid), before)
        XCTAssertNil(note.deletedAt)
    }
}
