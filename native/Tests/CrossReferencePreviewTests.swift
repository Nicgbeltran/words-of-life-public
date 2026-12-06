import SwiftData
import SwiftUI
import XCTest

/// A cross reference's own tap and preview (decision 106; the author, 2026-10-17: "I can just very
/// simply click a cross-reference verse, and then a small pop-up comes up with that verse and a
/// section, the way Logos does it", and "all the cross-reference verses I can highlight"): each
/// label in the margin is a link to its passage, the preview shows the verse inside its NASB
/// section, and the passage can be highlighted from it.
@MainActor
final class CrossReferencePreviewTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-xref-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    /// The commentary tab's folded band (lane Cross refs in the column): each label of its line is a
    /// link to its own passage; "+20 more" opens the whole list; the dots between are plain.
    func testEachLabelOfTheBandsLineIsALinkToItsPassage() throws {
        let rom = PassageLinks.url(PassageRef(book: "Romans", chapter: 6, verse: 14)).absoluteString
        let cor = PassageLinks.url(PassageRef(book: "2 Corinthians", chapter: 3, verse: 17, endVerse: 18)).absoluteString
        let links = ["Rom 6:14": rom, "2Cor 3:17–18": cor]
        let line = try XCTUnwrap(GlossLayout.referenceRows(["Rom 6:14", "2Cor 3:17–18"], total: 22, letters: 60, rows: 1).first)
        XCTAssertEqual(line, "Rom 6:14 · 2Cor 3:17–18 · +20 more")
        let row = CrossReferencePreview.linked(line, links: links)
        let runs: [(String, URL?)] = row.runs.map { (String(row[$0.range].characters), $0.link) }
        XCTAssertEqual(runs.map(\.0), ["Rom 6:14", " · ", "2Cor 3:17–18", " · ", "+20 more"])
        XCTAssertEqual(runs[0].1, URL(string: rom))
        XCTAssertNil(runs[1].1, "the dots aren't links")
        XCTAssertEqual(runs[2].1, URL(string: cor))
        XCTAssertEqual(runs[4].1, CrossReferencePreview.moreURL, "the count opens the list")
        // The link names the passage, a range too.
        let target = try XCTUnwrap(PassageLinks.target(of: try XCTUnwrap(runs[2].1)))
        XCTAssertEqual([target.passage.book, "\(target.passage.chapter)", "\(target.passage.verse ?? 0)", "\(target.passage.endVerse ?? 0)"],
                       ["2 Corinthians", "3", "17", "18"])
    }

    /// The section a verse sits in: from the heading at or before it to the verse before the next
    /// (that verse too where NASB begins the next section mid-verse); a section over 30 verses, or
    /// a chapter without headings, shows four verses either side instead.
    func testTheSectionAVerseSitsIn() {
        let headings = [
            NasbHeading(verse: 1, at: 0, kind: .section, text: "Believers Are Dead to Sin"),
            NasbHeading(verse: 15, at: 0, kind: .section, text: "Slaves of Righteousness"),
            NasbHeading(verse: 20, at: 7, kind: .section, text: "Mid-verse"),
            NasbHeading(verse: 1, at: 0, kind: .title, text: "A Psalm"),
        ]
        func section(_ verses: ClosedRange<Int>, _ h: [NasbHeading] = headings, last: Int = 23) -> [String] {
            let s = CrossReferencePreview.section(of: verses, headings: h, last: last)
            return ["\(s.from)", "\(s.to)", s.heading ?? "-"]
        }
        XCTAssertEqual(section(14...14), ["1", "14", "Believers Are Dead to Sin"])
        XCTAssertEqual(section(1...1), ["1", "14", "Believers Are Dead to Sin"], "the section's first verse")
        XCTAssertEqual(section(16...17), ["15", "20", "Slaves of Righteousness"], "a range; the next begins mid-verse 20")
        XCTAssertEqual(section(22...22), ["20", "23", "Mid-verse"], "to the chapter's end")
        XCTAssertEqual(section(10...10, [], last: 40), ["6", "14", "-"], "no headings: four verses either side")
        XCTAssertEqual(section(2...2, [], last: 40), ["1", "6", "-"])
        let long = [NasbHeading(verse: 1, at: 0, kind: .section, text: "Long")]
        XCTAssertEqual(section(20...20, long, last: 60), ["16", "24", "Long"], "a long section: four verses either side")
        // Section mode's two paragraphs: the passage's starts a verse before it, so it scrolls with context.
        XCTAssertEqual(CrossReferencePreview.split([false, false, false, true, false, false]), 2)
        XCTAssertEqual(CrossReferencePreview.split([true, false]), 0, "the passage first: nothing before")
        XCTAssertEqual(CrossReferencePreview.split([false, false]), 0, "no passage: one paragraph")
    }

    /// The preview's colours highlight the passage's whole verses as the reader's highlights are
    /// made (filed, undoable), recolour it, and take it off.
    func testHighlightingAPassageFromItsPreview() throws {
        let passage = Daily.Passage(book: "Example", chapter: 1, start: 2, end: 2)
        XCTAssertNil(model.passageHighlight(passage))
        model.highlightPassage(passage, color: "green")
        XCTAssertEqual(model.passageHighlight(passage), "green")
        let anchor = try XCTUnwrap(model.passageAnchor(passage))
        XCTAssertEqual(anchor.quote, "Another phrase of grace.")
        XCTAssertEqual(model.lastColor, "green")
        model.highlightPassage(passage, color: "blue")
        XCTAssertEqual(model.actions.marks(on: anchor).map(\.color), ["blue"], "recoloured, not a second highlight")
        model.removePassageHighlight(passage)
        XCTAssertNil(model.passageHighlight(passage))
        model.undoHighlight()
        XCTAssertEqual(model.passageHighlight(passage), "blue", "Undo highlight change brings it back")
        // A verse missing in the source, or a chapter the library hasn't, can't be highlighted.
        XCTAssertNil(model.passageAnchor(Daily.Passage(book: "Example", chapter: 1, start: 3, end: 3)))
        XCTAssertNil(model.passageAnchor(Daily.Passage(book: "Example", chapter: 9, start: 1, end: 1)))
        model.highlightPassage(Daily.Passage(book: "Example", chapter: 9, start: 1, end: 1), color: "gold")
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<Mark>()).count, 1)
    }
}
