import SwiftData
import XCTest

@MainActor
final class WaveFourStudyBoardTests: XCTestCase {
    private var container: ModelContainer!
    private var library: Library!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        defaults = UserDefaults(suiteName: "WaveFourStudyBoardTests-\(UUID().uuidString)")
    }

    private func makeModel() -> AppModel {
        AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
    }

    private func runOps(_ ops: [[String: Any]], model: AppModel, dryRun: Bool = false, id: String = "test-w4") -> ClaudeOps.Report {
        ClaudeOps.run(
            ["id": id, "model": "claude-opus-5-5", "request": "study board test", "dryRun": dryRun, "ops": ops],
            name: id,
            model: model
        )
    }

    func testCreateMoveConnectCardsSpawnsSyncedPassageLinkAndPreservesIndependentArrowRemoval() throws {
        let actions = StudyActions(context: container.mainContext)
        let board = try actions.createStudyBoard(title: "Justification Thread", summary: "OT promise to NT fulfillment")
        XCTAssertEqual(actions.studyBoards().count, 1)

        let c1 = try actions.addStudyBoardCard(board, card: StudyBoardCard(
            kind: .passage, title: "Genesis 15:6", body: "Then he believed in the LORD",
            book: "Genesis", chapter: 15, start: 6, end: 6, x: 100, y: 120
        ))
        let c2 = try actions.addStudyBoardCard(board, card: StudyBoardCard(
            kind: .passage, title: "Romans 4:3", body: "Abraham believed God",
            book: "Romans", chapter: 4, start: 3, end: 3, x: 420, y: 120
        ))
        let c3 = try actions.addStudyBoardCard(board, card: StudyBoardCard(
            kind: .text, title: "Key Theme", body: "Faith reckoned as righteousness", x: 700, y: 120
        ))

        try actions.moveStudyBoardCard(board, cardID: c2.id, x: 480, y: 180)
        let moved = try XCTUnwrap(actions.boardCards(board).first { $0.id == c2.id })
        XCTAssertEqual(moved.x, 480)
        XCTAssertEqual(moved.y, 180)

        let arrow12 = try actions.connectStudyBoardCards(board, from: c1.id, to: c2.id, label: "Quoted by Paul")
        let arrow23 = try actions.connectStudyBoardCards(board, from: c2.id, to: c3.id, label: "Theme")
        XCTAssertNotNil(arrow12.passageLinkUID, "Connecting two passage cards must create a synced PassageLink")
        let links = actions.links(book: "Genesis", chapter: 15)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.link.note, "Quoted by Paul")

        // Explicitly remove arrow23 BEFORE removing c2; restoring c2 must restore arrow12 ONLY and keep arrow23 removed!
        try actions.removeStudyBoardArrow(board, arrowID: arrow23.id)
        XCTAssertEqual(actions.boardArrows(board).count, 1)

        try actions.removeStudyBoardCard(board, cardID: c2.id)
        XCTAssertEqual(actions.boardCards(board).count, 2)
        XCTAssertTrue(actions.boardArrows(board).isEmpty)

        try actions.restoreStudyBoardCard(board, cardID: c2.id)
        XCTAssertEqual(actions.boardCards(board).count, 3)
        let restoredArrows = actions.boardArrows(board)
        XCTAssertEqual(restoredArrows.map(\.id), [arrow12.id], "Independently removed arrow must NOT reappear when card is restored")

        // Tombstone-only delete: excluded from live list, still preserved in SwiftData.
        try actions.trashStudyBoard(board)
        XCTAssertTrue(actions.studyBoards().isEmpty)
        XCTAssertEqual(actions.studyBoards(includeDeleted: true).count, 1)
    }

    func testConcurrentOfflineEditsOnSameBoardPreserveBothDevicesCardsViaImmutableRows() throws {
        let actions = StudyActions(context: container.mainContext)
        let base = try actions.createStudyBoard(title: "Shared Board")
        let sharedCard = try actions.addStudyBoardCard(base, card: StudyBoardCard(
            kind: .text, title: "Shared", body: "Initial", x: 100, y: 100
        ))

        // Simulate Mac and iPad both starting from `base` offline and each inserting an immutable version row with the same uid.
        let macCard = StudyBoardCard(kind: .text, title: "Mac Card", body: "Added on Mac offline", x: 300, y: 100)
        let ipadCard = StudyBoardCard(kind: .text, title: "iPad Card", body: "Added on iPad offline", x: 500, y: 100)
        let macVersion = StudyBoard(
            uid: base.uid,
            versionUID: "v-mac",
            title: base.title,
            cardsJSON: StudyBoards.encode([sharedCard, macCard]),
            arrowsJSON: "[]",
            createdAt: base.createdAt,
            updatedAt: base.updatedAt.addingTimeInterval(10)
        )
        let ipadVersion = StudyBoard(
            uid: base.uid,
            versionUID: "v-ipad",
            title: base.title,
            cardsJSON: StudyBoards.encode([sharedCard, ipadCard]),
            arrowsJSON: "[]",
            createdAt: base.createdAt,
            updatedAt: base.updatedAt.addingTimeInterval(20)
        )
        container.mainContext.insert(macVersion)
        container.mainContext.insert(ipadVersion)
        try container.mainContext.save()

        let mergedCards = actions.boardCards(base)
        let mergedIDs = Set(mergedCards.map(\.id))
        XCTAssertEqual(mergedIDs, Set([sharedCard.id, macCard.id, ipadCard.id]), "Both Mac and iPad offline additions must survive CloudKit sync")
    }

    func testArchiveV8ExportImportRoundTripAndAdditiveMergePreserveLocalCards() throws {
        let actions = StudyActions(context: container.mainContext)
        let board = try actions.createStudyBoard(title: "Covenant Map")
        let c1 = try actions.addStudyBoardCard(board, card: StudyBoardCard(
            kind: .passage, title: "Jeremiah 31:31", book: "Jeremiah", chapter: 31, start: 31, end: 34, x: 80, y: 90
        ))
        let c2 = try actions.addStudyBoardCard(board, card: StudyBoardCard(
            kind: .passage, title: "Hebrews 8:8", book: "Hebrews", chapter: 8, start: 8, end: 12, x: 380, y: 90
        ))
        _ = try actions.connectStudyBoardCards(board, from: c1.id, to: c2.id, label: "New Covenant")

        let exported = try StudyExport.build(container.mainContext)
        let boardRows = try XCTUnwrap(exported["study_boards"] as? [[String: Any]])
        XCTAssertEqual(boardRows.count, 1)

        // Import into a brand-new clean in-memory SwiftData container.
        let dest = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let count = StudyBoards.importRows(boardRows, context: dest.mainContext)
        XCTAssertEqual(count, 1)

        let destActions = StudyActions(context: dest.mainContext)
        let restored = destActions.studyBoards()
        XCTAssertEqual(restored.count, 1)
        XCTAssertEqual(restored.first?.title, "Covenant Map")
        XCTAssertEqual(destActions.boardCards(restored[0]).count, 2)
        XCTAssertEqual(destActions.boardArrows(restored[0]).first?.label, "New Covenant")

        // Additive import must merge per-card without erasing a card added locally on this device.
        let localOnly = try destActions.addStudyBoardCard(restored[0], card: StudyBoardCard(
            kind: .text, title: "Local Insight", body: "Added on iPad offline", x: 640, y: 120
        ))
        let remoteOnly = try actions.addStudyBoardCard(board, card: StudyBoardCard(
            kind: .text, title: "Remote Insight", body: "Added on Mac offline", x: 640, y: 320
        ))
        let secondExport = try StudyExport.build(container.mainContext)
        let secondRows = try XCTUnwrap(secondExport["study_boards"] as? [[String: Any]])
        _ = StudyBoards.importRows(secondRows, context: dest.mainContext)
        let mergedIDs = Set(destActions.boardCards(restored[0]).map(\.id))
        XCTAssertTrue(mergedIDs.contains(localOnly.id), "Local card must survive additive import merge")
        XCTAssertTrue(mergedIDs.contains(remoteOnly.id), "Remote card must merge into existing board")
        XCTAssertEqual(mergedIDs.count, 4)
    }

    func testClaudeOpsCreatesMovesRemovesRestoresAndSimulatesLimitsInDryRun() throws {
        let model = makeModel()
        let ops: [[String: Any]] = [
            ["op": "createStudyBoard", "title": "Romans 8 Flow", "summary": "Spirit & adoption", "as": "b1"],
            ["op": "createStudyBoard", "title": "Romans 8 Flow", "as": "b1dup"],
            ["op": "addStudyBoardCard", "board": "b1", "kind": "passage", "book": "Romans", "chapter": 8, "start": 1, "end": 1, "x": 100, "y": 100, "as": "c1"],
            ["op": "addStudyBoardCard", "board": "b1", "kind": "passage", "book": "Romans", "chapter": 8, "start": 15, "end": 15, "x": 400, "y": 100, "as": "c2"],
            ["op": "moveStudyBoardCard", "board": "b1", "card": "c2", "x": 460, "y": 210],
            ["op": "connectStudyBoardCards", "board": "b1", "from": "c1", "to": "c2", "label": "Spirit of adoption", "as": "a1"],
            ["op": "removeStudyBoardArrow", "board": "b1", "arrow": "a1"],
            ["op": "restoreStudyBoardArrow", "board": "b1", "arrow": "a1"],
            ["op": "removeStudyBoardCard", "board": "b1", "card": "c2"],
            ["op": "restoreStudyBoardCard", "board": "b1", "card": "c2"],
        ]
        let dry = runOps(ops, model: model, dryRun: true, id: "test-w4-dry")
        XCTAssertFalse(dry.ran, "Dry run must not execute")
        XCTAssertTrue(dry.problems.isEmpty, "Dry run problems: \(dry.problems)")
        XCTAssertEqual(dry.outcomes[1].status, "would", "Runnable duplicate-board step reports 'would' on dry run and 'skip' on execution")

        let report = runOps(ops, model: model, dryRun: false, id: "test-w4-exec")
        XCTAssertTrue(report.ran, "Problems: \(report.problems)")
        XCTAssertTrue(report.problems.isEmpty)
        XCTAssertEqual(report.outcomes[1].status, "skip")
        XCTAssertEqual(report.outcomes[7].status, "did", "Restore arrow after remove in same batch must execute")

        // Duplicate arrow alias in a batch must be rejected at dry-run without changing the board.
        let dupAliasOps: [[String: Any]] = [
            ["op": "addStudyBoardCard", "board": "Romans 8 Flow", "kind": "text", "title": "Extra", "as": "cx"],
            ["op": "connectStudyBoardCards", "board": "Romans 8 Flow", "from": "cx", "to": model.actions.boardCards(model.actions.studyBoards()[0])[0].id, "as": "dupA"],
            ["op": "connectStudyBoardCards", "board": "Romans 8 Flow", "from": "cx", "to": model.actions.boardCards(model.actions.studyBoards()[0])[1].id, "as": "dupA"],
        ]
        let dupAliasReport = runOps(dupAliasOps, model: model, dryRun: false, id: "test-w4-dupalias")
        XCTAssertFalse(dupAliasReport.ran)
        XCTAssertFalse(dupAliasReport.problems.isEmpty)
        XCTAssertEqual(model.actions.boardCards(model.actions.studyBoards()[0]).count, 2, "Rejected duplicate alias batch must leave board unchanged")

        let boards = model.actions.studyBoards()
        XCTAssertEqual(boards.count, 1)
        let cards = model.actions.boardCards(boards[0])
        XCTAssertEqual(cards.count, 2)
        XCTAssertEqual(cards.first { $0.title == "Romans 8:15" }?.x, 460)
        let arrows = model.actions.boardArrows(boards[0])
        XCTAssertEqual(arrows.count, 1)
        XCTAssertNotNil(arrows.first?.passageLinkUID)

        // Dry run must reject connecting missing card IDs.
        let badOps: [[String: Any]] = [
            ["op": "connectStudyBoardCards", "board": "Romans 8 Flow", "from": "nonexistent-1", "to": "nonexistent-2", "label": "bad"],
        ]
        let badDry = runOps(badOps, model: model, dryRun: true, id: "test-w4-bad")
        XCTAssertFalse(badDry.ran)
        XCTAssertFalse(badDry.problems.isEmpty)
    }

    func testClaudeOpsDryRunRejectsArrowLimitBeforeWritingPassageLink() throws {
        let model = makeModel()
        let board = try model.actions.createStudyBoard(title: "Full Arrows")
        var cards: [StudyBoardCard] = []
        for i in 0..<25 {
            cards.append(StudyBoardCard(kind: .text, title: "C\(i)", x: Double(i * 40), y: 100))
        }
        var arrows: [StudyBoardArrow] = []
        outer: for i in 0..<cards.count {
            for j in 0..<cards.count where i != j {
                arrows.append(StudyBoardArrow(fromCardID: cards[i].id, toCardID: cards[j].id, label: "L"))
                if arrows.count == StudyBoards.maxArrowsPerBoard { break outer }
            }
        }
        try model.actions.updateStudyBoard(board, cards: cards, arrows: arrows)

        let overLimitOps: [[String: Any]] = [
            ["op": "addStudyBoardCard", "board": "Full Arrows", "kind": "passage", "book": "Genesis", "chapter": 1, "start": 1, "end": 1, "as": "p1"],
            ["op": "addStudyBoardCard", "board": "Full Arrows", "kind": "passage", "book": "John", "chapter": 1, "start": 1, "end": 1, "as": "p2"],
            ["op": "connectStudyBoardCards", "board": "Full Arrows", "from": "p1", "to": "p2", "label": "Should fail preflight"],
        ]
        let report = runOps(overLimitOps, model: model, dryRun: false, id: "test-w4-limit")
        XCTAssertFalse(report.ran, "Arrow 401 must fail preflight before executing")
        XCTAssertFalse(report.problems.isEmpty)
        XCTAssertTrue(model.actions.links(book: "Genesis", chapter: 1).isEmpty, "No stray PassageLink may be written when arrow limit fails")

        // Simulate an overcapacity merged board (401 arrows) containing an existing passage connection:
        // reconnecting that existing pair with a new label must be rejected AND preserve the original PassageLink note.
        let p1 = StudyBoardCard(kind: .passage, title: "Genesis 1:1", book: "Genesis", chapter: 1, start: 1, end: 1, x: 10, y: 10)
        let p2 = StudyBoardCard(kind: .passage, title: "John 1:1", book: "John", chapter: 1, start: 1, end: 1, x: 200, y: 10)
        let originalLink = try model.actions.link(
            Daily.Passage(book: "Genesis", chapter: 1, start: 1, end: 1),
            to: Daily.Passage(book: "John", chapter: 1, start: 1, end: 1),
            note: "Original creation note"
        )
        let existingArrow = StudyBoardArrow(fromCardID: p1.id, toCardID: p2.id, label: "Original creation note", passageLinkUID: originalLink.uid)
        var extraArrows = arrows
        extraArrows.append(existingArrow) // 401 live arrows after concurrent merge
        let mergedOvercap = StudyBoard(
            uid: board.uid,
            versionUID: "v-overcap-401",
            title: board.title,
            cardsJSON: StudyBoards.encode(cards + [p1, p2]),
            arrowsJSON: StudyBoards.encode(extraArrows),
            createdAt: board.createdAt,
            updatedAt: board.updatedAt.addingTimeInterval(60)
        )
        container.mainContext.insert(mergedOvercap)
        try container.mainContext.save()

        XCTAssertThrowsError(try model.actions.connectStudyBoardCards(board, from: p1.id, to: p2.id, label: "Mutated note"))
        XCTAssertEqual(model.actions.links(book: "Genesis", chapter: 1).first?.link.note, "Original creation note",
                       "Rejected reconnect on overcapacity board must preserve existing PassageLink note")
        let reconnectOps: [[String: Any]] = [
            ["op": "connectStudyBoardCards", "board": "Full Arrows", "from": p1.id, "to": p2.id, "label": "Mutated via ops"],
        ]
        let reconnectReport = runOps(reconnectOps, model: model, dryRun: false, id: "test-w4-overcap-reconnect")
        XCTAssertFalse(reconnectReport.ran)
        XCTAssertEqual(model.actions.links(book: "Genesis", chapter: 1).first?.link.note, "Original creation note")
        XCTAssertEqual(model.actions.boardArrows(board).count, StudyBoards.maxArrowsPerBoard + 1)
        XCTAssertEqual(model.actions.boardArrows(board).first(where: { $0.id == existingArrow.id })?.label, "Original creation note")
    }

    func testTabPageRoundTripForStudyBoard() {
        let page = TabPage.library(.studyBoard("board-123"))
        XCTAssertEqual(TabPage(id: page.id), page)
        XCTAssertTrue(OpenLibrary.Page.studyBoard(nil).isWide)
        XCTAssertEqual(OpenLibrary.Page.studyBoard(nil).name, "Study Board")
    }
}
