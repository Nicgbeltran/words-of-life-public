import SQLite3
import XCTest

/// The word study's ring counts the Bible it was opened on (renderings.sqlite3, server/renderings.py):
/// NASB95 by default, the ESV's or the NIV's from their pages, the BSB's tables otherwise. Made-up
/// words and numbers, none of them Scripture.
final class BibleRenderingsTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-renderings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func writeRenderings() {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: Renderings.fileName).path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE renderings(bible TEXT, strong TEXT, book TEXT, chapter INTEGER, verse INTEGER, position INTEGER,
              english TEXT, method INTEGER, PRIMARY KEY(bible, strong, book, chapter, verse, position)) WITHOUT ROWID;
            CREATE TABLE source(bible TEXT PRIMARY KEY, rows INTEGER, verses INTEGER, attribution TEXT, built TEXT);
            INSERT INTO source VALUES('NASB95',3,3,'',''),('ESV',2,2,'','');
            INSERT INTO renderings VALUES
              ('NASB95','H9001','Example',1,1,4,'heronkindness',0),
              ('NASB95','H9001','Example',1,2,2,'heronkindness',0),
              ('NASB95','H9001','Example',1,3,7,'kindness',1),
              ('ESV','H9001','Example',1,1,4,'steadfast wading',3),
              ('ESV','H9001','Example',1,3,7,'kindness',3);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
    }

    func testEachBibleIsCountedFromItsOwnRows() throws {
        writeRenderings()
        let reference = ReferenceData(folder: folder)
        XCTAssertEqual(reference.renderingBibles, [.nasb95, .esv])
        let nasb = try XCTUnwrap(reference.renderingBreakdown("H9001A", bible: .nasb95, order: ["Example": 0]))
        XCTAssertEqual(nasb.total, 3)
        XCTAssertEqual(nasb.renderings.map(\.label), ["heronkindness", "kindness"])
        XCTAssertEqual(nasb.renderings.first?.count, 2)
        let esv = try XCTUnwrap(reference.renderingBreakdown("H9001", bible: .esv, order: ["Example": 0]))
        XCTAssertEqual(esv.renderings.map(\.label), ["steadfast wading", "kindness"])
        XCTAssertNil(reference.renderingBreakdown("H9001", bible: .niv, order: [:]))
        XCTAssertNil(reference.renderingBreakdown("H9001", bible: .bsb, order: [:]), "the BSB's are the library's")
    }

    func testTheWordHereIsFoundByItsPlaceInTheVerse() {
        writeRenderings()
        let reference = ReferenceData(folder: folder)
        XCTAssertEqual(reference.renderingEnglish("H9001", bible: .esv, book: "Example", chapter: 1, verse: 3, position: 7), "kindness")
        XCTAssertEqual(reference.renderingEnglish("H9001", bible: .nasb95, book: "Example", chapter: 1, verse: 1, position: 4), "heronkindness")
        XCTAssertNil(reference.renderingEnglish("H9001", bible: .esv, book: "Example", chapter: 1, verse: 2, position: 2), "not linked there")
    }

    func testTheStudyCountsTheBibleItWasOpenedOn() {
        let all: [Renderings.Bible] = [.nasb95, .esv, .niv, .bsb]
        XCTAssertEqual(Renderings.Bible.counted(nil, available: all), .nasb95)
        XCTAssertEqual(Renderings.Bible.counted("ESV", available: all), .esv)
        XCTAssertEqual(Renderings.Bible.counted("NIV", available: all), .niv)
        XCTAssertEqual(Renderings.Bible.counted("BSB", available: all), .bsb)
        XCTAssertEqual(Renderings.Bible.counted("KJV", available: all), .nasb95, "a Bible that can't be counted: NASB95")
        XCTAssertEqual(Renderings.Bible.counted("ESV", available: [.nasb95, .bsb]), .nasb95, "not built yet")
        XCTAssertEqual(Renderings.Bible.counted(nil, available: [.bsb]), .bsb, "no renderings file: the BSB's as before")
        XCTAssertNil(Renderings.Bible.counted(nil, available: []))
    }

    func testUsesCountEveryExtendedNumberUnderTheBareOne() throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "wordstudy.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, strong TEXT);
            INSERT INTO words VALUES('Example',1,1,4,'H9001A'),('Example',1,2,2,'H9001A'),('Example',1,3,7,'H9001B'),('Example',1,3,8,'H9002');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
        XCTAssertEqual(ReferenceData(folder: folder).originalUses("H9001A"), 3)
    }

    func testTheEsvsLinksAreReadOnlyForTheTextTheyWereMadeFor() {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: Renderings.fileName).path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE verses(id INTEGER PRIMARY KEY, bible TEXT, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
            CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER, PRIMARY KEY(verse, word)) WITHOUT ROWID;
            INSERT INTO verses VALUES(1,'ESV','Example',1,1,3,'\(NasbWords.hash("The heron waded."))'),(2,'NIV','Example',1,1,3,'\(NasbWords.hash("A heron waded."))');
            INSERT INTO links VALUES(1,1,4,'H9001',3),(2,1,4,'H9001',1);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
        let reference = ReferenceData(folder: folder)
        let esv = reference.bibleLinks(.esv, book: "Example", chapter: 1, verse: 1, text: "The heron waded.")
        XCTAssertEqual(esv?[1], NasbWords.Link(position: 4, strong: "H9001", method: .here), "a translator's tag reads as Linked")
        XCTAssertEqual(reference.bibleLinks(.niv, book: "Example", chapter: 1, verse: 1, text: "A heron waded.")?[1]?.method, .elsewhere)
        XCTAssertNil(reference.bibleLinks(.esv, book: "Example", chapter: 1, verse: 1, text: "The egret waded."), "another text of the verse")
        XCTAssertNil(reference.bibleLinks(.nasb95, book: "Example", chapter: 1, verse: 1, text: "The heron waded."), "NASB95's are nasb_align's")
    }

    func testALinkFindsItsWordByPlaceAndNumber() {
        func word(_ position: Int, _ strong: String) -> ReferenceData.Word {
            ReferenceData.Word(verse: 13, position: position, language: "G", original: "o", translit: "o", gloss: "made-up",
                               strong: strong, grammar: "", lemma: "", lexicalGloss: "")
        }
        // A verse joined from two parts holds two words at place 3.
        let words = [word(3, "G9962"), word(3, "G9813"), word(4, "G9001")]
        XCTAssertEqual(NasbWords.Link(position: 3, strong: "G9813", method: .here).word(in: words)?.strong, "G9813")
        XCTAssertEqual(NasbWords.Link(position: 3, strong: "G9813A", method: .here).word(in: words)?.strong, "G9813")
        XCTAssertEqual(NasbWords.Link(position: 4, strong: "G9999", method: .here).word(in: words)?.strong, "G9001", "by place alone")
        XCTAssertNil(NasbWords.Link(position: 7, strong: "G9001", method: .here).word(in: words))
    }

    func testAPlaceKeepsItsBibleOnlyForItsOwnWord() {
        let chosen = WordAt(book: "Example", chapter: 1, verse: 1, position: 4, bible: "NIV")
        XCTAssertEqual(chosen.keepingBible(forWordAt: 4).bible, "NIV")
        XCTAssertNil(chosen.keepingBible(forWordAt: 7).bible, "another word studied since, in the same verse")
        XCTAssertEqual(WordAt(book: "Example", chapter: 1, verse: 1, bible: "ESV").keepingBible(forWordAt: 7).bible, "ESV",
                       "a place with no word given keeps it")
    }

    // MARK: Side by side

    func testCompareTakesTheStudysBibleAndTwoMoreThatRenderTheWord() {
        let all: [Renderings.Bible] = [.nasb95, .esv, .niv, .bsb]
        XCTAssertEqual(Renderings.compared(.esv, chosen: [.nasb95, .niv, .bsb], available: all), [.esv, .nasb95, .niv], "three at most")
        XCTAssertEqual(Renderings.compared(.niv, chosen: [.niv, .bsb], available: all), [.niv, .bsb], "the study's own once")
        XCTAssertEqual(Renderings.compared(.nasb95, chosen: [.esv, .niv], available: [.nasb95, .niv]), [.nasb95, .niv], "only Bibles that render it")
        XCTAssertEqual(Renderings.comparedFromSetting(""), Renderings.Bible.allCases, "nothing chosen yet: the first ones counted")
        XCTAssertEqual(Renderings.comparedFromSetting("NIV,KJV,ESV"), [.niv, .esv])
        XCTAssertEqual(Renderings.comparedSetting([.esv, .niv], counted: .esv), "NIV")
        XCTAssertEqual(Renderings.comparedSetting([.esv], counted: .esv), "-", "every other chip off")
        XCTAssertEqual(Renderings.compared(.esv, chosen: Renderings.comparedFromSetting("-"), available: all), [.esv])
    }

    func testUsesLineUpByTheOriginalWordsPlaceAcrossBibles() {
        let v1 = ReferenceData.Place(book: "Example", chapter: 1, verse: 1)
        let v2 = ReferenceData.Place(book: "Example", chapter: 1, verse: 2)
        // The word is twice in verse 1 (places 3 and 8), once in verse 2 (place 5).
        let places = [v1.id: [3, 8], v2.id: [5]]
        let nasb = Renderings.tokenUses([Renderings.Use(place: v1, position: 8, english: "heronkindness"),
                                         Renderings.Use(place: v2, position: 5, english: "heronkindness")], places: places)
        let esv = Renderings.tokenUses([Renderings.Use(place: v1, position: 3, english: "steadfast wading"),
                                        Renderings.Use(place: v1, position: 8, english: "steadfast wading"),
                                        Renderings.Use(place: v2, position: 5, english: "Heronkindness")], places: places)
        // The BSB's first use in verse 1 has no English of its own: counted, then left out.
        let bsb = Renderings.bsbUses([(v1, "-"), (v1, "[the] loving wading"), (v2, "loving wading")], places: places)
        XCTAssertEqual(bsb.map(\.token), [1, 0])
        let compared = Renderings.sideBySide([.nasb95, .esv, .bsb], uses: [.nasb95: nasb, .esv: esv, .bsb: bsb],
                                             order: ["Example": 0], first: (v2, 0))
        XCTAssertEqual(compared.rows.map(\.id), [v2.id + "#0", v1.id + "#0", v1.id + "#1"], "the use here first, then in order")
        let first = compared.rows[0], unlinked = compared.rows[1], both = compared.rows[2]
        XCTAssertEqual(first.english, [.nasb95: "heronkindness", .esv: "Heronkindness", .bsb: "loving wading"])
        XCTAssertEqual(unlinked.english, [.esv: "steadfast wading"], "NASB95 doesn't link it, the BSB has no word of its own")
        XCTAssertEqual(both.english[.bsb], "[the] loving wading")
        XCTAssertTrue(compared.differs(first))
        XCTAssertFalse(compared.differs(unlinked), "one Bible alone can't differ")
        XCTAssertEqual(compared.byPlace[v1.id]?.map(\.token), [0, 1], "a verse's uses, in order")
        let agreeing = Renderings.sideBySide([.nasb95, .esv], uses: [.nasb95: [nasb[1]], .esv: [esv[2]]], order: [:])
        XCTAssertFalse(agreeing.differs(agreeing.rows[0]), "case aside, the same word")
        // A verse's uses in one Bible keep their places when another Bible links only one of them.
        XCTAssertEqual(Renderings.SideBySide.words(.nasb95, compared.byPlace[v1.id] ?? []), "— · heronkindness")
        XCTAssertEqual(Renderings.SideBySide.words(.esv, compared.byPlace[v1.id] ?? []), "steadfast wading · steadfast wading")
        XCTAssertEqual(Renderings.SideBySide.words(.niv, []), "—")
    }

    func testAJoinedVersesTwoWordsAtOnePlaceStayTwoUses() {
        // 1 John 2:13's parts: the word twice at place 1, once at 9 (made-up English).
        let v = ReferenceData.Place(book: "Example", chapter: 2, verse: 13)
        let places = [v.id: [1, 1, 9]]
        let bsb = Renderings.bsbUses([(v, "wrote"), (v, "write"), (v, "wrote")], places: places)
        XCTAssertEqual(bsb.map(\.token), [0, 1, 2])
        let esv = Renderings.tokenUses([Renderings.Use(place: v, position: 1, english: "write"),
                                        Renderings.Use(place: v, position: 9, english: "wrote")], places: places)
        XCTAssertEqual(esv.map(\.token), [2], "a place two words share can't say which: unlinked")
        let compared = Renderings.sideBySide([.bsb, .esv], uses: [.bsb: bsb, .esv: esv], order: [:])
        XCTAssertEqual(compared.rows.count, 3, "three uses, not two")
        XCTAssertEqual(compared.rows.map { $0.english[.bsb] }, ["wrote", "write", "wrote"])
        XCTAssertNil(Renderings.token(v, position: 1, places: places))
        XCTAssertEqual(Renderings.token(v, position: 9, places: places), 2)
        // In the text's own order the joined verse runs 1, 9, 1: the BSB's second use is the word at 9.
        let joined = [v.id: [1, 9, 1]]
        let bsbJoined = Renderings.bsbUses([(v, "wrote"), (v, "write"), (v, "wrote")], places: joined)
        let esvJoined = Renderings.tokenUses([Renderings.Use(place: v, position: 9, english: "write")], places: joined)
        XCTAssertEqual(esvJoined.map(\.token), [1])
        let lined = Renderings.sideBySide([.bsb, .esv], uses: [.bsb: bsbJoined, .esv: esvJoined], order: [:])
        XCTAssertEqual(lined.rows[1].english, [.bsb: "write", .esv: "write"], "the word at 9 is the second use")
    }

    func testAVersesPlacesKeepTheTextsOwnOrder() {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "wordstudy.sqlite3").path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, original TEXT, grammar TEXT, strong TEXT);
            INSERT INTO words VALUES('Example',2,13,1,'a','','G9125'),('Example',2,13,9,'b','','G9125A'),('Example',2,13,1,'c','','G9125');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        sqlite3_close(db)
        XCTAssertEqual(ReferenceData(folder: folder).originalPlaces("G9125"), ["Example 2:13": [1, 9, 1]], "not sorted: a joined verse")
    }

    func testRenderingUsesCarryTheOriginalPlace() {
        writeRenderings()
        let uses = ReferenceData(folder: folder).renderingUses("H9001", bible: .esv)
        XCTAssertEqual(uses.map(\.position), [4, 7])
        XCTAssertEqual(uses.first?.english, "steadfast wading")
    }

    func testWithoutTheFileNothingIsCounted() {
        let reference = ReferenceData(folder: folder)
        XCTAssertEqual(reference.renderingBibles, [])
        XCTAssertNil(reference.renderingBreakdown("H9001", bible: .nasb95, order: [:]))
    }
}
