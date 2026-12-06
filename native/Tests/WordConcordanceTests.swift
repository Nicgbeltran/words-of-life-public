import XCTest

/// The redesigned word study's concordance and what's beside it (Model/WordConcordance.swift,
/// docs/redesign.md › The word study): the English underlined only where the NASB95 verse has the
/// same words, Every use's orders, the forms, the ring's arcs, the header's part of speech and
/// spread, and Vincent's and Robertson's paragraphs on the word. Made-up verses and notes.
final class WordConcordanceTests: XCTestCase {
    private let places = [ReferenceData.Place(book: "Acts", chapter: 26, verse: 5), .init(book: "Romans", chapter: 8, verse: 29),
                          .init(book: "Romans", chapter: 11, verse: 2), .init(book: "1 Peter", chapter: 1, verse: 20),
                          .init(book: "2 Peter", chapter: 3, verse: 17)]

    func testTheEnglishIsUnderlinedOnlyWhereTheVerseHasThoseWords() throws {
        let parts = try XCTUnwrap(WordConcordance.underline("foreknew", in: "For those whom He foreknew, He also chose"))
        XCTAssertEqual([parts.before, parts.words, parts.after], ["For those whom He ", "foreknew", ", He also chose"])
        XCTAssertNotNil(WordConcordance.underline("have known", in: "since they have  known about me"))
        XCTAssertNil(WordConcordance.underline("know", in: "they have known about me"))  // whole words only
        XCTAssertEqual(WordConcordance.underline("Lord", in: "the LORD is near")?.words, "LORD")
        XCTAssertNil(WordConcordance.underline("already know", in: "knowing this beforehand"))  // never a guess
        XCTAssertNil(WordConcordance.underline("", in: "words"))
    }

    /// W1-88: a verse with the same English twice lights the words linked to this word's place, not the
    /// first match (φιλέω's study lit the "love" that renders ἀγαπάω). Made-up verse.
    func testTheLinkedWordsAreLitNotTheFirstMatch() throws {
        let verse = "Do you love me? I love you, and well-being too."
        let parts = try XCTUnwrap(WordConcordance.lit(verse, nasbWords: [5]))
        XCTAssertEqual([parts.before, parts.words, parts.after], ["Do you love me? I ", "love", " you, and well-being too."])
        XCTAssertEqual(WordConcordance.lit(verse, nasbWords: [4, 5])?.words, "I love")  // a run of linked words
        XCTAssertEqual(WordConcordance.lit(verse, nasbWords: [8])?.words, "well-being")  // the builder's words
        XCTAssertNil(WordConcordance.lit(verse, nasbWords: []))
        XCTAssertNil(WordConcordance.lit(verse, nasbWords: [40]))  // past the verse: nothing guessed
    }

    func testEveryUseInItsOrders() {
        let rendered = ["Acts 26:5": ["known"], "Romans 8:29": ["foreknew"], "Romans 11:2": ["foreknew"], "1 Peter 1:20": ["known"],
                        "2 Peter 3:17": ["already know"]]
        XCTAssertEqual(WordConcordance.ordered(places, by: .book).map(\.id), places.map(\.id))
        XCTAssertEqual(WordConcordance.ordered(places, by: .rendering, rendered: rendered, renderings: ["foreknew", "known", "already know"]).map(\.id),
                       ["Romans 8:29", "Romans 11:2", "Acts 26:5", "1 Peter 1:20", "2 Peter 3:17"])
        XCTAssertEqual(WordConcordance.ordered(places, by: .here, here: .init(book: "Romans", chapter: 11, verse: 2)).map(\.id),
                       ["Romans 11:2", "Romans 8:29", "Acts 26:5", "1 Peter 1:20", "2 Peter 3:17"])
        XCTAssertEqual(WordConcordance.ordered(places, by: .here).map(\.id), places.map(\.id))
        // Each verse's renderings from the BSB's breakdown, a time with no word of its own left out.
        let breakdown = Renderings.breakdown([("foreknew", .init(book: "Romans", chapter: 8, verse: 29)),
                                              ("have known", .init(book: "Acts", chapter: 26, verse: 5)),
                                              ("-", .init(book: "Acts", chapter: 26, verse: 5))], order: ["Acts": 44, "Romans": 45])
        let byPlace = WordConcordance.renderedByPlace(breakdown)
        XCTAssertEqual(byPlace["Acts 26:5"], ["known"])
        XCTAssertEqual(byPlace["Romans 8:29"], ["foreknew"])
        XCTAssertEqual(WordConcordance.glosses("foreknew | known | foreknew"), ["foreknew", "known"])
    }

    func testFormsByTheirGrammar() {
        let uses = [ReferenceData.Use(book: "Acts", chapter: 26, verse: 5, position: 3, original: "προγινώσκοντες", grammar: "V-PAP-NPM"),
                    .init(book: "Romans", chapter: 8, verse: 29, position: 4, original: "προέγνω", grammar: "V-2AAI-3S"),
                    .init(book: "Romans", chapter: 11, verse: 2, position: 7, original: "προέγνω", grammar: "V-2AAI-3S"),
                    .init(book: "2 Peter", chapter: 3, verse: 17, position: 5, original: "προγινώσκοντες", grammar: "V-PAP-NPM"),
                    .init(book: "1 Peter", chapter: 1, verse: 20, position: 1, original: "προεγνωσμένου", grammar: "V-RPP-GSM")]
        let forms = WordConcordance.forms(uses)
        XCTAssertEqual(forms.map(\.grammar), ["V-PAP-NPM", "V-2AAI-3S", "V-RPP-GSM"])  // most used first, ties as first met
        XCTAssertEqual(forms.map(\.count), [2, 2, 1])
        XCTAssertEqual(forms[1].spelling, "προέγνω")
        XCTAssertEqual(WordConcordance.formsByPlace(uses)["Romans 8:29"], ["προέγνω"])
        let shared = WordConcordance.sharedParsing(["verb, aorist active indicative, third person singular",
                                                    "verb, present active participle, nominative plural masculine"])
        XCTAssertEqual(shared.common, "verb")
        XCTAssertEqual(WordConcordance.parsing("verb, aorist active indicative, third person singular", without: shared.groups),
                       "aorist active indicative, third person singular")
        XCTAssertEqual(WordConcordance.sharedParsing(["verb"]).common, "")
    }

    func testTheRingsArcs() {
        let arcs = WordConcordance.arcs([2, 2, 1])
        XCTAssertEqual(arcs.count, 3)
        XCTAssertEqual(arcs[0].start, 0.006, accuracy: 1e-9)
        XCTAssertEqual(arcs[2].end, 0.994, accuracy: 1e-9)
        XCTAssertEqual(WordConcordance.arcs([5]), [.init(start: 0, end: 1)])
        XCTAssertEqual(WordConcordance.arcs([0, 0]), [.init(start: 0, end: 0), .init(start: 0, end: 0)])
        let tiny = WordConcordance.arcs([999, 1])
        XCTAssertGreaterThan(tiny[1].end, tiny[1].start)  // one time in a thousand still shows
    }

    func testTheHeader() {
        XCTAssertEqual(WordConcordance.partOfSpeech("G:V"), "verb")
        XCTAssertEqual(WordConcordance.partOfSpeech("G:N-F"), "noun, feminine")
        XCTAssertEqual(WordConcordance.partOfSpeech("H:N-Pr-M"), "proper noun")
        XCTAssertEqual(WordConcordance.partOfSpeech("G:P"), "pronoun")
        XCTAssertNil(WordConcordance.partOfSpeech("H:P"))  // a code not known here says nothing
        XCTAssertNil(WordConcordance.partOfSpeech(""))
        XCTAssertEqual(WordConcordance.shortReference(book: "1 Peter", chapter: 1, verse: 20), "1 Pet 1:20")
        XCTAssertEqual(WordConcordance.shortReference(book: "Romans", chapter: 8, verse: 29), "Rom 8:29")
        XCTAssertEqual(WordConcordance.shortReference(book: "Psalms", chapter: 3, verse: 0), "Ps 3:title")
        let testaments = ["Acts": "NT", "Romans": "NT", "Genesis": "OT"]
        XCTAssertEqual(WordConcordance.spread(["Acts", "Romans"], testaments: testaments), "NT only")
        XCTAssertEqual(WordConcordance.spread(["Genesis"], testaments: testaments), "OT only")
        XCTAssertEqual(WordConcordance.spread(["Genesis", "Acts"], testaments: testaments), "OT and NT")
        XCTAssertNil(WordConcordance.spread(["Nowhere"], testaments: testaments))
    }

    func testWordStudyCommentariesOnTheWord() {
        let vincent = "For whom He did foreknow (ὅτι οὓς προέγνω)\nA made-up note.\n\nPredestinate (προώρισεν)\nAnother."
        XCTAssertEqual(WordConcordance.paragraphs(vincent, source: "vincent", forms: ["προέγνω"]),
                       ["For whom He did foreknow (ὅτι οὓς προέγνω)\nA made-up note."])
        XCTAssertEqual(WordConcordance.paragraphs(vincent, source: "vincent", forms: ["λόγος"]), [])
        // Robertson writes his Greek without accents.
        XCTAssertEqual(WordConcordance.paragraphs("Foreknew (προεγνω). A made-up note.\n\nVerse 30. More (and English).",
                                                  source: "robertson", forms: ["προέγνω"]).count, 1)
        XCTAssertEqual(WordConcordance.paragraphs(vincent, source: "barnes", forms: ["προέγνω"]), [])  // not a word study
        // Its references become links, its words stay as they were.
        let books: [(name: String, chapters: Int)] = [("Acts", 28), ("Romans", 16), ("1 Peter", 5), ("2 Peter", 3)]
        let linked = WordConcordance.linkingPassages(AttributedString("Five times: Acts 26:5; 1 Pet. 1:20. Did foreknow."), books: books)
        let links = linked.runs.compactMap { run in run.link.map { _ in String(linked[run.range].characters) } }
        XCTAssertEqual(links.first, "Acts 26:5")
        XCTAssertEqual(String(linked.characters), "Five times: Acts 26:5; 1 Pet. 1:20. Did foreknow.")
    }
}
