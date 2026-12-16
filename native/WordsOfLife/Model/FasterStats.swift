import Foundation

/// The figures of the FASTER Scale Statistics page (lane faster-stats; the author, 2026-12-05: "I want you to
/// make that same dashboard in a different area for the FASTER scale, so then let me just click the
/// symptoms"). His Obsidian note counted his daily check-ins by stage; here a check-in is made on a journal
/// day's page, by tapping behaviours in a stage's list (`FasterScale`, tap to add) or typing under a stage.
///
/// Everything here is worked out from the text boxes of a day's first page and kept nowhere in the study:
/// no model, no attribute, nothing in the archive (`FasterCheckIns` reads the days and keeps what it read
/// in the device's caches). Pure values, so the rule is tested without a study.
enum FasterStats {
    /// One behaviour on a day's page: the stage it stands under (its place among
    /// `JournalDays.fasterStages`, Restoration 0) and its words.
    struct Entry: Codable, Equatable, Hashable, Sendable {
        var stage: Int
        var words: String
    }

    /// A journal day ("2026-12-05") and the behaviours on its first page. A day with none is no check-in.
    struct Day: Equatable, Sendable {
        var day: String
        var entries: [Entry]
    }

    /// The page's name (his Obsidian note's, less "Dashboard"): its heading, its tab and the Journal page's row.
    static let title = "FASTER Scale Statistics"

    /// The periods the page offers, in days, today included (his note's three).
    static let periods = [30, 90, 180]
    static let topCount = 15, recentCount = 20

    // MARK: A day's behaviours

    /// The behaviours on a page: under each printed stage that has a list, the plain text boxes in its room
    /// (`FasterScale.under`: what the stage's list ticks), top to bottom and left to right. What he tapped
    /// and what he typed there count alike; the same words twice under one stage count once, and the same
    /// words under two stages are one of each (his template has a behaviour in two stages).
    static func entries(_ texts: [DrawingData.Text], stages: [FasterScale.Stage]) -> [Entry] {
        var found: [Entry] = []
        for stage in FasterScale.placed(texts, stages: stages) {
            var seen: Set<String> = []
            let boxes = FasterScale.under(stage, texts).sorted { a, b in
                if a.y != b.y { return a.y < b.y }
                return a.x < b.x
            }
            for box in boxes {
                let words = oneLine(box.text)
                guard !words.isEmpty, seen.insert(FasterScale.key(words)).inserted else { continue }
                found.append(Entry(stage: stage.id, words: words))
            }
        }
        return found
    }

    /// A box's words on one line: a behaviour he typed over two lines is still one.
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: The period

    /// The day `days` after (before, when negative) a journal day, by the calendar alone: a journal day is
    /// a date with no hour, so no time zone or daylight saving is in it.
    static func day(_ day: String, adding days: Int) -> String? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = noon(day), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return nil }
        let c = calendar.dateComponents([.year, .month, .day], from: moved)
        guard let year = c.year, let month = c.month, let dayOfMonth = c.day else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, dayOfMonth)
    }

    /// How many days `day` is after `first` (negative before it), by the calendar alone.
    static func days(from first: String, to day: String) -> Int? {
        guard let a = noon(first), let b = noon(day) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    private static func noon(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// "6 Nov": a day at the foot of Stage over time.
    static func shortDay(_ day: String) -> String {
        guard let date = noon(day) else { return day }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
    }

    /// The first day of a period that ends today: 30 days are today and the 29 before it.
    static func firstDay(of period: Int, through today: String) -> String {
        day(today, adding: -(max(1, period) - 1)) ?? today
    }

    // MARK: The figures

    /// A bar of Stage over time: a check-in day and its stage.
    struct Bar: Equatable, Identifiable {
        var day: String
        var stage: Int
        var id: String { day }
    }

    /// A row of Most frequent behaviours.
    struct Top: Equatable, Identifiable {
        var stage: Int
        var words: String
        /// On how many days of the period it was on the page under that stage.
        var count: Int
        var id: String { "\(stage)|\(FasterScale.key(words))" }
    }

    /// A row of Recent check-ins.
    struct Recent: Equatable, Identifiable {
        var day: String
        var stage: Int
        var behaviours: Int
        var id: String { day }
    }

    struct Summary: Equatable {
        /// The days of the period with at least one behaviour.
        var checkIns = 0
        /// Of those, the days whose furthest stage is Restoration.
        var restorationDays = 0
        /// The mean of the days' stages, Restoration 1 to the last stage 7; nil with no check-in.
        var averageStage: Double?
        /// The furthest stage any day reached (its place, Restoration 0); nil with no check-in.
        var furthestStage: Int?
        /// How many behaviours stood under each stage, over the period's days.
        var byStage: [Int]
        /// The check-in days, the oldest first.
        var bars: [Bar] = []
        var top: [Top] = []
        /// The newest first.
        var recent: [Recent] = []

        var behaviours: Int { byStage.reduce(0, +) }
    }

    /// The period's figures. A day's stage is the furthest stage holding a behaviour (his note's rule); a day
    /// with no behaviour is left out altogether, never counted as Restoration: an untouched page claims nothing.
    static func summary(_ days: [Day], from first: String, through last: String, stages: Int = JournalDays.fasterStages.count) -> Summary {
        var summary = Summary(byStage: Array(repeating: 0, count: max(0, stages)))
        var counts: [String: Top] = [:]
        var total = 0
        // One day once, whatever the caller holds (two rows of one day would count it twice).
        var seenDays: Set<String> = []
        for day in days.sorted(by: { $0.day < $1.day }) where day.day >= first && day.day <= last {
            let entries = day.entries.filter { $0.stage >= 0 && $0.stage < stages }
            guard let stage = entries.map(\.stage).max(), seenDays.insert(day.day).inserted else { continue }
            summary.checkIns += 1
            total += stage + 1
            if stage == 0 { summary.restorationDays += 1 }
            summary.furthestStage = max(summary.furthestStage ?? 0, stage)
            summary.bars.append(Bar(day: day.day, stage: stage))
            summary.recent.append(Recent(day: day.day, stage: stage, behaviours: entries.count))
            for entry in entries {
                summary.byStage[entry.stage] += 1
                let id = "\(entry.stage)|\(FasterScale.key(entry.words))"
                // The words as he first had them in the period (the oldest day's spelling).
                var row = counts[id] ?? Top(stage: entry.stage, words: entry.words, count: 0)
                row.count += 1
                counts[id] = row
            }
        }
        if summary.checkIns > 0 { summary.averageStage = Double(total) / Double(summary.checkIns) }
        let ranked = counts.values.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            if a.stage != b.stage { return a.stage < b.stage }
            return FasterScale.key(a.words) < FasterScale.key(b.words)
        }
        summary.top = Array(ranked.prefix(topCount))
        summary.recent = Array(summary.recent.reversed().prefix(recentCount))
        return summary
    }

    // MARK: Words

    /// A stage's name as the page prints it; its number is its place, Restoration 1.
    static func stageName(_ stage: Int) -> String {
        JournalDays.fasterStages.indices.contains(stage) ? JournalDays.fasterStages[stage] : "Stage \(stage + 1)"
    }

    /// A stage where room is tight: its letter ("F" of "Forgetting Priorities (F)"); Restoration, which has
    /// none, in full.
    static func shortName(_ stage: Int) -> String {
        let name = stageName(stage)
        guard name.hasSuffix(")"), let open = name.lastIndex(of: "(") else { return name }
        let letter = name[name.index(after: open)..<name.index(before: name.endIndex)]
        return letter.isEmpty ? name : String(letter)
    }

    /// "2.4": the average stage to one place.
    static func average(_ value: Double?) -> String {
        guard let value else { return "–" }
        return String(format: "%.1f", value)
    }

    static func periodName(_ days: Int) -> String { "Last \(days) days" }
}
