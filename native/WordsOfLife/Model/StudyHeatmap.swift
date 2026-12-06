import Foundation

/// 66-Book / 1,189-Chapter Study Density Heatmap (Wave 5, Decision 213).
/// Computes notes, highlights, ink, and reading coverage per chapter & per book purely in memory
/// from plain snapshots — never mutates the study.
enum StudyHeatmap {
    enum Metric: String, CaseIterable, Identifiable, Hashable, Sendable {
        case all = "All Study"
        case notes = "Notes"
        case highlights = "Highlights"
        case read = "Chapters Read"
        case ink = "Handwriting"
        var id: String { rawValue }
    }

    struct ChapterCell: Identifiable, Hashable, Sendable {
        var book: String
        var chapter: Int
        var notes: Int = 0
        var highlights: Int = 0
        var ink: Int = 0
        var read: Bool = false

        var id: String { "\(book)|\(chapter)" }

        func score(for metric: Metric) -> Int {
            switch metric {
            case .all: (notes * 3) + highlights + (ink * 2) + (read ? 1 : 0)
            case .notes: notes
            case .highlights: highlights
            case .read: read ? 1 : 0
            case .ink: ink
            }
        }

        /// Normalized intensity bucket 0...4 for heatmap coloring.
        func level(for metric: Metric) -> Int {
            let s = score(for: metric)
            if s <= 0 { return 0 }
            if metric == .read { return 4 }
            switch s {
            case 1...2: return 1
            case 3...5: return 2
            case 6...10: return 3
            default: return 4
            }
        }
    }

    struct BookSummary: Identifiable, Hashable, Sendable {
        var name: String
        var testament: String
        var chapters: [ChapterCell]
        var id: String { name }

        var totalChapters: Int { chapters.count }

        func coveredChapters(for metric: Metric) -> Int {
            chapters.filter { $0.score(for: metric) > 0 }.count
        }

        func coverageRatio(for metric: Metric) -> Double {
            guard totalChapters > 0 else { return 0 }
            return Double(coveredChapters(for: metric)) / Double(totalChapters)
        }

        func intensityLevel(for metric: Metric) -> Int {
            let r = coverageRatio(for: metric)
            if r <= 0 { return 0 }
            if r < 0.25 { return 1 }
            if r < 0.50 { return 2 }
            if r < 0.80 { return 3 }
            return 4
        }
    }

    struct Report: Sendable {
        var books: [BookSummary]
        var totalChapters: Int
        var totalNotes: Int
        var totalHighlights: Int
        var totalInkChapters: Int
        var totalReadChapters: Int

        func coveredChapters(for metric: Metric) -> Int {
            books.reduce(0) { $0 + $1.coveredChapters(for: metric) }
        }
    }

    private static let ntBooks: Set<String> = [
        "Matthew", "Mark", "Luke", "John", "Acts", "Romans", "1 Corinthians", "2 Corinthians",
        "Galatians", "Ephesians", "Philippians", "Colossians", "1 Thessalonians", "2 Thessalonians",
        "1 Timothy", "2 Timothy", "Titus", "Philemon", "Hebrews", "James", "1 Peter", "2 Peter",
        "1 John", "2 John", "3 John", "Jude", "Revelation",
    ]

    struct InputSnapshot: Sendable {
        var books: [(name: String, chapters: Int)]
        var noteChapters: [String: Int]
        var highlightChapters: [String: Int]
        var inkChapters: [String: Int]
        var readChapters: Set<String>
    }

    nonisolated static func build(from input: InputSnapshot) -> Report {
        var summaries: [BookSummary] = []
        summaries.reserveCapacity(input.books.count)
        var totalChapters = 0

        for b in input.books where b.chapters > 0 {
            var cells: [ChapterCell] = []
            cells.reserveCapacity(b.chapters)
            for ch in 1...b.chapters {
                let key = "\(b.name)|\(ch)"
                cells.append(ChapterCell(
                    book: b.name,
                    chapter: ch,
                    notes: input.noteChapters[key] ?? 0,
                    highlights: input.highlightChapters[key] ?? 0,
                    ink: input.inkChapters[key] ?? 0,
                    read: input.readChapters.contains(key)
                ))
            }
            totalChapters += b.chapters
            summaries.append(BookSummary(
                name: b.name,
                testament: ntBooks.contains(b.name) ? "NT" : "OT",
                chapters: cells
            ))
        }

        return Report(
            books: summaries,
            totalChapters: totalChapters,
            totalNotes: input.noteChapters.values.reduce(0, +),
            totalHighlights: input.highlightChapters.values.reduce(0, +),
            totalInkChapters: input.inkChapters.count,
            totalReadChapters: input.readChapters.count
        )
    }
}
