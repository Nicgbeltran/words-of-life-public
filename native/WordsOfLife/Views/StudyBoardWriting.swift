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
            isMultipleTouchEnabled = false
            addGestureRecognizer(Stroke(owner: self))
        }
        required init?(coder: NSCoder) { fatalError() }
    }

    /// The catcher's touch as a gesture that begins at once, as PencilKit's drawing does: a scroll view round the
    /// board (the Library page's) never takes it over partway and cuts the stroke short (a first stroke ended
    /// 40 units early in the UI test before it).
    final class Stroke: UIGestureRecognizer {
        weak var owner: Catcher?
        private weak var tracking: UITouch?
        private var inks = false
        init(owner: Catcher) {
            self.owner = owner
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
        }
        private func pressure(_ t: UITouch) -> Double? {
            t.type == .pencil && t.maximumPossibleForce > 0 ? Double(t.force / t.maximumPossibleForce) : nil
        }
        private func send(_ phase: ZoneTouch.Phase, _ t: UITouch) {
            guard let owner else { return }
            owner.touched?(ZoneTouch(phase: phase, point: t.location(in: owner), screen: t.location(in: nil), inks: inks, pressure: pressure(t), time: t.timestamp))
        }
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard tracking == nil, let t = touches.first else { return }
            tracking = t
            inks = t.type == .pencil || (owner?.fingerInks ?? false)
            send(.began, t)
            state = .began
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = tracking, touches.contains(t) else { return }
            for c in event.coalescedTouches(for: t) ?? [t] { send(.moved, c) }
            state = .changed
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = tracking, touches.contains(t) else { return }
            tracking = nil
            send(.ended, t)
            state = .ended
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let t = tracking, touches.contains(t) else { return }
            tracking = nil
            // A touch the system took still keeps what was drawn: ended, not dropped.
            send(.cancelled, t)
            state = .cancelled
        }
        override func reset() { tracking = nil; super.reset() }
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

    var body: some View {
        Rectangle().fill(Color.clear)
            .contentShape(CatcherShape(covered: covered))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let now = ProcessInfo.processInfo.systemUptime
                    if !down {
                        down = true
                        touched(ZoneTouch(phase: .began, point: value.startLocation, screen: value.startLocation, inks: true, pressure: nil, time: now))
                    }
                    touched(ZoneTouch(phase: .moved, point: value.location,
                                      screen: CGPoint(x: value.startLocation.x + value.translation.width, y: value.startLocation.y + value.translation.height),
                                      inks: true, pressure: nil, time: now))
                }
                .onEnded { value in
                    down = false
                    touched(ZoneTouch(phase: .ended, point: value.location,
                                      screen: CGPoint(x: value.startLocation.x + value.translation.width, y: value.startLocation.y + value.translation.height),
                                      inks: true, pressure: nil, time: ProcessInfo.processInfo.systemUptime))
                })
    }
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
