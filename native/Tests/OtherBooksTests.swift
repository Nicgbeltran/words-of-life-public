import SQLite3
import XCTest

/// The books outside the 66 and the new translations' own verse numbers (Model/OtherBooks.swift,
/// server/bibles.py), against a small made-up library.sqlite3 in server/bibles.py's layout; none of
/// it is any Bible's text.
final class OtherBooksTests: XCTestCase {
    var folder: URL!
    var library: OpenLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-other-books-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE bible(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT, notes TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE bible_numbers(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, native TEXT,
              PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE extra_books(id TEXT PRIMARY KEY, name TEXT, grp TEXT, ord INTEGER, chapters INTEGER, status TEXT);
            CREATE TABLE extra_verses(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT, heading TEXT,
              native TEXT, PRIMARY KEY(source, book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE lxx(book TEXT, chapter INTEGER, verse INTEGER, greek TEXT, english TEXT, updated TEXT,
              PRIMARY KEY(book, chapter, verse)) WITHOUT ROWID;
            CREATE TABLE lxx_map(book TEXT, chapter INTEGER, verse INTEGER, lxx_book TEXT, lxx_chapter INTEGER, lxx_verse INTEGER,
              score REAL, how TEXT);
            INSERT INTO sources VALUES('DRA','translation','Made-up Douay','Douay','Public domain',3,24),
              ('SR','translation','Made-up Greek','SR','CC BY 4.0',2,26),
              ('Onkelos','translation','Made-up Targum','Onkelos','Public domain',1,27),
              ('KJVA','apocrypha','Made-up Apocrypha','KJV','Public domain',3,30),
              ('LXX','septuagint','Made-up Brenton','LXX','Public domain',1,0),
              ('LXXG','septuagint','Made-up Greek LXX','LXX Greek','Public domain',1,1),
              ('LXXU','septuagint','Made-up updated','LXX updated','CC0',1,2);
            INSERT INTO bible VALUES('DRA','Psalms',23,1,'Made-up Latin-numbered one',NULL,NULL),
              ('DRA','Psalms',23,2,'Made-up Latin-numbered two',NULL,NULL),('DRA','Romans',8,28,'Made-up Douay Romans',NULL,NULL),
              ('SR','Romans',8,28,'Ἑλληνικὰ λόγια',NULL,NULL),('SR','Matthew',1,1,'Βίβλος',NULL,NULL),
              ('Onkelos','Genesis',1,1,'Made-up Targum words',NULL,NULL);
            INSERT INTO bible_numbers VALUES('DRA','Psalms',23,1,'Psalm 22:1'),('DRA','Psalms',23,2,'Psalm 22:2');
            INSERT INTO extra_books VALUES('TOB','Tobit','Apocrypha',2,2,'Made-up canon status'),
              ('PS2','Psalm 151','Septuagint',15,1,'Made-up status of the psalm');
            INSERT INTO extra_verses VALUES('KJVA','TOB',1,1,'Made-up KJV one',NULL,NULL),('KJVA','TOB',1,2,'Made-up KJV two',NULL,NULL),
              ('DRA','TOB',1,1,'Made-up Douay one',NULL,'Tobit 1:1a'),('LXXG','TOB',1,2,'Ἑλληνικά δύο',NULL,NULL),
              ('LXX','PS2',1,1,'Made-up psalm',NULL,'Psalm 151:1');
            INSERT INTO lxx VALUES('PSA',22,1,'Ἑλληνικά','Made-up English','Made-up updated');
            INSERT INTO lxx_map VALUES('Psalms',23,1,'PSA',22,1,0.8,'both');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        library = OpenLibrary(folder: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testTheBooksInGroupsWithTheirTexts() {
        XCTAssertTrue(library.hasOtherBooks)
        let books = library.otherBooks()
        XCTAssertEqual(books.map(\.id), ["TOB", "PS2"])
        XCTAssertEqual(books[0].texts.map(\.id), ["KJVA", "DRA", "LXXG"])  // the KJV (whose numbers these are), translations, the Septuagint
        XCTAssertEqual(books[1].title(1), "Psalm 151")
        XCTAssertEqual(books[0].title(2), "Tobit 2")
    }

    func testTranslationsGiveTheirOwnNumbersAndCoverage() throws {
        let douay = try XCTUnwrap(library.translations(book: "Psalms", chapter: 23, start: 1, end: 2).first { $0.source.id == "DRA" })
        XCTAssertEqual(douay.numbers[1], "Psalm 22:1")
        let beside = try XCTUnwrap(library.chapterText(book: "Psalms", chapter: 23, source: "DRA"))
        XCTAssertEqual(beside.labels[2], "Psalm 22:2")
        let greek = try XCTUnwrap(library.translations(book: "Romans", chapter: 8, start: 28, end: 28).first { $0.source.id == "SR" })
        XCTAssertTrue(greek.greek)
        let sources = Dictionary(uniqueKeysWithValues: library.allSources().map { ($0.id, $0) })
        XCTAssertEqual(library.coverage(try XCTUnwrap(sources["SR"])), "2 New Testament books")
        XCTAssertEqual(library.coverage(try XCTUnwrap(sources["Onkelos"])), "1 Old Testament book")
        XCTAssertEqual(library.coverage(try XCTUnwrap(sources["LXX"])), "Old Testament")
        XCTAssertFalse(OpenLibrary.isGreek("In principio erat Verbum"))
    }

    func testABibleNumberedOtherwiseOnThePageSaysItsOwnNumbers() throws {
        // The Bible switcher's page (BibleSwitcher.swift): the Douay's Psalm 22 read as Psalm 23.
        let page = try XCTUnwrap(library.bibleChapter(book: "Psalms", chapter: 23, source: "DRA"))
        XCTAssertEqual(page.own, [1: "Douay: Psalm 22:1–2"])
        let extras = AppModel.extras(of: page, book: "Psalms")
        XCTAssertEqual(extras.headings.first.map { ($0.verse, $0.kind, $0.text) }?.2, "Douay: Psalm 22:1–2")
        XCTAssertEqual(extras.headings.first?.kind, .title)
        XCTAssertEqual(OpenLibrary.ownNumbers([1: "Psalm 9:22", 2: "Psalm 9:23", 4: "Psalm 10:1", 5: "Revelation 12:18, Revelation 13:1"],
                                              short: "Vulgate"),
                       [1: "Vulgate: Psalm 9:22–23", 4: "Vulgate: Psalm 10:1", 5: "Vulgate: Revelation 12:18, Revelation 13:1"])
        XCTAssertNil(try XCTUnwrap(library.bibleChapter(book: "Romans", chapter: 8, source: "DRA")).own[28])
    }

    func testTheSeptuagintsThreeFormsBeside() throws {
        XCTAssertEqual(library.chapterText(book: "Psalms", chapter: 23, source: "LXX")?.verses[1], "Made-up English")
        XCTAssertEqual(library.chapterText(book: "Psalms", chapter: 23, source: "LXXG")?.verses[1], "Ἑλληνικά")
        let updated = try XCTUnwrap(library.chapterText(book: "Psalms", chapter: 23, source: "LXXU"))
        XCTAssertEqual(updated.verses[1], "Made-up updated")
        XCTAssertEqual(updated.labels[1], "Psalm 22:1")
        XCTAssertEqual(updated.short, "LXX updated")
    }
}
