import CoreGraphics
import Foundation

/// A text box chosen with a tap, as GoodNotes has it (measured by hand in Goodnotes 7.1.27,
/// 2026-10-06): a thin outline at the box's edges and a blue pill on its left and right sides. A
/// pill's drag sets the box's width: the words wrap again at the same size and the box's height
/// follows them. A drag inside moves the box at once. Option (Alt) on a keyboard resizes from the
/// centre; a locked box stays put. Everything is in the page's units, turned with the box.
///
/// A photo chosen with a tap has Goodnotes' handles for a picture instead (lane photo-handles,
/// the author's screenshot of 2026-12-06): white corner squares that resize it from the opposite
/// corner, its shape kept; round handles at the middle of each side that crop that edge (the same
/// Rectangle crop Crop Photo writes, PhotoCrop.swift: the photo is never squashed); and Rotate on a
/// short stem under the bottom edge. The lasso's Resize still scales and turns mixed selections.
enum TextBoxes {
    typealias Text = DrawingData.Text

    enum Handle: Equatable {
        case left, right, top, bottom
        /// A photo's corner, 0 top left, then clockwise: resizes it from the opposite corner.
        case corner(Int)
        /// A photo's Rotate, under the bottom edge: turns it about its centre.
        case rotate
        case inside

        var isSide: Bool { [.left, .right, .top, .bottom].contains(self) }
    }

    /// The pills' places on the page: the middles of the box's left and right sides.
    static func pills(_ t: Text) -> [(Handle, CGPoint)] {
        let b = DrawingTexts.box(t), turn = DrawingTexts.turning(t)
        return [(Handle.left, CGPoint(x: b.minX, y: b.midY)), (Handle.right, CGPoint(x: b.maxX, y: b.midY))].map { ($0.0, $0.1.applying(turn)) }
    }

    /// The least a photo shows across or down on screen, in points, for its side handles to show
    /// beside its corners (smaller, the corners would be under a finger's side handles).
    static let leastSidesOnScreen = 64.0

    /// Whether a chosen photo shows its side handles, as Crop would take it: unlocked, its picture
    /// on this device (`pixels`, its size), not cut round by a Freehand loop (a loop's edge isn't a
    /// line), and at least `leastSidesOnScreen` points across and down at `scale` points a unit.
    static func photoSides(_ t: Text, pixels: CGSize?, scale: Double) -> Bool {
        guard t.isPhoto, !t.locked, let pixels, pixels.width >= 1, pixels.height >= 1 else { return false }
        if let crop = t.crop, !PhotoCrop.isRectangle(crop) { return false }
        let b = DrawingTexts.box(t)
        return min(b.width, b.height) * scale >= leastSidesOnScreen
    }

    /// Where each handle of a chosen box shows on the page. Words: the two pills. A photo: its four
    /// corners, its four sides when `sides`, and Rotate `lift` units under its bottom edge.
    static func handles(_ t: Text, lift: Double, sides: Bool) -> [(Handle, CGPoint)] {
        guard t.isPhoto else { return pills(t) }
        let b = DrawingTexts.box(t), turn = DrawingTexts.turning(t)
        var out: [(Handle, CGPoint)] = [
            (.corner(0), CGPoint(x: b.minX, y: b.minY)), (.corner(1), CGPoint(x: b.maxX, y: b.minY)),
            (.corner(2), CGPoint(x: b.maxX, y: b.maxY)), (.corner(3), CGPoint(x: b.minX, y: b.maxY)),
        ]
        if sides {
            out += [(.left, CGPoint(x: b.minX, y: b.midY)), (.right, CGPoint(x: b.maxX, y: b.midY)),
                    (.top, CGPoint(x: b.midX, y: b.minY)), (.bottom, CGPoint(x: b.midX, y: b.maxY))]
        }
        out.append((.rotate, CGPoint(x: b.midX, y: b.maxY + lift)))
        return out.map { ($0.0, $0.1.applying(turn)) }
    }

    /// Rotate's stem on the page: from the bottom edge's middle to the handle.
    static func rotateStem(_ t: Text, lift: Double) -> (CGPoint, CGPoint) {
        let b = DrawingTexts.box(t), turn = DrawingTexts.turning(t)
        return (CGPoint(x: b.midX, y: b.maxY).applying(turn), CGPoint(x: b.midX, y: b.maxY + lift).applying(turn))
    }

    /// The handle a touch at `p` takes: the nearest within `reach` units; else a touch on the box
    /// moves it. A photo's handles need `lift` and `sides` as `handles` shows them.
    static func handle(at p: CGPoint, of t: Text, reach: Double, lift: Double = 30, sides: Bool = false) -> Handle? {
        let near = handles(t, lift: lift, sides: sides)
            .map { ($0.0, hypot(p.x - $0.1.x, p.y - $0.1.y)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }
        if let near { return near.0 }
        return DrawingTexts.contains(t, p, slop: reach / 3) ? .inside : nil
    }

    /// The box after dragging `handle` from `start` to `p` (both page points), on a page of `page`
    /// units (as far down as it can grow). `centred` resizes from the centre (Option). A photo's
    /// side crops need its picture's size, `pixels`; without it they change nothing.
    static func dragged(_ t: Text, _ handle: Handle, from start: CGPoint, to p: CGPoint, centred: Bool, page: CGSize, pixels: CGSize? = nil) -> Text {
        guard !t.locked else { return t }
        var out = t
        switch handle {
        case .inside:
            out.x = DrawingFormat.round1(min(max(t.padding, t.x + p.x - start.x), max(t.padding, page.width - DrawingFormat.leastTextWidth)))
            out.y = DrawingFormat.round1(min(max(t.padding, t.y + p.y - start.y), page.height))
            return out
        case .corner(let i):
            return t.isPhoto ? resized(t, corner: i, from: start, to: p, centred: centred, page: page) : t
        case .rotate:
            guard t.isPhoto else { return t }
            let c = DrawingTexts.center(t)
            let turn = atan2(p.y - c.y, p.x - c.x) - atan2(start.y - c.y, start.x - c.x)
            out.angle = DrawingTexts.normalized(t.angle + turn * 180 / .pi)
            return out
        case .top, .bottom:
            guard t.isPhoto, let pixels else { return t }
            return croppedEdge(t, handle, from: start, to: p, page: page, pixels: pixels)
        case .left, .right:
            if t.isPhoto {
                guard let pixels else { return t }
                return croppedEdge(t, handle, from: start, to: p, page: page, pixels: pixels)
            }
            let toBox = DrawingTexts.turning(t, inverse: true), toPage = DrawingTexts.turning(t)
            let local = p.applying(toBox)
            let frame = DrawingTexts.frame(t), c = DrawingTexts.center(t), pad = t.padding
            let right = handle == .right
            let edge = local.x + (right ? -pad : pad)
            var width = centred ? 2 * abs(edge - c.x) : right ? edge - frame.minX : frame.maxX - edge
            width = min(max(DrawingFormat.leastTextWidth, width), page.width)
            out.width = DrawingFormat.round1(width)
            // The height follows the words, as GoodNotes' does.
            out.height = nil
            let height = DrawingTexts.frame(out).height
            let midX = centred ? c.x : right ? frame.minX + out.width / 2 : frame.maxX - out.width / 2
            let middle = CGPoint(x: midX, y: frame.minY + height / 2)
            return DrawingTexts.placing(out, center: middle.applying(toPage), width: page.width, height: page.height)
        }
    }

    /// What VoiceOver calls a handle: the app's words, Resize, Crop and Rotate (a words' box's pills
    /// keep theirs).
    static func label(_ h: Handle, photo: Bool) -> String? {
        switch h {
        case .left: return photo ? "Crop the left edge" : "Resize left"
        case .right: return photo ? "Crop the right edge" : "Resize right"
        case .top: return "Crop the top edge"
        case .bottom: return "Crop the bottom edge"
        case .corner(let i): return ["Resize from the top left corner", "Resize from the top right corner",
                                     "Resize from the bottom right corner", "Resize from the bottom left corner"][min(max(i, 0), 3)]
        case .rotate: return "Rotate"
        case .inside: return nil
        }
    }

    /// The largest a photo's picture may be, as Crop's box: the page's width and the first page's
    /// height, less its padding (a box taller than that couldn't be saved by older builds).
    static func photoRoom(_ t: Text, pageWidth: Double) -> CGSize {
        CGSize(width: pageWidth - 2 * t.padding, height: Double(DrawingFormat.oldMaxHeight) - 1 - 2 * t.padding)
    }

    /// A photo resized by its corner `i`, from the opposite corner (or its centre), its shape kept:
    /// the drag's move along the corner's diagonal sets the size. It stops at 40 units wide and at
    /// `photoRoom`; a photo whose shape can't keep both is left as it is.
    static func resized(_ t: Text, corner i: Int, from start: CGPoint, to p: CGPoint, centred: Bool, page: CGSize) -> Text {
        let toBox = DrawingTexts.turning(t, inverse: true)
        let a = start.applying(toBox), q = p.applying(toBox)
        let b = DrawingTexts.box(t), f = DrawingTexts.frame(t), pad = t.padding
        let corners = [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY), CGPoint(x: b.minX, y: b.maxY)]
        guard corners.indices.contains(i), f.width > 0, f.height > 0 else { return t }
        let anchor = centred ? CGPoint(x: b.midX, y: b.midY) : corners[(i + 2) % 4]
        // How far the frame's own corner has gone along the diagonal, as a factor of the frame.
        let corner = corners[i], frameCorner = CGPoint(x: corner.x + (corner.x < anchor.x ? pad : -pad), y: corner.y + (corner.y < anchor.y ? pad : -pad))
        let frameAnchor = centred ? anchor : CGPoint(x: anchor.x + (anchor.x < corner.x ? pad : -pad), y: anchor.y + (anchor.y < corner.y ? pad : -pad))
        let along = CGPoint(x: frameCorner.x - frameAnchor.x, y: frameCorner.y - frameAnchor.y)
        let length = along.x * along.x + along.y * along.y
        guard length > 0 else { return t }
        let moved = CGPoint(x: frameCorner.x + q.x - a.x - frameAnchor.x, y: frameCorner.y + q.y - a.y - frameAnchor.y)
        let room = photoRoom(t, pageWidth: page.width)
        let least = DrawingFormat.leastTextWidth / f.width
        var most = min(room.width / f.width, room.height / f.height)
        if t.angle == 0 {
            // Upright, the opposite corner stays put: no bigger than the page beside it allows.
            let width = centred ? 2 * min(f.midX - pad, page.width - pad - f.midX)
                : frameAnchor.x < frameCorner.x ? page.width - pad - frameAnchor.x : frameAnchor.x - pad
            let height = centred ? 2 * (f.midY - pad) : frameAnchor.y < frameCorner.y ? Double.infinity : frameAnchor.y - pad
            most = min(most, width / f.width, height / f.height)
        }
        guard most >= least else { return t }
        let k = min(most, max(least, (moved.x * along.x + moved.y * along.y) / length))
        let w = DrawingFormat.round1(f.width * k), h = DrawingFormat.round1(f.height * k)
        guard w >= DrawingFormat.leastTextWidth, w <= room.width + 0.05, h <= room.height + 0.05 else { return t }
        // The new frame in the box's own (unturned) space, against its anchor.
        let x0 = centred ? f.midX - w / 2 : frameAnchor.x < frameCorner.x ? frameAnchor.x : frameAnchor.x - w
        let y0 = centred ? f.midY - h / 2 : frameAnchor.y < frameCorner.y ? frameAnchor.y : frameAnchor.y - h
        let middle = CGPoint(x: x0 + w / 2, y: y0 + h / 2).applying(DrawingTexts.turning(t))
        var out = t
        out.width = w
        out.height = h
        out.x = DrawingFormat.round1(min(max(pad, middle.x - w / 2), max(pad, page.width - pad - w)))
        out.y = DrawingFormat.round1(min(max(pad, middle.y - h / 2), max(pad, Double(DrawingFormat.maxHeight) - 1 - pad - h)))
        return out
    }

    /// A photo with the edge of side `handle` moved by the drag from `start` to `p`: cropped in or
    /// given back up to the photo's own edge, the other edges where they were. Worked from where
    /// the picture shows in its box (PhotoCrop.layout), in whole ten-thousandths as the crop keeps
    /// them: at least 2% and 40 units from the far edge, no more than `photoRoom`; the whole photo
    /// is no crop. Crop Photo's box (PhotoCrop.cropped) does the rest; the last good box stands
    /// when it can't.
    static func croppedEdge(_ t: Text, _ handle: Handle, from start: CGPoint, to p: CGPoint, page: CGSize, pixels: CGSize) -> Text {
        guard handle.isSide, t.isPhoto, !(t.crop.map { !PhotoCrop.isRectangle($0) } ?? false) else { return t }
        let pw = Int(pixels.width.rounded()), ph = Int(pixels.height.rounded())
        guard pw > 0, ph > 0 else { return t }
        let toBox = DrawingTexts.turning(t, inverse: true)
        let a = start.applying(toBox), q = p.applying(toBox)
        let f = DrawingTexts.frame(t)
        let whole = PhotoCrop.layout(in: f, crop: t.crop, pixelWidth: pw, pixelHeight: ph).whole
        guard whole.width > 0, whole.height > 0 else { return t }
        let part = t.crop.map(PhotoCrop.bounds) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        func tenK(_ v: Double) -> Int { Int((v * 10000).rounded()) }
        var x0 = tenK(part.minX), x1 = tenK(part.maxX), y0 = tenK(part.minY), y1 = tenK(part.maxY)
        let room = photoRoom(t, pageWidth: page.width)
        let horizontal = handle == .left || handle == .right
        let span = horizontal ? x1 - x0 : y1 - y0
        let length = Double(horizontal ? whole.width : whole.height)
        // The least: 2% of the photo and 40 units, never more than it keeps now; the most: the room.
        let least = min(span, max(200, Int((DrawingFormat.leastTextWidth / length * 10000).rounded(.up))))
        let most = max(span, Int(((horizontal ? room.width : room.height) / length * 10000).rounded(.down)))
        // The handle's edge is the box's: where it's dragged to, over the whole photo. A box wider or
        // taller than its picture (the lasso's Resize can leave one) loses that blank band first.
        let move = horizontal ? q.x - a.x : q.y - a.y
        switch handle {
        case .left: x0 = min(x1 - least, max(0, x1 - most, tenK((f.minX + move - whole.minX) / whole.width)))
        case .right: x1 = max(x0 + least, min(10000, x0 + most, tenK((f.maxX + move - whole.minX) / whole.width)))
        case .top: y0 = min(y1 - least, max(0, y1 - most, tenK((f.minY + move - whole.minY) / whole.height)))
        default: y1 = max(y0 + least, min(10000, y0 + most, tenK((f.maxY + move - whole.minY) / whole.height)))
        }
        let crop: [Double]?
        if x0 == 0, y0 == 0, x1 == 10000, y1 == 10000 {
            crop = nil
        } else {
            let r = CGRect(x: Double(x0) / 10000, y: Double(y0) / 10000, width: Double(x1 - x0) / 10000, height: Double(y1 - y0) / 10000)
            guard let rect = PhotoCrop.rectangle(r) else { return t }
            crop = rect
        }
        return PhotoCrop.cropped(t, to: crop, pixelWidth: pw, pixelHeight: ph, pageWidth: page.width) ?? t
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

/// The trial's counters for a photo's handles (docs/trials.md, lane photo-handles): one for each
/// kind of drag that changed a photo.
enum PhotoHandlesUse {
    static func feature(_ h: TextBoxes.Handle) -> FeatureCatalog? {
        switch h {
        case .corner: return .photoResize
        case .left, .right, .top, .bottom: return .photoCropEdge
        case .rotate: return .photoRotate
        case .inside: return nil
        }
    }

    @MainActor static func count(_ h: TextBoxes.Handle) {
        switch h {
        case .corner: FeatureUse.count(.photoResize)
        case .left, .right, .top, .bottom: FeatureUse.count(.photoCropEdge)
        case .rotate: FeatureUse.count(.photoRotate)
        case .inside: break
        }
    }
}
