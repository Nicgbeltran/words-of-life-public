import CoreGraphics
import Foundation

/// A text box chosen with a tap, as GoodNotes has it (measured by hand in Goodnotes 7.1.27,
/// 2026-10-06): a thin outline at the box's edges and a blue pill on its left and right sides, no
/// corners or turning handle. A pill's drag sets the box's width: the words wrap again at the same
/// size and the box's height follows them. A drag inside moves the box at once. Scaling and turning
/// come from the lasso (choose it with a loop, then Resize). Option (Alt) on a keyboard resizes from
/// the centre; a locked box stays put. Everything is in the page's units, turned with the box.
enum TextBoxes {
    typealias Text = DrawingData.Text

    enum Handle: Equatable { case left, right, inside }

    /// The pills' places on the page: the middles of the box's left and right sides.
    static func pills(_ t: Text) -> [(Handle, CGPoint)] {
        let b = DrawingTexts.box(t), turn = DrawingTexts.turning(t)
        return [(Handle.left, CGPoint(x: b.minX, y: b.midY)), (Handle.right, CGPoint(x: b.maxX, y: b.midY))].map { ($0.0, $0.1.applying(turn)) }
    }

    /// The handle a touch at `p` takes, `reach` units round each pill; a touch on the box moves it.
    static func handle(at p: CGPoint, of t: Text, reach: Double) -> Handle? {
        for (side, q) in pills(t) where hypot(p.x - q.x, p.y - q.y) <= reach { return side }
        return DrawingTexts.contains(t, p, slop: reach / 3) ? .inside : nil
    }

    /// The box after dragging `handle` from `start` to `p` (both page points), on a page of `page`
    /// units (as far down as it can grow). `centred` resizes from the centre (Option).
    static func dragged(_ t: Text, _ handle: Handle, from start: CGPoint, to p: CGPoint, centred: Bool, page: CGSize) -> Text {
        guard !t.locked else { return t }
        var out = t
        switch handle {
        case .inside:
            out.x = DrawingFormat.round1(min(max(t.padding, t.x + p.x - start.x), max(t.padding, page.width - DrawingFormat.leastTextWidth)))
            out.y = DrawingFormat.round1(min(max(t.padding, t.y + p.y - start.y), page.height))
            return out
        case .left, .right:
            let toBox = DrawingTexts.turning(t, inverse: true), toPage = DrawingTexts.turning(t)
            let local = p.applying(toBox)
            let frame = DrawingTexts.frame(t), c = DrawingTexts.center(t), pad = t.padding
            let right = handle == .right
            let edge = local.x + (right ? -pad : pad)
            var width = centred ? 2 * abs(edge - c.x) : right ? edge - frame.minX : frame.maxX - edge
            width = min(max(DrawingFormat.leastTextWidth, width), page.width)
            out.width = DrawingFormat.round1(width)
            if t.isPhoto {
                // A photo keeps its shape: its height follows its width.
                out.height = DrawingFormat.round1(width * frame.height / max(frame.width, 1))
            } else {
                // The height follows the words, as GoodNotes' does.
                out.height = nil
            }
            let height = DrawingTexts.frame(out).height
            let midX = centred ? c.x : right ? frame.minX + out.width / 2 : frame.maxX - out.width / 2
            let middle = CGPoint(x: midX, y: frame.minY + height / 2)
            return DrawingTexts.placing(out, center: middle.applying(toPage), width: page.width, height: page.height)
        }
    }

    /// The Text tool's box grows as it's typed in, to the right, up to 72% of the page's width (or
    /// the page's edge), then wraps (measured in Goodnotes 7.1).
    static func grown(_ t: Text, pageWidth: Double) -> Text {
        var out = t
        let most = max(DrawingFormat.leastTextWidth, min(0.72 * pageWidth, pageWidth - t.x - t.padding))
        out.width = DrawingFormat.round1(min(most, max(DrawingFormat.leastTextWidth, DrawingTexts.naturalWidth(t) + 2)))
        return out
    }
}
