import SQLite3
import XCTest

/// A reference file replaced while the app is open (a library rebuild renames a new file over the
/// old one): the readers kept from launch follow it (SQLiteReader). On 2026-11-21 the Mac app,
/// open through a day of rebuilds, kept reading the replaced books file and showed Generous
/// Justice as "This page isn't on this device" with empty Contents. Made-up rows, no work's text.
final class ReferenceFileSwapTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-swap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        SQLiteReader.recheck = 2
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes books.sqlite3 the way server/books.py does: a new file renamed over the old one.
    func writeBooks(_ rows: [String]) throws {
        let temp = folder.appending(path: "books.sqlite3.tmp")
        try? FileManager.default.removeItem(at: temp)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(temp.path, &db), SQLITE_OK)
        let inserts = rows.enumerated().map { "INSERT INTO books VALUES('\($1)','Book \($1)','Someone','1900','Theology','PD',\($0),1,10,0);" }
        let sql = """
            CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
              grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL,
              words INTEGER NOT NULL, refs INTEGER NOT NULL);
            """ + inserts.joined()
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
        XCTAssertEqual(rename(temp.path, folder.appending(path: "books.sqlite3").path), 0)
    }

    func testAReaderKeptFromLaunchReadsTheRebuiltFile() throws {
        try writeBooks(["old-book"])
        let books = Books(folder: folder)
        XCTAssertEqual(books.book("old-book")?.title, "Book old-book")
        XCTAssertNil(books.book("new-book"))

        // Rebuilt: the file at the path now. The old code failed every read on the replaced file
        // (Apple's SQLite invalidates its descriptor) and so found nothing, not even old-book.
        SQLiteReader.recheck = 0
        let reopens = SQLiteReader.reopens
        try writeBooks(["old-book", "new-book"])
        XCTAssertEqual(books.book("new-book")?.title, "Book new-book")
        XCTAssertEqual(SQLiteReader.reopens - reopens, 1)
        XCTAssertEqual(books.books().map(\.id), ["old-book", "new-book"])
        XCTAssertEqual(SQLiteReader.reopens - reopens, 1, "the same file: opened once")
    }

    func testAQueryRunningWhenTheReaderMovesOnIsntClosedUnderIt() throws {
        try writeBooks(["a", "b", "c"])
        let reader = try XCTUnwrap(SQLiteReader(folder.appending(path: "books.sqlite3")))
        SQLiteReader.recheck = 0
        var outer: [String] = [], inner: [String] = []
        reader.query("SELECT id FROM books ORDER BY ord") { row in
            outer.append(row.text(0))
            if outer.count == 1 {
                // Mid-query the file is rebuilt and the same reader asked again (another thread, as
                // a view's worker would): the new query reads the new file, and the running one's
                // connection stays open under it (it may read on, or stop at the invalidated file).
                try? writeBooks(["x"])
                reader.query("SELECT id FROM books") { inner.append($0.text(0)) }
            }
        }
        XCTAssertEqual(outer.first, "a")
        XCTAssertEqual(inner, ["x"])
        var after: [String] = []
        reader.query("SELECT id FROM books") { after.append($0.text(0)) }
        XCTAssertEqual(after, ["x"])
    }

    func testAFileRemovedReadsNothingUntilItIsBack() throws {
        try writeBooks(["kept"])
        let books = Books(folder: folder)
        XCTAssertEqual(books.book("kept")?.title, "Book kept")
        SQLiteReader.recheck = 0
        try FileManager.default.removeItem(at: folder.appending(path: "books.sqlite3"))
        _ = books.book("kept") // whatever it gives, no crash with nothing at the path
        try writeBooks(["back"])
        XCTAssertEqual(books.book("back")?.title, "Book back")
    }
}
