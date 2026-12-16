import SwiftData
import XCTest

/// A leaf he writes on is its own tab (lane leaf-tabs; the author, 2026-12-05: "leaves should act like
/// independent tabs, just like sermons do right now"). Writing is checked by where the ink is and how wide,
/// never by counting strokes.
@MainActor final class LeafTabsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var folder: URL!
    /// The fake boxes' canvases: the model holds them weakly, as it holds a real box's.
    private var boxes: [(DrawingController, StrokeStore)] = []

    /// The saved tabs the test process had: a layout one test saves (its leaf tabs among them) is never the
    /// next one's starting tiles, here or in another class.
    private var savedTabs: [String: Any] = [:]
    /// A window's saved tabs, with the keys a turn and a passing place write too: another class's turn left in
    /// the test process would be put back by `tilesGotRoom` here.
    private static let tabKeys = LibraryTabTests.keys + ["readingTabs", "readingTabs#1"].flatMap { key in
        [".beforeTurn", ".beforeTurnUpright", ".passing"].map { key + $0 }
    }

    override func setUp() async throws {
        for key in Self.tabKeys {
            if let value = UserDefaults.standard.object(forKey: key) { savedTabs[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = makeModel()
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-leaf-tabs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        model.continuity.folder = folder
    }

    override func tearDown() async throws {
        model.drawing = nil
        boxes = []
        try? FileManager.default.removeItem(at: folder)
        for key in Self.tabKeys {
            if let value = savedTabs[key] { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    private func makeModel(slot: Int = 0) -> AppModel {
        let made = AppModel(library: library, context: container.mainContext,
                            defaults: UserDefaults(suiteName: "wol-leaf-tabs-" + UUID().uuidString)!, keepsArchive: false, slot: slot)
        made.location = .init(book: "Example", chapter: 1)
        return made
    }

    private func stroke(_ x: Double, _ y: Double, size: Double = 8) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "red", size: size, points: [[x, y, 0.5], [x + 40, y + 10, 0.7]])
    }

    private func page(_ strokes: [DrawingData.Stroke], height: Int = 1000) -> DrawingData {
        DrawingData(height: height, paper: "plain", strokes: strokes)
    }

    /// Where each stroke of a leaf's page is and how wide: left, top, right, bottom, size.
    private func ink(_ leaf: WritingLeaf, _ page: String, in m: AppModel? = nil) -> [[Double]] {
        ((m ?? model).actions.leafPage(leaf, page: page)?.strokes ?? []).map(Self.box).sorted { ($0[1], $0[0]) < ($1[1], $1[0]) }
    }

    private static func box(_ stroke: DrawingData.Stroke) -> [Double] {
        let xs = stroke.points.map { $0[0] }, ys = stroke.points.map { $0[1] }
        return [xs.min() ?? 0, ys.min() ?? 0, xs.max() ?? 0, ys.max() ?? 0, stroke.size]
    }

    private func anchor(_ verse: Int) throws -> Anchor {
        try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: verse, end: verse)
    }

    /// A leaf on the Bible with one saved page.
    private func bibleLeaf(_ verse: Int, _ strokes: [DrawingData.Stroke], page uid: String = "p1") throws -> WritingLeaf {
        let leaf = try model.actions.addLeaf(try anchor(verse))
        try model.actions.writeLeaf(leaf, page: uid, baseline: [], drawing: page(strokes))
        try model.actions.saveWaiting()
        return leaf
    }

    /// A note with a leaf of its own and one saved page.
    private func noteLeaf(_ verse: Int, _ strokes: [DrawingData.Stroke]) throws -> (note: Note, leaf: WritingLeaf) {
        let note = try model.actions.newNote(try anchor(verse), body: "Words")
        let leaf = try model.actions.addLeaf(note.anchor, title: note.title, noteUID: note.uid)
        try model.actions.writeLeaf(leaf, page: "p1", baseline: [], drawing: page(strokes))
        try model.actions.saveWaiting()
        return (note, leaf)
    }

    /// The open request's box as it stands on screen: its page loaded, and `adding` drawn since.
    @discardableResult
    private func canvas(_ adding: [DrawingData.Stroke] = [], in m: AppModel? = nil) throws -> DrawingController {
        let m = m ?? model!
        let request = try XCTUnwrap(m.drawing)
        let original = try XCTUnwrap(request.initial)
        let controller = DrawingController(), surface = StrokeStore()
        controller.surface = surface; surface.controller = controller; surface.extras.controller = controller
        controller.pageWidth = original.width; controller.pageHeight = original.height; controller.pagePaper = original.paper
        controller.usesLeafHistory = true
        controller.leafBaseline = request.leafBaseline
        controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
        controller.saved(original)
        surface.strokesList = original.strokes + adding; controller.changes += 1
        surface.textList = original.texts; surface.shapeList = original.shapes; surface.tapeList = original.tapes
        m.boxAppeared(controller, request: request)
        XCTAssertTrue(controller.loaded, "the test's premise: a loaded canvas")
        boxes.append((controller, surface))
        return controller
    }

    private func tab(_ leaf: WritingLeaf) -> String { TabPage.leaf(leaf.uid).id }

    // MARK: The tab

    func testALeafsTabRoundTripsThroughItsID() {
        // A note's leaf uid has a slash in it.
        let uid = WritingLeaves.noteUID("some-note")
        XCTAssertTrue(uid.contains("/"), "the test's premise")
        XCTAssertEqual(TabPage(id: TabPage.leaf(uid).id), .leaf(uid))
        XCTAssertEqual(TabPage(id: TabPage.leaf("plain").id), .leaf("plain"))
        XCTAssertTrue(TabPage.leaf(uid).isBoxTab)
        XCTAssertFalse(TabPage.leaf(uid).onePerWindow, "several leaves each keep a tab")
    }

    func testOpeningALeafOpensItsTabNotTheSheet() throws {
        let leaf = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(leaf)
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.leafUID, leaf.uid)
        XCTAssertEqual(request.leafTab, tab(leaf), "its tab hosts it")
        XCTAssertTrue(model.boxHostedByPage(request), "so the window's sheet and the pane beside the app leave it alone")
        XCTAssertTrue(model.tiles.fronts.contains(tab(leaf)), "in front of its tile")
        XCTAssertTrue(AppModel.boxBesideWrites(model.drawing), "Notes beside it shows its one line, on the Mac too")
        XCTAssertEqual(model.title(of: .leaf(leaf.uid)), "Example 1:1")
    }

    func testASecondLeafParksTheFirstWithItsInkWhereItWas() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [stroke(50, 60, size: 3)])
        model.openLeaf(a)
        try canvas([stroke(300, 900, size: 5)])
        let tile = try XCTUnwrap(model.tiles.tile(holding: tab(a))?.id)

        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]], "the first page was saved as it parked")
        XCTAssertEqual(ink(b, "p1"), [[50, 60, 90, 70, 3]], "nothing of it landed on the second")
        XCTAssertTrue(model.tiles.contains(tab(a)), "its tab stays where he left it")
        XCTAssertEqual(model.tiles.tile(holding: tab(b))?.id, tile, "the second opens in the first's tile, in front")
        XCTAssertEqual(model.tiles.tile(holding: tab(b))?.front, tab(b))

        // The second finishes: its tab goes, the first is in front again and opens on its page.
        try canvas([stroke(400, 500)])
        XCTAssertTrue(model.finishDrawing(page([stroke(50, 60, size: 3), stroke(400, 500)])), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertFalse(model.tiles.contains(tab(b)))
        XCTAssertEqual(model.tiles.tile(holding: tab(a))?.front, tab(a), "back on the tab it opened in front of")
        model.openLeafTabWhenFree(a.uid)
        XCTAssertEqual(model.drawing?.leafUID, a.uid)
        XCTAssertEqual(model.drawing?.pageUID, "p1")
        XCTAssertEqual((model.drawing?.initial?.strokes ?? []).map(Self.box).sorted { $0[1] < $1[1] },
                       [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]], "each tab reopens its own page")
    }

    /// A box still built after its page parked saves late: nothing of it lands on the page open now.
    func testALateSaveForAPageNoLongerOpenWritesNothing() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [])
        model.openLeaf(a)
        let old = try XCTUnwrap(model.drawing?.id)
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid)
        XCTAssertFalse(model.keepLeafDrawing(page([stroke(100, 200), stroke(700, 700)]), close: false, for: old))
        XCTAssertEqual(ink(b, "p1"), [], "nothing written on the open page")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]], "nor on the parked one")
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(10, 20)]), close: false, for: model.drawing?.id), model.problem ?? "")
        XCTAssertEqual(ink(b, "p1"), [[10, 20, 50, 30, 8]])
    }

    /// Park, open, park in one turn: the second page never showed, so the first page's canvas, still built,
    /// is never read as the second's.
    func testAParkedPagesCanvasIsNeverReadForTheNextPage() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [stroke(50, 60)]), c = try bibleLeaf(1, [])
        model.openLeaf(a)
        try canvas([stroke(300, 900)])
        model.openLeaf(b)
        XCTAssertNil(model.activeDrawing, "the first page's canvas isn't the second's")
        model.openLeaf(c)
        XCTAssertEqual(model.drawing?.leafUID, c.uid, model.problem ?? "")
        XCTAssertEqual(ink(b, "p1"), [[50, 60, 90, 70, 8]], "the second page is untouched")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]])
        XCTAssertTrue(model.tiles.contains(tab(a)) && model.tiles.contains(tab(b)) && model.tiles.contains(tab(c)))
    }

    /// A box that showed, whose canvas can't be reached: what's on it isn't known, so nothing closes.
    func testABoxWithNoCanvasOfItsOwnClosesNothing() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)], page: "p1"), b = try bibleLeaf(2, [])
        try model.actions.writeLeaf(a, page: "p2", baseline: [], drawing: page([stroke(10, 10)]))
        model.openLeaf(a, page: "p1")
        let request = try XCTUnwrap(model.drawing)
        model.boxTabs.appeared = request.id  // it showed; its controller is gone
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.id, request.id, "another page doesn't take its place")
        XCTAssertNotNil(model.problem)
        model.problem = nil
        model.switchLeafPage(a, page: "p2")
        XCTAssertEqual(model.drawing?.id, request.id, "nor a page switch")
        XCTAssertFalse(model.saveAndCloseOpenBox(), "nor Write Here Instead")
        XCTAssertEqual(model.drawing?.id, request.id)
    }

    func testAPageHeldByTheLassoStaysOpen() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [])
        model.openLeaf(a)
        let controller = try canvas([stroke(300, 900)])
        controller.lassoMoving = true
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, "strokes lifted by the lasso are off their places: nothing is saved")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]])
        XCTAssertTrue(model.problem?.contains("lasso") ?? false, model.problem ?? "")
        controller.lassoMoving = false
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid)
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]])
    }

    /// A save that fails as the tab parks: the page stays open in its tab, in front, its recovery copy written.
    func testAFailedParkBringsTheTabBackWithItsRecoveryCopy() throws {
        // Its note trashed (as on another device): its save is refused. A leaf removed alone no longer refuses it
        // (the tests under "A leaf removed while its page is open").
        let (note, a) = try noteLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [])
        model.openLeaf(a)
        try canvas([stroke(300, 900, size: 5)])
        try model.actions.trash(note)
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, "still open: its writing isn't in the study")
        XCTAssertEqual(model.tiles.tile(holding: tab(a))?.front, tab(a))
        XCTAssertFalse(model.tiles.contains(tab(b)))
        let copy = try XCTUnwrap(DrawingCheckpoint.read(in: folder, slot: model.slot), "its recovery copy is on disk")
        XCTAssertEqual(copy.leafUID, a.uid)
        XCTAssertEqual(copy.drawing.strokes.map(Self.box), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]])
    }

    // MARK: Sermons and leaves

    func testASermonOverALeafLeavesTheLeafsTabAndItsInk() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 900)])
        let sermon = try XCTUnwrap(model.startNewSermon())
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, model.problem ?? "")
        XCTAssertNil(model.sermonBoxQueued, "the leaf parks at once; nothing waits for a Done")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]])
        XCTAssertTrue(model.tiles.contains(tab(a)), "its tab stays")
        XCTAssertTrue(model.tiles.contains(TabPage.sermonScroll(sermon.uid).id))
    }

    func testALeafOverASermonParksTheSermon() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        let sermon = try XCTUnwrap(model.startNewSermon())
        try canvas([stroke(120, 300)])
        let written = try XCTUnwrap(model.drawing?.pageUID)
        model.openLeaf(a)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, model.problem ?? "")
        XCTAssertEqual(model.drawing?.leafTab, tab(a))
        let own = try XCTUnwrap(model.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        XCTAssertEqual(ink(own, written), [[120, 300, 160, 310, 8]], "the sermon's page was saved as it parked")
        let sermonTab = TabPage.sermonScroll(sermon.uid).id
        XCTAssertTrue(model.tiles.contains(sermonTab))
        XCTAssertEqual(model.tiles.tile(holding: tab(a))?.id, model.tiles.tile(holding: sermonTab)?.id, "in the sermon's tile, in front of it")
    }

    func testTwoTabsInFrontNeverBothOpen() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [stroke(50, 60)])
        // As a relaunch finds them: each in front of a tile of its own, no box open.
        var tiles = model.tiles
        let first = try XCTUnwrap(tiles.openInNewTile(tab(a), beside: tiles.readingTile, edge: .right))
        _ = try XCTUnwrap(tiles.openInNewTile(tab(b), beside: first, edge: .right))
        tiles.activate(first)
        model.tiles = tiles
        model.openLeafTabWhenFree(b.uid)
        XCTAssertNil(model.drawing, "the model picks the active tile's")
        model.openLeafTabWhenFree(a.uid)
        XCTAssertEqual(model.drawing?.leafUID, a.uid)
        model.openLeafTabWhenFree(b.uid)
        model.openLeafTabWhenFree(b.uid, now: true)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, "never a second box")
        // Write Here Instead on the waiting one parks the first.
        model.writeInLeafTabInstead(b.uid)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        XCTAssertTrue(model.tiles.contains(tab(a)))
    }

    func testARestoredTabOpensOnThePageLastWrittenIn() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)], page: "p1")
        usleep(20_000)
        try model.actions.writeLeaf(a, page: "p2", baseline: [], drawing: page([stroke(10, 10)]))
        try model.actions.saveWaiting()
        XCTAssertEqual(model.actions.leafLastWritten(a), "p2")
        model.tiles.open(tab(a))
        model.openLeafTabWhenFree(a.uid)
        XCTAssertEqual(model.drawing?.pageUID, "p2")
        XCTAssertEqual(model.drawing?.leafTab, tab(a))
    }

    // MARK: Closing

    func testDoneClosesTheTabAndGivesItsTileBack() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.tilesGotRoom(CGSize(width: 1600, height: 900))
        let before = model.tiles
        model.openLeaf(a)
        XCTAssertEqual(model.tiles.tiles.count, before.tiles.count + 1, "a tile of its own beside the Bible")
        let bible = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible))
        XCTAssertEqual(bible.front, Tiles.Tab.bible, "never over the Bible with room beside it")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.study)?.front, Tiles.Tab.study, "Notes stays as it stood")
        XCTAssertTrue(model.finishDrawing(page([stroke(100, 200), stroke(300, 400)])), model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(tab(a)))
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), before.tiles.map(\.tabs))
        XCTAssertEqual(model.tiles.allShares, before.allShares, "the tiles' sizes as they were")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 400, 340, 410, 8]])
    }

    func testTheTabsCloseButtonIsDone() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        let controller = try canvas([stroke(300, 900)])
        model.close(.page(.leaf(a.uid)))
        XCTAssertTrue(model.tiles.contains(tab(a)), "a live page finishes first")
        XCTAssertEqual(controller.finishForSermonScroll, 1, "its box is asked to finish, by Done's rules")
        // As the box then does.
        XCTAssertTrue(model.finishDrawing(page([stroke(100, 200), stroke(300, 900)])), model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(tab(a)))
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]])

        // A parked tab just goes.
        let b = try bibleLeaf(2, [stroke(50, 60)])
        model.openLeaf(a); model.openLeaf(b)
        XCTAssertNotNil(model.boxTabs.parked[tab(a)])
        model.close(.page(.leaf(a.uid)))
        XCTAssertFalse(model.tiles.contains(tab(a)))
        XCTAssertEqual(model.drawing?.leafUID, b.uid, "the open page isn't touched")
    }

    func testALivePagesTabCannotBeTakenOutOfTheTiles() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        model.tiles.close(tab(a))
        XCTAssertTrue(model.tiles.contains(tab(a)), "a page being written always has its tab")
        model.tiles = AppModel.startingTiles()
        XCTAssertTrue(model.tiles.contains(tab(a)), "a layout put back without it gets it back")
        XCTAssertEqual(model.drawing?.leafUID, a.uid)
    }

    // MARK: A note's page

    func testANotesPageTakesTheNotesTabsPlaceAndGivesItBack() throws {
        let made = try noteLeaf(1, [stroke(100, 200)])
        model.tilesGotRoom(CGSize(width: 1600, height: 900))
        model.open(made.note)
        let notes = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study))
        XCTAssertEqual(notes.front, Tiles.Tab.study, "the test's premise: asked for from the Notes tab")
        let before = model.tiles.allShares, count = model.tiles.tiles.count
        model.openNoteLeaf(made.note)
        XCTAssertEqual(model.drawing?.leafTab, tab(made.leaf), model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.study), "the page takes the Notes tab's place")
        XCTAssertEqual(model.tiles.tile(holding: tab(made.leaf))?.id, notes.id)
        XCTAssertEqual(model.tiles.tiles.count, count, "no tile made")
        XCTAssertTrue(model.finishDrawing(page([stroke(100, 200), stroke(300, 400)])), model.problem ?? "")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.study)?.id, notes.id, "Done gives it back")
        XCTAssertEqual(model.tiles.allShares, before, "and the tiles' sizes")
    }

    func testANotesPageAskedForFromElsewhereLeavesNotesAsItStood() throws {
        let made = try noteLeaf(1, [stroke(100, 200)])
        model.tilesGotRoom(CGSize(width: 1600, height: 900))
        // Notes behind another tab in the Bible's tile: opening the note would bring it in front of the Bible.
        var tiles = AppModel.startingTiles()
        tiles.close(Tiles.Tab.study)
        tiles.open(Tiles.Tab.study, in: tiles.readingTile, front: false)
        model.tiles = tiles
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.front, Tiles.Tab.bible, "the test's premise")
        model.openLeaf(made.leaf)
        XCTAssertEqual(model.drawing?.leafTab, tab(made.leaf), model.problem ?? "")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.front, Tiles.Tab.bible, "the Bible is in front again")
        XCTAssertNotEqual(model.tiles.tile(holding: tab(made.leaf))?.id, model.tiles.tile(holding: Tiles.Tab.bible)?.id,
                          "the page is in a tile of its own beside it")
    }

    /// A new note's first page, parked with ink: one note, one link, one leaf, and coming back makes no second.
    func testANewNotesFirstPageParksAsOneNote() throws {
        let b = try bibleLeaf(2, [])
        model.beginLeafHandwriting(on: try anchor(1), verses: false)
        let first = try XCTUnwrap(model.drawing)
        let leafUID = try XCTUnwrap(first.leafUID)
        XCTAssertEqual(first.leafTab, TabPage.leaf(leafUID).id, "its tab, though the leaf isn't in the study yet")
        XCTAssertNil(model.actions.leaf(leafUID))
        // A new page is as tall as his tools say (700 by default): the ink is inside it.
        try canvas([stroke(300, 500, size: 5)])
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        let leaf = try XCTUnwrap(model.actions.leaf(leafUID), "kept as it parked")
        let note = try XCTUnwrap(leaf.noteUID.flatMap(model.actions.note))
        XCTAssertEqual(model.actions.body(note).components(separatedBy: "leaf:" + leafUID).count - 1, 1, "one link in its words")
        XCTAssertEqual(ink(leaf, try XCTUnwrap(first.pageUID)), [[300, 500, 340, 510, 5]])
        let notes = model.actions.fetch(Note.self).count, leaves = model.actions.fetch(WritingLeaf.self).count
        XCTAssertTrue(model.tiles.contains(TabPage.leaf(leafUID).id))
        model.writeInLeafTabInstead(leafUID)
        XCTAssertEqual(model.drawing?.leafUID, leafUID, model.problem ?? "")
        try canvas([stroke(10, 10)])
        model.openLeaf(b)
        XCTAssertEqual(model.actions.fetch(Note.self).count, notes, "no second note")
        XCTAssertEqual(model.actions.fetch(WritingLeaf.self).count, leaves, "no second leaf")
        XCTAssertEqual(ink(leaf, try XCTUnwrap(first.pageUID)), [[10, 10, 50, 20, 8], [300, 500, 340, 510, 5]])
    }

    /// Write by hand on a selection while a page is live in its tab: that page parks, saved, and the new one opens.
    func testWriteByHandWithAPageLiveInItsTabParksIt() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 900, size: 5)])
        model.selection = .init(start: 2, end: 2)
        model.handwrite()
        let request = try XCTUnwrap(model.drawing)
        XCTAssertNotEqual(request.leafUID, a.uid, model.problem ?? "")
        XCTAssertEqual(request.leafTab, request.leafUID.map { TabPage.leaf($0).id }, "the new page in a tab of its own")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]], "the first was saved as it parked")
        XCTAssertTrue(model.tiles.contains(tab(a)), "and its tab stays")
    }

    func testANewNotesBlankFirstPageMakesNoNote() throws {
        let b = try bibleLeaf(2, [])
        let notes = model.actions.fetch(Note.self).count
        model.beginLeafHandwriting(on: try anchor(1), verses: false)
        let leafUID = try XCTUnwrap(model.drawing?.leafUID)
        try canvas()
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        XCTAssertEqual(model.actions.fetch(Note.self).count, notes, "closed as Done closes a blank page")
        XCTAssertFalse(model.tiles.contains(TabPage.leaf(leafUID).id))
    }

    // MARK: Pages, boards, the editor

    func testThePagesMenuAndWriteHereInsteadKeepTheTab() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)], page: "p1")
        try model.actions.writeLeaf(a, page: "p2", baseline: [], drawing: page([stroke(10, 10)]))
        model.openLeaf(a, page: "p1")
        try canvas([stroke(300, 900)])
        let tile = model.tiles.tile(holding: tab(a))?.id
        model.switchLeafPage(a, page: "p2")
        XCTAssertEqual(model.drawing?.pageUID, "p2", model.problem ?? "")
        XCTAssertEqual(model.drawing?.leafTab, tab(a))
        XCTAssertEqual(model.tiles.tile(holding: tab(a))?.id, tile, "the tab stays where it is")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]])
        // The same page asked for again by its leaf: forward, no second request.
        let id = model.drawing?.id
        model.openLeaf(a, page: "p2")
        XCTAssertEqual(model.drawing?.id, id)
        // A board's Write Here Instead parks it: saved, the tab left.
        try canvas([stroke(500, 500)])
        XCTAssertTrue(model.saveAndCloseOpenBox(said: nil), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertTrue(model.tiles.contains(tab(a)))
        XCTAssertEqual(model.boxTabs.parked[tab(a)]?.page, "p2")
        XCTAssertEqual(ink(a, "p2"), [[10, 10, 50, 20, 8], [500, 500, 540, 510, 8]])
    }

    func testWordsToAddArriveWithAPageThatParkedAnother() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), made = try noteLeaf(2, [stroke(50, 60)])
        model.openLeaf(a)
        try canvas([stroke(300, 900)])
        let words = AppModel.DrawingRequest.AddedWords(words: "Added", style: .init())
        model.openLeaf(made.leaf, adding: words)
        XCTAssertEqual(model.drawing?.leafUID, made.leaf.uid, model.problem ?? "")
        XCTAssertEqual(model.drawing?.adding, words)
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]])
    }

    /// Its writing is here but not the page it continues: a blank canvas saved over it would read as all erased.
    func testAPageStillArrivingIsRefused() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        var geometry = WritingLeaves.Geometry(DrawingData(height: 1000, paper: "plain", strokes: []))
        geometry.continuationOf = "a-parent-not-here-yet"
        let piece = WritingPiece(placeKind: "leaf", placeUID: a.uid, anchor: a.anchor, space: "drawing-1000",
                                 elements: [WritingElement.make(stroke(100, 200), kind: "stroke")], device: model.actions.device)
        piece.pageUID = "child"; piece.pageGeometryJSON = geometry.json
        model.context.insert(piece); try model.context.save()
        LeafMigrationCache.of(model.context).pages.removeAll()
        let elements = model.actions.leafElements(a, page: "child")
        XCTAssertFalse(elements.isEmpty, "the test's premise")
        XCTAssertNil(model.actions.leafPage(a, page: "child"), "the test's premise")
        model.openLeaf(a, page: "child")
        XCTAssertNil(model.drawing, "never opened blank")
        XCTAssertTrue(model.problem?.contains("still arriving") ?? false, model.problem ?? "")
        XCTAssertEqual(model.actions.leafElements(a, page: "child"), elements)
        XCTAssertFalse(model.tiles.contains(tab(a)))
    }

    // MARK: Other devices, other windows, recovery

    func testWritingFromAnotherDeviceWhileParkedIsThereAtReopen() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [])
        model.openLeaf(a)
        try canvas([stroke(300, 900)])
        model.openLeaf(b)
        // As a sync brings it: a stroke added, and the first one erased.
        try model.actions.writeLeaf(a, page: "p1", baseline: model.actions.leafElements(a, page: "p1"),
                                    drawing: page([stroke(300, 900), stroke(600, 100, size: 2)]))
        try model.actions.saveWaiting()
        model.writeInLeafTabInstead(a.uid)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, model.problem ?? "")
        XCTAssertEqual((model.drawing?.initial?.strokes ?? []).map(Self.box).sorted { $0[1] < $1[1] },
                       [[600, 100, 640, 110, 2], [300, 900, 340, 910, 8]], "the study as it stands now: nothing brought back, nothing dropped")
    }

    func testALeafLiveInOneWindowIsRefusedInAnother() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        let other = makeModel(slot: 1)
        other.openLeaf(a)
        XCTAssertNil(other.drawing, "never two live canvases for one leaf")
        XCTAssertTrue(other.problem?.contains("another window") ?? false, other.problem ?? "")
        // A recovery copy of it in that window is set aside in a file of its own, never opened beside the live one.
        let context = AppModel.Editing(noteUID: nil, anchor: a.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        try DrawingCheckpoint(editing: context, replacing: nil, drawing: page([stroke(100, 200), stroke(700, 700)]), savedAt: .now,
                              leafUID: a.uid, pageUID: "p1").write(in: folder, slot: 1)
        other.recoverDrawing(folder: folder)
        XCTAssertNil(other.drawing)
        XCTAssertNil(DrawingCheckpoint.read(in: folder, slot: 1), "moved out of the window's slot")
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(kept.isEmpty, "kept in a dated file: \(kept)")
        // Once the first window's page is done, the other may write it.
        model.drawing = nil
        other.problem = nil
        other.openLeaf(a)
        XCTAssertEqual(other.drawing?.leafUID, a.uid, other.problem ?? "")
        other.drawing = nil
    }

    func testARecoveredLeafOpensInItsTabWithItsStrokes() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        let context = AppModel.Editing(noteUID: nil, anchor: a.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        let unfinished = page([stroke(100, 200), stroke(700, 700, size: 4)])
        try DrawingCheckpoint(editing: context, replacing: nil, drawing: unfinished, savedAt: .now,
                              leafUID: a.uid, pageUID: "p1",
                              leafBaseline: WritingElement.encode(model.actions.leafElements(a, page: "p1")))
            .write(in: folder, slot: model.slot)
        XCTAssertFalse(model.tiles.contains(tab(a)), "the test's premise: its tab isn't in the tiles")
        model.recoverDrawing(folder: folder)
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.leafTab, tab(a), "one host: its leaf's tab")
        XCTAssertTrue(model.tiles.fronts.contains(tab(a)), "made and brought forward")
        XCTAssertTrue(request.hasUnsavedRecovery)
        XCTAssertEqual(request.initial?.strokes.map(Self.box), [[100, 200, 140, 210, 8], [700, 700, 740, 710, 4]])
        XCTAssertNotNil(DrawingCheckpoint.read(in: folder, slot: model.slot), "its copy stays until it's saved")
        // Still only the copy's: another page doesn't take its place before its box has shown.
        let b = try bibleLeaf(2, [])
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.id, request.id)
    }

    /// A page saved as a new note in a leaf's tab keeps the same box; the tab takes the new leaf's id as it parks.
    func testSaveAsANewNoteKeepsTheTabUntilItParks() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [])
        model.openLeaf(a)
        let controller = try canvas([stroke(300, 900)])
        let id = model.drawing?.id
        XCTAssertTrue(model.saveLeafAsNewNote(page([stroke(100, 200), stroke(300, 900)])), model.problem ?? "")
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.id, id, "the same request, so the same canvas")
        XCTAssertEqual(request.leafTab, tab(a), "in the tab it was written in")
        let copy = try XCTUnwrap(request.leafUID)
        XCTAssertNotEqual(copy, a.uid)
        XCTAssertTrue(model.ownController(request) === controller)
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(tab(a)), "the tab is the new note's page now")
        XCTAssertTrue(model.tiles.contains(TabPage.leaf(copy).id))
        XCTAssertNotNil(model.boxTabs.parked[TabPage.leaf(copy).id])
    }

    // MARK: The ways in while a page is live

    /// Write by hand's page with only its verses on it, going behind: no note, as Done on it makes none.
    func testAnUntouchedWriteByHandPageGoingBehindMakesNoNote() throws {
        let b = try bibleLeaf(2, [])
        let notes = model.actions.fetch(Note.self).count
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        let request = try XCTUnwrap(model.drawing, model.problem ?? "Write by hand opened nothing")
        let leafUID = try XCTUnwrap(request.leafUID)
        XCTAssertFalse(request.initial?.texts.isEmpty ?? true, "the test's premise: its verses are on the page")
        try canvas()
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        XCTAssertEqual(model.actions.fetch(Note.self).count, notes, "no note holding only the verse")
        XCTAssertNil(model.actions.leaf(leafUID), "and no leaf")
        XCTAssertFalse(model.tiles.contains(TabPage.leaf(leafUID).id), "its tab goes, as Done closes a blank page")
    }

    /// The same page with a stroke on it is kept, verses and all, at its place.
    func testAWrittenWriteByHandPageGoingBehindIsKept() throws {
        let b = try bibleLeaf(2, [])
        model.selection = .init(start: 1, end: 1)
        model.handwrite()
        let request = try XCTUnwrap(model.drawing, model.problem ?? "Write by hand opened nothing")
        let leafUID = try XCTUnwrap(request.leafUID), pageUID = try XCTUnwrap(request.pageUID)
        let verses = try XCTUnwrap(request.initial?.texts)
        try canvas([stroke(300, 500, size: 5)])
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        let leaf = try XCTUnwrap(model.actions.leaf(leafUID), "the page was kept")
        XCTAssertEqual(ink(leaf, pageUID), [[300, 500, 340, 510, 5]])
        XCTAssertEqual(model.actions.leafPage(leaf, page: pageUID)?.texts.count, verses.count, "with its verses")
        XCTAssertTrue(model.tiles.contains(TabPage.leaf(leafUID).id), "and its tab stays")
    }

    /// The Sermon button over a page live in its tab: the page parks, saved, and the sermon's box opens.
    func testTheSermonButtonOverALivePageParksIt() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 900)])
        model.sermonButton()
        XCTAssertNotNil(model.drawing?.sermonUID, model.problem ?? "the Sermon button did nothing")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]], "saved as it parked")
        XCTAssertTrue(model.tiles.contains(tab(a)), "its tab stays")
    }

    /// A sermon's tab in front while a leaf's page is live: Write Here Instead parks the page and opens the sermon's.
    func testWriteHereInsteadOnASermonsTabParksTheLeaf() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        let sermon = try XCTUnwrap(model.startNewSermon())
        try canvas([stroke(120, 300)])
        model.openLeaf(a)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, model.problem ?? "")
        try canvas([stroke(300, 900)])
        XCTAssertNotNil(model.boxElsewhereName, "the sermon's waiting tab has a name to show")
        model.writeInSermonTabInstead(sermon.uid)
        XCTAssertEqual(model.drawing?.sermonUID, sermon.uid, model.problem ?? "")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 8]], "the leaf's page saved as it parked")
        XCTAssertTrue(model.tiles.contains(tab(a)), "and its tab stays")
    }

    /// Write Here Instead over a page that has no tab to park in (a study board's, found by the branch's second
    /// ux review: the button did nothing and said nothing). On a leaf's tab the board's page is saved and
    /// closed, the board's own way, and the leaf's opens; on a sermon's tab the page is asked to finish by
    /// Done's rules with the sermon queued behind it, as the Sermon button does.
    func testWriteHereInsteadOverABoardsPageIsNeverDead() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        let sermon = try XCTUnwrap(model.startNewSermon())
        try canvas([stroke(120, 300)])
        XCTAssertTrue(model.saveAndCloseOpenBox(said: nil), model.problem ?? "")
        // The board's open area (a zone needs a book of the Bible, which the example library has none of).
        let board = try model.actions.createStudyBoard(title: "A board")
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: nil), model.problem ?? "")
        let boards = try XCTUnwrap(model.drawing)
        XCTAssertNil(boards.leafTab, "the test's premise: a board's page has no tab to park in")
        XCTAssertNil(boards.sermonUID)
        let areaUID = try XCTUnwrap(boards.leafUID), areaPage = try XCTUnwrap(boards.pageUID)
        let controller = try canvas([stroke(30, 250)])

        // A sermon's tab: the board's page is asked to finish, the sermon's waiting behind it.
        model.problem = nil
        let asked = controller.finishForSermonScroll
        model.writeInSermonTabInstead(sermon.uid)
        XCTAssertTrue(model.drawing?.sermonUID == sermon.uid || model.problem != nil
                      || (model.sermonBoxQueued?.sermon == sermon.uid && controller.finishForSermonScroll == asked + 1),
                      "the button did nothing and said nothing")
        model.sermonBoxQueued = nil

        // A leaf's tab: the board's page saved and closed, and the leaf's page open.
        model.tiles.open(tab(a))
        model.problem = nil
        model.writeInLeafTabInstead(a.uid)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, model.problem ?? "the button did nothing and said nothing")
        let area = try XCTUnwrap(model.actions.leaf(areaUID), "the board's writing made no leaf")
        XCTAssertEqual(ink(area, areaPage), [[30, 250, 70, 260, 8]], "the board's page saved as it closed")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]])
    }

    // MARK: Sizes, marks, Continue, a sermon's page

    /// Done puts the tiles' sizes back only while they stand as the page left them: a divider he moved stays.
    func testDoneLeavesADividerHeMovedWhereHePutIt() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.tilesGotRoom(CGSize(width: 1600, height: 900))
        let before = model.tiles
        model.openLeaf(a)
        XCTAssertEqual(model.tiles.tiles.count, before.tiles.count + 1, "the test's premise: a tile of its own")
        let fitted = model.tiles.allShares
        var moved = try XCTUnwrap(fitted.first)
        XCTAssertGreaterThanOrEqual(moved.count, 2, "the test's premise: a split to drag in")
        let step = moved[0] * 0.2
        moved[0] -= step; moved[moved.count - 1] += step
        model.tiles.resize(path: [], shares: moved)
        XCTAssertNotEqual(model.tiles.allShares, fitted, "the test's premise: the divider moved")
        let bible = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        XCTAssertTrue(model.finishDrawing(page([stroke(100, 200), stroke(300, 400)])), model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(tab(a)))
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), before.tiles.map(\.tabs), "the tabs as they were")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.bible)?.id, bible)
        XCTAssertNotEqual(model.tiles.allShares, before.allShares, "the sizes he chose aren't written over by the old ones")
    }

    /// A mark put on the page with no new ink is a change: parking keeps it, on the page it was put on.
    func testAMarkAloneIsKeptWhenThePageParks() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [stroke(50, 60, size: 3)])
        model.openLeaf(a)
        let controller = try canvas()
        controller.addQuestion(QuestionMark(rect: CGRect(x: 5, y: 5, width: 200, height: 120), purpose: .prayer))
        let mark = try XCTUnwrap(controller.questions.first)
        XCTAssertNil(model.actions.questionFlag(mark.id), "the test's premise: not saved yet")
        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        let saved = try XCTUnwrap(model.actions.questionFlag(mark.id), "the mark was saved as the page parked")
        XCTAssertEqual(saved.leafUID, a.uid, "on the leaf it was put on")
        XCTAssertEqual(saved.pageUID, "p1")
        XCTAssertEqual(saved.purpose, "prayer")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]], "its ink as it was")
        XCTAssertEqual(ink(b, "p1"), [[50, 60, 90, 70, 3]], "nothing of it on the next page")
    }

    /// Continue on a page started in another window or on another device: it opens in its leaf's tab, never
    /// the sheet or the pane; and never beside a live canvas for the same leaf.
    func testContinueOnALeafOpensInItsTab() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        let there = makeModel(slot: 1), thereFolder = folder.appending(path: "there")
        try FileManager.default.createDirectory(at: thereFolder, withIntermediateDirectories: true)
        there.continuity.folder = thereFolder
        there.continuity.keepsWork = true
        defer { there.continuity.task?.cancel() }
        let context = AppModel.Editing(noteUID: nil, anchor: a.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        let unfinished = page([stroke(100, 200), stroke(700, 700, size: 4)])
        let bytes = try DrawingCheckpoint(editing: context, replacing: nil, drawing: unfinished, savedAt: .now,
                                          leafUID: a.uid, pageUID: "p1",
                                          leafBaseline: WritingElement.encode(model.actions.leafElements(a, page: "p1"))).encoded()
        there.inkKept(bytes); there.writeWork(atOnce: true)
        let work = try XCTUnwrap(model.actions.work(try XCTUnwrap(there.continuity.workUID)))
        XCTAssertEqual(work.markState?.leafUID, a.uid, "the test's premise: the work is a leaf's page")

        model.continuity.keepsWork = true
        defer { model.continuity.task?.cancel() }
        // While the leaf is being written in another window, Continue is refused.
        there.openLeaf(a)
        XCTAssertEqual(there.drawing?.leafUID, a.uid, there.problem ?? "")
        XCTAssertFalse(model.takeUp(work))
        XCTAssertNil(model.drawing)
        XCTAssertTrue(model.problem?.contains("another window") ?? false, model.problem ?? "")
        there.drawing = nil
        model.problem = nil

        XCTAssertTrue(model.takeUp(work), model.problem ?? "")
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.leafUID, a.uid)
        XCTAssertEqual(request.leafTab, tab(a), "one host: its leaf's tab")
        XCTAssertTrue(model.boxHostedByPage(request), "so neither the sheet nor the pane shows it too")
        XCTAssertTrue(model.tiles.fronts.contains(tab(a)), "made and brought forward")
        XCTAssertEqual(request.initial?.strokes.map(Self.box), [[100, 200, 140, 210, 8], [700, 700, 740, 710, 4]])
        XCTAssertTrue(request.hasUnsavedRecovery, "its ink is only this device's copy until a save")
        XCTAssertNotNil(DrawingCheckpoint.read(in: folder, slot: model.slot), "and that copy is on disk")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]], "nothing written into the study by Continue itself")
    }

    // MARK: A window closed, a canvas still loading, a box torn down

    /// The Mac's window can close with a page live in its tab (no sheet covers it now): the page is saved and
    /// the leaf is free for another window; the first window's model lives on, and would keep it for ever.
    func testAClosedWindowSavesItsPageAndFreesTheLeaf() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 900, size: 5)])
        model.windowClosedWithBox()
        XCTAssertNil(model.drawing, model.problem ?? "")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]], "saved as the window closed")
        XCTAssertTrue(model.tiles.contains(tab(a)), "its tab is there when the window comes back")
        // Its tab, still in front in the closed window, doesn't open the page there by itself.
        model.openLeafTabWhenFree(a.uid)
        XCTAssertNil(model.drawing, "a window nobody sees took the leaf back")
        let other = makeModel(slot: 1)
        defer { other.drawing = nil }
        other.openLeaf(a)
        XCTAssertEqual(other.drawing?.leafUID, a.uid, other.problem ?? "")
        XCTAssertEqual((other.drawing?.initial?.strokes ?? []).map(Self.box).sorted { $0[1] < $1[1] },
                       [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]])
        // The first window shown again, the other's page done: its tab opens as usual.
        other.drawing = nil
        model.windowShownForBoxes()
        model.openLeafTabWhenFree(a.uid)
        XCTAssertEqual(model.drawing?.leafUID, a.uid, model.problem ?? "")
    }

    /// A canvas built and not yet loaded reads empty: another page of the same leaf asked for in that moment
    /// never saves the empty read over the page.
    func testAnotherPageAskedForWhileTheCanvasLoadsSavesNothing() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        try model.actions.writeLeaf(a, page: "p2", baseline: [], drawing: page([stroke(50, 60, size: 3)]))
        try model.actions.saveWaiting()
        model.openLeaf(a, page: "p1")
        XCTAssertEqual(model.drawing?.pageUID, "p1", model.problem ?? "")
        // As the iPad's box stands for a turn: its surface made, its page not yet laid on it.
        let request = try XCTUnwrap(model.drawing)
        let controller = DrawingController(), surface = StrokeStore()
        controller.surface = surface; surface.controller = controller; surface.extras.controller = controller
        model.boxAppeared(controller, request: request)
        boxes.append((controller, surface))
        XCTAssertFalse(controller.loaded, "the test's premise: a canvas still loading")
        model.openLeaf(a, page: "p2")
        XCTAssertEqual(model.drawing?.pageUID, "p1", "the page stays open until its canvas has loaded")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]], "nothing was saved over it")
        XCTAssertEqual(ink(a, "p2"), [[50, 60, 90, 70, 3]])
    }

    /// The box's view went while its request was open, with writing only its recovery copy holds: the page
    /// comes back in its tab from that copy, nothing written into the study behind his back.
    func testABoxTornDownWhileLiveComesBackFromItsRecoveryCopy() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 900, size: 5)])
        let open = try XCTUnwrap(model.drawing)
        let context = AppModel.Editing(noteUID: nil, anchor: a.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        try DrawingCheckpoint(editing: context, replacing: nil, drawing: page([stroke(100, 200), stroke(300, 900, size: 5)]), savedAt: .now,
                              leafUID: a.uid, pageUID: "p1",
                              leafBaseline: WritingElement.encode(model.actions.leafElements(a, page: "p1")))
            .write(in: folder, slot: model.slot)
        defer { DrawingCheckpoint.clear(in: folder, slot: model.slot) }
        model.boxViewGone(open)
        let next = try XCTUnwrap(model.drawing)
        XCTAssertNotEqual(next.id, open.id, "a request of its own, so the old box's late saves land nowhere")
        XCTAssertEqual(next.leafTab, tab(a))
        XCTAssertTrue(next.hasUnsavedRecovery)
        XCTAssertEqual((next.initial?.strokes ?? []).map(Self.box).sorted { $0[1] < $1[1] }, [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]])
        XCTAssertTrue(model.tiles.contains(tab(a)), "its tab stays")
        XCTAssertNotNil(DrawingCheckpoint.read(in: folder, slot: model.slot), "the copy stays until it's saved")
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8]], "the study as it was")
    }

    /// A sermon's page found unsaved at launch has one host too, and it is the sermon's tab: never a leaf's.
    func testARecoveredSermonPageIsTheSermonsNotALeafTabs() throws {
        let sermon = try XCTUnwrap(model.startNewSermon())
        try canvas([stroke(120, 300)])
        let written = try XCTUnwrap(model.drawing?.pageUID)
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(120, 300)]), close: true), model.problem ?? "")
        let own = try XCTUnwrap(model.actions.leaf(SermonScroll.leafUID(sermon.uid)))
        XCTAssertEqual(ink(own, written), [[120, 300, 160, 310, 8]], "the test's premise: the sermon's page is saved")
        model.drawing = nil
        let context = AppModel.Editing(noteUID: nil, anchor: own.anchor, highlightUID: nil, body: "", original: "", notebookUID: nil, tags: [])
        try DrawingCheckpoint(editing: context, replacing: nil, drawing: page([stroke(120, 300), stroke(500, 600, size: 4)]), savedAt: .now,
                              leafUID: own.uid, pageUID: written,
                              leafBaseline: WritingElement.encode(model.actions.leafElements(own, page: written)))
            .write(in: folder, slot: 2)
        let launched = makeModel(slot: 2)
        launched.continuity.folder = folder
        launched.recoverDrawing(folder: folder)
        let request = try XCTUnwrap(launched.drawing, launched.problem ?? "")
        defer { launched.drawing = nil }
        XCTAssertEqual(request.sermonUID, sermon.uid, "the sermon's tab hosts it")
        XCTAssertNil(request.leafTab, "and no leaf's tab does")
        XCTAssertFalse(launched.tiles.contains(tab(own)), "no second tab for the same page")
        XCTAssertEqual(request.initial?.strokes.map(Self.box), [[120, 300, 160, 310, 8], [500, 600, 540, 610, 4]])
    }

    // MARK: A leaf removed while its page is open (2026-12-07)

    // The author, 2026-12-07: "I DELTED TWO LEAVES AND TABS ARE OPEN AND I CNAT DO ANYTHING". The box stayed on
    // the removed leaf: every save was refused ("Restore the leaf and its note before writing on it"), so it
    // could neither park, finish nor close, and its recovery copy brought it back at every launch.

    func testWritingOnALeafRemovedWhileOpenIsKeptAndTheBoxLetsAnotherPageOpen() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [stroke(50, 60)])
        model.openLeaf(a)
        try canvas([stroke(300, 900, size: 5)])
        try model.actions.remove(a)

        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "the next page opens")
        XCTAssertFalse(model.tiles.contains(tab(a)), "the removed leaf's tab goes")
        XCTAssertNotNil(a.removedAt, "the leaf stays removed, as he asked")
        try model.actions.remove(a, restore: true)
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 900, 340, 910, 5]], "and Restore brings back every stroke")
    }

    func testDoneOnALeafRemovedWhileOpenClosesTheBoxAndKeepsTheInk() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 400)])
        try model.actions.remove(a)

        XCTAssertTrue(model.finishDrawing(page([stroke(100, 200), stroke(300, 400)])), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertFalse(model.tiles.contains(tab(a)))
        XCTAssertNil(DrawingCheckpoint.read(in: folder, slot: model.slot), "no recovery copy to bring the box back at launch")
        XCTAssertNotNil(a.removedAt)
        try model.actions.remove(a, restore: true)
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 400, 340, 410, 8]])
    }

    func testAnUntouchedLeafRemovedWhileOpenClosesWithItsTab() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)]), b = try bibleLeaf(2, [stroke(50, 60)])
        model.openLeaf(a)
        try canvas()
        try model.actions.remove(a)

        model.openLeaf(b)
        XCTAssertEqual(model.drawing?.leafUID, b.uid, model.problem ?? "")
        XCTAssertFalse(model.tiles.contains(tab(a)), "no tab left on a leaf that is gone")
        XCTAssertNil(model.boxTabs.parked[tab(a)])
    }

    /// A save at a pause in the writing (the box's own, `close: false`) never closes the box under the Pencil, though
    /// its leaf was removed on another device: the writing is kept, and the box goes when it parks or finishes.
    func testAPauseInTheWritingOnALeafRemovedElsewhereKeepsTheBoxOpen() throws {
        let a = try bibleLeaf(1, [stroke(100, 200)])
        model.openLeaf(a)
        try canvas([stroke(300, 400)])
        try model.actions.remove(a)
        let id = try XCTUnwrap(model.drawing?.id)

        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200), stroke(300, 400)]), close: false, for: id), model.problem ?? "")
        XCTAssertEqual(model.drawing?.id, id, "the box stays open under the Pencil")
        XCTAssertTrue(model.tiles.contains(tab(a)))
        XCTAssertTrue(model.keepLeafDrawing(page([stroke(100, 200), stroke(300, 400)]), close: false, for: id), model.problem ?? "")
        XCTAssertEqual(model.drawing?.id, id, "a second pause with nothing new keeps it open too")

        XCTAssertTrue(model.finishDrawing(page([stroke(100, 200), stroke(300, 400), stroke(500, 600)])), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertFalse(model.tiles.contains(tab(a)))
        try model.actions.remove(a, restore: true)
        XCTAssertEqual(ink(a, "p1"), [[100, 200, 140, 210, 8], [300, 400, 340, 410, 8], [500, 600, 540, 610, 8]])
    }
}
