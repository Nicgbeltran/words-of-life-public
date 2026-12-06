import Foundation

/// A commentary entry's words as the column draws them, made once (lane speed-audit, fix 1): the
/// work's own styling where it has one (the IVP commentary's headings and italics), else its word
/// study headings bold and its Greek linked to the word study (CommentGreek), then its references
/// as links (PassageLinks); a note that prints its verse again starts at the writer's words (lane
/// printed-verse, PrintedVerseMemo). The column beside the text and Verse by verse built all of this for
/// every entry on every redraw, and the column redraws at every verse scrolled; the styled lookup
/// is a query on `comments` by the note's own text. Keyed by the note's place and words (never by
/// colour: the builders use SwiftUI's dynamic colours), so one memo serves every window.
@MainActor
final class CommentTextMemo {
    static let shared = CommentTextMemo()
    private var texts: [String: AttributedString] = [:]
    /// How many entries are kept before starting over: a few chapters of a few works.
    static let kept = 600

    #if DEBUG
    /// How many entries were built (the tests count: a redraw builds nothing).
    private(set) var builds = 0
    #endif

    /// The entry's words ready to draw. `greek`: the chapter's words, verse by verse, when the work
    /// has Greek to link (empty otherwise).
    func text(source: String, book: String, chapter: Int, verse: Int, last: Int, text: String,
              greek: [(verse: Int, words: [CommentGreek.Word])], model: AppModel) -> AttributedString {
        let key = "\(source)|\(book)|\(chapter)|\(verse)|\(last)|\(greek.isEmpty ? 0 : 1)|\(text.count):\(text.hashValue)"
        if let known = texts[key] { return known }
        #if DEBUG
        builds += 1
        #endif
        if texts.count >= Self.kept { texts.removeAll() }
        // A note that prints the verse again is shown from the writer's first words (PrintedVerse);
        // Geneva's notes each beside the words their key marks.
        func words(_ text: String) -> AttributedString {
            CommentGreek.attributed(text, source: source,
                                    index: greek.isEmpty ? nil : CommentGreek.index(greek, from: verse, to: max(verse, min(last, 200))),
                                    lexicon: model.reference.greekLexicon(for: text))
        }
        let attributed: AttributedString
        if let styled = model.openLibrary.styledComment(source: source, book: book, chapter: chapter, verse: verse, last: last, text: text) {
            attributed = StyledText.attributed(styled)
        } else if let parts = PrintedVerseMemo.shared.parts(source: source, book: book, chapter: chapter, verse: verse, last: last,
                                                            text: text, library: model.openLibrary) {
            attributed = parts.keyed.isEmpty ? words(parts.note) : PrintedVerse.attributed(parts.keyed, note: words)
        } else {
            attributed = words(text)
        }
        let linked = model.linked(attributed, context: PassageLinks.context(book, chapter, verse: verse, last: last))
        texts[key] = linked
        return linked
    }
}
