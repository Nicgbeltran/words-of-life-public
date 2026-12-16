import SwiftData
import XCTest

/// Lane ipad-2x, what the two reviews asked to be held: each shortcut gives the slow way's answer in every state a
/// study can be in, and nothing that arrives is missed for it.
@MainActor final class IPadTwoTimesEdgeTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var model: AppModel!
    var actions: StudyActions { model.actions }
    var context: ModelContext { container.mainContext }
    private var cache: LeafMigrationCache { LeafMigrationCache.of(context) }
    private func count(_ name: String) -> Int { ReaderWork.count(of: name) }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        model = AppModel(library: library, context: container.mainContext,
                         defaults: UserDefaults(suiteName: "wol-ipad-2x-edge-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
    }
    override func tearDown() async throws {
        LeafMigrationCache.afterReadingForTests = nil
        LeafMigrationCache.beforeCountingForTests = nil
        if let model { HistoryCanvasRegistry.gates[model.historyOwner] = nil }
        model = nil; library = nil; container = nil
    }

    private func anchor(_ verse: Int = 2) throws -> Anchor { try StudyActions.anchor(in: try XCTUnwrap(model.chapter), start: verse, end: verse) }
    private func line(_ y: Double) -> DrawingData.Stroke { .init(tool: "pen", color: "ink", size: 4, points: [[40, y, 0.5], [200, y, 0.5]]) }
    private func page(_ lines: [Double]) -> DrawingData { .init(height: 500, paper: "plain", strokes: lines.map(line)) }
    private func leafPiece(on leaf: String, page: String = "page-1", at y: Double = 60, uid: String = UUID().uuidString) throws -> WritingPiece {
        let piece = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leaf, anchor: try anchor(), space: "drawing-1000",
                                 elements: [.make(line(y), kind: "stroke")], device: "another device")
        piece.pageUID = page
        piece.pageGeometryJSON = WritingLeaves.Geometry(DrawingData(height: 500, paper: "plain", strokes: [])).json
        return piece
    }
    @discardableResult private func writtenLeaf() throws -> WritingLeaf {
        let leaf = try actions.addLeaf(try anchor(1))
        _ = try actions.writeLeaf(leaf, page: "page-1", baseline: [], drawing: page([40]))
        return leaf
    }

    // MARK: A. The words' menu, and This Verse's History

    /// Every version is written out once, and each moment's state is what it was when every version's whole graph was
    /// written out again for it: two copies of one uid with different words, merges and removals among them.
    func testMarkStatesWriteEachVersionOnceAndAnswerTheSame() throws {
        var rng = SeededRandom(seed: 20261212)
        for round in 0..<20 {
            let mark = Mark(uid: "mark", anchor: try anchor(), color: "gold")
            let base = Date(timeIntervalSince1970: 1_790_000_000)
            var versions: [History.MarkVersionValue] = []
            for index in 0..<12 {
                var snapshot = MarkSnapshot(mark)
                snapshot.color = ["gold", "blue", "rose"][Int(rng.next() % 3)]
                snapshot.meaningUID = [nil, "meaning/a", "meaning/b"][Int(rng.next() % 3)]
                snapshot.meaningKnown = rng.next() % 3 != 0
                // A copy of an earlier version's uid, as two devices can leave.
                let id = index > 2 && rng.next() % 5 == 0 ? versions[Int(rng.next() % UInt64(index))].id : "v\(index)"
                versions.append(.init(id: id, mark: "mark-\(rng.next() % 3)", parent: versions.isEmpty ? nil : versions[Int(rng.next() % UInt64(index))].id,
                                      merges: rng.next() % 6 == 0 && index > 1 ? [versions[index - 1].id] : [], snapshot: snapshot, removed: rng.next() % 5 == 0,
                                      at: base.addingTimeInterval(Double(rng.next() % 8)), device: "test",
                                      assignedAt: rng.next() % 2 == 0 ? base.addingTimeInterval(Double(index)) : nil, source: nil, sourceMark: nil))
            }
            let meanings = ["a", "b"].map { History.Meaning(id: "m-" + $0, identity: "meaning/" + $0, name: $0.uppercased(), at: base.addingTimeInterval(2)) }
            let want = versions.map { v in History.markState(v, graph: versions.filter { $0.at <= v.at }, meanings: meanings) }
            let before = count("historyMarkModels")
            let got = History.markStates(versions, meanings: meanings)
            XCTAssertEqual(count("historyMarkModels"), before + versions.count, "each version written out once")
            XCTAssertEqual(got.map(\.version.id), want.map(\.version.id))
            XCTAssertEqual(got.map(\.snapshot), want.map(\.snapshot), "round \(round)")
            XCTAssertEqual(got.map(\.removed), want.map(\.removed), "round \(round)")
            XCTAssertEqual(got.map(\.meaning), want.map(\.meaning), "round \(round)")
        }
    }

    /// The menu's groups are the History snapshot's, in its order, with the states a tidy study hasn't got: two records
    /// of one uid, a piece of a journal day's own on the group, a row the move of handwriting left unaccepted, a
    /// stroke not yet saved.
    func testTheMenusGroupsAreTheSnapshotsInUntidyStudiesToo() throws {
        func ink(_ uid: String, _ verse: Int = 2) throws { context.insert(ScriptureInk(uid: uid, anchor: try anchor(verse), strokes: [])) }
        func piece(_ place: String, _ change: (WritingPiece) -> Void = { _ in }) throws {
            let piece = WritingPiece(placeKind: "words", placeUID: place, anchor: try anchor(), space: "word-em",
                                     elements: [.make(InkStroke(color: "blue", width: 0.12, points: [[0.1, 0.2, 0.5], [1.2, 0.4, 0.7]]), kind: "stroke")], device: "test")
            change(piece); context.insert(piece)
        }
        try ink("twice"); try ink("twice"); try piece("twice"); try piece("twice")
        try ink("journal"); try piece("journal"); try piece("journal") { $0.sessionUID = JournalDays.uid("2026-12-01") }
        try ink("unaccepted"); try piece("unaccepted"); try piece("unaccepted") { $0.noteUID = "gone"; $0.sourceRecordUID = "leaf-revision/none" }
        try ink("two"); try piece("two"); try piece("two")
        try ink("one"); try piece("one")
        try ink("elsewhere", 4); try piece("elsewhere"); try piece("elsewhere")
        try context.save()
        func check(_ what: String) {
            let reference = History.Reference(book: "Example", chapter: 1, verse: 2), data = actions.historySnapshot()
            let want = data.places.filter { $0.kind == "words" && reference.contains($0.anchor) && History.placeMoments(data, place: $0.id).count > 1 }.map(\.id)
            XCTAssertEqual(actions.inkGroupsWithEarlier(on: reference), want, what)
            XCTAssertTrue(want.contains("two"), what); XCTAssertFalse(want.contains("elsewhere"), what)
        }
        check("saved")
        try piece("one")
        XCTAssertTrue(context.hasChanges)
        check("a stroke not yet saved")
    }

    // MARK: B. A new leaf

    /// An announcement is spent by its own save alone: left by a save that never came, it keeps nothing when another
    /// leaf arrives, and a save that fails keeps nothing either.
    func testAnAnnouncedLeafMatchesOnlyItself() throws {
        _ = cache.index(actions)
        cache.announceNewLeaf(WritingLeaf(anchor: try anchor()))
        context.insert(WritingLeaf(uid: "arrived-late", anchor: try anchor()))
        try context.save()
        XCTAssertNil(cache.coverage, "another leaf's row: dropped")
        XCTAssertNil(cache.announcedLeaf)
        // Something the caches don't read saved on its own in between (a highlight) changes nothing: the leaf's own
        // save still keeps them, and what is kept is what a rebuild reads.
        _ = try writtenLeaf()
        _ = actions.acceptedLeafRuleSources()
        let leaf = WritingLeaf(anchor: try anchor())
        cache.announceNewLeaf(leaf)
        context.insert(Mark(uid: "a-mark", anchor: try anchor(), color: "gold"))
        try context.save()
        context.insert(leaf); try context.save()
        XCTAssertNil(cache.announcedLeaf, "spent")
        let kept = try XCTUnwrap(cache.reading).pieces.map(\.uid).sorted()
        cache.dropForTests()
        XCTAssertEqual(actions.acceptedLeafReading().pieces.map(\.uid).sorted(), kept)
    }

    /// Whether setting off `change` tells whoever reads `read`.
    private func tells(_ read: @escaping () -> Void, by change: () throws -> Void) rethrows -> Bool {
        final class Told: @unchecked Sendable { var told = false }
        let told = Told()
        withObservationTracking(read) { told.told = true }
        try change()
        return told.told
    }

    /// A save as he pauses in the box tells the box alone: what reads which drawing is open (the sidebar, the menus, the
    /// tabs, the Bible page) isn't drawn again for it, and everyone who asks gets the page as saved. Opening another box,
    /// closing, or anything but the saved page differing tells everyone, as ever.
    func testASaveInTheBoxTellsTheBoxAlone() throws {
        let leaf = try writtenLeaf()
        model.openLeaf(leaf, page: "page-1")
        let opened = try XCTUnwrap(model.drawing)
        var last = page([40])
        for y in [80.0, 120, 160] {
            last.strokes.append(line(y))
            var boxTold = false
            let everyone = try tells({ _ = self.model.drawing?.leafUID }) {
                boxTold = try tells({ _ = self.model.drawingSaves }) { XCTAssertTrue(model.keepLeafDrawing(last, close: false), model.problem ?? "") }
            }
            XCTAssertFalse(everyone, "nobody but the box is told")
            XCTAssertTrue(boxTold)
            XCTAssertEqual(model.drawing?.id, opened.id)
            XCTAssertEqual(model.drawing?.initial, last, "whoever asks gets the page as saved")
            XCTAssertEqual(model.drawing?.leafBaseline.count, last.strokes.count)
            XCTAssertEqual(actions.leafPage(leaf, page: "page-1")?.strokes, last.strokes)
        }
        var moved = try XCTUnwrap(model.drawing); moved.leafNoteUID = "a-note"
        XCTAssertTrue(tells({ _ = self.model.drawing?.leafUID }) { model.keepSavedPage(moved) }, "more than the saved page differs")
        XCTAssertTrue(tells({ _ = self.model.drawing?.leafUID }) { model.keepSavedPage(AppModel.DrawingRequest()) }, "another box")
        XCTAssertTrue(tells({ _ = self.model.drawing?.leafUID }) { model.drawing = nil })
    }

    /// What the box's own view asks for once its request has closed is the page as last saved, never the one it was
    /// opened with; and nothing it keeps late lands on the request open then. Save as a New Note moves both on.
    func testAClosedBoxStillHasItsLastSavedPage() throws {
        /// The box coming on screen, as `DrawingSheet`'s `onAppear` hands its canvas the page.
        func appear(_ controller: DrawingController, _ request: AppModel.DrawingRequest) {
            model.boxAppeared(controller, request: request)
            controller.usesLeafHistory = true
            controller.leafBaseline = request.leafBaseline
            controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
        }
        let leaf = try writtenLeaf()
        model.openLeaf(leaf, page: "page-1")
        let opened = try XCTUnwrap(model.drawing), controller = DrawingController()
        appear(controller, opened)
        XCTAssertNil(controller.savedRequest)
        XCTAssertTrue(model.keepLeafDrawing(page([40, 80]), close: false), model.problem ?? "")
        XCTAssertTrue(model.keepLeafDrawing(page([40, 80, 120]), close: false), model.problem ?? "")
        let saved = try XCTUnwrap(controller.savedRequest)
        XCTAssertEqual(saved, model.drawing)
        XCTAssertEqual(saved.id, opened.id)
        XCTAssertEqual(saved.initial, page([40, 80, 120]))
        XCTAssertEqual(saved.leafBaseline.map(\.id), actions.leafElements(leaf, page: "page-1").map(\.id))
        model.drawing = nil
        XCTAssertEqual(controller.savedRequest, saved, "still there for the view closing")
        XCTAssertFalse(model.keepLeafDrawing(page([40]), close: false, for: opened.id), "nothing is saved over it late")
        XCTAssertEqual(actions.leafPage(leaf, page: "page-1")?.strokes.count, 3)

        model.openLeaf(leaf, page: "page-1")
        let again = try XCTUnwrap(model.drawing), second = DrawingController()
        appear(second, again)
        XCTAssertTrue(model.keepLeafDrawing(page([40, 80, 120, 160]), close: false), model.problem ?? "")
        XCTAssertTrue(model.saveLeafAsNewNote(page([40, 80, 120, 160, 200])), model.problem ?? "")
        XCTAssertNotEqual(model.drawing?.leafUID, leaf.uid)
        XCTAssertEqual(second.savedRequest, model.drawing, "the new note's leaf, not the old one")
    }

    /// The space a save stores is what it was when the page was read whole to learn it, over pages that grow, shrink,
    /// change paper and take ink past their foot; and a pause that changes none of it reads no page.
    func testASavesSpaceIsStoredAsWhenThePageWasRead() throws {
        var rng = SeededRandom(seed: 20261213), reads = 0, saves = 0
        for _ in 0..<6 {
            let leaf = try actions.addLeaf(try anchor(1))
            var now = page([40]), baseline = try actions.writeLeaf(leaf, page: "page-1", baseline: [], drawing: now)
            for _ in 0..<14 {
                switch rng.next() % 7 {
                case 0:
                    now.height = [500, 700, 1200][Int(rng.next() % 3)]
                    now.strokes.removeAll { $0.points[0][1] > Double(now.height) }
                    if now.strokes.isEmpty { now.strokes = [line(40)] }
                case 1: now.paper = ["plain", "lined"][Int(rng.next() % 2)]
                case 2: now.strokes.append(line(Double(now.height)))  // its outline reaches past the foot
                case 3 where now.strokes.count > 1: now.strokes.removeLast()
                default: now.strokes.append(line(Double(20 + rng.next() % 300)))
                }
                let space = WritingLeaves.Geometry(now)
                let stored = actions.leafPageGeometries(leaf)["page-1"]
                let read = actions.leafPage(leaf, page: "page-1").map { WritingLeaves.Geometry($0) }
                let before = count("leafSpaceRead")
                baseline = try actions.writeLeaf(leaf, page: "page-1", baseline: baseline, drawing: now)
                saves += 1; reads += count("leafSpaceRead") - before
                XCTAssertEqual(count("leafSpaceRead") - before, stored == space ? 0 : 1)
                XCTAssertEqual(actions.leafPageGeometries(leaf)["page-1"], read == space ? stored : space)
                XCTAssertEqual(actions.leafPage(leaf, page: "page-1")?.strokes, now.strokes)
            }
        }
        XCTAssertLessThan(reads, saves / 2, "most saves change no space")
    }

    /// The rule's sources grown in place by a save are the ones a fresh read of the study makes, and sources somebody
    /// still holds are left whole.
    func testTheRulesSourcesGrownInPlaceAreAFreshReadsOwn() throws {
        func same(_ a: WritingRule.Sources, _ b: WritingRule.Sources) -> Bool {
            Set(a.rows.map(\.uid)) == Set(b.rows.map(\.uid)) && a.rows.map(\.uid) == a.pieces.map(\.uid)
                && Set(a.pieces.flatMap { $0.elements.map(\.id) }) == Set(b.pieces.flatMap { $0.elements.map(\.id) })
                && Set(a.changes.map(\.uid)) == Set(b.changes.map(\.uid)) && a.owners == b.owners
        }
        let leaf = try writtenLeaf(), other = try writtenLeaf()
        var now = page([40]), baseline = actions.leafElements(leaf, page: "page-1")
        for (step, y) in [80.0, 120, 160, 200].enumerated() {
            _ = actions.leafElements(leaf); _ = actions.leafElements(other)
            let held = step == 2 ? cache.ruleSources : nil, heldRows = held?.rows.count
            if step == 3 { now.strokes.removeFirst() } else { now.strokes.append(line(y)) }
            let before = count("ruleSourcesGrownInPlace")
            XCTAssertNotNil(cache.ruleSources)
            baseline = try actions.writeLeaf(leaf, page: "page-1", baseline: baseline, drawing: now)
            XCTAssertEqual(count("ruleSourcesGrownInPlace") - before, held == nil ? 1 : 0)
            XCTAssertEqual(held?.rows.count, heldRows, "sources somebody holds stay whole")
            let kept = try XCTUnwrap(cache.ruleSources)
            XCTAssertTrue(same(kept, WritingRule.Sources(rows: try context.fetch(FetchDescriptor<WritingPiece>()),
                                                        changes: try context.fetch(FetchDescriptor<WritingChange>()).map(WritingRule.change))))
            XCTAssertEqual(actions.leafPage(leaf, page: "page-1")?.strokes, now.strokes)
            XCTAssertEqual(actions.leafPage(other, page: "page-1")?.strokes.count, 1)
        }
    }

    /// A whole page's bodies are worked out side by side (a page of 5,000 strokes froze 0.4 s at its opening, one
    /// stroke after another): the same bodies, in the page's order, as one at a time, some of them kept already and
    /// some the same stroke twice.
    func testAPagesBodiesTogetherAreTheOnesOneAtATime() throws {
        let run = Double(Int.random(in: 0..<40_000)) * 0.125
        func stroke(_ k: Int) -> DrawingData.Stroke {
            let x = Double(k % 90) * 9 + 3.125, y = Double(k / 90) * 30 + 10.0625 + run
            return DrawingData.Stroke(tool: k % 5 == 0 ? "marker" : "pen", color: "ink", size: 2.5, points: (0..<(1 + k % 7)).map { [x + Double($0) * 1.37, y + Double($0) * 0.61, 0.5] })
        }
        var page = (0..<600).map(stroke)
        page += page.prefix(90)
        page.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[0, 1, 0.5]]))
        page.append(DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[-0.0, 1, 0.5]]))
        for k in stride(from: 0, to: 600, by: 11) { _ = WritingBodies.stroke(page[k]) }
        let plain = page.map { WritingElement.make($0, kind: "stroke", id: "").body }
        let canvas = plain.map { WritingLeaves.uncachedCanvasBody(WritingElement(id: "", kind: "stroke", body: $0)) }

        var before = ReaderWork.counts["bodiesSideBySide", default: 0]
        let elements = WritingLeaves.elements(DrawingData(width: 1000, height: 6000, paper: "plain", strokes: page))
        XCTAssertEqual(ReaderWork.counts["bodiesSideBySide", default: 0], before + 1, "the page's own bodies were worked out one after another")
        XCTAssertEqual(elements.map(\.body), plain)
        XCTAssertEqual(Set(elements.map(\.id)).count, page.count)

        before = ReaderWork.counts["bodiesSideBySide", default: 0]
        let matched = WritingLeaves.matchingCanvas(WritingLeaves.elements(DrawingData(width: 1000, height: 6000, paper: "plain", strokes: page)), among: elements)
        XCTAssertGreaterThan(ReaderWork.counts["bodiesSideBySide", default: 0], before, "the saved page's were worked out one after another")
        XCTAssertEqual(matched.map(\.id), elements.map(\.id), "each stroke kept as itself, in order")
        XCTAssertEqual(WritingLeaves.canvasBodies(elements), canvas)
        XCTAssertEqual(elements.map(WritingLeaves.canvasBody), canvas)

        // Asked again, nothing is worked out, and a few strokes more are done on this thread alone.
        let worked = WritingBodies.workedOut
        before = ReaderWork.counts["bodiesSideBySide", default: 0]
        XCTAssertEqual(WritingBodies.strokes(page), plain)
        XCTAssertEqual(WritingBodies.workedOut, worked)
        XCTAssertEqual(WritingBodies.strokes([stroke(700), stroke(701)]).count, 2)
        XCTAssertEqual(ReaderWork.counts["bodiesSideBySide", default: 0], before)
        XCTAssertTrue(WritingBodies.strokes([]).isEmpty)
    }

    /// A leaf whose save failed and was rolled back: the saves after it read nothing of it, and keep nothing for it.
    func testARolledBackLeafsAnnouncementKeepsNothing() throws {
        _ = cache.index(actions)
        let leaf = WritingLeaf(anchor: try anchor())
        context.insert(leaf)
        cache.announceNewLeaf(leaf)
        context.rollback()
        context.insert(WritingLeaf(uid: "another", anchor: try anchor()))
        try context.save()
        XCTAssertNil(cache.coverage, "another leaf's save: dropped")
        XCTAssertNil(cache.announcedLeaf)
        XCTAssertEqual(actions.fetch(WritingLeaf.self).map(\.uid), ["another"])
    }

    /// A page asked for, and a first page parked before anything was written on it, open as they did.
    func testAnEmptyLeafOpensOnThePageAskedForOrParked() throws {
        let leaf = try actions.addLeaf(try anchor())
        model.openLeaf(leaf, page: "asked-for")
        XCTAssertEqual(model.drawing?.pageUID, "asked-for")
        XCTAssertEqual(model.drawing?.leafBaseline, [])
        let other = try actions.addLeaf(try anchor(1))
        var blank = page([]); blank.paper = "grid"; blank.height = 777
        model.boxTabs.parked[TabPage.leaf(other.uid).id] = .init(page: "parked-page", blank: blank)
        model.drawing = nil
        model.openLeaf(other)
        XCTAssertEqual(model.drawing?.pageUID, "parked-page")
        XCTAssertEqual(model.drawing?.initial?.paper, "grid"); XCTAssertEqual(model.drawing?.initial?.height, 777)
    }

    /// A leaf is called empty by its own stored fields: one that names a note or a sermon is read in full, even when
    /// the note hasn't arrived, and so is one with a row of any kind.
    func testOnlyALeafOfItsOwnWithNoRowsIsCalledEmpty() throws {
        let plain = try actions.addLeaf(try anchor())
        XCTAssertTrue(actions.nothingWritten(on: plain, rows: actions.writingPieces(place: plain.uid)))
        let noted = WritingLeaf(uid: "noted", anchor: try anchor(), noteUID: "a-note-still-on-its-way")
        let heard = WritingLeaf(uid: "heard", anchor: try anchor()); heard.sessionUID = "a-sermon"
        let written = WritingLeaf(uid: "written", anchor: try anchor())
        for leaf in [noted, heard, written] { context.insert(leaf) }
        context.insert(try leafPiece(on: "written"))
        try context.save()
        for leaf in [noted, heard, written] { XCTAssertFalse(actions.nothingWritten(on: leaf, rows: actions.writingPieces(place: leaf.uid)), leaf.uid) }
        // A read that failed answers no rows (`StudyActions.fetch`), and so do pieces whose files are missing.
        XCTAssertFalse(actions.nothingWritten(on: written, rows: []), "its rows are there: not an empty leaf")
    }

    /// The box opened on an empty leaf, then another device's page of that leaf arrives, then he writes and the box
    /// saves: both pages are there, every stroke of each.
    func testAPageArrivingUnderAnEmptyLeafsBoxIsKeptBesideHis() throws {
        try writtenLeaf()
        let leaf = try actions.addLeaf(try anchor())
        model.openLeaf(leaf)
        let request = try XCTUnwrap(model.drawing), mine = try XCTUnwrap(request.pageUID)
        context.insert(try leafPiece(on: leaf.uid, page: "from-the-mac"))
        try context.save()
        _ = try actions.writeLeaf(leaf, page: mine, baseline: request.leafBaseline ?? [], drawing: page([80, 120]))
        func shown() -> [String: Int] { Dictionary(uniqueKeysWithValues: actions.leafPages(leaf).map { ($0.0, $0.1.strokes.count) }) }
        XCTAssertEqual(shown(), ["from-the-mac": 1, mine: 2])
        cache.dropForTests()
        XCTAssertEqual(shown(), ["from-the-mac": 1, mine: 2], "as a rebuild has it")
        // And on his own page: his strokes don't hide one that came to the same page first.
        context.insert(try leafPiece(on: leaf.uid, page: mine, at: 200))
        try context.save()
        _ = try actions.writeLeaf(leaf, page: mine, baseline: request.leafBaseline ?? [], drawing: page([80, 120, 160]))
        XCTAssertGreaterThanOrEqual(shown()[mine] ?? 0, 4, "nothing of either is taken off")
    }

    /// The reading built in the call that built the index takes the index's own rows; a stroke saved after the index
    /// and before the reading (the launch's steps have a turn between them) is in it all the same.
    func testAStrokeSavedBetweenTheIndexAndTheReadingIsInTheReading() throws {
        let leaf = try writtenLeaf()
        cache.dropForTests()
        _ = cache.index(actions)
        _ = try actions.writeLeaf(leaf, page: "page-2", baseline: [], drawing: page([70]))
        XCTAssertEqual(Set(actions.acceptedLeafReading().pieces.map(\.uid)), Set(actions.readableWritingPieces().map(\.uid)))
        cache.dropForTests()
        XCTAssertEqual(Set(actions.acceptedLeafReading().pieces.map(\.uid)), Set(actions.readableWritingPieces().map(\.uid)))
    }

    // MARK: E. The page beside the box

    private var pageKey: String { _ = model.pageWritingBlocks(); return model.pageWritingSession.pageKey }

    /// A stroke he has just put on the page waits for its record while the box beside it saves; the page is placed
    /// again when the stroke's own save is told, whether the blocks say so or not.
    func testAStrokeOnThePageMovesTheKeyWhileTheBoxSavesBesideIt() throws {
        let leaf = try writtenLeaf()
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 1, end: 1, lines: 4, lineEms: 1.5)
        try actions.write(room, strokes: [line(20)], height: room.height)
        let first = pageKey
        _ = try actions.writeLeaf(leaf, page: "page-1", baseline: actions.leafElements(leaf, page: "page-1"), drawing: page([40, 80]))
        model.scrollWritten(ink: false, leaf: true)
        _ = pageKey  // the box's save first, which changes what the page shows of the leaf or leaves the key
        let second = pageKey
        model.pageChanged(ink: false, strokesOnly: true, pageOnly: true)
        XCTAssertNotEqual(pageKey, second, "his stroke's save is told")
        XCTAssertNotEqual(pageKey, first)
        XCTAssertEqual(pageKey, pageKey, "and it stands still when nothing changes")
    }

    /// What a leaf shows on the page moves it: written from another device, retitled, removed, restored.
    func testALeafOnThePageMovesTheKeyWhenItChanges() throws {
        let leaf = try writtenLeaf()
        var last = pageKey
        func moved(_ what: String) { let now = pageKey; XCTAssertNotEqual(now, last, what); last = now }
        try actions.retitle(leaf, "A new title"); model.changed(); moved("retitled")
        try actions.remove(leaf); model.changed(); moved("removed")
        try actions.remove(leaf, restore: true); model.changed(); moved("restored")
    }

    /// The text's room is asked for before the page's layer is: an arrival first seen by the spacing still moves the key.
    func testAnArrivalFirstSeenByTheSpacingMovesTheKey() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 1, end: 1, lines: 4, lineEms: 1.5)
        try actions.write(room, strokes: [line(20)], height: room.height)
        let before = pageKey
        context.insert(WritingPiece(uid: "from-the-mac", placeKind: "room", placeUID: room.uid, anchor: try anchor(1), space: "page-ref18",
                                    elements: [.make(line(60), kind: "stroke")], device: "the Mac"))
        try context.save()
        _ = model.pageRoomSpacing(try XCTUnwrap(model.chapter), fontSize: 20)
        XCTAssertNotEqual(pageKey, before)
    }

    /// History has its own key, and coming back to Now is never the key that was.
    func testHistoryAndBackPlaceThePageAgain() throws {
        let room = try actions.makeRoom(book: "Example", chapter: 1, start: 1, end: 1, lines: 4, lineEms: 1.5)
        try actions.write(room, strokes: [line(20)], height: room.height)
        let now = pageKey
        model.showHistoryMode(.asOf(.now))
        let then = pageKey
        XCTAssertNotEqual(then, now)
        model.showHistoryMode(.now)
        XCTAssertNotEqual(pageKey, then); XCTAssertNotEqual(pageKey, now)
    }

    // MARK: L. The launch's decoding

    /// Every piece is decoded by the launch's workers, however many there are, so the first layout decodes none.
    func testTheLaunchsWorkersDecodeEveryPieceBetweenThem() async throws {
        XCTAssertEqual([1, 2, 6, 8, 18].map { AppModel.warmers(cores: $0, rows: 5_000) }, [1, 1, 3, 4, 4])
        XCTAssertEqual(AppModel.warmers(cores: 8, rows: 10), 1)
        let leaf = try actions.addLeaf(try anchor())
        for index in 0..<203 { context.insert(try leafPiece(on: leaf.uid, at: Double(index), uid: "warm-\(index)-" + UUID().uuidString)) }
        try context.save()
        let before = count("piecesDecoded")
        model.warmWriting()
        for _ in 0..<400 where count("piecesDecoded") < before + 203 { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(count("piecesDecoded"), before + 203, "each once")
        for piece in actions.readableWritingPieces() { XCTAssertEqual(piece.elementList.count, 1) }
        XCTAssertEqual(count("piecesDecoded"), before + 203, "and nothing left for the page to decode")
    }

    /// The store's file is read ahead before anything opens it, whole, and left as it was.
    func testTheStoresFileIsReadAheadAndUnchanged() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wol-ahead-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Study.store")
        XCTAssertEqual(Store.readAhead(file), 0, "a first launch has no store yet")
        let bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0) })
        try bytes.write(to: file)
        XCTAssertEqual(Store.readAhead(file), 300_000)
        XCTAssertEqual(Store.readAhead(file, limit: 4_096), 4_096)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    // MARK: C. The copy before the store changes

    /// A copy that can't be finished leaves no half of itself and takes no older copy away; a good one keeps five.
    func testAFailedCopyLeavesTheOlderOnesAlone() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: "wol-ipad-2x-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: folder.appending(path: ".Study_SUPPORT"), withIntermediateDirectories: true)
        let locked = folder.appending(path: ".Study_SUPPORT/drawing")
        addTeardownBlock { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path); try? fm.removeItem(at: folder) }
        let store = folder.appending(path: "Study.store"), backups = folder.appending(path: "Backups")
        try Data("the study".utf8).write(to: store)
        try Data("a drawing".utf8).write(to: locked)
        let old = (1...6).map { "before-schema-2026-01-0\($0)-000000" }
        for name in old { try fm.createDirectory(at: backups.appending(path: name), withIntermediateDirectories: true) }
        func copies() throws -> [String] { try fm.contentsOfDirectory(atPath: backups.path).sorted() }
        let schema = Schema(StudySchema.models)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        Store.copyBeforeSchemaChange(store, schema: schema)
        XCTAssertEqual(try copies(), old, "no half copy, and no older one gone")
        XCTAssertTrue(Store.schemaCopyFailed, "and it is said")
        var ledger = SyncLedger()
        ledger.updateCopyFailed = Store.schemaCopyFailed
        XCTAssertTrue(ledger.details(enabled: true, device: "iPad").contains { $0.hasPrefix("The study couldn’t be copied before this update") })
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked.path)
        Store.copyBeforeSchemaChange(store, schema: schema)
        XCTAssertFalse(Store.schemaCopyFailed)
        let kept = try copies()
        XCTAssertEqual(kept.count, 5); XCTAssertEqual(Array(kept.dropLast()), Array(old.suffix(4)))
        XCTAssertEqual(try Data(contentsOf: backups.appending(path: kept[4]).appending(path: ".Study_SUPPORT/drawing")), Data("a drawing".utf8))
    }

    /// By hand on a clone of a frozen study (TEST_RUNNER_WOL_IPAD_2X_MIGRATE): opened as the app opens it, which copies it
    /// and builds the index. What it holds is compared from outside, table by table (the pitch's Review).
    func testAStudyMigrates() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOL_IPAD_2X_MIGRATE"].map(URL.init(fileURLWithPath:)) else { throw XCTSkip("By hand, on a scratch copy") }
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        guard !real.contains("/application support/words of life") else { return XCTFail("never the real study") }
        XCTAssertFalse(Store.syncEnabled, "a scratch copy never syncs")
        guard !Store.syncEnabled else { return }
        let began = CFAbsoluteTimeGetCurrent()
        let opened = Store.makeContainer(folder: folder)
        XCTAssertNil(opened.storeProblem); XCTAssertNil(opened.syncProblem)
        XCTAssertGreaterThan(try opened.0.mainContext.fetchCount(FetchDescriptor<WritingPiece>()), 1_000)
        print(String(format: "PROBE opened and migrated = %.0f ms", (CFAbsoluteTimeGetCurrent() - began) * 1000))
    }

    /// By hand on a clone of a frozen study (TEST_RUNNER_WOL_IPAD_2X_COPY): the menu's groups on every verse with ink, in every chapter, are the snapshot's.
    func testTheMenusGroupsOverTheStudy() throws {
        guard let folder = ProcessInfo.processInfo.environment["WOL_IPAD_2X_COPY"].map(URL.init(fileURLWithPath:)) else { throw XCTSkip("By hand, on a scratch copy") }
        let real = folder.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        guard !real.contains("/application support/words of life") else { return XCTFail("never the real study") }
        let kept = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(url: folder.appending(path: "Study.store"), cloudKitDatabase: .none))
        let actions = StudyActions(context: kept.mainContext)
        let data = actions.historySnapshot()
        let words = data.places.filter { $0.kind == "words" }
        var verses: Set<History.Reference> = [], checked = 0, offered = 0
        for place in words { for verse in place.anchor.start...max(place.anchor.start, place.anchor.end) {
            verses.insert(.init(resource: place.anchor.resource, book: place.anchor.book, chapter: place.anchor.chapter, verse: verse)) } }
        for verse in verses {
            let want = words.filter { verse.contains($0.anchor) && History.placeMoments(data, place: $0.id).count > 1 }.map(\.id)
            XCTAssertEqual(actions.inkGroupsWithEarlier(on: verse), want, verse.book + " \(verse.chapter):\(verse.verse)")
            checked += 1; offered += want.count
        }
        print("ANSWER menus checked = \(checked) verses, \(offered) offered, \(words.count) groups")
    }
}
