import Foundation

/// STEPBible's grammar codes in words, as the web app's `src/morphology.ts` reads them (keep the
/// two in step). Greek (TAGNT) uses Robinson's codes ("V-AAI-3S"); Hebrew and Aramaic (TAHOT) the
/// Open Scriptures Hebrew Bible's, after an H or A for the language, with "/" between the parts of
/// one written word ("HR/Ncfsa": preposition + noun) and "//" between words written as one. Each
/// gives a short form for under a word ("aor act ind 3s") and a full one.
enum Morphology {
    struct Parsing: Equatable {
        var short: String
        var full: String
    }
    typealias Pair = (short: String, full: String)

    static let cases: [Character: Pair] = ["N": ("nom", "nominative"), "G": ("gen", "genitive"), "D": ("dat", "dative"),
                                           "A": ("acc", "accusative"), "V": ("voc", "vocative")]
    static let numbers: [Character: Pair] = ["S": ("sg", "singular"), "P": ("pl", "plural")]
    static let genders: [Character: Pair] = ["M": ("masc", "masculine"), "F": ("fem", "feminine"), "N": ("neut", "neuter")]
    static let persons: [Character: Pair] = ["1": ("1", "first person"), "2": ("2", "second person"), "3": ("3", "third person")]
    static let tenses: [Character: Pair] = ["P": ("pres", "present"), "I": ("impf", "imperfect"), "F": ("fut", "future"),
                                            "A": ("aor", "aorist"), "R": ("perf", "perfect"), "L": ("plupf", "pluperfect")]
    static let voices: [Character: Pair] = [
        "A": ("act", "active"), "M": ("mid", "middle"), "P": ("pass", "passive"), "E": ("mid/pass", "middle or passive"),
        "D": ("mid dep", "middle deponent"), "O": ("pass dep", "passive deponent"), "N": ("mid/pass dep", "middle or passive deponent"),
        "Q": ("impers act", "impersonal active"), "X": ("", "no voice"),
    ]
    static let moods: [Character: Pair] = [
        "I": ("ind", "indicative"), "S": ("subj", "subjunctive"), "O": ("opt", "optative"), "M": ("impv", "imperative"),
        "N": ("inf", "infinitive"), "P": ("ptc", "participle"), "R": ("impv ptc", "participle used as an imperative"),
    ]
    static let greekWords: [String: Pair] = [
        "N": ("noun", "noun"), "A": ("adj", "adjective"), "T": ("art", "article"), "V": ("verb", "verb"),
        "P": ("pron", "personal pronoun"), "R": ("rel pron", "relative pronoun"), "C": ("recip pron", "reciprocal pronoun"),
        "D": ("dem pron", "demonstrative pronoun"), "K": ("corr pron", "correlative pronoun"), "I": ("interr pron", "interrogative pronoun"),
        "X": ("indef pron", "indefinite pronoun"), "Q": ("corr/interr pron", "correlative or interrogative pronoun"),
        "F": ("refl pron", "reflexive pronoun"), "S": ("poss pron", "possessive pronoun"), "ADV": ("adv", "adverb"),
        "CONJ": ("conj", "conjunction"), "COND": ("cond", "conditional particle"), "PRT": ("ptcl", "particle"),
        "PREP": ("prep", "preposition"), "INJ": ("interj", "interjection"), "ARAM": ("Aram", "Aramaic word"), "HEB": ("Heb", "Hebrew word"),
    ]
    static let indeclinable: [String: Pair] = ["PRI": ("proper indecl", "proper name, indeclinable"), "NUI": ("num indecl", "numeral, indeclinable"),
                                               "LI": ("letter", "letter, indeclinable"), "OI": ("indecl", "indeclinable")]
    static let greekSuffixes: [String: Pair] = [
        "C": ("comp", "comparative"), "S": ("superl", "superlative"), "N": ("neg", "negative"), "I": ("interr", "interrogative"),
        "T": ("title", "title"), "P": ("person", "name of a person"), "L": ("place", "name of a place"), "PG": ("people", "people group"),
        "LG": ("of a place", "people of a place"), "ATT": ("Attic", "Attic form"), "ARAM": ("Aram", "Aramaic"), "HEB": ("Heb", "Hebrew"),
        "K": ("crasis", "crasis"), "ABB": ("abbr", "abbreviated"), "LI": ("letter", "name of a letter"),
    ]

    /// A description built in groups: the short form runs on ("aor act ind 3s"), the full one puts
    /// commas between groups ("aorist active indicative, third person singular").
    private struct Pieces {
        var short: [String] = []
        var groups: [[String]] = [[]]
        mutating func add(_ pair: Pair?, _ code: String = "") {
            let (short, full) = pair ?? (code, code)
            if !short.isEmpty { self.short.append(short) }
            if !full.isEmpty { groups[groups.count - 1].append(full) }
        }
        mutating func group() { if !(groups.last ?? []).isEmpty { groups.append([]) } }
        var full: String { groups.filter { !$0.isEmpty }.map { $0.joined(separator: " ") }.joined(separator: ", ") }
    }

    private static func caseNumberGender(_ p: inout Pieces, _ code: [Character]) {
        p.group()
        p.add(cases[code[0]], String(code[0]))
        if code.count > 1 { p.add(numbers[code[1]], String(code[1])) }
        if code.count > 2 { p.add(genders[code[2]], String(code[2])) }
    }

    private static func matches(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    private static func greekPart(_ code: String) -> Parsing {
        let parts = code.components(separatedBy: "-")
        let head = parts[0]
        let rest = Array(parts.dropFirst())
        guard let word = greekWords[head] else { return Parsing(short: code, full: code) }
        var p = Pieces()
        p.add(word)
        p.group()
        var tail = rest
        if head == "V", let verb = matches(rest.first ?? "", "^(2?)([A-Z])([A-Z])([A-Z])$") {
            p.short = []
            p.groups = [["verb"], []]
            let tense = tenses[Character(verb[2])]
            p.add(tense.map { !verb[1].isEmpty ? (verb[1] + $0.short, "second " + $0.full) : $0 }, verb[2])
            p.add(voices[Character(verb[3])], verb[3])
            p.add(moods[Character(verb[4])], verb[4])
            tail = Array(rest.dropFirst())
            let form = tail.first ?? ""
            if matches(form, "^[123][SP]$") != nil {
                let f = Array(form)
                p.group()
                p.add((String(f[0]) + String(f[1]).lowercased(), "\(persons[f[0]]!.full) \(numbers[f[1]]!.full)"))
                tail = Array(tail.dropFirst())
            } else if matches(form, "^[NGDAV][SP][MFN]$") != nil {
                caseNumberGender(&p, Array(form))
                tail = Array(tail.dropFirst())
            }
        } else if let first = rest.first, let pair = indeclinable[first] {
            p.add(pair)
            tail = Array(rest.dropFirst())
        } else if let first = rest.first, let m = matches(first, "^([123]?)([SP]?)([NGDAV][SP][MFN]?)$") {
            // Personal and reflexive pronouns lead with a person (P-1NS, F-3ASM); possessives with
            // their owner's person and number (S-1SNSM: "my", of a masculine singular nominative).
            if !m[1].isEmpty, !m[2].isEmpty {
                let person = Character(m[1]), number = Character(m[2])
                p.add((m[1] + m[2].lowercased(), "\(persons[person]!.full) \(numbers[number]!.full)"))
            } else if !m[1].isEmpty {
                p.add(persons[Character(m[1])])
            }
            caseNumberGender(&p, Array(m[3]))
            tail = Array(rest.dropFirst())
        }
        for suffix in tail {
            p.group()
            p.add(greekSuffixes[suffix], suffix)
        }
        return Parsing(short: p.short.joined(separator: " "), full: p.full)
    }

    /// A Robinson code from TAGNT; a crasis ("CONJ + G1565=D-NSM") reads as both words.
    static func greek(_ code: String) -> Parsing {
        let parts = code.components(separatedBy: " + ")
            .map { $0.replacingOccurrences(of: #"^G\d+[A-Z]?="#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map(greekPart)
        return Parsing(short: parts.map(\.short).joined(separator: " + "), full: parts.map(\.full).joined(separator: " + "))
    }

    static let hebrewStems: [Character: String] = [
        "q": "qal", "N": "niphal", "p": "piel", "P": "pual", "h": "hiphil", "H": "hophal", "t": "hithpael", "o": "polel", "O": "polal",
        "r": "hithpolel", "m": "poel", "M": "poal", "k": "palel", "K": "pulal", "Q": "qal passive", "l": "pilpel", "L": "polpal",
        "f": "hithpalpel", "D": "nithpael", "j": "pealal", "i": "pilel", "u": "hothpaal", "c": "tiphil", "v": "hishtaphel",
        "w": "nithpalel", "y": "nithpoel", "z": "hithpoel",
    ]
    static let aramaicStems: [Character: String] = [
        "q": "peal", "Q": "peil", "u": "hithpeel", "p": "pael", "P": "ithpaal", "M": "hithpaal", "a": "aphel", "h": "haphel",
        "s": "saphel", "e": "shaphel", "H": "hophal", "i": "ithpeel", "t": "hishtaphel", "v": "ishtaphel", "w": "hithaphel",
        "o": "polel", "z": "ithpoel", "r": "hithpolel", "f": "hithpalpel", "b": "hephal", "c": "tiphel", "m": "poel", "l": "palpel",
        "L": "ithpalpel", "O": "ithpolel", "G": "ittaphal",
    ]
    static let verbForms: [Character: Pair] = [
        "p": ("perf", "perfect"), "q": ("consec perf", "consecutive perfect"), "i": ("impf", "imperfect"),
        "w": ("consec impf", "consecutive imperfect"), "u": ("conj impf", "conjunctive imperfect"), "h": ("coh", "cohortative"),
        "j": ("juss", "jussive"), "v": ("impv", "imperative"), "r": ("ptc", "participle"), "s": ("pass ptc", "passive participle"),
        "a": ("inf abs", "infinitive absolute"), "c": ("inf cstr", "infinitive construct"),
    ]
    static let hebrewGenders: [Character: Pair] = ["m": ("m", "masculine"), "f": ("f", "feminine"), "b": ("c", "common"), "c": ("c", "common")]
    static let hebrewNumbers: [Character: Pair] = ["s": ("s", "singular"), "p": ("p", "plural"), "d": ("d", "dual")]
    static let states: [Character: Pair] = ["a": ("abs", "absolute"), "c": ("cstr", "construct"), "d": ("det", "determined")]
    static let nouns: [Character: Pair] = ["c": ("noun", "noun"), "g": ("gent", "gentilic noun"), "t": ("title", "noun used as a title")]
    static let names: [Character: Pair] = ["m": ("name", "proper name, a man"), "f": ("name", "proper name, a woman"),
                                           "l": ("place", "proper name, a place"), "t": ("name", "proper name, a title or deity")]
    static let adjectives: [Character: Pair] = ["a": ("adj", "adjective"), "c": ("num", "cardinal number"),
                                                "g": ("gent adj", "gentilic adjective"), "o": ("ord", "ordinal number")]
    static let pronouns: [Character: Pair] = ["d": ("dem pron", "demonstrative pronoun"), "f": ("indef pron", "indefinite pronoun"),
                                              "i": ("interr pron", "interrogative pronoun"), "p": ("pron", "personal pronoun"),
                                              "r": ("rel pron", "relative pronoun")]
    static let suffixes: [Character: Pair] = ["d": ("dir", "directional he"), "h": ("parag he", "paragogic he"),
                                              "n": ("parag nun", "paragogic nun"), "p": ("sfx", "pronominal suffix")]
    static let particles: [Character: Pair] = [
        "a": ("affirm", "particle of affirmation"), "c": ("conj", "conjunctive particle"), "d": ("art", "definite article"),
        "e": ("exhort", "particle of exhortation"), "i": ("interr", "interrogative particle"), "j": ("interj", "interjection"),
        "m": ("dem", "demonstrative particle"), "n": ("neg", "negative particle"), "o": ("obj", "direct object marker"),
        "r": ("rel", "relative particle"),
    ]

    /// Person, gender, number, state: "3ms", "fsa", "1cp".
    private static func hebrewForm(_ rest: [Character]) -> (short: String, full: [String]) {
        var short = "", full: [String] = [], i = 0
        if i < rest.count, let p = persons[rest[i]] { short += String(rest[i]); full.append(p.full); i += 1 }
        if i < rest.count, let g = hebrewGenders[rest[i]] { short += g.short; full.append(g.full); i += 1 }
        if i < rest.count, let n = hebrewNumbers[rest[i]] { short += n.short; full.append(n.full); i += 1 }
        if i < rest.count, let s = states[rest[i]] { short += (short.isEmpty ? "" : " ") + s.short; full.append(s.full); i += 1 }
        if i < rest.count {
            let left = String(rest[i...])
            short += (short.isEmpty ? "" : " ") + left
            full.append(left)
        }
        return (short, full)
    }

    private static func hebrewPart(_ code: String, aramaic: Bool) -> Parsing {
        let c = Array(code)
        guard let kind = c.first else { return Parsing(short: "", full: "") }
        let sub: Character? = c.count > 1 ? c[1] : nil
        func plain(_ pair: Pair) -> Parsing { Parsing(short: pair.short, full: pair.full) }
        func formed(_ pair: Pair?, _ rest: [Character]) -> Parsing {
            guard let pair else { return Parsing(short: code, full: code) }
            let f = hebrewForm(rest)
            return Parsing(short: [pair.short, f.short].filter { !$0.isEmpty }.joined(separator: " "),
                           full: pair.full + (f.full.isEmpty ? "" : ", " + f.full.joined(separator: " ")))
        }
        let rest2 = c.count > 2 ? Array(c[2...]) : []
        switch kind {
        case "C": return plain(("conj", "conjunction"))
        case "c": return plain(("conj", "conjunction (vav consecutive)"))
        case "D": return plain(("adv", "adverb"))
        case "R": return sub == "d" ? plain(("prep + art", "preposition with the article")) : plain(("prep", "preposition"))
        case "T":
            if sub == "a", aramaic { return plain(("art", "definite article (emphatic state)")) }
            return plain(sub.flatMap { particles[$0] } ?? (code, code))
        case "N":
            if sub == "p" { return plain(c.count > 2 ? names[c[2]] ?? ("name", "proper name") : ("name", "proper name")) }
            return formed(sub.flatMap { nouns[$0] }, rest2)
        case "A": return formed(sub.flatMap { adjectives[$0] }, rest2)
        case "P": return formed(sub.flatMap { pronouns[$0] }, rest2)
        case "S": return formed(sub.flatMap { suffixes[$0] }, rest2)
        case "V":
            guard let sub, let stem = (aramaic ? aramaicStems : hebrewStems)[sub], c.count > 2, let form = verbForms[c[2]] else {
                return Parsing(short: code, full: code)
            }
            let f = hebrewForm(c.count > 3 ? Array(c[3...]) : [])
            return Parsing(short: [stem, form.short, f.short].filter { !$0.isEmpty }.joined(separator: " "),
                           full: "verb, \(stem) \(form.full)" + (f.full.isEmpty ? "" : ", " + f.full.joined(separator: " ")))
        default:
            return Parsing(short: code, full: code)
        }
    }

    /// An OSHB-style code from TAHOT: "HVqp3ms", "HR/Ncfsa", "AVap3ms/Sp3ms", "HPi//Tm".
    static func hebrew(_ code: String) -> Parsing {
        guard !code.isEmpty else { return Parsing(short: "", full: "") }
        let aramaic = code.first == "A"
        let body = code.first == "H" || code.first == "A" ? String(code.dropFirst()) : code
        let words = body.components(separatedBy: "//").map { word in
            word.components(separatedBy: "/").filter { !$0.isEmpty }.map { hebrewPart($0, aramaic: aramaic) }
        }
        let short = words.map { $0.map(\.short).joined(separator: " + ") }.joined(separator: " | ")
        let full = words.map { $0.map(\.full).joined(separator: " + ") }.joined(separator: " | ")
        return Parsing(short: short, full: (aramaic ? "Aramaic: " : "") + full)
    }

    static func parsing(_ code: String, hebrew isHebrew: Bool) -> Parsing { isHebrew ? hebrew(code) : greek(code) }
}
