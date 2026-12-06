import Foundation

/// What the word study gathers beside its word (Views/WordStudyViews.swift; docs/redesign.md › The
/// word study): every use as a concordance (each verse's form and the BSB's English for it there),
/// the forms with their parsing, the ring of renderings, the header's part of speech and spread,
/// and Vincent's and Robertson's notes on the word where it was chosen. Nothing is generated: every
/// word shown is the data's, and an English word is underlined in a NASB95 verse only when the
/// verse has the very words the BSB renders it with.
enum WordConcordance {
    // MARK: A verse with the word's English underlined

    /// The verse in three parts, the middle the words the BSB renders the word with, when the NASB95
    /// verse has those words (whole words, any case). NASB95 isn't aligned word by word, so nothing
    /// else is underlined: no guess at which NASB95 words render it.
    static func underline(_ english: String, in verse: String) -> (before: String, words: String, after: String)? {
        let wanted = english.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty, !verse.isEmpty else { return nil }
        let words = wanted.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        // Whole words: no letter (or apostrophe-joined letter) on either side.
        let pattern = "(?<![\\p{L}\\p{N}])" + words.joined(separator: "\\s+") + "(?![\\p{L}\\p{N}])"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = verse as NSString
        guard let match = expression.firstMatch(in: verse, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let end = match.range.location + match.range.length
        return (ns.substring(to: match.range.location), ns.substring(with: match.range), ns.substring(from: end))
    }

    /// The verse split around the NASB95 words linked to the word's place (`nasbWords`, counted as
    /// `NasbWords.words` counts them; first to last), so a verse with the same English twice lights
    /// the right one (W1-88). Nil when none of them is in the verse.
    static func lit(_ verse: String, nasbWords: [Int]) -> (before: String, words: String, after: String)? {
        let ranges = NasbWords.words(in: verse)
        let found = nasbWords.filter { ranges.indices.contains($0) }
        guard let first = found.min(), let last = found.max() else { return nil }
        let ns = verse as NSString
        let start = ranges[first].location, end = ranges[last].location + ranges[last].length
        return (ns.substring(to: start), ns.substring(with: NSRange(location: start, length: end - start)), ns.substring(from: end))
    }

    // MARK: Every use, in an order

    /// The orders Every use can be read in.
    enum Order: String, CaseIterable, Identifiable {
        /// The Bible's order.
        case book
        /// By the BSB's rendering, the most used first (every "foreknew", then every "known").
        case rendering
        /// The verse it was chosen in, then the rest of its book, then the others.
        case here
        var id: String { rawValue }
    }

    /// The verses in an order. `rendered` is each verse's renderings (by place id), `renderings`
    /// the renderings most used first; `here` the verse the word was chosen in.
    static func ordered(_ places: [ReferenceData.Place], by order: Order, rendered: [String: [String]] = [:],
                        renderings: [String] = [], here: ReferenceData.Place? = nil) -> [ReferenceData.Place] {
        switch order {
        case .book:
            return places
        case .rendering:
            let rank = Dictionary(renderings.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
            func key(_ p: ReferenceData.Place) -> Int { rendered[p.id]?.first.flatMap { rank[$0] } ?? Int.max }
            return places.enumerated().sorted { (key($0.element), $0.offset) < (key($1.element), $1.offset) }.map(\.element)
        case .here:
            guard let here else { return places }
            func key(_ p: ReferenceData.Place) -> Int { p.id == here.id ? 0 : p.book == here.book ? 1 : 2 }
            return places.enumerated().sorted { (key($0.element), $0.offset) < (key($1.element), $1.offset) }.map(\.element)
        }
    }

    /// Each verse's forms of the word, in the order they come (place id → spellings, once each).
    static func formsByPlace(_ uses: [ReferenceData.Use]) -> [String: [String]] {
        var found: [String: [String]] = [:]
        for use in uses where !use.original.isEmpty {
            let seen = found[use.placeID] ?? []
            if !seen.contains(use.original) { found[use.placeID] = seen + [use.original] }
        }
        return found
    }

    /// Each verse's renderings in the counted Bible (place id → renderings, the most used first).
    static func renderedByPlace(_ breakdown: Renderings.Breakdown?) -> [String: [String]] {
        var found: [String: [String]] = [:]
        for rendering in breakdown?.renderings ?? [] where !rendering.unrendered {
            for place in rendering.places {
                let seen = found[place.id] ?? []
                if !seen.contains(rendering.label) { found[place.id] = seen + [rendering.label] }
            }
        }
        return found
    }

    /// STEPBible's glosses of a verse's times (`ReferenceData.Place.detail`, "foreknew | known"),
    /// once each, for a concordance row when the BSB's tables aren't on this device.
    static func glosses(_ detail: String) -> [String] {
        var seen = Set<String>()
        return detail.components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: Forms

    /// A form of the word: its grammar, its spelling (the most used one), how often.
    struct Form: Hashable, Identifiable {
        var spelling: String
        var grammar: String
        var count: Int
        /// How many spellings it has (accents, a prefix or a suffix in Hebrew).
        var spellings = 1
        var id: String { grammar }
    }

    /// The word's forms by their grammar, the most used first (ties as first met), each with its
    /// most used spelling.
    static func forms(_ uses: [ReferenceData.Use]) -> [Form] {
        var order: [String] = [], counts: [String: Int] = [:], spellings: [String: [String: Int]] = [:]
        for use in uses {
            if counts[use.grammar] == nil { order.append(use.grammar) }
            counts[use.grammar, default: 0] += 1
            spellings[use.grammar, default: [:]][use.original, default: 0] += 1
        }
        let forms = order.map { grammar -> Form in
            let spelled = spellings[grammar] ?? [:]
            // The most used spelling; between equals, the first in the alphabet, so it's always the same.
            let best = spelled.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key ?? ""
            return Form(spelling: best, grammar: grammar, count: counts[grammar] ?? 0, spellings: spelled.count)
        }
        return forms.enumerated().sorted { ($0.element.count, -$0.offset) > ($1.element.count, -$1.offset) }.map(\.element)
    }

    /// What every form's parsing shares ("verb"), said once above them, and each form's parsing
    /// without it ("aorist active indicative, third person singular").
    static func sharedParsing(_ fulls: [String]) -> (common: String, groups: Set<String>) {
        let parsed = fulls.map { $0.components(separatedBy: ", ") }.filter { !($0.first ?? "").isEmpty }
        guard parsed.count > 1, let first = parsed.first else { return ("", []) }
        let shared = first.filter { g in parsed.allSatisfy { $0.contains(g) } }
        return (shared.joined(separator: ", "), Set(shared))
    }

    /// A parsing without the groups every form shares; the whole when nothing is left.
    static func parsing(_ full: String, without shared: Set<String>) -> String {
        let rest = full.components(separatedBy: ", ").filter { !shared.contains($0) }
        return rest.isEmpty ? full : rest.joined(separator: ", ")
    }

    // MARK: The ring of renderings

    /// An arc of the ring, as fractions of the circle from the top, clockwise.
    struct Arc: Equatable {
        var start: Double
        var end: Double
    }

    /// Each count's arc, in order, a small gap between arcs when there's more than one (never more
    /// than a third of a small arc, so one time in a thousand still shows).
    static func arcs(_ counts: [Int], gap: Double = 0.012) -> [Arc] {
        let total = counts.reduce(0) { $0 + max(0, $1) }
        guard total > 0 else { return counts.map { _ in Arc(start: 0, end: 0) } }
        var at = 0.0
        return counts.map { count in
            let share = Double(max(0, count)) / Double(total)
            let space = counts.count > 1 ? min(gap, share / 3) : 0
            let arc = Arc(start: at + space / 2, end: at + share - space / 2)
            at += share
            return arc
        }
    }

    // MARK: The header

    /// The part of speech STEPBible's lexicon gives a word ("G:V" verb, "G:N-F" noun, feminine,
    /// "H:N-Pr-M" proper noun), or nil when its code isn't one known here (the code itself stays in
    /// the word study's Grammar, codes and counts).
    static func partOfSpeech(_ morph: String) -> String? {
        let parts = morph.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let greek = parts[0].uppercased() == "G"
        let code = parts[1].split(separator: "-").map { String($0).uppercased() }
        guard let head = code.first, let word = Self.words[head] ?? (greek ? Self.greekPronouns[head] : nil) else { return nil }
        guard word == "noun" else { return word }
        if code.dropFirst().contains("PR") { return "proper noun" }
        if code.count > 1, let gender = ["M": "masculine", "F": "feminine", "N": "neuter"][code[1]] { return "noun, \(gender)" }
        return word
    }

    private static let words = [
        "V": "verb", "N": "noun", "A": "adjective", "ADV": "adverb", "CONJ": "conjunction", "PREP": "preposition",
        "PRT": "particle", "PART": "particle", "INJ": "interjection", "INTJ": "interjection", "COND": "conditional particle",
    ]
    private static let greekPronouns = [
        "T": "article", "P": "pronoun", "R": "relative pronoun", "D": "demonstrative pronoun", "I": "interrogative pronoun",
        "X": "indefinite pronoun", "F": "reflexive pronoun", "S": "possessive pronoun", "C": "reciprocal pronoun", "K": "correlative pronoun",
    ]

    /// A verse as the concordance labels it: "Rom 8:29", "1 Pet 1:20", "Ps 23:title".
    static func shortReference(book: String, chapter: Int, verse: Int) -> String {
        var name = PassagePicking.abbreviation(book)
        if let first = name.first, first.isNumber, name.count > 1, !name.dropFirst().hasPrefix(" ") {
            name.insert(" ", at: name.index(after: name.startIndex))
        }
        return "\(name) \(chapter):\(verse == 0 ? "title" : String(verse))"
    }

    /// Where in the Bible the word is: "NT only", "OT only", "OT and NT"; nil when no book is known.
    static func spread(_ books: [String], testaments: [String: String]) -> String? {
        let found = Set(books.compactMap { testaments[$0] })
        if found == ["NT"] { return "NT only" }
        if found == ["OT"] { return "OT only" }
        return found.isEmpty ? nil : "OT and NT"
    }

    // MARK: What the word-study commentaries say on it

    /// A word-study commentary's note on the word where it was chosen (Vincent's, Robertson's).
    struct SourceNote: Hashable, Identifiable {
        var source: String
        var verse: Int
        var last: Int
        /// The note's paragraphs on the word, blank lines between them.
        var text: String
        var id: String { "\(source)-\(verse)-\(last)-\(text.prefix(24))" }
    }

    /// The paragraphs of a word-study commentary's note whose heading has the word: one of `forms`
    /// (its forms in the verse, its dictionary form), compared without accents, Robertson's lost
    /// final iota and the movable ν allowed for (as CommentGreek.find does).
    static func paragraphs(_ text: String, source: String, forms: [String]) -> [String] {
        let wanted = Set(forms.flatMap { CommentGreek.folds($0) }.filter { !$0.isEmpty })
        guard !wanted.isEmpty else { return [] }
        func matches(_ word: String) -> Bool {
            let form = CommentGreek.fold(word)
            return wanted.contains(form) || wanted.contains(form + "ι") || wanted.contains(form + "ν")
        }
        return text.components(separatedBy: "\n\n").filter { paragraph in
            guard let head = CommentGreek.catchword(source, paragraph)?.head else { return false }
            return CommentGreek.pieces(head).contains { $0.greek && matches($0.text) }
        }
    }

    /// Vincent's and Robertson's notes on a verse, the paragraphs on the word only.
    static func wordStudyNotes(_ library: OpenLibrary, book: String, chapter: Int, verse: Int, forms: [String]) -> [SourceNote] {
        var found: [SourceNote] = []
        library.query("""
            SELECT source,verse,last,text FROM comments WHERE source IN ('vincent','robertson') AND book=? AND chapter=?
            AND verse<=? AND last>=? ORDER BY source DESC,verse,last,rowid
            """, [book, chapter, verse, verse]) { r in
            let source = r.text(0)
            let on = paragraphs(r.text(3), source: source, forms: forms)
            if !on.isEmpty { found.append(SourceNote(source: source, verse: r.int(1), last: r.int(2), text: on.joined(separator: "\n\n"))) }
        }
        return found
    }

    /// A source's words with its Greek linked to word studies (CommentGreek) and its Scripture
    /// references linked to the reader ("Acts 26:5; 1 Pet. 1:20").
    static func linked(_ text: String, source: String, lexicon: [String: CommentGreek.Word]?,
                       books: [(name: String, chapters: Int)]) -> AttributedString {
        linkingPassages(CommentGreek.attributed(text, source: source, lexicon: lexicon), books: books)
    }

    /// The references in a text as links to their passages, the rest of it as it was.
    static func linkingPassages(_ text: AttributedString, books: [(name: String, chapters: Int)]) -> AttributedString {
        var out = text
        let plain = String(out.characters)
        var cursor = plain.startIndex
        for piece in References.inText(plain, books: books) {
            guard case .passage(let label, let ref) = piece, !label.isEmpty,
                  let found = plain.range(of: label, range: cursor..<plain.endIndex) else { continue }
            cursor = found.upperBound
            let lower = plain.distance(from: plain.startIndex, to: found.lowerBound)
            let length = plain.distance(from: found.lowerBound, to: found.upperBound)
            let start = out.characters.index(out.startIndex, offsetBy: lower)
            let end = out.characters.index(start, offsetBy: length)
            out[start..<end].link = VaultText.passageURL(ref)
        }
        return out
    }
}

extension ReferenceData.Use {
    /// The verse it's in, as `ReferenceData.Place.id` names it.
    var placeID: String { "\(book) \(chapter):\(verse)" }
}
