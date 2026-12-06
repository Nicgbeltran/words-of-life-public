import SQLite3
import SwiftData
import XCTest

/// Opening a work without the spinning wheel (the author, 2026-10-19: "When I clicked a new book,
/// loading time to get it in, why?"). A commentary's pages answer "has it this chapter?" and "which
/// chapters come before and after?" through the library's index on book and chapter, the same
/// answers its whole chapter list gives, which read every comment in the library (233 ms for
/// Matthew Henry); the sidebar's counts are kept until the study changes. Against a small made-up
/// library.
@MainActor
final class OpenSpeedTests: XCTestCase {
    var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-openspeed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // "mh" has something on Genesis 1 and 3, Exodus 2 and Romans 8 (not Exodus 1, nothing in
        // Leviticus); "other" on Genesis 2, which "mh" must never step to.
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE INDEX comments_at ON comments(book, chapter, verse);
            INSERT INTO sources VALUES('mh','commentary','A Made-up Commentary','MH','Public domain',6,0),
              ('other','commentary','Another Made-up Commentary','Other','Public domain',1,1);
            INSERT INTO comments VALUES('mh','Genesis',1,1,1,'On Genesis 1:1, made up.'),
              ('mh','Genesis',1,2,2,'On Genesis 1:2, made up.'),
              ('mh','Genesis',3,1,1,'On Genesis 3:1, made up.'),
              ('mh','Exodus',2,1,1,'On Exodus 2:1, made up.'),
              ('mh','Romans',8,1,1,'On Romans 8:1, made up.'),
              ('mh','Romans',8,28,28,'On Romans 8:28, made up.'),
              ('other','Genesis',2,1,1,'Another on Genesis 2:1, made up.');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func shelf() -> ReadingShelf {
        let none = folder.appending(path: "none")
        let shelf = ReadingShelf(classic: Books(folder: none), vault: VaultData(folder: none), library: OpenLibrary(folder: folder))
        shelf.bible = [("Genesis", 50), ("Exodus", 40), ("Leviticus", 27), ("Romans", 16)]
        return shelf
    }

    func testACommentarysPagesStepAsItsChapterListDoesWithoutReadingIt() throws {
        let fast = shelf()
        let book = Reading.BookID(kind: .commentary, id: "mh")
        // Every chapter's page, its previous and next, before the whole list is ever made.
        var stepped: [String] = []
        for (name, chapter) in [("Genesis", 1), ("Genesis", 3), ("Exodus", 2), ("Romans", 8)] {
            let page = try XCTUnwrap(fast.page(Reading.PageID(book: book, key: name, number: chapter)))
            stepped.append("\(page.previous.map { "\($0.key) \($0.number)" } ?? "-") < \(name) \(chapter) > \(page.next.map { "\($0.key) \($0.number)" } ?? "-")")
        }
        XCTAssertEqual(fast.firstPage(book).map { "\($0.key) \($0.number)" }, "Genesis 1")
        XCTAssertTrue(fast.commentaryHas("mh", book: "Romans", chapter: 8))
        XCTAssertFalse(fast.commentaryHas("mh", book: "Genesis", chapter: 2), "another commentary's chapter")
        XCTAssertFalse(fast.commentaryHas("mh", book: "Exodus", chapter: 1))
        XCTAssertNotNil(fast.page(in: book, for: PassageRef(book: "Romans", chapter: 8, verse: 28)))
        XCTAssertNil(fast.page(in: book, for: PassageRef(book: "Leviticus", chapter: 1, verse: 1)))

        // The same steps from the whole list, as before.
        let listed = shelf()
        let pages = listed.chapters(of: "mh")
        XCTAssertEqual(pages.map { "\($0.book) \($0.chapter)" }, ["Genesis 1", "Genesis 3", "Exodus 2", "Romans 8"])
        let fromList = pages.indices.map { i in
            (i > 0 ? "\(pages[i - 1].book) \(pages[i - 1].chapter)" : "-") + " < \(pages[i].book) \(pages[i].chapter) > "
                + (i + 1 < pages.count ? "\(pages[i + 1].book) \(pages[i + 1].chapter)" : "-")
        }
        XCTAssertEqual(stepped, fromList)
        XCTAssertEqual(stepped, ["- < Genesis 1 > Genesis 3", "Genesis 1 < Genesis 3 > Exodus 2",
                                 "Genesis 3 < Exodus 2 > Romans 8", "Exodus 2 < Romans 8 > -"])
    }

    func testTheSidebarsCountsAreKeptUntilTheStudyChanges() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-openspeed-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        func anchor(_ verse: Int) throws -> Anchor {
            try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: verse, end: verse, startOffset: nil, endOffset: nil)
        }
        _ = try model.actions.newNote(anchor(1), body: "One")
        XCTAssertEqual(model.noteCount(NoteFilter()), 1)
        XCTAssertEqual(model.count(NoteFilter(view: "All")), 1)
        // A redraw before the study changes counts nothing again.
        _ = try model.actions.newNote(anchor(2), body: "Two")
        XCTAssertEqual(model.noteCount(NoteFilter()), 1, "kept until the study changes")
        model.changed()
        XCTAssertEqual(model.noteCount(NoteFilter()), 2)
        XCTAssertEqual(model.count(NoteFilter(view: "All")), 2)
    }
}
