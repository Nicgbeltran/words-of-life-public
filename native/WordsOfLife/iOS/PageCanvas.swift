import PencilKit
import UIKit

/// The one PencilKit canvas on the Bible's page (lane N1, docs/lanes/n1-verse-blocks.md; decision
/// 105 before it): the pen (the ball pen) and the pencil write here exactly as they do on the
/// drawing box's page, the same tools at the same widths (the box's `PencilCanvas`, sized in the
/// format's units, a unit being a point of text at 18 points). The author, 2026-10-16: "They should be
/// the exact same level of quality."
///
/// It lies over what shows of the chapter and a screen either side, as wide as the text view: the
/// words, the margin lane and the room under verses alike. Until N1 the words had this sheet and the
/// lane, each margin section and each room their own canvas, each saving on its own after a pause.
/// Now every stroke is handed off the moment PencilKit has it (`onStrokes`) and the ink layer sends it
/// where it began (ScriptureInkLayer.route: ink on a word, a room, a margin section), to be kept
/// there at once; the canvas holds a stroke only while it's under the Pencil, so it follows the
/// chapter's scrolling. A finger never writes here (it scrolls and selects the text), except where a
/// finger draws (the ink bar's Draw with Finger while the bar shows, the debug run's stand-in Pencil). The brush, a pen with
/// its own feel or a dashed line, the highlighter and the eraser aren't PencilKit's: the ink layer's
/// own Pencil recognizer takes those.
///
/// The canvas is never the view a touch lands on: when UIKit hit-tests a new touch the event holds
/// no touches yet, so a hit test can't tell the Pencil from a finger (lane N1's counters: every
/// first touch came with none). From 0.81 to N1 the sheet's hit test asked for the touch's type,
/// found none and refused every touch, so PencilKit never wrote on the Bible and the ink layer's own
/// recognizer drew everything. PencilKit's drawing recognizer is moved onto the chapter's text view
/// instead (`attach(to:)`), behind a gate that is asked for each touch once its type and place are
/// known (`takes`); a finger it doesn't take reaches the text and the glosses as before.
@MainActor
final class PageCanvas: PKCanvasView {
    /// The Pencil started a stroke, at this point of the canvas (the touch the drawing took).
    var onBegin: (CGPoint?) -> Void = { _ in }
    /// Where the last touch the drawing took came down.
    private var lastTouchPoint: CGPoint?
    /// Strokes PencilKit finished and put into the drawing, in this canvas's points, each once.
    var onProgress: (CGPoint) -> Void = { _ in }
    var onStrokes: ([PKStroke]) -> Void = { _ in }
    /// Whether a touch of this type writes here now, at a point of this canvas (the layer's choice:
    /// the pen in hand is one of PencilKit's, and the Pencil writes on the Bible, the ink bar shows,
    /// or the point is in a room or the margin lane).
    var takes: (UITouch.TouchType, CGPoint) -> Bool = { _, _ in false }
    /// Whether a touch landed on a control that keeps it (the writing's fold, handle and menu).
    var onControl: (UIView?) -> Bool = { _ in false }
    /// A stroke is under way.
    private(set) var writing = false
    /// The Pencil lifted and PencilKit hasn't put the stroke into `drawing` yet: the canvas mustn't
    /// move (the stroke would be placed from where the canvas went), for half a second at most.
    private(set) var awaitingStroke = false
    private var awaitingSince = Date.distantPast
    /// Nothing waiting any more (the ink layer runs what waited for the stroke).
    var onIdle: () -> Void = {}
    /// The type of the last touch that wrote here (a finger's dot on a gloss is a tap, the Pencil's is ink).
    private(set) var lastTouchType: UITouch.TouchType = .pencil
    /// Strokes handed off but still on the canvas (taken off once no stroke is under way).
    private var handed: Set<Key> = []
    private var settingDrawing = false

    /// A stroke as PencilKit holds it: its moment and its points.
    private struct Key: Hashable {
        let made: Double
        let count: Int
        init(_ stroke: PKStroke) {
            made = stroke.path.creationDate.timeIntervalSinceReferenceDate
            count = stroke.path.count
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isScrollEnabled = false
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        drawingPolicy = .pencilOnly
        accessibilityIdentifier = "bibleInkCanvas"
        isAccessibilityElement = false
        delegate = watcher
        dropSelection()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// No touch lands on the canvas itself: its drawing recognizer, on the text view, takes the
    /// touches that write (`attach(to:)`); every other goes to the text (its scrolling, selecting,
    /// taps), the margin's glosses and the writing's controls.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }

    /// PencilKit's drawing recognizer on `view` (the chapter's text view), behind the gate. Asked
    /// again at each placing: PencilKit could take it back.
    func attach(to view: UIView) {
        let drawing = drawingGestureRecognizer
        if drawing.view !== view {
            view.addGestureRecognizer(drawing)
            drawing.removeTarget(self, action: #selector(drawingState(_:)))
            drawing.addTarget(self, action: #selector(drawingState(_:)))
        }
        if drawing.delegate !== gate {
            gate.original = drawing.delegate
            drawing.delegate = gate
        }
    }

    /// Whether the drawing recognizer takes this touch: one of the types and places the layer says
    /// write, not on a writing control.
    fileprivate func receives(_ touch: UITouch) -> Bool {
        guard !isHidden, isUserInteractionEnabled, superview != nil, !onControl(touch.view),
              takes(touch.type, touch.location(in: self)) else { return false }
        ReaderWork.count("canvasTouches")
        lastTouchType = touch.type
        lastTouchPoint = touch.location(in: self)
        return true
    }

    private lazy var gate = Gate(self)

    /// The accepted recognizer reports live Pencil coordinates as well as its lift.
    @objc private func drawingState(_ g: UIGestureRecognizer) {
        if g.state == .began || g.state == .changed { onProgress(g.location(in: self)) }
        #if DEBUG
        let names: [UIGestureRecognizer.State: String] = [.began: "Began", .changed: "Changed", .ended: "Ended", .cancelled: "Cancelled", .failed: "Failed"]
        if let name = names[g.state], g.state != .changed { ReaderWork.count("drawing" + name) }
        #endif
    }

    /// The drawing recognizer's delegate: asks the canvas first, then whatever delegate PencilKit
    /// gave it (every other call goes straight to that one).
    private final class Gate: NSObject, UIGestureRecognizerDelegate {
        weak var canvas: PageCanvas?
        weak var original: UIGestureRecognizerDelegate?
        init(_ canvas: PageCanvas) { self.canvas = canvas }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            MainActor.assumeIsolated {
                guard canvas?.receives(touch) == true else { return false }
                return original?.gestureRecognizer?(g, shouldReceive: touch) ?? true
            }
        }

        /// Every gesture in the chapter's text view (its selection, scrolling and taps, the glosses'
        /// SwiftUI column's) waits for a stroke the drawing took to fail. Otherwise a press and drag
        /// in the lane was the glosses' column's, which selected the verse instead of writing (lane
        /// N1's UI tests); the system's own gestures, on the window, are left alone. A touch the
        /// drawing refused never involves it.
        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            MainActor.assumeIsolated {
                if original?.gestureRecognizer?(g, shouldBeRequiredToFailBy: other) == true { return true }
                guard let page = g.view, let theirs = other.view else { return false }
                return theirs.isDescendant(of: page)
            }
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : nil
        }
    }

    /// PencilKit's own selection (its Select All / Insert Space menu on a long press) has no place on
    /// the Bible: the text's own selection is a finger's.
    func dropSelection() {
        var views: [UIView] = [self]
        while let view = views.popLast() {
            for interaction in view.interactions where NSStringFromClass(type(of: interaction)).contains("PKSelectionInteraction") {
                view.removeInteraction(interaction)
            }
            views += view.subviews
        }
    }

    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    /// The pen in hand, as the drawing box's page sets it (PencilCanvas.updateUIView): widths in the
    /// format's units, here a unit being `em / 18` points of the chapter.
    func use(_ pen: InkPen, em: CGFloat, fingers: Bool, dark: Bool) {
        let tool = Self.tool(pen, em: em)
        if !Self.same(tool, self.tool) { self.tool = tool }
        let policy: PKCanvasViewDrawingPolicy = fingers ? .anyInput : .pencilOnly
        if drawingPolicy != policy { drawingPolicy = policy }
        let style: UIUserInterfaceStyle = dark ? .dark : .light
        if overrideUserInterfaceStyle != style { overrideUserInterfaceStyle = style }
    }

    /// The scroll's highlighter, or (`tool` nil) a stroke that draws nothing: the eraser's or the
    /// lasso's path, which arrives as any stroke does and is never kept (the board draws its trail).
    func use(marker tool: PKInkingTool?, fingers: Bool, dark: Bool) {
        let tool = tool ?? PKInkingTool(.monoline, color: UIColor(white: 0.5, alpha: 0.01), width: 1)
        if !Self.same(tool, self.tool) { self.tool = tool }
        let policy: PKCanvasViewDrawingPolicy = fingers ? .anyInput : .pencilOnly
        if drawingPolicy != policy { drawingPolicy = policy }
        let style: UIUserInterfaceStyle = dark ? .dark : .light
        if overrideUserInterfaceStyle != style { overrideUserInterfaceStyle = style }
    }

    /// PencilKit's tool for one of the box's pens (nil for one PencilKit doesn't draw as the box
    /// does: the brush, a dashed line, a pen with its own feel).
    static func tool(_ pen: InkPen, em: CGFloat) -> PKInkingTool {
        let unit = Double(em) / ScriptureInks.unitsEm
        let color = PencilConversion.inkColor(pen.color)
        switch pen.pen {
        case .ball:
            return PKInkingTool(.monoline, color: color, width: pen.size * 0.825 * unit)
        case .pencil:
            return PKInkingTool(.pencil, color: color, width: pen.size * PencilConversion.pencilWidth * unit)
        case .pen, .brush:
            return PKInkingTool(.pen, color: color, width: pen.size * 0.825 * unit)
        }
    }

    /// Whether PencilKit writes this pen as the box does (the box's own test, PenInk.needsOwnInk).
    static func writes(_ pen: InkPen) -> Bool {
        switch pen.pen {
        case .brush: false
        case .pen: pen.dash == nil && pen.feel == DrawingTools.Feel()
        case .ball: pen.dash == nil && pen.feel.stabilization == 0
        case .pencil: true
        }
    }

    private static func same(_ a: PKTool, _ b: PKTool) -> Bool {
        guard let a = a as? PKInkingTool, let b = b as? PKInkingTool else { return false }
        return a.inkType == b.inkType && a.color == b.color && abs(a.width - b.width) < 0.001
    }

    /// Everything written here, taken off (another chapter: a stroke under the Pencil then is dropped).
    func clear() {
        settingDrawing = true
        drawing = PKDrawing()
        settingDrawing = false
        handed = []
        // PencilKit's own undo of strokes that are now the page's (the ink bar's Undo takes one back)
        // would put them back on this sheet.
        undoManager?.removeAllActions(withTarget: self)
    }

    // MARK: The hand-off

    fileprivate func began() {
        ReaderWork.count("canvasBegan")
        writing = true
        onBegin(lastTouchPoint)
    }

    /// PencilKit says the tool was lifted before the finished stroke is in `drawing` (PenGesturesPad's
    /// note): the hand-off waits for the drawing to change.
    fileprivate func ended() {
        writing = false
        awaitingStroke = true
        awaitingSince = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.awaitingStroke, Date().timeIntervalSince(self.awaitingSince) >= 0.49 else { return }
            self.awaitingStroke = false
            self.onIdle()
        }
    }

    /// The drawing changed: the strokes new since the last hand-off go to `onStrokes`, and once no
    /// stroke is under way, exactly the strokes handed off are taken off (a stroke begun meanwhile
    /// stays, untouched).
    fileprivate func drawingChanged() {
        guard !settingDrawing else { return }
        // Named in a stall (lane margin-writing): the stroke handed to the page, on the words or in a margin.
        let began = TimingWork.started()
        defer { TimingWork.add(.pageInk, since: began) }
        if !writing { awaitingStroke = false }
        let new = drawing.strokes.filter { !handed.contains(Key($0)) }
        if !new.isEmpty {
            handed.formUnion(new.map(Key.init))
            onStrokes(new)
        }
        takeOffHanded()
    }

    private func takeOffHanded() {
        guard !writing, !handed.isEmpty else { return }
        let left = drawing.strokes.filter { !handed.contains(Key($0)) }
        settingDrawing = true
        drawing = PKDrawing(strokes: left)
        settingDrawing = false
        handed = handed.intersection(left.map(Key.init))
        undoManager?.removeAllActions(withTarget: self)
        if left.isEmpty, !awaitingStroke { onIdle() }
    }

    /// The canvas's delegate: never the canvas itself (a PKCanvasView that is its own delegate
    /// recursed until the stack ran out, 2026-10-15).
    private lazy var watcher = Watcher(self)

    private final class Watcher: NSObject, PKCanvasViewDelegate {
        weak var canvas: PageCanvas?
        init(_ canvas: PageCanvas) { self.canvas = canvas }
        nonisolated func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            MainActor.assumeIsolated { canvas?.began() }
        }
        nonisolated func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            MainActor.assumeIsolated { canvas?.ended() }
        }
        nonisolated func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            MainActor.assumeIsolated { canvas?.drawingChanged() }
        }
    }
}
