import SQLite3
import XCTest

/// The native reader of Spurgeon's sermons (server/sermons.py writes sermons.sqlite3), against a
/// small made-up database in the same layout; none of it is Spurgeon's text.
final class SermonsTests: XCTestCase {
    var folder: URL!
    var sermons: Sermons!

    /// Python's `zlib.compress`: a two-byte header, raw deflate, an Adler-32 check.
    static func zlib(_ json: String) throws -> Data {
        let raw = Data(json.utf8)
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in raw { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let check = (b << 16) | a
        return Data([0x78, 0x9C]) + (try (raw as NSData).compressed(using: .zlib) as Data)
            + Data([UInt8(check >> 24), UInt8((check >> 16) & 0xFF), UInt8((check >> 8) & 0xFF), UInt8(check & 0xFF)])
    }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-sermons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "sermons.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // The tables as server/sermons.py creates them.
        let sql = """
            CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
              title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
              texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL);
            CREATE TABLE sermon_texts(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL);
            CREATE TABLE sermon_refs(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL);
            CREATE TABLE expositions(id INTEGER PRIMARY KEY, sermon INTEGER NOT NULL, para INTEGER NOT NULL, label TEXT NOT NULL);
            CREATE TABLE exposition_notes(exposition INTEGER NOT NULL, book TEXT NOT NULL, chapter INTEGER NOT NULL,
              verse INTEGER NOT NULL, last INTEGER NOT NULL, para INTEGER NOT NULL, text TEXT NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE passages(sermon INTEGER NOT NULL, first INTEGER NOT NULL, last INTEGER NOT NULL, hash TEXT NOT NULL);
            INSERT INTO passages VALUES(1,0,1,'h-opening'),(1,2,2,'h-grace'),(2,3,4,'h-hymn'),(3,0,0,'h-same'),(4,0,0,'h-same');
            CREATE VIRTUAL TABLE sermons_fts USING fts5(title, body, content='', tokenize='porter unicode61');
            INSERT INTO sermon_texts VALUES(1,'Romans',8001,8001),(2,'Romans',8000,8999),(3,'Romans',8028,8030);
            INSERT INTO sermon_refs VALUES(4,'Romans',8001,8001,2),(4,'Romans',8001,8002,5),(5,'Romans',8001,8001,1),(1,'Romans',8001,8001,3);
            INSERT INTO expositions VALUES(1,4,3,'Romans 8:1–11');
            INSERT INTO exposition_notes VALUES(1,'Romans',8,1,1,4,'A made-up note on the first verse.'),
              (1,'Romans',8,2,4,5,'A made-up note on verses two to four.');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        let paragraph = #"[{"t":"p","s":["Opening words, "]},{"t":"h","s":["A heading"]},"#
            + #"{"t":"p","s":["Then ",{"i":"grace"}," as in ",{"r":"Rom. viii. 1","b":"Romans","s":8001,"f":8001},", and ",{"r":"somewhere"},"."]},"#
            + #"{"t":"q","s":["A hymn's line\nAnd the next"]},{"t":"p","s":["The made-up exposition: no condemnation at all."]}]"#
        let rows: [(Int, Int?, String, String, String?, String)] = [
            (1, 1762, "", "No Condemnation", "1884-03-02", "There is therefore now no condemnation."),
            (2, 100, "A", "The Whole Chapter", nil, "Romans 8."),
            (3, nil, "", "Unnumbered", "1870-01-01", "All things work together."),
            (4, 1800, "", "Citing It Twice", "1885-06-04", "Another text."),
            (5, 1801, "", "Citing It Once", nil, "Yet another."),
        ]
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO sermons VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (id, number, suffix, title, preached, quote) in rows {
            let body = try Self.zlib(paragraph)
            sqlite3_reset(statement)
            sqlite3_bind_int64(statement, 1, Int64(id))
            if let number { sqlite3_bind_int64(statement, 2, Int64(number)) } else { sqlite3_bind_null(statement, 2) }
            sqlite3_bind_text(statement, 3, suffix, -1, transient)
            sqlite3_bind_int64(statement, 4, Int64(id == 1 ? 30 : 3))
            sqlite3_bind_text(statement, 5, title, -1, transient)
            if let preached { sqlite3_bind_text(statement, 6, preached, -1, transient) } else { sqlite3_bind_null(statement, 6) }
            sqlite3_bind_text(statement, 7, "1886", -1, transient)
            sqlite3_bind_text(statement, 8, "A made-up occasion", -1, transient)
            sqlite3_bind_text(statement, 9, "Exeter Hall", -1, transient)
            sqlite3_bind_text(statement, 10, quote, -1, transient)
            sqlite3_bind_text(statement, 11, "Romans 8", -1, transient)
            _ = body.withUnsafeBytes { sqlite3_bind_blob(statement, 12, $0.baseAddress, Int32(body.count), transient) }
            sqlite3_bind_int64(statement, 13, 1234)
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            XCTAssertEqual(sqlite3_exec(db, "INSERT INTO sermons_fts(rowid,title,body) VALUES(\(id),'\(title)','Opening words then grace')", nil, nil, nil), SQLITE_OK)
        }
        sermons = Sermons(folder: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testByMeaningEachSermonOnceAtItsClosestPassage() throws {
        XCTAssertEqual(sermons.passageCount(), 4)  // distinct passages (two sermons share one)
        // Passages as Meaning ranks them, closest first.
        let found = sermons.byMeaning([(0.9, "h-grace"), (0.8, "h-hymn"), (0.7, "h-opening"), (0.6, "h-same"), (0.5, "nowhere")], most: 3)
        XCTAssertEqual(found.map(\.id), [1, 2, 3])  // sermon 1 once, at its closer passage; of two sharing a passage, the first
        XCTAssertEqual(found[0].at, 2)
        XCTAssertEqual(found[0].snippet, "Then grace as in Rom. viii. 1, and somewhere.")
        XCTAssertEqual(found[1].snippet, "A hymn's line\nAnd the next The made-up exposition: no condemnation at all.")
        XCTAssertTrue(sermons.byMeaning([]).isEmpty)
    }

    func testTheSermonsOnAPassage() throws {
        XCTAssertTrue(sermons.isAvailable)
        XCTAssertEqual(sermons.count(book: "Romans", chapter: 8, start: 1, end: 1), 2)
        let found = try XCTUnwrap(sermons.forPassage(book: "Romans", chapter: 8, start: 1, end: 1))
        // The most specific text first, a whole chapter last.
        XCTAssertEqual(found.texts.map(\.title), ["No Condemnation", "The Whole Chapter"])
        XCTAssertEqual(found.texts.map(\.on), ["Romans 8:1", "Romans 8"])
        XCTAssertEqual(found.texts[0].line, "No. 1762 · 1884 · Exeter Hall")
        XCTAssertEqual(found.texts[1].label, "No. 100A")
        XCTAssertEqual(found.expositions.map { "\($0.title) \($0.on ?? "") \($0.at ?? -1)" }, ["Citing It Twice Romans 8:1–11 3"])
        // Citing it: those preached on it left out, the one citing it most first.
        XCTAssertEqual(found.quotingTotal, 2)
        XCTAssertEqual(found.quoting.map(\.title), ["Citing It Twice", "Citing It Once"])
        XCTAssertEqual(found.quoting[0].at, 2)
        XCTAssertTrue(sermons.expounded(book: "Romans", chapter: 8, start: 3, end: 3))
        XCTAssertFalse(sermons.expounded(book: "Romans", chapter: 8, start: 9, end: 9))
    }

    func testExpositionsAsACommentaryAndInTheColumn() throws {
        let c = try XCTUnwrap(sermons.commentary(book: "Romans", chapter: 8, start: 3, end: 3))
        XCTAssertEqual(c.source.id, "spurgeon-expositions")
        XCTAssertEqual(c.comments.map(\.label), ["Verses 2–4"])
        XCTAssertEqual(c.comments[0].sermon?.line, "No. 1800 Citing It Twice (1885)")
        XCTAssertEqual(c.comments[0].sermon?.at, 5)
        XCTAssertNil(sermons.commentary(book: "Romans", chapter: 8, start: 9, end: 9))
        let sources = sermons.columnSources(book: "Romans", chapter: 8)
        XCTAssertEqual(sources.map { "\($0.id) \($0.count)" }, ["spurgeon-expositions 2", "spurgeon-sermons 3"])
        let preached = try XCTUnwrap(sermons.chapterColumn(book: "Romans", chapter: 8, source: "spurgeon-sermons"))
        // Each at its text's first verse; the one on the whole chapter last.
        XCTAssertEqual(preached.entries.map { "\($0.verse)-\($0.last)\($0.whole ? " whole" : "")" }, ["1-1", "28-30", "1-999 whole"])
        XCTAssertEqual(preached.entries[1].sermon?.title, "Unnumbered")
        XCTAssertEqual(preached.entries[1].text, "All things work together.")
        let expositions = try XCTUnwrap(sermons.chapterColumn(book: "Romans", chapter: 8, source: "spurgeon-expositions"))
        XCTAssertEqual(expositions.entries.map(\.verse), [1, 2])
    }

    func testReadingASermon() throws {
        let sermon = try XCTUnwrap(sermons.sermon(1))
        XCTAssertEqual(sermon.card.title, "No Condemnation")
        XCTAssertFalse(sermon.originalWording)  // volume 30
        XCTAssertEqual(sermon.texts.map(\.label), ["Romans 8:1"])
        XCTAssertEqual(sermon.blocks.map(\.kind), ["p", "h", "p", "q", "p"])
        XCTAssertEqual(sermon.blocks[2].plain, "Then grace as in Rom. viii. 1, and somewhere.")
        XCTAssertEqual(sermon.blocks[2].spans[1], .italic("grace"))
        XCTAssertEqual(sermon.blocks[2].spans[3], .ref("Rom. viii. 1", OpenLibrary.Ref(book: "Romans", start: 8001, finish: 8001)))
        XCTAssertEqual(sermon.blocks[2].spans[5], .ref("somewhere", nil))
        XCTAssertNil(sermon.previous)
        XCTAssertEqual(sermon.next?.title, "The Whole Chapter")
        XCTAssertEqual(sermons.sermon(4)?.expositions.map(\.label), ["Romans 8:1–11"])
        XCTAssertEqual(Sermons.longDate("1884-03-02"), "2 March 1884")
    }

    func testSearchByNumberAndWords() throws {
        XCTAssertEqual(sermons.find(number: "No. 100a"), 2)
        XCTAssertEqual(sermons.search("1762").results.map(\.title), ["No Condemnation"])
        let words = sermons.search("grace")
        XCTAssertEqual(words.total, 5)
        XCTAssertEqual(words.results.first?.at, 2)  // the paragraph that matched
        XCTAssertTrue(words.results.first?.snippet?.contains("grace") == true)
        // A title word counts most.
        XCTAssertEqual(sermons.search("condemnation").results.first?.title, "No Condemnation")
        XCTAssertEqual(Sermons.ftsQuery(#"free "sovereign grace" love's"#), #""free" "sovereign grace" "love" "s""#)
        XCTAssertEqual(sermons.search("").total, 5)
    }
}
