import SwiftData
import XCTest

/// A verse's cross references in the commentary tab (lane Cross refs in the column; Views/
/// ColumnCrossRefs.swift): the selection's Cross refs opens the band in the commentary tab (opening
/// that tab when it's closed, bringing it forward when it's behind), on the verses the tab follows;
/// the tabs that have the band. Each failed on the old code, where Cross refs went to Notes › Cross
/// refs and opened no column tab.
@MainActor
final class ColumnCrossRefsTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    static let keys = BesideTabsTests.keys + [AppModel.crossRefsOpenKey, "nativeCommentary"]
    var saved: [String: Any] = [:]

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "wol-xrefs-column-\(UUID().uuidString)")
        for key in Self.keys {
            if let v = UserDefaults.standard.object(forKey: key) { saved[key] = v }
            if let v = AppModel.viewDefaults.object(forKey: key) { saved["view." + key] = v }
        }
        for key in LibraryTabTests.keys { UserDefaults.standard.removeObject(forKey: key) }
        AppModel.viewDefaults.set(false, forKey: AppModel.crossRefsOpenKey)
    }

    override func tearDown() async throws {
        for key in Self.keys {
            if let v = saved[key] { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            if let v = saved["view." + key] { AppModel.viewDefaults.set(v, forKey: key) } else { AppModel.viewDefaults.removeObject(forKey: key) }
        }
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.besideOpen = false
        return model
    }

    /// No commentary tab open: Cross refs opens the usual one (as ⌥⌘C does), with the band open on
    /// the selection, and the Bible keeps the keys. Nothing goes to Notes › Cross refs.
    func testCrossRefsOpensTheCommentaryTabWithTheBandOpen() throws {
        let model = makeModel()
        XCTAssertTrue(AppModel.crossRefsInColumn, "the Mac")
        XCTAssertFalse(model.besideOpen)
        let active = model.tiles.activeFront
        model.selection = .init(start: 2, end: 2)
        model.showCrossReferences()
        XCTAssertTrue(model.besideOpen, "the commentary tab opened")
        XCTAssertTrue(model.tiles.contains(TabPage.column(AppModel.usualCommentary).id))
        XCTAssertTrue(model.tiles.fronts.contains(TabPage.column(AppModel.usualCommentary).id), "in front of its tile")
        XCTAssertTrue(AppModel.viewDefaults.bool(forKey: AppModel.crossRefsOpenKey), "the band open, and kept so")
        XCTAssertEqual(model.tiles.activeFront, active, "the Bible keeps the keys")
        XCTAssertNotEqual(model.notesJump, "study-crossrefs", "not Notes › Cross refs")
        XCTAssertEqual(model.crossRefsPlace(linked: true), VersePlace(book: "Example", chapter: 1, start: 2, end: 2))
    }

    /// A commentary tab open behind another tab in its tile comes forward; none is opened beside it.
    func testCrossRefsBringsAnOpenCommentaryTabForward() throws {
        let model = makeModel()
        model.besideColumns = ["calvin"]
        let page = TabPage.column("calvin").id
        let tile = try XCTUnwrap(model.tiles.tile(holding: page)?.id)
        model.openColumnTab(VerseByVerse.columnID, in: tile)
        model.tiles.select(TabPage.column(VerseByVerse.columnID).id)
        XCTAssertFalse(model.tiles.fronts.contains(page))
        let open = model.columnTabIDs
        model.selection = .init(start: 3, end: 4)
        model.showCrossReferences()
        XCTAssertTrue(model.tiles.fronts.contains(page), "the commentary in front, its band showing")
        XCTAssertEqual(model.columnTabIDs, open, "nothing more opened")
    }

    /// With a tile beside the Bible (Notes, at its right), the commentary opens there, in front, so a
    /// third tile never folds the window's tiles; the Bible keeps the keys. Failed before this rule:
    /// the commentary took a tile of its own (the Mac's 1440-point window folded to one).
    func testCrossRefsOpensTheCommentaryInTheTileBesideTheBible() throws {
        let model = makeModel()
        let left = Tiles.Tile(tabs: [Tiles.Tab.bible]), right = Tiles.Tile(tabs: [Tiles.Tab.study])
        model.tiles = Tiles(root: .split(.columns, [.leaf(left), .leaf(right)], [0.64, 0.36]), active: left.id)
        model.tilesRoom = CGSize(width: 1240, height: 900)
        model.selection = .init(start: 2, end: 2)
        model.showCrossReferences()
        let page = TabPage.column(AppModel.usualCommentary).id
        XCTAssertEqual(model.tiles.tile(holding: page)?.id, right.id, "in the tile beside the Bible")
        XCTAssertEqual(model.tiles.tile(holding: page)?.front, page, "in front there")
        XCTAssertEqual(model.tiles.tiles.count, 2, "no third tile")
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.study), "Notes stays, behind it")
        XCTAssertEqual(model.tiles.active, left.id, "the Bible keeps the keys")
        XCTAssertTrue(model.besideOpen)
    }

    /// The verses the band is on: those selected; else, linked, the verse being read; else none.
    func testTheBandFollowsTheSelectionElseTheVerseBeingRead() {
        let model = makeModel()
        model.selection = .init(start: 4, end: 2)
        XCTAssertEqual(model.crossRefsPlace(linked: false), VersePlace(book: "Example", chapter: 1, start: 2, end: 4), "every verse selected")
        model.selection = nil
        model.readingVerse = 3
        XCTAssertEqual(model.crossRefsPlace(linked: true), VersePlace(book: "Example", chapter: 1, start: 3, end: 3))
        XCTAssertNil(model.crossRefsPlace(linked: false), "an unlinked tab with nothing selected: no band")
    }

    /// The band is in a commentary's tab and Every work's; not in his handwriting, an outline, a book
    /// or Your works verse by verse.
    func testWhichTabsHaveTheBand() {
        XCTAssertTrue(AppModel.hasCrossRefsBand("matthew-henry"))
        XCTAssertTrue(AppModel.hasCrossRefsBand(EveryWork.columnID))
        XCTAssertFalse(AppModel.hasCrossRefsBand(VerseByVerse.columnID))
        XCTAssertFalse(AppModel.hasCrossRefsBand("handwriting:n1#0"))
        XCTAssertTrue(AppModel.crossRefsInColumn, "the Mac has the band (never the iPhone's column below the text)")
    }
}
