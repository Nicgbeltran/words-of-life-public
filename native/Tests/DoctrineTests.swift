import SQLite3
import SwiftData
import XCTest

/// A subject's Doctrine page (lane w1-doctrine, Model/Doctrine.swift) on made-up reference files:
/// confession articles matched by their own headings and words, the honest "none", proof texts ranked
/// and joined, Strong's contents rows, and his notes on the proof texts (Bible notes only).
final class DoctrineTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "doctrine-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try makeFiles()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func run(_ file: String, _ sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: file).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var error: UnsafeMutablePointer<CChar>?
        let ok = sqlite3_exec(db, sql, nil, nil, &error)
        XCTAssertEqual(ok, SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    /// Made-up confessions (no confession's real words), subjects and a scanned book's contents.
    private func makeFiles() throws {
        try run("library.sqlite3", """
            CREATE TABLE creeds(id TEXT PRIMARY KEY, title TEXT, year TEXT, format TEXT, authors TEXT, items INTEGER);
            CREATE TABLE creed_items(creed TEXT, ord INTEGER, label TEXT, title TEXT, question TEXT, text TEXT, PRIMARY KEY(creed, ord));
            CREATE TABLE creed_proofs(creed TEXT, item INTEGER, book TEXT, start INTEGER, finish INTEGER);
            CREATE VIRTUAL TABLE creeds_fts USING fts5(creed UNINDEXED, ord UNINDEXED, question, text, tokenize='porter unicode61');
            INSERT INTO creeds VALUES('westminster_confession_of_faith','Westminster Confession of Faith','1646','Confession','',4),
              ('westminster_shorter_catechism','Westminster Shorter Catechism','1647','Catechism','',3),
              ('london_baptist_1689','1689 London Baptist Confession','1689','Confession','',1),
              ('belgic_confession_of_faith','Belgic Confession','1561','Canon','',3),
              ('council_of_orange','Council of Orange','529','Canon','',2),
              ('made_up_creed','A Made-up Creed','1900','Creed','',1);
            INSERT INTO creed_items VALUES
              ('westminster_confession_of_faith',0,'11.1','Of Justification','','Made-up words on being counted righteous.'),
              ('westminster_confession_of_faith',1,'11.2','Of Justification','','More made-up words.'),
              ('westminster_confession_of_faith',2,'28.1','Of Baptism','','Made-up words on washing.'),
              ('westminster_confession_of_faith',3,'2.1','Of God, and of the Holy Trinity','','Made-up words on God.'),
              ('westminster_shorter_catechism',0,'Q. 33','','What is justification?','A made-up answer.'),
              ('westminster_shorter_catechism',1,'Q. 34','','What is adoption?','A made-up answer about sons who are justified.'),
              ('westminster_shorter_catechism',2,'Q. 94','','What is baptism?','A made-up answer on washing.'),
              ('london_baptist_1689',0,'11.1','Of Justification','','Made-up words again.'),
              ('belgic_confession_of_faith',0,'Art. 23','The Justification of Sinners','','Made-up words of the Belgic.'),
              ('belgic_confession_of_faith',1,'Art. 34','The Sacrament of Baptism','','Made-up washing.'),
              ('belgic_confession_of_faith',2,'Art. 1','The Only God','','Made-up words on the one God.'),
              ('council_of_orange',0,'Canon 5','Canon 5','','A made-up canon: no one is justified by his works.'),
              ('council_of_orange',1,'Canon 6','Canon 6','','A made-up canon on grace.'),
              ('made_up_creed',0,'','','','We believe made-up things.');
            INSERT INTO creeds_fts(creed, ord, question, text) SELECT creed, ord, question, text FROM creed_items;
            INSERT INTO creed_proofs VALUES('westminster_confession_of_faith',0,'Romans',3024,3024),
              ('westminster_confession_of_faith',0,'Romans',4005,4005),
              ('westminster_confession_of_faith',1,'Romans',3024,3026),
              ('westminster_confession_of_faith',1,'Galatians',2016,2016),
              ('westminster_confession_of_faith',2,'Matthew',28019,28019),
              ('london_baptist_1689',0,'Romans',3024,3024),
              ('belgic_confession_of_faith',0,'Romans',3025,3025),
              ('belgic_confession_of_faith',0,'Genesis',15006,15006),
              ('westminster_shorter_catechism',0,'Romans',4005,4005);
            """)
        try run(Subjects.fileName, """
            CREATE TABLE areas(id TEXT PRIMARY KEY, name TEXT NOT NULL, about TEXT NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE subjects(id TEXT PRIMARY KEY, area TEXT NOT NULL, name TEXT NOT NULL, about TEXT NOT NULL, ord INTEGER NOT NULL,
              words TEXT NOT NULL, works INTEGER NOT NULL, sections INTEGER NOT NULL, sermons INTEGER NOT NULL, documents INTEGER NOT NULL);
            CREATE TABLE subject_words(subject TEXT NOT NULL, word TEXT NOT NULL);
            CREATE TABLE subject_links(subject TEXT NOT NULL, other TEXT NOT NULL, weight REAL NOT NULL, ord INTEGER NOT NULL);
            CREATE TABLE subject_verses(subject TEXT NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, weight REAL NOT NULL);
            CREATE TABLE subject_bible(subject TEXT NOT NULL, book TEXT NOT NULL, refs INTEGER NOT NULL);
            CREATE TABLE placed(kind TEXT NOT NULL, item TEXT NOT NULL, work TEXT NOT NULL, title TEXT NOT NULL, words INTEGER NOT NULL,
              subject TEXT NOT NULL, score REAL NOT NULL, rank INTEGER NOT NULL);
            CREATE TABLE work_subjects(work TEXT NOT NULL, subject TEXT NOT NULL, score REAL NOT NULL, items INTEGER NOT NULL, rank INTEGER NOT NULL);
            CREATE TABLE work_bible(work TEXT NOT NULL, book TEXT NOT NULL, refs INTEGER NOT NULL);
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
            INSERT INTO areas VALUES('salvation','Salvation','Made up.',0),('god','God','Made up.',1),('devotion','Devotion','Made up.',2);
            INSERT INTO subjects VALUES('justification','salvation','Justification','Made-up justifying.',0,'[]',1,3,0,1),
              ('baptism','salvation','Baptism','Made-up washing.',1,'[]',0,1,0,0),
              ('attributes','god','The attributes of God','Made-up attributes.',2,'[]',0,1,0,0),
              ('waiting','devotion','Waiting on God','Made-up waiting.',3,'[]',0,1,0,0);
            INSERT INTO subject_words VALUES('justification','justified'),('justification','declared righteous'),('justification','ordered'),
              ('waiting','waiting on god'),('waiting','be still');
            INSERT INTO subject_verses VALUES('waiting','Psalms',46010,5),('waiting','Isaiah',40031,4);
            INSERT INTO work_subjects VALUES('book:made-up','justification',0.4,3,0);
            INSERT INTO placed VALUES('vault','04 Research/Made up.md','vault:Research','A made-up note on it',300,'justification',2.0,0);
            """)
        try run("facsimiles.sqlite3", """
            CREATE TABLE facsimiles(id TEXT PRIMARY KEY, ord INTEGER, title TEXT, short TEXT, author TEXT, edition TEXT, about TEXT,
              licence TEXT, source TEXT, file TEXT, pages INTEGER, bytes INTEGER, sha256 TEXT, searchable INTEGER, opens TEXT);
            CREATE TABLE pages(facsimile TEXT, page INTEGER, label TEXT, PRIMARY KEY(facsimile, page));
            CREATE TABLE contents(facsimile TEXT, ord INTEGER, depth INTEGER, title TEXT, page INTEGER, label TEXT, key TEXT);
            CREATE TABLE entries(facsimile TEXT, kind TEXT, key TEXT, title TEXT, page INTEGER, last INTEGER, certain INTEGER);
            INSERT INTO facsimiles VALUES('strong-theology-3',0,'Made-up Theology III','Strong, Systematic Theology III','A. H. Strong','','',
              '','','facsimile-strong-theology-3.pdf',200,0,'',0,'section');
            INSERT INTO pages VALUES('strong-theology-3',98,'81');
            INSERT INTO contents VALUES('strong-theology-3',0,0,'Part VI. Soteriology',10,'1',NULL),
              ('strong-theology-3',1,2,'IV. Justification',98,'81',NULL),
              ('strong-theology-3',2,2,'V. Sanctification',120,'103',NULL);
            """)
    }

    // MARK: Words

    func testStemsAndNumberedHeadings() {
        XCTAssertEqual(Doctrine.stem("justification"), "justif")
        XCTAssertEqual(Doctrine.stem("justified"), "justif")
        XCTAssertEqual(Doctrine.stem("justify"), "justif")
        XCTAssertEqual(Doctrine.stem("Scriptures"), "scriptur")
        XCTAssertEqual(Doctrine.stem("scripture"), "scriptur")
        XCTAssertEqual(Doctrine.stem("election"), Doctrine.stem("elected"))
        XCTAssertNotEqual(Doctrine.stem("faithfulness"), Doctrine.stem("faith"))
        XCTAssertTrue(Doctrine.isNumbered("Canon 4"))
        XCTAssertTrue(Doctrine.isNumbered("Art. II"))
        XCTAssertTrue(Doctrine.isNumbered("XI"))
        XCTAssertFalse(Doctrine.isNumbered("XI. Justification"))
        XCTAssertFalse(Doctrine.isNumbered("Of the Civil Magistrate"), "civil is a word, not a number")
        XCTAssertEqual(Doctrine.normalized("XI. Justification"), "justification")
    }

    func testHeadingsMatchByTheSubjectsOwnWords() {
        let t = Doctrine.terms(id: "justification", name: "Justification", words: ["justified", "declared righteous", "ordered"])
        XCTAssertTrue(Doctrine.matches(heading: "Of Justification", t))
        XCTAssertTrue(Doctrine.matches(heading: "The Justification of Sinners", t))
        XCTAssertTrue(Doctrine.matches(heading: "XI. Justification", t))
        XCTAssertTrue(Doctrine.matches(heading: "How Sinners Are Declared Righteous", t), "a phrase of its words")
        XCTAssertFalse(Doctrine.matches(heading: "Of Baptism", t))
        XCTAssertFalse(Doctrine.matches(heading: "The Order and Discipline of the Church", t), "an inflected word counts only through the full-text index")
        let god = Doctrine.terms(id: "holiness-of-god", name: "The holiness of God", words: [])
        XCTAssertFalse(Doctrine.matches(heading: "Of God's Eternal Decree", god), "God alone says nothing")
    }

    func testAlsoMatchesNamesOnlyRealSubjects() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "shared/subjects.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let ids = Set(((json["areas"] as? [[String: Any]]) ?? []).flatMap { ($0["subjects"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } })
        XCTAssertEqual(ids.count, 193)
        for id in Doctrine.alsoMatches.keys { XCTAssertTrue(ids.contains(id), "\(id) is no subject") }
        XCTAssertFalse(Doctrine.alsoMatches.values.flatMap { $0 }.contains { Doctrine.normalized($0).isEmpty })
    }

    // MARK: The page's reading

    func testConfessionsSideBySideAndProofTextsRanked() {
        let loaded = Doctrine.Loaded.read("justification", folder: folder)
        XCTAssertEqual(loaded.confessionCount, 6)
        XCTAssertEqual(loaded.columns.map(\.creed), ["westminster_confession_of_faith", "westminster_shorter_catechism", "london_baptist_1689",
                                                     "belgic_confession_of_faith", "council_of_orange"], "Westminster first, then the library's order")
        XCTAssertEqual(loaded.columns[0].articles.map(\.ord), [0, 1], "both sections of Of Justification, not Of Baptism")
        XCTAssertFalse(loaded.columns[0].byWords)
        XCTAssertEqual(loaded.columns[1].articles.map(\.ord), [0], "the catechism by its question, not an answer that only mentions it")
        XCTAssertTrue(loaded.columns[1].byWords)
        XCTAssertEqual(loaded.columns[4].articles.map(\.ord), [0], "a numbered canon by its words")
        XCTAssertEqual(Doctrine.countLine(loaded), "6 articles in 5 confessions")
        // Romans 3:24–26 joined from three confessions, Romans 4:5 from two, then one each in Bible order.
        XCTAssertEqual(loaded.proofs.map(\.ref.label), ["Romans 3:24–26", "Romans 4:5", "Genesis 15:6", "Galatians 2:16"],
                       "\(loaded.proofs.map(\.ref.label))")
        XCTAssertEqual(loaded.proofs.map(\.confessions), [3, 2, 1, 1])
        XCTAssertFalse(loaded.proofsFromSubject)
        XCTAssertEqual(loaded.strong.map(\.title), ["IV. Justification"])
        XCTAssertEqual(loaded.strong.first.map(Doctrine.strongLabel), "Strong, Systematic Theology III, p. 81: IV. Justification")
        XCTAssertEqual(loaded.works.map(\.work), ["book:made-up"])
        XCTAssertEqual(loaded.documents.map(\.title), ["A made-up note on it"])
        let baptism = Doctrine.Loaded.read("baptism", folder: folder)
        XCTAssertEqual(baptism.columns.map(\.creed), ["westminster_confession_of_faith", "westminster_shorter_catechism", "belgic_confession_of_faith"])
        let attributes = Doctrine.Loaded.read("attributes", folder: folder)
        XCTAssertEqual(attributes.columns.flatMap { $0.articles.map(\.heading) }, ["Of God, and of the Holy Trinity", "The Only God"],
                       "the reviewed list's exact headings")
    }

    func testNoneMatchingSaysSoAndFallsBackToTheSubjectsVerses() {
        let loaded = Doctrine.Loaded.read("waiting", folder: folder)
        XCTAssertTrue(loaded.columns.isEmpty)
        XCTAssertEqual(Doctrine.noneLine(loaded.confessionCount), "None of the 6 confessions in your library has an article on this subject.")
        XCTAssertTrue(loaded.proofsFromSubject)
        XCTAssertEqual(loaded.proofs.map(\.ref.label), ["Psalm 46:10", "Isaiah 40:31"])
        XCTAssertTrue(Doctrine.Loaded.read("no-such-subject", folder: folder).subject == nil)
    }

    /// Seen on the iPad simulator (2026-11-28): Justification's first proof text read "Romans 3:22–999".
    func testAProofToTheChapterEndReadsItsLastVerse() {
        let last: (String, Int) -> Int? = { book, chapter in book == "Romans" && chapter == 3 ? 31 : book == "Romans" && chapter == 5 ? 21 : nil }
        let toEnd = OpenLibrary.Ref(book: "Romans", start: OpenLibrary.position(3, 22), finish: OpenLibrary.position(3, 999))
        XCTAssertEqual(Doctrine.toChapterEnd(toEnd, lastVerse: last).label, OpenLibrary.Ref(book: "Romans", start: 3022, finish: 3031).label)
        XCTAssertFalse(Doctrine.toChapterEnd(toEnd, lastVerse: last).label.contains("999"))
        let chapter = OpenLibrary.Ref(book: "Romans", start: OpenLibrary.position(5, 1), finish: OpenLibrary.position(5, 999))
        XCTAssertEqual(Doctrine.toChapterEnd(chapter, lastVerse: last), chapter, "a whole chapter stays as it is")
        let plain = OpenLibrary.Ref(book: "Romans", start: 4005, finish: 4008)
        XCTAssertEqual(Doctrine.toChapterEnd(plain, lastVerse: last), plain)
        let unknown = OpenLibrary.Ref(book: "Example", start: 1002, finish: 1999)
        XCTAssertEqual(Doctrine.toChapterEnd(unknown, lastVerse: last), unknown, "no chapter to read: left alone")
    }

    func testColumnsComeFromTheWidthOffered() {
        XCTAssertEqual(Doctrine.columnCount(for: 1200), 3)
        XCTAssertEqual(Doctrine.columnCount(for: 744), 2, "an iPad in portrait")
        XCTAssertEqual(Doctrine.columnCount(for: 390), 1, "an iPhone")
    }

    @MainActor
    func testNotesOnProofTextsAreBibleNotesOnly() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-doctrine-\(UUID().uuidString)")!,
                             keepsArchive: false)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let bible = try model.actions.newNote(anchor, body: "On the Bible's verse")
        let onBook = try model.actions.newNote(anchor, body: "On a commentary's page")
        onBook.resource = "commentary:made-up"
        try container.mainContext.save()
        model.changed()
        let proofs = [Doctrine.Proof(ref: OpenLibrary.Ref(book: "Example", start: 1001, finish: 1002), confessions: 2)]
        XCTAssertEqual(Doctrine.places(proofs).map(\.verse), [1, 2])
        XCTAssertEqual(model.notes(on: Doctrine.places(proofs)).map(\.uid), [bible.uid])
        // A proof text kept as a topic study item (the Topic Guide's pattern).
        let items = Doctrine.studyItems(proofs[0].ref, reason: "proof text", library: library)
        XCTAssertEqual(items.map(\.reference), ["Example 1:1–2"])
    }

    /// Each subject's tab names it ("Justification · Doctrine"); the subject list stays "Doctrine".
    @MainActor
    func testTheTabNamesItsSubject() throws {
        let container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-doctrine-\(UUID().uuidString)")!, keepsArchive: false,
                             subjects: Subjects(folder: folder))
        XCTAssertEqual(model.title(of: .library(.doctrine("justification"))), "Justification · Doctrine")
        XCTAssertEqual(model.title(of: .library(.doctrine("baptism"))), "Baptism · Doctrine")
        XCTAssertEqual(model.title(of: .library(.doctrine(""))), "Doctrine")
    }
}
