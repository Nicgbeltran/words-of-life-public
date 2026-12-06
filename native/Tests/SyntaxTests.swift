import SQLite3
import XCTest

/// The native reader of linguistics.sqlite3 (server/syntax.py builds it; tests/test_syntax.py
/// builds this same small file from MACULA- and BHSA-shaped sources): the clause outline, a word's
/// syntax, referents, BHSA's clause atoms, and the BSB's English per line.
final class SyntaxTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-syntax-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "linguistics.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT, language TEXT, licence TEXT, attribution TEXT, url TEXT,
              units INTEGER, linked INTEGER, words INTEGER, words_linked INTEGER, exact INTEGER);
            CREATE TABLE units(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, part INTEGER,
              strong TEXT, text TEXT, after TEXT, class TEXT, role TEXT, phrase INTEGER, clause INTEGER, refers TEXT, subject TEXT);
            CREATE TABLE clauses(id INTEGER PRIMARY KEY, language TEXT, parent INTEGER, depth INTEGER, role TEXT, inside TEXT, rule TEXT);
            CREATE TABLE bhsa_words(slot INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, part INTEGER,
              text TEXT, after TEXT, phrase INTEGER, clause INTEGER, atom INTEGER);
            CREATE TABLE bhsa_phrases(id INTEGER PRIMARY KEY, function TEXT, typ TEXT, rela TEXT);
            CREATE TABLE bhsa_clauses(id INTEGER PRIMARY KEY, typ TEXT, kind TEXT, rela TEXT, txt TEXT, domain TEXT, mother INTEGER);
            CREATE TABLE bhsa_atoms(id INTEGER PRIMARY KEY, clause INTEGER, tab INTEGER, typ TEXT, code TEXT);
            CREATE TABLE labels(field TEXT, code TEXT, label TEXT, PRIMARY KEY(field, code));
            INSERT INTO sources VALUES('macula-greek','MACULA Greek (SBLGNT)','G','CC BY 4.0','MACULA Greek Linguistic Datasets, CC BY 4.0','',21,21,22,21,20),
              ('macula-hebrew','MACULA Hebrew (WLC)','H','CC BY 4.0','MACULA Hebrew Linguistic Datasets, CC BY 4.0','',8,8,5,5,5),
              ('bhsa','ETCBC BHSA','H','CC BY-NC 4.0','BHSA, CC BY-NC 4.0','',8,8,5,5,5);
            INSERT INTO labels VALUES('role','s','subject'),('role','v','verb'),('role','vc','linking verb'),('role','o','object'),
              ('role','p','predicate'),('role','adv','adverbial'),('role','pp','adverbial'),('class','noun','noun'),('class','pron','pronoun'),
              ('class','conj','conjunction'),('class','cj','conjunction'),('class','art','article'),('class','verb','verb'),
              ('bhsa.typ','xQtX','x-qatal-X clause'),('bhsa.typ','WXQt','we-X-qatal clause'),('bhsa.typ','PP','prepositional phrase'),
              ('bhsa.typ','VP','verbal phrase'),('bhsa.typ','NP','nominal phrase'),('bhsa.typ','CP','conjunctive phrase'),
              ('bhsa.function','Time','time reference'),('bhsa.function','Pred','predicate'),('bhsa.function','Subj','subject'),
              ('bhsa.function','Conj','conjunction'),('bhsa.kind','VC','verbal'),('bhsa.rela','Coor','coordinated clause'),
              ('bhsa.txt','N','narrative');
            INSERT INTO clauses VALUES(1,'H',NULL,0,NULL,NULL,'PP-V-S'),(2,'H',NULL,0,NULL,NULL,'S-V'),
              (4,'G',NULL,0,NULL,NULL,'P-VC-S'),(5,'G',NULL,0,NULL,NULL,'S-VC-P'),(6,'G',NULL,0,NULL,NULL,'S-VC-ADV'),
              (7,'G',NULL,0,NULL,NULL,'S-V'),(8,'G',7,1,NULL,'s','S-V');
            INSERT INTO units VALUES
              (10010010011,'Genesis',1,1,1,1,'H7225G','בְּ','','prep','pp',1,1,NULL,NULL),
              (10010010012,'Genesis',1,1,1,2,'H7225G','רֵאשִׁ֖ית',' ','noun','pp',1,1,NULL,NULL),
              (10010010021,'Genesis',1,1,2,1,'H1254A','בָּרָ֣א',' ','verb','v',2,1,NULL,'10010010031'),
              (10010010031,'Genesis',1,1,3,1,'H0430G','אֱלֹהִ֑ים','׃','noun','s',3,1,NULL,NULL),
              (10010020011,'Genesis',1,2,1,1,'H0776G','וְ','','cj',NULL,NULL,2,NULL,NULL),
              (10010020012,'Genesis',1,2,1,2,'H0776G','הָ','','art','s',4,2,NULL,NULL),
              (10010020013,'Genesis',1,2,1,3,'H0776G','אָ֗רֶץ',' ','noun','s',4,2,NULL,NULL),
              (10010020021,'Genesis',1,2,2,1,'H1961','הָיְתָ֥ה','׃','verb','v',5,2,NULL,NULL),
              (430010010010,'John',1,1,1,0,'G1722','Ἐν',' ','prep','p',7,4,NULL,NULL),
              (430010010020,'John',1,1,2,0,'G0746','ἀρχῇ',' ','noun','p',7,4,NULL,NULL),
              (430010010030,'John',1,1,3,0,'G1510','ἦν',' ','verb','vc',8,4,NULL,NULL),
              (430010010040,'John',1,1,4,0,'G3588','ὁ',' ','det','s',9,4,NULL,NULL),
              (430010010050,'John',1,1,5,0,'G3056','λόγος',', ','noun','s',9,4,NULL,NULL),
              (430010010060,'John',1,1,6,0,'G2532','καὶ',' ','conj',NULL,NULL,5,NULL,NULL),
              (430010010070,'John',1,1,7,0,'G3588','ὁ',' ','det','s',10,5,NULL,NULL),
              (430010010080,'John',1,1,8,0,'G3056','λόγος',' ','noun','s',10,5,NULL,NULL),
              (430010010090,'John',1,1,9,0,'G1510','ἦν',' ','verb','vc',11,5,NULL,NULL),
              (430010010100,'John',1,1,10,0,'G4314','πρὸς',' ','prep','p',12,5,NULL,NULL),
              (430010010110,'John',1,1,11,0,'G3588','τὸν',' ','det','p',12,5,NULL,NULL),
              (430010010120,'John',1,1,12,0,'G2316','θεόν','. ','noun','p',12,5,NULL,NULL),
              (430010020010,'John',1,2,1,0,'G3778','οὗτος',' ','pron','s',13,6,'430010010050',NULL),
              (430010020020,'John',1,2,2,0,'G1161','δὲ',' ','conj',NULL,NULL,6,NULL,NULL),
              (430010020030,'John',1,2,3,0,'G1510','ἦν',' ','verb','vc',14,6,NULL,NULL),
              (430010020040,'John',1,2,4,0,'G1722','ἐν',' ','prep','adv',15,6,NULL,NULL),
              (430010020050,'John',1,2,5,0,'G0746','ἀρχῇ','. ','noun','adv',15,6,NULL,NULL),
              (430010030010,'John',1,3,1,0,'G3956','πάντα',' ','adj','s',16,7,NULL,NULL),
              (430010030020,'John',1,3,2,0,'G3739','ὃ',' ','pron','s',17,8,'430010030010',NULL),
              (430010030030,'John',1,3,3,0,'G1096','γέγονεν',' ','verb','v',18,8,NULL,NULL),
              (430010030040,'John',1,3,5,0,'G1096','ἐγένετο','. ','verb','v',19,7,NULL,'430010030010');
            INSERT INTO bhsa_words VALUES(1,'Genesis',1,1,1,0,'בְּ','',15,11,13),(2,'Genesis',1,1,1,1,'רֵאשִׁ֖ית',' ',15,11,13),
              (3,'Genesis',1,1,2,0,'בָּרָ֣א',' ',16,11,13),(4,'Genesis',1,1,3,0,'אֱלֹהִ֑ים','׃ ',17,11,13),
              (5,'Genesis',1,2,1,0,'וְ','',18,12,14),(6,'Genesis',1,2,1,1,'הָ','',19,12,14),(7,'Genesis',1,2,1,2,'אָ֗רֶץ',' ',19,12,14),
              (8,'Genesis',1,2,2,0,'הָיְתָ֥ה','׃ ',19,12,14);
            INSERT INTO bhsa_phrases VALUES(15,'Time','PP',NULL),(16,'Pred','VP',NULL),(17,'Subj','NP',NULL),(18,'Conj','CP',NULL),
              (19,'Subj','NP',NULL);
            INSERT INTO bhsa_clauses VALUES(11,'xQtX','VC','NA','?N','N',NULL),(12,'WXQt','VC','Coor','?N','N',11);
            INSERT INTO bhsa_atoms VALUES(13,11,0,'xQtX','0'),(14,12,1,'WXQt','200');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testOutlineLinesDepthsAndPlaces() {
        let data = SyntaxData(folder: folder)
        XCTAssertTrue(data.isAvailable)
        let outline = data.outline(book: "John", chapter: 1, start: 1, end: 3)
        XCTAssertFalse(outline.hebrew)
        XCTAssertEqual(outline.lines.map(\.text), ["Ἐν ἀρχῇ ἦν ὁ λόγος,", "καὶ ὁ λόγος ἦν πρὸς τὸν θεόν.", "οὗτος δὲ ἦν ἐν ἀρχῇ.",
                                                   "πάντα", "ὃ γέγονεν", "ἐγένετο."])
        XCTAssertEqual(outline.lines.map(\.depth), [0, 0, 0, 0, 1, 0])
        XCTAssertEqual(outline.lines.map(\.place), ["main clause", "main clause", "main clause", "main clause", "clause within the subject", "main clause"])
        XCTAssertEqual(outline.lines.map(\.resumes), [false, false, false, false, false, true])
        // Only verse 3: its nested clause is still a level in, the shallowest at 0.
        XCTAssertEqual(data.outline(book: "John", chapter: 1, start: 3, end: 3).lines.map(\.depth), [0, 1, 0])
        XCTAssertTrue(data.outline(book: "John", chapter: 2, start: 1, end: 3).isEmpty)
        XCTAssertFalse(SyntaxData(folder: folder.appending(path: "elsewhere")).isAvailable)
    }

    func testReferents() {
        let outline = SyntaxData(folder: folder).outline(book: "John", chapter: 1, start: 2, end: 3)
        let found = outline.referents.map { "\($0.unit.text)\($0.implied ? " (subject)" : "") → " + $0.targets.map { "\($0.word) \($0.label)" }.joined() }
        XCTAssertEqual(found, ["οὗτος → λόγος John 1:1", "ὃ → πάντα John 1:3", "ἐγένετο (subject) → πάντα John 1:3"])
    }

    func testAWordsSyntax() {
        let data = SyntaxData(folder: folder)
        let logos = data.word(book: "John", chapter: 1, verse: 1, position: 5)
        XCTAssertEqual(logos.parts.map(\.role), ["subject"])
        XCTAssertEqual(SyntaxData.printed(logos.parts[0].phrase), "ὁ λόγος,")
        XCTAssertEqual(SyntaxData.printed(logos.parts[0].clause), "Ἐν ἀρχῇ ἦν ὁ λόγος,")
        XCTAssertEqual(logos.parts[0].place, "main clause")
        XCTAssertEqual(data.word(book: "John", chapter: 1, verse: 2, position: 1).referents.first?.targets.first?.word, "λόγος")
        // A Hebrew word: its morphemes, each with its role, and BHSA's reading apart.
        let earth = data.word(book: "Genesis", chapter: 1, verse: 2, position: 1)
        XCTAssertEqual(earth.parts.map(\.unit.text), ["וְ", "הָ", "אָ֗רֶץ"])
        XCTAssertEqual(earth.parts.map(\.role), [nil, "subject", "subject"])
        XCTAssertEqual(earth.parts[0].kind, "conjunction")
        XCTAssertEqual(earth.bhsa.map(\.function), ["conjunction", "subject", "subject"])
        XCTAssertEqual(earth.bhsa.first?.clause, "we-X-qatal clause")
        XCTAssertEqual(earth.bhsa.first?.textType, "narrative")
        XCTAssertEqual(data.word(book: "Genesis", chapter: 1, verse: 1, position: 2).referents.first?.targets.first?.word, "אֱלֹהִ֑ים")
        XCTAssertTrue(data.word(book: "John", chapter: 9, verse: 1, position: 1).isEmpty)
    }

    func testBHSAClauseAtoms() {
        let outline = SyntaxData(folder: folder).outline(book: "Genesis", chapter: 1, start: 1, end: 2)
        XCTAssertTrue(outline.hebrew)
        XCTAssertEqual(outline.lines.map(\.text), ["בְּרֵאשִׁ֖ית בָּרָ֣א אֱלֹהִ֑ים׃", "וְהָאָ֗רֶץ הָיְתָ֥ה׃"])
        XCTAssertEqual(outline.atoms.map(\.tab), [0, 1])
        XCTAssertEqual(outline.atoms.map(\.type), ["x-qatal-X clause", "we-X-qatal clause"])
        XCTAssertEqual(outline.atoms.map(\.relation), ["", "coordinated clause"])
        XCTAssertEqual(outline.atoms[0].phrases.map { "\($0.function): \($0.text)" },
                       ["time reference: בְּרֵאשִׁ֖ית", "predicate: בָּרָ֣א", "subject: אֱלֹהִ֑ים׃"])
        XCTAssertEqual(outline.atoms[1].phrases.map(\.function), ["conjunction", "subject"])
    }

    func testPairsAndKeysAsPython() {
        let same: (Character, Character) -> Bool = { $0 == $1 }
        XCTAssertEqual(SyntaxData.pairs(Array("abxc"), Array("abc"), same: same).map { [$0.0, $0.1] }, [[0, 0], [1, 1], [3, 2]])
        XCTAssertEqual(SyntaxData.pairs(Array("aa"), Array("a"), same: same).map { [$0.0, $0.1] }, [[0, 0]])
        XCTAssertEqual(SyntaxData.greekKey("Λόγος,"), "λογοσ")
        XCTAssertEqual(SyntaxData.greekKey("ἀλλ᾽"), "αλλ")
        XCTAssertEqual(SyntaxData.consonants("הָיְתָ֥ה׃ ס"), "היתה")
        XCTAssertEqual(SyntaxData.consonants("אָ֗רֶץ"), "ארצ")
    }

    /// As tests/test_syntax.py's: θεός (a word the BSB reads and these verses don't) goes with the
    /// word before it, and οἶδα-like numbering differences fall back to the spelling.
    func testEnglishInTheBSBsOrder() {
        let data = SyntaxData(folder: folder)
        let lines = data.outline(book: "John", chapter: 1, start: 1, end: 2).lines
        func w(_ position: Int, _ order: Int, _ original: String, _ strong: String, _ english: String, _ punct: String = "") -> OpenLibrary.AlignedWord {
            OpenLibrary.AlignedWord(position: position, language: "Greek", original: original, translit: "", parsing: "", strong: strong,
                                    english: english == "-" ? "" : english, withNext: false, unrendered: english == "-", punct: punct, order: order)
        }
        let bsb: [(verse: Int, words: [OpenLibrary.AlignedWord])] = [
            (1, [w(1, 1, "Ἐν", "G1722", "In"), w(2, 2, "ἀρχῇ", "G0746", "[the] beginning"), w(3, 3, "ἦν", "G1510", "was"),
                 w(4, 4, "ὁ", "G3588", "the"), w(5, 5, "Λόγος", "G3056", "Word", ","), w(6, 6, "καὶ", "G2532", "and"),
                 w(7, 7, "ὁ", "G3588", "the"), w(8, 8, "Λόγος", "G3056", "Word"), w(9, 9, "ἦν", "G1510", "was"),
                 w(10, 10, "πρὸς", "G4314", "with"), w(11, 11, "τὸν", "G3588", "-"), w(12, 12, "Θεόν", "G2316", "God", ".")]),
            (2, [w(2, 13, "οὗτος", "G9999", "He"), w(1, 14, "δὲ", "G1161", "And"), w(3, 15, "ἦν", "G1510", "was"),
                 w(6, 16, "θεός", "G2316", "God"), w(4, 17, "ἐν", "G1722", "in"), w(5, 18, "ἀρχῇ", "G0746", "[the] beginning", ".")]),
        ]
        XCTAssertEqual(SyntaxData.english(lines, bsb: bsb).map(\.english),
                       ["In [the] beginning was the Word,", "and the Word was with God.", "And He was in [the] beginning. God"])
    }

    func testTheFileGoesToEveryDevice() {
        XCTAssertTrue(ReferenceSync.files.contains("linguistics.sqlite3"))
        XCTAssertEqual(LibraryFiles.label("linguistics.sqlite3"), "clauses and referents")
    }
}
