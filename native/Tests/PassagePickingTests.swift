import SQLite3
import XCTest

private final class PickerBundleToken {}

/// The passage picker's reading of what's typed (PassagePicking.swift): books narrowed by their
/// first letters, a settled book's chapters, a chapter's verses, Return's action, and the section
/// headings it shows.
final class PassagePickingTests: XCTestCase {
    var books: [PassagePicking.BookInfo] = []

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: PickerBundleToken.self).url(forResource: "reference-cases", withExtension: "json"))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        books = try XCTUnwrap(cases["books"] as? [[Any]]).map { (name: $0[0] as! String, chapters: $0[1] as! Int) }
        XCTAssertEqual(books.count, 66)
    }

    func stage(_ text: String) -> PassagePicking.Stage { PassagePicking.stage(text, books: books) }
    func action(_ text: String) -> PassagePicking.Action { PassagePicking.action(text, books: books) }

    func testNothingTypedShowsEveryBook() {
        XCTAssertEqual(stage(""), .books(books.map(\.name)))
        XCTAssertEqual(stage("   "), .books(books.map(\.name)))
        XCTAssertEqual(action(""), .nothing)
    }

    func testFirstLettersNarrowTheBooks() {
        // Names that start so, in Bible order, then a later word ("1 John" for "jo").
        XCTAssertEqual(stage("jo"), .books(["Joshua", "Job", "Joel", "Jonah", "John", "1 John", "2 John", "3 John"]))
        XCTAssertEqual(stage("1"), .books(["1 Samuel", "1 Kings", "1 Chronicles", "1 Corinthians", "1 Thessalonians",
                                           "1 Timothy", "1 Peter", "1 John"]))
        XCTAssertEqual(stage("kings"), .books(["1 Kings", "2 Kings"]))
        XCTAssertEqual(stage("ph"), .books(["Philippians", "Philemon"]))
        // Return takes the first, into its chapters.
        XCTAssertEqual(action("jo"), .complete("Joshua "))
    }

    func testOneBookShowsItsChaptersAtOnce() {
        XCTAssertEqual(stage("hag"), .chapters(book: "Haggai", typed: nil))
        XCTAssertEqual(stage("Rom"), .chapters(book: "Romans", typed: nil))
        XCTAssertEqual(stage("1 j"), .chapters(book: "1 John", typed: nil))
        XCTAssertEqual(stage("first john"), .chapters(book: "1 John", typed: nil))
        XCTAssertEqual(stage("song"), .chapters(book: "Song of Solomon", typed: nil))
        XCTAssertEqual(stage("psalm"), .chapters(book: "Psalms", typed: nil))
        // A whole name settles even where longer names share it; a part of one waits for more.
        XCTAssertEqual(stage("john"), .chapters(book: "John", typed: nil))
        XCTAssertEqual(stage("phil"), .chapters(book: "Philippians", typed: nil))
        XCTAssertEqual(stage("Philemon"), .verses(book: "Philemon", chapter: 1, typed: nil))
        // A tap writes the book with a space: its chapters.
        XCTAssertEqual(stage(PassagePicking.text(book: "John")), .chapters(book: "John", typed: nil))
        XCTAssertEqual(stage(PassagePicking.text(book: "Song of Solomon")), .chapters(book: "Song of Solomon", typed: nil))
        // Return with no chapter opens the first, as the old box did.
        XCTAssertEqual(action("rom"), .go(PassageRef(book: "Romans", chapter: 1)))
    }

    func testChapterThenVerses() {
        XCTAssertEqual(stage("hag 2"), .chapters(book: "Haggai", typed: 2))
        XCTAssertEqual(action("hag 2"), .go(PassageRef(book: "Haggai", chapter: 2)))
        XCTAssertEqual(stage("ps 119:"), .verses(book: "Psalms", chapter: 119, typed: nil))
        XCTAssertEqual(stage(PassagePicking.text(book: "Haggai", chapter: 2)), .verses(book: "Haggai", chapter: 2, typed: nil))
        XCTAssertEqual(action("Haggai 2:"), .go(PassageRef(book: "Haggai", chapter: 2)))
        XCTAssertEqual(stage("hag 2:7"), .verses(book: "Haggai", chapter: 2, typed: 7...7))
        XCTAssertEqual(action("hag 2:7"), .go(PassageRef(book: "Haggai", chapter: 2, verse: 7)))
        XCTAssertEqual(stage("Song of Solomon 2:4"), .verses(book: "Song of Solomon", chapter: 2, typed: 4...4))
        XCTAssertEqual(stage("rom 8:1–4"), .verses(book: "Romans", chapter: 8, typed: 1...4))
        XCTAssertEqual(action("rom 8:1–4"), .go(PassageRef(book: "Romans", chapter: 8, verse: 1, endVerse: 4)))
        // Into the next chapter: the grid shows the first, Return takes the whole range.
        XCTAssertEqual(stage("Rom 8:38–9:2"), .verses(book: "Romans", chapter: 8, typed: 38...38))
        XCTAssertEqual(action("Rom 8:38–9:2"), .go(PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 2)))
    }

    /// Go opens the chapter while you choose by tapping, and the verses once you've typed them
    /// (the newcomer walkthrough, 2026-10-06: it used to drop them).
    func testGoOpensTheVersesTyped() {
        func go(_ text: String) -> PassageRef? { PassagePicking.goTarget(text, books: books) }
        XCTAssertEqual(go("hag 2"), PassageRef(book: "Haggai", chapter: 2))
        XCTAssertEqual(go(PassagePicking.text(book: "Haggai", chapter: 2)), PassageRef(book: "Haggai", chapter: 2))
        XCTAssertEqual(go("john 3:16"), PassageRef(book: "John", chapter: 3, verse: 16))
        XCTAssertEqual(go("rom 8:1–4"), PassageRef(book: "Romans", chapter: 8, verse: 1, endVerse: 4))
        XCTAssertEqual(go("Rom 8:38–9:2"), PassageRef(book: "Romans", chapter: 8, verse: 38, endChapter: 9, endVerse: 2))
        XCTAssertNil(go("sower"))
    }

    func testOneChapterBooksGoStraightToVerses() {
        XCTAssertEqual(stage("jude"), .verses(book: "Jude", chapter: 1, typed: nil))
        XCTAssertEqual(stage("Jude 3"), .verses(book: "Jude", chapter: 1, typed: 3...3))
        XCTAssertEqual(action("Jude 3"), .go(PassageRef(book: "Jude", chapter: 1, verse: 3)))
        XCTAssertEqual(stage("obad 1:4"), .verses(book: "Obadiah", chapter: 1, typed: 4...4))
        XCTAssertEqual(PassagePicking.back(from: stage("jude"), books: books), "")
    }

    func testBackGoesUpOneLevel() {
        XCTAssertEqual(PassagePicking.back(from: stage("hag 2:7"), books: books), "Haggai ")
        XCTAssertEqual(PassagePicking.back(from: stage("hag 2"), books: books), "")
        XCTAssertEqual(PassagePicking.back(from: stage("Haggai "), books: books), "")
    }

    func testProblemsAndSearches() {
        XCTAssertEqual(stage("hag 3"), .problem("Haggai has 2 chapters."))
        XCTAssertEqual(action("hag 3"), .problem("Haggai has 2 chapters."))
        XCTAssertEqual(stage("rom 8:4-1"), .problem("The range ends before it starts."))
        // Words that start no book's name search the Bible.
        XCTAssertEqual(stage("sower"), .search("sower"))
        XCTAssertEqual(stage("love one another"), .search("love one another"))
        XCTAssertEqual(action("grace"), .search("grace"))
    }

    func testAbbreviationsAndColours() {
        XCTAssertEqual(books.filter { PassagePicking.abbreviations[$0.name] == nil }.map(\.name), [], "every book has a short name")
        XCTAssertEqual(PassagePicking.abbreviation("1 Thessalonians"), "1Thess")
        // Five colours, once round for each testament.
        XCTAssertEqual(PassagePicking.group(of: "Genesis")?.shade, 0)
        XCTAssertEqual(PassagePicking.group(of: "Haggai")?.shade, 4)
        XCTAssertEqual(PassagePicking.group(of: "Matthew")?.shade, 0)
        XCTAssertEqual(PassagePicking.group(of: "Acts")?.shade, 1)
        XCTAssertEqual(PassagePicking.group(of: "Revelation")?.shade, 4)
        XCTAssertEqual(PassagePicking.group(of: "Revelation")?.name, "Revelation")
    }

    func testVersesRunUnderTheirHeadings() {
        let s = { (verse: Int, title: String) in PassagePicking.Section(book: "Genesis", chapter: 1, verse: verse, title: title) }
        let runs = PassagePicking.runs(verses: 9, sections: [s(1, "A"), s(4, "B"), s(4, "C"), s(20, "beyond the chapter")])
        XCTAssertEqual(runs.map(\.title), ["A", "B · C"])
        XCTAssertEqual(runs.map(\.verses), [[1, 2, 3], [4, 5, 6, 7, 8, 9]])
        // Verses before the first heading run untitled; a chapter without headings is one run.
        XCTAssertEqual(PassagePicking.runs(verses: 5, sections: [s(3, "X")]).map(\.title), [nil, "X"])
        XCTAssertEqual(PassagePicking.runs(verses: 3, sections: []).map(\.verses), [[1, 2, 3]])
        XCTAssertTrue(PassagePicking.runs(verses: 0, sections: []).isEmpty)
    }

    /// Headings from nasb95-notes.sqlite3, only for chapters whose text they were read against.
    func testSectionsAndFoundHeadingsCheckTheText() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-picker-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "nasb95-notes.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE chapters(book TEXT, chapter INTEGER, hash TEXT);
            CREATE TABLE headings(book TEXT, chapter INTEGER, verse INTEGER, "at" INTEGER, position INTEGER, kind TEXT, text TEXT,
              italics TEXT, notes TEXT);
            INSERT INTO chapters VALUES('Matthew',13,'m13'),('Mark',4,'k4'),('Psalms',3,'p3');
            INSERT INTO headings VALUES('Matthew',13,1,0,0,'section','Jesus Teaches in Parables','[]','[]'),
              ('Matthew',13,18,0,1,'section','The Sower Explained','[]','[]'),
              ('Mark',4,1,0,0,'section','Parable of the Sower','[]','[]'),
              ('Psalms',3,1,0,0,'title','A Psalm of David','[]','[]'),
              ('Psalms',3,1,0,1,'section','Morning Prayer of Trust','[]','[]');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let data = ReferenceData(folder: folder)
        let hashes = ["Matthew|13": "m13", "Mark|4": "changed", "Psalms|3": "p3"]
        XCTAssertEqual(data.sections(book: "Matthew", hashes: hashes).map(\.title), ["Jesus Teaches in Parables", "The Sower Explained"])
        XCTAssertEqual(data.sections(book: "Matthew", hashes: hashes).map(\.verse), [1, 18])
        // Psalm titles are part of the text, not sections; Mark 4's text changed since.
        XCTAssertEqual(data.sections(book: "Psalms", hashes: hashes).map(\.title), ["Morning Prayer of Trust"])
        XCTAssertEqual(data.sections(book: "Mark", hashes: hashes), [])
        XCTAssertEqual(data.findSections("sower", hashes: hashes).map(\.reference), ["Matthew 13:18"])
        XCTAssertEqual(data.findSections("SOWER", hashes: hashes.merging(["Mark|4": "k4"]) { $1 }).map(\.reference).sorted(),
                       ["Mark 4:1", "Matthew 13:18"])
        XCTAssertEqual(data.findSections("morning trust", hashes: hashes).map(\.reference), ["Psalms 3:1"])
        XCTAssertEqual(data.findSections("so", hashes: hashes), [], "too short to search")
    }
}
