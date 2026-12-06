import XCTest

/// Your works, verse by verse (Model/VerseByVerse.swift, docs/lanes/verse-by-verse.md): comments go
/// under the verse they start on, in his order within a verse, the chapter as a whole last.
final class VerseByVerseTests: XCTestCase {
    private func work(_ id: String, _ entries: [OpenLibrary.ColumnEntry], overview: String? = nil) -> OpenLibrary.ChapterCommentary {
        OpenLibrary.ChapterCommentary(source: .init(id: id, kind: "commentary", name: id.capitalized, short: id, licence: ""),
                                      entries: entries, overview: overview, introduction: false, articles: [])
    }

    private func entry(_ verse: Int, _ last: Int, whole: Bool = false) -> OpenLibrary.ColumnEntry {
        .init(verse: verse, last: last, text: "on \(verse)–\(last)", doc: nil, sermon: nil, whole: whole)
    }

    func testCommentsGroupUnderTheVerseTheyStartOnInHisOrder() {
        let life = work("life", [entry(18, 19), entry(20, 20)])
        let macarthur = work("macarthur", [entry(18, 18), entry(19, 19), entry(22, 23)])
        let groups = VerseByVerse.groups([life, macarthur])
        XCTAssertEqual(groups.map(\.verse), [18, 19, 20, 22])
        // Verse 18: Life Application first (his order), its 18–19 kept whole under 18.
        XCTAssertEqual(groups[0].items.map(\.source.id), ["life", "macarthur"])
        XCTAssertEqual(groups[0].items[0].entry.last, 19)
        XCTAssertEqual(groups[1].items.map(\.source.id), ["macarthur"])
        // His order turned round turns each verse's round.
        XCTAssertEqual(VerseByVerse.groups([macarthur, life])[0].items.map(\.source.id), ["macarthur", "life"])
    }

    func testTheChapterAsAWholeComesLastAndWorksWithNothingLeaveNoGap() {
        let a = work("a", [entry(1, 999, whole: true), entry(3, 3)])
        let b = work("b", [])
        let c = work("c", [entry(2, 2), entry(1, 999, whole: true)])
        let groups = VerseByVerse.groups([a, b, c])
        XCTAssertEqual(groups.map(\.id), ["verse-2", "verse-3", "whole"])
        XCTAssertEqual(groups.last?.items.map(\.source.id), ["a", "c"])
        XCTAssertTrue(VerseByVerse.groups([b]).isEmpty)
    }

    func testTheVerseBeingReadFindsItsGroup() {
        let groups = VerseByVerse.groups([work("a", [entry(5, 5), entry(9, 12), entry(1, 999, whole: true)])])
        XCTAssertEqual(VerseByVerse.current(groups, verse: 10), "verse-9")
        XCTAssertEqual(VerseByVerse.current(groups, verse: 5), "verse-5")
        XCTAssertNil(VerseByVerse.current(groups, verse: 2))
        XCTAssertNil(VerseByVerse.current(groups, verse: nil))
    }

    /// Codex, round 1: Life Application has two Matthew 16:1 comments with the same span and opening
    /// words; each row still has its own identity.
    func testTwoCommentsAlikeKeepTheirOwnIDs() {
        let same = OpenLibrary.ColumnEntry(verse: 1, last: 1, text: "The Pharisees and Sadducees came, one thing", doc: nil, sermon: nil)
        var other = same
        other.text = "The Pharisees and Sadducees came, another"
        let items = VerseByVerse.groups([work("lasb", [same, other])])[0].items
        XCTAssertEqual(same.id, other.id, "the entries' own ids collide")
        XCTAssertEqual(Set(items.map(\.id)).count, 2)
    }

    /// Codex, round 1: Kretzmann on Isaiah 53 has an overview and no entries; it shows on the chapter
    /// as a whole, as a commentary tab shows it, and counts.
    func testAWorksOverviewShowsOnTheChapterAsAWhole() {
        let kretzmann = work("kretzmann", [], overview: "The suffering Servant.")
        let groups = VerseByVerse.groups([kretzmann, work("b", [entry(3, 3)])])
        XCTAssertEqual(groups.map(\.id), ["verse-3", "whole"])
        XCTAssertEqual(groups.last?.items.first?.entry.text, "The suffering Servant.")
        XCTAssertEqual(VerseByVerse.count(kretzmann), 1)
    }

    /// Codex, round 1: on 1 Chronicles 7 Life Application covers 14–29 and has 27 on its own; verse 28
    /// is in the comment that covers it, not the one that ended at 27.
    func testTheVerseBeingReadPrefersTheCommentCoveringIt() {
        let groups = VerseByVerse.groups([work("lasb", [entry(14, 29), entry(27, 27)])])
        XCTAssertEqual(VerseByVerse.current(groups, verse: 28), "verse-14")
        XCTAssertEqual(VerseByVerse.current(groups, verse: 27), "verse-27")
    }

    func testWorksAreReadInHisOrderOnceEachAndMissingOnesLeftOut() {
        var asked: [String] = []
        let found = VerseByVerse.works(["b", "gone", "a", "b"]) { id in
            asked.append(id)
            return id == "gone" ? nil : self.work(id, [])
        }
        XCTAssertEqual(found.map(\.source.id), ["b", "a"])
        XCTAssertEqual(asked, ["b", "gone", "a"])
    }
}
