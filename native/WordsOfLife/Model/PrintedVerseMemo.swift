import SwiftUI

/// Each note's parts, found once (lane printed-verse): the verse it prints again and the note
/// without it (PrintedVerse). Every place that shows a commentary's note asks here, so the same
/// note never reads two ways; a work that doesn't reprint the verse costs one set lookup. The
/// chapter's old translations are read once a chapter (OpenLibrary.printedVerseWords).
@MainActor
final class PrintedVerseMemo {
    static let shared = PrintedVerseMemo()
    private var found: [String: PrintedVerse.Parts?] = [:]
    /// How many notes are kept before starting over: a few chapters of a few works.
    static let kept = 600

    #if DEBUG
    /// How many notes were taken apart (the tests count: a redraw takes none apart).
    private(set) var builds = 0
    #endif

    /// The note's parts; nil when it doesn't print the verse (and for a work that never does).
    func parts(source: String, book: String, chapter: Int, verse: Int, last: Int, text: String, library: OpenLibrary) -> PrintedVerse.Parts? {
        guard PrintedVerse.works.contains(source) else { return nil }
        let key = "\(ObjectIdentifier(library).hashValue)|\(source)|\(book)|\(chapter)|\(verse)|\(last)|\(text.count):\(text.hashValue)"
        if let known = found[key] { return known }
        #if DEBUG
        builds += 1
        #endif
        if found.count >= Self.kept { found.removeAll() }
        let parts = PrintedVerse.parts(text, source: source, verse: verse, last: last,
                                       words: library.printedVerseWords(book: book, chapter: chapter))
        found[key] = parts
        return parts
    }

    /// The note as it is shown and quoted: without the verse it prints again.
    func note(source: String, book: String, chapter: Int, verse: Int, last: Int, text: String, library: OpenLibrary) -> String {
        parts(source: source, book: book, chapter: chapter, verse: verse, last: last, text: text, library: library)?.note ?? text
    }

    /// What the note says first, for a line that shows only its opening words (Every source on
    /// this verse, At a glance).
    func opening(source: String, book: String, chapter: Int, verse: Int, last: Int, text: String, library: OpenLibrary) -> String {
        parts(source: source, book: book, chapter: chapter, verse: verse, last: last, text: text, library: library)?.opening ?? text
    }
}

extension PrintedVerse {
    /// Geneva's notes, each a paragraph: its key, the verse's words the key marks in bold, then the
    /// note as `note` makes its words (its references and Greek linked as in any note). Text in the
    /// note's own paragraph, so it wraps in a slim tile and on the iPhone like any note.
    static func attributed(_ keyed: [Keyed], note: (String) -> AttributedString) -> AttributedString {
        var out = AttributedString()
        for (n, one) in keyed.enumerated() {
            if n > 0 { out += AttributedString("\n\n") }
            var key = AttributedString(one.key + "  ")
            key.swiftUI.font = Font.caption.weight(.semibold)
            key.swiftUI.foregroundColor = Color.secondary
            out += key
            if !one.words.isEmpty {
                var words = AttributedString(one.words)
                words.inlinePresentationIntent = .stronglyEmphasized
                out += words + AttributedString("  ")
            }
            out += note(one.note)
        }
        return out
    }
}
