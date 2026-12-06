import CryptoKit
import Foundation

/// One chapter file from the Obsidian vault, parsed by the same rules as server/store.py's
/// parse_chapter: byte-for-byte original and SHA-256, verse lines checked against their block
/// IDs, and missing positions kept and flagged (never filled in).
struct ParsedChapter: Equatable {
    struct Verse: Equatable {
        var number: Int
        var text: String
        var missing: Bool
    }
    var resource: String
    var book: String
    var chapter: Int
    var bookOrder: Int
    var testament: String
    var sha256: String
    var original: Data
    var verses: [Verse]
}

enum ScriptureError: LocalizedError, Equatable {
    case invalid(String)
    case changed(String)
    var errorDescription: String? {
        switch self {
        case .invalid(let detail): return detail
        case .changed(let where_): return "Source changed: \(where_). Import stopped to keep existing anchors."
        }
    }
}

enum ScriptureParser {
    static let missingText = "No verse text is present in this imported source."

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// nil for Markdown that isn't a Scripture chapter; throws for a chapter that can't be trusted.
    static func parse(_ data: Data, name: String = "chapter") throws -> ParsedChapter? {
        guard let content = String(data: data, encoding: .utf8), content.hasPrefix("---\n") else { return nil }
        let parts = content.components(separatedBy: "---")
        guard parts.count >= 3 else { return nil }
        let header = parts[1]
        let rest = parts.dropFirst(2).joined(separator: "---")
        var meta: [String: String] = [:]
        let metaPattern = try NSRegularExpression(pattern: #"^(\w+):\s*(.+)$"#, options: [.anchorsMatchLines])
        let ns = header as NSString
        for m in metaPattern.matches(in: header, range: NSRange(location: 0, length: ns.length)) {
            meta[ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 2))
        }
        guard meta["type"] == "scripture" else { return nil }
        guard let rawBook = meta["book"], let chapter = meta["chapter"].flatMap({ Int($0) }),
              let expected = meta["verses"].flatMap({ Int($0) }), let order = meta["book_order"].flatMap({ Int($0) }),
              let testament = meta["testament"], let resource = meta["translation"] else {
            throw ScriptureError.invalid("Missing chapter metadata: \(name)")
        }
        let book = rawBook.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        let escaped = NSRegularExpression.escapedPattern(for: book)
        let line = try NSRegularExpression(pattern: "^\(escaped) \(chapter):(\\d+) — (.*) \\^v(\\d+)$")
        let missingLine = try NSRegularExpression(pattern: "^> \\[!missing\\] \(escaped) \(chapter):(\\d+) — (.*) \\^v(\\d+)$")
        let blockID = try NSRegularExpression(pattern: #"\^v\d+"#)
        var verses: [ParsedChapter.Verse] = []
        for raw in rest.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let text = String(raw)
            let range = NSRange(location: 0, length: (text as NSString).length)
            let found = line.firstMatch(in: text, range: range)
            let gap = found == nil ? missingLine.firstMatch(in: text, range: range) : nil
            if let m = found ?? gap {
                let t = text as NSString
                let number = t.substring(with: m.range(at: 1)), anchor = t.substring(with: m.range(at: 3))
                guard number == anchor, let n = Int(number) else {
                    throw ScriptureError.invalid("Anchor mismatch: \(name)")
                }
                verses.append(.init(number: n, text: t.substring(with: m.range(at: 2)), missing: gap != nil))
            } else if blockID.firstMatch(in: text, range: range) != nil {
                throw ScriptureError.invalid("Unrecognized verse format: \(name)")
            }
        }
        let numbers = verses.map(\.number)
        guard let last = numbers.last, numbers.allSatisfy({ $0 >= 1 }), Set(numbers).count == numbers.count, numbers == numbers.sorted() else {
            throw ScriptureError.invalid("Duplicate or out-of-order verses: \(name)")
        }
        let present = Dictionary(uniqueKeysWithValues: verses.map { ($0.number, $0) })
        let all = (1...max(expected, last)).map { n in present[n] ?? .init(number: n, text: missingText, missing: true) }
        return ParsedChapter(resource: resource, book: book, chapter: chapter, bookOrder: order, testament: testament,
                             sha256: sha256(data), original: data, verses: all)
    }
}

/// Length and slices in UTF-16 code units, the offsets anchors use (as JavaScript and NSString do).
extension String {
    var utf16Length: Int { utf16.count }

    func utf16Slice(_ from: Int, _ to: Int? = nil) -> String {
        let units = Array(utf16)
        let start = max(0, from), end = min(to ?? units.count, units.count)
        guard start <= end else { return "" }
        return String(decoding: units[start..<end], as: UTF16.self)
    }
}
