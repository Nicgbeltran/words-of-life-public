import CoreGraphics
import Foundation

/// GoodNotes' Shapes tool (2026-10-08, docs/native-plan.md decision 76): rectangles, ellipses and
/// circles, triangles, diamonds, lines, arrows, and shapes drawn by hand and made clean (AutoShape),
/// each with an outline colour and width and, when closed, a fill. They're objects of their own on
/// the page, not strokes, because a fill and a shape that stays a rectangle when it's moved, resized,
/// turned or recoloured need something a stroke doesn't have. Draw and hold with a pen still makes
/// ink, as before (ShapeRecognizer).
///
/// The format (server/drawings.py and src/drawing.ts read the same): `kind`, `points` in the page's
/// units, `color` (the outline's), `size` (the outline's width, 0 for none) and `fill` (a closed
/// shape's, left out when there's none). A framed shape (rect, ellipse, triangle, diamond) keeps the
/// four corners of its frame, top left first, clockwise, so it turns and scales with the lasso as
/// its points do and stays the shape it is; a polygon keeps its corners; a polyline, line or arrow
/// its points from start to end.
extension DrawingData {
    struct Shape: Sendable, Equatable, Hashable {
        var kind: String
        var points: [[Double]]
        var color: String
        var size: Double
        var fill: String?
    }
}

extension DrawingData.Shape: Codable {
    private enum Keys: String, CodingKey { case kind, points, color, size, fill }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = try c.decode(String.self, forKey: .kind)
        points = try c.decode([[Double]].self, forKey: .points)
        color = try c.decode(String.self, forKey: .color)
        size = try c.decode(Double.self, forKey: .size)
        fill = try c.decodeIfPresent(String.self, forKey: .fill)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(points, forKey: .points)
        try c.encode(color, forKey: .color)
        try c.encode(size, forKey: .size)
        try c.encodeIfPresent(fill, forKey: .fill)
    }
}

enum DrawingShapes {
    typealias Shape = DrawingData.Shape
    typealias V = SIMD2<Double>

    /// The kinds a shape can be. A framed one keeps its frame's four corners.
    static let framed: Set<String> = ["rect", "ellipse", "triangle", "diamond"]
    /// Two points, start and end.
    static let lines: Set<String> = ["line", "arrow", "arrows"]
    static let kinds: Set<String> = framed.union(lines).union(["polygon", "polyline"])
    static let maxShapes = 500
    /// The most corners a polygon or points a polyline keeps (a shape drawn by hand, simplified).
    static let maxPoints = 200
    static let sizes = 0.0...30.0

    /// What the Shapes tool's bar offers, in order: AutoShape (draw it, it's made clean) first.
    static let toolKinds: [(key: String, title: String, symbol: String)] = [
        ("auto", "AutoShape", "scribble.variable"), ("line", "Line", "line.diagonal"), ("arrow", "Arrow", "arrow.up.right"),
        ("arrows", "Double Arrow", "arrow.up.left.and.arrow.down.right"), ("rect", "Rectangle", "rectangle"),
        ("ellipse", "Ellipse", "circle"), ("triangle", "Triangle", "triangle"), ("diamond", "Diamond", "diamond"),
    ]

    static func isClosed(_ kind: String) -> Bool { framed.contains(kind) || kind == "polygon" }

    // MARK: Checking (as server/drawings.py check_drawing)

    static func checked(_ s: Shape, width: Int, height: Int) throws -> Shape {
        try checked(s, xs: 0...Double(width), ys: 0...Double(height))
    }

    /// A zone page's shape (lane study-board-zones): the same checks, its points anywhere within one
    /// sheet round the zone (`DrawingFormat.zoneReach`), so a shape drawn past the zone's edge is kept
    /// where it was drawn. Never clamped: a point past that is refused.
    static func checkedZone(_ s: Shape) throws -> Shape {
        try checked(s, xs: DrawingFormat.zoneReach.x, ys: DrawingFormat.zoneReach.y)
    }

    private static func checked(_ s: Shape, xs: ClosedRange<Double>, ys: ClosedRange<Double>) throws -> Shape {
        func fail(_ why: String) -> ScriptureError { .invalid(why) }
        guard kinds.contains(s.kind), DrawingFormat.isColor(s.color) else { throw fail("Unknown drawing shape") }
        let count = s.points.count
        let fits = framed.contains(s.kind) ? count == 4 : lines.contains(s.kind) ? count == 2
            : s.kind == "polygon" ? (3...maxPoints).contains(count) : (2...maxPoints).contains(count)
        guard fits else { throw fail("A drawing shape has the wrong number of points") }
        guard s.size.isFinite, sizes.contains(s.size) else { throw fail("A drawing shape's outline is out of range") }
        if let fill = s.fill {
            guard isClosed(s.kind), DrawingFormat.isColor(fill) else { throw fail("Unknown drawing shape fill") }
        }
        // As stored (to a tenth), as the server checks it.
        guard DrawingFormat.round1(s.size) > 0 || (isClosed(s.kind) && s.fill != nil) else { throw fail("A drawing shape needs an outline or a fill") }
        let points = try s.points.map { p -> [Double] in
            guard p.count == 2, p.allSatisfy(\.isFinite), xs.contains(p[0]), ys.contains(p[1]) else {
                throw fail("Drawing point is out of range")
            }
            return [DrawingFormat.round1(p[0]), DrawingFormat.round1(p[1])]
        }
        return Shape(kind: s.kind, points: points, color: s.color, size: DrawingFormat.round1(s.size), fill: s.fill)
    }

    // MARK: Geometry

    static func v(_ p: [Double]) -> V { V(p.count > 0 ? p[0] : 0, p.count > 1 ? p[1] : 0) }

    /// The corners a framed or polygonal shape is drawn through (an ellipse's are its frame's).
    static func corners(_ s: Shape) -> [V] {
        let p = s.points.map(v)
        switch s.kind {
        case "triangle" where p.count == 4: return [(p[0] + p[1]) / 2, p[2], p[3]]
        case "diamond" where p.count == 4: return [(p[0] + p[1]) / 2, (p[1] + p[2]) / 2, (p[2] + p[3]) / 2, (p[3] + p[0]) / 2]
        default: return p
        }
    }

    /// The ellipse inside a frame, as points round it (`count` of them, the first not repeated).
    static func ellipsePoints(_ s: Shape, count: Int = 72) -> [V] {
        let p = s.points.map(v)
        guard p.count == 4 else { return p }
        let m = (p[0] + p[2]) / 2, u = (p[1] - p[0]) / 2, w = (p[3] - p[0]) / 2
        return (0..<count).map { k in
            let t = Double(k) / Double(count) * 2 * .pi
            return m + u * cos(t) + w * sin(t)
        }
    }

    /// An arrow's head at `tip`, coming from `from`: its two barbs' ends.
    static func head(at tip: V, from: V, size: Double) -> (V, V) {
        let d = tip - from
        let length = (d * d).sum().squareRoot()
        guard length > 0 else { return (tip, tip) }
        let h = min(max(14, size * 4.5), length * 0.45)
        let dir = d / length
        func turned(_ a: Double) -> V { V(dir.x * cos(a) - dir.y * sin(a), dir.x * sin(a) + dir.y * cos(a)) }
        let a = 28 * Double.pi / 180
        return (tip - turned(a) * h, tip - turned(-a) * h)
    }

    /// The outline as polylines (an arrow's head is a polyline of its own), closed ones ending
    /// where they began: what's drawn, hit and lassoed.
    static func outline(_ s: Shape) -> [[V]] {
        let p = s.points.map(v)
        switch s.kind {
        case "ellipse":
            let ring = ellipsePoints(s)
            return [ring + [ring[0]]]
        case "polyline": return [p]
        case "line", "arrow", "arrows":
            guard p.count == 2 else { return [p] }
            var out = [[p[0], p[1]]]
            if s.kind != "line" { let (a, b) = head(at: p[1], from: p[0], size: s.size); out.append([a, p[1], b]) }
            if s.kind == "arrows" { let (a, b) = head(at: p[0], from: p[1], size: s.size); out.append([a, p[0], b]) }
            return out
        default:
            let c = corners(s)
            return c.isEmpty ? [] : [c + [c[0]]]
        }
    }

    /// The area a closed shape fills, as a loop (nil for an open one).
    static func region(_ s: Shape) -> [V]? {
        guard isClosed(s.kind) else { return nil }
        return s.kind == "ellipse" ? ellipsePoints(s) : corners(s)
    }

    /// The box round a shape, its outline's width (and an arrow's head) included.
    static func bounds(_ s: Shape) -> CGRect {
        let all = outline(s).flatMap { $0 }
        guard let first = all.first else { return .null }
        var (x0, y0, x1, y1) = (first.x, first.y, first.x, first.y)
        for p in all { x0 = min(x0, p.x); y0 = min(y0, p.y); x1 = max(x1, p.x); y1 = max(y1, p.y) }
        let r = max(s.size, 1) / 2
        return CGRect(x: x0 - r, y: y0 - r, width: x1 - x0 + 2 * r, height: y1 - y0 + 2 * r)
    }

    /// Whether a page point is on the shape: on its outline (`slop` units round it), or inside a
    /// filled one.
    static func contains(_ s: Shape, _ p: V, slop: Double = 0) -> Bool {
        if s.fill != nil, let loop = region(s), DrawingSelection.contains(loop, p) { return true }
        let reach = max(s.size, 1) / 2 + slop
        for line in outline(s) {
            for (a, b) in zip(line, line.dropFirst()) where ShapeRecognizer.distance(p, segment: a, b) <= reach { return true }
        }
        return false
    }

    /// Points along the outline about every `step` units, for the lasso to test.
    static func samples(_ s: Shape, step: Double = 6) -> [V] {
        outline(s).flatMap { line -> [V] in
            var out: [V] = []
            for (a, b) in zip(line, line.dropFirst()) {
                let n = max(1, Int(ShapeRecognizer.distance(a, b) / step))
                for k in 0..<n { out.append(a + (b - a) * (Double(k) / Double(n))) }
            }
            if let last = line.last { out.append(last) }
            return out
        }
    }

    /// The shapes most of whose outline lies inside a lasso's loop.
    static func selected(_ shapes: [Shape], loop: [V]) -> [Int] {
        shapes.indices.filter { DrawingSelection.encloses(loop, points: samples(shapes[$0])) }
    }

    /// A shape after the lasso's change (moved, scaled, turned): its points moved, and kept on the
    /// page as a whole (keptOnPage), its outline scaled with a resize.
    static func applying(_ t: CGAffineTransform, to s: Shape, width: Double, height: Double) -> Shape {
        let scale = Double(abs(t.a * t.d - t.b * t.c)).squareRoot()
        var out = s
        if s.size > 0 { out.size = DrawingFormat.round1(min(sizes.upperBound, max(0.5, s.size * scale))) }
        let moved = s.points.map { p -> V in
            let q = CGPoint(x: v(p).x, y: v(p).y).applying(t)
            return V(q.x, q.y)
        }
        out.points = keptOnPage(moved, width: width, height: height).map(rounded)
        return out
    }

    /// Points kept on a page `width` × `height` as a whole, never a corner at a time (which bends a
    /// turned rectangle into a quadrilateral, and a frame's ellipse with it). With an `anchor` on
    /// the page (where a drag began), what reaches past an edge is shrunk towards it, so a shape
    /// dragged out to the edge keeps its kind, proportions and start; without one, they're moved
    /// back on, and shrunk about their middle only if they're bigger than the page. Points already
    /// on the page come back unchanged.
    static func keptOnPage(_ pts: [V], width: Double, height: Double, anchor: V? = nil) -> [V] {
        func box(_ p: [V]) -> (V, V) { (V(p.map(\.x).min() ?? 0, p.map(\.y).min() ?? 0), V(p.map(\.x).max() ?? 0, p.map(\.y).max() ?? 0)) }
        func inside(_ p: V) -> Bool { p.x >= 0 && p.x <= width && p.y >= 0 && p.y <= height }
        guard !pts.isEmpty, !pts.allSatisfy(inside) else { return pts }
        var out = pts
        if let anchor {
            let a = V(min(width, max(0, anchor.x)), min(height, max(0, anchor.y)))
            let (low, high) = box(out)
            var f = 1.0
            if high.x > width, high.x > a.x { f = min(f, (width - a.x) / (high.x - a.x)) }
            if low.x < 0, low.x < a.x { f = min(f, a.x / (a.x - low.x)) }
            if high.y > height, high.y > a.y { f = min(f, (height - a.y) / (high.y - a.y)) }
            if low.y < 0, low.y < a.y { f = min(f, a.y / (a.y - low.y)) }
            out = out.map { a + ($0 - a) * f }
        } else {
            var (low, high) = box(out)
            let f = min(1, width / max(high.x - low.x, 1e-9), height / max(high.y - low.y, 1e-9))
            if f < 1 {
                let c = (low + high) / 2
                out = out.map { c + ($0 - c) * f }
                (low, high) = box(out)
            }
            let dx = low.x < 0 ? -low.x : high.x > width ? width - high.x : 0
            let dy = low.y < 0 ? -low.y : high.y > height ? height - high.y : 0
            out = out.map { $0 + V(dx, dy) }
        }
        // Only arithmetic's last fraction is left to take off.
        return out.map { V(min(width, max(0, $0.x)), min(height, max(0, $0.y))) }
    }

    static func shifted(_ shapes: [Shape], dx: Double, dy: Double) -> [Shape] {
        guard dx != 0 || dy != 0 else { return shapes }
        return shapes.map { s in
            var s = s
            s.points = s.points.map { [$0[0] + dx, $0[1] + dy] }
            return s
        }
    }

    /// The eraser takes a whole shape it touches (a circle of `radius` at a point).
    static func touches(_ s: Shape, _ p: V, radius: Double) -> Bool { contains(s, p, slop: radius) }

    /// The lasso's Front and Back for shapes or tapes, which stay in their own layer (shapes under
    /// everything, tape over it): the chosen ones last (drawn over the others) or first, and where
    /// they are now.
    static func arranged<T>(_ items: [T], _ chosen: [Int], front: Bool) -> ([T], [Int]) {
        let set = Set(chosen.filter { items.indices.contains($0) })
        guard !set.isEmpty else { return (items, []) }
        let kept = items.indices.filter { !set.contains($0) }.map { items[$0] }
        let moved = chosen.filter { items.indices.contains($0) }.map { items[$0] }
        return front ? (kept + moved, Array(kept.count..<(kept.count + moved.count))) : (moved + kept, Array(0..<moved.count))
    }

    // MARK: Making

    /// A shape dragged out from `a` to `b` with the Shapes tool's kind: a frame corner to corner
    /// (square, or a circle, when `even`, or when it's within 8% of one), or a line from end to end
    /// (level or upright within 5°). Snapping can carry it past the page's edge (a square from a
    /// drag near the side, a line turned level): it's then shrunk towards where the drag began, so
    /// it stays the shape meant and the page can still be saved. `page` is how far it may reach (the
    /// page's width, and the tallest page, as the page grows to take it). Nil when it's too small to
    /// be meant.
    static func dragged(_ kind: String, from a: V, to b: V, color: String, size: Double, fill: String?, even: Bool = false,
                        page: CGSize) -> Shape? {
        let (width, height) = (Double(page.width), Double(page.height))
        let a = V(min(width, max(0, a.x)), min(height, max(0, a.y))), b = V(min(width, max(0, b.x)), min(height, max(0, b.y)))
        if lines.contains(kind) {
            guard ShapeRecognizer.distance(a, b) >= 6 else { return nil }
            let end = ShapeRecognizer.recognize([[a.x, a.y], [b.x, b.y]]).flatMap { shape -> V? in
                if case .line(_, let e) = shape { return e } else { return nil }
            } ?? b
            let kept = keptOnPage([a, end], width: width, height: height, anchor: a)
            guard ShapeRecognizer.distance(kept[0], kept[1]) >= 6 else { return nil }
            return Shape(kind: kind, points: kept.map(rounded), color: color, size: max(0.5, size), fill: nil)
        }
        guard framed.contains(kind) else { return nil }
        var w = abs(b.x - a.x), h = abs(b.y - a.y)
        guard max(w, h) >= 6 else { return nil }
        if even || abs(w - h) <= 0.08 * max(w, h) { w = max(w, h); h = w }
        let x0 = b.x >= a.x ? a.x : a.x - w, y0 = b.y >= a.y ? a.y : a.y - h
        let frame = keptOnPage([V(x0, y0), V(x0 + w, y0), V(x0 + w, y0 + h), V(x0, y0 + h)], width: width, height: height, anchor: a)
        guard ShapeRecognizer.distance(frame[0], frame[2]) >= 6 else { return nil }
        return Shape(kind: kind, points: frame.map(rounded), color: color, size: size, fill: fill)
    }

    /// AutoShape: a shape drawn by hand, made clean: a line, a rectangle, an ellipse or circle,
    /// another polygon, or an angle; anything else kept as drawn, in short straight pieces. A clean
    /// shape that reaches past the page (an ellipse fitted to a circle drawn at the edge) is moved
    /// back on whole (keptOnPage).
    static func recognized(_ raw: [[Double]], color: String, size: Double, fill: String?, page: CGSize) -> Shape? {
        let (width, height) = (Double(page.width), Double(page.height))
        guard var shape = cleaned(raw, color: color, size: size, fill: fill) else { return nil }
        shape.points = keptOnPage(shape.points.map(v), width: width, height: height).map(rounded)
        return shape
    }

    private static func cleaned(_ raw: [[Double]], color: String, size: Double, fill: String?) -> Shape? {
        let pts = raw.filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }.map { V($0[0], $0[1]) }
        guard pts.count >= 2 else { return nil }
        let line = max(0.5, size)
        switch ShapeRecognizer.recognize(raw) {
        case .line(let a, let b):
            return Shape(kind: "line", points: [rounded(a), rounded(b)], color: color, size: line, fill: nil)
        case .polyline(let corners):
            return Shape(kind: "polyline", points: corners.map(rounded), color: color, size: line, fill: nil)
        case .polygon(let corners):
            // Tidied into a rectangle (right angles): a framed rectangle, so it stays one.
            let kind = corners.count == 4 && isRectangle(corners) ? "rect" : "polygon"
            return Shape(kind: kind, points: corners.map(rounded), color: color, size: size, fill: fill)
        case .ellipse(let c, let rx, let ry, let angle):
            let t = angle * .pi / 180
            let u = V(rx * cos(t), rx * sin(t)), w = V(-ry * sin(t), ry * cos(t))
            return Shape(kind: "ellipse", points: [c - u - w, c + u - w, c + u + w, c - u + w].map(rounded), color: color, size: size, fill: fill)
        case nil:
            // Not a shape it knows: kept as drawn, closed if it ends where it began.
            let (low, high) = (V(pts.map(\.x).min()!, pts.map(\.y).min()!), V(pts.map(\.x).max()!, pts.map(\.y).max()!))
            let diagonal = ShapeRecognizer.distance(low, high)
            guard diagonal >= 6 else { return nil }
            var kept = ShapeRecognizer.simplify(pts, epsilon: 1)
            if kept.count > maxPoints { kept = ShapeRecognizer.simplify(pts, epsilon: diagonal / 100) }
            kept = Array(kept.prefix(maxPoints))
            let closed = kept.count >= 4 && ShapeRecognizer.distance(kept[0], kept[kept.count - 1]) <= 0.12 * diagonal
            if closed { kept.removeLast() }
            return Shape(kind: closed ? "polygon" : "polyline", points: kept.map(rounded), color: color, size: closed ? size : line,
                         fill: closed ? fill : nil)
        }
    }

    private static func isRectangle(_ c: [V]) -> Bool {
        (0..<4).allSatisfy { i in
            let (p, q, r) = (c[(i + 3) % 4], c[i], c[(i + 1) % 4])
            let (a, b) = (p - q, r - q)
            let la = (a * a).sum().squareRoot(), lb = (b * b).sum().squareRoot()
            return la > 0 && lb > 0 && abs((a * b).sum() / (la * lb)) < 0.02
        }
    }

    static func rounded(_ p: V) -> [Double] { [DrawingFormat.round1(max(0, p.x)), DrawingFormat.round1(max(0, p.y))] }

    /// Whether a page with this many of each can still be saved (DrawingFormat.checked's limits):
    /// Duplicate and Paste refuse, whole, what would go past them.
    static func withinLimits(strokes: Int, texts: Int, shapes: Int, tapes: Int) -> Bool {
        strokes <= DrawingFormat.maxStrokes && texts <= DrawingFormat.maxTexts && shapes <= maxShapes && tapes <= DrawingTape.maxTapes
    }

    // MARK: Drawing

    /// The fill's see-through, as the highlighter's: writing in or over a filled shape stays
    /// readable on light paper and dark.
    static func fillOpacity(dark: Bool) -> Double { dark ? 0.45 : 0.35 }

    static func cgPath(_ s: Shape) -> CGPath {
        let path = CGMutablePath()
        for line in outline(s) {
            guard let first = line.first else { continue }
            path.move(to: CGPoint(x: first.x, y: first.y))
            for p in line.dropFirst() { path.addLine(to: CGPoint(x: p.x, y: p.y)) }
        }
        return path
    }

    /// Draws a shape into a context whose units are the page's and whose y runs down: its fill,
    /// then its outline.
    static func draw(_ s: Shape, in cg: CGContext, dark: Bool) {
        cg.saveGState()
        if let fill = s.fill, let loop = region(s), let first = loop.first {
            let area = CGMutablePath()
            area.move(to: CGPoint(x: first.x, y: first.y))
            for p in loop.dropFirst() { area.addLine(to: CGPoint(x: p.x, y: p.y)) }
            area.closeSubpath()
            cg.addPath(area)
            cg.setFillColor(DrawingTexts.shade(fill, dark: dark).copy(alpha: fillOpacity(dark: dark)) ?? DrawingTexts.shade(fill, dark: dark))
            cg.fillPath()
        }
        if s.size > 0 {
            cg.addPath(cgPath(s))
            cg.setStrokeColor(DrawingTexts.shade(s.color, dark: dark))
            cg.setLineWidth(s.size)
            let open = !isClosed(s.kind)
            cg.setLineCap(open ? .round : .butt)
            cg.setLineJoin(open ? .round : .miter)
            cg.setMiterLimit(4)
            cg.strokePath()
        }
        cg.restoreGState()
    }
}

// MARK: Parts of a page

extension DrawingData {
    /// The page with only what reaches into `region` (a card's strip, a sheet of an export), so a
    /// long page's picture doesn't carry everything on it; on other paper if asked.
    func cropped(to region: CGRect, paper: String? = nil) -> DrawingData {
        var d = DrawingData(v: v, width: width, height: height, paper: paper ?? self.paper,
                            strokes: strokes.filter { DrawingPreview.bounds(of: $0)?.intersects(region) ?? false },
                            texts: texts.filter { DrawingTexts.bounds($0).intersects(region) })
        d.shapes = shapes.filter { DrawingShapes.bounds($0).intersects(region) }
        d.tapes = tapes.filter { DrawingTape.bounds($0).intersects(region) }
        return d
    }

    /// The boxes round the page's shapes and tapes (for the box round everything written).
    var objectBounds: [CGRect] {
        shapes.map(DrawingShapes.bounds).filter { !$0.isNull } + tapes.map(DrawingTape.bounds).filter { !$0.isNull }
    }
}
