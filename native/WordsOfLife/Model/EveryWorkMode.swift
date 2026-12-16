import Foundation

// Every Source on This Verse's modes (lane Everything beside), in a file of their own: they are a
// view choice kept per device, and EveryWork.swift holds a synced model (CommentaryRead).

// MARK: What the stack shows (lane Everything beside)
extension EveryWork {
    /// What Every Source on This Verse shows: At a glance, every commentary's card, or Everything
    /// (the whole library on the verses: Citations, the list Notes › Context has). Kept on each
    /// device under `verseColumnModeBeside` and `verseColumnModeTab`.
    enum Mode: String, CaseIterable, Identifiable, Sendable {
        case glance, every, everything

        var id: String { rawValue }

        /// The modes a place offers: Everything only beside the text. In the study column Notes ›
        /// Context has it one tab over, on the same selection, and a second copy would be a second way.
        static func offered(beside: Bool) -> [Mode] { beside ? [.glance, .every, .everything] : [.glance, .every] }

        /// The mode kept as `saved`: one the place doesn't offer, or a value from a later version,
        /// reads as the place's own start (beside the text: at a glance; the study column: every source).
        static func read(_ saved: String, beside: Bool) -> Mode {
            guard let mode = Mode(rawValue: saved), offered(beside: beside).contains(mode) else { return beside ? .glance : .every }
            return mode
        }

        var title: String {
            switch self {
            case .glance: "At a glance"
            case .every: "Every source"
            case .everything: "Everything"
            }
        }

        /// The name in a narrow head's row, as it was before Everything ("Glance · Every · One").
        var shortTitle: String {
            switch self {
            case .glance: "Glance"
            case .every: "Every"
            case .everything: "Everything"
            }
        }

        /// What a control in the head says it shows (the iPad has no hover: the count line carries it too).
        var help: String {
            switch self {
            case .glance: "The first of each kind on these verses: words, commentaries, your notes, sermons, books"
            case .every: "Every commentary's words on these verses, one card each"
            case .everything: "Every book, sermon, father, confession and note of yours on these verses, then the chapter and the book"
            }
        }

        /// The cards' own controls (order, All works and Your works, the kinds of note, one line
        /// each) belong to Every source alone.
        var showsCardControls: Bool { self == .every }

        /// At a glance and Everything show the library's gathering (Citations) on the verses.
        var gathers: Bool { self != .every }

        /// The line under the verse, which tells the three apart: `library` is how many works the
        /// gathering found (nil while it gathers).
        func countLine(shown: Int, read: Int, library: Int?) -> String {
            switch self {
            case .glance: "the first of each kind"
            case .every: "\(shown) \(shown == 1 ? "commentary" : "commentaries") · \(read) read"
            case .everything: library.map { "the whole library · \($0) \($0 == 1 ? "work" : "works")" } ?? "the whole library"
            }
        }
    }

    /// How many works the gathering holds, for Everything's count line.
    static func libraryWorks(_ groups: [Citations.Group]) -> Int { groups.reduce(0) { $0 + $1.entries.count } }
}
