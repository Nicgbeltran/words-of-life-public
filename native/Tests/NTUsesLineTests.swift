import SQLite3
import XCTest

/// Lane used-in-the-nt: the library's `nt_uses` pairs (OpenLibrary.ntUses, as server/library.py
/// `nt_uses` reads them) and the Cross refs band's line (NTUsesLine). On a small made-up table: none
/// of it is a book's text, and its section numbers are made up (well-known pairs such as Isaiah
/// 7:14 in Matthew 1:23 are UBS's too).
final class NTUsesLineTests: XCTestCase {
    var folder: URL!
    var library: OpenLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-ntuses-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE nt_uses(nt_book TEXT, nt_start INTEGER, nt_finish INTEGER, ot_book TEXT, ot_start INTEGER, ot_finish INTEGER,
              source TEXT, section INTEGER);
            INSERT INTO nt_uses VALUES('Luke', 1027, 1027, 'Isaiah', 7014, 7014, 'beale-carson', 22);
            INSERT INTO nt_uses VALUES('Matthew', 1023, 1023, 'Isaiah', 7014, 7014, 'ubs', -1);
            INSERT INTO nt_uses VALUES('Matthew', 1023, 1023, 'Isaiah', 7014, 7014, 'beale-carson', 11);
            INSERT INTO nt_uses VALUES('Matthew', 8017, 8017, 'Isaiah', 52013, 53012, 'beale-carson', 31);
            INSERT INTO nt_uses VALUES('1 Peter', 2022, 2022, 'Isaiah', 53004, 53004, 'beale-carson', 42);
            INSERT INTO nt_uses VALUES('1 Peter', 2022, 2025, 'Isaiah', 53004, 53004, 'ubs', -1);
            INSERT INTO nt_uses VALUES('Hebrews', 2013, 2013, 'Isaiah', 8017, 8018, 'beale-carson', 51);
            INSERT INTO nt_uses VALUES('Romans', 1016, 1017, 'Habakkuk', 2004, 2004, 'beale-carson', 63);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        library = OpenLibrary(folder: folder)
    }

    override func tearDownWithError() throws {
        library = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func testAnOldTestamentVerseListsItsUsesInCanonicalOrderOncePassage() throws {
        let found = try XCTUnwrap(library.ntUses(book: "Isaiah", chapter: 7, start: 14, end: 14))
        XCTAssertTrue(found.old)
        XCTAssertEqual(found.heading, "Used in the New Testament")
        XCTAssertEqual(found.uses.map(\.ref.label), ["Matthew 1:23", "Luke 1:27"])
        // Matthew 1:23 came from UBS and from Beale and Carson: one use, keeping the book's section.
        XCTAssertEqual(found.uses.first?.section, 11)
    }

    func testANewTestamentVerseListsTheTextsItUses() throws {
        let found = try XCTUnwrap(library.ntUses(book: "Romans", chapter: 1, start: 17, end: 17))
        XCTAssertFalse(found.old)
        XCTAssertEqual(found.heading, "From the Old Testament")
        XCTAssertEqual(found.uses.map(\.ref.label), ["Habakkuk 2:4"])
        // No Beale–Carson link on the New Testament side: Every work's card already reaches it.
        XCTAssertTrue(NTUsesLine.discussions(found).isEmpty)
    }

    func testNothingWithoutTheTableOrThePairs() throws {
        XCTAssertNil(library.ntUses(book: "Genesis", chapter: 1, start: 1, end: 1))
        let bare = FileManager.default.temporaryDirectory.appending(path: "wol-ntuses-bare-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bare) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(bare.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);", nil, nil, nil)
        sqlite3_close(db)
        XCTAssertNil(OpenLibrary(folder: bare).ntUses(book: "Isaiah", chapter: 7, start: 14, end: 14), "a library built before the table")
    }

    func testTheLineSaysThreeThenHowManyMore() throws {
        let use = { (book: String, start: Int) in OpenLibrary.NTUse(ref: .init(book: book, start: start, finish: start), source: "ubs") }
        let four = [use("Matthew", 1023), use("Luke", 1027), use("Acts", 2017), use("Hebrews", 2013)]
        XCTAssertEqual(NTUsesLine.row(four), "Matt 1:23 · Luke 1:27 · Acts 2:17 · +1 more")
        XCTAssertEqual(NTUsesLine.row(four, shown: 4), "Matt 1:23 · Luke 1:27 · Acts 2:17 · Heb 2:13")
        XCTAssertEqual(NTUsesLine.label(OpenLibrary.NTUse(ref: .init(book: "Isaiah", start: 8017, finish: 8018), source: "ubs")), "Isa 8:17–18")
        XCTAssertEqual(NTUsesLine.links(four)["Matt 1:23"].map { URL(string: $0) != nil }, true)
    }

    func testTheStrongestLineNeverRepeatsAUse() throws {
        let found = try XCTUnwrap(library.ntUses(book: "Isaiah", chapter: 7, start: 14, end: 14))
        let ref = { (book: String, chapter: Int, verse: Int) in
            ReferenceData.CrossRef(book: book, chapter: chapter, start: verse, end: verse, votes: 1, fromVerse: 14, continues: false)
        }
        let strongest = [ref("Matthew", 1, 23), ref("Isaiah", 9, 6), ref("Luke", 1, 27), ref("Luke", 1, 31)]
        XCTAssertEqual(NTUsesLine.rest(strongest, without: found.uses).map(\.label), ["Isaiah 9:6", "Luke 1:31"])
    }

    func testBealeCarsonsDiscussionsOnePerSection() throws {
        let found = try XCTUnwrap(library.ntUses(book: "Isaiah", chapter: 7, start: 14, end: 14))
        let d = NTUsesLine.discussions(found)
        XCTAssertEqual(d.map(\.title), ["Beale–Carson on Matt 1:23", "Beale–Carson on Luke 1:27"])
        XCTAssertEqual(d.map(\.section), [11, 22])
        XCTAssertEqual(OpenLibrary.ntUsesBook, "beale-carson-nt-use-of-ot")
    }

    func testRoomLeftForTheStrongest() {
        let uses = [OpenLibrary.NTUse(ref: .init(book: "Matthew", start: 1023, finish: 1023), source: "ubs")]
        XCTAssertGreaterThan(NTUsesLine.folded(uses, heading: "Used in the New Testament", letters: 80).restLetters, 12)
        XCTAssertEqual(NTUsesLine.folded(uses, heading: "Used in the New Testament", letters: 40).restLetters, 0, "no room: the uses alone")
    }

    /// In a slim tile the uses give way before "+N more" does (ux-integrator, 2026-11-27).
    func testASlimRowKeepsHowManyMore() {
        let use = { (book: String, start: Int) in OpenLibrary.NTUse(ref: .init(book: book, start: start, finish: start), source: "ubs") }
        let four = [use("Matthew", 1023), use("Luke", 1027), use("Acts", 2017), use("Hebrews", 2013)]
        let heading = "Used in the New Testament"
        XCTAssertEqual(NTUsesLine.folded(four, heading: heading, letters: 120).row, "Matt 1:23 · Luke 1:27 · Acts 2:17 · +1 more")
        let slim = NTUsesLine.folded(four, heading: heading, letters: 50)
        XCTAssertTrue(slim.row.hasSuffix("more") || slim.row.hasSuffix("+3") || slim.row.hasSuffix("+2"), slim.row)
        XCTAssertLessThanOrEqual(heading.count + 2 + slim.row.count, 50, "the uses fit after the heading: \(slim.row)")
        XCTAssertEqual(slim.restLetters, 0)
    }
    /// A use across chapters keeps its whole passage, in its label and its link (the review, 2026-11-27).
    func testAPassageAcrossChaptersKeepsItsEnd() throws {
        let found = try XCTUnwrap(library.ntUses(book: "Matthew", chapter: 8, start: 17, end: 17))
        let use = try XCTUnwrap(found.uses.first)
        XCTAssertEqual(NTUsesLine.label(use), "Isa 52:13–53:12")
        let link = try XCTUnwrap(NTUsesLine.links(found.uses)["Isa 52:13–53:12"].flatMap(URL.init(string:)))
        let target = try XCTUnwrap(PassageLinks.target(of: link))
        XCTAssertEqual(target.passage.chapter, 52)
        XCTAssertEqual(target.passage.endChapter, 53)
        XCTAssertEqual(target.passage.endVerse, 12)
    }

    /// One passage inside another is listed once, the wider, with the narrower's section.
    func testAPassageInsideAnotherIsListedOnce() throws {
        let found = try XCTUnwrap(library.ntUses(book: "Isaiah", chapter: 53, start: 4, end: 4))
        XCTAssertEqual(found.uses.map(\.ref.label), ["Matthew 8:17", "1 Peter 2:22–25"])
        XCTAssertEqual(found.uses.map(\.section), [31, 42])
    }
}
