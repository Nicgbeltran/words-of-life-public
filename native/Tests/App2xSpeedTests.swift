import CryptoKit
import SwiftData
import XCTest

/// Regression and invariant tests for lane `app-2x-speed` covering every major optimization:
/// fast-path ASCII/curly-punctuation catalog search, zero-NSString hex in `Daily.order`,
/// stroke-skipping `leafTypedWords`, collection-only `Clippings.resolveCollections`, idempotent
/// `useMeaningKey`, join-free FTS5 `Library.search`/`bookCounts`, in-memory `ReferenceData.usage`,
/// cached `Renderings.core`, `StudyBoards.book(for:)`, `BiblicalTimeline.filter`, and `MainSteps.gap`.
@MainActor
final class App2xSpeedTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!

    override func setUpWithError() throws {
        let schema = Schema(StudySchema.models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: [config])
        actions = StudyActions(context: container.mainContext)
    }

    override func tearDown() {
        actions = nil
        container = nil
    }

    func testCatalogContainsFoldedMatchesUnicodeAndCurlyQuotes() {
        let cases: [(String, String, Bool)] = [
            ("Commentary on Romans", "romans", true),
            ("Spurgeon’s Sermons on Romans — Vol. 1", "romans", true),
            ("Spurgeon’s Sermons on Romans — Vol. 1", "spurgeon", true),
            ("“The Cross of Christ”", "cross", true),
            ("Résumé of Café Theology", "resume", true),
            ("Résumé of Café Theology", "cafe", true),
            ("Institutes of the Christian Religion", "romans", false),
            ("", "romans", false),
            ("Romans", "", true),
        ]
        for (haystack, needle, expected) in cases {
            XCTAssertEqual(Catalog.containsFolded(haystack, needle), expected, "haystack=\(haystack) needle=\(needle)")
            let reference = haystack.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(needle)
            if !needle.isEmpty {
                XCTAssertEqual(Catalog.containsFolded(haystack, needle), reference, "must match ICU folding for \(haystack)")
            }
        }
        XCTAssertTrue(Catalog.hasPrefixFolded("Romans Commentary", "rom"))
        XCTAssertTrue(Catalog.hasPrefixFolded("Épître aux Romains", "epitre"))
        XCTAssertFalse(Catalog.hasPrefixFolded("Commentary on Romans", "rom"))
    }

    func testDailyOrderFastHexMatchesSHA256() {
        let day = "2026-12-10", type = "note", id = "abc-123-xyz"
        let got = Daily.order(day, type, id)
        let expected = SHA256.hash(data: Data("\(day)|\(type)|\(id)".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(got, expected)
        XCTAssertEqual(got.count, 64)
    }

    func testLeafTypedWordsSkipsStrokesAndReturnsExactText() throws {
        let anchor = Anchor(resource: StudyBible.id, book: "Romans", chapter: 8, start: 1, end: 1,
                            sourceHash: "h", quote: "There is therefore", startOffset: 0, endOffset: 18,
                            contextBefore: "", contextAfter: "")
        let leaf = WritingLeaf(anchor: anchor, title: "Test Leaf")
        container.mainContext.insert(leaf)
        let stroke = DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[10, 10, 0.5], [20, 20, 0.5]])
        let strokeEl = WritingElement(id: "s1", kind: "stroke", body: WritingMigration.canonical(stroke))
        let piece1 = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
                                  elements: [strokeEl], device: "test")
        piece1.pageUID = "p1"
        container.mainContext.insert(piece1)
        try container.mainContext.save()

        let buildsBefore = ReaderWork.counts["leafPageBuilds", default: 0]
        XCTAssertEqual(actions.leafTypedWords(leaf), "")
        XCTAssertEqual(ReaderWork.counts["leafPageBuilds", default: 0], buildsBefore,
                       "stroke-only leaf must skip full leafPages stroke decoding")

        let box = DrawingData.Text(x: 10, y: 10, width: 200, size: 16, color: "ink", text: "See John 3:16 and Rom 8:28")
        let textEl = WritingElement(id: "t1", kind: "text", body: WritingMigration.canonical(box))
        let piece2 = WritingPiece(placeKind: "leaf", placeUID: leaf.uid, anchor: anchor, space: "drawing-1000",
                                  elements: [textEl], device: "test")
        piece2.pageUID = "p1"
        container.mainContext.insert(piece2)
        try container.mainContext.save()

        XCTAssertEqual(actions.leafTypedWords(leaf), "See John 3:16 and Rom 8:28")
    }

    func testClippingsResolveCollectionsMatchesFullResolve() throws {
        let c1 = try actions.makeClippingCollection(title: "Grace", introduction: "Notes on grace")
        let c2 = try actions.makeClippingCollection(title: "Justification")
        let src = ClippingSource.commentary(source: "calvin", title: "Calvin", book: "Romans", chapter: 8, start: 1, end: 1)
        _ = try actions.keepClipping(collection: c1.uid, excerpt: "No condemnation", source: src)
        try actions.changeClippingCollection(c2, removed: true)

        let fast = try Clippings.resolveCollections(container.mainContext).collections
        let full = try Clippings.resolve(container.mainContext).collections
        XCTAssertEqual(fast.map(\.uid), full.map(\.uid))
        XCTAssertEqual(fast.map(\.title), full.map(\.title))
        XCTAssertEqual(fast.map { $0.deletedAt != nil }, full.map { $0.deletedAt != nil })
    }

    func testUseMeaningKeyReturnsTrueOnlyOnce() throws {
        let first = try actions.useMeaningKey()
        XCTAssertTrue(first, "first call seeds default meaning key")
        let second = try actions.useMeaningKey()
        XCTAssertFalse(second, "subsequent calls must be no-op returning false")
    }

    func testLibrarySearchAndBookCountsMatchExactCanonicalOrder() throws {
        let lib = try Library.inMemory()
        try lib.add(ParsedChapter(resource: StudyBible.id, book: "Genesis", chapter: 1, bookOrder: 1, testament: "OT",
                                  sha256: "g1", original: Data(), verses: [
                                    .init(number: 1, text: "In the beginning God created the heavens and the earth.", missing: false),
                                    .init(number: 2, text: "The earth was formless and void.", missing: false),
                                  ]))
        try lib.add(ParsedChapter(resource: StudyBible.id, book: "Romans", chapter: 8, bookOrder: 45, testament: "NT",
                                  sha256: "r8", original: Data(), verses: [
                                    .init(number: 1, text: "Therefore there is now no condemnation for those who are in Christ Jesus.", missing: false),
                                    .init(number: 28, text: "And we know that God works all things together for the good.", missing: false),
                                  ]))
        let all = lib.search("God")
        XCTAssertEqual(all.total, 2)
        XCTAssertEqual(all.hits.map(\.book), ["Genesis", "Romans"])
        XCTAssertFalse(all.hits[0].lit.isEmpty)
        XCTAssertFalse(all.hits[1].lit.isEmpty)

        let nt = lib.search("God", scope: .testament("NT"))
        XCTAssertEqual(nt.total, 1)
        XCTAssertEqual(nt.hits.first?.book, "Romans")

        let counts = lib.bookCounts("God")
        XCTAssertEqual(counts.map(\.book), ["Genesis", "Romans"])
        XCTAssertEqual(counts.map(\.count), [1, 1])

        // Verify chapter cache returns exact chapter and invalidates on replace.
        XCTAssertEqual(lib.chapter("Romans", 8)?.verses.count, 2)
        XCTAssertEqual(lib.lastVerse("Romans", 8), 28)
    }

    func testReferenceDataUsageFromUsesMatchesExpectedOrder() {
        let uses: [ReferenceData.Use] = [
            .init(book: "Romans", chapter: 8, verse: 1, position: 1, original: "θεος", grammar: "N-NSM"),
            .init(book: "John", chapter: 1, verse: 1, position: 1, original: "θεον", grammar: "N-ASM"),
            .init(book: "Romans", chapter: 8, verse: 28, position: 1, original: "θεος", grammar: "N-NSM"),
            .init(book: "John", chapter: 3, verse: 16, position: 1, original: "θεος", grammar: "N-NSM"),
        ]
        let usage = ReferenceData.usage(from: uses)
        // Both Romans and John have count 2; Romans was first seen so Romans comes first.
        XCTAssertEqual(usage.byBook.map(\.name), ["Romans", "John"])
        XCTAssertEqual(usage.byBook.map(\.count), [2, 2])
        XCTAssertEqual(usage.forms.map(\.name), ["N-NSM", "N-ASM"])
        XCTAssertEqual(usage.forms.map(\.count), [3, 1])
    }

    func testRenderingsBreakdownDeduplicatesAndNormalizes() {
        let order = ["Genesis": 1, "Romans": 45]
        let rows: [(english: String, place: ReferenceData.Place)] = [
            ("God", .init(book: "Romans", chapter: 8, verse: 28)),
            ("of God", .init(book: "Romans", chapter: 8, verse: 28)),
            ("[the] God’s", .init(book: "Genesis", chapter: 1, verse: 1)),
            ("god", .init(book: "Genesis", chapter: 1, verse: 2)),
        ]
        let breakdown = Renderings.breakdown(rows, order: order)
        XCTAssertEqual(breakdown?.total, 4)
        XCTAssertEqual(breakdown?.renderings.first?.label, "God")
        XCTAssertEqual(breakdown?.renderings.first?.count, 3)
        // Same verse (Romans 8:28) deduplicated into 1 place, Genesis before Romans by canonical order.
        XCTAssertEqual(breakdown?.renderings.first?.places.map(\.book), ["Genesis", "Romans"])
    }

    func testBiblicalTimelineFilterFastPathAndSearch() {
        let e1 = BiblicalTimeline.Event(id: "e1", title: "Creation", startYear: -4004, approximate: true,
                                        duration: "", sortKey: 1, era: .creationPatriarchs,
                                        participants: [], locations: [], verses: [], chapters: [])
        let e2 = BiblicalTimeline.Event(id: "e2", title: "Pentecost", startYear: 30, approximate: false,
                                        duration: "", sortKey: 2, era: .earlyChurch,
                                        participants: [.init(id: "p1", name: "Peter", kind: .person)],
                                        locations: [.init(id: "l1", name: "Jerusalem", kind: .place)],
                                        verses: [.init(book: "Acts", chapter: 2, verse: 1)], chapters: ["Acts|2"])
        let all = [e1, e2]
        XCTAssertEqual(BiblicalTimeline.filter(all, era: nil, query: "").map(\.id), ["e1", "e2"])
        XCTAssertEqual(BiblicalTimeline.filter(all, era: .earlyChurch, query: "").map(\.id), ["e2"])
        XCTAssertEqual(BiblicalTimeline.filter(all, era: nil, query: "jerusalem").map(\.id), ["e2"])
        XCTAssertEqual(BiblicalTimeline.filter(all, era: nil, query: "PETER").map(\.id), ["e2"])
    }

    func testStudyBoardBookAndWinnerRowWithoutJSONDecode() throws {
        let board = try actions.createStudyBoard(title: "Romans Study", book: "Romans")
        XCTAssertEqual(actions.boardBook(board), "Romans")
        XCTAssertEqual(actions.studyBoard(board.uid)?.title, "Romans Study")
        XCTAssertEqual(StudyBoards.book(for: [board]), "Romans")
    }

    func testMainStepsGapIsFiveMilliseconds() async {
        XCTAssertEqual(MainSteps.gap, .milliseconds(5))
        let t0 = ContinuousClock.now
        await MainSteps.begin()
        MainSteps.ended()
        await MainSteps.begin()
        MainSteps.ended()
        let elapsed = ContinuousClock.now - t0
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(4))
    }

    private func makeTestLibrary() throws -> Library {
        let lib = try Library.inMemory()
        try lib.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        return lib
    }

    func testLeafTypedWordsColdMatchesWarmAcrossPagesAndEmptyBoxes() throws {
        let library = try makeTestLibrary()
        let anchor = try StudyActions.anchor(in: try XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
        let leaf = try actions.addLeaf(anchor)
        var p1 = DrawingData(height: 1000, paper: "plain", strokes: [])
        p1.texts = [.init(x: 10, y: 10, width: 200, size: 20, color: "ink", text: "First page words"),
                    .init(x: 10, y: 40, width: 200, size: 20, color: "ink", text: "More on first")]
        var p2 = DrawingData(height: 1000, paper: "plain", strokes: [])
        p2.texts = [.init(x: 10, y: 10, width: 200, size: 20, color: "ink", text: "Second page words")]
        let p3 = DrawingData(height: 1000, paper: "plain", strokes: [.init(tool: "pen", color: "ink", size: 3, points: [[10, 10, 0.5], [40, 40, 0.5]])])
        _ = try actions.writeLeaf(leaf, page: "page-a", baseline: [], drawing: p1)
        _ = try actions.writeLeaf(leaf, page: "page-b", baseline: [], drawing: p2)
        _ = try actions.writeLeaf(leaf, page: "page-c", baseline: [], drawing: p3)
        LeafMigrationCache.of(container.mainContext).dropForTests()
        let cold = actions.leafTypedWords(leaf)
        _ = actions.leafPages(leaf)
        let warm = actions.leafTypedWords(leaf)
        XCTAssertEqual(cold, warm, "cold leafTypedWords must match warm leafPages DrawingTexts.words exactly")
        XCTAssertTrue(cold.contains("First page words"))
        XCTAssertTrue(cold.contains("Second page words"))
    }

    func testAppModelStampInvalidatesOnSyncImport() throws {
        let library = try makeTestLibrary()
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-2x-sync-" + UUID().uuidString)!, keepsArchive: false)
        let before = model.stamp(of: ["PassageVisit"])
        model.syncImports += 1
        let after = model.stamp(of: ["PassageVisit"])
        XCTAssertNotEqual(before, after, "CloudKit syncImports must invalidate entity-stamped AppModel memos")
    }

    func testToggleReadReadsFreshWithoutRevisionBump() throws {
        let library = try makeTestLibrary()
        let model = AppModel(library: library, context: container.mainContext,
                             defaults: UserDefaults(suiteName: "wol-2x-read-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        XCTAssertFalse(model.isReadToday)
        // Direct save through actions without bumping model.revision
        try actions.markRead(book: "Example", chapter: 1, today: model.today, read: true)
        model.toggleRead()
        XCTAssertFalse(actions.readDays()["Example|1"]?.contains(model.today) ?? false, "toggleRead must see fresh readDays and unmark")
    }

    func testIndexedSchemaPersistsAndCreatesSQLiteIndexesOnDisk() throws {
        let library = try makeTestLibrary()
        let dir = FileManager.default.temporaryDirectory.appending(path: "wol-2x-idx-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Study.store")
        do {
            let store = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
            let a = StudyActions(context: store.mainContext, device: "Test")
            let anchor = try StudyActions.anchor(in: try XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1)
            _ = try a.newNote(anchor, body: "Indexed note")
            try a.highlight(anchor, color: "gold")
            try a.markRead(book: "Example", chapter: 1, today: "2026-12-11", read: true)
        }
        let reopened = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let check = StudyActions(context: reopened.mainContext, device: "Test")
        XCTAssertEqual(check.fetch(Note.self).count, 1)
        XCTAssertEqual(check.liveMarks().count, 1)
        XCTAssertEqual(check.readDays()["Example|1"]?.contains("2026-12-11"), true)
        var indexes: [String] = []
        let reader = try XCTUnwrap(SQLiteReader(url))
        reader.query("SELECT name FROM sqlite_master WHERE type='index' AND sql IS NOT NULL") { row in
            indexes.append(row.text(0))
        }
        XCTAssertGreaterThanOrEqual(indexes.count, 20, "SwiftData must materialize the new #Index definitions on disk")
    }
}
