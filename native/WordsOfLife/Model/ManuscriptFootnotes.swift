import Foundation

// The one footnote owner of the wave (lane w1-writing, docs/lanes/w1-writing.md): a manuscript's
// words carry numbered markers `[^3]`, and each footnote `{key, words, source}` is kept in the same
// revision as the words. Words put in (a clipping, a verse, a commentary quote, a note, an item of a
// sermon preparation's Gathered) go in at the cursor with their marker; the markers are renumbered in
// reading order on every Add and on export, never while typing. Pure: no store, no views.

/// Words to put into a manuscript with their footnote. `words` is a copy of the selection's, the
/// clipping's or the note's, never generated.
struct ManuscriptInsert: Equatable {
    enum Style: Equatable {
        /// “words”[^n] in the line.
        case quote
        /// A `>` block quote of its own, the marker at its end (long or several lines).
        case block
        /// His own words as they are (a note's), the marker at their end.
        case plain
    }
    var words: String
    var footnote: ManuscriptFootnote
    var style: Style = .quote

    init(words: String, footnote: ManuscriptFootnote, style: Style? = nil) {
        let clean = words.trimmingCharacters(in: .whitespacesAndNewlines)
        self.words = clean
        self.footnote = footnote
        self.footnote.words = clean
        self.style = style ?? (footnote.noteUID != nil ? .plain : (clean.contains("\n") || clean.count > 280 ? .block : .quote))
    }
}

/// A heading of a manuscript's outline: its level (1–3), its words and where its line starts (in
/// characters from the start of the text).
struct ManuscriptHeading: Equatable, Identifiable {
    var level: Int
    var title: String
    var offset: Int
    var id: Int { offset }
}

extension ManuscriptFootnote {
    /// The parts of the source line: who, the work (italic in exports) and where.
    var sourceParts: (author: String, work: String, place: String) {
        if noteUID != nil {
            let named = (noteTitle ?? "").trimmingCharacters(in: .whitespaces)
            let place = (notePlace ?? "").trimmingCharacters(in: .whitespaces)
            if !named.isEmpty { return ("", "", "Your note “\(named)”" + (place.isEmpty ? "" : ", " + place)) }
            return ("", "", place.isEmpty ? "Your note" : "Your note on " + place)
        }
        guard let s = source else { return ("", "", "Source unavailable") }
        if s.kind == "anchor", let a = s.anchor, a.isScripture {
            // A Bible's words, named by their own Bible (NASB95, or the Bible shown).
            let bible = a.resource == AppModel.studyBible ? AppModel.studyBible : (s.title.isEmpty ? a.resource : s.title)
            return ("", "", a.reference + " (" + bible + ")")
        }
        return (s.author, s.title, s.place)
    }

    /// The footnote's words as plain text: "Writer, Made-up Dictionary, An Entry".
    var sourceText: String {
        let p = sourceParts
        return [p.author, p.work, p.place].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// As Markdown, the work in italics.
    var sourceMarkdown: String {
        let p = sourceParts
        return [p.author, p.work.isEmpty ? "" : "*" + p.work + "*", p.place].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

enum ManuscriptFootnotes {
    /// `[^key]`: 1–40 letters, digits, - or _.
    static let marker = try! NSRegularExpression(pattern: #"\[\^([A-Za-z0-9_-]{1,40})\]"#)
    static let heading = try! NSRegularExpression(pattern: #"(?m)^(#{1,3})[ \t]+(\S.*?)[ \t#]*$"#)

    static func validKey(_ key: String) -> Bool {
        (1...40).contains(key.count) && key.unicodeScalars.allSatisfy {
            ($0 >= "a" && $0 <= "z") || ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") || $0 == "-" || $0 == "_"
        }
    }

    /// Every marker in the text, in reading order, with its range (UTF-16, as NSString's).
    static func markers(in body: String) -> [(key: String, range: NSRange)] {
        let ns = body as NSString
        return marker.matches(in: body, range: NSRange(location: 0, length: ns.length)).map { (ns.substring(with: $0.range(at: 1)), $0.range) }
    }

    /// The footnotes the text holds a marker for, in the order their first markers come.
    static func live(_ footnotes: [ManuscriptFootnote], in body: String) -> [ManuscriptFootnote] {
        var byKey: [String: ManuscriptFootnote] = [:]
        for f in footnotes where byKey[f.key] == nil { byKey[f.key] = f }
        var out: [ManuscriptFootnote] = [], seen = Set<String>()
        for m in markers(in: body) where seen.insert(m.key).inserted {
            if let f = byKey[m.key] { out.append(f) }
        }
        return out
    }

    /// The footnotes numbered 1, 2, 3… in reading order, the markers changed to match. A marker with
    /// no footnote stays as typed, and its number is skipped, so it never comes to mean a footnote.
    static func renumbered(body: String, footnotes: [ManuscriptFootnote]) -> (body: String, footnotes: [ManuscriptFootnote]) {
        let n = renumberedWithKeys(body: body, footnotes: footnotes)
        return (n.body, n.footnotes)
    }

    /// The same, with each old key's new number (an Add finds its own marker by it).
    static func renumberedWithKeys(body: String, footnotes: [ManuscriptFootnote]) -> (body: String, footnotes: [ManuscriptFootnote], keys: [String: String]) {
        let kept = live(footnotes, in: body)
        let known = Set(kept.map(\.key))
        let strays = Set(markers(in: body).map(\.key).filter { !known.contains($0) })
        var map: [String: String] = [:], next = 1
        for f in kept {
            while strays.contains(String(next)) { next += 1 }
            map[f.key] = String(next); next += 1
        }
        let ns = NSMutableString(string: body)
        for m in markers(in: body).reversed() {
            guard let key = map[m.key] else { continue }
            ns.replaceCharacters(in: m.range, with: "[^" + key + "]")
        }
        let renamed = kept.map { f -> ManuscriptFootnote in var g = f; g.key = map[f.key] ?? f.key; return g }
        return (ns as String, renamed, map)
    }

    /// Puts words in at `range` (characters from the start; nil: at the end), with their footnote,
    /// and renumbers. Returns the text, its footnotes and the cursor just after the new marker.
    static func insert(_ insert: ManuscriptInsert, into body: String, footnotes: [ManuscriptFootnote], at range: Range<Int>? = nil)
        -> (body: String, footnotes: [ManuscriptFootnote], cursor: Int) {
        let count = body.count
        let lower = min(max(0, range?.lowerBound ?? count), count)
        let upper = min(max(lower, range?.upperBound ?? count), count)
        let start = body.index(body.startIndex, offsetBy: lower), end = body.index(body.startIndex, offsetBy: upper)
        let before = String(body[..<start]), after = String(body[end...])
        // A key no marker or footnote uses yet, renamed to its number below.
        var key = "new", n = 0
        let used = Set(markers(in: body).map(\.key)).union(footnotes.map(\.key))
        while used.contains(key) { n += 1; key = "new\(n)" }
        let mark = "[^" + key + "]"
        var piece: String
        switch insert.style {
        case .quote:
            piece = "“" + insert.words + "”" + mark
            if let last = before.last, !last.isWhitespace { piece = " " + piece }
            if let first = after.first, !first.isWhitespace, !".,;:!?)".contains(first) { piece += " " }
        case .plain:
            piece = insert.words + mark
            if let last = before.last, !last.isWhitespace { piece = " " + piece }
            if let first = after.first, !first.isWhitespace { piece += " " }
        case .block:
            let quoted = insert.words.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n") + mark
            let lead = before.isEmpty ? "" : (before.hasSuffix("\n\n") ? "" : (before.hasSuffix("\n") ? "\n" : "\n\n"))
            let tail = after.isEmpty ? "\n" : (after.hasPrefix("\n\n") ? "" : (after.hasPrefix("\n") ? "\n" : "\n\n"))
            piece = lead + quoted + tail
        }
        var note = insert.footnote
        note.key = key
        let joined = before + piece + after
        let numbered = renumberedWithKeys(body: joined, footnotes: footnotes.filter { $0.key != key } + [note])
        // The new marker: its temporary key's number (the same clipping added twice has two).
        let newKey = numbered.keys[key]
        let ns = numbered.body as NSString
        let skip = (before as NSString).length
        var cursor = numbered.body.count
        for m in markers(in: numbered.body) where m.range.location >= skip && m.key == newKey {
            let end = m.range.location + m.range.length
            cursor = (ns.substring(to: end)).count
            break
        }
        return (numbered.body, numbered.footnotes, cursor)
    }

    /// The headings, in order: `#`, `##` and `###` lines.
    static func outline(_ body: String) -> [ManuscriptHeading] {
        let ns = body as NSString
        return heading.matches(in: body, range: NSRange(location: 0, length: ns.length)).map { m in
            ManuscriptHeading(level: m.range(at: 1).length, title: ns.substring(with: m.range(at: 2)),
                              offset: ns.substring(to: m.range.location).count)
        }
    }

    /// A note's words to put in: the Markdown he wrote, without its own trailing blank lines.
    static func noteWords(_ body: String) -> String { body.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The text with its footnotes as Markdown: `[^1]` markers and their definitions at the end.
    static func markdown(body: String, footnotes: [ManuscriptFootnote]) -> String {
        let n = renumbered(body: body, footnotes: footnotes)
        var text = n.body.trimmingCharacters(in: .newlines)
        if !n.footnotes.isEmpty {
            text += "\n\n" + n.footnotes.map { "[^\($0.key)]: " + $0.sourceMarkdown }.joined(separator: "\n")
        }
        return text
    }
}
