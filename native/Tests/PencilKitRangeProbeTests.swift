import PencilKit
import XCTest
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// When PencilKit works out a masked stroke's `maskedPathRanges` (PencilKit only, no app code; in
/// the Mac suite and WordsOfLifeHandwritingTests, so it runs on iOS too). Printed, 2026-10-16:
///
/// | stroke                          | iOS 26.5 sim  | iOS 27.0 sim, macOS 27.0.1 |
/// |---------------------------------|---------------|----------------------------|
/// | moved (transform set after)     | moved path    | own path                   |
/// | path set while moved            | moved path    | moved path                 |
/// | …then transform = .identity     | own path      | moved path (kept)          |
/// | made anew with .identity        | own path      | own path                   |
/// | init(transform:), or via data   | moved path    | moved path                 |
///
/// 26 reads the ranges against the transform the stroke has when asked; 27 works them out when the
/// path or mask is set, or the stroke made, and keeps them. Both draw every stroke the same (the
/// mask moves with it). PencilStyles.unmoved relies on the one row that's the same everywhere.
final class PencilKitRangeProbeTests: XCTestCase {
    func testProbe() throws {
        #if canImport(UIKit)
        let os = "iOS " + UIDevice.current.systemVersion
        #else
        let os = "macOS " + ProcessInfo.processInfo.operatingSystemVersionString
        #endif
        let points = [CGPoint(x: 100, y: 100), CGPoint(x: 124, y: 124)].enumerated().map { i, p in
            PKStrokePoint(location: p, timeOffset: Double(i) * 0.012, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        // Two "dashes": discs at the line's two ends, in the stroke's own space.
        let maskPath = CGMutablePath()
        maskPath.addEllipse(in: CGRect(x: 96, y: 96, width: 10, height: 10))
        maskPath.addEllipse(in: CGRect(x: 118, y: 118, width: 10, height: 10))
        #if canImport(UIKit)
        let mask = UIBezierPath(cgPath: maskPath)
        #else
        let mask = NSBezierPath(cgPath: maskPath)
        #endif
        let ink = PKInk(.pen, color: .black)
        let shift = CGAffineTransform(translationX: 24, y: 24)
        let original = PKStroke(ink: ink, path: path, transform: .identity, mask: mask)
        var moved = original; moved.transform = shift
        var made = moved; made.path = PKStrokePath(controlPoints: Array(moved.path), creationDate: path.creationDate.addingTimeInterval(0.001))
        var reset = made; reset.transform = .identity
        let fresh = PKStroke(ink: made.ink, path: made.path, transform: .identity, mask: made.mask)
        let initShifted = PKStroke(ink: ink, path: path, transform: shift, mask: mask)
        let viaData = try PKDrawing(data: PKDrawing(strokes: [made]).dataRepresentation()).strokes[0]
        func r(_ s: PKStroke) -> String { s.maskedPathRanges.map { String(format: "%.3f–%.3f", $0.lowerBound, $0.upperBound) }.joined(separator: ", ") }
        var lines = ["PROBE \(os)"]
        lines.append("PROBE original            \(r(original))")
        lines.append("PROBE moved (transform)   \(r(moved))")
        lines.append("PROBE moved, path set     \(r(made))")
        lines.append("PROBE  …then identity     \(r(reset))")
        lines.append("PROBE  …rebuilt identity  \(r(fresh))")
        lines.append("PROBE init(transform:)    \(r(initShifted))")
        lines.append("PROBE  …through data      \(r(viaData))")
        // What PencilStyles.unmoved relies on, on every version: made anew, on its own path.
        XCTAssertEqual(fresh.maskedPathRanges, original.maskedPathRanges)
        XCTAssertEqual(original.maskedPathRanges.count, 2)
        // How each is drawn: both discs, where the stroke is moved to.
        var drawn: [String] = []
        for (name, s) in [("moved", moved), ("moved, path set", made)] {
            let rect = CGRect(x: 0, y: 0, width: 200, height: 200)
            #if canImport(UIKit)
            let cg = try XCTUnwrap(PKDrawing(strokes: [s]).image(from: rect, scale: 1).cgImage)
            #else
            let cg = try XCTUnwrap(PKDrawing(strokes: [s]).image(from: rect, scale: 1).cgImage(forProposedRect: nil, context: nil, hints: nil))
            #endif
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(cg, in: rect)
            let px = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            var inked: [(Int, Int)] = []
            for y in 0..<200 { for x in 0..<200 where px[y * 800 + x * 4 + 3] > 60 { inked.append((x, y)) } }
            let xs = inked.map(\.0), ys = inked.map(\.1)
            let summary = "\(inked.count) px, x \(xs.min() ?? -1)–\(xs.max() ?? -1), rows \(ys.min() ?? -1)–\(ys.max() ?? -1)"
            drawn.append(summary)
            lines.append("PROBE drawn \(name): \(summary)")
        }
        XCTAssertEqual(drawn[0], drawn[1], "drawn the same")
        print(lines.joined(separator: "\n"))
    }
}
