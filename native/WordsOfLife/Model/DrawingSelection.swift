import CoreGraphics
import Foundation

/// GoodNotes' lasso, in the shared format's units: which strokes a loop (or a rectangle) takes in,
/// the box round them with its handles, and moving, resizing, turning and recolouring them. The
/// Mac's canvas uses it on its strokes; the iPad's uses the same tests on PencilKit's.
enum DrawingSelection {
    typealias V = SIMD2<Double>

    /// A stroke is taken when most of it lies inside the loop (a dot when it does).
    static let enclosedShare = 0.6

    static func selected(_ strokes: [DrawingData.Stroke], loop: [V]) -> [Int] {
        guard loop.count >= 3 else { return [] }
        return strokes.indices.filter { i in
            encloses(loop, points: strokes[i].points.compactMap { $0.count >= 2 ? V($0[0], $0[1]) : nil })
        }
    }

    /// A text box is taken when most of it lies inside the loop, as a stroke or a shape is (the author,
    /// 2026-10-28: "lasso seems to grab more than just what I highlighted in a box"). Lane S2 took a
    /// box the loop touched at all, and with it everything written in the box's rows across the page,
    /// so a loop round a word written beside a verse that grazed the verse's box took the verse and
    /// the rest of that row's writing too. A tap still chooses one box (the canvases' `hitText`).
    static func takes(_ loop: [V], box t: DrawingData.Text) -> Bool {
        encloses(loop, points: DrawingTexts.samples(t))
    }

    /// Writing on a text box the lasso takes goes with it (lane S2, the author, 2026-10-23: "The lasso
    /// must take all not just the verses"): a stroke most of whose points lie on a taken box (its
    /// frame grown by half its type's size), so an underline or a loop round a word that runs past
    /// the lasso's loop still moves with its verse. Writing beside a box goes only when the loop holds
    /// it (2026-10-28, above). `points`: each stroke's points on the page.
    static let onBoxShare = 0.5

    static func onBoxes(_ points: [[V]], boxes: [DrawingData.Text]) -> [Int] {
        let rects = boxes.map { DrawingTexts.bounds($0).insetBy(dx: -0.5 * $0.size, dy: -0.5 * $0.size) }
        guard !rects.isEmpty else { return [] }
        return points.indices.filter { i in
            let p = points[i]
            guard !p.isEmpty else { return false }
            let on = p.filter { v in rects.contains { $0.contains(CGPoint(x: v.x, y: v.y)) } }.count
            return Double(on) >= max(1, onBoxShare * Double(p.count))
        }
    }

    /// What a loop takes of the strokes: those mostly inside it and those on the boxes it takes,
    /// each once, in the drawing's order (Front, Back and Duplicate go by it).
    static func taken(enclosed: [Int], onBoxes: [Int]) -> [Int] {
        Array(Set(enclosed).union(onBoxes)).sorted()
    }

    static func encloses(_ loop: [V], points: [V]) -> Bool {
        guard loop.count >= 3, !points.isEmpty else { return false }
        let inside = points.filter { contains(loop, $0) }.count
        return Double(inside) >= max(1, enclosedShare * Double(points.count))
    }

    /// Even–odd: is the point inside the closed loop?
    static func contains(_ loop: [V], _ p: V) -> Bool {
        var inside = false
        var j = loop.count - 1
        for i in loop.indices {
            let (a, b) = (loop[i], loop[j])
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    static func rectangle(from a: V, to b: V) -> [V] {
        [V(min(a.x, b.x), min(a.y, b.y)), V(max(a.x, b.x), min(a.y, b.y)), V(max(a.x, b.x), max(a.y, b.y)), V(min(a.x, b.x), max(a.y, b.y))]
    }

    /// The box round some strokes, their thickness included.
    static func bounds(_ strokes: [DrawingData.Stroke]) -> CGRect? {
        var box = CGRect.null
        for s in strokes {
            for p in s.points where p.count >= 2 {
                box = box.union(CGRect(x: p[0] - s.size / 2, y: p[1] - s.size / 2, width: s.size, height: s.size))
            }
        }
        return box.isNull ? nil : box
    }

    // MARK: Handles

    enum Handle: Equatable {
        /// A corner (0 top left, then clockwise): resizes from the opposite corner.
        case corner(Int)
        /// The round handle above the box: turns it about its centre.
        case rotate
        /// Inside the box: moves it.
        case inside
    }

    /// The four corners of a box, top left first, clockwise.
    static func corners(_ box: CGRect) -> [V] {
        [V(box.minX, box.minY), V(box.maxX, box.minY), V(box.maxX, box.maxY), V(box.minX, box.maxY)]
    }

    /// Where the turning handle sits: below the bottom middle, `lift` units down (GoodNotes' Rotate
    /// button, measured in Goodnotes 7.1, 2026-10-06).
    static func rotateHandle(_ box: CGRect, lift: Double) -> V { V(box.midX, box.maxY + lift) }

    /// Which handle (if any) a touch at `p` takes, `reach` units around each handle.
    static func handle(at p: V, box: CGRect, reach: Double, lift: Double) -> Handle? {
        if ShapeRecognizer.distance(p, rotateHandle(box, lift: lift)) <= reach { return .rotate }
        for (i, c) in corners(box).enumerated() where ShapeRecognizer.distance(p, c) <= reach { return .corner(i) }
        return box.insetBy(dx: -reach / 2, dy: -reach / 2).contains(CGPoint(x: p.x, y: p.y)) ? .inside : nil
    }

    // MARK: Changes

    static func moving(_ d: V) -> CGAffineTransform { CGAffineTransform(translationX: d.x, y: d.y) }

    static func scaling(about anchor: V, by factor: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: anchor.x, y: anchor.y).scaledBy(x: factor, y: factor).translatedBy(x: -anchor.x, y: -anchor.y)
    }

    static func turning(about centre: V, by radians: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: centre.x, y: centre.y).rotated(by: radians).translatedBy(x: -centre.x, y: -centre.y)
    }

    /// The scale factor for dragging corner `corner` of `box` to `p`, from the opposite corner:
    /// uniform (as GoodNotes keeps handwriting's proportions), no smaller than 12 units across.
    static func resizeFactor(box: CGRect, corner: Int, to p: V) -> (anchor: V, factor: Double) {
        let c = corners(box)
        let anchor = c[(corner + 2) % 4], start = c[corner]
        let along = start - anchor
        let length = (along * along).sum()
        guard length > 0 else { return (anchor, 1) }
        let projected = ((p - anchor) * along).sum() / length
        let least = 12 / max(box.width, box.height, 1)
        return (anchor, max(least, min(20, projected)))
    }

    /// How far a turn has gone: the angle from the box's centre to `start`, then to `p`.
    static func turn(box: CGRect, from start: V, to p: V) -> Double {
        let c = V(box.midX, box.midY)
        return atan2(p.y - c.y, p.x - c.x) - atan2(start.y - c.y, start.x - c.x)
    }

    /// A change followed by the smallest shift that keeps what it moved on the page at the top and
    /// sides (below, the page grows): a long line turned upright about its middle comes back down.
    static func keptOnPage(_ t: CGAffineTransform, box: CGRect, width: Double) -> CGAffineTransform {
        let moved = box.applying(t)
        var dx = 0.0, dy = 0.0
        if moved.minY < 0 { dy = -moved.minY }
        if moved.minX < 0 { dx = -moved.minX } else if moved.maxX > width { dx = max(-moved.minX, width - moved.maxX) }
        return dx == 0 && dy == 0 ? t : t.concatenating(CGAffineTransform(translationX: dx, y: dy))
    }

    /// A move cut back so the box stays on the page.
    static func clampedMove(_ d: V, box: CGRect, width: Double, height: Double) -> V {
        V(min(max(d.x, -box.minX), width - box.maxX), min(max(d.y, -box.minY), height - box.maxY))
    }

    /// A stroke after a change: its points moved (and kept on the page), its thickness scaled
    /// with a resize.
    static func applying(_ t: CGAffineTransform, to s: DrawingData.Stroke, width: Double, height: Double) -> DrawingData.Stroke {
        let scale = Double(abs(t.a * t.d - t.b * t.c)).squareRoot()
        var out = s
        out.size = DrawingFormat.round1(min(60, max(1, s.size * scale)))
        out.points = s.points.map { p in
            guard p.count == 3 else { return p }
            let q = CGPoint(x: p[0], y: p[1]).applying(t)
            return [DrawingFormat.round1(min(width, max(0, q.x))), DrawingFormat.round1(min(height, max(0, q.y))), p[2]]
        }
        return out
    }

    /// Copies a little down and to the right of the originals, as GoodNotes' Duplicate does.
    static let duplicateOffset = V(24, 24)
}
