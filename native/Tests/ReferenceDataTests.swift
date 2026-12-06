import SQLite3
import XCTest

/// The native reader of the web app's reference databases (server/crossrefs.py, wordstudy.py,
/// people.py write them), against small databases in the same layout.
final class ReferenceDataTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-reference-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try make("crossrefs.sqlite3", """
            CREATE TABLE crossrefs(from_book TEXT, from_chapter INTEGER, from_verse INTEGER, to_book TEXT, to_chapter INTEGER,
              to_start INTEGER, to_end_chapter INTEGER, to_end INTEGER, votes INTEGER);
            INSERT INTO crossrefs VALUES('Romans',8,28,'Genesis',50,20,50,20,40),('Romans',8,28,'Ephesians',1,11,1,11,50),
              ('Romans',8,29,'Ephesians',1,11,1,11,60),('Romans',8,29,'Ephesians',1,5,2,1,9);
            """)
        try make("wordstudy.sqlite3", """
            CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT, original TEXT,
              translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);
            CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);
            INSERT INTO words VALUES('Psalms',23,0,1,'H','מִזְמוֹר','miz.Mor','a psalm','H4210','HNcmsa'),
              ('Psalms',23,1,1,'H','יְהוָה','Yah.weh','Yahweh','H3068G','HNpt'),
              ('Psalms',23,1,2,'H','רֹעִי','ro.i','shepherd my','H7462B','HVqrmsc'),
              ('Isaiah',40,11,1,'H','כְּרֹעֶה','ke.ro.eh','like a shepherd','H7462B','HR/Vqrmsa'),
              ('John',10,11,2,'G','ποιμὴν','poimēn','shepherd','G4166','N-NSM');
            INSERT INTO lexicon VALUES('H7462B','רָעָה','ra.ah','H:V','to pasture','1) to **pasture**'),
              ('G5590','ψυχή','psychē','G:N-F','soul','soul');
            """)
        try make("people.sqlite3", """
            CREATE TABLE people(id TEXT PRIMARY KEY, slug TEXT, name TEXT, display TEXT, gender TEXT, birth INTEGER, death INTEGER,
              also_called TEXT, description TEXT, verse_count INTEGER, family TEXT, groups TEXT, events TEXT);
            CREATE TABLE places(id TEXT PRIMARY KEY, slug TEXT, name TEXT, display TEXT, feature TEXT, subtype TEXT, lat REAL, lon REAL,
              precision TEXT, aliases TEXT, description TEXT, verse_count INTEGER, events TEXT);
            CREATE TABLE events(id TEXT PRIMARY KEY, title TEXT, start INTEGER, approximate INTEGER, duration TEXT, sort_key REAL,
              participants TEXT, locations TEXT);
            CREATE TABLE mentions(kind TEXT, ident TEXT, book TEXT, chapter INTEGER, verse INTEGER);
            INSERT INTO people VALUES('boaz','boaz','Boaz','Boaz','Male',-1150,NULL,'','A man of Bethlehem.',2,
              '{"partners":["ruth"]}','["Genealogy of Jesus"]','["e1"]'),
              ('ruth','ruth','Ruth','Ruth','Female',-1115,NULL,'','',1,'{"partners":["boaz"]}','[]','[]');
            INSERT INTO places VALUES('beth','bethlehem','Bethlehem','Bethlehem','City','',31.7,35.2,'','Ephrath','',1,'[]');
            INSERT INTO events VALUES('e1','Boaz marries Ruth',-1110,1,'',0,'["boaz","ruth"]','["beth"]');
            INSERT INTO mentions VALUES('person','boaz','Ruth',4,1),('person','boaz','Ruth',4,13),('person','ruth','Ruth',4,13),
              ('place','beth','Ruth',4,11),('event','e1','Ruth',4,13);
            """)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func make(_ name: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: name).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
    }

    func testAChaptersWordsForReadingUnderTheText() {
        let data = ReferenceData(folder: folder)
        let words = data.chapterWords(book: "Psalms", chapter: 23)
        XCTAssertEqual(words.keys.sorted(), [0, 1])  // the title is verse 0
        XCTAssertEqual(words[1]?.map(\.original), ["יְהוָה", "רֹעִי"])
        XCTAssertEqual(words[1]?[1].lemma, "רָעָה")
        XCTAssertTrue(data.chapterWords(book: "Ruth", chapter: 1).isEmpty)
        XCTAssertFalse(data.hasNasbNotes)
    }

    func testCrossReferencesStrongestFirst() {
        let data = ReferenceData(folder: folder)
        XCTAssertTrue(data.hasCrossrefs)
        let refs = data.crossReferences(book: "Romans", chapter: 8, start: 28, end: 29)
        XCTAssertEqual(refs.map(\.label), ["Ephesians 1:11", "Genesis 50:20", "Ephesians 1:5 …"])
        XCTAssertEqual(refs[0].votes, 60)
        XCTAssertEqual(data.crossReferences(book: "Romans", chapter: 8, start: 30, end: 29), [])
    }

    func testWordsAndWordStudy() throws {
        let data = ReferenceData(folder: folder)
        let verses = data.verseWords(book: "Psalms", chapter: 23, start: 1, end: 1)
        XCTAssertEqual(verses.map(\.verse), [0, 1])  // the title with verse 1
        XCTAssertEqual(verses[1].words[1].lexicalGloss, "to pasture")
        XCTAssertEqual(ReferenceData.normalized("h7462"), "H7462")
        XCTAssertNil(ReferenceData.normalized("shepherd"))
        let study = try XCTUnwrap(data.wordStudy("H7462", order: ["Psalms": 19, "Isaiah": 23]))
        XCTAssertEqual(study.entry?.lemma, "רָעָה")  // the plain number takes its meaning's entry
        XCTAssertEqual(study.occurrences, 2)
        XCTAssertEqual(study.places.map(\.book), ["Psalms", "Isaiah"])
        XCTAssertEqual(data.wordStudy("H7462B", order: [:])?.glosses.count, 2)
        // Its use for the word study's breakdown: by book and by form, most first.
        let usage = data.usage("H7462")
        XCTAssertEqual(usage.byBook, [.init(name: "Psalms", count: 1), .init(name: "Isaiah", count: 1)])
        XCTAssertEqual(usage.forms.map(\.name), ["HR/Vqrmsa", "HVqrmsc"])
        XCTAssertEqual(data.usage("nonsense"), ReferenceData.Usage())
        // Every use with its form, for the word study's concordance (WordConcordance.swift).
        let uses = data.uses("H7462")
        XCTAssertEqual(uses.map(\.original), ["רֹעִי", "כְּרֹעֶה"])
        XCTAssertEqual(uses.map(\.grammar), ["HVqrmsc", "HR/Vqrmsa"])
        XCTAssertEqual(uses.first?.placeID, "Psalms 23:1")
        XCTAssertEqual(uses.first?.position, 2)
        XCTAssertEqual(data.uses("nonsense"), [])
        // Greek a commentary cites from outside its verses: the lexicon's dictionary forms and the text's forms.
        XCTAssertEqual(data.greekLexicon(for: "of ψυχη")?["ψυχη"]?.strong, "G5590")
        XCTAssertEqual(data.greekLexicon(for: "of ποιμην")?["ποιμην"]?.strong, "G4166")
        XCTAssertNil(data.greekLexicon(for: "no Greek here"))
    }

    func testPeoplePlacesAndEvents() throws {
        let data = ReferenceData(folder: folder)
        let here = data.inChapter(book: "Ruth", chapter: 4)
        XCTAssertEqual(here.people.map(\.item.name), ["Boaz", "Ruth"])
        XCTAssertEqual(here.people[0].verses, [1, 13])
        XCTAssertEqual(here.places.first?.item.name, "Bethlehem")
        let boaz = try XCTUnwrap(data.detail(here.people[0].item, order: [:]))
        XCTAssertEqual(boaz.lines.first, "Male · born c. 1151 BC")
        XCTAssertEqual(boaz.groups.map(\.label), ["Married to", "Events"])
        XCTAssertEqual(boaz.groups[0].items.map(\.name), ["Ruth"])
        XCTAssertEqual(boaz.places.count, 2)
        let event = try XCTUnwrap(data.detail(here.events[0].item, order: [:]))
        XCTAssertEqual(event.lines, ["c. 1111 BC"])
        XCTAssertEqual(event.groups.map(\.label), ["Who", "Where"])
        XCTAssertEqual(try XCTUnwrap(data.detail(here.places[0].item, order: [:])).latitude, 31.7)
        // No files: every panel is simply off.
        let none = ReferenceData(folder: folder.appending(path: "missing"))
        XCTAssertFalse(none.hasCrossrefs || none.hasWords || none.hasPeople)
        XCTAssertTrue(none.inChapter(book: "Ruth", chapter: 4).isEmpty)
    }
}
