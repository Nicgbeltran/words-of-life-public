import XCTest

/// The redesign's Today heading and the sidebar's short forms (Model/TodayHeading.swift): the day
/// as a calendar page, and only the parts of the line under it there's something to say for.
final class TodayHeadingTests: XCTestCase {
    func testTheDayAsACalendarPage() {
        let heading = TodayHeading.make(today: "2026-10-07", daysRead: 12, plan: (name: "M‘Cheyne’s calendar", startOn: "2026-01-01"), waiting: 3)
        XCTAssertEqual(heading.day, "7")
        XCTAssertEqual(heading.weekday, "Wednesday")
        XCTAssertEqual(heading.monthYear, "OCTOBER · 2026")
        XCTAssertEqual(heading.line, ["Read on 12 days this month", "Day 280 of M‘Cheyne’s calendar", "3 waiting for you"])
    }

    func testTheLineSaysOnlyWhatThereIs() {
        // Nothing read this month, no plan, nothing waiting: no line at all.
        XCTAssertEqual(TodayHeading.make(today: "2026-10-07", daysRead: 0, plan: nil, waiting: 0).line, [])
        // A plan that starts later isn't under way yet; its first day is day 1.
        XCTAssertNil(TodayHeading.make(today: "2026-10-07", daysRead: 0, plan: (name: "Romans", startOn: "2026-10-08"), waiting: 0).plan)
        XCTAssertEqual(TodayHeading.make(today: "2026-10-07", daysRead: 0, plan: (name: "Romans", startOn: "2026-10-07"), waiting: 0).plan,
                       "Day 1 of Romans")
        XCTAssertEqual(TodayHeading.make(today: "2026-10-07", daysRead: 2, plan: nil, waiting: 1).line, ["Read on 2 days this month", "1 waiting for you"])
    }

    /// Days read, never a streak (lane w1-frontdoor, § 5.1): one day read this month says so (a
    /// streak said nothing under two days running), and nothing in it counts a run of days.
    func testTheHeadingCountsDaysReadNeverAStreak() {
        XCTAssertEqual(TodayHeading.make(today: "2026-10-07", daysRead: 1, plan: nil, waiting: 0).line, ["Read on 1 day this month"])
        XCTAssertEqual(TodayHeading.make(today: "2026-10-07", daysRead: 3, plan: nil, waiting: 0).daysRead, "Read on 3 days this month")
        XCTAssertFalse(TodayHeading.make(today: "2026-10-07", daysRead: 30, plan: nil, waiting: 0).line.joined().contains("streak"))
    }

    func testTheSidebarsShortForms() {
        XCTAssertEqual(RailWords.shortDay("2026-10-05", today: "2026-10-09"), "5 Oct")
        XCTAssertEqual(RailWords.shortDay("2025-09-28", today: "2026-10-09"), "28 Sep 2025")
        XCTAssertNil(RailWords.shortDay(nil, today: "2026-10-09"))
        XCTAssertNil(RailWords.shortDay("someday", today: "2026-10-09"))
        XCTAssertEqual(RailWords.chapter("Psalms", 121), "Psalm 121")
        XCTAssertEqual(RailWords.chapter("Romans", 8), "Romans 8")
    }
}
