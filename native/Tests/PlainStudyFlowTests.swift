import SQLite3
import SwiftData
import XCTest

/// The plain study walkthrough's findings 1, 2, 6 and 7 (2026-10-16): every verse's cross references
/// read for the margin with their full count, the Cross refs tab's full count, writing on the page
/// counted as his writing, and Write by hand's page closed with nothing on it taking its empty new
/// note with it. Made-up verses and references, never a real study.
@MainActor
final class PlainStudyFlowTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var folder: URL!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-plain-\(UUID().uuidString)")!,
                         keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.loadChapter()
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-plain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Finding 7: Write by hand, then Close with nothing written

    func testClosingAnEmptyHandwrittenPageClosesItsNewNoteToo() {
        model.selection = AppModel.Selection(start: 2, end: 2)
        model.handwrite()
        XCTAssertNotNil(model.drawing, "the handwritten page opened")
        XCTAssertNotNil(model.editing, "with a new note behind it")
        XCTAssertNotNil(model.studyColumn.handwritingNote)
        model.closeDrawingBox()
        XCTAssertNil(model.drawing)
        XCTAssertNil(model.editing, "no empty New note left open in the column")
        XCTAssertNil(model.studyColumn.handwritingNote)
        XCTAssertTrue(actions.fetch(Note.self).isEmpty, "nothing was saved")

        // A note on the whole chapter by hand: the same.
        model.selection = nil
        model.noteOnChapter(handwritten: true)
        XCTAssertNotNil(model.drawing)
        model.closeDrawingBox()
        XCTAssertNil(model.editing)
    }

    func testANoteWithAnythingInItStaysOpenWhenThePageCloses() throws {
        // Words typed into Write by hand's note while its page was open: kept open.
        model.selection = AppModel.Selection(start: 2, end: 2)
        model.handwrite()
        var e = try XCTUnwrap(model.editing)
        e.body = "Grace again"
        model.editing = e
        model.closeDrawingBox()
        XCTAssertNil(model.drawing)
        XCTAssertEqual(model.editing?.body, "Grace again")

        // A title alone keeps it too.
        model.editing = nil
        model.handwrite()
        e = try XCTUnwrap(model.editing)
        e.title = "On grace"
        model.editing = e
        model.closeDrawingBox()
        XCTAssertEqual(model.editing?.titleText, "On grace")

        // A typed note (+ Note) whose page was opened and closed: it was never Write by hand's.
        model.editing = nil
        model.noteOnSelection()
        XCTAssertNotNil(model.editing)
        model.drawing = AppModel.DrawingRequest()
        model.closeDrawingBox()
        XCTAssertNil(model.drawing)
        XCTAssertNotNil(model.editing, "a typed note the person opened stays open")
    }

    // MARK: Finding 6: writing on the page is his writing

    func testWritingOnThePageCountsAsYourWriting() throws {
        let place = VersePlace(book: "Example", chapter: 1, start: 2, end: 2)
        XCTAssertTrue(model.pageMarks(place).isEmpty)
        XCTAssertNil(model.pageMarks(place).line(chapter: 1))

        // An underline under “grace” (1:2) and two lines in room under 1:2.
        let under = [InkStroke(color: "blue", width: 0.08, points: [[0, 1.15, 0.5], [2.4, 1.15, 0.5]])]
        model.addInk(.underline, on: InkSpan(start: 2, end: 2, startOffset: 18, endOffset: 23), strokes: under)
        let room = try actions.openRoom(book: "Example", chapter: 1, start: 2, end: 2, lineEms: 1.52, keep: true)
        let line = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 8, 0.5], [160, 12, 0.5]])
        try actions.write(room, strokes: [line], height: 3.04)
        // Empty room under 1:4 (opened, nothing written) isn't writing.
        _ = try actions.openRoom(book: "Example", chapter: 1, start: 4, end: 4, lineEms: 1.52, keep: true)
        // Writing in the margin beside 1:3.
        let section = try actions.addSection(book: "Example", chapter: 1, start: 3, end: 3, height: 1.52)
        try actions.write(section, strokes: [line], height: 1.52)
        model.changed()

        let here = model.pageMarks(place)
        XCTAssertFalse(here.isEmpty, "never “none yet” with writing on the page")
        XCTAssertEqual(here.underlines, 1)
        XCTAssertEqual(here.under, [2])
        XCTAssertEqual(here.beside, [], "the margin's writing is beside 1:3")
        XCTAssertEqual(here.first, 2)
        XCTAssertEqual(here.line(chapter: 1), "On the page: 1 underline · writing under 1:2")

        // The whole chapter (nothing selected): all of it, the empty room left out.
        let chapter = model.pageMarks(nil)
        XCTAssertEqual(chapter.line(chapter: 1), "On the page: 1 underline · writing beside 1:3 · writing under 1:2")
        XCTAssertEqual(chapter.first, 2)
        XCTAssertTrue(model.pageMarks(VersePlace(book: "Example", chapter: 1, start: 4, end: 4)).isEmpty, "empty room isn't writing")
        XCTAssertTrue(model.pageMarks(VersePlace(book: "Example", chapter: 1, start: 1, end: 1)).isEmpty)

        // Erased ink isn't counted (after the change, not from what was worked out before).
        let ink = try XCTUnwrap(actions.inks(book: "Example", chapter: 1).first)
        try actions.erase(ink)
        model.changed()
        XCTAssertEqual(model.pageMarks(place).line(chapter: 1), "On the page: writing under 1:2")
    }

    func testThePageLineSaysEachKindOnce() {
        let marks = PageMarksHere.on(start: 1, end: 9,
                                     inks: [(.underline, 1, 1), (.underline, 2, 2), (.loop, 3, 3), (.free, 4, 4), (.free, 12, 12)],
                                     writings: [(.margin, 5, 5, false), (.margin, 6, 7, false), (.margin, 8, 8, false),
                                                (.room, 2, 3, false), (.room, 9, 9, true), (.room, 10, 11, false)])
        XCTAssertEqual(marks.line(chapter: 8), "On the page: 2 underlines · 1 circle · 1 mark · writing beside 3 verses · writing under 8:3")
        XCTAssertEqual(marks.first, 1)
        XCTAssertEqual(PageMarksHere.on(start: 5, end: 6, inks: [], writings: [(.margin, 5, 5, false), (.margin, 6, 6, false)]).line(chapter: 8),
                       "On the page: writing beside 8:5 and 8:6")
    }

    // MARK: Findings 1 and 2: every verse's cross references, all of them

    private func makeCrossrefs() throws -> ReferenceData {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "crossrefs.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // Made-up votes. 8:28 points to eight passages (Eph 1:11 twice, counted once); 8:29 to two;
        // 8:30 to one; 8:31 to none.
        let sql = """
            CREATE TABLE crossrefs(from_book TEXT, from_chapter INTEGER, from_verse INTEGER, to_book TEXT, to_chapter INTEGER,
              to_start INTEGER, to_end_chapter INTEGER, to_end INTEGER, votes INTEGER);
            CREATE INDEX crossrefs_from ON crossrefs(from_book,from_chapter,from_verse);
            INSERT INTO crossrefs VALUES('Romans',8,28,'Genesis',50,20,50,20,40),('Romans',8,28,'Ephesians',1,11,1,11,50),
              ('Romans',8,28,'Ephesians',1,11,1,11,20),('Romans',8,28,'Psalms',138,8,138,8,30),('Romans',8,28,'Jeremiah',29,11,29,11,25),
              ('Romans',8,28,'2 Corinthians',4,17,4,17,22),('Romans',8,28,'James',1,12,1,12,18),('Romans',8,28,'1 Peter',5,10,5,10,12),
              ('Romans',8,28,'Hebrews',12,10,12,11,9),
              ('Romans',8,29,'Ephesians',1,11,1,11,60),('Romans',8,29,'Ephesians',1,5,2,1,9),
              ('Romans',8,30,'Ephesians',2,6,2,6,7);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK, String(cString: sqlite3_errmsg(db)))
        return ReferenceData(folder: folder)
    }

    func testEachVersesCrossReferencesAreCountedOnceAndAllListed() throws {
        let data = try makeCrossrefs()
        XCTAssertEqual(data.crossReferenceCounts(book: "Romans", chapter: 8), [28: 8, 29: 2, 30: 1], "Eph 1:11 counted once")
        XCTAssertEqual(data.crossReferenceCount(book: "Romans", chapter: 8, start: 28, end: 28), 8)
        XCTAssertEqual(data.crossReferenceCount(book: "Romans", chapter: 8, start: 28, end: 30), 10, "Eph 1:11 from 8:28 and 8:29 once")
        XCTAssertEqual(data.crossReferenceCount(book: "Romans", chapter: 8, start: 31, end: 31), 0)
        // No limit: every one, strongest first; a limit still stops where it says.
        XCTAssertEqual(data.crossReferences(book: "Romans", chapter: 8, start: 28, end: 28, limit: nil).count, 8)
        XCTAssertEqual(data.crossReferences(book: "Romans", chapter: 8, start: 28, end: 28, limit: 3).map(\.label),
                       ["Ephesians 1:11", "Genesis 50:20", "Psalms 138:8"])
        XCTAssertEqual(ReferenceData(folder: FileManager.default.temporaryDirectory.appending(path: "wol-none-\(UUID().uuidString)"))
            .crossReferenceCounts(book: "Romans", chapter: 8), [:], "no file: no counts")
    }

    /// Lane Cross refs in the column (the author, 2026-11-01: "the cross references are blocking my
    /// ability to write and read"): a chapter whose verses all have cross references has no gloss of
    /// them in the margin; they're the commentary tab's band. Failed on the old code: a gloss on
    /// 8:28, 8:29 and 8:30 ("Eph 1:11 · Gen 50:20" / "Ps 138:8 · +5 more").
    func testTheMarginHoldsNoCrossReferences() throws {
        let data = try makeCrossrefs()
        XCTAssertEqual(data.crossReferenceCounts(book: "Romans", chapter: 8), [28: 8, 29: 2, 30: 1], "the file has them")
        let read = GlossReading.library(reference: data, library: OpenLibrary(folder: folder), book: "Romans", chapter: 8, verses: 31,
                                        commentaries: [])
        let glosses = GlossLayout.fold(GlossReading.glosses(notes: [], words: [], library: read, keyWords: false))
        XCTAssertEqual(glosses.map(\.verse), [], "no gloss of cross references beside any verse")
        // His own glosses still come: a note on 8:28.
        let own = GlossLayout.fold(GlossReading.glosses(notes: [GlossNoteLine(verse: 28, count: 1, uid: "n1", line: "All things")],
                                                        words: [], library: read, keyWords: false))
        XCTAssertEqual(own.map(\.verse), [28])
        XCTAssertEqual(own[0].main.title, "Your notes")
        XCTAssertEqual(own[0].folded.count, 0, "nothing of the cross references folded into it (\"16 cross refs\" once)")
    }
}
