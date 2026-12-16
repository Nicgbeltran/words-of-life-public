import SwiftData
import XCTest

/// Lane board-zones-pin (docs/lanes/board-zones-pin.md): a zone is never refused for its size, it sizes from
/// eight handles that stop at the least, the sheet and its ink, and a pinned passage goes into its chapter's
/// zone (Book notes, with Make Zone offered, when it has none). Moving a zone carries its cards.
@MainActor
final class BoardZonesPinTests: XCTestCase {
    private var container: ModelContainer!
    private var actions: StudyActions!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        actions = StudyActions(context: container.mainContext)
    }

    private func stroke(_ points: [[Double]]) -> DrawingData.Stroke {
        .init(tool: "pen", color: "red", size: 3, points: points.map { [$0[0], $0[1], 0.5] })
    }

    private func galatians() throws -> (StudyBoard, WritingLeaf, WritingLeaf) {
        let board = try actions.createStudyBoard(title: "", book: "Galatians")
        let one = try actions.addBoardZone(board, title: "Galatians 1", chapters: [1], x: 80, y: 80, width: 1000, height: 1400)
        let two = try actions.addBoardZone(board, title: "Galatians 2", chapters: [2], x: 1200, y: 80, width: 1000, height: 1400)
        return (board, one, two)
    }

    // MARK: Zones never fail on size

    /// Fails before: a tap or a drag under 200 by 100 was refused ("Drag a bigger area on the board").
    func testATapOrASmallDragMakesTheLeastZone() throws {
        let tap = CGRect(x: 300.4, y: 400.2, width: 0, height: 0)
        XCTAssertEqual(StudyBoards.fittedFrame(tap), CGRect(x: 300, y: 400, width: 200, height: 100))
        XCTAssertTrue(StudyBoards.wasRaised(tap))
        XCTAssertEqual(StudyBoards.fittedFrame(CGRect(x: 0, y: 0, width: 150, height: 300)), CGRect(x: 0, y: 0, width: 200, height: 300))
        XCTAssertFalse(StudyBoards.wasRaised(CGRect(x: 0, y: 0, width: 400, height: 300)))
        // At the sheet's far corner it's moved back onto the sheet, never refused.
        XCTAssertEqual(StudyBoards.fittedFrame(CGRect(x: 5950, y: 23990, width: 0, height: 0)), CGRect(x: 5800, y: 23900, width: 200, height: 100))
        let board = try actions.createStudyBoard(title: "", book: "Galatians")
        for drawn in [tap, CGRect(x: 5950, y: 23990, width: 3, height: 2)] {
            let f = StudyBoards.fittedFrame(drawn)
            XCTAssertNoThrow(try actions.addBoardZone(board, title: "Z", chapters: [1], x: f.minX, y: f.minY, width: f.width, height: f.height))
        }
        // The strict check stays for ops and imports.
        XCTAssertThrowsError(try StudyBoards.checkedFrame(x: 0, y: 0, width: 150, height: 300))
    }

    func testTheSheetSuggestsTheNextChapterNoZoneHas() {
        XCTAssertEqual(StudyBoards.nextChapter(book: "Galatians", zoned: []), 1)
        XCTAssertEqual(StudyBoards.nextChapter(book: "Galatians", zoned: [[1], [2, 3], [5]]), 4)
        XCTAssertNil(StudyBoards.nextChapter(book: "Galatians", zoned: [[1, 2, 3, 4, 5, 6]]))
        XCTAssertNil(StudyBoards.nextChapter(book: "Hezekiah", zoned: []))
    }

    // MARK: Eight handles

    func testHandlesSizeAZoneAndStopAtTheLeastAndTheSheet() {
        let f = CGRect(x: 1000, y: 1000, width: 1000, height: 1400)
        // A corner sizes from the opposite corner.
        let corner = StudyBoards.resized(f, by: .topLeft, delta: CGSize(width: -100, height: 200))
        XCTAssertEqual(corner, CGRect(x: 900, y: 1200, width: 1100, height: 1200))
        XCTAssertEqual(corner.maxX, f.maxX); XCTAssertEqual(corner.maxY, f.maxY)
        // A side moves that side only.
        XCTAssertEqual(StudyBoards.resized(f, by: .bottom, delta: CGSize(width: 300, height: 50)), CGRect(x: 1000, y: 1000, width: 1000, height: 1450))
        // Past the least it stops there, never refused.
        XCTAssertEqual(StudyBoards.resized(f, by: .bottomRight, delta: CGSize(width: -5000, height: -5000)), CGRect(x: 1000, y: 1000, width: 200, height: 100))
        XCTAssertEqual(StudyBoards.resized(f, by: .left, delta: CGSize(width: 5000, height: 0)), CGRect(x: 1800, y: 1000, width: 200, height: 1400))
        // And at the sheet's edges.
        XCTAssertEqual(StudyBoards.resized(f, by: .right, delta: CGSize(width: 99_999, height: 0)).maxX, 6000)
        XCTAssertEqual(StudyBoards.resized(f, by: .top, delta: CGSize(width: 0, height: -99_999)).minY, 0)
        // Every handle has its place and label.
        XCTAssertEqual(StudyBoards.ZoneHandle.allCases.count, 8)
        XCTAssertEqual(StudyBoards.ZoneHandle.bottomRight.point(in: f), CGPoint(x: 2000, y: 2400))
        XCTAssertEqual(StudyBoards.ZoneHandle.top.point(in: f), CGPoint(x: 1500, y: 1000))
        XCTAssertEqual(StudyBoards.ZoneHandle.allCases.filter(\.movesOrigin), [.topLeft, .top, .topRight, .bottomLeft, .left])
    }

    /// The data-safety review: a resize stops at the ink and never touches the zone's pages.
    func testAResizeStopsAtTheInkAndLeavesThePagesAsTheyWere() throws {
        let (board, one, _) = try galatians()
        try actions.writeLeaf(one, page: "p1", baseline: [], drawing: DrawingData(width: 1000, height: 1400, paper: DrawingFormat.zonePaper,
                                                                                    strokes: [stroke([[10, 10], [300, 500]])]))
        try actions.saveWaiting()
        let before = actions.leafPages(one).map(\.1)
        let reach = actions.zoneInkReach(one)
        XCTAssertEqual(reach, CGSize(width: 301.5, height: 501.5))
        let place = try XCTUnwrap(actions.boardZones(board).first { $0.place.id == one.uid }?.place)
        let f = StudyBoards.resized(place.frame, by: .bottomRight, delta: CGSize(width: -5000, height: -5000), inkReach: reach)
        XCTAssertEqual(f, CGRect(x: 80, y: 80, width: 302, height: 502), "the zone still covers its ink")
        try actions.placeBoardZone(board, zone: place.id, x: f.minX, y: f.minY, width: f.width, height: f.height)
        XCTAssertEqual(actions.boardZones(board).first { $0.place.id == one.uid }?.place.frame, f)
        XCTAssertEqual(actions.leafPages(one).map(\.1), before, "pages only grow when the box opens")
    }

    /// Ink already past a zone's edge (Birth 200 tall, its ink to 243) pushes no drag on: dragged out to 240 it is
    /// 240 (fails before: 243), and dragged in it stops at its own 200, never cutting off ink it covers.
    func testInkPastTheEdgePushesNoDragOn() {
        let f = CGRect(x: 40, y: 40, width: 300, height: 200), reach = CGSize(width: 332.5, height: 242.5)
        XCTAssertEqual(StudyBoards.resized(f, by: .bottomRight, delta: CGSize(width: 60, height: 40), inkReach: reach),
                       CGRect(x: 40, y: 40, width: 360, height: 240))
        XCTAssertEqual(StudyBoards.resized(f, by: .bottomRight, delta: CGSize(width: -100, height: -100), inkReach: reach),
                       CGRect(x: 40, y: 40, width: 300, height: 200))
        XCTAssertEqual(StudyBoards.resized(f, by: .right, delta: CGSize(width: 10, height: 0), inkReach: reach).width, 310,
                       "still under the ink's 333: it can grow there, not shrink")
    }

    // MARK: Pin

    /// Fails before: the board's Pin put every card on the board's top-left grid, whatever its chapter.
    func testAPinGoesIntoItsChaptersZoneDownItsRightEdge() throws {
        let (board, _, two) = try galatians()
        let first = try actions.pinPassage(board, book: "Galatians", chapter: 2, start: 20, end: 20, text: "20 I have been crucified")
        XCTAssertEqual(first.place, .zone(id: two.uid, title: "Galatians 2", center: CGPoint(x: 2060, y: 160)))
        XCTAssertEqual(first.card.title, "Galatians 2:20")
        XCTAssertEqual(first.card.x, 2060); XCTAssertEqual(first.card.y, 160)
        let second = try actions.pinPassage(board, book: "Galatians", chapter: 2, start: 21, end: 21, text: "21")
        XCTAssertEqual(second.card.x, 2060); XCTAssertEqual(second.card.y, 350, "the next one under it")
        XCTAssertEqual(actions.boardZones(board).count, 2, "a pin into its chapter's zone makes no other")
    }

    func testAZonesColumnsStepLeftButStayClearOfItsInk() throws {
        let (board, one, _) = try galatians()
        for v in 1...7 { try actions.pinPassage(board, book: "Galatians", chapter: 1, start: v, end: v, text: "") }
        let plain = try actions.pinPassage(board, book: "Galatians", chapter: 1, start: 8, end: 8, text: "")
        XCTAssertEqual(plain.card.x, 680, "the eighth starts a column to the left")
        // With ink reaching x 700, the next column stays clear of it.
        try actions.writeLeaf(one, page: "p1", baseline: [], drawing: DrawingData(width: 1000, height: 1400, paper: DrawingFormat.zonePaper,
                                                                                    strokes: [stroke([[10, 10], [698.5, 20]])]))
        try actions.saveWaiting()
        let inked = StudyBoards.pinPlace(boardBook: "Galatians", book: "Galatians", chapter: 1,
                                         zones: actions.pinZones(board, inkFor: 1), cards: actions.boardCards(board).filter { $0.id != plain.card.id })
        guard case .zone(_, _, let c) = inked else { return XCTFail("\(inked)") }
        // No column fits beside the ink: the card cascades 40 down in the right column, never on the first card
        // (fails before: 920, 160, its title hidden under the first card at 940, 160).
        XCTAssertEqual(c, CGPoint(x: 940, y: 200))
    }

    /// The data-safety review: a zone leaf that arrived before its place (the board's row still syncing) may be
    /// this chapter's, so the pin makes no zone (fails before this fix: a second "Galatians 3").
    func testAZoneLeafArrivedBeforeItsPlaceStopsThePinMakingOne() throws {
        let (board, _, _) = try galatians()
        let elsewhere = try actions.createStudyBoard(title: "Other", book: "Galatians")
        let early = try actions.addBoardZone(elsewhere, title: "Galatians 3", chapters: [3], x: 80, y: 80, width: 400, height: 300)
        early.boardUID = board.uid; early.resource = StudyBoards.resource(board.uid)
        XCTAssertEqual(actions.boardZones(board).count, 2, "its place hasn't arrived on this board")
        let pinned = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "")
        guard case .bookNotes(3, _) = pinned.place else { return XCTFail("\(pinned.place)") }
        XCTAssertNil(pinned.madeZone)
        XCTAssertFalse(actions.boardLeaves(board).contains { $0.kind == StudyBoards.zoneKind && $0.title == "Galatians 3" && $0.uid != early.uid })
    }

    /// The data-safety review: a made zone stays off a removed zone's place (he may restore it).
    func testAMadeZoneStaysOffARemovedZonesPlace() throws {
        let (board, _, _) = try galatians()
        let gone = try actions.addBoardZone(board, title: "Galatians 6", chapters: [6], x: 2320, y: 80, width: 400, height: 300)
        try actions.removeBoardZone(board, zone: gone)
        let zone = try XCTUnwrap(try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "").madeZone)
        let frame = try XCTUnwrap(actions.boardZones(board).first { $0.place.id == zone.uid }?.place.frame)
        XCTAssertFalse(frame.intersects(CGRect(x: 2280, y: 40, width: 480, height: 380)), "\(frame)")
    }

    /// A line's Make Zone tapped after the pin made the zone (or after he made it himself) makes no second zone;
    /// the card stays in the one there (the data-safety review: never two "Galatians 3").
    func testMakeZoneAfterThePinMadeItMakesNoSecond() throws {
        let (board, _, _) = try galatians()
        let pinned = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "")
        let first = try XCTUnwrap(pinned.madeZone)
        let again = try actions.makeZoneForPin(board, chapter: 3, cardID: pinned.card.id)
        XCTAssertEqual(again.uid, first.uid)
        XCTAssertEqual(actions.boardZones(board).filter { $0.leaf.map { actions.zoneChapters($0) } == [3] }.count, 1)
        let place = try XCTUnwrap(actions.boardZones(board).first { $0.place.id == first.uid }?.place)
        let card = try XCTUnwrap(actions.boardCards(board).first { $0.id == pinned.card.id })
        XCTAssertTrue(place.frame.contains(CGPoint(x: card.x, y: card.y)))
    }

    /// The data-safety review: a made zone leaves another card off it, such as a Book notes pin of an earlier build
    /// lying where the zone would go.
    func testAMadeZoneLeavesOtherCardsOffIt() throws {
        let (board, _, _) = try galatians()
        let old = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .passage, title: "Galatians 4:1", body: "", book: "Galatians",
                                                                             chapter: 4, start: 1, end: 1, x: 2460, y: 160))
        let three = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "")
        let zone = try XCTUnwrap(three.madeZone)
        let place = try XCTUnwrap(actions.boardZones(board).first { $0.place.id == zone.uid }?.place)
        XCTAssertEqual(place.frame, CGRect(x: 2640, y: 80, width: 280, height: 150))
        let other = try XCTUnwrap(actions.boardCards(board).first { $0.id == old.id })
        XCTAssertFalse(place.frame.contains(CGPoint(x: other.x, y: other.y)), "4:1 stays where it was: \(place.frame)")
        let pinned = try XCTUnwrap(actions.boardCards(board).first { $0.id == three.card.id })
        XCTAssertTrue(place.frame.contains(CGPoint(x: pinned.x, y: pinned.y)))
    }

    /// The data-safety review: while a zone's leaf is still arriving (it may be this chapter's, made on his other
    /// device), the pin makes no zone and goes to Book notes, and Make Zone waits too.
    func testWhileAZoneIsArrivingThePinMakesNoZone() throws {
        let (board, _, _) = try galatians()
        var zones = actions.boardZones(board).map(\.place)
        zones.append(StudyBoardZone(id: "leaf/not-here-yet", x: 80, y: 1600, width: 1000, height: 1400))
        try actions.updateStudyBoard(board, zones: zones)
        let pinned = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "")
        guard case .bookNotes(3, _) = pinned.place else { return XCTFail("\(pinned.place)") }
        XCTAssertNil(pinned.madeZone)
        XCTAssertThrowsError(try actions.makeZoneForPin(board, chapter: 3, cardID: pinned.card.id))
        XCTAssertEqual(actions.boardZones(board).count, 3, "no zone made (the two and the one arriving)")
    }

    /// The author, 2026-12-06, picking "auto zone": a chapter with no zone gets one made by the pin, the least that
    /// holds the card, at the first free place, the card in it (fails before: the card went to Book notes and no
    /// zone was made). The chapter's next pin goes into that zone; the next chapter's zone takes the next place.
    func testAChapterWithNoZoneGetsTheLeastZoneWithTheCardInIt() throws {
        let (board, _, _) = try galatians()
        // Only main's own API here, so it runs (and fails) on the old code.
        let pinned = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "1 You foolish Galatians")
        let made = try XCTUnwrap(actions.boardZones(board).first { $0.leaf?.title == "Galatians 3" }, "the pin made the chapter's zone: \(pinned.place)")
        let zone = try XCTUnwrap(made.leaf)
        XCTAssertEqual(actions.zoneChapters(zone), [3])
        XCTAssertEqual(made.place.frame, CGRect(x: 2320, y: 80, width: 280, height: 150), "right of Galatians 1 and 2, on the top row")
        XCTAssertEqual(pinned.place, .zone(id: zone.uid, title: "Galatians 3", center: CGPoint(x: 2460, y: 160)))
        let card = try XCTUnwrap(actions.boardCards(board).first { $0.id == pinned.card.id })
        XCTAssertTrue(made.place.frame.contains(CGPoint(x: card.x, y: card.y)))
        let again = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 2, end: 2, text: "")
        guard case .zone(let id, _, _) = again.place else { return XCTFail("\(again.place)") }
        XCTAssertEqual(id, zone.uid)
        XCTAssertEqual(actions.boardZones(board).count, 3, "the chapter's next pin makes no second zone")
        _ = try actions.pinPassage(board, book: "Galatians", chapter: 4, start: 1, end: 1, text: "")
        XCTAssertEqual(actions.boardZones(board).first { $0.leaf?.title == "Galatians 4" }?.place.frame, CGRect(x: 2640, y: 80, width: 280, height: 150))
        XCTAssertEqual(actions.boardZones(board).count, 4)
    }

    func testAnotherBookOrABoardOfNoBookPinsOnTheGrid() throws {
        let (board, _, _) = try galatians()
        let romans = try actions.pinPassage(board, book: "Romans", chapter: 1, start: 16, end: 17, text: "")
        XCTAssertEqual(romans.place, .grid(center: StudyBoards.gridCenter(liveCards: 0)))
        XCTAssertEqual(romans.card.title, "Romans 1:16–17")
        let topic = try actions.createStudyBoard(title: "Justification")
        XCTAssertEqual(try actions.pinPassage(topic, book: "Galatians", chapter: 2, start: 16, end: 16, text: "").place,
                       .grid(center: StudyBoards.gridCenter(liveCards: 0)))
    }

    /// The data-safety review: a zone whose leaf hasn't arrived is never pinned into, and still counts as taken.
    func testAZoneWhoseLeafHasntArrivedIsTakenButNotPinnedInto() throws {
        let (board, _, _) = try galatians()
        var zones = actions.boardZones(board).map(\.place)
        zones.append(StudyBoardZone(id: "leaf/not-here-yet", x: 80, y: 1600, width: 1000, height: 1400))
        try actions.updateStudyBoard(board, zones: zones)
        let pin = actions.pinZones(board)
        XCTAssertEqual(pin.first { $0.place.id == "leaf/not-here-yet" }?.chapters, nil)
        let pinned = try actions.pinPassage(board, book: "Galatians", chapter: 3, start: 1, end: 1, text: "")
        guard case .bookNotes = pinned.place else { return XCTFail("\(pinned.place)") }
        let made = try XCTUnwrap(StudyBoards.autoZoneFrame(zones: pin))
        XCTAssertFalse(made.intersects(CGRect(x: 80, y: 1600, width: 1000, height: 1400)), "a made zone stays off it: \(made)")
    }

    /// Psalms: a made zone takes the first free place, rows from the top, down to the sheet's foot, then nothing.
    func testTheMadeZoneTakesTheFirstFreePlaceThenNothing() {
        func zone(_ height: Double) -> StudyBoards.PinZone {
            .init(place: StudyBoardZone(id: "z", x: 0, y: 0, width: 6000, height: height), title: "Z", chapters: [1])
        }
        XCTAssertEqual(StudyBoards.autoZoneFrame(zones: []), CGRect(x: 80, y: 80, width: 280, height: 150))
        XCTAssertEqual(StudyBoards.autoZoneFrame(zones: [zone(23_700)]), CGRect(x: 80, y: 23_770, width: 280, height: 150))
        XCTAssertNil(StudyBoards.autoZoneFrame(zones: [zone(23_800)]))
    }

    /// The data-safety review: the card cap is checked before anything changes.
    func testAFullBoardRefusesThePinAndChangesNothing() throws {
        let (board, _, _) = try galatians()
        let cards = (0..<StudyBoards.maxCardsPerBoard).map {
            StudyBoardCard(kind: .note, title: "N\($0)", body: "", x: 3000, y: 3000 + Double($0), color: "gold")
        }
        try actions.updateStudyBoard(board, cards: cards)
        let rows = try container.mainContext.fetchCount(FetchDescriptor<StudyBoard>())
        XCTAssertThrowsError(try actions.pinPassage(board, book: "Galatians", chapter: 1, start: 1, end: 1, text: ""))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<StudyBoard>()), rows)
        XCTAssertEqual(actions.boardCards(board).count, StudyBoards.maxCardsPerBoard)
    }

    // MARK: Cards move with their zone

    /// Fails before: moving a zone left its cards behind.
    func testMovingAZoneCarriesTheCardsOnIt() throws {
        let (board, one, _) = try galatians()
        let inside = try actions.pinPassage(board, book: "Galatians", chapter: 1, start: 6, end: 6, text: "").card
        let outside = try actions.addStudyBoardCard(board, card: StudyBoardCard(kind: .note, title: "Off", body: "", x: 4000, y: 4000, color: "gold"))
        try actions.moveBoardZone(board, zone: one.uid, x: 2000, y: 3000)
        XCTAssertEqual(actions.boardZones(board).first { $0.place.id == one.uid }?.place.frame, CGRect(x: 2000, y: 3000, width: 1000, height: 1400))
        let cards = actions.boardCards(board)
        let moved = try XCTUnwrap(cards.first { $0.id == inside.id })
        XCTAssertEqual(moved.x, inside.x + 1920); XCTAssertEqual(moved.y, inside.y + 2920)
        let stayed = try XCTUnwrap(cards.first { $0.id == outside.id })
        XCTAssertEqual(stayed.x, 4000); XCTAssertEqual(stayed.y, 4000)
        XCTAssertThrowsError(try actions.moveBoardZone(board, zone: one.uid, x: 5500, y: 0), "off the sheet: refused, nothing moved")
    }
}

/// Lane board-zones-pin: Claude's `addStudyBoardCard` with `place: "chapter"` pins as the selection bar does.
@MainActor
final class BoardZonesPinOpsTests: XCTestCase {
    private var container: ModelContainer!
    private var library: Library!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        container = try ModelContainer(for: Schema(StudySchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        library = try Library.inMemory()
        defaults = UserDefaults(suiteName: "BoardZonesPinOpsTests-\(UUID().uuidString)")
    }

    private func run(_ ops: [[String: Any]], model: AppModel, id: String) -> ClaudeOps.Report {
        ClaudeOps.run(["id": id, "model": "claude-opus-5-5", "request": "pin Galatians 2:20 to my board", "ops": ops], name: id, model: model)
    }

    func testPlaceChapterPinsIntoTheChaptersZoneAndTakesNoXY() throws {
        let model = AppModel(library: library, context: container.mainContext, defaults: defaults, keepsArchive: false)
        let made = run([["op": "createStudyBoard", "book": "Galatians", "as": "g"],
                        ["op": "studyBoardZone", "board": "g", "title": "Galatians 2", "chapters": [2], "x": 1200, "y": 80, "width": 1000, "height": 1400],
                        ["op": "addStudyBoardCard", "board": "g", "book": "Galatians", "chapter": 2, "start": 20, "body": "20 crucified", "place": "chapter"]],
                       model: model, id: "pin")
        XCTAssertEqual(made.outcomes.map(\.status), ["did", "did", "did"], made.outcomes.map(\.detail).joined(separator: "; "))
        let board = try XCTUnwrap(model.actions.studyBoards().first)
        let card = try XCTUnwrap(model.actions.boardCards(board).first)
        XCTAssertEqual(card.x, 2060); XCTAssertEqual(card.y, 160)
        XCTAssertEqual(card.title, "Galatians 2:20"); XCTAssertEqual(card.color, "blue")
        XCTAssertEqual(model.actions.boardZones(board).count, 1, "into the zone there, none made")
        // The data-safety review: Claude's title and colour are kept (fails before: dropped for the reference, blue).
        let named = run([["op": "addStudyBoardCard", "board": "Galatians", "book": "Galatians", "chapter": 2, "start": 19,
                          "title": "Died to the Law", "color": "Gold", "place": "chapter"]], model: model, id: "named")
        XCTAssertTrue(named.ran, named.outcomes.map(\.detail).joined(separator: "; "))
        let kept = try XCTUnwrap(model.actions.boardCards(board).first { $0.start == 19 })
        XCTAssertEqual(kept.title, "Died to the Law"); XCTAssertEqual(kept.color, "gold")
        let withXY = run([["op": "addStudyBoardCard", "board": "Galatians", "book": "Galatians", "chapter": 2, "start": 21, "x": 5, "y": 5, "place": "chapter"]],
                         model: model, id: "xy")
        XCTAssertFalse(withXY.ran)
        let other = run([["op": "addStudyBoardCard", "board": "Galatians", "book": "Galatians", "chapter": 2, "start": 21, "place": "zone"]],
                        model: model, id: "other")
        XCTAssertFalse(other.ran)
        XCTAssertEqual(model.actions.boardCards(board).count, 2)
        // A chapter with no zone: the op's pin makes it, as the bar's does (decision 262 amended; fails before:
        // the card went to Book notes).
        let three = run([["op": "addStudyBoardCard", "board": "Galatians", "book": "Galatians", "chapter": 3, "start": 1, "place": "chapter"]],
                        model: model, id: "three")
        XCTAssertTrue(three.ran, three.outcomes.map(\.detail).joined(separator: "; "))
        let zone3 = try XCTUnwrap(model.actions.boardZones(board).first { $0.leaf?.title == "Galatians 3" }?.place)
        let card3 = try XCTUnwrap(model.actions.boardCards(board).first { $0.chapter == 3 })
        XCTAssertTrue(zone3.frame.contains(CGPoint(x: card3.x, y: card3.y)), "\(zone3.frame) \(card3.x),\(card3.y)")
        XCTAssertEqual(model.actions.boardZones(board).count, 2)
    }
}
