import CoreGraphics
import XCTest

/// Lane reader-nav's pure rules (Model/ReaderNavigation.swift): the head's chapter title, the card
/// at a chapter's end, the scrolling reader's keys, a finger's target near a verse number, and the
/// passage picker's reading of a bare verse against the chapter being read.
final class ReaderNavLaneTests: XCTestCase {
    typealias Location = AppModel.Location

    // W1-74
    func testAPsalmIsTitledPsalm() {
        XCTAssertEqual(ReaderNavigation.chapterTitle("Psalms", 23), "Psalm 23")
        XCTAssertEqual(ReaderNavigation.chapterTitle("Romans", 8), "Romans 8")
        XCTAssertEqual(ReaderNavigation.chapterTitle("Proverbs", 3), "Proverbs 3")
    }

    // W1-75
    func testTheEndCardGoesOnToTheNextChapter() {
        let card = ReaderNavigation.endCard(here: Location(book: "Romans", chapter: 8), next: Location(book: "Romans", chapter: 9),
                                            readings: [], readToday: { _ in false })
        XCTAssertEqual(card.next, Location(book: "Romans", chapter: 9))
        XCTAssertNil(card.plan)
        XCTAssertEqual(ReaderNavigation.nextLabel(card.next!), "Next: Romans 9")
        XCTAssertFalse(ReaderNavigation.nextLabel(card.next!).hasPrefix("Next chapter:"), "the head's arrows own that name (UI tests)")
        XCTAssertEqual(ReaderNavigation.nextLabel(Location(book: "Psalms", chapter: 24)), "Next: Psalm 24")
        let last = ReaderNavigation.endCard(here: Location(book: "Revelation", chapter: 22), next: nil, readings: [], readToday: { _ in false })
        XCTAssertNil(last.next)
        XCTAssertFalse(last.shows, "the Bible's last chapter has nothing to go on to")
    }

    func testTheEndCardOffersMarkReadAndTheNextReadingOnAPlanReading() {
        let readings: [(plan: String, portion: Daily.Portion)] = [
            ("M'Cheyne", Daily.Portion(book: "Romans", chapter: 8, read: false)),
            ("M'Cheyne", Daily.Portion(book: "John", chapter: 4, read: false)),
            ("Psalms", Daily.Portion(book: "Psalms", chapter: 1, read: true))]
        let card = ReaderNavigation.endCard(here: Location(book: "Romans", chapter: 8), next: Location(book: "Romans", chapter: 9),
                                            readings: readings, readToday: { _ in false })
        XCTAssertEqual(card.plan, .init(read: false, nextReading: Location(book: "John", chapter: 4), nextPlan: "M'Cheyne"))
        XCTAssertEqual(ReaderNavigation.readingLabel(card.plan!), "Next in M'Cheyne: John 4")
        // Read today: the card says so and still offers the next reading.
        let read = ReaderNavigation.endCard(here: Location(book: "Romans", chapter: 8), next: nil,
                                            readings: readings, readToday: { $0 == Location(book: "Romans", chapter: 8) })
        XCTAssertEqual(read.plan, .init(read: true, nextReading: Location(book: "John", chapter: 4), nextPlan: "M'Cheyne"))
        // The last of today's readings: no next reading, Next chapter still.
        let lastOne = ReaderNavigation.endCard(here: Location(book: "John", chapter: 4), next: Location(book: "John", chapter: 5),
                                               readings: [("M'Cheyne", Daily.Portion(book: "John", chapter: 4, read: false))], readToday: { _ in false })
        XCTAssertEqual(lastOne.plan, .init(read: false, nextReading: nil, nextPlan: nil))
        XCTAssertEqual(lastOne.next, Location(book: "John", chapter: 5))
        // A chapter that isn't in today's plans has no plan part.
        XCTAssertNil(ReaderNavigation.endCard(here: Location(book: "Acts", chapter: 2), next: nil, readings: readings, readToday: { _ in false }).plan)
    }

    // Decision 4a
    func testTheScrollingReadersKeys() {
        func act(_ key: ReaderNavigation.Key, paged: Bool = false, typing: Bool = false, card: Bool = false, chapters: Bool = true) -> ReaderNavigation.KeyAction? {
            ReaderNavigation.keyAction(key, paged: paged, typing: typing, cardOpen: card, turnsChapters: chapters)
        }
        XCTAssertEqual(act(.right), .chapter(1))
        XCTAssertEqual(act(.left), .chapter(-1))
        XCTAssertEqual(act(.space), .page(1))
        XCTAssertEqual(act(.shiftSpace), .page(-1))
        XCTAssertNil(act(.right, typing: true), "a text field keeps its arrows")
        XCTAssertNil(act(.left, card: true), "the word card keeps its ← →")
        XCTAssertNil(act(.right, paged: true), "the paged reader keeps its page keys")
        XCTAssertNil(act(.right, chapters: false), "a book's page turns no chapters")
        XCTAssertEqual(act(.space, chapters: false), nil)
    }

    // W1-79
    func testAFingerNearAVerseNumberTakesIt() {
        let verse = CGRect(x: 100, y: 100, width: 6, height: 9)
        let note = CGRect(x: 200, y: 100, width: 5, height: 8)
        let candidates: [(rect: CGRect, target: String)] = [(verse, "verse"), (note, "note")]
        XCTAssertEqual(ReaderNavigation.nearTarget(CGPoint(x: 115, y: 104), among: candidates), "verse", "15 pt to its right")
        XCTAssertEqual(ReaderNavigation.nearTarget(CGPoint(x: 103, y: 120), among: candidates), "verse", "half a line under it")
        XCTAssertNil(ReaderNavigation.nearTarget(CGPoint(x: 140, y: 104), among: candidates), "farther than 22 pt from it")
        XCTAssertEqual(ReaderNavigation.nearTarget(CGPoint(x: 190, y: 104), among: candidates), "note")
        // Two in reach: the nearer.
        let close: [(rect: CGRect, target: String)] = [(CGRect(x: 100, y: 100, width: 6, height: 9), "a"), (CGRect(x: 120, y: 100, width: 6, height: 9), "b")]
        XCTAssertEqual(ReaderNavigation.nearTarget(CGPoint(x: 117, y: 104), among: close), "b")
    }

    // W1-10
    func testABareVerseIsReadAgainstTheChapterBeingRead() {
        let here = (book: "Romans", chapter: 8)
        XCTAssertEqual(PassagePicking.resolve("28", current: here), "Romans 8:28")
        XCTAssertEqual(PassagePicking.resolve(" 8:28 ", current: here), "Romans 8:28")
        XCTAssertEqual(PassagePicking.resolve("9:1-5", current: here), "Romans 9:1-5")
        XCTAssertEqual(PassagePicking.resolve("12:", current: here), "Romans 12:")
        XCTAssertEqual(PassagePicking.resolve("4", current: here), "Romans 8:4")
        // 1, 2 and 3 still begin a book's name ("1 John"), and words and books stay as typed.
        XCTAssertEqual(PassagePicking.resolve("1", current: here), "1")
        XCTAssertEqual(PassagePicking.resolve("2", current: here), "2")
        XCTAssertEqual(PassagePicking.resolve("jn 3", current: here), "jn 3")
        XCTAssertEqual(PassagePicking.resolve("love", current: here), "love")
        XCTAssertEqual(PassagePicking.resolve("28", current: nil), "28")
        // A verse the chapter hasn't: that chapter of the book, while the book has it (Romans has 16).
        XCTAssertEqual(PassagePicking.resolve("12", current: (book: "Romans", chapter: 16), lastVerse: 27, chapters: 16), "Romans 16:12")
        XCTAssertEqual(PassagePicking.resolve("40", current: (book: "Romans", chapter: 8), lastVerse: 39, chapters: 16), "40")
        XCTAssertEqual(PassagePicking.resolve("14", current: (book: "Romans", chapter: 8), lastVerse: 39, chapters: 16), "Romans 8:14")
        XCTAssertEqual(PassagePicking.resolve("119", current: (book: "Psalms", chapter: 23), lastVerse: 6, chapters: 150), "Psalms 119")
    }
}
