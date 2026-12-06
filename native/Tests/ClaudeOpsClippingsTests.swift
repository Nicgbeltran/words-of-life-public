import SwiftData
import XCTest

@MainActor final class ClaudeOpsClippingsTests: XCTestCase {
    var container: ModelContainer!
    var model: AppModel!
    var folder: URL!
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        folder = FileManager.default.temporaryDirectory.appending(path: "clipping-ops-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model = AppModel(library: try Library.inMemory(), context: container.mainContext,
                         defaults: try XCTUnwrap(UserDefaults(suiteName: "ClippingsTests-\(UUID())")), keepsArchive: false,
                         reference: ReferenceData(folder: folder), vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder),
                         sermons: Sermons(folder: folder), classicBooks: Books(folder: folder), syntax: SyntaxData(folder: folder), meaning: Meaning(folder: folder, store: folder))
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }
    func run(_ ops: [[String: Any]], dryRun: Bool = false) -> ClaudeOps.Report {
        ClaudeOps.run(["id": "clippings-test", "model": "test", "request": "Keep my research", "dryRun": dryRun, "ops": ops], name: "clippings-test", model: model)
    }
    var source: [String: Any] { ["kind": "article", "resource": "library:invented", "title": "Made-up Dictionary", "author": "Writer",
                                "place": "An Entry", "key": "ENTRY", "number": 0, "paragraph": 0] }
    func testDryRunIsReadOnlyAndCreationUsesExplicitCollectionUID() throws {
        let ops: [[String: Any]] = [["op": "clippings", "uid": "collection", "title": "Research"],
                                   ["op": "clipping", "uid": "card", "collection": "collection", "excerpt": "Made-up words", "source": source, "comment": "My comment"]]
        let preview = run(ops, dryRun: true)
        XCTAssertTrue(preview.problems.isEmpty, "\(preview.problems)")
        XCTAssertEqual(preview.outcomes.map(\.status), ["would", "would"])
        XCTAssertTrue(try model.actions.clippingCollections().isEmpty)
        let applied = run(ops)
        XCTAssertTrue(applied.problems.isEmpty, "\(applied.problems)")
        let created = try XCTUnwrap(model.actions.clipping("card"))
        XCTAssertEqual(created.excerpt, "Made-up words")
        XCTAssertEqual(applied.outcomes.last?.made["clipping"], created.uid)
        XCTAssertEqual(try model.actions.clippingCommentHeads("card").first?.comment, "My comment")
    }
    func testEntireBatchChecksBeforeMakingAnything() throws {
        let result = run([["op": "clippings", "uid": "collection", "title": "Research"],
                          ["op": "clipping", "uid": "card", "collection": "missing", "excerpt": "Words", "source": source]])
        XCTAssertFalse(result.problems.isEmpty)
        XCTAssertTrue(try model.actions.clippingCollections().isEmpty)
    }
    func testMoveRankTrashRestoreAndCommentBase() throws {
        let a = try model.actions.makeClippingCollection(uid: "a", title: "First")
        let b = try model.actions.makeClippingCollection(uid: "b", title: "Second")
        let src = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: source))
        let card = try model.actions.keepClipping(uid: "card", collection: a.uid, excerpt: "Excerpt", source: src, comment: "First comment")
        let head = try XCTUnwrap(try model.actions.clippingCommentHeads(card.uid).first)
        let edit = run([["op": "clipping", "uid": card.uid, "action": "edit", "comment": "Second comment", "base": head.uid]])
        XCTAssertTrue(edit.problems.isEmpty, "\(edit.problems)")
        XCTAssertFalse(run([["op": "clipping", "uid": card.uid, "action": "edit", "comment": "Stale", "base": head.uid]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "clipping", "uid": card.uid, "action": "move", "collection": b.uid, "rank": 7]]).problems.isEmpty)
        XCTAssertEqual(card.collectionUID, b.uid); XCTAssertEqual(card.rank, 7)
        XCTAssertTrue(run([["op": "clipping", "uid": card.uid, "action": "trash"]]).problems.isEmpty)
        XCTAssertNotNil(card.deletedAt)
        XCTAssertTrue(run([["op": "clipping", "uid": card.uid, "action": "restore"]]).problems.isEmpty)
        XCTAssertNil(card.deletedAt)
        XCTAssertTrue(run([["op": "clippings", "uid": b.uid, "action": "edit", "title": "Renamed", "introduction": "My words"]]).problems.isEmpty)
        XCTAssertEqual(b.title, "Renamed"); XCTAssertEqual(b.introduction, "My words")
        XCTAssertTrue(run([["op": "clippings", "uid": b.uid, "action": "trash"]]).problems.isEmpty)
        XCTAssertTrue(run([["op": "clippings", "uid": b.uid, "action": "restore"]]).problems.isEmpty)
        XCTAssertEqual(try model.actions.clippingCommentHeads(card.uid).first?.comment, "Second comment")
    }
    func testUnknownFieldsBooleansAndRepeatedTargetsRefuse() throws {
        XCTAssertFalse(run([["op": "clippings", "uid": "c", "title": "Research", "rank": true]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "clippings", "uid": "c", "title": "Research", "deleteForever": true]]).problems.isEmpty)
        XCTAssertFalse(run([["op": "clippings", "uid": "c", "title": "Research"], ["op": "clippings", "uid": "c", "action": "trash"]]).problems.isEmpty)
        XCTAssertTrue(try model.actions.clippingCollections().isEmpty)
    }
    func testExplicitCommentRetryKeepsBothHeadsAndRejectsUnknownBases() throws {
        let c = try model.actions.makeClippingCollection(title: "Research")
        let src = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: source))
        let card = try model.actions.keepClipping(collection: c.uid, excerpt: "Invented words", source: src, comment: "Original")
        let base = try XCTUnwrap(try model.actions.clippingCommentHeads(card.uid).first).uid
        try model.actions.changeClipping(card, comment: "Remote comment", base: base)
        var op: [String: Any] = ["op": "clipping", "uid": card.uid, "action": "edit", "comment": "Recovered writing", "base": base]
        XCTAssertFalse(run([op]).problems.isEmpty)
        op["preserveBranch"] = true
        XCTAssertTrue(run([op], dryRun: true).problems.isEmpty)
        XCTAssertEqual(try model.actions.clippingCommentHeads(card.uid).count, 1)
        XCTAssertTrue(run([op]).problems.isEmpty)
        XCTAssertEqual(Set(try model.actions.clippingCommentHeads(card.uid).map(\.comment)), ["Remote comment", "Recovered writing"])
        op["base"] = "unknown"
        XCTAssertFalse(run([op]).problems.isEmpty)
        op["base"] = base; op["preserveBranch"] = 1
        XCTAssertFalse(run([op]).problems.isEmpty)
    }

    func testAliasAndCompleteCardIDCannotMutateSameTargetTwice() throws {
        let c = try model.actions.makeClippingCollection(title: "Research")
        let src = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: source))
        let card = try model.actions.keepClipping(uid: "short-id", collection: c.uid, excerpt: "Zebra", source: src)
        let result = run([["op": "clipping", "uid": "short-id", "action": "rank", "rank": 1],
                          ["op": "clipping", "uid": card.uid, "action": "rank", "rank": 2]])
        XCTAssertFalse(result.problems.isEmpty)
        XCTAssertEqual(card.rank, 0)
    }

}
