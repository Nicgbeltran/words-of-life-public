import SwiftData
import XCTest

/// The journal's days (lane journal, docs/lanes/journal.md; Model/JournalDays.swift, App/JournalModel.swift):
/// a journal day is a sermon record whose uid names a day, written in the sermon's box, and never a sermon
/// anywhere else. One day across devices (one record by its uid, one leaf, one first page, the printed
/// section once), nothing made for a day he only opened, and the day turning at 3 a.m.
@MainActor
final class JournalDaysTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }

    let day = "2026-12-02"
    var uid: String { JournalDays.prefix + day }
    var first: String { JournalDays.firstPage(day) }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-journal-days-" + UUID().uuidString)!, keepsArchive: false)
        model.refreshLibrary()
        model.location = .init(book: "Example", chapter: 1)
    }

    // MARK: Helpers

    private func stroke(_ x: Double, _ y: Double) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[x, y, 0.5], [x + 40, y + 10, 0.7]])
    }

    /// Where `stroke(x, y)` is on the page once kept: its points, and half its width around them.
    private func place(_ x: Double, _ y: Double) -> CGRect { CGRect(x: x - 4, y: y - 4, width: 48, height: 18) }

    /// A journal day's first page as the box hands it to a save: the printed section and these strokes.
    private func page(_ strokes: [DrawingData.Stroke]) -> DrawingData {
        var page = JournalDays.startPage()
        page.strokes = strokes
        return page
    }

    private func ref(_ verse: Int) -> PassageRef {
        PassageRef(book: "Example", chapter: 1, verse: verse, endChapter: nil, endVerse: nil)
    }

    private func local(_ year: Int, _ month: Int, _ dayOfMonth: Int, _ hour: Int, _ minute: Int) throws -> Date {
        try XCTUnwrap(Calendar.current.date(from: DateComponents(year: year, month: month, day: dayOfMonth, hour: hour, minute: minute)))
    }

    private func headingIDs() -> [String] { (0..<JournalDays.headingBoxes().count).map { JournalDays.headingID(day, $0) } }

    /// What a day's first page shows in a study: its text boxes, and where its strokes are.
    private func shown(_ study: StudyActions) throws -> (texts: [WritingElement], strokes: [CGRect]) {
        let leaf = try XCTUnwrap(study.leaf(SermonScroll.leafUID(uid)))
        let elements = study.leafElements(leaf, page: first)
        let strokes = elements.filter { $0.kind == "stroke" }.compactMap { WritingLeaves.bounds($0) }.sorted { $0.minY < $1.minY }
        return (elements.filter { $0.kind == "text" }, strokes)
    }

    /// A stroke's place by its order down the page: a failure, not a trap, when it isn't there.
    private func at(_ places: [CGRect], _ index: Int) throws -> CGRect {
        try XCTUnwrap(places.indices.contains(index) ? places[index] : nil, "no stroke \(index) on the page")
    }

    private func same(_ a: CGRect, _ b: CGRect, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.minX, b.minX, accuracy: 0.5, what, file: file, line: line)
        XCTAssertEqual(a.minY, b.minY, accuracy: 0.5, what, file: file, line: line)
        XCTAssertEqual(a.width, b.width, accuracy: 0.5, what, file: file, line: line)
        XCTAssertEqual(a.height, b.height, accuracy: 0.5, what, file: file, line: line)
    }

    /// The archive's sermon rows, as bytes to compare.
    private func sermonStudy(_ context: ModelContext) throws -> [String: Data] {
        let archive = try StudyExport.build(context)
        let study = try XCTUnwrap(archive["sermon_study"] as? [String: Any])
        var out: [String: Data] = [:]
        for key in ["sermons", "passages", "entries"] {
            out[key] = try JSONSerialization.data(withJSONObject: study[key] ?? [Any](), options: [.sortedKeys])
        }
        return out
    }

    // MARK: The day's rules

    func testTheUIDRuleBothWays() throws {
        XCTAssertEqual(JournalDays.uid("2026-12-02"), "journal-2026-12-02")
        XCTAssertNil(JournalDays.uid("2026-13-40"), "not a day")
        XCTAssertNil(JournalDays.uid("today"))
        XCTAssertEqual(JournalDays.day(of: "journal-2026-12-02"), "2026-12-02")
        XCTAssertNil(JournalDays.day(of: UUID().uuidString.lowercased()), "a sermon's uid names no day")
        XCTAssertNil(JournalDays.day(of: "journal-someday"))
        XCTAssertTrue(JournalDays.isJournal("journal-2026-12-02"))
        XCTAssertFalse(JournalDays.isJournal(UUID().uuidString.lowercased()))
        XCTAssertFalse(JournalDays.isJournal(nil as String?))

        let sermon = try actions.startSermon(title: "Held by God")
        XCTAssertFalse(sermon.isJournalDay)
        XCTAssertNil(sermon.journalDay)
        let record = try actions.ensureJournalDay(day)
        XCTAssertTrue(record.isJournalDay)
        XCTAssertEqual(record.uid, uid)
        XCTAssertEqual(record.journalDay, day)
        XCTAssertNil(record.heldOn, "the day is read from the uid: an older build must not take it for today's sermon")
        XCTAssertEqual(record.displayTitle, "Journal, 2 December 2026", "named for its day, never “Sermon, …”")
        XCTAssertThrowsError(try actions.ensureJournalDay("someday"))
    }

    func testTheDayTurnsAtThree() throws {
        XCTAssertEqual(JournalDays.today(now: try local(2026, 12, 3, 0, 30)), "2026-12-02", "00:30 is still last night")
        XCTAssertEqual(JournalDays.today(now: try local(2026, 12, 3, 2, 59)), "2026-12-02")
        XCTAssertEqual(JournalDays.today(now: try local(2026, 12, 3, 3, 0)), "2026-12-03", "the new day at 3 a.m.")
        XCTAssertEqual(JournalDays.nextTurn(after: try local(2026, 12, 3, 0, 30)), try local(2026, 12, 3, 3, 0))
        XCTAssertEqual(JournalDays.nextTurn(after: try local(2026, 12, 3, 3, 0)), try local(2026, 12, 4, 3, 0))

        // With the app open: what shows the journal's day is drawn again when it turns, and only then.
        model.journalDayCheck(now: try local(2026, 12, 3, 2, 59))
        let before = model.journalState.revision
        XCTAssertFalse(model.journalDayCheck(now: try local(2026, 12, 3, 2, 59)))
        XCTAssertEqual(model.journalState.revision, before)
        XCTAssertTrue(model.journalDayCheck(now: try local(2026, 12, 3, 3, 0)), "3 a.m. turns the day's line")
        XCTAssertEqual(model.journalState.revision, before + 1)
        XCTAssertFalse(model.journalDayCheck(now: try local(2026, 12, 3, 9, 0)))
        XCTAssertEqual(model.journalToday, JournalDays.today())
    }

    func testTheStartPageIsTwiceASermonsWithTheSectionOnItsTopHalf() throws {
        let start = JournalDays.startPage()
        XCTAssertEqual(start.width, 1900)
        XCTAssertEqual(start.height, 6000)
        XCTAssertEqual(start.paper, "plain")
        XCTAssertTrue(start.strokes.isEmpty)
        let sword = Array(start.texts.prefix(5))
        XCTAssertEqual(sword.map(\.text), ["Scripture", "Wait", "Observe", "Request", "Dedicate"])
        XCTAssertTrue(start.texts.allSatisfy { !$0.locked }, "unlocked: a lasso sweep carries a heading down with the writing under it")
        XCTAssertTrue(start.texts.allSatisfy(\.bold))
        let tops = sword.map(\.y)
        XCTAssertEqual(zip(tops, tops.dropFirst()).map { $1 - $0 }, [600, 600, 600, 600], "600 units apart")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(tops.first), 160, "clear of the box's floating tools")
        XCTAssertLessThan(try XCTUnwrap(tops.last), Double(start.height) / 2, "the SWORD section is the top half")
        // As printed is as kept: the box's own check changes nothing of the headings.
        XCTAssertEqual(try DrawingFormat.checked(start).texts, start.texts)
        let blank = JournalDays.blankPage()
        XCTAssertEqual([blank.width, blank.height], [1900, 6000])
        XCTAssertTrue(blank.texts.isEmpty, "a later page of the day has nothing printed")

        // The day's first page is the same on every device, shaped as any page's uid.
        XCTAssertNotNil(UUID(uuidString: first))
        XCTAssertEqual(JournalDays.firstPage(day), first)
        XCTAssertNotEqual(JournalDays.firstPage("2026-12-03"), first)

        model.openJournalDay(day)
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.sermonUID, uid)
        XCTAssertEqual(request.pageUID, first, "never a random first page: two devices' first strokes land on one")
        XCTAssertEqual(request.leafUID, SermonScroll.leafUID(uid))
        XCTAssertEqual(request.initial, start, "the journal's own page, never his sermon template")
        XCTAssertEqual(request.leafBaseline.map(\.id), headingIDs(), "the printed headings under ids every device gives them")
        // Pages › New Page: a random page, the same size, nothing printed.
        model.drawing = nil
        model.openSermonBox(try XCTUnwrap(actions.journalDay(day)), newPage: true)
        let second = try XCTUnwrap(model.drawing)
        XCTAssertNotEqual(second.pageUID, first)
        XCTAssertEqual(second.initial, blank)
        XCTAssertTrue(second.leafBaseline.isEmpty)
    }

    /// The FASTER Scale check-in, from his Obsidian daily note template, printed under the SWORD section
    /// (the author, 2026-12-02: "add one faster scale to journal"): its seven stages in the template's order, then
    /// Today's Summary's three lines, with open whiteboard left under it.
    func testTheFasterScaleCheckInIsPrintedUnderTheSwordSection() throws {
        let start = JournalDays.startPage(), texts = start.texts
        let faster = Array(texts.dropFirst(JournalDays.headings.count))
        XCTAssertEqual(faster.map(\.text), ["FASTER Scale", "Restoration", "Forgetting Priorities (F)", "Anxiety (A)", "Speeding Up (S)",
                                           "Ticked Off (T)", "Exhausted (E)", "Relapsed / Moral Failure (R)", "Today’s Summary",
                                           "Double Bind I’m facing", "Commitment to Change for tomorrow", "Who I’ll reach out to"])
        let tops = texts.map(\.y)
        XCTAssertEqual(tops, tops.sorted(), "down the page in order")
        XCTAssertEqual(Set(tops).count, tops.count, "no two lines on one row")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(faster.first).y, JournalDays.bandTop(JournalDays.headings.count), "under Dedicate's room")
        XCTAssertLessThan(JournalDays.printedEnd, Double(start.height) - 500, "open whiteboard under it on the page as it starts")
        XCTAssertGreaterThan(try XCTUnwrap(texts.last).y + JournalDays.summaryRoom, JournalDays.printedEnd - 1)
        XCTAssertTrue(texts.allSatisfy { $0.x == JournalDays.headingLeft && JournalDays.isPrinted($0) })
        XCTAssertTrue(texts.allSatisfy { Double(DrawingTexts.box($0).maxX) < 1000 }, "each within the width the box opens on")
        XCTAssertEqual(try DrawingFormat.checked(start).texts, texts, "as printed is as kept")
        // Every line has its own id, the same on every device; the SWORD headings' are their places, as before.
        let ids = JournalDays.headingElements(day).map(\.id)
        XCTAssertEqual(ids.count, 17)
        XCTAssertEqual(Set(ids).count, 17)
        XCTAssertEqual(Array(ids.prefix(5)), (0..<5).map { JournalDays.headingID(day, $0) })
        // His own words are his, even a stage's name typed by him.
        let own = DrawingData.Text(x: 300, y: 4000, width: 300, size: 30, color: "ink", text: "Anxiety (A)")
        XCTAssertFalse(JournalDays.isPrinted(own))
        // A passage added later goes under what he wrote, never under the check-in's foot.
        var written = start
        written.strokes = [DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[100, 900, 0.5], [220, 930, 0.6]])]
        XCTAssertEqual(DrawingTexts.journalLowest(written), 930)
        XCTAssertNil(DrawingTexts.journalLowest(start), "printed lines are not his writing")
    }

    // MARK: Never a sermon

    func testSermonsHoldsNoJournalDayAndJournalDaysNoSermon() throws {
        let sermon = try actions.startSermon(title: "Held by God", heldOn: model.today)
        let record = try actions.ensureJournalDay(day)
        XCTAssertEqual(actions.sermons().map(\.uid), [sermon.uid])
        XCTAssertEqual(actions.journalDays(written: false).map(\.uid), [uid])
        XCTAssertEqual(Set(actions.everySession().map(\.uid)), [sermon.uid, uid])
        // Sermon search, the shelf and the sidebar read `sermons()`.
        XCTAssertTrue(actions.sermons(matching: "Journal").isEmpty)
        // The sermon itself may be dated in December: what matters is that no day's record comes back.
        XCTAssertFalse(actions.sermons(matching: "December").contains { $0.isJournalDay })
        XCTAssertFalse(actions.sermons(matching: "2026").contains { $0.isJournalDay })
        XCTAssertTrue(model.findSermons("Journal").isEmpty)
        XCTAssertEqual(model.sermonCards().map(\.id), [sermon.uid])
        XCTAssertEqual(model.sermonRailCards().map(\.id), [sermon.uid])
        XCTAssertTrue(actions.sundayPreparations().isEmpty)
        // In the Trash it is still no sermon.
        try actions.trash(record)
        XCTAssertTrue(actions.sermons(inTrash: true).isEmpty)
        XCTAssertEqual(actions.journalDays(inTrash: true, written: false).map(\.uid), [uid])
        try actions.trash(sermon)
        XCTAssertEqual(actions.sermons(inTrash: true).map(\.uid), [sermon.uid])
        XCTAssertTrue(actions.journalDays(inTrash: true, written: false).allSatisfy(\.isJournalDay))
    }

    func testAJournalDayIsNeverTheSermonYouAreIn() throws {
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.sermonUID, uid, model.problem ?? "")
        XCTAssertNil(model.sermonUID, "opening a day enters no sermon")
        XCTAssertFalse(model.showingSermon)
        XCTAssertNil(model.currentSermon)
        XCTAssertNil(model.todaysSermon)
        XCTAssertNil(model.sermonToWriteIn)
        XCTAssertNil(model.untouchedSermonToday(), "an opened, unwritten day is never today's sermon")

        model.enterSermon(uid)
        XCTAssertNil(model.sermonUID)
        XCTAssertFalse(model.opensIntoSermon(uid), "its heldOn is always nil, which opened every undated sermon")
        // Whatever a setting or an older build left behind.
        model.sermonUID = uid
        XCTAssertNil(model.currentSermon)
        XCTAssertNil(model.todaysSermon)
        model.sermonUID = nil
        model.defaults.set(uid, forKey: "openSermon")
        model.restoreSermon()
        XCTAssertNil(model.sermonUID, "the launch never comes back into a journal day")

        // Every way in for a sermon's uid lands on the day's own page.
        model.drawing = nil
        model.openSermon(uid)
        XCTAssertEqual(model.drawing?.sermonUID, uid)
        XCTAssertEqual(model.drawing?.pageUID, first)
        XCTAssertNil(model.sermonUID)
        XCTAssertNil(model.currentSermon)
    }

    /// The data-safety review's F1: after journalling in the morning the Sermon button resumed the journal day.
    func testAfterJournalThenDoneTheSermonButtonStartsANewSermon() throws {
        model.openJournalDay()
        let today = model.journalToday, journal = JournalDays.prefix + today
        XCTAssertEqual(model.drawing?.sermonUID, journal, model.problem ?? "")
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: true), model.problem ?? "")
        XCTAssertNil(model.drawing)
        let pieces = actions.sermonPieces(journal).map(\.uid)
        XCTAssertFalse(pieces.isEmpty)

        model.sermonButton()
        let sermons = actions.sermons()
        XCTAssertEqual(sermons.count, 1, "a new sermon, not the journal day resumed")
        let sermon = try XCTUnwrap(sermons.first)
        XCTAssertFalse(sermon.isJournalDay)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, model.problem ?? "")
        XCTAssertEqual(model.currentSermon?.uid, sermon.uid)
        XCTAssertEqual(actions.sermonPieces(journal).map(\.uid), pieces, "the day gained no piece")
        XCTAssertTrue(actions.sermonPieces(sermon.uid).isEmpty)
    }

    /// With the day's page still open the button doesn't bring its tab forward as a sermon's: the new sermon
    /// is made and waits for the page to finish.
    func testTheSermonButtonOverAnOpenJournalPageNeverLandsInIt() throws {
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.sermonUID, uid)
        model.sermonButton()
        let sermon = try XCTUnwrap(actions.sermons().first)
        XCTAssertFalse(sermon.isJournalDay)
        XCTAssertEqual(model.sermonBoxQueued?.sermon, sermon.uid, "the sermon's box waits for the journal page to finish")
        XCTAssertEqual(model.drawing?.sermonUID, uid, "the open page is still the day's")
        XCTAssertNil(model.currentSermon)
        XCTAssertTrue(actions.sermonPieces(uid).isEmpty)
    }

    // MARK: Nothing made until he writes

    func testADayOpenedAndNotWrittenHasOnlyItsRecord() throws {
        model.openJournalDay(day)
        model.drawing = nil
        model.openJournalDay(day)
        XCTAssertEqual(actions.fetch(SermonSession.self).count, 1, "one small row, however often it is opened")
        let record = try XCTUnwrap(actions.journalDay(day))
        XCTAssertNil(record.startedAt, "not begun by being opened")
        XCTAssertNil(record.heldOn)
        XCTAssertNil(record.mainPassage)
        XCTAssertTrue(actions.fetch(WritingLeaf.self).isEmpty)
        XCTAssertTrue(actions.fetch(WritingPiece.self).isEmpty)
        XCTAssertTrue(actions.journalDays().isEmpty, "a day he only looked at isn't listed")
        XCTAssertTrue(model.journalRows().isEmpty)
        XCTAssertTrue(model.journalWrittenDays().isEmpty)

        // The page as printed, untouched, saves nothing, whatever asks for the save.
        XCTAssertTrue(model.keepLeafDrawing(JournalDays.startPage(), close: true), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertNil(actions.journalDay(day)?.startedAt)
        XCTAssertTrue(actions.fetch(WritingLeaf.self).isEmpty)
        XCTAssertTrue(actions.fetch(WritingPiece.self).isEmpty)
        XCTAssertTrue(actions.journalDays().isEmpty)
    }

    func testTheFirstSaveBeginsTheDayAndPrintsTheSectionOnce() throws {
        model.openJournalDay(day)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: false), model.problem ?? "")
        let record = try XCTUnwrap(actions.journalDay(day))
        XCTAssertNotNil(record.startedAt, "begun by its first writing")
        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(uid)))
        XCTAssertEqual(leaf.kind, "sermon")
        XCTAssertEqual(leaf.sessionUID, uid)
        XCTAssertEqual(leaf.title, "Journal, 2 December 2026")
        let section = JournalDays.sectionPiece(day)
        var printed = actions.fetch(WritingPiece.self).filter { $0.uid == section }
        XCTAssertEqual(printed.count, 1, "the printed section, one piece")
        XCTAssertEqual(printed.first?.elementList.map(\.id), headingIDs())
        XCTAssertEqual(printed.first?.pageUID, first)
        XCTAssertEqual(printed.first?.sessionUID, uid)
        var page1 = try shown(actions)
        XCTAssertEqual(page1.texts.map(\.id).sorted(), headingIDs().sorted(), "five headings, each under its own id")
        XCTAssertEqual(page1.strokes.count, 1)
        same(try at(page1.strokes, 0), place(100, 700), "the stroke where it was written")

        // The next save writes the stroke and nothing of the section again.
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700), stroke(300, 3600)]), close: true), model.problem ?? "")
        printed = actions.fetch(WritingPiece.self).filter { $0.uid == section }
        XCTAssertEqual(printed.count, 1)
        page1 = try shown(actions)
        XCTAssertEqual(page1.texts.count, JournalDays.headingBoxes().count)
        XCTAssertEqual(page1.strokes.count, 2)
        same(try at(page1.strokes, 1), place(300, 3600), "the open whiteboard's stroke where it was written")
        XCTAssertEqual(actions.leafPageGeometries(leaf)[first], WritingLeaves.Geometry(JournalDays.startPage()), "1900 × 6000, kept")
        XCTAssertEqual(actions.journalDays().map(\.journalDay), [day])
        XCTAssertEqual(model.journalRows().map(\.day), [day])
        XCTAssertEqual(model.journalWrittenDays(), [day])

        // Coming back: the page as it was left, on the page it was written.
        model.openJournalDay(day)
        let again = try XCTUnwrap(model.drawing)
        XCTAssertEqual(again.pageUID, first)
        XCTAssertEqual(Set(again.initial?.texts ?? []), Set(JournalDays.headingBoxes()), "the headings as they were printed")
        XCTAssertEqual(again.initial?.texts.count, JournalDays.headingBoxes().count)
        XCTAssertEqual(again.initial?.strokes.count, 2)
        XCTAssertEqual(again.initial?.height, 6000)
        XCTAssertEqual(Set(again.leafBaseline.filter { $0.kind == "text" }.map(\.id)), Set(headingIDs()))
    }

    // MARK: Two devices, one day

    /// Two devices each make the day, open its first page and write a stroke before they sync: two contexts
    /// on one container, the second saving after the first as a sync's arrival would. One day by its uid, one
    /// leaf, one page, both strokes where they were written, and the section's five headings, not ten.
    func testTwoDevicesEachStartingTheDayEndAsOne() throws {
        let elsewhere = ModelContext(container)
        let other = StudyActions(context: elsewhere)
        // The other device: its own row for the day, its leaf, the printed section and a stroke, nothing saved yet.
        let theirs = SermonSession(uid: uid)
        elsewhere.insert(theirs)
        let theirLeaf = try other.sermonLeaf(theirs, saving: false)
        XCTAssertTrue(try other.beginJournalDay(theirs, leaf: theirLeaf, page: first))
        _ = try other.writeLeaf(theirLeaf, page: first, baseline: JournalDays.headingElements(day), drawing: page([stroke(900, 3400)]), saving: false)
        // This device: the same day, the same page, through the box.
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.pageUID, first)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: true), model.problem ?? "")
        // The other device's rows arrive.
        try elsewhere.save()

        let fresh = StudyActions(context: ModelContext(container))
        XCTAssertEqual(fresh.fetch(SermonSession.self).filter { $0.uid == uid }.count, 2, "two rows, as two devices leave them")
        XCTAssertEqual(fresh.everySession().filter { $0.uid == uid }.count, 1, "one day")
        XCTAssertEqual(fresh.journalDays().map(\.uid), [uid])
        XCTAssertNotNil(fresh.sermon(uid))
        XCTAssertEqual(Set(fresh.fetch(WritingLeaf.self).map(\.uid)), [SermonScroll.leafUID(uid)], "one leaf by its uid")
        let leaf = try XCTUnwrap(fresh.leaf(SermonScroll.leafUID(uid)))
        XCTAssertEqual(fresh.leafPageUIDs(leaf), [first], "one page")
        let page1 = try shown(fresh)
        XCTAssertEqual(page1.texts.count, JournalDays.headingBoxes().count, "each printed line once, not twice")
        XCTAssertEqual(Set(page1.texts.map(\.id)), Set(headingIDs()))
        XCTAssertEqual(page1.strokes.count, 2, "both devices' strokes")
        same(try at(page1.strokes, 0), place(100, 700), "this device's stroke where it was written")
        same(try at(page1.strokes, 1), place(900, 3400), "the other device's stroke where it was written")
        XCTAssertEqual(fresh.leafPage(leaf, page: first)?.texts.map(\.text).sorted(), JournalDays.headingBoxes().map(\.text).sorted())
        XCTAssertTrue(fresh.leaves(book: "Example", chapter: 1).isEmpty)
    }

    /// The same through the box alone: a box opened before the other device's page arrived still holds the
    /// page as printed. Its save must write no second set of headings, and take nothing of the other's away.
    func testABoxOpenedBeforeTheOtherPageArrivedPrintsNothingAgain() throws {
        model.openJournalDay(day)
        let stale = try XCTUnwrap(model.drawing)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: true), model.problem ?? "")
        model.drawing = stale
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(900, 3400)]), close: true), model.problem ?? "")
        XCTAssertEqual(actions.fetch(WritingPiece.self).filter { $0.uid == JournalDays.sectionPiece(day) }.count, 1)
        let page1 = try shown(actions)
        XCTAssertEqual(page1.texts.map(\.id).sorted(), headingIDs().sorted(), "five headings, not ten")
        XCTAssertEqual(page1.strokes.count, 2)
        same(try at(page1.strokes, 0), place(100, 700), "the first stroke stays")
        same(try at(page1.strokes, 1), place(900, 3400), "the second where it was written")
    }

    /// Two rows of one uid that disagree on Trash read as one, the newer, at every door; and the archive
    /// carries one row, so export, restore, export is the identity (F2).
    func testTwoCopiesOfOneDayReadAsTheNewer() throws {
        model.openJournalDay(day)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: true), model.problem ?? "")
        let mine = try XCTUnwrap(actions.journalDay(day))
        try actions.cite(ref(2), in: mine)
        // Another device's copy of the day, changed later: it moved the day to the Trash.
        let later = Date.now.addingTimeInterval(600)
        let theirs = SermonSession(uid: uid)
        theirs.createdAt = later
        theirs.updatedAt = later
        theirs.deletedAt = later
        actions.context.insert(theirs)
        try actions.context.save()
        XCTAssertEqual(actions.fetch(SermonSession.self).count, 2)

        let winner = try XCTUnwrap(actions.sermon(uid))
        XCTAssertTrue(winner === theirs, "the newer copy, not whichever the store hands back first")
        XCTAssertNotNil(actions.journalDay(day)?.deletedAt)
        XCTAssertTrue(actions.journalDays().isEmpty, "in the Trash")
        XCTAssertEqual(actions.journalDays(inTrash: true).map(\.uid), [uid], "written on its other copy: listed in the Trash")
        XCTAssertEqual(model.journalTrash().map(\.day), [day])
        XCTAssertEqual(actions.everySession().count, 1)
        // The box won't open for writing, by either copy.
        model.openJournalDay(day)
        XCTAssertNil(model.drawing)
        XCTAssertEqual(model.problem, JournalBox.inTrash, "a day in Trash says where it is")
        model.problem = nil
        model.openSermonBox(mine)
        XCTAssertNil(model.drawing, "the older, live copy doesn't open it either")
        XCTAssertEqual(model.problem, JournalBox.inTrash, "a day in Trash says where it is")
        model.problem = nil

        // The archive: one row for the day, the newer; restored and exported again it is the same.
        let before = try sermonStudy(container.mainContext)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(before["sermons"])) as? [[String: Any]])
        XCTAssertEqual(rows.filter { $0["id"] as? String == uid }.count, 1, "one row per uid")
        XCTAssertNotNil(rows.first?["deleted_at"] as? String, "the newer copy's Trash")
        XCTAssertNotNil(rows.first?["started_at"] as? String, "and the older copy's start: the day was written on")
        let data = try StudyExport.data(container.mainContext)
        let restored = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        _ = try WebImport.run(data, context: restored.mainContext, library: library, mode: .verifiedFreshRestore)
        XCTAssertEqual(try sermonStudy(restored.mainContext), before, "export, restore, export: identical")
        let there = StudyActions(context: restored.mainContext)
        XCTAssertEqual(there.fetch(SermonSession.self).count, 1)
        XCTAssertEqual(there.journalDays(inTrash: true).map(\.uid), [uid], "still a day written on: the row carries its older copy's start")
        XCTAssertNotNil(there.sermon(uid)?.startedAt)
        XCTAssertEqual(there.passages(of: try XCTUnwrap(there.sermon(uid))).map(\.label), ["Example 1:2"])
        let leaf = try XCTUnwrap(there.leaf(SermonScroll.leafUID(uid)))
        XCTAssertEqual(there.leafElements(leaf, page: first).filter { $0.kind == "text" }.count, JournalDays.headingBoxes().count)
        XCTAssertEqual(there.leafElements(leaf, page: first).filter { $0.kind == "stroke" }.count, 1)

        // Restore brings the day back, and its page with it.
        XCTAssertTrue(model.restoreJournalDay(day), model.problem ?? "")
        XCTAssertNil(actions.sermon(uid)?.deletedAt)
        XCTAssertEqual(actions.journalDays().map(\.uid), [uid])
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.initial?.strokes.count, 1, model.problem ?? "")
    }

    // MARK: Off the Bible

    /// A sermon's page stands on a chapter of the Bible by its main passage. A journal day has none: it is
    /// refused, and citing leaves its leaf at no book and no chapter (F5).
    func testAJournalDayHasNoMainPassageAndItsPageStaysOffTheBible() throws {
        model.openJournalDay(day)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: false), model.problem ?? "")
        let record = try XCTUnwrap(actions.journalDay(day))
        XCTAssertThrowsError(try actions.setMainPassage(record, ref(1))) { error in
            XCTAssertEqual(error.localizedDescription, "A journal day has no main passage")
        }
        XCTAssertThrowsError(try actions.setPassages(record, main: ref(1), cited: [ref(2)]))
        XCTAssertNil(record.mainPassage)
        XCTAssertTrue(actions.passages(of: record).isEmpty, "all or nothing: the refused passages cited nothing")
        // Nothing of a sermon's head is its to change.
        XCTAssertThrowsError(try actions.editSermon(record, title: "A title"))
        XCTAssertThrowsError(try actions.editSermon(record, heldOn: .some("2026-12-02")))
        XCTAssertEqual(record.title, "")
        XCTAssertNil(record.heldOn)
        XCTAssertThrowsError(try actions.prepareSunday(SundayPreparation.Input(on: "2026-12-06", passage: ref(1)), uid: JournalDays.prefix + "2026-12-06"))
        XCTAssertNil(actions.journalDay("2026-12-06"), "a preparation never makes a journal day with a main passage")

        // Citing works: the passage field cites every passage typed, the first as the rest.
        XCTAssertEqual(model.setSermonPassages(record, typed: "Example 1:1; Example 1:2"), .set(main: ref(1), cited: [ref(2)]))
        XCTAssertNil(record.mainPassage)
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:1", "Example 1:2"])
        guard case .went(_, let cited, _) = model.goWhileWriting("Example 1:4") else { return XCTFail("not a passage") }
        XCTAssertTrue(cited, "Go to & cite cites in the day")
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:1", "Example 1:2", "Example 1:4"])
        XCTAssertNil(model.currentSermon)

        let leaf = try XCTUnwrap(actions.leaf(SermonScroll.leafUID(uid)))
        XCTAssertEqual(leaf.book, "")
        XCTAssertEqual(leaf.chapter, 0)
        let at = actions.sermonLeafAnchor(leaf)
        XCTAssertEqual(at.book, "")
        XCTAssertEqual(at.chapter, 0)
        XCTAssertTrue(actions.leaves(book: "Example", chapter: 1).isEmpty, "a day's private page is on no chapter of the Bible")
    }

    /// With a day's page open and Sunday's sermon still the one he's in, Add reference only and the cited
    /// marks act on the day.
    /// A day with only typed words or a main point is begun, and listed: it had a note and no start, so the
    /// Journal page left it out and Today still said "Write in today's journal" (the branch's data-safety review).
    func testWordsTypedOnADayBeginIt() throws {
        let record = try actions.ensureJournalDay(day)
        XCTAssertNil(record.startedAt)
        XCTAssertFalse(actions.journalDays().contains { $0.uid == uid }, "a day only opened isn't listed")
        let note = try actions.newNote(SermonRecord.anchor(uid), body: "A thought typed on the day")
        try actions.put(note, in: record, kind: "point")
        XCTAssertNotNil(actions.sermon(uid)?.startedAt, "words typed on a day begin it")
        XCTAssertTrue(actions.journalDays().contains { $0.uid == uid }, "and it is listed")
    }

    func testCitingWhileAJournalPageIsOpenGoesToTheDay() throws {
        let sunday = try actions.startSermon(title: "Held by God", heldOn: model.today)
        model.enterSermon(sunday.uid)
        XCTAssertEqual(model.currentSermon?.uid, sunday.uid)
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.sermonUID, uid, model.problem ?? "")
        XCTAssertEqual(model.currentSermon?.uid, sunday.uid, "journalling leaves Sunday's sermon the one he's in")
        XCTAssertEqual(model.citingSermon?.uid, uid)
        XCTAssertEqual(model.referenceOnlyTarget, "“Journal, 2 December 2026”")

        model.addReferenceOnly(Daily.Passage(book: "Example", chapter: 1, start: 2, end: 2))
        let record = try XCTUnwrap(actions.journalDay(day))
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:2"], model.problem ?? "")
        XCTAssertTrue(actions.passages(of: sunday).isEmpty, "not in Sunday's sermon")
        let chapter = try XCTUnwrap(model.chapter)
        XCTAssertEqual(model.citedInSermon(chapter)?.verses, [2])
        XCTAssertEqual(model.citedInSermon(chapter)?.sermon, "Journal, 2 December 2026")
        // A passage cited begins the day, as writing does: it is listed with its passage.
        XCTAssertNotNil(record.startedAt)
        XCTAssertEqual(model.journalRows().map(\.passage), ["Example 1:2"])

        // The page closed: back to the sermon he's in.
        model.drawing = nil
        XCTAssertEqual(model.citingSermon?.uid, sunday.uid)
        XCTAssertNil(model.citedInSermon(chapter))
        model.addReferenceOnly(Daily.Passage(book: "Example", chapter: 1, start: 4, end: 4))
        XCTAssertEqual(actions.passages(of: sunday).map(\.label), ["Example 1:4"])
        XCTAssertEqual(actions.passages(of: record).map(\.label), ["Example 1:2"])
    }

    // MARK: The lists, Trash and names

    func testTrashAndRestoreFromTheJournalPage() throws {
        model.openJournalDay(day)
        XCTAssertFalse(model.trashJournalDay(day), "not while its page is open")
        XCTAssertNotNil(model.problem)
        model.problem = nil
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: true), model.problem ?? "")
        let pieces = actions.sermonPieces(uid).map(\.uid)

        XCTAssertTrue(model.trashJournalDay(day), model.problem ?? "")
        XCTAssertTrue(model.journalRows().isEmpty)
        XCTAssertEqual(model.journalTrash().map(\.day), [day], "the way back")
        XCTAssertTrue(actions.sermons(inTrash: true).isEmpty, "never under Sermons I heard's Trash")
        XCTAssertEqual(actions.fetch(WritingPiece.self).filter { $0.sessionUID == uid }.map(\.uid).sorted(), pieces.sorted(), "its page stays with it")
        model.openJournalDay(day)
        XCTAssertNil(model.drawing, "a day in the Trash doesn't open for writing")
        XCTAssertEqual(model.problem, JournalBox.inTrash, "a day in Trash says where it is")
        model.problem = nil

        XCTAssertTrue(model.restoreJournalDay(uid), "by its record's uid too")
        XCTAssertEqual(model.journalRows().map(\.day), [day])
        XCTAssertTrue(model.journalTrash().isEmpty)
        model.openJournalDay(day)
        XCTAssertEqual(model.drawing?.initial?.strokes.count, 1, model.problem ?? "")
    }

    func testTheListsAndTodaysLine() throws {
        let today = model.journalToday, yesterday = Day.adding(-1, to: today)
        XCTAssertFalse(model.journalTodayState().written)
        // Yesterday written on; today opened only.
        model.openJournalDay(yesterday)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 700)]), close: true), model.problem ?? "")
        model.openJournalDay()
        XCTAssertEqual(model.drawing?.sermonUID, JournalDays.prefix + today)
        XCTAssertFalse(model.journalTodayState().written, "opened, not written")
        XCTAssertEqual(model.journalRows().map(\.day), [yesterday])
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(200, 900)]), close: true), model.problem ?? "")
        XCTAssertTrue(model.journalTodayState().written)
        XCTAssertNil(model.journalTodayState().passage)
        try actions.cite(ref(4), in: try XCTUnwrap(actions.journalDay(today)))
        try actions.cite(ref(1), in: try XCTUnwrap(actions.journalDay(today)))
        XCTAssertEqual(model.journalTodayState().passage, "Example 1:4", "the passage cited first")

        let rows = model.journalRows()
        XCTAssertEqual(rows.map(\.day), [today, yesterday], "the newest first")
        XCTAssertEqual(rows.map(\.isToday), [true, false])
        XCTAssertEqual(rows.map(\.passage), ["Example 1:4", nil])
        XCTAssertEqual(rows.map(\.uid), [JournalDays.prefix + today, JournalDays.prefix + yesterday])
        XCTAssertEqual(rows.first?.heading, JournalDays.heading(today, today: today))
        XCTAssertEqual(model.journalWrittenDays(), [today, yesterday])
        XCTAssertTrue(actions.sermons().isEmpty)
    }

    func testAJournalPagesNamesNeverSaySermon() throws {
        model.openJournalDay(day)
        let editing = try XCTUnwrap(model.editing)
        XCTAssertEqual(model.writingHeading(editing), "Journal, 2 December 2026", "no “· Sermon capture”")
        XCTAssertEqual(actions.sermonWorkReference(editing), "Journal, 2 December 2026")
        XCTAssertEqual(SermonResume.naming(actions.journalDay(day)), "your journal")
        XCTAssertEqual(model.heading(editing.anchor), "Journal, 2 December 2026")
        XCTAssertTrue(actions.sermons(holding: Note(uid: "n", anchor: editing.anchor)).isEmpty, "a journal day holds no notes as a sermon does")
    }
}
