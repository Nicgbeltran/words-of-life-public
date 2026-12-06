import SwiftUI

/// The Treasury of Scripture Knowledge, Enhanced (Timothy S. Morton, BibleAnalyzer.com; server/tske.py,
/// decision 110): each verse's cross-references under the words of the verse they explain ("we know",
/// "the called"), a line a group as the book sets them, its notes (dates, a word's Hebrew, a table) and,
/// since Morton's edition, the verses whose own entries point here ("Reciprocal"), each with the words
/// it points from. Free and open: shared only in an open format, with its notice.
enum TSK {
    static let attribution = "The Treasury of Scripture Knowledge, Enhanced © 2010–2014 Timothy S. Morton (BibleAnalyzer.com), free and open"

    enum Kind: String { case phrase, reciprocal, note, overview, intro }

    /// A reference as the TSK prints it: its label ("Rom 8:35-39", "5:3-4", "20") and its passage.
    struct Ref: Hashable {
        var label: String
        var book: String
        var chapter: Int
        var verse: Int
        var endChapter: Int
        var endVerse: Int
        var passage: PassageRef {
            PassageRef(book: book, chapter: chapter, verse: verse,
                       endChapter: endChapter > chapter ? endChapter : nil,
                       endVerse: endChapter > chapter || endVerse > verse ? endVerse : nil)
        }
    }

    enum Span: Hashable {
        case words(String, style: String)
        case ref(Ref)
        case strong(String)
    }

    struct Group: Hashable, Identifiable {
        var kind: Kind
        var heading: String
        var lines: [[Span]]
        var id: String { "\(kind.rawValue)|\(heading)|\(lines.count)" }
        var refs: [Ref] { lines.flatMap { $0.compactMap { if case .ref(let r) = $0 { r } else { nil } } } }
    }

    static func groups(_ body: Data) -> [Group]? {
        guard let json = Sermons.inflate(body), let rows = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return nil }
        return rows.map { g in
            Group(kind: Kind(rawValue: g["k"] as? String ?? "") ?? .note, heading: g["h"] as? String ?? "",
                  lines: (g["lines"] as? [[[String: Any]]] ?? []).map { $0.compactMap(span) })
        }
    }

    private static func span(_ d: [String: Any]) -> Span? {
        if let r = d["r"] as? [Any], r.count == 5, let book = r[0] as? String,
           let c = r[1] as? Int, let v = r[2] as? Int, let ec = r[3] as? Int, let ev = r[4] as? Int {
            return .ref(Ref(label: d["l"] as? String ?? "", book: book, chapter: c, verse: v, endChapter: ec, endVerse: ev))
        }
        if let s = d["s"] as? String { return .strong(s) }
        if let t = d["t"] as? String { return .words(t, style: d["y"] as? String ?? "") }
        return nil
    }

    /// A reference's label in the app's own short names, kept as short as the TSK prints it: after
    /// another reference on its line, the TSK's "5:3-4" or "20" stand; otherwise "Rom 8:35–39".
    static func label(_ ref: Ref) -> String {
        let printed = ref.label.trimmingCharacters(in: .whitespaces)
        if let first = printed.first, first.isNumber, !printed.contains(where: \.isLetter) {
            return printed.replacingOccurrences(of: "-", with: "–")
        }
        if ref.endChapter > ref.chapter {
            return "\(PassagePicking.abbreviation(ref.book)) \(ref.chapter):\(ref.verse)–\(ref.endChapter):\(ref.endVerse)"
        }
        return StudyColumn.short(ref.book, ref.chapter, ref.verse, ref.endVerse)
    }

    /// A reciprocal line's words after its reference ("all these things are against me", or the
    /// TSK's italic "General" when the verse points here as a whole).
    static func pointsFrom(_ line: [Span]) -> (ref: Ref?, words: String, general: Bool) {
        var ref: Ref?, words = "", general = false
        for span in line {
            switch span {
            case .ref(let r): if ref == nil { ref = r }
            case .words(let t, let style):
                words += t
                if style.contains("i") && t.trimmingCharacters(in: .whitespaces) == "General" { general = true }
            case .strong(let s): words += s
            }
        }
        words = words.trimmingCharacters(in: .whitespaces)
        if words.hasPrefix("-") { words = String(words.dropFirst()).trimmingCharacters(in: .whitespaces) }
        return (ref, words, general)
    }
}

/// A TSK line's spans as text: references as passage links in the app's short names, Strong's
/// numbers as links to their word study, the book's italics and bold as emphasis.
enum TSKText {
    static func line(_ line: [TSK.Span]) -> AttributedString {
        var out = AttributedString()
        for span in line {
            switch span {
            case .ref(let r):
                var a = AttributedString(TSK.label(r))
                a.link = VaultText.passageURL(r.passage)
                out += a
            case .strong(let s):
                var a = AttributedString(s)
                if let url = URL(string: "wol-word:\(s)?w=\(s)") { a.link = url }
                out += a
            case .words(let t, let style):
                var a = AttributedString(t)
                var intent: InlinePresentationIntent = []
                if style.contains("b") { intent.insert(.stronglyEmphasized) }
                if style.contains("i") { intent.insert(.emphasized) }
                if !intent.isEmpty { a.inlinePresentationIntent = intent }
                out += a
            }
        }
        return out
    }

    /// A group's words in bold, then its lines run on, a semicolon between them.
    static func paragraph(_ group: TSK.Group) -> AttributedString {
        var out = AttributedString()
        if !group.heading.isEmpty {
            var head = AttributedString(group.heading)
            head.inlinePresentationIntent = .stronglyEmphasized
            head.foregroundColor = Theme.ink
            out += head + AttributedString("  ")
        }
        for (n, l) in group.lines.enumerated() {
            if n > 0 { out += separator }
            out += line(l)
        }
        return out
    }

    private static var separator: AttributedString {
        var s = AttributedString("; ")
        s.foregroundColor = Theme.muted
        return s
    }

    /// "Gen 42:36 all these things are against me; Exod 1:12 But the more; …", or "Ps 20:4 the
    /// verse as a whole" for the TSK's italic General.
    static func pointing(_ lines: [[TSK.Span]], more: Bool) -> AttributedString {
        var out = AttributedString()
        for (n, l) in lines.enumerated() {
            if n > 0 { out += separator }
            let found = TSK.pointsFrom(l)
            guard let ref = found.ref else { out += line(l); continue }
            var label = AttributedString(StudyColumn.short(ref.book, ref.chapter, ref.verse, ref.endChapter == ref.chapter ? ref.endVerse : ref.verse))
            label.link = VaultText.passageURL(ref.passage)
            out += label
            var words = AttributedString(" " + (found.general ? "the verse as a whole" : found.words))
            words.foregroundColor = Theme.muted
            words.inlinePresentationIntent = .emphasized
            out += words
        }
        if more {
            var dots = AttributedString(" …")
            dots.foregroundColor = Theme.muted
            out += dots
        }
        return out
    }
}
