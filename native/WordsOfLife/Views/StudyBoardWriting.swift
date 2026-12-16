import SwiftUI

/// The study board hosting the drawing box (lane study-board-zones, slice 1; Model/BoardWriting.swift).
/// The box keeps its own head and tools along the board's top; its canvas is laid over the zone being
/// written in, the zone's own size at the board's zoom (`DrawingController.boardFit`), or over the
/// board's view for the open area (Book notes), see-through so the zones and cards show under it. What
/// the board lays over the canvas (the other zones, to move the writing there) comes in `over`.
struct BoardBoxHost {
    /// Where the canvas stands, in the board's coordinate space (`space`).
    var frame: CGRect
    /// The page width that fills the canvas (a zone's width; the board's view in units for Book notes).
    var fit: Double
    /// Book notes: the canvas has no paper or desk of its own, so the board shows under it.
    var seeThrough: Bool
    /// The board's coordinate space.
    var space: String
    /// Laid over the canvas, in the board's coordinate space, given the part of the board the box's bars leave
    /// showing (its catchers kept to it, so none takes a touch meant for the bars).
    var over: (CGRect) -> AnyView
    /// Add room on a zone's page (lane study-board-zones; every side, as in the box): the zone's frame grows with
    /// it, above and on the left by moving its corner, so its ink stays where it is on the board. Width and
    /// height added, in units. False: the zone couldn't grow that way, and the page mustn't either (its ink
    /// would move on the board).
    var roomAdded: ((DrawingFormat.Side, Double, Double) -> Bool)? = nil
    /// Why room can't be added on a side (the zone at the board's edge, or as big as a zone can be), or nil: the
    /// box's Add Room item is off with this said.
    var roomRefusal: ((DrawingFormat.Side, Double, Double) -> String?)? = nil
    /// A finger's drag on the zone's canvas pans the board (`DrawingController.boardPanBy`); nil for Book notes.
    var panBy: ((CGSize, Bool) -> Void)? = nil
    /// Book notes: a finger's tap on its canvas that meant nothing else there (no text, tape, card or lasso), at a
    /// page point, which is a board point (lane board-add-verses: the landing point). Nil for a zone.
    var tapped: ((CGPoint) -> Void)? = nil
    /// Book notes with fingers that scroll (lane board-finger-cards): the card or grip under a point in the board's view,
    /// a finger's drag of it (screen points so far, and how it stands), and putting back a card a finger holds through
    /// another zone's catcher. Nil for a zone, whose paper hides the cards (`DrawingController.boardCardAt`).
    var cardAt: ((CGPoint) -> BoardCardTouch.Hit?)? = nil
    var cardDragged: ((BoardCardTouch.Hit, CGSize, BoardCardTouch.Phase) -> Void)? = nil
    /// Puts back a card held through another zone's catcher (both kinds of box: the Pencil's touch-down on the canvas).
    var cardCancel: (() -> Void)? = nil
    /// The Pencil lifted from the canvas: the board keeps what fingers drew meanwhile (`DrawingController.boardPencilLifted`).
    var pencilLifted: (() -> Void)? = nil

    static let space = "studyBoard.space"
}

private struct BoardBoxHostKey: EnvironmentKey {
    static let defaultValue: BoardBoxHost? = nil
}

extension EnvironmentValues {
    /// Set by the study board around the box it hosts.
    var boardBoxHost: BoardBoxHost? {
        get { self[BoardBoxHostKey.self] }
        set { self[BoardBoxHostKey.self] = newValue }
    }
}

/// The board's line while the one drawing box is open elsewhere: where, and Write Here Instead.
struct BoardBoxElsewhere: View {
    let name: String
    let writeHere: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil.tip.crop.circle")
            Text("Writing in \(name)")
                .lineLimit(1)
            Button("Write Here Instead", action: writeHere)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("studyBoard.writeHereInstead")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.window, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studyBoard.boxElsewhere")
    }
}

/// A touch where the board's writing isn't (another zone, or Book notes while a zone is written in): it
/// takes the writing there, and when it is a stroke of the pen in hand (the Pencil, a finger where fingers
/// draw, the Mac's mouse with the board's Pen on) its points too, so the first stroke there is kept as ink,
/// never dropped (lane study-board-zones, slice 1). Points are the catcher's own; `inks` says whether this
/// touch writes.
struct ZoneTouch {
    enum Phase { case began, moved, ended, cancelled }
    var phase: Phase
    var point: CGPoint
    /// The same point on the screen (the window's): the board may pan under a touch (Book notes' sheet settling
    /// its scroll), so a stroke follows the finger, not the moving catcher.
    var screen: CGPoint
    var inks: Bool
    /// Apple Pencil's pressure, 0…1; nil for a finger or the mouse.
    var pressure: Double?
    var time: TimeInterval
    /// Which touch this is (lane board-finger-cards): its catcher's recognizer and a number per touch (the Mac: one
    /// per drag), so the board shares touches out by touch (`ZoneTouchRouter`), never by one flag for every catcher.
    var token = ZoneTouchRouter.Token(source: 0, seq: 0)
    /// This touch is Apple Pencil; a Pencil is down anywhere in its event; the fingers still down in its event; and
    /// the contact's size (a palm's is large). Read on every phase.
    var pencil = false
    var pencilDown = false
    var fingers = 0
    var radius: CGFloat = 0
}

#if os(iOS)
/// The iPad's catcher: a plain view that hears its touches whole (with the Pencil's own coalesced points),
/// and knows the Pencil from a finger. `fingerInks`: fingers draw in the box now (Draw with Finger, or no
/// Pencil seen yet).
struct ZoneCatcher: UIViewRepresentable {
    var fingerInks: Bool
    /// Parts of the catcher (its own points) a zone above it covers: a touch there is that zone's, not this one's
    /// (data-safety S3: the topmost zone takes the stroke, the one being written in included).
    var covered: [CGRect] = []
    var touched: (ZoneTouch) -> Void

    final class Catcher: UIView {
        var covered: [CGRect] = []
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            if covered.contains(where: { $0.contains(point) }) { return false }
            return super.point(inside: point, with: event)
        }
        var fingerInks = false
        var touched: ((ZoneTouch) -> Void)?
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            // Every touch on it (review 2026-12-10): a palm resting first must never keep the Pencil off it. The Stroke
            // follows one touch, the Pencil first.
            isMultipleTouchEnabled = true
            addGestureRecognizer(Stroke(owner: self))
            // The Pencil hovering over this catcher (hover is hit-tested: the canvas never hears it here): no card for a palm.
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
            hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            addGestureRecognizer(hover)
        }
        required init?(coder: NSCoder) { fatalError() }
        @objc private func hovered(_ g: UIHoverGestureRecognizer) {
            BoardPencilHover.shared.catcher(ObjectIdentifier(self).hashValue, g.state == .began || g.state == .changed)
        }
        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil { BoardPencilHover.shared.catcher(ObjectIdentifier(self).hashValue, false) }
        }
    }

    /// The catcher's touch as a gesture that begins at once, as PencilKit's drawing does: a scroll view round the
    /// board (the Library page's) never takes it over partway and cuts the stroke short (a first stroke ended
    /// 40 units early in the UI test before it).
    final class Stroke: UIGestureRecognizer {
        weak var owner: Catcher?
        /// Which touch it follows (Model, unit-tested): one at a time, the Pencil first.
        private var followed = CatcherTouches()
        private weak var tracked: UITouch?
        /// This recognizer, among every catcher's (lane board-finger-cards).
        @MainActor private static var sources = 0
        private let source: Int
        init(owner: Catcher) {
            self.owner = owner
            Self.sources += 1
            source = Self.sources
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            // Fingers and the Pencil both: by default UIKit hands a recognizer only touches of the first one's type until
            // it resets, so a resting palm would keep the Pencil from it (re-check 2026-12-12).
            requiresExclusiveTouchType = false
        }
        private func pressure(_ t: UITouch) -> Double? {
            t.type == .pencil && t.maximumPossibleForce > 0 ? Double(t.force / t.maximumPossibleForce) : nil
        }
        private func key(_ t: UITouch) -> Int { ObjectIdentifier(t).hashValue }
        /// The touch to the board, under its own number, with what its event holds: the Pencil down anywhere, the fingers
        /// still down (a touch that ended or was cancelled isn't counted) and the contact's size, read in the recognizer,
        /// where the touch's type is known (the N1 rule), on every phase.
        private func send(_ phase: ZoneTouch.Phase, _ t: UITouch, _ event: UIEvent?, seq: Int, inks: Bool) {
            guard let owner else { return }
            var touches: Set<UITouch> = [t]
            if let event, let all = event.allTouches { touches = all }
            let contacts = touches.map {
                BoardCardTouch.Contact(kind: $0.type == .pencil ? .pencil : .finger, live: $0.phase != .ended && $0.phase != .cancelled)
            }
            let live = BoardCardTouch.live(contacts)
            owner.touched?(ZoneTouch(phase: phase, point: t.location(in: owner), screen: t.location(in: nil), inks: inks, pressure: pressure(t),
                                     time: t.timestamp, token: ZoneTouchRouter.Token(source: source, seq: seq), pencil: t.type == .pencil,
                                     pencilDown: live.pencilDown, fingers: live.fingers, radius: t.majorRadius))
        }
        private func phase(_ p: ZoneTouchRouter.Event.Phase) -> ZoneTouch.Phase {
            switch p {
            case .began: .began
            case .moved: .moved
            case .ended: .ended
            case .cancelled: .cancelled
            }
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            let landed = Array(touches)
            let kinds = landed.map { (touch: key($0), kind: $0.type == .pencil ? CatcherTouches.Kind.pencil : .finger) }
            let outs = followed.began(kinds, fingerInks: owner?.fingerInks ?? false)
            guard !outs.isEmpty else { return }
            let before = tracked
            for o in outs {
                // The Pencil over a finger: the finger's touch is cancelled under its own number first (its pan ends, a card
                // it held goes back), then the Pencil's begins.
                guard let t = landed.first(where: { key($0) == o.touch }) ?? before.flatMap({ key($0) == o.touch ? $0 : nil }) else { continue }
                send(phase(o.phase), t, event, seq: o.seq, inks: o.inks)
                if o.phase == .began { tracked = t } else if tracked === t { tracked = nil }
            }
            state = state == .possible ? .began : .changed
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = tracked, touches.contains(t), let o = followed.moved(key(t)).first else { return }
            for c in event.coalescedTouches(for: t) ?? [t] { send(.moved, c, event, seq: o.seq, inks: o.inks) }
            state = .changed
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if let t = tracked, touches.contains(t) {
                tracked = nil
                for o in followed.ended(key(t), cancelled: false) { send(.ended, t, event, seq: o.seq, inks: o.inks) }
            }
            finish(touches, cancelled: false)
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            if let t = tracked, touches.contains(t) {
                tracked = nil
                // A touch the system took still keeps what was drawn: ended, not dropped.
                for o in followed.ended(key(t), cancelled: true) { send(.cancelled, t, event, seq: o.seq, inks: o.inks) }
            }
            finish(touches, cancelled: true)
        }
        /// The last touch on the catcher lifted: the gesture ends. While another rests (a palm), it stays under way, so the
        /// next Pencil stroke on this catcher is heard.
        private func finish(_ lifted: Set<UITouch>, cancelled: Bool) {
            if numberOfTouches <= lifted.count {
                state = state == .possible ? .failed : (cancelled ? .cancelled : .ended)
            } else if state != .possible {
                state = .changed
            }
        }
        /// A touch still followed when the recognizer is reset (its end lost) is sent as cancelled: its ink kept, a card
        /// it held put back, and the board's router never left holding a touch that never ends.
        override func reset() {
            let outs = followed.reset()
            if let t = tracked { for o in outs { send(.cancelled, t, nil, seq: o.seq, inks: o.inks) } }
            tracked = nil
            super.reset()
        }
    }
    func makeUIView(context: Context) -> Catcher { Catcher() }
    func updateUIView(_ view: Catcher, context: Context) {
        view.covered = covered
        view.fingerInks = fingerInks
        view.touched = touched
    }
}
#else
/// The Mac's catcher: the mouse, with the board's Pen on, always writes.
struct ZoneCatcher: View {
    var fingerInks: Bool
    /// Parts a zone above covers (see the iPad's).
    var covered: [CGRect] = []
    var touched: (ZoneTouch) -> Void
    @State private var down = false
    /// The drags counted (lane board-finger-cards): one pointer, so every Mac catcher is one source, the drag under
    /// way is always the last one, and a new drag closes one whose end never came.
    @MainActor private static var drags = 0

    var body: some View {
        Rectangle().fill(Color.clear)
            .contentShape(CatcherShape(covered: covered))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let now = ProcessInfo.processInfo.systemUptime
                    if !down {
                        down = true
                        Self.drags += 1
                        touched(ZoneTouch(phase: .began, point: value.startLocation, screen: value.startLocation, inks: true, pressure: nil, time: now,
                                          token: token(Self.drags)))
                    }
                    touched(ZoneTouch(phase: .moved, point: value.location,
                                      screen: CGPoint(x: value.startLocation.x + value.translation.width, y: value.startLocation.y + value.translation.height),
                                      inks: true, pressure: nil, time: now, token: token(Self.drags)))
                }
                .onEnded { value in
                    down = false
                    touched(ZoneTouch(phase: .ended, point: value.location,
                                      screen: CGPoint(x: value.startLocation.x + value.translation.width, y: value.startLocation.y + value.translation.height),
                                      inks: true, pressure: nil, time: ProcessInfo.processInfo.systemUptime, token: token(Self.drags)))
                })
    }

    private func token(_ n: Int) -> ZoneTouchRouter.Token { ZoneTouchRouter.Token(source: -1, seq: n) }
}
#endif

#if os(macOS)
/// The catcher's own rectangle with the parts zones above it cover taken out.
private struct CatcherShape: Shape {
    var covered: [CGRect]
    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        for c in covered { path = path.subtracting(Path(c)) }
        return path
    }
}
#endif

#if os(macOS)
/// The Mac's two-finger scroll (or a mouse wheel) over the study board pans it, with the Pen on or off, as a
/// scroll moves a sermon's page (lane board-fill-pan). The board's zones, catchers and Book notes' canvas lie over
/// its background in SwiftUI and AppKit views of their own, so no one view hears every scroll: a local monitor
/// takes the window's scroll events whose point lies in this view's frame (laid behind the board's view) and
/// hands on the rest.
struct BoardScrollMonitor: NSViewRepresentable {
    /// The scroll's distance in points, in the content's direction (natural scrolling already is).
    var scrolled: (CGSize) -> Void

    final class Watcher: NSView {
        var scrolled: ((CGSize) -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window, !self.isHiddenOrHasHiddenAncestor else { return event }
                let at = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(at) else { return event }
                // A sheet or menu over the board takes its own scrolls.
                guard window.attachedSheet == nil else { return event }
                let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
                let d = CGSize(width: event.scrollingDeltaX * k, height: event.scrollingDeltaY * k)
                guard d != .zero else { return nil }
                MainActor.assumeIsolated { self.scrolled?(d) }
                return nil
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }

    func makeNSView(context: Context) -> Watcher {
        let view = Watcher()
        view.scrolled = scrolled
        return view
    }

    func updateNSView(_ view: Watcher, context: Context) { view.scrolled = scrolled }
}
#endif
