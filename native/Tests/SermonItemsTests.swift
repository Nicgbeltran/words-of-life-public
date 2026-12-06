import SQLite3
import SwiftData
import XCTest

/// Every sermon its own item (lane sermon-items, docs/lanes/sermon-items.md): one Library work per
/// vault sermon and per Spurgeon sermon, with its own title, preacher and source; folded into one card
/// per source where other kinds show; its own tab, two from one source side by side, on its source's
/// own page so notes and ink keep their keys; Finished on one sermon its own, kept by an archive.
/// Made-up sermons only.
@MainActor
final class SermonItemsTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-sermonitems-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        try Self.makeVault(in: folder)
        try Self.makeSpurgeon(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-sermonitems-\(UUID().uuidString)")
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

    func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: folder), openLibrary: OpenLibrary(folder: folder), sermons: Sermons(folder: folder),
                             classicBooks: Books(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: folder.appending(path: "none")),
                                           traditions: LibraryTabTests.traditions, kinds: Catalog.Kinds.load(Data(#"{"names": {"Tim Keller": "Timothy Keller"}}"#.utf8)))
        return model
    }

    static let gospel = Reading.BookID(kind: .vault, id: "Made-up Feed")
    static let first = Reading.PageID(book: gospel, key: "06 Media/Made-up Feed/a.md", number: 1)
    static let second = Reading.PageID(book: gospel, key: "06 Media/Made-up Feed/b.md", number: 1)

    func testIdsAndTitles() {
        let id = SermonItems.id(Self.first)
        XCTAssertEqual(id, "preached:vault:Made-up Feed#06 Media/Made-up Feed/a.md")
        XCTAssertEqual(SermonItems.page(id), Self.first)
        let spurgeon = Reading.PageID(book: ReadingShelf.spurgeon, key: "spurgeon", number: 7)
        XCTAssertEqual(SermonItems.page(SermonItems.id(spurgeon)), spurgeon)
        XCTAssertNil(Reading.BookID(resource: id), "never read as a book (one letter from sermons:)")
        XCTAssertNil(SermonItems.page("preached:book:made-up#1"), "only a vault's or Spurgeon's sermon")
        XCTAssertNil(SermonItems.page("sermons:spurgeon"))
        XCTAssertNil(ReaderTab(id: id).flatMap { if case .book = $0 { $0 } else { nil } })
        XCTAssertEqual(ReaderTab(id: id), .sermon(Self.first))
        XCTAssertEqual(SermonItems.tidy("A Made-up Joy – Tim Keller [Sermon]").title, "A Made-up Joy")
        XCTAssertEqual(SermonItems.tidy("A Made-up Joy – Tim Keller [Sermon]").preacher, "Tim Keller")
        XCTAssertEqual(SermonItems.tidy("Made-up Rest  - Psalm 4 by Tim Keller [A Series]").title, "Made-up Rest - Psalm 4")
        XCTAssertEqual(SermonItems.tidy("Made-up Rest  - Psalm 4 by Tim Keller [A Series]").preacher, "Tim Keller")
        XCTAssertNil(SermonItems.tidy("Jesus – The Good Shepherd").preacher, "no feed tag: the title keeps its words")
        XCTAssertEqual(SermonItems.tidy("Jesus – The Good Shepherd").title, "Jesus – The Good Shepherd")
        XCTAssertEqual(SermonItems.cleanName("Dave Made-up; 1 Kings 22"), "Dave Made-up")
        XCTAssertEqual(SermonItems.cleanName("Nathan_Madeup"), "Nathan Madeup")
    }

    func testEachSermonIsAWorkFoldedWhereOtherKindsShow() throws {
        let model = try makeModel()
        let works = model.catalog
        XCTAssertNil(works.first { $0.id == Self.gospel.resource }, "a collection is no longer a work")
        XCTAssertNil(works.first { $0.id == ReadingShelf.spurgeon.resource })
        let a = try XCTUnwrap(works.first { $0.id == SermonItems.id(Self.first) })
        XCTAssertEqual([a.title, a.author, a.from], ["A Made-up Joy", "Timothy Keller", "Made-up Feed"])
        XCTAssertEqual(a.kind, .sermons)
        XCTAssertEqual(a.sermonPage, Self.first)
        XCTAssertNil(a.book, "never its source's book: Finished on it isn't the collection's")
        let b = try XCTUnwrap(works.first { $0.id == SermonItems.id(Self.second) })
        XCTAssertEqual(b.author, "Timothy Keller", "an unnamed sermon of a one-preacher source is that preacher's")
        let spurgeon = works.filter { $0.from == SermonItems.spurgeon }
        XCTAssertEqual(spurgeon.map(\.title), ["Made-up Mercy (No. 101)", "Made-up Grace (No. 102)"])
        XCTAssertEqual(spurgeon.first?.author, "C. H. Spurgeon")
        // Folded: one card for each source, standing where its first sermon stood.
        let folded = Catalog.foldingSermons(works)
        let cards = folded.filter { if case .from = $0.opens { true } else { false } }
        XCTAssertEqual(cards.map(\.title), ["Made-up Feed", SermonItems.spurgeon])
        XCTAssertEqual(cards.map(\.size), ["2 sermons", "2 sermons"])
        XCTAssertEqual(folded.count, works.count - 4 + 2)
        XCTAssertEqual(Catalog.sermonSources(works).map(\.preacher), ["Timothy Keller", "C. H. Spurgeon"])
        // Listed one by one only where asked for.
        XCTAssertFalse(Catalog.listsSermons(Catalog.Filter()))
        XCTAssertFalse(Catalog.listsSermons(Catalog.Filter(status: .notStarted)))
        XCTAssertTrue(Catalog.listsSermons(Catalog.Filter(kind: .sermons)))
        XCTAssertTrue(Catalog.listsSermons(Catalog.Filter(status: .upNext)))
        XCTAssertTrue(Catalog.listsSermons(Catalog.Filter(text: "joy")))
        // From one source, and said so.
        var filter = Catalog.Filter(kind: .sermons)
        filter.from = "Made-up Feed"
        XCTAssertEqual(works.filter { Catalog.matches($0, filter, reading: .init()) }.count, 2)
        XCTAssertEqual(Catalog.summary(filter, tradition: nil, about: nil), "Sermons · From Made-up Feed")
        // A source's card opens the Sermons kind from it.
        model.open(try XCTUnwrap(cards.first))
        XCTAssertEqual(model.libraryFilter, Catalog.Filter(kind: .sermons, from: "Made-up Feed"))
    }

    func testEachSermonInItsOwnTabTwoSideBySideOnItsSourcesPage() throws {
        let model = try makeModel()
        model.openSermonTab(Self.first)
        model.openSermonTab(Self.second)
        let (a, b) = (SermonItems.id(Self.first), SermonItems.id(Self.second))
        XCTAssertTrue(model.tiles.contains(a))
        XCTAssertTrue(model.tiles.contains(b), "two sermons from one source, two tabs")
        let sa = try XCTUnwrap(model.session(tab: a)), sb = try XCTUnwrap(model.session(tab: b))
        XCTAssertFalse(sa === sb)
        XCTAssertEqual(sa.book, Self.gospel, "the source's own page: notes, ink and page writing keep their keys")
        XCTAssertEqual(sa.page?.id, Self.first)
        XCTAssertEqual(sb.page?.id, Self.second)
        XCTAssertEqual(model.currentBook?.tabID, b)
        // Pinned: it never turns to another of the source's sermons; that one comes forward in its own tab.
        model.close(.sermon(Self.second))
        sa.go(to: Self.second, jump: true)
        XCTAssertEqual(sa.pageID, Self.first)
        XCTAssertEqual(model.session(tab: b)?.pageID, Self.second, "the next sermon opened in a tab of its own")
        let sb2 = try XCTUnwrap(model.session(tab: b))
        // Its tab is titled with the sermon.
        XCTAssertEqual(model.title(of: .sermon(Self.first)), "A Made-up Joy")
        // The source's own book tab is another session, never one of the sermons'.
        model.openBook(Self.gospel)
        XCTAssertTrue(model.tiles.contains(Self.gospel.resource))
        let book = try XCTUnwrap(model.session(tab: Self.gospel.resource))
        XCTAssertFalse(book === sa || book === sb2)
        // Closing one sermon leaves the other and the book.
        model.close(.sermon(Self.first))
        XCTAssertNil(model.session(tab: a))
        XCTAssertNotNil(model.session(tab: b))
        XCTAssertNotNil(model.session(tab: Self.gospel.resource))
        XCTAssertFalse(model.tiles.contains(a))
        // Saved and brought back as it was (non-front sermon tab restores its pageID lazily and loads on select).
        model.saveTabs()
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertNotNil(again.session(tab: b))
        XCTAssertEqual(again.session(tab: b)?.pageID, Self.second)
        again.select(.sermon(Self.second))
        XCTAssertEqual(again.session(tab: b)?.page?.id, Self.second)
    }

    func testFinishedOnOneSermonIsItsOwnAndAnArchiveKeepsIt() throws {
        let model = try makeModel()
        model.openSermonTab(Self.first)
        let id = SermonItems.id(Self.first), other = SermonItems.id(Self.second)
        var reading = model.catalogReading()
        let work = try XCTUnwrap(model.catalog.first { $0.id == id })
        XCTAssertTrue(reading.isReading(work), "the source's place is on it")
        XCTAssertFalse(reading.isReading(try XCTUnwrap(model.catalog.first { $0.id == other })))
        model.finishSermon(Self.first)
        XCTAssertTrue(model.actions.isFinished(id))
        XCTAssertFalse(model.actions.isFinished(other), "its neighbour untouched")
        XCTAssertFalse(model.actions.isFinished(Self.gospel.resource), "the source isn't Finished")
        reading = model.catalogReading()
        XCTAssertTrue(reading.isFinished(work))
        XCTAssertFalse(reading.isReading(work), "Finished, not Reading")
        // His place moves on to the next sermon: the finished one's own row never counts as opened.
        model.openSermonTab(Self.second)
        reading = model.catalogReading()
        XCTAssertNil(reading.opened[id], "a sermon's own row is never a place opened")
        XCTAssertTrue(reading.isReading(try XCTUnwrap(model.catalog.first { $0.id == other })))
        // Never a book's place: the reading lists leave it out.
        XCTAssertFalse(model.readingPlaces().contains { $0.uid == id })
        // An archive keeps it, and a restore brings it back.
        let data = try StudyExport.data(container.mainContext)
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: restored.mainContext, mode: .verifiedFreshRestore)
        XCTAssertTrue(StudyActions(context: restored.mainContext).isFinished(id))
        // Opened again on purpose: taken up again, its row kept.
        model.openSermonTab(Self.first)
        XCTAssertFalse(model.actions.isFinished(id))
        XCTAssertEqual(model.actions.readingPlaces(of: id).count, 1, "nothing deleted")
        XCTAssertEqual(model.actions.fetch(HistoryEvent.self).filter { $0.itemUID == id }.map(\.kind).sorted(), ["sermon-finished", "sermon-reopened"])
        // Claude's finishBook takes one sermon's id, its neighbours untouched, and refuses one the library lacks.
        let run = { (ops: [[String: Any]]) in
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "finish that sermon", "ops": ops], name: "test", model: model)
        }
        let done = run([["op": "finishBook", "book": other]])
        XCTAssertTrue(done.problems.isEmpty, "\(done.problems)")
        XCTAssertTrue(model.actions.isFinished(other))
        XCTAssertFalse(model.actions.isFinished(id))
        XCTAssertFalse(run([["op": "finishBook", "book": "preached:vault:Made-up Feed#06 Media/Made-up Feed/none.md"]]).problems.isEmpty)
        // And Up next holds one sermon by its own id.
        XCTAssertTrue(run([["op": "upNext", "work": id]]).problems.isEmpty)
        XCTAssertTrue(model.catalogReading().isUpNext(work))
    }

    /// His ink on a sermon's page (kept under the source's resource, the path and 1) shows in that
    /// sermon's tab, and a stroke drawn there is kept on that page, whatever page the source's own tab is on.
    func testInkOnASermonsPageShowsAndSavesInItsTab() throws {
        let model = try makeModel()
        let stroke = InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [1.5, 0.4, 0.5]], tool: "pen")
        let page = try XCTUnwrap(model.shelf.page(Self.first))
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, resource: Self.gospel.resource)
        _ = try model.actions.addInk(on: anchor, strokes: [stroke], uid: "older-ink")
        model.openBook(Self.gospel, page: Self.second)
        model.openSermonTab(Self.first)
        let tab = try XCTUnwrap(model.session(tab: SermonItems.id(Self.first)))
        XCTAssertEqual(model.inkOnPage(try XCTUnwrap(tab.page)).map(\.id), ["older-ink"], "his ink shows in the sermon's tab")
        XCTAssertEqual(model.inkOnBook(tab, dark: false)?.chapter, Self.first.id, "drawn on the sermon's own page")
        let place = try XCTUnwrap(model.inkPlace(tab))
        model.ink(.add(uid: "new-ink", verse: 1, start: 0, end: 4, strokes: [stroke]), drawnOn: place)
        XCTAssertEqual(Set(model.actions.inks(resource: Self.gospel.resource, book: Self.first.key, chapter: 1).map(\.uid)), ["older-ink", "new-ink"])
        XCTAssertTrue(model.actions.inks(resource: Self.gospel.resource, book: Self.second.key, chapter: 1).isEmpty,
                      "never on the page the source's tab is on")
    }

    /// Where he left off in a sermon source (the sidebar, Today, the Library) opens the sermon he was
    /// on in its own tab, named for it, never the whole collection's tab.
    func testWhereYouLeftOffOpensTheSermonNotTheCollection() throws {
        let model = try makeModel()
        model.openSermonTab(Self.second)
        model.close(.sermon(Self.second))
        let place = try XCTUnwrap(model.readingPlaces().first { $0.uid == Self.gospel.resource })
        XCTAssertEqual(model.placeSermon(place), Self.second)
        XCTAssertEqual(model.placeTitles(place)?.title, "Another Made-up Hope")
        XCTAssertEqual(model.placeTitles(place)?.detail, "Made-up Feed")
        model.continueReading(place)
        XCTAssertNotNil(model.session(tab: SermonItems.id(Self.second)))
        XCTAssertFalse(model.tiles.contains(Self.gospel.resource), "the collection's tab isn't opened")
        // A book's place still opens the book.
        XCTAssertNil(model.placeSermon(ReadingPlace(uid: "book:made-up", key: "made-up", number: 1, paragraph: 1, title: "")))
    }

    /// Turning past a sermon's end opens its neighbour in its own tab, and a Finished neighbour stays Finished.
    func testTurningToAFinishedNeighbourLeavesItFinished() throws {
        let model = try makeModel()
        model.openSermonTab(Self.second)
        model.finishSermon(Self.second)
        model.close(.sermon(Self.second))
        model.openSermonTab(Self.first)
        let tab = try XCTUnwrap(model.session(tab: SermonItems.id(Self.first)))
        tab.go(to: Self.second)
        XCTAssertNotNil(model.session(tab: SermonItems.id(Self.second)))
        XCTAssertTrue(model.actions.isFinished(SermonItems.id(Self.second)), "not taken up again by itself")
    }

    func testNotesOnASermonsPageMarkThatSermon() throws {
        let model = try makeModel()
        let page = try XCTUnwrap(model.shelf.page(Self.second))
        let anchor = try StudyActions.anchor(in: page.asChapter, start: 1, end: 1, resource: Self.gospel.resource)
        _ = try model.actions.newNote(anchor, body: "A made-up note on the second sermon")
        let reading = model.catalogReading()
        XCTAssertTrue(reading.hasNotes(try XCTUnwrap(model.catalog.first { $0.id == SermonItems.id(Self.second) })))
        XCTAssertFalse(reading.hasNotes(try XCTUnwrap(model.catalog.first { $0.id == SermonItems.id(Self.first) })))
    }

    // MARK: Fixtures (made up)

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
              (1,'06 Media/Made-up Feed/a.md','sermon','sermon','Made-up Feed','A Made-up Joy – Tim Keller [Sermon]',
               NULL,'2026-07-25',NULL,NULL,'[]','Made-up words of the first sermon.','Made-up words of the first sermon',6,0),
              (2,'06 Media/Made-up Feed/b.md','sermon','sermon','Made-up Feed','Another Made-up Hope',
               NULL,'2015-08-10',NULL,NULL,'[]','Made-up words of the second sermon.','Made-up words of the second sermon',6,1);
            INSERT INTO documents_fts(documents_fts) VALUES('rebuild');
            INSERT INTO meta VALUES('vault','/nowhere'),('built_at','2026-11-06T12:00:00'),('refs','0'),('counts','{"sermon": 2}');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    static func makeSpurgeon(in folder: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "sermons.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
              title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
              texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL);
            INSERT INTO sermons VALUES (1, 101, '', 1, 'Made-up Mercy', '1855-01-07', NULL, '', NULL, '', '', x'', 900),
                                       (2, 102, '', 1, 'Made-up Grace', '1855-01-14', NULL, '', NULL, '', '', x'', 800);
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }
}
