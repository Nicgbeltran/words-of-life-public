import SQLite3
import SwiftData
import XCTest

/// The window's tiles on the app model (decision 118, App/TilesModel.swift): Today, Prayer and
/// Memory as tabs; Notes revealed by every way that asked for the column; a book beside the Bible a
/// tile of its own; the Bible closed and back; a half-typed note and a pending draft untouched by
/// closing Notes or applying a layout (no revision written, no draft accepted); a layout's tiles
/// applied and kept; each window slot's tiles kept apart; the closed layouts compared without
/// sizes. Against LibraryTabTests' made-up reference files.
@MainActor
final class TilesModelTests: XCTestCase {
    var folder: URL!
    var container: ModelContainer!
    var defaults: UserDefaults!
    static let keys = LibraryTabTests.keys

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-tiles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try LibraryTabTests.makeBooks(in: folder)
        try LibraryTabTests.makeLibrary(in: folder)
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        defaults = UserDefaults(suiteName: "wol-tiles-\(UUID().uuidString)")
        for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) }
    }

    override func tearDown() async throws {
        for key in Self.keys { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: folder)
    }

    /// A book both in the Library and in his vault is one entry in the Library: it opens the copy
    /// already in a tab, else the one read last, else the Library's (two Mere Christianity tabs,
    /// 2026-10-19); a "Where you left off" card names its own copy.
    func testTheLibrarysOneEntryForABookAlsoInTheVaultOpensTheCopyInATab() throws {
        let model = try makeModel()
        let classic = Reading.BookID(kind: .classic, id: "mere-christianity")
        let vault = Reading.BookID(kind: .vault, id: "03 Books/Mere Christianity (Lewis)")
        var work = Catalog.Work(id: classic.resource, kind: .books, title: "Mere Christianity", author: "C. S. Lewis", when: "1952",
                                tradition: nil, fromVault: false, size: "", opens: .reader(classic))
        XCTAssertEqual(model.readingCopy(of: work, classic), classic)  // one copy: itself
        work.aliases = [vault.resource]
        XCTAssertEqual(model.readingCopy(of: work, classic), classic)  // neither open nor read
        model.tiles.open(vault.resource, front: false)
        XCTAssertEqual(model.readingCopy(of: work, classic), vault)  // the copy in a tab
        model.tiles.open(classic.resource, front: false)
        XCTAssertEqual(model.readingCopy(of: work, classic), classic)  // both open: the Library's
    }

    /// On the app model a tile made beside the Bible is fitted to the room the tiles were last given,
    /// so the new tile shows (the button crawl, CRAWL-READER-7).
    func testATileMadeOnTheModelFitsTheRoomTheTilesWereGiven() throws {
        let model = try makeModel()
        model.tiles = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [Tiles.Tab.bible])), .leaf(Tiles.Tile(tabs: [Tiles.Tab.study]))], [0.7, 0.3]))
        model.tilesRoom = CGSize(width: 1046, height: 800)
        model.tiles.openInNewTile("commentary:matthew-henry", beside: model.tiles.tiles[0].id, edge: .right)
        XCTAssertEqual(model.tiles.tiles.count, 3)
        XCTAssertEqual(model.tiles.shown(in: model.tilesRoom).tiles.count, 3, "the commentary's tile shows beside the Bible and Notes")
        // A layout applied replaces the tiles: its own proportions are kept, even ones that fold here.
        model.tiles = Tiles(tabs: [Tiles.Tab.bible])
        model.tiles = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [Tiles.Tab.bible])), .leaf(Tiles.Tile(tabs: [Tiles.Tab.study]))], [0.4, 0.6]))
        XCTAssertEqual(model.tiles.root.shares, [0.4, 0.6], "a layout's shares are its own")
        // Put back while placing (a layout reapplied after a tile closed keeps the Bible's id).
        let bibleOnly = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(id: "b", tabs: [Tiles.Tab.bible])), .leaf(Tiles.Tile(id: "n", tabs: [Tiles.Tab.study]))], [0.4, 0.6]))
        model.tiles = Tiles(root: .leaf(Tiles.Tile(id: "b", tabs: [Tiles.Tab.bible])))
        model.placingTiles = true
        model.tiles = bibleOnly
        model.placingTiles = false
        XCTAssertEqual(model.tiles.root.shares, [0.4, 0.6], "reapplied, its shares are its own")
    }

    // MARK: Word study popup (lane Word study popup)

    func testGreekAndHebrewStudiesLeaveTheBibleAndTilesInPlace() throws {
        for strong in ["G26", "H2617"] {
            let model = try makeModel()
            let tiles = model.tiles
            let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 3, bible: "NIV")
            model.study(strong, original: "word", at: at)
            XCTAssertEqual(model.tiles, tiles, "a word study must leave the Bible in place")
            XCTAssertEqual(model.wordStudyPopup?.item.id, strong)
            XCTAssertEqual(model.wordStudyPopup?.at, at)
            XCTAssertNil(model.studiedLast, "a popup is not a saved reference tab")
            XCTAssertNil(model.studySheet, "the non-phone host chooses compact presentation")
        }
    }

    func testTheWordsTabStaysSelectedWhileAWordOpensThePopup() throws {
        let model = try makeModel()
        model.studyColumn.tab = .words
        let tiles = model.tiles
        let tab = model.studyColumn.tab
        model.study("G26", original: "love")
        XCTAssertEqual(model.wordStudyPopup?.item.id, "G26")
        XCTAssertEqual(model.tiles, tiles)
        XCTAssertEqual(model.studyColumn.tab, tab)
    }

    func testOpenInNewTabPromotesTheVisibleStudyAndKeepsItsVerseAndBible() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        let popup = try XCTUnwrap(model.wordStudyPopup)
        let linked = ReferenceData.Item(kind: .word, id: "G25", name: "love", clippingSource: "step")
        let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 4, bible: "NIV")
        // As referenceDestinations reports when a WordPlace is pushed.
        popup.shown = linked
        popup.shownAt = at
        model.openWordStudyInNewTab()
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertEqual(model.tiles.activeFront, TabPage.reference(linked).id)
        XCTAssertEqual(model.studyingAt, at)
        XCTAssertEqual(model.studiedLast, linked)
    }

    func testClosingThePopupDoesNotSaveOrReplaceAnyTab() throws {
        let model = try makeModel()
        let tiles = model.tiles
        model.study("G26", original: "love")
        model.closeWordStudyPopup()
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertNil(model.studyingAt)
        XCTAssertNil(model.studiedLast)
        XCTAssertEqual(model.tiles, tiles)
    }

    func testSearchEveryUseLeavesThePopupForTheSearchTab() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        model.setWordStudyCompact(true)
        let sheet = try XCTUnwrap(model.wordStudySheetPresentation)
        model.originalSearch = .init(query: "G26") // WordUsesSection's Search every use…
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertNil(model.studyingAt)
        XCTAssertEqual(model.tiles.activeFront, TabPage.search.id)
        XCTAssertEqual(model.originalScope?.query, "G26")
        model.dismissWordStudySheet(sheet.id)
        XCTAssertEqual(model.originalScope?.query, "G26", "the closing sheet must not undo the destination")
    }

    func testScannedLexiconsLeaveThePopupForTheirTab() throws {
        let model = try makeModel()
        model.facsimileOpening = FacsimileTarget(facsimile: "gesenius", page: 40)
        model.study("H2617", original: "word")
        model.facsimileOpening = FacsimileTarget(facsimile: "gesenius", page: 52)
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertEqual(model.tiles.activeFront, TabPage.facsimile("gesenius", page: 52).id)
        XCTAssertFalse(model.tiles.contains(TabPage.facsimile("gesenius", page: 40).id))
    }

    func testExternalPageRoutesCloseThePopup() throws {
        let routes: [(String, (AppModel) -> Void, TabPage)] = [
            // The Library page first: a Library page asked for with a vault document in front goes
            // into that tab (pushIntoFrontPage), as it always has, and the models share saved tabs.
            ("Library page", { $0.libraryOpening = .maps }, .library(.maps)),
            ("Search", { $0.searching = true }, .search),
            ("vault document", { $0.vaultOpening = .init(id: 7, at: 3) }, .vaultDocument(id: 7, at: 3)),
            ("openPage", { $0.openPage(.clippings) }, .clippings)
        ]
        for (name, open, destination) in routes {
            let model = try makeModel()
            model.study("G26", original: "love")
            open(model)
            XCTAssertNil(model.wordStudyPopup, name)
            XCTAssertEqual(model.tiles.activeFront, destination.id, name)
        }
    }

    func testALibraryPageOutsideThePopupClosesItBeforeFollowingTheFrontTabsStack() throws {
        let model = try makeModel()
        let tab = TabPage.library(.article(7))
        model.openPage(tab)
        model.study("G26", original: "love")
        model.libraryOpening = .hymn(3)
        XCTAssertNil(model.wordStudyPopup)
        #if os(macOS)
        XCTAssertEqual(model.tiles.activeFront, tab.id)
        XCTAssertEqual(model.pagePaths[tab.id]?.count, 1, "the existing Library navigation still applies")
        #else
        XCTAssertEqual(model.tiles.activeFront, TabPage.library(.hymn(3)).id)
        #endif
    }

    func testAReaderWorkAndAnAlreadyOpenLibraryScanLeaveThePopup() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        model.libraryOpening = .book(treatise.id, section: nil, at: nil)
        XCTAssertNil(model.wordStudyPopup, "a reader work bypasses openPage")
        XCTAssertEqual(model.tiles.activeFront, treatise.resource)
        model.facsimileOpening = FacsimileTarget(facsimile: "gesenius", page: 40)
        model.showBible()
        model.study("G26", original: "love")
        model.openFromLibrary(.facsimile("gesenius"))
        XCTAssertNil(model.wordStudyPopup, "an already-open scan bypasses openPage")
        XCTAssertEqual(model.tiles.activeFront, TabPage.facsimile("gesenius", page: 40).id)
        model.closeBook(treatise)
        model.study("G26", original: "love")
        model.openInBackground(treatise)
        XCTAssertNil(model.wordStudyPopup, "a background reader tab also leaves the popup")
        XCTAssertTrue(model.tiles.contains(treatise.resource))
    }

    func testPassagesAndEveryWorkLeaveThePopup() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        model.show(PassageRef(book: "Example", chapter: 1, verse: 2))
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertTrue(model.bibleOnScreen)
        let target = PassageLinks.Target(passage: PassageRef(book: "Example", chapter: 1, verse: 2))
        model.study("G26", original: "love")
        model.openPassageTab(target, in: nil)
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertTrue(model.tiles.contains(TabPage.passage(target.id).id))
        for _ in 0..<2 { // A new Every work tab and the same tab brought forward again.
            model.study("G26", original: "love")
            model.openBesideTab(EveryWork.columnID)
            XCTAssertNil(model.wordStudyPopup)
            XCTAssertTrue(model.tiles.fronts.contains(TabPage.column(EveryWork.columnID).id))
        }
    }

    func testLeavingAStudyTabForSearchOrAScanKeepsItsOwnBackStackAndContext() throws {
        let model = try makeModel()
        let tab = TabPage.reference(.init(kind: .word, id: "G26", name: "love"))
        model.openPage(tab)
        model.openWordLink(.init(kind: .word, id: "G25", name: "love"), from: tab.id)
        let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 3)
        model.studyingAt = at
        model.originalSearch = .init(query: "G25")
        model.facsimileOpening = FacsimileTarget(facsimile: "gesenius", page: 40)
        XCTAssertEqual(model.pagePaths[tab.id]?.count, 1)
        XCTAssertEqual(model.studyingAt, at, "without a popup, keep the tab's existing context")
        XCTAssertTrue(model.tiles.contains(tab.id))
    }

    func testOpenInNewTabResetsAnExistingTabsOldLinkedWordBeforeSelectingIt() throws {
        let model = try makeModel()
        let visible = ReferenceData.Item(kind: .word, id: "G25", name: "love")
        let tab = TabPage.reference(visible)
        model.openPage(tab)
        model.openWordLink(.init(kind: .word, id: "G26", name: "old linked word"), from: tab.id)
        XCTAssertEqual(model.pagePaths[tab.id]?.count, 1)
        model.showBible()
        model.study("H2617", original: "word")
        let popup = try XCTUnwrap(model.wordStudyPopup)
        let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 4, bible: "NIV")
        popup.shown = visible
        popup.shownAt = at
        model.openWordStudyInNewTab()
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertEqual(model.tiles.activeFront, tab.id)
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == tab.id }.count, 1)
        XCTAssertTrue(model.pagePaths[tab.id]?.isEmpty ?? true, "promotion must show the visible word, not the old linked word")
        XCTAssertEqual(model.studyingAt, at)
    }

    func testPeoplePlacesAndEventsStillOpenTheirReferenceTabs() throws {
        for kind: ReferenceData.Item.Kind in [.person, .place, .event] {
            let model = try makeModel()
            let item = ReferenceData.Item(kind: kind, id: "example", name: "Example")
            model.studying = item
            XCTAssertEqual(model.tiles.activeFront, TabPage.reference(item).id)
            XCTAssertNil(model.wordStudyPopup)
        }
    }

    func testPeoplePlacesAndEventsChosenInsideThePopupJoinItsBackStack() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        let popup = try XCTUnwrap(model.wordStudyPopup)
        let tiles = model.tiles
        for kind: ReferenceData.Item.Kind in [.person, .place, .event] {
            model.studying = ReferenceData.Item(kind: kind, id: "example", name: "Example")
        }
        XCTAssertTrue(model.wordStudyPopup === popup)
        XCTAssertEqual(popup.path.count, 3)
        XCTAssertEqual(model.tiles, tiles)
    }

    func testGreekWordsPickerKeepsItsDelayAndThenOpensThePopup() async throws {
        let model = try makeModel()
        let tiles = model.tiles
        let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 3)
        model.pickingOriginal = true
        model.study("G26", original: "love", at: at)
        XCTAssertFalse(model.pickingOriginal)
        XCTAssertNil(model.wordStudyPopup, "the picker must close first")
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertEqual(model.wordStudyPopup?.item.id, "G26")
        XCTAssertEqual(model.wordStudyPopup?.at, at)
        XCTAssertEqual(model.tiles, tiles)
    }

    func testAWordStudyBelongsOnlyToTheWindowThatOpenedIt() throws {
        let first = try makeModel()
        let second = try makeModel(slot: 1)
        first.study("G26", original: "love")
        XCTAssertNotNil(first.wordStudyPopup)
        XCTAssertNil(second.wordStudyPopup)
    }

    func testAnotherWordAskedInsideThePopupJoinsItsBackStack() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        let popup = try XCTUnwrap(model.wordStudyPopup)
        let tiles = model.tiles
        model.study("G25", original: "love")
        XCTAssertTrue(model.wordStudyPopup === popup)
        XCTAssertEqual(popup.path.count, 1)
        XCTAssertEqual(model.tiles, tiles)
    }

    func testAClippingSetsStudyingDirectlyAndKeepsItsSourceInThePopup() throws {
        let model = try makeModel()
        let tiles = model.tiles
        let source = ReferenceData.Item(kind: .word, id: "G26", name: "love", clippingSource: "step")
        model.studyingAt = nil
        model.studying = source // ClippingSources.openSource's route, without study().
        XCTAssertEqual(model.wordStudyPopup?.item, source)
        XCTAssertEqual(model.studying?.clippingSource, "step")
        XCTAssertEqual(model.tiles, tiles)
    }

    func testWordLinksFromLibraryAndVaultTabsOpenThePopup() throws {
        let item = ReferenceData.Item(kind: .word, id: "G26", name: "love")
        for page: TabPage in [.library(.article(7)), .vaultDocument(id: 7, at: nil)] {
            let model = try makeModel()
            model.openPage(page)
            let tiles = model.tiles
            model.openWordLink(item, from: page.id)
            XCTAssertEqual(model.wordStudyPopup?.item, item)
            XCTAssertEqual(model.tiles, tiles)
            XCTAssertTrue(model.pagePaths[page.id]?.isEmpty ?? true)
        }
    }

    func testAWordLinkFromAPersonReferenceTabStillOpensThePopup() throws {
        let model = try makeModel()
        let page = TabPage.reference(.init(kind: .person, id: "example", name: "Example"))
        model.openPage(page)
        let tiles = model.tiles
        model.openWordLink(.init(kind: .word, id: "G26", name: "love"), from: page.id)
        XCTAssertEqual(model.wordStudyPopup?.item.id, "G26")
        XCTAssertEqual(model.tiles, tiles)
        XCTAssertTrue(model.pagePaths[page.id]?.isEmpty ?? true)
    }

    func testRelatedWordLinksInAReferenceTabKeepThatTabsOwnStack() throws {
        let model = try makeModel()
        let root = ReferenceData.Item(kind: .word, id: "G26", name: "love")
        let tab = TabPage.reference(root)
        model.openPage(tab) // Also the route restored from saved tabs.
        let tiles = model.tiles
        let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 4, bible: "NIV")
        model.openWordLink(.init(kind: .word, id: "G25", name: "love"), at: at, from: tab.id)
        XCTAssertNil(model.wordStudyPopup)
        XCTAssertEqual(model.pagePaths[tab.id]?.count, 1)
        XCTAssertEqual(model.tiles, tiles)
    }

    func testSheetHandoverKeepsThePopupAndBackStackAndIgnoresStaleDismissal() throws {
        let model = try makeModel()
        model.studying = .init(kind: .word, id: "G26", name: "love", clippingSource: "step")
        let popup = try XCTUnwrap(model.wordStudyPopup)
        model.studying = .init(kind: .place, id: "example", name: "Example")
        model.setWordStudyCompact(true)
        XCTAssertTrue(popup.usesSheet)
        let oldSheet = try XCTUnwrap(model.wordStudySheetPresentation)
        model.setWordStudyCompact(false)
        model.dismissWordStudySheet(oldSheet.id) // The old sheet reports its dismissal after the handover.
        XCTAssertTrue(model.wordStudyPopup === popup)
        XCTAssertEqual(popup.item.clippingSource, "step")
        XCTAssertEqual(popup.path.count, 1)
        model.setWordStudyCompact(true)
        let current = try XCTUnwrap(model.wordStudySheetPresentation)
        model.dismissWordStudySheet(current.id) // A user dismissal of this sheet closes it.
        XCTAssertNil(model.wordStudyPopup)
    }

    func testAnOldSheetCannotCloseAReplacementCompactPopup() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        model.setWordStudyCompact(true)
        let old = try XCTUnwrap(model.wordStudySheetPresentation)
        model.closeWordStudyPopup()
        model.study("G25", original: "love")
        model.setWordStudyCompact(true)
        let current = try XCTUnwrap(model.wordStudySheetPresentation)
        model.dismissWordStudySheet(old.id)
        XCTAssertTrue(model.wordStudyPopup === current.popup)
        XCTAssertEqual(model.wordStudyPopup?.item.id, "G25")
        XCTAssertTrue(current.popup.usesSheet)
    }

    func testAnOldSheetCannotCloseTheStudyAfterASecondCompactHandover() throws {
        let model = try makeModel()
        model.study("G26", original: "love")
        model.studying = .init(kind: .person, id: "example", name: "Example")
        model.setWordStudyCompact(true)
        let old = try XCTUnwrap(model.wordStudySheetPresentation)
        model.setWordStudyCompact(false)
        model.setWordStudyCompact(true)
        let current = try XCTUnwrap(model.wordStudySheetPresentation)
        XCTAssertNotEqual(old.id, current.id)
        model.dismissWordStudySheet(old.id)
        XCTAssertTrue(model.wordStudyPopup === current.popup)
        XCTAssertEqual(current.popup.path.count, 1)
        XCTAssertTrue(current.popup.usesSheet)
    }

    func testCompactPromotionDoesNotLoseItsVerseToTheSheetsDismissal() throws {
        let model = try makeModel()
        let at = WordAt(book: "Example", chapter: 1, verse: 2, position: 4, bible: "NIV")
        model.study("G26", original: "love", at: at)
        model.setWordStudyCompact(true)
        let sheet = try XCTUnwrap(model.wordStudySheetPresentation)
        model.openWordStudyInNewTab()
        model.dismissWordStudySheet(sheet.id)
        XCTAssertEqual(model.studyingAt, at)
        XCTAssertNil(model.wordStudyPopup)
    }

    // MARK: Every feature a tab (lane Every tab)

    /// Each page that was a sheet opens as a tab on the Mac and the iPad (the iPhone keeps its
    /// sheets), its one tab brought forward where it is; set false, a flag leaves the tab open.
    func testEveryPageThatWasASheetOpensAsATab() throws {
        let model = try makeModel()
        model.searching = true
        XCTAssertEqual(model.tiles.activeFront, TabPage.search.id)
        XCTAssertTrue(model.searching)
        model.searching = false
        XCTAssertTrue(model.tiles.contains(TabPage.search.id), "a page's tab closes by its × only")
        model.reviewingDrafts = true
        model.browsingSermons = true
        model.showingReadiness = true
        model.askingNotes = true
        model.browsingVault = true
        model.showClippings()
        model.showTrash()
        model.vaultOpening = .init(id: 7, at: 3)
        model.studying = .init(kind: .person, id: "paul", name: "Paul")
        model.showBible()  // (from a page in front, another page goes into its tab: E2's test)
        model.libraryOpening = .maps
        for page: TabPage in [.drafts, .sermons, .readiness, .askNotes, .vault, .clippings, .trash, .vaultDocument(id: 7, at: 3),
                              .reference(.init(kind: .person, id: "paul", name: "Paul")), .library(.maps)] {
            XCTAssertTrue(model.tiles.contains(page.id), "\(page.id) is a tab")
        }
        XCTAssertEqual(model.libraryOpening, .maps)
        XCTAssertEqual(model.studying?.id, "paul")
        // A clipping's word keeps the lexicon card it was kept from (scrolled to on the page).
        model.studying = .init(kind: .word, id: "G26", name: "agapē", clippingSource: "step")
        XCTAssertEqual(model.studying?.clippingSource, "step")
        // A scanned book's tab, turned to a word study's next page rather than a second tab.
        model.facsimileOpening = FacsimileTarget(facsimile: "gesenius", page: 40)
        model.facsimileOpening = FacsimileTarget(facsimile: "gesenius", page: 52)
        XCTAssertEqual(model.tiles.allTabs.filter { $0.hasPrefix("page:facsimile/gesenius") }, [TabPage.facsimile("gesenius", page: 52).id])
        XCTAssertEqual(model.facsimileOpening?.page, 52)
        XCTAssertNil(model.facsimileSheet)
        model.openFromLibrary(.facsimile("gesenius"))
        XCTAssertEqual(model.tiles.allTabs.filter { $0.hasPrefix("page:facsimile/gesenius") }.count, 1, "the Library brings its one tab forward")
        model.facsimileOpening = FacsimileTarget()
        XCTAssertNotNil(model.facsimileSheet, "their list is still the cover it was")
        XCTAssertNil(model.facsimileOpening?.facsimile, "the list asked for, not the book in front")
        model.facsimileOpening = nil
        // One Search, one Topic Guide a window: opened again, the open one turns to it.
        let tabs = model.tiles.allTabs.count
        model.searching = true
        model.libraryOpening = .guide("assurance")
        model.libraryOpening = .guide("forgiving others")
        XCTAssertEqual(model.tiles.allTabs.count, tabs + 1)
        XCTAssertTrue(model.tiles.contains(TabPage.library(.guide("forgiving others")).id))
        XCTAssertFalse(model.tiles.contains(TabPage.library(.guide("assurance")).id))
        // The Greek and Hebrew search is Search's other scope, in the same tab.
        model.originalSearch = .init(query: "agape")
        XCTAssertEqual(model.tiles.activeFront, TabPage.search.id)
        XCTAssertEqual(model.originalScope?.query, "agape")
        XCTAssertEqual(model.title(of: .page(.search)), "Search the Greek and Hebrew")
        // A classic book still opens in its reader tab, never as a page.
        model.libraryOpening = .book(treatise.id, section: nil, at: nil)
        XCTAssertFalse(model.tiles.allTabs.contains { $0.hasPrefix("page:lib/book") })
        // A page's tab isn't where works and the Bible open.
        XCTAssertFalse(Tiles.Tab.reads(TabPage.search.id))
    }

    /// A Library page picked in the Library turns the Library tab into it, as a work does; Open in
    /// New Tab keeps the Library; a page opened while a page's tab is in front goes into that tab,
    /// with Back; Study › Hymns… opens its own tab (lane Every tab's E2, choices 2 and 3).
    func testALibraryPageTurnsTheLibraryIntoItAndAPageFromAPageStaysInItsTab() throws {
        let model = try makeModel()
        model.openLibrary()
        let library = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.library)).id
        let maps = Catalog.Work(id: "maps", kind: .books, title: "Old maps", author: "", when: "", tradition: nil, fromVault: false,
                                size: "", opens: .page(.maps))
        model.open(maps)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.library), "the Library turned into the page")
        XCTAssertEqual(model.tiles.tile(holding: TabPage.library(.maps).id)?.id, library, "in the Library's place")
        XCTAssertEqual(model.tiles.activeFront, TabPage.library(.maps).id)
        // From the page in front, another page goes into its tab, with Back.
        model.libraryOpening = .hymn(3)
        XCTAssertFalse(model.tiles.contains(TabPage.library(.hymn(3)).id))
        XCTAssertEqual(model.pagePaths[TabPage.library(.maps).id]?.count, 1)
        // Open in New Tab keeps the Library in front, the page beside it.
        model.openLibrary()
        let about = Catalog.Work(id: "about", kind: .books, title: "About", author: "", when: "", tradition: nil, fromVault: false,
                                 size: "", opens: .about("jfb"))
        model.open(about, newTab: true)
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.library)
        XCTAssertTrue(model.tiles.contains(TabPage.about("jfb").id))
        // A page asked for by name opens its own tab.
        model.showBible()
        model.openLibraryPage(.hymns)
        XCTAssertEqual(model.tiles.activeFront, TabPage.library(.hymns).id)
        // An iPad tap in the Library's tile while another tile is active: still the Library's pick,
        // in the Library's place (Codex, round 2).
        model.openLibrary()
        let shelfTile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.library)).id
        model.showBible()
        XCTAssertFalse(model.showingLibrary)
        let pictures = Catalog.Work(id: "pictures", kind: .books, title: "Pictures", author: "", when: "", tradition: nil, fromVault: false,
                                    size: "", opens: .page(.pictures))
        model.open(pictures, library: true)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.library))
        XCTAssertEqual(model.tiles.tile(holding: TabPage.library(.pictures).id)?.id, shelfTile)
    }

    /// A page's tab comes back after a relaunch and in a layout, where it was.
    func testPagesTabsComeBackAfterARelaunchAndInALayout() throws {
        let model = try makeModel()
        model.libraryOpening = .creed("westminster", item: 3)
        model.reviewingDrafts = true
        model.splitTab(TabPage.drafts.id, beside: model.tiles.active, edge: .right)
        model.saveTabs()
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertEqual(again.tiles.signature, model.tiles.signature)
        let fresh = try makeModel(slot: 1)
        fresh.use(model.currentSetup)
        XCTAssertEqual(fresh.tiles.signature, model.tiles.signature)
    }

    /// A cross reference with a tile at the Bible's right opens there as a passage tab, in front, the
    /// Bible's tile staying active; the same reference again brings its tab back rather than another;
    /// it's named, kept through a relaunch and a layout. With no tile there (one tile, a tile folded
    /// for room, a compact window, Hide Other Tiles) it doesn't: the preview shows (lane
    /// Cross-reference tabs; the author, 2026-10-21).
    func testACrossReferenceOpensAsATabInTheTileAtTheBiblesRight() throws {
        let model = try makeModel()
        let left = Tiles.Tile(tabs: [Tiles.Tab.bible]), right = Tiles.Tile(tabs: [Tiles.Tab.study])
        model.tiles = Tiles(root: .split(.columns, [.leaf(left), .leaf(right)], [0.64, 0.36]), active: left.id)
        model.tilesRoom = CGSize(width: 1400, height: 900)
        let romans = PassageLinks.Target(passage: PassageRef(book: "Romans", chapter: 8, verse: 23, endVerse: 25))
        let tab = TabPage.passage(romans.id).id
        XCTAssertEqual(TabPage(id: tab), .passage(romans.id), "its id reads back")
        XCTAssertTrue(model.openPassageBeside(romans))
        XCTAssertEqual(model.tiles.tile(holding: tab)?.id, right.id, "in the tile at the Bible's right")
        XCTAssertEqual(model.tiles.tile(holding: tab)?.front, tab, "in front there")
        XCTAssertEqual(model.tiles.active, left.id, "the Bible's tile keeps the keys")
        XCTAssertEqual(model.title(of: .passage(romans.id)), PassageLinks.label(romans))
        XCTAssertTrue(model.openPassageBeside(romans))
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == tab }.count, 1, "one tab a reference")
        let peter = PassageLinks.Target(passage: PassageRef(book: "1 Peter", chapter: 1, verse: 6, endVerse: 7))
        XCTAssertTrue(model.openPassageBeside(peter))
        XCTAssertEqual(model.tiles.tile(holding: TabPage.passage(peter.id).id)?.id, right.id, "another reference, another tab there")
        XCTAssertTrue(model.tiles.contains(tab), "beside the first")
        // A relaunch and a layout keep them.
        model.saveTabs()
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertEqual(again.tiles.signature, model.tiles.signature)
        XCTAssertTrue(again.tiles.contains(tab))
        let fresh = try makeModel(slot: 1)
        fresh.use(model.currentSetup)
        XCTAssertTrue(fresh.tiles.contains(TabPage.passage(peter.id).id))

        // No tile beside: the preview, and the tiles untouched.
        let john = PassageLinks.Target(passage: PassageRef(book: "John", chapter: 3, verse: 16))
        let before = model.tiles
        model.tilesRoom = CGSize(width: 600, height: 900)  // Notes folds into the Bible's strip
        XCTAssertFalse(model.openPassageBeside(john), "a tile folded for room isn't beside")
        model.tilesRoom = CGSize(width: 1400, height: 900)
        model.tilesSingle = true
        XCTAssertFalse(model.openPassageBeside(john), "a compact window shows one tile")
        model.tilesSingle = false
        model.tiles.toggleAlone(left.id)
        XCTAssertFalse(model.openPassageBeside(john), "Hide Other Tiles")
        model.tiles.toggleAlone(left.id)
        XCTAssertEqual(model.tiles.allTabs, before.allTabs, "nothing opened")
        model.tiles = Tiles(tabs: [Tiles.Tab.bible, Tiles.Tab.study])
        XCTAssertFalse(model.openPassageBeside(john), "one tile")
        XCTAssertFalse(model.tiles.contains(TabPage.passage(john.id).id))
    }

    /// A passage tab already open in a tile folded for room is brought where it shows, not selected
    /// out of sight with the preview suppressed (Codex, round 1).
    func testAPassageTabInAFoldedTileComesWhereItShows() throws {
        let model = try makeModel()
        let bible = Tiles.Tile(tabs: [Tiles.Tab.bible]), middle = Tiles.Tile(tabs: [Tiles.Tab.study])
        let last = Tiles.Tile(tabs: ["commentary:matthew-henry"])
        model.tiles = Tiles(root: .split(.columns, [.leaf(bible), .leaf(middle), .leaf(last)], [0.5, 0.3, 0.2]), active: bible.id)
        let romans = PassageLinks.Target(passage: PassageRef(book: "Romans", chapter: 8, verse: 28))
        let tab = TabPage.passage(romans.id).id
        model.tiles.open(tab, in: last.id)
        model.tiles.activate(bible.id)
        model.tilesRoom = CGSize(width: 1000, height: 800)
        XCTAssertFalse(model.tiles.shown(in: model.tilesRoom).tiles.contains { $0.id == last.id }, "the last tile folds here")
        XCTAssertTrue(model.openPassageBeside(romans))
        XCTAssertTrue(model.tiles.shown(in: model.tilesRoom).fronts.contains(tab), "the tab shows")
        XCTAssertEqual(model.tiles.active, bible.id)
        // The folded tile active when it opens: it isn't made active again over the tab (round 2).
        let john = PassageLinks.Target(passage: PassageRef(book: "John", chapter: 3, verse: 16))
        let johnTab = TabPage.passage(john.id).id
        model.tiles.open(johnTab, in: last.id, front: false)
        model.tiles.activate(last.id)
        XCTAssertTrue(model.openPassageBeside(john))
        XCTAssertTrue(model.tiles.shown(in: model.tilesRoom).fronts.contains(johnTab), "still shows")
    }

    /// A tab a newer app made (a kind this one doesn't know, synced in a layout) is kept through a
    /// relaunch and a layout, named as such, and its × closes it alone (before, it read as the Bible's
    /// tab, and its × closed the Bible).
    func testATabFromANewerAppIsKeptNamedAndClosedAlone() throws {
        let model = try makeModel()
        let newer = "page:someday/1", stranger = "future:thing"
        model.tiles.open(newer, front: false)
        model.tiles.open(stranger, front: false)
        model.reconcileTiles()
        XCTAssertTrue(model.tiles.contains(newer) && model.tiles.contains(stranger))
        XCTAssertEqual(ReaderTab(id: newer), .unknown(newer))
        XCTAssertEqual(model.title(of: .unknown(newer)), "Needs a newer Words of Life")
        model.saveTabs()
        let again = try makeModel()
        again.restoreTabs()
        XCTAssertTrue(again.tiles.contains(newer) && again.tiles.contains(stranger), "kept in what's saved")
        let fresh = try makeModel(slot: 1)
        fresh.use(again.currentSetup)
        XCTAssertTrue(fresh.tiles.contains(newer), "and in a layout")
        again.close(.unknown(newer))
        XCTAssertFalse(again.tiles.contains(newer))
        XCTAssertTrue(again.bibleOpen, "the Bible stays")
        XCTAssertNil(ReaderTab(id: ""))
    }

    /// A topic study's field saved over a version changed since (another window, another device) is
    /// refused, even after this window moved an item; it goes through once he chooses to keep his
    /// words (Codex's data-safety review: plan round 1, branch round 1).
    func testATopicStudySaveOverANewerVersionIsRefused() throws {
        let model = try makeModel()
        let study = try model.actions.createStudy(title: "Assurance", query: "assurance", introduction: "", items: [], library: model.library)
        let typedOver = study.introduction
        // Another window saves its introduction first.
        try model.actions.updateStudy(study, introduction: "Theirs", library: model.library)
        // This window changes the items (its own save): his unsaved introduction still counts as typed over "".
        try model.actions.updateStudy(study, items: [], library: model.library)
        XCTAssertThrowsError(try model.actions.updateStudy(study, introduction: "Mine", expectedIntroduction: typedOver, library: model.library)) { error in
            XCTAssertTrue(error is TopicStudies.ChangedElsewhere)
        }
        XCTAssertEqual(study.introduction, "Theirs", "nothing written over the other window's")
        // The title, typed over what's still there, saves; the introduction kept over theirs, chosen.
        try model.actions.updateStudy(study, title: "Assurance of salvation", expectedTitle: "Assurance", library: model.library)
        try model.actions.updateStudy(study, introduction: "Mine", library: model.library)
        XCTAssertEqual(study.introduction, "Mine")
        XCTAssertEqual(study.title, "Assurance of salvation")
    }

    /// Unsaved words are kept per window, tab, study and field, and the Topic Guide's new study per
    /// tab, until saved; one editor's never reads as another's, nor is removed by its save.
    func testStudyDraftsAreKeptPerEditorUntilSaved() throws {
        let store = folder.appending(path: "store")
        let own = "page:lib/study/s1", studies = "page:lib/studies"
        let title = StudyDrafts.field(store, slot: 0, host: own, study: "s/1", "title")
        let otherTab = StudyDrafts.field(store, slot: 0, host: studies, study: "s/1", "title")
        let otherWindow = StudyDrafts.field(store, slot: 1, host: own, study: "s/1", "title")
        let introduction = StudyDrafts.field(store, slot: 0, host: own, study: "s/1", "introduction")
        XCTAssertTrue(StudyDrafts.write(StudyDrafts.Field(text: "Assurance, and its ground", from: "Assurance"), title))
        XCTAssertTrue(StudyDrafts.write(StudyDrafts.Field(text: "Another editor's title", from: "Assurance"), otherTab))
        XCTAssertTrue(StudyDrafts.write(StudyDrafts.Field(text: "Why I study it", from: ""), introduction))
        XCTAssertEqual(StudyDrafts.read(StudyDrafts.Field.self, title), .init(text: "Assurance, and its ground", from: "Assurance"))
        XCTAssertNil(StudyDrafts.read(StudyDrafts.Field.self, otherWindow))
        StudyDrafts.remove(title)
        XCTAssertNil(StudyDrafts.read(StudyDrafts.Field.self, title))
        XCTAssertEqual(StudyDrafts.read(StudyDrafts.Field.self, otherTab)?.text, "Another editor's title", "one editor's save keeps another's words")
        XCTAssertNotNil(StudyDrafts.read(StudyDrafts.Field.self, introduction), "saving the title keeps the introduction's words")
        let guide = StudyDrafts.guide(store, slot: 0, host: "page:lib/guide/", into: nil)
        let draft = StudyDrafts.Guide(query: "assurance", keys: ["passage:Romans|8|38"], title: "Assurance", introduction: "Begun")
        StudyDrafts.write(draft, guide)
        XCTAssertEqual(StudyDrafts.read(StudyDrafts.Guide.self, guide), draft)
        XCTAssertNotEqual(guide, StudyDrafts.guide(store, slot: 0, host: "page:lib/guide/", into: "s1"))
        // A long theme (195 characters is a valid query) still names a file the disk takes, and two
        // themes alike for their first 40 letters keep files of their own (Codex, branch round 2).
        let long = String(repeating: "prayer ", count: 28).trimmingCharacters(in: .whitespaces)
        let longGuide = StudyDrafts.guide(store, slot: 0, host: TabPage.library(.guide(long)).id, into: nil)
        XCTAssertLessThanOrEqual(longGuide.lastPathComponent.utf8.count, 255)
        XCTAssertTrue(StudyDrafts.write(draft, longGuide))
        XCTAssertNotEqual(longGuide, StudyDrafts.guide(store, slot: 0, host: TabPage.library(.guide(long + " again")).id, into: nil))
    }

    /// Trying sermons found (lane sermon-search): each opens in the tab the last one opened, not a
    /// tab more; a tab he keeps stays.
    func testSermonsFoundShareATabUntilOneIsKept() throws {
        let model = try makeModel()
        func hit(_ id: Int) -> SermonSearch.Place { .vault(id: id, at: nil, block: 2) }
        let page = { (id: Int) in TabPage.vaultDocument(id: id, at: nil, block: 2).id }
        model.openSermonHit(hit(1))
        XCTAssertTrue(model.tiles.contains(page(1)))
        let tabs = model.tiles.allTabs.count
        model.openSermonHit(hit(2))
        XCTAssertEqual(model.tiles.allTabs.count, tabs)
        XCTAssertFalse(model.tiles.contains(page(1)))
        XCTAssertTrue(model.tiles.contains(page(2)))
        // Back in that tab: it is still the one the next sermon turns into.
        model.lookUpGoBack(page(2))
        XCTAssertTrue(model.tiles.contains(page(1)))
        model.openSermonHit(hit(2))
        XCTAssertEqual(model.tiles.allTabs.count, tabs)
        XCTAssertTrue(model.tiles.contains(page(2)))
        model.keepLookUp(page(2), true)
        model.openSermonHit(hit(3))
        XCTAssertEqual(model.tiles.allTabs.count, tabs + 1)
        XCTAssertTrue(model.tiles.contains(page(2)))
    }

    func makeModel(slot: Int = 0) throws -> AppModel {
        let library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let empty = folder.appending(path: "none")
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false,
                             vault: VaultData(folder: empty), openLibrary: OpenLibrary(folder: folder), sermons: Sermons(folder: empty),
                             classicBooks: Books(folder: folder), slot: slot)
        model.location = .init(book: "Example", chapter: 1)
        model.catalogCache = Catalog.build(shelf: model.shelf, library: model.openLibrary, facsimiles: Facsimiles(folder: empty),
                                           traditions: LibraryTabTests.traditions)
        return model
    }

    let treatise = Reading.BookID(kind: .classic, id: "made-up")
    let other = Reading.BookID(kind: .classic, id: "other")

    func testANewWindowIsTheBibleWithNotesAtItsRight() throws {
        let model = try makeModel()
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible], [Tiles.Tab.study]])
        XCTAssertTrue(model.bibleOnScreen)
        XCTAssertNil(model.tab)
        XCTAssertFalse(model.showingLibrary)
    }

    func testTodayPrayerAndMemoryAreTabsAndBackIsTheReader() throws {
        let model = try makeModel()
        model.showToday()
        XCTAssertTrue(model.showingToday)
        XCTAssertEqual(model.tiles.tile(holding: Tiles.Tab.today)?.id, model.tiles.tile(holding: Tiles.Tab.bible)?.id,
                       "in the tile read, not among the notes")
        model.showPrayer()
        XCTAssertTrue(model.showingPrayer)
        XCTAssertFalse(model.showingToday)
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.today), "Today's tab stays open behind")
        model.showMemory()
        XCTAssertTrue(model.showingMemory)
        model.leaveToday()
        XCTAssertFalse(model.showingMemory)
        XCTAssertTrue(model.tiles.activeFront.map(Tiles.Tab.reads) ?? false, "back to reading")
        // One tab each: asking again brings it front where it is.
        model.showToday()
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == Tiles.Tab.today }.count, 1)
    }

    /// Lane Tab drop zones: what reads leaves for a window of its own (a drag out of the window, the
    /// tab menu's Open in New Window), what holds writing stays; the work leaves this window and
    /// arrives open in the other, and Undo Close Tab brings it back here.
    func testAWorkLeavesForANewWindowAndArrivesThereWhatHoldsWritingStays() throws {
        let model = try makeModel()
        model.openBook(treatise)
        let id = treatise.resource
        XCTAssertTrue(model.leavesWindow(id))
        XCTAssertTrue(model.leavesWindow(Tiles.Tab.library))
        for stays in [Tiles.Tab.bible, "bible:NIV", Tiles.Tab.study, Tiles.Tab.today, Tiles.Tab.prayer, Tiles.Tab.memory,
                      TabPage.search.id] {
            XCTAssertFalse(model.leavesWindow(stays), stays)
        }
        // Read a little way in, unlinked, the scroll not yet saved (Codex, branch round 1).
        let session = try XCTUnwrap(model.openBooks.first { $0.book == treatise })
        session.linked = false
        model.bookRead(session, paragraph: 3)
        let place = model.windowPlace(taking: id)
        XCTAssertEqual(place.tab, id)
        XCTAssertEqual(place.page, session.pageID)
        XCTAssertEqual(place.paragraph, 3)
        XCTAssertEqual(place.linked, false)
        XCTAssertNotEqual(place.token, model.windowPlace(taking: id).token, "each move a new window")
        model.leftForNewWindow(id)
        XCTAssertFalse(model.tiles.contains(id), "gone from this window")
        XCTAssertFalse(model.openBooks.contains { $0.book == treatise })
        XCTAssertEqual(model.readingPlace(treatise)?.paragraph, 3, "its place saved before it left")
        XCTAssertNil(model.placeTask, "no save waiting to land later")
        model.leftForNewWindow(Tiles.Tab.study)
        XCTAssertTrue(model.tiles.contains(Tiles.Tab.study), "Notes never leaves")

        let other = try makeModel(slot: 1)
        other.openArrived(place)
        XCTAssertTrue(other.tiles.contains(id), "open in the new window")
        XCTAssertEqual(other.tiles.activeFront, id)
        let arrived = try XCTUnwrap(other.openBooks.first { $0.book == treatise })
        XCTAssertEqual(arrived.pageID, place.page)
        XCTAssertEqual(arrived.linked, false, "still unlinked")
        XCTAssertTrue(arrived.back.isEmpty)

        model.undoCloseTab()
        XCTAssertTrue(model.tiles.contains(id), "Undo Close Tab brings it back here")
    }

    /// Codex, round 2: a work leaving touches no other work's saved place. A book open behind
    /// another tab hasn't measured where it is (its 1 isn't where it was read), and a work never
    /// shown here leaves with no page of its own, so the new window opens it at its saved place.
    func testAWorkLeavingLeavesOtherWorksSavedPlacesAlone() throws {
        let model = try makeModel()
        model.openBook(treatise)
        let session = try XCTUnwrap(model.openBooks.first { $0.book == treatise })
        model.rememberPlace(of: treatise, page: session.pageID, paragraph: 80, force: true)
        let before = model.readingPlace(treatise)?.paragraph
        XCTAssertEqual(before, 80)
        XCTAssertFalse(session.placeMeasured, "never shown in a reader")
        let place = model.windowPlace(taking: treatise.resource)
        XCTAssertNil(place.page, "no page of its own: its saved place")
        XCTAssertNil(place.paragraph)
        model.leftForNewWindow(Tiles.Tab.library)
        model.leftForNewWindow(treatise.resource)
        XCTAssertEqual(model.readingPlace(treatise)?.paragraph, 80, "its saved place kept, not overwritten with 1")
    }

    /// Codex, round 3: a jump (a link, the contents) moves the book before any reader measures the
    /// new place, so the old measurement doesn't travel or get saved.
    func testAJumpThenAMoveCarriesNoStaleMeasurement() throws {
        let model = try makeModel()
        model.openBook(treatise)
        let session = try XCTUnwrap(model.openBooks.first { $0.book == treatise })
        model.bookRead(session, paragraph: 7)
        XCTAssertTrue(session.placeMeasured)
        session.go(to: session.pageID, paragraph: 40, jump: true)
        XCTAssertFalse(session.placeMeasured, "not measured where it jumped to")
        XCTAssertNil(model.windowPlace(taking: treatise.resource).paragraph)
    }

    func testEveryWayThatAskedForTheNotesColumnBringsNotesFront() throws {
        let model = try makeModel()
        model.openBook(treatise)
        model.select(.book(treatise))
        model.tiles.move(Tiles.Tab.study, to: model.tiles.tiles[0].id)
        model.select(.book(treatise))  // Notes behind the book
        XCTAssertFalse(model.tiles.fronts.contains(Tiles.Tab.study))
        model.column = .detail
        XCTAssertTrue(model.tiles.fronts.contains(Tiles.Tab.study))
        model.select(.book(treatise))
        model.notesJump = "study-crossrefs"  // the selection bar's Cross references
        XCTAssertTrue(model.tiles.fronts.contains(Tiles.Tab.study))
        // Closed, it opens again in a tile at the right of the one read.
        model.close(.study)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.study))
        model.revealStudyColumn()
        XCTAssertEqual(model.tiles.tiles.count, 2)
        XCTAssertEqual(model.tiles.tiles.last?.tabs, [Tiles.Tab.study])
    }

    /// W1-32: the selection's Compare translations brings Notes forward on its Context tab, with the
    /// Translations group asked for in Compare (the existing comparison, a new door).
    func testCompareTranslationsOpensTheTranslationsGroupInCompare() throws {
        let model = try makeModel()
        let keys = ["translationsMode", "nativeStudyTab"]
        let before = keys.map { AppModel.viewDefaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { AppModel.viewDefaults.set(value, forKey: key) } }
        AppModel.viewDefaults.set("texts", forKey: "translationsMode")
        model.openBook(treatise)
        model.select(.book(treatise))
        model.tiles.move(Tiles.Tab.study, to: model.tiles.tiles[0].id)
        model.select(.book(treatise))
        model.studyColumn.tab = .crossrefs
        XCTAssertFalse(model.tiles.fronts.contains(Tiles.Tab.study))
        model.compareSelection()
        XCTAssertTrue(model.tiles.fronts.contains(Tiles.Tab.study))
        XCTAssertEqual(model.studyColumn.tab, .context)
        XCTAssertEqual(model.notesJump, "study-context")
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "nativeStudyTab"), "compare")
        XCTAssertEqual(AppModel.viewDefaults.string(forKey: "translationsMode"), "compare")
    }

    func testABookBesideTheBibleIsATileToItsRightAndTheBibleIsntForced() throws {
        let model = try makeModel()
        model.openBook(treatise, placement: .beside)
        let bibleTile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible))
        let bookTile = try XCTUnwrap(model.tiles.tile(holding: treatise.resource))
        XCTAssertNotEqual(bibleTile.id, bookTile.id)
        let frames = model.tiles.frames(in: CGSize(width: 1600, height: 900))
        XCTAssertGreaterThan(frames[bookTile.id]!.minX, frames[bibleTile.id]!.minX)
        // Read alone: the Bible closed, the book stays.
        model.close(.bible)
        XCTAssertFalse(model.bibleOpen)
        XCTAssertTrue(model.tiles.contains(treatise.resource))
        // And back from the sidebar's Bible, ⌘K's passages, or +.
        model.showBible()
        XCTAssertTrue(model.bibleOpen)
        XCTAssertTrue(model.bibleOnScreen)
    }

    func testTheLibraryTabTurnsIntoTheWorkInItsTile() throws {
        let model = try makeModel()
        model.openLibrary()
        let tile = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.library)).id
        let work = try XCTUnwrap(model.catalog.first { $0.id == treatise.resource })
        model.open(work)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.library))
        XCTAssertEqual(model.tiles.tile(holding: treatise.resource)?.id, tile)
        XCTAssertEqual(model.tab, treatise)
    }

    func testClosingNotesOrALayoutWithoutItWritesNothingAndAcceptsNoDraft() throws {
        let model = try makeModel()
        // A note half typed, and a draft from Claude waiting.
        let chapter = try XCTUnwrap(model.chapter)
        XCTAssertTrue(model.newNote(on: try StudyActions.anchor(in: chapter, start: 1, end: 1, startOffset: nil, endOffset: nil)))
        var editing = try XCTUnwrap(model.editing)
        editing.body = "Half typed, not saved"
        model.editing = editing
        let revisions = try container.mainContext.fetchCount(FetchDescriptor<NoteRevision>())
        // The whole of verse 2, its offsets given as the draft check reads them (WebImport.anchor).
        let verse = try StudyActions.anchor(in: chapter, start: 2, end: 2)
        let draft = try model.actions.checkedDraft([
            "id": "draft-tiles", "kind": "new-note", "status": "pending", "resource": "NASB95", "book": "Example", "chapter": 1,
            "start": 2, "end": 2, "source_hash": chapter.sha256, "quote": verse.quote,
            "start_offset": verse.startOffset, "end_offset": verse.endOffset,
            "body": "A draft", "author": "Claude", "model": "claude-test",
            "request": "test", "sources_json": "[]", "created_at": "2026-10-19T09:14:00Z"], library: model.library)
        container.mainContext.insert(draft)
        model.close(.study)
        XCTAssertEqual(model.editing?.body, "Half typed, not saved", "kept on the model")
        model.start(.readingABook)
        XCTAssertEqual(model.editing?.body, "Half typed, not saved")
        model.revealStudyColumn()
        XCTAssertEqual(model.editing?.body, "Half typed, not saved", "shown as it was")
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<NoteRevision>()), revisions, "no revision written")
        XCTAssertEqual(model.actions.draft(draft.uid)?.status, "pending", "no draft accepted")
    }

    func testALayoutsTilesAreKeptAndApplied() throws {
        let model = try makeModel()
        model.openBook(treatise)
        model.openBook(other, placement: .beside)
        model.splitTab(Tiles.Tab.study, beside: try XCTUnwrap(model.tiles.tile(holding: other.resource)).id, edge: .bottom)
        let setup = model.currentSetup
        XCTAssertEqual(setup.tiles?.signature, model.tiles.signature)
        let fresh = try makeModel(slot: 1)
        fresh.use(setup)
        XCTAssertEqual(fresh.tiles.signature, model.tiles.signature, "the same tiles, the same tabs where they were")
        XCTAssertTrue(fresh.openBooks.contains { $0.book == other })
    }

    func testEachWindowKeepsItsOwnTiles() throws {
        let first = try makeModel(slot: 0)
        first.openBook(treatise, placement: .beside)
        let second = try makeModel(slot: 1)
        second.showToday()
        first.saveTabs()
        second.saveTabs()
        let firstAgain = try makeModel(slot: 0)
        firstAgain.restoreTabs()
        let secondAgain = try makeModel(slot: 1)
        secondAgain.restoreTabs()
        XCTAssertEqual(firstAgain.tiles.signature, first.tiles.signature)
        XCTAssertEqual(secondAgain.tiles.signature, second.tiles.signature)
        XCTAssertNotEqual(firstAgain.tiles.signature, secondAgain.tiles.signature)
    }

    func testTabsFromBeforeTilesComeBackInOneTileWithNotesAtTheRight() throws {
        UserDefaults.standard.set([treatise.resource], forKey: "readingTabs")
        UserDefaults.standard.set(treatise.resource, forKey: "readingTabs.showing")
        UserDefaults.standard.set(0, forKey: "readingTabs.library")
        let model = try makeModel()
        model.restoreTabs()
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible, Tiles.Tab.library, treatise.resource], [Tiles.Tab.study]])
        XCTAssertEqual(model.tab, treatise)
    }

    // MARK: Codex, branch round 1

    func testNotesKeepsThePageOfTheWorkReadLast() throws {
        let model = try makeModel()
        model.openBook(treatise)
        XCTAssertEqual(model.currentBook?.book, treatise)
        model.selectTab(Tiles.Tab.study)  // clicked into Notes, in its own tile
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.study)
        XCTAssertEqual(model.currentBook?.book, treatise, "Notes still shows This page of the book")
        model.selectTab(Tiles.Tab.bible)
        model.selectTab(Tiles.Tab.study)
        XCTAssertNil(model.currentBook, "the Bible read last: This chapter")
    }

    func testAPassageWithTheBibleBehindOrClosedBringsItForward() throws {
        let model = try makeModel()
        model.openBook(treatise)
        XCTAssertFalse(model.bibleOnScreen, "the book in front of the Bible's tile")
        model.show(PassageRef(book: "Example", chapter: 1, verse: 2))
        XCTAssertTrue(model.bibleOnScreen)
        model.close(.bible)
        model.jump(to: .init(book: "Example", chapter: 1))
        XCTAssertTrue(model.bibleOpen && model.bibleOnScreen, "closed: opened again")
        // ⌘K with books alone (a relaunch never built the Bible's page): its title comes first.
        model.close(.bible)
        model.select(.book(treatise))
        model.pickPassage(fromKeyboard: true)
        XCTAssertTrue(model.bibleOnScreen)
    }

    func testALayoutKeepsTheFirstBibleTabsOwnBible() throws {
        let model = try makeModel()
        model.openBibleTab("bsb-made-up")
        XCTAssertEqual(model.readerOptions.bible, "bsb-made-up")
        let setup = model.currentSetup
        XCTAssertEqual(setup.bible, "", "the first tab's NASB95, not the tab in front")
        let fresh = try makeModel(slot: 1)
        fresh.use(setup)
        XCTAssertEqual(fresh.bible(of: .bible), AppModel.studyBible)
        XCTAssertEqual(fresh.currentReaderTab, .bibleTab("bsb-made-up"))
        XCTAssertEqual(fresh.readerOptions.bible, "bsb-made-up")
        // Applied in a window reading another Bible's tab: that tab isn't renamed.
        let other = try makeModel(slot: 2)
        other.openBibleTab("second-made-up")
        other.use(setup)
        XCTAssertTrue(other.bibleTabs.contains("second-made-up"))
        XCTAssertFalse(other.bibleTabs.contains(AppModel.studyBible))
        XCTAssertEqual(other.bible(of: .bible), AppModel.studyBible)
    }

    func testAStartingPointOpensOnlyTheBooksItShows() throws {
        let model = try makeModel()
        for id in [treatise, other] {
            model.rememberPlace(of: id, page: try XCTUnwrap(model.shelf.firstPage(id)), paragraph: 1, force: true)
        }
        XCTAssertTrue(model.openBooks.isEmpty)
        model.start(.bibleAndNotes)
        XCTAssertTrue(model.openBooks.isEmpty, "no book opened for a layout without one")
        XCTAssertFalse(model.tiles.allTabs.contains { Reading.BookID(resource: $0) != nil })
        model.start(.readingABook)
        XCTAssertEqual(model.openBooks.count, 1, "the one book read last")
        // "Commentary" in a starting point is the commentary's tab linked to the Bible, as the head's
        // Commentary opens it, never its work tab (lane Every tab, E3).
        model.start(.bibleCommentaryNotes)
        XCTAssertEqual(model.besideTabs.ids, [AppModel.usualCommentary])
        XCTAssertTrue(model.besideOpen)
        XCTAssertFalse(model.tiles.allTabs.contains { $0.hasPrefix("commentary:") })
    }

    func testBooksBesideTheTextFromBeforeTilesBecomeTiles() throws {
        let column = "book:" + treatise.resource
        let model = try makeModel()
        model.besideTabs = BesideTabs(tabs: [.init(id: column, linked: true)], shown: [column])
        model.restoreTabs()
        XCTAssertFalse(model.besideTabs.ids.contains(column), "out of the column beside the text")
        let bookTile = try XCTUnwrap(model.tiles.tile(holding: treatise.resource))
        XCTAssertNotEqual(bookTile.id, model.tiles.tile(holding: Tiles.Tab.bible)?.id, "a tile of its own")
        // And opened beside the text from anywhere (Claude's beside op, a menu): a tile too.
        model.close(.book(treatise))
        model.openBesideTab(column)
        XCTAssertFalse(model.besideTabs.ids.contains(column))
        XCTAssertTrue(model.tiles.contains(treatise.resource))
    }

    // MARK: Codex, branch round 2 (with the iPhone's tab bar, decision 117)

    func testTheIPhonesBrowseKeepsMemoryAcrossItsTabs() throws {
        let model = try makeModel()
        model.phoneTab = .browse
        model.showMemory()
        XCTAssertEqual(model.phoneTab, .browse)
        XCTAssertTrue(model.browseHolds(Tiles.Tab.memory))
        for tab in [PhoneTab.notes, .library, .today, .bible, .tabs, .browse] {
            model.phoneTab = tab
            XCTAssertEqual(model.phoneTab, tab, "each tab reads back as itself")
            XCTAssertTrue(model.browseHolds(Tiles.Tab.memory), "Memory (and its half-typed answer) still pushed after \(tab)")
        }
        model.leaveBrowsePage(Tiles.Tab.memory)  // its Back
        XCTAssertFalse(model.browseHolds(Tiles.Tab.memory))
    }

    func testTheIPhonesBibleTabReadsBackAsTheBibleFromALibraryAlone() throws {
        let model = try makeModel()
        let library = Tiles.Tile(tabs: [Tiles.Tab.library])
        model.tiles = Tiles(root: .split(.columns, [.leaf(library), .leaf(Tiles.Tile(tabs: [Tiles.Tab.study]))]), active: library.id)
        model.tiles.activate(library.id)  // read last too
        XCTAssertEqual(model.phoneTab, .library)
        model.phoneTab = .bible
        XCTAssertEqual(model.phoneTab, .bible)
        XCTAssertTrue(model.bibleOnScreen, "the Bible's tab, opened")
    }

    func testThePickerOnTheIPhoneNeedsTheBibleOnItsOnePage() throws {
        let model = try makeModel()
        model.openBook(treatise, placement: .beside)
        model.select(.book(treatise))
        XCTAssertTrue(model.bibleOnScreen, "in front of its own tile")
        XCTAssertTrue(model.bibleShown(onPhone: false))
        XCTAssertFalse(model.bibleShown(onPhone: true), "the iPhone shows the book alone")
        // Codex, round 3: the Bible read last, but Prayer on the iPhone's screen (Browse).
        model.select(.bible)
        XCTAssertTrue(model.bibleShown(onPhone: true))
        model.showPrayer()
        XCTAssertEqual(model.phoneTab, .browse)
        XCTAssertFalse(model.bibleShown(onPhone: true), "Browse is on the screen, not the Bible")
    }

    func testABookBesideTheTextKeepsItsLinkAndPlaceAsATile() throws {
        let darby = Reading.BookID(kind: .commentary, id: "darby-made-up")
        let column = "book:" + darby.resource
        let model = try makeModel()
        XCTAssertTrue(model.shelf.follows(darby), "a commentary follows by default")
        model.besideTabs = BesideTabs(tabs: [.init(id: column, linked: false)], shown: [column])
        model.restoreTabs()
        let session = try XCTUnwrap(model.openBooks.first { $0.book == darby })
        XCTAssertFalse(session.linked, "unlinked beside the text, unlinked in its tile")
        XCTAssertTrue(model.tiles.contains(darby.resource))
    }

    func testClaudesBesideOpOnAnOpenBookChangesItsLinkOrSkips() throws {
        let model = try makeModel()
        func run(_ ops: [[String: Any]]) -> ClaudeOps.Report {
            ClaudeOps.run(["id": "tiles", "model": "claude-opus-5-5", "request": "a book beside the Bible", "dryRun": false, "ops": ops],
                          name: "test", model: model)
        }
        XCTAssertEqual(run([["op": "beside", "tab": treatise.resource]]).outcomes.map(\.status), ["did"])
        XCTAssertTrue(model.tiles.contains(treatise.resource), "a tile, not a tab beside the text")
        let session = try XCTUnwrap(model.openBooks.first { $0.book == treatise })
        let other = !session.linked
        let tiles = model.tiles.signature
        XCTAssertEqual(run([["op": "beside", "tab": treatise.resource, "linked": other]]).outcomes.map(\.status), ["did"])
        XCTAssertEqual(session.linked, other)
        XCTAssertEqual(model.tiles.signature, tiles, "changed in place: no tile opened again")
        XCTAssertEqual(run([["op": "beside", "tab": treatise.resource, "linked": other]]).outcomes.map(\.status), ["skip"], "so already")
    }

    func testAClosedLayoutIsntKeptAgainForSizesOnly() throws {
        let model = try makeModel()
        XCTAssertNotNil(try model.actions.keepClosedLayout(model.currentSetup, device: "Mac", deviceID: "test-mac"))
        model.tiles.resize(path: [], shares: [0.5, 0.5])
        XCTAssertNil(try model.actions.keepClosedLayout(model.currentSetup, device: "Mac", deviceID: "test-mac"), "a line dragged")
        model.openBook(treatise, placement: .beside)
        XCTAssertNotNil(try model.actions.keepClosedLayout(model.currentSetup, device: "Mac", deviceID: "test-mac"), "a tile added")
    }

    // MARK: Lane tabs-fixes

    /// A starting point keeps the tabs it doesn't hold, behind its first reading tile, and says
    /// where: a page's tabs, Today, Prayer and Memory too (walk TILES-8, CRAWL-TILES-5: it closed
    /// them without a word). What the layout decides still goes: Notes, the column's tabs.
    func testAStartingPointKeepsAPagesTabsBehindAndSaysWhere() throws {
        let model = try makeModel()
        model.openPage(.search)
        model.openPage(.clippings)
        model.showingToday = true
        model.start(.readingABook)
        for id in [TabPage.search.id, TabPage.clippings.id, Tiles.Tab.today] {
            XCTAssertTrue(model.tiles.contains(id), "\(id) kept")
        }
        let reading = try XCTUnwrap(model.tiles.tile(holding: TabPage.search.id))
        XCTAssertTrue(reading.tabs.contains(Tiles.Tab.library), "behind the layout's reading tile")
        XCTAssertEqual(reading.front, Tiles.Tab.library, "the layout's own tab in front")
        let message = try XCTUnwrap(model.message)
        XCTAssertTrue(message.contains("tabs are kept behind"), message)
        // Two Books Side by Side holds no Notes: Notes goes (the layout's choice), the pages stay.
        model.start(.twoBooks)
        XCTAssertFalse(model.tiles.contains(Tiles.Tab.study))
        XCTAssertTrue(model.tiles.contains(TabPage.search.id))
        // The column's tab is the layout's: Bible and Notes takes the commentary away.
        model.start(.bibleCommentaryNotes)
        model.start(.bibleAndNotes)
        XCTAssertFalse(model.tiles.allTabs.contains { if case .page(.column)? = ReaderTab(id: $0) { true } else { false } })
    }

    /// Two Books Side by Side puts the Library once, in the tile that lacks a book, and asks for the
    /// books it lacks (walk TILES-9, CRAWL-TILES-4: with none read, one tile [Library, Bible] and
    /// "Arranged" said nothing more).
    func testTwoBooksSideBySideAsksForTheBooksItLacks() throws {
        let model = try makeModel()
        model.start(.twoBooks)
        XCTAssertEqual(model.tiles.allTabs.filter { $0 == Tiles.Tab.library }.count, 1)
        XCTAssertEqual(model.tiles.activeFront, Tiles.Tab.library)
        XCTAssertTrue(try XCTUnwrap(model.message).contains("Open a book from the Library, then another"), model.message ?? "")
        model.rememberPlace(of: treatise, page: try XCTUnwrap(model.shelf.firstPage(treatise)), paragraph: 1, force: true)
        model.start(.twoBooks)
        XCTAssertEqual(model.tiles.tiles.map(\.front), [treatise.resource, Tiles.Tab.library])
        XCTAssertTrue(try XCTUnwrap(model.message).contains("Open the second book from the Library"), model.message ?? "")
    }

    /// A layout's summary counts its tiles and tabs (walk TILES-13: two tiles of nine tabs read
    /// "The text alone").
    func testALayoutsSummaryCountsItsTilesAndTabs() throws {
        let model = try makeModel()
        model.openPage(.search)
        let summary = model.currentSetup.summary(name: { $0 })
        XCTAssertTrue(summary.hasPrefix("2 tiles, 3 tabs"), summary)
        XCTAssertNotEqual(summary, "The text alone")
    }

    /// Manage Layouts… opens Ready for Sunday at its Layouts (GAP-MENUS-10, CRAWL-TILES-6).
    func testManageLayoutsOpensReadyForSundayAtItsLayouts() throws {
        let model = try makeModel()
        let other = try makeModel(slot: 1)
        ManageLayouts.open(model)
        XCTAssertTrue(model.showingReadiness)
        XCTAssertTrue(ManageLayouts.lands(in: model), "the page scrolls to its Layouts as it opens")
        XCTAssertFalse(ManageLayouts.lands(in: other), "another window's Ready for Sunday stays where it is")
        ManageLayouts.pending = nil
    }

    /// Undo Close Tab puts a tab back in the tile it was in, at its place, or in a tile of its own
    /// where its tile stood (lane tabs-fixes; GAP-MENUS-7: the Bible came back second, after the
    /// front tab; CRAWL-TILES-15: a tile's only tab came back in the other tile).
    func testUndoCloseTabPutsATabBackInItsTileAtItsPlace() throws {
        let model = try makeModel()
        model.openBook(treatise)
        model.openBook(other)
        let reading = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.bible)).id
        let notes = try XCTUnwrap(model.tiles.tile(holding: Tiles.Tab.study)).id
        XCTAssertEqual(model.tiles.tiles.first { $0.id == reading }?.tabs, [Tiles.Tab.bible, treatise.resource, other.resource])
        // A work from the middle of the strip, Notes active when it comes back.
        model.close(.book(treatise))
        model.tiles.activate(notes)
        model.undoCloseTab()
        XCTAssertEqual(model.tiles.tiles.first { $0.id == reading }?.tabs, [Tiles.Tab.bible, treatise.resource, other.resource])
        XCTAssertEqual(model.tiles.activeFront, treatise.resource)
        // The Bible, first in its strip, back first.
        model.select(.book(other))
        model.close(.bible)
        model.undoCloseTab()
        XCTAssertEqual(model.tiles.tiles.first { $0.id == reading }?.tabs, [Tiles.Tab.bible, treatise.resource, other.resource])
        // A tile's only tab: back in a tile of its own where its tile stood.
        model.splitTab(other.resource, beside: reading, edge: .right)
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible, treatise.resource], [other.resource], [Tiles.Tab.study]])
        model.close(.book(other))
        XCTAssertEqual(model.tiles.tiles.count, 2)
        model.undoCloseTab()
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible, treatise.resource], [other.resource], [Tiles.Tab.study]])
    }

    /// A work moved to a new window and closed there stays closed when that window is restored as
    /// the first at launch (lane tabs-fixes; the tab-drop-zones review: StudyWindows' first-window
    /// fallback reopened it from the window's place). A work not closed there still comes back.
    func testAWorkClosedInTheWindowItWentToStaysClosedAfterARelaunch() throws {
        let first = try makeModel()
        first.openBook(treatise)
        first.openBook(other)
        let sent = first.windowPlace(taking: treatise.resource)
        first.leftForNewWindow(treatise.resource)
        let kept = first.windowPlace(taking: other.resource)
        first.leftForNewWindow(other.resource)
        let second = try makeModel(slot: 1)
        second.openArrived(sent)
        second.openArrived(kept)
        XCTAssertTrue(second.tiles.contains(treatise.resource))
        second.close(.book(treatise))
        // Relaunched, the second window restored as the first: its place's work opened again only
        // if it wasn't closed there (StudyWindows' fallback, its page and paragraph let go).
        let again = try makeModel()
        again.restoreTabs()
        for place in [sent, kept] where !again.tiles.contains(place.tab ?? "") {
            var saved = place
            saved.page = nil
            saved.paragraph = nil
            again.openArrived(saved)
        }
        XCTAssertFalse(again.tiles.contains(treatise.resource), "closed in the window it went to: stays closed")
        XCTAssertTrue(again.tiles.contains(other.resource), "not closed: back")
        // The list is the model's own defaults (a test's suite here), never the app's standard ones.
        XCTAssertNotNil(defaults.stringArray(forKey: "readingTabs.closedArrivals"))
        XCTAssertNil(UserDefaults.standard.stringArray(forKey: "readingTabs.closedArrivals"))
        // Closed and brought back by Undo Close Tab: open again, so it comes back after a relaunch.
        let third = try makeModel(slot: 2)
        var arrived = sent
        arrived.token = "undo-" + UUID().uuidString
        third.openArrived(arrived)
        third.close(.book(treatise))
        third.undoCloseTab()
        XCTAssertTrue(third.tiles.contains(treatise.resource))
        let relaunched = try makeModel()
        relaunched.restoreTabs()
        XCTAssertFalse(relaunched.tiles.contains(treatise.resource))
        var fallback = arrived
        fallback.page = nil
        fallback.paragraph = nil
        relaunched.openArrived(fallback)
        XCTAssertTrue(relaunched.tiles.contains(treatise.resource), "undone, so open again after a relaunch")
    }

    /// A saved layout says where the tabs it doesn't hold were kept, as a starting point does (the
    /// branch review of lane tabs-fixes).
    func testASavedLayoutSaysWhereItKeptTheOtherTabs() throws {
        let model = try makeModel()
        let plain = try model.actions.saveArrangement(model.currentSetup, named: "Plain")
        model.openPage(.search)
        model.use(plain)
        let message = try XCTUnwrap(model.message)
        XCTAssertTrue(message.contains("kept behind"), message)
        XCTAssertTrue(model.tiles.contains(TabPage.search.id))
    }

    /// A starting point and the same layout saved count the tabs they kept the same way: those open
    /// before that the layout doesn't hold, not the Bibles, not Notes or the column's tabs (which
    /// the layout sets), still open (the branch review's round 2: a saved layout counted the
    /// commentary's tab it had put back).
    func testAStartingPointAndTheSameLayoutSavedSayTheSameKeptTabs() throws {
        let made = try makeModel(slot: 2)
        made.start(.bibleCommentaryNotes)
        let saved = try made.actions.saveArrangement(made.currentSetup, named: "Commentary desk")
        func window(_ slot: Int) throws -> AppModel {
            let model = try makeModel(slot: slot)
            model.start(.bibleCommentaryNotes)
            model.openPage(.search)
            return model
        }
        let started = try window(0)
        started.start(.bibleCommentaryNotes)
        let used = try window(1)
        used.use(saved)
        let a = try XCTUnwrap(started.message), b = try XCTUnwrap(used.message)
        XCTAssertTrue(a.contains("Your other tab is kept"), a)
        XCTAssertTrue(b.contains("Your other tab is kept"), b)
    }

    /// Manage Layouts…' landing belongs to the window that asked, once and briefly: a window gone
    /// or a while later, no page jumps (the branch review's round 2).
    func testManageLayoutsLandsOnlyBrieflyAndOnlyWhileItsWindowIsThere() throws {
        var model: AppModel? = try makeModel()
        ManageLayouts.open(model!)
        XCTAssertTrue(ManageLayouts.lands(in: model!))
        XCTAssertFalse(ManageLayouts.lands(in: model!, now: Date().addingTimeInterval(30)), "a while later")
        model = nil
        let next = try makeModel()
        XCTAssertFalse(ManageLayouts.lands(in: next), "its window gone")
    }

    // MARK: Lane old-findings

    /// A starting point's tiles are fitted to the room the window has: "Bible, Commentary and Notes"
    /// in the Mac's default window (its tiles about 1,090 points) gave Notes 272 of the 300 it needs,
    /// so Notes folded into the commentary's tile and two tiles showed. A saved layout's shares stay
    /// its own.
    func testAStartingPointFitsTheRoomSoEveryTileShows() throws {
        let model = try makeModel()
        model.tilesRoom = CGSize(width: 1090, height: 800)
        model.start(.bibleCommentaryNotes)
        XCTAssertEqual(model.tiles.tiles.count, 3)
        let shown = model.tiles.shown(in: model.tilesRoom)
        XCTAssertEqual(shown.tiles.count, 3, "the Bible, the commentary and Notes each in a tile of their own")
        XCTAssertEqual(shown.tile(holding: Tiles.Tab.study)?.tabs, [Tiles.Tab.study], "Notes folded into no other tile")
        let frames = model.tiles.frames(in: model.tilesRoom)
        for tile in model.tiles.tiles {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(frames[tile.id]).width, Tiles.minWidth(of: tile), "\(tile.tabs)")
        }
        // Before the window has its room, nothing to fit to: the starting point's own shares.
        let early = try makeModel(slot: 1)
        early.start(.bibleCommentaryNotes)
        for (have, want) in zip(early.tiles.root.shares ?? [], [0.42, 0.33, 0.25]) { XCTAssertEqual(have, want, accuracy: 0.001) }
        XCTAssertEqual(early.tiles.root.shares?.count, 3)
        // A layout he saved keeps the sizes he gave it, even ones that fold here.
        model.tiles = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [Tiles.Tab.bible])), .leaf(Tiles.Tile(tabs: [Tiles.Tab.study]))], [0.76, 0.24]))
        let saved = try model.actions.saveArrangement(model.currentSetup, named: "Thin notes")
        model.start(.bibleAndNotes)
        model.use(saved)
        let shares = try XCTUnwrap(model.tiles.root.shares)
        XCTAssertEqual(shares.count, 2)
        XCTAssertEqual(try XCTUnwrap(shares.first), 0.76, accuracy: 0.001, "a saved layout's shares are its own")
    }

    /// Undo Close Tab on the app model gives a tile its width back: Notes closed and brought back
    /// stood at half the Bible's tile, whatever the line between them had been dragged to (its tab
    /// opens in a new tile first, so the tiles before that are what's compared).
    func testUndoCloseTabGivesNotesItsWidthBack() throws {
        let model = try makeModel()
        model.tilesRoom = CGSize(width: 1200, height: 800)
        model.tiles = Tiles(root: .split(.columns, [.leaf(Tiles.Tile(tabs: [Tiles.Tab.bible])), .leaf(Tiles.Tile(tabs: [Tiles.Tab.study]))], [0.58, 0.42]))
        model.close(.study)
        XCTAssertEqual(model.tiles.tiles.count, 1)
        model.undoCloseTab()
        XCTAssertEqual(model.tiles.tiles.map(\.tabs), [[Tiles.Tab.bible], [Tiles.Tab.study]])
        var shares = try XCTUnwrap(model.tiles.root.shares)
        XCTAssertEqual(try XCTUnwrap(shares.first), 0.58, accuracy: 0.001, "the line where he had dragged it")
        // A window made narrower meanwhile: back as it was, then each tile its least.
        model.tiles.resize(path: [], shares: [0.5, 0.5])
        model.close(.study)
        model.tilesRoom = CGSize(width: 760, height: 800)
        model.undoCloseTab()
        shares = try XCTUnwrap(model.tiles.root.shares)
        XCTAssertEqual(model.tiles.shown(in: model.tilesRoom).tiles.count, 2, "both tiles keep their least")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(shares.first) * 759, 440 - 0.5)
    }
}
