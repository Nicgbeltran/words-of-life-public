import CoreGraphics
import Foundation
import PencilKit
#if canImport(UIKit)
import UIKit
typealias InkMask = UIBezierPath
#else
import AppKit
typealias InkMask = NSBezierPath
#endif

/// What PencilKit can't say about a stroke, kept on the stroke itself (decision 79): the brush pen
/// (drawn with PencilKit's pen ink, at the brush's widths) and a dashed or dotted line (the whole
/// line, shown through a mask of its dashes or dots). Both are marked in the stroke's `randomSeed`,
/// which PencilKit's pen ink doesn't use and which stays with the stroke through the lasso, copies,
/// undo and the eraser: "WOL" in its top three bytes, then which. PencilConversion reads it back,
/// from the stroke's own control points (the format's points it was made from), so a styled stroke
/// comes back as it went in.
///
/// PencilKit's pixel eraser narrows a dashed line's mask, and leaves a stroke for each part of it
/// that still shows: each with the whole line's path (its control points, transform and moment
/// made), and a mask showing only its part. So a line is read back from all its strokes together
/// (`sameLine`): what each shows, on the line's own length (`shown`), and the dashes kept where
/// they were, cut ones cut (DrawingFormat.dashedRuns), nothing the eraser took coming back.
enum PencilStyles {
    static let mark: UInt32 = 0x574F_4C00  // "WOL\0"
    static let brushBit: UInt32 = 1
    static let dashedBit: UInt32 = 2
    static let dottedBit: UInt32 = 4

    /// The seed for a stroke with these styles, or nil for one PencilKit draws as it is.
    static func seed(tool: String, dash: String?) -> UInt32? {
        var bits: UInt32 = 0
        if tool == "brush" { bits |= brushBit }
        if dash == "dashed" { bits |= dashedBit } else if dash == "dotted" { bits |= dottedBit }
        return bits == 0 ? nil : mark | bits
    }

    /// The styles marked on a stroke: its tool ("pen" or "brush") and line style. Nil for a stroke
    /// that isn't marked (pen ink only: the pencil's and highlighter's seeds are PencilKit's own).
    static func styles(_ stroke: PKStroke) -> (tool: String, dash: String?)? {
        guard stroke.ink.inkType == .pen || stroke.ink.inkType == .monoline, stroke.randomSeed & 0xFFFF_FF00 == mark else { return nil }
        let bits = stroke.randomSeed & 0xFF
        let dash: String? = bits & dashedBit != 0 ? "dashed" : bits & dottedBit != 0 ? "dotted" : nil
        return (bits & brushBit != 0 ? "brush" : "pen", dash)
    }

    /// The stroke with its styles marked, and a dashed or dotted line's mask made from its points.
    static func styled(_ stroke: PKStroke, tool: String, dash: String?) -> PKStroke {
        guard let seed = seed(tool: tool, dash: dash) else { return stroke }
        var out = stroke
        out.randomSeed = seed
        if let dash { out.mask = mask(for: out.path, tool: tool, dash: dash) }
        return out
    }

    /// A new piece of a styled stroke (the eraser's cuts), styled as that stroke was.
    static func styled(_ piece: PKStroke, like original: PKStroke) -> PKStroke {
        guard let s = styles(original) else { return piece }
        return styled(piece, tool: s.tool, dash: s.dash)
    }

    /// The format's points for a path's control points, in the path's own space: x, y, pressure.
    static func points(_ path: PKStrokePath) -> [[Double]] {
        path.map { [Double($0.location.x), Double($0.location.y), PencilConversion.pressure($0.force)] }
    }

    /// The format's size of a line along this path, from its points' widths and pressures (what
    /// PencilConversion made them from): the middle of width ÷ the tool's width at that pressure.
    static func size(_ path: PKStrokePath, tool: String) -> Double {
        let sizes = path.compactMap { point -> Double? in
            let factor = DrawingFormat.penWidth(tool: tool, size: 1, pressure: PencilConversion.pressure(point.force))
            return factor > 0 ? Double(point.size.width) / factor : nil
        }.sorted()
        return sizes.isEmpty ? 1 : DrawingFormat.round1(min(60, max(1, sizes[sizes.count / 2])))
    }

    /// The dashes (or dots) of a line drawn along a path: each a piece of the line with round ends,
    /// as wide as the line is there and a little more (for its soft edge).
    static func mask(for path: PKStrokePath, tool: String, dash: String) -> InkMask {
        let line = DrawingData.Stroke(tool: tool, color: "ink", size: size(path, tool: tool), points: points(path), dash: dash)
        let all = CGMutablePath()
        for piece in DrawingFormat.pieces(line) {
            guard let first = piece.points.first else { continue }
            let widest = piece.points.map { DrawingFormat.penWidth(tool: tool, size: line.size, pressure: $0[2]) }.max() ?? 1
            let r = max(0.5, widest / 2) + 0.6
            if piece.points.count == 1 {
                all.addEllipse(in: CGRect(x: first[0] - r, y: first[1] - r, width: r * 2, height: r * 2))
                continue
            }
            let centre = CGMutablePath()
            centre.move(to: CGPoint(x: first[0], y: first[1]))
            for p in piece.points.dropFirst() { centre.addLine(to: CGPoint(x: p[0], y: p[1])) }
            all.addPath(centre.copy(strokingWithWidth: r * 2, lineCap: .round, lineJoin: .round, miterLimit: 1))
        }
        return InkMask(cgPath: all.normalized(using: .winding))
    }

    /// Two strokes are parts of one line as PencilKit's eraser left it: the same marks and ink, the
    /// same moment made, the same place (transform) and the same path, point for point. A lasso's
    /// copy is moved (and made at a moment of its own), so it is never taken for its original.
    static func sameLine(_ a: PKStroke, _ b: PKStroke) -> Bool {
        guard a.randomSeed == b.randomSeed, a.ink.inkType == b.ink.inkType, a.ink.color == b.ink.color,
              a.transform == b.transform, a.path.creationDate == b.path.creationDate,
              a.path.count == b.path.count else { return false }
        return zip(a.path, b.path).allSatisfy { $0.location == $1.location && $0.size == $1.size && $0.force == $1.force }
    }

    /// What a stroke shows of its line, as places along the line's own length (its control points
    /// as straight segments, `along`): each of PencilKit's shown ranges, its ends found on the line
    /// near where PencilKit's spline has them, then checked against the mask itself every quarter
    /// unit (`holds`), so only what the mask holds is kept. All of it when it has no mask.
    static func shown(_ stroke: PKStroke, along at: [Double], points pts: [[Double]]) -> [ClosedRange<Double>] {
        guard let length = at.last, pts.count >= 2 else { return [] }
        guard let mask = stroke.mask else { return [0...length] }
        let box = mask.bounds.insetBy(dx: -0.5, dy: -0.5)
        let step = 0.25
        var out: [ClosedRange<Double>] = []
        for claimed in claimedShown(stroke, along: at, points: pts) {
            let from = max(0, claimed.lowerBound - 0.5), to = min(length, claimed.upperBound + 0.5)
            // The segment `from` falls in (the places only grow from there).
            var lo = 0, hi = at.count - 2
            while lo < hi { let mid = (lo + hi + 1) / 2; if at[mid] <= from { lo = mid } else { hi = mid - 1 } }
            var j = lo
            func point(_ s: Double) -> CGPoint {
                while j < at.count - 2, at[j + 1] < s { j += 1 }
                let span = at[j + 1] - at[j], u = span > 0 ? min(1, max(0, (s - at[j]) / span)) : 0
                return CGPoint(x: pts[j][0] + u * (pts[j + 1][0] - pts[j][0]), y: pts[j][1] + u * (pts[j + 1][1] - pts[j][1]))
            }
            var start: Double?, last = from
            var s = from
            while s <= to + 1e-9 {
                let p = point(min(s, to))
                if box.contains(p), holds(mask, p) {
                    if start == nil { start = s }
                    last = min(s, to)
                } else if let first = start {
                    out.append(max(0, first - step / 2)...min(length, last + step / 2))
                    start = nil
                }
                s += step
            }
            if let first = start { out.append(max(0, first - step / 2)...min(length, last + step / 2)) }
        }
        return out
    }

    /// Whether a mask holds a point (its own fill rule).
    static func holds(_ mask: InkMask, _ p: CGPoint) -> Bool { mask.contains(p) }

    /// The runs of a stroke's points that show: PencilKit's `maskedPathRanges` (unmoved), sampled
    /// every `step`, and of them only the points the mask holds. PencilKit's ranges can't be trusted
    /// alone: once its pixel eraser had cut a dashed line's dash a second time, that dash's mask held
    /// x 693–697 only, and `maskedPathRanges` said the line showed from its start to 697 (iPad
    /// simulator, iOS 26.5, 2026-10-09): saved from those ranges, the erased dashes came back.
    static func visibleRuns(_ stroke: PKStroke, step: CGFloat) -> [[PKStrokePoint]] {
        guard let mask = stroke.mask else { return [Array(stroke.path.interpolatedPoints(in: nil, by: .distance(step)))] }
        let box = mask.bounds.insetBy(dx: -0.5, dy: -0.5)
        var runs: [[PKStrokePoint]] = []
        for range in unmoved(stroke).maskedPathRanges {
            var run: [PKStrokePoint] = []
            for point in stroke.path.interpolatedPoints(in: range, by: .distance(step)) {
                if box.contains(point.location), holds(mask, point.location) {
                    run.append(point)
                } else if !run.isEmpty {
                    runs.append(run)
                    run = []
                }
            }
            if !run.isEmpty { runs.append(run) }
        }
        return runs
    }

    /// PencilKit's own say of what a stroke shows, on the line's length (see `shown`).
    private static func claimedShown(_ stroke: PKStroke, along at: [Double], points pts: [[Double]]) -> [ClosedRange<Double>] {
        let stroke = unmoved(stroke)
        func place(_ t: CGFloat) -> Double {
            let loc = stroke.path.interpolatedLocation(at: t)
            let x = Double(loc.x), y = Double(loc.y)
            let i = min(max(Int(t.rounded(.down)), 0), pts.count - 2)
            var best = (distance: Double.infinity, at: at[i])
            for j in max(0, i - 1)...min(pts.count - 2, i + 1) {
                let ax = pts[j][0], ay = pts[j][1], dx = pts[j + 1][0] - ax, dy = pts[j + 1][1] - ay
                let span = dx * dx + dy * dy
                let u = span > 0 ? min(1, max(0, ((x - ax) * dx + (y - ay) * dy) / span)) : 0
                let d = hypot(ax + u * dx - x, ay + u * dy - y)
                if d < best.distance { best = (d, at[j] + u * (at[j + 1] - at[j])) }
            }
            return best.at
        }
        return stroke.maskedPathRanges.map { r in
            let a = place(r.lowerBound), b = place(r.upperBound)
            return min(a, b)...max(a, b)
        }
    }

    /// The stroke where it was made (no transform), for its `maskedPathRanges`: a stroke made anew
    /// from its ink, path, mask and seed, never moved. PencilKit draws a mask in the stroke's own
    /// space, moving with it, but reads `maskedPathRanges` against the moved path, so a moved line
    /// can seem to show none of itself though all of it is drawn. Where it shows on its own path is
    /// the same wherever it's moved.
    ///
    /// Made anew, not just `transform = .identity`: up to iOS and macOS 26 PencilKit read the ranges
    /// against the transform the stroke had when asked (2026-10-09, macOS 26), but from 27 it works
    /// them out when the path or mask is set (or the stroke made, or read from a drawing's data)
    /// against the transform it has then, and keeps them however the transform changes after
    /// (PencilKitRangeProbeTests, macOS 27.0.1 and the iOS 26.5 and 27.0 simulators, 2026-10-16).
    /// The iPad's Duplicate set a copy's path after moving it (to 0.77.0), so a dashed copy read its
    /// ranges where the moved line meets its own mask: 0.9 of 34 points, and saved as a sliver.
    static func unmoved(_ stroke: PKStroke) -> PKStroke {
        guard stroke.mask != nil else { return stroke }
        return PKStroke(ink: stroke.ink, path: stroke.path, transform: .identity, mask: stroke.mask, randomSeed: stroke.randomSeed)
    }
}
