import SwiftUI

/// Notes, introductions and articles kept with their book's own look (server/ivp.py, decision 110):
/// the IVP Bible Background Commentary's section headings over their passage ("18:1-11 The
/// Betrayer Arrives"), its bold lemmas ("charges for smithing."), its italics, small capitals
/// (LXX, A.D.), tables and starred glossary words, as LanguageTools blocks in library.sqlite3's
/// `styled` table. The plain words beside them (`comments.text`) still serve search, clippings,
/// the meaning index and anything that shows words alone; a library without the table, or a work
/// with no styled rows, shows its plain words as before.
enum StyledText {
    static let glossScheme = "wol-gloss"

    /// A starred word's link to its glossary entry ("nt:Messiah").
    static func glossURL(_ key: String) -> URL {
        var parts = URLComponents()
        parts.scheme = glossScheme
        parts.host = "entry"
        parts.queryItems = [URLQueryItem(name: "key", value: key)]
        return parts.url!
    }

    static func glossKey(_ url: URL) -> String? {
        guard url.scheme == glossScheme else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "key" }?.value
    }

    /// The blocks as one text for a note's card or a reading column: a section's heading (its
    /// passage in the commentary's colour, its title bold) on a line of its own, paragraphs a blank
    /// line apart, a table a line a row, the spans' bold and italic as emphasis, a glossary word
    /// dotted under and linked. Sizes come from the view (`.font`), so it reads at any size.
    static func attributed(_ blocks: [LanguageTools.Block]) -> AttributedString {
        var out = AttributedString()
        var previous: String?
        for block in blocks {
            let piece = attributed(block)
            guard !piece.characters.isEmpty else { continue }
            if let previous { out += AttributedString(previous == "h" ? "\n" : "\n\n") }
            out += piece
            previous = block.kind
        }
        return out
    }

    private static func attributed(_ block: LanguageTools.Block) -> AttributedString {
        switch block.kind {
        case "h":
            var out = AttributedString()
            if !block.marker.isEmpty {
                var numbers = AttributedString(block.marker + "  ")
                numbers.inlinePresentationIntent = .stronglyEmphasized
                numbers.foregroundColor = ContentKind.commentary.color
                out += numbers
            }
            out += spans(block.spans, bold: true)
            return out
        case "tb":
            var out = AttributedString()
            if !block.caption.isEmpty {
                out += spans(block.caption, bold: true)
            }
            for (r, row) in block.rows.enumerated() {
                if !out.characters.isEmpty { out += AttributedString("\n") }
                for (c, cell) in row.enumerated() {
                    if c > 0 {
                        var gap = AttributedString("  ·  ")
                        gap.foregroundColor = Theme.muted
                        out += gap
                    }
                    out += spans(cell.spans, bold: r < block.header)
                }
            }
            return out
        case "note":
            var out = spans(block.spans)
            out.foregroundColor = Theme.muted
            return out
        default:
            return spans(block.spans)
        }
    }

    static func spans(_ spans: [LanguageTools.Span], bold: Bool = false) -> AttributedString {
        var out = AttributedString()
        for span in spans {
            switch span {
            case .words(let t, let style):
                out += words(t, style: bold && style.isEmpty ? "b" : style)
            case .gloss(let t, let key, let style):
                var a = words(t, style: bold && style.isEmpty ? "b" : style)
                a.link = glossURL(key)
                a.foregroundColor = Theme.ink
                a.underlineStyle = Text.LineStyle(pattern: .dot, color: Theme.muted)
                out += a
            default:
                out += words(span.plain, style: bold ? "b" : "")
            }
        }
        return out
    }

    private static func words(_ text: String, style: String) -> AttributedString {
        switch style {
        case "sup", "sub":
            return AttributedString(LanguageTools.Span.words(text, style: style).plain)
        default:
            var a = AttributedString(text)
            var intent: InlinePresentationIntent = []
            if style.contains("b") { intent.insert(.stronglyEmphasized) }
            if style.contains("i") { intent.insert(.emphasized) }
            if !intent.isEmpty { a.inlinePresentationIntent = intent }
            if style == "sc" { a.kern = 0.4 }
            return a
        }
    }

    /// Plain words of the blocks (a table a line a row), as `server/ivp.py plain` makes them.
    static func plain(_ blocks: [LanguageTools.Block]) -> String {
        blocks.map { block -> [String] in
            switch block.kind {
            case "tb":
                (block.caption.isEmpty ? [] : [LanguageTools.plain(block.caption)])
                    + block.rows.map { $0.map { LanguageTools.plain($0.spans) }.joined(separator: " | ") }
            case "h":
                [[block.marker, LanguageTools.plain(block.spans)].filter { !$0.isEmpty }.joined(separator: " ")]
            default:
                [LanguageTools.plain(block.spans)]
            }
        }
        .flatMap { $0 }
        .joined(separator: "\n\n")
    }
}

extension OpenLibrary {
    /// The works with styled rows (the IVP commentary, its articles and glossary), read once.
    var styledSources: Set<String> { styledSourcesMemo.value(self) }

    /// A styled body by its kind and key (server/ivp.py): "comment" and a comment's rowid,
    /// "intro" and "source|book", "article" and an article's id.
    func styled(kind: String, key: String) -> [LanguageTools.Block]? {
        guard let db, !styledSources.isEmpty else { return nil }
        var body: Data?
        db.query("SELECT body FROM styled WHERE kind=? AND key=?", [kind, key]) { body = $0.blob(0) }
        guard let body else { return nil }
        let blocks = LanguageTools.blocks(body)
        return blocks.isEmpty ? nil : blocks
    }

    /// A commentary note's styled body, found by the note's own row (its words tell it from
    /// another note on the same verses).
    func styledComment(source: String, book: String, chapter: Int, verse: Int, last: Int, text: String) -> [LanguageTools.Block]? {
        guard let db, styledSources.contains(source) else { return nil }
        var body: Data?
        db.query("""
            SELECT s.body FROM comments c JOIN styled s ON s.kind='comment' AND s.key=CAST(c.rowid AS TEXT)
            WHERE c.source=? AND c.book=? AND c.chapter=? AND c.verse=? AND c.last=? AND c.text=? LIMIT 1
            """, [source, book, chapter, verse, last, text]) { body = $0.blob(0) }
        guard let body else { return nil }
        let blocks = LanguageTools.blocks(body)
        return blocks.isEmpty ? nil : blocks
    }

    /// A glossary entry's article, by its key ("nt:Messiah").
    func glossaryArticle(_ key: String) -> Int? {
        guard let db else { return nil }
        var id: Int?
        db.query("SELECT id FROM articles WHERE source='ivp-glossary' AND key=? LIMIT 1", [key]) { id = $0.int(0) }
        return id
    }

    /// Works whose notes open each section with its heading and opening paragraphs on the whole
    /// passage: listed before the verse notes that start on the same verse, as the book prints them.
    static let sectionsFirst: Set<String> = ["ivp"]
}

/// The styled works' names, read the first time they're asked for (a library without `styled` has none).
final class StyledSourcesMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var known: Set<String>?

    func value(_ library: OpenLibrary) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        if let known { return known }
        var found = Set<String>()
        if let db = library.db {
            var has = false
            db.query("SELECT 1 FROM sqlite_master WHERE name='styled'") { _ in has = true }
            if has { db.query("SELECT DISTINCT source FROM styled") { found.insert($0.text(0)) } }
        }
        known = found
        return found
    }
}

extension AppModel {
    /// A starred glossary word followed: its entry opens in the library.
    func followGloss(_ url: URL) -> Bool {
        guard let key = StyledText.glossKey(url), let id = openLibrary.glossaryArticle(key) else { return false }
        libraryOpening = .article(id)
        return true
    }
}
