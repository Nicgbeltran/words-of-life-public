import SwiftData
import XCTest

/// Lane journal's screens (docs/lanes/journal.md): the sidebar's Journal row and its place, the
/// Journal page's tab and a journal day's tab name, and the month grid's day arithmetic
/// (`JournalMonth`, Views/JournalPage.swift). The journal's records are JournalDaysTests'.
@MainActor
final class JournalPageTests: XCTestCase {
    // MARK: The sidebar's row and its place

    func testJournalIsAPlainRowOfWriteRightAfterNotes() throws {
        let rows = SidebarPlan.rows(.write, phone: false)
        let notes = try XCTUnwrap(rows.firstIndex(of: .notes))
        XCTAssertEqual(rows[notes + 1], .journal, "right after Notes")
        XCTAssertEqual(SidebarPlan.Row.journal.group, .write)
        XCTAssertFalse(SidebarPlan.Row.journal.isSection, "a plain row, not a folding section")
        XCTAssertFalse(SidebarPlan.Row.journal.waitsForFirst, "there from the first day")
        XCTAssertEqual(SidebarPlan.Row.journal.id, "journal.sidebar")
        XCTAssertFalse(SidebarPlan.sections(.write, phone: false).contains(.journal))
        // The iPhone's Browse: Notes is one of its tabs, the Journal is a row.
        XCTAssertFalse(SidebarPlan.Row.journal.onPhoneTabs)
        XCTAssertEqual(SidebarPlan.rows(.write, phone: true).first, .journal)
        XCTAssertEqual(SidebarPlan.order(phone: false).filter { $0 == .journal }.count, 1, "drawn once")
    }

    func testJournalIsAPlaceWithATab() {
        XCTAssertEqual(SidebarPlan.Row.journal.place, .journal)
        XCTAssertEqual(SidebarPlace.journal.tabID, TabPage.journal.id)
        XCTAssertEqual(SidebarPlace(tab: TabPage.journal.id), .journal)
        XCTAssertTrue(SidebarPlace.journal.holds(TabPage.journal.id))
        // One day's page is a thing: its tab never passes to the next place.
        let day = TabPage.sermonScroll("journal-2026-12-02").id
        XCTAssertFalse(SidebarPlace.journal.holds(day))
        XCTAssertNil(SidebarPlace(tab: day))
    }

    func testTheSidebarOpensTheJournalPageInOneTab() throws {
        let fixture = try lessonFixture("journal-place")
        let model = fixture.model
        let reading = Tiles.Tile(tabs: [Tiles.Tab.bible]), notes = Tiles.Tile(tabs: [Tiles.Tab.study])
        model.tiles = Tiles(root: .split(.columns, [.leaf(reading), .leaf(notes)], [0.7, 0.3]), active: reading.id)
        model.passingPlaces = []
        model.openPlace(.journal)
        XCTAssertTrue(model.tiles.contains(TabPage.journal.id))
        XCTAssertTrue(model.pageShows(.journal))
        XCTAssertTrue(model.isPassingPlace(TabPage.journal.id), "a place's tab: the next place may take its spot")
        model.openPlace(.journal)
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == TabPage.journal.id }.count, 1, "open already: brought forward")
        XCTAssertTrue(model.actions.journalDays(written: false).isEmpty, "the list page makes no day")
    }

    // MARK: The tabs

    func testTheJournalPagesTabReadsBackFromItsID() {
        XCTAssertEqual(TabPage.journal.id, "page:journal")
        XCTAssertEqual(TabPage(id: TabPage.journal.id), .journal)
        XCTAssertNil(TabPage(id: "page:journal/2026-12-02"), "the list has no parts: a day is a sermon-scroll tab")
        XCTAssertEqual(ReaderTab(id: TabPage.journal.id), .page(.journal), "as a saved tab reads back")
        XCTAssertEqual(ReaderTab.page(.journal).id, TabPage.journal.id)
        XCTAssertTrue(TabPage.journal.onePerWindow)
        XCTAssertFalse(TabPage.journal.holdsWriting)
        XCTAssertFalse(TabPage.journal.isLookUp)
        XCTAssertEqual(TabPage.journal.kind, "journal")
        XCTAssertEqual(TabPage.journal.symbol, TabPage.journalSymbol)
    }

    func testAJournalDaysTabIsTheSermonsBoxWithTheJournalsMark() {
        let day = TabPage.sermonScroll("journal-2026-12-02")
        XCTAssertEqual(TabPage(id: day.id), day, "the day's tab reads back whole")
        XCTAssertEqual(day.symbol, TabPage.journalSymbol)
        XCTAssertEqual(TabPage.sermonScroll("a-sermon").symbol, "mic", "a sermon's tab keeps its mark")
        XCTAssertEqual(TabPage.sermons.symbol, "mic")
        XCTAssertEqual(day.kind, TabPage.sermonScroll("a-sermon").kind, "the same box: one writing tab a window, as before")
    }

    func testAJournalDaysTabIsNamedByItsDay() throws {
        let fixture = try lessonFixture("journal-title")
        let model = fixture.model
        XCTAssertEqual(model.title(of: .sermonScroll("journal-2026-12-02")), "Journal, Wed 2 Dec")
        XCTAssertEqual(model.title(of: .sermonScroll("journal-2026-12-02")), JournalDays.tabTitle("2026-12-02"), "kept, and the same again")
        XCTAssertEqual(model.title(of: .sermonScroll("journal-2025-02-28")), "Journal, Fri 28 Feb")
        XCTAssertEqual(model.title(of: .journal), "Journal")
        XCTAssertEqual(model.title(of: .sermonScroll("no-such-sermon")), "Sermon", "a sermon's tab is named as before")
    }

    func testTheRowsDayIsTheTabsDay() {
        XCTAssertEqual(JournalMonth.shortDay("2026-12-02"), "Wed 2 Dec")
        XCTAssertEqual(JournalMonth.shortDay("2026-12-02"), "Wed 2 Dec", "kept")
        XCTAssertEqual(JournalMonth.shortDay("2026-12-03"), "Thu 3 Dec", "and turned with the day")
        XCTAssertEqual(JournalMonth.shortDay("not a day"), "")
    }

    // MARK: The month grid

    func testAMonthStartsUnderItsWeekday() {
        // December 2026 begins on a Tuesday: two blanks (Sunday, Monday), then 31 days.
        let december = JournalMonth.cells(year: 2026, month: 12, written: [], today: "2026-12-02")
        XCTAssertEqual(december.count, 2 + 31)
        XCTAssertEqual(december.prefix(2).map(\.day), [nil, nil])
        XCTAssertEqual(december.prefix(2).map(\.number), [0, 0])
        XCTAssertEqual(december[2].day, "2026-12-01")
        XCTAssertEqual(december[2].number, 1)
        XCTAssertEqual(december[2].weekday, 2, "Tuesday's column")
        XCTAssertEqual(december.last?.day, "2026-12-31")
        XCTAssertEqual(december.last?.weekday, 4, "Thursday")
        XCTAssertEqual(december.map(\.id), Array(0..<33), "each square its own place")
        // November 2026 begins on a Sunday: no blank.
        let november = JournalMonth.cells(year: 2026, month: 11, written: [], today: "2026-12-02")
        XCTAssertEqual(november.count, 30)
        XCTAssertEqual(november.first?.day, "2026-11-01")
        XCTAssertEqual(november.first?.weekday, 0)
        // August 2026 begins on a Saturday: six blanks.
        let august = JournalMonth.cells(year: 2026, month: 8, written: [], today: "2026-12-02")
        XCTAssertEqual(august.count, 6 + 31)
        XCTAssertEqual(august[6].day, "2026-08-01")
        XCTAssertEqual(august[6].weekday, 6)
        for cell in december + november + august where cell.day != nil {
            XCTAssertEqual(cell.weekday, cell.id % 7, "a day's column is its place in the grid")
        }
    }

    func testMonthsOf28To31Days() {
        XCTAssertEqual(JournalMonth.daysIn(year: 2026, month: 2), 28)
        XCTAssertEqual(JournalMonth.daysIn(year: 2028, month: 2), 29, "a leap year")
        XCTAssertEqual(JournalMonth.daysIn(year: 2100, month: 2), 28, "a century that isn't one")
        XCTAssertEqual(JournalMonth.daysIn(year: 2026, month: 11), 30)
        XCTAssertEqual(JournalMonth.daysIn(year: 2026, month: 12), 31)
        // February 2026 begins on a Sunday and has 28 days: four full weeks, nothing else.
        let february = JournalMonth.cells(year: 2026, month: 2, written: [], today: "2026-12-02")
        XCTAssertEqual(february.count, 28)
        XCTAssertEqual(february.first?.day, "2026-02-01")
        XCTAssertEqual(february.last?.day, "2026-02-28")
        XCTAssertEqual(february.last?.weekday, 6)
        let leap = JournalMonth.cells(year: 2028, month: 2, written: [], today: "2028-03-01")
        XCTAssertEqual(leap.last?.day, "2028-02-29")
        XCTAssertEqual(JournalMonth.cells(year: 2026, month: 11, written: [], today: "2026-12-02").last?.number, 30)
        XCTAssertEqual(JournalMonth.cells(year: 2026, month: 12, written: [], today: "2026-12-02").last?.number, 31)
        XCTAssertTrue(JournalMonth.cells(year: 2026, month: 13, written: [], today: "2026-12-02").isEmpty, "not a month")
        XCTAssertTrue(JournalMonth.cells(year: 2026, month: 0, written: [], today: "2026-12-02").isEmpty)
    }

    func testTodayWrittenDaysAndDaysToCome() throws {
        let written: Set<String> = ["2026-12-01", "2026-11-30", "2026-12-02"]
        let cells = JournalMonth.cells(year: 2026, month: 12, written: written, today: "2026-12-02")
        let days = cells.filter { $0.day != nil }
        XCTAssertEqual(days.filter(\.isToday).map(\.day), ["2026-12-02"], "one today")
        XCTAssertEqual(days.filter(\.written).map(\.number), [1, 2], "a dot on each written day of this month only")
        let today = try XCTUnwrap(days.first(where: \.isToday))
        XCTAssertFalse(today.isFuture, "today opens")
        XCTAssertFalse(days[0].isFuture, "yesterday opens")
        XCTAssertEqual(days.filter(\.isFuture).map(\.number), Array(3...31), "the days to come don't")
        XCTAssertTrue(cells.filter { $0.day == nil }.allSatisfy { !$0.written && !$0.isToday && !$0.isFuture })
        // The month before today's: every day past, none today.
        let november = JournalMonth.cells(year: 2026, month: 11, written: written, today: "2026-12-02")
        XCTAssertFalse(november.contains { $0.isFuture || $0.isToday })
        XCTAssertEqual(november.filter(\.written).map(\.day), ["2026-11-30"])
        // A month after today's: all to come.
        let january = JournalMonth.cells(year: 2027, month: 1, written: written, today: "2026-12-02")
        XCTAssertTrue(january.filter { $0.day != nil }.allSatisfy(\.isFuture))
        // An empty past day is no different from any other past day, but for its dot.
        XCTAssertFalse(november[0].written)
        XCTAssertFalse(november[0].isFuture)
    }

    func testThePageShowsThisMonthAndTheOneBefore() {
        XCTAssertEqual(JournalMonth.months(showing: "2026-12-02"),
                       [JournalMonth.Month(year: 2026, month: 12), JournalMonth.Month(year: 2026, month: 11)])
        XCTAssertEqual(JournalMonth.months(showing: "2027-01-01"),
                       [JournalMonth.Month(year: 2027, month: 1), JournalMonth.Month(year: 2026, month: 12)], "back over the year")
        XCTAssertEqual(JournalMonth.months(showing: "2026-12-02").map(\.name), ["December", "November"])
        XCTAssertTrue(JournalMonth.months(showing: "").isEmpty)
        XCTAssertTrue(JournalMonth.months(showing: "2026-02-30").isEmpty, "not a day")
    }

    func testTheWeekStripEndsToday() {
        let week = JournalMonth.week(ending: "2026-12-02", written: ["2026-11-27", "2026-12-02", "2026-11-25"])
        XCTAssertEqual(week.map(\.day), ["2026-11-26", "2026-11-27", "2026-11-28", "2026-11-29", "2026-11-30", "2026-12-01", "2026-12-02"],
                       "seven days, the oldest first, over the month's end")
        XCTAssertEqual(week.map(\.weekday), [4, 5, 6, 0, 1, 2, 3], "Thursday to Wednesday")
        XCTAssertEqual(week.map { JournalMonth.weekdayLetters[$0.weekday] }, ["T", "F", "S", "S", "M", "T", "W"])
        XCTAssertEqual(week.filter(\.isToday).map(\.day), ["2026-12-02"])
        XCTAssertEqual(week.filter(\.written).map(\.number), [27, 2])
        XCTAssertFalse(week.contains(where: \.isFuture))
        XCTAssertEqual(JournalMonth.week(ending: "2027-01-02", written: []).first?.day, "2026-12-27", "over the year's end")
        XCTAssertTrue(JournalMonth.week(ending: "soon", written: []).isEmpty)
    }

    func testASquareIsReadAloudWithoutACount() {
        let cells = JournalMonth.cells(year: 2026, month: 12, written: ["2026-12-01"], today: "2026-12-02").filter { $0.day != nil }
        XCTAssertEqual(JournalMonth.spoken(cells[0]), "Tuesday 1 December, written")
        XCTAssertEqual(JournalMonth.spoken(cells[1]), "Wednesday 2 December, today")
        XCTAssertEqual(JournalMonth.spoken(cells[2]), "Thursday 3 December, not yet")
        let november = JournalMonth.cells(year: 2026, month: 11, written: [], today: "2026-12-02")
        XCTAssertEqual(JournalMonth.spoken(november[0]), "Sunday 1 November, nothing written")
    }

    // MARK: The words that turn with today's page

    func testTheWordsBeforeAndAfterTodayIsWritten() {
        XCTAssertEqual(JournalWords.write(written: false), "Write today’s page")
        XCTAssertEqual(JournalWords.write(written: true), "Keep writing")
        XCTAssertEqual(JournalWords.todayLine(written: false, passage: nil), "Write in today’s journal")
        XCTAssertEqual(JournalWords.todayLine(written: false, passage: "Psalms 27:13–14"), "Write in today’s journal",
                       "a day cited on and not written still says Write")
        XCTAssertEqual(JournalWords.todayLine(written: true, passage: "Psalms 27:13–14"), "Journal · Psalms 27:13–14 · keep writing")
        XCTAssertEqual(JournalWords.todayLine(written: true, passage: nil), "Journal · keep writing")
        XCTAssertEqual(JournalWords.todayLine(written: true, passage: ""), "Journal · keep writing")
    }
}
