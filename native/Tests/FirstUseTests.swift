import SwiftData
import SwiftUI
import XCTest

/// A newcomer's first run (docs/newcomer-walkthrough.md ideas 2–4, 7, 57, 61): tips shown once per
/// device, a note on a whole chapter, and the chapter arrows' names.
@MainActor
final class FirstUseTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    /// A tip puts its buttons under the words when it's offered too little room for them beside,
    /// and keeps them beside when it's offered more, decided in one layout from the width its
    /// parent offers: never from a width it measured of itself and fed back into its layout, the
    /// pattern behind the iPad's resize hangs (docs/ipad-reliability.md; wol-1015-tipcard-measured-layout).
    func testATipLaysOutFromTheWidthItIsOffered() throws {
        let padding: CGFloat = 24  // the card's own each side: the width decided on is the room inside it
        // One layout pass, as a new card has: no width measured before it.
        func firstPass(_ width: CGFloat) -> CGFloat {
            NSHostingController(rootView: TipCard(text: "A tip", dismiss: {})).sizeThatFits(in: CGSize(width: width, height: 10_000)).height
        }
        let beside = firstPass(TipCard.besideWidth + padding + 10), under = firstPass(TipCard.besideWidth + padding - 10)
        XCTAssertGreaterThan(under, beside + 10, "just under the width, the buttons go under the words in the first pass")
        XCTAssertEqual(firstPass(1000), beside, "a wide window: beside")
        XCTAssertEqual(firstPass(320), under, "an iPhone's width: under")
        // Drawn, once settled: the same.
        func drawn(_ width: CGFloat) throws -> CGFloat {
            let renderer = ImageRenderer(content: TipCard(text: "A tip", dismiss: {}).frame(width: width))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage, "a card \(width) wide")
            XCTAssertEqual(CGFloat(image.width), width)
            return CGFloat(image.height)
        }
        XCTAssertEqual(try drawn(TipCard.besideWidth + padding + 10), beside, accuracy: 1)
        XCTAssertEqual(try drawn(TipCard.besideWidth + padding - 10), under, accuracy: 1)
    }

    /// A newcomer sees each tip until it's put away (or done), and never again on that device.
    func testATipShowsOnceThenNeverAgain() {
        let hints = Hints(defaults: defaults)
        XCTAssertTrue(hints.shows(.verseNumbers))
        hints.settle(established: false)
        XCTAssertTrue(hints.shows(.verseNumbers), "a new study's tips show")
        hints.done(.verseNumbers)
        XCTAssertFalse(hints.shows(.verseNumbers))
        XCTAssertTrue(hints.shows(.toolbar))
        // Another launch on the same device reads them back.
        let again = Hints(defaults: defaults)
        XCTAssertFalse(again.shows(.verseNumbers))
        XCTAssertTrue(again.shows(.toolbar))
        again.showAgain()
        XCTAssertTrue(Hints(defaults: defaults).shows(.verseNumbers))
    }

    /// A study that already has notes (the author's) isn't a newcomer's: no tips, unless asked for again.
    func testAnEstablishedStudyShowsNoTips() {
        let hints = Hints(defaults: defaults)
        hints.settle(established: true)
        XCTAssertFalse(hints.shows(.verseNumbers))
        XCTAssertFalse(hints.shows(.toolbar))
        // Asked once: notes made later don't matter, and Show Tips Again isn't undone.
        hints.showAgain()
        hints.settle(established: true)
        XCTAssertTrue(hints.shows(.verseNumbers))
    }

    /// A scratch run (no preferences) writes nothing and starts with its tips put away.
    func testAScratchRunKeepsItsTipsToItself() {
        let hints = Hints(defaults: nil)
        XCTAssertFalse(hints.shows(.verseNumbers))
        hints.buttonNames = true
        hints.showAgain()
        XCTAssertTrue(hints.shows(.verseNumbers))
        let asked = Hints(defaults: nil, showing: [.toolbar], names: true)
        XCTAssertTrue(asked.shows(.toolbar))
        XCTAssertFalse(asked.shows(.verseNumbers))
        XCTAssertTrue(asked.buttonNames)
    }

    func testButtonNamesAreKeptForTheDevice() {
        let hints = Hints(defaults: defaults)
        XCTAssertFalse(hints.buttonNames)
        hints.buttonNames = true
        XCTAssertTrue(Hints(defaults: defaults).buttonNames)
    }

    // MARK: Button names on for a newcomer (lane w1-frontdoor, S2)

    /// A new study's device shows button names by themselves until the study has 10 notes, then
    /// turns them off for good and says so once. (Before the lane a fresh device had them off.)
    func testButtonNamesShowForANewStudyUntilTenNotes() {
        let hints = Hints(defaults: defaults)
        hints.settle(established: false)
        XCTAssertTrue(hints.buttonNames, "on by themselves for a newcomer")
        hints.countNotes { 9 }
        XCTAssertTrue(hints.buttonNames)
        XCTAssertFalse(hints.showsNamesHiddenLine)
        hints.countNotes { 10 }
        XCTAssertFalse(hints.buttonNames, "off at 10 notes")
        XCTAssertTrue(hints.showsNamesHiddenLine, "the one-time line says how to bring them back")
        hints.done(.toolbar)
        XCTAssertFalse(hints.showsNamesHiddenLine)
        // Another launch reads it back.
        XCTAssertFalse(Hints(defaults: defaults).buttonNames)
    }

    /// Notes going below 10 again (one put in Trash) don't bring names back; his own choice wins
    /// either way, and turning them on never shows the line.
    func testNamesStayOffOnceTheyTurnedOffByThemselves() {
        let hints = Hints(defaults: defaults)
        hints.settle(established: false)
        hints.countNotes { 12 }
        hints.countNotes { 3 }
        XCTAssertFalse(hints.buttonNames)
        XCTAssertFalse(Hints(defaults: defaults).buttonNames)
        hints.buttonNames = true
        XCTAssertTrue(Hints(defaults: defaults).buttonNames, "his choice is kept")
        XCTAssertFalse(hints.showsNamesHiddenLine)
    }

    /// An established study keeps its setting: a device settled as established, or settled before
    /// this lane (no newcomer mark), with no choice of his, stays off; an explicit choice stays as
    /// it is; and its notes are never counted.
    func testAnEstablishedStudyKeepsItsButtonNames() throws {
        func counted() -> Int { XCTFail("an established study's notes are never counted"); return 0 }
        let established = Hints(defaults: defaults)
        established.settle(established: true)
        established.countNotes(counted)
        XCTAssertFalse(established.buttonNames)
        XCTAssertFalse(established.showsNamesHiddenLine)

        // Settled before the lane: "settled" among the seen tips, no newcomer mark, no names key.
        let before = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        before.set([Hints.settled, "verseNumbers", "toolbar"], forKey: Hints.seenKey)
        let old = Hints(defaults: before)
        old.settle(established: false)  // asked once already: nothing changes
        old.countNotes(counted)
        XCTAssertFalse(old.buttonNames)
        before.set(true, forKey: Hints.namesKey)
        XCTAssertTrue(Hints(defaults: before).buttonNames, "his explicit true stays")
        before.set(false, forKey: Hints.namesKey)
        XCTAssertFalse(Hints(defaults: before).buttonNames, "his explicit false stays")
    }

    /// An established study keeps its tips and its Today (review of lane w1-frontdoor: the pitch's
    /// no-go). A device settled before the lane has "settled" and the old tips seen, none of the
    /// lane's: it gets no glosses tip over the chapter and no plan offer or front door in full on
    /// Today, read back the same on the next launch. Show Tips Again still brings them all back.
    func testAnEstablishedStudyKeepsItsTipsAndItsToday() throws {
        let before = try XCTUnwrap(UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)"))
        before.set([Hints.settled, "verseNumbers", "toolbar", "dragTabs"], forKey: Hints.seenKey)
        func check(_ hints: Hints, _ why: String) {
            for tip in Hints.newcomerTips { XCTAssertFalse(hints.shows(tip), "\(tip) on an established study: \(why)") }
            XCTAssertNil(FrontDoor.readerTip(hints: hints, offerPending: false, studyEmpty: { false }, selecting: false, glossesShowing: true),
                         "nothing over his chapter: \(why)")
            XCTAssertNil(FrontDoor.topOffer(hints: hints, sermonReview: false, planRunning: false), "no plan offer on his Today: \(why)")
        }
        let old = Hints(defaults: before)
        check(old, "first launch after the lane")
        old.settle(established: false)  // asked once already: nothing changes
        check(old, "after settle")
        check(Hints(defaults: before), "the next launch")
        // Even if the glosses tip were somehow unseen, it's a newcomer's tip.
        XCTAssertFalse(old.offersNewcomerTips)

        // A device settled as established after the lane: the same.
        let settledNow = Hints(defaults: defaults)
        settledNow.settle(established: true)
        check(settledNow, "settled as established")

        // Help › Show Tips Again brings every tip back, and the next launch keeps them.
        old.showAgain()
        XCTAssertTrue(old.offersNewcomerTips)
        XCTAssertEqual(FrontDoor.topOffer(hints: old, sermonReview: false, planRunning: false), .frontDoor)
        let again = Hints(defaults: before)
        XCTAssertTrue(again.shows(.glossColours) && again.shows(.planOffer), "Show Tips Again isn't undone at launch")
        again.done(.verseNumbers)
        XCTAssertEqual(FrontDoor.readerTip(hints: again, offerPending: false, studyEmpty: { false }, selecting: false, glossesShowing: true), .glossColours)
    }

    /// A newcomer's Today: the front door in full until Not now, then the plan offer until Not now;
    /// once the study reaches 10 notes it's no longer a newcomer's and neither shows.
    func testANewcomersTodayOffersTheFrontDoorThenAPlan() {
        let hints = Hints(defaults: defaults)
        hints.settle(established: false)
        XCTAssertEqual(FrontDoor.topOffer(hints: hints, sermonReview: false, planRunning: false), .frontDoor)
        hints.done(.frontDoorToday)
        XCTAssertEqual(FrontDoor.topOffer(hints: hints, sermonReview: false, planRunning: false), .planOffer)
        XCTAssertNil(FrontDoor.topOffer(hints: hints, sermonReview: false, planRunning: true))
        hints.countNotes { 10 }
        XCTAssertNil(FrontDoor.topOffer(hints: hints, sermonReview: false, planRunning: false))
    }

    // MARK: The front door is the first tip (lane w1-frontdoor, S1)

    func testTheFrontDoorIsTheFirstTipAndTryOneVerseIsNoLongerOffered() {
        let hints = Hints(defaults: defaults)
        hints.settle(established: false)
        func tip(empty: Bool = true, offer: Bool = false, glosses: Bool = true, observing: Bool = false) -> FrontDoor.ReaderTip? {
            FrontDoor.readerTip(hints: hints, offerPending: offer, studyEmpty: { empty }, selecting: false, glossesShowing: glosses, observing: observing)
        }
        XCTAssertEqual(tip(), .frontDoor, "first, to a study with no notes")
        XCTAssertEqual(tip(offer: true), .offer, "a role's offer comes before every tip")
        XCTAssertEqual(tip(empty: false), .verseNumbers, "not to a study with notes")
        hints.done(.frontDoor)
        XCTAssertEqual(tip(), .verseNumbers)
        hints.done(.verseNumbers)
        XCTAssertEqual(tip(), .glossColours)
        XCTAssertNil(tip(glosses: false), "not while Glosses is off")
        XCTAssertNil(tip(observing: true), "not while an observing step hides commentary")
        hints.done(.glossColours)
        XCTAssertNil(tip(), "no Try one verse offer after the tips")
        XCTAssertFalse(Hints.Tip.allCases.map(\.rawValue).contains("tryOneVerse"), "the offer's tip is retired")
    }

    /// "Note on this chapter": every verse, quoting the chapter's own words, but never over a
    /// verse missing from the source (Example 1 has no verse 3, so it's 1–2, the longer run).
    func testANoteOnTheWholeChapterQuotesItsOwnWords() throws {
        let chapter = try XCTUnwrap(library.chapter("Example", 1))
        let anchor = try XCTUnwrap(StudyActions.chapterAnchor(in: chapter))
        XCTAssertEqual(anchor.start, 1)
        XCTAssertEqual(anchor.end, 2)
        XCTAssertEqual(anchor.quote, chapter.verses[0].text + "\n" + chapter.verses[1].text)
        XCTAssertEqual(anchor.startOffset, 0)

        let model = makeModel()
        model.noteOnChapter()
        XCTAssertEqual(model.editing?.anchor.reference, anchor.reference)
        XCTAssertNil(model.drawing)
        model.editorText = "The whole chapter at once."
        model.save()
        XCTAssertEqual(model.notesInChapter().count, 1)
        XCTAssertEqual(model.notesInChapter().first?.quote, anchor.quote)
    }

    /// The reader marks a note on the whole chapter by one pen at its first verse, not by a line
    /// under every word and a pen at every verse; a note on some verses keeps both.
    func testANoteOnTheWholeChapterIsOnePenNotEveryWordUnderlined() throws {
        let model = makeModel()
        let chapter = try XCTUnwrap(model.chapter)
        model.noteOnChapter()
        model.editorText = "The whole chapter."
        model.save()
        let whole = try XCTUnwrap(model.notesInChapter().first)
        XCTAssertTrue(StudyActions.coversWholeChapter(whole.anchor, in: chapter))
        func underlined(_ layout: ChapterLayout) -> Int {
            var count = 0
            layout.text.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: layout.text.length)) { value, range, _ in
                if value != nil { count += range.length }
            }
            return count
        }
        func pens(_ layout: ChapterLayout) -> Int { layout.text.string.filter { $0 == "✎" }.count }
        let one = ChapterLayout(chapter: chapter, marks: [], notes: [whole], fontSize: 18, dark: false)
        XCTAssertEqual(pens(one), 1)
        XCTAssertEqual(underlined(one), 0)

        model.editing = nil
        model.selection = .init(start: 1, end: 2)
        model.noteOnSelection()
        model.editorText = "Two verses, chosen."
        model.save()
        let some = try XCTUnwrap(model.notesInChapter().first { $0.uid != whole.uid })
        XCTAssertTrue(StudyActions.coversWholeChapter(some.anchor, in: chapter), "verses 1–2 are this chapter's whole run")
        model.editing = nil
        model.selection = .init(start: 2, end: 2)
        model.noteOnSelection()
        model.editorText = "One verse."
        model.save()
        let verse = try XCTUnwrap(model.notesInChapter().first { $0.start == 2 && $0.end == 2 })
        XCTAssertFalse(StudyActions.coversWholeChapter(verse.anchor, in: chapter))
        let marked = ChapterLayout(chapter: chapter, marks: [], notes: [verse], fontSize: 18, dark: false)
        XCTAssertEqual(pens(marked), 1)
        XCTAssertGreaterThan(underlined(marked), 0)
    }

    func testWritingByHandOnTheWholeChapterOpensTheDrawingBox() {
        let model = makeModel()
        model.noteOnChapter(handwritten: true)
        XCTAssertNotNil(model.editing)
        XCTAssertNotNil(model.drawing)
    }

    func testLongestRunWithoutAMissingVerse() throws {
        func chapter(_ missing: [Int], of count: Int) -> Library.Chapter {
            Library.Chapter(book: "Example", chapter: 9, sha256: "x",
                            verses: (1...count).map { .init(number: $0, text: "Verse \($0).", missing: missing.contains($0)) })
        }
        let late = try XCTUnwrap(StudyActions.chapterAnchor(in: chapter([3], of: 8)))
        XCTAssertEqual([late.start, late.end], [4, 8])
        let tie = try XCTUnwrap(StudyActions.chapterAnchor(in: chapter([3], of: 5)))
        XCTAssertEqual([tie.start, tie.end], [1, 2], "the earlier run on a tie")
        let whole = try XCTUnwrap(StudyActions.chapterAnchor(in: chapter([], of: 3)))
        XCTAssertEqual([whole.start, whole.end], [1, 3])
        XCTAssertNil(StudyActions.chapterAnchor(in: chapter([1, 2], of: 2)))
    }

    func testSelectingTheFirstVerseShowsTheSelectionBar() {
        let model = makeModel()
        model.selectFirstVerse()
        XCTAssertEqual(model.selection, .init(start: 1, end: 1))
    }

    /// The chapter arrows say where they go, into the next book at a book's end, and nowhere at the
    /// Bible's ends; Previous and Next still aren't jumps for Back.
    func testTheChapterArrowsNameWhereTheyGo() {
        let model = makeModel()
        XCTAssertNil(model.neighbour(-1))
        XCTAssertEqual(model.neighbour(1), .init(book: "Example", chapter: 2))
        model.go(1)
        XCTAssertEqual(model.location, .init(book: "Example", chapter: 2))
        XCTAssertNil(model.neighbour(1))
        XCTAssertEqual(model.neighbour(-1), .init(book: "Example", chapter: 1))
        model.go(1)
        XCTAssertEqual(model.location.chapter, 2, "nothing after the last chapter")
        XCTAssertTrue(model.backStack.isEmpty)
    }
}
