import SwiftData
import XCTest

/// The sermon screens' logic (App/SermonModel.swift, docs/native-plan.md decision 55): the sermon
/// you're in, pages written into its parts, Add reference only, the outline's numbered points
/// moving with their notes, the shelf's search, All notes grouped by sermon, and the dates cards
/// and filters show.
@MainActor
final class SermonScreensTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "wol-sermon-screens-\(UUID().uuidString)")!
        model = makeModel()
    }

    func makeModel() -> AppModel {
        let m = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        m.location = .init(book: "Example", chapter: 1)
        return m
    }

    func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(model.chapter), start: verse, end: verse)
    }

    func ref(_ verse: Int, _ end: Int? = nil) -> PassageRef {
        PassageRef(book: "Example", chapter: 1, verse: verse, endChapter: nil, endVerse: end)
    }

    /// A sermon dated today that's the one you're in, on its page in the notes, with no box open.
    func inSermon(title: String = "") throws -> SermonSession {
        let sermon = try actions.startSermon(title: title, heldOn: model.today)
        model.changed()
        model.openSermon(sermon.uid)
        return sermon
    }

    /// Writes a typed page through the editor, as the sermon page's Type button and Save do.
    @discardableResult
    func typePage(_ words: String, part: String = "capture", kind: String = "note") throws -> Note {
        XCTAssertTrue(model.addSermonPage(part: part, kind: kind))
        model.editorText = words
        model.save()
        let uid = try XCTUnwrap(model.editing?.noteUID)
        model.editing = nil
        return try XCTUnwrap(actions.note(uid))
    }

    func bodies(_ sermon: SermonSession, part: String? = nil) -> [String] {
        actions.items(in: sermon).filter { part == nil || $0.part == part }.map { actions.body($0.note) }
    }

    /// New sermon: dated today, untitled, open on its page as the sermon you're in.
    func testNewSermonIsTheSermonYoureIn() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(sermon.heldOn, model.today)
        XCTAssertTrue(sermon.title.isEmpty)
        XCTAssertTrue(sermon.displayTitle.hasPrefix("Sermon, "))
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertTrue(model.showingSermon)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid)
        model.drawing = nil
        // All notes (or This chapter) leaves the page, not the sermon; closing it leaves the sermon.
        model.showingAll = true
        XCTAssertFalse(model.showingSermon)
        XCTAssertEqual(model.sermonUID, sermon.uid)
        model.closeSermon()
        XCTAssertNil(model.currentSermon)
        // A sermon in Trash is no longer the one you're in.
        model.openSermon(sermon.uid)
        try actions.trash(sermon)
        model.changed()
        XCTAssertNil(model.currentSermon)
    }

    /// Pages typed or written by hand go into the part they were started in; My study and
    /// Discussion add pages and never touch the capture's (idea 35).
    func testPagesGoIntoTheirPart() throws {
        let sermon = try inSermon()
        try typePage("Caught on Sunday")
        // By hand: the drawing box opens on a new page of the sermon's leaf, and it saves there, not as a note.
        XCTAssertTrue(model.addSermonPage(part: "capture", handwritten: true))
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid); XCTAssertNil(model.sermonScrollUID)
        XCTAssertTrue(model.keepLeafDrawing(DrawingData(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 20, 0.5]])]), close: true), model.problem ?? "")
        XCTAssertEqual(actions.sermonPieces(sermon.uid).count, 1)
        XCTAssertEqual(bodies(sermon).count, 1, "the handwriting is a leaf's, no page among the typed ones")
        // A kept legacy page still belongs to capture.
        let d = try actions.saveDrawing(DrawingData(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 20, 0.5]])]))
        let inked = try actions.addPage(to: sermon, body: DrawingFormat.reference(d.uid))
        XCTAssertTrue(inked.anchor.isSermonPage)
        model.editing = nil
        let sunday = actions.revisions(of: inked.uid).count
        try typePage("Worked out on Monday", part: "study")
        try typePage("Asked at small group", part: "discussion")
        XCTAssertEqual(bodies(sermon, part: "capture").first, "Caught on Sunday")
        XCTAssertEqual(actions.items(in: sermon).map(\.part), ["capture", "capture", "study", "discussion"])
        XCTAssertEqual(actions.revisions(of: inked.uid).count, sunday, "Sunday's ink wasn't touched")
        // A page's editor heading names the sermon and its part, not "Sermon notes".
        model.open(inked)
        XCTAssertEqual(model.writingHeading(try XCTUnwrap(model.editing)), sermon.displayTitle + " · Sermon capture")
        XCTAssertEqual(model.heading(inked.anchor), sermon.displayTitle)
        // The sermon's other pages share its anchor: they're "Also in this sermon", in its order,
        // not "also on these verses" (and no other sermon's).
        XCTAssertEqual(model.alsoOnVerse().map(\.uid), actions.items(in: sermon).map(\.note.uid).filter { $0 != inked.uid })
        // No sermon open: no page can be started.
        model.editing = nil
        model.closeSermon()
        XCTAssertFalse(model.addSermonPage())
    }

    /// Opening a page from any list makes its sermon the one you're in, and the first window
    /// opens in it again at the next launch (a view setting of this device).
    func testAPageOpenedEntersItsSermonWhichComesBackAtLaunch() throws {
        let sermon = try actions.startSermon(title: "Held by God")
        let page = try actions.addPage(to: sermon, body: "Romans 8 ink")
        XCTAssertNil(model.sermonUID)
        model.reveal(page)
        XCTAssertEqual(model.sermonUID, sermon.uid)
        XCTAssertEqual(model.editing?.noteUID, page.uid)
        XCTAssertTrue(model.showingSermon)
        let next = makeModel()
        XCTAssertEqual(next.sermonUID, sermon.uid)
        XCTAssertTrue(next.showingSermon)
        // Closed: not reopened.
        model.closeSermon()
        XCTAssertNil(makeModel().sermonUID)
    }

    /// Add reference only (idea 21): in a sermon, a citation and nothing in the note; else the
    /// reference alone at the end of the open note.
    func testAddReferenceOnly() throws {
        let sermon = try inSermon()
        let page = try typePage("Ink stays as it is")
        model.open(page)
        model.selection = .init(start: 1, end: 2)
        XCTAssertEqual(model.referenceOnlyTarget, "“\(sermon.displayTitle)”")
        model.addSelectionReferenceOnly()
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:1–2"])
        XCTAssertEqual(actions.passages(of: sermon).first?.noteUID, page.uid)
        XCTAssertEqual(actions.body(page), "Ink stays as it is")
        // Again: cited once.
        model.addSelectionReferenceOnly()
        XCTAssertEqual(actions.passages(of: sermon).count, 1)
        // A passage's peek does the same.
        model.addReferenceOnly(Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4))
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:1–2", "Example 1:4"])
        // Out of the sermon, with an ordinary note open: its reference alone, saved, and the note shows there.
        model.editing = nil
        model.closeSermon()
        let note = try actions.newNote(anchor(1), body: "On the first verse")
        model.open(note)
        model.selection = .init(start: 4, end: 4)
        model.addSelectionReferenceOnly()
        XCTAssertEqual(actions.body(note), "On the first verse\n\nExample 1:4")
        XCTAssertEqual(model.notesMentioning(verse: 4).map(\.uid), [note.uid])
        // Neither open: nothing to add to.
        model.editing = nil
        XCTAssertNil(model.referenceOnlyTarget)
    }

    /// Main points are numbered in their part, and a point moves with the notes under it (idea 28).
    func testMainPointsNumberAndMoveWithTheirNotes() throws {
        let sermon = try inSermon()
        try typePage("Opening")
        model.addMainPoint("God's love holds")
        try typePage("Under the first")
        model.addMainPoint("Nothing separates")
        try typePage("Under the second")
        let items = actions.items(in: sermon)
        XCTAssertEqual(items.map { actions.body($0.note) }, ["Opening", "God's love holds", "Under the first", "Nothing separates", "Under the second"])
        let numbers = SermonRecord.pointNumbers(items)
        XCTAssertEqual(items.compactMap { numbers[$0.note.uid] }, [1, 2])
        XCTAssertEqual(SermonRecord.sections(items).map(\.count), [1, 2, 2])
        // The second point up: it and its note go before the first; the opening note stays first.
        model.moveSermonItem(items[3], by: -1, in: sermon)
        XCTAssertEqual(bodies(sermon), ["Opening", "Nothing separates", "Under the second", "God's love holds", "Under the first"])
        XCTAssertNil(SermonRecord.movingSection(of: items[3].note.uid, by: -1, in: actions.items(in: sermon)), "already first after the opening")
        // A note moves alone; a note made a point keeps its place; another part keeps its words.
        let moved = actions.items(in: sermon)
        model.moveSermonItem(moved[4], by: -1, in: sermon)
        XCTAssertEqual(bodies(sermon).suffix(2), ["Under the first", "God's love holds"])
        model.placeSermonItem(actions.items(in: sermon)[0], kind: "point", in: sermon)
        XCTAssertEqual(actions.items(in: sermon)[0].kind, "point")
        XCTAssertEqual(SermonRecord.pointNumbers(actions.items(in: sermon)).count, 3)
        model.placeSermonItem(actions.items(in: sermon)[0], part: "study", in: sermon)
        XCTAssertEqual(actions.items(in: sermon).last?.part, "study")
        XCTAssertEqual(bodies(sermon, part: "study"), ["Opening"])
    }

    /// The shelf finds a sermon by title, speaker, day ("October"), passage ("Example 1") and the
    /// words on its pages (idea 53); its card shows the day first and the top of its handwriting.
    func testTheShelfFindsSermons() throws {
        let held = try actions.startSermon(title: "Held by God", speaker: "Pastor Ann", heldOn: "2026-10-04", passage: ref(1, 2), speakerReads: "ESV")
        try actions.cite(ref(4), in: held)
        let drawing = try actions.saveDrawing(DrawingData(height: 300, paper: "plain", strokes: [
            .init(tool: "pen", color: "ink", size: 4, points: [[10, 10, 0.5], [40, 20, 0.5]]),
        ]))
        try actions.addPage(to: held, body: "adoption as sons\n\n" + DrawingFormat.reference(drawing.uid))
        let other = try actions.startSermon(title: "Grace upon grace", speaker: "Pastor Ben", heldOn: "2026-09-27")
        model.changed()
        let cards = model.sermonCards()
        XCTAssertEqual(cards.map(\.title), ["Held by God", "Grace upon grace"])
        XCTAssertEqual(cards[0].dayLabel, "Sun 4 Oct 2026")
        XCTAssertEqual(cards[0].thumbnail, drawing.uid)
        XCTAssertEqual(cards[0].passages, "Example 1:1–2, Example 1:4")
        func found(_ q: String) -> [String] { model.findSermons(q).map(\.title) }
        XCTAssertEqual(found("ann"), ["Held by God"])
        XCTAssertEqual(found("October"), ["Held by God"])
        XCTAssertEqual(found("september 27"), ["Grace upon grace"])
        XCTAssertEqual(found("2026-09-27"), ["Grace upon grace"])
        XCTAssertEqual(found("Example 1:4"), ["Held by God"], "a cited passage")
        XCTAssertEqual(found("Example 1"), ["Held by God"])
        XCTAssertEqual(found("adoption"), ["Held by God"], "the words on its pages")
        XCTAssertEqual(model.findSermons("adoption", pageWords: false).count, 0)
        XCTAssertEqual(found("esv"), ["Held by God"])
        XCTAssertEqual(found(""), ["Held by God", "Grace upon grace"])
        XCTAssertEqual(actions.sermons(matching: "Sunday 4 October").map(\.uid), [held.uid])
        try actions.trash(other)
        model.changed()
        XCTAssertEqual(found("grace"), [])
    }

    /// All notes' search groups notes under their sermon (idea 53): a sermon its words find by
    /// itself brings its notes; a note found by its own words sits under its sermon.
    func testAllNotesGroupsBySermon() throws {
        let held = try actions.startSermon(title: "Held by God", speaker: "Pastor Ann", heldOn: "2026-10-04")
        let page = try actions.addPage(to: held, body: "Ink")
        let onVerse = try actions.newNote(anchor(2), body: "grace in the passage")
        try actions.put(onVerse, in: held, part: "study")
        let loose = try actions.newNote(anchor(4), body: "grace elsewhere")
        model.changed()
        model.showingAll = true
        // By the speaker: the sermon, with both its notes, though their words don't say "Ann".
        model.filter.query = "Pastor Ann"
        var result = model.sermonGroups(model.allNotes())
        XCTAssertEqual(result.groups.map(\.card.title), ["Held by God"])
        XCTAssertEqual(result.groups[0].notes.map(\.uid), [page.uid, onVerse.uid])
        XCTAssertTrue(result.groups[0].byItself)
        XCTAssertTrue(result.rest.isEmpty)
        // By words: the note in the sermon under it, the other note on its own.
        model.filter.query = "grace"
        result = model.sermonGroups(model.allNotes())
        XCTAssertEqual(result.groups.map(\.card.title), ["Held by God"])
        XCTAssertEqual(result.groups[0].notes.map(\.uid), [onVerse.uid])
        XCTAssertFalse(result.groups[0].byItself)
        XCTAssertEqual(result.rest.map(\.uid), [loose.uid])
        // Nothing typed: nothing grouped.
        model.filter.query = ""
        XCTAssertTrue(model.sermonGroups(model.allNotes()).groups.isEmpty)
    }

    /// Cards and filters say which date they mean (idea 59).
    func testDatesSayWhatTheyMean() {
        var filter = NoteFilter()
        XCTAssertEqual(filter.datesLabel(.week), "Edited in the past 7 days")
        XCTAssertEqual(filter.datesLabel(.any), "Any date")
        filter.dateField = "created"
        XCTAssertEqual(filter.datesLabel(.thisMonth), "Written this month")
        XCTAssertEqual(filter.datesLabel(.today), "Written today")
        let written = Date(timeIntervalSince1970: 1_790_000_000)
        XCTAssertFalse(AppModel.noteDates(written: written, edited: written.addingTimeInterval(30)).contains("Edited"))
        let later = AppModel.noteDates(written: written, edited: written.addingTimeInterval(3 * 86_400))
        XCTAssertTrue(later.hasPrefix("Written ") && later.contains(" · Edited "), later)
        XCTAssertEqual(SermonRecord.dayLabel("2026-10-05", long: true), "Monday 5 October 2026")
        XCTAssertNil(SermonRecord.dayLabel(nil))
    }

    /// The fields' changes go through StudyActions, and a typed main passage is the reader's.
    func testFieldsAndMainPassage() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        model.renameSermon(sermon, title: "Held by God", speaker: "Pastor Ann")
        XCTAssertEqual([sermon.title, sermon.speaker], ["Held by God", "Pastor Ann"])
        XCTAssertTrue(model.setMainPassage(sermon, "Example 1:1-2"))
        XCTAssertEqual(sermon.mainPassage?.formatted, "Example 1:1–2")
        XCTAssertFalse(model.setMainPassage(sermon, "Nowhere 9"))
        XCTAssertNotNil(model.problem)
        XCTAssertTrue(model.setMainPassage(sermon, ""))
        XCTAssertNil(sermon.mainPassage)
        model.renameSermon(sermon, heldOn: .some(nil))
        XCTAssertNil(sermon.heldOn)
        XCTAssertTrue(model.cite("Example 1:3", in: sermon))
        // The main passage cleared stays cited (lane sermon-passages), first.
        XCTAssertEqual(actions.passages(of: sermon).map(\.label), ["Example 1:1–2", "Example 1:3"])
        // A translation that isn't in the library is a label, with nothing to compare.
        model.renameSermon(sermon, speakerReads: "Nowhere Version")
        XCTAssertNil(model.speakerTranslation(sermon))
    }
}
