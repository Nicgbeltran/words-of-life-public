import Foundation

/// The Greek in a commentary's notes (a port of src/commentGreek.ts and src/CommentText.tsx): each
/// word marked as Greek, and linked to its word study when the verses the note is on have that word
/// (in any form) or its dictionary form, or when it is itself a dictionary form in the lexicon or a
/// form found elsewhere in the Greek New Testament. Robertson's Greek has no accents and Vincent's has them all,
/// so words are compared without marks. A word study's headings (Vincent's own line, Robertson's
/// catchword with its Greek) are shown bold.
enum CommentGreek {
    struct Word: Hashable {
        var original: String
        var strong: String
        var lemma: String?
    }
    struct Piece: Equatable {
        var text: String
        var greek = false
    }

    /// Greek letters, with the extended block's letters (not its spacing accents), and Hebrew's letters
    /// (W1-94: Keil & Delitzsch's Hebrew is linked as Greek is); a Hebrew word carries its points and
    /// accents, never its maqaf or sof pasuq.
    private static let letter = "\u{0386}\u{0388}-\u{03FF}\u{1F00}-\u{1FBC}\u{1FC2}-\u{1FCC}\u{1FD0}-\u{1FDB}\u{1FE0}-\u{1FEC}\u{1FF2}-\u{1FFC}\u{05D0}-\u{05EA}"
    private static let word = try! NSRegularExpression(pattern: "[\(letter)][\(letter)\u{0300}-\u{036F}\u{0591}-\u{05BD}\u{05BF}\u{05C1}\u{05C2}\u{05C4}\u{05C5}\u{05C7}]*")
    private static let any = try! NSRegularExpression(pattern: "[\(letter)]")
    private static let catchwordPattern = try! NSRegularExpression(pattern: "^[^()\\n]{1,160}\\([^()\\n]*[\(letter)][^()\\n]*\\)")

    /// Commentaries written as a note on each word or phrase.
    static let wordStudies: Set<String> = ["robertson", "vincent"]
    /// Study notes whose paragraphs open with a bold headword on a line of its own (server/macarthur.py),
    /// shown run into what follows, as the printed study Bible sets them.
    static let headwords: Set<String> = ["macarthur"]

    static func hasGreek(_ text: String) -> Bool {
        any.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }

    /// A Greek letter (as `letter` above).
    static func isLetter(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x0386, 0x0388...0x03FF, 0x1F00...0x1FBC, 0x1FC2...0x1FCC, 0x1FD0...0x1FDB, 0x1FE0...0x1FEC, 0x1FF2...0x1FFC, 0x05D0...0x05EA: true
        default: false
        }
    }

    /// A Greek (or Hebrew) word's letters only, without accents (a Hebrew word's points, its morpheme
    /// slashes and final letters folded too), breathings, capitals, elision marks (δι᾽) or the
    /// punctuation the Greek text carries (κατακρινῶν;), its iota subscript written out (ῳ as ωι, as
    /// Robertson writes Ἡρωιδου, or left out with `iota: ""`) and every sigma alike.
    static func fold(_ word: String, iota: String = "ι") -> String {
        var out = ""
        for s in word.decomposedStringWithCanonicalMapping.unicodeScalars {
            if s.value == 0x0345 { out += iota } else if isLetter(s) { out.unicodeScalars.append(s) }
        }
        // Hebrew's final letters as their usual forms (ך כ, ם מ, ן נ, ף פ, ץ צ).
        return String(out.lowercased().replacingOccurrences(of: "ς", with: "σ").unicodeScalars.map { s -> Character in
            switch s.value {
            case 0x05DA, 0x05DD, 0x05DF, 0x05E3, 0x05E5: Character(Unicode.Scalar(s.value + 1)!)
            default: Character(s)
            }
        })
    }

    /// The spellings a word is found by: its iota subscript written out, and left out (Robertson writes
    /// Ἡρωιδου, but σωζω for σῴζω).
    static func folds(_ word: String) -> [String] {
        let full = fold(word), bare = fold(word, iota: "")
        return bare == full ? [full] : [full, bare]
    }

    /// Text split into its Greek words and the rest.
    static func pieces(_ text: String) -> [Piece] {
        let ns = text as NSString
        var out: [Piece] = [], at = 0
        for m in word.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > at { out.append(Piece(text: ns.substring(with: NSRange(location: at, length: m.range.location - at)))) }
            out.append(Piece(text: ns.substring(with: m.range), greek: true))
            at = m.range.location + m.range.length
        }
        if at < ns.length { out.append(Piece(text: ns.substring(from: at))) }
        return out
    }

    /// The Greek words of verses `from`–`to`, by their folded form, then their dictionary form's.
    static func index(_ chapter: [(verse: Int, words: [Word])], from: Int, to: Int) -> [String: Word] {
        var index: [String: Word] = [:], lemmas: [(String, Word)] = []
        for v in chapter where v.verse >= from && v.verse <= to {
            for w in v.words where !w.strong.isEmpty {
                for form in folds(w.original) where !form.isEmpty && index[form] == nil { index[form] = w }
                if let lemma = w.lemma, !lemma.isEmpty { lemmas += folds(lemma).map { ($0, w) } }
            }
        }
        for (form, w) in lemmas where !form.isEmpty && index[form] == nil { index[form] = w }
        return index
    }

    /// The verses' word a commentary's Greek word is, if any. Robertson's electronic text lost many
    /// words' last iota (οτ for ὅτι, διδωμ for δίδωμι), so a word not found is tried with it, and with
    /// the movable ν the verse's text may add (κατεκρινε, κατέκρινεν).
    static func find(_ index: [String: Word], _ word: String) -> Word? {
        let form = fold(word)
        if let w = index[form] ?? index[form + "ι"] { return w }
        return form.hasSuffix("ε") || form.hasSuffix("ι") ? index[form + "ν"] : nil
    }

    /// Greek words by folded spelling: the lexicon's dictionary forms (Strong's, "ἄρρην, ἄρσην"), then
    /// every form the Greek New Testament has (form, Strong's). A spelling that can be two words
    /// (ἄρα, ἆρα; αὕτη, αὐτή) is left out unless they are meanings of one number (G2424G, G2424H).
    static func lexiconIndex(_ entries: [(strong: String, lemma: String)], forms: [(form: String, strong: String)] = []) -> [String: Word] {
        func collect(_ words: [Word]) -> [String: Word] {
            var found: [String: Word?] = [:]
            for w in words where !w.original.isEmpty && !w.original.contains(" ") {
                for key in folds(w.original) where !key.isEmpty {
                    switch found[key] {
                    case .none: found[key] = w
                    case .some(.some(let seen)) where seen.strong.prefix(5) != w.strong.prefix(5): found[key] = .some(nil)
                    default: break
                    }
                }
            }
            return found.compactMapValues { $0 }
        }
        var lemmaOf: [String: String] = [:]
        let lemmas = collect(entries.flatMap { entry in
            entry.lemma.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.map { lemma in
                if lemmaOf[entry.strong] == nil { lemmaOf[entry.strong] = lemma }
                return Word(original: lemma, strong: entry.strong, lemma: lemma)
            }
        })
        let inText = collect(forms.map { Word(original: $0.form, strong: $0.strong, lemma: lemmaOf[$0.strong]) })
        return lemmas.merging(inText) { first, _ in first }
    }

    /// A word a note cites from outside its verses: a dictionary form (ψυχή, or Robertson's απολλυμ for
    /// ἀπόλλυμι) or a form found elsewhere in the New Testament.
    static func findCited(_ lexicon: [String: Word], _ word: String) -> Word? { find(lexicon, word) }

    /// A paragraph's heading (shown bold) and the rest, for a word-study commentary.
    static func catchword(_ source: String, _ paragraph: String) -> (head: String, rest: String)? {
        if source == "vincent" || headwords.contains(source) {
            guard let cut = paragraph.firstIndex(of: "\n"), cut > paragraph.startIndex else { return nil }
            return (String(paragraph[..<cut]), String(paragraph[cut...]))
        }
        if source == "robertson" {
            let ns = paragraph as NSString
            guard let m = catchwordPattern.firstMatch(in: paragraph, range: NSRange(location: 0, length: ns.length)) else { return nil }
            return (ns.substring(with: m.range), ns.substring(from: m.range.location + m.range.length))
        }
        return nil
    }

    /// `wol-word:G3056?w=λόγος`, which the views open as a word study.
    static func url(_ word: Word, as written: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "wol-word"
        parts.path = word.strong
        parts.queryItems = [URLQueryItem(name: "w", value: word.original.isEmpty ? written : word.original)]
        return parts.url
    }

    static func word(from url: URL) -> (strong: String, name: String)? {
        guard url.scheme == "wol-word", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), !parts.path.isEmpty else { return nil }
        return (parts.path, parts.queryItems?.first { $0.name == "w" }?.value ?? parts.path)
    }

    /// A commentary's text with its word study headings (and study notes' headwords) bold and its Greek linked to the word study
    /// where the verses the note is on (`index`) have the word, or else where `lexicon` has it.
    static func attributed(_ text: String, source: String, index: [String: Word]? = nil, lexicon: [String: Word]? = nil) -> AttributedString {
        func words(_ part: String, bold: Bool) -> AttributedString {
            var out = AttributedString()
            for p in pieces(part) {
                var piece = AttributedString(p.text)
                if bold { piece.inlinePresentationIntent = .stronglyEmphasized }
                if p.greek, let found = index.flatMap({ find($0, p.text) }) ?? lexicon.flatMap({ findCited($0, p.text) }) {
                    piece.link = url(found, as: p.text)
                }
                out += piece
            }
            return out
        }
        let study = wordStudies.contains(source) || headwords.contains(source)
        var out = AttributedString()
        for (n, part) in text.components(separatedBy: "\n\n").enumerated() {
            if n > 0 { out += AttributedString("\n\n") }
            if study, let head = catchword(source, part) {
                out += words(head.head, bold: true)
                out += words(headwords.contains(source) ? " " + head.rest.dropFirst() : head.rest, bold: false)
            } else {
                out += words(part, bold: false)
            }
        }
        return out
    }
}
