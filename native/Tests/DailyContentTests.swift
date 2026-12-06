import SQLite3
import SwiftData
import XCTest

/// The hymn books by collection and number, Robertson's Harmony and Koechlin's Day by Day
/// (Model/OpenLibrary.swift, Harmony.swift, DayByDay.swift), against a small made-up
/// library.sqlite3 in server/media.py's, server/harmony.py's and server/devotionals.py's layout;
/// none of it is any work's text. OpenLibraryTests keeps the hymns table as older libraries had it.
@MainActor
final class DailyContentTests: XCTestCase {
    var folder: URL!
    var openLibrary: OpenLibrary!
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-daily-content-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // Day by Day: the first days, then day 1,825; the rest made up in a loop below.
        var calendar = "", comments = ""
        for i in 0..<Daily.koechlinLength {
            let key = try XCTUnwrap(Daily.koechlinKey(i))
            let codes = i == 0 ? #"["Example 1:1-2","Example 1:4"]"# : #"["Example 1"]"#
            calendar += "('koechlin','\(key)','\(codes)'),"
            if i < 3 || i == Daily.koechlinLength - 1 {
                comments += "('koechlin','\(key)','day','Example 1:1-2; Example 1:4','','Example',1001,1002,'Made-up comment \(i).\n\nSecond.'),"
            }
        }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE hymns(id INTEGER PRIMARY KEY, title TEXT, text TEXT, credits TEXT, copyright TEXT, score BLOB,
              collection TEXT, number TEXT, ord INTEGER, metre TEXT, first_line TEXT);
            CREATE TABLE hymn_refs(hymn INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO hymns VALUES(1,'Zed Made-up Hymn','1. Open words','Words: Made Up','public domain.',NULL,'open-hymnal',NULL,0,NULL,'Open words'),
              (2,'Made-up first line','Made-up first line,\nSecond line.\n\nAnother stanza.','','public domain.',NULL,'little-flock-1881','1',0,'C.M.','Made-up first line'),
              (3,'Made-up hymn ten','Words.','','public domain.',NULL,'little-flock-1881','10',1,'S.M.','Made-up hymn ten'),
              (4,'Appendix made-up hymn','Words.','','public domain.',NULL,'little-flock-1881','27A',2,'L.M.','Appendix made-up hymn'),
              (5,'Psalm 6, first version (L.M.)','Words.','','public domain.',NULL,'scottish-psalter','6',0,'8.8.8.8','Made-up'),
              (6,'Psalm 6, second version (C.M.)','Words.','','public domain.',NULL,'scottish-psalter','6',1,'8.6.8.6','Made-up two');
            INSERT INTO hymn_refs VALUES(1,'Example',1001,1004),(3,'Example',1002,1002),(5,'Psalms',6001,6999);
            INSERT INTO sources VALUES('open-hymnal','hymns','Made-up Hymnal','Open Hymnal','Free; Xiphos module',1,0),
              ('little-flock-1881','hymns','Made-up Little Flock (1881)','Little Flock','Public domain; STEM Publishing’s edition',3,1),
              ('scottish-psalter','hymns','Made-up Psalter (1650)','Scottish Psalter','Public domain; CCEL’s edition',2,2),
              ('robertson-harmony','harmony','Made-up Harmony','Robertson’s Harmony','Public domain; Gutenberg',3,0),
              ('koechlin','calendar','Made-up Day by Day','Day by Day','STEM, personal study',1825,1);
            CREATE TABLE harmony_parts(source TEXT, part INTEGER, label TEXT, title TEXT, period TEXT, intro TEXT, PRIMARY KEY(source, part));
            CREATE TABLE harmony_sections(source TEXT, id TEXT, ord INTEGER, part INTEGER, parent TEXT, label TEXT, title TEXT, notes TEXT,
              PRIMARY KEY(source, id));
            CREATE TABLE harmony_passages(source TEXT, section TEXT, ord INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO harmony_parts VALUES('robertson-harmony',7,'Part VII','The Made-up Ministry','§§ 64-71','Intro.'),
              ('robertson-harmony',8,'Part VIII','The Made-up Training','§§ 72-95. (Probably A.D. 29)','');
            INSERT INTO harmony_sections VALUES('robertson-harmony','64',0,7,NULL,'64','Made-up Parables','a. A made-up note.'),
              ('robertson-harmony','64.1a',1,7,'64','64.1a','(a) Made-up Sower',''),
              ('robertson-harmony','72',2,8,NULL,'72','Feeding of the Made-up Five Thousand','a. One.\n\nb. Two.'),
              ('robertson-harmony','73',3,8,NULL,'73','Across Two Chapters','');
            INSERT INTO harmony_passages VALUES('robertson-harmony','64',0,'Mark',4001,4034),('robertson-harmony','64.1a',0,'Mark',4003,4025),
              ('robertson-harmony','72',0,'Mark',6030,6044),('robertson-harmony','72',1,'John',6001,6013),('robertson-harmony','72',2,'Luke',9010,9017),
              ('robertson-harmony','73',0,'John',2023,3002);
            CREATE TABLE reading_calendar(plan TEXT, day TEXT, readings TEXT, PRIMARY KEY(plan, day));
            INSERT INTO reading_calendar VALUES \(calendar.dropLast());
            CREATE TABLE devotional(source TEXT, day TEXT, time TEXT, title TEXT, quote TEXT, book TEXT, start INTEGER,
              finish INTEGER, text TEXT, PRIMARY KEY(source, day, time));
            INSERT INTO devotional VALUES \(comments.dropLast());
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        openLibrary = OpenLibrary(folder: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testHymnsLookUpByCollectionAndNumber() {
        XCTAssertEqual(OpenLibrary.hymnLookup("Little Flock 27a").map { [$0.collection, $0.number] }, ["little-flock-1881", "27A"])
        XCTAssertEqual(OpenLibrary.hymnLookup("LF 10").map { [$0.collection, $0.number] }, ["little-flock-1881", "10"])
        XCTAssertEqual(OpenLibrary.hymnLookup("Psalter D1").map { [$0.collection, $0.number] }, ["scottish-psalter", "D1"])
        XCTAssertNil(OpenLibrary.hymnLookup("grace 2"))
        XCTAssertNil(OpenLibrary.hymnLookup("123"))
        XCTAssertTrue(openLibrary.hasHymnCollections)
        XCTAssertEqual(openLibrary.hymnCollections().map(\.short), ["Open Hymnal", "Little Flock", "Scottish Psalter"])
        let found = openLibrary.hymns(matching: "Little Flock 10")
        XCTAssertEqual(found.map { [$0.collection, $0.number, $0.title, $0.metre] }, [["little-flock-1881", "10", "Made-up hymn ten", "S.M."]])
        // A bare number in the book chosen; both of a psalm's versions.
        XCTAssertEqual(openLibrary.hymns(matching: "27a", collection: "little-flock-1881").map(\.id), [4])
        XCTAssertEqual(openLibrary.hymns(matching: "Psalter 6").map(\.title), ["Psalm 6, first version (L.M.)", "Psalm 6, second version (C.M.)"])
        // A book in its printed order; words within a book; every hymn by title.
        XCTAssertEqual(openLibrary.hymns(collection: "little-flock-1881").map(\.number), ["1", "10", "27A"])
        XCTAssertEqual(openLibrary.hymns(matching: "version", collection: "scottish-psalter").count, 2)
        XCTAssertEqual(openLibrary.hymns(matching: "version", collection: "little-flock-1881").count, 0)
        XCTAssertEqual(openLibrary.hymns().first?.title, "Appendix made-up hymn")
        // Every book's hymns on a passage, in the library's order of books.
        XCTAssertEqual(openLibrary.hymns(book: "Example", chapter: 1, start: 2, end: 2).map(\.collection), ["open-hymnal", "little-flock-1881"])
        let hymn = openLibrary.hymn(2)
        XCTAssertEqual(hymn?.source?.id, "little-flock-1881")
        XCTAssertEqual(hymn?.stanzas, ["Made-up first line,\nSecond line.", "Another stanza."])
        XCTAssertEqual(hymn?.row.firstLine, "Made-up first line")
        XCTAssertEqual(openLibrary.hymn(1)?.source?.id, "open-hymnal")
        XCTAssertFalse(OpenLibrary.credit(hymn!.source!).contains("Free Use Bible API"))
    }

    func testHarmonySectionsInOrderAndFromAPassage() throws {
        XCTAssertTrue(openLibrary.hasHarmony)
        let parts = openLibrary.harmonyParts()
        XCTAssertEqual(parts.map(\.label), ["Part VII", "Part VIII"])
        XCTAssertEqual(parts[0].sections.map(\.label), ["64", "64.1a"])
        XCTAssertEqual(parts[1].sections.first?.refs.map(\.label), ["Mark 6:30–44", "John 6:1–13", "Luke 9:10–17"])
        let detail = try XCTUnwrap(openLibrary.harmonySection("72"))
        XCTAssertEqual(detail.notes, ["a. One.", "b. Two."])
        XCTAssertEqual(detail.part?.period, "§§ 72-95. (Probably A.D. 29)")
        XCTAssertEqual([detail.previous, detail.next], ["64", "73"])
        XCTAssertEqual(openLibrary.harmonySection("64")?.children.map(\.id), ["64.1a"])
        XCTAssertEqual(openLibrary.harmonySection("64.1a")?.section.parent, "64")
        XCTAssertNil(openLibrary.harmonySection("999"))
        // From a Gospel passage: the most particular section first.
        XCTAssertEqual(openLibrary.harmonySections(book: "Mark", chapter: 4, start: 5, end: 5).map(\.id), ["64.1a", "64"])
        XCTAssertEqual(openLibrary.harmonySections(book: "John", chapter: 6, start: 5, end: 6).map(\.id), ["72"])
        XCTAssertTrue(openLibrary.harmonySections(book: "John", chapter: 7, start: 1, end: 1).isEmpty)
        // A passage across chapters reads on into the next.
        let across = try XCTUnwrap(openLibrary.harmonySection("73")?.section.refs.first)
        let verses = OpenLibrary.verses(of: across) { book, chapter, first, last, limit in
            (first...min(last, chapter == 2 ? 25 : 36)).prefix(limit).map { OpenLibrary.Verse(verse: $0, text: "\(book) \(chapter):\($0)") }
        }
        XCTAssertEqual(verses.map { "\($0.chapter):\($0.verse.verse)" }, ["2:23", "2:24", "2:25", "3:1", "3:2"])
        XCTAssertTrue(OpenLibrary.Page.harmony("72").isWide)
        XCTAssertFalse(OpenLibrary.Page.harmony(nil).isWide)
    }

    func testDayByDayKeysAndReadings() throws {
        XCTAssertEqual([0, 58, 59, 364, 365, 1824].map { Daily.koechlinKey($0) }, ["1-01-01", "1-02-28", "1-03-01", "1-12-31", "2-01-01", "5-12-31"])
        XCTAssertNil(Daily.koechlinKey(1825))
        XCTAssertNil(Daily.koechlinKey(-1))
        XCTAssertEqual(Daily.koechlinLabel("2-03-01"), "Year 2, 1 March")
        let days = Daily.koechlinDays(openLibrary.calendar(Daily.koechlin))
        XCTAssertEqual(days.count, 1825)
        XCTAssertEqual(days.first, ["Example 1:1-2", "Example 1:4"])
        XCTAssertTrue(Daily.koechlinDays(["1-01-01": ["Example 1"]]).isEmpty)  // not the whole five years
        let reading = try XCTUnwrap(openLibrary.dayByDay("1-01-01"))
        XCTAssertEqual(reading.printed, "Example 1:1-2; Example 1:4")
        XCTAssertEqual(reading.refs.map(\.label), ["Example 1:1–2", "Example 1:4"])
        XCTAssertEqual(reading.comment, ["Made-up comment 0.", "Second."])
        XCTAssertEqual(openLibrary.dayByDay("1-01-02")?.refs.map(\.label), ["Example 1"])
        XCTAssertNil(openLibrary.dayByDay("1-02-29"))
        // Koechlin's comments aren't offered as a devotional for a date.
        XCTAssertNil(openLibrary.devotional(day: "01-01"))
    }

    func testStartingDayByDayIsACalendarPlanOfFiveYears() throws {
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let books = [Library.Book(name: "Example", order: 1, testament: "OT", chapters: 1)]
        XCTAssertThrowsError(try actions.startDayByDay(books: books, calendar: [:], start: "2026-10-01"))
        let plan = try actions.startDayByDay(books: books, calendar: openLibrary.calendar(Daily.koechlin), start: "2026-10-01")
        XCTAssertEqual([plan.kind, plan.name, plan.startOn, plan.endOn], ["koechlin", Daily.koechlinName, "2026-10-01", "2031-09-29"])
        XCTAssertEqual(plan.trackBooks.count, 1825)
        let first = Daily.status(plan, today: "2026-10-01", reads: [:], chapters: [:])
        XCTAssertEqual(first.portion.map(\.label), ["Example 1:1–2", "Example 1:4"])
        XCTAssertEqual([first.total, first.daysLeft], [1826, 1825])
        try actions.markRead(book: "Example", chapter: 1, today: "2026-10-01")
        let next = Daily.status(plan, today: "2026-10-02", reads: actions.readDays(), chapters: [:])
        XCTAssertEqual(next.portion.map(\.label), ["Example 1"])
        XCTAssertEqual(next.done, 2)  // the first day's two readings
        XCTAssertEqual(Daily.calendarAttribution("koechlin"), Daily.koechlinAttribution)
        XCTAssertEqual(Daily.calendarAttribution("mcheyne"), Daily.calendarAttribution)
    }

    func testClaudeStartsDayByDayOnce() throws {
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-daily-\(UUID().uuidString)")!,
                             keepsArchive: false, openLibrary: openLibrary)
        let run = { (ops: [[String: Any]]) in
            ClaudeOps.run(["id": "test", "model": "claude-opus-5-5", "request": "start Day by Day", "ops": ops], name: "test", model: model)
        }
        let report = run([["op": "startPlan", "kind": "koechlin", "start": "2026-10-05"]])
        XCTAssertTrue(report.problems.isEmpty, "\(report.problems)")
        XCTAssertEqual(report.outcomes.map(\.status), ["did"])
        let plan = try XCTUnwrap(model.actions.fetch(ReadingPlan.self).first)
        XCTAssertEqual([plan.kind, plan.startOn, plan.endOn], ["koechlin", "2026-10-05", "2031-10-03"])
        XCTAssertEqual(run([["op": "startPlan", "kind": "koechlin"]]).outcomes.map(\.status), ["skip"])
        XCTAssertEqual(model.actions.fetch(ReadingPlan.self).count, 1)
    }
}
