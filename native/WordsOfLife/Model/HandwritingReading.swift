import CoreGraphics
import Foundation
import Vision

/// Handwriting read as words, on this device, so it can be searched (idea 56 of
/// docs/newcomer-walkthrough.md; docs/native-plan.md "Finding things later").
///
/// Apple's on-device text recognition (Vision's `VNRecognizeTextRequest`, accurate, with language
/// correction: it reads handwriting as well as print, on macOS 14 and iOS 18 alike) runs on the
/// drawing drawn afresh in black on white: the pen's strokes only (a highlighter's wash would read
/// as smudges; the words pasted onto the page are words already and are searched as they are).
/// A tall page is read in overlapping bands, so its lines aren't shrunk to nothing, and each line
/// keeps where it is on the page, for showing the part of the page a search found.
///
/// Never on the main thread: `read` is synchronous and takes a second or two for a long page.
enum HandwritingReading {
    /// A line of handwriting read as words, and where on the page it is (the drawing's units).
    struct Line: Codable, Equatable, Sendable {
        var text: String
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var box: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }

    /// Bumped when the way of reading changes, so drawings are read again.
    static let preprocessingVersion = 2
    static var version: Int { preprocessingVersion * 1000 + VNRecognizeTextRequest.currentRevision }

    static var configuration: String {
        #if DEBUG
        if Store.isScratch, let words = ProcessInfo.processInfo.environment["WOL_PAGE_WRITING_WORDS"] { return "Vision/fixture/" + words }
        #endif
        return "Vision/en-US/accurate/\(version)"
    }
    /// Keeps the existing synthetic UI-test seam at the shared index, never a second reader.
    static func readForIndex(_ drawing: DrawingData) throws -> [Line] {
        #if DEBUG
        if Store.isScratch, let words = ProcessInfo.processInfo.environment["WOL_PAGE_WRITING_WORDS"] {
            guard let b = penBounds(drawing) else { return [] }
            return [Line(text: words, x: b.minX, y: b.minY, width: b.width, height: b.height)]
        }
        #endif
        return try readChecked(drawing)
    }

    /// The longest side of a band in pixels, and the band's height for its width: Vision reads a
    /// page-shaped image best, and shrinks a very long one until its lines are unreadable.
    static let pixels = 2200.0
    static let bandRatio = 1.1
    static let overlap = 0.12
    static let margin = 20.0

    /// Where the pen wrote: every pen stroke (not the highlighter), half its width round it.
    static func penBounds(_ d: DrawingData) -> CGRect? {
        var all: CGRect?
        for s in d.strokes where s.tool != "marker" {
            if let b = DrawingPreview.bounds(of: s) { all = all.map { $0.union(b) } ?? b }
        }
        return all
    }

    /// The bands a page is read in, top to bottom (the drawing's units): as wide as the writing,
    /// each `bandRatio` of that tall at most, overlapping by `overlap`.
    static func bands(for ink: CGRect, page: CGRect) -> [CGRect] {
        let area = ink.insetBy(dx: -margin, dy: -margin).intersection(page)
        guard !area.isNull, area.width > 0, area.height > 0 else { return [] }
        let tallest = max(area.width * bandRatio, 200)
        if area.height <= tallest { return [area] }
        var out: [CGRect] = []
        var y = area.minY
        let step = tallest * (1 - overlap)
        while y < area.maxY {
            let h = min(tallest, area.maxY - y)
            out.append(CGRect(x: area.minX, y: y, width: area.width, height: h))
            if y + h >= area.maxY { break }
            y += step
        }
        return out
    }

    /// One band drawn in black on white, pen strokes only, at a scale Vision reads well.
    static func render(_ d: DrawingData, band: CGRect) -> CGImage? {
        let scale = min(3, pixels / max(band.width, band.height))
        let w = Int((band.width * scale).rounded(.up)), h = Int((band.height * scale).rounded(.up))
        guard w > 0, h > 0, let cg = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        cg.setFillColor(gray: 1, alpha: 1)
        cg.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // The page's y runs down; CoreGraphics' up.
        cg.translateBy(x: 0, y: CGFloat(h))
        cg.scaleBy(x: scale, y: -scale)
        cg.translateBy(x: -band.minX, y: -band.minY)
        cg.setStrokeColor(gray: 0, alpha: 1)
        cg.setFillColor(gray: 0, alpha: 1)
        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        for s in d.strokes where s.tool != "marker" {
            guard let b = DrawingPreview.bounds(of: s), b.intersects(band) else { continue }
            let (dot, runs) = DrawingFormat.runs(s)
            if let dot {
                let r = max(dot.r, 1)
                cg.fillEllipse(in: CGRect(x: dot.x - r, y: dot.y - r, width: r * 2, height: r * 2))
            }
            for run in runs {
                guard let first = run.points.first else { continue }
                // At least two pixels wide, so a fine pen still reads.
                cg.setLineWidth(max(run.width, 2 / scale))
                cg.move(to: CGPoint(x: first[0], y: first[1]))
                for p in run.points.dropFirst() { cg.addLine(to: CGPoint(x: p[0], y: p[1])) }
                cg.strokePath()
            }
        }
        return cg.makeImage()
    }

    /// The handwriting on a page as lines of words, top to bottom (none for a page with no pen
    /// strokes). Synchronous: call it off the main thread.
    static func read(_ d: DrawingData) -> [Line] { (try? readChecked(d)) ?? [] }

    static func readChecked(_ d: DrawingData) throws -> [Line] {
        try Task.checkCancellation()
        let page = CGRect(x: 0, y: 0, width: Double(max(d.width, 1)), height: Double(max(d.height, 1)))
        guard let ink = penBounds(d) else { return [] }
        let bands = bands(for: ink, page: page.union(ink.insetBy(dx: -margin, dy: -margin)))
        var lines: [Line] = []
        for (i, band) in bands.enumerated() {
            try Task.checkCancellation()
            guard let image = render(d, band: band) else { throw ScriptureError.invalid("Could not render the handwriting") }
            let request = VNRecognizeTextRequest()
            request.revision = VNRecognizeTextRequest.currentRevision
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-US"]
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])
            try Task.checkCancellation()
            // A line in the overlap belongs to the band it's more inside: the upper band keeps
            // what's above the overlap's middle.
            let top = i == 0 ? band.minY : band.minY + band.height * overlap / 2
            let bottom = i == bands.count - 1 ? band.maxY : band.maxY - band.height * overlap / 2
            for observation in request.results ?? [] {
                guard let best = observation.topCandidates(1).first else { continue }
                let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let bb = observation.boundingBox  // 0–1, from the bottom left
                let box = CGRect(x: band.minX + bb.minX * band.width, y: band.minY + (1 - bb.maxY) * band.height,
                                 width: bb.width * band.width, height: bb.height * band.height)
                guard box.midY >= top, box.midY < bottom else { continue }
                lines.append(Line(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height))
            }
        }
        return lines.sorted { abs($0.y - $1.y) > min($0.height, $1.height) / 2 ? $0.y < $1.y : $0.x < $1.x }
    }

    /// The lines as one text, a line each.
    static func text(_ lines: [Line]) -> String { lines.map(\.text).joined(separator: "\n") }

    /// The first line holding every word of a search (or, failing that, the most of them), for
    /// showing the part of the page it found; nil when none holds any.
    static func line(matching query: String, in lines: [Line]) -> Line? {
        let terms = NoteFilter(query: query).terms
        guard !terms.isEmpty else { return nil }
        let scored = lines.map { line -> (Line, Int) in
            let folded = NoteFilter.fold(line.text)
            return (line, terms.filter { folded.contains($0) }.count)
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return scored.first { $0.1 == best.1 }?.0
    }
}
