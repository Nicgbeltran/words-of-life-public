import SQLite3
import SwiftData
import XCTest

/// Lane reader-fixes (2026-10-22): the UBS Bible Routes cover opens the Journeys page, which lists
/// them off the main actor (W1-20); Start a study begins on the Bible being read, never on a book's
/// selection or a sermon shown earlier (W1-86); the Library's lookups run on a worker (W1-15).
/// Against small made-up reference files and made-up words; none of it is any book's text.
@MainActor
final class ReaderFixesTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var actions: StudyActions { StudyActions(context: container.mainContext) }

    static let romans = """
    ---
    book: "Romans"
    chapter: 5
    testament: NT
    book_order: 45
    verses: 3
    translation: NASB95
    type: scripture
    ---
    # Romans 5
    Romans 5:1 — Made-up words of the first verse. ^v1
    Romans 5:2 — Made-up words of the second verse. ^v2
    Romans 5:3 — Made-up words of the third verse. ^v3

    """
    static let john = """
    ---
    book: "John"
    chapter: 3
    testament: NT
    book_order: 43
    verses: 2
    translation: NASB95
    type: scripture
    ---
    # John 3
    John 3:1 — Made-up words of John's first verse. ^v1
    John 3:2 — Made-up words of John's second verse. ^v2

    """

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-reader-fixes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Self.makeLibrary(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        for source in [Self.romans, Self.john] { try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8)))) }
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "wol-reader-fixes-\(UUID())")!,
                             keepsArchive: false, vault: VaultData(folder: empty), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: empty))
        model.continuity.folder = folder
        model.location = .init(book: "Romans", chapter: 5)
        return model
    }

    // MARK: W1-20: the Routes cover opens Journeys

    func testTheRoutesCoverOpensTheJourneysPage() throws {
        let model = try makeModel()
        let works = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: folder.appending(path: "none")),
                                  traditions: LibraryTabTests.traditions)
        let routes = try XCTUnwrap(works.first { $0.id == "source:ubs-routes" }, "the routes are a work in the Library")
        guard case .page(let page) = routes.opens else { return XCTFail("the Routes cover opens a page, not \(routes.opens)") }
        XCTAssertEqual(page.id, "journeys", "the Routes cover opens the journeys, not the picture collections")
        // Branch review P2-2: the base map's layer isn't the journeys; it keeps its About page.
        let shapes = try XCTUnwrap(works.first { $0.id == "source:natural-earth" })
        XCTAssertEqual(shapes.opens, .about("natural-earth"))
        // The Journeys page as a tab: kept and restored by its id, and named.
        let tab = try XCTUnwrap(TabPage(id: "page:lib/journeys"), "a Journeys tab comes back from its id")
        XCTAssertEqual(tab.id, "page:lib/journeys")
        guard case .library(let restored) = tab else { return XCTFail("the Journeys tab is a Library page") }
        XCTAssertEqual(restored.name, "Journeys")
    }

    func testTheJourneysAreReadOffTheMainActorInOrder() async throws {
        let model = try makeModel()
        let journeys = await model.openLibrary.journeys()
        XCTAssertEqual(journeys.map(\.name), ["A made-up journey", "Another made-up journey"])
        XCTAssertEqual(journeys.map(\.number), ["1", "2"])
    }

    // MARK: W1-86: Start a study uses the Bible being read

    func testStartingAStudyIgnoresACommentarysSelectionAndTakesTheBiblesChapter() throws {
        let model = try makeModel()
        // A commentary's John 3, with words selected in it, as the book the selection bar acts on.
        let darby = Reading.BookID(kind: .commentary, id: "darby-made-up")
        let session = BookSession(book: darby, page: .init(book: darby, key: "John", number: 3), shelf: model.shelf, linked: false)
        XCTAssertNotNil(session.page, "the commentary's John 3 page is here")
        session.selection = .init(start: 1, end: 1)
        XCTAssertEqual(session.selectedAnchor()?.resource, "commentary:darby-made-up")
        XCTAssertEqual(session.selectedAnchor()?.book, "John")
        model.surface = session
        model.selection = nil
        model.beginWorkflow(StudyWorkflows.builtIns[0])
        XCTAssertNil(model.problem, "Start a study doesn't refuse with Romans 5 open")
        let run = try XCTUnwrap(actions.workflowRuns().first, "the study started")
        let anchor = try XCTUnwrap(run.anchor)
        XCTAssertEqual(anchor.resource, "NASB95")
        XCTAssertEqual(anchor.book, "Romans", "the Bible's chapter, never the commentary's John 3 copied onto NASB95")
        XCTAssertEqual(anchor.chapter, 5)
        XCTAssertEqual([anchor.start, anchor.end], [1, 3], "nothing selected in the Bible: the whole chapter shown")
        XCTAssertNil(run.sermonUID)
    }

    func testStartingAStudyTakesTheVersesSelectedInTheBible() throws {
        let model = try makeModel()
        model.selection = .init(start: 2, end: 2)
        model.beginWorkflow(StudyWorkflows.builtIns[0])
        let anchor = try XCTUnwrap(actions.workflowRuns().first?.anchor)
        XCTAssertEqual([anchor.resource, anchor.book], ["NASB95", "Romans"])
        XCTAssertEqual([anchor.chapter, anchor.start, anchor.end], [5, 2, 2])
    }

    func testAStaleSermonFlagDoesNotTakeTheStudy() throws {
        let model = try makeModel()
        let sermon = try model.actions.startSermon(title: "A made-up sermon", heldOn: model.today)
        model.openSermon(sermon.uid)
        XCTAssertTrue(model.showingSermon)
        // A note opened since: the column shows it, not the sermon, though the flag is still up.
        let note = try actions.newNote(StudyActions.anchor(in: XCTUnwrap(model.chapter), start: 1, end: 1), body: "A made-up note")
        model.open(note)
        XCTAssertTrue(model.showingSermon, "the flag stays up behind the open note")
        model.beginWorkflow(StudyWorkflows.builtIns[0])
        let run = try XCTUnwrap(actions.workflowRuns().first, "the study started")
        XCTAssertNil(run.sermonUID, "a sermon shown earlier doesn't take the study (\(sermon.displayTitle))")
        XCTAssertEqual(run.anchor?.resource, "NASB95")
        XCTAssertEqual(run.anchor?.book, "Romans")
        XCTAssertEqual(run.anchor?.chapter, 5)
    }

    func testTheSermonOnItsPageStillTakesTheStudy() throws {
        let model = try makeModel()
        let sermon = try model.actions.startSermon(title: "A made-up sermon", heldOn: model.today)
        model.openSermon(sermon.uid)
        XCTAssertNil(model.editing)
        model.selection = .init(start: 2, end: 2)
        model.beginWorkflow(StudyWorkflows.builtIns[0])
        let run = try XCTUnwrap(actions.workflowRuns().first)
        XCTAssertEqual(run.sermonUID, sermon.uid, "the sermon's own page, open in the column, is what's studied")
        XCTAssertEqual(run.anchor?.isSermonPage, true)
    }

    /// Branch review P1: a sermon's own page open in the editor is the sermon being studied (it's a
    /// note on the sermon, not a note opened over it).
    func testWritingOnTheSermonsPageStillTakesTheStudy() throws {
        let model = try makeModel()
        let sermon = try model.actions.startSermon(title: "A made-up sermon", heldOn: model.today)
        model.openSermon(sermon.uid)
        XCTAssertTrue(model.addSermonPage())
        XCTAssertEqual(model.editing.map { SermonRecord.sermonUID(of: $0.anchor.resource) }, sermon.uid, "its page is open")
        model.beginWorkflow(StudyWorkflows.builtIns[0])
        XCTAssertEqual(model.actions.workflowRuns().first?.sermonUID, sermon.uid, "Read closely on the sermon whose page is open")
        // After the sermon needs the sermon: it starts too.
        let again = try makeModel()
        let other = try again.actions.startSermon(title: "Another made-up sermon", heldOn: again.today)
        again.openSermon(other.uid)
        XCTAssertTrue(again.addSermonPage())
        again.beginWorkflow(StudyWorkflows.builtIns[1])
        XCTAssertNil(again.problem)
        XCTAssertTrue(again.actions.workflowRuns().contains { $0.sermonUID == other.uid && $0.builtInID == StudyWorkflows.builtIns[1].builtInID },
                      "After the sermon started on the second model's sermon")
    }

    func testNoBibleChapterNamesTheRealProblem() throws {
        let model = try makeModel()
        model.location = .init(book: "Nowhere", chapter: 1)
        XCTAssertNil(model.chapter)
        model.beginWorkflow(StudyWorkflows.builtIns[0])
        XCTAssertTrue(actions.workflowRuns().isEmpty)
        XCTAssertEqual(model.problem, "Open a chapter of the Bible to study, or a sermon you heard")
    }

    // MARK: Fixtures (made up)

    static func makeLibrary(in folder: URL) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE source_groups(source TEXT PRIMARY KEY, grp TEXT, grp_ord INTEGER);
            CREATE TABLE comments(source TEXT, book TEXT, chapter INTEGER, verse INTEGER, last INTEGER, text TEXT);
            CREATE TABLE routes(id INTEGER PRIMARY KEY, number TEXT, name TEXT, west REAL, south REAL, east REAL, north REAL, coords TEXT);
            CREATE TABLE route_refs(route INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO sources VALUES('darby-made-up','commentary','A Made-up Synopsis','Darby','Public domain',2,0),
              ('ubs-routes','atlas','Made-up Bible Routes','Routes','CC BY-SA 4.0',2,1),
              ('natural-earth','atlas','Made-up Base Map','Shapes','Public domain',0,2);
            INSERT INTO source_groups VALUES('darby-made-up','Whole Bible',1);
            INSERT INTO comments VALUES('darby-made-up','John',3,1,1,'Darby on John three, made up.'),
              ('darby-made-up','John',3,2,2,'Darby on the next verse, made up.'),
              ('darby-made-up','Romans',5,1,1,'Darby on Romans five, made up.');
            INSERT INTO routes VALUES(1,'1','A made-up journey',35,31,36,32,'[]'),(2,'2','Another made-up journey',35,31,36,32,'[]');
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }
}
