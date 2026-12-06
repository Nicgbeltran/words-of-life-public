import CryptoKit
import Foundation

/// NASB95's words lined up with the Greek and Hebrew behind them (decision 94), read from
/// `nasb_align.sqlite3`, which `python3 -m server.nasb_align` works out from open data: STEPBible's
/// words, the BSB's translation tables and a short list of NASB95's own words, one verse at a time,
/// never from Lockman's tagging. A link names the NASB95 word by its place in the verse, counted
/// as the builder counts (`words(in:)` here, `TOKEN` there), and is used only while the verse's
/// text is the one it was made for (its hash).
enum NasbWords {
    /// How a link was made, which says how sure it is.
    enum Method: Int {
        /// The original word's English in this verse agrees (STEPBible's gloss, the BSB's English).
        case here = 0
        /// How the original word is rendered elsewhere, or NASB95's own word for it ("lovingkindness").
        case elsewhere = 1
        /// The one word left between two placed words.
        case between = 2

        /// What the word card says about it.
        var label: String {
            switch self {
            case .here: "Linked"
            case .elsewhere: "Probably"
            case .between: "Possibly"
            }
        }
    }

    struct Link: Hashable {
        var position: Int
        var strong: String
        var method: Method
    }

    /// A word: letters and digits joined by an apostrophe or hyphen inside it ("Christ’s",
    /// "well-being"), exactly as server/nasb_align.py's TOKEN.
    private static let pattern = try? NSRegularExpression(
        pattern: "[A-Za-z0-9\\u00C0-\\u024F]+(?:['\\u2019\\-][A-Za-z0-9\\u00C0-\\u024F]+)*")

    /// Each word of a verse's text, as UTF-16 ranges (the offsets anchors use).
    static func words(in text: String) -> [NSRange] {
        guard let pattern else { return [] }
        return pattern.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    /// The verse's text as the builder hashed it.
    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static let fileName = "nasb_align.sqlite3"
}

extension ReferenceData {
    var hasNasbLinks: Bool { nasbLinks != nil }

    /// A verse's links by word (its place among `NasbWords.words`), or nil when the file isn't
    /// here or holds another text of the verse (a repair since it was built).
    func nasbLinks(book: String, chapter: Int, verse: Int, text: String) -> [Int: NasbWords.Link]? {
        guard let nasbLinks else { return nil }
        var id: Int?
        var hash = ""
        nasbLinks.query("SELECT id, hash FROM verses WHERE book=? AND chapter=? AND verse=?", [book, chapter, verse]) { r in
            id = r.int(0)
            hash = r.text(1)
        }
        guard let id, hash == NasbWords.hash(text) else { return nil }
        var found: [Int: NasbWords.Link] = [:]
        nasbLinks.query("SELECT word, position, strong, method FROM links WHERE verse=?", [id]) { r in
            found[r.int(0)] = NasbWords.Link(position: r.int(1), strong: r.text(2), method: NasbWords.Method(rawValue: r.int(3)) ?? .between)
        }
        return found
    }

    /// A chapter's links in two queries (English order lays out every verse at once,
    /// Interlinear.swift): the verses whose text is the one the links were made for (`texts`, by
    /// verse), each with its words' links. Nil when the file isn't here.
    func nasbChapterLinks(book: String, chapter: Int, texts: [Int: String]) -> ChapterAlignment? {
        guard let nasbLinks else { return nil }
        var made: [Int: Int] = [:]  // the file's verse id → the verse, for texts that match
        nasbLinks.query("SELECT id, verse, hash FROM verses WHERE book=? AND chapter=?", [book, chapter]) { r in
            let verse = r.int(1)
            if let text = texts[verse], NasbWords.hash(text) == r.text(2) { made[r.int(0)] = verse }
        }
        var found = ChapterAlignment()
        for verse in made.values { found.verses[verse] = [:] }
        guard !made.isEmpty else { return found }
        nasbLinks.query("""
            SELECT l.verse, l.word, l.position, l.strong, l.method FROM links l JOIN verses v ON v.id = l.verse
            WHERE v.book=? AND v.chapter=?
            """, [book, chapter]) { r in
            guard let verse = made[r.int(0)] else { return }
            found.verses[verse, default: [:]][r.int(1)] = NasbWords.Link(
                position: r.int(2), strong: r.text(3), method: NasbWords.Method(rawValue: r.int(4)) ?? .between)
        }
        return found
    }
}
