import SQLite3
import XCTest

/// Sermons by topic (lane sermon-search): the ladder, the paragraph a sermon opens at, and both
/// sources searched from small made-up databases in the same layout. None of it is anyone's sermon.
final class SermonSearchTests: XCTestCase {
    func testTheLadderGoesFromAPhraseToAnywhere() {
        XCTAssertEqual(SermonSearch.ladder("ceremonial jars").map(\.closeness), [.phrase, .close, .near, .anywhere])
        XCTAssertEqual(SermonSearch.ladder("ceremonial jars").map(\.match), [
            "\"ceremonial jars\"", "NEAR(\"ceremonial\" \"jars\", 12)", "NEAR(\"ceremonial\" \"jars\", 60)", "\"ceremonial\" \"jars\"",
        ])
    }

    func testOneWordAndQuotesAreOneRung() {
        XCTAssertEqual(SermonSearch.ladder("jars"), [.init(closeness: .phrase, match: "\"jars\"")])
        XCTAssertEqual(SermonSearch.ladder("\"stone jars\""), [.init(closeness: .phrase, match: "\"stone jars\"")])
        XCTAssertEqual(SermonSearch.ladder("  "), [])
    }

    func testCurlyQuotesMeanJustThatPhrase() {
        XCTAssertEqual(SermonSearch.ladder("“stone jars”"), [.init(closeness: .phrase, match: "\"stone jars\"")])
    }

    func testAStrayApostropheIsNoWord() {
        XCTAssertEqual(SermonSearch.ladder("' jars"), [.init(closeness: .phrase, match: "\"jars\"")])
    }

    func testACurlyApostropheInTheSermonFindsAStraightOneTyped() {
        XCTAssertEqual(SermonSearch.closest(in: ["Nothing.", "This is God’s work."], to: "God's")?.paragraph, 1)
    }

    func testSmallWordsStayInThePhraseButNotTheCloseness() {
        let rungs = SermonSearch.ladder("the jars of water")
        XCTAssertEqual(rungs.first?.match, "\"the jars of water\"")
        XCTAssertEqual(rungs.last?.match, "\"jars\" \"water\"")
    }

    func testAWordMadeIntoSomethingFtsCannotParseStaysQuoted() {
        XCTAssertEqual(SermonSearch.ladder("God’s AND"), [
            .init(closeness: .phrase, match: "\"god’s and\""),
            .init(closeness: .anywhere, match: "\"god’s\""),
        ])
    }

    func testTheClosestParagraphBeatsTheFirstThatHoldsAWord() {
        let paragraphs = [
            "The jars stood by the door.",
            "A ceremonial meal came later, and much else was said that day, and then the jars again, a long way off from anything.",
            "He chose jars that were used for ceremonial washing.",
            "Ceremonial law.",
        ]
        let passage = SermonSearch.closest(in: paragraphs, to: "ceremonial jars")
        XCTAssertEqual(passage?.paragraph, 2)
        XCTAssertEqual(passage?.excerpt, "He chose jars that were used for ceremonial washing.")
    }

    func testAParagraphWithOneWordIsTheFallback() {
        XCTAssertEqual(SermonSearch.closest(in: ["Nothing here.", "Only a jar."], to: "ceremonial jars")?.paragraph, 1)
        XCTAssertNil(SermonSearch.closest(in: ["Nothing here."], to: "ceremonial jars"))
    }

    func testStemsFindOtherFormsAndShortWordsStayWhole() {
        XCTAssertEqual(SermonSearch.closest(in: ["He washed them."], to: "washing")?.paragraph, 0)
        XCTAssertEqual(SermonSearch.closest(in: ["The ceremonies were long."], to: "ceremonial")?.paragraph, 0)
        XCTAssertNil(SermonSearch.closest(in: ["Since then."], to: "sin"))
    }

    func testAnExcerptIsCutOnWordsAroundTheMatch() throws {
        let before = Array(repeating: "lead", count: 80).joined(separator: " ")
        let after = Array(repeating: "tail", count: 80).joined(separator: " ")
        let excerpt = try XCTUnwrap(SermonSearch.closest(in: ["\(before) stone jars \(after)"], to: "stone jars")?.excerpt)
        XCTAssertTrue(excerpt.hasPrefix("…lead "))
        XCTAssertTrue(excerpt.hasSuffix(" tail…"))
        XCTAssertTrue(excerpt.contains("stone jars"))
        XCTAssertLessThan(excerpt.count, 260)
    }

    func testLitWordsAreOnlyTheSearchs() {
        let text = "Stone jars, a jar and jargon-free since."
        let lit = SermonSearch.lit(text, typed: "jars").map { String(text[$0]) }
        XCTAssertEqual(lit, ["jars", "jar"])
    }

    func testAVaultParagraphReadsWithoutItsMarkdown() {
        XCTAssertEqual(SermonSearch.readable("[**1:05**](https://youtu.be/x&t=65) the **stone** jars of [[John 02#^v6|John 2:6]] and [a link](https://x.y)"),
                       "the stone jars of John 2:6 and a link")
    }

    // MARK: Against made-up databases

    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-sermon-search-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let far = Array(repeating: "filler", count: 200).joined(separator: " ")
        try run("vault.sqlite3", """
            CREATE TABLE documents(id INTEGER PRIMARY KEY, path TEXT UNIQUE NOT NULL, kind TEXT NOT NULL, grp TEXT NOT NULL,
              collection TEXT NOT NULL, title TEXT NOT NULL, author TEXT, date TEXT, url TEXT, duration TEXT,
              topics TEXT NOT NULL DEFAULT '[]', body TEXT NOT NULL, plain TEXT NOT NULL, words INTEGER NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE refs(doc INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
              label TEXT NOT NULL, at INTEGER, excerpt TEXT NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE VIRTUAL TABLE documents_fts USING fts5(title, plain, content='documents', content_rowid='id', tokenize='porter unicode61');
            INSERT INTO documents VALUES
              (1,'a.md','sermon','sermon','Made-up Church','Far apart','A Speaker','2020-01-01',NULL,NULL,'[]',
               'ceremonial at the start\n\n\(far)\n\njars at the end','ceremonial at the start \(far) jars at the end',204,0),
              (2,'b.md','sermon','sermon','Other Channel','Close together',NULL,'2021-01-01','https://youtu.be/x',NULL,'[]',
               '[**0:00**](https://youtu.be/x&t=0) opening words\n\n[**5:30**](https://youtu.be/x&t=330) jars used for ceremonial washing','opening words jars used for ceremonial washing',7,1),
              (3,'c.md','book','book','A Book','A chapter','Nobody',NULL,NULL,NULL,'[]','ceremonial jars','ceremonial jars',2,2);
            INSERT INTO documents_fts(documents_fts) VALUES('rebuild');
            INSERT INTO meta VALUES('vault','/nowhere'),('built_at','2026-11-02T12:00:00'),('refs','0');
            """)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ file: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: file).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    func testVaultSermonsCloseTogetherComeFirstAndOpenAtTheWords() throws {
        let vault = VaultData(folder: folder)
        let found = vault.sermonHits("ceremonial jars")
        XCTAssertEqual(found.total, 2, "the book isn't a sermon")
        XCTAssertEqual(found.hits.map(\.title), ["Close together", "Far apart"])
        XCTAssertEqual(found.hits.map(\.closeness), [.close, .anywhere])
        XCTAssertEqual(found.hits[0].place, .vault(id: 2, at: 330, block: 1))
        XCTAssertEqual(found.hits[0].excerpt, "jars used for ceremonial washing")
        XCTAssertEqual(found.hits[0].line, "Other Channel · 2021-01-01 · at 5:30")
    }

    func testTheFromMenuNarrowsToACollection() throws {
        let vault = VaultData(folder: folder)
        XCTAssertEqual(vault.sermonCollections(), ["Made-up Church", "Other Channel"])
        XCTAssertEqual(vault.sermonHits("ceremonial jars", collection: "Made-up Church").hits.map(\.title), ["Far apart"])
    }

    func testAVaultSermonFoundKeepsItsCardForTheBrowser() throws {
        let card = try XCTUnwrap(VaultData(folder: folder).sermonHits("ceremonial jars").hits.first?.card)
        XCTAssertEqual(card.title, "Close together")
        XCTAssertEqual(card.at, 330)
        XCTAssertEqual(card.block, 1)
        XCTAssertEqual(card.excerpt, "jars used for ceremonial washing")
    }

    /// Spurgeon's own search and Search's Sermons give the same order, and open at the words.
    func testSpurgeonsSearchIsClosestFirstByPages() throws {
        let filler = Array(repeating: "filler", count: 200).joined(separator: " ")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "sermons.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
              title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
              texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL);
            CREATE VIRTUAL TABLE sermons_fts USING fts5(title, body, content='', tokenize='porter unicode61');
            """, nil, nil, nil), SQLITE_OK)
        let rows: [(Int, String, [String])] = [
            (1, "Far apart", ["ceremonial first", filler, "jars last"]),
            (2, "Together", ["An opening.", "The jars for ceremonial washing."]),
        ]
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT INTO sermons VALUES(?,?,'',1,?,NULL,NULL,'',NULL,'Its quote','[]',?,1)", -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (id, title, paragraphs) in rows {
            let json = "[" + paragraphs.map { "{\"t\":\"p\",\"s\":[\"\($0)\"]}" }.joined(separator: ",") + "]"
            let body = try SermonsTests.zlib(json)
            sqlite3_reset(statement)
            sqlite3_bind_int(statement, 1, Int32(id))
            sqlite3_bind_int(statement, 2, Int32(id + 100))
            sqlite3_bind_text(statement, 3, title, -1, transient)
            _ = body.withUnsafeBytes { sqlite3_bind_blob(statement, 4, $0.baseAddress, Int32(body.count), transient) }
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            let plain = paragraphs.joined(separator: " ")
            XCTAssertEqual(sqlite3_exec(db, "INSERT INTO sermons_fts(rowid,title,body) VALUES(\(id),'\(title)','\(plain)')", nil, nil, nil), SQLITE_OK)
        }
        let sermons = Sermons(folder: folder)
        let found = sermons.search("ceremonial jars")
        XCTAssertEqual(found.total, 2)
        XCTAssertEqual(found.results.map(\.title), ["Together", "Far apart"])
        XCTAssertEqual(found.results[0].at, 1)
        XCTAssertEqual(found.results[0].snippet, "The jars for ceremonial washing.")
        XCTAssertEqual(sermons.search("ceremonial jars", offset: 1).results.map(\.title), ["Far apart"])
        let hits = sermons.hits("ceremonial jars")
        XCTAssertEqual(hits.hits.map(\.title), ["Together", "Far apart"])
        XCTAssertEqual(hits.hits[0].place, .spurgeon(id: 2, block: 1))
        XCTAssertEqual(hits.hits[0].closeness, .close)
        XCTAssertEqual(hits.hits[1].closeness, .anywhere)
    }

    /// On his own sermon files, read only: TEST_RUNNER_WOL_REAL_REFERENCE=<the data home>.
    func testHisFilesFindTheFeastFirstAndQuickly() throws {
        guard let home = ProcessInfo.processInfo.environment["WOL_REAL_REFERENCE"] else { throw XCTSkip("Set TEST_RUNNER_WOL_REAL_REFERENCE") }
        let folder = URL(fileURLWithPath: home, isDirectory: true)
        let (vault, sermons) = (VaultData(folder: folder), Sermons(folder: folder))
        for words in ["ceremonial jars", "grace faith", "jesus christ lord", "stone jars", "\"living water\"", "prayer"] {
            let start = Date()
            let found = SermonSearch.merged([vault.sermonHits(words), sermons.hits(words)])
            let took = Date().timeIntervalSince(start)
            let group = Date()
            _ = SermonSearch.merged([vault.sermonHits(words, most: 3), sermons.hits(words, most: 3)])
            print("SERMONSEARCH group took", String(format: "%.3f", Date().timeIntervalSince(group)))
            print("SERMONSEARCH", words, "total", found.total, "shown", found.hits.count, "took", String(format: "%.3f", took))
            for hit in found.hits.prefix(4) { print("SERMONSEARCH  ", hit.closeness, hit.line, "|", hit.title) }
            XCTAssertLessThan(took, 2, words)
        }
        let first = try XCTUnwrap(SermonSearch.merged([vault.sermonHits("ceremonial jars"), sermons.hits("ceremonial jars")]).hits.first)
        XCTAssertTrue(first.title.contains("The Feast"), first.title)
        XCTAssertEqual(first.closeness, .close)
    }

    func testBothSourcesMergeClosestFirst() {
        func hit(_ id: Int, _ closeness: SermonSearch.Closeness) -> SermonSearch.Hit {
            .init(place: .spurgeon(id: id, block: nil), closeness: closeness, source: "", title: "\(id)", line: "", excerpt: "")
        }
        let merged = SermonSearch.merged([.init(hits: [hit(1, .close), hit(2, .anywhere)], total: 5), .init(hits: [hit(3, .phrase), hit(4, .anywhere)], total: 7)])
        XCTAssertEqual(merged.hits.map(\.title), ["3", "1", "2", "4"])
        XCTAssertEqual(merged.total, 12)
    }
}
