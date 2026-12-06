import SwiftData
import XCTest

/// Writing a sermon down as it's preached (App/SermonCaptureModel.swift, docs/native-plan.md
/// decision 57): the Sermon button starting a sermon and then going back to its handwriting, a
/// passage typed while writing going there and cited (never an alert), the strip's order and the
/// chip being read, and which pages get the simple toolbar.
@MainActor
final class SermonCaptureTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "wol-sermon-capture-\(UUID().uuidString)")!
        model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    func ref(_ verse: Int?, _ end: Int? = nil) -> PassageRef {
        PassageRef(book: "Example", chapter: 1, verse: verse, endChapter: nil, endVerse: end)
    }

    func ink() -> DrawingData {
        DrawingData(height: 300, paper: "lined", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [60, 20, 0.5]])])
    }

    /// One tap starts a sermon dated today with a handwritten page open, before any verse is
    /// chosen; the next tap goes back to that page's handwriting rather than starting another; once
    /// the sermon is closed, or isn't today's, it starts a new one.
    func testTheSermonButtonStartsThenGoesBackToTheInk() throws {
        model.selection = nil
        model.sermonButton()
        let sermon = try XCTUnwrap(model.currentSermon)
        XCTAssertEqual(sermon.heldOn, model.today)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, "the drawing box opens at once")
        XCTAssertNil(model.sermonScrollUID)
        XCTAssertEqual(model.editing?.anchor.resource, sermon.resource, "a page on the sermon, no verse needed")
        XCTAssertTrue(model.isCapturePage(model.editing))
        XCTAssertNil(model.message, "nothing said over the page")
        XCTAssertTrue(actions.items(in: sermon).isEmpty)
        // While the box is open the button does nothing.
        let open = model.drawing?.id
        model.sermonButton()
        XCTAssertEqual(actions.sermons().count, 1)
        XCTAssertEqual(model.drawing?.id, open)
        XCTAssertTrue(model.keepLeafDrawing(ink(), close: true), model.problem ?? "")
        XCTAssertNil(model.drawing)
        let place = try XCTUnwrap(actions.sermonLastWritten(sermon))

        // Again, with no question between: the same sermon, the same page, the box on its ink.
        model.sermonButton()
        XCTAssertEqual(actions.sermons().count, 1)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid)
        XCTAssertEqual(model.drawing?.leafUID, place.leaf)
        XCTAssertEqual(model.drawing?.pageUID, place.page)
        XCTAssertEqual(model.drawing?.initial?.strokes.count, 1)
        model.drawing = nil

        // Closed: it's done with, so the button starts another.
        model.closeSermon()
        model.sermonButton()
        XCTAssertEqual(actions.sermons().count, 2)
        XCTAssertNotEqual(model.currentSermon?.uid, sermon.uid)
        model.drawing = nil

        // The sermon you're in from last week: today's instead (the untouched one, no third row for today).
        let old = try actions.startSermon(title: "Last week", heldOn: Day.string(.now.addingTimeInterval(-7 * 86_400)))
        model.changed()
        model.openSermon(old.uid)
        XCTAssertNil(model.todaysSermon)
        model.sermonButton()
        XCTAssertEqual(actions.sermons().count, 3)
        XCTAssertEqual(model.currentSermon?.heldOn, model.today)
    }

    /// w1-wave review: the front door's Take sermon notes (and the empty window's pill) is the
    /// Sermon button: with today's sermon written in, it goes back into it, never a second sermon.
    func testTakeSermonNotesGoesBackIntoTodaysSermonWrittenIn() throws {
        model.selection = nil
        model.chooseRole(.sermonNotes, onPhone: false)
        let sermon = try XCTUnwrap(model.currentSermon)
        XCTAssertTrue(model.keepLeafDrawing(ink(), close: true), model.problem ?? "")
        XCTAssertNotNil(actions.sermonLastWritten(sermon))
        model.chooseRole(.sermonNotes, onPhone: false)
        XCTAssertEqual(actions.sermons().count, 1, "no second sermon on Sunday")
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, "back on its ink")
        model.drawing = nil
        model.beginSermonNotes()
        XCTAssertEqual(actions.sermons().count, 1)
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
    }

    /// The four hours: last night's sermon, written in since, is still the one the plain tap goes to.
    func testTheSermonButtonGoesBackOverFourHours() {
        let now = Date.now
        XCTAssertTrue(AppModel.goesBack(heldOn: "2026-11-03", lastWritten: nil, today: "2026-11-03", now: now))
        XCTAssertTrue(AppModel.goesBack(heldOn: "2026-11-02", lastWritten: now.addingTimeInterval(-3 * 3600), today: "2026-11-03", now: now))
        XCTAssertFalse(AppModel.goesBack(heldOn: "2026-11-02", lastWritten: now.addingTimeInterval(-5 * 3600), today: "2026-11-03", now: now))
        XCTAssertFalse(AppModel.goesBack(heldOn: "2026-11-02", lastWritten: nil, today: "2026-11-03", now: now))
    }

    /// Today's sermon with no handwriting yet in its capture: the button adds a handwritten page.
    func testGoingBackWithoutInkOpensABlankPageOfTheSameSermon() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.drawing = nil
        XCTAssertTrue(model.resumeSermonCapture(sermon))
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid)
        XCTAssertEqual(model.drawing?.initial?.strokes.count, 0)
        XCTAssertEqual(actions.sermons().count, 1)
        XCTAssertTrue(actions.items(in: sermon).isEmpty)
        XCTAssertTrue(actions.fetch(WritingLeaf.self).isEmpty, "no leaf until there's writing")
    }

    /// A passage typed while writing: the reader goes there (the verses selected), it's cited in
    /// the sermon (once; not the main passage), and nothing is an alert, even a mistake.
    func testAPassageTypedWhileWritingGoesThereAndIsCited() throws {
        model.sermonButton()
        let sermon = try XCTUnwrap(model.currentSermon)
        // The Bible in one tile, the sermon's tab in another.
        let bibleTile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        _ = try XCTUnwrap(model.tiles.split(TabPage.sermonScroll(sermon.uid).id, beside: bibleTile, edge: .right))
        model.tiles.select(Tiles.Tab.bible)
        XCTAssertTrue(model.bibleOnScreen)
        XCTAssertTrue(model.tiles.fronts.contains(TabPage.sermonScroll(sermon.uid).id))
        model.location = .init(book: "Example", chapter: 1)
        model.selection = nil

        XCTAssertEqual(model.goWhileWriting("Example 1:2"), .went(ref(2), cited: true, already: false))
        XCTAssertEqual(model.selection?.start, 2)
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:2"])
        XCTAssertTrue(actions.sermonStretches(sermon).isEmpty, "Go to cites only: nothing printed, no mark at that verse")
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, "the box stays open, its page as it was")
        XCTAssertEqual(model.goWhileWriting("Example 1:2"), .went(ref(2), cited: false, already: true))
        XCTAssertEqual(actions.passages(of: sermon).count, 1)

        // The main passage is the strip's first chip: going there doesn't cite it.
        XCTAssertTrue(model.setMainPassage(sermon, "Example 1:4"))
        XCTAssertEqual(model.goWhileWriting("Example 1:4"), .went(ref(4), cited: false, already: true))
        XCTAssertEqual(actions.passages(of: sermon).count, 1)

        // Mistakes are said beside the field, never as an alert.
        if case .notAPassage = model.goWhileWriting("Nowhere 9:9") {} else { XCTFail("not a passage") }
        if case .notAPassage = model.goWhileWriting("Example 7") {} else { XCTFail("no verse 7 (a one-chapter book takes the number as a verse)") }
        if case .notAPassage = model.goWhileWriting("   ") {} else { XCTFail("nothing typed") }
        XCTAssertNil(model.problem)

        // Off a sermon's page, the field only goes there.
        model.drawing = nil
        model.editing = nil
        model.selection = .init(start: 1, end: 1)
        let verse = try XCTUnwrap(model.selectedAnchor())
        XCTAssertTrue(model.newNote(on: verse))
        XCTAssertEqual(model.goWhileWriting("Example 1:1"), .went(ref(1), cited: false, already: false))
        XCTAssertEqual(actions.passages(of: sermon).count, 1)
    }

    /// The strip: the main passage first (not repeated when it was cited too), then the passages
    /// cited in order; the chip being read is lit; a cited one can become the main passage or
    /// come off the list.
    func testTheStripsOrderAndWhatsBeingRead() throws {
        let sermon = try actions.startSermon(title: "Held", heldOn: model.today, passage: ref(1, 2))
        try actions.cite(ref(4), in: sermon)
        try actions.cite(ref(1, 2), in: sermon)
        try actions.cite(ref(nil), in: sermon)
        model.changed()
        var strip = model.sermonStrip(sermon)
        XCTAssertEqual(strip.map(\.label), ["Example 1:1–2", "Example 1:4", "Example 1"])
        XCTAssertEqual(strip.map(\.isMain), [true, false, false])

        // Reading verse 4: its chip and the whole chapter's are lit, not the main passage's.
        model.selection = .init(start: 4, end: 4)
        strip = model.sermonStrip(sermon)
        XCTAssertEqual(strip.map(\.reading), [false, true, true])
        XCTAssertEqual(model.readingLabel, "Example 1:4")
        model.selection = nil
        XCTAssertEqual(model.readingLabel, "Example 1")
        XCTAssertEqual(model.sermonStrip(sermon).map(\.reading), [true, true, true])

        let four = try XCTUnwrap(strip.first { $0.label == "Example 1:4" })
        model.makeMainPassage(four.passage, of: sermon)
        strip = model.sermonStrip(sermon)
        XCTAssertEqual(strip.first?.label, "Example 1:4")
        XCTAssertEqual(strip.map(\.label), ["Example 1:4", "Example 1:1–2", "Example 1"])
        let whole = try XCTUnwrap(strip.last)
        model.takeOffStrip(whole, of: sermon)
        XCTAssertEqual(model.sermonStrip(sermon).map(\.label), ["Example 1:4", "Example 1:1–2"])
        XCTAssertEqual(actions.passages(of: sermon, removed: true).count, 1, "taken off, kept to put back")
        XCTAssertNil(model.message)
        XCTAssertNil(model.problem)
    }

    /// The simple toolbar is for the capture's pages, new or saved; not My study's or a verse's.
    /// The switch is this device's.
    func testOnlyHeldLegacyPagesKeepTheCaptureToolbar() throws {
        let sermon = try actions.startSermon()
        let d = try actions.saveDrawing(ink())
        let note = try actions.addPage(to: sermon, body: DrawingFormat.reference(d.uid))
        model.open(note); model.openNoteLeaf(note)
        XCTAssertNotNil(model.drawing, "not moved yet: its existing box is retained")
        XCTAssertTrue(model.isCapturePage(model.editing))
        model.drawing = nil
        try actions.put(note, in: sermon, part: "discussion")
        model.open(note); XCTAssertFalse(model.isCapturePage(model.editing))
        XCTAssertEqual(model.sermonPart(of: model.editing), "discussion")
    }

    /// What a chip's peek shows on the Mac: a chapter's verses, or a passage's, never past the end.
    func testAPeekCoversThePassage() {
        XCTAssertEqual(model.peekPassage(ref(nil)), Daily.Passage(book: "Example", chapter: 1, start: 1, end: 4))
        XCTAssertEqual(model.peekPassage(ref(2)), Daily.Passage(book: "Example", chapter: 1, start: 2, end: 2))
        XCTAssertEqual(model.peekPassage(ref(2, 9)), Daily.Passage(book: "Example", chapter: 1, start: 2, end: 4))
    }

    // MARK: Back to the writing (lane sermon-passages, issue 7)

    func testResumeDoesNotReplaceUnsavedDraftWords() throws {
        let sermon = try actions.startSermon()
        let note = try actions.addPage(to: sermon, body: "Saved words")
        model.open(note); model.editing?.draftUID = "a-draft"; model.editing?.body += " Unsaved words"
        XCTAssertFalse(model.resumeSermonCapture(sermon)); XCTAssertNil(model.sermonScrollUID)
        XCTAssertTrue(model.editing?.body.hasSuffix("Unsaved words") == true)
    }
    func testNewHandwritingCallersUseTheBox() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        let first = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertTrue(model.keepLeafDrawing(ink(), close: true), model.problem ?? "")
        // A new handwritten page on the sermon's page: a page of its own, in the sermon's leaf.
        XCTAssertTrue(model.addSermonPage(handwritten: true))
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid); XCTAssertNil(model.sermonScrollUID)
        XCTAssertNotEqual(model.drawing?.pageUID, first)
        XCTAssertEqual(model.drawing?.initial?.strokes.count, 0)
        XCTAssertTrue(actions.items(in: sermon).isEmpty)
    }

    /// With the Bible behind the sermon's tab, Go to cites and leaves the reader alone: nothing comes
    /// forward over the page. With the Bible on screen in another tile, it moves there.
    func testGoToMovesTheReaderOnlyWhereTheBibleShows() throws {
        #if os(macOS)
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertFalse(model.bibleOnScreen, "the sermon's tab came forward over the Bible")
        let tab = TabPage.sermonScroll(sermon.uid).id
        XCTAssertTrue(model.tiles.fronts.contains(tab))
        XCTAssertEqual(model.goWhileWriting("Example 1:2"), .went(ref(2), cited: true, already: false))
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertNil(model.selection, "the reader didn't move")
        XCTAssertTrue(model.tiles.fronts.contains(tab), "the page stays in front")
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:2"], "cited all the same")
        #endif
    }
}
