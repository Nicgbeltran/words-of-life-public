import SQLite3
import XCTest

/// The word card's lines on who does it, the Septuagint's word, what kind of "if" and who is speaking
/// (lane content-wordcard): read from a made-up linguistics.sqlite3 in the shape server/syntax.py
/// builds (tests/test_syntax.py builds the same tables from source-shaped files), and said in words.
final class WordCardFactsTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-wordfacts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func make(_ extra: String, tables: Bool = true) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "linguistics.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT, language TEXT, licence TEXT, attribution TEXT, url TEXT,
              units INTEGER, linked INTEGER, words INTEGER, words_linked INTEGER, exact INTEGER);
            CREATE TABLE units(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, part INTEGER,
              strong TEXT, text TEXT, after TEXT, class TEXT, role TEXT, phrase INTEGER, clause INTEGER, refers TEXT, subject TEXT);
            CREATE TABLE labels(field TEXT, code TEXT, label TEXT, PRIMARY KEY(field, code));
            INSERT INTO labels VALUES('frame','doer','Who does it'),('frame','what','Whom or what'),('frame','to','To or for whom');
            -- A made-up verse in John's shape: "Alpha loved the beta", Alpha speaking.
            INSERT INTO units VALUES
              (430090010010,'John',9,1,1,0,'G1111','ἄλφα',' ','noun','s',1,1,NULL,NULL),
              (430090010020,'John',9,1,2,0,'G0025','ἠγάπησεν',' ','verb','v',2,1,NULL,NULL),
              (430090010030,'John',9,1,3,0,'G3588','τὸν',' ','det','o',3,1,NULL,NULL),
              (430090010040,'John',9,1,4,0,'G2222','βῆτα',' ','noun','o',3,1,NULL,NULL),
              (430090010050,'John',9,1,5,0,'G1487','εἰ',' ','conj',NULL,NULL,2,NULL,NULL),
              (430090010060,'John',9,1,6,0,'G0846','αὐτόν','. ','pron','o',4,2,'430090010010',NULL),
              (430090010070,'John',9,1,7,0,'G1325','ἔδωκεν','. ','verb','v',5,2,NULL,NULL),
            -- Hebrew: a verb with its object suffix ("judge me"), the suffix pointing back to a name.
              (190900010011,'Psalms',90,1,1,1,'H1732','דָוִד',' ','noun',NULL,NULL,3,NULL,NULL),
              (190900010021,'Psalms',90,1,2,1,'H8199','שָׁפְטֵ','','verb','v',6,3,NULL,NULL),
              (190900010022,'Psalms',90,1,2,2,'H8199','נִי',' ','pron','o',7,3,'190900010011',NULL);
            """
        if tables {
            sql += """
                CREATE TABLE frames(unit INTEGER, seq INTEGER, arg TEXT, role TEXT, target INTEGER);
                CREATE TABLE septuagint(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, strong TEXT,
                  PRIMARY KEY(book, chapter, verse, position)) WITHOUT ROWID;
                CREATE TABLE greek_words(strong TEXT PRIMARY KEY, lemma TEXT, gloss TEXT);
                CREATE TABLE conditional_words(unit INTEGER PRIMARY KEY, line TEXT, reference TEXT);
                CREATE TABLE speeches(start INTEGER, end INTEGER, speaker TEXT, alternate TEXT, kind TEXT);
                INSERT INTO sources VALUES('nt-conditionals','Conditionals','G','CC BY-SA 4.0','CanIL attribution','',1,1,0,0,0);
                """
        }
        sql += extra
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    /// The English for each made-up word, as NASB95's links would give it.
    private let english: [Int: String] = [1: "Alpha", 2: "loved", 4: "beta", 6: "him", 7: "gave"]

    private func facts(_ book: String, _ chapter: Int, _ position: Int, nasbPage: Bool = true) -> WordCardFacts {
        let raw = SyntaxData(folder: folder).cardFacts(book: book, chapter: chapter, verse: 1, position: position)
        return WordCardFacts.make(raw, verse: 1, position: position, nasbPage: nasbPage) { t in
            t.book == "Psalms" ? (t.position == 1 ? "David" : "judge me") : t.position.flatMap { self.english[$0] }
        }
    }

    func testWhoDoesItInTheVersesWords() {
        make("""
            INSERT INTO frames VALUES(430090010020,0,'A0','doer',430090010010),(430090010020,1,'A1','what',430090010040),
              (430090010070,0,'A0','doer',430090010010),(430090010070,1,'A2','to',430090010060);
            INSERT INTO speeches VALUES(430090010010,430090010070,'Alpha',NULL,'speech'),(430090010020,430090010030,'Gamma','Delta','speech');
            """)
        let loved = facts("John", 9, 2)
        XCTAssertEqual(loved.rolesLine, "Who does it: “Alpha” · Whom or what: “beta”")
        XCTAssertTrue(loved.namesDoer)
        // The innermost quotation, with its other possible speaker.
        XCTAssertEqual(loved.speaker, "Gamma speaking (or Delta)")
        XCTAssertEqual(facts("John", 9, 4).speaker, "Alpha speaking")
        // A pronoun says who it is.
        XCTAssertEqual(facts("John", 9, 7).rolesLine, "Who does it: “Alpha” · To or for whom: “him (Alpha)”")
        // Other Bibles close their quotations elsewhere: no speaker off NASB95's page.
        XCTAssertNil(facts("John", 9, 2, nasbPage: false).speaker)
        XCTAssertTrue(facts("John", 9, 1).roles.isEmpty)
    }

    func testASuffixOfTheWordNamesOnlyWhoItIs() {
        make("INSERT INTO frames VALUES(190900010021,0,'A1','what',190900010022);")
        XCTAssertEqual(facts("Psalms", 90, 2).rolesLine, "Whom or what: “David”")
    }

    func testTheSeptuagintsWordAndTheIfLine() {
        make("""
            INSERT INTO septuagint VALUES('Psalms',90,1,2,'G2919');
            INSERT INTO greek_words VALUES('G2919','κρίνω','to judge');
            INSERT INTO conditional_words VALUES(430090010050,'the speaker takes it as true · a warning','John 9:1');
            """)
        let judge = facts("Psalms", 90, 2)
        XCTAssertEqual(judge.septuagint, SyntaxData.Septuagint(strong: "G2919", lemma: "κρίνω", gloss: "to judge"))
        XCTAssertNil(judge.ifSentence)
        XCTAssertEqual(facts("John", 9, 5).ifSentence, "This “if”: the speaker takes it as true · a warning")
        XCTAssertEqual(SyntaxData(folder: folder).attribution("nt-conditionals"), "CanIL attribution")
    }

    /// The iPad may hold the file from before the rebuild: the card is as it was.
    func testAnOlderFileGivesNoLines() {
        make("", tables: false)
        XCTAssertTrue(facts("John", 9, 2).isEmpty)
        XCTAssertTrue(SyntaxData(folder: folder.appending(path: "elsewhere")).cardFacts(book: "John", chapter: 9, verse: 1, position: 2).isEmpty)
    }

    func testNamingRules() {
        XCTAssertEqual(WordCardFacts.trimmed(["of", "David"]), "David")
        XCTAssertEqual(WordCardFacts.trimmed(["the", "mountains", "of"]), "mountains")
        XCTAssertEqual(WordCardFacts.trimmed(["[is]", "shepherd"]), "is shepherd")
        XCTAssertNil(WordCardFacts.trimmed(["the"]))
        XCTAssertEqual(WordCardFacts.firstRun([7, 3, 4]), [3, 4])
        XCTAssertEqual(WordCardFacts.speaking("Scripture", alternate: nil), "Quoting Scripture")
        XCTAssertEqual(WordCardFacts.speaking("God", alternate: "Ezekiel"), "God speaking (or Ezekiel)")
    }

    /// Where the roles name who does it, the form line doesn't say it again from the form.
    func testTheFormLineLeavesTheDoerToTheRoles() throws {
        let greek = try XCTUnwrap(PlainGrammar.explain("V-AAI-3S", hebrew: false))
        XCTAssertTrue(greek.line.contains("did it"))
        XCTAssertEqual(greek.line(namingDoer: true), "It says what happened.")
        XCTAssertEqual(greek.line(namingDoer: false), greek.line)
        let hebrew = try XCTUnwrap(PlainGrammar.explain("HVqp3ms", hebrew: true))
        XCTAssertTrue(hebrew.line.contains("Who:"))
        XCTAssertFalse(hebrew.line(namingDoer: true).contains("Who:"))
        // A command keeps saying whom it tells.
        let command = try XCTUnwrap(PlainGrammar.explain("HVqv2ms", hebrew: true))
        XCTAssertEqual(command.line(namingDoer: true), command.line)
    }
}
