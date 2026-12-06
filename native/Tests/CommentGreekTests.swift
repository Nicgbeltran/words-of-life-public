import XCTest

/// The Greek in commentaries' notes, natively: the same cases as tests/commentGreek.test.ts.
/// Made-up verses holding single words; no Scripture text.
final class CommentGreekTests: XCTestCase {
    typealias W = CommentGreek.Word
    let chapter: [(verse: Int, words: [CommentGreek.Word])] = [
        (1, [W(original: "ὅτι", strong: "G3754", lemma: "ὅτι"), W(original: "Ἡρῴδου", strong: "G2264G", lemma: "Ἡρῴδης")]),
        (2, [W(original: "ἔδωκεν", strong: "G1325", lemma: "δίδωμι"), W(original: "τῷ", strong: "G3588", lemma: "ὁ")]),
        (3, [W(original: "λόγος", strong: "G3056", lemma: "λόγος"), W(original: "δι’", strong: "G1223", lemma: "διά")]),
    ]

    func testFoldingWithoutMarks() {
        XCTAssertEqual(CommentGreek.fold("Ἡρῴδου"), "ηρωιδου")
        XCTAssertEqual(CommentGreek.fold("λόγος"), CommentGreek.fold("ΛΟΓΟΣ"))
        XCTAssertEqual(CommentGreek.fold("τῷ"), "τωι")
        XCTAssertEqual(CommentGreek.fold("δι’"), "δι")
        XCTAssertEqual(CommentGreek.fold("δι᾽"), "δι")  // the Greek text's koronis
        XCTAssertEqual(CommentGreek.fold("κατακρινῶν;"), "κατακρινων")  // its punctuation
        XCTAssertEqual(CommentGreek.folds("σῴζω"), ["σωιζω", "σωζω"])  // found with its subscript written out, or without
    }

    func testWordsCitedFromOutsideTheVerses() {
        let lexicon = CommentGreek.lexiconIndex([("G5590", "ψυχή"), ("G0730", "ἄρρην, ἄρσην"), ("G0686", "ἄρα"), ("G0687", "ἆρα"),
                                                 ("G2424G", "Ἰησοῦς"), ("G2424H", "Ἰησοῦς"), ("G0697", "Ἄρειος Πάγος"),
                                                 ("G0622", "ἀπόλλυμι"), ("G4982", "σῴζω")])
        XCTAssertEqual(CommentGreek.findCited(lexicon, "ψυχη")?.strong, "G5590")
        XCTAssertEqual(CommentGreek.findCited(lexicon, "ἄρσην")?.strong, "G0730")  // each listed form
        XCTAssertNil(CommentGreek.findCited(lexicon, "αρα"))  // ἄρα or ἆρα: can't say which
        XCTAssertEqual(CommentGreek.findCited(lexicon, "Ιησους")?.strong, "G2424G")  // two meanings of one number
        XCTAssertEqual(CommentGreek.findCited(lexicon, "απολλυμ")?.strong, "G0622")  // Robertson's lost iota
        XCTAssertEqual(CommentGreek.findCited(lexicon, "σωζω")?.strong, "G4982")  // his bare subscript
        XCTAssertNil(CommentGreek.findCited(lexicon, "ψυχης"))  // a form the text doesn't have
        XCTAssertNil(CommentGreek.findCited(lexicon, "Πάγος"))  // a two-word name isn't a word
        // Forms found elsewhere in the New Testament, after the dictionary forms; a spelling of two words is left out.
        let forms = CommentGreek.lexiconIndex([("G5590", "ψυχή"), ("G3778", "οὗτος"), ("G0846", "αὐτός")],
                                              forms: [("ψυχῆς", "G5590"), ("αὕτη", "G3778"), ("αὐτή", "G0846"), ("ψυχή", "G5590")])
        XCTAssertEqual(CommentGreek.findCited(forms, "ψυχης"), W(original: "ψυχῆς", strong: "G5590", lemma: "ψυχή"))
        XCTAssertNil(CommentGreek.findCited(forms, "αυτη"))
        // The shown text: the verses' word first, else the lexicon's.
        let shown = CommentGreek.attributed("Of οτ and ψυχη and νους.", source: "robertson",
                                            index: CommentGreek.index(chapter, from: 1, to: 1), lexicon: lexicon)
        let links = shown.runs.compactMap { run in run.link.flatMap(CommentGreek.word(from:)).map { (String(shown[run.range].characters), $0.strong) } }
        XCTAssertEqual(links.map(\.0), ["οτ", "ψυχη"])
        XCTAssertEqual(links.map(\.1), ["G3754", "G5590"])
    }

    func testGreekSplitFromEnglish() {
        XCTAssertEqual(CommentGreek.pieces("Loved (ηγαπησεν). Of αγαπαω· the verb"), [
            .init(text: "Loved ("), .init(text: "ηγαπησεν", greek: true), .init(text: "). Of "),
            .init(text: "αγαπαω", greek: true), .init(text: "· the verb"),
        ])
        XCTAssertTrue(CommentGreek.hasGreek("x (λόγος)"))
        XCTAssertFalse(CommentGreek.hasGreek("Verse 15. Made up."))
    }

    func testWordsFoundInTheNotesVerses() {
        let first = CommentGreek.index(chapter, from: 1, to: 2)
        XCTAssertEqual(CommentGreek.find(first, "Ἡρωιδου")?.strong, "G2264G")  // Robertson's adscript
        XCTAssertEqual(CommentGreek.find(first, "οτ")?.strong, "G3754")  // Robertson's lost final iota
        XCTAssertEqual(CommentGreek.find(first, "διδωμ")?.strong, "G1325")  // the dictionary form, its iota lost
        XCTAssertEqual(CommentGreek.find(first, "τῷ")?.strong, "G3588")
        XCTAssertEqual(CommentGreek.find(first, "εδωκε")?.strong, "G1325")  // without the movable ν
        XCTAssertNil(CommentGreek.find(first, "εδωκα"))
        XCTAssertNil(CommentGreek.find(first, "λόγος"))  // verse 3 isn't in this note's verses
        XCTAssertEqual(CommentGreek.find(CommentGreek.index(chapter, from: 3, to: 3), "δι")?.strong, "G1223")
    }

    func testWordStudyHeadings() {
        XCTAssertEqual(CommentGreek.catchword("vincent", "Made up (λόγος)\nA note.").map { [$0.head, $0.rest] }, ["Made up (λόγος)", "\nA note."])
        XCTAssertNil(CommentGreek.catchword("vincent", "A note with no heading."))
        XCTAssertEqual(CommentGreek.catchword("robertson", "Made up (λογος). A note (on λογος).").map { [$0.head, $0.rest] },
                       ["Made up (λογος)", ". A note (on λογος)."])
        XCTAssertNil(CommentGreek.catchword("robertson", "Verse 15. Made up (and English)."))
        XCTAssertNil(CommentGreek.catchword("barnes", "Made up (λόγος)\nA note."))
    }

    /// MacArthur's study notes: each paragraph's headword (its first line) bold, run into what follows.
    func testStudyNoteHeadwords() {
        XCTAssertEqual(CommentGreek.catchword("macarthur", "Made up.\nA note.").map { [$0.head, $0.rest] }, ["Made up.", "\nA note."])
        let shown = CommentGreek.attributed("A made-up lead with no headword.\n\nFirst words.\nWhat they mean.\n\nsecond\nruns on.",
                                            source: "macarthur")
        XCTAssertEqual(String(shown.characters), "A made-up lead with no headword.\n\nFirst words. What they mean.\n\nsecond runs on.")
        let bold = shown.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(shown[$0.range].characters) }
        XCTAssertEqual(bold, ["First words.", "second"])
    }

    /// The text the views show: the heading bold, a Greek word of the verses a link to its study.
    func testTheShownText() throws {
        let shown = CommentGreek.attributed("Made up (λογος). A note.\n\nMore on ηρωιδου.", source: "robertson",
                                            index: CommentGreek.index(chapter, from: 1, to: 3))
        XCTAssertEqual(String(shown.characters), "Made up (λογος). A note.\n\nMore on ηρωιδου.")
        let links = shown.runs.compactMap { run in run.link.map { (String(shown[run.range].characters), $0) } }
        XCTAssertEqual(links.map(\.0), ["λογος", "ηρωιδου"])
        XCTAssertEqual(CommentGreek.word(from: links[0].1)?.strong, "G3056")
        XCTAssertEqual(CommentGreek.word(from: links[1].1)?.name, "Ἡρῴδου")
        let bold = shown.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(shown[$0.range].characters) }.joined()
        XCTAssertEqual(bold, "Made up (λογος)")
        // Another commentary's text stays plain, its Greek unlinked without the verses' words.
        let plain = CommentGreek.attributed("Made up (λογος)\nA note.", source: "barnes")
        XCTAssertTrue(plain.runs.allSatisfy { $0.link == nil && $0.inlinePresentationIntent == nil })
    }
    /// W1-94: Hebrew in a commentary (Keil & Delitzsch) is marked and linked as Greek is: points,
    /// dagesh and final letters folded, the morpheme slashes of the word data ignored, a maqaf between
    /// two words. Made-up single words, no Scripture text.
    func testHebrewIsMarkedAndLinkedLikeGreek() {
        XCTAssertEqual(CommentGreek.fold("הָ/אָֽרֶץ"), "הארצ")
        XCTAssertEqual(CommentGreek.fold("בּרא"), "ברא")
        XCTAssertEqual(CommentGreek.fold("מֶלֶךְ"), "מלכ")
        XCTAssertTrue(CommentGreek.hasGreek("the verb בּרא"))
        XCTAssertEqual(CommentGreek.pieces("of בּרא־ארץ."), [
            .init(text: "of "), .init(text: "בּרא", greek: true), .init(text: "־"), .init(text: "ארץ", greek: true), .init(text: "."),
        ])
        let verses: [(verse: Int, words: [W])] = [(1, [W(original: "בָּרָ֣א", strong: "H1254A", lemma: "בָּרָא"),
                                                         W(original: "הָ/אָֽרֶץ", strong: "H0776G", lemma: "אֶרֶץ")])]
        let lexicon = CommentGreek.lexiconIndex([("H8414", "תֹּהוּ"), ("H1697", "דָּבָר"), ("H1696", "דָּבַר")])
        let shown = CommentGreek.attributed("Made up: בּרא, ארץ and הארץ, then תּהו; דבר is two words; מלך isn't here.",
                                            source: "keil-delitzsch", index: CommentGreek.index(verses, from: 1, to: 1), lexicon: lexicon)
        let links = shown.runs.compactMap { run in run.link.flatMap(CommentGreek.word(from:)).map { (String(shown[run.range].characters), $0.strong) } }
        XCTAssertEqual(links.map(\.0), ["בּרא", "ארץ", "הארץ", "תּהו"])
        XCTAssertEqual(links.map(\.1), ["H1254A", "H0776G", "H0776G", "H8414"])
    }
}
