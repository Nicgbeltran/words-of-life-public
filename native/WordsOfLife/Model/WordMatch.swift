import Foundation

/// English words selected in the NASB95, set beside the Greek or Hebrew words of their verses
/// (docs/newcomer-walkthrough.md idea 40). NASB95 isn't aligned word by word, so nothing here says
/// which original word is behind an English one: a word is only a *possible* match when one of its
/// English renderings in the data (STEPBible's gloss for this occurrence, the BSB's English for the
/// same word in this verse) shares a word with the selection. Shown as that, never as certain.
enum WordMatch {
    /// One original word that may stand behind some of the selected words.
    struct Match: Hashable {
        /// The word's place (ReferenceData.Word.id, "verse.position").
        var id: String
        /// The selected words its renderings share, as they were selected.
        var english: [String]
        /// Where the shared rendering comes from: "STEPBible “condemnation”", "BSB “condemnation”".
        var via: [String]
    }

    struct Found: Equatable {
        var matches: [Match] = []
        /// Selected words (not the small ones) no rendering here shares.
        var unmatched: [String] = []
        var words: [String] = []
    }

    /// Words too common to tell anything by (most have no word of their own in Greek or Hebrew).
    static let small: Set<String> = ["the", "a", "an", "of", "and", "to", "is", "are", "was", "were", "be", "been", "am",
                                     "it", "its", "that", "this", "as", "at", "by", "or"]

    /// The words of a text, lower case, letters only ("Christ’s" → "christ").
    static func tokens(_ text: String) -> [String] {
        var found: [String] = [], current = ""
        for ch in text.lowercased() {
            if ch.isLetter { current.append(ch) } else if ch == "’" || ch == "'" {
                continue
            } else if !current.isEmpty {
                found.append(current)
                current = ""
            }
        }
        if !current.isEmpty { found.append(current) }
        return found
    }

    /// A crude stem, enough to meet "loved", "loves", "loving" and "love" at "lov".
    static func stem(_ word: String) -> String {
        var w = word.lowercased()
        if w.hasSuffix("’s") || w.hasSuffix("'s") { w = String(w.dropLast(2)) }
        for suffix in ["ing", "ed", "es", "s", "ly"] where w.count - suffix.count >= 3 && w.hasSuffix(suffix) {
            w = String(w.dropLast(suffix.count))
            break
        }
        if w.count > 3, w.hasSuffix("e") { w = String(w.dropLast()) }
        return w
    }

    /// Whether two words are the same word in another form: the same stem, or one stem starting
    /// the other where the shorter is at least five letters ("condemn", "condemnation").
    static func same(_ a: String, _ b: String) -> Bool {
        let x = stem(a), y = stem(b)
        if x == y { return true }
        let (short, long) = x.count <= y.count ? (x, y) : (y, x)
        return short.count >= 5 && long.hasPrefix(short)
    }

    /// The original words of the verses whose renderings share a word with `selected`.
    /// `bsb` gives the BSB's English for each Strong's number in each verse.
    static func match(selected: String, words: [ReferenceData.Word], bsb: [Int: [String: [String]]]) -> Found {
        let chosen = tokens(selected).filter { !small.contains($0) }
        var found = Found(words: chosen)
        guard !chosen.isEmpty else { return found }
        var used = Set<String>()
        for w in words {
            var english: [String] = [], via: [String] = []
            let gloss = tokens(w.gloss).filter { !small.contains($0) }
            let shared = chosen.filter { c in gloss.contains { same($0, c) } }
            if !shared.isEmpty {
                english += shared
                via.append("STEPBible “\(w.gloss)”")
            }
            let key = String(w.strong.prefix(5))
            for rendering in bsb[w.verse]?[key] ?? [] {
                let theirs = tokens(rendering).filter { !small.contains($0) }
                let more = chosen.filter { c in theirs.contains { same($0, c) } }
                guard !more.isEmpty else { continue }
                english += more.filter { !english.contains($0) }
                if !via.contains("BSB “\(rendering)”") { via.append("BSB “\(rendering)”") }
            }
            if !english.isEmpty {
                found.matches.append(Match(id: w.id, english: english, via: via))
                used.formUnion(english)
            }
        }
        found.unmatched = chosen.filter { !used.contains($0) }
        return found
    }

    /// A word study's word where it stands in the given verses (idea 39: its form, gloss and
    /// grammar in the passage being read), by Strong's number without its meaning letter.
    static func occurrences(of strong: String, in verses: [(verse: Int, words: [ReferenceData.Word])]) -> [ReferenceData.Word] {
        let key = strong.prefix(5)
        return verses.flatMap(\.words).filter { $0.strong.prefix(5) == key }
    }

    /// The BSB's English for each Strong's number (its first five characters) in each verse.
    static func bsbIndex(_ verses: [(verse: Int, words: [OpenLibrary.AlignedWord])]) -> [Int: [String: [String]]] {
        var index: [Int: [String: [String]]] = [:]
        for v in verses {
            for w in v.words where !w.english.isEmpty && !w.strong.isEmpty {
                let key = String(w.strong.prefix(5))
                let english = w.english.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                if !(index[v.verse]?[key]?.contains(english) ?? false) { index[v.verse, default: [:]][key, default: []].append(english) }
            }
        }
        return index
    }
}
