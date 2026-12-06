import SwiftData
import XCTest

// Lane w1-writing: Claude's `manuscript` and `sermonPrep` ops. Edits only from the one current head;
// footnote sources checked (a NASB95 verse against its chapter); no action deletes for good.

@MainActor final class ClaudeOpsWritingTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!
    var folder: URL!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        folder = FileManager.default.temporaryDirectory.appending(path: "writing-ops-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: try XCTUnwrap(UserDefaults(suiteName: "WritingOps-\(UUID())")), keepsArchive: false,
                         reference: ReferenceData(folder: folder), vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                         sermons: Sermons(folder: folder), classicBooks: Books(folder: folder), syntax: SyntaxData(folder: folder), meaning: Meaning(folder: folder, store: folder))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func run(_ ops: [[String: Any]], dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "writing-test", "model": "test-model", "request": "Help with my sermon", "dryRun": dryRun, "ops": ops], name: "writing-test", model: model)
    }
    var invented: [String: Any] { ["kind": "article", "resource": "library:invented", "title": "Made-up Dictionary", "place": "An Entry", "key": "ENTRY"] }

    func testManuscriptAddEditFromTheHeadOnlyAndAStaleBaseRefused() throws {
        let note: [String: Any] = ["key": "1", "words": "made-up words", "source": invented]
        let made = run([["op": "manuscript", "uid": "m1", "title": "Essay", "body": "Start “made-up words”[^1]", "footnotes": [note]]])
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        let head = try XCTUnwrap(actions.currentManuscript("m1"))
        XCTAssertEqual(head.author, "claude")
        XCTAssertEqual(head.modelName, "test-model")
        XCTAssertEqual(head.footnotes.first?.source?.title, "Made-up Dictionary")
        let edit = run([["op": "manuscript", "uid": "m1", "action": "edit", "body": "Start “made-up words”[^1]. More.", "base": head.uid]])
        XCTAssertTrue(edit.problems.isEmpty, "\(edit.problems)")
        XCTAssertEqual(actions.currentManuscript("m1")?.footnotes.count, 1, "footnotes kept when the edit gives none")
        let stale = run([["op": "manuscript", "uid": "m1", "action": "edit", "body": "Stale", "base": head.uid]])
        XCTAssertTrue(stale.problems.first?.contains("current head ID") == true, "\(stale.problems)")
        XCTAssertEqual(actions.manuscriptRevisions("m1").count, 2)
    }

    func testFootnoteSourcesAreCheckedAndNASB95WordsMustBeTheVerses() throws {
        let bad: [String: Any] = ["key": "1", "words": "x", "source": ["kind": "article", "resource": "nope", "title": "T", "place": "P", "key": "K"]]
        XCTAssertFalse(run([["op": "manuscript", "uid": "m2", "title": "T", "body": "x[^1]", "footnotes": [bad]]]).problems.isEmpty)
        let chapter = try XCTUnwrap(model.library.chapter("Example", 1))
        let anchor = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        let source = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ClippingSource(resource: "NASB95", title: "NASB95", place: "Example 1:2", anchor: anchor)))
        let wrong: [String: Any] = ["key": "1", "words": "Words never in the verse", "source": source]
        XCTAssertFalse(run([["op": "manuscript", "uid": "m2", "title": "T", "body": "x[^1]", "footnotes": [wrong]]]).problems.isEmpty)
        let right: [String: Any] = ["key": "1", "words": anchor.quote, "source": source]
        let ok = run([["op": "manuscript", "uid": "m2", "title": "T", "body": "“\(anchor.quote)”[^1]", "footnotes": [right]]])
        XCTAssertTrue(ok.problems.isEmpty, "\(ok.problems)")
    }

    func testManuscriptTitleTrayTrashRestoreAndNoDelete() throws {
        let c = try actions.makeClippingCollection(title: "Quotes")
        XCTAssertTrue(run([["op": "manuscript", "uid": "m3", "title": "First"]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "manuscript", "uid": "m3", "action": "title", "title": "Second"]]).problems.isEmpty)
        XCTAssertEqual(actions.manuscript("m3")?.title, "Second")
        XCTAssertTrue(run([["op": "manuscript", "uid": "m3", "action": "tray", "tray": [["kind": "collection", "uid": c.uid]]]]).problems.isEmpty)
        XCTAssertEqual(actions.manuscript("m3")?.tray.first?.uid, c.uid)
        XCTAssertFalse(run([["op": "manuscript", "uid": "m3", "action": "tray", "tray": [["kind": "notebook", "uid": "missing"]]]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "manuscript", "uid": "m3", "action": "trash"]]).problems.isEmpty)
        XCTAssertNotNil(actions.manuscript("m3")?.deletedAt)
        XCTAssertTrue(run([["op": "manuscript", "uid": "m3", "action": "restore"]]).problems.isEmpty)
        XCTAssertNil(actions.manuscript("m3")?.deletedAt)
        XCTAssertFalse(run([["op": "manuscript", "uid": "m3", "action": "delete"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "manuscript", "uid": "m3", "action": "trash", "forever": true]]).problems.isEmpty)
        XCTAssertNotNil(actions.manuscript("m3"))
    }

    func testSermonPrepOpsMakeEditLinkTrashRestoreAndRefuseStaleOrDelete() throws {
        let dry = run([["op": "sermonPrep", "uid": "p1", "passage": "Example 1:1-2", "title": "All things"]], dryRun: true)
        XCTAssertTrue(dry.problems.isEmpty, "\(dry.problems)")
        XCTAssertNil(actions.sermonPrep("p1"))
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p1", "passage": "Example 1:1-2", "title": "All things"]]).problems.isEmpty)
        XCTAssertEqual(actions.sermonPrep("p1")?.passage, PassageRef(book: "Example", chapter: 1, verse: 1, endVerse: 2))
        let first = run([["op": "sermonPrep", "uid": "p1", "action": "edit", "step": "subject", "text": "Grace"]])
        XCTAssertTrue(first.problems.isEmpty, "\(first.problems)")
        let head = try XCTUnwrap(actions.sermonPrepHeads("p1", .subject).first)
        XCTAssertEqual(head.author, "claude")
        XCTAssertFalse(run([["op": "sermonPrep", "uid": "p1", "action": "edit", "step": "subject", "text": "Stale"]]).problems.isEmpty, "a base is needed once a step has words")
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p1", "action": "edit", "step": "subject", "text": "Grace given", "base": head.uid]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "sermonPrep", "uid": "p1", "action": "edit", "step": "manuscript", "text": "x"]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p1", "action": "target", "minutes": 30]]).problems.isEmpty)
        XCTAssertEqual(actions.sermonPrep("p1")?.targetMinutes, 30)
        let chapter = try XCTUnwrap(model.library.chapter("Example", 1))
        let note = try actions.newNote(try StudyActions.anchor(in: chapter, start: 1, end: 2), body: "Handwritten here")
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p1", "action": "link", "note": note.uid, "step": "exegesis"]]).problems.isEmpty)
        XCTAssertEqual(actions.sermonPrep("p1")?.links.first?.note, note.uid)
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p1", "action": "trash"]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p1", "action": "restore"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "sermonPrep", "uid": "p1", "action": "delete"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "sermonPrep", "uid": "p1", "action": "edit", "step": "focus", "text": "x", "deleteForever": true]]).problems.isEmpty)
        XCTAssertEqual(actions.sermonPrepRevisions("p1").count, 2)
    }

    /// w1-wave review: `footnotes: null` (or `tray: null`) once reached JSONSerialization as NSNull, an
    /// Objective-C exception `try` can't catch, so the app aborted at every launch with the file waiting.
    func testNullFootnotesAreLeftOutAndANonListFootnotesOrTrayIsRefusedNotACrash() throws {
        let made = run([["op": "manuscript", "uid": "m4", "action": "add", "title": "Grace", "footnotes": NSNull()]])
        XCTAssertTrue(made.problems.isEmpty, "\(made.problems)")
        XCTAssertNotNil(actions.manuscript("m4"))
        let notLists: [Any] = ["one", 3, ["key": "1"]]
        for bad in notLists {
            let report = run([["op": "manuscript", "uid": "m5", "title": "T", "footnotes": bad]])
            XCTAssertTrue(report.problems.first?.contains("“footnotes” is a list") == true, "\(report.problems)")
        }
        XCTAssertNil(actions.manuscript("m5"))
        let trays: [Any] = [NSNull(), "notebook", 3]
        for bad in trays {
            XCTAssertFalse(run([["op": "manuscript", "uid": "m4", "action": "tray", "tray": bad]]).problems.isEmpty)
        }
        XCTAssertEqual(actions.manuscript("m4")?.tray.count, 0)
    }

    /// w1-wave review: a preparation's manuscript (`prep-<uid>`) written by op before its step was
    /// shown is made linked to the preparation, as the page makes it; never a standalone manuscript.
    func testAPreparationsManuscriptOpMakesItLinkedToThePreparation() throws {
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p2", "passage": "Example 1:1-2"]]).problems.isEmpty)
        let edit = run([["op": "manuscript", "uid": "prep-p2", "action": "edit", "body": "Grace first."]])
        XCTAssertTrue(edit.problems.isEmpty, "\(edit.problems)")
        let m = try XCTUnwrap(actions.manuscript("prep-p2"))
        XCTAssertEqual(m.prepUID, "p2")
        XCTAssertEqual(actions.currentManuscript("prep-p2")?.body, "Grace first.")
        XCTAssertEqual(actions.currentManuscript("prep-p2")?.author, "claude")
        let p2 = try XCTUnwrap(actions.sermonPrep("p2"))
        XCTAssertEqual(m.title, SermonPreps.manuscriptTitle(p2))
        XCTAssertEqual(try actions.prepManuscript(p2).uid, m.uid, "the page finds the one the op made")
        XCTAssertEqual(actions.manuscriptRows("prep-p2").count, 1)
        XCTAssertFalse(run([["op": "manuscript", "uid": "prep-p2", "title": "Again"]]).problems.isEmpty, "made once")

        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p3"]]).problems.isEmpty)
        let add = run([["op": "manuscript", "uid": "prep-p3", "body": "Opening."]])
        XCTAssertTrue(add.problems.isEmpty, "\(add.problems)")
        let p3 = try XCTUnwrap(actions.sermonPrep("p3"))
        XCTAssertEqual(actions.manuscript("prep-p3")?.prepUID, "p3")
        XCTAssertEqual(actions.manuscript("prep-p3")?.title, SermonPreps.manuscriptTitle(p3), "no title: the page's")

        XCTAssertFalse(run([["op": "manuscript", "uid": "prep-missing", "title": "Loose"]]).problems.isEmpty, "no such preparation")
        XCTAssertNil(actions.manuscript("prep-missing"))
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p4"]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "sermonPrep", "uid": "p4", "action": "trash"]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "manuscript", "uid": "prep-p4", "action": "edit", "body": "x"]]).problems.isEmpty, "restore it first")
        XCTAssertNil(actions.manuscript("prep-p4"))
    }
}
