import Foundation

/// Searching the Greek and Hebrew themselves, as Logos's morph search and Bible Word Study's "every
/// use" do (docs/lanes/original-search.md). A query names a word, its parsing, the books, or several
/// together, every condition holding at once:
///
///     G25 / G0025 / H2617 / H2617A      a Strong's number (a plain one takes in all its meanings)
///     ἀγαπάω / חסד                      Greek or Hebrew letters, accents and vowel points aside: the
///                                        dictionary form, else a form found in the text
///     agapao / chesed / lemma:agapao     STEPBible's transliteration (a looser spelling is tried too)
///     V-AAM / HVqp / morph:N-GSF         a parsing code (Robinson's Greek, the OSHB's Hebrew)
///     aorist imperative / qal perfect    a parsing in words (aor, impv, ptc… too; plurals are fine)
///     in John / in Rom-Gal / in NT       a book, a range, OT, NT, the Gospels, Paul, the Prophets…
///     agapao or phileo                   either word
///
/// Reading a query is pure (`parse`) and server/original_search.py reads it word for word the same
/// way: tests/original-search-cases.json holds made-up queries both must make the same of (the
/// parsed form, the error message, and whether a search field offers the search). The search itself
/// is OriginalSearchEngine.swift, off the main actor.
enum OriginalSearch {
    /// The Try examples under the search field (OriginalSearchHelp). Each finds uses in the word data
    /// (checked 2026-10-29 for W1-30: "G25 aorist imperative in John" found none and was replaced);
    /// OriginalSearchTests holds that each reads as a search.
    static let examples = [placeholder, "ἀγαπάω", "chesed in Psalms", "aorist imperative in NT",
                           "perfect passive participle in Paul", "qal perfect 3ms in Genesis", "agapao or phileo"]
    /// What the empty search field shows (OriginalSearchView): the first Try example, so it is a
    /// search that finds something too (the old one, "G25 aorist imperative in John", found none).
    static let placeholder = "G25 aorist in John"

    /// A language's conditions: field → the values allowed (sorted). Greek fields: pos, tense, second
    /// (Y for a second aorist), voice, mood, person, case, number, gender, suffix. Hebrew: kind (a
    /// prefix of the part's kind, "N" or "Np"), stem ("H:q" Hebrew qal, "A:q" Aramaic peal), form,
    /// person, gender, number, state, dialect (H or A), prefix (a whole code's start, "R/Ncmsc").
    typealias Fields = [String: [String]]

    struct Problem: Error, Equatable, LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    /// A word searched for: by Strong's number, by its letters (folded), or by its transliteration.
    struct Word: Hashable {
        var strong: String?
        var lemma: String?
        /// The lemma's script: "G" or "H".
        var language: String?
        var translit: String?
        /// The book its spelling also names ("amos"), for a hint when no word is spelled so.
        var book: String?
        /// As typed, for messages.
        var typed: String

        var languages: Set<String> {
            if let strong { return [String(strong.prefix(1))] }
            if lemma != nil, let language { return [language] }
            return ["G", "H"]
        }
    }

    /// A query read: its words, the languages a hit can be in and each one's conditions, the books.
    struct Query: Hashable {
        var text: String
        var words: [Word]
        var languages: [String]
        var greek: Fields?
        var hebrew: Fields?
        var books: [String]?
        /// The books as typed ("Rom-Gal"), for messages.
        var scope: String?
        /// A parsing was given; `codes`: one of them as a code; `parsings`: how many.
        var parsing: Bool
        var codes: Bool
        var parsings: Int

        /// The form tests/original-search-cases.json compares (server/original_search.py `canonical`).
        func canonical() -> [String: Any] {
            var out: [String: Any] = [
                "words": words.map { w -> [String: Any] in
                    var d: [String: Any] = [:]
                    if let s = w.strong { d["strong"] = s }
                    if let l = w.lemma { d["lemma"] = l; d["language"] = w.language ?? "" }
                    if let t = w.translit { d["translit"] = t }
                    if let b = w.book { d["book"] = b }
                    return d
                },
                "languages": languages,
            ]
            if let greek { out["greek"] = greek.mapValues { $0.sorted() } }
            if let hebrew { out["hebrew"] = hebrew.mapValues { $0.sorted() } }
            if let books { out["books"] = books }
            return out
        }
    }

    // MARK: The books

    /// The 66 books in the words table's order (server/wordstudy.py BOOKS).
    static let books = ["Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua", "Judges", "Ruth", "1 Samuel",
                        "2 Samuel", "1 Kings", "2 Kings", "1 Chronicles", "2 Chronicles", "Ezra", "Nehemiah", "Esther", "Job",
                        "Psalms", "Proverbs", "Ecclesiastes", "Song of Solomon", "Isaiah", "Jeremiah", "Lamentations", "Ezekiel",
                        "Daniel", "Hosea", "Joel", "Amos", "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk", "Zephaniah",
                        "Haggai", "Zechariah", "Malachi", "Matthew", "Mark", "Luke", "John", "Acts", "Romans", "1 Corinthians",
                        "2 Corinthians", "Galatians", "Ephesians", "Philippians", "Colossians", "1 Thessalonians",
                        "2 Thessalonians", "1 Timothy", "2 Timothy", "Titus", "Philemon", "Hebrews", "James", "1 Peter", "2 Peter",
                        "1 John", "2 John", "3 John", "Jude", "Revelation"]
    static let oldTestament = Set(books.prefix(39))
    static let newTestament = Set(books.dropFirst(39))
    static let bookIndex = Dictionary(uniqueKeysWithValues: books.enumerated().map { ($0.element, $0.offset) })
    private static let bookList = books.map { (name: $0, chapters: 1) }

    /// Short names under the bars of a chart (four letters at most).
    static let shortNames: [String: String] = Dictionary(uniqueKeysWithValues: zip(books, [
        "Gen", "Ex", "Lev", "Num", "Dt", "Josh", "Judg", "Ruth", "1Sa", "2Sa", "1Ki", "2Ki", "1Ch", "2Ch", "Ezra", "Neh", "Est",
        "Job", "Ps", "Prov", "Eccl", "Song", "Isa", "Jer", "Lam", "Ezek", "Dan", "Hos", "Joel", "Amos", "Obad", "Jon", "Mic",
        "Nah", "Hab", "Zeph", "Hag", "Zech", "Mal", "Mt", "Mk", "Lk", "Jn", "Acts", "Rom", "1Co", "2Co", "Gal", "Eph", "Phil",
        "Col", "1Th", "2Th", "1Ti", "2Ti", "Tit", "Phm", "Heb", "Jas", "1Pe", "2Pe", "1Jn", "2Jn", "3Jn", "Jude", "Rev",
    ]))

    // MARK: The messages, word for word as server/original_search.py gives them

    static let emptyMessage = "Type a Strong’s number (G25), a word (ἀγαπάω, agapao) or a parsing (aorist imperative)."
    static func unknownWord(_ w: String, meant: String? = nil) -> String {
        "I don’t know the parsing word “\(w)”." + (meant.map { " Did you mean “\($0)”?" } ?? "")
    }
    static func unknownCode(_ w: String) -> String { "I don’t know the parsing code “\(w)”." }
    static func unknownScope(_ w: String) -> String { "I don’t know the book or group “\(w)”." }
    static func needsScope(_ w: String) -> String { "“\(w)” needs a book or group after it, such as “in John” or “in NT”." }
    static func needsMore(_ head: String, _ example: String) -> String { "“\(head)” needs something after it, such as “\(head)\(example)”." }
    static func backwards(_ typed: String, _ first: String, _ last: String) -> String {
        "The range “\(typed)” runs backwards: \(first) comes after \(last)."
    }
    static func both(_ a: String, _ b: String) -> String { "A word can’t be both “\(a)” and “\(b)”." }
    static func languagesApart(_ greek: String, _ hebrew: String) -> String { "“\(greek)” is Greek and “\(hebrew)” is Hebrew: no word is both." }
    static func noneInScope(_ term: String, _ language: String, _ scope: String) -> String {
        "“\(term)” is \(language), and there’s no \(language) in “\(scope)”."
    }
    static func oneWord(_ a: String, _ b: String) -> String { "Search one word at a time, or put “or” between them: “\(a) or \(b)”." }
    static let orMessage = "Put “or” between two words, such as “G25 or G5368”."
    static func inBook(_ book: String) -> String { "To search in a book, put “in” before it: “in \(book)”." }
    static let languageNames = ["G": "Greek", "H": "Hebrew"]

    // MARK: The vocabulary of parsing words

    typealias Term = (greek: Fields?, hebrew: Fields?)

    static let vocabulary: [String: Term] = {
        var v: [String: Term] = [:]
        func add(_ names: String, _ greek: Fields? = nil, _ hebrew: Fields? = nil) {
            for name in names.split(separator: "|") { v[String(name)] = (greek, hebrew) }
        }
        let pronouns = ["P", "R", "C", "D", "K", "I", "X", "Q", "F", "S"]
        add("verb", ["pos": ["V"]], ["kind": ["V"]])
        add("noun", ["pos": ["N"]], ["kind": ["N"]])
        add("proper noun|proper name|name", ["pos": ["N"], "suffix": ["P", "L", "T", "PG", "LG", "PRI"]], ["kind": ["Np"]])
        add("adjective|adj", ["pos": ["A"]], ["kind": ["A"]])
        add("article|art", ["pos": ["T"]], ["kind": ["Td"]])
        add("pronoun|pron", ["pos": pronouns], ["kind": ["P"]])
        add("personal pronoun", ["pos": ["P"]], ["kind": ["Pp"]])
        add("relative pronoun|relative", ["pos": ["R"]], ["kind": ["Pr", "Tr"]])
        add("demonstrative pronoun|demonstrative", ["pos": ["D"]], ["kind": ["Pd", "Tm"]])
        add("interrogative pronoun|interrogative", ["pos": ["I"]], ["kind": ["Pi", "Ti"]])
        add("reflexive pronoun|reflexive", ["pos": ["F"]])
        add("possessive pronoun|possessive", ["pos": ["S"]])
        add("preposition|prep", ["pos": ["PREP"]], ["kind": ["R"]])
        add("conjunction|conj", ["pos": ["CONJ"]], ["kind": ["C", "c"]])
        add("adverb|adv", ["pos": ["ADV"]], ["kind": ["D"]])
        add("particle", ["pos": ["PRT"]], ["kind": ["T"]])
        add("interjection", ["pos": ["INJ"]], ["kind": ["Tj"]])
        add("negative", ["suffix": ["N"]], ["kind": ["Tn"]])
        add("conditional", ["pos": ["COND"]])
        add("suffix|pronominal suffix", nil, ["kind": ["Sp"]])
        add("object marker|direct object marker", nil, ["kind": ["To"]])
        add("present|pres", ["tense": ["P"]])
        add("imperfect|impf", ["tense": ["I"]], ["form": ["i", "u", "w"]])
        add("future|fut", ["tense": ["F"]])
        add("aorist|aor", ["tense": ["A"]])
        add("second aorist|2aor", ["tense": ["A"], "second": ["Y"]])
        add("perfect|perf", ["tense": ["R"]], ["form": ["p", "q"]])
        add("pluperfect|plupf", ["tense": ["L"]])
        add("active|act", ["voice": ["A", "Q"]])
        add("middle|mid", ["voice": ["D", "E", "M", "N"]])
        add("passive|pass", ["voice": ["E", "N", "O", "P"]])
        add("middle or passive", ["voice": ["E", "N"]])
        add("deponent", ["voice": ["D", "N", "O"]])
        add("middle deponent", ["voice": ["D"]])
        add("passive deponent", ["voice": ["O"]])
        add("indicative|ind", ["mood": ["I"]])
        add("subjunctive|subj", ["mood": ["S"]])
        add("optative|opt", ["mood": ["O"]])
        add("imperative|impv|imper|imptv", ["mood": ["M"]], ["form": ["v"]])
        add("infinitive|inf", ["mood": ["N"]], ["form": ["a", "c"]])
        add("participle|ptc|ptcp|part", ["mood": ["P", "R"]], ["form": ["r", "s"]])
        add("active participle", ["voice": ["A", "Q"], "mood": ["P", "R"]], ["form": ["r"]])
        add("passive participle", ["voice": ["E", "N", "O", "P"], "mood": ["P", "R"]], ["form": ["s"]])
        add("nominative|nom", ["case": ["N"]])
        add("genitive|gen", ["case": ["G"]])
        add("dative|dat", ["case": ["D"]])
        add("accusative|acc", ["case": ["A"]])
        add("vocative|voc", ["case": ["V"]])
        add("singular|sg|sing", ["number": ["S"]], ["number": ["s"]])
        add("plural|pl|plur", ["number": ["P"]], ["number": ["p"]])
        add("dual", nil, ["number": ["d"]])
        add("masculine|masc", ["gender": ["M"]], ["gender": ["m"]])
        add("feminine|fem", ["gender": ["F"]], ["gender": ["f"]])
        add("neuter|neut", ["gender": ["N"]])
        add("common", nil, ["gender": ["b"]])
        add("first person|first|1st|1st person", ["person": ["1"]], ["person": ["1"]])
        add("second person|second|2nd|2nd person", ["person": ["2"]], ["person": ["2"]])
        add("third person|third|3rd|3rd person", ["person": ["3"]], ["person": ["3"]])
        add("qatal", nil, ["form": ["p"]])
        add("weqatal|consecutive perfect|sequential perfect", nil, ["form": ["q"]])
        add("yiqtol", nil, ["form": ["i"]])
        add("wayyiqtol|consecutive imperfect|sequential imperfect|preterite", nil, ["form": ["w"]])
        add("conjunctive imperfect", nil, ["form": ["u"]])
        add("cohortative|coh", nil, ["form": ["h"]])
        add("jussive|juss", nil, ["form": ["j"]])
        add("infinitive absolute|inf abs", nil, ["form": ["a"]])
        add("infinitive construct|inf cstr|inf constr", nil, ["form": ["c"]])
        add("absolute|abs", nil, ["state": ["a"]])
        add("construct|cstr", nil, ["state": ["c"]])
        add("determined|emphatic", nil, ["state": ["d"]])
        add("qal active participle", nil, ["stem": ["H:q"], "form": ["r"]])
        add("qal passive participle", nil, ["stem": ["H:q"], "form": ["s"]])
        // The stems by name, from Morphology's tables (a name in both, such as hophal, takes both).
        var stems: [String: [String]] = [:]
        for (letter, name) in Morphology.hebrewStems { stems[name, default: []].append("H:\(letter)") }
        for (letter, name) in Morphology.aramaicStems { stems[name, default: []].append("A:\(letter)") }
        for (name, values) in stems { v[name] = (nil, ["stem": values.sorted()]) }
        for (alias, name) in [("nifal", "niphal"), ("hifil", "hiphil"), ("hofal", "hophal"), ("hitpael", "hithpael")] { v[alias] = v[name] }
        return v
    }()

    static let abbreviations: Set<String> = [
        "adj", "art", "pron", "prep", "conj", "adv", "pres", "impf", "fut", "aor", "2aor", "perf", "plupf", "act", "mid", "pass", "ind",
        "subj", "opt", "impv", "imper", "imptv", "inf", "ptc", "ptcp", "part", "nom", "gen", "dat", "acc", "voc", "sg", "sing", "pl",
        "plur", "masc", "fem", "neut", "coh", "juss", "abs", "cstr", "1st", "2nd", "3rd",
    ]
    /// The words a misspelling is compared with: whole words of six letters or more, and of the stems
    /// only the seven most used, since dozens of real words lie a letter from a rare stem's name.
    static let spelled: [String] = {
        let main: Set<String> = ["qal", "niphal", "piel", "pual", "hiphil", "hophal", "hithpael"]
        let rare = Set(Morphology.hebrewStems.values).union(Morphology.aramaicStems.values).subtracting(main)
        return vocabulary.keys.filter { !$0.contains(" ") && $0.count >= 6 && !abbreviations.contains($0) && !rare.contains($0) }.sorted()
    }()
    static let filler: Set<String> = ["every", "all", "of", "the", "a", "an", "use", "uses", "form", "forms", "and", "with", "word", "words"]
    private static let longest = vocabulary.keys.map { $0.split(separator: " ").count }.max() ?? 1

    // MARK: Groups of books

    static let bookGroups: [String: [String]] = {
        func group(_ name: String) -> [String] { NoteFilter.groups.first { $0.name == name }?.books ?? [] }
        var g: [String: [String]] = [:]
        func add(_ names: String, _ books: [String]) { for name in names.split(separator: "|") { g[String(name)] = books } }
        add("nt|new testament", Array(books.dropFirst(39)))
        add("ot|old testament", Array(books.prefix(39)))
        add("gospels|gospel|four gospels", group("Gospels"))
        add("synoptics|synoptic gospels|synoptic", ["Matthew", "Mark", "Luke"])
        add("paul|pauline|pauline epistles|pauline letters|paul's letters|paul's epistles|letters of paul|epistles of paul",
            group("Pauline Epistles"))
        add("general epistles|general letters|catholic epistles", group("General Epistles"))
        add("epistles|letters", group("Pauline Epistles") + group("General Epistles"))
        add("pentateuch|torah|law|books of moses|moses", group("Pentateuch"))
        add("historical books|history|histories", group("Historical Books"))
        add("wisdom|poetry|wisdom and poetry|wisdom & poetry|poetic books|wisdom literature", group("Wisdom & Poetry"))
        add("major prophets", group("Major Prophets"))
        add("minor prophets|the twelve|twelve", group("Minor Prophets"))
        add("prophets", group("Major Prophets") + group("Minor Prophets"))
        return g
    }()
    /// Groups searched without "in" before them: none is also a word's spelling ("Torah" and "Moses"
    /// are words, searched as words; "in Torah" is the Pentateuch).
    static let bareGroups: Set<String> = ["nt", "ot", "new testament", "old testament", "gospels", "synoptics", "synoptic gospels",
                                          "pentateuch", "pauline epistles", "general epistles", "major prophets", "minor prophets",
                                          "historical books", "prophets"]

    // MARK: Reading words

    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }
    private static let strongPattern = regex("^([HG])0*(\\d{1,4})([A-Z]?)$")
    private static let greekCodePattern = regex("^[A-Z0-9]+(?:-[A-Z0-9]+)+$")
    private static let hebrewPrefixed = regex("^[HA][A-Z][A-Za-z0-9/]*$")
    private static let hebrewBare = regex("^[VNAPSRTCD][a-z0-9][A-Za-z0-9/]*$")
    private static let shorthandPattern = regex("^([123])([mfc]?)([sp])$")
    private static let latin = regex("^[A-Za-z\\u00C0-\\u024F][A-Za-z\\u00C0-\\u024F.'\\u02BC\\u02BD-]*$")
    private static let rangePattern = regex("\\s*(?:-|\\bto\\b|\\bthrough\\b|\\bthru\\b)\\s*")

    /// The match's groups ("" for one that took nothing), or nil.
    private static func captures(_ pattern: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = pattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    private static func matches(_ pattern: NSRegularExpression, _ s: String) -> Bool { captures(pattern, s) != nil }

    /// A Strong's number as the words table spells it (G0025, H2617A), or nil.
    static func strong(_ text: String) -> String? {
        guard let m = captures(strongPattern, text.trimmingCharacters(in: .whitespaces).uppercased()), let n = Int(m[2]) else { return nil }
        return m[1] + String(format: "%04d", n) + m[3]
    }

    /// "G" for Greek letters, "H" for Hebrew, or nil.
    static func script(_ text: String) -> String? {
        for s in text.unicodeScalars {
            let o = s.value
            if (0x0370...0x03FF).contains(o) || (0x1F00...0x1FFF).contains(o) { return "G" }
            if (0x0590...0x05FF).contains(o) || (0xFB1D...0xFB4F).contains(o) { return "H" }
        }
        return nil
    }

    private static let finals: [Character: Character] = ["ς": "σ", "ך": "כ", "ם": "מ", "ן": "נ", "ף": "פ", "ץ": "צ"]

    /// A word without accents, breathings, vowel points or punctuation, in lower case, with final
    /// letters as the others (ἀγαπάω → αγαπαω, חֶ֫סֶד → חסד, agapaō → agapao, che.sed → chesed).
    static func fold(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for s in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch s.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter: kept.append(s)
            default: break
            }
        }
        return String(String(kept).lowercased().map { finals[$0] ?? $0 })
    }

    private static let looseSteps = [("kh", "h"), ("ch", "h"), ("ph", "f"), ("tz", "ts"), ("q", "k"), ("w", "v"), ("v", "b"), ("y", "i")]

    /// A transliteration as loosely as two spellings of one word differ (hesed, chesed, khesed).
    static func loose(_ text: String) -> String {
        var t = fold(text)
        for (a, b) in looseSteps { t = t.replacingOccurrences(of: a, with: b) }
        var out = ""
        for c in t where c != out.last { out.append(c) }
        return out
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for (i, ca) in a.enumerated() {
            var previous = row[0]
            row[0] = i + 1
            for (j, cb) in b.enumerated() {
                let next = min(row[j + 1] + 1, row[j] + 1, previous + (ca == cb ? 0 : 1))
                previous = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }

    /// The parsing word a misspelling most likely meant, or nil.
    static func suggestion(_ word: String) -> String? {
        let w = word.lowercased()
        guard w.count >= 5, w.allSatisfy(\.isLetter) else { return nil }
        let most = w.count <= 7 ? 1 : 2
        var best: (d: Int, shared: Int, name: String)?
        for name in spelled {
            let d = distance(w, name)
            guard d <= most else { continue }
            let shared = zip(w, name).prefix { $0 == $1 }.count
            // A slip after the first letters (naphal, to fall, isn't niphal).
            guard shared >= 3 else { continue }
            if let b = best, (b.d, -b.shared, b.name) <= (d, -shared, name) { continue }
            best = (d, shared, name)
        }
        return best?.name
    }

    static func tokenize(_ text: String) -> [String] {
        let t = text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
        var out: [String] = []
        for raw in t.split(whereSeparator: \.isWhitespace) {
            var piece = String(raw).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            var trailing: [String] = []
            while let last = piece.last, ",.;!?".contains(last) {
                if last == "," { trailing.append(",") }
                piece.removeLast()
            }
            if !piece.isEmpty { out.append(piece) }
            out += trailing
        }
        return out
    }

    // MARK: Parsing codes

    /// A code's features: single values by field, and the lists (a Greek code's suffixes, a Hebrew
    /// verb's stems).
    struct Features: Equatable {
        var values: [String: String] = [:]
        var suffix: [String] = []
        var stem: [String] = []
    }

    static let greekHeads: Set<String> = ["V", "N", "A", "T", "P", "R", "C", "D", "K", "I", "X", "Q", "F", "S", "ADV", "CONJ", "COND",
                                          "PRT", "PREP", "INJ", "ARAM", "HEB"]
    static let greekWordHeads: Set<String> = ["ADV", "CONJ", "COND", "PRT", "PREP", "INJ", "ARAM", "HEB"]
    private static let greekIndeclinable: Set<String> = ["PRI", "NUI", "LI", "OI"]
    private static let greekSuffixes: Set<String> = ["C", "S", "N", "I", "T", "P", "L", "PG", "LG", "ATT", "ARAM", "HEB", "K", "ABB", "LI"]
    private static let greekVerb = regex("^(2?)([PIFARL])([AMPEDONQX]?)([ISOMNPR]?)$")
    private static let greekPerson = regex("^([123])([SP])$")
    private static let greekCase = regex("^([NGDAV])([SP])([MFN])$")
    private static let greekCases = regex("^([123]?)([SP]?)([NGDAV])([SP]?)([MFN]?)$")

    /// One Robinson code's features, or nil when `strict` and it isn't one.
    static func greekPart(_ code: String, strict: Bool) -> Features? {
        let parts = code.components(separatedBy: "-")
        let head = parts[0]
        guard greekHeads.contains(head) else { return nil }
        var f = Features(values: ["pos": head])
        var rest = Array(parts.dropFirst())
        if head == "V", let first = rest.first {
            if let m = captures(greekVerb, first) {
                f.values["tense"] = m[2]
                f.values["second"] = m[1].isEmpty ? "N" : "Y"
                if !m[3].isEmpty { f.values["voice"] = m[3] }
                if !m[4].isEmpty { f.values["mood"] = m[4] }
                rest.removeFirst()
                if let next = rest.first, matches(greekPerson, next) {
                    let c = Array(next)
                    f.values["person"] = String(c[0])
                    f.values["number"] = String(c[1])
                    rest.removeFirst()
                } else if let next = rest.first, matches(greekCase, next) {
                    let c = Array(next)
                    f.values["case"] = String(c[0])
                    f.values["number"] = String(c[1])
                    f.values["gender"] = String(c[2])
                    rest.removeFirst()
                }
            } else if strict {
                return nil
            }
        } else if let first = rest.first, greekIndeclinable.contains(first) {
            f.suffix.append(first)
            rest.removeFirst()
        } else if !greekWordHeads.contains(head), let first = rest.first, let m = captures(greekCases, first) {
            if !m[1].isEmpty { f.values["person"] = m[1] }
            f.values["case"] = m[3]
            if !m[4].isEmpty { f.values["number"] = m[4] }
            if !m[5].isEmpty { f.values["gender"] = m[5] }
            rest.removeFirst()
        }
        for s in rest {
            if !greekSuffixes.contains(s) && strict { return nil }
            f.suffix.append(s)
        }
        return f
    }

    /// Each part of a Greek word's code (a crasis has two: "CONJ + G1565=D-NSM").
    static func greekFeatures(_ code: String) -> [Features] {
        code.components(separatedBy: " + ")
            .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^G\\d+[A-Z]?=", with: "", options: .regularExpression) }
            .filter { !$0.isEmpty }
            .compactMap { greekPart($0, strict: false) }
    }

    private static let hebrewKinds: [Character: Set<Character>] = [
        "N": Set("cgtp"), "A": Set("acgo"), "P": Set("dfipr"), "S": Set("dhnp"), "T": Set("acdeijmnor"),
    ]

    /// Person, gender, number, state ("3ms", "fsa", "1cp"); false when `strict` and something's left.
    private static func hebrewRest(_ rest: ArraySlice<Character>, _ f: inout Features, strict: Bool) -> Bool {
        var i = rest.startIndex
        if i < rest.endIndex, "123".contains(rest[i]) { f.values["person"] = String(rest[i]); i += 1 }
        if i < rest.endIndex, "mfbc".contains(rest[i]) { f.values["gender"] = "bc".contains(rest[i]) ? "b" : String(rest[i]); i += 1 }
        if i < rest.endIndex, "spd".contains(rest[i]) { f.values["number"] = String(rest[i]); i += 1 }
        if i < rest.endIndex, "acd".contains(rest[i]) { f.values["state"] = String(rest[i]); i += 1 }
        return i == rest.endIndex || !strict
    }

    /// One part of an OSHB code ("Vqp3ms", "Ncmsc", "Sp3ms") as features, or nil when `strict` and it
    /// isn't one. `dialects`: the languages it may be, "H", "A" or both.
    static func hebrewSegment(_ segment: String, dialects: String, strict: Bool) -> Features? {
        let c = Array(segment)
        guard let kind = c.first else { return nil }
        if kind == "V" {
            guard c.count >= 2 else { return strict ? nil : Features(values: ["kind": "V"]) }
            let stems = dialects.compactMap { d -> String? in
                let table = d == "H" ? Morphology.hebrewStems : Morphology.aramaicStems
                return table[c[1]] != nil ? "\(d):\(c[1])" : nil
            }
            if stems.isEmpty && strict { return nil }
            var f = Features(values: ["kind": "V"], stem: stems)
            if c.count > 2 {
                guard Morphology.verbForms[c[2]] != nil else { return strict ? nil : f }
                f.values["form"] = String(c[2])
                if !hebrewRest(c[3...], &f, strict: strict) { return nil }
            }
            return f
        }
        if let subs = hebrewKinds[kind] {
            guard c.count >= 2, subs.contains(c[1]) else { return strict ? nil : Features(values: ["kind": String(kind)]) }
            var code = String([kind, c[1]])
            var rest = c[2...]
            if kind == "N", c[1] == "p", let first = rest.first, "mflt".contains(first) {
                code.append(first)
                rest = rest.dropFirst()
            }
            var f = Features(values: ["kind": code])
            if kind == "T" { return rest.isEmpty || !strict ? f : nil }
            if !hebrewRest(rest, &f, strict: strict) { return nil }
            return f
        }
        if kind == "R" {
            if c.count == 2, c[1] == "d" { return Features(values: ["kind": "Rd"]) }
            return c.count == 1 || !strict ? Features(values: ["kind": "R"]) : nil
        }
        if "CcD".contains(kind) {
            return c.count == 1 || !strict ? Features(values: ["kind": String(kind)]) : nil
        }
        return nil
    }

    /// A Hebrew or Aramaic word's code: its language letter and its parts' features.
    static func hebrewFeatures(_ code: String) -> (dialect: String, segments: [Features]) {
        guard let first = code.first, "HA".contains(first) else { return (String(code.prefix(1)), []) }
        let segments = code.dropFirst().split(separator: "/").map(String.init)
        return (String(first), segments.compactMap { hebrewSegment($0, dialects: String(first), strict: false) })
    }

    /// A parsing code typed in a query as each language's conditions, or nil when it isn't one.
    static func codeTerm(_ token: String) -> Term? {
        if matches(greekCodePattern, token) || greekWordHeads.contains(token) {
            guard let f = greekPart(token, strict: true) else { return nil }
            var fields: Fields = [:]
            for key in ["pos", "tense", "voice", "mood", "person", "case", "number", "gender"] {
                if let value = f.values[key] { fields[key] = [value] }
            }
            if f.values["second"] == "Y" { fields["second"] = ["Y"] }
            if !f.suffix.isEmpty { fields["suffix"] = Array(Set(f.suffix)).sorted() }
            return (fields, nil)
        }
        let prefixed = matches(hebrewPrefixed, token)
        guard prefixed || matches(hebrewBare, token) else { return nil }
        let dialects = prefixed ? String(token.prefix(1)) : "HA"
        let body = prefixed ? String(token.dropFirst()) : token
        let segments = body.split(separator: "/").map(String.init)
        guard !segments.isEmpty else { return nil }
        var fields: Fields
        if segments.count > 1 {
            guard segments.allSatisfy({ hebrewSegment($0, dialects: dialects, strict: true) != nil }) else { return nil }
            fields = ["prefix": [body]]
        } else {
            guard let f = hebrewSegment(segments[0], dialects: dialects, strict: true), let kind = f.values["kind"] else { return nil }
            fields = ["kind": [kind]]
            if !f.stem.isEmpty { fields["stem"] = f.stem.sorted() }
            for key in ["form", "person", "gender", "number", "state"] {
                if let value = f.values[key] { fields[key] = [value] }
            }
        }
        if prefixed { fields["dialect"] = [dialects] }
        return (nil, fields)
    }

    /// "3ms", "1cp", "2s": person, gender and number.
    static func shorthandTerm(_ token: String) -> Term? {
        guard let m = captures(shorthandPattern, token.lowercased()) else { return nil }
        var greek: Fields? = ["person": [m[1]], "number": [m[3].uppercased()]]
        var hebrew: Fields = ["person": [m[1]], "number": [m[3]]]
        if !m[2].isEmpty {
            hebrew["gender"] = [m[2] == "c" ? "b" : m[2]]
            if m[2] == "c" { greek = nil } else { greek?["gender"] = [m[2].uppercased()] }
        }
        return (greek, hebrew)
    }

    /// The longest parsing word or phrase at tokens[i]: how many tokens, and its conditions.
    private static func vocabularyAt(_ tokens: [String], _ i: Int) -> (count: Int, term: Term)? {
        for n in stride(from: min(longest, tokens.count - i), through: 1, by: -1) {
            let words = tokens[i..<i + n].map { $0.lowercased().replacingOccurrences(of: "'", with: "") }
            if words.contains(",") { continue }
            let last = words[words.count - 1]
            let ends = [last, last.hasSuffix("s") ? String(last.dropLast()) : nil, last.hasSuffix("es") ? String(last.dropLast(2)) : nil]
            for end in ends.compactMap({ $0 }) where !end.isEmpty {
                let key = (words.dropLast() + [end]).joined(separator: " ")
                if let term = vocabulary[key] { return (n, term) }
            }
        }
        return nil
    }

    // MARK: Where

    /// The longest book, range or group at tokens[i]: how many tokens, its books and as typed.
    private static func scopeItem(_ tokens: [String], _ i: Int) throws -> (count: Int, books: [String], typed: String)? {
        for n in stride(from: min(5, tokens.count - i), through: 1, by: -1) {
            let span = Array(tokens[i..<i + n])
            if span.contains(",") { continue }
            let typed = span.joined(separator: " ")
            if let found = try scopeBooks(typed) { return (n, found, typed) }
        }
        return nil
    }

    private static func bareGroup(_ tokens: [String], _ i: Int) -> Int {
        for n in stride(from: min(3, tokens.count - i), through: 1, by: -1) {
            var key = tokens[i..<i + n].joined(separator: " ").lowercased()
            if key.hasPrefix("the ") { key = String(key.dropFirst(4)) }
            if bareGroups.contains(key) { return n }
        }
        return 0
    }

    private static func scopeBooks(_ typed: String) throws -> [String]? {
        let text = typed.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        var key = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if key.hasPrefix("the ") { key = String(key.dropFirst(4)) }
        if let group = bookGroups[key] { return group }
        let ns = key as NSString
        let separators = rangePattern.matches(in: key, range: NSRange(location: 0, length: ns.length))
        if separators.count == 1, let s = separators.first {
            let first = ns.substring(to: s.range.location), last = ns.substring(from: s.range.location + s.range.length)
            guard !first.isEmpty, !last.isEmpty else { return book(key).map { [$0] } }
            guard let a = book(first), let b = book(last), let i = bookIndex[a], let j = bookIndex[b] else { return nil }
            if j < i { throw Problem(message: backwards(typed, a, b)) }
            return Array(books[i...j])
        }
        return book(key).map { [$0] }
    }

    static func book(_ text: String) -> String? {
        References.findBook(References.normalize(text), in: bookList)?.name
    }

    // MARK: Reading a query

    private typealias Item = (text: String, greek: Fields?, hebrew: Fields?, code: Bool)

    /// A query read, or a Problem saying in words what's wrong. Pure: no data is read.
    static func parse(_ text: String) throws -> Query {
        var tokens = tokenize(text)
        var words: [Word] = [], items: [Item] = []
        var chosenBooks: [String]?, scopeLabel: String?
        var pendingOr = false
        var i = 0

        func addWord(_ word: Word) throws {
            if let first = words.first, !pendingOr { throw Problem(message: oneWord(first.typed, word.typed)) }
            pendingOr = false
            words.append(word)
        }

        func addScope(_ start: Int, _ labelWord: String) throws -> Int {
            var j = start
            var found: [String] = [], labels: [String] = []
            while true {
                guard j < tokens.count, let item = try scopeItem(tokens, j) else {
                    if labels.isEmpty {
                        if j >= tokens.count || tokens[j] == "," { throw Problem(message: needsScope(labelWord)) }
                        throw Problem(message: unknownScope(tokens[j]))
                    }
                    break
                }
                found += item.books.filter { !found.contains($0) }
                labels.append(item.typed)
                j += item.count
                if j < tokens.count, tokens[j] == "," || ["and", "&", "+"].contains(tokens[j].lowercased()) {
                    let separator = tokens[j]
                    if j + 1 < tokens.count, try scopeItem(tokens, j + 1) != nil {
                        labels.append(separator)
                        j += 1
                        continue
                    }
                    if separator == "," {
                        throw Problem(message: j + 1 < tokens.count ? unknownScope(tokens[j + 1]) : needsScope(labelWord))
                    }
                }
                break
            }
            chosenBooks = Set((chosenBooks ?? []) + found).sorted { bookIndex[$0, default: 99] < bookIndex[$1, default: 99] }
            let label = labels.joined(separator: " ").replacingOccurrences(of: " , ", with: ", ")
            scopeLabel = scopeLabel.map { $0 + ", " + label } ?? label
            return j
        }

        while i < tokens.count {
            let t = tokens[i]
            let low = t.lowercased()
            if t == "," { i += 1; continue }
            if low == "in" || ["scope:", "book:", "books:"].contains(low) {
                i = try addScope(i + 1, t)
                continue
            }
            if low.hasPrefix("scope:") || low.hasPrefix("book:") || low.hasPrefix("books:") {
                let colon = t.firstIndex(of: ":")!
                tokens[i] = String(t[t.index(after: colon)...])
                i = try addScope(i, String(t[..<colon]) + ":")
                continue
            }
            if low == "or" {
                if words.isEmpty || pendingOr { throw Problem(message: orMessage) }
                pendingOr = true
                i += 1
                continue
            }
            if low.hasPrefix("lemma:") || low.hasPrefix("morph:") {
                let colon = t.firstIndex(of: ":")!
                let head = t[..<colon].lowercased() + ":"
                let rest = String(t[t.index(after: colon)...])
                if rest.isEmpty { throw Problem(message: needsMore(head, head == "lemma:" ? "agapao" : "V-AAM")) }
                if head == "lemma:" {
                    if let s = script(rest) {
                        try addWord(Word(lemma: fold(rest), language: s, typed: rest))
                    } else {
                        try addWord(Word(translit: fold(rest), typed: rest))
                    }
                } else {
                    guard let term = codeTerm(rest) ?? shorthandTerm(rest) ?? vocabulary[rest.lowercased()] else {
                        throw Problem(message: unknownCode(rest))
                    }
                    items.append((rest, term.greek, term.hebrew, true))
                }
                i += 1
                continue
            }
            if let s = strong(t) {
                try addWord(Word(strong: s, typed: t))
                i += 1
                continue
            }
            if let language = script(t) {
                try addWord(Word(lemma: fold(t), language: language, typed: t))
                i += 1
                continue
            }
            if matches(greekCodePattern, t) {
                guard let term = codeTerm(t) else { throw Problem(message: unknownCode(t)) }
                items.append((t, term.greek, term.hebrew, true))
                i += 1
                continue
            }
            if let found = vocabularyAt(tokens, i) {
                items.append((tokens[i..<i + found.count].joined(separator: " "), found.term.greek, found.term.hebrew, false))
                i += found.count
                continue
            }
            if greekWordHeads.contains(t) || matches(hebrewPrefixed, t) {
                guard let term = codeTerm(t) else { throw Problem(message: unknownCode(t)) }
                items.append((t, term.greek, term.hebrew, true))
                i += 1
                continue
            }
            if matches(hebrewBare, t), let term = codeTerm(t) {
                items.append((t, term.greek, term.hebrew, true))
                i += 1
                continue
            }
            if let term = shorthandTerm(t) {
                items.append((t, term.greek, term.hebrew, true))
                i += 1
                continue
            }
            if filler.contains(low) { i += 1; continue }
            if bareGroup(tokens, i) > 0 {
                i = try addScope(i, "in")
                continue
            }
            if matches(latin, t) {
                if !pendingOr, let meant = suggestion(t) { throw Problem(message: unknownWord(t, meant: meant)) }
                let named = book(t)
                if let first = words.first, !pendingOr {
                    if let named { throw Problem(message: inBook(named)) }
                    throw Problem(message: oneWord(first.typed, t))
                }
                try addWord(Word(translit: fold(t), book: named, typed: t))
                i += 1
                continue
            }
            throw Problem(message: unknownWord(t))
        }
        if pendingOr { throw Problem(message: orMessage) }
        if words.isEmpty && items.isEmpty { throw Problem(message: emptyMessage) }
        return try combine(text, words, items, chosenBooks, scopeLabel)
    }

    private enum State {
        case ok(Fields)
        case not(String)
        case both(String, String)
    }

    /// Two values of a field together: the values both allow (for kinds and prefixes, the narrower of
    /// any two where one starts the other: "N" and "Np" make "Np").
    static func merge(_ field: String, _ a: [String], _ b: [String]) -> [String] {
        if field == "kind" || field == "prefix" {
            var out = Set<String>()
            for x in a { for y in b where x.hasPrefix(y) || y.hasPrefix(x) { out.insert(x.hasPrefix(y) ? x : y) } }
            return out.sorted()
        }
        return Set(a).intersection(b).sorted()
    }

    private static func combine(_ text: String, _ words: [Word], _ items: [Item], _ chosenBooks: [String]?,
                                _ scopeLabel: String?) throws -> Query {
        var states: [String: State] = [:]
        for language in ["G", "H"] {
            var fields: Fields = [:], setBy: [String: String] = [:]
            var failed: State?
            if let first = words.first, !words.contains(where: { $0.languages.contains(language) }) { failed = .not(first.typed) }
            itemLoop: for item in items {
                if failed != nil { break }
                guard let f = language == "G" ? item.greek : item.hebrew else {
                    failed = .not(item.text)
                    break
                }
                for key in f.keys.sorted() {
                    if let had = fields[key] {
                        let merged = merge(key, had, f[key]!)
                        if merged.isEmpty {
                            failed = .both(setBy[key] ?? "", item.text)
                            break itemLoop
                        }
                        fields[key] = merged
                    } else {
                        fields[key] = f[key]!.sorted()
                    }
                    setBy[key] = item.text
                }
            }
            states[language] = failed ?? .ok(fields)
        }
        var ok = ["G", "H"].filter { if case .ok = states[$0]! { return true } else { return false } }
        if ok.isEmpty {
            if case .both(let a, let b) = states["G"]! { throw Problem(message: both(a, b)) }
            if case .both(let a, let b) = states["H"]! { throw Problem(message: both(a, b)) }
            if case .not(let g) = states["G"]!, case .not(let h) = states["H"]! { throw Problem(message: languagesApart(h, g)) }
        }
        if let chosenBooks {
            let allowed: Set<String> = chosenBooks.allSatisfy(oldTestament.contains) ? ["H"]
                : chosenBooks.allSatisfy(newTestament.contains) ? ["G"] : ["G", "H"]
            let remaining = ok.filter(allowed.contains)
            if remaining.isEmpty, let language = ok.first {
                switch states[language == "G" ? "H" : "G"]! {
                case .both(let a, let b): throw Problem(message: both(a, b))
                case .not(let term): throw Problem(message: noneInScope(term, languageNames[language]!, scopeLabel ?? ""))
                case .ok: break
                }
            }
            ok = remaining
        }
        func fields(_ language: String) -> Fields? {
            guard ok.contains(language), case .ok(let f) = states[language]! else { return nil }
            return f
        }
        return Query(text: text, words: words, languages: ok, greek: fields("G"), hebrew: fields("H"), books: chosenBooks,
                     scope: chosenBooks == nil ? nil : scopeLabel, parsing: !items.isEmpty, codes: items.contains { $0.code },
                     parsings: items.count)
    }

    /// Whether a search field's words read as a Greek and Hebrew search, so it can offer one: a
    /// Strong's number, Greek or Hebrew letters, lemma:, a parsing code, a parsing alone ("aorist
    /// imperative"), or a word with two parsing words ("agapao aorist imperative"; not "perfect love").
    static func looksOriginal(_ text: String) -> Bool {
        guard let q = try? parse(text) else { return false }
        if q.codes || q.words.contains(where: { $0.strong != nil || $0.lemma != nil }) || text.lowercased().contains("lemma:") { return true }
        return q.parsing && (q.words.isEmpty || q.parsings >= 2)
    }

    // MARK: Matching a word's code

    static func greekMatches(_ fields: Fields, _ code: String) -> Bool {
        greekFeatures(code).contains { f in
            fields.allSatisfy { key, values in
                key == "suffix" ? f.suffix.contains(where: values.contains) : f.values[key].map(values.contains) ?? false
            }
        }
    }

    static func hebrewMatches(_ fields: Fields, _ code: String) -> Bool {
        let (dialect, segments) = hebrewFeatures(code)
        if let allowed = fields["dialect"], !allowed.contains(dialect) { return false }
        if let prefixes = fields["prefix"], !prefixes.contains(where: { code.dropFirst().hasPrefix($0) }) { return false }
        let keys = fields.keys.filter { $0 != "dialect" && $0 != "prefix" }
        if keys.isEmpty { return true }
        return segments.contains { seg in
            keys.allSatisfy { key in
                let values = fields[key]!
                switch key {
                case "kind": return values.contains { (seg.values["kind"] ?? "").hasPrefix($0) }
                case "stem": return seg.stem.contains(where: values.contains)
                default: return seg.values[key].map(values.contains) ?? false
                }
            }
        }
    }

    /// Whether a word's code (in its language, "G" or "H") is one the query's parsing allows.
    static func codeMatches(_ query: Query, language: String, code: String) -> Bool {
        if language == "G" { return query.languages.contains("G") && greekMatches(query.greek ?? [:], code) }
        return query.languages.contains("H") && hebrewMatches(query.hebrew ?? [:], code)
    }
}
