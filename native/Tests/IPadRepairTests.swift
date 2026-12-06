import SwiftData
import XCTest

/// The iPad's slowness and its tabs that moved by themselves (lane ipad-repair, 2026-11-02). Each
/// failed on main first.
@MainActor final class IPadRepairTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-ipad-repair-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }

    // MARK: Work nobody wants any more stops

    /// A worker's caller cancelled (`.task(id:)` when its id changes) cancels the worker: every
    /// revision started another whole read of the study's handwriting on top of the last.
    func testCancellingTheCallerCancelsTheWorker() async {
        let started = expectation(description: "the worker started")
        let saw = LockedFlag()
        let caller = Task {
            await LatestSearch.onWorker {
                started.fulfill()
                let end = Date.now.addingTimeInterval(5)
                while Date.now < end {
                    if Task.isCancelled { saw.set(); return }
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
        }
        await fulfillment(of: [started], timeout: 5)
        caller.cancel()
        await caller.value
        XCTAssertTrue(saw.value, "the worker ran on for five seconds after its caller was cancelled")
    }

    // MARK: The tiles

    /// His iPad's window: Today and the Bible, Every work over the Word.
    func hisTiles() -> Tiles {
        let reading = Tiles.Tile(tabs: [Tiles.Tab.today, Tiles.Tab.bible], front: Tiles.Tab.today)
        let every = Tiles.Tile(tabs: ["page:column/every-work"])
        let word = Tiles.Tile(tabs: [TabPage.word.id])
        return Tiles(root: .split(.columns, [.leaf(reading), .split(.rows, [.leaf(every), .leaf(word)], [0.7, 0.3])], [0.38, 0.62]),
                     active: reading.id)
    }

    /// Tapping a tab never folds the tiles: with the Bible behind Today the first tile needed 280,
    /// with it in front 440, so tapping the Bible took the other tiles away and Today brought them
    /// back.
    func testTappingATabNeverFoldsTheOtherTiles() {
        var tiles = hisTiles()
        let room = CGSize(width: 1000, height: 1000)  // 380 for the first tile
        let withToday = tiles.shown(in: room).tiles.count
        tiles.select(Tiles.Tab.bible)
        XCTAssertEqual(tiles.shown(in: room).tiles.count, withToday, "the tiles shown changed with the tab in front")
    }

    /// What's drawn and the lines between it agree after a fold whose tile holds the Bible.
    func testTheLinesFollowTheFold() {
        let tiles = hisTiles()
        for width in stride(from: 500.0, through: 1400.0, by: 50.0) {
            let room = CGSize(width: width, height: 1000)
            let shown = tiles.shown(in: room).tiles.count
            XCTAssertEqual(tiles.shownLines(in: room).count, shown - 1, "at \(width)")
        }
    }

    /// A turn there and back (or the drawing box opening and closing) leaves the tiles exactly as he
    /// had them: where they stood, their sizes, what was in front.
    func testATurnAndBackPutsTheTilesBackExactly() throws {
        model.openBesideTab("calvin")
        model.openWordTab()
        let calvin = TabPage.column("calvin").id
        let reading = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible))
        // His own sizes: a thin reading tile, a tall commentary.
        let column = try XCTUnwrap(model.tiles.tile(holding: calvin))
        let word = try XCTUnwrap(model.tiles.tile(holding: TabPage.word.id))
        model.tiles = Tiles(root: .split(.columns, [.leaf(reading), .split(.rows, [.leaf(column), .leaf(word)], [0.7, 0.3])], [0.6, 0.4]), active: reading.id)
        func places() -> [String: CGRect] {
            let frames = model.tiles.frames(in: CGSize(width: 1000, height: 1000))
            return Dictionary(uniqueKeysWithValues: model.tiles.allTabs.compactMap { tab in
                model.tiles.tile(holding: tab).flatMap { t in frames[t.id].map { (tab, $0) } }
            })
        }
        let start = places()
        model.columnFollowsTurn(upright: true)
        XCTAssertNotEqual(places(), start, "upright, the commentary goes below the Bible")
        model.columnFollowsTurn(upright: false)
        XCTAssertEqual(places(), start, "back as he had it")
    }

    /// A tab he moved while it was turned is his: turning back doesn't undo that.
    func testATabMovedWhileTurnedIsKept() throws {
        model.openBesideTab("calvin")
        model.columnFollowsTurn(upright: true)
        let calvin = TabPage.column("calvin").id
        model.moveTab(calvin, to: try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id))
        model.columnFollowsTurn(upright: false)
        XCTAssertEqual(model.tiles.tile(holding: calvin)?.id, model.tiles.tile(holding: Tiles.Tab.bible)?.id)
    }

    /// Hide Other Tiles while turned doesn't leave every tab hidden after the turn back.
    func testATurnBackForgetsHideOtherTiles() throws {
        model.openBesideTab("calvin")
        model.columnFollowsTurn(upright: true)
        model.toggleHideOtherTiles()
        model.columnFollowsTurn(upright: false)
        XCTAssertFalse(model.tiles.hides(Tiles.Tab.bible))
        XCTAssertFalse(model.tiles.hides(TabPage.column("calvin").id))
    }

    // MARK: The turn back keeps his landscape tiles (lane turn-keeps-tiles, 2026-11-16)

    static let landscape = CGSize(width: 1046, height: 960)
    static let portrait = CGSize(width: 1024, height: 1290)

    /// Where each tab stands, and each tile's size, as the tiles would be drawn.
    func places() -> [String: CGRect] {
        let frames = model.tiles.frames(in: CGSize(width: 1000, height: 1000))
        return Dictionary(uniqueKeysWithValues: model.tiles.allTabs.compactMap { tab in
            model.tiles.tile(holding: tab).flatMap { t in frames[t.id].map { (tab, $0) } }
        })
    }

    /// A turn as TilesView makes one: the room first, then the turn.
    func turn(upright: Bool) {
        model.tilesRoom = upright ? Self.portrait : Self.landscape
        model.columnFollowsTurn(upright: upright)
    }

    /// His landscape tiles: the Bible over the commentary at the left, a book large at the right
    /// ("upright tab, bottom-left tab and one large right tab"). Upright and back, they stand as
    /// they did: the turn back moved the commentary to the Bible's right and evened every size.
    func testACommentaryHePutBelowTheBibleStaysThroughATurn() throws {
        model.openBesideTab("calvin")
        let calvin = TabPage.column("calvin").id
        let reading = Tiles.Tile(tabs: [Tiles.Tab.bible], front: Tiles.Tab.bible)
        let column = Tiles.Tile(tabs: [calvin], front: calvin)
        let right = Tiles.Tile(tabs: [Tiles.Tab.today], front: Tiles.Tab.today)
        model.tiles = Tiles(root: .split(.columns, [.split(.rows, [.leaf(reading), .leaf(column)], [0.62, 0.38]), .leaf(right)], [0.43, 0.57]),
                            active: reading.id)
        model.tilesRoom = Self.landscape
        let start = places()
        turn(upright: true)
        turn(upright: false)
        XCTAssertEqual(places(), start, "back in landscape as he had it")
        turn(upright: true)
        turn(upright: false)
        XCTAssertEqual(places(), start, "and again")
    }

    /// A tab opened, or moved between tiles, while upright doesn't cost him his landscape sizes: the
    /// tiles go back where they stood, the tab where he put it.
    func testATabOpenedUprightStillTurnsBackExactly() throws {
        model.openBesideTab("calvin")
        model.openWordTab()
        let calvin = TabPage.column("calvin").id
        // Each in a tile of its own, whatever tabs the model opened with.
        let reading = Tiles.Tile(tabs: [Tiles.Tab.bible], front: Tiles.Tab.bible)
        let column = Tiles.Tile(tabs: [calvin], front: calvin)
        let word = Tiles.Tile(tabs: [TabPage.word.id], front: TabPage.word.id)
        model.tiles = Tiles(root: .split(.columns, [.leaf(reading), .split(.rows, [.leaf(column), .leaf(word)], [0.7, 0.3])], [0.6, 0.4]), active: reading.id)
        model.tilesRoom = Self.landscape
        let start = places()
        turn(upright: true)
        XCTAssertNotEqual(places(), start, "upright, the commentary goes below the Bible")
        let bible = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        model.tiles.open(Tiles.Tab.today, in: bible)
        turn(upright: false)
        XCTAssertEqual(places().filter { $0.key != Tiles.Tab.today }, start, "every tile back where it stood, at its size")
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.today)?.id, model.tiles.tile(holding: Tiles.Tab.bible)?.id,
                       "Today stays in the Bible's tile, where he opened it")
    }

    /// iPadOS closed the app while it was upright: opened again in landscape, the tiles go back.
    func testTheTurnBackSurvivesTheAppClosingUpright() throws {
        model.openBesideTab("calvin")
        model.tilesRoom = Self.landscape
        let start = places()
        turn(upright: true)
        let kept = try XCTUnwrap(model.tilesBeforeTurn, "the turn moved the commentary")
        // A new launch: the moved tiles and what they were before, as saveTabs left them.
        let moved = model.tiles
        model.tilesRoom = .zero
        model.tilesBeforeTurn = nil
        model.placingTiles = true
        model.tiles = moved
        model.placingTiles = false
        model.tilesBeforeTurn = kept
        model.tilesGotRoom(Self.landscape)
        XCTAssertEqual(places(), start)
        XCTAssertNil(model.tilesBeforeTurn)
    }

    /// A scroll tab behind another isn't writing: the index and the decorations go on.
    func testOnlyAScrollInFrontCountsAsWriting() throws {
        let sermon = try model.actions.startSermon()
        model.openSermonScroll(sermon)
        XCTAssertTrue(model.sermonScrollInFront)
        model.tiles.select(Tiles.Tab.bible)
        XCTAssertFalse(model.sermonScrollInFront)
    }

    /// The Sermon tap doesn't go back to last week's sermon: a new one, in its own box.
    func testSermonNowLeavesAnOldSermon() throws {
        let old = try model.actions.startSermon(title: "Old", heldOn: "2020-01-05")
        model.openSermon(old.uid)
        XCTAssertEqual(model.currentSermon?.uid, old.uid)
        model.sermonButton()
        let box = try XCTUnwrap(model.drawing?.sermonUID, "the tap opens a box")
        XCTAssertNotEqual(box, old.uid)
        XCTAssertEqual(model.actions.sermon(box)?.heldOn, model.today)
    }

    /// A tile added before the window has its size (a note recovered after a kill) still fits once
    /// it does: it halved his first tile, every other tile folded away, and that was saved.
    func testATileAddedBeforeTheWindowHasItsSizeFitsWhenItDoes() {
        model.tiles = hisTiles()
        model.tilesRoom = .zero
        model.revealStudyColumn()
        model.tilesGotRoom(CGSize(width: 1136, height: 1000))
        XCTAssertEqual(model.tiles.shown(in: CGSize(width: 1136, height: 1000)).tiles.count, model.tiles.tiles.count,
                       "every tile still shows")
    }

    // MARK: The move index

    /// A save of something the writing index doesn't read keeps it: every save rebuilt it on the main
    /// thread, stroke by stroke through JSON, while prayers and questions asked for it.
    func testASaveOfSomethingElseKeepsTheMoveIndex() throws {
        let cache = LeafMigrationCache.of(container.mainContext)
        _ = cache.index(model.actions)
        XCTAssertNotNil(cache.coverage)
        let bookmark = Bookmark(book: "Example", chapter: 1)
        container.mainContext.insert(bookmark)
        try container.mainContext.save()
        RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        XCTAssertNotNil(cache.coverage, "a bookmark threw the writing index away")
    }

    /// Writing that arrives from another device (a store change no local save names) throws it away.
    func testWritingFromElsewhereThrowsTheMoveIndexAway() throws {
        let cache = LeafMigrationCache.of(container.mainContext)
        _ = cache.index(model.actions)
        let elsewhere = ModelContext(container)
        elsewhere.insert(NoteRevision(noteUID: "another-device", parentUID: nil, body: "words"))
        try elsewhere.save()
        NotificationCenter.default.post(name: .NSPersistentStoreRemoteChange, object: nil)
        RunLoop.main.run(until: .now.addingTimeInterval(0.1))
        _ = LeafMigrationCache.of(container.mainContext)  // an arrival is counted at the next read (never by the clock alone)
        XCTAssertNil(cache.coverage)
    }

    /// A note restored on another device adds no writing row, and what a leaf shows follows it.
    func testANoteRestoredElsewhereThrowsTheMoveIndexAway() throws {
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let note = Note(anchor: anchor); note.deletedAt = .now
        container.mainContext.insert(note)
        try container.mainContext.save()
        let cache = LeafMigrationCache.of(container.mainContext)
        _ = cache.index(model.actions)
        let uid = note.uid
        let elsewhere = ModelContext(container)
        try XCTUnwrap(elsewhere.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.uid == uid })).first).deletedAt = nil
        try elsewhere.save()
        NotificationCenter.default.post(name: .NSPersistentStoreRemoteChange, object: nil)
        RunLoop.main.run(until: .now.addingTimeInterval(0.1))
        _ = LeafMigrationCache.of(container.mainContext)  // an arrival is counted at the next read (never by the clock alone)
        XCTAssertNil(cache.coverage)
    }

    /// A save of writing still throws it away (it must never go stale).
    func testASaveOfWritingThrowsTheMoveIndexAway() throws {
        let cache = LeafMigrationCache.of(container.mainContext)
        _ = cache.index(model.actions)
        let note = Note(anchor: try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1))
        container.mainContext.insert(note)
        try container.mainContext.save()
        RunLoop.main.run(until: .now.addingTimeInterval(0.05))
        XCTAssertNil(cache.coverage)
    }
}

/// A flag a worker sets and a test reads.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
}
