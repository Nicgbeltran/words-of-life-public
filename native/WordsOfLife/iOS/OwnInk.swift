import PencilKit
import UIKit

/// The pens PencilKit can't draw as GoodNotes does, drawn by the app on the iPad (decision 79): the
/// brush pen, a dashed or dotted line, a pen with its own Pressure Sensitivity or Stroke
/// Stabilization, the highlighter's Draw in Straight Line. While one is in hand PencilKit's own
/// drawing is off (as for the lasso); this gesture takes the Pencil (and a finger where fingers
/// write), PenInk makes the stroke from the touches, InkPreview draws it as it's written (the
/// dashes, the brush's swell, the line trailing the pen), and when the Pencil lifts it goes onto
/// the page as PencilKit strokes, one step to undo (CanvasTools.addOwnStroke). Draw and hold still
/// makes a shape: CanvasTools.snap drops the stroke here and puts the shape in.
@MainActor
final class OwnInk {
    let gesture = InkGesture()
    let preview = InkPreview()
    var tools = DrawingTools()
    /// The page's units under a point of the canvas, and its zoom.
    var units: (CGPoint) -> CGPoint = { $0 }
    var zoom: () -> CGFloat = { 1 }
    /// Writing began (typing in a text box ends), and the stroke is done.
    var began: () -> Void = {}
    var commit: (DrawingData.Stroke) -> Void = { _ in }
    private var ink: PenInk?

    init() {
        gesture.isEnabled = false
        gesture.touched = { [weak self] touch, event, state in self?.touched(touch, event, state) }
    }

    /// The stroke being written is dropped (a held shape takes its place).
    func drop() {
        ink = nil
        preview.show(nil, predicted: [])
    }

    private func touched(_ touch: UITouch, _ event: UIEvent?, _ state: UIGestureRecognizer.State) {
        guard let view = gesture.view else { return }
        let pressured = touch.type == .pencil
        func add(_ t: UITouch) {
            let p = units(t.location(in: view))
            ink?.add(x: Double(p.x), y: Double(p.y), pressure: pressured ? min(1, Double(t.force / PencilConversion.fullForce)) : nil,
                     time: t.timestamp)
        }
        switch state {
        case .began:
            began()
            var pen = PenInk(tools: tools, pressure: pressured)
            pen.leastStep = 0.8 / max(1, Double(zoom()))
            ink = pen
            for t in event?.coalescedTouches(for: touch) ?? [touch] { add(t) }
        case .changed:
            guard ink != nil else { return }
            for t in event?.coalescedTouches(for: touch) ?? [touch] { add(t) }
        case .ended:
            guard let pen = ink else { return }
            ink = nil
            preview.show(nil, predicted: [])
            let stroke = pen.finished()
            if !stroke.points.isEmpty { commit(stroke) }
            return
        default:
            ink = nil
            preview.show(nil, predicted: [])
            return
        }
        guard let pen = ink else { return }
        // Where the Pencil is about to be, drawn ahead (as PencilKit does), when the line follows it exactly.
        var ahead: [[Double]] = []
        if pen.stabilization == 0, !pen.straight {
            for t in event?.predictedTouches(for: touch) ?? [] {
                let p = units(t.location(in: view))
                ahead.append([Double(p.x), Double(p.y), pen.stroke.points.last?[2] ?? 0.5])
            }
        }
        preview.show(pen.stroke, predicted: ahead)
    }
}

/// Starts as soon as one touch lands, and hands each touch on with its event (for the coalesced
/// and predicted touches).
final class InkGesture: UIGestureRecognizer {
    var touched: ((UITouch, UIEvent?, UIGestureRecognizer.State) -> Void)?
    private weak var tracking: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // A second finger (a pinch, a two-finger tap to undo): the stroke so far is let go.
        if let touch = tracking {
            touched?(touch, event, .cancelled)
            state = .cancelled
            return
        }
        guard touches.count == 1, numberOfTouches == 1, let touch = touches.first else {
            state = .failed
            return
        }
        tracking = touch
        state = .began
        touched?(touch, event, .began)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracking, touches.contains(touch), state == .began || state == .changed else { return }
        state = .changed
        touched?(touch, event, .changed)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = tracking, touches.contains(touch) else { return }
        if state == .possible { state = .failed; return }
        touched?(touch, event, .ended)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = tracking { touched?(touch, event, .cancelled) }
        state = .cancelled
    }

    override func reset() {
        tracking = nil
        super.reset()
    }
}

/// The stroke being written, drawn over the page in the format's look (StrokeArt), in the colour
/// PencilKit will draw it (its own dark-paper colour too). Only the part that changed is redrawn.
final class InkPreview: UIView {
    private var stroke: DrawingData.Stroke?
    private var predicted: [[Double]] = []
    /// The page's units to this view's points.
    var place: () -> CGAffineTransform = { .identity }
    private var shownTail: CGRect = .null

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ stroke: DrawingData.Stroke?, predicted: [[Double]]) {
        let before = self.stroke
        self.stroke = stroke
        self.predicted = predicted
        guard let stroke else {
            if before != nil { setNeedsDisplay() }
            shownTail = .null
            return
        }
        // A straight line, a new stroke or the stroke's colour changing: all of it; else its newest
        // part (and where the predicted points were).
        let t = place()
        let reach = CGFloat(DrawingFormat.penWidth(tool: stroke.tool, size: stroke.size, pressure: 1)) / 2 + 3
        func bounds(_ points: [[Double]]) -> CGRect {
            points.reduce(CGRect.null) { $0.union(CGRect(x: $1[0], y: $1[1], width: 0, height: 0)) }.insetBy(dx: -reach, dy: -reach).applying(t)
        }
        let tail = bounds(Array(stroke.points.suffix(4)) + predicted)
        if before == nil || before?.points.first != stroke.points.first || stroke.points.count <= 2 {
            setNeedsDisplay()
        } else {
            setNeedsDisplay(tail.union(shownTail).insetBy(dx: -2, dy: -2))
        }
        shownTail = tail
    }

    override func draw(_ rect: CGRect) {
        guard var stroke, let cg = UIGraphicsGetCurrentContext() else { return }
        stroke.points += predicted
        cg.clip(to: rect)
        cg.concatenate(place())
        let dark = traitCollection.userInterfaceStyle == .dark
        StrokeArt.draw(stroke, in: cg, hex: Self.shown(stroke.color, dark: dark), dark: dark)
    }

    /// The colour PencilKit shows an ink in on this paper: as chosen on light paper, its own
    /// lighter shade on dark.
    static func shown(_ color: String, dark: Bool) -> String {
        guard dark else { return DrawingFormat.shades(color).light }
        let converted = PKInkingTool.convertColor(PencilConversion.inkColor(color), from: .light, to: .dark)
        let (r, g, b) = PencilConversion.rgb(converted)
        return PencilConversion.hex(r, g, b)
    }
}
