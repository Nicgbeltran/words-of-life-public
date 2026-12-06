import XCTest

/// The study column (docs/redesign.md › The study column; Model/StudyColumn.swift): Barnes in full's
/// lemma heads and links (CommentaryText), the tabs' labels, the commentary's verse stepped, and the
/// research tabs. The verse and the notes here are made up, not any work's text.
final class StudyColumnTests: XCTestCase {
    let quoted = CommentaryText.Quoted(["And we know that all things work together for good to them that love God"])

    func testLemmaHeadsAreTheVersesOwnWordsAndStartParagraphs() {
        let text = "Verse 28. And we know. This verse brings comfort, a made-up note. All things. Trials and griefs, made up. "
            + "Work together for good. They help each other.\n\nTo them that love God. A last made-up word."
        let paragraphs = CommentaryText.paragraphs(text, source: "made-up", quoted: quoted)
        XCTAssertEqual(paragraphs.map(\.head), ["Verse 28. And we know.", "All things.", "Work together for good.", "To them that love God."])
        XCTAssertEqual(paragraphs.map(\.rest), [" This verse brings comfort, a made-up note.", " Trials and griefs, made up.",
                                                " They help each other.", " A last made-up word."])
        // Nothing added or taken away: only broken where a head starts.
        let words = { (s: String) in s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        XCTAssertEqual(words(paragraphs.map { $0.head + $0.rest }.joined(separator: " ")), words(text))
    }

    func testJFBsHeadsAndWhatIsNoHead() {
        let jfb = CommentaryText.paragraphs("28. And we know, &c.—The made-up note goes on.", source: "jfb", quoted: quoted)
        XCTAssertEqual(jfb.map(\.head), ["28. And we know, &c."])
        XCTAssertEqual(jfb.map(\.rest), ["—The made-up note goes on."])
        // Other words, the verse's words out of order, small words only: no head.
        XCTAssertEqual(CommentaryText.paragraphs("This made-up verse says. More.", source: "x", quoted: quoted).map(\.head), [""])
        XCTAssertEqual(CommentaryText.paragraphs("Know we and. Then more.", source: "x", quoted: quoted).map(\.head), [""])
        XCTAssertEqual(CommentaryText.paragraphs("And that. Then more.", source: "x", quoted: quoted).map(\.head), [""])
        // A verse marker alone is bold; with no verse words nothing is found.
        XCTAssertEqual(CommentaryText.paragraphs("Verse 15. Made-up words, no more.", source: "x", quoted: quoted).map(\.head), ["Verse 15. "])
        XCTAssertEqual(CommentaryText.paragraphs("All things. Made up.", source: "x", quoted: CommentaryText.Quoted([])).map(\.rest), ["All things. Made up."])
        // A long sentence of the verse's words isn't a head inside a paragraph.
        XCTAssertEqual(CommentaryText.paragraphs("Made up. And we know that all things work together for good. More.", source: "x", quoted: quoted).count, 1)
        XCTAssertEqual(CommentaryText.paragraphs("", source: "x", quoted: quoted), [])
    }

    func testReferencesAreLinksAndHeadsBold() {
        let books = [(name: "Psalms", chapters: 150), (name: "Hebrews", chapters: 13)]
        let text = CommentaryText.attributed("All things. See Psalms 119:67; Hebrews 12:11, made up.", source: "x", quoted: quoted, books: books)
        var links: [String] = [], bold: [String] = []
        for run in text.runs {
            let piece = String(text[run.range].characters)
            if let url = run.link {
                links.append(piece)
                XCTAssertNotNil(VaultText.passage(from: url), "a reference opens in the reader")
            }
            if run.inlinePresentationIntent == .stronglyEmphasized { bold.append(piece) }
        }
        XCTAssertEqual(links, ["Psalms 119:67", "Hebrews 12:11"])
        XCTAssertEqual(bold, ["All things."])
        XCTAssertEqual(String(text.characters), "All things. See Psalms 119:67; Hebrews 12:11, made up.")
    }

    func testTheTabsLabelsAndTheFootsLines() {
        XCTAssertEqual(StudyColumn.more("Gen 50:20", 5), "Gen 50:20 +4")
        XCTAssertEqual(StudyColumn.more("Gen 50:20", 1), "Gen 50:20")
        XCTAssertEqual(StudyColumn.short("Genesis", 50, 20, 21), "Gen 50:20–21")
        XCTAssertEqual(StudyColumn.licenceLine("Public domain (1832–1885). New Testament from one module; Old Testament from another"),
                       "Public domain (1832–1885)")
        XCTAssertEqual(StudyColumn.licenceLine("Public domain (1550s; made-up translations)"), "Public domain (1550s; made-up translations)")
        XCTAssertEqual(StudyColumn.licenceLine("Volumes 1–4 public domain; volumes 5–6 © made up"), "Volumes 1–4 public domain")
        XCTAssertEqual(StudyColumn.span(chapter: 8, verse: 28, last: 30), "on 8:28–30")
        XCTAssertEqual(StudyColumn.span(chapter: 8, verse: 26, last: 999), "on 8:26 and following")
        XCTAssertEqual(StudyColumn.picks(["a", "b", "c", "d"], chosen: "c", recent: ["d", "x"], most: 3), ["c", "d", "a"])
        XCTAssertEqual(StudyColumn.remembering("z", in: "a,b,c,d,e,f"), "z,a,b,c,d,e")
        XCTAssertEqual(VersePlace(book: "Psalms", chapter: 23, start: 1, end: 3).name, "Psalm 23:1–3")
        XCTAssertEqual(ResearchTab.holding("study-crossrefs"), .crossrefs)
        XCTAssertEqual(ResearchTab.holding("study-variants"), .words)
        XCTAssertNil(ResearchTab.holding("a-note-uid"))
        // The UI tests find the tabs by the study strip's identifiers, whatever their order.
        XCTAssertEqual(ResearchTab.allCases.map(\.identifier), ["strip-crossrefs", "strip-commentary", "strip-context", "strip-words"])
    }

    /// Cross refs first and chosen at first on the iPhone; the Greek and Hebrew last (the author,
    /// 2026-10-16). On the Mac and the iPad a verse's cross references are the commentary tab's band
    /// (lane Cross refs in the column), so the tabs are Commentary, Context, Words, and a kept Cross
    /// refs opens Commentary. Failed on the old code: four tabs and Cross refs kept on the Mac.
    @MainActor
    func testCrossRefsAreTheIPhonesTabAndTheBandElsewhere() {
        XCTAssertEqual(ResearchTab.allCases, [.crossrefs, .commentary, .context, .words])
        XCTAssertEqual(ResearchTab.allCases.last, .words)
        XCTAssertTrue(AppModel.crossRefsInColumn, "the Mac")
        XCTAssertEqual(ResearchTab.shown, [.commentary, .context, .words])
        // A new device: Commentary (Cross refs on the iPhone).
        let fresh = UserDefaults(suiteName: "wol-column-\(UUID().uuidString)")!
        XCTAssertEqual(StudyColumnState.savedTab(fresh), .commentary)
        XCTAssertTrue(fresh.bool(forKey: StudyColumnState.crossrefsFirstKey))
        // Chosen later, kept as before.
        fresh.set(ResearchTab.context.rawValue, forKey: StudyColumnState.tabKey)
        XCTAssertEqual(StudyColumnState.savedTab(fresh), .context)
        // Cross refs kept from before: Commentary.
        fresh.set(ResearchTab.crossrefs.rawValue, forKey: StudyColumnState.tabKey)
        XCTAssertEqual(StudyColumnState.savedTab(fresh), .commentary)
        // Set by anything (an old jump, a study method's step): Commentary, never a hidden tab.
        let column = StudyColumnState()
        column.tab = .crossrefs
        XCTAssertEqual(column.tab, .commentary)
        column.tab = .words
        XCTAssertEqual(column.tab, .words)
    }

    /// Once, on the first launch with Cross refs first, the tab kept from before (Commentary, as it
    /// was at first) was moved to Cross refs; after that his choice stands. On the Mac and the iPad
    /// that Cross refs reads as Commentary now.
    @MainActor
    func testTheTabKeptFromBeforeMovesToCrossRefsOnce() {
        let before = UserDefaults(suiteName: "wol-column-\(UUID().uuidString)")!
        before.set(ResearchTab.commentary.rawValue, forKey: StudyColumnState.tabKey)
        XCTAssertEqual(StudyColumnState.savedTab(before), .commentary, "moved once, to the band's tab on the Mac")
        XCTAssertEqual(before.string(forKey: StudyColumnState.tabKey), "crossrefs")
        XCTAssertTrue(before.bool(forKey: StudyColumnState.crossrefsFirstKey))
        // He goes to Words: it stays from now on.
        before.set(ResearchTab.words.rawValue, forKey: StudyColumnState.tabKey)
        XCTAssertEqual(StudyColumnState.savedTab(before), .words)
        XCTAssertEqual(StudyColumnState.savedTab(before), .words)
    }

    @MainActor
    func testTheCommentaryStepsAndFollowsANewSelection() {
        let column = StudyColumnState()
        let here = VersePlace(book: "Romans", chapter: 8, start: 28, end: 28)
        XCTAssertEqual(StudyColumn.neighbour(of: here, by: 1, last: 39), VersePlace(book: "Romans", chapter: 8, start: 29, end: 29))
        XCTAssertNil(StudyColumn.neighbour(of: VersePlace(book: "Romans", chapter: 8, start: 1, end: 1), by: -1, last: 39))
        column.step(from: here, to: VersePlace(book: "Romans", chapter: 8, start: 29, end: 29))
        XCTAssertEqual(column.commentaryPlace(for: here).start, 29)
        // Other verses selected: the commentary follows them, not the step.
        XCTAssertEqual(column.commentaryPlace(for: VersePlace(book: "Romans", chapter: 8, start: 1, end: 1)).start, 1)

    }
}
