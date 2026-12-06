import SQLite3
import SwiftData
import XCTest

/// SermonIndex's preached sermons (lane content-sermonindex, docs/lanes/content-sermonindex.md): read
/// from their own `sermonindex.sqlite3` beside Spurgeon's, each its own Library item from "SermonIndex"
/// with its preacher as author, opening only in its own sermon tab keyed `sermons:sermonindex` from
/// every path, on the verses it cites and in Search › Sermons. Made-up sermons and preachers only.
@MainActor
final class SermonIndexTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]

    /// Two made-up sermons: a transcript on Romans 8 citing Romans 8:1 in its second paragraph, and a
    /// printed one citing it twice.
    static let talk = 10_000_123, printed = 10_000_456

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-sermonindex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        try SermonItemsTests.makeVault(in: folder)
        try SermonItemsTests.makeSpurgeon(in: folder)
        try Self.makeIndex(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-sermonindex-\(UUID().uuidString)")
        for key in LibraryTabTests.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for key in LibraryTabTests.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    static func makeIndex(in folder: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "sermonindex.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
              title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
              texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL,
              preacher TEXT NOT NULL, sid TEXT NOT NULL, source_url TEXT NOT NULL, transcript INTEGER NOT NULL);
            CREATE TABLE sermon_texts(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL);
            CREATE TABLE sermon_refs(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL);
            CREATE VIRTUAL TABLE sermons_fts USING fts5(title, body, content='', tokenize='porter unicode61');
            INSERT INTO sermon_texts VALUES(\(talk),'Romans',8000,8999);
            INSERT INTO sermon_refs VALUES(\(talk),'Romans',8001,8001,1),(\(printed),'Romans',8001,8001,0),(\(printed),'Romans',8001,8001,2);
            INSERT INTO sermons_fts(rowid,title,body) VALUES(\(talk),'Made-up Lanterns','A made-up opening.
            The lantern of a made-up point.'),(\(printed),'Made-up Bread','Plain made-up words.');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        let rows: [(Int, String, String, String, Int, String)] = [
            (talk, "Made-up Lanterns", "A. Made-up Preacher", #"[{"t":"p","s":["A made-up opening."]},{"t":"p","s":["The lantern of a made-up point."]}]"#, 1, "Transcribed from the recording by SermonIndex."),
            (printed, "Made-up Bread", "B. Other Preacher", #"[{"t":"p","s":["Plain made-up words."]},{"t":"p","s":["More."]},{"t":"p","s":["Last."]}]"#, 0, ""),
        ]
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO sermons VALUES(?,NULL,'',0,?,NULL,NULL,?,NULL,'','Romans 8',?,321,?,?,?,?)", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (id, title, preacher, json, transcript, occasion) in rows {
            let body = try SermonsTests.zlib(json)
            sqlite3_reset(statement)
            sqlite3_bind_int64(statement, 1, Int64(id))
            sqlite3_bind_text(statement, 2, title, -1, transient)
            sqlite3_bind_text(statement, 3, occasion, -1, transient)
            _ = body.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32(body.count), transient) }
            sqlite3_bind_text(statement, 5, preacher, -1, transient)
            sqlite3_bind_text(statement, 6, "sid-\(id)", -1, transient)
            sqlite3_bind_text(statement, 7, "https://example.invalid/\(id)/", -1, transient)
            sqlite3_bind_int64(statement, 8, Int64(transcript))
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        }
    }

    func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder), sermons: Sermons(folder: folder),
                             classicBooks: Books(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: folder.appending(path: "none")),
                                           traditions: LibraryTabTests.traditions, kinds: Catalog.Kinds.load(Data("{}".utf8)))
        return model
    }

    static var talkPage: Reading.PageID { Reading.PageID(book: SermonIndex.book, key: SermonIndex.book.id, number: talk) }

    func testAnIdPicksItsFile() {
        XCTAssertEqual(Sermons.book(of: 7), ReadingShelf.spurgeon)
        XCTAssertEqual(Sermons.book(of: Self.talk), SermonIndex.book)
        XCTAssertEqual(Sermons.page(of: Self.talk), Self.talkPage)
        XCTAssertEqual(SermonIndex.book.resource, "sermons:sermonindex")
        let id = SermonItems.id(Self.talkPage)
        XCTAssertEqual(id, "preached:sermons:sermonindex#\(Self.talk)")
        XCTAssertEqual(SermonItems.page(id), Self.talkPage)
    }

    func testEachSermonIsAWorkFromSermonIndexBesideSpurgeons() throws {
        let model = try makeModel()
        let works = model.catalog
        let talk = try XCTUnwrap(works.first { $0.id == SermonItems.id(Self.talkPage) })
        XCTAssertEqual([talk.title, talk.author, talk.from], ["Made-up Lanterns", "A. Made-up Preacher", SermonIndex.name])
        XCTAssertEqual(talk.kind, .sermons)
        XCTAssertEqual(talk.sermonPage, Self.talkPage)
        XCTAssertEqual(works.filter { $0.from == SermonIndex.name }.count, 2)
        XCTAssertEqual(works.filter { $0.from == SermonItems.spurgeon }.map(\.title), ["Made-up Mercy (No. 101)", "Made-up Grace (No. 102)"],
                       "Spurgeon's own list unchanged")
        XCTAssertEqual(Catalog.sermonSources(works).map(\.name), ["Made-up Feed", SermonItems.spurgeon, SermonIndex.name])
        // Spurgeon's reads stay his: his count, contents and search never hold theirs.
        XCTAssertEqual(model.sermons.count, 2)
        XCTAssertEqual(model.sermons.allCards().count, 2)
        XCTAssertTrue(model.shelf.contents(SermonIndex.book, under: nil).isEmpty, "a source, never a book with contents")
        XCTAssertEqual(model.shelf.books(.sermons).map(\.title), [SermonItems.spurgeon, SermonIndex.name])
    }

    func testItsPageNamesThePreacherAndSourceAndRefusesTheOtherFile() throws {
        let model = try makeModel()
        let page = try XCTUnwrap(model.shelf.page(Self.talkPage))
        XCTAssertEqual(page.bookTitle, SermonIndex.name)
        XCTAssertEqual(page.author, "A. Made-up Preacher")
        XCTAssertEqual(page.title, "Made-up Lanterns")
        XCTAssertEqual(page.paragraphs.first?.text, "Transcribed from the recording by SermonIndex.")
        XCTAssertTrue(page.credit.contains("SermonIndex.net"))
        XCTAssertNil(page.previous)
        XCTAssertNil(page.next)
        // One id, one file: never Spurgeon's book at one of theirs, nor theirs at one of his.
        let wrong = Reading.PageID(book: ReadingShelf.spurgeon, key: "spurgeon", number: Self.talk)
        XCTAssertNil(model.shelf.page(wrong))
        XCTAssertNil(model.shelf.pageTitle(wrong))
        XCTAssertNil(model.shelf.page(Reading.PageID(book: SermonIndex.book, key: SermonIndex.book.id, number: 1)))
    }

    /// Every open of one of theirs is its own sermon tab keyed sermons:sermonindex, never Spurgeon's book.
    func testEveryOpenIsItsOwnSermonTab() throws {
        let tab = SermonItems.id(Self.talkPage)
        func check(_ model: AppModel, _ why: String) throws {
            XCTAssertTrue(model.tiles.contains(tab), why)
            XCTAssertEqual(try XCTUnwrap(model.session(tab: tab), why).book, SermonIndex.book, why)
            XCTAssertNil(model.session(tab: ReadingShelf.spurgeon.resource), why)
            XCTAssertFalse(model.tiles.contains(SermonIndex.book.resource), "\(why): never a SermonIndex book tab")
        }
        // The Library's work.
        var model = try makeModel()
        model.open(try XCTUnwrap(model.catalog.first { $0.id == tab }))
        try check(model, "the Library")
        // The Sermons group and an Everything row: a library page of a bare id, at a paragraph.
        model = try makeModel()
        model.libraryOpening = .sermon(Self.talk, at: 1)
        try check(model, "the Sermons group")
        XCTAssertEqual(model.session(tab: tab)?.scrollParagraph, 3, "at the cited paragraph (after the transcript's note)")
        model = try makeModel()
        XCTAssertTrue(model.openInReader(.sermon(Self.talk, at: nil)))
        try check(model, "an Everything row")
        // A search hit.
        model = try makeModel()
        model.openSermonHit(.sermonIndex(id: Self.talk, block: 1))
        try check(model, "Search › Sermons")
        // The source opened as a book, and Continue reading: the sermon he was on.
        model = try makeModel()
        model.openBook(SermonIndex.book)
        XCTAssertTrue(model.tiles.contains(SermonItems.id(Reading.PageID(book: SermonIndex.book, key: "sermonindex", number: Self.talk))) ||
                      model.tiles.contains(SermonItems.id(Reading.PageID(book: SermonIndex.book, key: "sermonindex", number: Self.printed))))
        XCTAssertFalse(model.tiles.contains(SermonIndex.book.resource))
        model = try makeModel()
        model.openSermonTab(Self.talkPage)
        let place = try XCTUnwrap(model.readingPlace(SermonIndex.book))
        XCTAssertEqual(model.placeSermon(place), Self.talkPage)
        XCTAssertEqual(model.placeTitles(place)?.title, "Made-up Lanterns")
        XCTAssertEqual(model.placeTitles(place)?.detail, SermonIndex.name)
        model.closeReaderTab(tab)
        model.continueReading(place)
        try check(model, "Continue reading")
    }

    func testOnTheVersesTheyCite() throws {
        let sermons = Sermons(folder: folder)
        let rows = sermons.citing(book: "Romans", chapter: 8).filter { $0.work.hasPrefix(SermonIndex.book.resource) }
        XCTAssertEqual(Set(rows.map(\.work)), ["sermons:sermonindex/A. Made-up Preacher", "sermons:sermonindex/B. Other Preacher"],
                       "one work per preacher")
        XCTAssertEqual(Set(rows.map(\.byline)), [SermonIndex.name])
        let spread = CitationSpread.spread(rows, chapter: 8)
        XCTAssertEqual(spread.works.map(\.name).sorted(), ["A. Made-up Preacher’s sermons", "B. Other Preacher’s sermons"])
        let sources = Citations.Sources(library: OpenLibrary(folder: folder), sermons: sermons, vault: VaultData(folder: folder),
                                        books: Books(folder: folder), commentaries: [])
        let entries = Citations.indexEntries("Romans", 8, 1, 1, sources, 6)
        XCTAssertEqual(entries.map(\.name), ["Preached on these verses", "Sermons citing them"])
        XCTAssertEqual(entries.map(\.byline), ["SermonIndex · A. Made-up Preacher", "SermonIndex · B. Other Preacher"])
        XCTAssertEqual(entries.last?.items.first?.open, .page(.sermon(Self.printed, at: 0)))
        let group = try XCTUnwrap(Citations.sermons("Romans", 8, 1, 1, sources, 6))
        XCTAssertTrue(group.entries.contains { $0.id == "sermonindex-on" })
        // The passage filter's item for a citing row is the sermon's own (LibraryPage.Citing maps it so).
        let item = try XCTUnwrap(rows.first { $0.item == "sermon-\(Self.talk)" })
        XCTAssertEqual(SermonItems.id(Sermons.page(of: Int(item.item.dropFirst(7))!)), SermonItems.id(Self.talkPage))
    }

    func testSearchSermonsFindsThemAtTheParagraph() {
        let found = Sermons(folder: folder).index.hits("lantern")
        XCTAssertEqual(found.total, 1)
        XCTAssertEqual(found.hits.first?.place, .sermonIndex(id: Self.talk, block: 1))
        XCTAssertEqual(found.hits.first?.source, SermonIndex.name)
        XCTAssertEqual(found.hits.first?.line, "SermonIndex · A. Made-up Preacher")
        XCTAssertEqual(Sermons(folder: folder).hits("lantern").total, 0, "Spurgeon's search stays his")
    }

    func testTheFileGoesToTheIPad() {
        XCTAssertTrue(ReferenceSync.files.contains("sermonindex.sqlite3"))
        XCTAssertEqual(LibraryFiles.job("sermonindex.sqlite3"), "Books and sermons")
        XCTAssertEqual(LibraryFiles.label("sermonindex.sqlite3"), "SermonIndex’s sermons")
    }
}
