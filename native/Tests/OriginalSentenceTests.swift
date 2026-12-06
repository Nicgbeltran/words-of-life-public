import XCTest

/// The Greek sentence a tapped word is in (decision 108): the chapter's words cut at SBLGNT's full
/// stops and question marks, a word SBLGNT hasn't kept with the words before it, each word printed
/// without STEPBible's own punctuation and with the English linked to it; and the column's panel
/// sized by shares of the column. Made-up words, none of them Scripture.
final class OriginalSentenceTests: XCTestCase {
    private func word(_ verse: Int, _ position: Int, _ original: String, hebrew: Bool = false) -> ReferenceData.Word {
        ReferenceData.Word(verse: verse, position: position, language: hebrew ? "H" : "G", original: original, translit: "",
                           gloss: "gloss \(verse).\(position)", strong: "G\(9000 + position)", grammar: "N-NSM", lemma: "", lexicalGloss: "")
    }

    /// Three made-up verses: one sentence in verse 1; a second running from verse 2 into verse 3,
    /// ending with a question; a third in verse 3.
    private var chapter: [Int: [ReferenceData.Word]] {
        [1: [word(1, 1, "ἀλφα"), word(1, 2, "βητα"), word(1, 3, "γαμμα.")],
         2: [word(2, 1, "δελτα"), word(2, 2, "εψιλον·"), word(2, 3, "ζητα")],
         3: [word(3, 1, "ητα"), word(3, 2, "θητα"), word(3, 3, "ιωτα"), word(3, 4, "καππα")]]
    }

    private var punctuation: [String: String] {
        ["1.1": " ", "1.2": ", ", "1.3": ". ", "2.1": " ", "2.2": "· ", "2.3": ", ", "3.1": "; ", "3.2": " ", "3.3": " ", "3.4": ". "]
    }

    func testTheChapterIsCutAtFullStopsAndQuestionMarksNotAtTheRaisedDot() {
        let sentences = OriginalSentences.split(chapter, punctuation: punctuation)
        XCTAssertEqual(sentences.map { $0.map(\.id) }, [["1.1", "1.2", "1.3"], ["2.1", "2.2", "2.3", "3.1"], ["3.2", "3.3", "3.4"]])
        // The Greek question mark (U+037E) ends one too.
        var greek = punctuation
        greek["3.1"] = "\u{037E} "
        XCTAssertEqual(OriginalSentences.split(chapter, punctuation: greek).count, 3)
    }

    func testAWordSBLGNTHasntStaysWithTheWordsBeforeItInItsVerse() {
        // A fifth word in verse 3 that only STEPBible's text has: no punctuation of its own.
        var words = chapter
        words[3]?.append(word(3, 5, "λαμβδα"))
        words[4] = [word(4, 1, "μυ"), word(4, 2, "νυ.")]
        var marks = punctuation
        marks["4.1"] = " "
        marks["4.2"] = ". "
        let sentences = OriginalSentences.split(words, punctuation: marks)
        XCTAssertEqual(sentences.map { $0.map(\.id) }.last, ["4.1", "4.2"])
        XCTAssertEqual(sentences.map { $0.map(\.id) }.dropLast().last, ["3.2", "3.3", "3.4", "3.5"],
                       "the word SBLGNT hasn't ends the sentence it follows, not begins the next")
    }

    func testWithoutPunctuationOrInHebrewEachVerseIsASentence() {
        XCTAssertEqual(OriginalSentences.split(chapter, punctuation: nil).map { $0.map(\.verse) }, [[1, 1, 1], [2, 2, 2], [3, 3, 3, 3]])
        let hebrew = [1: [word(1, 1, "אבג", hebrew: true), word(1, 2, "דהו׃", hebrew: true)], 2: [word(2, 1, "זחט׃", hebrew: true)]]
        XCTAssertEqual(OriginalSentences.split(hebrew, punctuation: ["1.1": " ", "1.2": "׃"]).count, 2)
    }

    func testEachWordIsPrintedWithSBLGNTsPunctuationAndItsEnglish() throws {
        var alignment = ChapterAlignment()
        alignment.verses[2] = [0: NasbWords.Link(position: 1, strong: "G9001", method: .here),
                               4: NasbWords.Link(position: 2, strong: "G9002", method: .elsewhere),
                               5: NasbWords.Link(position: 2, strong: "G9002", method: .elsewhere)]
        let sentence = try XCTUnwrap(OriginalSentences.sentence(containing: "3.1", words: chapter, punctuation: punctuation, alignment: alignment))
        XCTAssertEqual(sentence.pieces.map(\.id), ["2.1", "2.2", "2.3", "3.1"])
        XCTAssertEqual(sentence.first, 2)
        XCTAssertEqual(sentence.last, 3)
        XCTAssertEqual(sentence.label(book: "Example", chapter: 7), "Example 7:2–3")
        let second = try XCTUnwrap(sentence.piece("2.2"))
        XCTAssertEqual(second.text, "εψιλον", "STEPBible's raised dot is taken off the word")
        XCTAssertEqual(second.after, "·")
        XCTAssertEqual(second.english, [4, 5])
        XCTAssertEqual(sentence.piece("2.1")?.english, [0])
        XCTAssertEqual(sentence.piece("2.3")?.english, [], "no English word renders it")
        XCTAssertEqual(sentence.piece("3.1")?.after, ";")
        XCTAssertNil(OriginalSentences.sentence(containing: "9.9", words: chapter, punctuation: punctuation, alignment: nil))
    }

    func testAWordWithoutSBLGNTsPunctuationKeepsItsOwn() {
        XCTAssertEqual(OriginalSentences.bare("γέγονεν·"), "γέγονεν")
        XCTAssertEqual(OriginalSentences.trailing("γέγονεν·"), "·")
        XCTAssertEqual(OriginalSentences.bare("ἡμέρα.¶"), "ἡμέρα")
        XCTAssertEqual(OriginalSentences.trailing("ἡμέρα.¶"), ".¶")
        XCTAssertEqual(OriginalSentences.bare("λόγος"), "λόγος")
        let alone = [1: [word(1, 1, "ἀλφα"), word(1, 2, "βητα.")], 2: [word(2, 1, "γαμμα")]]
        let sentence = OriginalSentences.sentence(containing: "1.2", words: alone, punctuation: ["2.1": " "], alignment: nil)
        XCTAssertEqual(sentence?.pieces.map(\.id), ["1.1", "1.2"], "STEPBible's own full stop ends it")
        XCTAssertEqual(sentence?.piece("1.2")?.after, ".")
    }

    func testAPsalmsLabelNamesThePsalm() throws {
        let one = try XCTUnwrap(OriginalSentences.sentence(containing: "1.1", words: [1: [word(1, 1, "אבג", hebrew: true)]], punctuation: nil, alignment: nil))
        XCTAssertTrue(one.hebrew)
        XCTAssertEqual(one.label(book: "Psalms", chapter: 4), "Psalm 4:1")
        XCTAssertEqual(one.piece("1.1")?.text, "אבג")
        XCTAssertEqual(one.piece("1.1")?.after, "")
    }

    func testTheWordsPanelIsAShareOfTheColumnsHeight() {
        XCTAssertEqual(ReaderLayout.wordHeight(share: 0, column: 1000), 550, accuracy: 0.001)
        XCTAssertEqual(ReaderLayout.wordHeight(share: 0.05, column: 1000), 180, accuracy: 0.001, "the least share")
        XCTAssertEqual(ReaderLayout.wordHeight(share: 0.95, column: 1000), 800, accuracy: 0.001, "the most share")
        XCTAssertEqual(ReaderLayout.wordHeight(share: 0.3, column: 200), 120, accuracy: 0.001, "never under its floor")
        XCTAssertEqual(ReaderLayout.wordShare(height: 600, column: 1000), 0.6, accuracy: 0.001)
        XCTAssertEqual(ReaderLayout.wordShare(height: 5, column: 1000), ReaderLayout.wordLeast, accuracy: 0.001)
        XCTAssertEqual(ReaderLayout.wordShare(height: 600, column: 0), 0)
    }
}
