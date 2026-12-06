import SwiftData
import XCTest

@MainActor final class ClippingsTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext, device: "Test")
    }
    func source() -> ClippingSource {
        let anchor = Anchor(resource: "book:invented", book: "invented", chapter: 2, start: 3, end: 3,
                            sourceHash: "synthetic", quote: "Made-up excerpt", startOffset: 0, endOffset: 15)
        return ClippingSource(resource: anchor.resource, title: "Invented Work", author: "A. Writer", place: "Section Two", anchor: anchor,
                              related: ClippingPassage(book: "Example", chapter: 1, start: 1, end: 2))
    }
    func testParagraphCapturesKeepEachSurfaceExcerptAndSource() throws {
        let collection = try actions.makeClippingCollection(title: "Invented research")
        let sources = [
            ClippingSource.commentary(source: "invented", title: "Invented Commentary", book: "Example", chapter: 1, start: 2, end: 2),
            source(),
            ClippingSource(kind: "article", resource: "library:invented", title: "Invented Article", place: "An entry", key: "entry"),
            ClippingSource(kind: "sermon", resource: "sermons:spurgeon", title: "Invented Sermon", place: "Paragraph four", key: "123", paragraph: 3),
            ClippingSource(kind: "vault", resource: "vault:invented", title: "Invented Vault Note", place: "Paragraph five", key: "invented.md", paragraph: 4),
            ClippingSource(kind: "lexicon", resource: "library:invented", title: "Invented Lexicon", place: "A word", key: "G0001"),
            ClippingSource(kind: "language", resource: "library:invented", title: "Invented Grammar", place: "An entry", key: "entry")
        ]
        for original in sources {
            var words = "Invented \(original.kind) words.\nA second invented line."
            var currentSource = original
            let first = ClippingCapture.paragraph(words: words, source: currentSource, selectedWords: nil)
            // A later reference-page change cannot replace the open sheet's payload.
            words = "Different words on the next page"; currentSource.title = "Another work"
            XCTAssertEqual(first.words, "Invented \(original.kind) words.\nA second invented line.")
            XCTAssertEqual(first.source, original)
            let card = try actions.keepClipping(collection: collection.uid, excerpt: first.words, source: first.source)
            XCTAssertEqual(card.excerpt, first.words); XCTAssertEqual(card.source, original)
            // Cancel and another tap need a new presentation with the actual latest paragraph.
            let reopened = ClippingCapture.paragraph(words: words, source: currentSource, selectedWords: nil)
            XCTAssertNotEqual(reopened.id, first.id)
            XCTAssertEqual(reopened.words, words); XCTAssertEqual(reopened.source, currentSource)
        }
        XCTAssertEqual(try actions.clippings(collection.uid).count, sources.count)
    }

    func testParagraphCaptureOnlyUsesSelectionFromItsOwnWords() {
        let words = "Invented opening. Selected   words here."
        let selected = ClippingCapture.paragraph(words: words, source: source(), selectedWords: "selected words")
        XCTAssertEqual(selected.words, "Selected   words")
        XCTAssertEqual(selected.source, source())
        // The Mac's first responder may instead be a note or collection field.
        for unrelated in [nil, "Words from another editor", " \n "] {
            XCTAssertEqual(ClippingCapture.paragraph(words: words, source: source(), selectedWords: unrelated).words, words)
        }
    }
    func testOptionalSourceMetadataDecodesAndReaderLocatorIsRetained() throws {
        let row: [String: Any] = ["kind": "article", "resource": "library:invented", "title": "Dictionary", "key": "ENTRY"]
        let value = try JSONDecoder().decode(ClippingSource.self, from: JSONSerialization.data(withJSONObject: row))
        XCTAssertEqual(value.author, ""); XCTAssertEqual(value.paragraph, 0)
        XCTAssertNoThrow(try value.checked())
        let fromReader = try JSONDecoder().decode(ClippingSource.self, from: JSONEncoder().encode(source()))
        XCTAssertEqual(fromReader, source())
    }

    func testTrashAndRestoreRetainCardsSourceAndComments() throws {
        let c = try actions.makeClippingCollection(title: "Research")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Made-up excerpt", source: source(), comment: "My comment")
        try actions.changeClippingCollection(c, removed: true)
        XCTAssertNotNil(c.deletedAt)
        XCTAssertEqual(try actions.clippings(c.uid).count, 1)
        XCTAssertNil(card.deletedAt)
        XCTAssertThrowsError(try actions.keepClipping(collection: c.uid, excerpt: "Other", source: source()))
        try actions.changeClippingCollection(c, removed: false)
        try actions.changeClipping(card, removed: true)
        XCTAssertThrowsError(try actions.changeClipping(card, comment: "Hidden edit", base: try actions.clippingCommentHeads(card.uid).first?.uid))
        try actions.changeClipping(card, removed: false)
        XCTAssertNil(card.deletedAt)
        XCTAssertEqual(card.source, source())
        XCTAssertEqual(try actions.clippingCommentHeads(card.uid).first?.comment, "My comment")
        XCTAssertTrue(actions.fetch(HistoryEvent.self).contains { $0.kind == "clipping-restored" })
    }
    func testReorderRejectsStaleMembershipAndMoveAppends() throws {
        let c = try actions.makeClippingCollection(title: "First"), d = try actions.makeClippingCollection(title: "Second")
        let a = try actions.keepClipping(collection: c.uid, excerpt: "A", source: source())
        let b = try actions.keepClipping(collection: c.uid, excerpt: "B", source: source())
        try actions.reorderClippings(c.uid, ids: [b.uid, a.uid])
        XCTAssertEqual(try actions.clippings(c.uid).map(\.uid), [b.uid, a.uid])
        XCTAssertThrowsError(try actions.reorderClippings(c.uid, ids: [a.uid]))
        XCTAssertEqual(try actions.clippings(c.uid).map(\.uid), [b.uid, a.uid])
        _ = try actions.keepClipping(collection: d.uid, excerpt: "C", source: source(), rank: 10)
        try actions.changeClipping(b, collection: d.uid)
        XCTAssertEqual(b.rank, 11)
        XCTAssertEqual(b.source, source())
        XCTAssertEqual(try actions.clippings(c.uid).map(\.uid), [a.uid])
    }
    func testCommentsRejectStaleEditsAndKeepConcurrentBranches() throws {
        let c = try actions.makeClippingCollection(title: "Research")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Excerpt", source: source(), comment: "Original")
        let old = try XCTUnwrap(try actions.clippingCommentHeads(card.uid).first)
        try actions.changeClipping(card, comment: "From Mac", base: old.uid)
        XCTAssertThrowsError(try actions.changeClipping(card, comment: "Unseen overwrite", base: old.uid))
        container.mainContext.insert(ClippingCommentRevision(clippingUID: card.uid, parentUID: old.uid, comment: "From iPad"))
        try container.mainContext.save()
        let heads = try actions.clippingCommentHeads(card.uid)
        XCTAssertEqual(Set(heads.map(\.comment)), ["From Mac", "From iPad"])
        try actions.changeClipping(card, comment: "Mac revised", base: try XCTUnwrap(heads.first { $0.comment == "From Mac" }).uid)
        XCTAssertEqual(Set(try actions.clippingCommentHeads(card.uid).map(\.comment)), ["Mac revised", "From iPad"])
        let document = try Clippings.markdown(c, cards: [card], actions: actions)
        XCTAssertTrue(document.contains("From iPad")); XCTAssertTrue(document.contains("Mac revised"))
    }
    func testInvalidSourcesAndRanksChangeNothing() throws {
        let c = try actions.makeClippingCollection(title: "Research")
        var bad = source(); bad.anchor?.end = 1
        XCTAssertThrowsError(try actions.keepClipping(collection: c.uid, excerpt: "Words", source: bad))
        XCTAssertThrowsError(try actions.keepClipping(collection: c.uid, excerpt: "Words", source: source(), rank: .nan))
        XCTAssertTrue(try actions.clippings(c.uid).isEmpty)
        XCTAssertThrowsError(try actions.changeClippingCollection(c, title: "", introduction: "Should not save"))
        XCTAssertEqual(c.introduction, "")
    }
    func testFullArchiveRoundTripAndRepeatImportPreserveTombstones() throws {
        let c = try actions.makeClippingCollection(title: "Research", introduction: "Introduction", rank: 4)
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Excerpt", source: source(), comment: "Comment", rank: 6)
        try actions.changeClipping(card, removed: true)
        try actions.changeClippingCollection(c, removed: true)
        let archive = try StudyExport.data(container.mainContext)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(archive, context: other.mainContext)
        XCTAssertEqual(report.clippings, 3)
        let restored = StudyActions(context: other.mainContext)
        let copy = try XCTUnwrap(restored.clipping(card.uid))
        XCTAssertEqual(copy.source, source()); XCTAssertNotNil(copy.deletedAt)
        XCTAssertNotNil(try restored.clippingCollection(c.uid)?.deletedAt)
        XCTAssertEqual(try restored.clippingCommentHeads(card.uid).first?.comment, "Comment")
        XCTAssertEqual(try WebImport.run(archive, context: other.mainContext).clippings, 0)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: archive) as? [String: Any])
        XCTAssertEqual((json["notes"] as? [Any])?.count, 0)
        XCTAssertEqual((json["highlights"] as? [Any])?.count, 0)
    }
    func testMalformedImportDoesNotPartiallyInsertCollections() throws {
        let c = try actions.makeClippingCollection(title: "Original")
        _ = try actions.keepClipping(collection: c.uid, excerpt: "Made-up", source: source(), comment: "Original")
        var section = try Clippings.exportRows(container.mainContext)
        var cards = try XCTUnwrap(section["cards"] as? [[String: Any]])
        cards[0]["collection_id"] = "missing"; section["cards"] = cards
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertThrowsError(try Clippings.importRows(section, context: fresh.mainContext))
        XCTAssertTrue(try fresh.mainContext.fetch(FetchDescriptor<ClippingCollection>()).isEmpty)
    }
    func testCyclicCommentsAndUnreadableTombstonesRefuseBeforeInsertion() throws {
        let c = try actions.makeClippingCollection(title: "Research")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "Words", source: source(), comment: "Original")
        var section = try Clippings.exportRows(container.mainContext)
        var comments = try XCTUnwrap(section["comments"] as? [[String: Any]])
        comments[0]["parent_id"] = comments[0]["id"]; section["comments"] = comments
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertThrowsError(try Clippings.importRows(section, context: fresh.mainContext))
        XCTAssertTrue(try fresh.mainContext.fetch(FetchDescriptor<ClippingCollection>()).isEmpty)
        section = try Clippings.exportRows(container.mainContext)
        var cards = try XCTUnwrap(section["cards"] as? [[String: Any]])
        cards[0]["deleted_at"] = "unreadable"; section["cards"] = cards
        XCTAssertThrowsError(try Clippings.importRows(section, context: fresh.mainContext))
        XCTAssertTrue(try fresh.mainContext.fetch(FetchDescriptor<Clipping>()).isEmpty)
        XCTAssertNil(card.deletedAt)
    }

    func testVerifiedFreshRestoreUnderstandsClippingsSection() throws {
        let c = try actions.makeClippingCollection(title: "Research")
        _ = try actions.keepClipping(collection: c.uid, excerpt: "Words", source: source(), comment: "Comment")
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertEqual(try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore).clippings, 3)
    }

    func testClippingsOnlyStudyGetsBothAutomaticBackupsAndVerifiedFreshRestore() async throws {
        XCTAssertFalse(Backups.hasStudy(container.mainContext))
        let c = try actions.makeClippingCollection(title: "Only clippings")
        XCTAssertTrue(Backups.hasStudy(container.mainContext), "An empty collection alone needs a backup")
        _ = try actions.keepClipping(collection: c.uid, excerpt: "Invented words", source: source(), comment: "My comment")
        let folder = FileManager.default.temporaryDirectory.appending(path: "clippings-backup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        Backups.runIfDue(container.mainContext, now: now, folder: folder)
        let worker = try XCTUnwrap(Backups.scheduleIfDue(container.mainContext, now: now.addingTimeInterval(86_400), folder: folder))
        await worker.value
        let copies = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(copies.count, 2)
        for file in copies {
            let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            XCTAssertEqual(try WebImport.run(Data(contentsOf: file), context: fresh.mainContext, mode: .verifiedFreshRestore).clippings, 3)
        }
    }

    func testMarkdownAndPrintKeepAttributionAndEscapeHTML() throws {
        let c = try actions.makeClippingCollection(title: "Research")
        let card = try actions.keepClipping(collection: c.uid, excerpt: "<script>Made-up words</script>\nMore words", source: source(), comment: "My comment")
        let markdown = try Clippings.markdown(c, cards: [card], actions: actions)
        XCTAssertTrue(markdown.contains("— Invented Work · A. Writer, Section Two"))
        XCTAssertTrue(markdown.contains("Related passage: Example 1:1–2"))
        XCTAssertTrue(markdown.contains("My comment"))
        let print = try Clippings.printable(c, cards: [card], actions: actions)
        XCTAssertFalse(print.contains("<script>")); XCTAssertTrue(print.contains("&lt;script&gt;"))
    }
}
