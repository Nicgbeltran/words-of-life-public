import Foundation

/// The language tools in the open library (server/language.py): the unabridged Brown–Driver–Briggs
/// (Hebrew and Aramaic), the full Liddell–Scott–Jones entries for the Greek of the Bible, and the
/// Hebrew, Aramaic and Greek grammars, in library.sqlite3's own tables (not the dictionaries'
/// `articles`, which feed the Dictionary tab and the Topic Guide). Each entry keeps its structure as
/// blocks of spans, zlib-compressed JSON; a library without the tables just leaves these out.
enum LanguageTools {
    struct Entry: Hashable, Identifiable {
        var id: Int
        var source: String
        var key: String
        var title: String
        var lemma: String
        var language: String
        var parent: String?
        var unfinished: Bool
        var refs: Int
        var isGrammar: Bool { ["uhg", "uag", "ugg"].contains(source) }
        var isHebrew: Bool { language == "hbo" || language == "arc" }
    }

    /// A piece of a paragraph (server/language.py documents the JSON).
    enum Span: Hashable {
        /// Words, styled: "" plain, "b" bold, "i" italic, "bi", "sup", "sub".
        case words(String, style: String)
        case ref(String, OpenLibrary.Ref)
        /// Another entry of the same work, by key (with a place in it) or by headword.
        case link(String, key: String?, anchor: String?, headword: String?)
        /// LSJ's citation, folded under the date of its earliest source.
        case citation(String, [Span])
        /// BDB's picture of a word in a script not yet in Unicode.
        case picture(String, alt: String)
        case web(String, URL?)
        /// A starred word linked to its glossary entry (the IVP commentary's, StyledText.swift): words, key, style.
        case gloss(String, key: String, style: String)

        var plain: String {
            switch self {
            case .words(let t, let style) where style == "sup" || style == "sub":
                t.allSatisfy(\.isNumber) ? String(t.map { (style == "sup" ? LanguageTools.superscripts : LanguageTools.subscripts)[$0] ?? $0 }) : " " + t
            case .words(let t, _), .ref(let t, _), .link(let t, _, _, _), .web(let t, _), .gloss(let t, _, _): t
            case .citation(let label, _): "[\(label)]"
            case .picture(_, let alt): "⟨\(alt)⟩"
            }
        }
    }

    private static let digits = Array("0123456789")
    static let superscripts = Dictionary(uniqueKeysWithValues: zip(digits, Array("⁰¹²³⁴⁵⁶⁷⁸⁹")))
    static let subscripts = Dictionary(uniqueKeysWithValues: zip(digits, Array("₀₁₂₃₄₅₆₇₈₉")))

    struct Cell: Hashable {
        var spans: [Span]
        var columns = 1
    }

    struct Block: Hashable {
        /// "p" a paragraph, "h" a heading, "li" a list item, "note", "hr" a rule, "tb" a table.
        var kind: String
        var level = 0
        var marker = ""
        var note = ""
        var spans: [Span] = []
        var caption: [Span] = []
        var rows: [[Cell]] = []
        var header = 0
        /// The Hebrew and Aramaic grammars' worked examples: the original, a transliteration, a
        /// word-for-word gloss, a translation, one a line.
        var example = false
        /// A place within the article a link can open at.
        var anchor: String?
    }

    // MARK: Reading the JSON

    static func spans(_ items: Any?) -> [Span] {
        (items as? [Any] ?? []).compactMap { item -> Span? in
            if let words = item as? String { return .words(words, style: "") }
            guard let d = item as? [String: Any] else { return nil }
            if let label = d["r"] as? String {
                if let book = d["b"] as? String, let start = d["s"] as? Int, let finish = d["f"] as? Int {
                    return .ref(label, OpenLibrary.Ref(book: book, start: start, finish: finish))
                }
                return .words(label, style: "")
            }
            if let label = d["k"] as? String {
                return .link(label, key: d["e"] as? String, anchor: d["a"] as? String, headword: d["q"] as? String)
            }
            if let label = d["c"] as? String { return .citation(label, spans(d["n"])) }
            if let name = d["g"] as? String { return .picture(name, alt: d["a"] as? String ?? "another script") }
            if let label = d["w"] as? String { return .web(label, (d["u"] as? String).flatMap(URL.init(string:))) }
            if let key = d["gl"] as? String { return .gloss(d["t"] as? String ?? "", key: key, style: d["y"] as? String ?? "") }
            if let words = d["t"] as? String { return .words(words, style: d["y"] as? String ?? "") }
            return nil
        }
    }

    static func blocks(_ body: Data) -> [Block] {
        guard let json = Sermons.inflate(body), let rows = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return [] }
        return rows.map { b in
            Block(kind: b["t"] as? String ?? "p", level: b["l"] as? Int ?? 0, marker: b["m"] as? String ?? "",
                  note: b["k"] as? String ?? "", spans: spans(b["s"]), caption: spans(b["c"]),
                  rows: (b["rows"] as? [[[String: Any]]] ?? []).map { row in
                      row.map { Cell(spans: spans($0["s"]), columns: max(1, $0["w"] as? Int ?? 1)) }
                  },
                  header: b["h"] as? Int ?? 0, example: (b["ex"] as? Int ?? 0) == 1, anchor: b["a"] as? String)
        }
    }

    static func plain(_ spans: [Span]) -> String { spans.map(\.plain).joined() }

    // MARK: Matching headwords and Strong's numbers

    /// A headword for matching (server/language.py `bare`): no vowels, accents or breathings, no
    /// numeral before it ("II."), lower case, final sigma as σ.
    static func bare(_ word: String) -> String {
        var w = word.replacingOccurrences(of: #"^\s*[IVX]+\.\s*"#, with: "", options: .regularExpression)
        w = w.decomposedStringWithCanonicalMapping
        let marks: Set<Unicode.Scalar> = ["\u{05be}", "\u{05c0}", "\u{05c3}", "\u{05bd}", "\u{05bf}"]
        let kept = w.unicodeScalars.filter { s in s.properties.canonicalCombiningClass.rawValue == 0 && !marks.contains(s) }
        w = String(String.UnicodeScalarView(kept))
        w = w.replacingOccurrences(of: #"[\s\-·,.;:()\[\]’'"]+"#, with: "", options: .regularExpression).lowercased()
        return w.replacingOccurrences(of: "ς", with: "σ").precomposedStringWithCanonicalMapping
    }

    /// `G25`, `H1254A` -> ("G0025", nil), ("H1254", "H1254A").
    static func strongKey(_ value: String) -> (number: String, extended: String?)? {
        let v = value.trimmingCharacters(in: .whitespaces).uppercased()
        guard let lang = v.first, lang == "H" || lang == "G" else { return nil }
        var digits = Substring(v.dropFirst()), letter = ""
        if let last = digits.last, last.isLetter { letter = String(last); digits = digits.dropLast() }
        guard (1...5).contains(digits.count), digits.allSatisfy(\.isASCII), let n = Int(digits) else { return nil }
        let number = "\(lang)" + String(format: "%04d", n)
        return (number, letter.isEmpty ? nil : number + letter)
    }

    // MARK: The grammar a parsing names

    struct Term: Hashable {
        var source: String
        var key: String
        var label: String
    }

    typealias Pair = (key: String, label: String)
    static let hebrewStems: [Character: String] = [
        "q": "qal", "N": "niphal", "p": "piel", "P": "pual", "h": "hiphil", "H": "hophal", "t": "hithpael", "o": "polel", "O": "polal",
        "r": "hithpolel", "m": "poel", "M": "poal", "k": "palel", "K": "pulal", "Q": "qal_passive", "l": "pilpel", "L": "polpal",
        "f": "hithpalpel", "D": "nithpael", "j": "pealal", "i": "pilel", "u": "hothpaal", "c": "tiphil", "v": "hishtaphel",
        "w": "nithpalel", "y": "nithpoel", "z": "hithpoel",
    ]
    static let aramaicStems: [Character: String] = [
        "q": "peal", "Q": "peil", "u": "hithpeel", "p": "pael", "P": "ithpaal", "M": "hithpaal", "a": "aphel", "h": "haphel",
        "s": "saphel", "e": "shaphel", "H": "hophal", "i": "ithpeel", "t": "hishtaphel", "v": "ishtaphel", "w": "hithaphel",
        "o": "polel", "z": "ithpoel", "r": "hithpolel", "f": "hithpalpel", "b": "hephal", "c": "tiphel", "m": "poel", "l": "palpel",
        "L": "ithpalpel", "O": "ithpolel", "G": "ittaphal",
    ]
    static let hebrewForms: [Character: Pair] = [
        "p": ("verb_perfect", "perfect"), "q": ("verb_sequential_perfect", "sequential perfect"),
        "i": ("verb_imperfect", "imperfect"), "w": ("verb_sequential_imperfect", "sequential imperfect"),
        "u": ("verb_imperfect", "imperfect"), "h": ("verb_cohortative", "cohortative"), "j": ("verb_jussive", "jussive"),
        "v": ("verb_imperative", "imperative"), "r": ("participle_active", "active participle"),
        "s": ("participle_passive", "passive participle"), "a": ("infinitive_absolute", "infinitive absolute"),
        "c": ("infinitive_construct", "infinitive construct"),
    ]
    static let persons: [Character: Pair] = ["1": ("person_first", "first person"), "2": ("person_second", "second person"),
                                             "3": ("person_third", "third person")]
    static let hebrewGenders: [Character: Pair] = ["m": ("gender_masculine", "masculine"), "f": ("gender_feminine", "feminine"),
                                                   "b": ("gender_both", "both genders"), "c": ("gender_common", "common gender")]
    static let hebrewNumbers: [Character: Pair] = ["s": ("number_singular", "singular"), "p": ("number_plural", "plural"),
                                                   "d": ("number_dual", "dual")]
    static let states: [Character: Pair] = ["a": ("state_absolute", "absolute state"), "c": ("state_construct", "construct state"),
                                            "d": ("state_determined", "determined state")]
    static let hebrewParts: [String: Pair] = [
        "C": ("conjunction", "conjunction"), "D": ("adverb", "adverb"), "R": ("preposition", "preposition"),
        "Nc": ("noun_common", "common noun"), "Ng": ("noun_gentilic", "gentilic noun"), "Nt": ("noun", "noun"),
        "Np": ("noun_proper_name", "proper name"), "Aa": ("adjective", "adjective"), "Ac": ("adjective_cardinal_number", "cardinal number"),
        "Ag": ("adjective_gentilic", "gentilic adjective"), "Ao": ("adjective_ordinal_number", "ordinal number"),
        "Pd": ("pronoun_demonstrative", "demonstrative pronoun"), "Pf": ("pronoun_indefinite", "indefinite pronoun"),
        "Pi": ("pronoun_interrogative", "interrogative pronoun"), "Pp": ("pronoun_personal", "personal pronoun"),
        "Pr": ("pronoun_relative", "relative pronoun"), "Sd": ("suffix_directional_he", "directional he"),
        "Sh": ("suffix_paragogic_he", "paragogic he"), "Sn": ("suffix_paragogic_nun", "paragogic nun"),
        "Sp": ("suffix_pronominal", "pronominal suffix"), "Ta": ("particle_affirmation", "particle of affirmation"),
        "Td": ("particle_definite_article", "definite article"), "Te": ("particle_exhortation", "particle of exhortation"),
        "Ti": ("particle_interrogative", "interrogative particle"), "Tj": ("particle_interjection", "interjection"),
        "Tm": ("particle_demonstrative", "demonstrative particle"), "Tn": ("particle_negative", "negative particle"),
        "To": ("particle_direct_object_marker", "direct object marker"), "Tr": ("particle_relative", "relative particle"),
        "Tc": ("particle", "particle"),
    ]
    static let greekParts: [String: Pair] = [
        "N": ("noun", "noun"), "A": ("adjective", "adjective"), "T": ("determiner_article", "article"), "V": ("verb", "verb"),
        "P": ("pronoun_personal", "personal pronoun"), "R": ("pronoun_relative", "relative pronoun"),
        "C": ("pronoun_reciprocal", "reciprocal pronoun"), "D": ("pronoun_demonstrative", "demonstrative pronoun"),
        "K": ("adverb_correlative", "correlative"), "I": ("pronoun_interrogative", "interrogative pronoun"),
        "X": ("pronoun_indefinite", "indefinite pronoun"), "Q": ("interrogative", "correlative or interrogative"),
        "F": ("pronoun_reflexive", "reflexive pronoun"), "S": ("determiner_possessive", "possessive"),
        "ADV": ("adverb", "adverb"), "CONJ": ("conjunction", "conjunction"), "COND": ("cond", "conditional"),
        "PRT": ("particle", "particle"), "PREP": ("preposition", "preposition"), "INJ": ("interjection", "interjection"),
        "ARAM": ("particle_foreign", "Aramaic word"), "HEB": ("particle_foreign", "Hebrew word"),
    ]
    static let tenses: [Character: Pair] = ["P": ("tense_present", "present"), "I": ("tense_imperfect", "imperfect"),
                                            "F": ("tense_future", "future"), "A": ("tense_aorist", "aorist"),
                                            "R": ("tense_perfect", "perfect"), "L": ("tense_pluperfect", "pluperfect")]
    static let voices: [Character: [Pair]] = [
        "A": [("voice_active", "active")], "M": [("voice_middle", "middle")], "P": [("voice_passive", "passive")],
        "E": [("voice_middle", "middle"), ("voice_passive", "passive")], "D": [("voice_middle", "middle")],
        "O": [("voice_passive", "passive")], "N": [("voice_middle", "middle"), ("voice_passive", "passive")], "Q": [("voice_active", "active")],
    ]
    static let moods: [Character: Pair] = ["I": ("mood_indicative", "indicative"), "S": ("mood_subjunctive", "subjunctive"),
                                           "O": ("mood_optative", "optative"), "M": ("mood_imperative", "imperative"),
                                           "N": ("mood_infinitive", "infinitive"), "P": ("mood_participle", "participle"),
                                           "R": ("mood_participle", "participle")]
    static let cases: [Character: Pair] = ["N": ("case_nominative", "nominative"), "G": ("case_genitive", "genitive"),
                                           "D": ("case_dative", "dative"), "A": ("case_accusative", "accusative"),
                                           "V": ("case_vocative", "vocative")]
    static let greekNumbers: [Character: Pair] = ["S": ("number_singular", "singular"), "P": ("number_plural", "plural")]
    static let greekGenders: [Character: Pair] = ["M": ("gender_masculine", "masculine"), "F": ("gender_feminine", "feminine"),
                                                  "N": ("gender_neuter", "neuter")]
    static let greekSuffixes: [String: Pair] = ["C": ("comparative", "comparative"), "S": ("superlative", "superlative"),
                                                "N": ("negative", "negative"), "I": ("interrogative", "interrogative"),
                                                "ATT": ("attic", "Attic form"), "K": ("crasis", "crasis"),
                                                "PRI": ("proper_noun_indeclinable", "proper name, indeclinable"),
                                                "NUI": ("numeral_indeclinable", "numeral, indeclinable")]

    private static func hebrewPart(_ code: String, aramaic: Bool) -> [Pair] {
        let c = Array(code)
        guard let kind = c.first else { return [] }
        let sub: Character? = c.count > 1 ? c[1] : nil
        var out: [Pair] = []
        var rest: [Character] = []
        switch kind {
        case "V":
            if let sub, let stem = (aramaic ? aramaicStems : hebrewStems)[sub] {
                out.append(("stem_\(stem)", stem.replacingOccurrences(of: "_", with: " ").capitalized))
            }
            if c.count > 2, var form = hebrewForms[c[2]] {
                if aramaic, c[2] == "a" || c[2] == "c" { form = ("infinitive", "infinitive") }
                out.append(form)
            }
            rest = c.count > 3 ? Array(c[3...]) : []
        case "C", "D": return [hebrewParts[String(kind)]!]
        case "R": return [sub == "d" ? ("preposition_definite_article", "preposition with the article") : hebrewParts["R"]!]
        case "T" where sub == "a" && aramaic: return [("state_determined", "determined state")]
        default:
            guard let sub, let part = hebrewParts[String([kind, sub])] else { return [] }
            out.append(part)
            if kind == "T" { return out }
            rest = kind == "N" && sub == "p" ? [] : Array(c.dropFirst(2))
        }
        var i = 0
        for table in [persons, hebrewGenders, hebrewNumbers, states] where i < rest.count {
            if let p = table[rest[i]] { out.append(p); i += 1 }
        }
        return out
    }

    private static func greekPart(_ code: String) -> [Pair] {
        let parts = code.components(separatedBy: "-")
        guard let first = parts.first, let head = greekParts[first] else { return [] }
        let rest = Array(parts.dropFirst())
        var out: [Pair] = [head]
        var tail = rest
        if first == "V", let verb = rest.first, verb.range(of: #"^2?[A-Z]{3}$"#, options: .regularExpression) != nil {
            let v = Array(verb.suffix(3))
            out = (tenses[v[0]].map { [$0] } ?? []) + (voices[v[1]] ?? []) + (moods[v[2]].map { [$0] } ?? [])
            tail = Array(rest.dropFirst())
            if let form = tail.first, form.range(of: #"^[123][SP]$"#, options: .regularExpression) != nil {
                let f = Array(form)
                out += [persons[f[0]]!, greekNumbers[f[1]]!]
                tail = Array(tail.dropFirst())
            } else if let form = tail.first, form.range(of: #"^[NGDAV][SP][MFN]$"#, options: .regularExpression) != nil {
                let f = Array(form)
                out += [cases[f[0]]!, greekNumbers[f[1]]!, greekGenders[f[2]]!]
                tail = Array(tail.dropFirst())
            }
        } else if let r = rest.first, r == "PRI" || r == "NUI" {
            out = [greekSuffixes[r]!]
            tail = Array(rest.dropFirst())
        } else if let r = rest.first,
                  let m = r.wholeMatch(of: /([123]?)([SP]?)([NGDAV])([SP])([MFN]?)/) {
            if let p = String(m.1).first { out.append(persons[p]!) }
            out.append(cases[Character(String(m.3))]!)
            out.append(greekNumbers[Character(String(m.4))]!)
            if let g = String(m.5).first { out.append(greekGenders[g]!) }
            tail = Array(rest.dropFirst())
        }
        for suffix in tail { if let s = greekSuffixes[suffix] { out.append(s) } }
        return out
    }

    /// The grammar articles a STEPBible parsing names, in its order (server/language.py
    /// `grammar_terms`): "HVqp3ms" is Qal, perfect, third person, masculine, singular in the Hebrew
    /// grammar; an "A" code the Aramaic grammar's; Robinson's "V-AAP-NPM" the Greek grammar's.
    static func terms(_ code: String) -> [Term] {
        let code = code.trimmingCharacters(in: .whitespaces)
        guard let first = code.first else { return [] }
        var out: [Term] = []
        if !code.contains("-"), greekParts[code] == nil, first == "H" || first == "A", code.count > 1 {
            let aramaic = first == "A"
            let source = aramaic ? "uag" : "uhg"
            for word in code.dropFirst().components(separatedBy: "//") {
                for part in word.components(separatedBy: "/") where !part.isEmpty {
                    out += hebrewPart(part, aramaic: aramaic).map { Term(source: source, key: $0.key, label: $0.label) }
                }
            }
        } else {
            for part in code.components(separatedBy: " + ") {
                let cleaned = part.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^G\d+[A-Z]?="#, with: "", options: .regularExpression)
                out += greekPart(cleaned).map { Term(source: "ugg", key: $0.key, label: $0.label) }
            }
        }
        var seen = Set<Term>()
        return out.filter { seen.insert($0).inserted }
    }
}

/// The links in an entry's words (`wol-language://entry?source=uhg&key=verb_perfect&anchor=…`, by
/// headword, or LSJ's citations to show), and the scripts its words are in, so each run takes its
/// face (LanguageViews.swift draws them).
enum LanguageText {
    static func url(entry key: String, anchor: String?, source: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "wol-language"
        parts.host = "entry"
        parts.queryItems = [URLQueryItem(name: "source", value: source), URLQueryItem(name: "key", value: key)]
            + (anchor.map { [URLQueryItem(name: "anchor", value: $0)] } ?? [])
        return parts.url!
    }

    static func url(headword: String, source: String) -> URL {
        var parts = URLComponents()
        parts.scheme = "wol-language"
        parts.host = "headword"
        parts.queryItems = [URLQueryItem(name: "source", value: source), URLQueryItem(name: "q", value: headword)]
        return parts.url!
    }

    static let citationsURL = URL(string: "wol-language://citations")!

    /// The page a `wol-language` link opens, read against the library.
    static func page(_ url: URL, library: OpenLibrary) -> OpenLibrary.Page? {
        guard url.scheme == "wol-language", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        let value = { (name: String) in items.first(where: { $0.name == name })?.value }
        guard let source = value("source") else { return nil }
        if url.host == "entry", let key = value("key"), let entry = library.languageEntry(source: source, key: key) {
            return .language(entry.id, anchor: value("anchor"))
        }
        if url.host == "headword", let q = value("q"), let entry = library.languageEntry(source: source, headword: q) {
            return .language(entry.id, anchor: nil)
        }
        return nil
    }

    enum Script { case hebrew, greek, other }

    static func script(_ c: Unicode.Scalar) -> Script {
        switch c.value {
        case 0x0590...0x05FF, 0xFB1D...0xFB4F: .hebrew
        case 0x0370...0x03FF, 0x1F00...0x1FFF: .greek
        default: .other
        }
    }

    /// The words in runs of one script (spaces and punctuation join the run they're in).
    static func runs(_ text: String) -> [(String, Script)] {
        var out: [(String, Script)] = []
        var current = "", kind: Script = .other
        for scalar in text.unicodeScalars {
            var s = script(scalar)
            let neutral = !scalar.properties.isAlphabetic || scalar.properties.canonicalCombiningClass.rawValue != 0
            if neutral { s = current.isEmpty ? .other : kind }
            if s != kind && !current.isEmpty {
                out.append((current, kind))
                current = ""
            }
            kind = s
            current.unicodeScalars.append(scalar)
        }
        if !current.isEmpty { out.append((current, kind)) }
        return out
    }
}

extension LanguageTools {
    /// A work's name and licence, as its source row gives them.
    static func credit(_ source: OpenLibrary.Source) -> String { "\(source.name): \(source.licence)." }

    /// An entry's words as plain text, a line a paragraph (for quoting).
    static func plainText(_ blocks: [Block], citations: Bool = false) -> String {
        blocks.map { b -> String in
            let pad = String(repeating: "  ", count: b.level)
            switch b.kind {
            case "hr": return "—"
            case "tb": return ([plain(b.caption)] + b.rows.map { $0.map { plain($0.spans) }.joined(separator: " | ") })
                .filter { !$0.isEmpty }.joined(separator: "\n")
            case "li": return pad + (b.marker.isEmpty ? "•" : b.marker) + " " + plain(b.spans)
            default:
                guard citations else { return pad + plain(b.spans) }
                return pad + b.spans.map { s in if case .citation(_, let inner) = s { return "[\(plain(inner))]" } else { return s.plain } }.joined()
            }
        }.joined(separator: "\n")
    }
}

extension OpenLibrary {
    var hasLanguageTools: Bool {
        var found = false
        query("SELECT 1 FROM sqlite_master WHERE name='language_entries'") { _ in found = true }
        return found
    }

    private static let entryColumns = "e.id,e.source,e.key,e.title,e.lemma,e.language,e.parent,e.unfinished,e.refs"

    private static func entry(_ r: SQLiteReader.Row) -> LanguageTools.Entry {
        LanguageTools.Entry(id: r.int(0), source: r.text(1), key: r.text(2), title: r.text(3), lemma: r.text(4), language: r.text(5),
                            parent: r.text(6).isEmpty ? nil : r.text(6), unfinished: r.int(7) != 0, refs: r.int(8))
    }

    /// BDB's entries (Hebrew and Aramaic) or LSJ's (Greek) for a Strong's number: an extended
    /// number's own first (H1254A), else the plain number's; those whose headword is the word's
    /// (`lemma`) before the rest BDB files under the same number (its mapping is many to many).
    func lexiconEntries(strong: String, lemma: String? = nil) -> [LanguageTools.Entry] {
        guard hasLanguageTools, let key = LanguageTools.strongKey(strong) else { return [] }
        let source = key.number.hasPrefix("H") ? "bdb" : "lsj"
        var rows: [LanguageTools.Entry] = []
        let sql = """
            SELECT \(Self.entryColumns) FROM language_strongs s JOIN language_entries e ON e.id=s.entry
            WHERE s.strong=? AND e.source=? ORDER BY s.rank, e.sort
            """
        if let extended = key.extended { query(sql, [extended, source]) { rows.append(Self.entry($0)) } }
        if rows.isEmpty { query(sql, [key.number, source]) { rows.append(Self.entry($0)) } }
        var seen = Set<Int>()
        rows = rows.filter { seen.insert($0.id).inserted }
        guard let lemma, !lemma.isEmpty else { return rows }
        let wanted = LanguageTools.bare(lemma)
        return OpenLibrary.stable(rows) { LanguageTools.bare($0.lemma) == wanted ? 0 : 1 }
    }

    func languageEntry(_ id: Int) -> LanguageTools.Entry? {
        var found: LanguageTools.Entry?
        query("SELECT \(Self.entryColumns) FROM language_entries e WHERE e.id=?", [id]) { found = Self.entry($0) }
        return found
    }

    func languageEntry(source: String, key: String) -> LanguageTools.Entry? {
        var found: LanguageTools.Entry?
        query("SELECT \(Self.entryColumns) FROM language_entries e WHERE e.source=? AND e.key=?", [source, key]) { found = Self.entry($0) }
        return found
    }

    /// An entry of the work by its headword (a BDB or LSJ cross-reference, "see אבה").
    func languageEntry(source: String, headword: String) -> LanguageTools.Entry? {
        var found: LanguageTools.Entry?
        query("SELECT \(Self.entryColumns) FROM language_entries e WHERE e.source=? AND e.bare=? ORDER BY e.sort LIMIT 1",
              [source, LanguageTools.bare(headword)]) { found = Self.entry($0) }
        return found
    }

    func languageBlocks(_ id: Int) -> [LanguageTools.Block] {
        var body = Data()
        query("SELECT body FROM language_entries WHERE id=?", [id]) { body = $0.blob(0) }
        return body.isEmpty ? [] : LanguageTools.blocks(body)
    }

    func languagePicture(source: String, name: String) -> Data? {
        var data: Data?
        query("SELECT data FROM language_images WHERE source=? AND name=?", [source, name]) { data = $0.blob(0) }
        return data
    }

    /// A grammar's articles in its own order, each with the article it's under.
    func grammarContents(_ source: String) -> [LanguageTools.Entry] {
        var rows: [LanguageTools.Entry] = []
        query("SELECT \(Self.entryColumns) FROM language_entries e WHERE e.source=? ORDER BY e.sort", [source]) { rows.append(Self.entry($0)) }
        return rows
    }

    /// The terms of a parsing with the article on each, where its grammar has one.
    func grammarArticles(_ code: String) -> [(term: LanguageTools.Term, entry: LanguageTools.Entry?)] {
        guard hasLanguageTools else { return [] }
        return LanguageTools.terms(code).map { ($0, languageEntry(source: $0.source, key: $0.key)) }
    }

    /// The previous and next articles of a grammar, for reading it through.
    func grammarNeighbours(_ entry: LanguageTools.Entry) -> (previous: LanguageTools.Entry?, next: LanguageTools.Entry?) {
        let all = grammarContents(entry.source)
        guard let i = all.firstIndex(where: { $0.id == entry.id }) else { return (nil, nil) }
        return (i > 0 ? all[i - 1] : nil, i + 1 < all.count ? all[i + 1] : nil)
    }
}
