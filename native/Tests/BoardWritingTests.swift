import SwiftData
import XCTest

/// Lane study-board-zones, writing on zones: the board's writing is the one drawing box, opened on a
/// zone's page (its own size, on zone paper, never grown by itself) or Book notes, hosted by the board;
/// ink past a zone's edge is saved where it was drawn; a save lands in the zone it was opened on even
/// when the zone moved meanwhile; the writing moves between zones saving first; Write Here Instead.
@MainActor
final class BoardWritingTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
    }

    private func makeModel() -> AppModel {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        // Recovery copies in a folder of the test's own: in the Mac's test host `Store.folder` is the installed
        // app's, and closing a board's box clears the copy there.
        model.continuity.folder = FileManager.default.temporaryDirectory.appendingPathComponent("WordsOfLifeTests-" + UUID().uuidString)
        model.location = .init(book: "Example", chapter: 1)
        return model
    }

    private func stroke(_ points: [[Double]]) -> DrawingData.Stroke {
        .init(tool: "pen", color: "red", size: 3, points: points.map { [$0[0], $0[1], 0.5] })
    }

    /// The data-safety review's B2: a zone page whose saved elements came stroke, shape, then text box (saved in
    /// that order), reopened in the box with its canvas history, takes a new stroke at the lift and the next
    /// ones (fails before: the save's quick path paired the text box's identity with the shape's body and
    /// threw "An immutable canvas identity changed its content" at every save of that page).
    func testAQuickSaveOnAPageWithAShapeThenATextKeepsEveryIdentity() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try model.actions.addBoardZone(board, title: "Beatitudes", chapters: [5], x: 40, y: 40, width: 600, height: 400)
        let page = UUID().uuidString.lowercased()
        var d = DrawingData(width: 600, height: 400, paper: DrawingFormat.zonePaper, strokes: [stroke([[10, 10], [80, 20]])])
        try model.actions.writeLeaf(zone, page: page, baseline: [], drawing: d)
        d.shapes = [.init(kind: "rect", points: [[100, 100], [200, 100], [200, 160], [100, 160]], color: "blue", size: 3)]
        try model.actions.writeLeaf(zone, page: page, baseline: model.actions.leafElements(zone, page: page), drawing: d)
        d.texts = [.init(x: 20, y: 200, width: 200, size: 24, color: "ink", text: "Blessed")]
        try model.actions.writeLeaf(zone, page: page, baseline: model.actions.leafElements(zone, page: page), drawing: d)
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        let request = try XCTUnwrap(model.drawing)
        let controller = DrawingController()
        model.activeDrawing = controller
        controller.usesLeafHistory = true
        controller.leafHistory.quickAppends = true  // as DrawingSheet sets it for a board's leaf
        controller.leafBaseline = request.leafBaseline
        controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
        controller.saved(try XCTUnwrap(request.initial))
        var now = try XCTUnwrap(request.initial)
        for i in 0..<3 {
            now.strokes.append(stroke([[30, 250 + Double(i) * 20], [300, 260 + Double(i) * 20]]))
            XCTAssertTrue(model.keepLeafDrawing(now, close: false), "stroke \(i): \(model.problem ?? "")")
        }
        let saved = try XCTUnwrap(model.actions.leafPages(zone).first?.1)
        XCTAssertEqual(saved.strokes.count, 4); XCTAssertEqual(saved.texts.map(\.text), ["Blessed"]); XCTAssertEqual(saved.shapes.count, 1)
    }

    /// Lane leaf-tabs' refused landing (2026-12-05): a board's canvas stays the window's when its box ends, until
    /// the next box appears, as every canvas did before leaves had tabs. The board's view follows Book notes'
    /// canvas through `activeDrawing`; let go the moment the box ended, the board's next redraw read Book notes'
    /// new canvas as moved to its first place and the view jumped to the board's corner (fails before: nil).
    /// No saver reads it as another request's own.
    func testABoardsCanvasStaysTheWindowsUntilTheNextBoxAppears() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try model.actions.addBoardZone(board, title: "Beatitudes", chapters: [5], x: 40, y: 40, width: 600, height: 400)
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: nil), model.problem ?? "")
        let notes = try XCTUnwrap(model.drawing)
        let first = DrawingController()
        model.boxAppeared(first, request: notes)
        XCTAssertTrue(first.requestOnBoard)
        // The writing moves to a zone: Book notes' box ends, the zone's hasn't appeared yet.
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid), model.problem ?? "")
        let moved = try XCTUnwrap(model.drawing)
        XCTAssertEqual(moved.leafUID, zone.uid)
        XCTAssertTrue(model.activeDrawing === first, "Book notes' canvas is still the one the board's view reads")
        XCTAssertNil(model.ownController(moved), "and is never read as the zone's own")
        let second = DrawingController()
        model.boxAppeared(second, request: moved)
        XCTAssertTrue(model.activeDrawing === second)
        XCTAssertTrue(model.ownController(moved) === second)
        // Writing off (Set Up Zones, Done): the zone's canvas stays until Book notes' appears.
        XCTAssertTrue(model.leaveBoardWriting(board), model.problem ?? "")
        XCTAssertNil(model.drawing)
        XCTAssertTrue(model.activeDrawing === second)
        // An ordinary leaf opened next, its own box not yet on screen: the board's canvas is never read as its
        // own, and parking it writes nothing on its page.
        let leaf = try model.actions.addLeaf(try StudyActions.anchor(in: try XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1))
        try model.actions.writeLeaf(leaf, page: "p1", baseline: [], drawing: DrawingData(height: 1000, paper: "plain", strokes: [stroke([[10, 10], [80, 20]])]))
        try model.actions.saveWaiting()
        model.openLeaf(leaf)
        let tabbed = try XCTUnwrap(model.drawing)
        XCTAssertEqual(tabbed.leafUID, leaf.uid, model.problem ?? "")
        XCTAssertTrue(model.activeDrawing === second, "the board's canvas, until the leaf's box appears")
        XCTAssertNil(model.ownController(tabbed))
        if tabbed.leafTab != nil { XCTAssertTrue(model.parkLeafBox(), model.problem ?? "") }
        XCTAssertEqual(model.actions.leafPage(leaf, page: "p1")?.strokes.count, 1, "its page is as it was saved")
    }

    /// The data-safety review's S1: the quick save at a lift still counts the whole page's points, so a page at
    /// the 400,000-point limit refuses one more stroke, as the whole-page save does, instead of being pushed
    /// past the limit and failing every whole-page save after (fails before: the quick path took it).
    func testTheQuickSaveKeepsTheWholePagesPointLimit() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try model.actions.addBoardZone(board, title: "Full", chapters: [6], x: 40, y: 40, width: 1000, height: 1000)
        var long: [[Double]] = []
        for i in 0..<5000 {
            let x: Double = Double(i % 900) + 10, y: Double = Double(i / 900) * 10 + 10
            long.append([x, y, 0.5])
        }
        let full = DrawingData(width: 1000, height: 1000, paper: DrawingFormat.zonePaper,
                               strokes: (0..<80).map { _ in DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: long) })
        try model.actions.writeLeaf(zone, page: UUID().uuidString.lowercased(), baseline: [], drawing: full)
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        var page = try XCTUnwrap(model.drawing?.initial)
        XCTAssertEqual(page.strokes.reduce(0) { $0 + $1.points.count }, DrawingFormat.maxPoints)
        page.strokes.append(stroke([[10, 900], [200, 910]]))
        XCTAssertFalse(model.keepLeafDrawing(page, close: false), "one point past the page's limit is refused")
        XCTAssertTrue(model.problem?.contains("too detailed") == true, model.problem ?? "")
        XCTAssertEqual(model.actions.leafPages(zone).first?.1.strokes.count, 80, "nothing pushed past the limit")
    }

    /// The data-safety review's S2: a first stroke in a zone whose page can't take it (full, 10,000 strokes) is
    /// never dropped without a word: the box moves there with the stroke waiting to go on its canvas as unsaved
    /// ink (`boardStrokeWaiting`), where its save, recovery copy and the full zone's word hold it; and a first
    /// stroke in a zone that can take it is kept there before this page's save.
    func testAFirstStrokeAFullZoneCantTakeWaitsOnItsCanvas() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let open = try model.actions.addBoardZone(board, title: "Open", chapters: [5], x: 40, y: 40, width: 400, height: 300)
        let full = try model.actions.addBoardZone(board, title: "Full", chapters: [6], x: 500, y: 40, width: 1000, height: 1000)
        let dot = (0..<DrawingFormat.maxStrokes).map { i in DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[Double(i % 900) + 10, Double(i / 900) * 10 + 10, 0.5]]) }
        try model.actions.writeLeaf(full, page: UUID().uuidString.lowercased(), baseline: [], drawing: DrawingData(width: 1000, height: 1000, paper: DrawingFormat.zonePaper, strokes: dot))
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: open.uid))
        let first = stroke([[20, 950], [300, 960]])
        XCTAssertTrue(model.writeOnBoard(board, zone: full.uid, firstStroke: first))
        XCTAssertEqual(model.drawing?.leafUID, full.uid, "the box moved to the full zone")
        XCTAssertEqual(model.boardStrokeWaiting?.leaf, full.uid)
        XCTAssertEqual(model.boardStrokeWaiting?.stroke, first, "the stroke waits for the canvas, not dropped")
        XCTAssertEqual(model.actions.leafPages(full).first?.1.strokes.count, DrawingFormat.maxStrokes)
        // A zone that can take it keeps it at once, the box moving after.
        let second = stroke([[30, 30], [200, 40]])
        XCTAssertTrue(model.writeOnBoard(board, zone: open.uid, firstStroke: second))
        XCTAssertEqual(model.actions.leafPages(open).first?.1.strokes, [second])
    }

    /// Lane board-finger-cards, re-check 2026-12-12: a finger's stroke the Pencil took over from (a palm, Draw with
    /// Finger on) is held while the Pencil writes and kept on its own zone's page, the writing never moved for it: when
    /// the Pencil's stroke moves the writing (onto the same zone too), and on every way the board's writing closes.
    func testAFingersStrokeSetAsideIsKeptOnItsOwnZoneWithoutMovingTheWriting() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let a = try model.actions.addBoardZone(board, title: "A", chapters: [5], x: 40, y: 40, width: 400, height: 300)
        let b = try model.actions.addBoardZone(board, title: "B", chapters: [6], x: 500, y: 40, width: 400, height: 300)
        func aside(_ zone: String?, _ s: DrawingData.Stroke) { model.boardStrokesAside.append(.init(board: board.uid, zone: zone, origin: .zero, size: CGSize(width: 400, height: 300), stroke: s)) }
        func strokes(_ leaf: WritingLeaf) -> [DrawingData.Stroke] { model.actions.leafPages(leaf).first?.1.strokes ?? [] }
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: a.uid))
        let box = try XCTUnwrap(model.drawing)

        // The Pencil wrote on the canvas of A and lifted.
        let finger = stroke([[10, 10], [80, 20]])
        aside(b.uid, finger)
        model.keepBoardStrokesAside()
        XCTAssertEqual(strokes(b), [finger], "kept on its own zone's page")
        XCTAssertEqual(model.drawing?.id, box.id, "the writing never moved")
        XCTAssertTrue(model.boardStrokesAside.isEmpty, "once")
        model.keepBoardStrokesAside()
        XCTAssertEqual(strokes(b), [finger])

        // The Pencil wrote on B's catcher, where the finger had: both on B's page, the finger's first.
        let second = stroke([[30, 30], [90, 40]]), pencil = stroke([[200, 200], [300, 220]])
        aside(b.uid, second)
        XCTAssertTrue(model.writeOnBoard(board, zone: b.uid, firstStroke: pencil))
        XCTAssertEqual(model.drawing?.leafUID, b.uid)
        XCTAssertEqual(strokes(b), [finger, second, pencil])
        XCTAssertEqual(model.drawing?.initial?.strokes, [finger, second, pencil], "and in the box that opened there")

        // The board's writing closes with one still held, and Book notes' is made for it.
        let third = stroke([[50, 50], [90, 90]])
        aside(a.uid, third); aside(nil, third)
        XCTAssertTrue(model.leaveBoardWriting(board))
        XCTAssertEqual(strokes(a), [third])
        XCTAssertEqual(try strokes(model.actions.openAreaLeaf(board)), [third])
        XCTAssertNil(model.drawing)
        // No box open: still kept.
        aside(a.uid, finger)
        XCTAssertTrue(model.leaveBoardWriting(board))
        XCTAssertEqual(strokes(a), [third, finger])
    }

    /// A page that can't take it (a full zone) has the stroke set aside waiting for its box, beside the Pencil's own.
    func testAStrokeSetAsideForAFullZoneWaitsBesideThePencils() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let full = try model.actions.addBoardZone(board, title: "Full", chapters: [6], x: 500, y: 40, width: 1000, height: 1000)
        let dot = (0..<DrawingFormat.maxStrokes).map { i in DrawingData.Stroke(tool: "pen", color: "ink", size: 2, points: [[Double(i % 900) + 10, Double(i / 900) * 10 + 10, 0.5]]) }
        try model.actions.writeLeaf(full, page: UUID().uuidString.lowercased(), baseline: [], drawing: DrawingData(width: 1000, height: 1000, paper: DrawingFormat.zonePaper, strokes: dot))
        model.boardOnScreen = board.uid
        let finger = stroke([[10, 10], [80, 20]]), pencil = stroke([[20, 950], [300, 960]])
        model.boardStrokesAside = [.init(board: board.uid, zone: full.uid, origin: .zero, size: CGSize(width: 1000, height: 1000), stroke: finger)]
        XCTAssertTrue(model.writeOnBoard(board, zone: full.uid, firstStroke: pencil))
        XCTAssertEqual(model.boardStrokesWaiting.map(\.stroke), [finger, pencil], "neither dropped")
        XCTAssertEqual(Set(model.boardStrokesWaiting.map(\.leaf)), [full.uid])
        XCTAssertNotNil(model.problem)
    }

    func testARestingPalmIsNoStroke() {
        XCTAssertFalse(StudyBoards.isInk(stroke([[10, 10]]), zoom: 1))
        XCTAssertFalse(StudyBoards.isInk(stroke([[10, 10], [13, 10]]), zoom: 1), "under 4 screen points")
        XCTAssertTrue(StudyBoards.isInk(stroke([[10, 10], [13, 10]]), zoom: 2), "6 on the screen at 200%")
        XCTAssertTrue(StudyBoards.isInk(stroke([[10, 10], [10, 14]]), zoom: 1))
        XCTAssertFalse(StudyBoards.isInk(stroke([[10, 10], [40, 10]]), zoom: 0.1))
    }

    /// Only a study board's box keeps the page it captured last for the quick save: every other leaf's canvas
    /// history keeps none, so its captures and saves compare no whole pages (the speed gate's page move and End
    /// sermon on a sermon's page slowed when every leaf's did).
    func testOnlyABoardsHistoryKeepsAPageForQuickSaves() {
        let page = DrawingData(width: 1000, height: 1000, paper: "plain", strokes: [stroke([[10, 10], [80, 20]])])
        let other = LeafWritingHistory()
        _ = other.capture(page, baseline: [])
        XCTAssertFalse(other.holdsQuickCapture, "a sermon's or a note's leaf keeps no page")
        let board = LeafWritingHistory()
        board.quickAppends = true
        _ = board.capture(page, baseline: [])
        XCTAssertTrue(board.holdsQuickCapture)
    }

    /// The box's head names a board's page as he knows it: a zone by its name, a zone with none by its book and
    /// chapter ("Matthew 8"), Book notes by its name; never "Matthew 8:0" (fails before: the head read the
    /// leaf's anchor, verse 0). Notes' "Writing on …" line says the same.
    func testTheBoxsHeadNamesAZoneAndBookNotesNotVerseZero() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let named = try model.actions.addBoardZone(board, title: "Beatitudes", chapters: [5], x: 40, y: 40, width: 400, height: 300)
        let unnamed = try model.actions.addBoardZone(board, title: "Miracles", chapters: [8, 9], x: 500, y: 40, width: 400, height: 300)
        unnamed.title = ""
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: named.uid))
        XCTAssertEqual(model.writingHeading(try XCTUnwrap(model.editing)), "Beatitudes")
        XCTAssertTrue(model.writeOnBoard(board, zone: unnamed.uid))
        XCTAssertEqual(model.writingHeading(try XCTUnwrap(model.editing)), "Matthew 8")
        XCTAssertEqual(model.heading(unnamed.anchor), "Matthew 8")
        XCTAssertTrue(model.writeOnBoard(board, zone: nil))
        XCTAssertEqual(model.writingHeading(try XCTUnwrap(model.editing)), "Matthew · Book notes")
        XCTAssertFalse(model.heading(named.anchor).contains(":0"), model.heading(named.anchor))
        // A note on the Bible keeps its reference.
        XCTAssertEqual(model.heading(Anchor(book: "Example", chapter: 1, start: 2, end: 2, sourceHash: "", quote: "", startOffset: 0, endOffset: 0)).hasSuffix(":2"), true)
    }

    /// A board's page is no note: the board's writing never holds up the notes column. Opening a note's editor
    /// (canReplaceEditor) saves the board's page and closes its box rather than refusing ("Close the drawing box
    /// first"), All notes opens while the board writes, and no board leaf leaves its own editing context behind
    /// however the box ends (fails before: refused, and All notes said "Save or discard your note first").
    func testTheBoardsWritingNeverHoldsUpTheNotesColumn() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try model.actions.addBoardZone(board, title: "Beatitudes", chapters: [5], x: 40, y: 40, width: 400, height: 300)
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        XCTAssertTrue(model.canReplaceEditor(), model.problem ?? "")
        XCTAssertNil(model.drawing, "the board's box saved and closed for the note")
        XCTAssertNil(model.editing, "no board context left behind")
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        XCTAssertTrue(model.showAllNotes(), model.problem ?? "")
        XCTAssertTrue(model.writeOnBoard(board, zone: nil) || model.drawing?.boardUID == board.uid)
        model.drawing = nil  // the box ended any other way (Done)
        XCTAssertNil(model.editing.flatMap { StudyBoards.placeName($0.anchor) }, "no board context left behind")
    }

    /// Through the leaf's own way in (`openLeaf`, as Pages › New Page and search open it): a zone's new page
    /// is the zone's size on zone paper, not the box's 1000-tall page on the box's paper (fails before the
    /// writing step: 1000 × 1000 on "plain"), and a stroke past its edge is saved where it was drawn.
    func testAZoneOpensAtItsOwnSizeAndKeepsInkPastItsEdge() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try model.actions.addBoardZone(board, title: "Genealogy", chapters: [1], x: 300.4, y: 200, width: 520, height: 360)
        model.openLeaf(zone)
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.leafUID, zone.uid)
        let page = try XCTUnwrap(request.initial)
        XCTAssertEqual([page.width, page.height], [520, 360], "the zone's own size")
        XCTAssertEqual(page.paper, "zone", "blank zone paper")
        XCTAssertFalse(DrawingFormat.growsByItself(page.paper), "a zone's page never grows as he writes lower")
        XCTAssertTrue(DrawingFormat.growsByItself("plain"))
        var drawn = page
        drawn.strokes = [stroke([[-120, 40], [260, 180], [700, 410.5]])]  // left of it, and past its width and foot
        XCTAssertTrue(model.keepLeafDrawing(drawn, close: false), model.problem ?? "")
        let saved = try XCTUnwrap(model.actions.leafPages(zone).first?.1)
        XCTAssertEqual(saved.strokes.first?.points.map { [$0[0], $0[1]] }, [[-120, 40], [260, 180], [700, 410.5]], "kept where it was drawn")
        XCTAssertEqual([saved.width, saved.height], [520, 360], "and the page didn't grow to take it")
    }

    func testTheBoardHostsItsBoxAndBookNotesIsTheWholeSheet() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "The King Has Come", book: "Matthew")
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: nil))
        let request = try XCTUnwrap(model.drawing)
        XCTAssertEqual(request.boardUID, board.uid)
        XCTAssertEqual(request.leafUID, StudyBoards.openAreaUID(board.uid), "outside every zone: Book notes")
        XCTAssertEqual(request.initial.map { [$0.width, $0.height] }, [6000, 24000])
        XCTAssertTrue(model.boxHostedByPage(request), "the board on screen hosts it, so the window's sheet doesn't")
        model.boardOnScreen = nil
        XCTAssertFalse(model.boxHostedByPage(request), "off screen, it opens as any leaf's box does")
    }

    /// The touch-down rule at the box: a touch in another zone saves this page (only if it changed) and moves
    /// the box there; the saved ink stays in the zone where it was drawn.
    func testMovingTheWritingToAnotherZoneSavesThisPageFirst() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let a = try model.actions.addBoardZone(board, title: "A", chapters: [5], x: 0, y: 0, width: 600, height: 400)
        let b = try model.actions.addBoardZone(board, title: "B", chapters: [6], x: 800, y: 0, width: 600, height: 400)
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: a.uid))
        var page = try XCTUnwrap(model.drawing?.initial)
        page.strokes = [stroke([[10, 10], [650, 30]])]
        XCTAssertTrue(model.keepLeafDrawing(page, close: false))
        XCTAssertTrue(model.writeOnBoard(board, zone: b.uid), "\(model.problem ?? "") | \(model.message ?? "") | editing \(String(describing: model.editing?.title)) unsaved \(String(describing: model.editing?.isUnsaved))")
        XCTAssertEqual(model.drawing?.leafUID, b.uid)
        XCTAssertEqual(model.drawing?.boardUID, board.uid)
        XCTAssertEqual(model.actions.leafPages(a).first?.1.strokes.count, 1, "A keeps its stroke")
        XCTAssertTrue(model.actions.leafPages(b).isEmpty, "B got nothing it wasn't written on")
        XCTAssertTrue(model.writeOnBoard(board, zone: b.uid), "the same zone again: nothing to do")
    }

    /// A save taken after a sync moved the zone lands in the zone it was opened on, in the zone's own units
    /// (never shifted by the move), and the moved zone carries its ink.
    func testADelayedSaveLandsInItsZoneAndAMovedZoneCarriesItsInk() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try model.actions.addBoardZone(board, title: "Mount", chapters: [5, 6, 7], x: 100, y: 100, width: 500, height: 300)
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        var page = try XCTUnwrap(model.drawing?.initial)
        page.strokes = [stroke([[20, 30], [480, 290]])]
        // Another device moves and sizes the zone before this page saves.
        try model.actions.placeBoardZone(board, zone: zone.uid, x: 2400.5, y: 900, width: 800, height: 500)
        XCTAssertTrue(model.keepLeafDrawing(page, close: false))
        let saved = try XCTUnwrap(model.actions.leafPages(zone).first?.1)
        XCTAssertEqual(saved.strokes.first?.points.map { [$0[0], $0[1]] }, [[20, 30], [480, 290]])
        let place = try XCTUnwrap(model.actions.boardZones(board).first?.place)
        XCTAssertEqual(place.frame, CGRect(x: 2400.5, y: 900, width: 800, height: 500))
        // On the board the ink is drawn from the zone's corner: the move carried it.
        let onBoard = saved.strokes[0].points.map { CGPoint(x: place.x + $0[0], y: place.y + $0[1]) }
        XCTAssertEqual(onBoard.first, CGPoint(x: 2420.5, y: 930))
        // Opened again after the corner drag made it bigger: the page is the zone's size, its ink untouched.
        XCTAssertTrue(model.saveAndCloseOpenBox(said: nil))
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        let reopened = try XCTUnwrap(model.drawing?.initial)
        XCTAssertEqual([reopened.width, reopened.height], [800, 500])
        XCTAssertEqual(reopened.strokes.first?.points.map { [$0[0], $0[1]] }, [[20, 30], [480, 290]])
    }

    /// Write Here Instead: the box open on another page is saved and closed, then the board writes.
    func testWriteHereInsteadSavesTheOtherPageAndOpensTheBoard() throws {
        let model = makeModel()
        let other = try model.actions.createStudyBoard(title: "", book: "Romans")
        let elsewhere = try model.actions.addBoardZone(other, title: "Romans 8", chapters: [8], x: 0, y: 0, width: 400, height: 300)
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        model.openLeaf(elsewhere)
        var page = try XCTUnwrap(model.drawing?.initial)
        page.strokes = [stroke([[5, 5], [100, 100]])]
        XCTAssertTrue(model.keepLeafDrawing(page, close: false))
        model.boardOnScreen = board.uid
        XCTAssertFalse(model.writeOnBoard(board, zone: nil), "another box is open: the board doesn't take it by itself")
        XCTAssertEqual(model.boxElsewhereName(board), "“Romans 8” on another board")
        XCTAssertTrue(model.writeHereInstead(board))
        XCTAssertEqual(model.drawing?.boardUID, board.uid)
        XCTAssertEqual(model.actions.leafPages(elsewhere).first?.1.strokes.count, 1, "the other page was kept")
        XCTAssertNil(model.boxElsewhereName(board))
        XCTAssertTrue(model.leaveBoardWriting(board))
        XCTAssertNil(model.drawing)
    }

    /// The pitch's speed check: on a board of 10 full zones (442 strokes each, his fullest page) and Book notes,
    /// a save after one more stroke in one zone reads and writes only that zone's page. Measured against the
    /// same ink (4,420 strokes) on one page, which every save of one canvas would read. Timings are printed;
    /// the assertion is only that the zone's save is the smaller one, since other builds load this Mac.
    func testSpeedASaveInOneOfTenFullZones() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "", book: "Matthew")
        func full(_ seed: Int, width: Int, height: Int, count: Int) -> [DrawingData.Stroke] {
            (0..<count).map { i in
                let y = Double((i * 7 + seed) % max(1, height - 20)) + 10
                return stroke((0..<60).map { j in [Double((j * 6 + i) % max(1, width - 10)) + 5, y + sin(Double(j) / 5) * 4] })
            }
        }
        var zones: [WritingLeaf] = []
        for z in 0..<10 {
            let leaf = try model.actions.addBoardZone(board, title: "Z\(z)", chapters: [z + 1], x: Double(z % 5) * 1100, y: Double(z / 5) * 2600,
                                                      width: 1000, height: 2400)
            try model.actions.writeLeaf(leaf, page: "page-\(z)", baseline: [],
                                        drawing: DrawingData(width: 1000, height: 2400, paper: "zone", strokes: full(z, width: 1000, height: 2400, count: 442)))
            zones.append(leaf)
        }
        let open = try model.actions.openAreaLeaf(board)
        try model.actions.writeLeaf(open, page: "open", baseline: [],
                                    drawing: DrawingData(width: 6000, height: 24000, paper: "zone", strokes: full(99, width: 6000, height: 24000, count: 200)))
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zones[3].uid))
        var page = try XCTUnwrap(model.drawing?.initial)
        XCTAssertEqual(page.strokes.count, 442)
        page.strokes.append(stroke([[100, 100], [300, 140]]))
        let zoneBegan = Date()
        XCTAssertTrue(model.keepLeafDrawing(page, close: false), model.problem ?? "")
        let zoneSave = Date().timeIntervalSince(zoneBegan)
        XCTAssertEqual(model.actions.leafPages(zones[3]).first?.1.strokes.count, 443)
        XCTAssertEqual(model.actions.leafPages(zones[4]).first?.1.strokes.count, 442, "no other zone's page was written")
        XCTAssertTrue(model.saveAndCloseOpenBox(said: nil))
        // The store's own write of one more stroke, as the big page's below is timed.
        let zoneBaseline = model.actions.leafElements(zones[3], page: "page-3")
        var again = try XCTUnwrap(model.actions.leafPages(zones[3]).first?.1)
        again.strokes.append(stroke([[120, 300], [320, 340]]))
        let writeBegan = Date()
        try model.actions.writeLeaf(zones[3], page: "page-3", baseline: zoneBaseline, drawing: again)
        let zoneWrite = Date().timeIntervalSince(writeBegan)

        // The same ink on one tall page (one canvas over the board), and the same one-stroke save on it.
        let note = WritingLeaf(uid: "one-page", anchor: try StudyActions.anchor(in: try XCTUnwrap(library.chapter("Example", 1)), start: 1, end: 1))
        container.mainContext.insert(note); try container.mainContext.save()
        let all = (0..<10).flatMap { full($0, width: 1000, height: 24000, count: 442) }
        try model.actions.writeLeaf(note, page: "big", baseline: [], drawing: DrawingData(width: 1000, height: 24000, paper: "plain", strokes: all))
        let baseline = model.actions.leafElements(note, page: "big")
        var big = try XCTUnwrap(model.actions.leafPages(note).first?.1)
        big.strokes.append(stroke([[100, 100], [300, 140]]))
        let bigBegan = Date()
        try model.actions.writeLeaf(note, page: "big", baseline: baseline, drawing: big)
        let bigSave = Date().timeIntervalSince(bigBegan)
        print(String(format: "board-zones speed: the box's save in one zone %.3f s; the store's write in one zone %.3f s; the same ink on one page %.3f s",
                     zoneSave, zoneWrite, bigSave))
        XCTAssertLessThan(zoneWrite, bigSave, "a zone's save reads only its own page")
    }
}
