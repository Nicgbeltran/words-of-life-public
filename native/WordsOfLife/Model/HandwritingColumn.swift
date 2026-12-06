import CoreGraphics
import Foundation

/// A note's handwriting read large beside the text (docs/newcomer-walkthrough.md idea 43): what
/// the author wrote on the iPad during a sermon, read on the Mac (or the iPad) beside Scripture and
/// his typed summary, zoomed and moved about without opening the drawing box. The column beside
/// the text names it `handwriting:<note uid>#<n>`, the note's nth drawing counted from 0, so it
/// still finds the drawing after an edit (editing gives a drawing a new id in the note's text).
enum HandwritingColumn {
    static let prefix = "handwriting:"

    static func id(note: String, index: Int) -> String { "\(prefix)\(note)#\(index)" }

    static func parse(_ column: String) -> (note: String, index: Int)? {
        guard column.hasPrefix(prefix) else { return nil }
        let rest = column.dropFirst(prefix.count)
        let parts = rest.split(separator: "#", maxSplits: 1)
        guard let note = parts.first, !note.isEmpty else { return nil }
        return (String(note), parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
    }

    /// The zoom: from the fitted size up to six times it.
    static func clamp(_ zoom: Double) -> Double { min(6, max(1, zoom)) }

    /// The part of the page to show, in drawing units: the page, or what's written on it (ink and
    /// text boxes) with a margin, so a line written in a corner of a wide page reads large.
    static func region(_ data: DrawingData, page: Bool) -> CGRect {
        let whole = CGRect(x: 0, y: 0, width: max(1, data.width), height: max(1, data.height))
        guard !page, let ink = inkBounds(data) else { return whole }
        let margin = max(24, min(ink.width, ink.height) * 0.06)
        let padded = ink.insetBy(dx: -margin, dy: -margin).intersection(whole)
        // Never narrower than a third of the page, so a single word isn't blown up past reading.
        let least = whole.width / 3
        guard padded.width < least else { return padded }
        let grow = (least - padded.width) / 2
        return CGRect(x: max(0, min(whole.width - least, padded.minX - grow)), y: padded.minY, width: least, height: padded.height)
    }

    /// Where the ink, the text boxes, the shapes and the tape are, or nil on an empty page.
    static func inkBounds(_ data: DrawingData) -> CGRect? {
        var box: CGRect?
        func add(_ r: CGRect) { box = box.map { $0.union(r) } ?? r }
        for s in data.strokes { if let r = bounds(s) { add(r) } }
        for t in data.texts {
            let lines = max(1, t.text.split(separator: "\n", omittingEmptySubsequences: false).count)
            let height = max(t.height ?? 0, Double(lines) * t.size * t.spacing + t.padding * 2)
            add(CGRect(x: t.x, y: t.y, width: t.width, height: height))
        }
        // The Shapes and Tape tools' too: a diagram lower on the page is part of what's written.
        for r in data.objectBounds { add(r) }
        return box
    }

    /// A stroke's box, its width's half around its points.
    static func bounds(_ s: DrawingData.Stroke) -> CGRect? {
        let xs = s.points.compactMap { $0.count > 1 ? $0[0] : nil }, ys = s.points.compactMap { $0.count > 1 ? $0[1] : nil }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        let r = max(1, s.size)
        return CGRect(x: x0 - r, y: y0 - r, width: x1 - x0 + 2 * r, height: y1 - y0 + 2 * r)
    }

    /// The region cut into bands `band` units high, each with the strokes that reach into it, so a
    /// long sermon page is drawn a band at a time as it scrolls (one picture of it all would be
    /// too big to draw at a large zoom).
    struct Band: Identifiable, Equatable {
        var top: Double
        var height: Double
        var strokes: [Int]
        var id: Double { top }
    }

    static func bands(_ data: DrawingData, region: CGRect, band: Double) -> [Band] {
        let boxes = data.strokes.map(bounds)
        var out: [Band] = []
        var top = Double(region.minY)
        let bottom = Double(region.maxY), step = max(50, band)
        while top < bottom {
            let height = min(step, bottom - top)
            let slice = CGRect(x: region.minX, y: top, width: region.width, height: height)
            out.append(Band(top: top, height: height,
                            strokes: boxes.indices.filter { boxes[$0].map { $0.intersects(slice) } ?? false }))
            top += height
        }
        return out
    }
}
