import SQLite3
import SwiftData
import XCTest

/// Lane content-plans (Model/ContentPlans.swift): the Five Day schedule laid Monday to Friday, Horner's
/// ten lists round and round, the calendar plans' pass and empty-day rules, and the people group a day,
/// against a made-up library.sqlite3 in server/fiveday.py's and server/joshua.py's layout (no work's text).
@MainActor
final class ContentPlansTests: XCTestCase {
    var folder: URL!
    var openLibrary: OpenLibrary!
    var container: ModelContainer!

    /// The 66 books with their chapter counts, as the library has them.
    static let bible: [Library.Book] = {
        let counts: [(String, Int)] = [
            ("Genesis", 50), ("Exodus", 40), ("Leviticus", 27), ("Numbers", 36), ("Deuteronomy", 34), ("Joshua", 24), ("Judges", 21),
            ("Ruth", 4), ("1 Samuel", 31), ("2 Samuel", 24), ("1 Kings", 22), ("2 Kings", 25), ("1 Chronicles", 29), ("2 Chronicles", 36),
            ("Ezra", 10), ("Nehemiah", 13), ("Esther", 10), ("Job", 42), ("Psalms", 150), ("Proverbs", 31), ("Ecclesiastes", 12),
            ("Song of Solomon", 8), ("Isaiah", 66), ("Jeremiah", 52), ("Lamentations", 5), ("Ezekiel", 48), ("Daniel", 12), ("Hosea", 14),
            ("Joel", 3), ("Amos", 9), ("Obadiah", 1), ("Jonah", 4), ("Micah", 7), ("Nahum", 3), ("Habakkuk", 3), ("Zephaniah", 3),
            ("Haggai", 2), ("Zechariah", 14), ("Malachi", 4), ("Matthew", 28), ("Mark", 16), ("Luke", 24), ("John", 21), ("Acts", 28),
            ("Romans", 16), ("1 Corinthians", 16), ("2 Corinthians", 13), ("Galatians", 6), ("Ephesians", 6), ("Philippians", 4),
            ("Colossians", 4), ("1 Thessalonians", 5), ("2 Thessalonians", 3), ("1 Timothy", 6), ("2 Timothy", 4), ("Titus", 3),
            ("Philemon", 1), ("Hebrews", 13), ("James", 5), ("1 Peter", 5), ("2 Peter", 3), ("1 John", 5), ("2 John", 1), ("3 John", 1),
            ("Jude", 1), ("Revelation", 22),
        ]
        return counts.enumerated().map { Library.Book(name: $1.0, order: $0 + 1, testament: $0 < 39 ? "OT" : "NT", chapters: $1.1) }
    }()

    /// A made-up library: the Five Day schedule's 260 keys (each one Example chapter, week 1's first two)
    /// and two people groups.
    static func makeLibrary(in folder: URL) throws -> OpenLibrary {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var rows: [String] = []
        for w in 1...52 { for n in 1...5 {
            let codes = w == 1 && n == 1 ? #"["Example 1","Example 2"]"# : #"["Example 3"]"#
            rows.append("('fiveday','\(String(format: "W%02d-%d", w, n))','\(codes)')")
        } }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE reading_calendar(plan TEXT, day TEXT, readings TEXT, PRIMARY KEY(plan, day));
            INSERT INTO reading_calendar VALUES \(rows.joined(separator: ","));
            CREATE TABLE people_groups(ord INTEGER PRIMARY KEY, people_id INTEGER, country_code TEXT, country TEXT, name TEXT,
              population INTEGER, religion TEXT, evangelical REAL, language TEXT, bible TEXT, continent TEXT, frontier INTEGER);
            INSERT INTO people_groups VALUES (0,101,'XA','Exampleland','Made-up Hill',12000,'Made-up faith',0.25,'Examplish','Complete Bible','Asia',1),
              (1,202,'XB','Otherland','Made-up River',NULL,'Other faith',NULL,'Riverish','Portions','Asia',0);
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        return OpenLibrary(folder: folder)
    }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-content-plans-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        openLibrary = try Self.makeLibrary(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testFiveDayReadsMondayToFriday() throws {
        let calendar = openLibrary.calendar(Daily.fiveDay)
        XCTAssertEqual(calendar.count, 260)
        // From Saturday 21 November 2026: the weekend empty, week 1's first reading on Monday.
        let days = Daily.fiveDayDays(calendar, start: "2026-11-21")
        XCTAssertEqual(days.prefix(3).map { $0 }, [[], [], ["Example 1", "Example 2"]])
        XCTAssertEqual(days.filter { !$0.isEmpty }.count, 260)
        let last = Day.adding(days.count - 1, to: "2026-11-21")
        XCTAssertEqual(ReadingSchedule.weekday(last), "fri")
        XCTAssertEqual(days.count, 2 + 52 * 7 - 2)  // ends on the Friday of its 52nd week
        for (i, day) in days.enumerated() where !day.isEmpty {
            XCTAssertTrue(Daily.fiveDayWeekdays.contains(ReadingSchedule.weekday(Day.adding(i, to: "2026-11-21")) ?? ""))
        }
        var short = calendar; short["W52-5"] = nil
        XCTAssertTrue(Daily.fiveDayDays(short, start: "2026-11-21").isEmpty)  // not the whole schedule
    }

    func testAnEmptyDayIsNotAReadingDay() throws {
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let books = [Library.Book(name: "Example", order: 1, testament: "OT", chapters: 3)]
        let plan = try actions.startPlan(kind: Daily.fiveDay, books: books, calendar: Daily.fiveDayDays(openLibrary.calendar(Daily.fiveDay), start: "2026-11-21"),
                                         named: Daily.fiveDayName, today: "2026-11-21")
        let saturday = Daily.status(plan, today: "2026-11-21", reads: [:], chapters: [:])
        XCTAssertFalse(saturday.readingToday)
        XCTAssertEqual(saturday.nextReadingDay, "2026-11-23")
        XCTAssertTrue(saturday.daysOff)
        XCTAssertEqual(saturday.daysLeft, 260)
        let monday = Daily.status(plan, today: "2026-11-23", reads: [:], chapters: [:])
        XCTAssertTrue(monday.readingToday)
        XCTAssertEqual(monday.portion.map(\.label), ["Example 1", "Example 2"])
        // Missed on Monday: on Saturday it waits under From earlier days, and the day is still off.
        let nextSaturday = Daily.status(plan, today: "2026-11-28", reads: [:], chapters: [:])
        XCTAssertFalse(nextSaturday.readingToday)
        XCTAssertEqual(nextSaturday.catchUp.count, 6)
        XCTAssertEqual(Daily.calendarAttribution(Daily.fiveDay), Daily.fiveDayAttribution)
    }

    func testHornerTenListsGoRoundOnTheirOwn() throws {
        let days = Daily.hornerDays(books: Self.bible)
        XCTAssertEqual(days.count, 365)
        XCTAssertEqual(days[0], ["Matthew 1", "Genesis 1", "Romans 1", "1 Thessalonians 1", "Job 1", "Psalms 1", "Proverbs 1", "Joshua 1",
                                 "Isaiah 1", "Acts 1"])
        // Day 29 (Horner's own example): Mark 1, Genesis 29, Psalm 29, and Acts begun again.
        XCTAssertEqual(days[28], ["Mark 1", "Genesis 29", "1 Corinthians 13", "1 Peter 2", "Job 29", "Psalms 29", "Proverbs 29",
                                  "Judges 5", "Isaiah 29", "Acts 1"])
        XCTAssertEqual(days[31][6], "Proverbs 1")
        XCTAssertEqual(Daily.hornerLists.joined().count, 66)
        XCTAssertEqual(Set(Daily.hornerLists.joined()), Set(Self.bible.map(\.name)))
        XCTAssertTrue(Daily.hornerDays(books: Array(Self.bible.dropLast())).isEmpty)  // Revelation missing
        XCTAssertEqual(Daily.calendarAttribution(Daily.horner), Daily.hornerAttribution)
    }

    func testWholeChaptersNeverJoinAPass() throws {
        // Acts comes round every 28 days: missed on day 0 and read on day 28, the reading counts for day
        // 28 only and day 0's waits (one pass, the log counted for both).
        let actions = StudyActions(context: container.mainContext, device: "Test")
        let books = [Library.Book(name: "Example", order: 1, testament: "OT", chapters: 1)]
        let days = (0..<57).map { $0 % 28 == 0 ? ["Example 1"] : [] }
        let plan = try actions.startPlan(kind: Daily.horner, books: books, calendar: days, named: Daily.hornerName, today: "2026-11-01")
        try actions.markRead(book: "Example", chapter: 1, today: "2026-11-29")
        let status = Daily.status(plan, today: "2026-11-30", reads: actions.readDays(), chapters: [:])
        XCTAssertEqual(status.done, 1)
        XCTAssertEqual(status.catchUp.map(\.day), [0])
        // Parts of a chapter on days near each other are still one pass (M'Cheyne's split chapters).
        let split = try actions.startPlan(kind: "mcheyne", books: books, calendar: [["Example 1:1-2"], ["Example 1:3"]],
                                          named: "M‘Cheyne’s calendar", today: "2026-12-01")
        try actions.markRead(book: "Example", chapter: 1, today: "2026-12-01")
        XCTAssertEqual(Daily.status(split, today: "2026-12-01", reads: actions.readDays(), chapters: [:]).done, 1)
    }

    func testAPeopleGroupAPrayerDay() throws {
        let first = try XCTUnwrap(openLibrary.peopleGroup(on: "2001-01-01"))
        XCTAssertEqual([first.name, first.country], ["Made-up Hill", "Exampleland"])
        XCTAssertEqual(first.facts, "12,000 people · Made-up faith · 0.25% evangelical · Examplish · Bible: Complete Bible")
        XCTAssertEqual(first.url?.absoluteString, "https://joshuaproject.net/people_groups/101/XA")
        let second = try XCTUnwrap(openLibrary.peopleGroup(on: "2001-01-02"))
        XCTAssertEqual(second.facts, "Other faith · Riverish · Bible: Portions")
        XCTAssertEqual(openLibrary.peopleGroup(on: "2001-01-03")?.name, "Made-up Hill")
        XCTAssertEqual(PeopleGroup.index(day: "2026-11-21", count: 7163), 2292)  // server/joshua.py's index
        XCTAssertEqual(PeopleGroup.credit, "Data provided by Joshua Project")
        XCTAssertNil(OpenLibrary(folder: folder.appending(path: "none")).peopleGroup(on: "2026-11-21"))
    }
}
