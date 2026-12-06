import Foundation
import SwiftData

// A reading plan's reading days and the days he skips (lane Plan reading days, W2-05;
// docs/lanes/plan-reading-days.md): a plan read on chosen weekdays, and a day away said so, without
// either counting as reading. `ReadingEntry` stays the only evidence of reading: nothing here writes,
// edits, deletes or implies one. server/daily.py counts reading days by the same rule.

/// A day of a plan skipped on purpose (Skip a day…): not a reading day, and not behind. Undo
/// tombstones it (`removedAt`), never deletes it. Two devices skipping the same day each make a row
/// with that `uid` (CloudKit allows no `.unique`): every reader takes, per `uid`, the row with the
/// newest `updatedAt`, then the newest `createdAt`, then the greater `device` (`PlanSkips.current`).
@Model
final class ReadingPlanSkip {
    /// `<plan uid>/<day>`.
    var uid: String = ""
    var planUID: String = ""
    /// yyyy-MM-dd, in the device's calendar (as `Day`).
    var day: String = ""
    var createdAt: Date = Date.now
    var updatedAt: Date = Date.now
    var device: String = ""
    var removedAt: Date?

    init(planUID: String, day: String, device: String) {
        self.uid = PlanSkips.uid(plan: planUID, day: day)
        self.planUID = planUID
        self.day = day
        self.device = device
    }
}

enum PlanSkips {
    static func uid(plan: String, day: String) -> String { plan + "/" + day }

    /// One row per `uid`: the newest `updatedAt`, then `createdAt`, then the greater device.
    static func current(_ rows: [ReadingPlanSkip]) -> [ReadingPlanSkip] {
        Dictionary(grouping: rows, by: \.uid).values.compactMap { copies in
            copies.max { a, b in (a.updatedAt, a.createdAt, a.device) < (b.updatedAt, b.createdAt, b.device) }
        }
    }

    /// The days skipped (not undone), by plan.
    static func skipped(_ rows: [ReadingPlanSkip]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for row in current(rows) where row.removedAt == nil { out[row.planUID, default: []].insert(row.day) }
        return out
    }
}

/// A plan's reading days: weekdays (ISO names, "mon,tue,…"; "" every day) from `from` (yyyy-MM-dd;
/// "" the plan's start), and the days skipped. Days before `from` are every day.
struct ReadingSchedule: Equatable {
    static let weekdayNames = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]
    var weekdays: Set<String> = []
    var from: String = ""
    var skipped: Set<String> = []

    init(weekdays: Set<String> = [], from: String = "", skipped: Set<String> = []) {
        self.weekdays = weekdays.filter(Self.weekdayNames.contains)
        self.from = from
        self.skipped = skipped
    }

    init(plan: ReadingPlan, skipped: Set<String> = []) {
        self.init(weekdays: Self.parse(plan.readingDays), from: plan.readingDaysFrom, skipped: skipped)
    }

    static func parse(_ text: String) -> Set<String> {
        Set(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter(weekdayNames.contains))
    }

    /// The weekdays as kept ("" for every day), in the week's order.
    static func text(_ weekdays: Set<String>) -> String {
        weekdays.count == 7 || weekdays.isEmpty ? "" : weekdayNames.filter(weekdays.contains).joined(separator: ",")
    }

    /// Every day of the week (none chosen).
    var everyDay: Bool { weekdays.isEmpty || weekdays.count == 7 }

    /// A day's ISO weekday name, from its yyyy-MM-dd (never a Date's time zone).
    static func weekday(_ day: String) -> String? {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        // Zeller-free: days since 2001-01-01, a Monday.
        let since = Day.between("2001-01-01", String(format: "%04d-%02d-%02d", p[0], p[1], p[2]))
        return weekdayNames[((since % 7) + 7) % 7]
    }

    /// Whether a day is one he reads on: its weekday chosen (or before `from`), and not skipped.
    func reads(_ day: String) -> Bool {
        if skipped.contains(day) { return false }
        if everyDay || (!from.isEmpty && day < from) { return true }
        return Self.weekday(day).map(weekdays.contains) ?? true
    }

    /// The reading days from `start` to `end`, both counted.
    func count(from start: String, to end: String) -> Int {
        guard start <= end else { return 0 }
        let n = Day.between(start, end)
        if everyDay && skipped.isEmpty { return n + 1 }
        return (0...n).filter { reads(Day.adding($0, to: start)) }.count
    }

    /// The first reading day after `day` (within a year), if any.
    func next(after day: String) -> String? {
        (1...366).lazy.map { Day.adding($0, to: day) }.first(where: reads)
    }

    /// The day the `n`th reading day from `start` falls on (`start` counted when it's one).
    func day(_ n: Int, from start: String) -> String {
        var found = 0, day = start
        for i in 0..<(n * 7 + 400) {
            day = Day.adding(i, to: start)
            if reads(day) { found += 1; if found >= n { return day } }
        }
        return day
    }
}
