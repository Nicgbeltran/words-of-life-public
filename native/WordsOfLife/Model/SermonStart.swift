import Foundation

// Lane w1-launch-sermon (S10, docs/lanes/w1-launch-sermon.md): a sermon starts with one optional line in the drawing
// box's passage row (Speaker · Title · Passage · Skip), never a form. The view is SermonStartLine in
// Views/SermonCapture.swift; this is the logic under it, kept whole in the tests target.

enum SermonStart {
    /// A sermon he heard, as the remembered speaker reads it.
    struct Heard: Equatable, Sendable {
        var uid: String
        var speaker: String
        /// Its day ("yyyy-MM-dd"), when it has one.
        var heldOn: String?
        var createdAt: Date
    }

    /// The speaker the start line offers: the latest other sermon's (by its day, then when it was made)
    /// that names one. A suggestion only: nothing is written until he takes it.
    static func rememberedSpeaker(_ sermons: [Heard], excluding uid: String) -> String? {
        let named = sermons.filter { $0.uid != uid && !$0.speaker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return named.max { ($0.heldOn ?? "", $0.createdAt) < ($1.heldOn ?? "", $1.createdAt) }?.speaker
    }

    /// The one book name the passage field offers for what's typed ("1 co" → "1 Corinthians", "jn" →
    /// "John"), or nil: once a chapter is typed, when nothing or more than one book fits, or when the
    /// name is whole already.
    static func bookCompletion(_ typed: String, books: [(name: String, chapters: Int)]) -> String? {
        let t = References.normalize(typed)
        guard !t.isEmpty, t.range(of: #"^[123]?\s*[a-z][a-z .]*$"#, options: .regularExpression) != nil else { return nil }
        let wanted = References.key(t)
        // One letter (or a number and one letter) fits too many books to offer one.
        guard wanted.replacingOccurrences(of: #"^\d"#, with: "", options: .regularExpression).count >= 2 else { return nil }
        if books.contains(where: { References.key($0.name) == wanted }) { return nil }
        let prefixed = books.filter { References.key($0.name).hasPrefix(wanted) }
        if prefixed.count == 1 { return prefixed[0].name }
        if let alias = References.aliases[wanted], let book = books.first(where: { $0.name == alias }) { return book.name }
        return nil
    }

    /// The typed field with a completion taken: the book's name and a space, ready for the chapter.
    static func completing(_ typed: String, with book: String) -> String { book + " " }

    /// Whether a sermon's box opens with the start line: nothing written in it yet and no main passage.
    /// Decided once per run (SermonSessionState.startLine), so the line doesn't vanish at the first
    /// stroke, and a sermon reopened later with writing (or restored at launch) opens without it.
    static func opensWithStartLine(hasWriting: Bool, hasMainPassage: Bool) -> Bool {
        !hasWriting && !hasMainPassage
    }

    /// The line shows while the sermon opened with it, has no main passage yet, and wasn't skipped.
    static func showsStartLine(openedWithIt: Bool, hasMainPassage: Bool, skipped: Bool) -> Bool {
        openedWithIt && !hasMainPassage && !skipped
    }

    /// The skipped sermons kept on this device, newest last.
    static let skippedKept = 60
}
