import SQLite3
import SwiftData
import XCTest

/// Lane BOOK (docs/lanes/book.md): a book opens as the whole iPhone page, a search opens at the words
/// its excerpt shows, a book can follow the Bible without leading it, the Bible tab reads its own Bible
/// whatever a book has selected, a passage searched in the Library opens a commentary there, a scanned
/// book keeps its page as a reading place, one book's copies are one book, and a linked commentary
/// follows its series. Against LibraryTabTests' made-up reference files and a made-up vault; none of
/// it is any book's text.
@MainActor
final class BookLaneTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]
    static let keys = LibraryTabTests.keys + ["bibleBeside"]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-booklane-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        try Self.makeVault(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-booklane-\(UUID().uuidString)")
        for key in Self.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for key in Self.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel(vault: Bool = false) throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: vault ? folder : empty), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: empty),
                                           traditions: LibraryTabTests.traditions)
        return model
    }

    let darby = Reading.BookID(kind: .commentary, id: "darby-made-up")
    let classic = Reading.BookID(kind: .classic, id: "made-up")
    let vaultCopy = Reading.BookID(kind: .vault, id: "A made-up treatise (An Author)")

    func paragraph(_ session: BookSession, containing words: String) throws -> Int {
        try XCTUnwrap(session.page?.paragraphs.firstIndex { $0.text.contains(words) }.map { $0 + 1 }, words)
    }

    // MARK: W1-06 The iPhone opens a book as the whole page

    func testABookOpensAsTheWholePageUnlessTheBibleBelowWasChosen() throws {
        XCTAssertFalse(try makeModel().bibleBeside, "with no choice kept, the book has the whole page")
        UserDefaults.standard.set(true, forKey: "bibleBeside")
        XCTAssertTrue(try makeModel().bibleBeside, "The Bible Below the Book, chosen, is kept")
    }

    // MARK: W1-28 A search result opens at its words

    func testASearchResultOpensAtTheWordsItsExcerptShows() throws {
        let model = try makeModel()
        // Both words are only in the comment on verse two; "darby" alone is in verse one's too.
        let found = model.shelf.search(darby, "darby two")
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found[0].snippet.contains("verse two"), "the excerpt is verse two's comment")
        model.openBook(darby, page: found[0].page)
        let session = try XCTUnwrap(model.currentBook)
        session.find("darby two", on: found[0].page, excerpt: found[0].snippet)
        XCTAssertEqual(session.selection?.start, try paragraph(session, containing: "on verse two"),
                       "opened at the excerpt's paragraph, not the first “Darby” on the page")
    }

    func testAPassageSearchedInTheLibraryOpensACommentaryThere() throws {
        let model = try makeModel()
        model.readingVerse = 1
        model.openLibrary()
        model.libraryFilter.text = "Example 1:2"
        model.open(try XCTUnwrap(model.catalog.first { $0.id == darby.resource }), library: true)
        let session = try XCTUnwrap(model.currentBook)
        XCTAssertEqual(session.pageID, .init(book: darby, key: "Example", number: 1), "the passage typed")
        XCTAssertEqual(session.page?.passage(at: session.scrollParagraph ?? 1)?.verse, 2, "at verse 2, not the Bible's verse 1")
    }

    // MARK: W1-72 Follows the Bible, never leading it

    func testABookThatFollowsTheBibleNeverMovesIt() throws {
        let model = try makeModel()
        model.openBook(darby, page: .init(book: darby, key: "Example", number: 1), placement: .beside)
        let session = try XCTUnwrap(model.openBooks.first { $0.book == darby })
        XCTAssertTrue(model.bibleShowing)
        XCTAssertEqual(session.follow, .bible, "a commentary opens following the Bible (the author, 2026-10-29)")
        let token = model.bibleScrollToken, verse = model.readingVerse
        model.bookRead(session, paragraph: try paragraph(session, containing: "on verse two"))
        XCTAssertEqual(model.bibleScrollToken, token, "scrolling it leaves the Bible where it is")
        XCTAssertEqual(model.readingVerse, verse)
        session.find("darby two", on: session.pageID, excerpt: nil)
        model.bookRead(session, paragraph: try paragraph(session, containing: "on verse two"))
        XCTAssertEqual(model.bibleScrollToken, token, "nor does a search in it")
        // It still turns with the Bible.
        session.go(to: session.pageID, paragraph: 1, following: true)
        session.topParagraph = 1
        session.movedAt = .distantPast
        model.launchedAt = .distantPast
        model.bibleRead(verse: 2)
        XCTAssertEqual(session.page?.passage(at: session.scrollParagraph ?? 1)?.verse, 2, "it follows the Bible")
        // Linked both ways still leads.
        model.setFollow(session, .both)
        session.movedAt = .now
        model.bookRead(session, paragraph: try paragraph(session, containing: "on verse one"))
        XCTAssertEqual(model.readingVerse, 1, "both ways, the book moves the Bible")
        XCTAssertGreaterThan(model.bibleScrollToken, token)
    }

    func testTheChosenFollowingIsKeptForTheWork() throws {
        let model = try makeModel()
        model.openBook(darby)
        XCTAssertEqual(model.currentBook?.follow, .bible, "a commentary's default")
        model.setFollow(try XCTUnwrap(model.currentBook), .both)
        model.closeBook(darby)
        model.openBook(darby)
        XCTAssertEqual(model.currentBook?.follow, .both, "opened again, it follows as chosen")
        let again = try makeModel()
        again.openBook(darby)
        XCTAssertEqual(again.currentBook?.follow, .both, "in another window too")
        again.setFollow(try XCTUnwrap(again.currentBook), .off)
        XCTAssertFalse(try XCTUnwrap(again.currentBook).linked)
    }

    func testClaudeOpensABookFollowingTheBible() throws {
        let model = try makeModel()
        let run = { (ops: [[String: Any]]) in
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "open Darby following the Bible", "ops": ops], name: "test", model: model)
        }
        let bad = run([["op": "open", "book": darby.resource, "link": "sideways"]])
        XCTAssertFalse(bad.problems.isEmpty, "a link it doesn't know is refused")
        let opened = run([["op": "open", "book": darby.resource, "link": "follow"]])
        XCTAssertTrue(opened.problems.isEmpty, "\(opened.problems)")
        XCTAssertEqual(model.currentBook?.follow, .bible)
        XCTAssertTrue(opened.outcomes.first?.detail.hasSuffix("· Follows the Bible") == true)
    }

    // MARK: W1-85 The Bible tab reads its Bible

    func testANewBibleTabShowsItsBibleWhileABookHoldsTheSelection() throws {
        let model = try makeModel()
        model.openBook(darby, placement: .beside)
        let session = try XCTUnwrap(model.openBooks.first)
        session.selection = .init(start: 1, end: 1, startOffset: 0, endOffset: 5)
        model.surface = session
        model.openBibleTab("bsb-made-up")
        XCTAssertTrue(model.message?.hasPrefix("MUB") == true)
        XCTAssertEqual(model.title(of: .bibleTab("bsb-made-up")), "MUB · Example 1", "the tab says the Bible it reads")
        let chapter = try XCTUnwrap(model.chapter)
        XCTAssertEqual(model.pageChapter(chapter).verses.first?.text, "Made-up words of verse one.", "and reads it")
    }

    func testMarkingKeepsToWhoseWordsAreSelected() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        model.openBook(darby, placement: .beside)
        let session = try XCTUnwrap(model.openBooks.first)
        model.selection = .init(start: 1, end: 1, startOffset: 0, endOffset: 4)
        session.selection = .init(start: 1, end: 1, startOffset: 0, endOffset: 5)
        model.surface = session
        XCTAssertEqual(model.selectedAnchor()?.resource, darby.resource, "the book's words while it holds the selection")
        model.surface = nil
        let onBible = try XCTUnwrap(model.selectedAnchor())
        XCTAssertEqual(onBible.resource, AppModel.studyBible, "BSB's words are marked on NASB95")
        XCTAssertEqual([onBible.start, onBible.end], [1, 1], "its whole verse")
        XCTAssertNotEqual(onBible.resource, "bsb-made-up")
    }

    // MARK: W1-29 A scanned book keeps its page

    func testAScannedBookOpensWhereItWasRead() throws {
        let model = try makeModel()
        XCTAssertNil(model.facsimileStart("made-up-scan", asked: nil), "never read: its first page")
        model.rememberFacsimilePage("made-up-scan", page: 41, label: "p. 40")
        XCTAssertEqual(model.facsimileStart("made-up-scan", asked: nil), 41, "where it was read")
        XCTAssertEqual(model.facsimileStart("made-up-scan", asked: 7), 7, "a page asked for wins")
        let place = try XCTUnwrap(model.readingPlace(uid: "facsimile:made-up-scan"))
        XCTAssertEqual(place.number, 41)
        XCTAssertEqual(place.title, "p. 40")
        XCTAssertTrue(model.catalogReading().opened["facsimile:made-up-scan"] != nil, "the Library knows it was opened")
    }

    // MARK: W1-65 One book, two copies

    func testTwoCopiesOfABookAreOneBook() throws {
        let model = try makeModel(vault: true)
        let work = try XCTUnwrap(model.catalog.first { $0.id == classic.resource })
        XCTAssertEqual(work.aliases, [vaultCopy.resource], "the vault's copy, its title differing only in case, is the one entry")
        // Read in both copies (two devices, say): the reading lists show the book once.
        model.openBook(classic)
        model.openBook(vaultCopy)
        XCTAssertEqual(model.readingPlaces().count, 1, "one row for the book, not one per copy")
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<ReadingPlace>()).count, 2, "both copies' places are kept")
        // Twin tabs are told apart, whatever the case of their titles.
        XCTAssertEqual(model.title(of: .book(vaultCopy)), "A made-up treatise · your vault")
        // Finished on the vault's copy: opening the Library's copy reopens the book.
        try model.actions.setFinished(vaultCopy.resource, finished: true)
        model.openBook(classic)
        XCTAssertFalse(model.isFinished(vaultCopy), "opening one copy on purpose reopens the book")
        // Finished from the book's one row: the book leaves the list, not just that copy.
        model.finishReading(vaultCopy)
        XCTAssertTrue(model.readingPlaces().isEmpty, "the other copy doesn't take the row")
        XCTAssertTrue(model.isFinished(classic) && model.isFinished(vaultCopy))
        // Claude's finishBook acts on the book too, not one copy.
        let run = { (ops: [[String: Any]]) in
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "take it up again", "ops": ops], name: "test", model: model)
        }
        let reopened = run([["op": "finishBook", "book": vaultCopy.resource, "finished": false]])
        XCTAssertTrue(reopened.problems.isEmpty, "\(reopened.problems)")
        XCTAssertFalse(model.isFinished(classic) || model.isFinished(vaultCopy), "both copies taken up again")
        XCTAssertTrue(run([["op": "finishBook", "book": classic.resource]]).problems.isEmpty)
        XCTAssertTrue(model.isFinished(classic) && model.isFinished(vaultCopy), "and both finished")
    }

    func testAVaultBooksChapterOpensInItsTabWithWhatWasMarkedThere() throws {
        let model = try makeModel(vault: true)
        // A highlight made on the chapter's page (the same resource and path a tab uses).
        let page = try XCTUnwrap(model.shelf.page(.init(book: vaultCopy, key: "03 Books/A made-up treatise (An Author)/01.md", number: 1)))
        try model.actions.highlight(try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, resource: vaultCopy.resource), color: "gold")
        model.vaultOpening = VaultData.Opening(id: 1, at: nil)
        let session = try XCTUnwrap(model.currentBook, "a reader tab, not a page")
        XCTAssertEqual(session.book, vaultCopy)
        XCTAssertEqual(session.pageID.key, "03 Books/A made-up treatise (An Author)/01.md")
        XCTAssertEqual(model.marks(onPage: try XCTUnwrap(session.page)).count, 1, "what was marked on the page shows in the tab")
        XCTAssertFalse(model.tiles.allTabs.contains { $0.hasPrefix("vaultDocument") })
        // A clipping of its second paragraph (kept by block) opens there.
        model.vaultOpening = VaultData.Opening(id: 1, at: nil, clippingBlock: 1)
        XCTAssertEqual(model.currentBook?.scrollParagraph, 2, "at the clipped paragraph, not the chapter's top")
    }

    // MARK: W1-61 A commentary's series

    func testALinkedCommentaryFollowsItsSeriesIntoABookItLacks() {
        XCTAssertEqual(CommentarySeries.partner(of: "expositors-greek", book: "Genesis", has: { $0 == "expositors-bible" }),
                       "expositors-bible", "the Expositor's Greek Testament goes on as the Expositor's Bible")
        XCTAssertNil(CommentarySeries.partner(of: "expositors-greek", book: "Genesis", has: { _ in false }))
        XCTAssertNil(CommentarySeries.partner(of: "jamieson-fausset-brown", book: "Genesis", has: { _ in true }), "no series")
        XCTAssertEqual(CommentarySeries.partner(of: "cambridge-greek", book: "Ruth", has: { $0 == "cambridge" }), "cambridge")
    }

    func testALinkedCommentarySaysWhenItHasNothingOnTheBook() throws {
        let model = try makeModel()
        model.openBook(darby, page: .init(book: darby, key: "Example", number: 1), placement: .beside)
        let session = try XCTUnwrap(model.openBooks.first { $0.book == darby })
        XCTAssertNil(model.missingHere(session))
        model.follow(session, to: PassageRef(book: "Nowhere", chapter: 1, verse: 1))
        XCTAssertEqual(model.missingHere(session), "Darby has nothing on Nowhere")
        model.follow(session, to: PassageRef(book: "Example", chapter: 1, verse: 1))
        XCTAssertNil(model.missingHere(session))
        model.follow(session, to: PassageRef(book: "Nowhere", chapter: 1, verse: 1))
        model.setFollow(session, .off)
        XCTAssertNil(model.missingHere(session), "Unlinked, it no longer follows anywhere")
        model.setFollow(session, .both)
        model.follow(session, to: PassageRef(book: "Nowhere", chapter: 1, verse: 1))
        session.go(to: session.pageID, paragraph: 1)
        XCTAssertNil(model.missingHere(session), "moved by the reader, the line goes")
    }

    // MARK: Fixtures (made up)

    /// A vault holding a copy of LibraryTabTests' classic book, titled in another case.
    static func makeVault(in folder: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "vault.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, grp TEXT NOT NULL,
              collection TEXT NOT NULL, title TEXT NOT NULL, author TEXT, date TEXT, url TEXT, duration TEXT,
              topics TEXT NOT NULL DEFAULT '[]', body TEXT NOT NULL, plain TEXT NOT NULL, words INTEGER NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE refs(doc INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              label TEXT NOT NULL, at INTEGER, excerpt TEXT NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE chunks(id INTEGER PRIMARY KEY, doc INTEGER NOT NULL, n INTEGER NOT NULL, at INTEGER, text TEXT NOT NULL, hash TEXT NOT NULL);
            CREATE VIRTUAL TABLE documents_fts USING fts5(title, plain, content='documents', content_rowid='id', tokenize='porter unicode61');
            INSERT INTO documents VALUES
              (1,'03 Books/A made-up treatise (An Author)/01.md','book','book','A made-up treatise (An Author)','Made-up first chapter',
               'An Author',NULL,NULL,NULL,'[]','Made-up prose of the vault copy.\n\nA second made-up paragraph, the one clipped.','Made-up prose of the vault copy',14,0);
            INSERT INTO documents_fts(documents_fts) VALUES('rebuild');
            INSERT INTO meta VALUES('vault','/nowhere'),('built_at','2026-10-29T12:00:00'),('refs','0'),('counts','{"book": 1}');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }
}
