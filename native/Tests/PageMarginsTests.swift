import AppKit
import XCTest

/// What stands beside the chapter's text (PageMargins.swift, decision 80): the chapter map's place
/// by the page's room, the strip's and the thread's arithmetic, and the glosses' firm rules.
final class PageMarginsTests: XCTestCase {
    // MARK: Room on the page

    func testTheThreadNeedsTheTextsMeasureBesideIt() {
        // Book line length at 20 points: 680. The thread asks for 200 more, and the margins.
        let narrow = PageRoom.plan(pageWidth: 900, side: 28, measure: 680, map: .side, glosses: false)
        XCTAssertEqual(narrow.map, .top, "no room: the strip comes back on top")
        let wide = PageRoom.plan(pageWidth: 940, side: 28, measure: 680, map: .side, glosses: false)
        XCTAssertEqual(wide.map, .side)
        XCTAssertEqual(wide.textWidth, 680 + 56, "the text view keeps to its measure, so the thread stands by it")
        // The choice is kept: wider again, the thread is back.
        XCTAssertEqual(PageRoom.plan(pageWidth: 1400, side: 28, measure: 680, map: .side, glosses: false).map, .side)
        // On top and Off are as chosen, whatever the room.
        XCTAssertEqual(PageRoom.plan(pageWidth: 400, side: 22, measure: nil, map: .top, glosses: true).map, .top)
        XCTAssertEqual(PageRoom.plan(pageWidth: 1600, side: 28, measure: 680, map: .off, glosses: true).map, .off)
        XCTAssertNil(PageRoom.plan(pageWidth: 1600, side: 28, measure: 680, map: .top, glosses: true).textWidth)
    }

    func testGlossesTakeTheirColumnFromTheTextDownToItsNarrowest() {
        // The Mac's usual chapter column (a 600-point page): the text narrows to about 390.
        XCTAssertTrue(PageRoom.plan(pageWidth: 600, side: 28, measure: 680, map: .top, glosses: true).glosses)
        // An iPad in portrait with the notes beside (560 points), or a narrow window: hidden.
        XCTAssertFalse(PageRoom.plan(pageWidth: 560, side: 22, measure: 680, map: .top, glosses: true).glosses)
        XCTAssertFalse(PageRoom.plan(pageWidth: 1200, side: 28, measure: 680, map: .top, glosses: false).glosses, "off when turned off")
        // With both, the thread wants the measure beside the glosses too.
        let both = PageRoom.plan(pageWidth: 1080, side: 28, measure: 680, map: .side, glosses: true)
        XCTAssertTrue(both.glosses)
        XCTAssertEqual(both.map, .top)
        let wider = PageRoom.plan(pageWidth: 1300, side: 28, measure: 680, map: .side, glosses: true)
        XCTAssertEqual(wider.map, .side)
        XCTAssertEqual(wider.textWidth, 680 + PageRoom.glossGutter + 56)
        // Full line length: the thread needs only the text's narrowest beside it.
        XCTAssertEqual(PageRoom.plan(pageWidth: 700, side: 28, measure: nil, map: .side, glosses: false).map, .side)
        XCTAssertNil(PageRoom.plan(pageWidth: 700, side: 28, measure: nil, map: .side, glosses: false).textWidth)
    }

    /// Lane side-margins: with the writing margins on, both are 300 points at every width, never
    /// narrowed or turned off by the room; the text keeps its line length but never runs wider than the
    /// tile, so only the margins lie past its edges (the page moves sideways). Before: 250, then 170,
    /// then none below a 627-point window.
    func testTheMarginsKeepTheirWidthAtEveryTileWidth() throws {
        for window: CGFloat in [1366, 837, 682, 642, 627, 520, 420] {
            let plan = PageRoom.plan(pageWidth: window - 16, side: 22, measure: 680, map: .top, glosses: true, lane: .note)
            XCTAssertEqual(plan.lane, .note, "window \(window)")
            XCTAssertEqual(plan.gutter, PageRoom.marginWidth + PageRoom.glossGap, "the right margin at \(window)")
            XCTAssertEqual(plan.leftGutter, PageRoom.marginWidth + PageRoom.glossGap, "the left margin at \(window)")
            XCTAssertTrue(plan.glosses, "the glosses share the right margin at \(window)")
            let text = try XCTUnwrap(plan.measure)
            XCTAssertEqual(text, min(680, window - 16 - 44), "the text fits the tile at \(window)")
            XCTAssertEqual(plan.writingWidth, text)
            XCTAssertEqual(plan.textScale, 1)
        }
        // Off: no margins, the glosses' column as before.
        let off = PageRoom.plan(pageWidth: 1100, side: 22, measure: 612, map: .top, glosses: true)
        XCTAssertEqual(off.lane, .off)
        XCTAssertEqual(off.leftGutter, 0)
        XCTAssertEqual(off.gutter, PageRoom.glossGutter)
        // The thread is judged against the text alone: the margins never send it back to the strip.
        let thread = PageRoom.plan(pageWidth: 1100, side: 28, measure: 612, map: .side, glosses: false, lane: .note)
        XCTAssertEqual(thread.map, .side)
        XCTAssertEqual(thread.measure, 612)
    }

    /// A stored "study" (retired with lane side-margins) reads as On; "off" stays off.
    func testAStoredStudyReadsAsTheMarginsOn() {
        XCTAssertEqual(MarginLane(rawValue: "study"), nil)
        XCTAssertEqual(MarginLane.allCases.map(\.name), ["Off", "On"])
        XCTAssertEqual(MarginLane(rawValue: "off"), .off)
    }

    // MARK: The strip and the thread

    func testVersesSpreadEvenlyAlongTheMapAndAClickFindsTheNearest() {
        XCTAssertEqual(ChapterMapLayout.position(of: 1, verses: 39, length: 380), 0)
        XCTAssertEqual(ChapterMapLayout.position(of: 39, verses: 39, length: 380), 380)
        XCTAssertEqual(ChapterMapLayout.position(of: 20, verses: 39, length: 380), 190)
        XCTAssertEqual(ChapterMapLayout.position(of: 50, verses: 39, length: 380), 380, "past the end: the last verse")
        XCTAssertEqual(ChapterMapLayout.position(of: 1, verses: 1, length: 380), 0)
        for verse in [1, 2, 13, 28, 38, 39] {
            let x = ChapterMapLayout.position(of: verse, verses: 39, length: 380)
            XCTAssertEqual(ChapterMapLayout.verse(at: x + 3, verses: 39, length: 380), verse)
            XCTAssertEqual(ChapterMapLayout.verse(at: x - 3, verses: 39, length: 380), verse)
        }
        XCTAssertEqual(ChapterMapLayout.verse(at: -40, verses: 39, length: 380), 1, "dragged off the left end")
        XCTAssertEqual(ChapterMapLayout.verse(at: 900, verses: 39, length: 380), 39, "and off the right")
        XCTAssertEqual(ChapterMapLayout.verse(at: 10, verses: 1, length: 380), 1)
    }

    func testTheThreadsStopsArePushedDownNeverOverlapping() {
        let ys = ChapterMapLayout.stack([0, 10, 200, 205], heights: [40, 20, 20, 20], gap: 6)
        XCTAssertEqual(ys, [0, 46, 200, 226])
        for (i, y) in ys.enumerated().dropFirst() {
            XCTAssertGreaterThanOrEqual(y, ys[i - 1] + [40, 20, 20, 20][i - 1] + 6)
        }
    }

    func testTheThreadHasEachSectionWithItsHighlightsWords() {
        var data = ChapterMapData(verses: 39)
        data.sections = [MapSection(verse: 1, title: "Deliverance from Bondage"), MapSection(verse: 12, title: "Heirs with Christ"),
                         MapSection(verse: 18, title: "Future Glory"), MapSection(verse: 28, title: "God Works in All Things")]
        data.highlights = [MapHighlight(verse: 1, color: "gold", words: "no condemnation"), MapHighlight(verse: 15, color: "rose", words: "Abba! Father!"),
                           MapHighlight(verse: 16, color: "blue", words: "children of God"), MapHighlight(verse: 17, color: "green", words: "fellow heirs")]
        let entries = ChapterMapLayout.entries(data)
        XCTAssertEqual(entries.map(\.section.verse), [1, 12, 18, 28])
        XCTAssertEqual(entries[0].highlights.map(\.words), ["no condemnation"])
        XCTAssertEqual(entries[1].highlights.map(\.words), ["Abba! Father!", "children of God"], "two at most")
        XCTAssertTrue(entries[2].highlights.isEmpty)
        XCTAssertEqual(entries[1].height, ChapterMapLayout.headHeight + 2 * ChapterMapLayout.lineHeight)
        // Without NASB's headings: the first verse and every tenth.
        XCTAssertEqual(ChapterMapLayout.entries(ChapterMapData(verses: 25)).map(\.section.verse), [1, 10, 20])
        // A first heading after verse 1 (a psalm's title before it): verse 1 still begins the thread.
        var late = ChapterMapData(verses: 20)
        late.sections = [MapSection(verse: 3, title: "A Prayer")]
        XCTAssertEqual(ChapterMapLayout.entries(late).map(\.section.verse), [1, 3])
        XCTAssertEqual(ChapterMapLayout.trimmed("there is now no condemnation for those who are in Christ Jesus"), "there is now no…")
        XCTAssertEqual(ChapterMapLayout.trimmed("no condemnation"), "no condemnation")
    }

    // MARK: Glosses beside the verse

    /// The page's plan keeps the glosses' room whatever glosses a chapter has (it's given the switch,
    /// never the glosses): lane Cross refs in the column took the cross references out, so most
    /// chapters have none, and the text's line breaks, the lane and every margin section stay where
    /// they were. (That the margin is drawn that wide with none in it is a source guard,
    /// test_the_margin_keeps_its_width_with_no_glosses.)
    func testThePlanKeepsTheGlossesRoomWithNoneInIt() {
        let plan = PageRoom.plan(pageWidth: 1000, side: 40, measure: nil, map: .top, glosses: true)
        XCTAssertTrue(plan.glosses)
        XCTAssertEqual(plan.gutter, PageRoom.glossGutter, "the writing margin Off")
        let lane = PageRoom.plan(pageWidth: 1000, side: 40, measure: nil, map: .top, glosses: true, lane: .note)
        XCTAssertEqual(lane.gutter, PageRoom.marginWidth + PageRoom.glossGap, "the right margin's own width")
    }

    private func gloss(_ verse: Int, _ kind: MarginGloss.Kind, _ title: String = "", lines: Int = 1) -> MarginGloss {
        MarginGloss(verse: verse, kind: kind, title: title, lines: Array(repeating: "line", count: lines), target: "\(verse)\(kind)")
    }

    func testOneGlossPerVerseTheRestFoldedIntoIt() {
        let folded = GlossLayout.fold([gloss(29, .keyWord), gloss(28, .commentary, "Barnes"), gloss(28, .keyWord),
                                       gloss(28, .notes), gloss(28, .word, "συνεργεῖ")])
        XCTAssertEqual(folded.map(\.verse), [28, 29])
        XCTAssertEqual(folded[0].main.kind, .notes, "his notes first")
        XCTAssertEqual(folded[0].folded.map(\.kind), [.word, .keyWord, .commentary], "the key word before the commentary")
        XCTAssertEqual(folded[0].foldLine, "συνεργεῖ · 2 more")
        XCTAssertEqual(folded[0].sources, 4)
        XCTAssertNil(folded[1].foldLine)
        XCTAssertEqual(GlossLayout.fold([gloss(5, .notes), gloss(5, .commentary, "Barnes")])[0].foldLine, "Barnes")
        // A folded line takes a row.
        XCTAssertEqual(GlossLayout.height(folded[0]) - GlossLayout.height(folded[1]), GlossLayout.rowHeight)
    }

    func testAGlossStartsOnItsVersesFirstLineAndNeverOverlapsTheOneAbove() {
        let glosses = GlossLayout.fold([gloss(25, .notes, lines: 2), gloss(26, .notes, lines: 5), gloss(27, .commentary, "Henry"),
                                        gloss(30, .word, "προέγνω")])
        // Lines 30 points tall: 25 has two, 26 three, 27 one.
        let spans: [Int: VerseSpan] = [25: VerseSpan(top: 0, bottom: 60), 26: VerseSpan(top: 60, bottom: 150),
                                       27: VerseSpan(top: 150, bottom: 180), 30: VerseSpan(top: 400, bottom: 460)]
        let placed = GlossLayout.place(glosses, spans: spans)
        XCTAssertEqual(placed.map(\.gloss.verse), [25, 26, 27, 30])
        XCTAssertEqual(placed[0].y, 0, "at its verse's first line")
        // 26 starts where 25's gloss is still running: pushed below it, still beside its own verse.
        XCTAssertEqual(placed[1].y, placed[0].y + placed[0].height + GlossLayout.gap)
        XCTAssertGreaterThan(placed[1].y, spans[26]!.top)
        XCTAssertFalse(placed[1].compact)
        // 27 is one line, and the gloss above runs past it: a compact row ("8:27 · 1 source").
        XCTAssertGreaterThan(placed[2].y, spans[27]!.top)
        XCTAssertTrue(placed[2].compact)
        XCTAssertEqual(placed[2].height, GlossLayout.compactHeight)
        // Room again: 30 at its own first line.
        XCTAssertEqual(placed[3].y, 400)
        XCTAssertFalse(placed[3].compact)
        for (i, p) in placed.enumerated().dropFirst() {
            XCTAssertGreaterThanOrEqual(p.y, placed[i - 1].y + placed[i - 1].height + GlossLayout.gap, "no overlap")
        }
        // A verse the text view hasn't (another Bible's page without it) has no gloss.
        XCTAssertTrue(GlossLayout.place(GlossLayout.fold([gloss(40, .notes)]), spans: spans).isEmpty)
    }

    /// A verse's references as short labels (the commentary tab's folded band; the margin's until lane
    /// Cross refs in the column): as many as the rows take, strongest first, then how many more of all
    /// of them; never cut mid-label, at least one shown.
    func testAVersesCrossReferencesFillTheirRowsThenSayHowManyMore() {
        let labels = ["Rom 6:14", "2Cor 3:17", "Gal 5:1", "John 8:36", "Gal 2:19", "Heb 9:14"]
        XCTAssertEqual(GlossLayout.referenceRows(labels, total: 23), ["Rom 6:14 · 2Cor 3:17", "Gal 5:1 · +20 more"])
        // Few enough to show them all: no "more".
        XCTAssertEqual(GlossLayout.referenceRows(["Gen 50:20", "Eph 1:11"], total: 2), ["Gen 50:20 · Eph 1:11"])
        XCTAssertEqual(GlossLayout.referenceRows(["Gen 50:20"], total: 1), ["Gen 50:20"])
        // A count lower than the labels read (it can't be) is taken as the labels'.
        XCTAssertEqual(GlossLayout.referenceRows(["Gen 50:20", "Eph 1:11"], total: 0), ["Gen 50:20 · Eph 1:11"])
        XCTAssertEqual(GlossLayout.referenceRows([], total: 5), [])
        // A long label has a row to itself; every row stays within its letters but such a label.
        let long = GlossLayout.referenceRows(["1Thess 4:13–18", "Rev 21:4", "Isa 25:8"], total: 40)
        XCTAssertEqual(long, ["1Thess 4:13–18", "Rev 21:4 · +38 more"])
        for rows in [GlossLayout.referenceRows(labels, total: 150), long] {
            XCTAssertLessThanOrEqual(rows.count, 2)
            XCTAssertTrue(rows.last?.hasSuffix("more") == true)
        }
        // One row allowed: the strongest and the count.
        XCTAssertEqual(GlossLayout.referenceRows(labels, total: 23, rows: 1), ["Rom 6:14 · +22 more"])
        // Rather than drop a reference, "+N" alone where "+N more" doesn't fit.
        XCTAssertEqual(GlossLayout.referenceRows(["John 3:5–6", "Rom 2:28–29", "Gal 5:25"], total: 15), ["John 3:5–6", "Rom 2:28–29 · +13"])
        // The width it's given sets the letters: never fewer than the narrowest's.
        XCTAssertEqual(GlossLayout.referenceLetters(width: 140, letterWidth: 6.5), GlossLayout.referenceLetters)
        XCTAssertEqual(GlossLayout.referenceLetters(width: 250, letterWidth: 6.5), 34)

    }

    /// The key word only when asked for (Reader options › Key word of each verse, off at first),
    /// after his own and before a commentary's line.
    func testTheKeyWordWaitsToBeAskedFor() {
        var library = LibraryGlosses()
        library.commentaryID = "barnes"
        library.commentaryName = "Barnes"
        library.comments = [2: GlossComment(last: 4, words: "A made-up line")]
        library.keyWords = [2: VerseKeyWord(verse: 2, strong: "G1659", original: "ἠλευθέρωσέν", position: 9, english: "has set free",
                                            gloss: "to free", byCommentators: true, agree: 5)]
        let notes = [GlossNoteLine(verse: 2, count: 1, uid: "note-2", line: "Set free")]
        XCTAssertFalse(GlossLayout.keyWordsByDefault, "the key word is off at first")

        let glosses = GlossLayout.fold(GlossReading.glosses(notes: notes, words: [], library: library, keyWords: GlossLayout.keyWordsByDefault))
        XCTAssertEqual(glosses.map(\.verse), [2])
        XCTAssertEqual(glosses[0].main.kind, .notes, "his notes first")
        XCTAssertEqual(glosses[0].folded.map(\.kind), [.commentary], "no key word unless asked for")

        // Asked for: the key word after his own, before the commentary.
        let asked = GlossLayout.fold(GlossReading.glosses(notes: notes, words: [], library: library, keyWords: true))
        XCTAssertEqual(asked[0].main.kind, .notes)
        XCTAssertEqual(asked[0].folded.map(\.kind), [.keyWord, .commentary])
    }

    // MARK: The strip's labels (follow-ups, 2026-10-12)

    /// Romans 8's shape with made-up names, measured at 6 points a letter.
    private let sections = [MapSection(verse: 1, title: "Life in the Spirit"), MapSection(verse: 12, title: "Heirs of God"),
                            MapSection(verse: 18, title: "Glory to Come"), MapSection(verse: 28, title: "God Works in All Things"),
                            MapSection(verse: 31, title: "More than Conquerors")]
    private func labels(width: CGFloat, place: Int, sections: [MapSection]? = nil) -> [StripLabel] {
        ChapterMapLayout.stripLabels(sections: sections ?? self.sections, verses: 39, width: width, inset: 6, place: place,
                                     measure: { text, _ in CGFloat(text.count) * 6 })
    }
    private func assertApart(_ placed: [StripLabel], width: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        for (i, a) in placed.enumerated() {
            XCTAssertGreaterThanOrEqual(a.x, 0, file: file, line: line)
            XCTAssertLessThanOrEqual(a.x + a.width, width + 0.001, "inside the strip", file: file, line: line)
            for b in placed.dropFirst(i + 1) {
                XCTAssertTrue(a.x + a.width + ChapterMapLayout.labelGap <= b.x + 0.001 || b.x + b.width + ChapterMapLayout.labelGap <= a.x + 0.001,
                              "“\(a.text)” and “\(b.text)” touch", file: file, line: line)
            }
        }
    }

    func testTheSectionBeingReadIsAlwaysNamedAndTheOthersOnlyWhereTheyFit() {
        XCTAssertEqual(ChapterMapLayout.section(at: 30, in: sections)?.verse, 28)
        XCTAssertEqual(ChapterMapLayout.section(at: 28, in: sections)?.verse, 28)
        XCTAssertEqual(ChapterMapLayout.section(at: 0, in: sections)?.verse, 1, "nothing on screen yet: the first")

        let placed = labels(width: 400, place: 30)
        assertApart(placed, width: 400)
        let here = placed.filter { $0.look == .current }
        XCTAssertEqual(here.map(\.text), ["God Works in All Things"])
        // At its tick (6 + 388 × 27/38), kept inside the strip's right end.
        XCTAssertEqual(here[0].x, 400 - 23 * 6)
        XCTAssertEqual(here[0].width, 23 * 6)
        // The next section would run into it: left out; the one before touches it; Heirs of God
        // fits, and Life in the Spirit would touch that. The last verse's number has no room; the
        // first's has.
        XCTAssertEqual(placed.map(\.text), ["1", "Heirs of God", "God Works in All Things"])
        XCTAssertEqual(placed.first { $0.text == "Heirs of God" }?.x ?? 0, 6 + 388 * 11 / 38 - 1, accuracy: 0.001)

        // Reading the start: its name at the strip's left (where "1" was). The nearest next touches
        // it; the one after fits, then God Works would touch that, and More than Conquerors fits.
        // Names come before the numbers: "39" would touch the last one.
        let start = labels(width: 400, place: 3)
        assertApart(start, width: 400)
        XCTAssertEqual(start.map(\.text), ["Life in the Spirit", "Glory to Come", "More than Conquerors"])
        XCTAssertEqual(start.first?.look, .current)

        // Wide: every name but one starting three verses after the current section's, and the
        // last number (the first section's name sits where 1 would).
        let wide = labels(width: 1400, place: 30)
        assertApart(wide, width: 1400)
        XCTAssertEqual(wide.map(\.text), ["Life in the Spirit", "Heirs of God", "Glory to Come", "God Works in All Things", "39"])
    }

    func testANarrowStripKeepsOnlyWhatFits() {
        // Narrower than its name: the current section is cut to the strip, nothing else.
        let long = [MapSection(verse: 28, title: "God Causes All Things to Work Together")]
        let narrow = labels(width: 160, place: 30, sections: long)
        XCTAssertEqual(narrow.map(\.text), [long[0].title])
        XCTAssertEqual(narrow[0].x, 0)
        XCTAssertEqual(narrow[0].width, 160)
        // Just wide enough for it: at the strip's right end, the "1" left out where it would touch.
        XCTAssertEqual(labels(width: 150, place: 30).map(\.text), ["God Works in All Things"])
        XCTAssertEqual(labels(width: 160, place: 30).map(\.text), ["1", "God Works in All Things"])
        // Narrower than labelsFrom (beside the drawing box): the numbers alone, as before.
        XCTAssertEqual(labels(width: 140, place: 30).map(\.text), ["1", "39"])
        // No names (another Bible's page, or NASB's notes not on this device): the numbers.
        XCTAssertEqual(labels(width: 600, place: 30, sections: []).map(\.text), ["1", "39"])
        XCTAssertEqual(labels(width: 600, place: 30, sections: [MapSection(verse: 10, title: " ")]).map(\.text), ["1", "39"])
        // Reading before the first named section: no current one; the others where they fit.
        let before = labels(width: 600, place: 2, sections: [MapSection(verse: 12, title: "Heirs of God")])
        XCTAssertEqual(before.map(\.look), [.number, .section, .number])
        XCTAssertTrue(ChapterMapLayout.stripLabels(sections: sections, verses: 0, width: 600, inset: 6, place: 1,
                                                   measure: { t, _ in CGFloat(t.count) }).isEmpty)
    }

    // MARK: The pinned row (follow-ups, 2026-10-12)

    func testAGlossScrolledAboveTheTopIsPinnedWhileItsVerseShows() {
        // Lines 30 points tall: 24 has three, 25 shares 24's last line and has two more, 26 four.
        let spans: [Int: VerseSpan] = [24: VerseSpan(top: 100, bottom: 190), 25: VerseSpan(top: 160, bottom: 250),
                                       26: VerseSpan(top: 250, bottom: 370)]
        let placed = GlossLayout.place(GlossLayout.fold([gloss(24, .notes), gloss(24, .commentary, "Barnes"), gloss(26, .keyWord)]),
                                       spans: spans)
        XCTAssertEqual(placed.map(\.y), [100, 250])
        // Its gloss still below the top: nothing pinned.
        XCTAssertNil(GlossLayout.pinned(placed, spans: spans, top: 60))
        XCTAssertNil(GlossLayout.pinned(placed, spans: spans, top: 100), "at the edge, not above it")
        // Its gloss above the edge, the verse still there: pinned at the edge.
        let pinned = GlossLayout.pinned(placed, spans: spans, top: 130)
        XCTAssertEqual(pinned?.gloss.verse, 24)
        XCTAssertEqual(pinned?.gloss.sources, 2, "“8:24 · 2 sources”")
        XCTAssertEqual(pinned?.y, 130)
        // It covers the rest of its own gloss (53 points from 100) so that doesn't show under it.
        XCTAssertEqual(pinned?.cover, 100 + GlossLayout.height(placed[0].gloss) - 130)
        XCTAssertEqual(GlossLayout.pinned(placed, spans: spans, top: 175)?.cover, GlossLayout.compactHeight, "the row, once its gloss is gone")
        // The verse's last line nearly gone (less than `least` showing): no longer.
        XCTAssertNil(GlossLayout.pinned(placed, spans: spans, top: 186))
        // The next gloss coming up pushes it up, then out of sight.
        XCTAssertEqual(GlossLayout.pinned(placed, spans: spans, top: 180)?.y, 180)
        let near = GlossLayout.pinned(placed, spans: spans, top: 236, least: 0)
        XCTAssertNil(near, "24 has ended; 25 has no gloss")
        let longer: [Int: VerseSpan] = [24: VerseSpan(top: 100, bottom: 300), 26: VerseSpan(top: 250, bottom: 370)]
        let pushed = GlossLayout.place(GlossLayout.fold([gloss(24, .notes), gloss(26, .keyWord)]), spans: longer)
        XCTAssertEqual(GlossLayout.pinned(pushed, spans: longer, top: 220)?.y, 220)
        XCTAssertEqual(GlossLayout.pinned(pushed, spans: longer, top: 240)?.y, 250 - GlossLayout.compactHeight - GlossLayout.pinGap)
        XCTAssertNil(GlossLayout.pinned(pushed, spans: longer, top: 247), "pushed out of sight by 26's gloss")
    }

    func testOfTwoVersesOnTheTopLineTheLaterIsPinned() {
        let spans: [Int: VerseSpan] = [24: VerseSpan(top: 100, bottom: 190), 25: VerseSpan(top: 160, bottom: 250)]
        let placed = GlossLayout.place(GlossLayout.fold([gloss(24, .notes), gloss(25, .keyWord)]), spans: spans)
        XCTAssertEqual(GlossLayout.pinned(placed, spans: spans, top: 175)?.gloss.verse, 25)
        XCTAssertEqual(GlossLayout.pinned(placed, spans: spans, top: 140)?.gloss.verse, 24, "25's gloss not yet above the edge")
    }

    func testAGlossesWordsAreItsFirstLineOrSentence() {
        XCTAssertEqual(GlossLayout.firstLine("\n## **Not all things** are good\nGod works all things"), "Not all things are good")
        XCTAssertEqual(GlossLayout.firstLine("- a list item"), "a list item")
        XCTAssertNil(GlossLayout.firstLine("  \n\n"))
        XCTAssertEqual(GlossLayout.sentence("And we know. This verse introduces another source of consolation and support. All things."),
                       "And we know. This verse introduces another source of consolation and support.")
        XCTAssertEqual(GlossLayout.sentence("Called according to his purpose, v. 28; and a golden chain which cannot be broken", limit: 40),
                       "Called according to his purpose, v. 28;")
        let long = GlossLayout.sentence(String(repeating: "word ", count: 60), limit: 30)
        XCTAssertTrue(long.hasSuffix("…"))
        XCTAssertLessThanOrEqual(long.count, 31)
    }
}
