import SwiftData
import XCTest

/// Lane study-board-zones, data-safety items 1–4 and 6 (docs/lanes/study-board-zones.md › Data safety).
/// Written to build on the code before the lane too, so each was seen to fail there first.
@MainActor
final class StudyBoardZonesSafetyTests: XCTestCase {
    private func store() throws -> ModelContainer {
        try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    /// A zone page 400 by 300 with ink past every edge: a stroke from x −120 to past its width and
    /// height, a text box left of it, a rectangle and a tape past its foot.
    private func pastTheEdge() -> DrawingData {
        DrawingData(width: 400, height: 300, paper: "zone",
                    strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[-120, 50, 0.5], [210.3, 150, 0.5], [455, 320.5, 0.5]])],
                    texts: [.init(x: -50, y: 20, width: 200, size: 24, color: "ink", text: "Blessed")],
                    shapes: [.init(kind: "rect", points: [[350, 250], [520, 250], [520, 380], [350, 380]], color: "blue", size: 3)],
                    tapes: [.init(color: "gold", pattern: "", size: 24, points: [[100, 290], [100, 420]])])
    }

    private func zoneAnchor(_ board: String) -> Anchor {
        Anchor(resource: "board:" + board, book: "Matthew", chapter: 5, start: 0, end: 0, sourceHash: "", quote: "",
               startOffset: 0, endOffset: 0)
    }

    /// The data-safety review's B1: an erase of ink on a book (a change row on its ScriptureInk) is exported in
    /// book_study's piece_changes, never board_writing's (fails before: the books' own records were folded
    /// into the board's place map, so every book-ink erase went to board_writing, which older builds refuse
    /// and wol reads as no erase).
    func testABookInkEraseStaysInBookStudy() throws {
        let container = try store()
        let actions = StudyActions(context: container.mainContext)
        let anchor = Anchor(resource: "book:made-up", book: "x", chapter: 1, start: 1, end: 1, sourceHash: "", quote: "Grace",
                            startOffset: 0, endOffset: 5)
        let ink = try actions.addInk(on: anchor, strokes: [InkStroke(color: "red", width: 0.09, points: [[0, 0, 0.5], [1.5, 0.4, 0.5]], tool: "pen")],
                                     uid: "book-ink")
        container.mainContext.insert(WritingChange(placeUID: ink.uid, action: "remove", elementIDs: ["book-ink-element"], device: "test"))
        try container.mainContext.save()
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: try StudyExport.data(container.mainContext)) as? [String: Any])
        let books = try XCTUnwrap(archive["book_study"] as? [String: Any])
        let changes = (books["piece_changes"] as? [[String: Any]]) ?? []
        XCTAssertEqual(changes.compactMap { $0["place_id"] as? String }, ["book-ink"], "the erase is the book's")
        let boards = archive["board_writing"] as? [String: Any]
        XCTAssertTrue(((boards?["piece_changes"] as? [[String: Any]]) ?? []).isEmpty, "nothing of a book's in board_writing: \(boards ?? [:])")
        XCTAssertTrue(((boards?["pieces"] as? [[String: Any]]) ?? []).isEmpty && ((boards?["leaves"] as? [[String: Any]]) ?? []).isEmpty)
    }

    /// Item 1: a zone page's ink past its edge is kept exactly (fails before the lane: `checked`
    /// refused a page under 1000 wide and any point off the page).
    func testZonePageWithInkPastItsEdgeIsCheckedUnchanged() throws {
        let d = pastTheEdge()
        let checked = try DrawingFormat.checked(d)
        XCTAssertEqual(checked.width, 400); XCTAssertEqual(checked.height, 300); XCTAssertEqual(checked.paper, "zone")
        XCTAssertEqual(checked.strokes.first?.points.map { [$0[0], $0[1]] }, [[-120, 50], [210.3, 150], [455, 320.5]])
        XCTAssertEqual(checked.texts.first?.x, -50)
        XCTAssertEqual(checked.shapes.first?.points, d.shapes.first?.points)
        XCTAssertEqual(checked.tapes.first?.points, d.tapes.first?.points)
    }

    /// Item 1: never a clamp. A point past one sheet round the zone is refused, not moved; an ordinary
    /// page still refuses a point off it.
    func testZonePointPastTheSheetIsRefusedAndOrdinaryPagesAreUnchanged() {
        var far = pastTheEdge(); far.strokes[0].points.append([12_000.5, 10, 0.5])
        XCTAssertThrowsError(try DrawingFormat.checked(far))
        var high = pastTheEdge(); high.shapes[0].points[0] = [10, -24_000.5]
        XCTAssertThrowsError(try DrawingFormat.checked(high))
        var nan = pastTheEdge(); nan.tapes[0].points[0] = [Double.nan, 10]
        XCTAssertThrowsError(try DrawingFormat.checked(nan))
        let ordinary = DrawingData(width: 1000, height: 300, paper: "plain",
                                   strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[-1, 50, 0.5], [20, 60, 0.5]])])
        XCTAssertThrowsError(try DrawingFormat.checked(ordinary))
        var narrow = ordinary; narrow.width = 400; narrow.strokes[0].points[0] = [1, 50, 0.5]
        XCTAssertThrowsError(try DrawingFormat.checked(narrow), "an ordinary page stays 1000–6000 wide")
        var tooSmall = pastTheEdge(); tooSmall.width = 199
        XCTAssertThrowsError(try DrawingFormat.checked(tooSmall))
    }

    /// Keep all tools (the author, 2026-11-30): a zone's paper may be lined, grid or dotted, each a name no
    /// older build knows (so still read-only there), checked by the zone path and drawn with its ruling.
    func testZonePapersKeepTheZonePathAndTheirRuling() throws {
        for (paper, ruling) in [("zone", "plain"), ("zone-lined", "lined"), ("zone-grid", "grid"), ("zone-dotted", "dotted")] {
            var d = pastTheEdge(); d.paper = paper
            XCTAssertEqual(try DrawingFormat.checked(d).strokes.first?.points.first?[0], -120, paper)
            XCTAssertEqual(DrawingFormat.ruling(paper), ruling)
            XCTAssertTrue(WritingLeaves.Geometry(d).checked, paper)
            XCTAssertFalse(DrawingFormat.papers.contains(paper), "an older build's papers never include \(paper)")
            XCTAssertEqual(DrawingFormat.zonePaper(ruling: ruling), paper)
        }
        var odd = pastTheEdge(); odd.paper = "zone-ruled"
        XCTAssertThrowsError(try DrawingFormat.checked(odd))
        XCTAssertEqual(DrawingFormat.ruling("grid"), "grid", "every other paper draws as itself")
    }

    /// Item 1 through the leaf's own save: a zone leaf's page saves with its ink past the edge and
    /// reads back in the zone's own size, every point where it was drawn (fails before the lane: the
    /// space was "not supported").
    func testZoneLeafSavesInkPastItsEdgeAndReadsItBackWhereDrawn() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let actions = StudyActions(context: container.mainContext)
        let leaf = WritingLeaf(uid: "zone-leaf-1", anchor: zoneAnchor("b1"))
        leaf.kind = "zone"
        container.mainContext.insert(leaf); try container.mainContext.save()
        try actions.writeLeaf(leaf, page: "zone-page-1", baseline: [], drawing: pastTheEdge())
        let pages = actions.leafPages(leaf)
        XCTAssertEqual(pages.map(\.0), ["zone-page-1"])
        let page = try XCTUnwrap(pages.first?.1)
        XCTAssertEqual(page.width, 400, "the zone's page keeps its own width (never widened to 1000)")
        XCTAssertEqual(page.height, 300, "and its own height (never grown by ink past its foot)")
        XCTAssertEqual(page.paper, "zone")
        XCTAssertEqual(page.strokes.first?.points.map { [$0[0], $0[1]] }, [[-120, 50], [210.3, 150], [455, 320.5]])
        XCTAssertEqual(page.texts.first?.x, -50)
        XCTAssertEqual(page.shapes.first?.points.last, [350, 380])
        // Another stroke, and the first stays where it was.
        let baseline = actions.leafElements(leaf, page: "zone-page-1")
        var more = page; more.strokes.append(.init(tool: "pen", color: "red", size: 3, points: [[-300, -40, 0.5], [10, 10, 0.5]]))
        try actions.writeLeaf(leaf, page: "zone-page-1", baseline: baseline, drawing: more)
        let again = try XCTUnwrap(actions.leafPages(leaf).first?.1)
        XCTAssertEqual(again.strokes.count, 2)
        XCTAssertEqual(again.strokes.first?.points.first.map { [$0[0], $0[1]] }, [-120, 50])
        XCTAssertEqual(again.strokes.last?.points.first.map { [$0[0], $0[1]] }, [-300, -40])
        XCTAssertEqual(again.width, 400); XCTAssertEqual(again.height, 300)
    }

    /// Item 2: export → import is the identity for a zone leaf and its page (fails before the lane:
    /// the native import threw on a leaf with `after_verse` 0).
    func testZoneLeafExportImportIsTheIdentity() throws {
        let first = try store(); defer { withExtendedLifetime(first) {} }
        let actions = StudyActions(context: first.mainContext)
        let leaf = WritingLeaf(uid: "zone-leaf-2", anchor: zoneAnchor("b2"), title: "Sermon on the Mount")
        leaf.kind = "zone"
        first.mainContext.insert(leaf); try first.mainContext.save()
        try actions.writeLeaf(leaf, page: "zone-page-2", baseline: [], drawing: pastTheEdge())
        let expected = actions.leafPages(leaf)
        let archive = try StudyExport.data(first.mainContext)
        let second = try store(); defer { withExtendedLifetime(second) {} }
        _ = try WebImport.run(archive, context: second.mainContext)
        let reader = StudyActions(context: second.mainContext)
        let back = try XCTUnwrap(reader.leaf("zone-leaf-2"))
        XCTAssertEqual(back.kind, "zone"); XCTAssertEqual(back.resource, "board:b2"); XCTAssertEqual(back.title, "Sermon on the Mount")
        XCTAssertEqual(reader.leafPages(back).map(\.0), expected.map(\.0))
        XCTAssertEqual(reader.leafPages(back).map(\.1), expected.map(\.1))
    }

    /// Item 6: an older build's row (no `style` on a card, no `toBoardUID` on an arrow, written later)
    /// keeps the newest non-empty value from the rows before it (fails before the lane: the keys were
    /// dropped).
    func testOlderRowKeepsCardStyleAndArrowBoard() throws {
        let older = Date(timeIntervalSince1970: 1_000), newer = Date(timeIntervalSince1970: 2_000)
        func row(_ cards: String, _ arrows: String, _ at: Date, _ version: String) -> StudyBoard {
            StudyBoard(uid: "b6", versionUID: version, title: "Matthew", cardsJSON: cards, arrowsJSON: arrows, createdAt: older, updatedAt: at)
        }
        let withStyle = #"[{"id":"c1","kind":"passage","title":"Matthew 5:3","book":"Matthew","chapter":5,"start":3,"end":3,"x":10,"y":20,"style":"chip","updatedAt":1000}]"#
        let withoutStyle = #"[{"id":"c1","kind":"passage","title":"Matthew 5:3","book":"Matthew","chapter":5,"start":3,"end":3,"x":40,"y":20,"updatedAt":2000}]"#
        let withBoard = #"[{"id":"a1","fromCardID":"c1","toCardID":"z1","toBoardUID":"b9","updatedAt":1000}]"#
        let withoutBoard = #"[{"id":"a1","fromCardID":"c1","toCardID":"z1","label":"fulfilled","updatedAt":2000}]"#
        let merged = try XCTUnwrap(StudyBoards.mergedRow(for: [row(withStyle, withBoard, older, "v1"), row(withoutStyle, withoutBoard, newer, "v2")]))
        XCTAssertTrue(merged.cardsJSON.contains(#""style":"chip""#), merged.cardsJSON)
        XCTAssertTrue(merged.cardsJSON.contains(#""x":40"#), "the newer row's move still wins")
        XCTAssertTrue(merged.arrowsJSON.contains(#""toBoardUID":"b9""#), merged.arrowsJSON)
        XCTAssertTrue(merged.arrowsJSON.contains(#""label":"fulfilled""#))
    }

    /// The archive's `study_boards` row with only new zones (cards and arrows the same) adds a version
    /// row (fails before the lane: `importRows` appended only when cards or arrows grew).
    func testImportAppendsWhenOnlyZonesAreNew() throws {
        let container = try store(); defer { withExtendedLifetime(container) {} }
        let context = container.mainContext
        context.insert(StudyBoard(uid: "b7", versionUID: "v1", title: "Matthew"))
        try context.save()
        let zones = #"[{"id":"z1","x":100,"y":200,"width":800,"height":600,"z":0,"updatedAt":"2026-11-30T10:00:00Z"}]"#
        StudyBoards.importRows([["id": "b7", "title": "Matthew", "cards_json": "[]", "arrows_json": "[]", "zones_json": zones, "book": "Matthew",
                                 "created_at": "2026-11-30T09:00:00Z", "updated_at": "2026-11-30T10:00:00Z"]], context: context)
        let rows = try context.fetch(FetchDescriptor<StudyBoard>()).filter { $0.uid == "b7" }
        XCTAssertEqual(rows.count, 2, "a version row carrying the zones and the book is appended")
    }
}
