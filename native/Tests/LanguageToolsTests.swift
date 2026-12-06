import SQLite3
import XCTest

/// BDB, LSJ and the grammars as the app reads them (server/language.py writes the tables), against
/// a small made-up library in the same layout; none of it is any lexicon's or grammar's text.
final class LanguageToolsTests: XCTestCase {
    var folder: URL!
    var library: OpenLibrary!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-language-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE language_entries(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, lemma TEXT,
              bare TEXT, language TEXT, sort INTEGER, parent TEXT, text TEXT, body BLOB, refs INTEGER, unfinished INTEGER DEFAULT 0);
            CREATE TABLE language_strongs(entry INTEGER, strong TEXT, rank INTEGER);
            CREATE TABLE language_refs(entry INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE TABLE language_images(source TEXT, name TEXT, alt TEXT, data BLOB, PRIMARY KEY(source, name));
            INSERT INTO sources VALUES('bdb','lexicon','Made-up BDB','BDB','Public domain',3,0),('lsj','lexicon','Made-up LSJ','LSJ','CC BY 4.0',1,1),
              ('uhg','grammar','Made-up Hebrew grammar','Hebrew grammar','CC BY-SA 4.0',3,0);
            INSERT INTO language_entries(id,source,key,title,lemma,bare,language,sort,parent,text,refs,unfinished) VALUES
              (1,'bdb','BDB2100','יהוה','יהוה','יהוה','hbo',2100,NULL,'made up',0,0),
              (2,'bdb','BDB430','אֱלֹהִים','אֱלֹהִים','אלהים','hbo',430,NULL,'made up',0,0),
              (3,'bdb','BDB9001','מְלַךְ','מְלַךְ','מלך','arc',9001,NULL,'made up',0,0),
              (4,'lsj','G0007G','Ἀβιά','Ἀβιά','αβια','grc',7,NULL,'made up',0,0),
              (5,'uhg','stem','Stem Formation','','stemformation','hbo',1,NULL,'made up',0,0),
              (6,'uhg','stem_qal','Stem Qal','','stemqal','hbo',2,'stem','made up',0,0),
              (7,'uhg','verb_perfect','Verb Perfect','','verbperfect','hbo',3,NULL,'made up',0,1);
            INSERT INTO language_strongs VALUES(1,'H3068',0),(1,'H0430',1),(2,'H0430',0),(3,'H4430',0),
              (4,'G0007G',0),(4,'G0007',1),(4,'G0007H',2);
            INSERT INTO language_images VALUES('bdb','7','Arabic',X'474946');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        // A made-up entry's blocks, as server/language.py stores them.
        let blocks = """
            [{"t":"p","s":["I. ",{"t":"מְלַךְ","y":"b"},{"t":"53","y":"sub"}," made-up ",{"g":"7","a":"Arabic"}," see ",{"k":"ברה","q":"ברה"}]},
             {"t":"p","l":1,"s":[{"t":"Qal","y":"b"}," ",{"r":"Ps 51:10","b":"Psalms","s":51010,"f":51010},"; ",
               {"c":"Refs 4th c.BC+","n":["4th c.BC: an author, ",{"r":"John 3:16","b":"John","s":3016,"f":3016}]}]},
             {"t":"hr"},
             {"t":"tb","c":["Example: ",{"r":"Psalms 3:1","b":"Psalms","s":3001,"f":3001}],"ex":1,"rows":[[{"s":["רַבִּים"]}],[{"s":[{"t":"rabbim","y":"b"}]}]]},
             {"t":"tb","h":1,"rows":[[{"s":["Parsing"]},{"s":["Hebrew"]}],[{"s":["third"],"w":2}]]},
             {"t":"h","l":2,"a":"verb_perfect-copulative","s":["Made-up heading"]},
             {"t":"li","l":1,"m":"•","s":["a ",{"k":"stem","e":"stem"}," point"]},
             {"t":"note","k":"Note","s":["A made-up note."]}]
            """
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "UPDATE language_entries SET body=? WHERE id=3", -1, &statement, nil)
        let body = try SermonsTests.zlib(blocks)
        _ = body.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32(body.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
        sqlite3_finalize(statement)
        library = OpenLibrary(folder: folder)
    }

    override func tearDownWithError() throws {
        library = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func testAParsingNamesItsGrammarArticles() {
        XCTAssertEqual(LanguageTools.terms("HVqp3ms").map(\.key),
                       ["stem_qal", "verb_perfect", "person_third", "gender_masculine", "number_singular"])
        XCTAssertEqual(LanguageTools.terms("HVqp3ms").first, .init(source: "uhg", key: "stem_qal", label: "Qal"))
        XCTAssertEqual(LanguageTools.terms("HC/Vqw3ms").map(\.key),
                       ["conjunction", "stem_qal", "verb_sequential_imperfect", "person_third", "gender_masculine", "number_singular"])
        XCTAssertEqual(LanguageTools.terms("HR/Ncfsa").map(\.key),
                       ["preposition", "noun_common", "gender_feminine", "number_singular", "state_absolute"])
        XCTAssertEqual(LanguageTools.terms("AVqp3ms").first, .init(source: "uag", key: "stem_peal", label: "Peal"))
        XCTAssertEqual(LanguageTools.terms("V-AAP-NPM").map(\.key),
                       ["tense_aorist", "voice_active", "mood_participle", "case_nominative", "number_plural", "gender_masculine"])
        XCTAssertEqual(LanguageTools.terms("V-PAP-DPM").map(\.label),
                       ["present", "active", "participle", "dative", "plural", "masculine"])
        XCTAssertEqual(LanguageTools.terms("V-PAI-3P").map(\.key),
                       ["tense_present", "voice_active", "mood_indicative", "person_third", "number_plural"])
        XCTAssertEqual(LanguageTools.terms("A-NSM").map(\.key), ["adjective", "case_nominative", "number_singular", "gender_masculine"])
        XCTAssertEqual(LanguageTools.terms("N-PRI").map(\.key), ["proper_noun_indeclinable"])
        XCTAssertEqual(LanguageTools.terms("CONJ").map(\.key), ["conjunction"])
        XCTAssertEqual(LanguageTools.terms("").count, 0)
        // Only the terms the grammar has an article on carry one.
        let found = library.grammarArticles("HVqp3ms")
        XCTAssertEqual(found.compactMap { $0.entry?.key }, ["stem_qal", "verb_perfect"])
        XCTAssertEqual(found.count, 5)
    }

    func testMatchingHeadwordsAndNumbers() {
        XCTAssertEqual(LanguageTools.bare("II. בָּרָא"), "ברא")
        XCTAssertEqual(LanguageTools.bare("ἀγαπάω"), "αγαπαω")
        XCTAssertEqual(LanguageTools.bare("Ἰησοῦς"), "ιησουσ")
        XCTAssertEqual(LanguageTools.strongKey("G25")?.number, "G0025")
        XCTAssertEqual(LanguageTools.strongKey("h1254a")?.extended, "H1254A")
        XCTAssertNil(LanguageTools.strongKey("love"))
    }

    func testLexiconEntriesForAWord() {
        // H0430 brings both entries BDB files under it, the one whose headword is the word's first.
        XCTAssertEqual(library.lexiconEntries(strong: "H0430", lemma: "אֱלֹהִים").map(\.key), ["BDB430", "BDB2100"])
        XCTAssertEqual(library.lexiconEntries(strong: "H430").map(\.key), ["BDB430", "BDB2100"])  // by rank: its own number first
        XCTAssertEqual(library.lexiconEntries(strong: "G0007H").map(\.key), ["G0007G"])  // a shared LSJ entry, by the extended number
        XCTAssertEqual(library.lexiconEntries(strong: "G7").map(\.key), ["G0007G"])
        XCTAssertTrue(library.lexiconEntries(strong: "G0025").isEmpty)
        XCTAssertEqual(library.languageEntry(source: "bdb", headword: "מלך")?.language, "arc")
        XCTAssertNotNil(library.languagePicture(source: "bdb", name: "7"))
    }

    func testBlocksKeepTheirStructure() throws {
        let blocks = library.languageBlocks(3)
        XCTAssertEqual(blocks.map(\.kind), ["p", "p", "hr", "tb", "tb", "h", "li", "note"])
        XCTAssertEqual(blocks[1].level, 1)
        XCTAssertEqual(blocks[1].spans[2], .ref("Ps 51:10", OpenLibrary.Ref(book: "Psalms", start: 51010, finish: 51010)))
        guard case .citation(let label, let inner) = blocks[1].spans[4] else { return XCTFail("no citation") }
        XCTAssertEqual(label, "Refs 4th c.BC+")
        XCTAssertEqual(LanguageTools.plain(inner), "4th c.BC: an author, John 3:16")
        XCTAssertEqual(blocks[0].spans[4], .picture("7", alt: "Arabic"))
        XCTAssertEqual(blocks[0].spans[6], .link("ברה", key: nil, anchor: nil, headword: "ברה"))
        XCTAssertTrue(blocks[3].example)
        XCTAssertEqual(blocks[4].header, 1)
        XCTAssertEqual(blocks[4].rows[1][0].columns, 2)
        XCTAssertEqual(blocks[5].anchor, "verb_perfect-copulative")
        XCTAssertEqual(blocks[6].spans[1], .link("stem", key: "stem", anchor: nil, headword: nil))
        // As text: the count after the headword as subscript digits, the picture by its script's name.
        let text = LanguageTools.plainText(blocks)
        XCTAssertTrue(text.hasPrefix("I. מְלַךְ₅₃ made-up ⟨Arabic⟩ see ברה\n  Qal Ps 51:10; [Refs 4th c.BC+]"), text)
        XCTAssertTrue(LanguageTools.plainText(blocks, citations: true).contains("[4th c.BC: an author, John 3:16]"))
    }

    @MainActor func testLinksOpenTheirEntries() {
        let url = LanguageText.url(entry: "verb_perfect", anchor: "verb_perfect-copulative", source: "uhg")
        XCTAssertEqual(LanguageText.page(url, library: library), .language(7, anchor: "verb_perfect-copulative"))
        XCTAssertEqual(LanguageText.page(LanguageText.url(headword: "אֱלֹהִים", source: "bdb"), library: library), .language(2, anchor: nil))
        XCTAssertNil(LanguageText.page(LanguageText.url(entry: "nothing", anchor: nil, source: "uhg"), library: library))
        XCTAssertEqual(library.grammarNeighbours(library.languageEntry(6)!).previous?.key, "stem")
        XCTAssertEqual(library.grammarNeighbours(library.languageEntry(6)!).next?.key, "verb_perfect")
        XCTAssertTrue(library.languageEntry(7)!.unfinished)
        XCTAssertEqual(library.grammarContents("uhg").map(\.parent), [nil, "stem", nil])
        // Hebrew, Greek and English as runs, so each takes its face.
        XCTAssertEqual(LanguageText.runs("see בָּרָא, ἀγαπάω").map(\.1), [.other, .hebrew, .greek])
    }

    func testNoTablesNoEntries() throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: "wol-language-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        var db: OpaquePointer?
        sqlite3_open(empty.appending(path: "library.sqlite3").path, &db)
        sqlite3_exec(db, "CREATE TABLE sources(id TEXT)", nil, nil, nil)
        sqlite3_close(db)
        let bare = OpenLibrary(folder: empty)
        XCTAssertFalse(bare.hasLanguageTools)
        XCTAssertTrue(bare.lexiconEntries(strong: "H0430").isEmpty)
        XCTAssertTrue(bare.grammarArticles("HVqp3ms").isEmpty)
    }
}
