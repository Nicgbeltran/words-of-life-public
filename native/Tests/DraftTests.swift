import SwiftData
import XCTest

/// Drafts from Claude (Drafts.swift): what `wol` writes to the inbox (server/native.py `send`, the
/// web app's drafts row) comes in checked as the web app checks it, and is accepted, edited and
/// accepted, or dismissed. tests/test_native_cli.py checks the writing side.
@MainActor
final class DraftTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var inbox: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        inbox = FileManager.default.temporaryDirectory.appending(path: "wol-inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: inbox)
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    var chapterHash: String { library.chapter("Example", 1)!.sha256 }

    /// A new-note draft on "grace" in Example 1:2, as server/native.py writes it.
    func row(_ id: String = UUID().uuidString.lowercased(), _ changes: [String: Any] = [:]) -> [String: Any] {
        var row: [String: Any] = [
            "id": id, "kind": "new-note", "status": "pending", "note_id": NSNull(), "base_revision": NSNull(),
            "resource": "NASB95", "book": "Example", "chapter": 1, "start": 2, "end": 2, "source_hash": chapterHash,
            "quote": "grace", "start_offset": 18, "end_offset": 23, "context_before": "Another phrase of ", "context_after": ".",
            "highlight_id": NSNull(), "body": "Grace is a gift.", "notebook_id": NSNull(), "tags_json": #"["gift"]"#,
            "author": "Claude", "model": "claude-opus-5-5", "request": "Note on grace", "sources_json": #"["Eph 2:8"]"#,
            "created_at": "2026-10-05T09:14:00.123456-07:00", "decided_at": NSNull(), "result_note_id": NSNull(),
            "result_revision": NSNull(), "edited": NSNull(),
        ]
        row.merge(changes) { $1 }
        return row
    }

    @discardableResult
    func write(_ row: [String: Any], name: String? = nil) throws -> URL {
        let file = inbox.appending(path: name ?? "\(row["id"] as! String).json")
        try JSONSerialization.data(withJSONObject: row).write(to: file)
        return file
    }

    func testCheckedNewNoteDraftRebuildsContextFromItsSource() throws {
        let actions = StudyActions(context: container.mainContext)
        for context in [nil, "", "Not the source"] as [String?] {
            var proposed = row()
            proposed["context_before"] = context
            proposed["context_after"] = context
            let draft = try actions.checkedDraft(proposed, library: library)
            XCTAssertEqual(draft.contextBefore, "Another phrase of ")
            XCTAssertEqual(draft.contextAfter, ".")
            XCTAssertEqual(draft.quote, "grace")
            XCTAssertEqual(draft.startOffset, 18)
            XCTAssertEqual(draft.endOffset, 23)
            XCTAssertEqual(draft.sourceHash, chapterHash)
        }
    }

    func testCaptureDraftWithDefaultProvenanceRestoresButCannotEnterThroughInbox() throws {
        let draft = Draft(uid: "default-capture", kind: "new-note")
        draft.anchor = .noPassage(draft.uid)
        draft.body = "Words waiting for a passage"
        container.mainContext.insert(draft)
        try container.mainContext.save()
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        let row = try XCTUnwrap((books["drafts"] as? [[String: Any]])?.first)
        XCTAssertEqual(row["model"] as? String, "")
        XCTAssertEqual(row["request"] as? String, "")
        XCTAssertThrowsError(try StudyActions(context: container.mainContext).checkedDraft(row, library: library)) { error in
            XCTAssertEqual(error.localizedDescription, "A draft names its author, model and request")
        }
        for mode in [WebImport.Mode.additiveImport, .verifiedFreshRestore] {
            let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let report = try WebImport.run(data, context: fresh.mainContext, library: library, mode: mode)
            XCTAssertEqual(report.drafts, 1)
            XCTAssertTrue(report.problems.isEmpty)
            let restored = try XCTUnwrap(StudyActions(context: fresh.mainContext).draft(draft.uid))
            XCTAssertEqual(restored.anchor, draft.anchor)
            XCTAssertEqual(restored.body, draft.body)
            XCTAssertEqual(restored.author, draft.author)
            XCTAssertEqual(restored.modelName, "")
            XCTAssertEqual(restored.request, "")
            XCTAssertTrue(try WebImport.preview(data, context: fresh.mainContext).conflicting.isEmpty)
        }
    }

    func testExportedCheckedDraftRestoresThroughWebStore() throws {
        var proposed = row("checked-for-web-restore")
        proposed.removeValue(forKey: "context_before")
        proposed.removeValue(forKey: "context_after")
        let draft = try StudyActions(context: container.mainContext).checkedDraft(proposed, library: library)
        container.mainContext.insert(draft)
        try container.mainContext.save()
        let archive = inbox.appending(path: "study.json")
        try StudyExport.data(container.mainContext).write(to: archive)
        let source = inbox.appending(path: "Source", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(exampleSource.utf8).write(to: source.appending(path: "Example 01.md"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let python = try XCTUnwrap(["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        }, "Python 3 is needed to check the native/web archive contract")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.currentDirectoryURL = root
        process.environment = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "PYTHONDONTWRITEBYTECODE": "1"]
        process.arguments = ["-c", """
        import json, sys, tempfile
        from pathlib import Path
        from server.store import connect, import_source, restore_study, export_study
        with tempfile.TemporaryDirectory(prefix='wol-checked-draft-') as home:
            db = connect(Path(home))
            try:
                import_source(db, Path(sys.argv[2]))
                restore_study(db, json.loads(Path(sys.argv[1]).read_text()))
                print(json.dumps(export_study(db)['drafts']))
            finally:
                db.close()
        """, archive.path, source.path]
        let output = Pipe()
        process.standardOutput = output; process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            XCTFail("Web restore refused the exported checked draft: " + String(decoding: data, as: UTF8.self))
            return
        }
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        let restored = try XCTUnwrap(rows.first)
        XCTAssertEqual(restored["id"] as? String, draft.uid)
        XCTAssertEqual(restored["context_before"] as? String, "Another phrase of ")
        XCTAssertEqual(restored["context_after"] as? String, ".")
        XCTAssertEqual(restored["quote"] as? String, "grace")
    }

    func testInboxDraftsComeInAndTheirFilesGo() throws {
        let model = makeModel()
        let good = try write(row("good"))
        let bad = try write(row("bad", ["quote": "mercy"]))  // not the words at those offsets
        let partial = try write(row("partial"), name: ".partial.json.tmp")  // wol still writing it
        model.takeDrafts(from: inbox)
        XCTAssertEqual(model.pendingDrafts, 1)
        let draft = try XCTUnwrap(model.actions.draft("good"))
        XCTAssertEqual([draft.anchor.quote, draft.modelName], ["grace", "claude-opus-5-5"])
        XCTAssertEqual(draft.tags + draft.sources, ["gift", "Eph 2:8"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: good.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bad.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inbox.appending(path: "Refused/bad.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: inbox.appending(path: "Refused/bad.json.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertNotNil(model.problem)
        // A file for a draft already here (the app stopped before removing it) just goes.
        try write(row("good", ["body": "Changed"]))
        model.takeDrafts(from: inbox)
        XCTAssertEqual(model.drafts().count, 1)
        XCTAssertEqual(model.actions.draft("good")?.body, "Grace is a gift.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: inbox.appending(path: "good.json").path))
        // An edit of a note that isn't in this study is refused.
        try write(row("stray", ["kind": "note-edit", "note_id": "nope", "body": "x"]))
        XCTAssertEqual(DraftInbox.take(from: inbox, context: container.mainContext, library: library).refused.count, 1)
    }

    func testAcceptingANewNoteKeepsItsProvenance() throws {
        let model = makeModel()
        try write(row("d1"))
        model.takeDrafts(from: inbox)
        let draft = try XCTUnwrap(model.actions.draft("d1"))
        model.acceptDraft(draft, reviewed: nil)
        XCTAssertNil(model.problem)
        let note = try XCTUnwrap(model.notesInChapter().first)
        XCTAssertEqual(note.quote, "grace")
        let revision = try XCTUnwrap(model.actions.current(note))
        XCTAssertEqual([revision.body, revision.draftUID], ["Grace is a gift.", "d1"])
        XCTAssertEqual(model.actions.tags(of: note.uid).map(\.name), ["gift"])
        XCTAssertEqual([draft.status, draft.resultNoteUID, draft.resultRevision], ["accepted", note.uid, revision.uid])
        XCTAssertFalse(draft.edited)
        model.acceptDraft(draft, reviewed: nil)
        XCTAssertEqual(model.problem, "This draft was already accepted or dismissed")
        XCTAssertEqual(model.notesInChapter().count, 1)
    }

    func testEditThenAcceptRecordsTheChange() throws {
        let model = makeModel()
        try write(row("d2"))
        model.takeDrafts(from: inbox)
        let draft = try XCTUnwrap(model.actions.draft("d2"))
        model.editDraft(draft)
        XCTAssertEqual(model.editing?.draftUID, "d2")
        XCTAssertEqual(model.editing?.body, "Grace is a gift.")
        model.editorText = "Grace is God’s gift."
        model.save()
        XCTAssertNil(model.problem)
        XCTAssertEqual(draft.status, "accepted")
        XCTAssertTrue(draft.edited)
        let note = try XCTUnwrap(model.notesInChapter().first)
        XCTAssertEqual(model.actions.current(note)?.draftUID, "d2")
        XCTAssertEqual(model.actions.body(note), "Grace is God’s gift.")
        XCTAssertNil(model.editing?.draftUID)
        // Discarding a draft's edit leaves it waiting.
        try write(row("d3", ["start": 4, "end": 4, "quote": "Grace", "start_offset": 0, "end_offset": 5,
                             "context_before": "", "context_after": " and gracious words."]))
        model.takeDrafts(from: inbox)
        model.editDraft(try XCTUnwrap(model.actions.draft("d3")))
        model.discardChanges()
        XCTAssertNil(model.editing)
        XCTAssertEqual(model.actions.draft("d3")?.status, "pending")
    }

    /// Edit, then accept, with a title over the limit: the title was checked only after the draft
    /// was accepted and its note made, so the editor never learned of the note and a later save
    /// made a second one (2026-10-12). It's checked before the draft is accepted now.
    func testATitleTooLongStopsTheAcceptBeforeANoteIsMade() throws {
        let model = makeModel()
        try write(row("d9"))
        model.takeDrafts(from: inbox)
        let draft = try XCTUnwrap(model.actions.draft("d9"))
        model.editDraft(draft)
        model.editingTitle = String(repeating: "a", count: StudyActions.titleLimit + 1)
        model.save()
        XCTAssertNotNil(model.problem)
        model.problem = nil
        model.save()
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(draft.status, "pending", "not accepted")
        XCTAssertEqual(model.notesInChapter().count, 0, "no note made")
        XCTAssertEqual(model.editing?.draftUID, "d9")

        model.problem = nil
        model.editingTitle = "Grace"
        model.save()
        XCTAssertNil(model.problem)
        model.editorText = "Grace is a gift, freely given."
        model.save()
        XCTAssertNil(model.problem)
        XCTAssertEqual(draft.status, "accepted")
        let notes = model.notesInChapter()
        XCTAssertEqual(notes.count, 1, "exactly one note")
        XCTAssertEqual(notes.first?.title, "Grace")
        XCTAssertEqual(notes.first.map { model.actions.body($0) }, "Grace is a gift, freely given.")
    }

    func testEditDraftsAreCheckedAgainstTheNoteAsItIs() throws {
        let model = makeModel()
        let anchor = try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1)
        let note = try model.actions.newNote(anchor, body: "First")
        let first = try XCTUnwrap(model.actions.current(note))
        func edit(_ id: String, _ body: String) -> [String: Any] {
            row(id, ["kind": "note-edit", "note_id": note.uid, "base_revision": first.uid, "body": body, "tags_json": "[]"])
        }
        try write(edit("e1", "Second"))
        try write(edit("e2", "First"))
        model.takeDrafts(from: inbox)
        let e1 = try XCTUnwrap(model.actions.draft("e1"))
        // The note changed while the reviewer looked at the draft: accepting is refused.
        model.acceptDraft(e1, reviewed: "something older")
        XCTAssertEqual(model.problem, "This note changed while you were reviewing. Look at the draft again before accepting it.")
        XCTAssertEqual(e1.status, "pending")
        model.problem = nil
        model.acceptDraft(e1, reviewed: first.uid)
        XCTAssertNil(model.problem)
        let second = try XCTUnwrap(model.actions.current(note))
        XCTAssertEqual([second.body, second.parentUID, second.draftUID], ["Second", first.uid, "e1"])
        // e2 was written from "First"; it's shown against "Second" and accepted as the newest version.
        let e2 = try XCTUnwrap(model.actions.draft("e2"))
        model.acceptDraft(e2, reviewed: second.uid)
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.actions.body(note), "First")
        XCTAssertEqual(model.actions.revisions(of: note.uid).count, 3)  // nothing earlier is lost
        // An edit identical to the note as it is is refused; dismissing keeps it, and it can come back.
        try write(edit("e3", "First"))
        model.takeDrafts(from: inbox)
        let e3 = try XCTUnwrap(model.actions.draft("e3"))
        model.acceptDraft(e3, reviewed: model.actions.current(note)?.uid)
        XCTAssertEqual(model.problem, "Your note already says exactly this. Dismiss the draft instead.")
        model.dismissDraft(e3)
        XCTAssertEqual(e3.status, "dismissed")
        model.dismissDraft(e3, restore: true)
        XCTAssertEqual(e3.status, "pending")
        XCTAssertNil(e3.decidedAt)
        // A note in Trash can't take an edit.
        model.trash(note.uid)
        model.problem = nil
        model.acceptDraft(e3, reviewed: model.actions.current(note)?.uid)
        XCTAssertEqual(model.problem, "The note is in Trash. Restore it to accept this edit.")
    }

    func testDraftsTravelInTheArchive() throws {
        let model = makeModel()
        try write(row("t1"))
        model.takeDrafts(from: inbox)
        model.acceptDraft(try XCTUnwrap(model.actions.draft("t1")), reviewed: nil)
        try write(row("t2", ["body": "Another thought"]))
        model.takeDrafts(from: inbox)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let drafts = try XCTUnwrap(archive["drafts"] as? [[String: Any]])
        XCTAssertEqual(drafts.map { $0["status"] as? String }, ["accepted", "pending"])
        XCTAssertEqual(Set(drafts[0].keys), Set(row().keys))  // the web app's columns
        XCTAssertEqual(drafts[0]["edited"] as? Int, 0)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(data, context: other.mainContext, library: library)
        XCTAssertEqual(report.drafts, 2)
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext, library: library).drafts, 0)  // nothing twice
    }

    func testWordDiffMatchesTheWebApp() {
        func show(_ before: String, _ after: String) -> String {
            WordDiff.parts(before, after)!.map { p in
                switch p.kind {
                case .same: return p.text
                case .added: return "{+\(p.text)+}"
                case .removed: return "[-\(p.text)-]"
                }
            }.joined()
        }
        // tests/diff.test.ts
        XCTAssertEqual(show("the verdict is in", "the verdict is already in"), "the verdict is {+already +}in")
        XCTAssertEqual(show("one two three", "one three"), "one [-two -]three")
        XCTAssertEqual(show("same", "same"), "same")
        XCTAssertEqual(show("", "new text"), "{+new text+}")
        XCTAssertEqual(show("old text", ""), "[-old text-]")
        let before = "Union with Christ is the ground.\n\nI am in Him."
        let after = "Union with Christ is the ground: the verdict is His.\n\nSo I am in Him."
        let parts = WordDiff.parts(before, after)!
        XCTAssertEqual(parts.filter { $0.kind != .added }.map(\.text).joined(), before)
        XCTAssertEqual(parts.filter { $0.kind != .removed }.map(\.text).joined(), after)
        XCTAssertNil(WordDiff.parts(String(repeating: "a ", count: 2000), String(repeating: "b ", count: 2000)))
    }
}
