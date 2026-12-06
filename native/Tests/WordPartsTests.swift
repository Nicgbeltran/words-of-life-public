import SQLite3
import XCTest

/// Built from (lane word-parts): the word-study file's parts and checked verdicts as the card and the
/// Word study page read them (server/word_parts.py writes them).
final class WordPartsTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-parts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func make(_ sql: String) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "wordstudy.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    private let base = """
        CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT, original TEXT,
          translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
        CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
        """

    private func withParts() {
        make(base + """
            CREATE TABLE word_parts(strong TEXT, step INTEGER, ord INTEGER, part TEXT, part_strong TEXT, gloss TEXT);
            CREATE TABLE word_parts_checked(strong TEXT PRIMARY KEY, verdict TEXT, reason TEXT, source TEXT);
            INSERT INTO word_parts VALUES('G0505',0,1,'ὑποκρίνομαι','G5271','to pretend'),('G0505',0,0,'ἀ-','','not'),
              ('G1619',1,0,'ἐκτείνω','G1614','to stretch out'),('G1619',0,0,'ἐκτενής','G1618','fervent'),
              ('G5257',0,0,'ὑπό','G5259G','under'),('G5257',0,1,'ἐρέτης','','a rower'),
              ('G3341A',0,0,'μετανοέω','G3340','to repent');
            INSERT INTO word_parts_checked VALUES('G0505','fit','Not play-acting: love without pretence.','Abbott-Smith'),
              ('G5257','aid','Once an under-rower; in the NT any servant.','Abbott-Smith');
            """)
    }

    func testAWordsPartsInOrderWithItsVerdict() {
        withParts()
        let parts = ReferenceData(folder: folder).parts("G505")
        XCTAssertEqual(parts?.steps, [[WordParts.Part(text: "ἀ-", strong: nil, gloss: "not"),
                                       WordParts.Part(text: "ὑποκρίνομαι", strong: "G5271", gloss: "to pretend")]])
        XCTAssertEqual(parts?.verdict, .fit)
        XCTAssertEqual(parts?.verdict?.label, "Parts fit")
        XCTAssertEqual(parts?.source, "Abbott-Smith")
        XCTAssertEqual(parts?.cautions, false)
    }

    func testAChainOfTwoStepsWithNoVerdict() {
        withParts()
        let parts = ReferenceData(folder: folder).parts("G1619")
        XCTAssertEqual(parts?.steps.map { $0.map(\.text) }, [["ἐκτενής"], ["ἐκτείνω"]])
        XCTAssertNil(parts?.verdict)
        // Unchecked parts keep the page's caution.
        XCTAssertEqual(parts?.cautions, true)
        XCTAssertEqual(parts?.spoken, "ἐκτενής fervent; from ἐκτείνω to stretch out")
    }

    func testAMemoryAidAndAMeaningLevelNumber() {
        withParts()
        let data = ReferenceData(folder: folder)
        XCTAssertEqual(data.parts("G5257")?.verdict, .aid)
        XCTAssertEqual(data.parts("G5257")?.verdict?.label, "Memory aid only")
        XCTAssertEqual(data.parts("G5257")?.cautions, true)
        // A plain number whose row is a meaning's (and a meaning's number whose row is the plain one's).
        XCTAssertEqual(data.parts("G3341")?.steps.first?.first?.text, "μετανοέω")
        XCTAssertEqual(data.parts("G0505B")?.steps.first?.count, 2)
    }

    func testNoPartsNoRow() {
        withParts()
        let data = ReferenceData(folder: folder)
        XCTAssertNil(data.parts("G0026"))
        XCTAssertNil(data.parts("H7462"))
        XCTAssertNil(data.parts("nonsense"))
    }

    func testAWordStudyFileFromBeforeTheLane() {
        make(base)
        XCTAssertNil(ReferenceData(folder: folder).parts("G0505"))
    }
}
