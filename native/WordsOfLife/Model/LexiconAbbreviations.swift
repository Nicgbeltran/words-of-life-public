import Foundation

/// BDB's own list of abbreviations (its 1906 front matter; scripts/bdb_abbreviations.py,
/// server/lexicons.py, decision 110): who "Che", "We" and "Nö" are and what "ZMG" or "cstr." mean,
/// under each entry and when a scholar's or a work's siglum is tapped. Matched as server/language.py
/// `abbreviations_in` does (keep the two in step): longest first, standing alone (no letter, digit or
/// stop before it, no letter after), a single letter never beside a stop ("J. Wellhausen").
extension LanguageTools {
    struct Abbreviation: Hashable, Identifiable {
        var abbr: String
        var meaning: String
        /// A scholar's or a work's siglum, dotted under in the text; the rest are only listed.
        var marked: Bool
        var id: String { abbr }
    }

    final class Abbreviations: @unchecked Sendable {
        let all: [String: Abbreviation]
        let source: String
        private let pattern: NSRegularExpression?

        init(source: String, _ list: [Abbreviation]) {
            self.source = source
            all = Dictionary(list.map { ($0.abbr, $0) }, uniquingKeysWith: { first, _ in first })
            let alternatives = all.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
                .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            pattern = alternatives.isEmpty ? nil
                : try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}_.])(\(alternatives))(?![\\p{L}])")
        }

        /// Each abbreviation standing in the text, in order.
        func matches(in text: String) -> [(range: NSRange, abbreviation: Abbreviation)] {
            guard let pattern else { return [] }
            let ns = text as NSString
            return pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
                let found = ns.substring(with: m.range(at: 1))
                if (found as NSString).length == 1, NSMaxRange(m.range) < ns.length, ns.substring(with: NSRange(location: NSMaxRange(m.range), length: 1)) == "." {
                    return nil // an initial, not the Jehovist
                }
                return all[found].map { (m.range(at: 1), $0) }
            }
        }

        /// The abbreviations a text uses, each once, in the order they first appear.
        func used(in text: String) -> [Abbreviation] {
            var seen = Set<String>(), out: [Abbreviation] = []
            for (_, a) in matches(in: text) where seen.insert(a.abbr).inserted { out.append(a) }
            return out
        }

        static let scheme = "wol-abbr"

        func url(_ a: Abbreviation) -> URL {
            var parts = URLComponents()
            parts.scheme = Self.scheme
            parts.host = "entry"
            parts.queryItems = [URLQueryItem(name: "source", value: source), URLQueryItem(name: "a", value: a.abbr)]
            return parts.url!
        }

        func abbreviation(from url: URL) -> Abbreviation? {
            guard url.scheme == Self.scheme, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  items.first(where: { $0.name == "source" })?.value == source,
                  let abbr = items.first(where: { $0.name == "a" })?.value else { return nil }
            return all[abbr]
        }
    }
}

extension OpenLibrary {
    /// A work's abbreviations (BDB's), read once; nil for a work or a library without them.
    func languageAbbreviations(source: String) -> LanguageTools.Abbreviations? {
        abbreviationsMemo.value(source) { [db] in
            guard let db else { return nil }
            var has = false
            db.query("SELECT 1 FROM sqlite_master WHERE name='language_abbreviations'") { _ in has = true }
            guard has else { return nil }
            var list: [LanguageTools.Abbreviation] = []
            db.query("SELECT abbr,meaning,marked FROM language_abbreviations WHERE source=? ORDER BY ord", [source]) {
                list.append(.init(abbr: $0.text(0), meaning: $0.text(1), marked: $0.int(2) == 1))
            }
            return list.isEmpty ? nil : LanguageTools.Abbreviations(source: source, list)
        }
    }
}

/// Each work's abbreviations once read (none is remembered as none).
final class AbbreviationsMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [String: LanguageTools.Abbreviations?] = [:]

    func value(_ source: String, read: () -> LanguageTools.Abbreviations?) -> LanguageTools.Abbreviations? {
        lock.lock()
        defer { lock.unlock() }
        if let found = known[source] { return found }
        let found = read()
        known[source] = found
        return found
    }
}
