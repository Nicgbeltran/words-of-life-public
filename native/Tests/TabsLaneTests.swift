import SQLite3
import SwiftData
import XCTest

/// Lane TABS (docs/lanes/tabs.md): the iPhone keeps its tab when a page closes, a closed tile's room
/// goes to the Bible, a casual look-up reuses the look-up tab, a tab dropped along the window's side
/// makes a tile along it, and a passage tab reads on (its chapters, its own Bible) in a tile of its
/// own. Against LibraryTabTests' made-up reference files and a made-up second chapter.
@MainActor
final class TabsLaneTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    var saved: [String: Any] = [:]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-tabslane-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-tabslane-\(UUID().uuidString)")
        for key in LibraryTabTests.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for key in LibraryTabTests.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try? FileManager.default.removeItem(at: folder)
    }

    func makeModel() throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        // A second made-up chapter, for a passage tab to turn to.
        let second = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: 2").replacingOccurrences(of: "Example 1", with: "Example 2")
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(second.utf8))))
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: empty), openLibrary: OpenLibrary(folder: folder),
                             sermons: Sermons(folder: empty), classicBooks: Books(folder: folder))
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: empty),
                                           traditions: LibraryTabTests.traditions)
        return model
    }

    let treatise = Reading.BookID(kind: .classic, id: "made-up")

    // MARK: W1-83 The iPhone keeps its tab

    func testClosingABookOnTheIPhoneKeepsTheBibleTab() throws {
        let model = try makeModel()
        // The iPhone's one tile: the Bible, the book (in front), then Today.
        model.openBook(treatise)
        model.tiles = Tiles(tabs: [Tiles.Tab.bible, treatise.resource, Tiles.Tab.today], front: treatise.resource)
        XCTAssertEqual(model.phoneTab, .bible)
        model.close(.book(treatise), onPhone: true)
        XCTAssertEqual(model.phoneTab, .bible, "the tab after the book (Today) doesn't take the phone to Today")
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.bible)
    }

    func testLeavingPrayerOnTheIPhoneGoesBackToBrowse() throws {
        let model = try makeModel()
        model.tiles = Tiles(tabs: [Tiles.Tab.today, Tiles.Tab.bible])
        model.phoneTab = .browse
        model.showPrayer()
        XCTAssertEqual(model.phoneTab, .browse)
        model.leaveBrowsePage(Tiles.Tab.prayer, onPhone: true)
        XCTAssertEqual(model.phoneTab, .browse, "its ‹ is back to Browse, not Today")
        model.showMemory()
        model.leaveBrowsePage(Tiles.Tab.memory, onPhone: true)
        XCTAssertEqual(model.phoneTab, .browse, "nor the Bible")
    }

    // MARK: W1-84 A closed tile's room goes to the Bible

    func testAClosedTilesRoomGoesToTheBiblesTile() {
        let bible = Tiles.Tile(tabs: [Tiles.Tab.bible]), study = Tiles.Tile(tabs: [Tiles.Tab.study]), book = Tiles.Tile(tabs: ["book:made-up"])
        var t = Tiles(root: .split(.columns, [.leaf(bible), .leaf(study), .leaf(book)], [0.5, 0.25, 0.25]), active: bible.id)
        t.close("book:made-up")
        XCTAssertEqual(t.root.shares ?? [], [0.75, 0.25], "the Bible's tile takes the room; Notes keeps its own")
        // No Bible in the split: shared out as before.
        let a = Tiles.Tile(tabs: ["book:made-up"]), b = Tiles.Tile(tabs: [Tiles.Tab.study]), c = Tiles.Tile(tabs: [Tiles.Tab.library])
        var u = Tiles(root: .split(.columns, [.leaf(a), .leaf(b), .leaf(c)], [0.5, 0.25, 0.25]), active: a.id)
        u.close(Tiles.Tab.library)
        XCTAssertEqual(u.root.shares?.map { ($0 * 1000).rounded() / 1000 } ?? [], [0.667, 0.333])
        // A layout read back keeps its shares (only closing gives room).
        let kept = Tiles(root: .split(.columns, [.leaf(bible), .leaf(study)], [0.6, 0.4]), active: bible.id)
        let data = try? JSONEncoder().encode(kept)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(Tiles.self, from: $0) }?.root.shares, [0.6, 0.4])
    }

    // MARK: W1-25 A look-up reuses the look-up tab

    func testALookUpReusesTheLookUpTabAndBackReturns() throws {
        let model = try makeModel()
        let peter = TabPage.reference(.init(kind: .person, id: "peter", name: "Peter"))
        let paul = TabPage.reference(.init(kind: .person, id: "paul", name: "Paul"))
        let rome = TabPage.reference(.init(kind: .place, id: "rome", name: "Rome"))
        model.openPage(peter)
        let count = model.tiles.allTabs.count
        model.openPage(paul)
        XCTAssertEqual(model.tiles.allTabs.count, count, "Paul took Peter's tab, not a new one")
        XCTAssertTrue(model.tiles.contains(paul.id))
        XCTAssertFalse(model.tiles.contains(peter.id))
        XCTAssertEqual(model.lookUpBack[paul.id], [peter.id])
        model.lookUpGoBack(paul.id)
        XCTAssertTrue(model.tiles.contains(peter.id), "Back: Peter again, in its place")
        XCTAssertEqual(model.tiles.allTabs.count, count)
        // Open in New Tab keeps both; a kept tab is never reused.
        model.openPage(paul, newTab: true)
        XCTAssertEqual(model.tiles.allTabs.count, count + 1)
        model.keepLookUp(paul.id)
        model.keepLookUp(peter.id)
        model.openPage(rome)
        XCTAssertEqual(model.tiles.allTabs.count, count + 2, "both kept: Rome has a tab of its own")
        // Back to a look-up open in a tab of its own since: that tab comes forward.
        let job = TabPage.reference(.init(kind: .person, id: "job", name: "Job"))
        model.openPage(job)
        XCTAssertEqual(model.lookUpBack[job.id]?.last, rome.id, "Job took Rome's tab, the look-up in front")
        model.openPage(rome, newTab: true)
        model.lookUpGoBack(job.id)
        XCTAssertTrue(model.tiles.contains(job.id), "Job's tab keeps Job")
        XCTAssertEqual(model.tiles.activeFront, rome.id, "Rome's own tab came forward")
        // Closing a tab drops its Back.
        model.lookUpBack[rome.id] = [peter.id]
        model.close(.page(rome))
        XCTAssertNil(model.lookUpBack[rome.id])
        // Pages he keeps are never look-ups.
        XCTAssertFalse(TabPage.library(.study("x")).isLookUp)
        XCTAssertFalse(TabPage.clippings.isLookUp)
        XCTAssertFalse(TabPage.reference(.init(kind: .word, id: "G26", name: "agape")).isLookUp, "the word study's own tabs are as they were")
    }

    // MARK: W1-66 A tile along the window's whole side

    func testATabDroppedAlongTheWindowsSideMakesATileThere() {
        let room = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let top = Tiles.Tile(tabs: [Tiles.Tab.bible, "book:made-up"]), bottom = Tiles.Tile(tabs: [Tiles.Tab.study])
        let t = Tiles(root: .split(.rows, [.leaf(top), .leaf(bottom)]), active: top.id)
        let frames = [top.id: CGRect(x: 0, y: 0, width: 1200, height: 400), bottom.id: CGRect(x: 0, y: 401, width: 1200, height: 399)]
        let at = { (p: CGPoint) in t.drop(at: p, room: room, frames: frames, faces: [:], stripHeight: 34, moving: "book:made-up") }
        XCTAssertEqual(at(CGPoint(x: 5, y: 300)), .window(.left), "both tiles touch the left: a tile the whole height")
        XCTAssertEqual(at(CGPoint(x: 100, y: 300)), .edge(top.id, .left), "inside, a tile's own edge as before")
        XCTAssertEqual(at(CGPoint(x: 600, y: 795)), .edge(bottom.id, .bottom), "one tile along the bottom: its own edge")
        XCTAssertEqual(at(CGPoint(x: 5, y: 10)), .strip(top.id, 0), "never in a strip")
        XCTAssertEqual(t.drop(at: CGPoint(x: 5, y: 300), room: room, frames: frames, faces: [:], stripHeight: 34, moving: "book:made-up",
                              previous: .edge(top.id, .left)), .window(.left), "it beats a place held from before")
        XCTAssertEqual(t.drop(at: CGPoint(x: 5, y: 300), room: room, frames: frames, faces: [:], stripHeight: 34, moving: "book:made-up",
                              edges: false), .strip(top.id, nil), "not in a compact window")
        XCTAssertNil(t.refusal(of: .window(.left), moving: "book:made-up", room: room))
        XCTAssertNotNil(t.refusal(of: .window(.left), moving: "book:made-up", room: CGRect(x: 0, y: 0, width: 600, height: 800)),
                        "the Bible's 440 and a new tile's 280 don't fit in 600")
        XCTAssertEqual(Tiles.label(of: .window(.left)), "New tile on the left, full height")
        var after = t
        let made = after.splitWindow("book:made-up", edge: .left, room: room)
        XCTAssertEqual(after.root.axis, .columns)
        XCTAssertEqual(after.root.children?.first?.tile?.id, made, "the new tile at the left, beside both")
        XCTAssertEqual(after.root.children?.last?.axis, .rows, "the two tiles as they were, stacked")
        XCTAssertNotNil(after.preview(of: .window(.left), frames: frames, stripHeight: 34, room: room, moving: "book:made-up"))
    }

    // MARK: W1-71 A passage tab read on

    /// The window's passage tabs, each with its target.
    // MARK: Lane xref-popup (the author, 2026-11-27)

    /// The selection bar names the book ("It should say Lamentations 5:22, but it doesn't"), and its
    /// leanest row the book's short name.
    func testTheSelectionNamesItsBook() {
        let one = Anchor(book: "Lamentations", chapter: 5, start: 22, end: 22, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        XCTAssertEqual(one.reference, "Lamentations 5:22")
        XCTAssertEqual(one.shortReference, "Lam 5:22")
        let some = Anchor(book: "Song of Solomon", chapter: 2, start: 1, end: 3, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)
        XCTAssertEqual(some.shortReference, "Song 2:1–3")
        var across = one
        across.endChapter = 6; across.endVerse = 2
        XCTAssertEqual(across.shortReference, "Lam 5:22–6:2")
        var book = one
        book.resource = "book:classic:made-up"
        XCTAssertEqual(book.shortReference, book.reference, "a book's place as it is")
    }

    /// The tiles as he had them: the Bible over Every work at the left, his sermon page at the right.
    private func sermonBesideTheBible(_ model: AppModel) throws -> (bible: String, every: String, sermon: String) {
        model.tilesRoom = CGSize(width: 1600, height: 900)
        model.select(.bible)
        let bible = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        let sermonPage = TabPage.sermonScroll("made-up-sermon").id
        let sermon = try XCTUnwrap(model.tiles.openInNewTile(sermonPage, beside: bible, edge: .right))
        let everyPage = TabPage.column("every-work").id
        let every = try XCTUnwrap(model.tiles.openInNewTile(everyPage, beside: bible, edge: .bottom))
        model.tiles.activate(bible)
        return (bible, every, sermon)
    }

    /// Show in a Tab never opens over his sermon page (decision 130's first tap did: the tile at the
    /// Bible's right was the sermon's): in front in Every work's tile, the sermon still in front of
    /// its own, the Bible's tile still the active one.
    func testShowInATabNeverCoversTheSermonBesideTheBible() throws {
        let model = try makeModel()
        let (bible, every, sermon) = try sermonBesideTheBible(model)
        XCTAssertEqual(model.passageTile, sermon, "the old rule's tile: the sermon's")
        let target = PassageLinks.Target(passage: PassageRef(book: "Example", chapter: 1, verse: 2))
        XCTAssertNil(model.passageTabRefusal(target))
        XCTAssertTrue(model.showPassageInTab(target))
        let page = TabPage.passage(target.id).id
        XCTAssertEqual(model.tiles.tile(holding: page)?.id, every, "in Every work's tile")
        XCTAssertEqual(model.tiles.tiles.first { $0.id == every }?.front, page, "in front there")
        XCTAssertEqual(model.tiles.tiles.first { $0.id == sermon }?.front, TabPage.sermonScroll("made-up-sermon").id, "the sermon still in front")
        XCTAssertEqual(model.tiles.active, bible, "the Bible keeps the keys")
        // Again: the same tab comes forward, never a second.
        model.tiles.select(TabPage.column("every-work").id)
        XCTAssertTrue(model.showPassageInTab(target))
        XCTAssertEqual(passages(model).count, 1)
        XCTAssertEqual(model.tiles.tiles.first { $0.id == every }?.front, page)
    }

    /// With only the sermon beside the Bible and no room for a tile of its own: off, saying why, and
    /// nothing moved.
    func testShowInATabWithNoPlaceSaysWhy() throws {
        let model = try makeModel()
        _ = try sermonBesideTheBible(model)
        model.tiles.close(TabPage.column("every-work").id)
        model.tilesSingle = true
        let before = model.tiles
        let target = PassageLinks.Target(passage: PassageRef(book: "Example", chapter: 1, verse: 2))
        XCTAssertNotNil(model.passageTabRefusal(target))
        XCTAssertFalse(model.showPassageInTab(target))
        XCTAssertEqual(model.tiles, before, "nothing moved")
        XCTAssertNotNil(model.problem, "the reason said")
    }

    /// The usual tiles (the Bible and its column beside it): where decision 130 put it, in front in the
    /// column's tile, the Bible's tile still active.
    func testShowInATabGoesBesideTheBibleInTheUsualTiles() throws {
        let model = try makeModel()
        model.tilesRoom = CGSize(width: 1600, height: 900)
        model.select(.bible)
        let bible = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)?.id)
        let column = try XCTUnwrap(model.tiles.openInNewTile(TabPage.column("every-work").id, beside: bible, edge: .right))
        model.tiles.activate(bible)
        let target = PassageLinks.Target(passage: PassageRef(book: "Example", chapter: 1, verse: 2))
        XCTAssertTrue(model.showPassageInTab(target))
        XCTAssertEqual(model.tiles.tile(holding: TabPage.passage(target.id).id)?.id, column)
        XCTAssertEqual(model.tiles.active, bible)
    }

    func passages(_ model: AppModel) -> [(id: String, target: PassageLinks.Target)] {
        model.tiles.allTabs.compactMap { tab in
            if case .passage(let link)? = TabPage(id: tab), let target = PassageLinks.target(of: link) { return (tab, target) }
            return nil
        }
    }

    func testAPassageTabTurnsItsChapterAndKeepsItsOwnBible() throws {
        let model = try makeModel()
        model.tilesRoom = CGSize(width: 1600, height: 900)
        model.select(.bible)
        model.openChapterInNewTile()
        let first = try XCTUnwrap(passages(model).first)
        XCTAssertEqual(first.target.passage.chapter, 1)
        XCTAssertEqual(first.target.version, AppModel.studyBible, "the Bible on the page, as its own")
        XCTAssertNotEqual(model.tiles.tile(holding: first.id)?.id, model.tiles.tile(holding: Tiles.Tab.bible)?.id, "a tile of its own")
        XCTAssertEqual(model.tiles.tiles.filter { $0.tabs.contains(where: Tiles.Tab.isBible) }.count, 1, "the Bibles still share one tile")
        model.turnPassageTab(first.id, by: 1)
        let turned = try XCTUnwrap(passages(model).first)
        XCTAssertEqual(passages(model).count, 1, "the same tab, turned")
        XCTAssertEqual(turned.target.passage.chapter, 2)
        XCTAssertEqual(model.location.chapter, 1, "the Bible stays where it was")
        model.turnPassageTab(turned.id, by: 1)
        XCTAssertEqual(passages(model).first?.id, turned.id, "past the last chapter it stays")
        model.setPassageTabBible(turned.id, "bsb-made-up")
        XCTAssertEqual(passages(model).first?.target.version, "bsb-made-up", "its own Bible, in its link")
        XCTAssertEqual(passages(model).first?.target.passage.chapter, 2)
        XCTAssertEqual(UserDefaults.standard.string(forKey: PreviewBible.key) ?? PreviewBible.study, PreviewBible.study,
                       "the previews' choice untouched")
        // Turned onto a passage already open: that one comes forward, this one goes (the tiles would
        // otherwise drop a tab silently).
        let tile = model.tiles.tile(holding: passages(model)[0].id)?.id
        model.openPassageTab(PassageLinks.Target(passage: PassageRef(book: "Example", chapter: 1), version: "bsb-made-up"), in: tile)
        XCTAssertEqual(passages(model).count, 2)
        let two = try XCTUnwrap(passages(model).first { $0.target.passage.chapter == 2 })
        model.turnPassageTab(two.id, by: -1)
        XCTAssertEqual(passages(model).count, 1, "two tabs never hold one passage")
        XCTAssertEqual(passages(model).first?.target.passage.chapter, 1)
    }
}
