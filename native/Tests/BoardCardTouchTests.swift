import CoreGraphics
import XCTest

/// Lane board-finger-cards (docs/lanes/board-finger-cards.md, decision 265): with the Pen on, a lone fingertip moves
/// and sizes a Study Board card on the iPad while the Pencil writes everywhere. The simulator makes only finger
/// touches, so the rules a Pencil, a palm and hover meet are checked here: which card a point finds, whether a touch
/// may take it, where a move puts it, and how the zone catchers' touches are shared out (the P3 ink fix).
final class BoardCardTouchTests: XCTestCase {
    typealias T = BoardCardTouch
    typealias R = ZoneTouchRouter

    // MARK: Which card a point finds

    private let a = T.Card(id: "a", body: CGRect(x: 0, y: 0, width: 200, height: 100), grip: CGRect(x: 185, y: 85, width: 30, height: 30))
    private let b = T.Card(id: "b", body: CGRect(x: 150, y: 50, width: 200, height: 100), grip: CGRect(x: 335, y: 135, width: 30, height: 30))

    func testTheLaterOfTwoOverlappingCardsTakesThePoint() {
        XCTAssertEqual(T.hit(at: CGPoint(x: 170, y: 70), in: [a, b]), T.Hit(id: "b", part: .card))
        XCTAssertEqual(T.hit(at: CGPoint(x: 170, y: 70), in: [b, a]), T.Hit(id: "a", part: .card))
        XCTAssertEqual(T.hit(at: CGPoint(x: 20, y: 20), in: [a, b]), T.Hit(id: "a", part: .card))
    }

    func testAnEarlierCardsGripUnderALaterCardIsTheLaterCards() {
        // a's grip (185…215, 85…115) lies under b's body (150…350, 50…150): b is drawn over it.
        XCTAssertEqual(T.hit(at: CGPoint(x: 200, y: 100), in: [a, b]), T.Hit(id: "b", part: .card))
    }

    func testAGripBeatsItsOwnCardsBody() {
        XCTAssertEqual(T.hit(at: CGPoint(x: 190, y: 90), in: [a]), T.Hit(id: "a", part: .grip))
        XCTAssertEqual(T.hit(at: CGPoint(x: 210, y: 110), in: [a]), T.Hit(id: "a", part: .grip), "the knob outside the body")
    }

    func testOffEveryCardOrNoCardsIsNothing() {
        XCTAssertNil(T.hit(at: CGPoint(x: 500, y: 500), in: [a, b]))
        XCTAssertNil(T.hit(at: CGPoint(x: 10, y: 10), in: []))
    }

    func testEdgesAreInclusive() {
        let c = T.Card(id: "c", body: CGRect(x: 10, y: 10, width: 100, height: 50), grip: nil)
        XCTAssertEqual(T.hit(at: CGPoint(x: 110, y: 60), in: [c])?.id, "c", "the far corner (CGRect.contains leaves it out)")
        XCTAssertEqual(T.hit(at: CGPoint(x: 10, y: 10), in: [c])?.id, "c")
        XCTAssertNil(T.hit(at: CGPoint(x: 110.5, y: 60), in: [c]))
    }

    func testABodyPartlyInViewTakesNothingButItsGripDoes() {
        // Only wholly in view does a body take touches (as with the Pen off); a grip partly in view still does.
        let partly = T.Card(id: "p", body: nil, grip: CGRect(x: 100, y: 100, width: 30, height: 30))
        XCTAssertNil(T.hit(at: CGPoint(x: 50, y: 50), in: [partly]))
        XCTAssertEqual(T.hit(at: CGPoint(x: 110, y: 110), in: [partly]), T.Hit(id: "p", part: .grip))
    }

    func testNothingInTheZoneBeingWrittenIn() {
        // Its opaque paper hides the cards there; a finger pans (lane board-fill-pan).
        let zone = CGRect(x: 0, y: 0, width: 120, height: 120)
        XCTAssertNil(T.hit(at: CGPoint(x: 20, y: 20), in: [a], writingIn: zone))
        XCTAssertEqual(T.hit(at: CGPoint(x: 150, y: 20), in: [a], writingIn: zone)?.id, "a")
    }

    func testTheSlops() {
        XCTAssertEqual(T.slop(.card), 10)
        XCTAssertEqual(T.slop(.grip), 4)
    }

    // MARK: Whether a touch may take a card

    private func may(fingers: Int = 1, pencilDown: Bool = false, radius: CGFloat = 8, hovering: Bool = false,
                     lastPencilAt: TimeInterval? = nil, now: TimeInterval = 100, boardMoving: Bool = false, objectOnTop: Bool = false) -> Bool {
        T.mayTake(fingers: fingers, pencilDown: pencilDown, radius: radius, hovering: hovering, lastPencilAt: lastPencilAt,
                  now: now, boardMoving: boardMoving, objectOnTop: objectOnTop)
    }

    func testALoneFingertipMayTakeACard() {
        XCTAssertTrue(may())
        XCTAssertTrue(may(lastPencilAt: 98.9), "a Pencil lifted 1.1 s ago")
    }

    func testNeverWithThePencilNear() {
        XCTAssertFalse(may(pencilDown: true), "a Pencil touch in the event")
        XCTAssertFalse(may(hovering: true), "the Pencil hovering")
        XCTAssertFalse(may(lastPencilAt: 99.1), "a Pencil lifted 0.9 s ago")
        XCTAssertFalse(may(lastPencilAt: 100.5), "a Pencil stamp later than the touch")
    }

    func testNeverAPalmOrTwoFingers() {
        XCTAssertTrue(may(radius: 31.3), "an ordinary fingertip, one radius step up")
        XCTAssertTrue(may(radius: 36), "the simulator's finger")
        XCTAssertTrue(may(radius: 41.7), "a firm fingertip")
        XCTAssertFalse(may(radius: 50), "a palm-sized contact")
        XCTAssertFalse(may(radius: 52.1), "a palm's edge")
        XCTAssertFalse(may(radius: 70), "a palm grown on a move")
        XCTAssertFalse(may(fingers: 2), "two fingers")
        XCTAssertFalse(may(fingers: 0))
    }

    func testNeverWhileTheBoardSlidesOrUnderThePagesOwnObjects() {
        XCTAssertFalse(may(boardMoving: true))
        XCTAssertFalse(may(objectOnTop: true))
    }

    func testOnlyTouchesStillDownAreCounted() {
        let live = T.live([.init(kind: .finger, live: true), .init(kind: .finger, live: false), .init(kind: .pencil, live: false)])
        XCTAssertEqual(live.fingers, 1, "an ended finger isn't counted")
        XCTAssertFalse(live.pencilDown, "a lifted Pencil isn't down (its lift stamps the clock)")
        let pencil = T.live([.init(kind: .finger, live: true), .init(kind: .pencil, live: true)])
        XCTAssertTrue(pencil.pencilDown)
    }

    // MARK: Where a move puts a card

    func testASmallMoveWritesNothingCheckedBeforeRounding() {
        // 0.4 at 100.3 would round to 101 and write a row.
        XCTAssertNil(T.moved(x: 100.3, y: 50, by: CGSize(width: 0.4, height: 0.2), zoom: 1))
        XCTAssertNil(T.moved(x: 100.3, y: 50, by: CGSize(width: 0.8, height: 0), zoom: 2), "0.4 units at 200%")
        let m = T.moved(x: 100.3, y: 50, by: CGSize(width: 60, height: 40), zoom: 2)
        XCTAssertEqual(m?.x, 130)
        XCTAssertEqual(m?.y, 70)
        XCTAssertEqual(T.moved(x: 10, y: 10, by: CGSize(width: 0, height: -0.6), zoom: 1)?.y, 9)
    }

    // MARK: The zone catchers' touches (ZoneTouchRouter)

    private func ev(_ source: Int, _ seq: Int, _ phase: R.Event.Phase, inks: Bool, pencil: Bool = false, pencilDown: Bool = false,
                    at p: CGPoint = .zero) -> R.Event {
        R.Event(token: R.Token(source: source, seq: seq), phase: phase, inks: inks, pencil: pencil, pencilDown: pencilDown, screen: p)
    }

    /// The router's steps for a run of events, with the points each ink step was for.
    private func run(_ router: inout R, _ events: [(R.Event, BoardCardTouch.Hit?, Bool)]) -> [(R.Step, CGPoint)] {
        var out: [(R.Step, CGPoint)] = []
        for (e, card, may) in events {
            for step in router.route(e, base: CGSize(width: 5, height: 5), card: card, mayTake: may) { out.append((step, e.screen)) }
        }
        return out
    }

    private func pans(_ steps: [(R.Step, CGPoint)]) -> Int {
        steps.filter { if case .pan = $0.0 { return true } else { return false } }.count
    }

    private func inkPoints(_ steps: [(R.Step, CGPoint)]) -> [CGPoint] {
        steps.filter { [.inkBegan, .inkMoved, .inkEnded].contains($0.0) }.map(\.1)
    }

    func testPencilThenPalm_TheStrokeIsThePencilsPointsAndNothingPans() {
        var r = R()
        let pts = [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 12), CGPoint(x: 30, y: 14)]
        let steps = run(&r, [
            (ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: pts[0]), nil, false),
            (ev(2, 1, .began, inks: false, pencilDown: true, at: CGPoint(x: 400, y: 400)), nil, true),
            (ev(2, 1, .moved, inks: false, pencilDown: true, at: CGPoint(x: 420, y: 430)), nil, true),
            (ev(1, 1, .moved, inks: true, pencil: true, pencilDown: true, at: pts[1]), nil, false),
            (ev(2, 1, .ended, inks: false, pencilDown: true, at: CGPoint(x: 440, y: 450)), nil, true),
            (ev(1, 1, .ended, inks: true, pencil: true, at: pts[2]), nil, false),
        ])
        XCTAssertEqual(inkPoints(steps), pts)
        XCTAssertEqual(steps.map(\.0).last, .inkEnded)
        XCTAssertEqual(pans(steps), 0)
        XCTAssertFalse(steps.contains { $0.0 == .tap })
        XCTAssertNil(r.ink); XCTAssertNil(r.fingerPan)
    }

    func testPalmThenPencil_ThePalmsPanEndsAndTheStrokeIsWhole() {
        var r = R()
        let pts = [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 12), CGPoint(x: 30, y: 14)]
        let steps = run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 400, y: 400)), nil, true),
            (ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: pts[0]), nil, false),
            (ev(2, 1, .moved, inks: false, pencilDown: true, at: CGPoint(x: 460, y: 470)), nil, true),
            (ev(1, 1, .moved, inks: true, pencil: true, pencilDown: true, at: pts[1]), nil, false),
            (ev(2, 1, .ended, inks: false, pencilDown: true, at: CGPoint(x: 480, y: 490)), nil, true),
            (ev(1, 1, .ended, inks: true, pencil: true, at: pts[2]), nil, false),
        ])
        XCTAssertEqual(inkPoints(steps), pts, "no palm point joins the stroke, none of the Pencil's is dropped")
        XCTAssertEqual(pans(steps), 0, "the palm never moved before the Pencil came, so no pan")
        XCTAssertFalse(steps.contains { $0.0 == .tap })
    }

    func testAPalmPanningWhenThePencilLandsEndsWhereItStood() {
        var r = R()
        let steps = run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 400, y: 400)), nil, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 420, y: 400)), nil, true),
            (ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 10, y: 10)), nil, false),
            (ev(2, 1, .moved, inks: false, pencilDown: true, at: CGPoint(x: 600, y: 400)), nil, true),
        ])
        XCTAssertEqual(steps.map(\.0), [.pan(CGSize(width: 20, height: 0), base: CGSize(width: 5, height: 5), ended: false),
                                        .pan(CGSize(width: 20, height: 0), base: CGSize(width: 5, height: 5), ended: true),
                                        .inkBegan])
    }

    func testAFingerNeverStartsWhileThePencilIsDown() {
        var r = R()
        let steps = run(&r, [
            (ev(2, 1, .began, inks: false, pencilDown: true, at: CGPoint(x: 400, y: 400)), T.Hit(id: "a", part: .card), true),
            (ev(2, 1, .moved, inks: false, pencilDown: true, at: CGPoint(x: 460, y: 400)), nil, true),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 460, y: 400)), nil, true),
        ])
        XCTAssertTrue(steps.isEmpty, "\(steps)")
    }

    func testAnInkingBeginCancelsAHeldCard() {
        var r = R()
        let card = T.Hit(id: "a", part: .card)
        let steps = run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 400, y: 400)), card, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 420, y: 400)), nil, true),
            (ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 10, y: 10)), nil, false),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 430, y: 400)), nil, true),
        ])
        XCTAssertEqual(steps.map(\.0), [.card(card, CGSize(width: 20, height: 0), .changed), .card(card, .zero, .cancelled), .inkBegan])
    }

    func testASecondInkingTouchIsIgnored() {
        // A finger that inks on one zone while the Pencil writes on another (fingers draw).
        var r = R()
        let steps = run(&r, [
            (ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 10, y: 10)), nil, false),
            (ev(2, 1, .began, inks: true, pencilDown: true, at: CGPoint(x: 400, y: 400)), nil, false),
            (ev(2, 1, .moved, inks: true, pencilDown: true, at: CGPoint(x: 410, y: 400)), nil, false),
            (ev(1, 1, .moved, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 12, y: 10)), nil, false),
            (ev(2, 1, .ended, inks: true, pencilDown: true, at: CGPoint(x: 420, y: 400)), nil, false),
            (ev(1, 1, .ended, inks: true, pencil: true, at: CGPoint(x: 14, y: 10)), nil, false),
        ])
        XCTAssertEqual(inkPoints(steps), [CGPoint(x: 10, y: 10), CGPoint(x: 12, y: 10), CGPoint(x: 14, y: 10)])
    }

    func testALostEndIsClosedByTheNextBeginAndItsInkKept() {
        var r = R()
        let steps = run(&r, [
            (ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 10, y: 10)), nil, false),
            (ev(1, 1, .moved, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 20, y: 10)), nil, false),
            // No end came; the same catcher's next touch.
            (ev(1, 2, .began, inks: true, pencil: true, pencilDown: true, at: CGPoint(x: 50, y: 50)), nil, false),
            (ev(1, 1, .moved, inks: true, pencil: true, at: CGPoint(x: 30, y: 10)), nil, false),
            (ev(1, 2, .ended, inks: true, pencil: true, at: CGPoint(x: 60, y: 50)), nil, false),
        ])
        XCTAssertEqual(steps.map(\.0), [.inkBegan, .inkMoved, .closeInk, .inkBegan, .inkEnded], "the old stroke kept, the late point of it ignored")
        // A finger's lost end: the card goes back, nothing written.
        var f = R()
        let card = T.Hit(id: "a", part: .card)
        let more = run(&f, [
            (ev(3, 1, .began, inks: false, at: CGPoint(x: 0, y: 0)), card, true),
            (ev(3, 1, .moved, inks: false, at: CGPoint(x: 30, y: 0)), nil, true),
            (ev(3, 2, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
        ])
        XCTAssertEqual(more.map(\.0), [.card(card, CGSize(width: 30, height: 0), .changed), .card(card, .zero, .cancelled)])
        XCTAssertEqual(f.fingerPan?.token, R.Token(source: 3, seq: 2))
    }

    func testACardMovedAndBroughtBackIsAMoveNeverATap() {
        var r = R()
        let card = T.Hit(id: "a", part: .card)
        let steps = run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 106, y: 100)), nil, true),  // under 10: nothing yet
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 115, y: 100)), nil, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 102, y: 100)), nil, true),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 102, y: 100)), nil, true),
        ])
        XCTAssertEqual(steps.map(\.0), [.card(card, CGSize(width: 15, height: 0), .changed), .card(card, CGSize(width: 2, height: 0), .changed),
                                        .card(card, CGSize(width: 2, height: 0), .ended)])
    }

    func testATapOnACardUnderTenPointsIsATapAndTheGripTakesAtFour() {
        var r = R()
        let card = T.Hit(id: "a", part: .card)
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 106, y: 100)), nil, true),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 106, y: 100)), nil, true),
        ]).map(\.0), [.tap], "a 6 pt jitter on a card is a tap (the writing moves there)")
        let grip = T.Hit(id: "a", part: .grip)
        XCTAssertEqual(run(&r, [
            (ev(2, 2, .began, inks: false, at: CGPoint(x: 100, y: 100)), grip, true),
            (ev(2, 2, .moved, inks: false, at: CGPoint(x: 105, y: 100)), nil, true),
            (ev(2, 2, .ended, inks: false, at: CGPoint(x: 105, y: 100)), nil, true),
        ]).map(\.0), [.card(grip, CGSize(width: 5, height: 0), .changed), .card(grip, CGSize(width: 5, height: 0), .ended)])
    }

    func testOffACardTheFourPointTapLineAndThePanStay() {
        var r = R()
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 103, y: 100)), nil, true),
        ]).map(\.0), [.tap])
        XCTAssertEqual(run(&r, [
            (ev(2, 2, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
            (ev(2, 2, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, true),
            (ev(2, 2, .ended, inks: false, at: CGPoint(x: 130, y: 100)), nil, true),
        ]).map(\.0), [.pan(CGSize(width: 20, height: 0), base: CGSize(width: 5, height: 5), ended: false),
                      .pan(CGSize(width: 30, height: 0), base: CGSize(width: 5, height: 5), ended: true)])
    }

    func testARefusedCardPansAndATakenOneIsPutBackByAPalm() {
        var r = R()
        let card = T.Hit(id: "a", part: .card)
        // Refused before it moved (a palm grown past 30): the touch pans, as today.
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, false),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 130, y: 100)), nil, false),
        ]).map(\.0), [.pan(CGSize(width: 20, height: 0), base: CGSize(width: 5, height: 5), ended: false),
                      .pan(CGSize(width: 30, height: 0), base: CGSize(width: 5, height: 5), ended: true)])
        // Refused at touch-down: no card at all.
        XCTAssertEqual(run(&r, [
            (ev(2, 2, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, false),
            (ev(2, 2, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, true),
        ]).map(\.0), [.pan(CGSize(width: 20, height: 0), base: CGSize(width: 5, height: 5), ended: false)])
        _ = r.cancelFinger()
        // Taken, then a second finger or a palm: the card goes back and nothing follows.
        XCTAssertEqual(run(&r, [
            (ev(2, 3, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
            (ev(2, 3, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, true),
            (ev(2, 3, .moved, inks: false, at: CGPoint(x: 140, y: 100)), nil, false),
            (ev(2, 3, .moved, inks: false, at: CGPoint(x: 160, y: 100)), nil, true),
            (ev(2, 3, .ended, inks: false, at: CGPoint(x: 160, y: 100)), nil, true),
        ]).map(\.0), [.card(card, CGSize(width: 20, height: 0), .changed), .card(card, .zero, .cancelled)])
    }

    func testASystemCancelOrAPencilAtTheLiftPutsTheCardBack() {
        var r = R()
        let card = T.Hit(id: "a", part: .card)
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, true),
            (ev(2, 1, .cancelled, inks: false, at: CGPoint(x: 120, y: 100)), nil, true),
        ]).map(\.0).last, .card(card, .zero, .cancelled), "put back: a cancel carries no move, however it comes")
        XCTAssertEqual(run(&r, [
            (ev(2, 2, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
            (ev(2, 2, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, true),
            (ev(2, 2, .ended, inks: false, pencilDown: true, at: CGPoint(x: 120, y: 100)), nil, true),
        ]).map(\.0).last, .card(card, .zero, .cancelled))
    }

    func testAPencilTouchDownElsewhereCancelsAHeldCard() {
        // The Pencil on the canvas (the clock's touch-down) never reaches a catcher: `cancelFinger`.
        var r = R()
        let card = T.Hit(id: "a", part: .card)
        _ = run(&r, [(ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), card, true),
                     (ev(2, 1, .moved, inks: false, at: CGPoint(x: 120, y: 100)), nil, true)])
        XCTAssertEqual(r.cancelFinger(), [.card(card, .zero, .cancelled)])
        XCTAssertTrue(run(&r, [(ev(2, 1, .ended, inks: false, at: CGPoint(x: 130, y: 100)), nil, true)]).isEmpty, "its lift writes nothing")
        XCTAssertEqual(r.cancelFinger(), [])
    }

    func testTheMacsDragsEachCloseTheOneBefore() {
        // The Mac sends a new token per drag from one source: a lost end is closed, the ink kept.
        var r = R()
        let steps = run(&r, [
            (ev(-1, 1, .began, inks: true), nil, false),
            (ev(-1, 2, .began, inks: true), nil, false),
            (ev(-1, 2, .ended, inks: true), nil, false),
        ])
        XCTAssertEqual(steps.map(\.0), [.inkBegan, .closeInk, .inkBegan, .inkEnded])
    }

    // MARK: Review 2026-12-10

    func testThePagesObjectOnTopCountsOnlyAtTouchDown() {
        // A card taken, then dragged across a text box, photo, verse card, tape, lasso box or loop: it keeps going.
        XCTAssertFalse(T.mayTake(fingers: 1, pencilDown: false, radius: 8, hovering: false, lastPencilAt: nil, now: 100,
                                 boardMoving: false, objectOnTop: true, down: true), "an object under the touch-down keeps the finger")
        XCTAssertTrue(T.mayTake(fingers: 1, pencilDown: false, radius: 8, hovering: false, lastPencilAt: nil, now: 100,
                                boardMoving: false, objectOnTop: true, down: false), "passing over one later never puts the card back")
        XCTAssertFalse(T.mayTake(fingers: 1, pencilDown: true, radius: 8, hovering: false, lastPencilAt: nil, now: 100,
                                 boardMoving: false, objectOnTop: false, down: false), "the Pencil is still checked on every move")
        XCTAssertFalse(T.mayTake(fingers: 1, pencilDown: false, radius: 60, hovering: false, lastPencilAt: nil, now: 100,
                                 boardMoving: false, objectOnTop: false, down: false), "and a palm")
        XCTAssertFalse(T.mayTake(fingers: 1, pencilDown: false, radius: 8, hovering: true, lastPencilAt: nil, now: 100,
                                 boardMoving: false, objectOnTop: false, down: false), "and hover")
    }

    func testAPalmThenThePencilOnOneCatcherFollowsThePencil() {
        var c = CatcherTouches()
        let palm = 1, pencil = 2
        XCTAssertEqual(c.began([(palm, .finger)], fingerInks: false), [.init(phase: .began, touch: palm, seq: 1, inks: false)])
        XCTAssertEqual(c.began([(pencil, .pencil)], fingerInks: false), [
            .init(phase: .cancelled, touch: palm, seq: 1, inks: false),
            .init(phase: .began, touch: pencil, seq: 2, inks: true),
        ], "the palm's touch ends under its own number, the Pencil's begins")
        XCTAssertEqual(c.moved(palm), [], "the palm's points never join the stroke")
        XCTAssertEqual(c.moved(pencil), [.init(phase: .moved, touch: pencil, seq: 2, inks: true)])
        XCTAssertEqual(c.ended(palm, cancelled: false), [])
        XCTAssertEqual(c.ended(pencil, cancelled: false), [.init(phase: .ended, touch: pencil, seq: 2, inks: true)])
        XCTAssertEqual(c.began([(3, .pencil)], fingerInks: false), [.init(phase: .began, touch: 3, seq: 3, inks: true)],
                       "the next stroke, the palm still resting")
    }

    func testAPalmAndThePencilTogetherIsThePencil() {
        var c = CatcherTouches()
        XCTAssertEqual(c.began([(1, .finger), (2, .pencil)], fingerInks: false), [.init(phase: .began, touch: 2, seq: 1, inks: true)])
        XCTAssertEqual(c.moved(1), [])
    }

    func testAnythingElseLandingWhileATouchIsFollowedIsIgnored() {
        var c = CatcherTouches()
        _ = c.began([(1, .pencil)], fingerInks: false)
        XCTAssertEqual(c.began([(2, .finger)], fingerInks: false), [], "a palm after the Pencil")
        XCTAssertEqual(c.began([(3, .pencil)], fingerInks: false), [], "a second Pencil contact")
        var f = CatcherTouches()
        _ = f.began([(1, .finger)], fingerInks: true)
        XCTAssertEqual(f.began([(2, .finger)], fingerInks: true), [], "a second finger")
        XCTAssertEqual(f.reset(), [.init(phase: .cancelled, touch: 1, seq: 1, inks: true)], "a reset ends the followed touch")
        XCTAssertEqual(f.reset(), [])
        XCTAssertEqual(f.ended(1, cancelled: true), [])
    }

    func testAPalmThenThePencilOnOneCatcherThroughTheRouter() {
        // The catcher's touches to the board: the palm pans (fingers don't write), the Pencil's stroke is whole and only its own.
        var c = CatcherTouches(), r = R()
        var steps: [R.Step] = []
        func send(_ outs: [CatcherTouches.Out], pencil: Bool, at points: [Int: CGPoint]) {
            for o in outs {
                let e = R.Event(token: R.Token(source: 7, seq: o.seq), phase: o.phase, inks: o.inks, pencil: o.inks, pencilDown: pencil,
                                screen: points[o.touch] ?? .zero)
                steps += r.route(e, base: .zero, card: nil, mayTake: !pencil)
            }
        }
        send(c.began([(1, .finger)], fingerInks: false), pencil: false, at: [1: CGPoint(x: 100, y: 100)])
        send(c.moved(1), pencil: false, at: [1: CGPoint(x: 120, y: 100)])
        send(c.began([(2, .pencil)], fingerInks: false), pencil: true, at: [1: CGPoint(x: 120, y: 100), 2: CGPoint(x: 300, y: 300)])
        send(c.moved(1), pencil: true, at: [1: CGPoint(x: 140, y: 100)])
        send(c.moved(2), pencil: true, at: [2: CGPoint(x: 310, y: 300)])
        send(c.ended(2, cancelled: false), pencil: false, at: [2: CGPoint(x: 320, y: 300)])
        XCTAssertEqual(steps, [
            .pan(CGSize(width: 20, height: 0), base: .zero, ended: false),
            .pan(CGSize(width: 20, height: 0), base: .zero, ended: true),
            .inkBegan, .inkMoved, .inkEnded,
        ])
    }

    func testPencilHoverAnywhereOverTheBoard() {
        var h = BoardPencilHover()
        XCTAssertFalse(h.anywhere)
        h.catcher(1, true); h.canvas(9, false)
        XCTAssertTrue(h.anywhere, "a canvas end after a catcher's begin leaves the hover on")
        h.canvas(9, true); h.catcher(1, false)
        XCTAssertTrue(h.anywhere, "a catcher's end after the canvas's begin too")
        h.catcher(2, true); h.canvas(9, false); h.catcher(2, false)
        XCTAssertFalse(h.anywhere)
        h.catcher(3, false)
        XCTAssertFalse(h.anywhere, "an end never heard begin is harmless")
    }

    func testACanvasReplacedNeverClearsTheNewOnesHover() {
        // Writing moves to another zone: the new canvas appears, the Pencil over it, before the old one leaves.
        var h = BoardPencilHover()
        h.canvas(1, true); h.canvas(2, true); h.canvas(1, false)
        XCTAssertTrue(h.anywhere, "the old canvas leaving clears its own flag, never the new one's")
        h.canvas(2, false)
        XCTAssertFalse(h.anywhere, "both gone")
        // The canvas goes away with the Pencil over it and nothing replaces it (the board's tab closed).
        h.canvas(3, true); h.canvas(3, false)
        XCTAssertFalse(h.anywhere)
    }

    // MARK: Re-check 2026-12-12

    /// The board's touches as they reach it: each catcher's own `CatcherTouches`, all to one router, each event's
    /// `pencil` and `inks` from the touch's own kind (Draw with Finger on: a finger inks too).
    private struct Board {
        var fingerInks = true
        var catchers: [Int: CatcherTouches] = [:]
        var router = ZoneTouchRouter()
        var kinds: [Int: CatcherTouches.Kind] = [:]
        var at: [Int: CGPoint] = [:]
        var steps: [(step: ZoneTouchRouter.Step, at: CGPoint)] = []

        mutating func send(_ outs: [CatcherTouches.Out], _ catcher: Int) {
            for o in outs {
                let e = ZoneTouchRouter.Event(token: .init(source: catcher, seq: o.seq), phase: o.phase, inks: o.inks,
                                              pencil: kinds[o.touch] == .pencil, pencilDown: kinds.values.contains(.pencil), screen: at[o.touch] ?? .zero)
                steps += router.route(e).map { ($0, e.screen) }
            }
        }
        mutating func down(_ touch: Int, _ kind: CatcherTouches.Kind, on catcher: Int, _ p: CGPoint) {
            kinds[touch] = kind; at[touch] = p
            let outs = catchers[catcher, default: CatcherTouches()].began([(touch, kind)], fingerInks: fingerInks)
            send(outs, catcher)
        }
        mutating func move(_ touch: Int, on catcher: Int, _ p: CGPoint) {
            at[touch] = p
            let outs = catchers[catcher, default: CatcherTouches()].moved(touch)
            send(outs, catcher)
        }
        mutating func up(_ touch: Int, on catcher: Int, _ p: CGPoint, cancelled: Bool = false) {
            at[touch] = p
            kinds[touch] = nil
            let was: CatcherTouches.Kind = touch >= 100 ? .pencil : .finger
            let outs = catchers[catcher, default: CatcherTouches()].ended(touch, cancelled: cancelled)
            for o in outs {
                let e = ZoneTouchRouter.Event(token: .init(source: catcher, seq: o.seq), phase: o.phase, inks: o.inks, pencil: was == .pencil,
                                              pencilDown: kinds.values.contains(.pencil), screen: p)
                steps += router.route(e).map { ($0, e.screen) }
            }
        }
    }

    /// The steps between the Pencil's begin and its end, none of which may move the writing (`inkEnded`, `closeInk` and
    /// `tap` do), and the Pencil's own points.
    private func pencilsStroke(_ b: Board, from p: CGPoint, file: StaticString = #filePath, line: UInt = #line) -> [CGPoint] {
        guard let began = b.steps.firstIndex(where: { $0.step == .inkBegan && $0.at == p }) else {
            XCTFail("the Pencil's stroke never began: \(b.steps)", file: file, line: line); return []
        }
        let rest = b.steps[began...]
        guard let end = rest.firstIndex(where: { $0.step == .inkEnded }) else { XCTFail("it never ended: \(b.steps)", file: file, line: line); return [] }
        for s in rest[began..<end].dropFirst() { XCTAssertEqual(s.step, .inkMoved, "nothing but the Pencil's points while it writes", file: file, line: line) }
        return rest[began...end].map(\.at)
    }

    func testDrawWithFinger_APalmOnOneZoneThenThePencilOnAnother_ThePencilsStrokeIsWhole() {
        var b = Board()
        b.down(1, .finger, on: 2, CGPoint(x: 400, y: 400))
        b.move(1, on: 2, CGPoint(x: 402, y: 400))
        b.down(100, .pencil, on: 1, CGPoint(x: 10, y: 10))
        b.move(1, on: 2, CGPoint(x: 410, y: 400))
        b.move(100, on: 1, CGPoint(x: 20, y: 12))
        b.up(1, on: 2, CGPoint(x: 412, y: 400))
        b.move(100, on: 1, CGPoint(x: 30, y: 14))
        b.up(100, on: 1, CGPoint(x: 40, y: 16))
        XCTAssertEqual(b.steps.map(\.step), [.inkBegan, .inkMoved, .setInkAside, .inkBegan, .inkMoved, .inkMoved, .inkEnded])
        XCTAssertEqual(pencilsStroke(b, from: CGPoint(x: 10, y: 10)), [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 12), CGPoint(x: 30, y: 14), CGPoint(x: 40, y: 16)])
        // The palm still resting, the next stroke is whole too.
        var c = Board()
        c.down(1, .finger, on: 2, CGPoint(x: 400, y: 400))
        for n in 0..<2 {
            let y = CGFloat(10 + n * 50)
            c.down(100 + n, .pencil, on: 1, CGPoint(x: 10, y: y))
            c.move(100 + n, on: 1, CGPoint(x: 20, y: y))
            c.up(100 + n, on: 1, CGPoint(x: 30, y: y))
            XCTAssertEqual(pencilsStroke(c, from: CGPoint(x: 10, y: y)).count, 3)
        }
    }

    func testDrawWithFinger_APalmThenThePencilOnOneZone_NothingMovesTheWritingUnderThePencil() {
        var b = Board()
        b.down(1, .finger, on: 1, CGPoint(x: 400, y: 400))
        b.move(1, on: 1, CGPoint(x: 430, y: 400))
        b.down(100, .pencil, on: 1, CGPoint(x: 10, y: 10))
        b.move(1, on: 1, CGPoint(x: 440, y: 400))
        b.move(100, on: 1, CGPoint(x: 20, y: 12))
        b.up(1, on: 1, CGPoint(x: 450, y: 400))
        b.move(100, on: 1, CGPoint(x: 30, y: 14))
        b.up(100, on: 1, CGPoint(x: 40, y: 16))
        XCTAssertEqual(b.steps.map(\.step), [.inkBegan, .inkMoved, .setInkAside, .inkBegan, .inkMoved, .inkMoved, .inkEnded])
        XCTAssertEqual(pencilsStroke(b, from: CGPoint(x: 10, y: 10)), [CGPoint(x: 10, y: 10), CGPoint(x: 20, y: 12), CGPoint(x: 30, y: 14), CGPoint(x: 40, y: 16)])
    }

    func testAPalmTheSystemCancelsMovesTheWritingOnlyWithNoPencilDown() {
        var b = Board()
        b.down(1, .finger, on: 2, CGPoint(x: 400, y: 400))
        b.move(1, on: 2, CGPoint(x: 430, y: 400))
        b.up(1, on: 2, CGPoint(x: 430, y: 400), cancelled: true)
        XCTAssertEqual(b.steps.map(\.step), [.inkBegan, .inkMoved, .inkEnded], "no Pencil: its ink kept as before")
        // The Pencil down on the canvas (no catcher hears it) as iPadOS takes the palm back.
        var c = Board()
        c.down(1, .finger, on: 2, CGPoint(x: 400, y: 400))
        c.kinds[100] = .pencil
        c.up(1, on: 2, CGPoint(x: 400, y: 400), cancelled: true)
        XCTAssertEqual(c.steps.map(\.step), [.inkBegan, .setInkAside])
        XCTAssertNil(c.router.ink)
    }

    func testDrawWithFinger_ThePencilFirstThenAFingerStaysAsItWas() {
        var b = Board()
        b.down(100, .pencil, on: 1, CGPoint(x: 10, y: 10))
        b.down(1, .finger, on: 2, CGPoint(x: 400, y: 400))
        b.move(1, on: 2, CGPoint(x: 440, y: 400))
        b.move(100, on: 1, CGPoint(x: 20, y: 10))
        b.up(1, on: 2, CGPoint(x: 440, y: 400))
        b.up(100, on: 1, CGPoint(x: 30, y: 10))
        XCTAssertEqual(b.steps.map(\.step), [.inkBegan, .inkMoved, .inkEnded])
    }

    private let base = CGSize(width: 5, height: 5)

    func testAJitteredTapClosesThePanItOpened() {
        var r = R()
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 102, y: 100)), nil, true),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 102, y: 100)), nil, true),
        ]).map(\.0), [.pan(CGSize(width: 2, height: 0), base: base, ended: false), .pan(.zero, base: base, ended: true), .tap])
        // Lifted exactly where it touched down.
        XCTAssertEqual(run(&r, [
            (ev(2, 2, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
            (ev(2, 2, .moved, inks: false, at: CGPoint(x: 102, y: 100)), nil, true),
            (ev(2, 2, .ended, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
        ]).map(\.0), [.pan(CGSize(width: 2, height: 0), base: base, ended: false), .pan(.zero, base: base, ended: true), .tap])
    }

    func testAPanThatGoesFarAndComesBackIsClosed() {
        var r = R()
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 220, y: 100)), nil, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 101, y: 100)), nil, true),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 101, y: 100)), nil, true),
        ]).map(\.0), [.pan(CGSize(width: 120, height: 0), base: base, ended: false), .pan(CGSize(width: 1, height: 0), base: base, ended: false),
                      .pan(.zero, base: base, ended: true), .tap], "a tap still, as on main")
    }

    func testARefusedCardsJitterIsClosedToo() {
        var r = R()
        XCTAssertEqual(run(&r, [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), T.Hit(id: "a", part: .card), true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 102, y: 100)), nil, false),
            (ev(2, 1, .ended, inks: false, at: CGPoint(x: 102, y: 100)), nil, false),
        ]).map(\.0), [.pan(CGSize(width: 2, height: 0), base: base, ended: false), .pan(.zero, base: base, ended: true), .tap])
    }

    /// Cancelled, or let go of as the Pencil lands: closed with no tap.
    func testAJitteredPalmLetGoOfClosesItsPan() {
        let open = R.Step.pan(CGSize(width: 2, height: 0), base: base, ended: false)
        let closed = R.Step.pan(.zero, base: base, ended: true)
        var r = R()
        let touch: [(R.Event, T.Hit?, Bool)] = [
            (ev(2, 1, .began, inks: false, at: CGPoint(x: 100, y: 100)), nil, true),
            (ev(2, 1, .moved, inks: false, at: CGPoint(x: 102, y: 100)), nil, true),
        ]
        XCTAssertEqual(run(&r, touch + [(ev(2, 1, .cancelled, inks: false, at: CGPoint(x: 102, y: 100)), nil, true)]).map(\.0), [open, closed], "no tap")
        XCTAssertEqual(run(&r, touch + [(ev(1, 1, .began, inks: true, pencil: true, pencilDown: true, at: .zero), nil, false)]).map(\.0), [open, closed, .inkBegan])
        var f = R()
        XCTAssertEqual(run(&f, touch).map(\.0), [open])
        XCTAssertEqual(f.cancelFinger(), [closed])
        // One that never moved opened nothing.
        _ = run(&f, [(ev(2, 2, .began, inks: false, at: .zero), nil, true)])
        XCTAssertEqual(f.cancelFinger(), [])
    }
}
