import SwiftData
import XCTest

/// Lane w1-navigation (docs/lanes/w1-navigation.md; the newcomer audit's S3, S4, S7 and S8):
/// a place opened from the sidebar takes the spot of the place tab the sidebar opened before
/// (unless kept), the sidebar is grouped by purpose with every row kept, + Note is the one way the
/// column starts a note, and the note editor writes first and files after. Against LibraryTabTests'
/// made-up reference files.
@MainActor
final class NavigationLaneTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]
    static let keys = LibraryTabTests.keys + ["readingTabs.passing", "readingTabs#1.passing"]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-navigation-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-navigation-\(UUID().uuidString)")
        for key in Self.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for key in Self.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: empty), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: empty),
                                           traditions: LibraryTabTests.traditions)
        // A fresh window: the Bible read in one tile, the study column in another.
        let reading = Tiles.Tile(tabs: [Tiles.Tab.bible]), notes = Tiles.Tile(tabs: [Tiles.Tab.study])
        model.tiles = Tiles(root: .split(.columns, [.leaf(reading), .leaf(notes)], [0.7, 0.3]), active: reading.id)
        model.passingPlaces = []
        return model
    }

    /// The reading tile's tabs (where the sidebar's places open).
    func readingTabs(_ model: AppModel) -> [String] {
        model.tiles.tiles.first { $0.id == model.tiles.readingTile }?.tabs ?? []
    }

    /// Passing tabs older than the grace, as if he'd looked at each a while.
    func settle(_ model: AppModel) {
        for id in model.passingPlaces { model.passingSince[id] = .distantPast }
    }

    // MARK: S3 One tab per place

    func testThreeSidebarPlacesLeaveOnePlaceTab() throws {
        let model = try makeModel()
        let before = model.tiles.allTabs.count
        model.openPlace(.clippings)
        model.openPlace(.today)
        model.openPlace(.library)
        XCTAssertEqual(model.tiles.allTabs.count, before + 1, "Clippings, Today, then the Library: one place tab, not three")
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.library))
        XCTAssertFalse(model.tiles.contains(TabPage.clippings.id))
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.today))
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.library, "the new place in front")
        XCTAssertTrue(readingTabs(model).contains(Tiles.Tab.bible), "the Bible stays")
        XCTAssertTrue(model.isPassingPlace(Tiles.Tab.library))
    }

    func testTheNewPlaceTakesTheOldOnesSpotInTheStrip() throws {
        let model = try makeModel()
        model.openPlace(.clippings)
        let at = try XCTUnwrap(readingTabs(model).firstIndex(of: TabPage.clippings.id))
        model.openPlace(.trash)
        XCTAssertEqual(readingTabs(model).firstIndex(of: TabPage.trash.id), at, "in its place, not at the end")
    }

    func testUndoCloseTabBringsBackTheReplacedPlace() throws {
        let model = try makeModel()
        model.openPlace(.clippings)
        model.openPlace(.trash)
        XCTAssertEqual(model.closedTabs.last?.id, TabPage.clippings.id, "replaced as its × closes it")
        model.undoCloseTab()
        XCTAssertTrue(model.tiles.contains(TabPage.clippings.id), "Undo Close Tab brings Clippings back")
        XCTAssertTrue(model.tiles.contains(TabPage.trash.id))
    }

    func testATabOpenedSomeOtherWayIsNeverReplaced() throws {
        let model = try makeModel()
        // Opened by a menu command or a key (or open before this lane): not passing.
        model.showToday()
        model.openPlace(.clippings)
        model.openPlace(.trash)
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.today), "a tab the sidebar didn't open is never replaced")
        XCTAssertFalse(model.isPassingPlace(Tiles.Tab.today))
        XCTAssertFalse(model.tiles.contains(TabPage.clippings.id), "the sidebar's own passing tab is")
    }

    func testOpenInNewTabAndKeepThisTabEachKeepTwo() throws {
        let model = try makeModel()
        let before = model.tiles.allTabs.count
        model.openPlace(.clippings)
        model.openPlace(.trash, newTab: true)
        XCTAssertEqual(model.tiles.allTabs.count, before + 2, "Open in New Tab: a tab of its own")
        XCTAssertFalse(model.isPassingPlace(TabPage.trash.id), "and kept")
        // Keep This Tab on the passing one.
        model.keepPlace(TabPage.clippings.id)
        model.openPlace(.prayer)
        XCTAssertEqual(model.tiles.allTabs.count, before + 3, "both kept: Prayer has a tab of its own")
        // Let the Next Place Use This Tab: passing again.
        model.keepPlace(Tiles.Tab.prayer)
        model.keepPlace(TabPage.clippings.id, false)
        XCTAssertTrue(model.isPassingPlace(TabPage.clippings.id))
    }

    func testAPlaceOpenInAnotherTileComesForwardAndNothingIsReplaced() throws {
        let model = try makeModel()
        let notes = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study)?.id)
        model.tiles.open(Tiles.Tab.prayer, in: notes)
        model.tiles.select(Tiles.Tab.bible)
        model.openPlace(.clippings)
        let count = model.tiles.allTabs.count
        model.openPlace(.prayer)
        XCTAssertEqual(model.tiles.allTabs.count, count, "no new tab")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.prayer)?.id, notes, "Prayer stays in its tile")
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.prayer, "and comes to the front")
        XCTAssertTrue(model.tiles.contains(TabPage.clippings.id), "the passing tab isn't taken by a place open elsewhere")
    }

    func testATileHoldingOnlyThePassingTabStays() throws {
        let model = try makeModel()
        // A tile reading the Library alone, the sidebar's.
        let alone = Tiles.Tile(tabs: [Tiles.Tab.library]), notes = Tiles.Tile(tabs: [Tiles.Tab.study])
        model.tiles = Tiles(root: .split(.columns, [.leaf(alone), .leaf(notes)], [0.7, 0.3]), active: alone.id)
        model.passingPlaces = [Tiles.Tab.library]
        model.openPlace(.clippings)
        XCTAssertEqual(model.tiles.tiles.count, 2, "the tile didn't close and give its room away")
        XCTAssertEqual(model.tiles.tile(holding: TabPage.clippings.id)?.id, alone.id)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.library))
    }

    func testAPassingTabHeActedInIsKept() throws {
        let model = try makeModel()
        // A change to the study while Prayer is in front (a request checked): kept.
        model.openPlace(.prayer)
        settle(model)
        model.changed()
        XCTAssertFalse(model.isPassingPlace(Tiles.Tab.prayer), "changed() keeps it (review: not only the helper)")
        model.openPlace(.memory)
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.prayer), "the next place didn't take a page he worked in")
        // A change in the first moments (a page writing as it opens) doesn't keep it.
        model.changed()
        XCTAssertTrue(model.isPassingPlace(Tiles.Tab.memory), "not kept by its own opening")
        // A search run in a passing Search tab keeps it.
        model.openPlace(.search)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.memory), "Search took Memory's tab")
        model.keptSearch.query = "grace"
        model.openPlace(.clippings)
        XCTAssertTrue(model.tiles.contains(TabPage.search.id), "a search he ran keeps its tab")
        XCTAssertTrue(model.tiles.contains(TabPage.clippings.id))
    }

    /// Review (w1-navigation): changes made for him, not by him (Claude's ops, a note shared in, a
    /// sermon's live listening) keep no passing tab.
    func testChangesNotByHimKeepNoTab() throws {
        let model = try makeModel()
        model.openPlace(.prayer)
        settle(model)
        model.notByHim { model.changed() }
        XCTAssertTrue(model.isPassingPlace(Tiles.Tab.prayer), "a change not his keeps no tab")
        XCTAssertEqual(model.changesNotHis, 0)
        // Claude's ops, through the watcher's own call.
        let ops = folder.appending(path: "Ops", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: ops, withIntermediateDirectories: true)
        let file: [String: Any] = ["model": "test-model", "request": "bookmark it", "ops": [["op": "bookmark", "passage": "Example 1"]]]
        try JSONSerialization.data(withJSONObject: file).write(to: ops.appending(path: "one.json"))
        let reports = ClaudeOps.take(from: ops, model: model)
        XCTAssertEqual(reports.first?.problems ?? ["no report"], [])
        XCTAssertFalse(model.bookmarks().isEmpty, "the op ran")
        XCTAssertTrue(model.isPassingPlace(Tiles.Tab.prayer), "Claude's op kept no tab")
        XCTAssertEqual(model.changesNotHis, 0)
        model.openPlace(.memory)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.prayer), "Memory took Prayer's tab")
    }

    /// Review (w1-navigation): a passing tab read back at launch has the grace (the launch's own
    /// writes don't keep it), and a passing Search tab's search runs from the search as it is.
    func testRestoredPassingTabsGetTheGraceAndTheirSearch() throws {
        guard AppModel.keepsViewSettings else { throw XCTSkip("a scratch store writes no tabs (keepsViewSettings)") }
        let model = try makeModel()
        model.openPlace(.search)
        model.saveTabs()
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertEqual(again.passingPlaces, [TabPage.search.id])
        again.tiles.select(TabPage.search.id)
        again.changed()
        XCTAssertTrue(again.isPassingPlace(TabPage.search.id), "a write at launch keeps no restored tab")
        settle(again)
        again.keptSearch.query = "grace"
        again.openPlace(.clippings)
        XCTAssertTrue(again.tiles.contains(TabPage.search.id), "a search he ran in a restored Search tab keeps it")
    }

    func testPassingMarksAreKeptWithTheTabs() throws {
        guard AppModel.keepsViewSettings else { throw XCTSkip("a scratch store writes no tabs (keepsViewSettings)") }
        let model = try makeModel()
        model.openPlace(.clippings)
        model.saveTabs()
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "readingTabs.passing"), [TabPage.clippings.id])
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertEqual(again.passingPlaces, [TabPage.clippings.id], "read back beside the kept look-ups")
        // A closed tab's mark goes with it.
        again.close(.page(.clippings))
        XCTAssertTrue(again.passingPlaces.isEmpty)
    }

    func testEachPlaceKnowsItsTab() {
        for place in SidebarPlace.allCases {
            XCTAssertEqual(SidebarPlace(tab: place.tabID), place, "\(place) reads back from its tab")
        }
        XCTAssertEqual(SidebarPlace(tab: TabPage.library(.guide("grace")).id), .topicGuide, "the guide on any theme is the one guide")
        XCTAssertNil(SidebarPlace(tab: Tiles.Tab.bible), "the Bible is a thing, not a place that passes")
        XCTAssertNil(SidebarPlace(tab: TabPage.library(.study("x")).id), "a topic study is a thing")
    }

    // MARK: S4 The sidebar by purpose

    func testTheSidebarIsGroupedByPurposeInOrder() {
        XCTAssertEqual(SidebarPlan.Group.allCases.map(\.title), ["Read", "Write", "Practice", "Find", "Housekeeping"],
                       "American spelling: Practice, as the glossary's Memorize")
        let order = SidebarPlan.order(phone: false)
        XCTAssertEqual(order.first, .today, "Today first, not Clippings")
        XCTAssertLessThan(order.firstIndex(of: .library)!, order.firstIndex(of: .clippings)!)
        XCTAssertEqual(SidebarPlan.rows(.practice, phone: false), [.memory, .prayer, .myWords])
        XCTAssertEqual(SidebarPlan.rows(.find, phone: false), [.search, .topicGuide])
        XCTAssertEqual(SidebarPlan.rows(.housekeeping, phone: false),
                       [.clippings, .layouts, .readiness, .studySync, .librarySync, .trash, .exportStudy, .importStudy])
        XCTAssertEqual(SidebarPlan.sections(.write, phone: false), [.sermons, .topicStudies, .studyBoards, .notebooks])
        // Lane journal: Journal, a plain row right after Notes.
        XCTAssertEqual(SidebarPlan.rows(.write, phone: false), [.notes, .journal, .drafts, .manuscripts, .lessons, .sermonPreps])
    }

    /// Never drop a tool: every row and section the sidebar had before is in exactly one group.
    func testEveryRowTheSidebarHadIsInExactlyOneGroup() {
        let before: [SidebarPlan.Row] = [
            // goTo
            .clippings, .today, .memory, .myWords, .bible, .notes, .prayer, .search, .topicGuide, .drafts,
            // Sermons I heard; the Library row, Layouts and the books being read; topic studies;
            // saved filters, notebooks and tags (one section view); recent; bookmarks; the 66 books
            .sermons, .library, .layouts, .readingBooks, .topicStudies, .notebooks, .recent, .bookmarks, .bibleBooks,
            // the foot
            .studySync, .librarySync, .readiness, .trash, .exportStudy, .importStudy,
        ]
        // 25 rows and section views (27 counting Saved filters and Tags, which OrganizeSidebarSections draws with Notebooks).
        XCTAssertEqual(before.count, 25)
        let order = SidebarPlan.order(phone: false)
        for row in before {
            XCTAssertEqual(order.filter { $0 == row }.count, 1, "\(row) is drawn once")
        }
        // w1-wave: the merger's three rows through the plan (CROSS-LANE › Sidebar rows).
        // Lane sidebar-boards: Study boards, a section of its own.
        // Lane journal: Journal, a plain row of Write.
        let merged: [SidebarPlan.Row] = [.manuscripts, .lessons, .sermonPreps, .studyBoards, .journal]
        XCTAssertEqual(Set(order), Set(before + merged), "nothing added outside the plan, nothing dropped")
        XCTAssertEqual(Set(order.map(\.id)).count, order.count, "each row its own identifier")
        // The identifiers the UI tests use are kept.
        for id in ["clippings.sidebar", "memory.sidebar", "mywords.sidebar", "library.sidebar", "search.sidebar", "layouts.menu"] {
            XCTAssertTrue(order.contains { $0.id == id }, id)
        }
    }

    func testTheIPhoneLeavesOutOnlyItsTabs() {
        let mac = Set(SidebarPlan.order(phone: false)), phone = Set(SidebarPlan.order(phone: true))
        XCTAssertEqual(mac.subtracting(phone), [.today, .bible, .notes, .library, .layouts])
        XCTAssertTrue(SidebarPlan.rows(.read, phone: true).allSatisfy { $0 == .readingBooks })
    }

    func testASyncLineInTroubleShowsAboveTheFold() {
        let order = SidebarPlan.order(phone: false, trouble: [.librarySync])
        let fold = SidebarPlan.rows(.housekeeping, phone: false, trouble: [.librarySync])
        XCTAssertFalse(fold.contains(.librarySync), "not hidden in the fold")
        XCTAssertEqual(SidebarPlan.aboveFold(trouble: [.librarySync]), [.librarySync])
        XCTAssertEqual(order.filter { $0 == .librarySync }.count, 1, "shown once")
        XCTAssertLessThan(order.firstIndex(of: .librarySync)!, order.firstIndex(of: .clippings)!, "above the fold")
        XCTAssertTrue(SidebarPlan.aboveFold(trouble: []).isEmpty)
    }

    func testEveryPlaceRowOpensAPlace() {
        let places = SidebarPlan.Row.allCases.compactMap(\.place)
        XCTAssertEqual(Set(places), Set(SidebarPlace.allCases), "every place has its row")
        for thing in [SidebarPlan.Row.bible, .notes, .topicStudies, .studyBoards, .readingBooks, .bookmarks, .notebooks] {
            XCTAssertNil(thing.place, "\(thing) is a thing: it opens as it always has")
        }
        // Lane journal: the Journal page is a place; one day's page is a thing.
        XCTAssertEqual(SidebarPlan.Row.journal.place, .journal)
        XCTAssertNil(SidebarPlace(tab: TabPage.sermonScroll("journal-2026-12-02").id))
    }

    // MARK: S7 One way to start a note

    func testPlusNoteNamesThePlaceTheNoteGoes() {
        XCTAssertEqual(YourWritingStart.title(place: "Romans 8:28", chapter: "Romans 8"), "On Romans 8:28", "the verses selected, not the chapter")
        XCTAssertEqual(YourWritingStart.title(place: nil, chapter: "Romans 8"), "On Romans 8")
    }

    func testTypedOnTheChapterStillTakesTheKeyboard() throws {
        let model = try makeModel()
        guard model.chapter.flatMap({ StudyActions.chapterAnchor(in: $0) }) != nil else { throw XCTSkip("no whole-chapter anchor in the made-up chapter") }
        model.noteOnChapter()
        let editing = try XCTUnwrap(model.editing, "+ Note › Typed with nothing selected: a note on the chapter")
        XCTAssertTrue(NewNoteFocus.wants(editing, drawingOpen: false, handwriting: nil), "the cursor goes in the words")
    }

    // MARK: S8 Write first, file after

    func testTheFooterShowsSavedAloneOrSaveNoteOrAccept() {
        XCTAssertEqual(NoteEditorFooter.shows(isUnsaved: false, draft: false), .saved, "Saved, with no button beside it")
        XCTAssertEqual(NoteEditorFooter.shows(isUnsaved: true, draft: false), .saveNote)
        XCTAssertEqual(NoteEditorFooter.shows(isUnsaved: true, draft: true), .accept)
        XCTAssertEqual(NoteEditorFooter.shows(isUnsaved: false, draft: true), .accept, "a draft keeps Accept")
    }

    func testFileInSaysWhereTheNoteIsFiled() {
        XCTAssertEqual(FileIn.label(notebook: "Romans", tags: ["grace"]), "File in… · Romans · #grace")
        XCTAssertEqual(FileIn.label(notebook: nil, tags: []), "File in… · Not in a notebook")
        XCTAssertEqual(FileIn.label(notebook: nil, tags: ["hope", "faith"]), "File in… · Not in a notebook · #hope, #faith")
        XCTAssertFalse(FileIn.isOpen(chosen: false, pendingTags: []), "folded at first")
        XCTAssertTrue(FileIn.isOpen(chosen: false, pendingTags: ["hope"]), "held open while a tag waits to be added")
        XCTAssertTrue(FileIn.isOpen(chosen: true, pendingTags: []))
    }
}
