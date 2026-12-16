import SwiftData
import XCTest

/// Lane ipad-2x (2026-12-12): the freezes of the author's iPad, each held by a count of the work done
/// (`ReaderWork`), never by a clock, and each new read held to the old one's answer.
@MainActor final class IPadTwoTimesTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        for chapter in 1...2 {
            let source = exampleSource.replacingOccurrences(of: "chapter: 1", with: "chapter: \(chapter)").replacingOccurrences(of: "Example 1", with: "Example \(chapter)")
            try library.add(try XCTUnwrap(ScriptureParser.parse(Data(source.utf8))))
        }
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-ipad-2x-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }
    override func tearDown() async throws {
        if let model { HistoryCanvasRegistry.gates[model.historyOwner] = nil }
        model = nil; library = nil; container = nil
    }

    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }
    private func anchor(_ start: Int = 2, _ end: Int? = nil) throws -> Anchor {
        try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: start, end: end ?? start)
    }
    private var cache: LeafMigrationCache { LeafMigrationCache.of(context) }
    private func line(_ y: Double, from x: Double = 40) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: [[x, y, 0.5], [x + 160, y, 0.5]])
    }

    // MARK: A. The menu on words he selected

    /// What the menu asked before this lane: the whole study's History.
    private func menuByTheSnapshot(_ verse: Int) -> [String] {
        let data = actions.historySnapshot()
        let reference = History.Reference(book: "Example", chapter: 1, verse: verse)
        return data.places.filter { $0.kind == "words" && reference.contains($0.anchor) && History.placeMoments(data, place: $0.id).count > 1 }.map(\.id)
    }

    /// Ink groups in every state a study can hold them in, on verses one by one and across two.
    private func inkStudy(seed: UInt64) throws {
        var rng = SeededRandom(seed: seed)
        for index in 0..<14 {
            let start = Int(rng.next() % 3) + 1, end = min(3, start + Int(rng.next() % 2))
            var at = try anchor(1)
            at.start = start; at.end = end
            if rng.next() % 6 == 0 { at.chapter = 2 }
            if rng.next() % 7 == 0 { at.resource = "book:a-book" }
            let ink = ScriptureInk(uid: "ink-\(index)", anchor: at, strokes: [])
            if rng.next() % 4 == 0 { ink.removedAt = .now }
            context.insert(ink)
            for part in 0..<Int(rng.next() % 4) {
                let piece = WritingPiece(uid: "piece-\(index)-\(part)", placeKind: "words", placeUID: ink.uid, anchor: at,
                                         space: rng.next() % 5 == 0 ? "a-newer-space" : "word-em",
                                         elements: [.make(InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]]), kind: "stroke")],
                                         createdAt: Date(timeIntervalSince1970: Double(index * 10 + part)), device: "test")
                // A row the migration of a note's handwriting left behind, which the index refuses or takes.
                if rng.next() % 6 == 0 { piece.noteUID = "a-note"; piece.sourceRecordUID = "leaf-revision/unknown" }
                context.insert(piece)
            }
            for part in 0..<Int(rng.next() % 3) {
                let change = WritingChange(uid: "change-\(index)-\(part)", placeUID: ink.uid, action: part == 0 ? "remove" : "restore",
                                           elementIDs: ["e"], device: "test")
                if rng.next() % 6 == 0 { change.sourceRecordUID = "leaf-revision/unknown" }
                context.insert(change)
            }
        }
        try context.save()
    }

    func testTheWordsMenuReadsNoHistoryOfTheStudyAndOffersTheSame() throws {
        for seed in 1...12 {
            try inkStudy(seed: UInt64(seed * 7919))
            for verse in 1...3 {
                let want = menuByTheSnapshot(verse)
                let built = count("historySnapshots")
                let menu = model.historyVerseMenu(for: .init(start: verse, end: verse, startOffset: 0, endOffset: 1))
                XCTAssertEqual(count("historySnapshots"), built, "the menu builds no history of the study (seed \(seed))")
                XCTAssertEqual(menu.first?.title, "This Verse's History")
                XCTAssertEqual(menu.dropFirst().count, want.count, "seed \(seed), verse \(verse)")
                for (item, uid) in zip(menu.dropFirst(), want) {
                    XCTAssertEqual(item.title, "Earlier Versions…")
                    model.historyTarget = nil
                    item.action()
                    XCTAssertEqual(model.historyTarget?.item, uid, "each item opens its own group, in the same order (seed \(seed))")
                    model.historyTarget = nil
                }
            }
            try emptied()
        }
    }
    /// A fresh study for the next seed.
    private func emptied() throws {
        for model in [WritingPiece.self, WritingChange.self, ScriptureInk.self] as [any PersistentModel.Type] { try context.delete(model: model) }
        try context.save()
    }

    // MARK: B. A new leaf, and the box opening on it

    /// New Leaf After saves one empty leaf: the index and the study-wide reading stand, and the box opens on it
    /// without either being built, kept or not.
    func testANewLeafKeepsTheReadingAndOpensWithoutIt() throws {
        _ = try writtenLeaf(verse: 1)
        _ = cache.index(actions); _ = actions.acceptedLeafRuleSources()
        let before = ["leafIndexBuilt", "leafRuleSourcesBuilt", "writingChangesFetched"].map(count)
        model.selection = .init(start: 2, end: 2, startOffset: 0, endOffset: 1)
        model.newLeafAfterSelection()
        XCTAssertNotNil(model.drawing?.leafUID, "the box is open on the new leaf")
        XCTAssertEqual(["leafIndexBuilt", "leafRuleSourcesBuilt", "writingChangesFetched"].map(count), before, "nothing of the study read again")
        XCTAssertNotNil(cache.coverage); XCTAssertNotNil(cache.reading)
        XCTAssertNil(cache.announcedLeaf, "the announcement is spent by its save")
    }
    func testAnEmptyLeafOpensWithoutTheStudysReading() throws {
        _ = try writtenLeaf(verse: 1)
        let leaf = try actions.addLeaf(try anchor(2))
        cache.dropForTests()
        let before = ["leafIndexBuilt", "leafRuleSourcesBuilt", "writingChangesFetched"].map(count)
        model.openLeaf(leaf)
        XCTAssertEqual(model.drawing?.leafUID, leaf.uid)
        XCTAssertEqual(["leafIndexBuilt", "leafRuleSourcesBuilt", "writingChangesFetched"].map(count), before)
        XCTAssertEqual(model.drawing?.leafBaseline, [])
        XCTAssertEqual(model.drawing?.initial?.strokes.count ?? 0, 0)
    }
    /// What is kept through a new leaf is what a rebuild reads, and the next stroke on either leaf is patched in.
    func testWhatANewLeafKeepsIsWhatARebuildReads() throws {
        let old = try writtenLeaf(verse: 1)
        _ = cache.index(actions); _ = actions.acceptedLeafRuleSources(); _ = actions.leafPages(old)
        let leaf = try actions.addLeaf(try anchor(2))
        cache.checkArrivalsForTests()
        _ = LeafMigrationCache.of(context)
        XCTAssertNotNil(cache.reading, "its own save isn't an arrival")
        _ = try actions.writeLeaf(leaf, page: "page-new", baseline: [], drawing: DrawingData(height: 500, paper: "plain", strokes: [line(90)]))
        _ = try actions.writeLeaf(old, page: "page-1", baseline: actions.leafElements(old, page: "page-1"),
                                  drawing: DrawingData(height: 500, paper: "plain", strokes: [line(40), line(80)]))
        func shown() -> [[WritingElement]] { [actions.leafElements(leaf), actions.leafElements(old)] }
        let kept = shown(), pieces = actions.acceptedLeafReading().pieces.map(\.uid).sorted()
        cache.dropForTests()
        XCTAssertEqual(shown(), kept)
        XCTAssertEqual(actions.acceptedLeafReading().pieces.map(\.uid).sorted(), pieces)
        XCTAssertEqual(kept.map(\.count), [1, 2])
    }
    /// Anything else the caches read in the same save, or an announcement whose save never came, drops them.
    func testANewLeafBesideAnythingElseDropsTheReading() throws {
        let old = try writtenLeaf(verse: 1)
        func rebuilt(_ what: String, _ change: () throws -> Void) rethrows {
            _ = cache.index(actions); _ = actions.acceptedLeafRuleSources()
            try change()
            XCTAssertNil(cache.reading, what); XCTAssertNil(cache.coverage, what); XCTAssertNil(cache.announcedLeaf, what)
        }
        try rebuilt("a note waiting in the context") {
            context.insert(Note(uid: "waiting", anchor: try anchor()))
            try actions.addLeaf(try anchor(2))
        }
        try rebuilt("another leaf changed") { old.title = "changed"; try actions.addLeaf(try anchor(2)) }
        try rebuilt("a piece waiting in the context") {
            context.insert(WritingPiece(placeKind: "leaf", placeUID: old.uid, anchor: old.anchor, space: "drawing-1000", elements: [], device: "test"))
            try actions.addLeaf(try anchor(2))
        }
        try rebuilt("a note's own leaf") {
            let note = try actions.newNote(try anchor(4), body: "words")
            _ = cache.index(actions); _ = actions.acceptedLeafRuleSources()
            try actions.addLeaf(try anchor(4), noteUID: note.uid)
        }
        try rebuilt("an announcement whose save never came, then another leaf arriving") {
            cache.announceNewLeaf(WritingLeaf(anchor: try anchor(2)))
            context.insert(WritingLeaf(anchor: try anchor(4)))
            try context.save()
        }
        // Pieces on the new leaf's uid already (they came before it): its pages are read as any leaf's.
        let early = WritingPiece(placeKind: "leaf", placeUID: "came-first", anchor: old.anchor, space: "drawing-1000",
                                 elements: [.make(line(30), kind: "stroke")], device: "another device")
        early.pageUID = "page-early"; early.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(height: 500, paper: "plain", strokes: [])).json
        context.insert(early); try context.save()
        let late = WritingLeaf(uid: "came-first", anchor: try anchor(2))
        context.insert(late); try context.save()
        XCTAssertEqual(actions.leafPages(late).map(\.0), ["page-early"])
        XCTAssertEqual(actions.leafElements(late).count, 1)
    }
    private func writtenLeaf(verse: Int) throws -> WritingLeaf {
        let leaf = try actions.addLeaf(try anchor(verse))
        _ = try actions.writeLeaf(leaf, page: "page-1", baseline: [], drawing: DrawingData(height: 500, paper: "plain", strokes: [line(40)]))
        return leaf
    }

    // MARK: E. A save in the drawing box, and the Bible page beside it

    /// What the page's spec is keyed by (`pageWritingSpec`, in Views), after its blocks are asked for as it asks.
    private var pageKey: String? { _ = model.pageWritingBlocks(); return model.pageWritingSession.pageKey }

    /// A pause in the box saves a leaf's writing and changes nothing of the page's own: the page isn't placed again.
    /// Since 0.180.0 its key carried every writing save of the study.
    func testASaveInTheBoxLeavesThePageAsItIs() throws {
        let leaf = try writtenLeaf(verse: 2)
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 1, end: 1, lines: 4, lineEms: 1.5)
        try actions.write(room, strokes: [line(20)], height: room.height)
        model.openLeaf(leaf, page: "page-1")
        XCTAssertNotNil(model.drawing, "the box is open: the page beside it is told when it closes")
        let before = try XCTUnwrap(pageKey)
        for pause in 2...4 {
            _ = try actions.writeLeaf(leaf, page: "page-1", baseline: actions.leafElements(leaf, page: "page-1"),
                                      drawing: DrawingData(height: 500, paper: "plain", strokes: (1...pause).map { line(Double($0) * 40) }))
            model.scrollWritten(ink: false, leaf: true)
            XCTAssertEqual(pageKey, before, "pause \(pause): nothing on the page changed")
        }
        model.drawing = nil
        model.scrollWritten(ink: false, leaf: true)
        XCTAssertNotEqual(pageKey, before, "the box closed: the leaf on the page shows what was written")
    }
    /// Whatever changes what the page shows moves it: here, from another device, removed and brought back.
    func testThePageIsPlacedAgainForEverythingItShows() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 1, end: 1, lines: 4, lineEms: 1.5)
        try actions.write(room, strokes: [line(20)], height: room.height)
        var last = try XCTUnwrap(pageKey)
        func moved(_ what: String) { let now = pageKey; XCTAssertNotNil(now); XCTAssertNotEqual(now, last, what); last = now ?? "" }
        // A piece from another device, its record not touched by the same save (0.180.0's reason for the wider stamp).
        let element = WritingElement.make(line(60), kind: "stroke", id: "from-the-mac")
        context.insert(WritingPiece(uid: "from-the-mac", placeKind: "room", placeUID: room.uid, anchor: try anchor(1), space: "page-ref18",
                                    elements: [element], device: "the Mac"))
        try context.save()
        moved("a piece arrived, its record as it was")
        XCTAssertEqual(PageWritings.strokes(model.pageWritingBlocks().first { $0.uid == room.uid }?.drawing ?? Data()).count, 2)
        let removal = try XCTUnwrap(actions.removeElements(["from-the-mac"], place: room.uid))
        moved("a stroke removed")
        try actions.restoreElements(undoing: removal.uid, place: room.uid)
        moved("and brought back")
        try actions.fold([room], true); moved("a room folded")
        try actions.fold([room], false); moved("and opened")
        _ = try actions.makeRoom(book: "Example", chapter: 1, start: 4, end: 4, lines: 4, lineEms: 1.5); moved("another room")
        model.pageChanged(ink: false, strokesOnly: true, pageOnly: true); moved("a stroke kept on the page")
        model.location = .init(book: "Example", chapter: 2); moved("another chapter")
    }

    // MARK: C. The sermon marks' question

    /// Who could mark a chapter is asked of an index, not of every piece in the study.
    func testThePiecesAreIndexedByChapter() throws {
        let entity = try XCTUnwrap(Schema(StudySchema.models).entitiesByName["WritingPiece"])
        XCTAssertTrue(entity.indices.contains(["binary", "book", "chapter"]), "\(entity.indices)")
    }

    // MARK: L. The first frame on Today

    /// Today's prayers asked for before the window's first frame built the whole study's reading in front of it (1.2 s
    /// on his iPad). They are read once the launch's steps have it, and then without building it again.
    func testTodaysPrayersWaitForTheLaunchsReading() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-ipad-2x-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let leaf = try writtenLeaf(verse: 1)
        try actions.newNote(try anchor(2), body: "Prayer: for the trip")
        let asked = QuestionFlag(purpose: .question)
        asked.leafUID = leaf.uid; asked.pageUID = "page-1"; asked.region = CGRect(x: 0, y: 0, width: 300, height: 100)
        context.insert(asked); try context.save()
        cache.dropForTests()
        let built = ["leafIndexBuilt", "leafRuleSourcesBuilt"].map(count)
        model.holdLaunch(folder: folder)
        let card = Task { await model.loadPrayersWhenReady(at: .now) }
        let gone = Task { await model.loadPrayersWhenReady(at: .distantPast) }
        gone.cancel()
        // Today's question and action cards too: a question marked on the leaf needs the leaf's page.
        let questions = Task { await model.questionsKeptPaced() }
        for _ in 0..<5 { await Task.yield() }
        XCTAssertNil(model.pulse.prayerPresentation.snapshot, "not before the frame")
        XCTAssertEqual(["leafIndexBuilt", "leafRuleSourcesBuilt"].map(count), built, "nothing of the study read for it")
        await model.finishLaunchHold()
        await card.value; await gone.value
        let listed = await questions.value
        XCTAssertEqual(listed?.count, 1, "the marked question is listed, once the launch's reading is there")
        XCTAssertEqual(model.pulse.prayerPresentation.snapshot?.notePrayers.count, 1)
        await model.launchFollowUp?.value
        XCTAssertEqual(["leafIndexBuilt", "leafRuleSourcesBuilt"].map(count), built.map { $0 + 1 }, "read once, by the steps")
        // A window that never held, and any later asking, loads at once.
        model.pulse.prayerPresentation.clear()
        await model.loadPrayersWhenReady(at: .now)
        XCTAssertNotNil(model.pulse.prayerPresentation.snapshot)
    }
}
