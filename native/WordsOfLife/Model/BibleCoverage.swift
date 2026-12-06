import Foundation

/// One wording for "this source has no text here" (lane Data honest; W1-31, W1-50): the Bible menu's
/// line, the toast on choosing a Bible, the title of a tab whose Bible lacks the chapter, and a
/// commentary's known gap. The page then shows NASB95, and says so; nothing pretends.
enum BibleCoverage {
    /// "JPS has no Romans (Old Testament only) · NASB95 here".
    static func missing(_ short: String, book: String, part: String? = nil) -> String {
        "\(short) has no \(book)" + (part.map { " (\($0) only)" } ?? "") + " · \(StudyBible.id) here"
    }

    /// "K&D has no Song of Solomon in this edition.": a commentary whose source as loaded holds nothing
    /// for a book (the library's `gaps`, README › gaps).
    static func gap(_ short: String, book: String) -> String { "\(short) has no \(book) in this edition." }

    /// After an introduction the source cut short (the Free Use Bible API's feed stops at 32,767 letters).
    static let cutShort = "(cut short in the source)"
}

extension OpenLibrary {
    /// Whether a Bible of the library has the book at all (kept for the library as built, since tab
    /// titles ask on every drawing).
    func bible(_ id: String, has book: String) -> Bool {
        let key = "has|\(ObjectIdentifier(self).hashValue)|\(id)|\(book)"
        if let known = CoverageCache.shared.value(key) { return known == "1" }
        guard readingChoices().contains(where: { $0.id == id }) else { return true }
        // Through the page's own reading (the Septuagint is mapped onto NASB95's verses, not in `bible`).
        let found = bibleChapter(book: book, chapter: 1, source: id) != nil
        CoverageCache.shared.set(key, found ? "1" : "0")
        return found
    }

    /// A known gap in a commentary as loaded: nothing for this book in its source (`gaps`, kind "book").
    func hasGap(source: String, book: String) -> Bool { gap(source: source, book: book, kind: "book") }

    /// A book introduction its source cut short (`gaps`, kind "introduction").
    func introductionCutShort(source: String, book: String) -> Bool { gap(source: source, book: book, kind: "introduction") }

    private func gap(source: String, book: String, kind: String) -> Bool {
        var found = false
        // A library built before lane Data honest has no such table: the query returns nothing.
        query("SELECT 1 FROM gaps WHERE source=? AND book=? AND kind=?", [source, book, kind]) { _ in found = true }
        return found
    }
}
