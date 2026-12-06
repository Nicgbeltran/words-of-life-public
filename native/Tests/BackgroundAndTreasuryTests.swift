import SQLite3
import SwiftUI
import XCTest

/// Decision 110: the IVP Bible Background Commentary kept with its book's look (styled notes, their
/// section headings first, starred glossary words), and the Treasury of Scripture Knowledge,
/// Enhanced beside OpenBible's cross-references (counted once, by phrase). Made-up words and
/// references, never the commentary's text or a real study.
@MainActor
final class BackgroundAndTreasuryTests: XCTestCase {
    var folder: URL!

    /// `[{"t":"h","m":"18:1-11","s":["Made-Up Section"]},{"t":"p","s":["Opening ",{"t":"words","y":"i"}," of a ",
    /// {"gl":"nt:Made-up","t":"term"}," in ",{"t":"A.D.","y":"sc"},"."]}]`, zlib-compressed as server/ivp.py keeps it.
    static let styledBody = "789c8bae562a51b252ca50d251ca05d286165686ba8686405eb19255b4926f624aaa6e688142706a7249667e9e526cad0e447d014c857f416a5e665eba821254a23cbf28a51828590964672ad5ea2829e4a7292482a5d373806279255660434b4126803494a416e582d565e6c10d71d473d1839a519c0c92d403da1c0b00bac52ecb"
    /// A verse's TSKe entry: "made up" with Rom 8:35-39; 5:3-4 and 2Sa 15:1-2Sa 18:33, then two
    /// verses pointing here (Gen 42:36 with its words, Ps 20:4 as a whole).
    static let tskBody = "789c6d50cd8ac230107e9561ce13307fa2f101bc8a1e4b0f4103165b5b128b2cc577df49362b2eec2193f926f97e9266c11b3a9caed1a78084570683bf049827467d770f095dd32c1879c3e338f87b42da90b6b96c5bbec30c9ec3c6692bf4165fb4e083673b28ed1f9e25cdcb5496755a187cb5f42bafe0e48739f448d29224c90ebade55270fd23a294ac35e9a896d36c8f1633877531ccfbeaf4ff827fb3e30ee388451a4d73fb58af31118e5f4fa1d1e04e45f10f304cf315ed267ca43f2fdc03a6a45a694aac273502b673e45de7d768f25de17a3ae846fbf0140e0678f"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-background-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func blob(_ hex: String) -> Data {
        var data = Data(), chars = Array(hex)
        var i = 0
        while i + 1 < chars.count { data.append(UInt8(String(chars[i...i + 1]), radix: 16)!); i += 2 }
        return data
    }

    private func make(_ file: String, _ sql: String, blobs: [(String, Data)] = []) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: file).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        for (insert, data) in blobs {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, insert, -1, &statement, nil), SQLITE_OK)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32(data.count), nil) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            sqlite3_finalize(statement)
        }
    }

    // MARK: The Treasury beside OpenBible

    private func makeCrossrefs(treasury: Bool = true, extra: String = "") throws -> ReferenceData {
        var sql = """
            CREATE TABLE crossrefs(from_book TEXT, from_chapter INTEGER, from_verse INTEGER, to_book TEXT, to_chapter INTEGER,
              to_start INTEGER, to_end_chapter INTEGER, to_end INTEGER, votes INTEGER);
            CREATE INDEX crossrefs_from ON crossrefs(from_book,from_chapter,from_verse);
            INSERT INTO crossrefs VALUES('Romans',8,28,'Ephesians',1,11,1,11,50),('Romans',8,28,'Genesis',50,20,50,20,40);
            """
        if treasury {
            sql += """
                CREATE TABLE tsk_verses(book TEXT, chapter INTEGER, verse INTEGER, body BLOB, PRIMARY KEY(book, chapter, verse));
                CREATE TABLE tsk_refs(from_book TEXT, from_chapter INTEGER, from_verse INTEGER, to_book TEXT, to_chapter INTEGER,
                  to_start INTEGER, to_end_chapter INTEGER, to_end INTEGER, reciprocal INTEGER);
                INSERT INTO tsk_refs VALUES('Romans',8,28,'Ephesians',1,11,1,11,0),('Romans',8,28,'Romans',8,35,8,39,0),
                  ('Romans',8,28,'Genesis',42,36,42,36,1),('Romans',8,29,'Romans',8,30,8,30,0);
                """
        }
        sql += extra
        try make("crossrefs.sqlite3", sql, blobs: treasury ? [("INSERT INTO tsk_verses VALUES('Romans',8,28,?)", blob(Self.tskBody))] : [])
        return ReferenceData(folder: folder)
    }

    func testTheTreasuryJoinsOpenBibleEachPassageCountedOnce() throws {
        let data = try makeCrossrefs()
        XCTAssertTrue(data.hasTSK)
        XCTAssertEqual(data.crossReferenceCount(book: "Romans", chapter: 8, start: 28, end: 28), 4, "Eph 1:11 in both, once")
        XCTAssertEqual(data.crossReferenceCounts(book: "Romans", chapter: 8), [28: 4, 29: 1])
        // OpenBible's voted ones first, then the Treasury's own.
        XCTAssertEqual(data.crossReferences(book: "Romans", chapter: 8, start: 28, end: 28, limit: nil).map(\.label),
                       ["Ephesians 1:11", "Genesis 50:20", "Romans 8:35–39", "Genesis 42:36"])
        // A file from before the Treasury reads as it did.
        let plain = try {
            try FileManager.default.removeItem(at: folder.appending(path: "crossrefs.sqlite3"))
            return try makeCrossrefs(treasury: false)
        }()
        XCTAssertFalse(plain.hasTSK)
        XCTAssertEqual(plain.crossReferenceCount(book: "Romans", chapter: 8, start: 28, end: 28), 2)
        XCTAssertNil(plain.tskEntry(book: "Romans", chapter: 8, verse: 28))
    }

    /// The strong ones (the author, 2026-10-20, Romans 7:4's "+44 more"): OpenBible's with 5 votes or
    /// more and the Treasury's references under the verse's phrases name the commentary tab's folded
    /// band (decision 126, the margin's until lane Cross refs in the column); its count and the list it
    /// opens are every one, reciprocal links and barely voted ones too.
    func testTheBandNamesTheStrongOnesAndListsEveryOne() throws {
        let data = try makeCrossrefs(extra: """
            INSERT INTO crossrefs VALUES('Romans',8,28,'Psalms',23,1,23,1,4),('Romans',8,28,'Romans',8,35,8,39,3),
              ('Romans',8,28,'Job',1,21,1,21,6);
            INSERT INTO tsk_refs VALUES('Romans',8,28,'Job',1,21,1,21,1);
            """)
        // The list and the band's count: every one, Gen 42:36 (reciprocal only) and Ps 23:1 (4 votes) too.
        XCTAssertEqual(data.crossReferenceCount(book: "Romans", chapter: 8, start: 28, end: 28), 6)
        XCTAssertEqual(data.crossReferences(book: "Romans", chapter: 8, start: 28, end: 28, limit: nil).count, 6)
        // The band's labels: Rom 8:35–39 by its phrase (3 votes), Job 1:21 by its 6 votes (reciprocal too).
        XCTAssertEqual(data.crossReferenceCounts(book: "Romans", chapter: 8, strong: true), [28: 4, 29: 1])
        XCTAssertEqual(data.crossReferences(book: "Romans", chapter: 8, start: 28, end: 28, limit: 8, strong: true)
            .map { StudyColumn.short($0.book, $0.chapter, $0.start, $0.end) }, ["Eph 1:11", "Gen 50:20", "Job 1:21", "Rom 8:35–39"])
    }

    func testAVersesEntryReadsAsTheTreasuryPrintsIt() throws {
        let data = try makeCrossrefs()
        let groups = try XCTUnwrap(data.tskEntry(book: "Romans", chapter: 8, verse: 28))
        XCTAssertEqual(groups.map(\.kind), [.phrase, .reciprocal])
        XCTAssertNil(data.tskEntry(book: "Romans", chapter: 8, verse: 27))
        // The phrase in bold, then its lines run on in the app's short names, the TSK's "5:3-4" kept short.
        let text = TSKText.paragraph(groups[0])
        XCTAssertEqual(String(text.characters), "made up  Rom 8:35–39; 5:3–4; 2Sam 15:1–18:33")
        let head = try XCTUnwrap(text.runs.first)
        XCTAssertEqual(head.inlinePresentationIntent, .stronglyEmphasized)
        let links = text.runs.compactMap(\.link).compactMap(VaultText.passage(from:))
        XCTAssertEqual(links, [PassageRef(book: "Romans", chapter: 8, verse: 35, endChapter: nil, endVerse: 39),
                               PassageRef(book: "Romans", chapter: 5, verse: 3, endChapter: nil, endVerse: 4),
                               PassageRef(book: "2 Samuel", chapter: 15, verse: 1, endChapter: 18, endVerse: 33)])
        // The verses pointing here, with the words they point from; the TSK's italic General as a whole.
        let pointing = TSKText.pointing(groups[1].lines, more: false)
        XCTAssertEqual(String(pointing.characters), "Gen 42:36 made-up words; Ps 20:4 the verse as a whole")
    }

    // MARK: The commentary kept with its book's look

    private func makeLibrary() throws -> OpenLibrary {
        try make("library.sqlite3", """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE chapter_intros(source TEXT, book TEXT, chapter INTEGER, text TEXT, PRIMARY KEY(source, book, chapter));
            CREATE TABLE intros(source TEXT, book TEXT, text TEXT, PRIMARY KEY(source, book));
            CREATE TABLE articles(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, text TEXT, refs INTEGER);
            CREATE TABLE article_refs(article INTEGER, book TEXT, start INTEGER, finish INTEGER, main INTEGER DEFAULT 0);
            CREATE TABLE styled(source TEXT, kind TEXT, key TEXT, body BLOB, PRIMARY KEY(kind, key));
            INSERT INTO sources VALUES('ivp','commentary','The IVP Bible Background Commentary','IVP Background','',3,-1),
              ('barnes','commentary','Barnes','Barnes','',2,1),('ivp-articles','dictionary','IVP essays','IVP Background','',1,-3),
              ('ivp-glossary','dictionary','IVP glossaries','IVP glossary','',1,6);
            INSERT INTO comments VALUES('ivp','John',18,1,2,'First note words.'),('ivp','John',18,1,11,'18:1-11 Made-Up Section'),
              ('ivp','John',18,3,3,'Third verse words.'),('barnes','John',18,1,2,'Shorter first.'),('barnes','John',18,1,11,'Longer after.');
            INSERT INTO articles VALUES(7,'ivp-glossary','nt:Made-up','Made-up','Its meaning.',0),
              (8,'ivp-articles','The Made-Up Sidebar','The Made-Up Sidebar','Boxed words.',1);
            INSERT INTO article_refs VALUES(8,'John',18001,18999,1);
            """, blobs: [("INSERT INTO styled VALUES('ivp','comment','2',?)", blob(Self.styledBody))])
        return OpenLibrary(folder: folder)
    }

    func testASectionsHeadingAndOpeningComeBeforeItsFirstVersesNotes() throws {
        let library = try makeLibrary()
        let found = library.commentaries(book: "John", chapter: 18, start: 1, end: 2)
        let ivp = try XCTUnwrap(found.first { $0.source.id == "ivp" })
        XCTAssertEqual(ivp.comments.map { "\($0.verse)-\($0.last)" }, ["1-11", "1-2"], "the section first, as the book prints it")
        XCTAssertEqual(ivp.articles.map(\.title), ["The Made-Up Sidebar"], "its sidebar as a chip")
        XCTAssertEqual(ivp.articles.first?.kindName, "Background")
        let barnes = try XCTUnwrap(found.first { $0.source.id == "barnes" })
        XCTAssertEqual(barnes.comments.map { "\($0.verse)-\($0.last)" }, ["1-2", "1-11"], "other works keep their order")
        let column = try XCTUnwrap(library.chapterCommentary(book: "John", chapter: 18, source: "ivp"))
        XCTAssertEqual(column.entries.map { "\($0.verse)-\($0.last)" }, ["1-11", "1-2", "3-3"])
    }

    func testAStyledNoteKeepsItsHeadingItalicsAndGlossaryWord() throws {
        let library = try makeLibrary()
        XCTAssertEqual(library.styledSources, ["ivp"])
        let blocks = try XCTUnwrap(library.styledComment(source: "ivp", book: "John", chapter: 18, verse: 1, last: 11,
                                                         text: "18:1-11 Made-Up Section"))
        XCTAssertNil(library.styledComment(source: "ivp", book: "John", chapter: 18, verse: 1, last: 2, text: "First note words."),
                     "a note with no styled body reads as its plain words")
        XCTAssertNil(library.styledComment(source: "barnes", book: "John", chapter: 18, verse: 1, last: 2, text: "Shorter first."))
        let text = StyledText.attributed(blocks)
        XCTAssertEqual(String(text.characters), "18:1-11  Made-Up Section\nOpening words of a term in A.D..")
        let runs = Array(text.runs)
        XCTAssertEqual(runs.first?.inlinePresentationIntent, .stronglyEmphasized)
        XCTAssertTrue(runs.contains { String(text[$0.range].characters) == "words" && $0.inlinePresentationIntent == .emphasized })
        let term = try XCTUnwrap(runs.first { String(text[$0.range].characters) == "term" })
        XCTAssertEqual(term.link.flatMap(StyledText.glossKey), "nt:Made-up")
        XCTAssertNotNil(term.underlineStyle, "a starred word is dotted under")
        XCTAssertEqual(StyledText.plain(blocks), "18:1-11 Made-Up Section\n\nOpening words of a term in A.D..")
        // The word opens its glossary entry.
        XCTAssertEqual(library.glossaryArticle("nt:Made-up"), 7)
        XCTAssertNil(library.glossaryArticle("nt:Unknown"))
    }

    func testALibraryWithoutStyledRowsReadsAsBefore() throws {
        try make("library.sqlite3", """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            """)
        let library = OpenLibrary(folder: folder)
        XCTAssertEqual(library.styledSources, [])
        XCTAssertNil(library.styledComment(source: "ivp", book: "John", chapter: 18, verse: 1, last: 2, text: "x"))
        XCTAssertNil(library.styled(kind: "intro", key: "ivp|John"))
    }

    // MARK: BDB's own abbreviations

    func testBDBsAbbreviationsAreFoundAsTheyStandAndExplained() throws {
        try make("library.sqlite3", """
            CREATE TABLE language_abbreviations(source TEXT, abbr TEXT, meaning TEXT, ord INTEGER, marked INTEGER);
            INSERT INTO language_abbreviations VALUES('bdb','Che','T. K. Cheyne.',1,1),('bdb','Che Founders','T. K. Cheyne, Founders',2,1),
              ('bdb','ZMG','Z. d. deutsch. Morgenländ. Gesellschaft.',3,1),('bdb','cstr.','construct.',4,0),('bdb','J','Jehovist.',5,0),
              ('bdb','We','J. Wellhausen.',6,1);
            """)
        let library = OpenLibrary(folder: folder)
        let found = try XCTUnwrap(library.languageAbbreviations(source: "bdb"))
        XCTAssertNil(library.languageAbbreviations(source: "lsj"), "a work with none has none")
        // Longest first; standing alone; a single letter beside a stop is an initial, not the Jehovist.
        let text = "so Che Founders 12 and Che; We, cstr. form (J) but J. Wellhausen, Cheyne, ZMG1883 and xWe"
        // A journal's numbers can run straight on ("ZMG1883"); a letter can't ("xWe", "Cheyne").
        XCTAssertEqual(found.matches(in: text).map(\.abbreviation.abbr), ["Che Founders", "Che", "We", "cstr.", "J", "ZMG"])
        XCTAssertEqual(found.used(in: text + " Che again").map(\.abbr), ["Che Founders", "Che", "We", "cstr.", "J", "ZMG"])
        XCTAssertFalse(found.all["cstr."]!.marked, "grammar's abbreviations are listed, not dotted under")
        // A tapped one round-trips through its link.
        let url = found.url(found.all["Che"]!)
        XCTAssertEqual(found.abbreviation(from: url)?.meaning, "T. K. Cheyne.")
        XCTAssertNil(found.abbreviation(from: StyledText.glossURL("nt:x")))
    }

    func testAGlossaryLinkRoundTrips() {
        let url = StyledText.glossURL("nt:High priests")
        XCTAssertEqual(url.scheme, "wol-gloss")
        XCTAssertEqual(StyledText.glossKey(url), "nt:High priests")
        XCTAssertNil(StyledText.glossKey(URL(string: "wol-passage://open?book=John")!))
    }
}
