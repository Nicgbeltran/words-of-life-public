import Foundation
import PencilKit
#if canImport(UIKit)
import UIKit
typealias InkColor = UIColor
#else
import AppKit
typealias InkColor = NSColor
#endif

/// Converting between PencilKit and the shared stroke format (docs/native-plan.md, decision 7).
/// `width` points of the canvas map to the format's 1000 units; a page made wider runs on past them.
enum PencilConversion {
    /// Apple Pencil force runs to about 4.2; firm writing sits near 2.5.
    static let fullForce: CGFloat = 2.5
    /// PencilKit's pencil tool width for a pencil preset's size: an upright stroke (a finger's, in
    /// the simulator) comes back at 0.4 of the tool's width, a tilted Pencil's broader, so the tool
    /// is set wider than the preset (measured 2026-10-09 in an iPad simulator; a real Pencil unseen).
    static let pencilWidth = 2.0

    static func inkColor(_ color: String) -> InkColor {
        let value = UInt64(DrawingFormat.shades(color).light.dropFirst(), radix: 16) ?? 0
        return InkColor(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                        blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// A PencilKit ink colour in the shared format, read in light appearance: the named colour it
    /// is (so drawings from before custom colours keep their names), or else "#rrggbb".
    static func colorName(_ color: InkColor) -> String {
        let (r, g, b) = rgb(color)
        for name in DrawingFormat.colorOrder {
            let (nr, ng, nb) = rgb(inkColor(name))
            if abs(nr - r) < 1.5 / 255, abs(ng - g) < 1.5 / 255, abs(nb - b) < 1.5 / 255 { return name }
        }
        return hex(r, g, b)
    }

    static func hex(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> String {
        func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
    }

    static func rgb(_ color: InkColor) -> (CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        let light = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let srgb = light.cgColor.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)
        if let c = srgb?.components, c.count >= 3 { return (c[0], c[1], c[2]) }
        light.getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        (color.usingColorSpace(.sRGB) ?? color).getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        return (r, g, b)
    }

    /// The ink PencilKit draws a format stroke with: the brush is its pen ink at the brush's widths
    /// (marked, PencilStyles), the pencil its pencil ink.
    static func inkType(_ tool: String) -> PKInk.InkType {
        switch tool {
        case "marker": .marker
        case "pencil": .pencil
        default: .pen
        }
    }

    /// The force a pressure of nothing is kept as: 0 force means "none reported" (a finger), which
    /// reads as the middle. Read back, a force this small is nothing again (`pressure`), so a light
    /// stroke's size comes back the same however often it's opened and saved.
    static let leastForce: CGFloat = 0.004 * fullForce

    /// The pressure a force reports (0–1), the least force read as nothing.
    static func pressure(_ force: CGFloat) -> Double {
        force <= leastForce * 1.0001 ? 0 : min(1, Double(force / fullForce))
    }

    static func pencilKit(_ data: DrawingData, width: CGFloat) -> PKDrawing {
        let scale = width / DrawingFormat.width
        // Each stroke made at its own moment (a dashed line's parts are read together by theirs).
        let made = Date()
        let strokes = data.strokes.enumerated().map { index, s -> PKStroke in
            let points = s.points.enumerated().map { i, p in
                let w = CGFloat(DrawingFormat.penWidth(tool: s.tool, size: s.size, pressure: p[2])) * scale
                return PKStrokePoint(location: CGPoint(x: p[0] * scale, y: p[1] * scale), timeOffset: TimeInterval(i) * 0.012,
                                     size: CGSize(width: w, height: w), opacity: 1, force: max(CGFloat(p[2]) * fullForce, leastForce),
                                     azimuth: 0, altitude: .pi / 2)
            }
            let ink = PKInk(inkType(s.tool), color: inkColor(s.color))
            let stroke = PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: made.addingTimeInterval(Double(index) * 0.000001)))
            return PencilStyles.styled(stroke, tool: s.tool, dash: s.dash)
        }
        return PKDrawing(strokes: strokes)
    }

    /// A drawing box's strokes paired with their format bodies: the loaded strokes with their exact
    /// persisted bodies, and the strokes written this session with what converting them gave, so each
    /// PencilKit stroke is interpolated once however many times the page is read. Every save, lasso
    /// drop, Undo and Add room reads the whole page; on a page of 400 strokes each read interpolated
    /// them all again, two to four times per action (lane speed-audit). A native stroke is reused only
    /// while its path, ink, mask and transform are unchanged; a session stroke's body only under the
    /// same conversion (height, page width, clamping), so what a read gives is what converting would
    /// have given. Creation dates narrow the lookup; occurrence matching keeps identical-looking
    /// strokes distinct. Shared by the coordinator and the workers its snapshots run on (a lock).
    final class LoadedStrokes: @unchecked Sendable {
        struct Conversion: Equatable { var width: CGFloat; var height: Int; var pageWidth: Int; var clamping: Bool }
        private struct Source {
            var native: PKStroke
            var bodies: [DrawingData.Stroke]
            /// nil: a loaded stroke's persisted body, good under any conversion.
            var conversion: Conversion?
        }
        private let lock = NSLock()
        private var sources: [Date: [Source]] = [:]
        private var held = 0
        /// Past this many remembered strokes (his fullest page holds 442) the session's learned strokes go.
        private static let most = 20_000

        init() {}
        init(_ bodies: [DrawingData.Stroke], shown: PKDrawing) {
            guard bodies.count == shown.strokes.count else { return }
            for (native, body) in zip(shown.strokes, bodies) {
                sources[native.path.creationDate, default: []].append(Source(native: native, bodies: [body], conversion: nil))
            }
            held = bodies.count
        }
        private static func unchanged(_ a: PKStroke, _ b: PKStroke) -> Bool {
            guard PencilStyles.sameLine(a, b) else { return false }
            if let am = a.mask, let bm = b.mask {
                guard am.cgPath == bm.cgPath else { return false }
            } else if a.mask != nil || b.mask != nil { return false }
            return zip(a.path, b.path).allSatisfy {
                $0.opacity == $1.opacity && $0.timeOffset == $1.timeOffset
                    && $0.azimuth == $1.azimuth && $0.altitude == $1.altitude
            }
        }
        func strokes(_ drawing: PKDrawing, width: CGFloat, height: Int,
                     pageWidth: Int = Int(DrawingFormat.width), clampingToPage: Bool = true) -> [DrawingData.Stroke] {
            ReaderWork.count("pageStrokeReads")
            // Lane w1-ink: a read on the main thread is counted apart (no stroke in the drawing box should cause one)
            // and named in the timing log.
            if Thread.isMainThread {
                ReaderWork.count("pageStrokeReadsMain")
                #if DEBUG
                MainActor.assumeIsolated { SpeedMeter.pageReadOnMain() }
                #endif
            }
            let readBegan = TimingWork.started()
            defer { TimingWork.add(.pageRead, since: readBegan) }
            let conversion = Conversion(width: width, height: height, pageWidth: pageWidth, clamping: clampingToPage)
            lock.lock()
            var left = sources
            lock.unlock()
            var result: [DrawingData.Stroke] = [], run: [PKStroke] = [], learned: [Source] = []
            func read() {
                guard !run.isEmpty else { return }
                // A run with a dashed line in it is read together (its parts are one line); plain strokes
                // one at a time, each remembered with what it gave, which is what reading them together
                // gives (`PencilConversion.strokes` reads each plain stroke on its own).
                if run.contains(where: { PencilStyles.styles($0)?.dash != nil }) {
                    result += PencilConversion.strokes(PKDrawing(strokes: run), width: width, height: height,
                        pageWidth: pageWidth, clampingToPage: clampingToPage)
                } else {
                    for stroke in run {
                        let bodies = PencilConversion.strokes(of: stroke, width: width, height: height, pageWidth: pageWidth, clampingToPage: clampingToPage)
                        result += bodies
                        learned.append(Source(native: stroke, bodies: bodies, conversion: conversion))
                    }
                }
                run.removeAll(keepingCapacity: true)
            }
            for stroke in drawing.strokes {
                let key = stroke.path.creationDate
                if var same = left[key], let i = same.firstIndex(where: { ($0.conversion == nil || $0.conversion == conversion) && Self.unchanged($0.native, stroke) }) {
                    read()
                    result += same.remove(at: i).bodies
                    left[key] = same
                } else { run.append(stroke) }
            }
            read()
            if !learned.isEmpty {
                lock.lock()
                if held + learned.count > Self.most {
                    // Only what was learned this session goes. A loaded stroke's exact persisted body stays:
                    // without it every loaded stroke would be read from its spline (2.5 units short at its
                    // start), look changed, and be removed and written again shifted at the next save.
                    sources = sources.compactMapValues { kept in
                        let loaded = kept.filter { $0.conversion == nil }
                        return loaded.isEmpty ? nil : loaded
                    }
                    held = sources.values.reduce(0) { $0 + $1.count }
                }
                for source in learned { sources[source.native.path.creationDate, default: []].append(source) }
                held += learned.count
                lock.unlock()
            }
            return result
        }
    }

    static func strokes(_ drawing: PKDrawing, width: CGFloat, height: Int, pageWidth: Int = Int(DrawingFormat.width), clampingToPage: Bool = true) -> [DrawingData.Stroke] {
        // PencilKit's pixel eraser leaves a dashed line as a stroke for each part still showing, side
        // by side, each with the whole line's path: read together, as one line (PencilStyles).
        var out: [DrawingData.Stroke] = []
        let all = drawing.strokes
        var i = 0
        while i < all.count {
            let stroke = all[i]
            if let style = PencilStyles.styles(stroke), let dash = style.dash {
                var j = i + 1
                while j < all.count, PencilStyles.sameLine(all[j], stroke) { j += 1 }
                out += dashedLine(Array(all[i..<j]), tool: style.tool, dash: dash, width: width, height: height, pageWidth: pageWidth, clampingToPage: clampingToPage)
                i = j
            } else {
                out += strokes(of: stroke, width: width, height: height, pageWidth: pageWidth, clampingToPage: clampingToPage)
                i += 1
            }
        }
        return out
    }

    /// A dashed or dotted line made here, from the strokes PencilKit holds it as: its own points, and
    /// of them what still shows (DrawingFormat.keeping), each dash where it was.
    private static func dashedLine(_ parts: [PKStroke], tool: String, dash: String, width: CGFloat, height: Int, pageWidth: Int, clampingToPage: Bool) -> [DrawingData.Stroke] {
        guard let first = parts.first else { return [] }
        ReaderWork.count("strokesInterpolated")
        let scale = Double(width / DrawingFormat.width)
        let pts = PencilStyles.points(first.path), at = DrawingFormat.along(pts)
        let size = PencilStyles.size(first.path, tool: tool)
        let line = DrawingData.Stroke(tool: tool, color: colorName(first.ink.color), size: size, points: pts, dash: dash)
        let kept = DrawingFormat.keeping(line, showing: parts.flatMap { PencilStyles.shown($0, along: at, points: pts) })
        let t = first.transform
        let grown = Double(abs(t.a * t.d - t.b * t.c)).squareRoot()
        return kept.map { piece in
            var s = piece
            // Thinned to the format's 5,000 points with both ends kept, never cut (lane N1).
            s.points = StrokeOps.thinned(piece.points).map { p in
                let q = CGPoint(x: p[0], y: p[1]).applying(t)
                let x = Double(q.x) / scale, y = Double(q.y) / scale
                return [clampingToPage ? min(Double(pageWidth), max(0, x)) : x,
                        clampingToPage ? min(Double(height), max(0, y)) : y, p[2]]
            }
            s.size = DrawingFormat.round1(min(60, max(1, size / scale * grown)))
            return s
        }
    }

    /// One plain stroke's format strokes (a dashed line's parts are read together, `strokes(_:)`).
    static func strokes(of stroke: PKStroke, width: CGFloat, height: Int, pageWidth: Int, clampingToPage: Bool) -> [DrawingData.Stroke] {
        ReaderWork.count("strokesInterpolated")
        let scale = width / DrawingFormat.width
        return [stroke].flatMap { stroke -> [DrawingData.Stroke] in
            let marker = stroke.ink.inkType == .marker
            // The ball pen draws an even line: kept as a pen stroke at one pressure, which draws evenly too.
            let even = stroke.ink.inkType == .monoline
            // A brush made here (PencilStyles), or PencilKit's own pencil.
            let styled = PencilStyles.styles(stroke)
            let tool = marker ? "marker" : stroke.ink.inkType == .pencil ? "pencil" : styled?.tool ?? "pen"
            let color = colorName(stroke.ink.color)
            // A stroke resized with the lasso keeps its points and gets a transform, which draws it
            // thinner or thicker too: its widths scale with it.
            let t = stroke.transform
            let grown = Double(abs(t.a * t.d - t.b * t.c)).squareRoot()
            // Made here from the format's points, nothing erased: those points again, as they were.
            let own = styled != nil && stroke.mask == nil
            // Otherwise what shows of it, wherever the lasso moved it (PencilStyles.visibleRuns); a
            // point alone left at an eraser's edge isn't kept (it would be drawn as a whole dot).
            let runs = own ? [Array(stroke.path)] : PencilStyles.visibleRuns(stroke, step: max(1.5, 2 * scale)).filter {
                $0.count >= 2 || stroke.mask == nil || stroke.path.count == 1
            }
            return runs.compactMap { run -> DrawingData.Stroke? in
                var samples: [(x: Double, y: Double, pressure: Double, width: Double)] = []
                for point in run {
                    let at = point.location.applying(stroke.transform)
                    let p = own ? pressure(point.force) : even ? 0.5 : point.force > 0 ? pressure(point.force) : 0.5
                    let x = Double(at.x) / scale, y = Double(at.y) / scale
                    samples.append((clampingToPage ? min(Double(pageWidth), max(0, x)) : x,
                                    clampingToPage ? min(Double(height), max(0, y)) : y, p, Double(point.size.width / scale) * grown))
                }
                guard !samples.isEmpty else { return nil }
                // The stroke's size, from widths and pressures: width = size × (0.35 + 0.95 × pressure) for a pen.
                let sizes = samples.compactMap { s -> Double? in
                    let factor = DrawingFormat.penWidth(tool: tool, size: 1, pressure: s.pressure)
                    return factor > 0 ? s.width / factor : nil
                }.sorted()
                let size = sizes.isEmpty ? 1 : min(60, max(1, sizes[sizes.count / 2]))
                return DrawingData.Stroke(tool: tool, color: color, size: DrawingFormat.round1(size),
                                          points: StrokeOps.thinned(samples.map { [$0.x, $0.y, marker ? 0.5 : $0.pressure] }),
                                          dash: DrawingFormat.dashedTools.contains(tool) ? styled?.dash : nil)
            }
        }
    }
}
