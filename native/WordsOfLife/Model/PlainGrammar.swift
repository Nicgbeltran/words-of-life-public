import Foundation

/// A Greek or Hebrew word's form in plain English, for a reader who knows neither language (lane
/// word-study-learner): a short headline ("A command.") and a sentence or two on what the form does
/// here, with no grammar word left unexplained. The terms and codes stay behind Grammar terms
/// (`Morphology`). The wording follows STEPBible's plain lines for each code (TEGMC and TEHMC, CC BY
/// 4.0) but speaks of the word in its verse, and never claims more than the form says: an aorist is
/// "an action seen as a whole", never "once for all" (Carson's aorist fallacy; Mounce).
enum PlainGrammar {
    struct Explanation: Equatable {
        /// Said first, in bold: "A command.", "One Hebrew word for “His lovingkindness”."
        var headline: String
        /// What the form does here, a sentence or two (may be empty).
        var detail: String
        /// A warning that applies to this form, shown as a Careful line.
        var careful: Careful?
        /// Headline and detail as one line (the word card).
        var line: String { detail.isEmpty ? headline : headline + " " + detail }
        /// The part of `detail` saying who does it from the form ("He, she or it did it.", "Who: he."),
        /// left out where the card names the doer from the sentence (lane content-wordcard).
        var doerSentence = ""

        /// The detail, without the sentence on who does it when that is named elsewhere.
        func detail(namingDoer: Bool) -> String {
            guard namingDoer, !doerSentence.isEmpty else { return detail }
            return detail.replacingOccurrences(of: doerSentence, with: "")
                .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        }

        /// Headline and detail as one line, without the doer's sentence when the card names the doer.
        func line(namingDoer: Bool) -> String {
            let rest = detail(namingDoer: namingDoer)
            return rest.isEmpty ? headline : headline + " " + rest
        }
    }

    enum Careful: String, Equatable {
        /// An aorist read as "once for all".
        case aorist
        var text: String {
            switch self {
            case .aorist: "Greek tells this action as a whole. That doesn’t by itself mean it happened once for all, or suddenly: the verse decides."
            }
        }
    }

    /// The word's form here, from its STEPBible code ("V-PAM-2P", "HNcmsc/Sp3ms"). `english` is the
    /// English the Bible on the page gives it here ("His lovingkindness"), for saying what one
    /// Hebrew word holds; nil when not known.
    static func explain(_ code: String, hebrew: Bool, english: String? = nil) -> Explanation? {
        let code = code.trimmingCharacters(in: .whitespaces)
        guard !code.isEmpty else { return nil }
        return hebrew ? Hebrew.explain(code, english: english) : Greek.explain(code)
    }

    // MARK: - Who

    /// Who a verb's form says does it (W1-87): a finite verb's person and number ("we"), or only a
    /// participle's number. Nil for any other word, or a form that says neither.
    enum Doer: Equatable {
        case person(String)
        case number(plural: Bool)
    }

    /// A word with no subject word of its own (W1-87): what its form says first ("we", "plural"),
    /// then that MACULA links it to the chain shown after, never "its subject is".
    static func impliedLine(_ text: String, grammar: String, hebrew: Bool) -> String {
        let form: String
        switch doer(grammar, hebrew: hebrew) {
        case .person(let who): form = "; its form says “\(who)”"
        case .number(let plural): form = "; its form is \(plural ? "plural" : "singular")"
        case nil: form = ""
        }
        return "“\(text)” has no subject word of its own\(form). MACULA links it to"
    }

    static func doer(_ code: String, hebrew: Bool) -> Doer? {
        let code = code.trimmingCharacters(in: .whitespaces)
        if hebrew {
            let body = code.first == "H" || code.first == "A" ? String(code.dropFirst()) : code
            let parts = (body.components(separatedBy: "//").first ?? body).components(separatedBy: "/")
            guard let word = parts.first(where: { $0.first == "V" }).map(Array.init), word.count >= 3 else { return nil }
            let rest = Array(word.dropFirst(3))
            if "rs".contains(word[2]) { return rest.count >= 2 ? .number(plural: rest[1] == "p") : nil }
            guard let p = rest.first, "123".contains(p), rest.count >= 3 else { return nil }
            return .person(who(person: p, plural: rest[2] == "p", gender: rest[1]))
        }
        let pieces = (code.components(separatedBy: " + ").last ?? code).components(separatedBy: "-")
        guard pieces.first == "V", pieces.count >= 3 else { return nil }
        var tvm = Array(pieces[1])
        if tvm.first == "2" { tvm.removeFirst() }
        let form = Array(pieces[2])
        guard tvm.count == 3 else { return nil }
        if tvm[2] == "P" { return form.count >= 2 ? .number(plural: form[1] == "P") : nil }
        guard form.count == 2, "123".contains(form[0]) else { return nil }
        return .person(who(person: form[0], plural: form[1] == "P"))
    }

    /// "he, she or it", "all of you"… for a person and number.
    fileprivate static func who(person: Character, plural: Bool, gender: Character? = nil) -> String {
        switch (person, plural) {
        case ("1", false): return "I"
        case ("1", true): return "we"
        case ("2", false): return "you (one person)"
        case ("2", true): return "you (more than one)"
        case ("3", false):
            switch gender {
            case "m": return "he (or it)"
            case "f": return "she (or it)"
            default: return "he, she or it"
            }
        default: return "they"
        }
    }

    fileprivate static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    // MARK: - Greek

    enum Greek {
        static func explain(_ code: String) -> Explanation? {
            // A crasis ("CONJ + G1565=D-NSM") explains its main word, the last.
            let part = code.components(separatedBy: " + ").last?
                .replacingOccurrences(of: #"^G\d+[A-Z]?="#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces) ?? code
            let pieces = part.components(separatedBy: "-")
            guard let head = pieces.first else { return nil }
            let rest = Array(pieces.dropFirst())
            switch head {
            case "V": return verb(rest)
            case "N": return nominal("A noun", rest.first)
            case "A": return nominal("A describing word (an adjective)", rest.first)
            case "T": return nominal("The word “the”", rest.first)
            case "P", "F": return pronoun(rest.first)
            case "R": return nominal("A word that points back (“who”, “which”, “that”)", rest.first)
            case "D": return nominal("A pointing word (“this”, “that”)", rest.first)
            case "I", "Q": return nominal("A question word (“who?”, “what?”)", rest.first)
            case "X", "K", "C": return nominal("A pronoun", rest.first)
            case "S": return Explanation(headline: "A word saying whose it is (“my”, “your”, “our”).", detail: "", careful: nil)
            case "ADV": return Explanation(headline: "A word that says how, when or where.", detail: "", careful: nil)
            case "CONJ": return Explanation(headline: "A joining word (“and”, “but”, “for”…).", detail: "It links this to what comes before or after.", careful: nil)
            case "COND": return Explanation(headline: "An “if” word.", detail: "", careful: nil)
            case "PRT": return Explanation(headline: "A small word that adds force or a turn (“not”, “indeed”…).", detail: "", careful: nil)
            case "PREP": return Explanation(headline: "A linking word for place, time or relation (“in”, “into”, “from”…).", detail: "", careful: nil)
            case "INJ": return Explanation(headline: "An exclamation (“O!”, “look!”).", detail: "", careful: nil)
            default: return nil
            }
        }

        private static func verb(_ rest: [String]) -> Explanation? {
            // Tense, voice, mood ("PAM"; a second aorist "2AAI").
            guard var tvm = rest.first.map(Array.init) else { return nil }
            if tvm.first == "2" { tvm.removeFirst() }
            guard tvm.count == 3, "PIFARL".contains(tvm[0]), "AMPEDONQX".contains(tvm[1]), "ISOMNPR".contains(tvm[2]) else { return nil }
            let tense = tvm[0], voice = tvm[1], mood = tvm[2]
            let form = rest.count > 1 ? Array(rest[1]) : []
            // Deponents read as active ("middle in form, active in meaning" stays behind Grammar terms).
            let active = "ADNOQX".contains(voice)
            let passive = voice == "P"
            let either = voice == "E"
            let careful: Careful? = tense == "A" ? .aorist : nil

            switch mood {
            case "I":
                guard form.count == 2 else { return nil }
                let doer = PlainGrammar.who(person: form[0], plural: form[1] == "P")
                let head: String
                switch tense {
                case "P": head = "It says what is happening, or what is true."
                case "I": head = "It says what was going on, or kept happening."
                case "F": head = "It says what will happen."
                case "A": head = "It says what happened."
                case "R": head = "It says what has happened, and still stands."
                default: head = "It says what had happened, and stood then."
                }
                return Explanation(headline: head, detail: doing(doer, tense: tense, active: active, passive: passive, either: either), careful: careful,
                                   doerSentence: doing(doer, tense: tense, active: active, passive: passive, either: false))
            case "M", "R":
                let whom: String
                if form.count == 2 {
                    switch (form[0], form[1] == "P") {
                    case ("3", false): whom = "him, her or it"
                    case ("3", true): whom = "them"
                    case (_, true): whom = "all of you"
                    default: whom = "you (one person)"
                    }
                } else {
                    whom = "them"
                }
                let what = passive ? "It tells \(whom) to let it be done to them." : "It tells \(whom) to do it."
                let aspect = tense == "P" ? " Greek puts it as an ongoing action." : tense == "A" ? " Greek puts it as an action seen as a whole." : ""
                return Explanation(headline: "A command.", detail: what + aspect, careful: careful)
            case "S":
                return Explanation(headline: "Something that may happen.",
                                   detail: "Greek uses this form for what is possible, hoped for, or meant to happen (“so that…”, “if…”, “let us…”).",
                                   careful: careful)
            case "O":
                // A wish ("may it never be") or only a possibility ("how could I…?", Acts 8:31): the verse decides.
                return Explanation(headline: "Something wished for, or only possible.",
                                   detail: "Greek uses this rare form for a wish (“may it…”) or for what might be (“how could…?”).", careful: careful)
            case "N":
                return Explanation(headline: "The “to …” form.",
                                   detail: passive ? "It names the action being done to someone (“to be …”), often after another verb or to say what for."
                                                   : "It names the action itself (“to do it”), often after another verb (“began to…”) or to say what for.",
                                   careful: careful)
            default:  // participle
                let when: String
                switch tense {
                case "P": when = passive ? "having it done to them" : "doing it"
                case "A": when = passive ? "having had it done to them (the action seen as a whole)" : "having done it (the action seen as a whole)"
                case "R": when = passive ? "having had it done to them, and it still stands" : "having done it, and it still stands"
                case "F": when = passive ? "who will have it done to them" : "who will do it"
                default: when = "doing it"
                }
                let many = form.count == 3 && form[1] == "P"
                return Explanation(headline: "An “-ing” word: someone \(when), or “the one who …”.",
                                   detail: many ? "It describes more than one." : "",
                                   careful: careful)
            }
        }

        /// "He, she or it did it."
        private static func doing(_ doer: String, tense: Character, active: Bool, passive: Bool, either: Bool) -> String {
            let third = doer.hasPrefix("he") || doer.hasPrefix("she")
            let plain: String
            if passive {
                let to = object(doer)
                switch tense {
                case "P": plain = "It is done to \(to)."
                case "I": plain = "It was being done to \(to)."
                case "F": plain = "It will be done to \(to)."
                case "A": plain = "It was done to \(to)."
                case "R": plain = "It has been done to \(to), and it stands."
                default: plain = "It had been done to \(to)."
                }
                return plain
            }
            switch tense {
            case "P": plain = "\(PlainGrammar.capitalized(doer)) \(third ? "does" : "do") it."
            case "I": plain = "\(PlainGrammar.capitalized(doer)) \(third || doer == "I" ? "was" : "were") doing it."
            case "F": plain = "\(PlainGrammar.capitalized(doer)) will do it."
            case "A": plain = "\(PlainGrammar.capitalized(doer)) did it."
            case "R": plain = "\(PlainGrammar.capitalized(doer)) \(third ? "has" : "have") done it."
            default: plain = "\(PlainGrammar.capitalized(doer)) had done it."
            }
            if either { return plain + " (Greek’s form here can also mean it is done to them.)" }
            return plain
        }

        private static func object(_ doer: String) -> String {
            switch doer {
            case "I": "me"
            case "we": "us"
            case "they": "them"
            case let d where d.hasPrefix("he") || d.hasPrefix("she"): "him, her or it"
            default: doer
            }
        }

        private static func nominal(_ kind: String, _ form: String?) -> Explanation {
            let f = Array(form ?? "")
            // Pronouns lead with a person ("1NS"); the case is the first of the last three letters.
            let tail = f.count >= 2 ? Array(f.suffix(f.count >= 3 && "SP".contains(f[f.count - 2]) ? 3 : 2)) : f
            guard let c = tail.first, let role = role(c) else { return Explanation(headline: kind + ".", detail: "", careful: nil) }
            let many = tail.count > 1 && tail[1] == "P"
            return Explanation(headline: kind + ".", detail: "Its job here: \(role)." + (many ? " More than one." : ""), careful: nil)
        }

        private static func pronoun(_ form: String?) -> Explanation {
            let f = Array(form ?? "")
            if let p = f.first, "123".contains(p), f.count >= 3 {
                let plural = f.count >= 3 && f[f.count - (f.count >= 4 ? 2 : 1)] == "P"
                let stands = PlainGrammar.who(person: p, plural: plural)
                let job = role(f[1]).map { " Its job here: \($0)." } ?? ""
                return Explanation(headline: "A word standing for “\(stands)”.", detail: job.trimmingCharacters(in: .whitespaces), careful: nil)
            }
            return nominal("A word standing for someone already named (a pronoun)", form)
        }

        static func role(_ c: Character) -> String? {
            switch c {
            // The subject, or what the subject is said to be (John 1:1's "God"): case alone can't say which.
            case "N": "who or what the sentence is about, or what that is said to be"
            case "G": "“of …”: whose it is, where it comes from, or what kind"
            case "D": "“to”, “for”, “with” or “by …”"
            case "A": "the one it’s done to (the object), or where something goes"
            case "V": "someone spoken to directly"
            default: nil
            }
        }
    }

    // MARK: - Hebrew

    enum Hebrew {
        static func explain(_ code: String, english: String?) -> Explanation? {
            let aramaic = code.first == "A"
            let language = aramaic ? "Aramaic" : "Hebrew"
            let body = code.first == "H" || code.first == "A" ? String(code.dropFirst()) : code
            // Several words joined ("//") explain the first.
            let parts = (body.components(separatedBy: "//").first ?? body).components(separatedBy: "/").filter { !$0.isEmpty }
            guard let main = parts.firstIndex(where: { "NVAP".contains($0.first ?? " ") }) else {
                return parts.first.flatMap { small($0) }
            }
            let before = parts[..<main]
            let after = parts[(main + 1)...]
            let word = Array(parts[main])
            var notes: [String] = []
            for p in before {
                switch p.first {
                case "C": notes.append("With “and” in front.")
                case "R": notes.append(p.dropFirst().first == "d" ? "With “in/to/from the” in front." : "With a small word like “in”, “to” or “from” in front.")
                case "T":
                    switch p.dropFirst().first {
                    case "d": notes.append("With “the” in front.")
                    case "i": notes.append("With a question marker in front.")
                    default: break
                    }
                default: break
                }
            }
            for p in after where p.first == "S" {
                let s = Array(p)
                let infinitive = word.first == "V" && word.count > 2 && "ac".contains(word[2])
                if s.count >= 5, s[1] == "p", infinitive,
                   let doer = ending(person: s[2], gender: s[3], number: s[4], onVerb: false), let done = ending(person: s[2], gender: s[3], number: s[4], onVerb: true) {
                    // On an infinitive the ending names who does it or who it's done to (Genesis 2:4,
                    // "when they were created"): the sentence says which.
                    notes.append("The ending (“\(doer)” or “\(done)”) names who does it or who it’s done to.")
                } else if s.count >= 5, s[1] == "p", let ending = ending(person: s[2], gender: s[3], number: s[4], onVerb: word.first == "V") {
                    notes.append("The ending means “\(ending)”.")
                } else if s.count >= 2, s[1] == "d" {
                    notes.append("The ending means “toward”.")
                }
            }
            let joined = !notes.isEmpty
            let words = (english ?? "").split(whereSeparator: \.isWhitespace).count
            let oneWord: String? = joined && words > 1 ? "One \(language) word for “\(english!)”." : nil

            switch word.first {
            case "V":
                guard let v = verb(word, aramaic: aramaic) else { return nil }
                let detail = ([v.detail] + notes).filter { !$0.isEmpty }.joined(separator: " ")
                return Explanation(headline: oneWord ?? v.headline, detail: oneWord == nil ? detail : ([v.headline] + [detail]).joined(separator: " "), careful: nil,
                                   doerSentence: v.doerSentence)
            default:
                let kind: String
                switch word.first {
                case "A": kind = word.dropFirst().first == "c" ? "A number" : word.dropFirst().first == "o" ? "A number in order (“first”, “second”…)" : "A describing word (an adjective)"
                case "P": kind = "A word standing for someone (“he”, “this”, “who”…)"
                default:
                    if word.dropFirst().first == "p" { return Explanation(headline: "A name.", detail: notes.joined(separator: " "), careful: nil) }
                    kind = "A naming word (a noun)"
                }
                var detail = notes
                if word.count > 2 {
                    let rest = Array(word[2...])
                    // Plural in form: most often more than one, but not always (אֱלֹהִים, God, is plural in form).
                    if rest.contains(where: { $0 == "p" }) && rest.count >= 2 && rest[rest.count - 2] == "p" {
                        detail.insert(aramaic ? "Plural in form: usually more than one."
                                              : "Plural in form: usually more than one, though not always (Hebrew’s word for God is plural in form).", at: 0)
                    }
                    if rest.last == "d" && rest.count >= 2 && rest[rest.count - 2] == "d" { detail.insert("A pair (two).", at: 0) }
                    // Construct with no ending of its own: joined to the word after it.
                    if rest.last == "c", !notes.contains(where: { $0.hasPrefix("The ending") }) {
                        detail.append("Joined to the word after it: “… of …”.")
                    }
                }
                return Explanation(headline: oneWord ?? kind + ".", detail: detail.joined(separator: " "), careful: nil)
            }
        }

        /// A word that is only a particle, preposition or conjunction.
        private static func small(_ part: String) -> Explanation? {
            switch part.first {
            case "C": Explanation(headline: "A joining word (“and”, “but”…).", detail: "", careful: nil)
            case "R": Explanation(headline: "A small linking word (“in”, “to”, “from”…).", detail: "", careful: nil)
            case "D": Explanation(headline: "A word that says how, when or where.", detail: "", careful: nil)
            case "T":
                switch part.dropFirst().first {
                case "n": Explanation(headline: "A “not” word.", detail: "", careful: nil)
                case "o": Explanation(headline: "A marker showing what the action is done to.", detail: "It has no English word of its own.", careful: nil)
                case "i": Explanation(headline: "A question word.", detail: "", careful: nil)
                case "j": Explanation(headline: "An exclamation (“oh!”, “look!”).", detail: "", careful: nil)
                case "r": Explanation(headline: "A word that points back (“who”, “which”, “that”).", detail: "", careful: nil)
                default: Explanation(headline: "A small word that adds force or a turn.", detail: "", careful: nil)
                }
            default: nil
            }
        }

        private static func verb(_ word: [Character], aramaic: Bool) -> Explanation? {
            guard word.count >= 3 else { return nil }
            let stem = word[1], form = word[2]
            let rest = word.count > 3 ? Array(word[3...]) : []
            let headline: String
            switch form {
            case "p": headline = "A whole action or a state: often in the past (“he said”), sometimes now (“I know”)."
            case "q": headline = "“And …”: carrying a future or a command forward."
            case "i", "u": headline = "An unfinished action: going on, still to come, or what usually happens."
            case "w": headline = "“And then …”: the next step in the story."
            case "h": headline = "“Let me …” or “let us …”."
            case "j": headline = jussive(rest)
            case "v": headline = "A command."
            case "r": headline = "Someone doing it: “the one who …”."
            case "s": headline = "Someone or something it has been done to."
            case "a": headline = "The action itself, often to stress the verb (“surely …”)."
            case "c": headline = "The “to …” or “when …” form."
            default: return nil
            }
            var detail: [String] = []
            var doerSentence = ""
            if let s = stemNote(stem, aramaic: aramaic) { detail.append(s) }
            // Person, gender and number: who does it.
            if let p = rest.first, "123".contains(p), rest.count >= 3 {
                let doer = PlainGrammar.who(person: p, plural: rest[2] == "p", gender: rest[1])
                if form != "v" { doerSentence = "Who: \(doer)." }
                detail.append(form == "v" ? "It tells \(doer) to do it." : doerSentence)
            } else if form == "v", rest.count >= 2 {
                detail.append("It tells \(rest[1] == "p" ? "you (more than one)" : "you (one person)") to do it.")
            }
            return Explanation(headline: headline, detail: detail.joined(separator: " "), careful: nil, doerSentence: doerSentence)
        }

        /// What a stem says about who does the action, where it usually changes that (Niphal, the
        /// passive stems, Hithpael). The Piel's and the Hiphil's many uses (stronger, causing, or
        /// nothing an English reader would see: Genesis 8:15's "spoke") are left to the dictionary's
        /// meaning, which is given for this word already.
        /// "Let him …", "let her …", "let them …", "let me …", or to "you" a request (with "not", a
        /// command): the jussive said to or of whoever its person, gender and number name.
        private static func jussive(_ form: [Character]) -> String {
            let plural = form.count >= 3 && form[2] == "p"
            switch form.first {
            case "2": return "A request or, with “not”, a command: “do not …”."
            case "1": return plural ? "“Let us …”." : "“Let me …”."
            case "3":
                if plural { return "“Let them …” or “may they …”." }
                return form.count >= 2 && form[1] == "f" ? "“Let her …” or “may she …”." : "“Let him …” or “may he …”."
            default: return "“Let it …” or “may it …”: a wish or a mild command."
            }
        }

        private static func stemNote(_ stem: Character, aramaic: Bool) -> String? {
            if aramaic {
                switch stem {
                case "Q", "u", "i", "P", "M", "t", "v", "w": return "Its form usually has it done to the subject, or by the subject to itself."
                default: return nil
                }
            }
            switch stem {
            case "N": return "Its form usually has it happen to the subject, or the subject do it to itself."
            case "P", "O", "L", "K", "H", "Q": return "Its form usually has it done to the subject."
            case "t", "r", "f", "D", "w", "y", "z", "v": return "Its form usually has the subject do it to itself, or again and again."
            default: return nil
            }
        }

        /// What a pronoun ending means: "his", "your", "them"…
        private static func ending(person: Character, gender: Character, number: Character, onVerb: Bool) -> String? {
            let plural = number == "p"
            switch (person, plural) {
            case ("1", false): return onVerb ? "me" : "my"
            case ("1", true): return onVerb ? "us" : "our"
            case ("2", false): return onVerb ? "you" : "your"
            case ("2", true): return onVerb ? "you (all)" : "your (all of you)"
            case ("3", false): return gender == "f" ? (onVerb ? "her" : "her") : (onVerb ? "him" : "his")
            case ("3", true): return onVerb ? "them" : "their"
            default: return nil
            }
        }
    }
}
