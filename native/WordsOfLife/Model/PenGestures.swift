import CoreGraphics
import Foundation
import Observation

/// GoodNotes' pen gestures, read from a stroke in the shared format's units so the iPad and the Mac
/// read it alike (docs/goodnotes-parity.md, native-plan decision 78; PenGesturesTests):
/// - **Scribble to Erase**: scribbling back and forth over writing with a pen erases the pen
///   strokes underneath it, and the scribble with them. GoodNotes' guide: "All strokes underneath
///   the scribbled area will be erased", and "strokes outside your scribble might not be erased"
///   (the dot on an i). The highlighter's strokes stay, as there.
/// - **Circle to Lasso**: a loop drawn with a pen round some writing, then held on, becomes a lasso
///   selection of what it holds (GoodNotes: draw a circle, lift, "tap and hold on the stroke").
/// Both are on by default, as in GoodNotes, and each can be turned off (DrawingTools).
enum PenGestures {
    typealias V = SIMD2<Double>

    /// The tools the gestures work with: GoodNotes' Pen tool, here the pen (the ball pen; `.pen`, the
    /// fountain pen no longer offered, still counts) and the brush pen, and the pencil (decision 79). Not the highlighter, whose scribbles colour a page in.
    static func writes(_ mode: DrawingTools.Mode) -> Bool { mode == .pen || mode == .ball || mode == .brush || mode == .pencil }

    // MARK: Scribble to Erase

    /// A scribble turns back on itself at least this often along the way it spreads (five legs).
    static let scribbleTurns = 4
    /// Each leg runs at least this share of the scribble's length before it counts as a turn, so the
    /// small loops and retraces of handwriting ("mmm", "eee") never count.
    static let legShare = 0.45
    /// A scribble runs across the page, as writing does: its length within this many degrees of level.
    static let scribbleTilt = 35.0
    /// A stroke goes only when at least this many of the scribble's legs pass over it.
    static let scribblePasses = 3

    /// Whether a stroke's points read as a scribble.
    static func isScribble(_ raw: [[Double]]) -> Bool { isScribble(points(raw)) }

    /// Back and forth along its own length, as GoodNotes' guide shows one: across a word and back,
    /// working down it. All of these, so that writing never reads as one (2026-10-08's review found
    /// a narrow "WW" read as an up-and-down zigzag, which this no longer takes):
    /// - at least four turns along its length, each leg at least 45% of that length (letters move on
    ///   along the line; their retraces are small, and an up-and-down reading is gone altogether);
    /// - that length within 35° of level (a tall run of letters, "lll" or "full", turns up and down);
    /// - through its middle, not round its edge (a loop drawn twice round some writing, to lasso it,
    ///   turns as often but runs round a perimeter).
    static func isScribble(_ pts: [V]) -> Bool {
        let path = resampled(pts, step: 1.5)
        guard path.count >= 16 else { return false }
        let axis = mainAxis(path)
        let tilt = abs(atan2(axis.y, axis.x)) * 180 / .pi  // 0–90: the axis has no direction
        guard min(tilt, 180 - tilt) <= scribbleTilt else { return false }
        let along = path.map { dot($0, axis) }
        guard let low = along.min(), let high = along.max() else { return false }
        let range = high - low
        guard range >= 8, length(path) >= 3.5 * range, turns(along, least: legShare * range) >= scribbleTurns else { return false }
        return deepShare(path, hull: convexHull(path)) >= 0.15
    }

    /// The scribble's legs: the stretches between its turns along its length.
    static func legs(_ path: [V]) -> [[V]] {
        guard path.count >= 2 else { return [path] }
        let axis = mainAxis(path)
        let along = path.map { dot($0, axis) }
        guard let low = along.min(), let high = along.max() else { return [path] }
        let least = legShare * (high - low)
        var cuts: [Int] = [], direction = 0, extreme = 0
        for (i, v) in along.enumerated().dropFirst() {
            switch direction {
            case 0:
                if v - along[0] >= least { direction = 1; extreme = i } else if along[0] - v >= least { direction = -1; extreme = i }
            case 1:
                if v > along[extreme] { extreme = i } else if along[extreme] - v >= least { cuts.append(extreme); direction = -1; extreme = i }
            default:
                if v < along[extreme] { extreme = i } else if v - along[extreme] >= least { cuts.append(extreme); direction = 1; extreme = i }
            }
        }
        var out: [[V]] = [], start = 0
        for cut in cuts + [path.count - 1] where cut > start {
            out.append(Array(path[start...cut]))
            start = cut
        }
        return out
    }

    /// Which strokes a scribble erases (by index): each erasable stroke lying mostly (60%, as the
    /// lasso takes a stroke) inside the scribble's outline that at least three of its legs pass
    /// over. So a scribble on blank paper beside some writing stays as ink, and a stroke the
    /// scribble only grazes, or a dot it missed, stays: it errs on the side of keeping ink.
    static func scribbled(_ scribble: [V], width: Double, strokes: [(points: [V], width: Double, erasable: Bool)]) -> [Int] {
        guard isScribble(scribble) else { return [] }
        let path = resampled(scribble, step: 2)
        let hull = convexHull(path)
        guard hull.count >= 3 else { return [] }
        let box = bounds(hull)
        let legs = self.legs(path)
        return strokes.indices.filter { i in
            let s = strokes[i]
            guard s.erasable, !s.points.isEmpty else { return false }
            let b = bounds(s.points)
            guard b.maxX >= box.minX, b.minX <= box.maxX, b.maxY >= box.minY, b.minY <= box.maxY,
                  DrawingSelection.encloses(hull, points: s.points) else { return false }
            let reach = width / 2 + s.width / 2 + 1.5
            let passes = legs.filter { leg in s.points.contains { nearPath($0, leg, reach: reach) } }.count
            return passes >= scribblePasses
        }
    }

    /// The same for the shared format's strokes (the Mac's): the highlighter's are left alone.
    static func scribbled(_ scribble: DrawingData.Stroke, on strokes: [DrawingData.Stroke]) -> [Int] {
        scribbled(points(scribble.points), width: scribble.size,
                  strokes: strokes.map { (points: resampled(points($0.points), step: 2), width: $0.size, erasable: $0.tool != "marker") })
    }

    /// Circle to Lasso is live: on, and a pen in hand (another tool, or the switch turned off, and a
    /// loop drawn before is forgotten).
    static func loopLive(_ tools: DrawingTools) -> Bool { tools.circleLasso && writes(tools.mode) }

    // MARK: Circle to Lasso

    /// The loop a stroke draws when it closes on itself (its ends close together, or its end runs on
    /// past its start) and is big enough to hold something; nil for any other stroke or a scribble.
    static func closedLoop(_ raw: [[Double]]) -> [V]? { closedLoop(points(raw)) }

    static func closedLoop(_ pts: [V]) -> [V]? {
        var path: [V] = []
        for p in pts where p.x.isFinite && p.y.isFinite {
            if let last = path.last, ShapeRecognizer.distance(last, p) < 0.01 { continue }
            path.append(p)
        }
        guard path.count >= 8 else { return nil }
        let box = bounds(path)
        let size = max(box.width, box.height)
        guard size >= 24, min(box.width, box.height) >= 12, length(path) >= 1.6 * size else { return nil }
        let start = path[0], end = path[path.count - 1]
        var closes = ShapeRecognizer.distance(start, end) <= 0.25 * size
        if !closes {
            // The end run on past the start: it comes back near the first part of the loop.
            let early = path.prefix(max(2, path.count / 3))
            closes = early.contains { ShapeRecognizer.distance($0, end) <= 0.12 * size }
        }
        // Round its outline, not through its middle (a scribble whose ends meet isn't a loop).
        guard closes, deepShare(path, hull: convexHull(path)) < 0.15 else { return nil }
        return path
    }

    /// Whether a page point is on (within `reach` of) a path.
    static func nearPath(_ p: V, _ path: [V], reach: Double) -> Bool {
        guard let first = path.first else { return false }
        if path.count == 1 { return ShapeRecognizer.distance(p, first) <= reach }
        for (a, b) in zip(path, path.dropFirst()) {
            // A quick box test before the exact one.
            if p.x < min(a.x, b.x) - reach || p.x > max(a.x, b.x) + reach || p.y < min(a.y, b.y) - reach || p.y > max(a.y, b.y) + reach { continue }
            if ShapeRecognizer.distance(p, segment: a, b) <= reach { return true }
        }
        return false
    }

    // MARK: A ruled line (the Mac's Shift)

    /// A straight line from `a` towards `b`, turned to the nearest multiple of `step` degrees (level,
    /// upright, 45° and the steps between), as long as the drag reaches along it, and cut short at
    /// the edge of `page` with its angle kept (a point past the page's edge can't be saved).
    static func ruled(from a: V, to b: V, step: Double = 15, within page: CGRect? = nil) -> V {
        let d = b - a
        let length = (d * d).sum().squareRoot()
        guard length > 0 else { return b }
        let angle = atan2(d.y, d.x)
        let unit = step * .pi / 180
        let snapped = (angle / unit).rounded() * unit
        let dir = V(cos(snapped), sin(snapped))
        var along = max(0, dot(d, dir))
        if let page {
            // As far as the line can go before it leaves the page, on each axis it moves along.
            if dir.x > 1e-9 { along = min(along, (page.maxX - a.x) / dir.x) } else if dir.x < -1e-9 { along = min(along, (page.minX - a.x) / dir.x) }
            if dir.y > 1e-9 { along = min(along, (page.maxY - a.y) / dir.y) } else if dir.y < -1e-9 { along = min(along, (page.minY - a.y) / dir.y) }
            along = max(0, along)
        }
        let end = a + dir * along
        guard let page else { return end }
        return V(min(page.maxX, max(page.minX, end.x)), min(page.maxY, max(page.minY, end.y)))
    }

    // MARK: Geometry

    static func points(_ raw: [[Double]]) -> [V] {
        raw.compactMap { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite ? V($0[0], $0[1]) : nil }
    }

    static func dot(_ a: V, _ b: V) -> Double { (a * b).sum() }

    static func length(_ path: [V]) -> Double {
        zip(path, path.dropFirst()).reduce(0) { $0 + ShapeRecognizer.distance($1.0, $1.1) }
    }

    static func bounds(_ pts: [V]) -> CGRect {
        guard let first = pts.first else { return .null }
        var low = first, high = first
        for p in pts { low = pointwiseMin(low, p); high = pointwiseMax(high, p) }
        return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    /// Points every `step` units along the path, so how fast it was drawn doesn't change its reading.
    static func resampled(_ pts: [V], step: Double) -> [V] {
        guard pts.count >= 2 else { return pts }
        let total = length(pts)
        guard total > 0 else { return [pts[0]] }
        return ShapeRecognizer.resample(pts, count: max(2, min(4000, Int(total / step) + 1)))
    }

    /// The direction the points spread along most (their principal axis), as a unit vector.
    static func mainAxis(_ pts: [V]) -> V {
        let n = Double(pts.count)
        let mean = pts.reduce(V(0, 0), +) / n
        var xx = 0.0, xy = 0.0, yy = 0.0
        for p in pts {
            let d = p - mean
            xx += d.x * d.x; xy += d.x * d.y; yy += d.y * d.y
        }
        let angle = 0.5 * atan2(2 * xy, xx - yy)
        return V(cos(angle), sin(angle))
    }

    /// How many times a run of values turns back, counting a turn only once it has gone back at
    /// least `least` from the furthest it reached.
    static func turns(_ values: [Double], least: Double) -> Int {
        guard let first = values.first, least > 0 else { return 0 }
        var direction = 0, extreme = first, count = 0
        for v in values.dropFirst() {
            switch direction {
            case 0:
                if v - first >= least { direction = 1; extreme = v } else if first - v >= least { direction = -1; extreme = v }
            case 1:
                if v > extreme { extreme = v } else if extreme - v >= least { count += 1; direction = -1; extreme = v }
            default:
                if v < extreme { extreme = v } else if v - extreme >= least { count += 1; direction = 1; extreme = v }
            }
        }
        return count
    }

    /// The convex hull (Andrew's monotone chain), anticlockwise.
    static func convexHull(_ pts: [V]) -> [V] {
        let sorted = pts.sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: V, _ a: V, _ b: V) -> Double { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [V] = [], upper: [V] = []
        for p in sorted {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in sorted.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast() + upper.dropLast())
    }

    /// The share of a path's points well inside its hull: further from its edge than 15% of the
    /// hull's breadth across its length.
    static func deepShare(_ path: [V], hull: [V]) -> Double {
        guard hull.count >= 3, !path.isEmpty else { return 0 }
        // The hull's narrower side measured across its own length, so a tilted scribble isn't
        // judged by the bigger upright box round it.
        let axis = mainAxis(hull), across = V(-axis.y, axis.x)
        let spread = hull.map { dot($0, across) }
        let margin = 0.15 * ((spread.max() ?? 0) - (spread.min() ?? 0))
        guard margin > 0 else { return 0 }
        let edges = Array(zip(hull, hull.dropFirst() + [hull[0]]))
        let deep = path.filter { p in edges.allSatisfy { ShapeRecognizer.distance(p, segment: $0.0, $0.1) > margin } }.count
        return Double(deep) / Double(path.count)
    }
}

// MARK: - Who draws on the iPad

/// Whether a finger writes in the iPad's drawing box, as GoodNotes' Stylus setting has it ("Disconnect
/// Apple Pencil" lets a finger draw): PencilKit's `drawingPolicy`, worked out here so it can be tested.
enum DrawingInput {
    enum Policy: Equatable {
        /// A finger writes; two fingers scroll and zoom.
        case anyInput
        /// Only Apple Pencil writes; a finger scrolls, chooses and holds for the page's menu.
        case pencilOnly
        /// As the iPad's own "Only Draw with Apple Pencil" says (before this device has seen a Pencil).
        case system
    }

    /// Set once Apple Pencil has written in the box on this device (not synced): from then on a
    /// finger scrolls from the first touch, rather than until the Pencil next touches the box.
    static let pencilUsedKey = "drawingPencilUsed"

    /// Draw with Finger on: a finger writes. Off: once a Pencil has been used here (this box or
    /// before), only it writes; before that, the iPad's own setting decides. The simulator, which has
    /// no Pencil, lets anything draw unless a test asks for the Pencil-only page (WOL_PENCIL_ONLY).
    static func policy(fingerDraws: Bool, pencilUsed: Bool, simulator: Bool, simulatorPencilOnly: Bool) -> Policy {
        if fingerDraws { return .anyInput }
        if simulator { return simulatorPencilOnly ? .pencilOnly : .anyInput }
        return pencilUsed ? .pencilOnly : .system
    }

    static var pencilUsedHere: Bool { UserDefaults.standard.bool(forKey: pencilUsedKey) }

    /// Remembers that Apple Pencil has written here (not from a debug copy: AppModel.keepsViewSettings).
    @MainActor static func notePencilUsed() {
        guard AppModel.keepsViewSettings, !pencilUsedHere else { return }
        UserDefaults.standard.set(true, forKey: pencilUsedKey)
    }
}

// MARK: - The laser pointer

extension DrawingTools {
    /// GoodNotes' laser pointer: a red dot that follows the Pencil (or the pointer), or a trail that
    /// "will disappear after one second".
    enum LaserStyle: String, Codable, CaseIterable { case dot, trail }
}

/// What the laser pointer shows, in the page's units, and when it has faded. It is never saved: it
/// lives in the drawing box's controller, never in the drawing, and leaves no undo step.
@MainActor
@Observable
final class LaserPointer {
    typealias V = SIMD2<Double>

    /// The trail stays this long after the last touch lifts (GoodNotes: one second), then fades.
    static let trailStays = 1.0
    static let trailFade = 0.35
    /// The dot fades this quickly once the Pencil (or pointer) leaves.
    static let dotFade = 0.25

    private(set) var style: DrawingTools.LaserStyle = .dot
    /// The trail's lines; they fade together after the last one ends.
    private(set) var lines: [[V]] = []
    /// Where the dot is: under the touch, or the hovering Pencil or pointer.
    private(set) var dot: V?
    private(set) var down = false
    /// When the last touch lifted (or the hover left): the fade counts from it.
    private(set) var liftedAt: Date?

    /// Anything to draw now. Stored, and set only when it changes, so the view that shows the laser
    /// isn't redrawn for each point (its own timeline redraws it while it shows).
    private(set) var active = false
    private func showing() { if !active { active = true } }

    func begin(_ p: V, style: DrawingTools.LaserStyle, at now: Date = .now) {
        if !down, opacity(at: now) <= 0 { lines = [] }
        if style != self.style { lines = [] }
        self.style = style
        down = true
        liftedAt = nil
        dot = p
        if style == .trail { lines.append([p]) }
        showing()
    }

    func move(_ p: V) {
        guard down else { return }
        dot = p
        guard style == .trail, var line = lines.popLast() else { return }
        if let last = line.last, ShapeRecognizer.distance(last, p) < 0.5 {
            lines.append(line)
            return
        }
        line.append(p)
        lines.append(line)
    }

    func end(at now: Date = .now) {
        guard down else { return }
        down = false
        liftedAt = now  // the dot or the trail fades from here (expire lets go of it)
        scheduleExpiry()
    }

    /// The Pencil hovering (or the pointer over the page) with the dot: it follows; nil when it leaves.
    func hover(_ p: V?, at now: Date = .now) {
        guard !down else { return }
        style = .dot
        lines = []
        if let p {
            dot = p
            liftedAt = nil
            showing()
        } else if dot != nil, liftedAt == nil {
            liftedAt = now  // it fades where it was
            scheduleExpiry()
        }
    }

    /// How strongly it shows (1 while touching, then fading to 0).
    func opacity(at now: Date) -> Double {
        if down { return 1 }
        guard let liftedAt else { return active ? 1 : 0 }
        let wait = style == .trail ? Self.trailStays : 0
        let fade = style == .trail ? Self.trailFade : Self.dotFade
        let t = now.timeIntervalSince(liftedAt) - wait
        return t <= 0 ? 1 : max(0, 1 - t / fade)
    }

    /// Lets go of what has faded completely.
    func expire(at now: Date = .now) {
        guard !down, opacity(at: now) <= 0 else { return }
        lines = []
        dot = nil
        liftedAt = nil
        active = false
    }

    /// Everything gone at once (another tool chosen).
    func clear() {
        down = false
        lines = []
        dot = nil
        liftedAt = nil
        if active { active = false }
    }

    private func scheduleExpiry() {
        let wait = (style == .trail ? Self.trailStays + Self.trailFade : Self.dotFade) + 0.05
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.expire()
        }
    }
}
