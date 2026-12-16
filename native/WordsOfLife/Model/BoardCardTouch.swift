import CoreGraphics
import Foundation

/// Lane board-finger-cards (decision 265): with the Pen on, a lone fingertip moves a Study Board card and sizes it
/// by its corner grip on the iPad, while the Pencil keeps writing everywhere. Pure, so the Mac's logic suite checks
/// it: which card or grip lies under a point (`hit`), whether a touch may take one (`mayTake`, the one rule for both
/// routes), where a move puts a card (`moved`), and how the zone catchers' touches are shared out
/// (`ZoneTouchRouter`). The finger is told from the Pencil in a recognizer, never in a hit test (the N1 rule).
enum BoardCardTouch {
    enum Part: Equatable { case card, grip }
    struct Hit: Equatable {
        var id: String
        var part: Part
    }
    /// A finger's card drag as it goes: moving (written nowhere), lifted (written once), or put back (nothing written).
    enum Phase: Equatable { case changed, ended, cancelled }

    /// A card as drawn on the board's view, in drawing order: its body's frame only when the card is wholly in the
    /// view (as it takes touches with the Pen off), its grip's knob only where the grip shows (partly in view will do).
    struct Card: Equatable {
        var id: String
        var body: CGRect?
        var grip: CGRect?
    }

    /// How far a finger moves a card's body before it takes it, in screen points: a jittered tap (UIKit's own is about
    /// 10) never writes a move, as SwiftUI's drag with the Pen off.
    static let cardSlop: CGFloat = 10
    /// A grip is a knob he aims at: 4 points take it (the Pen-off grip's 3).
    static let gripSlop: CGFloat = 4
    /// Off a card, a finger lifted within this is a tap (the board's tap line, lane board-fill-pan).
    static let tapLine: CGFloat = 4
    /// A contact this wide or wider is a palm, not a fingertip (a starting value, checked on his iPad). iPadOS reports a
    /// contact's radius in steps of about 10.4 points (20.8, 31.3, 41.7, 52.1...): a fingertip is 20.8 to 41.7 (the
    /// simulator's finger 36), a palm's edge 52 and up. The pitch's 30 refused ordinary fingertips (31.3) and every
    /// simulated finger, so the line sits between a firm fingertip and a palm.
    static let palmRadius: CGFloat = 50
    /// No card for this long after the Pencil last touched: a palm sliding to the next line, not a finger.
    static let pencilQuiet: TimeInterval = 1
    /// A move smaller than this, in board units, writes nothing.
    static let leastMove: Double = 0.5

    /// How far a finger moves before it takes this part of a card.
    static func slop(_ part: Part) -> CGFloat { part == .grip ? gripSlop : cardSlop }

    /// A rectangle holding a point on any edge (`CGRect.contains` leaves out the far ones).
    static func holds(_ r: CGRect, _ p: CGPoint) -> Bool {
        p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
    }

    /// The card or grip under a point, as drawn: the last card first, and a card's grip before its own body (a grip is
    /// drawn right after its card and under every later card). Nothing in the zone being written in (`active`): its
    /// opaque paper hides the cards there, and a finger pans.
    static func hit(at point: CGPoint, in cards: [Card], writingIn active: CGRect? = nil) -> Hit? {
        if let active, holds(active, point) { return nil }
        for card in cards.reversed() {
            if let grip = card.grip, holds(grip, point) { return Hit(id: card.id, part: .grip) }
            if let body = card.body, holds(body, point) { return Hit(id: card.id, part: .card) }
        }
        return nil
    }

    /// A touch in the event: a finger or the Pencil, still down or not.
    struct Contact {
        enum Kind { case finger, pencil }
        var kind: Kind
        var live: Bool
    }

    /// The fingers still down and whether the Pencil is: a touch that ended or was cancelled isn't counted.
    static func live(_ contacts: [Contact]) -> (fingers: Int, pencilDown: Bool) {
        let down = contacts.filter(\.live)
        return (down.filter { $0.kind == .finger }.count, down.contains { $0.kind == .pencil })
    }

    /// The one rule, asked at touch-down, on every move and after a card is taken, on both routes: one fingertip, no
    /// Pencil down, hovering or lifted within a second, a contact under palm size, the board not sliding or zooming,
    /// and none of the page's own objects (a text box, photo, verse card, tape, lasso selection, held loop) on top.
    static func mayTake(fingers: Int, pencilDown: Bool, radius: CGFloat, hovering: Bool, lastPencilAt: TimeInterval?,
                        now: TimeInterval, boardMoving: Bool, objectOnTop: Bool, down: Bool = true) -> Bool {
        // The page's object on top counts only at touch-down (review 2026-12-10): a card dragged across a text box keeps going.
        guard fingers == 1, !pencilDown, radius < palmRadius, !hovering, !boardMoving, !(down && objectOnTop) else { return false }
        if let last = lastPencilAt, now - last < pencilQuiet { return false }
        return true
    }

    /// Where a drag of `drag` screen points at `zoom` puts a card centred at x, y, rounded to whole units; nil when it
    /// moved less than half a unit both ways (checked before rounding: 0.4 at 100.3 would round to 101 and write a row).
    static func moved(x: Double, y: Double, by drag: CGSize, zoom: CGFloat) -> (x: Double, y: Double)? {
        let z = Double(max(0.1, zoom))
        let dx = Double(drag.width) / z, dy = Double(drag.height) / z
        guard abs(dx) >= leastMove || abs(dy) >= leastMove else { return nil }
        return ((x + dx).rounded(), (y + dy).rounded())
    }
}

/// The zone catchers' touches, shared out by touch (lane board-finger-cards, the P3 ink fix). Each catcher's touch
/// carries a token (its recognizer, and a number per touch; the Mac's one per drag). One touch owns the ink, one finger
/// owns the pan or card: a finger's points never join a Pencil stroke, and a stroke begun while a palm rests on another
/// zone is kept whole. An inking begin (or the Pencil down) ends a held pan and puts a held card back; a finger begun
/// while ink is held or the Pencil is down gets nothing; a second inking touch is ignored, except that the Pencil takes
/// the ink over from a finger (a palm, Draw with Finger on), on any catcher; a new begin closes a held one of its kind
/// whose end never came (its ink kept, its card put back). A pan once opened is always closed.
struct ZoneTouchRouter {
    struct Token: Hashable {
        /// The catcher's recognizer (the Mac's catchers share one: one pointer).
        var source: Int
        /// Its touch, counted.
        var seq: Int
    }
    struct Event {
        enum Phase { case began, moved, ended, cancelled }
        var token: Token
        var phase: Phase
        /// This touch writes (the Pencil, a finger where fingers draw, the Mac's mouse with the Pen on).
        var inks: Bool
        /// This touch is Apple Pencil.
        var pencil: Bool
        /// A Pencil is down somewhere in the event.
        var pencilDown: Bool
        /// Where it is on the screen (the window's points).
        var screen: CGPoint
    }
    /// The finger held: where it touched down and last was, the board's pan then, the card it may take, and whether
    /// it took it (moved past the card's slop).
    struct Finger: Equatable {
        var token: Token
        var from: CGPoint
        var last: CGPoint
        var base: CGSize
        var card: BoardCardTouch.Hit?
        var moving = false
        /// A pan was opened for it (no slop off a card), so it is closed however the touch ends: one left open keeps the
        /// board "moving", and no finger takes a card then (re-check 2026-12-12).
        var panned = false
    }
    enum Step: Equatable {
        /// This touch's first stroke begins, gains a point, or ends and is kept.
        case inkBegan
        case inkMoved
        case inkEnded
        /// A held stroke whose end never came: finished and kept, before the new one begins.
        case closeInk
        /// A finger's stroke the Pencil took over from (a palm, Draw with Finger on): closed without moving the writing, so
        /// the Pencil's stroke, under way or about to begin, is never cut short. A real stroke is held and kept on its own
        /// zone's page when the Pencil lifts (`AppModel.keepBoardStrokesAside`); a smaller touch was a resting palm.
        case setInkAside
        /// The board's pan from where the finger touched down (`base` the pan then).
        case pan(CGSize, base: CGSize, ended: Bool)
        /// A card or grip following the finger, written once when it lifts, or put back.
        case card(BoardCardTouch.Hit, CGSize, BoardCardTouch.Phase)
        /// A finger's tap: the writing moves there (and, on Book notes, the landing point).
        case tap
    }
    private(set) var ink: Token?
    private var inkIsPencil = false
    private(set) var fingerPan: Finger?

    /// What one event does. `base` is the board's pan now (kept for a finger touching down); `card` the card under a
    /// finger touching down; `mayTake` the one rule's answer for this event (`BoardCardTouch.mayTake`).
    mutating func route(_ e: Event, base: CGSize = .zero, card: BoardCardTouch.Hit? = nil, mayTake: Bool = false) -> [Step] {
        switch e.phase {
        case .began:
            if e.inks {
                var steps = endFinger()
                if ink != nil, e.pencil, !inkIsPencil {
                    // A palm that touched first, on this catcher or another: the Pencil has the ink from here.
                    steps.append(.setInkAside)
                } else if let held = ink {
                    // The same catcher (or the one Pencil) again: the held touch lost its end. Anything else is a second
                    // inking touch, ignored.
                    guard held.source == e.token.source || (inkIsPencil && e.pencil) else { return steps }
                    steps.append(.closeInk)
                }
                ink = e.token
                inkIsPencil = e.pencil
                return steps + [.inkBegan]
            }
            guard ink == nil, !e.pencilDown else { return [] }
            let steps = endFinger()
            fingerPan = Finger(token: e.token, from: e.screen, last: e.screen, base: base, card: mayTake ? card : nil)
            return steps
        case .moved:
            if e.token == ink { return [.inkMoved] }
            guard var f = fingerPan, f.token == e.token else { return [] }
            if e.pencilDown { return endFinger() }
            f.last = e.screen
            let d = CGSize(width: e.screen.x - f.from.x, height: e.screen.y - f.from.y)
            if let c = f.card {
                if f.moving {
                    // Taken: a Pencil, a second finger or a palm puts it back, and nothing follows.
                    guard mayTake else { return endFinger() }
                    fingerPan = f
                    return [.card(c, d, .changed)]
                }
                if !mayTake {
                    // Refused before it moved: the touch pans, as it did before.
                    f.card = nil
                    f.panned = true
                    fingerPan = f
                    return [.pan(d, base: f.base, ended: false)]
                }
                guard hypot(d.width, d.height) >= BoardCardTouch.slop(c.part) else { fingerPan = f; return [] }
                f.moving = true
                fingerPan = f
                return [.card(c, d, .changed)]
            }
            f.panned = true
            fingerPan = f
            return [.pan(d, base: f.base, ended: false)]
        case .ended, .cancelled:
            if e.token == ink {
                ink = nil
                // A finger the system (or its catcher) took back because the Pencil is down: the writing mustn't move now.
                if e.phase == .cancelled, !e.pencil, e.pencilDown { return [.setInkAside] }
                return [.inkEnded]
            }
            guard let f = fingerPan, f.token == e.token else { return [] }
            fingerPan = nil
            let d = CGSize(width: e.screen.x - f.from.x, height: e.screen.y - f.from.y)
            let lifted = e.phase == .ended && !e.pencilDown
            if let c = f.card {
                // A card moved is never a tap; one that never moved is (under its slop).
                if f.moving { return lifted ? [.card(c, d, .ended)] : [.card(c, .zero, .cancelled)] }
                return lifted ? [.tap] : []
            }
            if hypot(d.width, d.height) < BoardCardTouch.tapLine { return closePan(f) + (lifted ? [.tap] : []) }
            return [.pan(d, base: f.base, ended: true)]
        }
    }

    /// The held finger let go of: a card put back (nothing written), a pan ended where it stood. For the Pencil's
    /// touch-down on the canvas, the writing moving and the box closing.
    mutating func cancelFinger() -> [Step] { endFinger() }

    private mutating func endFinger() -> [Step] {
        guard let f = fingerPan else { return [] }
        fingerPan = nil
        if let c = f.card { return f.moving ? [.card(c, .zero, .cancelled)] : [] }
        let d = CGSize(width: f.last.x - f.from.x, height: f.last.y - f.from.y)
        return hypot(d.width, d.height) < BoardCardTouch.tapLine ? closePan(f) : [.pan(d, base: f.base, ended: true)]
    }

    /// A touch that came to nothing puts the board back where it was, if it had opened a pan at all.
    private func closePan(_ f: Finger) -> [Step] { f.panned ? [.pan(.zero, base: f.base, ended: true)] : [] }
}

/// One zone catcher's touches (lane board-finger-cards, review 2026-12-10): which touch it follows. It hears every touch
/// on it (several at once), follows one, and prefers the Pencil: a Pencil landing while it follows a finger (a palm that
/// touched first) ends the finger's touch, cancelled under its own number (its pan ends, a card it held goes back), and
/// follows the Pencil, so the stroke is kept whole and is only the Pencil's points. A palm and the Pencil landing
/// together: the Pencil. Anything else landing while it follows a touch is ignored, and so are its moves and ends.
struct CatcherTouches {
    typealias Kind = BoardCardTouch.Contact.Kind
    struct Out: Equatable {
        var phase: ZoneTouchRouter.Event.Phase
        var touch: Int
        var seq: Int
        var inks: Bool
    }
    private(set) var tracking: (touch: Int, kind: Kind)?
    private(set) var seq = 0
    private(set) var inks = false

    /// Touches landing on the catcher: what the board hears.
    mutating func began(_ touches: [(touch: Int, kind: Kind)], fingerInks: Bool) -> [Out] {
        let pencil = touches.first { $0.kind == .pencil }
        if let held = tracking {
            guard held.kind == .finger, let pencil else { return [] }
            tracking = nil
            return [Out(phase: .cancelled, touch: held.touch, seq: seq, inks: inks)] + start(pencil, fingerInks: fingerInks)
        }
        guard let pick = pencil ?? touches.first else { return [] }
        return start(pick, fingerInks: fingerInks)
    }

    private mutating func start(_ t: (touch: Int, kind: Kind), fingerInks: Bool) -> [Out] {
        seq += 1
        tracking = t
        inks = t.kind == .pencil || fingerInks
        return [Out(phase: .began, touch: t.touch, seq: seq, inks: inks)]
    }

    mutating func moved(_ touch: Int) -> [Out] {
        guard tracking?.touch == touch else { return [] }
        return [Out(phase: .moved, touch: touch, seq: seq, inks: inks)]
    }

    mutating func ended(_ touch: Int, cancelled: Bool) -> [Out] {
        guard tracking?.touch == touch else { return [] }
        tracking = nil
        return [Out(phase: cancelled ? .cancelled : .ended, touch: touch, seq: seq, inks: inks)]
    }

    /// The recognizer reset with a touch still followed (its end lost): cancelled, its ink kept, a card it held put back.
    mutating func reset() -> [Out] {
        guard let held = tracking else { return [] }
        return ended(held.touch, cancelled: true)
    }
}

/// Whether Apple Pencil hovers anywhere over the board (lane board-finger-cards, review 2026-12-10): over Book notes'
/// canvas or over any zone catcher. Hover is hit-tested, so each view hears it only while the tip is over it; each keeps
/// its own flag here, so a canvas's end and a catcher's begin, in either order, never undo each other.
struct BoardPencilHover {
    private var canvases: Set<Int> = []
    private var catchers: Set<Int> = []
    /// By identity, and off when the view leaves its window: a canvas replaced by another never clears the new one's flag.
    mutating func canvas(_ id: Int, _ on: Bool) {
        if on { canvases.insert(id) } else { canvases.remove(id) }
    }
    mutating func catcher(_ id: Int, _ on: Bool) {
        if on { catchers.insert(id) } else { catchers.remove(id) }
    }
    var anywhere: Bool { !canvases.isEmpty || !catchers.isEmpty }
    @MainActor static var shared = BoardPencilHover()
}
