import SwiftData
import XCTest

/// W1-11: Search's one return entry, and the reader's chapter behind it. All state is the window's.
@MainActor
final class ResearchReturnTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        for chapter in 1...3 {
            let source = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: \(chapter)")
                .replacingOccurrences(of: "Example 1", with: "Example \(chapter)")
            try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        }
        defaults = UserDefaults(suiteName: "wol-research-return-\(UUID().uuidString)")
    }

    func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        model.tiles = Tiles(tabs: [Tiles.Tab.bible])
        return model
    }

    func search(_ model: AppModel, query: String = "grace") {
        model.keptSearch = .init(query: query, place: "nt")
        model.openPage(.search)
    }

    func testAVerseFromSearchKeepsTheSearchAndChapterLeft() throws {
        let model = makeModel()
        model.selection = .init(start: 2, end: 2)
        model.readerScrolled(to: .init(verse: 2, offset: 3))
        search(model)
        let tile = try XCTUnwrap(model.tiles.tile(holding: TabPage.search.id)?.id)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        let back = try XCTUnwrap(model.backStack.last)
        XCTAssertEqual(back.search?.tab, TabPage.search.id)
        XCTAssertEqual(back.search?.tile, tile)
        XCTAssertEqual(back.search?.state, .init(query: "grace", place: "nt"))
        XCTAssertEqual(back.location.chapter, 1)
        XCTAssertEqual(back.selection?.start, 2)
        XCTAssertEqual(back.spot, .init(verse: 2, offset: 3))
        XCTAssertEqual(back.label, "Search")
        XCTAssertEqual(back.historyLabel, "Search: “grace”")
        model.goBack()
        XCTAssertTrue(model.pageShows(.search))
        XCTAssertEqual(model.location.chapter, 2, "Back to Search leaves the Bible at the hit")
        XCTAssertEqual(model.selection?.start, 1)
        XCTAssertTrue(model.forwardStack.isEmpty, "bringing Search forward makes no Forward entry")
    }

    func testSearchClosedFallsBackToTheChapter() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        model.tiles.close(TabPage.search.id)
        XCTAssertEqual(model.backStack.last?.label, "Example 1")
        model.goBack()
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertFalse(model.tiles.contains(TabPage.search.id), "Back never recreates a closed tab")
        XCTAssertTrue(model.backStack.isEmpty, "the fallback uses the chapter entry too")
        XCTAssertEqual(model.forwardStack.last?.location.chapter, 2)
    }

    func testSearchInAnotherTileLeavesBackTheReaders() {
        let model = makeModel()
        model.keptSearch = .init(query: "grace")
        model.tilesRoom = CGSize(width: 1200, height: 800)
        let bible = model.tiles.readingTile
        model.tiles.openInNewTile(TabPage.search.id, beside: bible, edge: .right)
        XCTAssertEqual(model.tiles.shown(in: model.tilesRoom).tiles.count, 2)
        let tiles = model.tiles
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        XCTAssertNil(model.backStack.last?.search)
        XCTAssertEqual(model.backStack.count, 1)
        XCTAssertEqual(model.tiles.root, tiles.root, "opening the verse must not rearrange either tile")
        XCTAssertEqual(model.tiles.alone, tiles.alone)
        XCTAssertTrue(model.pageShows(.search))
        // Selecting verses activates the Bible (decision 118), without changing the layout.
        XCTAssertEqual(model.tiles.active, bible)
        XCTAssertEqual(model.tiles.lastReading, bible)
        model.goBack()
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertEqual(model.tiles.root, tiles.root, "Back stays the reader's, with Search still beside it")
        XCTAssertEqual(model.tiles.alone, tiles.alone)
    }

    func testAClosedSearchReopenedSinceDoesNotReviveItsReturnEntry() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        model.tiles.close(TabPage.search.id)
        model.openPage(.search)
        model.showBible()
        model.goBack()
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertFalse(model.pageShows(.search))
    }

    func testSearchBesideAHiddenBibleAlsoLeavesBackTheReaders() {
        let model = makeModel()
        model.openPage(.clippings)
        model.tiles.openInNewTile(TabPage.search.id, beside: model.tiles.readingTile, edge: .right)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        XCTAssertNil(model.backStack.last?.search)
        XCTAssertTrue(model.pageShows(.search))
    }

    func testAHitFromAReopenedSearchKeepsTheChapterBeforeThatSearch() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        model.tiles.close(TabPage.search.id)
        search(model, query: "phrase")
        model.show(.init(book: "Example", chapter: 3, verse: 1), from: .search)
        model.goBack()
        model.showBible()
        model.goBack()
        XCTAssertEqual(model.location.chapter, 2)
    }

    func testSearchInTilesFoldedIntoOneStripReturnsToItsResults() {
        for compact in [false, true] {
            let model = makeModel()
            model.keptSearch = .init(query: "grace")
            model.tiles.openInNewTile(TabPage.search.id, beside: model.tiles.readingTile, edge: .right)
            model.tilesRoom = CGSize(width: 500, height: 800)
            model.tilesSingle = compact
            XCTAssertFalse(model.tiles.shown(in: model.tilesRoom, single: compact).fronts.contains(where: Tiles.Tab.isBible))
            model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
            XCTAssertEqual(model.backStack.last?.label, "Search")
            XCTAssertTrue(model.tiles.shown(in: model.tilesRoom, single: compact).fronts.contains(where: Tiles.Tab.isBible))
            model.goBack()
            XCTAssertTrue(model.tiles.shown(in: model.tilesRoom, single: compact).fronts.contains(TabPage.search.id))
            XCTAssertEqual(model.location.chapter, 2)
        }
    }

    func testSeveralHitsReplaceOneEntryThenBackReturnsToTheChapterBeforeSearch() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        model.openPage(.search)
        model.keptSearch = .init(query: "phrase", place: "Example")
        model.show(.init(book: "Example", chapter: 3, verse: 2), from: .search)
        XCTAssertEqual(model.backStack.count, 2)
        XCTAssertEqual(model.backStack.last?.historyLabel, "Search: “phrase”")
        model.goBack()
        XCTAssertTrue(model.pageShows(.search))
        XCTAssertEqual(model.location.chapter, 3)
        model.showBible()
        model.goBack()
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertTrue(model.backStack.isEmpty)
    }

    func testBackBringsTheSearchTabForwardAsItIsNow() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        model.keptSearch = .init(query: "new words", place: "ot")
        model.originalScope = .init(query: "H2617")
        model.goBack()
        XCTAssertTrue(model.pageShows(.search))
        XCTAssertEqual(model.keptSearch.query, "new words")
        XCTAssertEqual(model.originalScope?.query, "H2617", "the saved entry never rewinds an open tab")
    }

    func testThePhonesKeptBibleAndOriginalSearchReopenWithoutMovingTheBible() throws {
        for state in [AppModel.SearchState(query: "grace", place: "nt"),
                      .init(query: "H2617", original: .init(book: "Psalms", strong: "H2617"))] {
            let model = makeModel()
            model.keptSearch = state
            let back = try XCTUnwrap(model.searchReturn(onPhone: true))
            XCTAssertNil(back.tab)
            model.show(.init(book: "Example", chapter: 2, verse: 1))
            model.backStack.append(.init(location: .init(book: "Example", chapter: 1), selection: nil, search: back))
            model.keptSearch = .init(query: "later search")
            model.goBack()
            XCTAssertEqual(model.keptSearch, state)
            XCTAssertEqual(model.searchSheet, state.original == nil)
            XCTAssertEqual(model.originalSearchSheet?.query, state.original == nil ? nil : state.query)
            XCTAssertEqual(model.originalSearchSheet?.filter, state.original)
            XCTAssertEqual(model.location.chapter, 2)
            XCTAssertTrue(model.forwardStack.isEmpty)
            model.goBack()
            XCTAssertEqual(model.location.chapter, 1)
        }
    }

    func testShowWithoutAnOriginRecordsNoSearchEntry() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1))
        XCTAssertEqual(model.backStack.count, 1)
        XCTAssertNil(model.backStack.last?.search)
        XCTAssertEqual(model.backStack.last?.label, "Example 1")
        XCTAssertEqual(model.backStack.last?.historyLabel, "Example 1")
    }

    func testASearchHitInTheSameChapterStillReturnsToSearch() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 1, verse: 2), from: .search)
        XCTAssertEqual(model.backStack.last?.label, "Search")
        model.goBack()
        XCTAssertTrue(model.pageShows(.search))
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertEqual(model.selection?.start, 2)
    }

    func testJumpingPastSearchInBacksListNeverPutsSearchOnForward() {
        let model = makeModel()
        search(model)
        model.show(.init(book: "Example", chapter: 2, verse: 1), from: .search)
        model.show(.init(book: "Example", chapter: 3, verse: 1))
        model.goBack(steps: 3)
        XCTAssertEqual(model.location.chapter, 1)
        XCTAssertFalse(model.forwardStack.contains { $0.search != nil })
    }
}
