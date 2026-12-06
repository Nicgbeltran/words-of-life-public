import SQLite3
import SwiftData
import XCTest

@MainActor final class ClippingSourceTests: XCTestCase {
    var container: ModelContainer!
    var folder: URL!
    var library: Library!
    var defaults: UserDefaults!
    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        folder = FileManager.default.temporaryDirectory.appending(path: "clipping-sources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "clipping-sources-\(UUID().uuidString)")!
        try sql(folder.appending(path: "library.sqlite3"), """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT);
            INSERT INTO sources VALUES('MADE','translation','Invented Translation','MADE','invented',2,0),
              ('writer','commentary','Invented Commentary','Writer','invented',1,1);
            INSERT INTO bible VALUES('MADE','Example',1,1,'Other invented wording.',NULL,NULL),
              ('MADE','Example',1,2,'These are different selected words.',NULL,NULL);
            INSERT INTO chapter_intros VALUES('writer','Example',1,'An invented overview of the whole chapter.');
            INSERT INTO comments VALUES('writer','Example',1,2,2,'An invented entry on the second verse.');
            """)
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        // The books these open are saved as the reader's tabs (BookSession.saveTabs, the standard
        // defaults); left there, Spurgeon's tab came back in the next class's model (BackSpotTests).
        for key in LibraryTabTests.keys { UserDefaults.standard.removeObject(forKey: key) }
    }
    func sql(_ file: URL, _ text: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, text, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }
    func model(vault: VaultData? = nil, sermons: Sermons? = nil) -> AppModel {
        AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                 reference: ReferenceData(folder: folder), vault: vault ?? VaultData(folder: folder),
                 openLibrary: OpenLibrary(folder: folder), sermons: sermons ?? Sermons(folder: folder),
                 classicBooks: Books(folder: folder), syntax: SyntaxData(folder: folder), meaning: Meaning(folder: folder, store: folder))
    }
    /// Spurgeon's sermons open in their reader tab (decision 115), not a sheet: the sermon open in
    /// it and the block of the paragraph it opened at.
    func openedSermon(_ model: AppModel) -> (id: Int, block: Int?)? {
        XCTAssertNil(model.libraryOpening, "The sermon went to the reader, not the look-up sheet")
        guard let session = model.openBooks.first(where: { $0.book == ReadingShelf.spurgeon }), let page = session.page else { return nil }
        return (page.id.number, session.scrollParagraph.flatMap { page.paragraph($0)?.block })
    }
    func testDisplayedTranslationClippingKeepsExactWordsOffsetsAndArchiveLocator() throws {
        let model = model()
        model.readBible("MADE")
        model.selection = .init(start: 2, end: 2, startOffset: 10, endOffset: 28)
        XCTAssertEqual(model.selectedAnchor()?.resource, "NASB95", "Annotations still use the study text")
        let source = try XCTUnwrap(model.selectedClippingSource())
        let anchor = try XCTUnwrap(source.anchor)
        XCTAssertEqual(anchor.resource, "MADE")
        XCTAssertEqual(anchor.quote, "different selected")
        XCTAssertEqual(anchor.startOffset, 10); XCTAssertEqual(anchor.endOffset, 28)
        XCTAssertEqual(source.title, "Invented Translation")
        let c = try model.actions.makeClippingCollection(title: "Research")
        let card = try model.actions.keepClipping(collection: c.uid, excerpt: anchor.quote, source: source)
        let data = try StudyExport.data(container.mainContext)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore)
        let copy = try XCTUnwrap(StudyActions(context: fresh.mainContext).clipping(card.uid))
        XCTAssertEqual(copy.excerpt, "different selected"); XCTAssertEqual(copy.source, source)
        model.readBible("NASB95")
        XCTAssertTrue(model.openClippingSource(try XCTUnwrap(copy.source), excerpt: copy.excerpt))
        XCTAssertEqual(model.pageBibleName, "MADE")
        XCTAssertEqual(model.selectedClippingSource()?.anchor?.quote, copy.excerpt)
    }
    func testNASBClippingSelectsSavedTranslationBeforeRestoringSubstring() throws {
        let model = model()
        model.readBible("NASB95")
        model.selection = .init(start: 2, end: 2, startOffset: 8, endOffset: 14)
        let source = try XCTUnwrap(model.selectedClippingSource())
        let words = try XCTUnwrap(source.anchor).quote
        model.readBible("MADE")
        XCTAssertNotEqual(model.selectedClippingSource()?.anchor?.quote, words)
        XCTAssertTrue(model.openClippingSource(source, excerpt: words))
        XCTAssertEqual(model.pageBibleName, "NASB95")
        XCTAssertEqual(model.readerOptions.bible, "")
        XCTAssertEqual(model.selectedClippingSource()?.anchor?.quote, words)
        XCTAssertEqual(model.selection?.startOffset, 8); XCTAssertEqual(model.selection?.endOffset, 14)
    }
    func testFullCommentarySpurgeonCaptureReopensSermonBlock() throws {
        let fixture = SermonsTests(); try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let words = try XCTUnwrap(fixture.sermons.sermon(4)).blocks[4].plain
        try sql(fixture.folder.appending(path: "sermons.sqlite3"), "UPDATE exposition_notes SET text='\(words.replacingOccurrences(of: "'", with: "''"))' WHERE verse=1")
        let shown = try XCTUnwrap(fixture.sermons.commentary(book: "Romans", chapter: 8, start: 1, end: 1))
        let comment = try XCTUnwrap(shown.comments.first)
        let source = ClippingSource.commentary(comment, source: shown.source, book: "Romans", chapter: 8)
        XCTAssertEqual(source.kind, "sermon"); XCTAssertEqual(source.paragraph, 4)
        let model = model(sermons: fixture.sermons)
        XCTAssertTrue(model.openClippingSource(source, excerpt: words))
        let opened = try XCTUnwrap(openedSermon(model), "Expected the sermon in its reader tab")
        XCTAssertEqual(opened.id, 4); XCTAssertEqual(opened.block, 4)
    }
    func testCommentaryEntryWinsOverChapterOverview() throws {
        let model = model()
        let source = ClippingSource.commentary(source: "writer", title: "Invented Commentary", book: "Example", chapter: 1, start: 2, end: 2)
        XCTAssertTrue(model.openClippingSource(source, excerpt: "invented entry on the second verse"))
        let session = try XCTUnwrap(model.openBooks.first)
        XCTAssertEqual(session.scrollParagraph, 3)
        XCTAssertEqual(session.page?.paragraph(3)?.text, "An invented entry on the second verse.")
        XCTAssertEqual(session.page?.paragraph(for: PassageRef(book: "Example", chapter: 1, verse: 2)), 1, "The old coverage fallback would select the overview")
    }
    func testRepeatedVaultExcerptKeepsSavedBlockAndRefusesAmbiguousRelocation() throws {
        let fixture = VaultDataTests(); try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let body = (0...20).map { $0 == 2 || $0 == 20 ? "Repeated invented words." : "Unique block \($0)." }.joined(separator: "\n\n")
        try fixture.run("vault.sqlite3", "UPDATE documents SET body='\(body)' WHERE id=1")
        let doc = try XCTUnwrap(fixture.vault.document(1))
        let model = model(vault: fixture.vault)
        var source = ClippingSource.vault(doc.card, paragraph: 20)
        XCTAssertTrue(model.openClippingSource(source, excerpt: "Repeated invented words"))
        XCTAssertEqual(model.vaultOpening?.clippingBlock, 20)
        source.paragraph = 1
        XCTAssertFalse(model.openClippingSource(source, excerpt: "Repeated invented words"))
        XCTAssertTrue(model.problem?.contains("more than one") == true)
    }
    func testRepeatedSermonExcerptKeepsSavedBlockAndRelocatesOnlyUniqueMatch() throws {
        let fixture = SermonsTests(); try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let blocks = (0...20).map { ["t": "p", "s": [$0 == 2 || $0 == 20 ? "Repeated invented words." : "Unique block \($0)."]] as [String: Any] }
        let json = String(decoding: try JSONSerialization.data(withJSONObject: blocks), as: UTF8.self)
        let data = try SermonsTests.zlib(json)
        var db: OpaquePointer?, statement: OpaquePointer?
        XCTAssertEqual(sqlite3_open(fixture.folder.appending(path: "sermons.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "UPDATE sermons SET body=? WHERE id=1", -1, &statement, nil), SQLITE_OK)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        let card = try XCTUnwrap(fixture.sermons.sermon(1)).card
        let model = model(sermons: fixture.sermons)
        var source = ClippingSource.sermon(card, paragraph: 20)
        XCTAssertTrue(model.openClippingSource(source, excerpt: "Repeated invented words"))
        XCTAssertEqual(try XCTUnwrap(openedSermon(model), "Expected a sermon").block, 20)
        source.paragraph = 1
        XCTAssertFalse(model.openClippingSource(source, excerpt: "Repeated invented words"))
        XCTAssertTrue(model.openClippingSource(source, excerpt: "Unique block 19"))
        XCTAssertEqual(try XCTUnwrap(openedSermon(model), "Expected a sermon").block, 19)
    }

    func testMultilineCommentaryEntryReopensAfterOverviewWithoutCrossingEntries() throws {
        let words = "First invented paragraph.\nSecond invented paragraph with **emphasis**."
        try sql(folder.appending(path: "library.sqlite3"), "UPDATE comments SET text='\(words)' WHERE verse=2")
        let model = model()
        let source = ClippingSource.commentary(source: "writer", title: "Invented Commentary", book: "Example", chapter: 1, start: 2, end: 2)
        XCTAssertTrue(model.openClippingSource(source, excerpt: words))
        let session = try XCTUnwrap(model.openBooks.first)
        XCTAssertEqual(session.scrollParagraph, 3)
        XCTAssertEqual(session.page?.paragraph(4)?.text, "Second invented paragraph with **emphasis**.")
        XCTAssertTrue(model.openClippingSource(source, excerpt: "paragraph. Second invented paragraph with emphasis"))
        XCTAssertFalse(model.openClippingSource(source, excerpt: "whole chapter. First invented paragraph"), "A label separates the overview from the entry")
    }

    func testCombinedSpurgeonExpositionReopensItsFirstBlock() throws {
        let fixture = SermonsTests(); try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let blocks: [[String: Any]] = [["t": "p", "s": ["Before the exposition."]],
            ["t": "h", "s": ["An exposition"]],
            ["t": "p", "s": ["First invented exposition paragraph."]],
            ["t": "p", "s": ["Second invented exposition paragraph."]]]
        try replaceSermonBody(fixture, id: 4, blocks: blocks)
        let words = "First invented exposition paragraph.\n\nSecond invented exposition paragraph."
        try sql(fixture.folder.appending(path: "sermons.sqlite3"), "UPDATE exposition_notes SET para=2,text='\(words)' WHERE verse=1")
        let shown = try XCTUnwrap(fixture.sermons.commentary(book: "Romans", chapter: 8, start: 1, end: 1))
        let comment = try XCTUnwrap(shown.comments.first)
        XCTAssertEqual(comment.text, words)
        let capture = ClippingCapture.paragraph(words: comment.text,
            source: .commentary(comment, source: shown.source, book: "Romans", chapter: 8), selectedWords: nil)
        let model = model(sermons: fixture.sermons)
        XCTAssertTrue(model.openClippingSource(capture.source, excerpt: capture.words))
        let opened = try XCTUnwrap(openedSermon(model), "Expected a sermon")
        XCTAssertEqual(opened.id, 4); XCTAssertEqual(opened.block, 2)
    }

    func testPlainVaultExcerptMatchesMarkdownWikilinksAndAdjacentParagraphs() throws {
        let fixture = VaultDataTests(); try fixture.setUpWithError()
        defer { try? fixture.tearDownWithError() }
        let body = "An earlier paragraph.\n\n**Invented bold** with [[Other note|linked words]] and [a label](https://example.invalid).\n\n_Second_ paragraph of the excerpt.\n\n# Next section\n\nOther writing."
        try fixture.run("vault.sqlite3", "UPDATE documents SET body='\(body)' WHERE id=1")
        let doc = try XCTUnwrap(fixture.vault.document(1))
        let source = ClippingSource.vault(doc.card, paragraph: 1)
        let plain = "Invented bold with linked words and a label.\nSecond paragraph of the excerpt."
        let model = model(vault: fixture.vault)
        XCTAssertTrue(model.openClippingSource(source, excerpt: plain))
        XCTAssertEqual(model.vaultOpening?.clippingBlock, 1)
        XCTAssertTrue(model.openClippingSource(source, excerpt: "**Invented bold** with [[Other note|linked words]] and [a label](https://example.invalid)."))
        XCTAssertEqual(model.vaultOpening?.clippingBlock, 1)
        XCTAssertFalse(model.openClippingSource(source, excerpt: "the excerpt. Other writing."), "Do not join over section boundaries")
    }

    private func replaceSermonBody(_ fixture: SermonsTests, id: Int, blocks: [[String: Any]]) throws {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: blocks), as: UTF8.self)
        let data = try SermonsTests.zlib(json)
        var db: OpaquePointer?, statement: OpaquePointer?
        XCTAssertEqual(sqlite3_open(fixture.folder.appending(path: "sermons.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        XCTAssertEqual(sqlite3_prepare_v2(db, "UPDATE sermons SET body=? WHERE id=?", -1, &statement, nil), SQLITE_OK)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32(data.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        sqlite3_bind_int64(statement, 2, Int64(id))
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    /// W1-43: a clipping's Markdown is drawn, not shown as marks, and its source reads in words.
    func testAClippingReadsAsItsWordsAndSource() {
        let text = Clippings.excerptText("Made up **bold** and _slanted_ words.")
        XCTAssertEqual(String(text.characters), "Made up bold and slanted words.")
        XCTAssertTrue(text.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        XCTAssertEqual(String(Clippings.excerptText("Line one\nline two").characters), "Line one\nline two")
        XCTAssertEqual(Clippings.sourceLine("A Made-up Commentary", place: "Example 1:2"), "From A Made-up Commentary, Example 1:2")
        XCTAssertEqual(Clippings.sourceLine(nil, place: nil), "Its source isn’t known")
    }
}
