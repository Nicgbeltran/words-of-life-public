import SwiftData
import XCTest

/// Lane Plan reading days (docs/lanes/plan-reading-days.md): a plan read on chosen weekdays, a day
/// skipped on purpose that never counts as behind, one skip per day across devices, the archive
/// round trip, and Claude's ops. tests/test_daily.py checks the same rule in `wol`.
@MainActor
final class PlanReadingDaysTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    let day = "2026-10-04"  // a Sunday
    let books = [Library.Book(name: "Example", order: 1, testament: "OT", chapters: 6)]
    let chapters = ["Example": 6]

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext, device: "Test")
    }

    func status(_ plan: ReadingPlan, _ offset: Int) -> Daily.PlanStatus {
        Daily.status(plan, today: Day.adding(offset, to: day), reads: actions.readDays(), chapters: chapters, schedule: actions.schedule(of: plan))
    }

    func testTheScheduleCountsItsWeekdays() {
        XCTAssertEqual(ReadingSchedule.weekday(day), "sun")
        XCTAssertEqual(ReadingSchedule.weekday("2026-10-05"), "mon")
        let weekdays = ReadingSchedule(weekdays: ["mon", "tue", "wed", "thu", "fri"])
        XCTAssertFalse(weekdays.reads(day))
        XCTAssertEqual(weekdays.count(from: day, to: Day.adding(13, to: day)), 10)
        XCTAssertEqual(weekdays.next(after: day), "2026-10-05")
        XCTAssertEqual(ReadingSchedule.text(Set(ReadingSchedule.weekdayNames)), "", "all seven are every day")
        XCTAssertTrue(ReadingSchedule(weekdays: ["mon"], from: "2026-10-10").reads("2026-10-06"), "before they took effect, every day")
        XCTAssertEqual(ReadingSchedule(skipped: ["2026-10-05"]).count(from: day, to: "2026-10-06"), 2)
    }

    func testAWeekdayPlanHasNoPortionOnADayOffAndIsntBehind() throws {
        let plan = try actions.startPlan(kind: "custom", books: books, custom: ["Example"], days: 14, today: day)
        let everyDay = status(plan, 0)
        XCTAssertEqual(everyDay.portion.count, 1, "6 chapters over 14 days: one a day")
        try actions.setReadingDays(plan, weekdays: ["mon", "wed", "fri"], today: day)
        XCTAssertEqual(plan.readingDays, "mon,wed,fri")
        XCTAssertEqual(plan.readingDaysFrom, day)
        let sunday = status(plan, 0)
        XCTAssertFalse(sunday.readingToday)
        XCTAssertTrue(sunday.portion.isEmpty, "not a reading day")
        XCTAssertEqual(sunday.nextReadingDay, "2026-10-05")
        XCTAssertEqual(sunday.ahead, 0)
        let monday = status(plan, 1)
        XCTAssertTrue(monday.readingToday)
        XCTAssertEqual(monday.daysLeft, 6, "Mon, Wed, Fri for two weeks")
        XCTAssertEqual(monday.portion.count, 1)
        // Monday read: Tuesday (a day off) is on pace, not behind.
        for p in monday.portion { try actions.markRead(book: p.book, chapter: p.chapter, today: "2026-10-05") }
        XCTAssertEqual(status(plan, 2).ahead, 0)
        XCTAssertTrue(status(plan, 2).portion.isEmpty)
        XCTAssertThrowsError(try actions.setReadingDays(plan, weekdays: [], today: day), "at least one weekday")
    }

    func testChangingWeekdaysMidPlanKeepsAnOnPaceReaderOnPace() throws {
        // The data-safety review's case: a year of 1,189 chapters, 101 read by 1 February (on pace),
        // then Monday to Friday from that Sunday: on Monday 2 February, still on pace.
        let big = [Library.Book(name: "Big", order: 1, testament: "OT", chapters: 1189)]
        let plan = try actions.startPlan(kind: "custom", books: big, custom: ["Big"], days: 365, today: "2026-01-01")
        for c in 1...101 { try actions.markRead(book: "Big", chapter: c, today: "2026-01-20") }
        try actions.setReadingDays(plan, weekdays: ["mon", "tue", "wed", "thu", "fri"], today: "2026-02-01")
        let monday = Daily.status(plan, today: "2026-02-02", reads: actions.readDays(), chapters: ["Big": 1189], schedule: actions.schedule(of: plan))
        XCTAssertEqual(monday.ahead, 0, "not 36 behind")
    }

    func testThePaceOnADayOffIsntTodaysEmptyPortion() throws {
        let plan = try actions.startPlan(kind: "custom", books: books, custom: ["Example"], days: 13, today: "2026-10-05")
        try actions.setReadingDays(plan, weekdays: ["mon", "tue", "wed", "thu", "fri"], today: "2026-10-05")
        let saturday = Daily.status(plan, today: "2026-10-10", reads: actions.readDays(), chapters: chapters, schedule: actions.schedule(of: plan))
        XCTAssertTrue(saturday.portion.isEmpty)
        XCTAssertEqual(saturday.daysLeft, 5, "Mon 12 to Fri 16")
        XCTAssertEqual(Daily.pace(left: 6, endOn: plan.endOn, today: "2026-10-10", schedule: actions.schedule(of: plan)).perDay, 2,
                       "6 chapters over the 5 reading days left, rounded up: the same rule as Add 30 days")
        let kept = StudyActions.preview(plan, weekdays: ["mon", "tue", "wed", "thu", "fri", "sat"], keep: .pace, left: 6,
                                        daysLeft: saturday.daysLeft, skipped: [], today: "2026-10-10")
        XCTAssertLessThan(kept.endOn, "2026-11-01", "the end moves days, not years")
    }

    func testKeepingThePaceMovesTheEnd() throws {
        let plan = try actions.startPlan(kind: "custom", books: books, custom: ["Example"], days: 6, today: day)
        let now = status(plan, 0)
        let keepEnd = StudyActions.preview(plan, weekdays: ["mon", "wed", "fri"], keep: .end, left: now.total - now.done, daysLeft: now.daysLeft,
                                           skipped: [], today: day)
        XCTAssertEqual(keepEnd.endOn, plan.endOn)
        XCTAssertEqual(keepEnd.perDay, 2, "6 chapters over Mon, Wed, Fri")
        let keepPace = StudyActions.preview(plan, weekdays: ["mon", "wed", "fri"], keep: .pace, left: now.total - now.done, daysLeft: now.daysLeft,
                                            skipped: [], today: day)
        XCTAssertEqual(keepPace.perDay, 1)
        XCTAssertEqual(keepPace.endOn, "2026-10-16", "the sixth Mon/Wed/Fri")
        try actions.setReadingDays(plan, weekdays: ["mon", "wed", "fri"], newEnd: keepPace.endOn, today: day)
        XCTAssertEqual(plan.endOn, "2026-10-16")
        // The weekdays as they are: Keep the pace keeps the end (the integrator: rounding moved it earlier).
        let big = try actions.startPlan(kind: "custom", books: [Library.Book(name: "Big", order: 1, testament: "OT", chapters: 412)],
                                        custom: ["Big"], days: 89, today: day)
        let bigNow = Daily.status(big, today: day, reads: actions.readDays(), chapters: ["Big": 412], schedule: actions.schedule(of: big))
        let same = StudyActions.preview(big, weekdays: Set(ReadingSchedule.weekdayNames), keep: .pace, left: 412, daysLeft: bigNow.daysLeft,
                                        skipped: [], today: day)
        XCTAssertEqual(same.endOn, big.endOn)
    }

    func testASkippedDayKeepsTheEndAndNeverHidesReading() throws {
        let plan = try actions.startPlan(kind: "custom", books: books, custom: ["Example"], days: 6, today: day)
        try actions.skipPlanDay(plan, day: Day.adding(1, to: day))
        let s = status(plan, 1)
        XCTAssertFalse(s.readingToday)
        XCTAssertEqual(plan.endOn, Day.adding(5, to: day), "the end stays")
        XCTAssertEqual(status(plan, 0).daysLeft, 5, "the rest over the reading days left")
        // Reading done on the skipped day still counts.
        try actions.markRead(book: "Example", chapter: 1, today: Day.adding(1, to: day))
        XCTAssertEqual(status(plan, 1).done, 1)
        XCTAssertEqual(actions.fetch(ReadingEntry.self).count, 1, "a skip never writes the reading log")
        XCTAssertThrowsError(try actions.skipPlanDay(plan, day: Day.adding(30, to: day)), "outside the plan")
        // Undo tombstones it; skipping again brings that row back.
        try actions.undoSkip(plan, day: Day.adding(1, to: day))
        XCTAssertTrue(status(plan, 1).readingToday)
        XCTAssertEqual(actions.fetch(ReadingPlanSkip.self).count, 1, "kept, not deleted")
        XCTAssertNotNil(actions.fetch(ReadingPlanSkip.self).first?.removedAt)
        try actions.skipPlanDay(plan, day: Day.adding(1, to: day))
        XCTAssertEqual(actions.fetch(ReadingPlanSkip.self).count, 1)
        XCTAssertFalse(status(plan, 1).readingToday)
    }

    func testACalendarPlansSkippedDayLeavesTheCatchUpAndItStillFinishes() throws {
        let days = [["Example 1"], ["Example 2"], ["Example 3"]]
        let plan = try actions.startPlan(kind: "mcheyne", books: books, calendar: days, named: "M‘Cheyne’s calendar", today: day)
        XCTAssertThrowsError(try actions.setReadingDays(plan, weekdays: ["mon"], today: day), "a calendar plan reads by date")
        try actions.markRead(book: "Example", chapter: 1, today: day)
        XCTAssertEqual(status(plan, 2).catchUp.map(\.label), ["Example 2"])
        try actions.skipPlanDay(plan, day: Day.adding(1, to: day))
        let third = status(plan, 2)
        XCTAssertTrue(third.catchUp.isEmpty, "the skipped day left From earlier days")
        XCTAssertEqual(third.ahead, 0, "and isn't behind")
        XCTAssertEqual(third.skipped, 1)
        try actions.markRead(book: "Example", chapter: 3, today: Day.adding(2, to: day))
        XCTAssertTrue(status(plan, 2).finished, "read plus skipped reach its total")
        // A calendar day skipped after its reading was read: the reading stays on the card.
        try actions.skipPlanDay(plan, day: day)
        XCTAssertEqual(status(plan, 0).portion.map(\.label), ["Example 1"], "a skip never hides reading")
    }

    func testTwoDevicesSkippingOneDayAreOneSkipEverywhere() throws {
        let plan = try actions.startPlan(kind: "custom", books: books, custom: ["Example"], days: 6, today: day)
        let a = ReadingPlanSkip(planUID: plan.uid, day: day, device: "iPad")
        a.updatedAt = .now.addingTimeInterval(-60)
        let b = ReadingPlanSkip(planUID: plan.uid, day: day, device: "Mac")
        b.removedAt = .now
        container.mainContext.insert(a)
        container.mainContext.insert(b)
        try container.mainContext.save()
        XCTAssertTrue(actions.skips(of: plan).isEmpty, "the newest copy (undone) decides")
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rows = try XCTUnwrap(archive["reading_plan_skips"] as? [[String: Any]])
        XCTAssertEqual(rows.count, 1, "one row per day in the archive")
        XCTAssertEqual(rows[0]["device"] as? String, "Mac")
        let plans = try XCTUnwrap(archive["reading_plans"] as? [[String: Any]])
        XCTAssertEqual(plans[0]["reading_days"] as? String, "")
        // A fresh restore keeps it, field for field.
        let other = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let library = try Library.inMemory()
        _ = try WebImport.run(data, context: other.mainContext, library: library)
        let restored = try other.mainContext.fetch(FetchDescriptor<ReadingPlanSkip>())
        XCTAssertEqual(restored.count, 1)
        XCTAssertNotNil(restored[0].removedAt)
        // An archive from before reading days imports its plan with every day.
        var old = archive
        old["reading_plans"] = plans.map { p in var p = p; p["reading_days"] = nil; p["reading_days_from"] = nil; return p }
        old["reading_plan_skips"] = nil
        let preview = try WebImport.preview(try JSONSerialization.data(withJSONObject: old), context: container.mainContext)
        XCTAssertFalse(preview.conflicting.contains { $0.section == "reading_plans" }, "an older archive's plan isn't Conflicting")
    }

    /// The migration proof (run by hand on a scratch copy of a study from before the lane, never the
    /// real one): `TEST_RUNNER_WOL_MIGRATION_COPY=<folder>` with `Study.store` and its files, and
    /// `TEST_RUNNER_WOL_MIGRATION_PLANS=<the plans it held>`. Opening it as the app does copies it to
    /// Backups/before-schema-… first, then migrates; every plan reads every day, nothing skipped.
    func testAStudyFromBeforeTheLaneMigratesWithItsPlansAsTheyWere() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOL_MIGRATION_COPY"].map(URL.init(fileURLWithPath:)) else {
            throw XCTSkip("Run by hand on a scratch copy (TEST_RUNNER_WOL_MIGRATION_COPY)")
        }
        XCTAssertFalse(folder.path.contains("/Words of Life/Native"), "never the real study")
        let (container, _, problem) = Store.makeContainer(folder: folder)
        XCTAssertNil(problem)
        let backups = (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "Backups").path)) ?? []
        XCTAssertTrue(backups.contains { $0.hasPrefix("before-schema-") }, "a copy before the schema change")
        let plans = try container.mainContext.fetch(FetchDescriptor<ReadingPlan>())
        if let expected = ProcessInfo.processInfo.environment["WOL_MIGRATION_PLANS"].flatMap(Int.init) { XCTAssertEqual(plans.count, expected) }
        XCTAssertTrue(plans.allSatisfy { $0.readingDays.isEmpty && $0.readingDaysFrom.isEmpty }, "every plan reads every day, as before")
        XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<ReadingPlanSkip>()).isEmpty)
        XCTAssertGreaterThan(try container.mainContext.fetchCount(FetchDescriptor<Note>()), 0, "the study's notes are there")
    }
}
