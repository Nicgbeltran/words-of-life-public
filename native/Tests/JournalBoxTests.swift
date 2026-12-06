import SwiftData
import XCTest

/// A journal day in the sermon's drawing box (lane journal, docs/lanes/journal.md): the box, its tools and
/// its saves are the sermon's; what changes is the sermon wording (`JournalBox`), where a verse added from
/// the Bible lands (under Scripture while that spot is empty, as a folded verse card), and where the page
/// opens when no view of it is remembered (at its latest writing). A sermon's page with the same things on
/// it keeps today's placement exactly: each rule has that control beside it.
@MainActor
final class JournalBoxTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    let day = "2026-12-02"
    var journalUID: String { JournalDays.prefix + day }
    /// The Scripture spot, as a box's place is kept (to a tenth of a unit).
    var spotLeft: Double { DrawingFormat.round1(JournalDays.headingLeft) }
    var spotTop: Double { DrawingFormat.round1(JournalDays.scriptureSpotTop) }
    let style = TextStyle.verse(font: "classic")
    let verse4 = PagePassage(book: "Example", chapter: 1, verses: [.init(number: 4, words: "Grace and gracious words.")])
    let verses1to3 = PagePassage(book: "Example", chapter: 1, verses: [
        .init(number: 1, words: "First phrase."), .init(number: 2, words: "Another phrase of grace."), .init(number: 3, words: "A third."),
    ])

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-journal-box-" + UUID().uuidString)!, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
    }

    func written(_ y: Double, from x: Double = 40, to x2: Double = 500) -> DrawingData.Stroke {
        .init(tool: "pen", color: "ink", size: 4, points: [[x, y, 0.5], [x2, y, 0.5]])
    }

    /// The Mac's canvas standing in for the open box, its page loaded: a journal day's first page (the SWORD
    /// headings) unless given another. `journal` is what the box tells its canvas as it opens
    /// (`DrawingRequest.journal`): the only difference between the journal's page and the control's.
    func page(journal: Bool, texts: [DrawingData.Text] = JournalDays.headingBoxes(), strokes: [DrawingData.Stroke] = []) -> (StrokeStore, DrawingController) {
        let store = StrokeStore()
        let controller = DrawingController()
        controller.journalPage = journal
        store.controller = controller
        store.extras.controller = controller
        store.pageWidth = JournalDays.width
        store.pageHeight = JournalDays.height
        store.strokesList = strokes
        store.textList = texts
        controller.baseline = strokes
        controller.baselineTexts = texts
        controller.surface = store
        return (store, controller)
    }

    /// How far down anything on the page reaches, as the Mac's canvas measures it.
    func lowest(_ store: StrokeStore) -> Double {
        (store.strokesList.flatMap { s in s.points.map { $0[1] + s.size / 2 } } + store.textList.map { Double(DrawingTexts.frame($0).maxY) }).max() ?? 0
    }

    // MARK: A verse lands under Scripture

    func testOnAJournalDaysEmptyScriptureSpotAVerseLandsThereAsAFoldedCard() throws {
        let (store, controller) = page(journal: true)
        XCTAssertTrue(JournalDays.scriptureSpotIsEmpty(JournalDays.startPage()))
        XCTAssertEqual(controller.addPassage(verse4, style: style), 1)
        let card = try XCTUnwrap(store.texts().last)
        XCTAssertEqual(store.texts().count, JournalDays.headingBoxes().count + 1, "one box: the card")
        XCTAssertTrue(card.card, "a verse card")
        XCTAssertTrue(card.folded, "folded: the reference only")
        XCTAssertTrue(VerseCards.isCard(card))
        XCTAssertFalse(card.verseNumber)
        XCTAssertEqual(card.x, spotLeft, "at the heading's left edge")
        XCTAssertEqual(card.y, spotTop, "under the Scripture heading")
        XCTAssertEqual(card.x, JournalDays.headingBoxes()[0].x, "its words under the heading's own")
        XCTAssertEqual(card.text, "Grace and gracious words.\nExample 1:4 (\(StudyBible.id))")
        XCTAssertEqual(VerseCards.quote(card)?.passage, Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4))
        // Folded, it is one row tall: the section keeps its room, and the card ends far above the next heading.
        XCTAssertEqual(Double(DrawingTexts.frame(card).height), VerseCards.labelRow(card), accuracy: 0.01)
        XCTAssertLessThan(Double(DrawingTexts.box(card).maxY), JournalDays.bandTop(0) + 200)
        XCTAssertGreaterThan(Double(DrawingTexts.box(card).minY), JournalDays.bandTop(0), "below the heading's own line")
        XCTAssertEqual(store.selectionBounds(), DrawingTexts.bounds(card), "chosen, so a drag moves it")
        // The spot now holds it: the next passage goes under what he has put on the page himself (the card), not
        // under everything on it, which on a day's page is the foot of its printed lines.
        let held = store.drawing(width: JournalDays.width, height: JournalDays.height, paper: "plain")
        XCTAssertFalse(JournalDays.scriptureSpotIsEmpty(held))
        let before = try XCTUnwrap(DrawingTexts.journalLowest(held))
        XCTAssertLessThan(before, JournalDays.bandTop(1), "the card's foot, in Scripture's room")
        XCTAssertEqual(controller.addPassage(verses1to3, style: style), 3)
        let next = Array(store.texts().suffix(3))
        XCTAssertTrue(next.allSatisfy { $0.verseNumber && !$0.card && !$0.folded }, "verse boxes, as on any page")
        XCTAssertEqual(next[0].y, DrawingFormat.round1(before + 24 + next[0].padding), "under the lowest thing he has put on the page")
        XCTAssertEqual(next[0].x, 24 + next[0].padding, "from the left margin")
        XCTAssertNoThrow(try DrawingFormat.checked(store.drawing(width: JournalDays.width, height: JournalDays.height, paper: "plain")), "a page the format keeps")
    }

    /// The control: a sermon's page with the very same things on it (the same five boxes in the same places)
    /// takes the old rule, under everything on the page from the left margin, box for box as before.
    func testASermonsPageWithTheSameContentKeepsTheOldPlacement() throws {
        let (store, controller) = page(journal: false)
        let before = lowest(store)
        XCTAssertEqual(controller.addPassage(verse4, style: style), 1)
        let box = try XCTUnwrap(store.texts().last)
        let old = DrawingTexts.verseBoxes(verse4, style: style, top: DrawingTexts.verseTop(below: before), pageWidth: Double(JournalDays.width),
                                          most: DrawingFormat.maxTexts - JournalDays.headingBoxes().count)
        XCTAssertEqual([box], old, "exactly what the page took before the journal")
        XCTAssertFalse(box.card)
        XCTAssertFalse(box.folded)
        XCTAssertTrue(box.verseNumber)
        XCTAssertGreaterThan(box.y, JournalDays.bandTop(JournalDays.headings.count - 1), "under the last thing on the page, not in the first band")
        // And the pure rule says the same for any page that isn't a journal day's.
        let page = JournalDays.startPage()
        XCTAssertEqual(DrawingTexts.addedPassage(verse4, to: page, journal: false, style: style, lowest: before), old)
        XCTAssertNotEqual(DrawingTexts.addedPassage(verse4, to: page, journal: true, style: style, lowest: before), old)
    }

    func testAfterAStrokeOrABoxInTheSpotAJournalDayTakesTheOldRuleToo() throws {
        // Ink in the spot.
        let inked = page(journal: true, strokes: [written(JournalDays.bandTop(0) + 300)])
        let control = page(journal: false, strokes: [written(JournalDays.bandTop(0) + 300)])
        XCTAssertEqual(inked.1.addPassage(verse4, style: style), 1)
        XCTAssertEqual(control.1.addPassage(verse4, style: style), 1)
        // Verse boxes, not a card, as a sermon's page; but under his own writing, where a sermon's page puts
        // them under everything on it, which on a day's page is the foot of its printed lines.
        let onDay = try XCTUnwrap(inked.0.texts().last), onSermon = try XCTUnwrap(control.0.texts().last)
        XCTAssertEqual(onDay.card, false)
        XCTAssertEqual(onDay.x, onSermon.x)
        XCTAssertGreaterThan(onDay.y, JournalDays.bandTop(0) + 300, "under what he wrote")
        XCTAssertLessThan(onDay.y, JournalDays.bandTop(1) + 200, "not far from it")
        XCTAssertGreaterThan(onSermon.y, JournalDays.printedEnd - 300, "a sermon's page: under everything on it")
        // A typed box in the spot.
        var typed = DrawingData.Text(x: 80, y: JournalDays.bandTop(0) + 200, width: 300, size: 30, color: "ink", text: "John 3")
        typed.padding = 4
        let boxed = page(journal: true, texts: JournalDays.headingBoxes() + [typed])
        let boxedControl = page(journal: false, texts: JournalDays.headingBoxes() + [typed])
        XCTAssertEqual(boxed.1.addPassage(verse4, style: style), 1)
        XCTAssertEqual(boxedControl.1.addPassage(verse4, style: style), 1)
        let underTyped = try XCTUnwrap(boxed.0.texts().last)
        XCTAssertEqual(underTyped.card, false)
        XCTAssertGreaterThan(underTyped.y, typed.y, "under the box he typed")
        XCTAssertLessThan(underTyped.y, JournalDays.bandTop(1) + 200)
        XCTAssertGreaterThan(boxedControl.0.texts().last?.y ?? 0, underTyped.y)
        // Ink in another band leaves the spot empty: the verse still lands under Scripture.
        let elsewhere = page(journal: true, strokes: [written(JournalDays.bandTop(2) + 200), written(4200)])
        XCTAssertEqual(elsewhere.1.addPassage(verse4, style: style), 1)
        XCTAssertEqual(elsewhere.0.texts().last?.y, spotTop)
        XCTAssertEqual(elsewhere.0.texts().last?.folded, true)
        // A page of the day with no printed section (Pages › New Page): no spot, so the old rule.
        let blank = page(journal: true, texts: [])
        XCTAssertEqual(blank.1.addPassage(verse4, style: style), 1)
        XCTAssertEqual(blank.0.texts().last?.card, false)
        XCTAssertEqual(blank.0.texts().last?.y, DrawingTexts.verseTop(below: nil) + (blank.0.texts().last?.padding ?? 0))
    }

    func testAPassageOfSeveralVersesIsOneCardAndAnotherBiblesIsBoxesInTheSpot() throws {
        // Several verses: one card, the later verses' numbers raised, the whole passage's reference.
        for oneBox in [true, false] {
            var passage = verses1to3
            passage.oneBox = oneBox
            let placed = DrawingTexts.addedPassage(passage, to: JournalDays.startPage(), journal: true, style: style, lowest: 2500)
            XCTAssertEqual(placed.count, 1)
            let card = try XCTUnwrap(placed.first)
            XCTAssertTrue(card.card && card.folded)
            XCTAssertEqual(card.text, "First phrase. ² Another phrase of grace. ³ A third.\nExample 1:1–3 (\(StudyBible.id))")
            let quote = try XCTUnwrap(VerseCards.quote(card))
            XCTAssertEqual(VerseCards.shown(card, quote).passage,
                           Daily.Passage(book: "Example", chapter: 1, start: 1, end: 3), "opened, it shows every verse")
            XCTAssertEqual(card.x, spotLeft)
            XCTAssertEqual(card.y, spotTop)
        }
        // Another Bible's words can't be a card (a card shows the study Bible's): its verse boxes, in the spot.
        var other = verse4
        other.bible = "ESV"
        XCTAssertNil(DrawingTexts.scriptureCard(other, style: style, pageWidth: Double(JournalDays.width)))
        let boxes = DrawingTexts.addedPassage(other, to: JournalDays.startPage(), journal: true, style: style, lowest: 2500)
        XCTAssertEqual(boxes.count, 1)
        XCTAssertEqual(boxes.first?.card, false)
        XCTAssertEqual(boxes.first?.x, spotLeft)
        XCTAssertEqual(boxes.first?.y, spotTop)
        XCTAssertEqual(boxes.first?.text, "4 Grace and gracious words.\nExample 1:4 ESV")
        // Too long to end above the next heading (unfolded, it would cover Wait): the page's usual place.
        var long = PagePassage(book: "Example", chapter: 1, verses: (1...30).map {
            .init(number: $0, words: "Verse \($0) words that run on long enough to wrap onto a second line of the page at fourteen points.")
        })
        long.bible = "ESV"
        let under = DrawingTexts.addedPassage(long, to: JournalDays.startPage(), journal: true, style: style, lowest: 2500)
        XCTAssertEqual(under.first?.y, DrawingFormat.round1(2500 + 24 + (under.first?.padding ?? 0)))
        XCTAssertEqual(under, DrawingTexts.verseBoxes(long, style: style, top: DrawingTexts.verseTop(below: 2500), pageWidth: Double(JournalDays.width),
                                                      most: DrawingFormat.maxTexts - JournalDays.headingBoxes().count))
        // Verses that don't run on from one to the next can't be one card either.
        let gap = PagePassage(book: "Example", chapter: 1, verses: [.init(number: 1, words: "First."), .init(number: 4, words: "Fourth.")])
        XCTAssertNil(DrawingTexts.scriptureCard(gap, style: style, pageWidth: Double(JournalDays.width)))
        // A page as full of boxes as a page gets takes none, on a journal day as anywhere.
        var full = JournalDays.startPage()
        full.texts += Array(repeating: DrawingData.Text(x: 300, y: 4000, width: 200, size: 30, color: "ink", text: "x"),
                            count: DrawingFormat.maxTexts - full.texts.count)
        XCTAssertTrue(DrawingTexts.addedPassage(verse4, to: full, journal: true, style: style, lowest: 4100).isEmpty)
    }

    // MARK: The scroll to the new box

    func testTheScrollBringsTheNewBoxesLeftEdgeOnScreenAndLeavesAVisibleBoxAlone() {
        let box = CGRect(x: 44, y: 80, width: 612, height: 60)
        // All of it shows: the page stays where it is.
        XCTAssertNil(DrawingController.corner(showingAdded: box, in: CGRect(x: 0, y: 0, width: 1000, height: 700)))
        XCTAssertNil(DrawingController.corner(showingAdded: box, in: CGRect(x: 40, y: 60, width: 700, height: 300)))
        // Below the view, its edges across in view: down only, the box in the upper third, as before.
        let low = CGRect(x: 24, y: 2600, width: 612, height: 90)
        XCTAssertEqual(DrawingController.corner(showingAdded: low, in: CGRect(x: 0, y: 0, width: 1000, height: 700)),
                       CGPoint(x: 0, y: 2600 - 700.0 / 3))
        // The view over the right of a wide page: the old scroll kept its x (900) and the box stayed out of sight.
        let right = CGRect(x: 900, y: 0, width: 1000, height: 700)
        XCTAssertEqual(DrawingController.corner(showingAdded: box, in: right), CGPoint(x: 20, y: 0), "its left edge, a little in from the view's; no move down")
        XCTAssertEqual(DrawingController.corner(showingAdded: low, in: right), CGPoint(x: 0, y: 2600 - 700.0 / 3), "across and down")
        // Zoomed in, the box wider than the view: from its left edge.
        XCTAssertEqual(DrawingController.corner(showingAdded: low, in: CGRect(x: 300, y: 2500, width: 400, height: 300))?.x, 0)
        XCTAssertNil(DrawingController.corner(showingAdded: box, in: .zero), "no view reported yet: nothing to scroll")
    }

    func testAddingAVerseScrollsTheCanvasToItsLeftEdge() async throws {
        // The view far down and to the right of a journal day's page; the verse lands under Scripture, top left.
        let (store, controller) = page(journal: true, strokes: [written(4200, from: 1200, to: 1700)])
        controller.visible = CGRect(x: 900, y: 3900, width: 1000, height: 700)
        XCTAssertEqual(controller.addPassage(verse4, style: style), 1)
        let box = try XCTUnwrap(store.selectionBounds())
        for _ in 0..<40 where store.scrollToken == 0 { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(store.scrollToken, 1, "scrolled to the new box, once")
        XCTAssertEqual(store.scrollTarget.x, max(0, box.minX - DrawingController.addedBoxMargin))
        XCTAssertLessThanOrEqual(store.scrollTarget.x, box.minX, "the box's left edge is on screen")
        XCTAssertLessThan(store.scrollTarget.x, 900, "the old scroll kept the view's x")
        XCTAssertEqual(store.scrollTarget.y, max(0, box.minY - 700.0 / 3))
        // A box that lands fully in view moves nothing (a sermon's page, the verse under its writing).
        let (shown, sermonBox) = page(journal: false, texts: [], strokes: [written(100)])
        sermonBox.visible = CGRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertEqual(sermonBox.addPassage(verse4, style: style), 1)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(shown.scrollToken, 0, "already in view: the page isn't moved")
        withExtendedLifetime((store, controller, shown, sermonBox)) {}
    }

    // MARK: Coming back opens at the latest writing

    func testAJournalPageOpensAtItsLatestWritingAndAHeadingsOnlyPageAtTheTop() throws {
        let view = CGSize(width: 1000, height: 700)
        // Strokes at two heights: the latest is the one written last (here the higher one), not the lowest.
        let (store, _) = page(journal: true, strokes: [written(3400), written(900)])
        let latest = try XCTUnwrap(store.latestInk())
        XCTAssertEqual(latest.midY, 900, accuracy: 0.01)
        let corner = try XCTUnwrap(JournalBox.opening(ink: latest, texts: store.textList, view: view))
        XCTAssertEqual(corner.x, 0, "its middle across the view's, held at the page's left edge")
        XCTAssertEqual(corner.y, 900 - 700.0 / 3, accuracy: 0.01, "a third of the way down the view, as the overview's Latest")
        XCTAssertEqual(corner, DrawingController.corner(showingLatest: latest, view: view), "the page overview's Latest, reused")
        // Written the other way round, it opens far down the page.
        let (down, _) = page(journal: true, strokes: [written(900), written(3400, from: 1300, to: 1700)])
        let lower = try XCTUnwrap(JournalBox.opening(ink: down.latestInk(), texts: down.textList, view: view))
        XCTAssertEqual(lower.y, 3400 - 700.0 / 3, accuracy: 0.01)
        XCTAssertEqual(lower.x, 1000, accuracy: 0.01, "and across to the writing on the page's right")
        // Only its printed headings: the top.
        XCTAssertNil(JournalBox.opening(ink: nil, texts: JournalDays.headingBoxes(), view: view))
        XCTAssertNil(JournalBox.latestWriting(ink: nil, texts: JournalDays.headingBoxes()))
        // A heading the lasso carried down is still a printed heading, not writing.
        var carried = JournalDays.headingBoxes()
        carried[4].y += 900
        XCTAssertNil(JournalBox.opening(ink: nil, texts: carried, view: view))
        // Typed words and no ink: the box added last.
        var typed = DrawingData.Text(x: 200, y: 4000, width: 400, size: 30, color: "ink", text: "Thank you for today")
        typed.padding = 4
        let atTyped = try XCTUnwrap(JournalBox.opening(ink: nil, texts: JournalDays.headingBoxes() + [typed], view: view))
        XCTAssertEqual(atTyped.y, DrawingTexts.bounds(typed).midY - 700.0 / 3, accuracy: 0.01)
        // Ink wins over typed words; and with no view to fit it to, nothing is worked out.
        XCTAssertEqual(JournalBox.latestWriting(ink: latest, texts: JournalDays.headingBoxes() + [typed]), latest)
        XCTAssertNil(JournalBox.opening(ink: latest, texts: [], view: .zero))
    }

    // MARK: The head's wording

    func testTheHeadShowsTheDayAndNothingOfASermon() throws {
        let box = try XCTUnwrap(JournalBox(sermonUID: journalUID))
        XCTAssertEqual(box.day, day)
        XCTAssertEqual(box.title(today: "2026-12-05"), "Wednesday, 2 December")
        XCTAssertEqual(box.title(today: "2027-01-03"), "Wednesday, 2 December 2026", "the year when it isn't this one")
        XCTAssertEqual(JournalBox.kind, "Journal")
        XCTAssertEqual(box.writingIn(today: "2026-12-05"), "Writing in the journal, Wednesday, 2 December")
        XCTAssertEqual(box.exportName, "Journal 2026-12-02")
        XCTAssertEqual(box.exportSubtitle, "Wednesday, 2 December 2026")
        // A sermon's box, a note's, and a uid that names no day: not a journal day's.
        XCTAssertNil(JournalBox(sermonUID: nil))
        XCTAssertNil(JournalBox(sermonUID: UUID().uuidString.lowercased()))
        XCTAssertNil(JournalBox(sermonUID: JournalDays.prefix + "not-a-day"))
        var request = AppModel.DrawingRequest(leafUID: "leaf", pageUID: "page")
        XCTAssertNil(request.journal)
        request.sermonUID = UUID().uuidString.lowercased()
        XCTAssertNil(request.journal, "a sermon's box")
        request.sermonUID = journalUID
        XCTAssertEqual(request.journal?.day, day)
        // Done holds End sermon only on a sermon that is today's: never on a journal day, whatever sermon is.
        XCTAssertTrue(JournalBox.doneEndsSermon(sermonUID: "s1", todaysSermon: "s1"))
        XCTAssertFalse(JournalBox.doneEndsSermon(sermonUID: "s1", todaysSermon: "s2"))
        XCTAssertFalse(JournalBox.doneEndsSermon(sermonUID: "s1", todaysSermon: nil))
        XCTAssertFalse(JournalBox.doneEndsSermon(sermonUID: journalUID, todaysSermon: "s1"))
        XCTAssertFalse(JournalBox.doneEndsSermon(sermonUID: journalUID, todaysSermon: journalUID))
        XCTAssertFalse(JournalBox.doneEndsSermon(sermonUID: nil, todaysSermon: "s1"))
        // The strip, its editor and the tab's waiting page.
        XCTAssertEqual(JournalBox.changePassages, "Change the Passages…")
        XCTAssertEqual(JournalBox.inTrash, "This journal day is in Trash. Restore it from In Trash on the Journal page.")
        XCTAssertEqual(JournalBox.opensHere, "Another page is open. Finish it with Done, and this journal day opens here.")
        for words in [JournalBox.kind, JournalBox.passagesLabel, JournalBox.changePassages, JournalBox.passagesFieldLabel, JournalBox.passagesHint, JournalBox.inTrash,
                      JournalBox.opensHere, box.title(), box.writingIn(), box.exportName] {
            XCTAssertFalse(words.localizedCaseInsensitiveContains("sermon"), words)
        }
    }

    func testTheDrawersHintsLoseTheSermonOnAJournalDayAndKeepItOnASermon() {
        for tab in SermonTab.allCases {
            XCTAssertFalse(tab.about(journal: true).localizedCaseInsensitiveContains("sermon"), tab.rawValue)
            XCTAssertFalse(tab.drawerHint(journal: true).localizedCaseInsensitiveContains("sermon"), tab.rawValue)
            XCTAssertFalse(tab.drawerHint(journal: true).localizedCaseInsensitiveContains("preached"), tab.rawValue)
            XCTAssertEqual(tab.about, tab.about(journal: false))
            XCTAssertEqual(tab.drawerHint, tab.drawerHint(journal: false))
        }
        // A sermon's are word for word what they were.
        XCTAssertEqual(SermonTab.text.about, "The sermon's typed words")
        XCTAssertEqual(SermonTab.points.about, "The sermon's main points, with the time each was written")
        XCTAssertEqual(SermonTab.questions.about, "The sermon's questions, typed and marked on the handwriting")
        XCTAssertEqual(SermonTab.prayer.about, "The sermon's prayers")
        XCTAssertEqual(SermonTab.actions.about, "What you'll do about the sermon: its actions, typed and marked on the handwriting")
        XCTAssertEqual(SermonTab.points.drawerHint, "Add each main point as it's preached with + Main point.")
        XCTAssertEqual(SermonTab.questions.drawerHint(journal: true), SermonTab.questions.drawerHint, "no sermon in it to lose")
    }

    // MARK: In the box

    func testAJournalDaysBoxHasNoStartLineAndItsPageIsNeverCalledASermons() throws {
        let record = try model.actions.ensureJournalDay(day)
        model.openSermonBox(record)
        let request = try XCTUnwrap(model.drawing, model.problem ?? "the day's box didn't open")
        XCTAssertEqual(request.sermonUID, journalUID)
        XCTAssertNotNil(request.journal)
        // No Speaker · Title · Passage · Skip line: the row is Go to & cite at once, and nothing is noted for the day.
        XCTAssertFalse(model.showsStartLine(record))
        model.noteStartLine(record)
        XCTAssertNil(model.sermonSession.startLine[journalUID])
        // Even were one noted for it (a run begun on an older build's rule), the row never holds the line.
        model.sermonSession.startLine[journalUID] = true
        XCTAssertFalse(model.showsStartLine(record))
        // The page's kind, and what a full page says: "journal page", with the same way on.
        XCTAssertEqual(model.drawingPageKind, .journal)
        XCTAssertEqual(PagePassage.refusal(texts: 3, on: .journal), "This journal page is as long as a page gets. Pages › New Page carries on.")
        XCTAssertFalse(PagePassage.refusal(texts: 3, on: model.drawingPageKind).localizedCaseInsensitiveContains("sermon"))
        XCTAssertEqual(PagePassage.refusal(texts: DrawingFormat.maxTexts, on: .journal), PagePassage.fullOfBoxes)
        // Add to note from the Bible, with the day's box open: under Scripture, folded.
        // (The model holds the box's controller weakly, and it its canvas: each is kept while it's asked.)
        let journalPage = page(journal: request.journal != nil)
        withExtendedLifetime(journalPage) {
            model.activeDrawing = journalPage.1
            XCTAssertTrue(model.addToHandwrittenPage(verse4))
            XCTAssertNil(model.problem)
            XCTAssertEqual(journalPage.0.texts().last?.y, spotTop)
            XCTAssertEqual(journalPage.0.texts().last?.folded, true)
        }
        model.drawing = nil

        // The control: a sermon's box opens with the start line, and its page is a sermon's.
        let other = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-journal-box-" + UUID().uuidString)!, keepsArchive: false)
        other.refreshLibrary()
        other.location = .init(book: "Example", chapter: 1)
        let sermon = try XCTUnwrap(other.startNewSermon())
        XCTAssertNil(other.drawing?.journal)
        XCTAssertTrue(other.showsStartLine(sermon))
        XCTAssertEqual(other.drawingPageKind, .sermon)
        XCTAssertEqual(PagePassage.refusal(texts: 3, on: .sermon), "This page is as long as a page gets. Pages › New Page carries on.")
        let sermonPage = page(journal: other.drawing?.journal != nil)
        withExtendedLifetime(sermonPage) {
            other.activeDrawing = sermonPage.1
            XCTAssertTrue(other.addToHandwrittenPage(verse4))
            XCTAssertEqual(sermonPage.0.texts().last?.card, false, "the same page content in a sermon's box: the old rule")
            XCTAssertGreaterThan(sermonPage.0.texts().last?.y ?? 0, JournalDays.bandTop(JournalDays.headings.count - 1))
        }
        other.drawing = nil
    }

    func testTheEndCardNeverComesBackForAJournalDay() throws {
        let record = try model.actions.ensureJournalDay(day)
        // Words left waiting under a day's uid (an older build could have ended one as a sermon): no card for them.
        model.noteEndCardWords(for: record.uid, AppModel.UnkeptMainPoint(sermonUID: record.uid, title: "", words: "A main point", base: nil, typedAt: .now))
        model.recoverEndCard()
        XCTAssertNil(model.sermonSession.endCard, "Kept under Sermons I heard is never said of a journal day")
        // The control: a sermon's waiting words open its card, and a day's beside them never take its turn.
        let sermon = try model.actions.startSermon(title: "Held by God", heldOn: model.today)
        model.noteEndCardWords(for: sermon.uid, AppModel.UnkeptMainPoint(sermonUID: sermon.uid, title: "", words: "God holds", base: nil, typedAt: .distantPast))
        model.recoverEndCard()
        XCTAssertEqual(model.sermonSession.endCard?.sermonUID, sermon.uid)
    }
}
