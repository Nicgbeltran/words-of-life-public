import SwiftData
import XCTest

/// Lane study-board-zones: a book's board, its zones (leaves of kind "zone") and its open area.
@MainActor
final class StudyBoardZonesTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }

    func testABookBoardMakesZonesAsLeavesOnTheBoard() throws {
        let board = try actions.createStudyBoard(title: "", book: "Matthew")
        XCTAssertEqual(board.title, "Matthew", "a book's board starts titled with the book")
        XCTAssertEqual(actions.boardBook(board), "Matthew")
        let zone = try actions.addBoardZone(board, title: "Sermon on the Mount", chapters: [7, 5, 6, 6], x: 100, y: 200, width: 1200, height: 900)
        XCTAssertEqual(zone.kind, "zone"); XCTAssertEqual(zone.resource, "board:" + board.uid); XCTAssertEqual(zone.boardUID, board.uid)
        XCTAssertEqual(zone.book, "Matthew"); XCTAssertEqual(zone.chapter, 5); XCTAssertEqual(zone.afterVerse, 0)
        XCTAssertEqual(actions.zoneChapters(zone), [5, 6, 7])
        XCTAssertEqual(StudyBoards.chaptersLabel(actions.zoneChapters(zone)), "5–7")
        let zones = actions.boardZones(try XCTUnwrap(actions.studyBoard(board.uid)))
        XCTAssertEqual(zones.map(\.place.id), [zone.uid])
        XCTAssertEqual(zones.first?.place.frame, CGRect(x: 100, y: 200, width: 1200, height: 900))
        // Never in the Bible's leaves.
        XCTAssertTrue(actions.leaves(book: "Matthew", chapter: 5).isEmpty)
        // Nothing clamped: a zone off the sheet or too small is refused.
        XCTAssertThrowsError(try actions.addBoardZone(board, title: "Off", chapters: [8], x: 5900, y: 0, width: 400, height: 300))
        XCTAssertThrowsError(try actions.addBoardZone(board, title: "Tiny", chapters: [8], x: 0, y: 0, width: 150, height: 300))
        XCTAssertThrowsError(try actions.addBoardZone(board, title: "Past", chapters: [29], x: 0, y: 0, width: 400, height: 300), "Matthew has 28")
    }

    func testABoardOfNoBookHasNoZonesAndItsBookIsNeverEmptied() throws {
        let board = try actions.createStudyBoard(title: "Justification")
        XCTAssertThrowsError(try actions.addBoardZone(board, title: "Z", chapters: [1], x: 0, y: 0, width: 400, height: 300))
        try actions.setStudyBoardBook(board, book: "Romans")
        XCTAssertEqual(actions.boardBook(try XCTUnwrap(actions.studyBoard(board.uid))), "Romans")
        XCTAssertThrowsError(try actions.setStudyBoardBook(board, book: ""))
        XCTAssertThrowsError(try actions.setStudyBoardBook(board, book: "Hezekiah"))
        XCTAssertEqual(StudyBoards.openAreaName(book: ""), "Board notes")
        XCTAssertEqual(StudyBoards.openAreaName(book: "Matthew"), "Matthew · Book notes")
    }

    func testTheOpenAreaIsOneLeafOnEveryDevice() throws {
        let board = try actions.createStudyBoard(title: "", book: "Luke")
        let first = try actions.openAreaLeaf(board)
        XCTAssertEqual(first.uid, StudyBoards.openAreaUID(board.uid))
        XCTAssertEqual(first.kind, "board"); XCTAssertEqual(first.chapter, 0); XCTAssertEqual(first.resource, "board:" + board.uid)
        XCTAssertEqual(try actions.openAreaLeaf(board).uid, first.uid)
        // Another device works the same uid out from the board alone.
        XCTAssertEqual(StudyBoards.openAreaUID(board.uid), "leaf/" + WritingRule.contentUID(["study-board-open-area", board.uid]))
        XCTAssertEqual(try container.mainContext.fetch(FetchDescriptor<WritingLeaf>()).filter { $0.uid == first.uid }.count, 1)
    }

    /// Data-safety item 3: a newer row with no book (an older build's) keeps the book; a row without
    /// zones keeps the zones; zones moved and added on two rows both survive.
    func testOlderBuildRowsKeepTheBookAndTheZones() throws {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let a = StudyBoardZone(id: "z1", x: 10, y: 10, width: 400, height: 300, updatedAt: t0)
        var moved = a; moved.x = 900; moved.updatedAt = t0.addingTimeInterval(5)
        let b = StudyBoardZone(id: "z2", x: 2000, y: 10, width: 400, height: 300, updatedAt: t0.addingTimeInterval(2))
        func row(_ v: String, at: Double, book: String, zones: [StudyBoardZone]) -> StudyBoard {
            StudyBoard(uid: "b", versionUID: v, title: "Matthew", book: book, zonesJSON: StudyBoards.encode(zones),
                       createdAt: t0, updatedAt: t0.addingTimeInterval(at))
        }
        let merged = try XCTUnwrap(StudyBoards.mergedRow(for: [
            row("v1", at: 1, book: "Matthew", zones: [a]),
            row("v2", at: 2, book: "Matthew", zones: [a, b]),     // the iPad added z2
            row("v3", at: 3, book: "Matthew", zones: [moved]),    // the Mac moved z1, not yet seeing z2
            row("v4", at: 4, book: "", zones: []),                // an older build's row: no book, no zones
        ]))
        XCTAssertEqual(merged.book, "Matthew")
        XCTAssertEqual(merged.zones.map(\.id), ["z1", "z2"])
        XCTAssertEqual(merged.zones.first?.x, 900)
        XCTAssertEqual(merged.winner.versionUID, "v4")
    }

    /// Review item 5: remove a zone, its arrows go with it; restore it, they come back.
    func testRemoveZoneAndRestoreBringsItsArrowBack() throws {
        let board = try actions.createStudyBoard(title: "", book: "Matthew")
        let zone = try actions.addBoardZone(board, title: "Birth", chapters: [1, 2], x: 0, y: 0, width: 800, height: 600)
        let card = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .passage, title: "Isaiah 7:14", book: "Isaiah",
                                                                                chapter: 7, start: 14, end: 14, x: 1000, y: 100))
        try actions.updateStudyBoard(board, arrows: [StudyBoardArrow(id: "arrow-1", fromCardID: card.id, toCardID: zone.uid, label: "fulfilled")])
        try actions.removeBoardZone(board, zone: zone)
        XCTAssertTrue(actions.boardZones(board).isEmpty)
        XCTAssertEqual(actions.boardZones(board, removed: true).map(\.place.id), [zone.uid])
        XCTAssertTrue(actions.boardArrows(board).isEmpty)
        XCTAssertThrowsError(try actions.restoreStudyBoardArrow(board, arrowID: "arrow-1"), "its zone is removed")
        try actions.removeBoardZone(board, zone: zone, restore: true)
        XCTAssertEqual(actions.boardZones(board).map(\.place.id), [zone.uid])
        XCTAssertEqual(actions.boardArrows(board).map(\.id), ["arrow-1"], "the arrow cascaded with the zone comes back")
        // And an arrow to a live zone restores on its own (it counted only cards before the lane).
        try actions.removeStudyBoardArrow(board, arrowID: "arrow-1")
        try actions.restoreStudyBoardArrow(board, arrowID: "arrow-1")
        XCTAssertEqual(actions.boardArrows(board).count, 1)
    }

    func testRenameChaptersMoveAndSizeAZone() throws {
        let board = try actions.createStudyBoard(title: "The King Has Come", book: "Matthew")
        let zone = try actions.addBoardZone(board, title: "Mount", chapters: [5], x: 0, y: 0, width: 800, height: 600)
        try actions.renameBoardZone(zone, "Sermon on the Mount")
        try actions.setBoardZoneChapters(zone, try StudyBoards.parseChapters("5–7", book: "Matthew"))
        try actions.placeBoardZone(board, zone: zone.uid, x: 123.37, y: 456.91, width: 2000, height: 3000)
        XCTAssertEqual(actions.leaf(zone.uid)?.title, "Sermon on the Mount")
        XCTAssertEqual(actions.zoneChapters(zone), [5, 6, 7])
        XCTAssertEqual(actions.boardZones(board).first?.place.frame, CGRect(x: 123.37, y: 456.91, width: 2000, height: 3000))
        XCTAssertThrowsError(try actions.placeBoardZone(board, zone: zone.uid, width: 7000))
        XCTAssertEqual(actions.boardZones(board).first?.place.width, 2000, "a refused size changes nothing")
    }

    func testChaptersAsHeWritesThem() throws {
        XCTAssertEqual(StudyBoards.chapterCounts.count, 66)
        XCTAssertEqual(StudyBoards.chapterCounts["Psalms"], 150); XCTAssertEqual(StudyBoards.chapterCounts["Revelation"], 22)
        XCTAssertEqual(StudyBoards.chapterCounts["Matthew"], 28); XCTAssertEqual(StudyBoards.chapterCounts["Acts"], 28)
        XCTAssertEqual(try StudyBoards.parseChapters("13, 15, 18", book: "Acts"), [13, 15, 18])
        XCTAssertEqual(try StudyBoards.parseChapters("1-3, 7", book: "Acts"), [1, 2, 3, 7])
        XCTAssertEqual(try StudyBoards.parseChapters("5 – 7", book: "Matthew"), [5, 6, 7])
        XCTAssertThrowsError(try StudyBoards.parseChapters("29", book: "Matthew"))
        XCTAssertThrowsError(try StudyBoards.parseChapters("7-5", book: "Matthew"))
        XCTAssertThrowsError(try StudyBoards.parseChapters("", book: "Matthew"))
        XCTAssertEqual(StudyBoards.chaptersLabel([1, 2, 3, 7, 9, 10]), "1–3, 7, 9–10")
    }

    /// Item 2 for the open area too, with an old build's archive shape (its leaf in `book_study`, no
    /// `board_id`) still restoring.
    func testOpenAreaRoundTripsAndAnOlderBuildsArchiveStillRestores() throws {
        let board = try actions.createStudyBoard(title: "", book: "John")
        let open = try actions.openAreaLeaf(board)
        let page = DrawingData(width: 6000, height: 24000, paper: "zone", strokes: [.init(tool: "pen", color: "ink", size: 4, points: [[10, 23_990, 0.5], [30, 24_100, 0.5]])])
        try actions.writeLeaf(open, page: "open-page", baseline: [], drawing: page)
        let zone = try actions.addBoardZone(board, title: "Prologue", chapters: [1], x: 0, y: 0, width: 800, height: 600)
        let data = try StudyExport.data(container.mainContext)
        let archive = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let boards = try XCTUnwrap(archive["board_writing"] as? [String: Any])
        XCTAssertEqual(Set((boards["leaves"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }), [open.uid, zone.uid])
        XCTAssertEqual((boards["pieces"] as? [[String: Any]])?.count, 1)
        XCTAssertFalse(((archive["book_study"] as? [String: Any])?["leaves"] as? [[String: Any]] ?? []).contains { ($0["id"] as? String) == open.uid })
        let second = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(data, context: second.mainContext)
        let reader = StudyActions(context: second.mainContext)
        XCTAssertEqual(reader.leafPages(try XCTUnwrap(reader.leaf(open.uid))).map(\.1), actions.leafPages(open).map(\.1))
        XCTAssertEqual(reader.leaf(zone.uid).map { reader.zoneChapters($0) }, [1])
        // A fresh, verified restore takes it too.
        let fresh = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        XCTAssertNoThrow(try WebImport.run(data, context: fresh.mainContext, mode: .verifiedFreshRestore))
        // An older build's export of the same: the leaves in book_study without board_id or chapters.
        var old = archive
        var leaves = (boards["leaves"] as? [[String: Any]] ?? []).map { row -> [String: Any] in
            var r = row; r["board_id"] = nil; r["chapters"] = nil; return r
        }
        var books = old["book_study"] as? [String: Any] ?? [:]
        leaves += books["leaves"] as? [[String: Any]] ?? []
        books["leaves"] = leaves
        books["pieces"] = (books["pieces"] as? [[String: Any]] ?? []) + (boards["pieces"] as? [[String: Any]] ?? [])
        old["book_study"] = books; old["board_writing"] = nil
        let third = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        _ = try WebImport.run(try JSONSerialization.data(withJSONObject: old), context: third.mainContext)
        let thirdReader = StudyActions(context: third.mainContext)
        XCTAssertEqual(thirdReader.leaf(zone.uid)?.boardUID, board.uid)
        XCTAssertEqual(thirdReader.leaf(zone.uid).map { thirdReader.zoneChapters($0) }, [1])
        XCTAssertEqual(thirdReader.leafPages(try XCTUnwrap(thirdReader.leaf(open.uid))).first?.1.strokes.count, 1)
        withExtendedLifetime([second, fresh, third]) {}
    }
}
