import SwiftData
import XCTest

/// Lanes iphone-tabs-dock + iphone-tabs-reorder: always-visible 6-button iPhone bottom bar
/// (Today, Reader, Tabs, Notes, Library, Browse), free drag-and-drop tab ordering across Bibles,
/// commentaries, books, and sermons, optional sort-by-kind, and left/right swipeable tabs.
@MainActor
final class PhoneTabsDockTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
    }

    func makeModel(defaults: UserDefaults? = nil) -> AppModel {
        let suite = defaults ?? UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!
        let model = AppModel(library: library, context: container.mainContext, defaults: suite, keepsArchive: false)
        model.tiles = Tiles(root: .leaf(.init(tabs: [Tiles.Tab.bible])))
        model.phoneTab = .bible
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    func testPhoneBottomBarNeverMinimizesOnAnyTab() {
        XCTAssertEqual(PhoneTab.allCases, [.today, .bible, .tabs, .notes, .library, .browse])
        for tab in PhoneTab.allCases {
            XCTAssertFalse(PhoneTab.minimizes(tab), "bottom bar must stay visible on \(tab)")
        }
    }

    func testPhoneTabsDestinationRoundTripsAndClearsOnNavigation() {
        let model = makeModel()
        XCTAssertEqual(model.phoneTab, .bible)
        XCTAssertTrue(model.bibleShown(onPhone: true))

        // Open holistic Tabs from Reader.
        model.phoneTab = .tabs
        XCTAssertEqual(model.phoneTab, .tabs)
        XCTAssertTrue(model.showingPhoneTabs)
        XCTAssertFalse(model.bibleShown(onPhone: true), "Tabs screen hides the Bible on phone")
        XCTAssertTrue(model.bibleShown(onPhone: false), "Mac/iPad Bible visibility is untouched")

        // Jumping to a passage clears Tabs automatically.
        model.show(PassageRef(book: "Example", chapter: 1, verse: 1))
        XCTAssertFalse(model.showingPhoneTabs)
        XCTAssertEqual(model.phoneTab, .bible)

        // Visiting Tabs from Browse preserves pushed Memory state underneath.
        model.phoneTab = .browse
        model.showMemory()
        XCTAssertEqual(model.phoneTab, .browse)
        XCTAssertTrue(model.browseHolds(Tiles.Tab.memory))

        model.phoneTab = .tabs
        XCTAssertEqual(model.phoneTab, .tabs)
        XCTAssertTrue(model.browseHolds(Tiles.Tab.memory))

        model.phoneTab = .browse
        XCTAssertEqual(model.phoneTab, .browse)
        XCTAssertTrue(model.browseHolds(Tiles.Tab.memory))

        // Selecting a reading tab leaves Tabs and lands on Reader.
        model.phoneTab = .tabs
        model.select(.bible)
        XCTAssertFalse(model.showingPhoneTabs)
        XCTAssertEqual(model.phoneTab, .bible)

        // Opening Today or Library clears Tabs.
        model.phoneTab = .tabs
        model.showToday()
        XCTAssertFalse(model.showingPhoneTabs)
        XCTAssertEqual(model.phoneTab, .today)

        model.phoneTab = .tabs
        model.showFrontLibrary()
        XCTAssertFalse(model.showingPhoneTabs)
        XCTAssertEqual(model.phoneTab, .library)
    }

    /// w1-wave × iphone-tabs-dock: the notes column asked for while the Tabs screen shows (a note
    /// opened, a study run started or resumed, All notes) lands on Notes, not under Tabs.
    func testTheNotesColumnAskedForFromTheTabsScreenLeavesIt() {
        let model = makeModel()
        model.phoneTab = .notes
        model.phoneTab = .tabs
        XCTAssertEqual(model.phoneTab, .tabs)
        model.column = .detail  // what open(_:), showAllNotes and StudyWorkflows' resume set
        XCTAssertFalse(model.showingPhoneTabs)
        XCTAssertEqual(model.phoneTab, .notes)

        model.phoneTab = .tabs
        _ = model.showAllNotes()
        XCTAssertEqual(model.phoneTab, .notes)

        model.phoneTab = .tabs
        model.column = .sidebar
        XCTAssertEqual(model.phoneTab, .browse)
    }

    func testFreeDragAndDropOrderAllowsAnyMixOfBiblesCommentariesBooksAndSermons() {
        let commentary = ReaderTab.book(Reading.BookID(kind: .commentary, id: "henry"))
        let classic = ReaderTab.book(Reading.BookID(kind: .classic, id: "orthodoxy"))
        let secondBible = ReaderTab.bibleTab("BSB")
        let sermon = ReaderTab.sermon(Reading.PageID(book: Reading.BookID(kind: .sermons, id: "spurgeon"), key: "1", number: 1))

        let open: [ReaderTab] = [.today, .bible, secondBible, commentary, .library, classic, sermon, .study]

        // Default order is flat strip order (no forced silos), excluding non-reading tabs.
        XCTAssertEqual(PhoneTabsLayout.ordered(open), [.bible, secondBible, commentary, classic, sermon])

        // Drag commentary right before the primary Bible, and book right between the two Bibles.
        let order1 = PhoneTabsLayout.reordered(tabs: open, customOrder: [], moving: commentary.id, to: ReaderTab.bible.id)
        XCTAssertEqual(PhoneTabsLayout.ordered(open, customOrder: order1), [commentary, .bible, secondBible, classic, sermon])

        let order2 = PhoneTabsLayout.reordered(tabs: open, customOrder: order1, moving: classic.id, to: secondBible.id)
        XCTAssertEqual(PhoneTabsLayout.ordered(open, customOrder: order2), [commentary, .bible, classic, secondBible, sermon])

        // Left/right swipe stepping follows exact custom drag-and-drop order.
        XCTAssertEqual(PhoneTabsLayout.adjacent(to: .bible, in: open, customOrder: order2, step: -1), commentary)
        XCTAssertEqual(PhoneTabsLayout.adjacent(to: .bible, in: open, customOrder: order2, step: 1), classic)
        XCTAssertEqual(PhoneTabsLayout.adjacent(to: classic, in: open, customOrder: order2, step: 1), secondBible)
        XCTAssertNil(PhoneTabsLayout.adjacent(to: commentary, in: open, customOrder: order2, step: -1))
        XCTAssertNil(PhoneTabsLayout.adjacent(to: sermon, in: open, customOrder: order2, step: 1))
    }

    func testAppModelPersistsCustomPhoneTabOrderAndSupportsOptionalSortByKind() {
        let suite = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")!
        let model = makeModel(defaults: suite)
        let commentary = ReaderTab.book(Reading.BookID(kind: .commentary, id: "henry"))
        let classic = ReaderTab.book(Reading.BookID(kind: .classic, id: "orthodoxy"))
        let secondBible = ReaderTab.bibleTab("BSB")

        model.tiles = Tiles(root: .leaf(.init(tabs: [Tiles.Tab.bible, classic.id, commentary.id, secondBible.id])))
        XCTAssertEqual(model.phoneReadingTabs, [.bible, classic, commentary, secondBible])

        // Drag commentary first, ahead of Bible.
        model.reorderPhoneTab(commentary.id, to: ReaderTab.bible.id)
        XCTAssertEqual(model.phoneReadingTabs, [commentary, .bible, classic, secondBible])
        XCTAssertEqual(suite.stringArray(forKey: PhoneTabsLayout.orderKey), [commentary.id, ReaderTab.bible.id, classic.id, secondBible.id])

        // Reloading a fresh model with the same defaults restores the custom order.
        let reloaded = makeModel(defaults: suite)
        reloaded.tiles = Tiles(root: .leaf(.init(tabs: [Tiles.Tab.bible, classic.id, commentary.id, secondBible.id])))
        XCTAssertEqual(reloaded.phoneReadingTabs, [commentary, .bible, classic, secondBible])

        // Optional one-tap sort by kind puts Bibles → Commentaries → Books → Sermons.
        reloaded.sortPhoneTabsByKind()
        XCTAssertEqual(reloaded.phoneReadingTabs, [.bible, secondBible, commentary, classic])

        // Pruning a closed tab removes its id while preserving remaining order.
        reloaded.prunePhoneTabOrder(commentary.id)
        XCTAssertEqual(reloaded.phoneTabOrder, [ReaderTab.bible.id, secondBible.id, classic.id])
    }

    /// One count for each drag that leaves a new order (`phone.tabs.reorder`), however many cards
    /// it passed over on the way; none for a card put back where it was. The row holds no tab.
    func testADragThatLeavesANewOrderCountsOnceAndOnePutBackCountsNothing() async throws {
        let usage = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let writer = FeatureUseRecorder(container: usage, deviceID: "phone-a", deviceKind: "iphone",
                                        timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        FeatureUse.recorder = writer
        defer { FeatureUse.recorder = nil }
        func counts() throws -> [FeatureUse] {
            try ModelContext(usage).fetch(FetchDescriptor<FeatureUse>()).filter { $0.featureID != FeatureUse.countingStartID }
        }
        let model = makeModel()
        let commentary = ReaderTab.book(Reading.BookID(kind: .commentary, id: "henry"))
        let classic = ReaderTab.book(Reading.BookID(kind: .classic, id: "orthodoxy"))
        model.tiles = Tiles(root: .leaf(.init(tabs: [Tiles.Tab.bible, classic.id, commentary.id])))

        // Carried over two cards and back to its own place: the order is as it began.
        var before = model.phoneReadingTabs.map(\.id)
        model.reorderPhoneTab(commentary.id, to: classic.id)
        model.reorderPhoneTab(commentary.id, to: ReaderTab.bible.id)
        model.reorderPhoneTab(commentary.id, to: classic.id)
        XCTAssertEqual(model.phoneReadingTabs.map(\.id), before)
        XCTAssertFalse(model.finishPhoneTabReorder(from: before))
        try await writer.flush()
        XCTAssertTrue(try counts().isEmpty)

        // Carried over two cards and let go first: one reorder, though the cards moved twice.
        before = model.phoneReadingTabs.map(\.id)
        model.reorderPhoneTab(commentary.id, to: classic.id)
        model.reorderPhoneTab(commentary.id, to: ReaderTab.bible.id)
        XCTAssertEqual(model.phoneReadingTabs, [commentary, .bible, classic])
        XCTAssertTrue(model.finishPhoneTabReorder(from: before))
        try await writer.flush()
        let rows = try counts()
        XCTAssertEqual(rows.map(\.featureID), ["phone.tabs.reorder"])
        XCTAssertEqual(rows.first?.count, 1)
        XCTAssertEqual(rows.first?.deviceKind, "iphone")
        XCTAssertFalse(rows.contains { $0.uid.contains("henry") || $0.uid.contains("orthodoxy") })
    }

    /// The card's Move Up and Move Down (lane iphone-tabs-reorder, after its integrator review): the
    /// way to reorder without a drag.
    func testMoveUpAndMoveDownSwapWithTheNeighbourAcrossKindsAndEachCountOnce() async throws {
        let usage = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let writer = FeatureUseRecorder(container: usage, deviceID: "phone-a", deviceKind: "iphone",
                                        timeZone: TimeZone(identifier: "America/Los_Angeles")!)
        FeatureUse.recorder = writer
        defer { FeatureUse.recorder = nil }
        func reorders() throws -> [Int] {
            try ModelContext(usage).fetch(FetchDescriptor<FeatureUse>()).filter { $0.featureID == "phone.tabs.reorder" }.map(\.count)
        }
        let model = makeModel()
        let commentary = ReaderTab.book(Reading.BookID(kind: .commentary, id: "henry"))
        let classic = ReaderTab.book(Reading.BookID(kind: .classic, id: "orthodoxy"))
        model.tiles = Tiles(root: .leaf(.init(tabs: [Tiles.Tab.bible, classic.id, commentary.id])))

        // The first card has no Move Up and the last no Move Down; asking anyway changes and counts nothing.
        XCTAssertNil(model.phoneTabNeighbour(of: .bible, step: -1))
        XCTAssertEqual(model.phoneTabNeighbour(of: .bible, step: 1), classic)
        XCTAssertEqual(model.phoneTabNeighbour(of: commentary, step: -1), classic)
        XCTAssertNil(model.phoneTabNeighbour(of: commentary, step: 1))
        XCTAssertFalse(model.movePhoneTab(.bible, by: -1))
        XCTAssertFalse(model.movePhoneTab(commentary, by: 1))
        XCTAssertEqual(model.phoneReadingTabs, [.bible, classic, commentary])
        try await writer.flush()
        XCTAssertEqual(try reorders(), [])

        // Move Up: the commentary changes places with the book before it. One move, one count.
        XCTAssertTrue(model.movePhoneTab(commentary, by: -1))
        XCTAssertEqual(model.phoneReadingTabs, [.bible, commentary, classic])
        try await writer.flush()
        XCTAssertEqual(try reorders(), [1])

        // Move Down: the Bible changes places with the commentary after it, and is kept as a drag's order is.
        XCTAssertTrue(model.movePhoneTab(.bible, by: 1))
        XCTAssertEqual(model.phoneReadingTabs, [commentary, .bible, classic])
        XCTAssertEqual(model.phoneTabOrder, [commentary.id, ReaderTab.bible.id, classic.id])
        try await writer.flush()
        XCTAssertEqual(try reorders(), [2])
        XCTAssertNil(model.phoneTabNeighbour(of: commentary, step: -1))
        XCTAssertEqual(model.phoneTabNeighbour(of: classic, step: -1), .bible)
    }

    func testKindLabelsAndGroupedSortIncludeSermonsAndOtherBooks() {
        let commentary = ReaderTab.book(Reading.BookID(kind: .commentary, id: "henry"))
        let vaultBook = ReaderTab.book(Reading.BookID(kind: .vault, id: "keller-prayer"))
        let otherBook = ReaderTab.book(Reading.BookID(kind: .otherBook, id: "tobit-douay"))
        let singleSermon = ReaderTab.sermon(Reading.PageID(book: Reading.BookID(kind: .sermons, id: "spurgeon"), key: "1", number: 1))

        XCTAssertEqual(PhoneTabsLayout.kindLabel(of: .bible), "Bible")
        XCTAssertEqual(PhoneTabsLayout.kindLabel(of: commentary), "Commentary")
        XCTAssertEqual(PhoneTabsLayout.kindLabel(of: vaultBook), "Book")
        XCTAssertEqual(PhoneTabsLayout.kindLabel(of: otherBook), "Book")
        XCTAssertEqual(PhoneTabsLayout.kindLabel(of: singleSermon), "Sermon")

        let sorted = PhoneTabsLayout.grouped([singleSermon, otherBook, commentary, vaultBook, .bible])
        XCTAssertEqual(sorted, [.bible, commentary, otherBook, vaultBook, singleSermon])
    }

    func testPagerWindowOnlyMaterializesActiveAndImmediateNeighbors() {
        XCTAssertTrue(PhoneTabsLayout.shouldRenderPage(at: 4, active: 5))
        XCTAssertTrue(PhoneTabsLayout.shouldRenderPage(at: 5, active: 5))
        XCTAssertTrue(PhoneTabsLayout.shouldRenderPage(at: 6, active: 5))
        XCTAssertFalse(PhoneTabsLayout.shouldRenderPage(at: 3, active: 5))
        XCTAssertFalse(PhoneTabsLayout.shouldRenderPage(at: 7, active: 5))
    }
}
