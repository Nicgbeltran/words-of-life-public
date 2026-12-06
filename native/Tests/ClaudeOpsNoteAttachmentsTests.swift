import SwiftData
import XCTest

@MainActor
final class ClaudeOpsNoteAttachmentsTests: NoteAttachmentTestCase {
    func run(_ ops: [[String: Any]], dry: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": UUID().uuidString, "author": "Claude", "model": "test", "request": "Attach my note",
                       "dryRun": dry, "ops": ops], name: "attachment-test", model: model)
    }
    func testAttachAliasThenDetachRestoreAndIdempotence() throws {
        let result = run([["op": "addNote", "passage": "Example 1:1", "body": "One note", "as": "first"],
                          ["op": "attach", "note": "@first", "passage": "Example 1:2"]])
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        let uid = try XCTUnwrap(result.outcomes.last?.made["attachment"])
        let note = try XCTUnwrap(result.outcomes.last?.made["note"])
        XCTAssertEqual(run([["op": "attach", "note": note, "passage": "Example 1:2"]]).outcomes.first?.status, "skip")
        XCTAssertTrue(run([["op": "detach", "attachment": uid]]).problems.isEmpty)
        XCTAssertNotNil(model.actions.fetch(NoteAttachment.self).first?.deletedAt)
        XCTAssertTrue(run([["op": "restoreAttachment", "attachment": uid]]).problems.isEmpty)
        XCTAssertNil(model.actions.fetch(NoteAttachment.self).first?.deletedAt)
        XCTAssertEqual(model.actions.fetch(Note.self).count, 1)
    }
    func testDryRunAndBadBatchNeverInsertAttachments() throws {
        let note = try model.actions.newNote(anchor(1), body: "Synthetic")
        let op: [String: Any] = ["op": "attach", "note": note.uid, "passage": "Example 1:2"]
        XCTAssertTrue(run([op], dry: true).problems.isEmpty)
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 0)
        let bad = run([op, ["op": "attach", "note": note.uid, "passage": "Example 1:999"]])
        XCTAssertFalse(bad.problems.isEmpty)
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 0)
        XCTAssertFalse(run([["op": "attach", "note": note.uid, "passage": "Example 1:2", "book": "anything"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "detach", "attachment": "missing"]]).problems.isEmpty)
    }
    func testDifferentSelectedWordsAreAttachedAndRemovedIndependently() throws {
        let note = try model.actions.newNote(anchor(1), body: "Synthetic")
        let result = run([["op": "attach", "note": note.uid, "passage": "Example 1:2", "words": "Another"],
                          ["op": "attach", "note": note.uid, "passage": "Example 1:2", "words": "grace"]])
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(result.outcomes.map(\.status), ["did", "did"])
        let first = try XCTUnwrap(result.outcomes.first?.made["attachment"])
        let second = try XCTUnwrap(result.outcomes.last?.made["attachment"])
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(run([["op": "detach", "attachment": first]]).problems.isEmpty)
        model.changed()
        XCTAssertEqual(model.attachments(of: note.uid).map(\.quote), ["grace"])
        XCTAssertEqual(run([["op": "attach", "note": note.uid, "passage": "Example 1:2", "words": "grace"]]).outcomes.first?.status, "skip")
    }

    func testBookAndSermonDestinations() throws {
        let fixture = BooksTests(); try fixture.setUpWithError(); defer { try? fixture.tearDownWithError() }
        let empty = FileManager.default.temporaryDirectory.appending(path: "absent-\(UUID().uuidString)")
        let shelf = ReadingShelf(classic: fixture.books, vault: VaultData(folder: empty), library: OpenLibrary(folder: empty))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: suite)!, keepsArchive: false, shelf: shelf)
        let note = try model.actions.newNote(anchor(1), body: "Synthetic")
        let result = run([["op": "attach", "note": note.uid, "book": "book:made-up", "page": "Chapter 1"],
                          ["op": "attach", "note": note.uid, "book": "book:made-up", "page": "Chapter 2", "paragraph": 1]])
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 2)
        let sermon = try model.actions.startSermon(title: "Synthetic sermon")
        let sermonResult = run([["op": "attach", "note": note.uid, "sermon": sermon.uid]])
        XCTAssertTrue(sermonResult.problems.isEmpty, "\(sermonResult.problems)")
        let attached = model.actions.fetch(NoteAttachment.self).filter { $0.resource == SermonRecord.prefix + sermon.uid }
        XCTAssertEqual(attached.count, 1)
        XCTAssertEqual(attached.first?.label, "Synthetic sermon")
        XCTAssertFalse(run([["op": "attach", "note": note.uid, "book": "book:made-up", "page": "Chapter 1", "paragraph": true]]).problems.isEmpty)
    }

    /// Lane old-findings: a note already in the sermon is refused in the check, so a dry run says
    /// so and nothing in the file runs. One with a row there already is still a skip, and the ops
    /// after it run.
    func testAttachRefusesANoteAlreadyInTheSermon() throws {
        let sermon = try model.actions.startSermon(title: "Synthetic sermon")
        let page = try model.actions.addPage(to: sermon, body: "Written in the sermon")
        let op: [String: Any] = ["op": "attach", "note": page.uid, "sermon": sermon.uid]
        let dry = run([op], dry: true)
        XCTAssertEqual(dry.problems.count, 1, "\(dry.problems)")
        XCTAssertTrue(dry.problems.first?.contains("This note is already in this sermon") ?? false, "\(dry.problems)")
        XCTAssertEqual(dry.outcomes.first?.status, "problem")
        let refused = run([["op": "attach", "note": page.uid, "passage": "Example 1:2"], op])
        XCTAssertFalse(refused.problems.isEmpty)
        XCTAssertFalse(refused.ran, "checked before anything ran")
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 0)

        // A row the old fault saved: a skip, and the batch goes on.
        let old = NoteAttachment(noteUID: page.uid, anchor: SermonRecord.anchor(sermon.uid), label: sermon.displayTitle)
        container.mainContext.insert(old)
        try container.mainContext.save()
        XCTAssertEqual(run([op], dry: true).outcomes.first?.status, "would")
        let result = run([op, ["op": "attach", "note": page.uid, "passage": "Example 1:2"]])
        XCTAssertTrue(result.problems.isEmpty, "\(result.problems)")
        XCTAssertEqual(result.outcomes.map(\.status), ["skip", "did"])
        XCTAssertEqual(result.outcomes.first?.made["attachment"], old.uid)
        XCTAssertEqual(model.actions.fetch(NoteAttachment.self).count, 2)

        // A note an earlier op in the same file puts in the sermon wasn't in it at the check: the
        // attach is a skip, not a stop, and the op after it still runs (the review's case).
        let other = try model.actions.startSermon(title: "Another synthetic sermon")
        let loose = try model.actions.newNote(anchor(1), body: "A loose note")
        let batch: [[String: Any]] = [["op": "putInSermon", "note": loose.uid, "sermon": other.uid],
                                      ["op": "attach", "note": loose.uid, "sermon": other.uid],
                                      ["op": "attach", "note": loose.uid, "passage": "Example 1:2"]]
        XCTAssertEqual(run(batch, dry: true).outcomes.map(\.status), ["would", "would", "would"])
        let ran = run(batch)
        XCTAssertTrue(ran.problems.isEmpty, "\(ran.problems)")
        XCTAssertEqual(ran.outcomes.map(\.status), ["did", "skip", "did"])
        let otherAnchor = SermonRecord.anchor(other.uid)
        XCTAssertFalse(model.actions.fetch(NoteAttachment.self).contains { $0.noteUID == loose.uid && $0.anchor == otherAnchor }, "no row in the sermon")
    }
}
