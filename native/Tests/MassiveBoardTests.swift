import Darwin
import SwiftData
import XCTest

/// Lane study-board-zones: the massive board (Model/MassiveBoardFixture.swift). The everyday suite builds it
/// at a tenth of its ink; `TEST_RUNNER_WOL_MASSIVE=1` builds it whole (about 103,000 strokes) for the numbers
/// in the lane's record. Each test prints what it measured.
@MainActor
final class MassiveBoardTests: XCTestCase {
    var container: ModelContainer!
    var library: Library!
    var defaults: UserDefaults!
    var model: AppModel!
    var built: MassiveBoard.Built!
    static var scale: Double { ProcessInfo.processInfo.environment["WOL_MASSIVE"] == "1" ? 1 : 0.1 }

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        try library.add(try XCTUnwrap(ScriptureParser.parse(Data(exampleSource.utf8))))
        defaults = UserDefaults(suiteName: "WordsOfLifeTests-\(UUID().uuidString)")
        model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        model.location = .init(book: "Example", chapter: 1)
        let began = Date()
        built = try MassiveBoard.build(model.actions, scale: Self.scale)
        print(String(format: "massive board: built %d strokes at scale %.1f in %.1f s", built.strokes, Self.scale, Date().timeIntervalSince(began)))
    }

    private static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }

    private func pieceCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for p in try! container.mainContext.fetch(FetchDescriptor<WritingPiece>()) { counts[p.placeUID, default: 0] += 1 }
        return counts
    }

    private func changeCounts() -> [String: Int] {
        var counts: [String: Int] = [:]
        for c in try! container.mainContext.fetch(FetchDescriptor<WritingChange>()) { counts[c.placeUID, default: 0] += 1 }
        return counts
    }

    /// Target 1, the model's part: what the board reads as it opens (its merged rows, zones, cards and arrows,
    /// Book notes' page, and the pages of the zones near its view, `StudyBoards.nearRect`/`isNear`, as the board
    /// page reads them), under 1 s on the Mac, at the board's corner and at zone 27's (the iPad test's view), and
    /// memory. Reading every page, which the board no longer does, is printed beside it.
    func testOpeningTheMassiveBoardReadsWhatItShowsQuickly() throws {
        let before = Self.residentMB()
        func open(view: CGSize, pan: CGSize) throws -> (seconds: Double, zones: Int, strokes: Int) {
            // A context of its own: nothing it reads is already in a leaf cache (as on opening the app).
            let reader = StudyActions(context: ModelContext(container))
            let began = Date()
            let board = try XCTUnwrap(reader.studyBoard(built.board.uid))
            let zones = reader.boardZones(board)
            let near = StudyBoards.nearRect(view: view, zoom: 1, pan: pan)
            var strokes = reader.leaf(built.open.uid).flatMap { reader.leafPages($0).first?.1.strokes.count } ?? 0, read = 0
            for zone in zones where StudyBoards.isNear(zone.place, origin: CGPoint(x: zone.place.x, y: zone.place.y), reach: nil, near: near) {
                strokes += reader.leafPages(try XCTUnwrap(zone.leaf)).first?.1.strokes.count ?? 0
                read += 1
            }
            let cards = reader.boardCards(board), arrows = reader.boardArrows(board)
            XCTAssertEqual(zones.count, 28); XCTAssertEqual(cards.count, 40); XCTAssertEqual(arrows.count, 30)
            return (Date().timeIntervalSince(began), read, strokes)
        }
        let corner = try open(view: CGSize(width: 1200, height: 900), pan: .zero)
        let z27 = try XCTUnwrap(model.actions.boardZones(built.board).dropFirst(27).first?.place)
        let at27 = try open(view: CGSize(width: 1200, height: 900), pan: CGSize(width: -(z27.frame.maxX - 600), height: -(z27.frame.maxY - 480)))
        let after = Self.residentMB()
        print(String(format: "massive board: opening read %d zones' pages (%d strokes) in %.3f s at the corner, %d (%d strokes) in %.3f s at zone 27; resident %.0f -> %.0f MB",
                     corner.zones, corner.strokes, corner.seconds, at27.zones, at27.strokes, at27.seconds, before, after))
        let everyReader = StudyActions(context: ModelContext(container))
        let everyBegan = Date()
        var every = 0
        for zone in everyReader.boardZones(try XCTUnwrap(everyReader.studyBoard(built.board.uid))) {
            every += everyReader.leafPages(try XCTUnwrap(zone.leaf)).map(\.1.strokes.count).reduce(0, +)
        }
        print(String(format: "massive board: reading every page (%d strokes in zones) took %.3f s, which the board no longer does", every, Date().timeIntervalSince(everyBegan)))
        XCTAssertLessThan(corner.seconds, 1.0, "the Mac's target for opening the board, at its corner")
        XCTAssertLessThan(at27.seconds, 1.0, "the Mac's target for opening the board, at zone 27")
        XCTAssertLessThan(after - before, 100, "opening adds far less than the one-canvas spike's 249 MB")
    }

    /// Target 2: writing in a full zone and saving through the box: under 0.1 s, and only that zone's page
    /// gets rows (pieces and changes); every other zone and Book notes get 0.
    func testWritingInAFullZoneSavesOnlyThatZoneQuickly() throws {
        let board = built.board, zone = built.zones[built.full.last!]
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        var page = try XCTUnwrap(model.drawing?.initial)
        let had = page.strokes.count
        page.strokes.append(.init(tool: "pen", color: "red", size: 3, points: [[100, 100, 0.5], [400, 140, 0.5], [1300, 200, 0.5]]))
        let pieces = pieceCounts(), changes = changeCounts()
        let began = Date()
        XCTAssertTrue(model.keepLeafDrawing(page, close: false), model.problem ?? "")
        let saved = Date().timeIntervalSince(began)
        let piecesAfter = pieceCounts(), changesAfter = changeCounts()
        print(String(format: "massive board: one stroke saved in a zone of %d strokes in %.3f s", had, saved))
        XCTAssertEqual(model.actions.leafPages(zone).first?.1.strokes.count, had + 1)
        for leaf in built.zones + [built.open] where leaf.uid != zone.uid {
            XCTAssertEqual(piecesAfter[leaf.uid, default: 0], pieces[leaf.uid, default: 0], "no new piece on \(leaf.title)")
            XCTAssertEqual(changesAfter[leaf.uid, default: 0], changes[leaf.uid, default: 0], "no new change on \(leaf.title)")
        }
        XCTAssertEqual(piecesAfter[zone.uid, default: 0] - pieces[zone.uid, default: 0], 1, "one new piece, the stroke")
        XCTAssertLessThan(saved, 0.1, "the save pause target")
    }

    /// Target 2 as the box saves on a device: its controller's canvas history in play (the identities Undo
    /// keeps), stroke after stroke at each lift in a 9,350-stroke zone. Each save under 0.1 s, one new piece
    /// each, every stroke kept with the identity it was saved under, and then an erase of the newest still
    /// goes through the whole-page path and is kept.
    func testStrokeAfterStrokeThroughTheBoxsHistorySavesQuickly() throws {
        let board = built.board, zone = built.zones[built.full.last!]
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        let request = try XCTUnwrap(model.drawing)
        // As DrawingSheet sets the box up when its canvas opens on a leaf page.
        let controller = DrawingController()
        model.activeDrawing = controller
        controller.usesLeafHistory = true
        controller.leafHistory.quickAppends = true  // as DrawingSheet sets it for a board's leaf
        controller.leafBaseline = request.leafBaseline
        controller.leafHistory.adoptBaseline(controller.canvasLeafBaseline)
        controller.saved(try XCTUnwrap(request.initial))
        var page = try XCTUnwrap(request.initial)
        let had = page.strokes.count
        var times: [Double] = []
        for i in 0..<4 {
            let pieces = pieceCounts()[zone.uid, default: 0]
            page.strokes.append(.init(tool: "pen", color: "red", size: 3, points: [[100, 100 + Double(i) * 40, 0.5], [400, 140 + Double(i) * 40, 0.5]]))
            let began = Date()
            XCTAssertTrue(model.keepLeafDrawing(page, close: false), model.problem ?? "")
            times.append(Date().timeIntervalSince(began))
            XCTAssertEqual(pieceCounts()[zone.uid, default: 0] - pieces, 1, "one new piece at stroke \(i)")
        }
        print("massive board: stroke after stroke through the box's history in a zone of \(had) strokes: " + times.map { String(format: "%.3f", $0) }.joined(separator: ", ") + " s")
        let saved = try XCTUnwrap(model.actions.leafPages(zone).first?.1)
        XCTAssertEqual(saved.strokes.count, had + 4)
        XCTAssertEqual(Array(saved.strokes.suffix(4)), Array(page.strokes.suffix(4)), "each stroke where it was drawn")
        XCTAssertEqual(Set(try XCTUnwrap(model.drawing).leafBaseline.map(\.id)).count, had + 4, "every kept element its own identity")
        // An erase of the newest: the whole-page path, kept.
        page.strokes.removeLast()
        XCTAssertTrue(model.keepLeafDrawing(page, close: false), model.problem ?? "")
        XCTAssertEqual(try XCTUnwrap(model.actions.leafPages(zone).first?.1).strokes.count, had + 3)
        for t in times.dropFirst() { XCTAssertLessThan(t, 0.1, "the save pause target, each stroke after the first") }
        XCTAssertLessThan(times[0], 0.1, "the save pause target, the first stroke")
    }

    /// Target 4: moving and resizing a full zone carries its ink exactly, stroke for stroke and point for point.
    func testMovingAndResizingAFullZoneCarriesItsInkExactly() throws {
        let board = built.board, zone = built.zones[built.full[0]]
        let before = model.actions.leafPages(zone)
        try model.actions.placeBoardZone(board, zone: zone.uid, x: 200.5, y: 300.25)
        try model.actions.placeBoardZone(board, zone: zone.uid, width: 2000, height: 5200)
        let after = model.actions.leafPages(zone)
        XCTAssertEqual(after.map(\.0), before.map(\.0))
        XCTAssertEqual(after.map(\.1.strokes), before.map(\.1.strokes), "every stroke and point where it was, in the zone's own units")
        XCTAssertEqual(after.map(\.1.texts), before.map(\.1.texts)); XCTAssertEqual(after.map(\.1.shapes), before.map(\.1.shapes))
        XCTAssertEqual(model.actions.boardZones(board).first { $0.place.id == zone.uid }?.place.frame, CGRect(x: 200.5, y: 300.25, width: 2000, height: 5200))
        // Opened in the box after the resize: the page at the zone's new size, its ink untouched.
        model.boardOnScreen = board.uid
        XCTAssertTrue(model.writeOnBoard(board, zone: zone.uid))
        let opened = try XCTUnwrap(model.drawing?.initial)
        XCTAssertEqual([opened.width, opened.height], [2000, 5200])
        XCTAssertEqual(opened.strokes, before.first?.1.strokes)
    }

    /// Target 5: export, then a fresh verified restore: every zone, page, piece, card, arrow and Book notes comes
    /// back identical, all of the board's writing in `board_writing`.
    func testExportAndFreshRestoreBringEverythingBack() throws {
        let began = Date()
        let data = try StudyExport.data(container.mainContext)
        let exported = Date().timeIntervalSince(began)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let writing = try XCTUnwrap(archive["board_writing"] as? [String: Any])
        XCTAssertEqual((writing["leaves"] as? [[String: Any]])?.count, 29, "28 zones and Book notes")
        let boardPieces = pieceCounts().filter { key, _ in built.zones.contains { $0.uid == key } || key == built.open.uid }.values.reduce(0, +)
        XCTAssertEqual((writing["pieces"] as? [[String: Any]])?.count, boardPieces)
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let restoreBegan = Date()
        _ = try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore)
        print(String(format: "massive board: export %.1f MB in %.2f s, fresh restore in %.2f s", Double(data.count) / 1_048_576, exported, Date().timeIntervalSince(restoreBegan)))
        let reader = StudyActions(context: fresh.mainContext)
        let board = try XCTUnwrap(reader.studyBoard(built.board.uid))
        XCTAssertEqual(reader.boardBook(board), "Matthew")
        XCTAssertEqual(reader.boardZones(board).map(\.place), model.actions.boardZones(built.board).map(\.place))
        for leaf in built.zones + [built.open] {
            let back = try XCTUnwrap(reader.leaf(leaf.uid))
            XCTAssertEqual(back.title, leaf.title); XCTAssertEqual(reader.zoneChapters(back), model.actions.zoneChapters(leaf))
            XCTAssertEqual(reader.leafPages(back).map(\.0), model.actions.leafPages(leaf).map(\.0), leaf.title)
            XCTAssertEqual(reader.leafPages(back).map(\.1), model.actions.leafPages(leaf).map(\.1), leaf.title)
        }
        XCTAssertEqual(reader.boardCards(board), model.actions.boardCards(built.board))
        XCTAssertEqual(reader.boardArrows(board), model.actions.boardArrows(built.board))
        withExtendedLifetime(fresh) {}
    }

    /// Target 6: two devices (two contexts on one store) write in different zones and in the same zone from
    /// the same starting copy, one erasing a stroke the other's stale copy still has: everything written is
    /// kept, and the erased stroke doesn't come back.
    func testTwoDevicesMergeWithoutLossOrResurrection() throws {
        let a = StudyActions(context: container.mainContext)
        let otherContext = ModelContext(container)
        let b = StudyActions(context: otherContext)
        let same = built.zones[built.real[0]], onlyA = built.zones[built.real[1]], onlyB = built.zones[built.real[2]]
        func page(_ actions: StudyActions, _ leaf: WritingLeaf) throws -> (String, DrawingData, [WritingElement]) {
            let p = try XCTUnwrap(actions.leafPages(leaf).first)
            return (p.0, p.1, actions.leafElements(leaf, page: p.0))
        }
        let stroke: ([Double]) -> DrawingData.Stroke = { at in .init(tool: "pen", color: "blue", size: 3, points: [[at[0], at[1], 0.5], [at[0] + 90, at[1] + 5, 0.5]]) }
        // Both start from the same copies.
        let bSame = try page(b, try XCTUnwrap(b.leaf(same.uid))), bOnlyB = try page(b, try XCTUnwrap(b.leaf(onlyB.uid)))
        var (pageID, aSame, aBase) = try page(a, same)
        let erased = aSame.strokes[5]
        aSame.strokes.remove(at: 5); aSame.strokes.append(stroke([30, 30]))
        try a.writeLeaf(same, page: pageID, baseline: aBase, drawing: aSame)
        var (onlyAPage, aOnly, aOnlyBase) = try page(a, onlyA)
        aOnly.strokes.append(stroke([40, 40])); try a.writeLeaf(onlyA, page: onlyAPage, baseline: aOnlyBase, drawing: aOnly)
        // The other device, from its stale copy of the same zone (still holding the erased stroke).
        var bSameDrawing = bSame.1; bSameDrawing.strokes.append(stroke([700, 700]))
        try b.writeLeaf(try XCTUnwrap(b.leaf(same.uid)), page: bSame.0, baseline: bSame.2, drawing: bSameDrawing)
        var bOnly = bOnlyB.1; bOnly.strokes.append(stroke([50, 50]))
        try b.writeLeaf(try XCTUnwrap(b.leaf(onlyB.uid)), page: bOnlyB.0, baseline: bOnlyB.2, drawing: bOnly)
        try otherContext.save(); try container.mainContext.save()
        let reader = StudyActions(context: ModelContext(container))
        let merged = try XCTUnwrap(reader.leafPages(try XCTUnwrap(reader.leaf(same.uid))).first?.1)
        XCTAssertTrue(merged.strokes.contains(stroke([30, 30])), "the first device's stroke is kept")
        XCTAssertTrue(merged.strokes.contains(stroke([700, 700])), "the second device's stroke is kept")
        XCTAssertFalse(merged.strokes.contains(erased), "the erased stroke isn't brought back by the stale copy")
        XCTAssertEqual(merged.strokes.count, bSame.1.strokes.count + 1, "one erased, two written")
        XCTAssertTrue(try XCTUnwrap(reader.leafPages(try XCTUnwrap(reader.leaf(onlyA.uid))).first?.1).strokes.contains(stroke([40, 40])))
        XCTAssertTrue(try XCTUnwrap(reader.leafPages(try XCTUnwrap(reader.leaf(onlyB.uid))).first?.1).strokes.contains(stroke([50, 50])))
    }
}
