#if DEBUG && os(macOS)
import AppKit
import SwiftUI

/// Debug builds on the Mac, scratch stores only: whether the Mac's drawing box can draw and keep up
/// with a very long page (lane tall-pages). The Mac box draws its whole page in one SwiftUI `Canvas`
/// and paints all of it again at every change (MouseCanvas.swift), so a page four times as long costs
/// four times as much at each pointer move.
///
///   WOL_DEMO=sermonboxtall        a sermon whose page is as the iPad's bench seeds one (CanvasTools.benchSeed:
///                                 WOL_BENCH_BOXES verse boxes with writing on each, WOL_BENCH_WORDS more words
///                                 of five strokes, WOL_BENCH_HEIGHT units tall), written as a real leaf page
///                                 through `writeLeaf`, then opened in the box
///   WOL_DRAWING_OPEN=mac-tall-bench   with WOL_TALL_BENCH=<folder>: at each zoom of WOL_TALL_ZOOMS ("1,5";
///                                 1 fits the usual page's width, 5 is the box's largest) the page scrolled to
///                                 its top, middle, last verse box and foot with the window's own picture
///                                 taken as it is on screen (`<zoom>-<place>.png`), then timed: paintings
///                                 forced as a pointer move forces them, a pen stroke, a lasso loop, a lasso
///                                 move and a save. Everything goes into `<folder>/tall.json`, written as it
///                                 goes (a hang leaves what was measured), with `done` at the end.
///   WOL_TALL_WINDOW=<w>x<h>       the window's size for the run (its place stays)
///
/// Time it on an optimised build. A plain Debug build paints the page about four times slower than the
/// installed app (its own stroke code is unoptimised: 77 ms a painting on the 24,000 page against 18 ms,
/// 2026-11-22), so build the Debug configuration, which keeps these hooks and the scratch store, with
/// `SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule ENABLE_TESTABILITY=NO` into a derived
/// data folder of its own. Run it in the background: in Stage Manager's strip the window's picture is the
/// strip's small turned one, which the ink check reads through its corners.
///   WOL_TALL_SHOT=screencapture   take the pictures with `screencapture -l <window>` instead
@MainActor
extension DebugScene {
    static func tallPageStep(_ step: String, _ model: AppModel) async -> Bool {
        guard step == "sermonboxtall" else { return false }
        guard Store.isScratch else { return true }
        let env = ProcessInfo.processInfo.environment
        let boxes = env["WOL_BENCH_BOXES"].flatMap(Int.init) ?? 10
        let words = env["WOL_BENCH_WORDS"].flatMap(Int.init) ?? 0
        let height = env["WOL_BENCH_HEIGHT"].flatMap(Int.init).map { min(DrawingFormat.maxHeight, max(700, $0)) }
        // A sermon's new page, as the Sermon button makes it (openSermonBox).
        let blank = model.actions.pageTemplate(model.defaultSermonTemplateID)?.page
            ?? DrawingData(width: SermonTemplates.blankWidth, height: SermonTemplates.blankHeight, paper: DrawingTools.load().paper, strokes: [])
        let page = tallPage(on: blank, boxes: boxes, words: words, height: height)
        do {
            let sermon = try model.actions.startSermon(title: "A long page", heldOn: model.today)
            let leaf = try model.actions.sermonLeaf(sermon)
            try model.actions.writeLeaf(leaf, page: UUID().uuidString.lowercased(), baseline: [], drawing: page)
            model.openSermonBox(sermon)
        } catch {
            model.problem = "sermonboxtall: \(error)"
            if let folder = env["WOL_TALL_BENCH"] {
                try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                try? "\(error)".write(toFile: folder + "/seed-problem.txt", atomically: true, encoding: .utf8)
            }
        }
        return true
    }

    /// The iPad bench's page (CanvasTools.benchSeed), in the format itself: three lines of writing at the
    /// top, `boxes` verse boxes down the left with an underline, a loop, a bracket and a word on each, and
    /// `words` more words of five strokes beside them. Its rows are spread down the whole page (the
    /// iPad's are 44 units apart from the top), so the top, the middle and the foot all hold writing.
    static func tallPage(on blank: DrawingData, boxes count: Int, words more: Int, height: Int?) -> DrawingData {
        var page = blank
        let seedHeight = height ?? DrawingFormat.oldMaxHeight
        if let height { page.height = height }
        let filler = "Filler words for the lasso bench, long enough to wrap the box onto three lines at its size"
        let passage = PagePassage(book: "1 Peter", chapter: 1, verses: (0..<count).map { .init(number: 17 + $0, words: filler) }, bible: "ESV")
        let boxes = DrawingTexts.verseBoxes(passage, style: .verse(font: "Helvetica Neue"), top: 320, pageWidth: Double(page.width),
                                            bottom: Double(seedHeight))
        page.texts += boxes
        var strokes: [DrawingData.Stroke] = []
        func line(_ points: [(Double, Double)], color: String = "blue") {
            strokes.append(DrawingData.Stroke(tool: "pen", color: color, size: 2.8, points: points.map { [$0.0, $0.1, 0.5] }))
        }
        func word(_ x: Double, _ y: Double, letters: Int = 5, color: String = "blue") {
            for k in 0..<letters {
                let cx = x + Double(k) * 14
                line((0...12).map { i in let a = Double(i) / 12 * 2 * .pi; return (cx + 6 * sin(a), y - 8 + 9 * cos(a)) }, color: color)
            }
        }
        for row in 0..<3 { for col in 0..<4 { word(120 + Double(col) * 110, 80 + Double(row) * 60, color: "ink") } }
        let frames = boxes.map(DrawingTexts.bounds)
        for b in frames {
            line([(b.minX + 30, b.minY + 46), (b.minX + 260, b.minY + 47), (b.minX + 420, b.minY + 45)])
            line((0...20).map { i in let a = Double(i) / 20 * 2 * .pi; return (b.minX + 120 + 60 * cos(a), b.minY + 26 + 16 * sin(a)) }, color: "red")
            line([(b.minX + 60, b.maxY + 6), (b.minX + 62, b.maxY + 14), (b.minX + 300, b.maxY + 15), (b.minX + 302, b.maxY + 7)], color: "red")
            word(b.maxX - 40, b.maxY - 6, letters: 8)
        }
        if more > 0, let first = frames.first {
            let left = Double(min(first.maxX + 150, CGFloat(page.width) - 640)), top = Double(first.minY) + 30
            let room = Double(seedHeight) - 200 - top
            let rows = max(1, (more + 7) / 8)
            let gap = max(44, (room / Double(rows)).rounded(.down))
            let fit = max(1, Int(room / gap))
            for k in 0..<more {
                let row = k / 8, layer = Double(row / fit)
                word(left + Double(k % 8) * 78 + layer * 5, top + Double(row % fit) * gap + layer * 7)
            }
        }
        page.strokes += strokes
        if height == nil {
            let lowest = (strokes.flatMap { $0.points.map { $0[1] } } + frames.map { Double($0.maxY) }).max() ?? 0
            page.height = min(DrawingFormat.oldMaxHeight, max(page.height, Int(lowest) + 120))
        }
        return page
    }

    // MARK: The bench

    private static var uptime: Double { ProcessInfo.processInfo.systemUptime }
    /// The process's CPU time on every thread, in milliseconds (a canvas may be made into pixels off the main thread).
    private static var cpuMs: Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1_000_000 }

    /// The process's memory as Activity Monitor counts it, its peak, and what is resident, in megabytes.
    private static func memoryMB() -> [String: Double] {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return [:] }
        func mb(_ bytes: UInt64) -> Double { (Double(bytes) / 1_048_576 * 10).rounded() / 10 }
        return ["footprint": mb(info.phys_footprint), "peak": mb(UInt64(max(0, info.ledger_phys_footprint_peak))), "resident": mb(info.resident_size)]
    }

    private static func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
    private static func ms(_ seconds: Double) -> Double { (seconds * 100_000).rounded() / 100 }

    /// One change and the painting it causes. `call`: the change itself; `paint`: the canvas's painting
    /// (all of them, if it painted more than once); `turn`: from the change until the main thread is free
    /// again after that painting (the view's update, the painting and the window's commit: what a
    /// pointer move waits for, read within about a millisecond). `paints` 0: nothing was painted in time.
    private static func afterPaint(wait: Double = 0.5, _ change: () -> Void) async -> (call: Double, paint: Double, turn: Double, paints: Int) {
        let before = MacPaintMeter.count, kept = MacPaintMeter.taken.count, start = uptime
        change()
        let call = uptime - start
        while MacPaintMeter.count == before, uptime - start < wait { try? await Task.sleep(for: .milliseconds(1)) }
        let turn = uptime - start
        let paint = MacPaintMeter.taken.dropFirst(kept).reduce(0, +)
        return (ms(call), ms(paint), ms(turn), MacPaintMeter.count - before)
    }

    private static func summary(_ values: [Double]) -> [String: Any] {
        guard !values.isEmpty else { return ["count": 0] }
        let sorted = values.sorted()
        return ["count": values.count, "median": sorted[sorted.count / 2], "worst": sorted[sorted.count - 1], "best": sorted[0],
                "all": values]
    }

    /// The window's own picture as the window server has it on screen (not a render of its views):
    /// `CGWindowListCreateImage` for this window's number (its declaration is gone from the SDK, the
    /// function is still there), else `screencapture -l`.
    private static func shoot(_ window: NSWindow, to file: URL) -> [String: Any] { shot(window, to: file).info }

    private static func shot(_ window: NSWindow, to file: URL) -> (info: [String: Any], image: CGImage?) {
        typealias Create = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let asked = ProcessInfo.processInfo.environment["WOL_TALL_SHOT"]
        if asked != "screencapture", let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") {
            let create = unsafeBitCast(symbol, to: Create.self)
            // This window alone (1 << 3), without its shadow (1 << 0), at the screen's own resolution (1 << 3).
            if let image = create(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue(),
               let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), (try? png.write(to: file)) != nil {
                return (["how": "CGWindowListCreateImage", "pixels": [image.width, image.height], "file": file.lastPathComponent], image)
            }
        }
        // Only when asked: from a copy started in a shell, `screencapture` asks macOS for the shell's app's
        // screen recording, and macOS may put its "bypass the window picker" alert on the screen (2026-11-22).
        guard asked == "screencapture" else { return (["how": "none", "error": "CGWindowListCreateImage gave no picture"], nil) }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-x", "-o", "-l", String(window.windowNumber), file.path]
        do { try tool.run(); tool.waitUntilExit() } catch { return (["how": "none", "error": "\(error)"], nil) }
        let rep = NSBitmapImageRep(data: (try? Data(contentsOf: file)) ?? Data())
        return (["how": "screencapture", "pixels": rep.map { [$0.pixelsWide, $0.pixelsHigh] } ?? [], "file": file.lastPathComponent,
                 "status": Int(tool.terminationStatus)], rep?.cgImage)
    }

    /// A picture's pixels, to read back what the window shows where the page should have paper, a verse
    /// box or ink. A window in Stage Manager's strip is pictured as it shows there, small and turned a
    /// little (its right side further off): too small to judge by eye alone, and not a plain rectangle, so
    /// a place in the window is found through the picture's four corners (read from where it is see-through).
    private struct Pixels {
        let width: Int, height: Int
        var bytes: [UInt8]
        /// The window's corners in the picture: top left, top right, bottom right, bottom left.
        var corners: [CGPoint] = []

        init?(_ image: CGImage) {
            width = image.width; height = image.height
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            if !drawn || width == 0 || height == 0 { return nil }
            var least = Int.max, most = Int.min, right = Int.min, left = Int.max
            var found = [CGPoint](repeating: .zero, count: 4)
            for y in 0..<height { for x in 0..<width where bytes[(y * width + x) * 4 + 3] > 128 {
                let at = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                if x + y < least { least = x + y; found[0] = at }
                if x - y > right { right = x - y; found[1] = at }
                if x + y > most { most = x + y; found[2] = at }
                if x - y < left { left = x - y; found[3] = at }
            } }
            let w = Double(width), h = Double(height)
            corners = least == Int.max ? [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)] : found
        }

        /// A point of the window, in fractions of it from its top left, in the picture (the turn is a
        /// perspective one: the mapping of a unit square onto the four corners).
        func point(_ u: Double, _ v: Double) -> CGPoint {
            let p = corners.map { (Double($0.x), Double($0.y)) }
            let dx1 = p[1].0 - p[2].0, dx2 = p[3].0 - p[2].0, sx = p[0].0 - p[1].0 + p[2].0 - p[3].0
            let dy1 = p[1].1 - p[2].1, dy2 = p[3].1 - p[2].1, sy = p[0].1 - p[1].1 + p[2].1 - p[3].1
            let det = dx1 * dy2 - dx2 * dy1
            let g = abs(det) < 1e-9 ? 0 : (sx * dy2 - dx2 * sy) / det, k = abs(det) < 1e-9 ? 0 : (dx1 * sy - sx * dy1) / det
            let a = p[1].0 - p[0].0 + g * p[1].0, b = p[3].0 - p[0].0 + k * p[3].0
            let d = p[1].1 - p[0].1 + g * p[1].1, e = p[3].1 - p[0].1 + k * p[3].1
            let w = g * u + k * v + 1
            return CGPoint(x: (a * u + b * v + p[0].0) / w, y: (d * u + e * v + p[0].1) / w)
        }

        /// A rectangle of the window (in fractions of it) as its four corners in the picture.
        func quad(_ r: CGRect) -> [CGPoint] {
            [point(Double(r.minX), Double(r.minY)), point(Double(r.maxX), Double(r.minY)), point(Double(r.maxX), Double(r.maxY)), point(Double(r.minX), Double(r.maxY))]
        }

        private static func holds(_ quad: [CGPoint], _ x: Int, _ y: Int) -> Bool {
            let px = Double(x) + 0.5, py = Double(y) + 0.5
            var sign = 0.0
            for i in 0..<4 {
                let a = quad[i], b = quad[(i + 1) % 4]
                let cross = (Double(b.x) - Double(a.x)) * (py - Double(a.y)) - (Double(b.y) - Double(a.y)) * (px - Double(a.x))
                if cross == 0 { continue }
                if sign == 0 { sign = cross } else if (sign > 0) != (cross > 0) { return false }
            }
            return true
        }

        private func each(in quad: [CGPoint], _ body: (Int) -> Void) {
            let xs = quad.map { Double($0.x) }, ys = quad.map { Double($0.y) }
            let x0 = max(0, Int(xs.min() ?? 0)), x1 = min(width - 1, Int((xs.max() ?? 0).rounded(.up)))
            let y0 = max(0, Int(ys.min() ?? 0)), y1 = min(height - 1, Int((ys.max() ?? 0).rounded(.up)))
            guard x1 >= x0, y1 >= y0 else { return }
            for y in y0...y1 { for x in x0...x1 where Self.holds(quad, x, y) { body((y * width + x) * 4) } }
        }

        private func differs(_ i: Int, from other: Pixels) -> Bool {
            abs(Int(bytes[i]) - Int(other.bytes[i])) > 24 || abs(Int(bytes[i + 1]) - Int(other.bytes[i + 1])) > 24
                || abs(Int(bytes[i + 2]) - Int(other.bytes[i + 2])) > 24
        }

        /// A rectangle of the window: its mean colour in the picture, how red its reddest pixel is (red
        /// over the mean of green and blue), its darkest pixel's brightness, and how many pixels it has.
        func read(_ r: CGRect) -> [String: Any]? {
            var sum = [0.0, 0.0, 0.0], reddest = -255.0, darkest = 255.0, n = 0.0
            each(in: quad(r)) { i in
                let red = Double(bytes[i]), green = Double(bytes[i + 1]), blue = Double(bytes[i + 2])
                sum[0] += red; sum[1] += green; sum[2] += blue; n += 1
                reddest = max(reddest, red - (green + blue) / 2)
                darkest = min(darkest, (red + green + blue) / 3)
            }
            guard n > 0 else { return nil }
            return ["mean": sum.map { ($0 / n).rounded() }, "reddest": reddest.rounded(), "darkest": darkest.rounded(), "pixels": Int(n)]
        }

        /// How many of a rectangle's pixels differ from another picture's (a channel off by more than 24),
        /// and how many it has.
        func changed(from other: Pixels, in r: CGRect) -> (changed: Int, of: Int) {
            guard other.width == width, other.height == height else { return (0, 0) }
            var differ = 0, n = 0
            each(in: quad(r)) { i in
                n += 1
                if differs(i, from: other) { differ += 1 }
            }
            return (differ, n)
        }

        /// Everywhere another picture differs from this one: the changed pixels' count and the rectangle
        /// round them, in fractions of the picture [left, top, right, bottom].
        func changedBounds(from other: Pixels) -> [String: Any] {
            guard other.width == width, other.height == height else { return ["sizes differ": true] }
            var count = 0, x0 = width, x1 = -1, y0 = height, y1 = -1
            for y in 0..<height { for x in 0..<width where differs((y * width + x) * 4, from: other) {
                count += 1; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            } }
            guard count > 0 else { return ["pixels": 0] }
            func part(_ v: Int, of whole: Int) -> Double { (Double(v) / Double(whole) * 1000).rounded() / 1000 }
            return ["pixels": count, "bounds": [part(x0, of: width), part(y0, of: height), part(x1 + 1, of: width), part(y1 + 1, of: height)]]
        }
    }

    /// The window's layers 3,000 points or more long (the page's canvas among them): what each is, how big,
    /// and what it holds, to say how a very long canvas is kept (one picture, tiles, or drawn as it shows).
    private static func longLayers(_ window: NSWindow) -> [[String: Any]] {
        var found: [[String: Any]] = []
        func walk(_ layer: CALayer, depth: Int) {
            if max(layer.bounds.height, layer.bounds.width) >= 3000, found.count < 40 {
                let contents = layer.contents.map { String(describing: type(of: $0)) } ?? "none"
                found.append(["class": String(describing: type(of: layer)), "depth": depth,
                              "size": [Double(layer.bounds.width), Double(layer.bounds.height)], "scale": Double(layer.contentsScale),
                              "contents": contents, "sublayers": layer.sublayers?.count ?? 0, "drawsAsynchronously": layer.drawsAsynchronously,
                              "tiled": layer is CATiledLayer, "masksToBounds": layer.masksToBounds])
            }
            for sub in layer.sublayers ?? [] { walk(sub, depth: depth + 1) }
        }
        if let root = window.contentView?.superview?.layer ?? window.contentView?.layer { walk(root, depth: 0) }
        return found
    }

    /// The page's own view (MouseCanvas's InputView, as big as the page at this zoom).
    private static func canvasView(_ window: NSWindow) -> NSView? {
        views(NSView.self, in: window.contentView)
            .filter { String(describing: type(of: $0)) == "InputView" && $0.window != nil }
            .max { $0.frame.height < $1.frame.height }
    }

    /// The page's point (in units) at the view's top left: as the box does it (`scroll(toPage:)`), and when
    /// that leaves the page where it was, by moving the scroll view itself as a scroll wheel does. Says which.
    private static func scroll(_ store: StrokeStore, controller: DrawingController, window: NSWindow, to point: CGPoint) async -> String {
        let began = controller.visible.origin
        func there() -> Bool {
            let v = controller.visible
            let most = CGPoint(x: max(0, CGFloat(store.pageWidth) - v.width), y: max(0, CGFloat(store.pageHeight) - v.height))
            return abs(v.minX - min(point.x, most.x)) < 6 && abs(v.minY - min(point.y, most.y)) < 6
        }
        if there() { return "there already" }
        store.scroll(toPage: point)
        await sleep(0.8)
        if there() { return "scroll(toPage:)" }
        let left = controller.visible.origin
        let after = "scroll(toPage:) took it from \(Int(began.x)),\(Int(began.y)) to \(Int(left.x)),\(Int(left.y)), not \(Int(point.x)),\(Int(point.y))"
        guard let canvas = canvasView(window), let scroller = canvas.enclosingScrollView, let document = scroller.documentView else { return "nothing moved it" }
        let scale = controller.pageScale, clip = scroller.contentView
        var target = document.convert(CGPoint(x: point.x * scale, y: point.y * scale), from: canvas)
        if !document.isFlipped { target.y -= clip.bounds.height }
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: target, size: clip.bounds.size)).origin)
        scroller.reflectScrolledClipView(clip)
        await sleep(0.9)
        return (there() ? "the scroll view; " : "the scroll view, short of the place; ") + after
    }

    /// Whether the window's picture has the page's ink where the page has it, read from its pixels (not
    /// judged by eye): a verse box in view against the bare paper above it and the red bracket under it;
    /// then a wide red line laid across the view as a stroke being written, pictured again, and how much
    /// of the picture changed where the line is and how much anywhere else. `drawn`: both say ink shows.
    private static func inkCheck(_ image: CGImage?, window: NSWindow, store: StrokeStore, controller: DrawingController, frames: [CGRect],
                                 proof: URL) async -> [String: Any] {
        guard let image, let before = Pixels(image) else { return ["problem": "no picture"] }
        guard let canvas = canvasView(window) else { return ["problem": "no canvas view"] }
        let scale = controller.pageScale, view = controller.visible, size = window.frame.size
        /// A rectangle of the page, in units, as a fraction of the window's picture; nil when out of view.
        func place(_ units: CGRect) -> CGRect? {
            let seen = units.intersection(view.insetBy(dx: view.width * 0.04, dy: view.height * 0.04))
            guard !seen.isNull, seen.width > 0, seen.height > 0 else { return nil }
            let a = canvas.convert(CGPoint(x: seen.minX * scale, y: seen.minY * scale), to: nil)
            let b = canvas.convert(CGPoint(x: seen.maxX * scale, y: seen.maxY * scale), to: nil)
            return CGRect(x: min(a.x, b.x) / size.width, y: 1 - max(a.y, b.y) / size.height,
                          width: abs(b.x - a.x) / size.width, height: abs(b.y - a.y) / size.height)
        }
        var check: [String: Any] = [:]
        // A verse box wholly or partly in view, nearest the view's middle.
        if let box = frames.filter({ $0.intersects(view) }).min(by: { abs($0.midY - view.midY) < abs($1.midY - view.midY) }) {
            let fill = place(box.insetBy(dx: 8, dy: 8)).flatMap(before.read)
            // Bare paper: beside the box (between its last word and the words down the page), or a strip above
            // it or under its bracket; of those in view, the one with nothing dark in it.
            let bare = [CGRect(x: box.maxX + 82, y: box.minY + 4, width: 50, height: box.height - 8),
                        CGRect(x: box.minX + 10, y: box.minY - 26, width: box.width - 20, height: 14),
                        CGRect(x: box.minX + 10, y: box.maxY + 24, width: box.width - 20, height: 14)]
            let paper = bare.compactMap { place($0).flatMap(before.read) }.max { ($0["darkest"] as? Double ?? 0) < ($1["darkest"] as? Double ?? 0) }
            let bracket = place(CGRect(x: box.minX + 58, y: box.maxY + 2, width: 246, height: 17)).flatMap(before.read)
            check["box"] = fill ?? ["out of view": true]
            check["paperByBox"] = paper ?? ["out of view": true]
            check["redBracketUnderBox"] = bracket ?? ["out of view": true]
            if let a = fill?["mean"] as? [Double], let b = paper?["mean"] as? [Double] {
                let apart = zip(a, b).map { abs($0 - $1) }.max() ?? 0
                check["boxDiffersFromPaper"] = apart >= 3 || ((fill?["darkest"] as? Double ?? 255) < (paper?["darkest"] as? Double ?? 255) - 20)
            }
            if let red = bracket?["reddest"] as? Double, let plain = paper?["reddest"] as? Double { check["bracketRedderThanPaper"] = red > plain + 12 }
        } else {
            check["box"] = ["none in view": true]
        }
        // A stroke being written: a wide red line across the view, 4% of its height thick.
        let thick = Double(view.height) * 0.04, y = Double(view.minY + view.height * 0.42)
        let from = Double(view.minX + view.width * 0.15), to = Double(view.minX + view.width * 0.85)
        store.current = DrawingData.Stroke(tool: "pen", color: "red", size: thick, points: (0...8).map { [from + (to - from) * Double($0) / 8, y, 0.5] })
        await sleep(0.7)
        let after = shot(window, to: proof)
        store.current = nil
        await sleep(0.3)
        if let picture = after.image.flatMap(Pixels.init),
           let line = place(CGRect(x: from + thick, y: y - thick * 0.3, width: to - from - 2 * thick, height: thick * 0.6)) {
            // The line's own middle should all have changed; outside a band three times as thick, nothing.
            let band = place(CGRect(x: from - thick, y: y - thick * 1.5, width: to - from + 2 * thick, height: thick * 3)) ?? line
            let on = picture.changed(from: before, in: line), near = picture.changed(from: before, in: band)
            let all = picture.changedBounds(from: before)
            let total = all["pixels"] as? Int ?? 0, picturePixels = picture.width * picture.height
            let inside = on.of > 0 ? (Double(on.changed) / Double(on.of) * 1000).rounded() / 1000 : -1
            let outside = (Double(max(0, total - near.changed)) / Double(max(1, picturePixels - near.of)) * 10000).rounded() / 10000
            check["probe"] = ["changedOnTheLine": inside, "changedElsewhere": outside, "line": picture.read(line) ?? [:], "lineBefore": before.read(line) ?? [:],
                              "file": proof.lastPathComponent, "changed": all, "linePixels": on.of,
                              "corners": picture.corners.map { [Double($0.x), Double($0.y)] }]
            // Half is enough: the corners are read from a soft-edged picture, so the place is a few pixels out.
            check["probeDrawn"] = inside >= 0.5 && outside <= 0.01
        } else {
            check["probe"] = ["problem": "no second picture"]
        }
        let seen = [check["boxDiffersFromPaper"] as? Bool, check["bracketRedderThanPaper"] as? Bool, check["probeDrawn"] as? Bool].compactMap { $0 }
        check["drawn"] = !seen.isEmpty && !seen.contains(false)
        return check
    }

    /// See the file's head. `save`: the box's Save, as its button presses it.
    static func tallBench(store: StrokeStore, controller: DrawingController, tools: DrawingTools, save: () -> Bool) async {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["WOL_TALL_BENCH"], Store.isScratch else { return }
        let out = URL(fileURLWithPath: folder)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var result: [String: Any] = ["done": false, "startedAt": ISO8601DateFormatter().string(from: .now)]
        func write() {
            if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: out.appending(path: "tall.json"), options: .atomic)
            }
        }
        for _ in 0..<200 where !(controller.loaded && controller.visible.width > 0) { await sleep(0.05) }
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.styleMask.contains(.titled) && $0.frame.width > 400 }) else {
            result["problem"] = "no window"
            return write()
        }
        if let size = env["WOL_TALL_WINDOW"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2 {
            var frame = window.frame
            frame.origin.y += frame.height - size[1]
            frame.size = CGSize(width: size[0], height: size[1])
            window.setFrame(frame, display: true)
            await sleep(1)
        }
        let pageHeight = Double(store.pageHeight)
        let frames = store.textList.filter(VerseBoxLook.isVerseBox).map(DrawingTexts.bounds)
        func state() -> [String: Any] {
            let v = controller.visible
            return ["active": NSApp.isActive, "key": window.isKeyWindow, "onScreen": window.occlusionState.contains(.visible),
                    "onActiveSpace": window.isOnActiveSpace, "miniaturized": window.isMiniaturized,
                    "window": [Double(window.frame.width), Double(window.frame.height)], "pixelsPerPoint": Double(window.backingScaleFactor),
                    "box": [Double(v.width * controller.pageScale), Double(v.height * controller.pageScale)],
                    "visible": [Double(v.minX), Double(v.minY), Double(v.width), Double(v.height)],
                    "zoom": Double(controller.zoom), "pointsPerUnit": Double(controller.pageScale),
                    "canvas": [Double(MacPaintMeter.size.width), Double(MacPaintMeter.size.height)]]
        }
        result["page"] = ["width": store.pageWidth, "height": store.pageHeight, "strokes": store.strokesList.count,
                          "points": store.strokesList.reduce(0) { $0 + $1.points.count }, "texts": store.textList.count,
                          "verseBoxes": frames.count, "paper": tools.paper]
        result["atOpen"] = state()
        result["memoryAtOpen"] = memoryMB()
        result["paintsAtOpen"] = MacPaintMeter.count
        result["paintAtOpenMs"] = ms(MacPaintMeter.last)
        write()

        let zooms = (env["WOL_TALL_ZOOMS"] ?? "1").split(separator: ",").compactMap { Double($0) }
        var runs: [[String: Any]] = []
        for zoom in zooms {
            var run: [String: Any] = ["asked": zoom]
            let label = "z" + String(Int((zoom * 100).rounded()))
            func keep() { result["zooms"] = runs + [run]; write() }
            if abs(Double(controller.zoom) - zoom) > 0.001 {
                let zoomed = await afterPaint(wait: 20) { store.zoom(to: zoom) }
                run["zoomStep"] = ["callMs": zoomed.call, "paintMs": zoomed.paint, "turnMs": zoomed.turn, "paints": zoomed.paints]
                await sleep(1)
            }
            run["state"] = state()
            run["memoryAfterZoom"] = memoryMB()
            run["longLayers"] = longLayers(window)
            keep()

            // The top, the box nearest the middle, the last box, and the page's very foot.
            let view = controller.visible
            let half = CGFloat(pageHeight / 2)
            let middleBox = frames.min { abs($0.midY - half) < abs($1.midY - half) }
            func by(_ box: CGRect?) -> CGPoint? {
                guard let box else { return nil }
                return CGPoint(x: max(0, Double(box.minX) - 20), y: max(0, Double(box.minY) - 30))
            }
            let middle = by(middleBox) ?? CGPoint(x: 0, y: pageHeight / 2)
            let lastBox = by(frames.last) ?? CGPoint(x: 0, y: pageHeight * 0.9)
            let foot = CGPoint(x: 0, y: max(0, pageHeight - Double(view.height)))
            let places: [(String, CGPoint)] = [("top", .zero), ("middle", middle), ("lastbox", lastBox), ("foot", foot)]
            var shots: [[String: Any]] = []
            for (name, point) in places {
                let paints = MacPaintMeter.count
                let scrolledBy = await scroll(store, controller: controller, window: window, to: point)
                let taken = Self.shot(window, to: out.appending(path: "\(label)-\(name).png"))
                var shot = taken.info
                shot["place"] = name
                shot["scrolledBy"] = scrolledBy
                shot["askedFor"] = [Double(point.x), Double(point.y)]
                shot["inkCheck"] = await inkCheck(taken.image, window: window, store: store, controller: controller, frames: frames,
                                                  proof: out.appending(path: "\(label)-\(name)-probe.png"))
                shot["visible"] = state()["visible"]
                shot["paintsWhileScrolling"] = MacPaintMeter.count - paints
                shot["memory"] = memoryMB()
                shots.append(shot)
                run["shots"] = shots
                keep()
            }

            // Back at the middle, where the timed work is done.
            _ = await scroll(store, controller: controller, window: window, to: middle)
            let v = controller.visible
            let at = DrawingSelection.V(Double(v.minX + v.width * 0.55), Double(v.minY + v.height * 0.5))
            typealias V = DrawingSelection.V

            // Paintings forced as a pointer move forces them: the lasso's live loop gains a point.
            var first = await afterPaint(wait: 20) { store.extras.lassoLoop = [at, V(at.x + 4, at.y + 3)] }
            run["firstForced"] = ["paintMs": first.paint, "turnMs": first.turn, "paints": first.paints]
            keep()
            /// How many timed steps a phase takes: fewer on a page whose every step is slow, so a run stays short.
            func steps(_ wanted: Int, each: Double) -> Int { max(4, min(wanted, Int(5000 / max(each, 1)))) }
            var paints: [Double] = [], turns: [Double] = [], missed = 0
            let cpu = cpuMs, began = uptime
            let forced = steps(15, each: first.turn)
            for i in 0..<forced {
                first = await afterPaint(wait: 20) { store.extras.lassoLoop = [at, V(at.x + 4 + Double(i), at.y + 3), V(at.x + 2, at.y + 8 + Double(i))] }
                if first.paints == 0 { missed += 1; continue }
                paints.append(first.paint); turns.append(first.turn)
            }
            run["forced"] = ["paintMs": summary(paints), "turnMs": summary(turns), "missed": missed,
                             "cpuMsEach": ms((cpuMs - cpu) / 1000 / Double(max(1, forced))), "wallMsEach": ms((uptime - began) / Double(max(1, forced)))]
            store.extras.lassoLoop = []
            await sleep(0.4)
            keep()
            let each = turns.sorted().dropFirst(turns.count / 2).first ?? first.turn

            // A pen stroke: the press, each move of the pointer, and the lift (the stroke joins the page).
            var pen = tools
            pen.mode = .pen
            let count = steps(40, each: each)
            // Across three tenths of what's in view, a little below its middle, nearly level (not a scribble).
            let across = Double(v.width) * 0.3 / Double(count), startX = at.x - Double(v.width) * 0.2, startY = at.y + Double(v.height) * 0.08
            let path: [[Double]] = (0...count).map { k in
                let rise = Double(v.height) * 0.01 * sin(Double(k) / 9)
                return [startX + Double(k) * across, startY + rise, 0.5]
            }
            let down = await afterPaint { store.begin(path[0], tools: pen, time: uptime) }
            paints = []; turns = []; missed = 0
            var calls: [Double] = []
            let penCPU = cpuMs
            for p in path.dropFirst() {
                let move = await afterPaint { store.extend(p, tools: pen, time: uptime) }
                if move.paints == 0 { missed += 1; continue }
                paints.append(move.paint); turns.append(move.turn); calls.append(move.call)
            }
            let penCPUEach = (cpuMs - penCPU) / Double(max(1, count))
            let up = await afterPaint(wait: 20) { store.end(height: store.pageHeight, tools: pen, at: path[count]) }
            run["pen"] = ["downTurnMs": down.turn, "movePaintMs": summary(paints), "moveTurnMs": summary(turns), "moveCallMs": summary(calls),
                          "missed": missed, "cpuMsEachMove": ms(penCPUEach / 1000), "upCallMs": up.call, "upTurnMs": up.turn,
                          "strokesAfter": store.strokesList.count]
            // The box's Save with that one stroke new on the page, pressed before the box saves by itself;
            // then the main thread's longest pause in the next three seconds (a save by itself, if one came).
            let saveBegan = uptime
            let saved = save()
            run["save"] = ["ok": saved, "ms": ms(uptime - saveBegan)]
            var longest = 0.0, last = uptime
            let until = last + 3
            while uptime < until {
                try? await Task.sleep(for: .milliseconds(2))
                let now = uptime
                longest = max(longest, now - last)
                last = now
            }
            run["longestPauseAfterPenMs"] = ms(longest)
            run["shotAfterPen"] = shoot(window, to: out.appending(path: "\(label)-after-pen.png"))
            keep()

            if zoom <= 1.01, let box = middleBox {
                // A lasso drawn round the middle box and the writing on it, then let go (it chooses).
                var lasso = tools
                lasso.mode = .lasso
                lasso.lassoStyle = .freehand
                let round = box.insetBy(dx: -22, dy: -26)
                let left = max(0, Double(round.minX)), right = Double(round.maxX), top = max(0, Double(round.minY)), bottom = Double(round.maxY)
                let side = max(4, steps(48, each: each) / 4)
                var loop: [[Double]] = []
                for k in 0..<side { loop.append([left + (right - left) * Double(k) / Double(side), top, 0.5]) }
                for k in 0..<side { loop.append([right, top + (bottom - top) * Double(k) / Double(side), 0.5]) }
                for k in 0..<side { loop.append([right - (right - left) * Double(k) / Double(side), bottom, 0.5]) }
                for k in 0...side { loop.append([left, bottom - (bottom - top) * Double(k) / Double(side), 0.5]) }
                _ = await afterPaint { store.begin(loop[0], tools: lasso, time: uptime) }
                paints = []; turns = []; missed = 0
                for p in loop.dropFirst() {
                    let move = await afterPaint { store.extend(p, tools: lasso, time: uptime) }
                    if move.paints == 0 { missed += 1; continue }
                    paints.append(move.paint); turns.append(move.turn)
                }
                let chose = await afterPaint(wait: 20) { store.end(height: store.pageHeight, tools: lasso, at: loop[loop.count - 1]) }
                run["lassoLoop"] = ["movePaintMs": summary(paints), "moveTurnMs": summary(turns), "missed": missed,
                                    "upCallMs": chose.call, "upTurnMs": chose.turn, "chosen": controller.selected]
                await sleep(0.6)
                run["shotAfterLasso"] = shoot(window, to: out.appending(path: "\(label)-after-lasso.png"))
                keep()

                // What it holds dragged down and across, then put down.
                if let held = store.extras.box {
                    // Inside what's chosen and off the verse box itself (a press on a text box is the box's).
                    let grab = [Double(min(held.maxX - 6, box.maxX + 30)), Double(held.minY + 12), 0.5]
                    let moves = steps(30, each: each)
                    _ = await afterPaint(wait: 0.2) { store.begin(grab, tools: lasso, time: uptime) }
                    paints = []; turns = []; calls = []; missed = 0
                    for k in 1...moves {
                        let move = await afterPaint { store.extend([grab[0] + Double(k) * 3, grab[1] + Double(k) * 2, 0.5], tools: lasso, time: uptime) }
                        if move.paints == 0 { missed += 1; continue }
                        paints.append(move.paint); turns.append(move.turn); calls.append(move.call)
                    }
                    let put = await afterPaint(wait: 20) { store.end(height: store.pageHeight, tools: lasso, at: [grab[0] + Double(moves) * 3, grab[1] + Double(moves) * 2, 0.5]) }
                    let now = store.extras.box
                    run["lassoMove"] = ["movePaintMs": summary(paints), "moveTurnMs": summary(turns), "moveCallMs": summary(calls), "missed": missed,
                                        "upCallMs": put.call, "upTurnMs": put.turn,
                                        "movedBy": now.map { [Double($0.minX - held.minX), Double($0.minY - held.minY)] } ?? []]
                    await sleep(0.6)
                    run["shotAfterMove"] = shoot(window, to: out.appending(path: "\(label)-after-move.png"))
                } else {
                    run["lassoMove"] = ["problem": "the loop chose nothing"]
                }
                keep()
            }
            run["memoryAtEnd"] = memoryMB()
            run["stateAtEnd"] = state()
            runs.append(run)
            result["zooms"] = runs
            write()
        }
        result["paintsOffTheMainThread"] = MacPaintMeter.offMain
        result["paintsInAll"] = MacPaintMeter.count
        result["memoryAtEnd"] = memoryMB()
        result["done"] = true
        write()
    }
}
#endif
