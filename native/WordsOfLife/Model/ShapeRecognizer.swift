import Foundation

/// GoodNotes' "draw and hold": a stroke held still at its end becomes the shape it looks like (a
/// straight line, an angle, a triangle, a rectangle or square, another polygon, a circle or an
/// ellipse), or stays as written if it looks like none. Works in the shared format's units, so the
/// iPad and the Mac snap the same way.
enum ShapeRecognizer {
    typealias V = SIMD2<Double>

    enum Shape: Equatable {
        case line(V, V)
        /// An open path with corners: a tick, an angle, a zigzag.
        case polyline([V])
        /// A closed path with corners: a triangle, a rectangle, …
        case polygon([V])
        case ellipse(center: V, rx: Double, ry: Double, angle: Double)
    }

    /// The stroke as a shape, keeping its pen, colour and size, or nil to leave it as written.
    static func snapped(_ stroke: DrawingData.Stroke) -> DrawingData.Stroke? {
        guard let shape = recognize(stroke.points) else { return nil }
        // The shape is drawn at the pressure the stroke was mostly written with, so it is as thick.
        let pressures = stroke.points.compactMap { $0.count == 3 ? $0[2] : nil }.sorted()
        let pressure = stroke.tool != "marker" && !pressures.isEmpty ? pressures[pressures.count / 2] : 0.5
        let points = self.points(for: shape, pressure: pressure)
        guard (2...5000).contains(points.count) else { return nil }
        // The same pen, colour, size and line style (a dashed line held into a box stays dashed).
        var out = stroke
        out.points = points
        return out
    }

    static func recognize(_ raw: [[Double]]) -> Shape? {
        var pts: [V] = []
        for p in raw where p.count >= 2 && p[0].isFinite && p[1].isFinite {
            let v = V(p[0], p[1])
            if let last = pts.last, distance(last, v) < 0.01 { continue }
            pts.append(v)
        }
        guard pts.count >= 2 else { return nil }
        let (low, high) = bounds(pts)
        let diagonal = distance(low, high)
        guard diagonal >= 8 else { return nil }  // a dot or a tiny mark
        let length = zip(pts, pts.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        let chord = distance(pts[0], pts[pts.count - 1])

        if chord <= 0.25 * diagonal, length >= 1.6 * diagonal {
            return closedShape(resample(pts + [pts[0]], count: 72), diagonal: diagonal)
        }
        // Open: a straight line, or a few straight pieces.
        if chord / length >= 0.92 { return .line(pts[0], snapAxis(from: pts[0], to: pts[pts.count - 1])) }
        let corners = simplify(resample(pts, count: 64), epsilon: max(2, 0.05 * diagonal))
        guard (3...4).contains(corners.count), fits(pts, polyline: corners, within: 0.035 * diagonal) else { return nil }
        // Every piece a real side, not a hook at the end of a word.
        let sides = zip(corners, corners.dropFirst()).map { distance($0.0, $0.1) }
        guard sides.allSatisfy({ $0 >= 0.15 * diagonal }) else { return nil }
        return .polyline(corners)
    }

    // MARK: Closed shapes

    private static func closedShape(_ loop: [V], diagonal: Double) -> Shape? {
        let ring = Array(loop.dropLast())  // resampled, the first point not repeated
        let ellipse = fitEllipse(ring)
        let polygon = corners(ring, diagonal: diagonal)
        let polygonError = polygon.count >= 3 ? meanDistance(ring, toPolygon: polygon) / diagonal : .infinity
        let ellipseError = ellipse.map { meanDistance(ring, toEllipse: $0) / diagonal } ?? .infinity
        // Corners make it a polygon unless the curve fits clearly better (a circle drawn with a
        // wobble can look like an octagon).
        if (3...6).contains(polygon.count), polygonError < 0.03, polygonError <= ellipseError * 1.2 {
            return .polygon(tidy(polygon))
        }
        if let ellipse, ellipseError < 0.035 {
            var (center, rx, ry, angle) = ellipse
            if min(rx, ry) / max(rx, ry) > 0.88 { let r = (rx + ry) / 2; rx = r; ry = r; angle = 0 }
            angle = snapAngle(angle, within: 8)
            return .ellipse(center: center, rx: rx, ry: ry, angle: angle)
        }
        if (3...8).contains(polygon.count), polygonError < 0.04 { return .polygon(tidy(polygon)) }
        return nil
    }

    /// A drawn quadrilateral with near right angles becomes a true rectangle (a square if its
    /// sides nearly match), upright if it was nearly upright.
    private static func tidy(_ polygon: [V]) -> [V] {
        guard polygon.count == 4 else { return polygon }
        let angles = (0..<4).map { i in interiorAngle(polygon[(i + 3) % 4], polygon[i], polygon[(i + 1) % 4]) }
        guard angles.allSatisfy({ abs($0 - 90) < 16 }) else { return polygon }
        let longest = (0..<4).max { distance(polygon[$0], polygon[($0 + 1) % 4]) < distance(polygon[$1], polygon[($1 + 1) % 4]) }!
        let edge = polygon[(longest + 1) % 4] - polygon[longest]
        let angle = snapAngle(atan2(edge.y, edge.x) * 180 / .pi, within: 7) * .pi / 180
        let (u, w) = (V(cos(angle), sin(angle)), V(-sin(angle), cos(angle)))
        let us = polygon.map { dot($0, u) }, ws = polygon.map { dot($0, w) }
        var (u0, u1, w0, w1) = (us.min()!, us.max()!, ws.min()!, ws.max()!)
        let (width, height) = (u1 - u0, w1 - w0)
        if abs(width - height) < 0.1 * max(width, height) {
            let side = (width + height) / 2, (cu, cw) = ((u0 + u1) / 2, (w0 + w1) / 2)
            (u0, u1, w0, w1) = (cu - side / 2, cu + side / 2, cw - side / 2, cw + side / 2)
        }
        return [u * u0 + w * w0, u * u1 + w * w0, u * u1 + w * w1, u * u0 + w * w1]
    }

    /// The loop's corners: split at its two farthest points, simplify each half, then drop
    /// corners that are nearly straight.
    private static func corners(_ ring: [V], diagonal: Double) -> [V] {
        guard ring.count >= 6 else { return [] }
        let centre = ring.reduce(V(0, 0), +) / Double(ring.count)
        let a = ring.indices.max { distance(ring[$0], centre) < distance(ring[$1], centre) }!
        let b = ring.indices.max { distance(ring[$0], ring[a]) < distance(ring[$1], ring[a]) }!
        let (i, j) = (min(a, b), max(a, b))
        let first = Array(ring[i...j]), second = Array(ring[j...] + ring[...i])
        let epsilon = max(2, 0.05 * diagonal)
        var points = Array(simplify(first, epsilon: epsilon).dropLast()) + Array(simplify(second, epsilon: epsilon).dropLast())
        var changed = true
        while changed, points.count > 3 {
            changed = false
            for k in points.indices {
                let (p, q, r) = (points[(k + points.count - 1) % points.count], points[k], points[(k + 1) % points.count])
                if interiorAngle(p, q, r) > 155 || distance(p, q) < 0.08 * diagonal {
                    points.remove(at: k)
                    changed = true
                    break
                }
            }
        }
        return points
    }

    private static func fitEllipse(_ ring: [V]) -> (V, Double, Double, Double)? {
        guard ring.count >= 8 else { return nil }
        let centre = ring.reduce(V(0, 0), +) / Double(ring.count)
        var (sxx, syy, sxy) = (0.0, 0.0, 0.0)
        for p in ring { let d = p - centre; sxx += d.x * d.x; syy += d.y * d.y; sxy += d.x * d.y }
        let n = Double(ring.count)
        (sxx, syy, sxy) = (sxx / n, syy / n, sxy / n)
        // The covariance's axes: points spread evenly round an ellipse have variance a²/2 along its axis.
        let trace = sxx + syy, det = sxx * syy - sxy * sxy
        let root = (trace * trace / 4 - det).squareRoot()
        let (l1, l2) = (trace / 2 + root, max(0, trace / 2 - root))
        let angle = atan2(l1 - sxx, sxy == 0 ? 1e-12 : sxy) * 180 / .pi
        var a = (2 * l1).squareRoot(), b = (2 * l2).squareRoot()
        guard a > 0, b > 0.05 * a else { return nil }  // a flat loop is a line, not an ellipse
        let degrees = sxy == 0 && sxx >= syy ? 0 : sxy == 0 ? 90 : angle
        // Points spaced evenly along the curve crowd its long flat sides, which skews the variance
        // (a 220 × 90 ellipse read as 197 × 98). So fit the axes again, in the ellipse's own frame:
        // least squares on u²/a² + w²/b² = 1.
        let t = degrees * .pi / 180
        var (suu, suw, sww, ru, rw) = (0.0, 0.0, 0.0, 0.0, 0.0)
        for p in ring {
            let d = p - centre
            let u2 = pow(d.x * cos(t) + d.y * sin(t), 2), w2 = pow(-d.x * sin(t) + d.y * cos(t), 2)
            suu += u2 * u2; suw += u2 * w2; sww += w2 * w2; ru += u2; rw += w2
        }
        let det2 = suu * sww - suw * suw
        if det2 > 0 {
            let inverseA = (ru * sww - rw * suw) / det2, inverseB = (rw * suu - ru * suw) / det2
            if inverseA > 0, inverseB > 0 { (a, b) = (1 / inverseA.squareRoot(), 1 / inverseB.squareRoot()) }
        }
        return (centre, a, b, degrees)
    }

    // MARK: Points for a shape

    /// The shape as stroke points about every `step` units, corners kept exactly.
    static func points(for shape: Shape, pressure: Double, step: Double = 4) -> [[Double]] {
        func along(_ path: [V]) -> [[Double]] {
            var out: [[Double]] = []
            for (a, b) in zip(path, path.dropFirst()) {
                let n = max(1, Int((distance(a, b) / step).rounded(.up)))
                for k in 0..<n { let p = a + (b - a) * (Double(k) / Double(n)); out.append([p.x, p.y, pressure]) }
            }
            if let last = path.last { out.append([last.x, last.y, pressure]) }
            return out
        }
        let points: [[Double]]
        switch shape {
        case .line(let a, let b): points = along([a, b])
        case .polyline(let corners): points = along(corners)
        case .polygon(let corners): points = along(corners + [corners[0]])
        case .ellipse(let c, let rx, let ry, let angle):
            let perimeter = .pi * (3 * (rx + ry) - ((3 * rx + ry) * (rx + 3 * ry)).squareRoot())
            let n = min(1000, max(24, Int(perimeter / step)))
            let t = angle * .pi / 180
            points = (0...n).map { k in
                let s = Double(k) / Double(n) * 2 * .pi
                let (x, y) = (rx * cos(s), ry * sin(s))
                return [c.x + x * cos(t) - y * sin(t), c.y + x * sin(t) + y * cos(t), pressure]
            }
        }
        return points.map { [DrawingFormat.round1($0[0]), DrawingFormat.round1($0[1]), $0[2]] }
    }

    // MARK: Geometry

    static func distance(_ a: V, _ b: V) -> Double { ((a - b) * (a - b)).sum().squareRoot() }
    private static func dot(_ a: V, _ b: V) -> Double { (a * b).sum() }

    private static func bounds(_ pts: [V]) -> (V, V) {
        (V(pts.map(\.x).min()!, pts.map(\.y).min()!), V(pts.map(\.x).max()!, pts.map(\.y).max()!))
    }

    /// Points spaced evenly along the path, ends included.
    static func resample(_ pts: [V], count: Int) -> [V] {
        let length = zip(pts, pts.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
        guard pts.count >= 2, length > 0, count >= 2 else { return pts }
        let step = length / Double(count - 1)
        var out = [pts[0]], carried = 0.0
        for (a, b) in zip(pts, pts.dropFirst()) {
            let d = distance(a, b)
            var t = step - carried
            while t <= d, out.count < count {
                out.append(a + (b - a) * (t / d))
                t += step
            }
            carried = d - (t - step)
        }
        if out.count < count { out.append(pts[pts.count - 1]) }
        return out
    }

    /// Ramer–Douglas–Peucker: the points that keep the path within `epsilon`.
    static func simplify(_ pts: [V], epsilon: Double) -> [V] {
        guard pts.count > 2 else { return pts }
        var best = 0.0, index = 0
        for i in 1..<(pts.count - 1) {
            let d = distance(pts[i], segment: pts[0], pts[pts.count - 1])
            if d > best { best = d; index = i }
        }
        guard best > epsilon else { return [pts[0], pts[pts.count - 1]] }
        return Array(simplify(Array(pts[...index]), epsilon: epsilon).dropLast()) + simplify(Array(pts[index...]), epsilon: epsilon)
    }

    static func distance(_ p: V, segment a: V, _ b: V) -> Double {
        let ab = b - a, len = dot(ab, ab)
        let t = len == 0 ? 0 : max(0, min(1, dot(p - a, ab) / len))
        return distance(p, a + ab * t)
    }

    private static func fits(_ pts: [V], polyline: [V], within limit: Double) -> Bool {
        let total = pts.reduce(0) { sum, p in
            sum + zip(polyline, polyline.dropFirst()).map { distance(p, segment: $0.0, $0.1) }.min()!
        }
        return total / Double(pts.count) < limit
    }

    private static func meanDistance(_ pts: [V], toPolygon polygon: [V]) -> Double {
        let edges = Array(zip(polygon, polygon.dropFirst() + [polygon[0]]))
        return pts.reduce(0) { sum, p in sum + edges.map { distance(p, segment: $0.0, $0.1) }.min()! } / Double(pts.count)
    }

    private static func meanDistance(_ pts: [V], toEllipse e: (V, Double, Double, Double)) -> Double {
        let (c, a, b, angle) = e
        let t = angle * .pi / 180
        return pts.reduce(0) { sum, p in
            let d = p - c
            let (u, w) = (d.x * cos(t) + d.y * sin(t), -d.x * sin(t) + d.y * cos(t))
            let r = ((u / a) * (u / a) + (w / b) * (w / b)).squareRoot()
            return sum + abs(r - 1) * (a * b).squareRoot()
        } / Double(pts.count)
    }

    /// The angle at `q` between `p` and `r`, in degrees.
    private static func interiorAngle(_ p: V, _ q: V, _ r: V) -> Double {
        let (a, b) = (p - q, r - q)
        let la = distance(p, q), lb = distance(r, q)
        guard la > 0, lb > 0 else { return 180 }
        return acos(max(-1, min(1, dot(a, b) / (la * lb)))) * 180 / .pi
    }

    /// An angle (degrees) within `within` of a multiple of 90 becomes that multiple.
    private static func snapAngle(_ degrees: Double, within: Double) -> Double {
        let nearest = (degrees / 90).rounded() * 90
        return abs(degrees - nearest) < within ? nearest : degrees
    }

    /// A line within 5° of level or upright is made exactly so, keeping its length.
    private static func snapAxis(from a: V, to b: V) -> V {
        let d = b - a
        let angle = atan2(d.y, d.x) * 180 / .pi
        let snapped = snapAngle(angle, within: 5)
        guard snapped != angle else { return b }
        let length = distance(a, b), t = snapped * .pi / 180
        return a + V(cos(t), sin(t)) * length
    }
}
