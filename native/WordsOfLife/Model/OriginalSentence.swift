import Foundation

/// The Greek sentence a tapped word is in (the word card's, WordCard.swift; decision 108): the
/// chapter's original words cut where SBLGNT's punctuation ends a sentence (a full stop or a
/// question mark), so 1 Peter 1:14–16, one sentence over three verses, shows whole. The words are
/// the word study's own (STEPBible's), so each keeps its gloss, its study and its links to NASB95's
/// English; the punctuation is MACULA's (linguistics.sqlite3, Syntax.swift), joined by verse and
/// position. A Hebrew sentence is its verse (each ends with sof pasuq), and so is a Greek one when
/// the punctuation isn't here. A sentence begun in the chapter before starts at this chapter's
/// first word.
struct OriginalSentence: Equatable {
    struct Piece: Equatable, Identifiable {
        var word: ReferenceData.Word
        /// The word as printed: the Greek without the punctuation STEPBible's text puts on some
        /// words (SBLGNT's is in `after`); the Hebrew as it's written, maqaf and sof pasuq included.
        var text: String
        /// The punctuation after it ("," "." "·" ";"), "" for none.
        var after: String
        /// The verse's English words linked to it (their places among NasbWords.words), in order;
        /// empty when the English doesn't render it word for word.
        var english: [Int]
        var id: String { word.id }
        var verse: Int { word.verse }
    }

    var pieces: [Piece]
    var hebrew: Bool
    var first: Int { pieces.first?.verse ?? 0 }
    var last: Int { pieces.last?.verse ?? 0 }
    var language: String { hebrew ? "Hebrew" : "Greek" }

    /// "1 Peter 1:14–16", or "Psalm 23:1" for one verse.
    func label(book: String, chapter: Int) -> String {
        let name = book == "Psalms" ? (first == last ? "Psalm" : "Psalms") : book
        return "\(name) \(chapter):\(first)" + (last != first ? "–\(last)" : "")
    }

    /// The piece for an original word, by its verse and position.
    func piece(_ id: String) -> Piece? { pieces.first { $0.id == id } }
}

enum OriginalSentences {
    /// SBLGNT's ends of a sentence: a full stop, or a question mark (the Greek one, U+037E, or ";").
    /// The raised dot (·) is a pause within one, as a colon or semicolon is in English.
    static func ends(_ punctuation: String) -> Bool {
        punctuation.contains(".") || punctuation.contains(";") || punctuation.contains("\u{037E}")
    }

    /// STEPBible's punctuation on a Greek word, and its paragraph mark.
    private static let marks = CharacterSet(charactersIn: ".,;·\u{0387}\u{037E}¶’'\u{2019}“”‘()[]⸀⸁⸂⸃⸄⸅")

    /// A Greek word without what STEPBible's text puts after it ("γέγραπται·" → "γέγραπται").
    static func bare(_ original: String) -> String {
        let trimmed = original.trimmingCharacters(in: marks.union(.whitespaces))
        return trimmed.isEmpty ? original : trimmed
    }

    /// The chapter's words (by verse) as sentences, in order. `punctuation` holds what follows each
    /// word ("verse.position" → ". "); a word it lacks (a reading SBLGNT hasn't, εἰμι closing 1 Peter
    /// 1:16 in STEPBible's text) goes by its own punctuation and stays with the words before it in
    /// its verse, so a sentence never ends just before a word SBLGNT doesn't print. Without
    /// punctuation, or in Hebrew, each verse is a sentence.
    static func split(_ words: [Int: [ReferenceData.Word]], punctuation: [String: String]?) -> [[ReferenceData.Word]] {
        let ordered = words.keys.sorted().flatMap { (words[$0] ?? []).sorted { $0.position < $1.position } }
        guard let first = ordered.first else { return [] }
        guard let punctuation, !first.hebrew else {
            return words.keys.sorted().compactMap { words[$0].flatMap { $0.isEmpty ? nil : $0.sorted { $0.position < $1.position } } }
        }
        var sentences: [[ReferenceData.Word]] = []
        var current: [ReferenceData.Word] = []
        var ending = false
        for word in ordered {
            let known = punctuation[word.id]
            if ending, let last = current.last, last.verse != word.verse || known != nil {
                sentences.append(current)
                current = []
            }
            current.append(word)
            if ends(known ?? trailing(word.original)) { ending = true }
            else if known != nil { ending = false }
        }
        if !current.isEmpty { sentences.append(current) }
        return sentences
    }

    /// The punctuation at the end of STEPBible's word ("γέγραπται·" → "·").
    static func trailing(_ original: String) -> String {
        String(original.reversed().prefix { $0.unicodeScalars.allSatisfy { marks.contains($0) } }.reversed())
    }

    /// The sentence holding an original word (its `id`, "verse.position"), each word with how it's
    /// printed and the English linked to it.
    static func sentence(containing id: String, words: [Int: [ReferenceData.Word]], punctuation: [String: String]?,
                         alignment: ChapterAlignment?) -> OriginalSentence? {
        guard let found = split(words, punctuation: punctuation).first(where: { $0.contains { $0.id == id } }) else { return nil }
        let hebrew = found.first?.hebrew ?? false
        let pieces = found.map { w in
            let after = hebrew ? "" : (punctuation?[w.id] ?? trailing(w.original)).trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "¶", with: "")
            return OriginalSentence.Piece(word: w, text: hebrew ? w.original : bare(w.original), after: after,
                                          english: alignment?.words(verse: w.verse, linkedTo: [w.position]) ?? [])
        }
        return OriginalSentence(pieces: pieces, hebrew: hebrew)
    }
}
