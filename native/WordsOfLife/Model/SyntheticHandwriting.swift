import CoreGraphics
import CoreText
import Foundation

/// Synthetic fixture only: traces a font, never a person's page. Shared by logic and UI fixtures.
enum SyntheticHandwriting {
    /// The UI finding fixture enters the study in the same checked format as a saved page.
    /// Raw font outlines have finer coordinates than immutable writing elements retain.
    static func findingPage() throws -> DrawingData {
        let outlines = written("Finding lantern", x: 30, y: 30) + written("Lev 11:44", x: 30, y: 180)
        // The app's brush retains its explicit control points through PencilKit. An unmarked
        // pen spline is sampled again on loading, so raw font contours aren't stable pen data.
        let strokes = outlines.map { stroke in var stroke = stroke; stroke.tool = "brush"; return stroke }
        return try DrawingFormat.checked(.init(height: 1000, paper: "plain", strokes: strokes))
    }

    static func written(_ text: String, x: Double, y: Double, size: Double = 64) -> [DrawingData.Stroke] {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        var strokes: [DrawingData.Stroke] = []
        var points: [[Double]] = []
        func end() {
            if points.count > 1 { strokes.append(.init(tool: "pen", color: "ink", size: 3, points: points)) }
            points = []
        }
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count), positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for (glyph, at) in zip(glyphs, positions) {
                // The page's y runs down: the outline flipped, its baseline at y + size.
                var transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: x + at.x, ty: y + size)
                guard let path = CTFontCreatePathForGlyph(font, glyph, &transform) else { continue }
                var start: CGPoint?, last = CGPoint.zero
                path.applyWithBlock { element in
                    let e = element.pointee
                    func add(_ p: CGPoint) { points.append([p.x, p.y, 0.5]); last = p }
                    switch e.type {
                    case .moveToPoint: end(); start = e.points[0]; add(e.points[0])
                    case .addLineToPoint: add(e.points[0])
                    case .addQuadCurveToPoint:
                        let c = e.points[0], p = e.points[1], from = last
                        for i in 1...6 {
                            let t = Double(i) / 6
                            add(CGPoint(x: (1 - t) * (1 - t) * from.x + 2 * (1 - t) * t * c.x + t * t * p.x,
                                        y: (1 - t) * (1 - t) * from.y + 2 * (1 - t) * t * c.y + t * t * p.y))
                        }
                    case .addCurveToPoint:
                        let c1 = e.points[0], c2 = e.points[1], p = e.points[2], from = last
                        for i in 1...8 {
                            let t = Double(i) / 8, u = 1 - t
                            add(CGPoint(x: u * u * u * from.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x,
                                        y: u * u * u * from.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y))
                        }
                    case .closeSubpath: if let start { add(start) }; end()
                    @unknown default: break
                    }
                }
                end()
            }
        }
        return strokes
    }

}
