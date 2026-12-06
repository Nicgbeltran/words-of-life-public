import PencilKit
import UIKit

/// The Shapes and Tape tools on the iPad's canvas (docs/native-plan.md decision 76; the shapes and
/// strips themselves are DrawingShapes and DrawingTape). CanvasTools keeps them, as it keeps text
/// boxes: shapes in a layer under the text boxes and the ink, tape in one over everything. Each is
/// drawn as shape layers at the canvas's zoom (paths, so a page zoomed five times takes no big
/// bitmap) inside a view that moves with the page as it scrolls. The lasso takes them with the ink;
/// the eraser takes them whole; a tap on tape (a finger's, or the lasso's or the Tape tool's)
/// lifts it, and a second lays it down again.
extension CanvasTools {
    // MARK: Setting up

    func installObjects(in host: UIView) {
        for layer in [shapeLayer, tapeLayer] {
            layer.frame = host.bounds
            layer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            layer.isUserInteractionEnabled = false
            layer.clipsToBounds = true
        }
        shapeLayer.addSubview(shapeContent)
        tapeLayer.addSubview(tapeContent)
        host.insertSubview(shapeLayer, belowSubview: textLayer)
        host.insertSubview(tapeLayer, aboveSubview: frontLayer)
        for view in [shapeContent, tapeContent] {
            view.isUserInteractionEnabled = false
            view.traitsChanged = { [weak self] in
                guard let self else { return }
                self.objectsShown = nil
                self.layoutObjects()
            }
        }
        objectEraser.moved = { [weak self] p, state in self?.eraseObjects(at: p, state: state) }
        objectEraser.point = { [weak self] touch in
            guard let self, let canvas = self.canvas else { return .zero }
            return self.units(touch.location(in: canvas))
        }
        objectEraser.isEnabled = false
        canvas?.addGestureRecognizer(objectEraser)
    }

    /// The drawing being edited's shapes and tapes, as it opens (not a step to undo).
    func loadObjects(shapes: [DrawingData.Shape], tapes: [DrawingData.Tape]) {
        self.shapes = shapes
        self.tapes = tapes
        layoutObjects()
    }

    /// PencilKit's own eraser takes the ink; this watches the same touch (the kinds that write) and
    /// takes shapes and tape.
    func updateObjectEraser(kinds: [NSNumber]) {
        objectEraser.isEnabled = tools.mode == .eraser && tools.eraseFilter == .everything
        objectEraser.allowedTouchTypes = kinds
    }

    // MARK: Changing them (each a step to undo, on the canvas's undo manager)

    func setShapes(_ new: [DrawingData.Shape], leafSnapshot: LeafCanvasSnapshot? = nil) {
        guard new != shapes else { return }
        let old = shapes
        let before = DrawingData(height: tools.height, paper: tools.paper, strokes: [], shapes: old)
        let after = DrawingData(height: tools.height, paper: tools.paper, strokes: [], shapes: new)
        let oldSnapshot = controller.leafSnapshot(before, kinds: ["shape"])
        if let leafSnapshot { controller.leafHistory.restore(leafSnapshot) }
        else {
            controller.leafObjectsEdited(from: before, to: after, snapshot: oldSnapshot)
            _ = controller.leafSnapshot(after, kinds: ["shape"])
        }
        shapes = new
        canvas?.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.setShapes(old, leafSnapshot: oldSnapshot) }
        }
        objectsChanged()
    }

    func setTapes(_ new: [DrawingData.Tape], leafSnapshot: LeafCanvasSnapshot? = nil) {
        guard new != tapes else { return }
        let old = tapes
        let before = DrawingData(height: tools.height, paper: tools.paper, strokes: [], tapes: old)
        let after = DrawingData(height: tools.height, paper: tools.paper, strokes: [], tapes: new)
        let oldSnapshot = controller.leafSnapshot(before, kinds: ["tape"])
        if let leafSnapshot { controller.leafHistory.restore(leafSnapshot) }
        else {
            controller.leafObjectsEdited(from: before, to: after, snapshot: oldSnapshot)
            _ = controller.leafSnapshot(after, kinds: ["tape"])
        }
        tapes = new
        canvas?.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.setTapes(old, leafSnapshot: oldSnapshot) }
        }
        revealed.formIntersection(new)
        controller.revealedTapes = revealed.count
        objectsChanged()
    }

    /// Shapes and tapes changed together (Duplicate, Paste): one step to undo, and the selection
    /// filtered only once both are in, so new indices into either are kept.
    func setObjects(shapes newShapes: [DrawingData.Shape], tapes newTapes: [DrawingData.Tape], leafSnapshot: LeafCanvasSnapshot? = nil) {
        guard newShapes != shapes || newTapes != tapes else { return }
        let (oldShapes, oldTapes) = (shapes, tapes)
        let before = DrawingData(height: tools.height, paper: tools.paper, strokes: [], shapes: oldShapes, tapes: oldTapes)
        let oldSnapshot = controller.leafSnapshot(before, kinds: ["shape", "tape"])
        if let leafSnapshot { controller.leafHistory.restore(leafSnapshot) }
        else { _ = controller.leafSnapshot(DrawingData(height: tools.height, paper: tools.paper, strokes: [], shapes: newShapes, tapes: newTapes), kinds: ["shape", "tape"]) }
        shapes = newShapes
        tapes = newTapes
        canvas?.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.setObjects(shapes: oldShapes, tapes: oldTapes, leafSnapshot: oldSnapshot) }
        }
        revealed.formIntersection(newTapes)
        controller.revealedTapes = revealed.count
        objectsChanged()
    }

    private func objectsChanged() {
        selectedShapes = selectedShapes.filter { shapes.indices.contains($0) }
        selectedTapes = selectedTapes.filter { tapes.indices.contains($0) }
        controller.changes += 1
        layoutObjects()
        updateSelection()
    }

    /// Room added above or to the left: they move with the page.
    func shiftObjects(dx: Double, dy: Double) {
        if !shapes.isEmpty { setShapes(DrawingShapes.shifted(shapes, dx: dx, dy: dy)) }
        if !tapes.isEmpty { setTapes(DrawingTape.shifted(tapes, dx: dx, dy: dy)) }
    }

    /// Below the page's foot: the page grows to take them, as for writing there.
    func growForObjects(_ boxes: [CGRect]) {
        let lowest = boxes.filter { !$0.isNull }.map { Double($0.maxY) }.max() ?? 0
        let room = DrawingFormat.room(below: lowest, height: Int(page.height))
        if room > Int(page.height) { controller.grow?(room) }
    }

    // MARK: Lifting tape

    func toggleReveal(_ i: Int) {
        guard tapes.indices.contains(i) else { return }
        revealed.formSymmetricDifference([tapes[i]])
        controller.revealedTapes = revealed.count
        layoutObjects()
    }

    /// A tap on tape (in units): lifts it, or lays it down again. False when there's no tape there.
    func revealTape(at p: CGPoint) -> Bool {
        guard let i = DrawingTape.hit(tapes, at: .init(p.x, p.y), slop: 6 / zoom) else { return false }
        toggleReveal(i)
        return true
    }

    // MARK: The Shapes and Tape tools

    /// The Pencil (or a finger that writes) making a shape or a tape: shown as it goes, put on the
    /// page when it lifts. A tap with the Tape tool on tape lifts it instead.
    func makeObject(at p: CGPoint, state: UIGestureRecognizer.State) {
        // On the page: zoomed out, the grey either side of it takes touches too.
        let point = [min(Double(page.width), max(0, Double(p.x))), min(Double(reach.height), max(0, Double(p.y)))]
        switch state {
        case .began:
            making = [point]
            showMaking()
        case .changed:
            guard let last = making.last, hypot(point[0] - last[0], point[1] - last[1]) * zoom >= 1, making.count < 5000 else { return }
            making.append(point)
            showMaking()
        case .ended:
            finishMaking()
        default:
            making = []
            makingShape = nil
            makingTape = nil
        }
        layoutObjects()
    }

    private func showMaking() {
        guard let first = making.first, let last = making.last else { return }
        if tools.mode == .tape {
            makingTape = DrawingTape.laid(making, straight: tools.tapeStraight, color: tools.color, pattern: tools.tapePattern, size: tools.size,
                                          page: reach)
        } else if tools.shapeKind == "auto" {
            makingShape = making.count < 2 ? nil
                : DrawingData.Shape(kind: "polyline", points: making, color: tools.color, size: max(1, tools.size), fill: nil)
        } else {
            makingShape = DrawingShapes.dragged(tools.shapeKind, from: .init(first[0], first[1]), to: .init(last[0], last[1]), color: tools.color,
                                                size: tools.size, fill: tools.shapeFill, page: reach)
        }
    }

    private func finishMaking() {
        let points = making, tape = makingTape, dragged = makingShape
        making = []
        makingShape = nil
        makingTape = nil
        guard let first = points.first, let last = points.last else { return }
        let moved = hypot(last[0] - first[0], last[1] - first[1]) * zoom
        if tools.mode == .tape {
            if moved < 6, revealTape(at: CGPoint(x: first[0], y: first[1])) { return }
            guard let tape, tapes.count < DrawingTape.maxTapes else { return }
            setTapes(tapes + [tape])
            growForObjects([DrawingTape.bounds(tape)])
        } else {
            let shape = tools.shapeKind == "auto"
                ? DrawingShapes.recognized(points, color: tools.color, size: tools.size, fill: tools.shapeFill, page: reach) : dragged
            guard let shape, shapes.count < DrawingShapes.maxShapes else { return }
            setShapes(shapes + [shape])
            growForObjects([DrawingShapes.bounds(shape)])
            if let canvas { UICanvasFeedbackGenerator(view: canvas).pathCompleted(at: CGPoint(x: last[0] * zoom, y: last[1] * zoom)) }
        }
    }

    // MARK: The eraser

    /// The eraser passing over shapes and tape takes them whole (Erase Tape Only: the tape alone;
    /// Pens Only: the shapes too; Highlighter Only: neither), as one step when it lifts.
    func eraseObjects(at p: CGPoint, state: UIGestureRecognizer.State) {
        let filter = tools.eraseFilter
        let takesShapes = filter == .everything || filter == .pens, takesTape = filter == .everything || filter == .tape
        switch state {
        case .began:
            objectsBeforeErase = (shapes, tapes)
            objectEraseAt = nil
            fallthrough
        case .changed:
            guard takesShapes || takesTape else { return }
            let radius = tools.size / 2
            // A quick sweep's samples are far apart: what lies between them is erased too.
            var points = [p]
            if let last = objectEraseAt {
                let n = Int(hypot(p.x - last.x, p.y - last.y) / max(1, radius / 2))
                if n > 0 { points = (1...n).map { k in CGPoint(x: last.x + (p.x - last.x) * CGFloat(k) / CGFloat(n + 1),
                                                                   y: last.y + (p.y - last.y) * CGFloat(k) / CGFloat(n + 1)) } + [p] }
            }
            objectEraseAt = p
            let at = points.map { DrawingShapes.V($0.x, $0.y) }
            if takesShapes {
                let kept = shapes.filter { s in !at.contains { DrawingShapes.touches(s, $0, radius: radius) } }
                if kept.count != shapes.count { shapes = kept; layoutObjects() }
            }
            if takesTape {
                let kept = tapes.filter { t in !at.contains { DrawingTape.touches(t, $0, radius: radius) } }
                if kept.count != tapes.count { tapes = kept; layoutObjects() }
            }
        default:
            objectEraseAt = nil
            guard let before = objectsBeforeErase else { return }
            objectsBeforeErase = nil
            let (nowShapes, nowTapes) = (shapes, tapes)
            (shapes, tapes) = before
            setShapes(nowShapes)
            setTapes(nowTapes)
        }
    }

    // MARK: The lasso and the Object Menu

    /// The toolbar's and the Object Menu's: a shape's fill and outline width; Reveal All, Hide All
    /// and Remove All Tape.
    func performObjects(_ action: DrawingController.SelectionAction) {
        switch action {
        case .shapeFill(let fill):
            var all = shapes
            for i in selectedShapes where all.indices.contains(i) && DrawingShapes.isClosed(all[i].kind) {
                all[i].fill = fill
                if fill == nil, all[i].size == 0 { all[i].size = 2 }  // something to see
            }
            setShapes(all)
        case .shapeWidth(let width):
            let w = DrawingFormat.round1(min(DrawingShapes.sizes.upperBound, max(0, width)))
            var all = shapes
            for i in selectedShapes where all.indices.contains(i) && (w > 0 || (DrawingShapes.isClosed(all[i].kind) && all[i].fill != nil)) {
                all[i].size = w
            }
            setShapes(all)
        case .revealTape(let on):
            revealed = on ? Set(tapes) : []
            controller.revealedTapes = revealed.count
            layoutObjects()
        case .removeAllTape:
            selectedTapes = []
            setTapes([])
        default:
            break
        }
    }

    // MARK: Drawing them

    /// Lays out the shape and tape layers: moved with the page on every scroll, drawn again only
    /// when they, the zoom, the paper's darkness or what's lifted or moving changes.
    func layoutObjects() {
        guard let canvas else { return }
        let origin = CGPoint(x: -canvas.contentOffset.x + canvas.frame.minX, y: -canvas.contentOffset.y + canvas.frame.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in [shapeContent, tapeContent] {
            view.frame = CGRect(origin: origin, size: CGSize(width: page.width * zoom, height: Double(DrawingFormat.maxHeight) * zoom))
        }
        CATransaction.commit()
        var shown = shapes, laid = tapes
        if dragging != nil, live != .identity {
            for i in selectedShapes where shown.indices.contains(i) { shown[i] = DrawingShapes.applying(live, to: shown[i], width: page.width, height: reach.height) }
            for i in selectedTapes where laid.indices.contains(i) { laid[i] = DrawingTape.applying(live, to: laid[i], width: page.width, height: reach.height) }
        }
        if let makingShape { shown.append(makingShape) }
        if let makingTape { laid.append(makingTape) }
        let dark = canvas.traitCollection.userInterfaceStyle == .dark
        let key = ObjectsShown(shapes: shown, tapes: laid, revealed: revealed, zoom: zoom, dark: dark)
        guard key != objectsShown else { return }
        objectsShown = key
        shapeContent.show(shapes: shown, zoom: zoom, dark: dark)
        tapeContent.show(tapes: laid, revealed: revealed, zoom: zoom, dark: dark)
    }

    struct ObjectsShown: Equatable {
        var shapes: [DrawingData.Shape]
        var tapes: [DrawingData.Tape]
        var revealed: Set<DrawingData.Tape>
        var zoom: CGFloat
        var dark: Bool
    }
}

/// Shapes or tapes drawn as shape layers, in the page's units times the zoom.
final class ObjectsView: UIView {
    var traitsChanged: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ObjectsView, _: UITraitCollection) in view.traitsChanged?() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func reset() {
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    private static func color(_ c: CGColor, alpha: CGFloat? = nil) -> CGColor { alpha.flatMap { c.copy(alpha: $0) } ?? c }

    func show(shapes: [DrawingData.Shape], zoom: CGFloat, dark: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reset()
        let scale = CGAffineTransform(scaleX: zoom, y: zoom)
        for s in shapes {
            if let fill = s.fill, let loop = DrawingShapes.region(s), let first = loop.first {
                let area = CGMutablePath()
                area.move(to: CGPoint(x: first.x, y: first.y))
                for p in loop.dropFirst() { area.addLine(to: CGPoint(x: p.x, y: p.y)) }
                area.closeSubpath()
                let l = CAShapeLayer()
                l.path = area.copy(using: [scale])
                l.fillColor = Self.color(DrawingTexts.shade(fill, dark: dark), alpha: DrawingShapes.fillOpacity(dark: dark))
                layer.addSublayer(l)
            }
            guard s.size > 0 else { continue }
            let l = CAShapeLayer()
            l.path = DrawingShapes.cgPath(s).copy(using: [scale])
            l.fillColor = nil
            l.strokeColor = DrawingTexts.shade(s.color, dark: dark)
            l.lineWidth = s.size * zoom
            let open = !DrawingShapes.isClosed(s.kind)
            l.lineCap = open ? .round : .butt
            l.lineJoin = open ? .round : .miter
            layer.addSublayer(l)
        }
        CATransaction.commit()
    }

    func show(tapes: [DrawingData.Tape], revealed: Set<DrawingData.Tape>, zoom: CGFloat, dark: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        reset()
        let scale = CGAffineTransform(scaleX: zoom, y: zoom)
        for t in tapes {
            let strip = DrawingTape.strip(t).copy(using: [scale])
            let color = DrawingTexts.shade(t.color, dark: dark)
            let l = CAShapeLayer()
            l.path = strip
            if revealed.contains(t) {
                // Lifted: a faint tint and a dashed edge, to find and tap again.
                l.fillColor = Self.color(color, alpha: DrawingTape.revealedTint)
                l.strokeColor = Self.color(color, alpha: 0.7)
                l.lineWidth = 1
                l.lineDashPattern = [5, 4]
                layer.addSublayer(l)
                continue
            }
            l.fillColor = color
            layer.addSublayer(l)
            guard !t.pattern.isEmpty, let box = strip?.boundingBoxOfPath else { continue }
            // The pattern, white over the colour, cut to the strip.
            let marks = CAShapeLayer()
            marks.frame = box
            let step = 10 * zoom, path = CGMutablePath()
            switch t.pattern {
            case "stripes":
                var x = -box.height
                while x < box.width { path.move(to: CGPoint(x: x, y: box.height)); path.addLine(to: CGPoint(x: x + box.height, y: 0)); x += step }
                marks.lineWidth = 3.5 * zoom
            case "dots":
                var y = step / 2
                while y < box.height {
                    var x = step / 2
                    while x < box.width { path.addEllipse(in: CGRect(x: x - 1.8 * zoom, y: y - 1.8 * zoom, width: 3.6 * zoom, height: 3.6 * zoom)); x += step }
                    y += step
                }
            default:
                var x = 0.0
                while x < box.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: box.height)); x += step }
                var y = 0.0
                while y < box.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: box.width, y: y)); y += step }
                marks.lineWidth = 1.5 * zoom
            }
            marks.path = path
            let white = UIColor(white: 1, alpha: 0.42).cgColor
            if t.pattern == "dots" { marks.fillColor = white } else { marks.fillColor = nil; marks.strokeColor = white }
            let mask = CAShapeLayer()
            mask.path = strip?.copy(using: [CGAffineTransform(translationX: -box.minX, y: -box.minY)])
            marks.mask = mask
            layer.addSublayer(marks)
        }
        CATransaction.commit()
    }
}

/// Watches the eraser's touch beside PencilKit's own eraser, without taking part, and reports
/// where it goes (in units).
final class EraseWatcher: UIGestureRecognizer {
    var moved: ((CGPoint, UIGestureRecognizer.State) -> Void)?
    var point: (UITouch) -> CGPoint = { _ in .zero }
    private var tracking = false

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    convenience init() { self.init(target: nil, action: nil) }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, numberOfTouches == 1, let touch = touches.first else { return finish(.cancelled) }
        tracking = true
        moved?(point(touch), .began)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard tracking, let touch = touches.first else { return }
        for t in event.coalescedTouches(for: touch) ?? [touch] { moved?(point(t), .changed) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(.ended) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(.cancelled) }

    private func finish(_ how: UIGestureRecognizer.State) {
        if tracking { moved?(.zero, how) }
        tracking = false
        state = .failed
    }

    override func reset() { tracking = false }
}
