import XCTest

/// A Greek or Hebrew form in plain English (lane word-study-learner): each code's sentences pinned,
/// and none of them leaning on a grammar word it doesn't explain, a code, or "once for all".
final class PlainGrammarTests: XCTestCase {
    private func line(_ code: String, hebrew: Bool = false, english: String? = nil) -> String {
        PlainGrammar.explain(code, hebrew: hebrew, english: english)?.line ?? "(none)"
    }

    func testGreekVerbs() {
        XCTAssertEqual(line("V-PAM-2P"), "A command. It tells all of you to do it. Greek puts it as an ongoing action.")
        XCTAssertEqual(line("V-AAM-2S"), "A command. It tells you (one person) to do it. Greek puts it as an action seen as a whole.")
        XCTAssertEqual(line("V-AAI-3S"), "It says what happened. He, she or it did it.")
        XCTAssertEqual(line("V-2AAI-3S"), "It says what happened. He, she or it did it.")
        XCTAssertEqual(line("V-PAI-1S"), "It says what is happening, or what is true. I do it.")
        XCTAssertEqual(line("V-API-3S"), "It says what happened. It was done to him, her or it.")
        XCTAssertEqual(line("V-RPI-3S"), "It says what has happened, and still stands. It has been done to him, her or it, and it stands.")
        XCTAssertEqual(line("V-IAI-3P"), "It says what was going on, or kept happening. They were doing it.")
        XCTAssertEqual(line("V-FAI-3P"), "It says what will happen. They will do it.")
        XCTAssertEqual(line("V-ADI-3S"), "It says what happened. He, she or it did it.", "a deponent reads as active")
        XCTAssertTrue(line("V-AAS-1P").hasPrefix("Something that may happen."))
        XCTAssertTrue(line("V-AAO-3S").hasPrefix("Something wished for, or only possible."))
        XCTAssertTrue(line("V-PAN").hasPrefix("The “to …” form."))
        XCTAssertEqual(line("V-PAP-NSM"), "An “-ing” word: someone doing it, or “the one who …”.")
        XCTAssertEqual(line("V-APP-NPM"), "An “-ing” word: someone having had it done to them (the action seen as a whole), or “the one who …”. It describes more than one.")
        XCTAssertTrue(line("V-PEI-3S").contains("can also mean it is done to them"))
    }

    func testTheAoristCarriesItsCaution() {
        XCTAssertEqual(PlainGrammar.explain("V-AAI-3S", hebrew: false)?.careful, .aorist)
        XCTAssertEqual(PlainGrammar.explain("V-AAM-2P", hebrew: false)?.careful, .aorist)
        XCTAssertNil(PlainGrammar.explain("V-PAM-2P", hebrew: false)?.careful)
        XCTAssertTrue(PlainGrammar.Careful.aorist.text.contains("doesn’t by itself mean it happened once for all"))
    }

    func testGreekNounsAndSmallWords() {
        XCTAssertEqual(line("N-NSF"), "A noun. Its job here: who or what the sentence is about, or what that is said to be.")
        XCTAssertEqual(line("N-APN"), "A noun. Its job here: the one it’s done to (the object), or where something goes. More than one.")
        XCTAssertEqual(line("N-GSM"), "A noun. Its job here: “of …”: whose it is, where it comes from, or what kind.")
        XCTAssertEqual(line("P-1NS"), "A word standing for “I”. Its job here: who or what the sentence is about, or what that is said to be.")
        XCTAssertEqual(line("T-NSM"), "The word “the”. Its job here: who or what the sentence is about, or what that is said to be.")
        XCTAssertEqual(line("CONJ + G1565=D-NSM"), "A pointing word (“this”, “that”). Its job here: who or what the sentence is about, or what that is said to be.", "a crasis explains its main word")
        XCTAssertTrue(line("PREP").hasPrefix("A linking word"))
    }

    func testHebrew() {
        XCTAssertEqual(line("HNcmsc/Sp3ms", hebrew: true, english: "His lovingkindness"), "One Hebrew word for “His lovingkindness”. The ending means “his”.")
        XCTAssertEqual(line("HNcmsa", hebrew: true, english: "kindness"), "A naming word (a noun).")
        let plural = "Plural in form: usually more than one, though not always (Hebrew’s word for God is plural in form)."
        XCTAssertEqual(line("HNcmpc", hebrew: true), "A naming word (a noun). \(plural) Joined to the word after it: “… of …”.")
        XCTAssertEqual(line("HTd/Ncmpa", hebrew: true, english: "the days"), "One Hebrew word for “the days”. \(plural) With “the” in front.")
        XCTAssertEqual(line("HVqp3ms", hebrew: true), "A whole action or a state: often in the past (“he said”), sometimes now (“I know”). Who: he (or it).")
        XCTAssertEqual(line("HVhi3ms", hebrew: true), "An unfinished action: going on, still to come, or what usually happens. Who: he (or it).")
        XCTAssertEqual(line("HVpv2mp", hebrew: true), "A command. It tells you (more than one) to do it.")
        XCTAssertEqual(line("HVNp3cp", hebrew: true), "A whole action or a state: often in the past (“he said”), sometimes now (“I know”). Its form usually has it happen to the subject, or the subject do it to itself. Who: they.")
        XCTAssertEqual(line("HVqi3ms/Sp1cs", hebrew: true, english: "he will save me"),
                       "One Hebrew word for “he will save me”. An unfinished action: going on, still to come, or what usually happens. Who: he (or it). The ending means “me”.")
        XCTAssertEqual(line("HC/Vqw3ms", hebrew: true, english: "Then he said"),
                       "One Hebrew word for “Then he said”. “And then …”: the next step in the story. Who: he (or it). With “and” in front.")
        XCTAssertEqual(line("HTo", hebrew: true), "A marker showing what the action is done to. It has no English word of its own.")
        XCTAssertEqual(line("HNpm", hebrew: true), "A name.")
        XCTAssertTrue(line("AVQp3ms", hebrew: true).contains("usually has it done to the subject"), "Aramaic stems too")
        XCTAssertEqual(line("", hebrew: true), "(none)")
    }

    /// Codex's review of the branch (2026-10-19): forms whose plain sentence claimed more than the
    /// form says. Each case is the verse it was found in.
    func testNoClaimTheFormCantMake() {
        // Acts 8:31, "how could I": a possibility, not a wish.
        XCTAssertFalse(line("V-PNO-1S").hasPrefix("A wish"))
        XCTAssertTrue(line("V-PNO-1S").contains("only possible"))
        // Hebrews 3:5, things "to be spoken": a future passive participle stays passive.
        XCTAssertTrue(line("V-FPP-GPN").contains("who will have it done to them"), line("V-FPP-GPN"))
        XCTAssertFalse(line("V-FPP-GPN").contains("about to"), "the future doesn't say how soon (Codex round 2)")
        // John 1:1, "the Word was God": the nominative isn't always the subject.
        XCTAssertTrue(line("N-NSM-T").contains("or what that is said to be"), line("N-NSM-T"))
        XCTAssertFalse(line("N-NSM-T").contains("(the subject)"))
        // Genesis 2:4, "when they were created": an infinitive's ending names the doer or the done-to.
        XCTAssertTrue(line("HR/VNcc/Sp3mp", hebrew: true).contains("(“their” or “them”) names who does it or who it’s done to"),
                      line("HR/VNcc/Sp3mp", hebrew: true))
        // Genesis 1:1, God: plural in form, one God.
        XCTAssertTrue(line("HNcmpa", hebrew: true).contains("Plural in form"))
        XCTAssertFalse(line("HNcmpa", hebrew: true).contains("More than one."))
        // Job 19:25, "I know": a perfect can be a present state.
        XCTAssertTrue(line("HVqp1cs", hebrew: true).contains("sometimes now"))
        XCTAssertFalse(line("HVqp1cs", hebrew: true).contains("finished"))
        // Genesis 15:1, "do not fear": a second-person jussive is said to "you".
        XCTAssertTrue(line("HVqj2ms", hebrew: true).hasPrefix("A request or, with “not”, a command"), line("HVqj2ms", hebrew: true))
        XCTAssertFalse(line("HVqj2ms", hebrew: true).contains("Let him"))
        // Exodus 5:9 (they), Genesis 24:51 (she): the jussive's pronoun agrees (Codex round 2).
        XCTAssertTrue(line("HVqj3mp", hebrew: true).hasPrefix("“Let them …”"), line("HVqj3mp", hebrew: true))
        XCTAssertTrue(line("HC/Vqj3fs", hebrew: true).contains("“Let her …”"), line("HC/Vqj3fs", hebrew: true))
        XCTAssertTrue(line("HVqj3ms", hebrew: true).hasPrefix("“Let him …”"))
        // Daniel 2:47: an Aramaic plural isn't given Hebrew's word for God as its example.
        XCTAssertFalse(line("ANcmpa", hebrew: true).contains("God"), line("ANcmpa", hebrew: true))
        // Genesis 8:15 "spoke" (Piel), Genesis 4:23 "listen" (Hiphil): the stem alone claims nothing.
        for code in ["Hc/Vpw3ms", "HVhv2fp"] {
            let said = line(code, hebrew: true)
            XCTAssertFalse(said.contains("stronger") || said.contains("causing"), "\(code): \(said)")
        }
    }

    /// Every sentence, for a spread of real codes, stays in plain words: no code, no unexplained
    /// grammar term, no "once for all" or "continually".
    func testNoJargonLeaks() {
        let greek = ["V-PAM-2P", "V-AAI-3S", "V-RPI-3S", "V-IMI-3P", "V-FPI-1S", "V-AAS-2P", "V-PAN", "V-AAN", "V-PAP-NSM", "V-RPP-GPM",
                     "V-AAO-3S", "N-NSF", "N-GPM", "N-DSN", "N-VSM", "A-ASM", "T-GPF", "P-2DP", "R-NSM", "D-ASN", "CONJ", "PRT-N", "PREP", "ADV"]
        let hebrew = ["HNcmsc/Sp3ms", "HNcfpa", "HR/Ncfsa", "HC/Vqw3ms", "HVqp3cp", "HVNi3ms", "HVhv2ms", "HVtrmsa", "HVqc", "HVqa",
                      "HTo", "HTn", "HAamsa", "HPp3ms", "HVpp3ms/Sp3fs"]
        let banned = ["aorist", "imperative", "indicative", "subjunctive", "optative", "participle", "infinitive", "nominative",
                      "genitive", "dative", "accusative", "vocative", "masculine", "feminine", "neuter", "singular",
                      "deponent", "qal", "niphal", "piel", "hiphil", "hithpael", "construct", "absolute", "suffix",
                      "once for all", "continually", "punctiliar"]
        for (code, isHebrew) in greek.map({ ($0, false) }) + hebrew.map({ ($0, true) }) {
            guard let e = PlainGrammar.explain(code, hebrew: isHebrew, english: "his word") else { return XCTFail("no explanation for \(code)") }
            let text = e.line.lowercased()
            for word in banned { XCTAssertFalse(text.contains(word), "\(code): “\(e.line)” says “\(word)”") }
            XCTAssertNil(e.line.range(of: #"[A-Z]-[A-Z0-9]|[GH]\d{3,}|\b[A-Z]{3,}\b"#, options: .regularExpression), "\(code): a code in “\(e.line)”")
        }
    }
    /// W1-87: who a verb's form says does it, for a word with no subject word of its own: a person and
    /// number for a finite verb ("we"), only singular or plural for a participle, nothing otherwise.
    func testWhoTheFormSaysDoesIt() {
        XCTAssertEqual(PlainGrammar.doer("V-PAI-1P", hebrew: false), .person("we"))
        XCTAssertEqual(PlainGrammar.doer("V-AAS-3S", hebrew: false), .person("he, she or it"))
        XCTAssertEqual(PlainGrammar.doer("V-APP-NPM", hebrew: false), .number(plural: true))
        XCTAssertEqual(PlainGrammar.doer("V-PAP-NSM", hebrew: false), .number(plural: false))
        XCTAssertNil(PlainGrammar.doer("V-AAN", hebrew: false))
        XCTAssertNil(PlainGrammar.doer("N-NSM", hebrew: false))
        XCTAssertEqual(PlainGrammar.doer("HVqp3ms", hebrew: true), .person("he (or it)"))
        XCTAssertEqual(PlainGrammar.doer("HC/Vqw1cp", hebrew: true), .person("we"))
        XCTAssertEqual(PlainGrammar.doer("HVqrmpa", hebrew: true), .number(plural: true))
        XCTAssertNil(PlainGrammar.doer("HNcmsa", hebrew: true))
        // The clause card's line says the form first, then what MACULA links, never "its subject is".
        XCTAssertEqual(PlainGrammar.impliedLine("ἔχομεν", grammar: "V-PAI-1P", hebrew: false),
                       "“ἔχομεν” has no subject word of its own; its form says “we”. MACULA links it to")
        XCTAssertEqual(PlainGrammar.impliedLine("δικαιωθέντες", grammar: "V-APP-NPM", hebrew: false),
                       "“δικαιωθέντες” has no subject word of its own; its form is plural. MACULA links it to")
        XCTAssertEqual(PlainGrammar.impliedLine("x", grammar: "", hebrew: false), "“x” has no subject word of its own. MACULA links it to")
    }
}
