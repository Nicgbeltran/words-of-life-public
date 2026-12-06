import XCTest

/// Links to free sites for a passage (LinksOut.swift); every book's address was checked against
/// the sites on 2026-10-05.
final class LinksOutTests: XCTestCase {
    func testAddressesForEachSite() {
        XCTAssertEqual(LinksOut.books.count, 66)
        XCTAssertEqual(LinksOut.blb.count, 66)
        XCTAssertEqual(LinksOut.blueLetterBible("Romans", 8, 28)?.absoluteString, "https://www.blueletterbible.org/nasb95/rom/8/28/")
        XCTAssertEqual(LinksOut.blueLetterBible("Song of Solomon", 2, 4)?.absoluteString, "https://www.blueletterbible.org/nasb95/sng/2/4/")
        XCTAssertEqual(LinksOut.enduringWord("1 Corinthians", 13)?.absoluteString, "https://enduringword.com/bible-commentary/1-corinthians-13/")
        XCTAssertEqual(LinksOut.enduringWord("Psalms", 23)?.absoluteString, "https://enduringword.com/bible-commentary/psalm-23/")
        // BibleProject covers some books in pairs or parts.
        XCTAssertEqual(LinksOut.bibleProject("Genesis", 12)?.absoluteString, "https://bibleproject.com/videos/genesis-12-50/")
        XCTAssertEqual(LinksOut.bibleProject("Exodus", 3)?.absoluteString, "https://bibleproject.com/videos/exodus-1-18/")
        XCTAssertEqual(LinksOut.bibleProject("2 Kings", 1)?.absoluteString, "https://bibleproject.com/videos/kings/")
        XCTAssertEqual(LinksOut.bibleProject("3 John", 1)?.absoluteString, "https://bibleproject.com/videos/1-3-john/")
        XCTAssertEqual(LinksOut.bibleProject("Romans", 8)?.absoluteString, "https://bibleproject.com/videos/romans/")
        XCTAssertNil(LinksOut.blueLetterBible("Example", 1, 1))
        XCTAssertEqual(LinksOut.links(book: "John", chapter: 3, verse: 16).map(\.title), ["Logos", "Blue Letter Bible", "Enduring Word", "BibleProject"])
    }

    /// The verses in Logos (decision 110): the Mac app's own scheme where Logos claims it, else ref.ly.
    func testLogosLinks() {
        XCTAssertEqual(LinksOut.logosBooks.count, 66)
        let prefix = LinksOut.logosInstalled ? "logosref:" : "https://ref.ly/logosref/"
        XCTAssertEqual(LinksOut.logos("Romans", 8, 28)?.absoluteString, prefix + "Bible.Ro8.28")
        XCTAssertEqual(LinksOut.logos("Romans", 8, 28, 30)?.absoluteString, prefix + "Bible.Ro8.28-30")
        XCTAssertEqual(LinksOut.logos("1 Corinthians", 13, 4, 4)?.absoluteString, prefix + "Bible.1Co13.4")
        XCTAssertEqual(LinksOut.logos("Song of Solomon", 2, 4)?.absoluteString, prefix + "Bible.So2.4")
        XCTAssertEqual(LinksOut.logos("Revelation", 22, 21)?.absoluteString, prefix + "Bible.Re22.21")
        XCTAssertNil(LinksOut.logos("Example", 1, 1))
    }
}
