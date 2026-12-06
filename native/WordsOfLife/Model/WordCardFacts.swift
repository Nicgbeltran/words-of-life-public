import Foundation

/// What the word card (and the word study's In this verse) says of a word beyond its own entry
/// (lane content-wordcard), each a short line in plain words, from linguistics.sqlite3:
/// - **Who does it** (MACULA's semantic frames): "Who does it: “God” · Whom or what: “world”", each word
///   named by the NASB95 words linked to it (on NASB95's page), else STEPBible's gloss; a pronoun there
///   says who it is; a suffix of the word itself names only who it is.
/// - **What kind of "if"** (CanIL's NT conditionals): "This “if”: the speaker takes it as true · a warning".
/// - **The Septuagint's word** (MACULA Hebrew's equivalent): the Greek, its gloss and its study.
/// - **Who is speaking** (Clear Bible's speaker data, by NASB95's quotation marks): "Jesus speaking",
///   on NASB95's page only, since other Bibles close their quotations elsewhere.
/// Every wording is the builder's (server/syntax.py) or fixed here; nothing is generated.
struct WordCardFacts: Equatable {
    struct Role: Equatable {
        /// "doer", "what" or "to".
        var role: String
        var label: String
        var who: String
    }

    var roles: [Role] = []
    var septuagint: SyntaxData.Septuagint?
    var ifLine: String?
    var speaker: String?

    var isEmpty: Bool { roles.isEmpty && septuagint == nil && ifLine == nil && speaker == nil }

    /// Who does it: “God” · Whom or what: “world”
    var rolesLine: String? {
        roles.isEmpty ? nil : roles.map { "\($0.label): “\($0.who)”" }.joined(separator: " · ")
    }

    /// This “if”: the speaker takes it as true · a warning
    var ifSentence: String? { ifLine.map { "This “if”: \($0)" } }

    /// The form line names who does it ("He, she or it did it."); with the roles shown it doesn't.
    var namesDoer: Bool { !roles.isEmpty }

    static let rolesSource = "MACULA’s reading of the Greek or Hebrew (who does what to whom; Clear Bible, CC BY 4.0), named by the words linked to them here."
    static let ifSource = "Conditionals in the Greek New Testament, Steve Nicolle, Canada Institute of Linguistics (CanIL), CC BY-SA 4.0."
    static let septuagintSource = "MACULA Hebrew’s Greek equivalent for this word (Clear Bible, CC BY 4.0), not Brenton’s text of the Septuagint."
    static let speakerSource = "By \(StudyBible.id)’s quotation marks: MACULA Quotation and Speaker Data (Clear Bible, CC BY 4.0), names from Faith Comes By Hearing."

    /// The facts as the card says them. `name` gives a role's word in English (nil when it has none).
    static func make(_ facts: SyntaxData.CardFacts, verse: Int, position: Int, nasbPage: Bool,
                     name: (SyntaxData.Target) -> String?) -> WordCardFacts {
        var found = WordCardFacts(septuagint: facts.septuagint, ifLine: facts.ifLine)
        for r in facts.roles {
            var refers: [String] = []
            for t in r.refers { if let n = name(t), !refers.contains(n) { refers.append(n) } }
            let own = r.target.verse == verse && r.target.position == position
            let who: String
            if own {
                // A suffix of this very word ("Vindicate me"): only who it is, or nothing.
                who = refers.joined(separator: ", ")
            } else if let n = name(r.target) {
                who = refers.isEmpty || refers == [n] ? n : "\(n) (\(refers.joined(separator: ", ")))"
            } else {
                who = ""
            }
            guard !who.isEmpty, !found.roles.contains(where: { $0.role == r.role && $0.who == who }) else { continue }
            found.roles.append(Role(role: r.role, label: r.label, who: who))
        }
        if nasbPage, let speaker = facts.speaker { found.speaker = speaking(speaker, alternate: facts.alternate) }
        return found
    }

    /// "Jesus speaking", "God speaking (or Ezekiel)", "Quoting Scripture" (server/syntax.py `speaking`).
    static func speaking(_ speaker: String, alternate: String?) -> String {
        if speaker == "Scripture" { return "Quoting Scripture" }
        return "\(speaker) speaking" + (alternate.map { " (or \($0))" } ?? "")
    }

    /// Words left off either end of a role's English ("of David" → "David"; server/syntax.py SMALL_WORDS).
    static let smallWords: Set<String> = ["a", "an", "and", "at", "by", "for", "from", "in", "into", "o", "of", "on", "the", "to", "with"]

    /// A role's English: each word once, small words off either end, brackets off; nil when nothing is left.
    static func trimmed(_ words: [String]) -> String? {
        var seen = Set<String>(), kept: [String] = []
        for w in words {
            let w = w.trimmingCharacters(in: CharacterSet(charactersIn: "[]<>.,;:"))
            if !w.isEmpty, seen.insert(w).inserted { kept.append(w) }
        }
        while let first = kept.first, smallWords.contains(first.lowercased()) { kept.removeFirst() }
        while let last = kept.last, smallWords.contains(last.lowercased()) { kept.removeLast() }
        return kept.isEmpty ? nil : kept.joined(separator: " ")
    }

    /// The first run of neighbouring English words linked to one original word ("your son", not the
    /// "your" of "your only son" a link also gave it).
    static func firstRun(_ indices: [Int]) -> [Int] {
        let sorted = indices.sorted()
        guard var last = sorted.first else { return [] }
        var run = [last]
        for i in sorted.dropFirst() {
            guard i == last + 1 else { break }
            run.append(i)
            last = i
        }
        return run
    }
}
