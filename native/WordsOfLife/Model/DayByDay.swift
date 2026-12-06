import Foundation

/// Jean Koechlin's Day by Day (STEM Publishing's English edition, for personal study; server/
/// devotionals.py): a reading a day through the Bible in five years, each with his short comment.
/// It is a calendar plan (Daily.calendars): starting it copies its 1,825 days' readings into a
/// ReadingPlan in the study, read in order from Year 1, 1 January on the day it starts, so its
/// start and progress (the reading log) are the same on the Mac and the iPad. Today shows the
/// plan's day: its passages in your NASB95 and Koechlin's comment (library.sqlite3's
/// `devotional`, source "koechlin", keyed "Y-MM-DD").
extension Daily {
    static let koechlin = "koechlin"
    static let koechlinYears = 5
    static let koechlinLength = koechlinYears * 365
    static let koechlinName = "Day by Day (Koechlin): the Bible in five years"
    static let koechlinAttribution = "Jean Koechlin’s Day by Day, STEM Publishing’s English edition, for personal study (not public domain). "
        + "A reading a day from Genesis to Revelation over five years; some passages are left out by design. Koechlin quoted the KJV; the passages are your \(StudyBible.id)."

    /// The plan's day (0 to 1,824) as Koechlin's key: year, then the date in a year without 29
    /// February ("1-01-01" … "5-12-31").
    static func koechlinKey(_ index: Int) -> String? {
        guard (0..<koechlinLength).contains(index) else { return nil }
        let (year, day) = index.quotientAndRemainder(dividingBy: 365)
        let date = Day.adding(day, to: "2025-01-01")
        return "\(year + 1)-" + date.dropFirst(5)
    }

    /// Year and date of a key, as Koechlin printed them ("Year 2, 1 March").
    static func koechlinLabel(_ key: String) -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = Day.date(String(format: "2025-%02d-%02d", parts[1], parts[2])) else { return key }
        let format = DateFormatter()
        format.dateFormat = "d MMMM"
        return "Year \(parts[0]), \(format.string(from: date))"
    }

    /// The calendar's 1,825 days in order, as a plan's tracks (library.sqlite3's reading_calendar,
    /// plan "koechlin"); empty when the library hasn't all of them.
    static func koechlinDays(_ calendar: [String: [String]]) -> [[String]] {
        let days = (0..<koechlinLength).compactMap { koechlinKey($0).flatMap { calendar[$0] } }
        return days.count == koechlinLength ? days : []
    }

    /// The attribution under a calendar plan.
    static func calendarAttribution(_ kind: String) -> String {
        switch kind {
        case koechlin: koechlinAttribution
        case fiveDay: fiveDayAttribution
        case horner: hornerAttribution
        // A topical or his own days' plan (Advent 2026) is no one's calendar: no credit line (lane plan-all-days).
        case "topical": ""
        default: calendarAttribution
        }
    }
}

extension OpenLibrary {
    struct DayByDayReading: Hashable {
        var key: String
        /// The passages as printed ("Genesis 7:17-24; Genesis 8:1-5").
        var printed: String
        /// Each day's readings as the plan has them, as passages to show in NASB95.
        var refs: [Ref]
        var comment: [String]
    }

    /// One day of Day by Day: its passages and Koechlin's comment.
    func dayByDay(_ key: String) -> DayByDayReading? {
        memo.dayByDay(key) {
            var found: DayByDayReading?
            query("SELECT title,text FROM devotional WHERE source='koechlin' AND day=?", [key]) {
                found = DayByDayReading(key: key, printed: $0.text(0), refs: [], comment: $0.text(1).components(separatedBy: "\n\n").filter { !$0.isEmpty })
            }
            guard var reading = found else { return nil }
            query("SELECT readings FROM reading_calendar WHERE plan='koechlin' AND day=?", [key]) { r in
                let codes = (try? JSONDecoder().decode([String].self, from: Data(r.text(0).utf8))) ?? []
                reading.refs = codes.compactMap { code in
                    Daily.calendarReading(code).map { c in
                        let verses = c.verses?.split(separator: "–").compactMap { Int($0) } ?? []
                        return Ref(book: c.book, start: Self.position(c.chapter, verses.first ?? 1), finish: Self.position(c.chapter, verses.last ?? 999))
                    }
                }
            }
            return reading
        }
    }

    func hasDayByDay() -> Bool {
        memo.hasDayByDay {
            guard hasTable("devotional") else { return false }
            var found = false
            query("SELECT 1 FROM devotional WHERE source='koechlin' AND day='1-01-01' LIMIT 1") { _ in found = true }
            return found
        }
    }
}

extension StudyActions {
    /// Day by Day as a plan from `start` (a day, today by default): its 1,825 days from the calendar.
    @discardableResult
    func startDayByDay(books: [Library.Book], calendar: [String: [String]], start: String) throws -> ReadingPlan {
        try requireHistoryNow()

        let days = Daily.koechlinDays(calendar)
        guard !days.isEmpty else { throw Problem.message("Day by Day isn't in the open library on this device") }
        return try startPlan(kind: Daily.koechlin, books: books, calendar: days, named: Daily.koechlinName, today: start)
    }
}
