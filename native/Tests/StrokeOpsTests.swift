import PencilKit
import SwiftData
import XCTest

/// Writing on the page kept the moment the Pencil lifts (StrokeOps; lane N1): an op appends to the
/// record as it is when it's kept, takes off only the occurrences the eraser saw, is worked out again
/// when the record changed meanwhile, lands in the section reserved for it, keeps one earlier version
/// per eraser go, and after a failed save is rolled back and kept again later, once. A long stroke is thinned,
/// never cut.
@MainActor
final class StrokeOpsTests: XCTestCase {
    var container: ModelContainer!
    var actions: StudyActions!
    var queue: StrokeOpQueue!
    var committed: [String] = []

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
        queue = StrokeOpQueue(actions: actions)
        queue.hold = 0
        queue.onCommit = { [weak self] uid in self?.committed.append(uid) }
    }

    override func tearDown() {
        StudyActions.failSaves = false
        super.tearDown()
    }

    static func line(_ x: Double, _ y: Double, length: Double = 60, points: Int = 6) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 2,
                           points: (0..<points).map { [x + length * Double($0) / Double(points - 1), y, 0.5] })
    }

    /// A stroke of 5,000 points, the most one holds (80 fill a drawing).
    static func big(_ i: Int) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "ink", size: 2,
                           points: (0..<5000).map { [Double($0 % 500) + 10, 20 + Double(i) * 3 + Double($0 / 500) * 0.2, 0.5] })
    }

    func room() throws -> PageWriting {
        try actions.makeRoom(book: "Romans", chapter: 8, start: 4, end: 4, lines: 4, lineEms: 1.5)
    }

    /// Waits (the queue runs on the main actor and a worker) until `done` holds.
    func wait(_ what: String, timeout: TimeInterval = 5, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), what)
    }

    func testALongStrokeIsThinnedKeepingItsTailNeverCut() {
        let points = (0..<9000).map { [Double($0) * 0.1, 10 + Double($0 % 7), 0.5] }
        let thinned = StrokeOps.thinned(points)
        XCTAssertEqual(thinned.count, 5000)
        XCTAssertEqual(thinned.first, points.first)
        XCTAssertEqual(thinned.last, points.last, "the tail is kept")
        // Through PencilKit's conversion, as the page's canvas strokes go: a 9,000-point stroke keeps
        // its far end (until N1, `prefix(5000)` cut it at 500 points along).
        let control = (0..<9000).map { i in
            PKStrokePoint(location: CGPoint(x: Double(i) * 0.1, y: 40), timeOffset: Double(i) * 0.004, size: CGSize(width: 2, height: 2),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: control, creationDate: Date()))
        let kept = StrokeOps.kept(PKDrawing(strokes: [stroke]), origin: .zero, em: 18)
        let farthest = kept.flatMap(\.points).map { $0[0] }.max() ?? 0
        XCTAssertGreaterThan(farthest, 880, "the stroke's end, about 900 points along, is kept")
        XCTAssertLessThanOrEqual(kept.map(\.points.count).max() ?? 0, 5000)
    }

    func testRoomReadersAndSnapshotsKeepN2PiecesAfterFacingPageRetires() throws {
        let room = try room()
        let op = StrokeOp(target: .writing(uid: room.uid), change: .add([Self.line(1200, 200)]), lineEms: 1.5)
        queue.add(op); queue.drain()
        XCTAssertEqual(queue.state(of: op.id), .committed)
        XCTAssertTrue(PageWritings.strokes(room.drawing).isEmpty, "the legacy blob is deliberately frozen")
        let rows = try XCTUnwrap(PageWritings.exportRows([room])["writing"] as? [[String: Any]])
        let bytes = try XCTUnwrap((rows[0]["drawing"] as? String)?.data(using: .utf8))
        let exported = try DrawingFormat.decode(bytes)
        XCTAssertEqual(DrawingSelection.bounds(exported.strokes), CGRect(x: 1199, y: 199, width: 62, height: 2))
        XCTAssertGreaterThanOrEqual(exported.width, 1260)
        XCTAssertEqual(exported.strokes[0].size, 2)
        actions.keepEarlier(room)
        let saved = try XCTUnwrap(actions.earlierWriting(of: room.uid).first?.drawing)
        XCTAssertEqual(PageWritings.strokes(saved), exported.strokes)
        let model = AppModel(library: try Library.inMemory(), context: container.mainContext, defaults: UserDefaults(suiteName: "n3-room-history-" + UUID().uuidString)!, keepsArchive: false)
        model.location = .init(book: "Romans", chapter: 8); model.historyMode = .asOf(.now.addingTimeInterval(1))
        let block = try XCTUnwrap(model.historyBlocks()?.first { $0.uid == room.uid })
        let dated = try DrawingFormat.decode(block.drawing)
        XCTAssertEqual(dated.strokes, exported.strokes)
        XCTAssertEqual(DrawingSelection.bounds(dated.strokes), CGRect(x: 1199, y: 199, width: 62, height: 2))
        XCTAssertGreaterThanOrEqual(dated.width, 1260); XCTAssertEqual(dated.strokes[0].size, 2)
    }

    func testInlineLeafCommitKeepsWideMigratedDimensionsAndNewBounds() throws {
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let original = DrawingData(width: 1300, height: 500, paper: "grid", strokes: [Self.line(10, 20)])
        let drawing = try actions.saveDrawing(original)
        let note = try actions.newNote(anchor, body: DrawingFormat.reference(drawing.uid))
        XCTAssertTrue(try actions.moveNoteHandwriting(note))
        let leaf = try XCTUnwrap(actions.leaf(WritingLeaves.noteUID(note.uid)))
        var wide = Self.line(1200, 700, length: 50); wide.size = 6
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: drawing.uid), change: .add([wide]), lineEms: 1.5)
        queue.add(op); queue.drain()
        wait("wide page stroke committed") { queue.state(of: op.id) == .committed }
        let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.width, 1300)
        XCTAssertGreaterThanOrEqual(kept.height, 703)
        XCTAssertEqual(kept.strokes, PageWritings.asKept(original.strokes) + PageWritings.asKept([wide]))
        XCTAssertEqual(kept.strokes.last?.size, 6)
        XCTAssertEqual(WritingLeaves.bounds(kept)?.maxX, 1253)
        XCTAssertEqual(WritingLeaves.bounds(kept)?.maxY, 703)
    }

    func testInlineLeafQueueKeepsBottomInkWithoutSavingDisplayPaddingAsGeometry() throws {
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        let page = "bottom-page"
        try actions.writeLeaf(leaf, page: page, baseline: [], drawing: DrawingData(width: 1300, height: 6000, paper: "grid", strokes: []))
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 5940, 0.5], [1250, 5980, 0.5]])
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: page), change: .add([stroke]), lineEms: 1.5)
        queue.add(op); queue.drain()
        wait("bottom ink committed") { queue.state(of: op.id) == .committed }
        let kept = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(kept.height, 6000); XCTAssertEqual(kept.width, 1300); XCTAssertEqual(kept.paper, "grid")
        XCTAssertEqual(kept.strokes, [stroke])
        XCTAssertNoThrow(try DrawingFormat.checked(kept))
        XCTAssertEqual(WritingLeaves.bounds(kept), CGRect(x: 1196, y: 5936, width: 58, height: 48))
        let shown = WritingLeaves.stack([(page, kept)], textWidth: 650, lineHeight: 27)[0]
        XCTAssertGreaterThanOrEqual(shown.height, 5984 + 54, "the final line stays display space, outside the bounded drawing")
        XCTAssertEqual(shown.scale * stroke.size, 4)
        XCTAssertEqual(actions.leafElements(leaf, page: page).first?.value(DrawingData.Stroke.self)?.size, 8)
    }

    func testLeafOverflowKeepsTheWholeMouseAndPencilPathAcrossNamedPagesAndUndo() throws {
        for pencil in [false, true] {
            let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
            let leaf = try actions.addLeaf(anchor)
            try actions.writeLeaf(leaf, page: "first", baseline: [], drawing: DrawingData(width: 1300, height: 6000, paper: "grid", strokes: []))
            let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 5920, 0.5], [1250, 6100, 0.5]])
            let native = PencilConversion.pencilKit(DrawingData(width: 1300, height: 6200, paper: "grid", strokes: [stroke]), width: 500)
            let change: StrokeOp.Change = pencil ? .addPencil(native, origin: .zero, em: 9) : .add([stroke])
            let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "first"), change: change, lineEms: 1.5)
            var undo: LeafStrokeUndo?, eraseUndo: LeafStrokeUndo?
            queue.onKept = { kept, prepared in
                if kept.id == op.id { undo = prepared.leafUndo }
                if kept.erases.contains(op.id) { eraseUndo = prepared.leafUndo }
            }
            queue.add(op); queue.drain(); wait("overflow saved") { queue.state(of: op.id) == .committed }
            let pages = actions.leafPages(leaf)
            XCTAssertEqual(pages.count, 2)
            guard pages.count == 2 else { continue }
            XCTAssertNotEqual(pages[0].0, pages[1].0)
            for (_, page) in pages {
                XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.paper, "grid")
                XCTAssertNoThrow(try DrawingFormat.checked(page))
                let kept = try XCTUnwrap(page.strokes.first)
                XCTAssertEqual(kept.size * 650 / Double(page.width), 4, accuracy: 0.01)
            }
            XCTAssertEqual(pages[0].1.strokes[0].points.first?[1], 5920)
            XCTAssertEqual(pages[0].1.strokes[0].points.last?[1], 6000)
            XCTAssertEqual(pages[1].1.strokes[0].points.first?[1], 0)
            XCTAssertEqual(pages[1].1.strokes[0].points.last?[1], 100)
            var joined = pages[0].1.strokes + pages[1].1.strokes.map { DrawingFormat.shifted([$0], dx: 0, dy: 6000)[0] }
            XCTAssertEqual(DrawingSelection.bounds(joined), CGRect(x: 1196, y: 5916, width: 58, height: 188))
            XCTAssertEqual(joined.removeLast().points.last?[1], 6100, "the last fifty display points survive in the archive's pieces")
            queue.erase([op.id], go: UUID()); queue.drain()
            XCTAssertTrue(actions.leafElements(leaf).isEmpty, "the eraser removes both named parts by identity")
            let unerase = StrokeOp(target: op.target, change: .undoLeaf(try XCTUnwrap(eraseUndo)), lineEms: 1.5, undoing: true)
            queue.add(unerase); queue.drain()
            XCTAssertEqual(actions.leafPages(leaf).map { $0.1 }, pages.map { $0.1 }, "Undo restores the exact parts, positions and pen width")
            let back = StrokeOp(target: op.target, change: .undoLeaf(try XCTUnwrap(undo)), lineEms: 1.5, undoing: true)
            queue.add(back); queue.drain(); wait("Undo across pages") { queue.state(of: back.id) == .committed }
            XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        }
    }

    func testOverflowSaveFailureRollsBackEveryPageAndPendingErasingWaitsForItsIdentities() throws {
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        let original = DrawingData(width: 1300, height: 6000, paper: "grid", strokes: [])
        try actions.writeLeaf(leaf, page: "first", baseline: [], drawing: original)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 5920, 0.5], [1250, 6100, 0.5]])
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "first"), change: .add([stroke]), lineEms: 1.5)
        var back: LeafStrokeUndo?
        queue.onKept = { kept, prepared in if kept.erases.contains(op.id) { back = prepared.leafUndo } }
        StudyActions.failSaves = true
        queue.add(op); queue.drain()
        XCTAssertEqual(queue.state(of: op.id), .saveFailed)
        XCTAssertEqual(actions.leafPages(leaf).map { $0.1 }, [original], "all parts rolled back, with the original space intact")
        XCTAssertFalse(container.mainContext.hasChanges)
        queue.erase([op.id], go: UUID())
        StudyActions.failSaves = false; queue.drain()
        XCTAssertTrue(queue.pending().isEmpty); XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        let unerase = StrokeOp(target: op.target, change: .undoLeaf(try XCTUnwrap(back)), lineEms: 1.5, undoing: true)
        queue.add(unerase); queue.drain()
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2 else { return }
        XCTAssertEqual(pages[0].1.width, 1300); XCTAssertEqual(pages[1].1.width, 1300)
        XCTAssertEqual(pages[1].1.strokes.first?.points.last?[1], 100)
        XCTAssertEqual(pages[1].1.strokes.first?.size, 8)
        let joined = pages[0].1.strokes + DrawingFormat.shifted(pages[1].1.strokes, dx: 0, dy: 6000)
        XCTAssertEqual(DrawingSelection.bounds(joined), CGRect(x: 1196, y: 5916, width: 58, height: 188))
        XCTAssertEqual(pages[1].1.strokes[0].size * 650 / Double(pages[1].1.width), 4)
    }

    func testLeafPaginationKeepsBacktrackingOnNewSourceScalePages() throws {
        let first = WritingLeaves.Geometry(DrawingData(width: 1300, height: 6000, paper: "grid", strokes: []))
        let space = LeafStrokeSpace(source: .init(uid: "a", geometry: first))
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 5900, 0.2], [200, 6200, 0.8], [300, 5800, 0.4]])
        let parts = try StrokeOps.paginateLeaf([stroke], space: space, id: UUID())
        XCTAssertEqual(parts.count, 2); XCTAssertEqual(parts.first?.page, "a")
        XCTAssertNotNil(parts.last.flatMap { UUID(uuidString: $0.page) })
        guard parts.count == 2 else { return }
        XCTAssertEqual(parts[0].strokes.count, 2, "separate visits are never joined into a false line")
        XCTAssertEqual(parts[0].strokes.last?.points.last, [300, 5800, 0.4])
        XCTAssertEqual(parts[1].geometry.width, 1300); XCTAssertEqual(parts[1].geometry.paper, "grid")
        XCTAssertEqual(parts[1].geometry.continuationOf, "a")
        XCTAssertEqual(parts[1].strokes[0].points.first, [133.3, 0, 0.4])
        XCTAssertEqual(parts[1].strokes[0].points.last, [250, 0, 0.6])
        let bounds = try XCTUnwrap(DrawingSelection.bounds(parts[1].strokes))
        XCTAssertEqual(bounds.minX, 129.3, accuracy: 0.01); XCTAssertEqual(bounds.width, 124.7, accuracy: 0.01)
        XCTAssertEqual(bounds.minY, -4); XCTAssertEqual(bounds.height, 208)
        XCTAssertEqual(parts[0].strokes[0].size * 650 / 1300, 4)
        XCTAssertEqual(parts[1].strokes[0].size * 650 / 1300, 4)
    }

    func testOverflowMarkerUsesASourceScalePageWhenTheWidePageWouldExceedSixty() throws {
        let anchor = Anchor(book: "Example", chapter: 1, start: 1, end: 1, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        try actions.writeLeaf(leaf, page: "first", baseline: [], drawing: DrawingData(width: 1300, height: 6000, paper: "grid", strokes: []))
        let wide = DrawingData(width: 2600, height: 700, paper: "lined", strokes: [])
        try actions.writeLeaf(leaf, page: "wide", baseline: [], drawing: wide)
        let stroke = DrawingData.Stroke(tool: "marker", color: "gold", size: 40, points: [[1200, 5920, 0.5], [1250, 6100, 0.5]])
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "first"), change: .add([stroke]), lineEms: 1.5)
        var undo: LeafStrokeUndo?
        queue.onKept = { kept, prepared in if kept.id == op.id { undo = prepared.leafUndo } }
        queue.add(op); queue.drain()
        XCTAssertEqual(queue.state(of: op.id), .committed)
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.first { $0.0 == "wide" }?.1, wide, "the incompatible existing page keeps its space and writing")
        let ink = pages.filter { !$0.1.strokes.isEmpty }
        XCTAssertEqual(ink.count, 2)
        guard ink.count == 2 else { return }
        let first = try XCTUnwrap(ink.first { $0.0 == "first" }?.1)
        let next = try XCTUnwrap(ink.first { $0.0 != "first" }?.1)
        for page in [first, next] {
            XCTAssertEqual(page.width, 1300); XCTAssertEqual(page.paper, "grid")
            XCTAssertEqual(page.strokes[0].size, 40)
            XCTAssertEqual(page.strokes[0].size * 650 / Double(page.width), 20)
            XCTAssertNoThrow(try DrawingFormat.checked(page))
        }
        XCTAssertEqual(next.strokes[0].points.last?[1], 100)
        let joined = first.strokes + DrawingFormat.shifted(next.strokes, dx: 0, dy: 6000)
        XCTAssertEqual(DrawingSelection.bounds(joined), CGRect(x: 1180, y: 5900, width: 90, height: 220))
        let back = StrokeOp(target: op.target, change: .undoLeaf(try XCTUnwrap(undo)), lineEms: 1.5, undoing: true)
        queue.add(back); queue.drain()
        XCTAssertTrue(actions.leafElements(leaf).isEmpty)
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "wide" }?.1, wide)
    }

    func testTrailingBlankLineKeepsItsOriginAfterTheQueuedSaveAndLeafRelayout() throws {
        let library = try Library.inMemory(); try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "leaf-origin-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let anchor = try StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2)
        let leaf = try actions.addLeaf(anchor)
        let old = DrawingData(width: 1300, height: 700, paper: "grid", strokes: [Self.line(100, 200)])
        try actions.writeLeaf(leaf, page: "first", baseline: [], drawing: old)
        let initial = try XCTUnwrap(model.leafBlocks(book: "Example", chapter: 1).first)
        let height = PageWritingPlacement.height(of: initial, em: 20, lineHeight: 30, lineEms: 1.5, textWidth: 650)
        let area = PageWritingTargets.Area(uid: initial.uid, place: .room, start: 2, end: 2,
            frame: CGRect(x: 30, y: 200, width: 650, height: height), inkOrigin: CGPoint(x: 30, y: 230),
            leafUID: leaf.uid, pageUID: "first", drawingWidth: 1300, leafLast: true)
        let targets = PageWritingTargets(areas: [area], lane: nil, spans: [:], blocks: [initial], em: 20, lineHeight: 30, lineEms: 1.5)
        let y = area.frame.maxY - 15
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 2, points: [[180, Double(y), 0.5], [280, Double(y + 2), 0.5]])
        guard case let .newLeafPage(_, origin, em) = targets.destination(start: CGPoint(x: 180, y: y), bounds: CGRect(x: 180, y: y, width: 100, height: 2)) else { return XCTFail("the trailing line activates a named page") }
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: "next"), change: .add([PageWritings.reference(stroke, origin: origin, em: em)]), lineEms: 1.5)
        queue.add(op); queue.drain(); wait("new page saved") { queue.state(of: op.id) == .committed }
        let blocks = model.leafBlocks(book: "Example", chapter: 1)
        XCTAssertEqual(blocks.count, 2)
        let nextOrigin = 200 + PageWritingPlacement.height(of: blocks[0], em: 20, lineHeight: 30, lineEms: 1.5, textWidth: 650)
        let data = try XCTUnwrap(actions.leafPages(leaf).first { $0.0 == "next" }?.1)
        let ink = try XCTUnwrap(data.strokes.first)
        let scale = 650 / Double(data.width)
        XCTAssertEqual(Double(nextOrigin) + ink.points[0][1] * scale, Double(y), accuracy: 0.1)
        XCTAssertEqual(30 + ink.points[0][0] * scale, 180, accuracy: 0.1)
        XCTAssertEqual(ink.size * scale, 2, accuracy: 0.05)
        XCTAssertEqual(WritingLeaves.bounds(old)?.maxX, 161)
    }

    func testAnAddAppendsToTheRecordAsItIsWhenKept() throws {
        let room = try room()
        let first = Self.line(10, 20)
        try actions.write(room, strokes: [first], height: room.height)
        let second = Self.line(10, 50)
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .add([second]), lineEms: 1.5))
        wait("kept") { committed.contains(room.uid) }
        XCTAssertEqual(PageWritings.strokes(room.drawn), PageWritings.asKept([first]) + PageWritings.asKept([second]))
    }

    /// The record changed while the op was being worked out (the facing page wrote it): the op is
    /// worked out again from what the record holds then, and both are kept.
    func testAnOpWorkedOutFromOlderBytesIsWorkedOutAgain() throws {
        let room = try room()
        queue.workerPause = 0.3
        let mine = Self.line(10, 20), theirs = Self.line(10, 80)
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .add([mine]), lineEms: 1.5))
        wait("being worked out") { queue.pending(room.uid).count == 1 && queue.entries.first?.state == .preparing }
        try actions.write(room, strokes: [theirs], height: room.height)  // meanwhile, elsewhere
        queue.workerPause = 0
        wait("kept") { committed.contains(room.uid) }
        let kept = PageWritings.strokes(room.drawn)
        XCTAssertTrue(kept.contains(PageWritings.asKept([theirs])[0]), "the other writer's stroke stays")
        XCTAssertTrue(kept.contains(PageWritings.asKept([mine])[0]), "and this one is added")
        XCTAssertEqual(kept.count, 2)
        XCTAssertGreaterThanOrEqual(ReaderWork.count(of: "opsReworked"), 1)
    }

    /// A removal takes an occurrence only while the record holds as many of it as when the eraser saw
    /// it: an erase already made elsewhere isn't made twice, so of two identical strokes one stays.
    func testARemovalTakesAnOccurrenceOnlyOnce() throws {
        let room = try room()
        let twin = Self.line(10, 20)
        try actions.write(room, strokes: [twin, twin, Self.line(10, 60)], height: room.height)
        let seen = room.drawn
        let kept = PageWritings.asKept([twin])[0]
        // The page's eraser and the facing page's both took "the" stroke, each from what it saw.
        let one = try StrokeOps.prepare(.remove([kept], seen: seen), on: seen)
        XCTAssertEqual(one.removed.count, 1)
        let twice = try StrokeOps.prepare(.remove([kept], seen: seen), on: one.bytes)
        XCTAssertEqual(twice.removed.count, 0, "already taken: not taken again")
        XCTAssertEqual(PageWritings.strokes(twice.bytes).filter { $0 == kept }.count, 1, "one of the two stays")
    }

    /// Strokes routed to a section not yet made share the uid reserved for it: one section, both kept.
    func testStrokesForANewSectionLandInOneSection() throws {
        let uid = "reserved-section"
        let target = StrokeOp.Target.newSection(uid: uid, book: "Romans", chapter: 8, verse: 9, noteUID: nil)
        queue.add(StrokeOp(target: target, change: .add([Self.line(4, 10)]), lineEms: 1.5))
        queue.add(StrokeOp(target: target, change: .add([Self.line(4, 40)]), lineEms: 1.5))
        wait("both kept") { committed.filter { $0 == uid }.count == 2 }
        let sections = actions.pageWritings(book: "Romans", chapter: 8).filter { $0.kind == .margin }
        XCTAssertEqual(sections.map(\.uid), [uid])
        XCTAssertEqual(PageWritings.strokes(sections[0].drawn).count, 2)
        XCTAssertEqual(sections[0].start, 9)
        XCTAssertGreaterThan(sections[0].height, 0, "grown to hold the writing")
    }

    func testAnAddBringsARemovedRecordBackAndARemovalDoesnt() throws {
        let room = try room()
        try actions.write(room, strokes: [Self.line(10, 20)], height: room.height)
        try actions.remove(room)
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove(PageWritings.strokes(room.drawn), seen: room.drawn), lineEms: 1.5))
        wait("removal kept") { committed.count == 1 }
        XCTAssertNotNil(room.removedAt, "a removal leaves it removed")
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .add([Self.line(10, 40)]), lineEms: 1.5))
        wait("add kept") { committed.count == 2 }
        XCTAssertNil(room.removedAt, "writing in it brings it back")
    }

    /// One earlier version per record per eraser go, not per stroke (saving at lift mustn't prune
    /// earlier writing faster than the old pause did); and each go keeps its own. Codex's review of
    /// the N1 branch: the queue remembered records, not goes, so after one eraser go a stroke written
    /// later and erased in a later go kept no earlier version and couldn't be brought back.
    func testAnEraserGoKeepsOneEarlierVersion() throws {
        let room = try room()
        let strokes = (0..<4).map { Self.line(10, 20 + Double($0) * 25) }
        try actions.write(room, strokes: strokes, height: room.height)
        let kept = PageWritings.strokes(room.drawn)
        let go = UUID()
        for stroke in kept.prefix(2) {
            queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([stroke], seen: room.drawn), go: go, lineEms: 1.5))
        }
        wait("both erased") { committed.count == 2 }
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 2, "each stroke erased is a removal of its own (lane N2)")
        // The pen, a new stroke, then the eraser again: another go, nothing else told.
        let later = Self.line(10, 140)
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .add([later]), lineEms: 1.5))
        wait("written") { committed.count == 3 }
        let laterKept = PageWritings.asKept([later])[0]
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([laterKept], seen: room.drawn), go: UUID(), lineEms: 1.5))
        wait("erased again") { committed.count == 4 }
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 3, "and the later go's")
        XCTAssertEqual(PageWritings.strokes(room.drawn), [kept[2], kept[3]])
    }

    /// Writing erased while still waiting (the commit hold): kept, then taken off again, with an
    /// earlier version holding it (nothing is lost for good, nothing stays after the eraser). Codex's
    /// review of the N1 branch: the eraser saw only kept strokes, so the stroke stayed.
    func testWritingErasedBeforeItIsKeptIsKeptThenTakenOff() throws {
        let room = try room()
        let first = Self.line(10, 20)
        try actions.write(room, strokes: [first], height: room.height)
        queue.hold = 30
        let waiting = StrokeOp(target: .writing(uid: room.uid), change: .add([Self.line(10, 60)]), lineEms: 1.5)
        queue.add(waiting)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(queue.pending(room.uid).count, 1, "waiting")
        queue.erase([waiting.id], go: UUID())
        queue.drain()
        XCTAssertEqual(PageWritings.strokes(room.drawn), PageWritings.asKept([first]), "taken off; the stroke before it stays")
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 1, "a removal holds it")
        XCTAssertEqual(queue.pending().count, 0)
    }

    /// Erasing writing that waited behind more than the queue keeps of kept ops still takes it off.
    /// Codex's second review of the N1 branch: the drain inside `erase` trimmed the erased op (past 40
    /// kept) before what it added was read, and the stroke stayed.
    func testErasingTheFirstOfManyWaitingStrokesTakesItOff() throws {
        let room = try room()
        queue.hold = 30
        let ops = (0..<41).map { StrokeOp(target: .writing(uid: room.uid), change: .add([Self.line(10, 20 + Double($0) * 3)]), lineEms: 1.5) }
        for op in ops { queue.add(op) }
        queue.erase([ops[0].id], go: UUID())
        queue.drain()
        let kept = PageWritings.strokes(room.drawn)
        XCTAssertEqual(kept.count, 40, "the erased one taken off, the others kept")
        XCTAssertFalse(kept.contains(PageWritings.asKept([Self.line(10, 20)])[0]), "not the erased one")
    }

    /// The save failed: the change is rolled back (nothing unsaved waits in the record), and it's kept
    /// later, once.
    func testAFailedSaveIsKeptAgainLaterOnce() throws {
        let room = try room()
        StudyActions.failSaves = true
        let stroke = Self.line(10, 20)
        let op = StrokeOp(target: .writing(uid: room.uid), change: .add([stroke]), lineEms: 1.5)
        queue.add(op)
        wait("its save failed") { queue.state(of: op.id) == .saveFailed }
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "rolled back")
        XCTAssertFalse(container.mainContext.hasChanges)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(queue.state(of: op.id), .saveFailed, "not retried in a loop")
        StudyActions.failSaves = false
        queue.drain()
        XCTAssertEqual(queue.state(of: op.id), .committed)
        XCTAssertEqual(PageWritings.strokes(room.drawn), PageWritings.asKept([stroke]), "the stroke once, not twice")
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    /// A failed save, then a rollback elsewhere on the study (a note's failed save, a refused Claude
    /// op): the retry keeps the stroke from the record as it is, never taking it as kept (data-safety
    /// review of N1: it was marked kept with an empty record).
    func testARollbackAfterAFailedSaveKeepsTheStrokeAgain() throws {
        let room = try room()
        StudyActions.failSaves = true
        let stroke = Self.line(10, 20)
        let op = StrokeOp(target: .writing(uid: room.uid), change: .add([stroke]), lineEms: 1.5)
        queue.add(op)
        wait("its save failed") { queue.state(of: op.id) == .saveFailed }
        container.mainContext.rollback()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "the rollback took it out")
        StudyActions.failSaves = false
        queue.drain()
        wait("kept again") { queue.state(of: op.id) == .committed && !PageWritings.isEmpty(room.drawn) }
        XCTAssertEqual(PageWritings.strokes(room.drawn), PageWritings.asKept([stroke]), "in the record, once")
        XCTAssertFalse(container.mainContext.hasChanges)
    }

    /// An eraser go keeps another earlier version when the record gained strokes since its first one
    /// (written in another window, or on another device): erased in the same go, they're still in an
    /// earlier version (data-safety review of N1: the go kept one version, without them).
    func testAnEraserGoKeepsAnotherVersionForStrokesGainedSince() throws {
        let room = try room()
        try actions.write(room, strokes: [Self.line(10, 20), Self.line(10, 50)], height: room.height)
        let go = UUID()
        let kept = PageWritings.strokes(room.drawn)
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([kept[0]], seen: room.drawn), go: go, lineEms: 1.5))
        wait("erased") { committed.count == 1 }
        // Elsewhere, meanwhile: D written in.
        let d = Self.line(10, 90)
        try actions.write(room, strokes: PageWritings.strokes(room.drawn) + [d], height: room.height)
        let dKept = PageWritings.asKept([d])[0]
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([dKept], seen: room.drawn), go: go, lineEms: 1.5))
        wait("erased again") { committed.count == 2 }
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 2, "D's erasing is kept as well as the first (lane N2)")
        XCTAssertTrue(try actions.bringBackNewestRemovals(room) > 0)
        XCTAssertTrue(PageWritings.strokes(room.drawn).contains(dKept), "and D comes back")
    }

    /// What an eraser go erased first stays in an earlier version through pruning: each version the
    /// go keeps for strokes gained since holds all the go's before it (Codex's review of the N1
    /// follow-up: 21 gained-and-erased strokes later, the 20 newest versions lacked it and the one
    /// with it was pruned).
    func testAnEraserGosFirstErasingSurvivesPruning() throws {
        let room = try room()
        let unrelated = Self.line(10, 100), a = Self.line(10, 20)
        try actions.write(room, strokes: [unrelated], height: room.height)
        actions.keepEarlier(room)  // today's first earlier version, kept by the day rule
        try actions.write(room, strokes: PageWritings.strokes(room.drawn) + [a], height: room.height)
        let aKept = PageWritings.asKept([a])[0]
        let go = UUID()
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([aKept], seen: room.drawn), go: go, lineEms: 1.5))
        wait("erased") { committed.count == 1 }
        for i in 0..<21 {
            let x = Self.line(10, 30 + Double(i) * 2)
            try actions.write(room, strokes: PageWritings.strokes(room.drawn) + [x], height: room.height)
            queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove(PageWritings.asKept([x]), seen: room.drawn), go: go, lineEms: 1.5))
            wait("erased \(i)") { committed.count == i + 2 }
        }
        XCTAssertEqual(PageWritings.strokes(room.drawn), PageWritings.asKept([unrelated]))
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 22, "every erasing kept, the go's first too (lane N2: none pruned)")
    }

    /// A stroke whose save failed, erased while it waits: when saves work again it's kept and taken
    /// off after it, never left on the page (Codex's second review of the N1 follow-up: the eraser
    /// asked for kept strokes only, and the stroke was kept later, erased or not).
    func testErasingAStrokeWhoseSaveFailedKeepsItOff() throws {
        let room = try room()
        StudyActions.failSaves = true
        let op = StrokeOp(target: .writing(uid: room.uid), change: .add([Self.line(10, 20)]), lineEms: 1.5)
        queue.add(op)
        wait("its save failed") { queue.state(of: op.id) == .saveFailed }
        queue.erase([op.id], go: UUID())
        StudyActions.failSaves = false
        queue.drain()
        XCTAssertTrue(PageWritings.isEmpty(room.drawn), "erased")
        XCTAssertTrue(queue.pending().isEmpty)
    }

    /// A long eraser go on a piece near its limit, written into elsewhere during the go: every erase
    /// is kept, none refused, each a removal that comes back (lane N2 retires the go's earlier copy,
    /// which once had to fit in one drawing and refused the erasing when it didn't).
    func testAnEraserGoOnABigPieceErasesAndKeepsEachRemoval() throws {
        let room = try room()
        try actions.write(room, strokes: (0..<80).map(Self.big), height: room.height)
        let first = PageWritings.strokes(room.drawn)[0]
        let go = UUID()
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .remove([first], seen: room.drawn), go: go, lineEms: 1.5))
        wait("erased", timeout: 60) { committed.count == 1 }
        try actions.write(room, strokes: PageWritings.strokes(room.drawn) + [Self.big(80)], height: room.height)
        let extra = PageWritings.asKept([Self.big(80)])[0]
        let second = StrokeOp(target: .writing(uid: room.uid), change: .remove([extra], seen: room.drawn), go: go, lineEms: 1.5)
        queue.add(second)
        wait("erased again", timeout: 60) { queue.state(of: second.id) == .committed }
        XCTAssertFalse(PageWritings.strokes(room.drawn).contains(extra))
        XCTAssertFalse(PageWritings.strokes(room.drawn).contains(first))
        XCTAssertEqual(actions.standingRemovals(room.uid).count, 2, "each erasing kept")
    }

    /// The debug commit hold keeps ops waiting; a drain (a page turn, a note switch) keeps them at once.
    func testADrainKeepsHeldOpsAtOnce() throws {
        let room = try room()
        queue.hold = 30
        queue.add(StrokeOp(target: .writing(uid: room.uid), change: .add([Self.line(10, 20)]), lineEms: 1.5))
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(queue.pending(room.uid).count, 1, "held")
        XCTAssertTrue(PageWritings.isEmpty(room.drawn))
        queue.drain()
        XCTAssertEqual(queue.pending().count, 0)
        XCTAssertEqual(PageWritings.strokes(room.drawn).count, 1)
    }

    // MARK: Lane tall-pages: a page grown past the old 6,000 units

    private func tallLeaf(_ page: String = "tall", height: Int, strokes: [DrawingData.Stroke] = []) throws -> WritingLeaf {
        let anchor = Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "h", quote: "example", startOffset: 0, endOffset: 7)
        let leaf = try actions.addLeaf(anchor)
        try actions.writeLeaf(leaf, page: page, baseline: [], drawing: DrawingData(width: 1300, height: height, paper: "grid", strokes: strokes))
        return leaf
    }

    private func add(_ stroke: DrawingData.Stroke, to leaf: WritingLeaf, page: String = "tall") -> StrokeOp {
        let op = StrokeOp(target: .leaf(uid: leaf.uid, page: page), change: .add([stroke]), lineEms: 1.5)
        queue.add(op); queue.drain(); wait("the stroke is kept") { queue.state(of: op.id) == .committed }
        return op
    }

    /// The split's bands by a page's reach: 6,000 for a page that never grew (the numbers every stored
    /// continuation was laid out by), a tall page's own height when it has a continuation, the tallest
    /// page when it has none; later bands 6,000 each; nothing clamped at the tallest page.
    func testOverflowSplitsAtThePagesReachAndLaterBandsStaySixThousand() throws {
        XCTAssertEqual(LeafContinuation.limit, 6000, "the join of every stored continuation")
        XCTAssertEqual(LeafContinuation.reach(height: 700, continues: false), 6000)
        XCTAssertEqual(LeafContinuation.reach(height: 6000, continues: true), 6000)
        XCTAssertEqual(LeafContinuation.reach(height: 6300, continues: true), 6300)
        XCTAssertEqual(LeafContinuation.reach(height: 6300, continues: false), 24_000)
        XCTAssertEqual(LeafContinuation.join(height: 5400), 6000)
        XCTAssertEqual(LeafContinuation.join(height: 9000), 9000)
        let geometry = WritingLeaves.Geometry(DrawingData(width: 1300, height: 6300, paper: "grid", strokes: []))
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 6200, 0.5], [1250, 6450, 0.5]])
        // Default reach: the old limit, as the existing tests' numbers have it.
        let old = try StrokeOps.paginateLeaf([stroke], space: LeafStrokeSpace(source: .init(uid: "p", geometry: geometry)), id: UUID())
        XCTAssertEqual(old.count, 2); XCTAssertTrue(old[0].strokes.isEmpty)
        XCTAssertEqual(old.last?.strokes.first?.points.map { $0[1] }, [200, 450])
        // P 6,300 with a continuation: its part ends at 6,300, the rest starts a page at 0.
        let parts = try StrokeOps.paginateLeaf([stroke], space: LeafStrokeSpace(source: .init(uid: "p", geometry: geometry), reach: 6300), id: UUID())
        XCTAssertEqual(parts.count, 2)
        guard parts.count == 2 else { return }
        XCTAssertEqual(parts[0].page, "p")
        XCTAssertEqual(parts[0].strokes[0].points.map { $0[1] }, [6200, 6300])
        XCTAssertEqual(parts[0].geometry.height, 6300, "its own height: nothing to grow")
        XCTAssertEqual(parts[1].strokes[0].points.map { $0[1] }, [0, 150])
        XCTAssertEqual(parts[1].geometry.continuationOf, "p")
        // A tall page with no continuation: its band runs to the tallest page; what's below that
        // goes on, in bands of 6,000, never flattened onto y 24,000.
        let far = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 23_900, 0.5], [100, 30_100, 0.5]])
        let bands = try StrokeOps.paginateLeaf([far], space: LeafStrokeSpace(source: .init(uid: "p", geometry: geometry), reach: 24_000), id: UUID())
        XCTAssertEqual(bands.count, 3)
        guard bands.count == 3 else { return }
        XCTAssertEqual(bands[0].strokes[0].points.map { $0[1] }, [23_900, 24_000])
        XCTAssertEqual(bands[0].geometry.height, 24_000, "the source is kept as tall as its reach, for the new page to join at")
        XCTAssertEqual(bands[1].strokes[0].points.map { $0[1] }, [0, 6000])
        XCTAssertEqual(bands[2].strokes[0].points.map { $0[1] }, [0, 100])
        XCTAssertEqual(bands[2].geometry.continuationOf, bands[1].page)
        // A page that never grew is never made taller by an overflow.
        let short = WritingLeaves.Geometry(DrawingData(width: 1300, height: 700, paper: "grid", strokes: []))
        let low = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[100, 5900, 0.5], [100, 6100, 0.5]])
        XCTAssertEqual(try StrokeOps.paginateLeaf([low], space: LeafStrokeSpace(source: .init(uid: "p", geometry: short)), id: UUID()).first?.geometry.height, 700)
    }

    /// A stroke at y 8,000 on a page grown to 12,000 stays on that page (it went to a new page 2,000
    /// down before), and the reader's eraser takes it off again: after the commit and in a fresh read.
    func testAStrokeBelowTheOldLimitStaysOnAGrownPageAndTheEraserTakesIt() throws {
        let leaf = try tallLeaf(height: 12_000)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 8000, 0.5], [1250, 8040, 0.5]])
        _ = add(stroke, to: leaf)
        var pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.map(\.0), ["tall"], "no continuation page")
        XCTAssertEqual(pages.first?.1.strokes, [stroke], "where it was written")
        XCTAssertEqual(pages.first?.1.height, 12_000)
        XCTAssertEqual(actions.leafPageGeometries(leaf).count, 1)
        // Erased from the reader: the op names the stroke as the page keeps it, y 8,000 and all.
        let seen = try PageWritings.encoded([stroke], cap: DrawingFormat.maxHeight)
        let erase = StrokeOp(target: .leaf(uid: leaf.uid, page: "tall"), change: .remove([stroke], seen: seen), go: UUID(), lineEms: 1.5)
        queue.add(erase); queue.drain(); wait("erased") { queue.state(of: erase.id) == .committed }
        XCTAssertTrue(actions.leafElements(leaf, page: "tall").isEmpty, "the eraser's stroke is gone")
        pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.first?.1.strokes, [])
        let fresh = StudyActions(context: ModelContext(container))
        XCTAssertTrue(fresh.leafElements(try XCTUnwrap(fresh.leaf(leaf.uid)), page: "tall").isEmpty, "and gone in a fresh read of the store")
    }

    /// P is 6,300 tall and has a continuation. A stroke from 6,200 to 6,450 leaves P's part ending at
    /// 6,300, where its continuation is laid out, and the rest on a new page from 0 to 150. P still
    /// reads 6,300 afterwards: the stroke's outline (4 units past its end) doesn't move the join.
    func testATallPageWithAContinuationSplitsAtItsOwnHeightAndKeepsIt() throws {
        let leaf = try tallLeaf("p", height: 6300)
        try actions.writeLeaf(leaf, page: "child", baseline: [], drawing: DrawingData(width: 1300, height: 150, paper: "grid", strokes: [Self.line(100, 40)]), continuationOf: "p")
        XCTAssertEqual(actions.leafPageGeometries(leaf)["child"]?.continuationOf, "p")
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 6200, 0.5], [1250, 6450, 0.5]])
        _ = add(stroke, to: leaf, page: "p")
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 3)
        let parent = try XCTUnwrap(pages.first { $0.0 == "p" }?.1)
        XCTAssertEqual(parent.strokes.first?.points.map { $0[1] }, [6200, 6300], "P's part ends at its own height")
        XCTAssertEqual(parent.height, 6300, "and P still reads 6,300: the outline, 6,304, isn't its height")
        XCTAssertEqual(actions.leafPageGeometries(leaf)["p"]?.height, 6300)
        let next = try XCTUnwrap(pages.first { $0.0 != "p" && $0.0 != "child" })
        XCTAssertEqual(next.1.strokes.first?.points.map { $0[1] }, [0, 150])
        XCTAssertEqual(actions.leafPageGeometries(leaf)[next.0]?.continuationOf, "p")
        XCTAssertEqual(pages.first { $0.0 == "child" }?.1.strokes.map { $0.points.map { $0[1] } }, [Array(repeating: 40, count: 6)], "the stored continuation is untouched")
        // A second crossing: the join still hasn't crept.
        _ = add(DrawingData.Stroke(tool: "marker", color: "gold", size: 40, points: [[300, 6250, 0.5], [320, 6400, 0.5]]), to: leaf, page: "p")
        XCTAssertEqual(actions.leafPages(leaf).first { $0.0 == "p" }?.1.height, 6300)
    }

    /// A tall page with no continuation runs to the tallest page. A stroke from 23,900 to 24,150
    /// leaves a part ending at 24,000 and a continuation from 0 to 150, and the page is kept 24,000
    /// tall in the same save, so the new page joins exactly where the stroke was split.
    func testOverflowPastTheTallestPageKeepsTheParentThatTallInTheSameSave() throws {
        let leaf = try tallLeaf(height: 23_800)
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 23_900, 0.5], [1250, 24_150, 0.5]])
        _ = add(stroke, to: leaf)
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2 else { return }
        XCTAssertEqual(pages[0].1.strokes.first?.points.map { $0[1] }, [23_900, 24_000])
        XCTAssertEqual(pages[1].1.strokes.first?.points.map { $0[1] }, [0, 150])
        XCTAssertEqual(actions.leafPageGeometries(leaf)["tall"]?.height, 24_000, "stored, not only read")
        XCTAssertEqual(pages[0].1.height, 24_000)
        XCTAssertEqual(actions.leafPageGeometries(leaf)[pages[1].0]?.continuationOf, "tall")
        for (_, page) in pages { XCTAssertNoThrow(try DrawingFormat.checked(page)) }
        let joined = pages[0].1.strokes + DrawingFormat.shifted(pages[1].1.strokes, dx: 0, dy: LeafContinuation.join(height: pages[0].1.height))
        XCTAssertEqual(DrawingSelection.bounds(joined), CGRect(x: 1196, y: 23_896, width: 58, height: 258), "the whole path, where it was drawn")
    }

    /// A stroke wholly below the tallest page (24,010 to 24,100) on a 23,800 page with no
    /// continuation: none of it stays on the page, yet the page is kept 24,000 tall (a piece with a
    /// geometry and no ink), so the stroke shows at 24,010, where it was drawn, not at 23,810 or 6,010.
    func testAStrokeWhollyBelowTheTallestPageStillStoresTheParentsHeight() throws {
        let library = try Library.inMemory(); try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "tall-pages-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2))
        try actions.writeLeaf(leaf, page: "tall", baseline: [], drawing: DrawingData(width: 1300, height: 23_800, paper: "grid", strokes: [Self.line(100, 200)]))
        let stroke = DrawingData.Stroke(tool: "pen", color: "red", size: 8, points: [[1200, 24_010, 0.5], [1250, 24_100, 0.5]])
        _ = add(stroke, to: leaf)
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2 else { return }
        XCTAssertEqual(pages[0].1.strokes.map { $0.points.map { $0[1] } }, [Array(repeating: 200, count: 6)], "nothing of it on the parent")
        XCTAssertEqual(actions.leafPageGeometries(leaf)["tall"]?.height, 24_000, "the parent's height is stored all the same")
        XCTAssertEqual(pages[1].1.strokes.first?.points.map { $0[1] }, [10, 100])
        // Where it shows: the continuation is laid out at the parent's join, now and in the history view.
        let blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
        XCTAssertEqual(blocks.map(\.leafJoin), [24_000, 6000])
        let offsets = PageWritings.roomOffsets(blocks, lineEms: 1.5, textWidthEms: 32.5)
        let top = try XCTUnwrap(offsets[blocks[0].uid]), below = try XCTUnwrap(offsets[blocks[1].uid])
        // 32.5 ems across 1,300 units: 40 units an em. One line for the leaf's heading above the first page.
        XCTAssertEqual(below - top, 1.5 + 24_000 / 40, accuracy: 0.001)
        XCTAssertEqual((below - top - 1.5) * 40 + (pages[1].1.strokes.first?.points.first?[1] ?? 0), 24_010, accuracy: 0.01, "the ink shows where it was drawn")
        model.historyMode = .asOf(.now.addingTimeInterval(1))
        let dated = try XCTUnwrap(model.historyBlocks()).filter { $0.leafUID == leaf.uid }
        XCTAssertEqual(dated.map(\.leafJoin), blocks.map(\.leafJoin), "the history view lays the join out as Now does")
        let then = PageWritings.roomOffsets(dated, lineEms: 1.5, textWidthEms: 32.5)
        XCTAssertEqual((then[dated[1].uid] ?? 0) - (then[dated[0].uid] ?? 0), below - top, accuracy: 0.001)
    }

    /// Typing at y 8,000 on a 12,000 page writes on that page and makes no new one (it went to a
    /// continuation at y 2,000 before); typed below the tallest page with no continuation, the words
    /// go on a new page and the parent is kept 24,000 tall in the same save.
    func testTypingBelowTheOldLimitStaysOnAGrownPage() throws {
        let leaf = try tallLeaf(height: 12_000)
        try actions.typeOnLeaf(leaf, page: "tall", point: CGPoint(x: 100, y: 8000), text: "Words typed low on a long page")
        var pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.map(\.0), ["tall"], "no new page uid")
        XCTAssertEqual(pages.first?.1.texts.map(\.y), [8000])
        XCTAssertEqual(pages.first?.1.height, 12_000)
        XCTAssertEqual(Set(actions.writingPieces(place: leaf.uid).compactMap(\.pageUID)), ["tall"])
        try actions.typeOnLeaf(leaf, page: "tall", point: CGPoint(x: 100, y: 24_010), text: "Past the foot")
        pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2 else { return }
        XCTAssertEqual(pages[1].1.texts.map(\.y), [10])
        XCTAssertEqual(actions.leafPageGeometries(leaf)[pages[1].0]?.continuationOf, "tall")
        XCTAssertEqual(actions.leafPageGeometries(leaf)["tall"]?.height, 24_000, "the parent is kept as tall as where the words were split")
        XCTAssertEqual(pages[0].1.texts.map(\.y), [8000], "what was on it stays where it was")
    }

    /// A leaf page's piece as another moment or another device wrote it: its ink and, when given, the page's size.
    private func piece(_ leaf: WritingLeaf, page: String, at: Date, height: Int? = nil, continuationOf: String? = nil, strokes: [DrawingData.Stroke] = []) {
        let uid = UUID().uuidString.lowercased()
        let made = WritingPiece(uid: uid, placeKind: "leaf", placeUID: leaf.uid, anchor: leaf.anchor, space: "drawing-1000",
            elements: strokes.enumerated().map { WritingElement.make($1, kind: "stroke", id: uid + "/" + String($0)) }, createdAt: at, device: "")
        made.pageUID = page
        made.pageGeometryJSON = height.map { WritingLeaves.Geometry(DrawingData(width: 1300, height: $0, paper: "grid", strokes: []), continuationOf: continuationOf).json }
        container.mainContext.insert(made)
    }

    /// The history view lays a continuation out where it was at that date: as of a time before its
    /// parent was grown, at 6,000 (though the parent's last stroke is drawn 10 units past that); as
    /// of after, and now, at the grown parent's height.
    func testTheHistoryViewJoinsAContinuationWhereItWasAtThatDate() throws {
        let library = try Library.inMemory(); try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        let model = AppModel(library: library, context: container.mainContext, defaults: UserDefaults(suiteName: "tall-pages-history-\(UUID().uuidString)")!, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let leaf = try actions.addLeaf(StudyActions.anchor(in: XCTUnwrap(library.chapter("Example", 1)), start: 2, end: 2))
        let base = Date.now
        piece(leaf, page: "p", at: base.addingTimeInterval(10), height: 6000,
              strokes: [.init(tool: "marker", color: "gold", size: 20, points: [[300, 5900, 0.5], [320, 6000, 0.5]])])
        piece(leaf, page: "c", at: base.addingTimeInterval(11), height: 150, continuationOf: "p",
              strokes: [.init(tool: "marker", color: "gold", size: 20, points: [[320, 0, 0.5], [340, 100, 0.5]])])
        // Later he opens the page in the box and adds room above its foot's writing: 9,000 tall, nothing new written.
        piece(leaf, page: "p", at: base.addingTimeInterval(100), height: 9000)
        try container.mainContext.save()
        func join(asOf seconds: TimeInterval?) throws -> (joins: [Double], offset: Double) {
            let blocks: [PageWritings.Block]
            if let seconds {
                model.historyMode = .asOf(base.addingTimeInterval(seconds))
                blocks = try XCTUnwrap(model.historyBlocks()).filter { $0.leafUID == leaf.uid }
            } else {
                model.historyMode = .now
                blocks = model.leafBlocks(book: "Example", chapter: 1).filter { $0.leafUID == leaf.uid }
            }
            XCTAssertEqual(blocks.map(\.pageUID), ["p", "c"])
            guard blocks.count == 2 else { return ([], 0) }
            let offsets = PageWritings.roomOffsets(blocks, lineEms: 1.5, textWidthEms: 32.5)
            return (blocks.map(\.leafJoin), (offsets[blocks[1].uid] ?? 0) - (offsets[blocks[0].uid] ?? 0))
        }
        // 32.5 ems across 1,300 units: 40 units an em; a line for the leaf's heading above its first page.
        let before = try join(asOf: 50)
        XCTAssertEqual(before.joins, [6000, 6000], "before the page grew: joined at 6,000")
        XCTAssertEqual(before.offset, 1.5 + 6000 / 40, accuracy: 0.001)
        let after = try join(asOf: 200)
        XCTAssertEqual(after.joins, [9000, 6000], "after: at the grown page's height")
        XCTAssertEqual(after.offset, 1.5 + 9000 / 40, accuracy: 0.001)
        let now = try join(asOf: nil)
        XCTAssertEqual(now.joins, after.joins, "Now agrees with the history view")
        XCTAssertEqual(now.offset, after.offset, accuracy: 0.001)
    }

    /// A later, smaller size on a page that was grown (a build from before this lane, saving at the
    /// same time, stores 6,000). Ink below 6,000 keeps the page tall, as far down as that ink, so
    /// nothing of it is cut or moved; with the room past 6,000 still empty the page reads as one that
    /// never grew, and its continuation is laid out at 6,000 again.
    func testALaterSmallerSizeKeepsAPageTallOnlyWhereItsInkIs() throws {
        let written = try tallLeaf(height: 12_000, strokes: [Self.line(100, 300), Self.line(100, 8000)])
        let empty = try tallLeaf(height: 12_000, strokes: [Self.line(100, 300)])
        for leaf in [written, empty] {
            piece(leaf, page: "tall", at: .now.addingTimeInterval(5), height: 6000)
            piece(leaf, page: "child", at: .now.addingTimeInterval(6), height: 150, continuationOf: "tall", strokes: [Self.line(100, 40)])
        }
        try container.mainContext.save()
        let kept = try XCTUnwrap(actions.leafPages(written).first { $0.0 == "tall" }?.1)
        XCTAssertEqual(actions.leafPageGeometries(written)["tall"]?.height, 6000, "the smaller size is the stored one")
        XCTAssertEqual(kept.height, 8000, "tall by its ink's own coordinate")
        XCTAssertEqual(kept.strokes.map { $0.points.first?[1] ?? 0 }, [300, 8000], "the ink where it was written")
        XCTAssertNoThrow(try DrawingFormat.checked(kept))
        XCTAssertEqual(LeafContinuation.join(height: kept.height), 8000, "its continuation below the ink, never over it")
        XCTAssertEqual(LeafContinuation.reach(height: kept.height, continues: true), 8000)
        let bare = try XCTUnwrap(actions.leafPages(empty).first { $0.0 == "tall" }?.1)
        XCTAssertEqual(bare.height, 6000, "the room past 6,000 was empty: the page reads as one that never grew")
        XCTAssertFalse(WritingLeaves.isTall(bare))
        XCTAssertEqual(LeafContinuation.join(height: bare.height), 6000)
        XCTAssertEqual(LeafContinuation.reach(height: bare.height, continues: true), 6000)
        XCTAssertEqual(actions.leafPages(empty).first { $0.0 == "child" }?.1.strokes.count, 1, "nothing lost")
    }
}
