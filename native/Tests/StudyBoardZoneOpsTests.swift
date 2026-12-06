import SwiftData
import XCTest

/// Lane study-board-zones: Claude's ops for a book's board and its zones (docs/claude-ops.md).
@MainActor
final class StudyBoardZoneOpsTests: XCTestCase {
    private var container: ModelContainer!
    private var library: Library!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        defaults = UserDefaults(suiteName: "StudyBoardZoneOpsTests-\(UUID().uuidString)")
    }

    private func makeModel() -> AppModel {
        AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
    }

    private func run(_ ops: [[String: Any]], model: AppModel, dryRun: Bool = false, id: String = "zones") -> ClaudeOps.Report {
        ClaudeOps.run(["id": id, "model": "claude-opus-5-5", "request": "make Matthew's board", "dryRun": dryRun, "ops": ops], name: id, model: model)
    }

    private func statuses(_ report: ClaudeOps.Report) -> [String] { report.outcomes.map(\.status) }
    private func refused(_ report: ClaudeOps.Report) -> Bool { !report.ran && !report.problems.isEmpty }

    func testABoardForABookWithZonesInOneBatchAndADryRunChangesNothing() throws {
        let model = makeModel()
        let ops: [[String: Any]] = [
            ["op": "createStudyBoard", "book": "Matthew", "as": "m"],
            ["op": "renameStudyBoard", "board": "m", "title": "The King Has Come"],
            ["op": "studyBoardZone", "board": "m", "title": "Birth", "chapters": "1-2", "x": 100, "y": 100, "width": 1200, "height": 900, "as": "birth"],
            ["op": "studyBoardZone", "board": "m", "title": "Sermon on the Mount", "chapters": [5, 6, 7], "x": 1400, "y": 100, "width": 1500, "height": 2000],
            ["op": "studyBoardZone", "board": "m", "zone": "birth", "chapters": "1, 2, 4", "x": 200],
        ]
        let dry = run(ops, model: model, dryRun: true)
        XCTAssertEqual(statuses(dry), ["would", "would", "would", "would", "would"], dry.outcomes.map(\.detail).joined(separator: "; "))
        XCTAssertTrue(model.actions.studyBoards().isEmpty, "a dry run makes nothing")
        let report = run(ops, model: model)
        XCTAssertEqual(statuses(report), ["did", "did", "did", "did", "did"], report.outcomes.map(\.detail).joined(separator: "; "))
        let board = try XCTUnwrap(model.actions.studyBoards().first)
        XCTAssertEqual(board.title, "The King Has Come"); XCTAssertEqual(model.actions.boardBook(board), "Matthew")
        let zones = model.actions.boardZones(board)
        XCTAssertEqual(zones.compactMap { $0.leaf?.title }, ["Birth", "Sermon on the Mount"])
        XCTAssertEqual(zones.first.flatMap { $0.leaf }.map { model.actions.zoneChapters($0) }, [1, 2, 4])
        XCTAssertEqual(zones.first?.place.x, 200)
        // Run again: nothing new (the board and zones are already there).
        let again = run(Array(ops.prefix(4)) + [], model: model, id: "zones-again")
        XCTAssertEqual(again.outcomes.first?.status, "skip")
        XCTAssertEqual(model.actions.boardZones(board).count, 2)
    }

    func testRemoveAndRestoreAZoneByName() throws {
        let model = makeModel()
        _ = run([["op": "createStudyBoard", "book": "Acts"],
                 ["op": "studyBoardZone", "board": "Acts", "title": "Journeys", "chapters": "13, 15, 18", "x": 0, "y": 0, "width": 800, "height": 600]], model: model)
        let board = try XCTUnwrap(model.actions.studyBoards().first)
        XCTAssertEqual(model.actions.boardZones(board).first.flatMap { $0.leaf }.map { model.actions.zoneChapters($0) }, [13, 15, 18])
        let removed = run([["op": "studyBoardZone", "board": "Acts", "zone": "Journeys", "remove": true]], model: model, id: "remove")
        XCTAssertEqual(statuses(removed), ["did"], removed.outcomes.map(\.detail).joined())
        XCTAssertTrue(model.actions.boardZones(board).isEmpty)
        XCTAssertEqual(model.actions.boardZones(board, removed: true).count, 1, "removed, never deleted")
        let restored = run([["op": "studyBoardZone", "board": "Acts", "zone": "Journeys", "restore": true]], model: model, id: "restore")
        XCTAssertEqual(statuses(restored), ["did"])
        XCTAssertEqual(model.actions.boardZones(board).count, 1)
    }

    func testRefusals() throws {
        let model = makeModel()
        _ = run([["op": "createStudyBoard", "title": "Justification"]], model: model)
        // No book: no zones.
        XCTAssertTrue(refused(run([["op": "studyBoardZone", "board": "Justification", "title": "Z", "chapters": "1", "x": 0, "y": 0, "width": 400, "height": 300]], model: model, id: "a")))
        // A book is never emptied, and must be a book.
        XCTAssertTrue(refused(run([["op": "setStudyBoardBook", "board": "Justification", "book": ""]], model: model, id: "b")))
        XCTAssertTrue(refused(run([["op": "setStudyBoardBook", "board": "Justification", "book": "Hezekiah"]], model: model, id: "c")))
        XCTAssertEqual(statuses(run([["op": "setStudyBoardBook", "board": "Justification", "book": "Romans"]], model: model, id: "d")), ["did"])
        // Chapters past the book, a frame off the board, an unknown field.
        XCTAssertTrue(refused(run([["op": "studyBoardZone", "board": "Justification", "title": "Z", "chapters": "17", "x": 0, "y": 0, "width": 400, "height": 300]], model: model, id: "e")))
        XCTAssertTrue(refused(run([["op": "studyBoardZone", "board": "Justification", "title": "Z", "chapters": "3", "x": 5800, "y": 0, "width": 400, "height": 300]], model: model, id: "f")))
        XCTAssertTrue(refused(run([["op": "studyBoardZone", "board": "Justification", "title": "Z", "chapters": "3", "x": 0, "y": 0, "width": 400, "height": 300, "ink": []]], model: model, id: "g")))
        let board = try XCTUnwrap(model.actions.studyBoards().first)
        XCTAssertTrue(model.actions.boardZones(board).isEmpty)
    }
}
