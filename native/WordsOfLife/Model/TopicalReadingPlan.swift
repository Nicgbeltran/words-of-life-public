import Foundation

/// Dynamic Topical Reading Plan generator (Wave 5, Decision 213).
/// Generates day-by-day `[[String]]` calendar tracks from any Subject (`subjects.sqlite3`) or
/// curated Book Group and stores them inside the existing CloudKit-synced `ReadingPlan` model
/// (`kind: "topical"`), requiring zero SwiftData schema changes.
enum TopicalReadingPlan {
    struct Preset: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        var subtitle: String
        var books: [String]
        var defaultDays: Int
    }

    static let presets: [Preset] = [
        Preset(id: "gospels", title: "The Four Gospels", subtitle: "Matthew, Mark, Luke, John (89 chapters)",
               books: ["Matthew", "Mark", "Luke", "John"], defaultDays: 30),
        Preset(id: "paul", title: "Paul’s Epistles", subtitle: "Romans through Philemon (87 chapters)",
               books: ["Romans", "1 Corinthians", "2 Corinthians", "Galatians", "Ephesians", "Philippians",
                       "Colossians", "1 Thessalonians", "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon"],
               defaultDays: 30),
        Preset(id: "prison", title: "Prison Epistles", subtitle: "Ephesians, Philippians, Colossians, Philemon (15 chapters)",
               books: ["Ephesians", "Philippians", "Colossians", "Philemon"], defaultDays: 14),
        Preset(id: "wisdom", title: "Wisdom & Poetry", subtitle: "Proverbs, Ecclesiastes, Song of Solomon (51 chapters)",
               books: ["Proverbs", "Ecclesiastes", "Song of Solomon"], defaultDays: 21),
        Preset(id: "general", title: "Hebrews & General Epistles", subtitle: "Hebrews through Jude (34 chapters)",
               books: ["Hebrews", "James", "1 Peter", "2 Peter", "1 John", "2 John", "3 John", "Jude"], defaultDays: 14),
        Preset(id: "minor", title: "The Twelve Minor Prophets", subtitle: "Hosea through Malachi (67 chapters)",
               books: ["Hosea", "Joel", "Amos", "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk",
                       "Zephaniah", "Haggai", "Zechariah", "Malachi"], defaultDays: 21),
    ]

    /// Distributes a list of reading items ("Romans 8", "John 3", etc.) evenly across `days`,
    /// returning a `Daily.calendars`-compatible `[[String]]` day-by-day schedule.
    nonisolated static func schedule(readings: [String], days: Int) -> [[String]] {
        let clean = readings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !clean.isEmpty else { return [] }
        let clampedDays = max(1, min(clean.count, min(365, days)))
        var out: [[String]] = []
        out.reserveCapacity(clampedDays)
        for d in 0..<clampedDays {
            let start = (d * clean.count) / clampedDays
            let end = ((d + 1) * clean.count) / clampedDays
            if start < end {
                out.append(Array(clean[start..<end]))
            }
        }
        return out
    }

    /// Generates a day-by-day chapter schedule for a list of Bible books using the library's chapter counts.
    nonisolated static func scheduleForBooks(_ bookNames: [String], libraryBooks: [Library.Book], days: Int) -> [[String]] {
        let countByName = Dictionary(uniqueKeysWithValues: libraryBooks.map { ($0.name, $0.chapters) })
        var chapters: [String] = []
        for name in bookNames {
            guard let total = countByName[name], total > 0 else { continue }
            for ch in 1...total {
                chapters.append("\(name) \(ch)")
            }
        }
        return schedule(readings: chapters, days: days)
    }

    /// Generates a day-by-day reading plan for a Subject from `subjects.sqlite3`, picking the top
    /// Bible books most cited by that subject and expanding their chapters cleanly across `days`.
    nonisolated static func scheduleForSubject(
        subjectID: String,
        subjects: Subjects,
        libraryBooks: [Library.Book],
        days: Int
    ) -> [[String]] {
        let citedBooks = subjects.bible(of: subjectID)
            .sorted { $0.refs > $1.refs }
            .prefix(6)
            .map(\.book)
        guard !citedBooks.isEmpty else { return [] }
        return scheduleForBooks(citedBooks, libraryBooks: libraryBooks, days: days)
    }
}
