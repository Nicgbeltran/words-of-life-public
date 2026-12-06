import SQLite3
import XCTest

/// The native reader of the classic books (server/books.py writes books.sqlite3), against a small
/// made-up database in the same layout; none of it is any book's text.
final class BooksTests: XCTestCase {
    var folder: URL!
    var books: Books!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-books-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "books.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
              grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL, words INTEGER NOT NULL,
              refs INTEGER NOT NULL);
            CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT NOT NULL, ord INTEGER NOT NULL, parent INTEGER,
              depth INTEGER NOT NULL, title TEXT NOT NULL, body BLOB, words INTEGER NOT NULL, children INTEGER NOT NULL);
            CREATE TABLE section_refs(section INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL, note INTEGER NOT NULL);
            CREATE VIRTUAL TABLE sections_fts USING fts5(title, body, content='', tokenize='porter unicode61');
            INSERT INTO books VALUES('made-up','A Made-up Treatise','An Author','1650','Theology','Public domain',0,4,40,3),
              ('other','Another Book','Someone Else','1700','The Christian life','Public domain',1,1,10,1);
            INSERT INTO sections(id,book,ord,parent,depth,title,body,words,children) VALUES
              (1,'made-up',0,NULL,0,'Book One',NULL,0,2),(2,'made-up',1,1,1,'Chapter 1',?,20,0),(3,'made-up',2,1,1,'Chapter 2',?,20,0),
              (4,'made-up',3,NULL,0,'Book Two',NULL,0,0),(5,'other',0,NULL,0,'Only Chapter',?,10,0);
            INSERT INTO section_refs VALUES(2,'Romans',8013,8013,1,0),(3,'Romans',8013,8014,0,1),(3,'Romans',8028,8028,1,0),
              (5,'Romans',8013,8013,0,0);
            INSERT INTO sections_fts(rowid,title,body) VALUES(2,'Chapter 1','Chapter 1. The made-up mortification of sin'),
              (3,'Chapter 2','Grace abounding, made up'),(5,'Only Chapter','Another made-up page');
            """
        var statement: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, "SELECT 1", -1, &statement, nil), SQLITE_OK)
        sqlite3_finalize(statement)
        // The script's three bodies, bound in order: blocks as server/books.py writes them.
        let bodies = try [
            #"[{"t":"h","s":["Chapter 1."]},{"t":"p","s":["The made-up ",{"i":"mortification"}," of sin, ",{"r":"Rom. 8:13","b":"Romans","s":8013,"f":8013},"."]}]"#,
            #"[{"t":"p","s":["Grace abounding, made up."]},{"t":"p","s":["A second, made up."]}]"#,
            #"[{"t":"p","s":["Another made-up page."]}]"#,
        ].map(SermonsTests.zlib)
        let parts = sql.components(separatedBy: ";\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var bodyIndex = 0
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for part in parts {
            var s: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, part, -1, &s, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
            for i in 0..<sqlite3_bind_parameter_count(s) {
                let body = bodies[bodyIndex]
                bodyIndex += 1
                _ = body.withUnsafeBytes { sqlite3_bind_blob(s, i + 1, $0.baseAddress, Int32(body.count), transient) }
            }
            XCTAssertEqual(sqlite3_step(s), SQLITE_DONE, String(cString: sqlite3_errmsg(db)))
            sqlite3_finalize(s)
        }
        books = Books(folder: folder)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testBooksContentsAndReading() throws {
        XCTAssertTrue(books.isAvailable)
        XCTAssertEqual(books.books().map(\.id), ["made-up", "other"])
        XCTAssertEqual(books.children(book: "made-up", parent: nil).map(\.title), ["Book One", "Book Two"])
        XCTAssertEqual(books.children(book: "made-up", parent: 1).map(\.title), ["Chapter 1", "Chapter 2"])
        let chapter = try XCTUnwrap(books.section(2))
        XCTAssertEqual(chapter.path.map(\.title), ["Book One"])
        XCTAssertEqual([chapter.previous?.title, chapter.next?.title], [nil, "Chapter 2"])  // sections with text, in reading order
        XCTAssertEqual(chapter.blocks.count, 2)
        XCTAssertEqual(chapter.blocks[1].plain, "The made-up mortification of sin, Rom. 8:13.")
        // A first heading that repeats the title isn't shown again; the paragraphs keep their numbers.
        XCTAssertEqual(Books.shown(chapter.blocks, title: chapter.row.title).map(\.offset), [1])
        XCTAssertEqual(try XCTUnwrap(books.section(3)).previous?.title, "Chapter 1")
        XCTAssertNil(books.section(99))
        XCTAssertFalse(Books(folder: folder.appending(path: "nowhere")).isAvailable)
    }

    func testTheBooksCitingAPassage() {
        XCTAssertEqual(books.count(book: "Romans", chapter: 8, start: 13, end: 13), 3)
        let found = books.forPassage(book: "Romans", chapter: 8, start: 13, end: 13)
        XCTAssertEqual(found.map(\.book.id), ["made-up", "other"])  // the books in their order
        XCTAssertEqual(found[0].hits.map(\.section.title), ["Chapter 1", "Chapter 2"])
        XCTAssertEqual(found[0].hits.map(\.para), [1, 0])
        XCTAssertEqual(found[0].hits.map(\.inNote), [false, true])  // Chapter 2 cites it only in a footnote
        XCTAssertEqual(found[0].hits[0].place, "Book One › Chapter 1")
        XCTAssertEqual(books.forPassage(book: "Romans", chapter: 8, start: 13, end: 13, most: 1)[0].hits.count, 1)
        XCTAssertEqual(books.forPassage(book: "Romans", chapter: 8, start: 13, end: 13, most: 1)[0].total, 2)
        XCTAssertEqual(books.forPassage(book: "Romans", chapter: 8, start: 28, end: 28).map(\.hits.count), [1])
        XCTAssertTrue(books.forPassage(book: "Romans", chapter: 9, start: 1, end: 1).isEmpty)
    }

    func testTheFathersCitingAPassage() throws {
        XCTAssertTrue(books.fathers(book: "Romans", chapter: 8, start: 13, end: 13).isEmpty)  // a database without writers
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "books.sqlite3").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE section_writers(section INTEGER PRIMARY KEY, writer TEXT NOT NULL);
            INSERT INTO section_writers VALUES(2,'A Made-up Father'),(3,'A Made-up Father'),(5,'Another Father')
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let fathers = Books(folder: folder).fathers(book: "Romans", chapter: 8, start: 13, end: 13)
        XCTAssertEqual(fathers.map(\.name), ["A Made-up Father", "Another Father"])  // most sections first
        XCTAssertEqual(fathers.map(\.total), [2, 1])
        XCTAssertEqual(fathers[0].hits.map(\.section.title), ["Chapter 1", "Chapter 2"])
        XCTAssertEqual(fathers[0].hits.map(\.writer), ["A Made-up Father", "A Made-up Father"])
        XCTAssertEqual(fathers[0].hits.map(\.inNote), [false, true])
        XCTAssertEqual(fathers[0].hits[0].path, [])  // the volume above it is left out
        XCTAssertEqual(Books(folder: folder).fathers(book: "Romans", chapter: 8, start: 13, end: 13, most: 1)[0].hits.count, 1)
        // The levels that only name the writer are left out of where a section is; a work's title stays.
        XCTAssertEqual(Books.shownPath(["Athanasius", "Life of Antony"], writer: "Athanasius of Alexandria"), ["Life of Antony"])
        XCTAssertEqual(Books.shownPath(["Irenæus", "Against Heresies"], writer: "Irenaeus"), ["Against Heresies"])
        XCTAssertEqual(Books.shownPath(["St Hilary of Poitiers", "On the Trinity"], writer: "Hilary of Poitiers"), ["On the Trinity"])
        XCTAssertEqual(Books.shownPath(["More Fathers", "Origen", "Philocalia"], writer: "Origen of Alexandria"), ["Philocalia"])
        XCTAssertEqual(Books.shownPath(["Homilies On Acts"], writer: "John Chrysostom"), ["Homilies On Acts"])
        XCTAssertEqual(Books.shownPath(["Barnabas"], writer: "Epistle of Barnabas"), [])
    }

    func testSearchingTheBooks() {
        let found = books.search("mortification")
        XCTAssertEqual(found.map(\.section.id), [2])
        XCTAssertEqual(found.first?.at, 1)  // the paragraph with the words
        XCTAssertEqual(books.search("\"grace abounding\"").map(\.book.id), ["made-up"])
        XCTAssertTrue(books.search("").isEmpty)
    }
}
