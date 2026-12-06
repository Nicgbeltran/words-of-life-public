import SQLite3
import XCTest

/// The Greek and Hebrew search (OriginalSearch.swift, OriginalSearchEngine.swift): queries read as
/// server/original_search.py reads them (the shared made-up cases in tests/original-search-cases.json),
/// codes matched to parsings, and searches on a made-up word table, none of it Scripture.
final class OriginalSearchTests: XCTestCase {
    // MARK: Reading queries

    func testTheSharedCasesReadAsPythonReadsThem() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "tests/original-search-cases.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let cases = try XCTUnwrap(object?["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 100)
        for c in cases {
            let query = try XCTUnwrap(c["query"] as? String)
            if let error = c["error"] as? String {
                XCTAssertThrowsError(try OriginalSearch.parse(query), query) { thrown in
                    XCTAssertEqual((thrown as? OriginalSearch.Problem)?.message, error, query)
                }
            } else if let parsed = c["parsed"] as? [String: Any] {
                do {
                    let read = try OriginalSearch.parse(query).canonical()
                    XCTAssertEqual(NSDictionary(dictionary: read), NSDictionary(dictionary: parsed), query)
                } catch {
                    XCTFail("\(query): \(error)")
                }
            }
            if let looks = c["looks"] as? Bool {
                XCTAssertEqual(OriginalSearch.looksOriginal(query), looks, "looks: \(query)")
            }
        }
    }

    /// W1-30: every Try example reads as a search (each was checked to find uses in the word data),
    /// and the empty field's placeholder is one of them (lane old-findings: it was still the search
    /// that found nothing).
    func testTheTryExamplesAllReadAsSearches() throws {
        XCTAssertFalse(OriginalSearch.examples.contains("G25 aorist imperative in John"), "finds no use")
        XCTAssertTrue(OriginalSearch.examples.contains(OriginalSearch.placeholder), "the placeholder isn't a Try example")
        for example in OriginalSearch.examples + [OriginalSearch.placeholder] {
            XCTAssertNoThrow(try OriginalSearch.parse(example), example)
        }
    }

    func testWordsFoldAccentsPointsAndFinalLetters() {
        XCTAssertEqual(OriginalSearch.fold("ἀγαπάω"), "αγαπαω")
        XCTAssertEqual(OriginalSearch.fold("λόγος"), "λογοσ")
        XCTAssertEqual(OriginalSearch.fold("חֶ֫סֶד"), "חסד")
        XCTAssertEqual(OriginalSearch.fold("חַסְדְּךָ֗"), "חסדכ")
        XCTAssertEqual(OriginalSearch.fold("che.sed"), "chesed")
        XCTAssertEqual(OriginalSearch.fold("agapaō"), "agapao")
        XCTAssertEqual(OriginalSearch.loose("hesed"), OriginalSearch.loose("che.sed"))
        XCTAssertEqual(OriginalSearch.loose("khesed"), OriginalSearch.loose("chesed"))
        XCTAssertEqual(OriginalSearch.suggestion("aoristt"), "aorist")
        XCTAssertEqual(OriginalSearch.suggestion("hiphal"), "hiphil")
        XCTAssertNil(OriginalSearch.suggestion("naphal"), "a real word (to fall), not a misspelt niphal")
    }

    func testCodesMatchTheirParsings() throws {
        func matches(_ query: String, _ language: String, _ code: String) throws -> Bool {
            OriginalSearch.codeMatches(try OriginalSearch.parse(query), language: language, code: code)
        }
        for (code, yes) in [("V-AAM-2P", true), ("V-2AAM-2S", true), ("V-ADM-2P", true), ("V-PAM-2S", false), ("V-AAI-3S", false), ("N-NSM", false)] {
            XCTAssertEqual(try matches("aorist imperative", "G", code), yes, code)
        }
        XCTAssertTrue(try matches("second aorist", "G", "V-2AAI-3S"))
        XCTAssertFalse(try matches("second aorist", "G", "V-AAI-3S"))
        XCTAssertTrue(try matches("perfect passive participle", "G", "V-RPP-ASF"))
        XCTAssertTrue(try matches("perfect passive participle", "G", "V-REP-NPM"), "middle or passive counts as passive")
        XCTAssertFalse(try matches("perfect passive participle", "G", "V-RAP-NSM"))
        XCTAssertTrue(try matches("negative", "G", "PRT-N"))
        XCTAssertFalse(try matches("nominative", "G", "PRT-N"), "PRT-N is a negative particle, not a case")
        XCTAssertTrue(try matches("demonstrative", "G", "CONJ + G1565=D-NSM"), "a crasis is both its words")
        XCTAssertTrue(try matches("proper noun", "G", "N-NSM-P"))
        XCTAssertTrue(try matches("proper noun", "G", "N-PRI"))
        XCTAssertTrue(try matches("proper noun", "H", "HNpm"))
        XCTAssertTrue(try matches("qal perfect 3ms", "H", "HVqp3ms"))
        XCTAssertTrue(try matches("qal perfect 3ms", "H", "Hc/Vqq3ms"), "the consecutive perfect is a perfect")
        XCTAssertFalse(try matches("qal perfect 3ms", "H", "AVqp3ms"), "Aramaic q is peal, not qal")
        XCTAssertFalse(try matches("qal perfect 3ms", "H", "HVqp3fs"))
        XCTAssertTrue(try matches("peal perfect", "H", "AVqp3ms"))
        XCTAssertTrue(try matches("Vqp3ms", "H", "AVqp3ms"), "a bare code is Hebrew or Aramaic")
        XCTAssertTrue(try matches("wayyiqtol", "H", "Hc/Vqw3ms"))
        XCTAssertTrue(try matches("construct", "H", "HR/Ncmsc"))
        XCTAssertTrue(try matches("HR/Ncmsc", "H", "HR/Ncmsc"))
        XCTAssertFalse(try matches("HR/Ncmsc", "H", "HNcmsc"))
        XCTAssertTrue(try matches("suffix 2ms", "H", "HNcmsc/Sp2ms"))
        XCTAssertTrue(try matches("common", "H", "HVqp3cp"), "c and b are both common")
        XCTAssertFalse(try matches("aorist imperative", "H", "HVqv2ms"), "aorist is never Hebrew")
    }

    // MARK: Searching a made-up word table

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-original-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.makeTables(in: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Made-up words, glosses and verses (tests/test_original_search.py has the same): a heron that
    /// wades in Greek, a pond that splashes in Hebrew, and an Aramaic splash in Daniel.
    static let nasb = ["John 1:1": "The heron waded.", "John 1:2": "Wade, and keep wading.", "Romans 2:5": "Having waded, a heron rested.",
                       "Romans 2:6": "Wade not."]

    static func makeTables(in folder: URL) throws {
        func run(_ file: String, _ sql: String) throws {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(folder.appending(path: file).path, &db), SQLITE_OK)
            var error: UnsafeMutablePointer<CChar>?
            let code = sqlite3_exec(db, sql, nil, nil, &error)
            XCTAssertEqual(code, SQLITE_OK, error.map { String(cString: $0) } ?? "")
            sqlite3_close(db)
        }
        try run("wordstudy.sqlite3", """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT,
              original TEXT, translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
            CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
            INSERT INTO lexicon VALUES('G9001','ἐρωδιός','erōdios','G:N-M','heron',''),('G9002','βαδίζω','badizō','G:V','to wade',''),
              ('G9002A','βαδίζω','badizō','G:V','to wade across',''),('H9003A','אֲגַם','a.gam','H:N-M','pond',''),
              ('H9004','שָׁכַשׁ','sha.khash','H:V','to splash','');
            INSERT INTO words VALUES
              ('Genesis',1,2,1,'H','אֲגַם','a.gam','pond','H9003A','HNcmsa'),
              ('Genesis',1,2,2,'H','שָׁכַשׁ','sha.khash','he splashed','H9004','HVqp3ms'),
              ('Genesis',1,3,1,'H','וַיִּשְׁכֹּשׁ','vai.yish.kosh','and he splashed','H9004','Hc/Vqw3ms'),
              ('Genesis',1,3,2,'H','בַּאֲגַם','ba.a.gam','in the pond','H9003A','HRd/Ncmsa'),
              ('Psalms',3,0,1,'H','אֲגַם','a.gam','pond','H9003A','HNcmsa'),
              ('Daniel',2,4,1,'H','שְׁכַשׁ','she.khash','he splashed','H9004','AVqp3ms'),
              ('John',1,1,1,'G','ὁ','ho','the','G3588','T-NSM'),
              ('John',1,1,2,'G','ἐρωδιὸς','erōdios','heron','G9001','N-NSM'),
              ('John',1,1,3,'G','ἐβάδισεν','ebadisen','waded','G9002','V-AAI-3S'),
              ('John',1,2,1,'G','βαδίσατε','badisate','wade','G9002','V-AAM-2P'),
              ('John',1,2,2,'G','βάδιζε','badize','keep wading','G9002A','V-PAM-2S'),
              ('Romans',2,5,1,'G','βαδίσας','badisas','having waded','G9002','V-AAP-NSM'),
              ('Romans',2,5,2,'G','ἐρωδιοῦ','erōdiou','of a heron','G9001','N-GSM'),
              ('Romans',2,6,1,'G','βαδίσατε','badisate','wade','G9002','V-AAM-2P'),
              ('Romans',2,6,2,'G','οὐ','ou','not','G3756','PRT-N');
            """)
        try run(NasbWords.fileName, """
            CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
            CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER, PRIMARY KEY(verse, word)) WITHOUT ROWID;
            INSERT INTO verses VALUES(1,'John',1,1,3,'\(NasbWords.hash(nasb["John 1:1"]!))'),(2,'John',1,2,4,'\(NasbWords.hash(nasb["John 1:2"]!))'),
              (3,'Romans',2,5,5,'\(NasbWords.hash(nasb["Romans 2:5"]!))'),(4,'Romans',2,6,2,'\(NasbWords.hash(nasb["Romans 2:6"]!))');
            INSERT INTO links VALUES(1,1,2,'',0),(1,2,3,'',0),(2,0,1,'',0),(2,2,2,'',0),(2,3,2,'',0),(3,0,1,'',0),(3,1,1,'',0),(3,3,2,'',0),(4,0,1,'',0);
            """)
    }

    private func search(_ text: String, _ filter: OriginalSearch.Filter = .init(), verses: Int = 60) throws -> OriginalSearch.Results {
        try OriginalSearch.Engine(folder: folder).search(try OriginalSearch.parse(text), filter: filter, verses: verses)
    }

    func testEveryUseWithBooksFormsWordsAndLinkedEnglish() throws {
        let r = try search("G9002")
        XCTAssertEqual(r.total, 5)
        XCTAssertEqual(r.verses, 4)
        XCTAssertEqual(r.byBook.map { "\($0.book) \($0.count)" }, ["John 3", "Romans 2"])
        XCTAssertEqual(r.lemmas.map { "\($0.strong) \($0.lemma) \($0.count)" }, ["G9002 βαδίζω 4", "G9002A βαδίζω 1"])
        XCTAssertEqual(r.forms.first.map { "\($0.spelling) \($0.key.grammar) \($0.count)" }, "βαδίσατε V-AAM-2P 2")
        let first = try XCTUnwrap(r.page.first)
        XCTAssertEqual(first.id, "John 1:1")
        XCTAssertEqual(first.hits.first?.nasbWords, [2])
        XCTAssertEqual(first.nasbHash, NasbWords.hash(Self.nasb["John 1:1"]!))
        XCTAssertEqual(r.page[1].hits[1].nasbWords, [2, 3], "two NASB95 words for one Greek word")
    }

    func testParsingBooksAndLanguagesTogether() throws {
        XCTAssertEqual(try search("aorist imperative in NT").page.map(\.id), ["John 1:2", "Romans 2:6"])
        XCTAssertEqual(try search("G9002 aorist in Rom-Gal").total, 2)
        XCTAssertEqual(try search("qal perfect").total, 1, "the Aramaic peal in Daniel is not a qal")
        XCTAssertEqual(try search("Vqp3ms").total, 2, "a bare code takes in the Aramaic")
        XCTAssertEqual(try search("imperative").total, 3)
        XCTAssertEqual(try search("noun").total, 5)
    }

    func testFiltersNarrowTheListAndKeepTheOtherCounts() throws {
        var r = try search("G9002", .init(book: "Romans"))
        XCTAssertEqual(r.total, 2)
        XCTAssertEqual(r.page.map(\.book), ["Romans", "Romans"])
        XCTAssertEqual(r.byBook.count, 2, "the books chart stays whole while one is chosen")
        r = try search("G9002", .init(form: .init(strong: "G9002", grammar: "V-AAM-2P")))
        XCTAssertEqual(r.total, 2)
        XCTAssertEqual(r.forms.count, 4, "the forms stay whole while one is chosen")
        r = try search("G9002", .init(strong: "G9002A"))
        XCTAssertEqual(r.total, 1)
        XCTAssertEqual(r.lemmas.count, 2)
        let query = try OriginalSearch.parse("noun")
        let more = try OriginalSearch.Engine(folder: folder).page(query, filter: .init(), offset: 2, limit: 2)
        XCTAssertEqual(more.map(\.id), ["Psalms 3:0", "John 1:1"])
    }

    func testWordsFoundByTheirLettersOrSpelling() throws {
        XCTAssertEqual(try search("ἐρωδιός").total, 2)
        XCTAssertEqual(try search("ἐρωδιοῦ").total, 2, "a form in the text finds its word")
        XCTAssertEqual(try search("אגם").total, 3)
        XCTAssertEqual(try search("badizo").total, 5)
        XCTAssertEqual(try search("agam").total, 3)
        XCTAssertEqual(try search("shakhash").total, 3)
        XCTAssertEqual(try search("shachash").total, 3, "a looser spelling of the same letters")
        XCTAssertEqual(try search("badizo or agam").total, 8)
        XCTAssertThrowsError(try search("heronic")) {
            XCTAssertEqual(($0 as? OriginalSearch.Problem)?.message, "No Greek or Hebrew word is spelled “heronic”.")
        }
        XCTAssertThrowsError(try search("G9999")) {
            XCTAssertEqual(($0 as? OriginalSearch.Problem)?.message, "No Greek or Hebrew word is numbered “G9999”.")
        }
    }

    func testAPsalmTitleHasNoEnglishAndNoFileSaysSo() throws {
        let title = try XCTUnwrap(try search("H9003A").page.first { $0.book == "Psalms" })
        XCTAssertEqual(title.verse, 0)
        XCTAssertNil(title.nasbHash)
        XCTAssertEqual(title.passage, PassageRef(book: "Psalms", chapter: 3, verse: 1), "a title opens at its psalm's first verse")
        let empty = FileManager.default.temporaryDirectory.appending(path: "wol-original-none-\(UUID().uuidString)")
        XCTAssertThrowsError(try OriginalSearch.Engine(folder: empty).search(try OriginalSearch.parse("G25"))) {
            XCTAssertEqual(($0 as? OriginalSearch.Problem)?.message, "The Greek and Hebrew words aren’t on this device yet (wordstudy.sqlite3).")
        }
    }

    // MARK: The English marked in a verse

    func testTheLinkedWordsAreMarkedOnlyInTheTextTheyWereMadeFor() {
        let text = Self.nasb["John 1:2"]!
        let hash = NasbWords.hash(text)
        let runs = OriginalSearch.runs(text, hash: hash, words: [2, 3])
        XCTAssertEqual(runs.map(\.text), ["Wade, and ", "keep wading", "."])
        XCTAssertEqual(runs.map(\.marked), [false, true, false])
        XCTAssertEqual(OriginalSearch.runs(text, hash: hash, words: [0, 3]).map(\.text), ["Wade", ", and keep ", "wading", "."])
        XCTAssertEqual(OriginalSearch.runs(text + " Changed.", hash: hash, words: [2]).map(\.marked), [false], "another text marks nothing")
        XCTAssertEqual(OriginalSearch.runs(text, hash: nil, words: [2]).count, 1)
    }

    // MARK: Timing on this Mac's data (opt-in, read only)

    /// `TEST_RUNNER_WOL_ORIGINAL_SEARCH_TIMING=1`: searches the real wordstudy.sqlite3 (read only) and
    /// writes how long each took to the folder in `TEST_RUNNER_WOL_ORIGINAL_SEARCH_REPORT`, if given.
    func testTimingOnTheRealWordTable() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WOL_ORIGINAL_SEARCH_TIMING"] == "1" else { throw XCTSkip("opt-in: WOL_ORIGINAL_SEARCH_TIMING=1") }
        let home = URL.applicationSupportDirectory.appending(path: "Words of Life")
        let engine = OriginalSearch.Engine(folder: home)
        var lines: [String] = []
        for text in ["G25", "aorist imperative in NT", "H2617", "G25 aorist imperative in John", "agapao", "chesed",
                     "qal perfect 3ms in Genesis", "noun genitive in Romans", "ἠγάπησεν", "verb", "G25", "aorist imperative in NT"] {
            let query = try OriginalSearch.parse(text)
            let start = Date()
            let r = try engine.search(query)
            let ms = Date().timeIntervalSince(start) * 1000
            lines.append(String(format: "%@: %d uses, %d verses, %d books, %d forms, %d words; %.0f ms", text, r.total, r.verses, r.byBook.count,
                                r.formCount, r.lemmas.count, ms))
        }
        if let report = env["WOL_ORIGINAL_SEARCH_REPORT"] {
            try lines.joined(separator: "\n").write(toFile: report, atomically: true, encoding: .utf8)
        }
        print(lines.joined(separator: "\n"))
    }
}
