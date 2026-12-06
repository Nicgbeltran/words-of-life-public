import CoreGraphics
import Foundation

/// GoodNotes' Tape tool (2026-10-08, docs/native-plan.md decision 76): a strip laid over words or
/// ink that hides them until it's tapped, for learning by heart and review (a verse's words, a
/// sermon's points). A tap reveals what's under it, faintly tinted and outlined so the tape is still
/// there to tap again; a second tap hides it. Solid, or striped, dotted or checked like washi tape,
/// in any colour; straight (level or upright within 5°) or following the hand.
///
/// Whether a tape is revealed isn't saved: every page opens with its tape down, which is what tape
/// is for, and each Save makes a new drawing, so a peek mustn't make one. The format (server/drawings.py,
/// src/drawing.ts): `color`, `pattern` (stripes, dots or grid; left out when solid), `size` (the
/// strip's width) and `points`, [x, y] along its middle. Tape lies over everything else on the page.
extension DrawingData {
    struct Tape: Sendable, Equatable, Hashable {
        var color: String
        var pattern = ""
        var size: Double
        var points: [[Double]]
    }
}

extension DrawingData.Tape: Codable {
    private enum Keys: String, CodingKey { case color, pattern, size, points }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        color = try c.decode(String.self, forKey: .color)
        pattern = try c.decodeIfPresent(String.self, forKey: .pattern) ?? ""
        size = try c.decode(Double.self, forKey: .size)
        points = try c.decode([[Double]].self, forKey: .points)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(color, forKey: .color)
        if !pattern.isEmpty { try c.encode(pattern, forKey: .pattern) }
        try c.encode(size, forKey: .size)
        try c.encode(points, forKey: .points)
    }
}

enum DrawingTape {
    typealias Tape = DrawingData.Tape
    typealias V = SIMD2<Double>

    static let patterns: [(key: String, title: String)] = [("", "Solid"), ("stripes", "Stripes"), ("dots", "Dots"), ("grid", "Check")]
    static let patternKeys = Set(patterns.map(\.key))
    static let maxTapes = 500
    static let maxPoints = 2000
    static let sizes = 4.0...120.0
    /// The tape's colours to start with: washi tape's soft pink, blue and yellow.
    static let defaultColors = ["#f9a8d4", "#93c5fd", "#fcd34d"]

    // MARK: Checking (as server/drawings.py check_drawing)

    static func checked(_ t: Tape, width: Int, height: Int) throws -> Tape {
        try checked(t, xs: 0...Double(width), ys: 0...Double(height))
    }

    /// A zone page's tape (lane study-board-zones): its points anywhere within one sheet round the
    /// zone (`DrawingFormat.zoneReach`). Never clamped: a point past that is refused.
    static func checkedZone(_ t: Tape) throws -> Tape {
        try checked(t, xs: DrawingFormat.zoneReach.x, ys: DrawingFormat.zoneReach.y)
    }

    private static func checked(_ t: Tape, xs: ClosedRange<Double>, ys: ClosedRange<Double>) throws -> Tape {
        func fail(_ why: String) -> ScriptureError { .invalid(why) }
        guard DrawingFormat.isColor(t.color), patternKeys.contains(t.pattern) else { throw fail("Unknown drawing tape") }
        guard t.size.isFinite, sizes.contains(t.size) else { throw fail("A drawing tape's width is out of range") }
        guard (2...maxPoints).contains(t.points.count) else { throw fail("A tape needs 2–2,000 points") }
        let points = try t.points.map { p -> [Double] in
            guard p.count == 2, p.allSatisfy(\.isFinite), xs.contains(p[0]), ys.contains(p[1]) else {
                throw fail("Drawing point is out of range")
            }
            return [DrawingFormat.round1(p[0]), DrawingFormat.round1(p[1])]
        }
        return Tape(color: t.color, pattern: t.pattern, size: DrawingFormat.round1(t.size), points: points)
    }

    // MARK: Geometry

    static func line(_ t: Tape) -> [V] { t.points.map(DrawingShapes.v) }

    static func bounds(_ t: Tape) -> CGRect {
        let p = line(t)
        guard let first = p.first else { return .null }
        var (x0, y0, x1, y1) = (first.x, first.y, first.x, first.y)
        for q in p { x0 = min(x0, q.x); y0 = min(y0, q.y); x1 = max(x1, q.x); y1 = max(y1, q.y) }
        let r = t.size / 2
        return CGRect(x: x0 - r, y: y0 - r, width: x1 - x0 + 2 * r, height: y1 - y0 + 2 * r)
    }

    /// Whether a page point is on the strip (`slop` units round it).
    static func contains(_ t: Tape, _ p: V, slop: Double = 0) -> Bool {
        let p0 = line(t), reach = t.size / 2 + slop
        for (a, b) in zip(p0, p0.dropFirst()) where ShapeRecognizer.distance(p, segment: a, b) <= reach { return true }
        return false
    }

    /// The tape a tap lands on: the one laid last first.
    static func hit(_ tapes: [Tape], at p: V, slop: Double = 0) -> Int? {
        tapes.indices.reversed().first { contains(tapes[$0], p, slop: slop) }
    }

    /// Points along the strip's middle, for the lasso to test.
    static func samples(_ t: Tape, step: Double = 6) -> [V] {
        let p = line(t)
        var out: [V] = []
        for (a, b) in zip(p, p.dropFirst()) {
            let n = max(1, Int(ShapeRecognizer.distance(a, b) / step))
            for k in 0..<n { out.append(a + (b - a) * (Double(k) / Double(n))) }
        }
        if let last = p.last { out.append(last) }
        return out
    }

    static func selected(_ tapes: [Tape], loop: [V]) -> [Int] {
        tapes.indices.filter { DrawingSelection.encloses(loop, points: samples(tapes[$0])) }
    }

    static func applying(_ t: CGAffineTransform, to tape: Tape, width: Double, height: Double) -> Tape {
        let scale = Double(abs(t.a * t.d - t.b * t.c)).squareRoot()
        var out = tape
        out.size = DrawingFormat.round1(min(sizes.upperBound, max(sizes.lowerBound, tape.size * scale)))
        let moved = tape.points.map { p -> V in
            let q = CGPoint(x: DrawingShapes.v(p).x, y: DrawingShapes.v(p).y).applying(t)
            return V(q.x, q.y)
        }
        // Kept on the page whole, as shapes are, not a point at a time.
        out.points = DrawingShapes.keptOnPage(moved, width: width, height: height).map(DrawingShapes.rounded)
        return out
    }

    static func shifted(_ tapes: [Tape], dx: Double, dy: Double) -> [Tape] {
        guard dx != 0 || dy != 0 else { return tapes }
        return tapes.map { t in
            var t = t
            t.points = t.points.map { [$0[0] + dx, $0[1] + dy] }
            return t
        }
    }

    /// The eraser takes a whole tape it touches.
    static func touches(_ t: Tape, _ p: V, radius: Double) -> Bool { contains(t, p, slop: radius) }

    // MARK: Making

    /// A tape laid along a drag: straight from its start to its end (made level or upright within
    /// 5°), or following the hand, in short straight pieces. The drag is kept on the page (`page`:
    /// its width, and the tallest page, as the page grows to take it), and a straight tape that
    /// levelling carries past the edge is shortened towards its start. Nil when it's too short to
    /// be meant.
    static func laid(_ raw: [[Double]], straight: Bool, color: String, pattern: String, size: Double, page: CGSize) -> Tape? {
        let (width, height) = (Double(page.width), Double(page.height))
        let pts = raw.filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
            .map { V(min(width, max(0, $0[0])), min(height, max(0, $0[1]))) }
        guard let a = pts.first, let b = pts.last else { return nil }
        let size = DrawingFormat.round1(min(sizes.upperBound, max(sizes.lowerBound, size)))
        if straight {
            guard ShapeRecognizer.distance(a, b) >= 6 else { return nil }
            var end = b
            let angle = atan2(b.y - a.y, b.x - a.x) * 180 / .pi
            let nearest = (angle / 90).rounded() * 90
            if abs(angle - nearest) < 5 {
                let length = ShapeRecognizer.distance(a, b), r = nearest * .pi / 180
                end = a + V(cos(r), sin(r)) * length
            }
            let kept = DrawingShapes.keptOnPage([a, end], width: width, height: height, anchor: a)
            guard ShapeRecognizer.distance(kept[0], kept[1]) >= 6 else { return nil }
            return Tape(color: color, pattern: pattern, size: size, points: kept.map(DrawingShapes.rounded))
        }
        let length = zip(pts, pts.dropFirst()).reduce(0) { $0 + ShapeRecognizer.distance($1.0, $1.1) }
        guard length >= 6 else { return nil }
        let kept = Array(ShapeRecognizer.simplify(pts, epsilon: 1).prefix(maxPoints))
        guard kept.count >= 2 else { return nil }
        return Tape(color: color, pattern: pattern, size: size, points: kept.map(DrawingShapes.rounded))
    }

    // MARK: Drawing

    /// How a revealed tape shows: a faint tint, and a dashed edge so it can be found and tapped again.
    static let revealedTint = 0.16

    static func strip(_ t: Tape) -> CGPath {
        let path = CGMutablePath()
        let p = line(t)
        guard let first = p.first else { return path }
        path.move(to: CGPoint(x: first.x, y: first.y))
        for q in p.dropFirst() { path.addLine(to: CGPoint(x: q.x, y: q.y)) }
        return path.copy(strokingWithWidth: t.size, lineCap: .butt, lineJoin: .round, miterLimit: 4)
    }

    /// Draws a tape into a context whose units are the page's and whose y runs down: hidden (the
    /// colour, and its pattern over it) or revealed.
    static func draw(_ t: Tape, in cg: CGContext, dark: Bool, revealed: Bool = false) {
        let area = strip(t)
        let color = DrawingTexts.shade(t.color, dark: dark)
        cg.saveGState()
        if revealed {
            cg.addPath(area)
            cg.setFillColor(color.copy(alpha: revealedTint) ?? color)
            cg.fillPath()
            cg.addPath(area)
            cg.setStrokeColor(color.copy(alpha: 0.7) ?? color)
            cg.setLineWidth(1)
            cg.setLineDash(phase: 0, lengths: [5, 4])
            cg.strokePath()
            cg.restoreGState()
            return
        }
        cg.addPath(area)
        cg.setFillColor(color)
        cg.fillPath()
        if !t.pattern.isEmpty {
            cg.addPath(area)
            cg.clip()
            let box = area.boundingBoxOfPath
            cg.setFillColor(gray: 1, alpha: 0.42)
            cg.setStrokeColor(gray: 1, alpha: 0.42)
            let step = 10.0
            switch t.pattern {
            case "stripes":
                // Diagonal stripes, as washi tape has them, fixed to the page so neighbours line up.
                cg.setLineWidth(3.5)
                var x = ((box.minX - box.height) / step).rounded(.down) * step
                while x < box.maxX {
                    cg.move(to: CGPoint(x: x, y: box.maxY))
                    cg.addLine(to: CGPoint(x: x + box.height, y: box.minY))
                    x += step
                }
                cg.strokePath()
            case "dots":
                var y = (box.minY / step).rounded(.down) * step + step / 2
                while y < box.maxY {
                    var x = (box.minX / step).rounded(.down) * step + step / 2
                    while x < box.maxX { cg.addEllipse(in: CGRect(x: x - 1.8, y: y - 1.8, width: 3.6, height: 3.6)); x += step }
                    y += step
                }
                cg.fillPath()
            default:  // grid: a check
                cg.setLineWidth(1.5)
                var x = (box.minX / step).rounded(.down) * step
                while x < box.maxX { cg.move(to: CGPoint(x: x, y: box.minY)); cg.addLine(to: CGPoint(x: x, y: box.maxY)); x += step }
                var y = (box.minY / step).rounded(.down) * step
                while y < box.maxY { cg.move(to: CGPoint(x: box.minX, y: y)); cg.addLine(to: CGPoint(x: box.maxX, y: y)); y += step }
                cg.strokePath()
            }
        }
        cg.restoreGState()
    }
}
