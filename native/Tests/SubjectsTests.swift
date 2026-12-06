import SQLite3
import XCTest

/// The library's subjects (Subjects.swift, subjects.sqlite3) and where the library cites a chapter
/// or a book (CitationSpread.swift), on made-up files (docs/lanes/library-topics.md).
final class SubjectsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "subjects-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func run(_ file: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: file).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var error: UnsafeMutablePointer<CChar>?
        let ok = sqlite3_exec(db, sql, nil, nil, &error)
        XCTAssertEqual(ok, SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    /// As server/subjects.py writes it: two areas, three subjects, made-up works and places.
    private func makeSubjects() throws {
        try run(Subjects.fileName, """
            CREATE TABLE areas(id TEXT PRIMARY KEY, name TEXT NOT NULL, about TEXT NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE subjects(id TEXT PRIMARY KEY, area TEXT NOT NULL, name TEXT NOT NULL, about TEXT NOT NULL, ord INTEGER NOT NULL,
              words TEXT NOT NULL, works INTEGER NOT NULL, sections INTEGER NOT NULL, sermons INTEGER NOT NULL, documents INTEGER NOT NULL);
            CREATE TABLE subject_words(subject TEXT NOT NULL, word TEXT NOT NULL);
            CREATE TABLE subject_links(subject TEXT NOT NULL, other TEXT NOT NULL, weight REAL NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE subject_verses(subject TEXT NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, weight REAL NOT NULL);
            CREATE TABLE subject_bible(subject TEXT NOT NULL, book TEXT NOT NULL, refs INTEGER NOT NULL);
            CREATE TABLE placed(kind TEXT NOT NULL, item TEXT NOT NULL, work TEXT NOT NULL, title TEXT NOT NULL, words INTEGER NOT NULL,
              subject TEXT NOT NULL, score REAL NOT NULL, rank INTEGER NOT NULL);
            CREATE TABLE work_subjects(work TEXT NOT NULL, subject TEXT NOT NULL, score REAL NOT NULL, items INTEGER NOT NULL, rank INTEGER NOT NULL);
            CREATE TABLE work_bible(work TEXT NOT NULL, book TEXT NOT NULL, refs INTEGER NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT INTO areas VALUES('devotion','Prayer and devotion','Made up.',0),('daily','Faith in daily life','Made up.',1);
            INSERT INTO subjects VALUES('prayer','devotion','Prayer','Made-up praying.',0,'[]',2,30,4,1),
              ('waiting','devotion','Waiting on God','Made-up waiting.',1,'[]',1,5,0,0),
              ('living-by-faith','daily','Living by faith','Made-up trusting.',2,'[]',1,12,2,0);
            INSERT INTO subject_words VALUES('prayer','prayer'),('prayer','supplication'),('waiting','waiting on god'),('waiting','be still'),
              ('living-by-faith','living by faith'),('living-by-faith','life of trust');
            INSERT INTO subject_links VALUES('prayer','living-by-faith',9,0),('prayer','waiting',2,1);
            INSERT INTO subject_bible VALUES('prayer','Matthew',5),('prayer','Genesis',2),('prayer','Revelation',1);
            INSERT INTO placed VALUES('section','made-up|1','book:made-up','Of prayer',900,'prayer',3.5,0),
              ('section','made-up|2','book:made-up','Of praying alone',800,'prayer',2.9,0),
              ('sermon','7','sermons:spurgeon','A made-up sermon',5000,'prayer',2.4,1),
              ('vault','04 Research/Made up.md','vault:Research','A made-up note',300,'prayer',2.0,0),
              ('section','made-up|2','book:made-up','Of praying alone',800,'waiting',2.1,1);
            INSERT INTO work_subjects VALUES('book:made-up','prayer',0.4,2,0),('book:made-up','waiting',0.1,1,1),
              ('book:other','living-by-faith',0.3,5,0),('book:other','prayer',0.05,1,1);
            INSERT INTO work_bible VALUES('book:made-up','Romans',4),('book:made-up','Genesis',1);
            INSERT INTO meta VALUES('format','1'),('counts','{"items": 10, "placed": 5}');
            """)
    }

    func testAreasNamesAndWorks() throws {
        try makeSubjects()
        let s = Subjects(folder: folder)
        XCTAssertTrue(s.isAvailable)
        XCTAssertEqual(s.areas().map(\.id), ["devotion", "daily"])
        XCTAssertEqual(s.areas().first?.subjects.map(\.id), ["prayer", "waiting"])
        XCTAssertEqual(s.subject("prayer")?.places, 35)
        // A search names a subject by its name first, then by the words it goes by.
        XCTAssertEqual(s.named("pray").first?.id, "prayer")
        XCTAssertEqual(s.named("be still").first?.id, "waiting")
        XCTAssertEqual(s.exactly("Supplication")?.id, "prayer")
        XCTAssertEqual(s.exactly("living by faith")?.id, "living-by-faith")
        XCTAssertNil(s.exactly("a made-up nothing"))
        XCTAssertEqual(s.works(on: "prayer").map(\.work), ["book:made-up", "book:other"])
        XCTAssertEqual(s.subjects(ofWork: "book:made-up").map(\.subject.id), ["prayer", "waiting"])
        XCTAssertEqual(s.places(on: "prayer", kinds: ["section"]).map(\.item), ["made-up|1", "made-up|2"])
        XCTAssertEqual(s.places(on: "prayer", kinds: ["sermon", "vault"]).map(\.kind), ["sermon", "vault"])
        XCTAssertEqual(s.subjects(ofPlace: "section", item: "made-up|2").map(\.id), ["prayer", "waiting"])
        XCTAssertEqual(s.neighbours(of: "prayer").map(\.id), ["living-by-faith", "waiting"])
        // The Bible books in the Bible's order, not by count.
        XCTAssertEqual(s.bible(of: "prayer").map(\.book), ["Genesis", "Matthew", "Revelation"])
        XCTAssertEqual(s.bible(ofWork: "book:made-up").map(\.book), ["Genesis", "Romans"])
        XCTAssertEqual(s.allWorkScores()["book:other"]?["living-by-faith"], 0.3)
    }

    /// A vault document's own subjects by its path (lane reshelving: a Mine work in Works About It).
    func testEachVaultDocumentsOwnSubjects() throws {
        try makeSubjects()
        let s = Subjects(folder: folder)
        XCTAssertEqual(s.placedScores(kind: "vault"), ["04 Research/Made up.md": ["prayer": 2.0]])
        XCTAssertEqual(s.placedScores(kind: "section")["made-up|2"], ["prayer": 2.9, "waiting": 2.1])
        XCTAssertEqual(Subjects(folder: folder.appending(path: "none")).placedScores(kind: "vault"), [:])
    }

    func testNoFileIsNoSubjects() {
        let s = Subjects(folder: folder)
        XCTAssertFalse(s.isAvailable)
        XCTAssertTrue(s.areas().isEmpty)
        XCTAssertTrue(s.named("prayer").isEmpty)
    }

    func testTheAboutFilter() {
        var w = Catalog.Work(id: "book:made-up", kind: .books, title: "A Made-up Treatise", author: "An Author", when: "1650",
                             opens: .reader(.init(kind: .classic, id: "made-up")))
        w.about = ["prayer": 0.4, "waiting": 0.1]
        var filter = Catalog.Filter()
        filter.about = "prayer"
        XCTAssertTrue(Catalog.matches(w, filter, reading: .init()))
        filter.about = "living-by-faith"
        XCTAssertFalse(Catalog.matches(w, filter, reading: .init()))
        filter.about = nil
        filter.area = "daily"
        filter.areaSubjects = ["living-by-faith"]
        XCTAssertFalse(Catalog.matches(w, filter, reading: .init()), "nothing of this area in it")
        filter.areaSubjects = ["living-by-faith", "waiting"]
        XCTAssertTrue(Catalog.matches(w, filter, reading: .init()))
        // A passage's works are any kind's ids now, a classic book's among them.
        var passage = Catalog.Filter()
        passage.covering = ["book:made-up"]
        XCTAssertTrue(Catalog.matches(w, passage, reading: .init()))
        passage.covering = ["commentary:made-up"]
        XCTAssertFalse(Catalog.matches(w, passage, reading: .init()))
    }

    // MARK: Where the library cites a chapter or a book

    private func row(_ start: Int, _ finish: Int, _ item: String, _ work: String) -> CitingRow {
        CitingRow(start: start, finish: finish, item: item, work: work, name: work, byline: "", title: item,
                  open: .page(.book("made-up", section: nil, at: nil)))
    }

    func testAChaptersSpread() {
        let rows = [
            row(8028, 8028, "s1", "book:a"), row(8028, 8028, "s1", "book:a"),  // one place citing a verse twice counts once
            row(8028, 8030, "s2", "book:a"),                                    // a short range: each of its verses
            row(8001, 8999, "s3", "book:b"),                                    // the whole chapter: the chapter, not each verse
            row(8001, 8039, "s4", "book:b"),                                    // longer than 30 verses: where it starts
            row(8028, 9002, "s5", "book:c"),                                    // on into the next chapter: from 8:28, a long run, where it starts
            row(7020, 8003, "s6", "book:c"),                                    // from the chapter before: 8:1 to 8:3 (Codex, round 1)
            row(7001, 9010, "s7", "book:d"),                                    // through the whole chapter: the chapter
        ]
        let s = CitationSpread.spread(rows, chapter: 8)
        XCTAssertEqual(s.bars[28], 3)
        XCTAssertEqual(s.bars[29], 1)
        XCTAssertEqual(s.bars[30], 1)
        XCTAssertEqual(s.bars[1], 2)
        XCTAssertEqual(s.bars[3], 1)
        XCTAssertNil(s.bars[4])
        XCTAssertEqual(s.whole, 2)
        XCTAssertEqual(s.places, 7)
        XCTAssertEqual(s.works.map(\.id), ["book:a", "book:b", "book:c", "book:d"])
        XCTAssertEqual(s.works.first?.count, 2)
        XCTAssertEqual(s.most(1).first?.at, 28)
    }

    func testABooksSpread() {
        let rows = [row(1001, 1001, "s1", "book:a"), row(8028, 8028, "s2", "book:a"), row(8001, 8999, "s3", "book:b"),
                    row(3001, 6010, "s4", "book:b")]  // across chapters 3 to 6: each of them (Codex, round 1)
        let s = CitationSpread.spread(rows, chapter: nil)
        XCTAssertEqual(s.bars[8], 2)
        XCTAssertEqual(s.bars[1], 1)
        XCTAssertEqual(s.bars[3], 1)
        XCTAssertEqual(s.bars[5], 1)
        XCTAssertEqual(s.bars[6], 1)
        XCTAssertNil(s.bars[7])
        XCTAssertEqual(s.whole, 0)
    }

    func testTheBooksCitingAChapter() throws {
        try run("books.sqlite3", """
            CREATE TABLE books(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, written TEXT NOT NULL,
              grp TEXT NOT NULL, licence TEXT NOT NULL, ord INTEGER NOT NULL, sections INTEGER NOT NULL, words INTEGER NOT NULL,
              refs INTEGER NOT NULL);
            CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT NOT NULL, ord INTEGER NOT NULL, parent INTEGER,
              depth INTEGER NOT NULL, title TEXT NOT NULL, body BLOB, words INTEGER NOT NULL, children INTEGER NOT NULL);
            CREATE TABLE section_refs(section INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              para INTEGER NOT NULL, note INTEGER NOT NULL);
            INSERT INTO books VALUES('made-up','A Made-up Treatise','An Author','1650','Theology','Public domain',0,2,40,3);
            INSERT INTO sections VALUES(1,'made-up',0,NULL,0,'Chapter 1',NULL,20,0),(2,'made-up',1,NULL,0,'Chapter 2',NULL,20,0),
              (3,'made-up',2,NULL,0,'Chapter 3',NULL,20,0);
            INSERT INTO section_refs VALUES(1,'Romans',8028,8028,3,0),(1,'Romans',8001,8999,0,0),(2,'Romans',8032,8032,1,0),
              (2,'Romans',9001,9001,2,0),(2,'Genesis',1001,1001,0,0),(3,'Romans',7020,8003,0,0);
            """)
        let books = Books(folder: folder)
        let chapter = books.citing(book: "Romans", chapter: 8)
        XCTAssertEqual(Set(chapter.map(\.item)), ["section-1", "section-2", "section-3"], "Romans 7:20–8:3 is on Romans 8 too")
        XCTAssertTrue(chapter.allSatisfy { $0.work == "book:made-up" && $0.name == "A Made-up Treatise" })
        XCTAssertEqual(books.citing(book: "Romans", chapter: nil).count, 5, "the whole book: chapter 9 too, not Genesis")
        let spread = CitationSpread.gather(book: "Romans", chapter: 8, books: books, sermons: Sermons(folder: folder),
                                           vault: VaultData(folder: folder))
        XCTAssertEqual(spread.places, 3)
        XCTAssertEqual(spread.bars[2], 1)
        XCTAssertEqual(spread.bars[28], 1)
        XCTAssertEqual(spread.bars[32], 1)
        XCTAssertEqual(spread.whole, 1)
        // The work's first place is where its citing there starts first (7:20–8:3), at its paragraph.
        XCTAssertEqual(spread.works.first?.first, .page(.book("made-up", section: 3, at: 0)))
    }
}
