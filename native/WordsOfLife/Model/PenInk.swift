import Foundation

/// A stroke as the pen in hand writes it (decision 79): GoodNotes' Pressure Sensitivity and Stroke
/// Stabilization, the highlighter's Draw in Straight Line, the brush pen read from speed where
/// there's no pressure (a mouse, a finger), and the thickness preset's line style. The Mac's canvas
/// and the iPad's own ink (InkGesture) feed it the pointer as it moves; strokes the iPad's Zoom
/// Window strip wrote with PencilKit are put through it when they're done (`applied`). In the
/// format's units.
struct PenInk {
    let tool: String
    let color: String
    let size: Double
    let dash: String?
    /// How much pressure moves away from the middle: nil keeps one pressure (the ball pen, the
    /// highlighter), 1 is as it comes, more is more (GoodNotes' Pressure Sensitivity, 0.25–1.75).
    let gain: Double?
    /// 0 is off; up to 1, the line trails the pen further and shakes are smoothed away.
    let stabilization: Double
    let straight: Bool
    /// The brush with no pressure to read: faster is thinner, slower is fuller, and its ends taper.
    let speedPressure: Bool

    /// The most points a stroke keeps (the format's own limit).
    static let mostPoints = 5000
    /// Without stabilization, a point is kept once it's this far from the last (the Mac's mouse;
    /// the iPad's own ink takes less when zoomed in, where a unit is several points of screen).
    var leastStep = 0.8

    init(tool: String, color: String, size: Double, dash: String? = nil, gain: Double? = 1, stabilization: Double = 0,
         straight: Bool = false, speedPressure: Bool = false) {
        self.tool = tool
        self.color = color
        self.size = size
        self.dash = dash
        self.gain = gain
        self.stabilization = min(1, max(0, stabilization))
        self.straight = straight
        self.speedPressure = speedPressure
    }

    /// The pen in hand. `pressure`: whether the input reports pressure (Apple Pencil does; a mouse
    /// and a finger don't).
    init(tools: DrawingTools, pressure: Bool) {
        self.init(mode: tools.mode, color: tools.color, size: tools.size, dash: tools.dash, feel: tools.feel,
                  straight: tools.mode == .marker && tools.straightMarker, pressure: pressure)
    }

    /// One of the box's pens, at a size in whatever units the caller writes in (the ink on the
    /// Bible's words writes in the text view's points: ScriptureInkLayer).
    init(mode: DrawingTools.Mode, color: String, size: Double, dash: String?, feel: DrawingTools.Feel, straight: Bool = false,
         pressure: Bool) {
        let even = mode == .ball || mode == .marker
        let tool = switch mode {
        case .marker: "marker"
        case .brush: "brush"
        case .pencil: "pencil"
        default: "pen"
        }
        self.init(tool: tool, color: color, size: size, dash: dash,
                  gain: even ? nil : DrawingTools.sensitiveModes.contains(mode) ? Self.gain(feel.sensitivity) : 1,
                  stabilization: DrawingTools.steadiedModes.contains(mode) ? feel.stabilization : 0,
                  straight: straight,
                  speedPressure: mode == .brush && !pressure)
    }

    /// GoodNotes' Pressure Sensitivity as how far pressure moves from the middle: its middle (0.5)
    /// leaves it as it is, its least (0) still a quarter, its most (1) seven quarters.
    static func gain(_ sensitivity: Double) -> Double { 0.25 + 1.5 * min(1, max(0, sensitivity)) }

    /// Whether this pen needs more than PencilKit draws by itself (the iPad's own ink then draws it).
    static func needsOwnInk(_ tools: DrawingTools) -> Bool {
        switch tools.mode {
        case .brush: true
        case .pen: tools.dash != nil || tools.penFeel != DrawingTools.Feel()
        case .ball: tools.dash != nil || tools.ballFeel.stabilization > 0
        case .marker: tools.straightMarker || tools.markerFeel.stabilization > 0
        case .pencil, .eraser, .lasso, .text, .shapes, .tape, .laser: false
        }
    }

    // MARK: Writing

    /// What came in, after pressure was read: x, y, pressure.
    private(set) var raw: [[Double]] = []
    private var kept: [[Double]] = []
    /// The stabilizer's place (x, y, pressure), and the last point fed to it.
    private var steady: [Double]?
    private var fed: [Double]?
    private var lastTime: Double?
    private var speedValue = 0.3

    /// How much the stabilizer moves towards each step of the pen (a step is a unit at most), so
    /// strength doesn't depend on how often the pen is sampled.
    private var follow: Double { 1 / (1 + 10 * stabilization) }
    /// The string the line is pulled by (a "lazy brush"): the pen moves this far, in units, before
    /// the line follows at all, so a tremor smaller than it leaves no trace.
    private var slack: Double { 3 * stabilization }
    private var pulled: [Double]?

    /// The pen moved here. `pressure` 0–1 (nil: none reported), `time` in seconds (for speed).
    mutating func add(x: Double, y: Double, pressure: Double? = nil, time: Double? = nil) {
        guard x.isFinite, y.isFinite, raw.count < 4 * Self.mostPoints else { return }
        var p = pressure ?? 0.5
        if speedPressure {
            if let last = raw.last, let lastTime, let time {
                let dx = x - last[0], dy = y - last[1]
                let speed = (dx * dx + dy * dy).squareRoot() / max(time - lastTime, 0.004)
                // Units a second: a slow, careful 100 is full, a quick 900 is fine (never a hairline:
                // a finger or a mouse has no light touch to mean one).
                let target = min(0.9, max(0.25, 0.95 - speed / 1400))
                speedValue += (target - speedValue) * 0.3
            }
            if time != nil { lastTime = time }
            p = speedValue
        }
        // The middle setting leaves pressure exactly as it came.
        if let gain { p = gain == 1 ? min(1, max(0, p)) : min(1, max(0, 0.5 + (p - 0.5) * gain)) } else { p = 0.5 }
        if !p.isFinite { p = 0.5 }
        let point = [x, y, p]
        raw.append(point)
        guard !straight else { return }
        if stabilization == 0 {
            if let last = kept.last, hypot(x - last[0], y - last[1]) < leastStep { return }
            if kept.count < Self.mostPoints { kept.append(point) }
            return
        }
        feed(point)
    }

    /// One more point into the stabilizer, in steps of at most a unit.
    private mutating func feed(_ point: [Double]) {
        guard var s = steady, let from = fed, var pull = pulled else {
            steady = point
            fed = point
            pulled = point
            kept = [point]
            return
        }
        let d = hypot(point[0] - from[0], point[1] - from[1])
        let steps = max(1, Int(d.rounded(.up)))
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let target = (0..<3).map { from[$0] + (point[$0] - from[$0]) * t }
            // The string's end follows the pen only once the pen is further than the slack.
            let gap = hypot(target[0] - pull[0], target[1] - pull[1])
            if gap > slack {
                let move = (gap - slack) / gap
                pull[0] += (target[0] - pull[0]) * move
                pull[1] += (target[1] - pull[1]) * move
            }
            pull[2] = target[2]
            for k in 0..<3 { s[k] += (pull[k] - s[k]) * follow }
            keep(s)
        }
        steady = s
        fed = point
        pulled = pull
    }

    private mutating func keep(_ s: [Double]) {
        guard kept.count < Self.mostPoints else { return }
        if let last = kept.last, hypot(s[0] - last[0], s[1] - last[1]) < 1.5 { return }
        kept.append(s)
    }

    private func make(_ points: [[Double]]) -> DrawingData.Stroke {
        DrawingData.Stroke(tool: tool, color: color, size: size, points: points, dash: dash)
    }

    /// The stroke so far, to draw while it's written (with stabilization it trails the pen).
    var stroke: DrawingData.Stroke {
        if straight { return make(straightLine) }
        return make(kept.isEmpty ? Array(raw.prefix(1)) : kept)
    }

    private var straightLine: [[Double]] {
        guard let first = raw.first, let last = raw.last else { return [] }
        let a = [first[0], first[1], 0.5], b = [last[0], last[1], 0.5]
        return hypot(b[0] - a[0], b[1] - a[1]) < 0.5 ? [a] : [a, b]
    }

    /// The stroke once the pen lifts: the stabilizer catches up with where it lifted, and the
    /// brush's end tapers when it was read from speed.
    func finished() -> DrawingData.Stroke {
        if straight { return make(straightLine) }
        var me = self
        guard let end = raw.last else { return make([]) }
        if stabilization > 0, var s = me.steady {
            // Let the line run on to the end, as the pen came to rest there.
            var n = 0
            while hypot(end[0] - s[0], end[1] - s[1]) > 0.3, n < 400 {
                for k in 0..<3 { s[k] += (end[k] - s[k]) * me.follow }
                me.keep(s)
                n += 1
            }
        }
        var points = me.kept
        if let last = points.last {
            if hypot(end[0] - last[0], end[1] - last[1]) > 0.01, points.count < Self.mostPoints { points.append(end) }
        } else {
            points = [end]
        }
        if speedPressure { points = Self.tapered(points) }
        return make(points)
    }

    /// The last 12 units of a stroke lightened towards its end, as a brush lifts off.
    static func tapered(_ points: [[Double]]) -> [[Double]] {
        guard points.count > 1 else { return points }
        var out = points
        var fromEnd = 0.0
        for i in stride(from: out.count - 1, through: 0, by: -1) {
            if i < out.count - 1 { fromEnd += hypot(out[i + 1][0] - out[i][0], out[i + 1][1] - out[i][1]) }
            guard fromEnd < 12 else { break }
            out[i][2] *= 0.35 + 0.65 * fromEnd / 12
        }
        return out
    }

    /// A stroke written another way (PencilKit's, in the Zoom Window's strip) as this pen writes:
    /// its points through the same steps, its pressure as written.
    func applied(to stroke: DrawingData.Stroke) -> DrawingData.Stroke {
        var ink = self
        for p in stroke.points where p.count == 3 { ink.add(x: p[0], y: p[1], pressure: p[2]) }
        return ink.finished()
    }
}
