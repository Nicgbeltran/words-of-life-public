import XCTest

/// Words saved while a source was read in the wrong encoding (lane Data honest: U+FFFD where the text
/// now has ’) still find their place once the source is read right, and only at equal lengths
/// (Model/ReplacementMatch.swift).
@MainActor
final class ReplacementMatchTests: XCTestCase {
    let book = Reading.BookID(kind: .classic, id: "made-up")

    func page(_ texts: [String]) -> Reading.Page {
        let p = texts.map { Reading.Paragraph(kind: .text, text: $0) }
        return Reading.Page(id: Reading.PageID(book: book, key: "x", number: 1), bookTitle: "B", author: "", title: "T", path: [],
                            paragraphs: p, previous: nil, next: nil, credit: "", sha256: Reading.hash(p))
    }

    func testTheRuleItself() {
        XCTAssertTrue(ReplacementMatch.equal("David\u{FFFD}s", "David\u{2019}s"))
        XCTAssertFalse(ReplacementMatch.equal("David\u{FFFD}s", "Davids"), "a length that changed never matches")
        XCTAssertFalse(ReplacementMatch.equal("David's", "David\u{2019}s"), "only a saved U+FFFD stands for another letter")
        XCTAssertEqual(ReplacementMatch.range(of: "\u{FFFD}s house", in: "In David\u{2019}s house." as NSString).location, 8)
    }

    func testANoteOrMarkFindsItsWordsAgain() throws {
        let old = page(["In David\u{FFFD}s house the lamp burned."])
        let anchor = try StudyActions.anchor(in: old.asChapter, start: 1, end: 1, startOffset: 3, endOffset: 10, resource: book.resource)
        XCTAssertEqual(anchor.quote, "David\u{FFFD}s")
        let fixed = page(["In David\u{2019}s house the lamp burned."])
        let found = try XCTUnwrap(Reading.locate(anchor, in: fixed), "the old exact match found nothing: the mark wasn't drawn")
        XCTAssertEqual([found.start, found.startOffset, found.endOffset], [1, 3, 10])
    }

    /// The data-safety review's case: an entry left in its old reading elsewhere on the page holds the
    /// same quote exactly, but the mark's own words before it say where it belongs.
    func testACopyOfTheOldReadingElsewhereNeverTakesTheMark() throws {
        let old = page(["Of God\u{FFFD}s word here.", "Then God\u{FFFD}s word again."])
        let anchor = try StudyActions.anchor(in: old.asChapter, start: 1, end: 1, startOffset: 3, endOffset: 8, resource: book.resource)
        let fixed = page(["Of God\u{2019}s word here.", "Then God\u{FFFD}s word again."])
        XCTAssertEqual(Reading.locate(anchor, in: fixed)?.start, 1)
    }

    func testInkFindsItsWordAgain() throws {
        let old = page(["The king\u{FFFD}s son went in. Then the king\u{FFFD}s servant came."])
        let anchor = try StudyActions.anchor(in: old.asChapter, start: 1, end: 1, startOffset: 4, endOffset: 10, resource: book.resource)
        XCTAssertEqual(anchor.quote, "king\u{FFFD}s")
        let fixed = page(["The king\u{2019}s son went in. Then the king\u{2019}s servant came."])
        XCTAssertEqual(Reading.locateExactly(anchor, in: fixed)?.startOffset, 4)
    }

    func testWritingFindsItsParagraphAgain() {
        let old = page(["Intro.", "Of Solomon\u{FFFD}s porch.", "Close."])
        let at = Reading.writingAnchor(paragraph: 2, in: old)
        XCTAssertEqual(Reading.paragraph(2, anchoredAt: at, in: page(["A heading", "Intro.", "Of Solomon\u{2019}s porch.", "Close."])), 3)
        XCTAssertNil(Reading.paragraph(2, anchoredAt: at, in: page(["Intro.", "Of Solomons porch.", "Close."])))
    }

    func testAClippingFindsItsParagraphAgain() {
        XCTAssertEqual(AppModel.clippingMatches(excerpt: "Jacob\u{FFFD}s well", words: ["Of the well.", "At Jacob\u{2019}s well he sat."]), [1])
    }
}
