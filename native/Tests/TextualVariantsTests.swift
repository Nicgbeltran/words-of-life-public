import SQLite3
import XCTest

/// The native reader of variants.sqlite3 (server/variants.py writes it), against a small made-up
/// database in the same layout: none of it is any edition's or manuscript's text.
final class TextualVariantsTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-variants-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "variants.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, about TEXT, version TEXT,
              units INTEGER, ord INTEGER);
            CREATE TABLE sigla(source TEXT, siglum TEXT, name TEXT, about TEXT, ord INTEGER, PRIMARY KEY(source, siglum));
            CREATE TABLE rated_units(id TEXT PRIMARY KEY, source TEXT, book TEXT, chapter INTEGER, verse INTEGER, end_chapter INTEGER,
              end_verse INTEGER, word INTEGER, hebrew_ref TEXT, remark TEXT, suggestion TEXT);
            CREATE TABLE rated_readings(id TEXT PRIMARY KEY, unit TEXT, ord INTEGER, text TEXT, literal TEXT, rating TEXT, factors TEXT,
              versions TEXT);
            CREATE TABLE factors(source TEXT, code TEXT, title TEXT, text TEXT, PRIMARY KEY(source, code));
            CREATE TABLE ratings(source TEXT, code TEXT, meaning TEXT, PRIMARY KEY(source, code));
            CREATE TABLE edition_units(id TEXT PRIMARY KEY, source TEXT, book TEXT, chapter INTEGER, verse INTEGER, end_chapter INTEGER,
              end_verse INTEGER, word INTEGER, base TEXT, minor INTEGER, note TEXT);
            CREATE TABLE edition_readings(id TEXT PRIMARY KEY, unit TEXT, ord INTEGER, text TEXT, english TEXT, editions TEXT, kind TEXT);
            CREATE TABLE witnesses(source TEXT, siglum TEXT, class INTEGER, name TEXT, verses INTEGER, ord INTEGER, PRIMARY KEY(source, siglum));
            CREATE TABLE witness_verses(id TEXT PRIMARY KEY, source TEXT, witness TEXT, book TEXT, chapter INTEGER, verse INTEGER,
              state TEXT, mes TEXT, reading TEXT);
            INSERT INTO sources VALUES('hottp','ratings','HOTTP','HOTTP','CC BY-SA 4.0','about','',1,0),
              ('sblgnt','editions','SBLGNT apparatus','SBLGNT','CC BY 4.0','about','',2,1),
              ('tagnt','editions','TAGNT','TAGNT','CC BY 4.0','about','',2,2),
              ('cntr','manuscripts','CNTR','CNTR','CC BY-SA 4.0','about','',4,3);
            INSERT INTO sigla VALUES('sblgnt','RP','Robinson–Pierpont (2005)','Byzantine',0);
            INSERT INTO factors VALUES('hottp','12','Other scribal errors','Made-up explanation.');
            INSERT INTO ratings VALUES('hottp','B','Made-up meaning of B.');
            INSERT INTO rated_units VALUES('hottp:1','hottp','Psalms',18,0,18,0,2,'18:1','a remark','See Remark');
            INSERT INTO rated_readings VALUES('hottp:1.1','hottp:1',1,'אבג','first','B','[]','[["RSV","one"],["LUT","eins"]]'),
              ('hottp:1.2','hottp:1',2,'[דהו]','second','','["12(?)"]','[]');
            INSERT INTO edition_units VALUES('sblgnt:John.7.52.1','sblgnt','John',7,52,8,11,1,'αβγ',0,''),
              ('tagnt:John.8.3#01','tagnt','John',8,3,8,3,1,'δεζ',0,''),
              ('tagnt:John.8.3#05','tagnt','John',8,3,8,3,5,'ηθ',1,'');
            INSERT INTO edition_readings VALUES('sblgnt:John.7.52.1.1','sblgnt:John.7.52.1',1,'αβγ','','SBLGNT WH','reading'),
              ('sblgnt:John.7.52.1.2','sblgnt:John.7.52.1',2,'αβγ + 7:53–8:11: κλμ','','RP','reading'),
              ('tagnt:John.8.3#01.1','tagnt:John.8.3#01',1,'δεζ','made-up','NA28 TR','reading'),
              ('tagnt:John.8.3#01.2','tagnt:John.8.3#01',2,'','','SBL','omit'),
              ('tagnt:John.8.3#05.1','tagnt:John.8.3#05',1,'ηθ','','NA28','reading'),
              ('tagnt:John.8.3#05.2','tagnt:John.8.3#05',2,'ηι','','TR','add conjecture');
            INSERT INTO witnesses VALUES('cntr','P99',1,'Papyrus 99 (𝔓99)',2,0),('cntr','01',1,'01 · Codex Sinaiticus (ℵ)',1,1),
              ('cntr','05',1,'05 · Codex Bezae (D)',1,2);
            INSERT INTO witness_verses VALUES('cntr:P99:43008003','cntr','P99','John',8,3,'absent','-',''),
              ('cntr:05:43008003','cntr','05','John',8,3,'text','αβ%γ^','αβγ̣[δ]'),
              ('cntr:01:43008003','cntr','01','John',8,3,'absent','-',''),
              ('cntr:P99:43008004','cntr','P99','John',8,4,'absent?','-~','');
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testAPlaceReachingLaterVersesShowsOnThem() {
        let variants = TextualVariants(folder: folder)
        XCTAssertTrue(variants.isAvailable)
        let found = variants.passage(book: "John", chapter: 8, start: 3, end: 4)
        // SBLGNT's place at 7:52, where Robinson–Pierpont adds 7:53–8:11, shows on 8:3 too.
        XCTAssertEqual(found.editions.map(\.id), ["sblgnt:John.7.52.1", "tagnt:John.8.3#01"])
        XCTAssertEqual(found.minor.map(\.id), ["tagnt:John.8.3#05"])
        XCTAssertEqual(found.places, 2)
        XCTAssertEqual(found.editions[1].readings.map(\.kind), [.reading, .omits])
        XCTAssertEqual(found.editions[1].readings[0].editions, ["NA28", "TR"])
        XCTAssertEqual(found.minor[0].readings[1].kind, .adds)
        XCTAssertTrue(found.minor[0].readings[1].conjecture)
        XCTAssertEqual(variants.siglum("sblgnt", "RP")?.name, "Robinson–Pierpont (2005)")
        // Manuscripts in CNTR's order within each verse; a verse absent is its own state.
        XCTAssertEqual(found.manuscripts.map { "\($0.witness.short) \($0.verse) \($0.state.rawValue)" },
                       ["𝔓99 3 absent", "01 ℵ 3 absent", "05 D 3 text", "𝔓99 4 absent?"])
        XCTAssertEqual(found.manuscripts[2].reading, "αβγ̣[δ]")
        let counts = variants.counts(book: "John", chapter: 8, start: 3, end: 4)
        XCTAssertEqual(counts.places, 2)
        XCTAssertEqual(counts.manuscripts, 3)
        XCTAssertTrue(variants.passage(book: "John", chapter: 9, start: 1, end: 3).isEmpty)
    }

    func testRatingsWithFactorsAndAPsalmTitle() {
        let variants = TextualVariants(folder: folder)
        // A psalm's title is verse 0, which comes with verse 1.
        let found = variants.passage(book: "Psalms", chapter: 18, start: 1, end: 1)
        XCTAssertEqual(found.rated.count, 1)
        let readings = found.rated[0].readings
        XCTAssertTrue(readings[0].preferred)
        XCTAssertFalse(readings[1].preferred)
        XCTAssertEqual(readings[0].versions, [.init(siglum: "RSV", rendering: "one"), .init(siglum: "LUT", rendering: "eins")])
        XCTAssertEqual(readings[1].factors, [.init(code: "12(?)", title: "Other scribal errors", explanation: "Made-up explanation.")])
        XCTAssertEqual(variants.ratingMeaning("B"), "Made-up meaning of B.")
        XCTAssertEqual(TextualVariants.ratingWords("B"), "probably the earliest text, with some doubt")
        XCTAssertTrue(variants.passage(book: "Psalms", chapter: 18, start: 2, end: 2).rated.isEmpty)
    }

    func testAMissingFileTurnsThePanelOff() {
        let variants = TextualVariants(folder: folder.appending(path: "nowhere"))
        XCTAssertFalse(variants.isAvailable)
        XCTAssertTrue(variants.passage(book: "John", chapter: 8, start: 3, end: 3).isEmpty)
        XCTAssertEqual(variants.counts(book: "John", chapter: 8, start: 3, end: 3).places, 0)
    }

    func testReadingRunsAndNames() {
        let runs = TextualVariants.runs("⋯ αβ[γδ] ε ⟨first written: [ζ]⟩ η")
        XCTAssertEqual(runs.map(\.text), ["⋯", " αβ", "[γδ]", " ε ", "⟨first written: [ζ]⟩", " η"])
        XCTAssertEqual(runs.map { "\($0.kind)" }, ["gap", "text", "lost", "text", "note", "text"])
        XCTAssertEqual(TextualVariants.shortName("P66", cls: 1), "𝔓66")
        XCTAssertEqual(TextualVariants.shortName("03", cls: 1), "03 B")
        XCTAssertEqual(TextualVariants.shortName("0162", cls: 1), "0162")
        XCTAssertEqual(TextualVariants.shortName("61873", cls: 2), "TM 61873")
        XCTAssertEqual(TextualVariants.shortName("Orig", cls: 3), "Orig")
    }

    func testNasbNotesThatSpeakOfManuscripts() {
        XCTAssertTrue(TextualVariants.isTextualNote("Later mss add vv 9-20"))
        XCTAssertTrue(TextualVariants.isTextualNote("So with ancient versions; M.T. omits *and*"))
        XCTAssertTrue(TextualVariants.isTextualNote("As in some mss of the LXX; Heb omits *thirty*"))
        XCTAssertFalse(TextualVariants.isTextualNote("Lit *out of his belly*"))
        XCTAssertFalse(TextualVariants.isTextualNote("Most authorities associate this with Ex 3:14"))
        var chapter = NasbChapter()
        chapter.verses[53] = NasbVerse(notes: [NasbNote(offset: 0, letter: "a", text: "Later mss add the story"),
                                               NasbNote(offset: 4, letter: "b", text: "Or *work*")])
        let notes = TextualVariants.textualNotes(chapter, start: 52, end: 53)
        XCTAssertEqual(notes.map { "\($0.verse)\($0.note.letter)" }, ["53a"])
        XCTAssertTrue(TextualVariants.textualNotes(nil, start: 1, end: 3).isEmpty)
    }
}
