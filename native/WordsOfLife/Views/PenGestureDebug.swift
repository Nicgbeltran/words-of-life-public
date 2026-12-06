#if DEBUG
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Debug builds: `WOL_DRAWING_OPEN` steps for the pen gestures and the laser (DrawingSheet's
/// debugOpen hands over every `gest-…` step), so they can be checked without a hand:
/// - gest-blank: an empty page (the demo opens on a sample drawing);
/// - gest-word: three short pen strokes, like a written word, at the page's top left;
/// - gest-scribble: a pen scribble over them, read as the end of a real stroke is;
/// - gest-loop: a pen loop round them (remembered for Circle to Lasso);
/// - gest-hold: the loop held on (the Mac's mouse; on the iPad a UI test holds it by touch);
/// - gest-laser, gest-trail: the laser pointer, its trail drawn and left showing;
/// - gest-ruler: the iPad's ruler; gest-finger: Draw with Finger on.
/// Each step (and every half second after the first) writes `<WOL_DRAWING_DUMP>.gestures.json`:
/// where the loop is in window points, the ruler, who draws, the laser, and the gesture count.
@MainActor
enum PenGestureDebug {
    static let wordStrokes: [DrawingData.Stroke] = [300.0, 362, 424].map { x0 in
        DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: (0...15).map { k in
            let t = Double(k) / 15
            return [DrawingFormat.round1(x0 + 48 * t), DrawingFormat.round1(272 + 14 * sin(t * 2 * .pi)), 0.5]
        })
    }

    /// Back and forth across the word, working down it.
    static var scribble: DrawingData.Stroke {
        var points: [[Double]] = []
        for leg in 0..<9 {
            let (from, to) = leg % 2 == 0 ? (288.0, 482.0) : (482.0, 288.0)
            let y0 = 254 + 4.5 * Double(leg), y1 = y0 + 4.5
            for k in 0...24 {
                let t = Double(k) / 24
                points.append([DrawingFormat.round1(from + (to - from) * t), DrawingFormat.round1(y0 + (y1 - y0) * t), 0.5])
            }
        }
        return DrawingData.Stroke(tool: "pen", color: "ink", size: 4, points: points)
    }

    /// Round the word, ending a little past where it began.
    static var loop: DrawingData.Stroke {
        DrawingData.Stroke(tool: "pen", color: "blue", size: 3, points: (0...76).map { k in
            let a = Double(k) / 72 * 2 * .pi - .pi / 2
            return [DrawingFormat.round1(398 + 150 * cos(a)), DrawingFormat.round1(272 + 56 * sin(a)), 0.5]
        })
    }

    private static var dumping = false

    static func step(_ step: String, controller: DrawingController, tools: Binding<DrawingTools>) async {
        var pen = tools.wrappedValue
        if !PenGestures.writes(pen.mode) { pen.select(.pen) }
        switch step {
        case "gest-blank": controller.surface?.clear()  // the demo's sample drawing off the page
        case "gest-word": write(wordStrokes, controller: controller, tools: pen)
        case "gest-scribble": await stroke(scribble, controller: controller, tools: pen)
        case "gest-loop": await stroke(loop, controller: controller, tools: pen)
        case "gest-hold":
            #if os(macOS)
            if let store = controller.surface as? StrokeStore, let first = loop.points.first {
                store.begin(first, tools: pen)
                try? await Task.sleep(for: .seconds(0.8))
                store.end(height: pen.height, tools: tools.wrappedValue, at: first)
            }
            #endif
        case "gest-laser": tools.wrappedValue.select(.laser)
        case "gest-trail":
            tools.wrappedValue.select(.laser)
            tools.wrappedValue.laserStyle = .trail
            controller.laser.begin(SIMD2(300, 420), style: .trail)
            for k in 1...30 { controller.laser.move(SIMD2(300 + Double(k) * 12, 420 + 30 * sin(Double(k) / 5))) }
        case "gest-ruler": controller.ruler = true
        case "gest-finger": tools.wrappedValue.fingerDraws = true
        default: break
        }
        dump(controller, tools: tools.wrappedValue)
        guard !dumping else { return }
        dumping = true
        Task { @MainActor [weak controller] in
            while let controller, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.5))
                dump(controller, tools: tools.wrappedValue)
            }
            dumping = false
        }
    }

    private static func write(_ strokes: [DrawingData.Stroke], controller: DrawingController, tools: DrawingTools) {
        #if os(iOS)
        (controller.surface as? DrawingCanvas.Coordinator)?.gestures.debugWrite(strokes, tools: tools)
        #else
        guard let store = controller.surface as? StrokeStore else { return }
        var next = store.page
        next.strokes += strokes
        store.extras.commit(next)
        #endif
    }

    /// One pen stroke, as the hand would write it.
    private static func stroke(_ s: DrawingData.Stroke, controller: DrawingController, tools: DrawingTools) async {
        #if os(iOS)
        (controller.surface as? DrawingCanvas.Coordinator)?.gestures.debugStroke(s, tools: tools)
        #else
        guard let store = controller.surface as? StrokeStore, let first = s.points.first else { return }
        store.begin(first, tools: tools)
        for p in s.points.dropFirst() { store.extend(p, tools: tools) }
        store.end(height: tools.height, tools: tools, at: s.points.last)
        #endif
    }

    private static func dump(_ controller: DrawingController, tools: DrawingTools) {
        guard let path = ProcessInfo.processInfo.environment["WOL_DRAWING_DUMP"] else { return }
        struct Dump: Encodable {
            let loopPoint: [Double]?
            let ruler: Bool
            let policy: String
            let laser: Bool
            let laserLines: Int
            let laserPoints: Int
            let gestureDone: Int
            let returnTool: String?
            let mode: String
            let fingerDraws: Bool
            let scribbleErase: Bool
            let circleLasso: Bool
            /// The page's 0, 0 in window points, and points per unit.
            let page: [Double]
        }
        var loopPoint: [Double]?, ruler = false, policy = "mouse", page: [Double] = []
        #if os(iOS)
        if let g = (controller.surface as? DrawingCanvas.Coordinator)?.gestures {
            loopPoint = g.debugLoopPoint.map { [Double($0.x), Double($0.y)] }
            ruler = g.debugRuler
            policy = g.debugPolicy
            page = g.debugPage
        }
        #endif
        let d = Dump(loopPoint: loopPoint, ruler: ruler, policy: policy, laser: controller.laser.active, laserLines: controller.laser.lines.count, laserPoints: controller.laser.lines.map(\.count).reduce(0, +),
                     gestureDone: controller.gestureDone, returnTool: controller.returnTool?.rawValue, mode: tools.mode.rawValue,
                     fingerDraws: tools.fingerDraws, scribbleErase: tools.scribbleErase, circleLasso: tools.circleLasso, page: page)
        if let data = try? JSONEncoder().encode(d) { try? data.write(to: URL(fileURLWithPath: path + ".gestures.json")) }
    }
}

extension DebugScene {
    /// `WOL_DEMO=…,gest-mac` with `WOL_SNAPSHOT=<dir>` (the Mac): the drawing box the demo opened,
    /// drawn off-screen once its `WOL_DRAWING_OPEN` steps have run, as gestures-mac.png (and
    /// -dark): nothing is shown and nothing takes focus.
    static func penGestureStep(_ step: String, _ model: AppModel) async -> Bool {
        guard step == "gest-mac" else { return false }
        #if os(macOS)
        guard let dir = ProcessInfo.processInfo.environment["WOL_SNAPSHOT"], let request = model.drawing else { return true }
        let url = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let size = CGSize(width: 1180, height: 760)
        for dark in [false, true] {
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10000, y: -10000), size: size), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: DrawingSheet(request: request).environment(model).background(Color(nsColor: .windowBackgroundColor)))
            host.frame = CGRect(origin: .zero, size: size)
            window.contentView = host
            window.layoutIfNeeded()
            // The box's own steps (WOL_DRAWING_OPEN) start 1.5 s after it appears, 0.6 s apart.
            try? await Task.sleep(for: .seconds(dark ? 3 : 7))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: url.appending(path: "gestures-mac\(dark ? "-dark" : "").png"))
            }
            window.contentView = nil
        }
        #endif
        return true
    }
}
#endif
