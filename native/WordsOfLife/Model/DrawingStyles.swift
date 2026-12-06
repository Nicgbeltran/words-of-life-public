import CoreGraphics
import Foundation

/// GoodNotes' other pens in the shared format (docs/native-plan.md decision 79, 2026-10-08): the
/// brush pen's and the pencil's strokes, and dashed and dotted lines, drawn the same way here, in
/// server/drawings.py and in src/drawing.ts (keep the three in step).
///
/// - The brush pen is a pen whose width follows pressure far more (DrawingFormat.penWidth).
/// - The pencil is graphite: a little wider and much darker as it's pressed, grainy, see-through.
///   Its stroke's `size` keeps how broad it was (a tilted Pencil shades broadly), its points'
///   pressure how dark. Runs are kept by pressure (to a tenth), each with its own darkness, and each
///   is drawn as a soft line with two finer, broken lines over it (`pencilGrain`) for the grain.
/// - A dashed or dotted stroke is drawn as pieces of itself along its length (`pieces`); its
///   points are kept whole, so the eraser, the lasso and the shapes see one stroke.
extension DrawingFormat {
    /// A dash and the gap after it, along the stroke, in sizes; dots are a dash's step apart. With
    /// round ends a dash looks about 3.3 sizes long and 2.2 apart, as GoodNotes' do.
    static let dashOn = 2.5, dashOff = 3.0, dotStep = 2.5

    /// The stroke as the solid strokes it's drawn as: itself when solid; for a dashed line, a stroke
    /// for each dash; for a dotted line, a dot (one point) at each step. Measured along the points
    /// as straight segments, with each cut's point (and pressure) in proportion between two.
    static func pieces(_ s: DrawingData.Stroke) -> [DrawingData.Stroke] {
        let pts = s.points.filter { $0.count == 3 }
        guard let dash = s.dash, pts.count >= 2 else { return [s] }
        var along = [0.0]
        for i in 1..<pts.count {
            let dx = pts[i][0] - pts[i - 1][0], dy = pts[i][1] - pts[i - 1][1]
            along.append(along[i - 1] + (dx * dx + dy * dy).squareRoot())
        }
        let length = along[pts.count - 1]
        guard length > 0 else { return [s] }
        var segment = 0
        // The point `at` along the stroke (calls come in increasing order).
        func point(_ at: Double) -> [Double] {
            while segment < pts.count - 2, along[segment + 1] < at { segment += 1 }
            let a = pts[segment], b = pts[segment + 1], span = along[segment + 1] - along[segment]
            let t = span > 0 ? min(1, max(0, (at - along[segment]) / span)) : 0
            return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
        }
        func piece(_ points: [[Double]]) -> DrawingData.Stroke {
            DrawingData.Stroke(tool: s.tool, color: s.color, size: s.size, points: points)
        }
        var out: [DrawingData.Stroke] = []
        if dash == "dotted" {
            let step = dotStep * s.size
            var k = 0.0
            while k * step <= length, out.count < 20_000 {
                out.append(piece([point(k * step)]))
                k += 1
            }
            return out
        }
        let on = dashOn * s.size, period = (dashOn + dashOff) * s.size
        var k = 0.0, next = 0
        while k * period < length, out.count < 20_000 {
            let start = k * period, end = min(start + on, length)
            var points = [point(start)]
            // The stroke's own points inside the dash.
            while next < pts.count, along[next] <= start { next += 1 }
            while next < pts.count, along[next] < end { points.append(pts[next]); next += 1 }
            points.append(point(end))
            out.append(piece(points))
            k += 1
        }
        return out
    }

    // MARK: What's left of a dashed line

    /// How far along the points each one is (straight segments, as `pieces` measures).
    static func along(_ pts: [[Double]]) -> [Double] {
        var out = [0.0]
        for i in pts.indices.dropFirst() {
            let dx = pts[i][0] - pts[i - 1][0], dy = pts[i][1] - pts[i - 1][1]
            out.append(out[i - 1] + (dx * dx + dy * dy).squareRoot())
        }
        return out
    }

    /// The points between two places along them, each end cut in proportion (one point when the two
    /// are the same place).
    static func slice(_ pts: [[Double]], along: [Double], from: Double, to: Double) -> [[Double]] {
        guard pts.count >= 2, let length = along.last else { return pts }
        func point(_ at: Double) -> [Double] {
            let at = min(length, max(0, at))
            var i = 0
            while i < pts.count - 2, along[i + 1] < at { i += 1 }
            let a = pts[i], b = pts[i + 1], span = along[i + 1] - along[i]
            let t = span > 0 ? min(1, max(0, (at - along[i]) / span)) : 0
            return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
        }
        if to <= from { return [point(from)] }
        var out = [point(from)]
        for i in pts.indices where along[i] > from && along[i] < to { out.append(pts[i]) }
        out.append(point(to))
        return out
    }

    /// What's left of a dashed or dotted line when only these parts of its length still show (an
    /// eraser took the rest): the places along it, from and to, to keep as lines of their own. Dashes
    /// that show whole run together from a dash's start, so each keeps its place; a dash that lost
    /// part of itself ends the run it closes (where it's cut), or is a line of its own; dots that show
    /// run together from one. Nil when every dash (or dot) shows whole: the line as it is.
    static func dashedRuns(_ s: DrawingData.Stroke, showing shown: [ClosedRange<Double>]) -> [ClosedRange<Double>]? {
        let pts = s.points.filter { $0.count == 3 }
        guard let dash = s.dash, pts.count >= 2, let length = along(pts).last, length > 0 else { return nil }
        // What shows, in order and merged; an end within this of a dash's counts as reaching it.
        let slack = 0.5
        let shows = shown.map { max(0, $0.lowerBound)...min(length, max(max(0, $0.lowerBound), $0.upperBound)) }
            .sorted { $0.lowerBound < $1.lowerBound }
            .reduce(into: [ClosedRange<Double>]()) { merged, r in
                if let last = merged.last, r.lowerBound <= last.upperBound + 0.05 {
                    merged[merged.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound)
                } else {
                    merged.append(r)
                }
            }
        if dash == "dotted" {
            let step = dotStep * s.size
            var dots: [Double] = []
            var k = 0.0
            while k * step <= length, dots.count < 20_000 { dots.append(k * step); k += 1 }
            let seen = dots.map { d in shows.contains { $0.lowerBound - slack <= d && d <= $0.upperBound + slack } }
            if !seen.contains(false) { return nil }
            var out: [ClosedRange<Double>] = []
            var start: Double?, last = 0.0
            for (d, on) in zip(dots, seen) {
                if on {
                    if start == nil { start = d }
                    last = d
                } else if let s0 = start {
                    out.append(s0...last)
                    start = nil
                }
            }
            if let s0 = start { out.append(s0...last) }
            return out
        }
        let on = dashOn * s.size, period = (dashOn + dashOff) * s.size
        // Each dash's parts that show, its ends snapped to the dash's within the slack.
        var dashes: [(a: Double, b: Double, parts: [ClosedRange<Double>])] = []
        var k = 0.0
        while k * period < length, dashes.count < 20_000 {
            let a = k * period, b = min(a + on, length)
            let parts = shows.compactMap { r -> ClosedRange<Double>? in
                var lo = max(a, r.lowerBound), hi = min(b, r.upperBound)
                if lo - a <= slack { lo = a }
                if b - hi <= slack { hi = b }
                return hi - lo >= 0.3 ? lo...hi : nil
            }
            dashes.append((a, b, parts))
            k += 1
        }
        let whole = { (d: (a: Double, b: Double, parts: [ClosedRange<Double>])) in d.parts.count == 1 && d.parts[0] == d.a...d.b }
        if dashes.allSatisfy(whole) { return nil }
        var out: [ClosedRange<Double>] = []
        var run: (start: Double, end: Double)?
        for d in dashes {
            if whole(d) {
                run = (run?.start ?? d.a, d.b)
                continue
            }
            var rest = d.parts
            if let first = rest.first, first.lowerBound == d.a {
                // Its start shows: the run goes on to where it's cut, and stops there.
                out.append((run?.start ?? d.a)...first.upperBound)
                rest.removeFirst()
            } else if let r = run {
                out.append(r.start...r.end)
            }
            run = nil
            out += rest  // the rest of a cut dash: lines of their own
        }
        if let r = run { out.append(r.start...r.end) }
        return out
    }

    /// A dashed or dotted line with only these parts of it left showing, as the lines it becomes
    /// (`dashedRuns`); itself when nothing it shows is lost.
    static func keeping(_ s: DrawingData.Stroke, showing shown: [ClosedRange<Double>]) -> [DrawingData.Stroke] {
        guard let runs = dashedRuns(s, showing: shown) else { return [s] }
        let pts = s.points.filter { $0.count == 3 }, at = along(pts)
        return runs.map { r in
            var piece = s
            piece.points = Array(slice(pts, along: at, from: r.lowerBound, to: r.upperBound).prefix(5000))
            return piece
        }
    }

    /// The precise eraser on a dashed or dotted line: what the circle covers of it goes, and the rest
    /// stays where it was, its dashes in their places (`keeping`). A circle in a gap takes nothing.
    static func erasingDashed(_ s: DrawingData.Stroke, x: Double, y: Double, radius: Double) -> [DrawingData.Stroke] {
        let pts = s.points.filter { $0.count == 3 }
        guard pts.count >= 2, touches(s, x: x, y: y, radius: radius) else { return [s] }
        let at = along(pts), r = radius + s.size / 2
        // Where each segment runs through the circle: |a + t(b − a) − c| = r.
        var gone: [ClosedRange<Double>] = []
        for i in 0..<(pts.count - 1) {
            let ax = pts[i][0] - x, ay = pts[i][1] - y, dx = pts[i + 1][0] - pts[i][0], dy = pts[i + 1][1] - pts[i][1]
            let aa = dx * dx + dy * dy, span = at[i + 1] - at[i]
            if aa == 0 {
                if ax * ax + ay * ay <= r * r { gone.append(at[i]...at[i]) }
                continue
            }
            let bb = 2 * (ax * dx + ay * dy), cc = ax * ax + ay * ay - r * r
            let disc = bb * bb - 4 * aa * cc
            guard disc >= 0 else { continue }
            let root = disc.squareRoot()
            let t0 = max(0, (-bb - root) / (2 * aa)), t1 = min(1, (-bb + root) / (2 * aa))
            if t0 <= t1 { gone.append((at[i] + t0 * span)...(at[i] + t1 * span)) }
        }
        let length = at[at.count - 1]
        var shows: [ClosedRange<Double>] = []
        var from = 0.0
        for g in gone.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if g.lowerBound > from { shows.append(from...g.lowerBound) }
            from = max(from, g.upperBound)
        }
        if from < length { shows.append(from...length) }
        return keeping(s, showing: shows)
    }

    /// How dark the pencil is at a pressure: light grey at a touch, near the colour when pressed.
    static func pencilAlpha(_ pressure: Double) -> Double { 0.3 + 0.6 * pressure }

    /// A pressure to a tenth, rounding halves up (as Python's floor(v * 10 + 0.5) / 10 does).
    static func tenth(_ v: Double) -> Double { (v * 10 + 0.5).rounded(.down) / 10 }

    /// A run of the pencil: its pressure (to a tenth) sets its width and darkness.
    struct ShadedRun: Equatable {
        var width: Double
        var alpha: Double
        var points: [[Double]]
    }

    /// The pencil's runs: kept together while the pressure (to a tenth) stays the same; a single
    /// point is a dot. server/drawings.py pencil_runs.
    static func pencilRuns(_ s: DrawingData.Stroke) -> (dot: (x: Double, y: Double, r: Double, alpha: Double)?, runs: [ShadedRun]) {
        let pts = s.points.filter { $0.count == 3 }
        if pts.isEmpty { return (nil, []) }
        func width(_ p: Double) -> Double { max(0.5, penWidth(tool: "pencil", size: s.size, pressure: p)) }
        if pts.count == 1 {
            let p = tenth(pts[0][2])
            return ((pts[0][0], pts[0][1], width(p) / 2, pencilAlpha(p)), [])
        }
        var runs: [ShadedRun] = []
        var last = -1.0
        for i in 0..<(pts.count - 1) {
            let p = tenth((pts[i][2] + pts[i + 1][2]) / 2)
            if p == last, !runs.isEmpty {
                runs[runs.count - 1].points.append(pts[i + 1])
            } else {
                runs.append(ShadedRun(width: width(p), alpha: (pencilAlpha(p) * 100).rounded() / 100, points: [pts[i], pts[i + 1]]))
            }
            last = p
        }
        return (nil, runs)
    }

    /// The pencil's grain over each run's soft line (drawn at `pencilBase` of its darkness, round
    /// ends): streaks along it, as paper's grain breaks up graphite. Each so far to one side (in the
    /// run's widths), so wide (a part of the run's), so dark (a part of its darkness), broken by
    /// these dashes (page units, flat ends).
    static let pencilGrain: [(side: Double, width: Double, alpha: Double, dashes: [Double])] = [
        (-0.28, 0.34, 0.55, [1.6, 0.5, 0.9, 0.4, 2.2, 0.6, 0.7, 0.5]),
        (0, 0.4, 0.5, [0.9, 0.7, 1.8, 0.4, 0.6, 0.5, 1.2, 0.6]),
        (0.28, 0.34, 0.55, [2.0, 0.6, 0.8, 0.5, 1.4, 0.4, 0.6, 0.7]),
    ]
    static let pencilBase = 0.45

    /// A line `distance` to one side of the points (left of the way they go), each point moved along
    /// the line's normal there, from its neighbours (server/drawings.py beside).
    static func beside(_ points: [[Double]], _ distance: Double) -> [[Double]] {
        points.indices.map { i in
            let a = points[max(0, i - 1)], b = points[min(points.count - 1, i + 1)]
            let tx = b[0] - a[0], ty = b[1] - a[1]
            let length = (tx * tx + ty * ty).squareRoot()
            let (nx, ny) = length > 0 ? (-ty / length, tx / length) : (0.0, 0.0)
            return [points[i][0] + nx * distance, points[i][1] + ny * distance, points[i][2]]
        }
    }
}

/// Strokes drawn with Core Graphics in the page's units (the context scaled to them): the drawing
/// pictures (DrawingPicture), the iPad's pens being written (InkPreview) and exports all use this.
enum StrokeArt {
    static func color(_ hex: String, alpha: Double = 1) -> CGColor {
        let v = Int(hex.dropFirst(), radix: 16) ?? 0
        return CGColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                       blue: CGFloat(v & 0xff) / 255, alpha: CGFloat(alpha))
    }

    /// The highlighter's see-through, on light and dark paper.
    static func markerAlpha(dark: Bool) -> Double { dark ? 0.45 : 0.35 }

    static func draw(_ stroke: DrawingData.Stroke, in cg: CGContext, dark: Bool) {
        let shades = DrawingFormat.shades(stroke.color)
        draw(stroke, in: cg, hex: dark ? shades.dark : shades.light, dark: dark)
    }

    /// `hex`: the colour to draw in (the stroke's shade, or PencilKit's own for the paper).
    static func draw(_ stroke: DrawingData.Stroke, in cg: CGContext, hex: String, dark: Bool) {
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.setLineJoin(.round)
        if stroke.tool == "pencil" { return drawPencil(stroke, in: cg, hex: hex) }
        let alpha = stroke.tool == "marker" ? markerAlpha(dark: dark) : 1
        cg.setLineCap(.round)
        cg.setStrokeColor(color(hex, alpha: alpha))
        cg.setFillColor(color(hex, alpha: alpha))
        for piece in DrawingFormat.pieces(stroke) {
            let (dot, runs) = DrawingFormat.runs(piece)
            if let dot {
                let r = max(dot.r, 0.5)
                cg.fillEllipse(in: CGRect(x: dot.x - r, y: dot.y - r, width: r * 2, height: r * 2))
            }
            for run in runs {
                cg.setLineWidth(run.width)
                cg.addPath(path(run.points))
                cg.strokePath()
            }
        }
    }

    private static func drawPencil(_ stroke: DrawingData.Stroke, in cg: CGContext, hex: String) {
        let (dot, runs) = DrawingFormat.pencilRuns(stroke)
        if let dot {
            let r = max(dot.r, 0.5)
            cg.setFillColor(color(hex, alpha: dot.alpha * 0.8))
            cg.fillEllipse(in: CGRect(x: dot.x - r, y: dot.y - r, width: r * 2, height: r * 2))
        }
        for run in runs {
            cg.setLineDash(phase: 0, lengths: [])
            cg.setLineCap(.round)
            cg.setLineWidth(run.width)
            cg.setStrokeColor(color(hex, alpha: run.alpha * DrawingFormat.pencilBase))
            cg.addPath(path(run.points))
            cg.strokePath()
            cg.setLineCap(.butt)
            for grain in DrawingFormat.pencilGrain {
                cg.setLineDash(phase: 0, lengths: grain.dashes.map { CGFloat($0) })
                cg.setLineWidth(run.width * grain.width)
                cg.setStrokeColor(color(hex, alpha: run.alpha * grain.alpha))
                cg.addPath(path(DrawingFormat.beside(run.points, grain.side * run.width)))
                cg.strokePath()
            }
        }
        cg.setLineDash(phase: 0, lengths: [])
    }

    /// Quadratic curves through midpoints, as server/drawings.py smooth_path.
    static func path(_ points: [[Double]]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first, let end = points.last else { return path }
        func p(_ q: [Double]) -> CGPoint { CGPoint(x: q.count > 0 ? q[0] : 0, y: q.count > 1 ? q[1] : 0) }
        path.move(to: p(first))
        if points.count > 2 {
            for i in 1..<(points.count - 1) {
                let a = points[i], b = points[i + 1]
                path.addQuadCurve(to: CGPoint(x: (a[0] + b[0]) / 2, y: (a[1] + b[1]) / 2), control: p(a))
            }
        }
        path.addLine(to: p(end))
        return path
    }
}
