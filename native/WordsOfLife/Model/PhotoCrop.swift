import CoreGraphics
import Foundation

/// A photo's crop on the handwritten page (lane photo-crop, docs/lanes/photo-crop.md): GoodNotes'
/// Crop, Rectangle or Freehand. The photo itself never changes; its box keeps the outline of what
/// shows (`DrawingData.Text.crop`), as x, y pairs from 0 to 1 across and down the whole photo, so a
/// later Crop shows the whole photo again with the shape, to change or Reset.
///
/// Its kind is in its shape: a Rectangle is exactly four corners, top left, top right, bottom right,
/// bottom left; a Freehand loop has five points or more (`freehand` never makes fewer).
enum PhotoCrop {
    static let mostPoints = 500

    enum Kind: String, CaseIterable, Identifiable {
        case rectangle = "Rectangle", freehand = "Freehand"
        var id: String { rawValue }
    }

    /// A Crop asked for: which box, and the box as it was then (the sheet's Crop applies only to that).
    struct Job: Identifiable, Equatable {
        let id = UUID()
        let index: Int
        let box: DrawingData.Text
        /// The page's width, for whether a crop's box fits it (`cropped`).
        let pageWidth: Double
    }

    /// The box Crop works on: one photo chosen and nothing else, not locked, its picture on this
    /// device (not still coming from iCloud).
    static func target(_ texts: [DrawingData.Text], chosen: [Int], others: Int) -> Int? {
        guard others == 0, chosen.count == 1, let i = chosen.first, texts.indices.contains(i), let uid = texts[i].photo,
              !texts[i].locked, PagePhotos.image(uid) != nil else { return nil }
        return i
    }

    // MARK: The shape

    static func points(_ crop: [Double]) -> [CGPoint] {
        stride(from: 0, to: crop.count - 1, by: 2).map { CGPoint(x: crop[$0], y: crop[$0 + 1]) }
    }

    static func kind(_ crop: [Double]) -> Kind { isRectangle(crop) ? .rectangle : .freehand }

    static func isRectangle(_ crop: [Double]) -> Bool {
        guard crop.count == 8 else { return false }
        let p = points(crop)
        return p[0].y == p[1].y && p[2].y == p[3].y && p[0].x == p[3].x && p[1].x == p[2].x && p[0].x < p[1].x && p[0].y < p[3].y
    }

    /// What `DrawingFormat.checked` and server/drawings.py's check_drawing accept: an even count of
    /// numbers from 0 to 1, each to 4 decimals, four points only as a Rectangle, at most 500 points,
    /// and a shape that keeps something (2% across and down, and an outline round 0.04% of the photo,
    /// not a line or a point). The sizes are worked in whole ten-thousandths, exactly, as Python
    /// works them: in floating point the two could round the last digit apart at the boundary.
    static func isValid(_ crop: [Double]) -> Bool {
        guard crop.count % 2 == 0, (8...(2 * mostPoints)).contains(crop.count),
              crop.allSatisfy({ $0.isFinite && (0...1).contains($0) && round4($0) == $0 }) else { return false }
        if crop.count == 8, !isRectangle(crop) { return false }
        let u = crop.map { Int(($0 * 10000).rounded()) }
        let xs = stride(from: 0, to: u.count, by: 2).map { u[$0] }, ys = stride(from: 1, to: u.count, by: 2).map { u[$0] }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return false }
        var twice = 0
        for i in xs.indices {
            let j = (i + 1) % xs.count
            twice += xs[i] * ys[j] - xs[j] * ys[i]
        }
        // 2% is 200 ten-thousandths; 0.04% of the photo is 0.0004 × 10⁸, twice over for the formula.
        return maxX - minX >= 200 && maxY - minY >= 200 && abs(twice) >= 80_000
    }

    static func bounds(_ crop: [Double]) -> CGRect {
        let p = points(crop)
        guard let minX = p.map(\.x).min(), let maxX = p.map(\.x).max(), let minY = p.map(\.y).min(), let maxY = p.map(\.y).max() else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The outline's area (the shoelace formula), whichever way round it was drawn.
    static func area(_ p: [CGPoint]) -> Double {
        guard p.count > 2 else { return 0 }
        var sum = 0.0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            sum += Double(a.x * b.y - b.x * a.y)
        }
        return abs(sum) / 2
    }

    static func round4(_ v: Double) -> Double { (v * 10000).rounded() / 10000 }

    /// A Rectangle crop of `r` (0–1 across and down the photo), or nil when it keeps the whole photo
    /// (no crop) or too little to keep.
    static func rectangle(_ r: CGRect) -> [Double]? {
        let x0 = round4(max(0, min(1, r.minX))), x1 = round4(max(0, min(1, r.maxX)))
        let y0 = round4(max(0, min(1, r.minY))), y1 = round4(max(0, min(1, r.maxY)))
        if x0 == 0, y0 == 0, x1 == 1, y1 == 1 { return nil }
        let crop = [x0, y0, x1, y0, x1, y1, x0, y1]
        return isValid(crop) ? crop : nil
    }

    /// A Freehand crop of the loop drawn round what's kept (0–1 across and down the photo): kept on
    /// the photo, rounded, thinned to at most 500 points, with points that round alike once; or nil
    /// when it keeps too little to be a crop (a line, a dot, a scribble without a middle).
    static func freehand(_ loop: [CGPoint]) -> [Double]? {
        var kept: [CGPoint] = []
        for p in loop {
            let q = CGPoint(x: round4(max(0, min(1, Double(p.x)))), y: round4(max(0, min(1, Double(p.y)))))
            if q != kept.last { kept.append(q) }
        }
        if kept.count > 1, kept.first == kept.last { kept.removeLast() }
        if kept.count > mostPoints {
            let step = Double(kept.count) / Double(mostPoints)
            kept = (0..<mostPoints).map { kept[Int(Double($0) * step)] }
        }
        guard kept.count >= 5 else { return nil }
        let crop = kept.flatMap { [Double($0.x), Double($0.y)] }
        return isValid(crop) ? crop : nil
    }

    /// The least Crop Photo's Rectangle frame may keep while it's dragged (a crop keeps at least 2%).
    static let leastFrame = 0.04

    /// Crop Photo's Rectangle frame between two points (0–1 over the photo), at least `leastFrame`
    /// across and down and on the photo: at an edge it grows inwards, never to nothing.
    static func frame(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        func span(_ p: Double, _ q: Double) -> (Double, Double) {
            var lo = min(p, q), hi = max(p, q)
            if hi - lo < leastFrame {
                if q < p { lo = hi - leastFrame } else { hi = lo + leastFrame }
                if lo < 0 { (lo, hi) = (0, leastFrame) }
                if hi > 1 { (lo, hi) = (1 - leastFrame, 1) }
            }
            return (lo, hi)
        }
        let (minX, maxX) = span(a.x, b.x), (minY, maxY) = span(a.y, b.y)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    // MARK: The box

    /// Where the photo's kept part shows in its box's inside `b` (page units): the part's shape,
    /// fitted and centred, as an uncropped photo is; and where the whole photo would lie for that.
    static func layout(in b: CGRect, crop: [Double]?, pixelWidth: Int, pixelHeight: Int) -> (shown: CGRect, whole: CGRect) {
        let part = crop.map(bounds) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let pw = Double(max(pixelWidth, 1)), ph = Double(max(pixelHeight, 1))
        let partW = max(Double(part.width) * pw, 1e-9), partH = max(Double(part.height) * ph, 1e-9)
        let scale = min(Double(b.width) / partW, Double(b.height) / partH)
        let shown = CGRect(x: Double(b.midX) - partW * scale / 2, y: Double(b.midY) - partH * scale / 2, width: partW * scale, height: partH * scale)
        let whole = CGRect(x: Double(shown.minX) - Double(part.minX) * pw * scale, y: Double(shown.minY) - Double(part.minY) * ph * scale,
                           width: pw * scale, height: ph * scale)
        return (shown, whole)
    }

    /// The box after cropping `box` (a photo's) to `crop` (nil: the whole photo again): what's kept
    /// stays where it shows on the page (a turned box turns about its new centre), never narrower
    /// than a text box may be (it grows about the kept part's centre), never wider than the page or
    /// taller than a page can be (it shrinks about its centre, shape kept), and on the page. Nil when
    /// no box can do all that (a sliver of a very tall photo): the crop is refused, not saved broken.
    /// The box's own frame is what shows; its padding lies round it (DrawingTexts.box).
    static func cropped(_ box: DrawingData.Text, to crop: [Double]?, pixelWidth: Int, pixelHeight: Int, pageWidth: Double) -> DrawingData.Text? {
        let pad = box.padding
        let content = DrawingTexts.frame(box)
        let whole = layout(in: content, crop: box.crop, pixelWidth: pixelWidth, pixelHeight: pixelHeight).whole
        let part = crop.map(bounds) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        var kept = CGRect(x: whole.minX + part.minX * whole.width, y: whole.minY + part.minY * whole.height,
                          width: part.width * whole.width, height: part.height * whole.height)
        func scaled(_ r: CGRect, _ s: Double) -> CGRect {
            CGRect(x: r.midX - r.width * s / 2, y: r.midY - r.height * s / 2, width: r.width * s, height: r.height * s)
        }
        let least = DrawingFormat.leastTextWidth
        if kept.width < least { kept = scaled(kept, least / max(kept.width, 1e-9)) }
        // Its size fits the page as a page starts (the old limit); where it stands follows the page,
        // which may have been grown past that (lane tall-pages).
        let roomX = pageWidth - 2 * pad, roomY = Double(DrawingFormat.oldMaxHeight) - 1 - 2 * pad
        if kept.width > roomX || kept.height > roomY { kept = scaled(kept, min(roomX / kept.width, roomY / kept.height)) }
        guard kept.width >= least - 0.05, kept.height >= 1 else { return nil }
        if box.angle != 0 {
            // The new box turns about its own centre: put that centre where the old turn shows it.
            let turned = CGPoint(x: kept.midX, y: kept.midY).applying(DrawingTexts.turning(box))
            kept.origin = CGPoint(x: turned.x - kept.width / 2, y: turned.y - kept.height / 2)
        }
        kept.origin.x = min(max(pad, kept.minX), max(pad, pageWidth - pad - kept.width))
        kept.origin.y = min(max(pad, kept.minY), max(pad, Double(DrawingFormat.maxHeight) - 1 - pad - kept.height))
        var t = box
        t.x = DrawingFormat.round1(max(0, kept.minX))
        t.y = DrawingFormat.round1(max(0, kept.minY))
        t.width = max(least, DrawingFormat.round1(kept.width))
        t.height = DrawingFormat.round1(kept.height)
        t.crop = crop
        return t
    }

    // MARK: Drawing

    /// The clip for a cropped photo shown in `b`: the Rectangle's part with the box's corners, or
    /// the Freehand loop laid over the whole photo.
    static func clip(in b: CGRect, crop: [Double], pixelWidth: Int, pixelHeight: Int, radius: Double) -> CGPath {
        let (shown, whole) = layout(in: b, crop: crop, pixelWidth: pixelWidth, pixelHeight: pixelHeight)
        if isRectangle(crop) {
            let corner = max(0, min(radius, shown.width / 2, shown.height / 2))
            return CGPath(roundedRect: shown, cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        let path = CGMutablePath()
        path.addLines(between: points(crop).map { CGPoint(x: whole.minX + $0.x * whole.width, y: whole.minY + $0.y * whole.height) })
        path.closeSubpath()
        return path
    }
}
