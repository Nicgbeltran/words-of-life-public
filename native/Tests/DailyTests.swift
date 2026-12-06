import SwiftData
import XCTest

/// The native daily study follows the web app's rules (tests/test_daily.py, tests/daily.test.ts):
/// the same intervals, portions, SM-2 steps and recall.
@MainActor
final class DailyTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var chapter: Library.Chapter!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext, device: "Test")
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        chapter = try XCTUnwrap(library.chapter("Example", 1))
    }

    let day = "2026-10-04"
    func note(_ body: String, offset: Int = 0) throws -> Note {
        try actions.newNote(StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: offset, endOffset: offset + 3), body: body)
    }

    func testTheBibleMapByNotesAndHighlights() throws {
        // The web app's levels: none, once, 2–3, 4–6, more.
        XCTAssertEqual([0, 1, 2, 3, 4, 6, 7, 40].map(Daily.mapLevel), [0, 1, 2, 2, 3, 3, 4, 4])
        let kept = try note("Kept")
        let binned = try note("Binned", offset: 4)
        try actions.highlight(StudyActions.anchor(in: chapter, start: 2, end: 2), color: "gold")
        try actions.trash(binned)
        XCTAssertEqual(actions.chapterCounts()["Example|1"].map { [$0.notes, $0.highlights] }, [1, 1])  // a note in Trash doesn't count
        XCTAssertNil(actions.chapterCounts()["Example|2"])
        XCTAssertEqual(Daily.mapTitle("Example", 1, days: ["2026-10-01", "2026-10-03"], notes: 1, highlights: 2, all: true),
                       "Example 1 · read on 2 days, last 2026-10-03 · 1 note · 2 highlights")
        XCTAssertEqual(Daily.mapTitle("Example", 2, days: [], notes: 0, highlights: 0, all: false), "Example 2 · not read yet")
        _ = kept
    }

    /// All days (lane plan-all-days): every day of a calendar plan in order, a day with no readings
    /// kept, each reading with its read state from the same pass Today counts.
    func testAllDaysListsEveryDayOfACalendarPlan() throws {
        let plan = ReadingPlan(kind: "topical", name: "Advent", tracks: [["Example 1:1-2"], [], ["Example 1:3-4", "Example 2"]],
                               startOn: day, endOn: Day.adding(2, to: day))
        let status = Daily.calendarStatus(plan, today: Day.adding(1, to: day), reads: ["Example|1": [day]])
        let days = Daily.planDays(status)
        XCTAssertEqual(days.map(\.date), [day, Day.adding(1, to: day), Day.adding(2, to: day)])
        XCTAssertEqual(days.map(\.index), [0, 1, 2])
        XCTAssertEqual(days.map { $0.readings.map(\.label) }, [["Example 1:1–2"], [], ["Example 1:3–4", "Example 2"]])
        XCTAssertEqual(days.map { $0.readings.map(\.read) }, [[true], [], [false, false]])
        XCTAssertEqual(status.readings.count, status.total)
        // No one's calendar, so no credit line (it showed M'Cheyne's under Advent 2026).
        XCTAssertEqual(Daily.calendarAttribution("topical"), "")
        XCTAssertTrue(Daily.calendarAttribution("mcheyne").hasPrefix("M‘Cheyne"))
    }

    func testDays() {
        XCTAssertEqual(Day.adding(14, to: day), "2026-10-18")
        XCTAssertEqual(Day.between("2026-11-01", "2026-11-02"), 1)
        XCTAssertEqual(Day.adding(1, to: "2026-12-31"), "2027-01-01")
        XCTAssertEqual(Day.describe("2026-10-05", from: day), "tomorrow")
    }

    /// Days read, never a streak (lane w1-frontdoor, § 5.1): counted in the month and in all; a
    /// missed day takes nothing away, and the month's edge keeps to its month.
    func testDaysReadCountsDaysNeverARun() {
        let days: Set<String> = ["2026-09-30", "2026-10-01", "2026-10-02", "2026-10-05"]
        XCTAssertEqual(Daily.daysRead(days, month: "2026-10"), 3, "a gap on the 3rd and 4th takes nothing away")
        XCTAssertEqual(Daily.daysRead(days, month: "2026-09"), 1)
        XCTAssertEqual(Daily.daysRead(days, month: "2026-11"), 0)
        XCTAssertEqual(Daily.daysRead(days, month: nil), 4)
        XCTAssertEqual(FrontDoor.daysReadFooter(month: 3, all: 340), "3 days read this month · 340 in all")
        XCTAssertEqual(FrontDoor.daysReadFooter(month: 1, all: 1), "1 day read this month · 1 in all")
    }

    func testReviewIntervalsQueueAndUndo() throws {
        for i in 0..<7 { _ = try note("Thought \(i)", offset: i) }
        let first = actions.reviewQueue(today: day)
        XCTAssertEqual(first.cards.count, 5)
        XCTAssertEqual(first.waiting, 7)
        let card = first.cards[0]
        XCTAssertEqual(try actions.review(card, action: "keep", today: day).dueOn, "2026-10-18")
        XCTAssertEqual(actions.reviewQueue(today: day).reviewedToday, 1)
        XCTAssertEqual(actions.reviewQueue(today: day).cards.count, 4)
        XCTAssertEqual(actions.reviewQueue(today: day, more: 1).cards.count, 6)
        // As on the web: 14, then 35, then sooner 18.
        let again = try XCTUnwrap(actions.reviewQueue(today: "2026-10-18").cards.first { $0.uid == card.uid })
        XCTAssertEqual(try actions.review(again, action: "keep", today: "2026-10-18").dueOn, Day.adding(35, to: "2026-10-18"))
        XCTAssertEqual(Daily.nextInterval("sooner", from: 35), 18)
        let other = actions.reviewQueue(today: day).cards[0]
        let undo = try actions.review(other, action: "retire", today: day)
        XCTAssertFalse(actions.reviewQueue(today: "2027-10-01", more: 5).cards.contains { $0.uid == other.uid })
        try actions.undoReview(other, to: undo.snapshot)
        XCTAssertNil(actions.fetch(ReviewState.self).first { $0.itemUID == other.uid })
    }

    func testPlansSpreadWhatIsLeft() throws {
        let chapters = ["Example": 3]
        let plan = ReadingPlan(kind: "custom", name: "Example in 3 days", tracks: [["Example"]], startOn: day, endOn: Day.adding(2, to: day))
        container.mainContext.insert(plan)
        var status = Daily.status(plan, today: day, reads: [:], chapters: chapters)
        XCTAssertEqual(status.portion.map(\.chapter), [1])
        XCTAssertEqual(status.ahead, 0)
        let tomorrow = Day.adding(1, to: day)
        status = Daily.status(plan, today: tomorrow, reads: [:], chapters: chapters)
        XCTAssertEqual(status.portion.map(\.chapter), [1, 2])
        XCTAssertEqual(status.ahead, -1)
        try actions.markRead(book: "Example", chapter: 1, today: tomorrow)
        try actions.markRead(book: "Example", chapter: 3, today: tomorrow)  // out of order: counts, but doesn't take a place
        status = Daily.status(plan, today: tomorrow, reads: actions.readDays(), chapters: chapters)
        XCTAssertEqual(status.portion.map { "\($0.chapter)\($0.read ? "✓" : "")" }, ["1✓", "2"])
        XCTAssertEqual(status.done, 2)
        try actions.markRead(book: "Example", chapter: 1, today: tomorrow)  // once a day
        XCTAssertEqual(actions.fetch(ReadingEntry.self).count, 2)
        try actions.markRead(book: "Example", chapter: 3, today: tomorrow, read: false)
        XCTAssertEqual(actions.fetch(ReadingEntry.self).count, 1)
        try actions.changePlan(plan, extend: 7, today: Day.adding(5, to: day))
        XCTAssertEqual(Daily.status(plan, today: Day.adding(5, to: day), reads: [:], chapters: chapters).daysLeft, 7)
    }

    func testCalendarPlansFollowTheirDays() throws {
        // tests/test_daily.py's made-up calendar: a chapter split over two days, a day with no
        // readings, and a chapter read again further on.
        let days = [["Example 1", "Example 2:1-1"], ["Example 2:2"], [], ["Example 3"]] + Array(repeating: [String](), count: 40) + [["Example 1"]]
        let books = [Library.Book(name: "Example", order: 1, testament: "OT", chapters: 3)]
        XCTAssertThrowsError(try actions.startPlan(kind: "mcheyne", books: books, calendar: [], named: "M‘Cheyne’s calendar", today: day))
        XCTAssertThrowsError(try actions.startPlan(kind: "mcheyne", books: books, calendar: [["Nowhere 1"]], named: "M‘Cheyne’s calendar", today: day))
        let plan = try actions.startPlan(kind: "mcheyne", books: books, calendar: days, named: "M‘Cheyne’s calendar", today: day)
        XCTAssertEqual(plan.endOn, Day.adding(days.count - 1, to: day))
        let status = { (offset: Int) in Daily.status(plan, today: Day.adding(offset, to: self.day), reads: self.actions.readDays(), chapters: [:]) }
        let first = status(0)
        XCTAssertEqual(first.portion.map(\.label), ["Example 1", "Example 2:1–1"])
        // Days left are its reading days: a day with no readings isn't one (lane content-plans).
        XCTAssertEqual([first.done, first.total, first.ahead, first.daysLeft], [0, 5, 0, 4])
        XCTAssertTrue(first.daysOff)
        let empty = status(2)
        XCTAssertFalse(empty.readingToday)
        XCTAssertEqual(empty.nextReadingDay, Day.adding(3, to: day))
        // The whole of chapter 2 read on the first day: the second part counts only from its own day.
        try actions.markRead(book: "Example", chapter: 2, today: day)
        let second = status(1)
        XCTAssertEqual(second.portion.map { "\($0.label)\($0.read ? "✓" : "")" }, ["Example 2:2"])
        XCTAssertEqual(second.catchUp.map(\.label), ["Example 1"])
        XCTAssertEqual(second.ahead, -1)
        try actions.markRead(book: "Example", chapter: 2, today: Day.adding(1, to: day))
        XCTAssertTrue(status(1).portion[0].read)
        // Chapter 1 read late counts for its first day, the nearer of its two; read again a month on,
        // for the second, ahead of it.
        try actions.markRead(book: "Example", chapter: 1, today: Day.adding(2, to: day))
        XCTAssertEqual(status(2).done, 3)
        XCTAssertTrue(status(2).catchUp.isEmpty)
        try actions.markRead(book: "Example", chapter: 1, today: Day.adding(30, to: day))
        XCTAssertEqual([status(30).done, status(30).ahead], [4, 0])
        // A calendar's days: from a date for a year (29 February included when it comes), or from 1 January.
        let calendar = ["10-05": ["Example 1"], "02-29": [], "01-01": ["Example 2"]]
        let joined = Daily.calendarDays(calendar, start: "2027-10-05", fromJanuary: false)
        XCTAssertEqual(joined.count, 366)  // through 29 February 2028
        XCTAssertEqual([joined[0], joined[88]], [["Example 1"], ["Example 2"]])
        let january = Daily.calendarDays(calendar, start: day, fromJanuary: true)
        XCTAssertEqual([january.count, january[0].count, january[277].count], [365, 1, 1])  // 1 January, 5 October
    }

    func testMemoryAndRecall() throws {
        let verse = try actions.memorize(.init(book: "Example", chapter: 1, start: 1, end: 2), sourceHash: chapter.sha256, today: day)
        XCTAssertEqual(try actions.memorize(.init(book: "Example", chapter: 1, start: 1, end: 2), sourceHash: "", today: day).uid, verse.uid)
        var intervals: [Int] = []
        for i in 0..<3 {
            try actions.grade(verse, "good", today: Day.adding(i, to: day))
            intervals.append(verse.intervalDays)
        }
        XCTAssertEqual(intervals, [1, 3, 8])
        try actions.grade(verse, "again", today: day)
        XCTAssertEqual(verse.intervalDays, 1)
        XCTAssertEqual(verse.lapses, 1)
        let words = Daily.recallWords("“For God so loved — the world,")
        XCTAssertEqual(words.map { $0.letter.map(String.init) ?? "-" }, ["f", "g", "s", "l", "-", "t", "w"])
        XCTAssertEqual(Daily.recallProgress(words, typed: "fgsl").shown, 5)
        XCTAssertEqual(Daily.recallProgress(words, typed: "fgxltw").missed, [2])
        XCTAssertEqual(Daily.suggestGrade(missed: 2, words: 20), "hard")
    }

    func testQuestionsPrayersAndLinks() throws {
        XCTAssertEqual(Daily.questions(in: "Grace.\n? Why now?\n- ? And here\n✓ done"), ["Why now?", "And here"])
        let p = Daily.prayers(in: "**Prayer:** for Sam\n- prayer: courage\nAnswered: the visa came")
        XCTAssertEqual(p.open, ["for Sam", "courage"])
        XCTAssertEqual(p.answered, ["the visa came"])
        let a = Daily.Passage(book: "Example", chapter: 1, start: 1, end: 2), b = Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4)
        let link = try actions.link(a, to: b, note: "Echo")
        XCTAssertEqual(try actions.link(b, to: a).uid, link.uid)
        XCTAssertThrowsError(try actions.link(a, to: a))
        // Both verses in one chapter: listed once there, from the end it was made from (it was drawn twice).
        let within = actions.links(book: "Example", chapter: 1)
        XCTAssertEqual(within.map(\.link.uid), [link.uid])
        XCTAssertEqual([within[0].here, within[0].there], [a, b])
        // A link to another chapter is seen from both ends, each from its own chapter.
        let c = Daily.Passage(book: "Example", chapter: 2, start: 3, end: 3)
        let far = try actions.link(c, to: a)
        let here = try XCTUnwrap(actions.links(book: "Example", chapter: 1).first { $0.link.uid == far.uid })
        XCTAssertEqual([here.here, here.there], [a, c])
        let there = actions.links(book: "Example", chapter: 2)
        XCTAssertEqual(there.map(\.link.uid), [far.uid])
        XCTAssertEqual([there[0].here, there[0].there], [c, a])
        XCTAssertEqual(actions.links(book: "Example", chapter: 1).count, 2)
        try actions.remove(link)
        XCTAssertEqual(actions.links(book: "Example", chapter: 1).map(\.link.uid), [far.uid])
        try actions.remove(far)
        XCTAssertTrue(actions.links(book: "Example", chapter: 1).isEmpty)
    }

    /// The link sheet with nothing selected (the selection went while it opened) says so with Save
    /// link off, and a Save that still arrives says why instead of doing nothing; a dated page lists a
    /// link inside the chapter once too.
    func testTheLinkSheetAsksForASelectionFirstAndADatedPageListsALinkOnce() throws {
        let library = try Library.inMemory()
        try library.add(XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-daily-link-\(UUID().uuidString)")!,
                             keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertNil(model.selectedPassage)
        XCTAssertEqual(model.linkRefusal, "Select the verses to link first.")
        XCTAssertFalse(model.link(to: "Example 1:4", note: ""))
        XCTAssertEqual(model.problem, "Select the verses to link first.")
        XCTAssertTrue(model.actions.fetch(PassageLink.self).isEmpty)
        model.problem = nil
        model.selectVerse(1, extend: false)
        XCTAssertNil(model.linkRefusal)
        XCTAssertTrue(model.link(to: "Example 1:4", note: "Echo"))
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.historyLinks().count, 1)
        // As it was on a date: the same link, once.
        model.historyMode = .asOf(.distantFuture)
        XCTAssertEqual(model.historyLinks().map(\.link.note), ["Echo"])
        model.historyMode = .now
    }

    func testDailyStudyRoundTripsThroughTheArchive() throws {
        let n = try note("Kept")
        let card = try XCTUnwrap(actions.reviewQueue(today: day).cards.first)
        try actions.review(card, action: "later", today: day)
        try actions.markRead(book: "Example", chapter: 1, today: day)
        try actions.startPlan(kind: "custom", books: [], custom: ["Example"], days: 10, today: day)
        try actions.memorize(.init(book: "Example", chapter: 1, start: 1, end: 1), sourceHash: chapter.sha256, today: day)
        try actions.link(.init(book: "Example", chapter: 1, start: 1, end: 1), to: .init(book: "Example", chapter: 1, start: 2, end: 2), note: "Why")
        try actions.notebook(named: "Topic").introduction = "About it"
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(archive["schema_version"] as? Int, 8)
        XCTAssertEqual((archive["review_items"] as? [[String: Any]])?.first?["item_id"] as? String, n.uid)
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let report = try WebImport.run(data, context: other.mainContext)
        XCTAssertEqual(report.daily, 5)
        let again = StudyActions(context: other.mainContext)
        XCTAssertEqual(again.fetch(ReviewState.self).first?.dueOn, Day.adding(60, to: day))
        XCTAssertEqual(again.fetch(ReadingPlan.self).first?.trackBooks, [["Example"]])
        XCTAssertEqual(again.fetch(Notebook.self).first?.introduction, "About it")
        XCTAssertEqual(try WebImport.run(data, context: other.mainContext).daily, 0)  // nothing twice
    }
}

/// Related.swift follows src/related.ts (tests/related.test.ts).
final class RelatedTests: XCTestCase {
    func testTermsAndRelatedNotes() {
        XCTAssertEqual(Related.terms("**Adoption** is the Spirit's ==work== ![Handwritten note](drawing:abc) in us"), ["adoption", "spirit", "work"])
        XCTAssertEqual(Related.terms("promises and mercies, kindness; sons of Jesus"), ["promise", "mercy", "kindness", "son", "jesus"])
        let notes: [(uid: String, resource: String, book: String, chapter: Int, start: Int, end: Int, body: String, quote: String)] = [
            ("1", "NASB95", "Romans", 8, 15, 15, "Adoption: we are sons, crying Abba. The Spirit of adoption.", ""),
            ("2", "NASB95", "Galatians", 4, 5, 5, "Redeemed for adoption as sons; the Spirit cries Abba, Father.", ""),
            ("3", "NASB95", "Ephesians", 1, 5, 5, "Predestined to adoption through Christ.", ""),
            ("4", "NASB95", "Psalms", 23, 1, 1, "The Lord is my shepherd; I shall not want.", ""),
            ("5", "NASB95", "John", 10, 11, 11, "The good shepherd lays down his life.", ""),
            ("6", "NASB95", "Romans", 8, 16, 16, "The Spirit testifies with our spirit: adoption again.", ""),
        ]
        let index = Related.index(notes)
        let found = Related.related(index, uid: "1", body: notes[0].body, quote: "", book: "Romans", chapter: 8, start: 15, end: 15)
        XCTAssertEqual(found.first?.uid, "2")
        XCTAssertTrue(found.contains { $0.uid == "6" })
        XCTAssertFalse(found.contains { ["1", "4"].contains($0.uid) })
        let shepherd = Related.related(index, uid: nil, body: "Shepherd", quote: "", book: "Ezekiel", chapter: 34, start: 11, end: 11)
        XCTAssertEqual(Set(shepherd.map(\.uid)), ["4", "5"])
        // A sermon's own pages all share one anchor (SermonRecord.swift), and a commentary's page
        // can have the Bible's numbers: places are compared with their resource.
        let more = notes + [
            ("7", "session:a", "", 1, 1, 1, "Sermon on adoption: sons who cry Abba.", ""),
            ("8", "session:a", "", 1, 1, 1, "Adoption again: the Spirit of sons.", ""),
            ("9", "session:b", "", 1, 1, 1, "Heard on adoption: sons and heirs, crying Abba.", ""),
            ("10", "commentary:mhc", "Romans", 8, 15, 15, "The Spirit of adoption makes us sons; we cry Abba.", ""),
        ]
        let wider = Related.index(more)
        let verse = Related.related(wider, uid: "1", body: notes[0].body, quote: "", book: "Romans", chapter: 8, start: 15, end: 15, limit: 20)
        XCTAssertTrue(verse.contains { $0.uid == "10" }, "a commentary's Romans 8:15 isn't the verse itself")
        XCTAssertFalse(verse.contains { $0.uid == "1" })
        // A sermon's page: other sermons' pages are related; its own sermon's are listed beside it.
        let page = Related.related(wider, uid: "7", body: more[6].body, quote: "", resource: "session:a", book: "", chapter: 1, start: 1, end: 1, limit: 20)
        XCTAssertTrue(page.contains { $0.uid == "9" }, "\(page)")
        XCTAssertTrue(page.contains { $0.uid == "2" })
        XCTAssertFalse(page.contains { ["7", "8"].contains($0.uid) })
    }
}
